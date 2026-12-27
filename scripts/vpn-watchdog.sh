#!/bin/sh
# NordVPN watchdog for the Synology NAS.
#
# Why this exists: redirect-gateway=yes sends ALL NAS outbound through the tun
# device, and OpenVPN's own reconnect=yes cannot help when the tunnel dies in a
# way Synology's state tracker doesn't notice. On 2026-08-06 a retired NordVPN
# server black-holed every outbound request for two days with nothing alerting.
#
# Escalation, cheapest first:
#   1. Healthy? exit.
#   2. Reconnect on the current config.
#   3. Still down -> ask NordVPN's API for a live US server, repoint, reconnect.
#   4. Still down -> restore direct LAN internet, VERIFY it, and alert.
#
# ---------------------------------------------------------------------------
# 2026-09-08 rewrite. The previous version caused a 5-day outage of its own
# (NAS black-holed 09-03 04:22 -> 09-08, 724 consecutive UNHEALTHY cycles, no
# alert). Three bugs, all fixed here:
#
#   1. healthy() tested `ip route | head -1 | grep -q tun0` — hardcoded tun0.
#      Once a reconnect brought the tunnel up as tun1, even a perfectly healthy
#      tunnel read as UNHEALTHY, so it reconnected endlessly.
#      -> now matches any tun* device (on_tunnel).
#
#   2. reconnect() called `synovpnc kill_client` and immediately dialed again,
#      but kill_client does NOT reap the openvpn daemon. Each cycle could leave
#      another orphan; the NAS ended up with two daemons (Aug 13 owning tun0,
#      Sep 3 owning tun1) fighting over the default route.
#      -> now reap_openvpn() kills leftovers before every dial.
#
#   3. The terminal branch logged "NAS left on direct LAN internet (un-VPN'd
#      but working)" WITHOUT ever checking that the default route fell back to
#      the LAN gateway. It was black-holed the whole time, which is also why
#      step 3 could never reach the NordVPN API — it needs the internet it had
#      just dropped.
#      -> restore_lan() now deletes stale tun default routes, adds the LAN
#         default, and verifies with a real probe. If that fails it logs
#         CRITICAL rather than claiming success.
#
# Also added: a run lock (two overlapping runs both dialing is another way to
# get two daemons) and email alerting after N consecutive failures, so this can
# never again fail silently for days.
#
# Notes carried forward from earlier incidents:
#   - A group hostname (us.nordvpn.com) is NOT usable: synovpnc resolves
#     `remote=` to a single IP itself and fails multi-A hostnames with
#     "SetServerIP() failed". Step 3 rewrites the config to a specific server.
#   - The server address lives in THREE places and all must move together or
#     TLS fails on a CN mismatch: ovpnclient.conf `remote=`, client_<id>
#     `remote <host> 1194`, and client_<id> `verify-x509-name CN=<host>`.
#   - `synovpnc` is not on a non-login shell's PATH; always use the full path.
#   - Plain `synovpnc reconnect` reports "done" and no-ops. Don't use it.

CONF_ID="o1774644869"
D="/usr/syno/etc/synovpnclient"
OVPNCONF="$D/openvpn/ovpnclient.conf"
CLIENT="$D/openvpn/client_$CONF_ID"
SYNO="/usr/syno/bin/synovpnc"
LOG="/var/log/vpn-watchdog.log"
STATE="/var/lib/vpn-watchdog"
LOCK="/var/run/vpn-watchdog.lock"
PROBE="https://api.ipify.org"

LAN_DEV="eth1"
# Read the gateway from DSM's per-interface table, which keeps the LAN default
# even while the tunnel owns the main one. A hardcoded gateway went stale when
# the LAN moved from 192.168.0.0/24 to 192.168.12.0/24.
LAN_GW=$(ip route show table "${LAN_DEV}-table" default 2>/dev/null |
    sed -n 's/^default via \([0-9.]\{1,\}\).*/\1/p' | head -1)
[ -n "$LAN_GW" ] || LAN_GW="192.168.12.1"

# brian-email runs on the host network; the NAS host reaches it on loopback.
EMAIL_URL="http://127.0.0.1:8768/api/send-email"
ALERT_TO="charles.aldarondo@gmail.com"

# Alert once at this many consecutive failed cycles, then every this-many after
# (at a 10-minute cron, 3 = ~30 min to first alert, then roughly every 3 hours).
ALERT_AT=3
ALERT_REPEAT=18

log() { echo "$(date '+%Y-%m-%dT%H:%M:%S%z') $*" >> "$LOG"; }

