# claude-synology Roadmap
> Tag key: `[Code]` = Claude Code · `[Cowork]` = Claude Cowork · `[Human]` = Charles must act

## 🔄 In Progress

## 🔲 Backlog


## ✅ Completed
- 2026-12-27 `[Code]` `vpn-watchdog.sh` reads the LAN gateway from the `eth1-table` route instead of a hardcoded `192.168.0.1` (stale since the LAN moved to 192.168.12.0/24). Installed on the NAS.
- 2026-09-08 `[Code]` **Rewrote `vpn-watchdog.sh` and put it under version control** (`scripts/vpn-watchdog.sh` + `scripts/install-vpn-watchdog.sh`). The previous version lived only on the NAS and caused a 5-day total-outage of its own (NAS black-holed 09-03 04:22 → 09-08, 724 consecutive UNHEALTHY cycles, zero alerts). Three bugs fixed: (1) `healthy()` hardcoded `grep -q tun0`, so once a reconnect brought the tunnel up as `tun1` even a healthy tunnel read UNHEALTHY, causing endless reconnect churn; (2) `reconnect()` called `kill_client` and immediately redialed, but `kill_client` does **not** reap the openvpn daemon — the NAS ended up with two daemons (Aug 13 owning `tun0`, Sep 3 owning `tun1`) fighting over the default route; (3) the terminal branch logged "NAS left on direct LAN internet (un-VPN'd but working)" without ever verifying the default route fell back to the LAN gateway — it was black-holed the whole time, which is also why its "find a replacement server" escalation could never reach the NordVPN API. Now: matches any `tun*`, reaps leftover daemons before every dial, deletes stale tun default routes and **verifies** LAN fallback with a real probe (logs CRITICAL if that fails), takes a run lock so two overlapping runs can't both dial, and emails via `brian-email` (`127.0.0.1:8768`) after 3 consecutive failures then ~every 3 hours.
- 2026-09-08 `[Code]` `synology file upload <local> <remote> [--mode]` — exposes the existing `lib.ssh.sftp_write` (content piped over stdin, so no SSH command-length limit; opens with `newline=""` so LF endings survive, since DSM `/bin/sh` won't run a CRLF script). Added because installing the watchdog via a base64 SSH one-liner **silently failed** at ~17 KB, leaving the old script in place while reporting nothing.
- 2026-09-08 `[Code]` `.gitattributes` forcing `*.sh text eol=lf` so Windows checkouts can't hand the NAS a CRLF shell script.
- 2026-04-19 `[Code]` `synology ghcr-login` — authenticates Docker on NAS to ghcr.io; token piped via stdin (never in shell history); reads from config.json `ghcr` block or CLI args
- 2026-04-19 `[Code]` `synology docker stats` — snapshot CPU, memory, net/block I/O for all running containers via `docker stats --no-stream`
- 2026-04-19 `[Code]` `synology deploy --update` GHCR fix — no longer errors when `.git` dir is absent; skips git pull and goes straight to `docker compose pull + up -d`
- 2026-04-18 `[Code]` `synology add-deploy-key` — rewrote to per-repo key strategy; generates `~/.ssh/github_deploy_<slug>`, adds SSH config Host alias, registers on GitHub via gh CLI; fixes "key already in use" error on multi-repo setups
- 2026-04-18 `[Code]` `synology deploy` — fixed two Windows bugs: (1) Git Bash path mangling `/volume1/...` → `C:/Program Files/Git/volume1/...` via `fix_nas_path()` regex; (2) `sudo_run` using root's `~/.ssh/config` instead of user's — now passes explicit `GIT_SSH_COMMAND='ssh -F <home>/.ssh/config'` for host-alias URLs
- 2026-04-18 `[Code]` Deployed claude-enphase to `/volume1/docker/claude-enphase` via `synology deploy git@github-claude-enphase:aldarondo/claude-enphase.git /volume1/docker/claude-enphase`; container running with scheduler active
- 2026-04-13 `[Human]` Provide NAS IP, admin credentials, confirm DSM API access enabled
- 2026-04-13 `[Code]` Implement `lib/auth.py` — POST-based SID session, auto-fix https on port 5000
- 2026-04-13 `[Code]` Create `config.example.json` template
- 2026-04-13 `[Code]` `/synology-status` — DS916+, DSM version, CPU, RAM, temp, network, disk I/O
- 2026-04-13 `[Code]` `/synology-packages` — 38 packages listed, filterable by name
- 2026-04-13 `[Code]` `/synology-docker` — 2 containers (open-webui, ollama) with health status
- 2026-04-13 `[Code]` `/synology-storage` — 2 volumes, 2 RAID5 pools, 9 disks with temps and SMART
- 2026-04-13 `[Code]` `/synology-logs` — syslog with level/type filters
- 2026-04-13 `[Code]` `/synology-users` — 12 users listed
- 2026-04-13 `[Code]` `/synology-dsm-check` — shows installed version, live update check, auto-upgrade setting
- 2026-04-13 `[Code]` Register 16 commands in `~/.claude/commands/` — all read and write synology skills
- 2026-04-13 `[Code]` `/synology-docker-start` — verified working, guards against starting already-running containers
- 2026-04-13 `[Code]` `/synology-docker-stop` — verified working, requires YES confirmation
- 2026-04-13 `[Code]` `/synology-docker-logs` — graceful fallback (API unsupported for Compose containers)
- 2026-04-13 `[Code]` `/synology-docker-pull` — list local images; pull via API (fallback to UI instructions)
- 2026-04-13 `[Code]` `/synology-upgrade-package` — lists user packages; triggers upgrade with YES confirmation (error 4501 = already up to date)
- 2026-04-13 `[Code]` `/synology-install-package` — triggers install with YES confirmation; graceful fallback if package unavailable via API
- 2026-04-13 `[Code]` `/synology-dsm-upgrade` — checks for update first, requires YES confirmation, warns about NAS reboot (trigger method broken — Cowork task)
- 2026-04-13 `[Code]` `tests/integration.py` — 19/19 passing; covers all read APIs, write method existence, and documents 3 known-broken skips
- 2026-04-13 `[Code]` `/synology-docker-pull` — fixed image list (limit/offset), shows upgradable flag; pull remains UI-only (Cowork task)
- 2026-04-13 `[Code]` `/synology-install-package` — moved to Cowork research backlog
- 2026-04-13 `[Human]` Enable SSH on NAS (port 2222) — SSH layer now active
- 2026-04-13 `[Code]` `lib/ssh.py` — paramiko SSH client with PTY sudo support, password injection, ANSI cleanup; tested against live NAS
- 2026-04-13 `[Code]` `/synology-ssh` — arbitrary SSH shell commands with destructive-op confirmation gate
- 2026-04-13 `[Code]` `/synology-docker-compose` — SSH-based compose up/down/pull/logs/ps/restart; requires YES for destructive actions
- 2026-04-13 `[Code]` `/synology-deploy` — SSH-based git clone/pull + .env bootstrap + docker compose up -d; supports --token for private repos
- 2026-04-13 `[Code]` `requirements.txt` — added paramiko>=3.0, requests>=2.28
- 2026-04-13 `[Code]` Register 3 new SSH commands in ~/.claude/commands/ (synology-ssh, synology-docker-compose, synology-deploy)
- 2026-04-14 `[Code]` `skills/synology.py` — central dispatcher; all skills accessible via `synology <command>`; shows full help when called with no args
- 2026-04-14 `[Code]` Consolidated 19 individual `synology-*` slash commands into single `/synology` hub
- 2026-04-14 `[Code]` `skills/setup_deploy_key.py` — generates ed25519 key on NAS, configures SSH for github.com, prints public key for GitHub deploy key setup
- 2026-04-14 `[Human]` Added NAS deploy key to aldarondo/brian-mcp on GitHub
- 2026-04-14 `[Code]` Deployed brian-mcp to `/volume1/docker/brian-mcp` — brian-mcp-memory running, cloudflared waiting on TUNNEL_TOKEN in .env
- 2026-04-14 `[Code]` `synology edit-env` — SFTP-based .env editor; values never in shell history or process list
- 2026-04-14 `[Code]` `synology docker restart` — single container restart via SSH with YES confirmation
- 2026-04-14 `[Code]` `synology network` — interfaces, IPs, gateway, DNS via HTTP API
- 2026-04-14 `[Code]` `synology reboot` / `synology shutdown` — graceful NAS power control via HTTP API with YES confirmation
- 2026-04-14 `[Code]` `tests/test_unit.py` — 29 unit tests covering edit_env (parse/update), deploy URL conversion, destructive command detection, SSH output cleaning; 29/29 passing
- 2026-04-14 `[Code]` `lib/ssh.py` — added `sftp_read`/`sftp_write` helpers (cat+stdin pipe over SSH; SFTP subsystem not available on this NAS)
- 2026-04-14 `[Code]` `tests/test_ssh_integration.py` — 23/23 passing; covers SSH primitives, file I/O, edit_env, deploy key, docker compose, brian-mcp deployment state
- 2026-04-14 `[Code]` `synology health` — aggregated health check: storage %, RAID status, 9-disk temps/SMART, container status, DSM update; warns on any issue
- 2026-04-14 `[Code]` `synology file` — read/list/exists/delete subcommands via SSH; read falls back to sudo cat for root-owned files
- 2026-04-14 `[Code]` `synology docker logs` — SSH fallback via `docker logs --tail` when HTTP API returns error 114 (CM24.x Compose containers)
- 2026-04-14 `[Code]` `synology docker pull <image>` — SSH `docker pull` with YES confirmation; HTTP API removed in CM24.x
- 2026-04-14 `[Code]` `synology dsm upgrade` — SSH `synoupgrade --download + --start`; HTTP API returns error 103 in DSM 7.2+
- 2026-04-14 `[Code]` `synology install` — browses Package Center catalog via `SYNO.Core.Package.Server` (111 packages); installs by pkgname with selection prompt
- 2026-04-14 `[Code]` `tests/integration.py` — updated to 20/20 passing; added package catalog test, updated skip notes to reflect SSH resolutions
- 2026-04-14 `[Code]` `synology docker compose logs <path>` — already implemented as `synology docker compose <path> logs` via SSH; marked complete

## 🚫 Blocked
<!-- log blockers here -->