# ── run lock ────────────────────────────────────────────────────────────────
# Two overlapping runs both calling `connect` is one way to end up with two
# openvpn daemons. mkdir is atomic; a lock older than 20 min is stale.
acquire_lock() {
    if mkdir "$LOCK" 2>/dev/null; then
        date +%s > "$LOCK/ts" 2>/dev/null
        return 0
    fi
    now=$(date +%s)
    then_=$(cat "$LOCK/ts" 2>/dev/null || echo 0)
    if [ "$((now - then_))" -gt 1200 ]; then
        log "WARN  clearing stale lock (age $((now - then_))s)"
        rm -rf "$LOCK" 2>/dev/null
        mkdir "$LOCK" 2>/dev/null || return 1
        date +%s > "$LOCK/ts" 2>/dev/null
        return 0
    fi
    return 1
}

# ── health ──────────────────────────────────────────────────────────────────
default_dev() {
    ip route show default 2>/dev/null | head -1 |
        sed -n 's/.*[[:space:]]dev[[:space:]]\{1,\}\([^[:space:]]\{1,\}\).*/\1/p'
}

# Any tun device counts. Hardcoding tun0 here is what broke the old version.
on_tunnel() {
    case "$(default_dev)" in
        tun*) return 0 ;;
        *)    return 1 ;;
    esac
}

probe() { curl -s -o /dev/null -m 12 "$PROBE"; }

egress_ip() { curl -s -m 10 "$PROBE" 2>/dev/null; }

# Healthy == default route is a tun device AND traffic actually passes through
# it. Both halves matter: a zombie tunnel keeps the route but passes nothing,
# and a torn-down tunnel passes traffic but un-VPN'd.
healthy() {
    on_tunnel || return 1
    probe || return 1
    return 0
}

# ── teardown ────────────────────────────────────────────────────────────────
# kill_client does not reap the daemon. Leftovers are how the NAS ended up with
# two openvpn processes owning two tun devices at once.
reap_openvpn() {
    pids=$(ps aux 2>/dev/null | grep '[o]penvpn --daemon' | awk '{print $2}')
    [ -n "$pids" ] || return 0
    log "reaping leftover openvpn pid(s): $(echo $pids | tr '\n' ' ')"
    kill $pids 2>/dev/null
    sleep 2
    pids=$(ps aux 2>/dev/null | grep '[o]penvpn --daemon' | awk '{print $2}')
    if [ -n "$pids" ]; then
        kill -9 $pids 2>/dev/null
        sleep 1
    fi
    return 0
}

# A dead tunnel's interface can keep the default route, black-holing ALL
# outbound traffic — including the NordVPN API lookup this script needs.
clear_tun_defaults() {
    n=0
    while ip route show default 2>/dev/null | head -1 | grep -q '[[:space:]]dev[[:space:]]\{1,\}tun'; do
        dev=$(default_dev)
        ip route del default dev "$dev" 2>/dev/null || break
        log "removed stale default route via $dev"
        n=$((n + 1))
        [ "$n" -ge 5 ] && break
    done
    return 0
}

# Return to a known-good, un-VPN'd state and PROVE it works. Returns 0 only if
# traffic actually passes afterwards.
restore_lan() {
    $SYNO kill_client >/dev/null 2>&1
    sleep 2
    reap_openvpn
    clear_tun_defaults
    if ! ip route show default 2>/dev/null | grep -q "via $LAN_GW"; then
        ip route add default via "$LAN_GW" dev "$LAN_DEV" 2>/dev/null
    fi
    sleep 1
    probe
}

# ── dial ────────────────────────────────────────────────────────────────────
reconnect() {
    # Always tear down to a clean state first. Dialing on top of a half-dead
    # tunnel is exactly what spawned a second daemon on 2026-09-03.
    restore_lan || log "WARN  LAN fallback did not pass traffic before redial"
    # kill_client removes vpnc_connecting, which is why `reconnect` has nothing
    # to redial. Recreate it from the last-connect marker.
    cp "$D/vpnc_last_connect" "$D/vpnc_connecting" 2>/dev/null
    $SYNO connect --id="$CONF_ID" >/dev/null 2>&1
    i=0
    while [ $i -lt 12 ]; do
        sleep 10
        healthy && return 0
        i=$((i + 1))
    done
    return 1
}

# ── alerting ────────────────────────────────────────────────────────────────
json_escape() {
    printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g' | tr '\n' ' '
}

alert() {
    subject="$1"
    body="$2"
    payload=$(printf '{"to":"%s","subject":"%s","body":"%s"}' \
        "$ALERT_TO" "$(json_escape "$subject")" "$(json_escape "$body")")
    if curl -s -o /dev/null -m 15 -X POST "$EMAIL_URL" \
            -H 'Content-Type: application/json' -d "$payload"; then
        log "alert email sent: $subject"
    else
        log "WARN  could not send alert email: $subject"
    fi
}

fail_count() { cat "$STATE/consecutive_failures" 2>/dev/null || echo 0; }
set_fail_count() { mkdir -p "$STATE" 2>/dev/null; echo "$1" > "$STATE/consecutive_failures"; }

# Terminal failure path: restore LAN, verify it, count, and alert on schedule.
finish_failed() {
    reason="$1"
    n=$(( $(fail_count) + 1 ))
    set_fail_count "$n"

    if restore_lan; then
        log "FAILED  $reason. NAS left on direct LAN internet (un-VPN'd but working, verified). consecutive_failures=$n"
        state_line="The NAS is on direct un-VPN'd LAN internet and IS reachable. Services work; traffic is simply not going through NordVPN."
        subject="[nas-vpn] tunnel down ($n consecutive failures) — NAS un-VPN'd but online"
    else
        log "CRITICAL  $reason. LAN fallback FAILED — NAS may be black-holed. consecutive_failures=$n"
        state_line="LAN fallback FAILED — the NAS may have NO outbound connectivity at all. DNS, ghcr.io pulls, the cloudflared tunnel and every MCP integration will be down until this is cleared by hand."
        subject="[nas-vpn] CRITICAL: tunnel down AND LAN fallback failed ($n consecutive)"
    fi

    if [ "$n" -eq "$ALERT_AT" ] || { [ "$n" -gt "$ALERT_AT" ] && [ "$(( n % ALERT_REPEAT ))" -eq 0 ]; }; then
        alert "$subject" "$(printf '%s\n\n%s\n\nReason: %s\nDefault route dev: %s\nConsecutive failed cycles: %s\n\nLog: %s' \
            "The NordVPN watchdog on the Synology NAS could not restore the tunnel." \
            "$state_line" "$reason" "$(default_dev)" "$n" "$LOG")"
    fi
    exit 1
}

# ── main ────────────────────────────────────────────────────────────────────
acquire_lock || exit 0
trap 'rm -rf "$LOCK" 2>/dev/null' EXIT INT TERM

if healthy; then
    prev=$(fail_count)
    if [ "$prev" -gt 0 ]; then
        log "RECOVERED  healthy again after $prev failed cycle(s) (egress $(egress_ip), dev $(default_dev))"
        alert "[nas-vpn] recovered" "$(printf 'The NordVPN tunnel is healthy again after %s failed cycle(s).\n\nEgress: %s\nDefault route dev: %s' \
            "$prev" "$(egress_ip)" "$(default_dev)")"
    fi
    set_fail_count 0
    exit 0
fi

log "UNHEALTHY  default route dev=$(default_dev) — attempting reconnect on current config"
if reconnect; then
    log "RECOVERED via reconnect (egress $(egress_ip), dev $(default_dev))"
    set_fail_count 0
    exit 0
fi

# The configured server is likely gone. Find a live one.
# restore_lan first so this lookup goes out over the LAN, not a dead tunnel —
# the old version skipped the verification and the lookup could never succeed.
if ! restore_lan; then
    finish_failed "reconnect failed and LAN fallback could not reach the internet, so no replacement server could be looked up"
fi

NEW=$(curl -s -m 25 "https://api.nordvpn.com/v1/servers/recommendations?filters%5Bservers_technologies%5D%5Bidentifier%5D=openvpn_udp&filters%5Bcountry_id%5D=228&limit=5" \
      | /bin/python3 -c 'import json,sys
try:
    d = json.load(sys.stdin)
except Exception:
    sys.exit(1)
for s in d:
    h = s.get("hostname", "")
    # Single-A-record server hostnames only; synovpnc cannot use group hostnames.
    if h.endswith(".nordvpn.com") and h.startswith("us"):
        print(h); break' 2>/dev/null)

if [ -z "$NEW" ]; then
    finish_failed "could not reach the NordVPN API for a replacement server"
fi

OLD=$(grep -E '^remote=' "$OVPNCONF" | cut -d= -f2)
log "Repointing $OLD -> $NEW"
cp "$OVPNCONF" "$OVPNCONF.wd-bak" 2>/dev/null
cp "$CLIENT" "$CLIENT.wd-bak" 2>/dev/null
# All three must move together or TLS fails on a CN mismatch.
sed -i "s|^remote=.*|remote=$NEW|" "$OVPNCONF"
sed -i -e "s|^remote .*|remote $NEW 1194|" \
       -e "s|^verify-x509-name .*|verify-x509-name CN=$NEW|" "$CLIENT"

if reconnect; then
    log "RECOVERED on new server $NEW (egress $(egress_ip), dev $(default_dev))"
    set_fail_count 0
    exit 0
fi

log "Reconnect on $NEW failed too — restoring previous config ($OLD)"
cp "$OVPNCONF.wd-bak" "$OVPNCONF" 2>/dev/null
cp "$CLIENT.wd-bak" "$CLIENT" 2>/dev/null
finish_failed "reconnect failed on both the existing server ($OLD) and a fresh one ($NEW)"
