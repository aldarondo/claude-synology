# claude-synology

Manage a Synology NAS from Claude Code via a single `/synology` slash command. All operations go through one dispatcher — type `/synology` with no arguments to see the full command reference.

## Quick Start

1. Copy `config.example.json` → `config.json` and fill in your NAS details
2. `config.json` is gitignored — never commit it
3. Install dependencies: `pip install -r requirements.txt`
4. Test HTTP API connection: `python lib/auth.py`
5. Test SSH connection: `python lib/ssh.py`

## Configuration

```json
{
  "host": "http://192.168.x.x:5000",
  "username": "admin",
  "password": "your-password",
  "verify_ssl": false,
  "ssh": {
    "host": "192.168.x.x",
    "port": 2222,
    "username": "your-nas-user",
    "password": "your-password"
  }
}
```

Port notes: `5000` = HTTP, `5001` = HTTPS. `lib/auth.py` auto-corrects if you mix them up.  
SSH requires DSM > Control Panel > Terminal & SNMP > Enable SSH service.

## Command Reference

All commands run via: `python skills/synology.py <command> [args]`

### System
| Command | Description |
|---|---|
| `status` | Dashboard — DSM version, CPU, RAM, temp, network, disk I/O |
| `health` | Aggregated health check — storage %, RAID, disk temps/SMART, containers, DSM update |
| `storage` | Volume usage bars, RAID pool table, disk temps and S.M.A.R.T |
| `network` | Network interfaces, IPs, gateway, DNS |
| `logs [--level L] [--lines N] [--type T]` | System log viewer with filters |
| `users` | NAS users with email and group memberships |
| `backup` | Hyper Backup task status (requires Hyper Backup package) |
| `reboot` | Graceful NAS reboot (prompts YES) |
| `shutdown` | Graceful NAS shutdown (prompts YES) |

### Packages
| Command | Description |
|---|---|
| `packages [filter]` | List installed packages; optional name filter |
| `install <name>` | Search Package Center catalog (111 packages) and install |
| `upgrade [package-id]` | List upgradeable packages or upgrade a specific one |

### DSM
| Command | Description |
|---|---|
| `dsm check` | Current DSM version, update availability, auto-upgrade setting |
| `dsm upgrade` | Download and install DSM update via SSH `synoupgrade` (prompts YES; reboots NAS) |

### Docker — HTTP API
| Command | Description |
|---|---|
| `docker list` | All containers with status, health, and image |
| `docker stats` | Snapshot CPU, memory, and I/O for all running containers |
| `docker start <name>` | Start a stopped container |
| `docker stop <name>` | Stop a running container (prompts YES) |
| `docker restart <name>` | Restart a container (prompts YES) |
| `docker logs <name> [--lines N]` | Container logs — HTTP API with SSH fallback for Compose containers |
| `docker pull [<image:tag>]` | List local images; pull via SSH when image specified (prompts YES) |

### Docker — SSH (Compose stacks)
| Command | Description |
|---|---|
| `docker compose <path> <action>` | Run compose `up/down/pull/logs/ps/restart` in a directory |

### Deployment
| Command | Description |
|---|---|
| `deploy <path> --update` | Pull latest images + `docker compose up -d` **(preferred — GHCR method)** |
| `deploy <repo-url> <path>` | Clone repo, bootstrap `.env`, run `docker compose up -d` (git method) |
| `edit-env <path> <KEY=VALUE> ...` | Set .env keys via SFTP — values never in shell history |
| `ghcr-login [--username U --token T]` | Authenticate Docker on NAS to ghcr.io (token piped via stdin) |
| `setup-deploy-key` | Generate SSH deploy key on NAS for GitHub (git method only) |
| `add-deploy-key <owner/repo>` | Register NAS deploy key on a GitHub repo via `gh` CLI (git method only) |

### Files & Shell
| Command | Description |
|---|---|
| `file read <path>` | Print file contents (SFTP; falls back to sudo cat) |
| `file list <path>` | List directory (`ls -lh`) |
| `file exists <path>` | Check if file/directory exists |
| `file delete <path>` | Delete a file (prompts YES) |
| `ssh "<command>" [--sudo]` | Run an arbitrary shell command on the NAS |

## Architecture

```
skills/synology.py       ← single dispatcher, routes all subcommands
skills/*.py              ← individual skill modules
lib/auth.py              ← HTTP API session (SID token, POST-based)
lib/ssh.py               ← SSH client (paramiko, PTY sudo, stdin file writes)
```

**Two transport layers:**
- **HTTP API** (`lib/auth.py`) — DSM web API on port 5000/5001. Used for read operations, package management, container control.
- **SSH** (`lib/ssh.py`) — paramiko on port 2222. Used for git/deploy operations, docker compose, file management, and as fallback when HTTP API methods are missing or broken in Container Manager 24.x.

## Private GitHub Repos

### Recommended: GHCR method (no deploy keys needed)

Build your image in CI and push to `ghcr.io`. Your `compose.yml` on the NAS references the registry image directly — no source code on the NAS, no SSH keys required.

```yaml
# compose.yml on the NAS (place it manually or via edit-env)
services:
  app:
    image: ghcr.io/owner/repo:latest
    env_file: .env
```

```bash
# Authenticate Docker to GHCR once (token piped via stdin — never in shell history)
# Add "ghcr": {"username": "...", "token": "ghp_..."} to config.json, then:
python skills/synology.py ghcr-login
# Or pass inline: python skills/synology.py ghcr-login --username USER --token TOKEN

# Pull latest image and restart
python skills/synology.py deploy /volume1/docker/repo --update
```

### Alternative: Git clone method (SSH deploy keys)

Use this when you need source code on the NAS (e.g. building images locally).

```bash
# One-time NAS setup (generates the shared key, run once)
python skills/synology.py setup-deploy-key

# Per-repo: generate a per-repo NAS key, add SSH Host alias, register on GitHub
# GitHub requires unique deploy keys per repo — this handles all of it automatically
python skills/synology.py add-deploy-key owner/repo

# Deploy using the per-repo SSH host alias printed by add-deploy-key
python skills/synology.py deploy git@github-repo:owner/repo.git /volume1/docker/repo

# Update later
python skills/synology.py deploy /volume1/docker/repo --update
```

**Per-repo key strategy:** GitHub does not allow the same public key as a deploy key on more than one repo. `add-deploy-key` generates `~/.ssh/github_deploy_<slug>` key pairs on the NAS and adds a `Host github-<slug>` alias to `~/.ssh/config` so git automatically routes to the right key. The clone URL uses this alias (e.g. `git@github-claude-enphase:aldarondo/claude-enphase.git`).

## Testing

```bash
# Unit tests (no NAS required)
python tests/test_unit.py

# HTTP API integration tests (live NAS)
python tests/integration.py

# SSH integration tests (live NAS)
python tests/test_ssh_integration.py
```

Current status: **29/29 unit** · **20/20 HTTP integration** · **23/23 SSH integration**

## NordVPN Watchdog (`scripts/vpn-watchdog.sh`)

The NAS runs NordVPN with `redirect-gateway=yes`, so **all** outbound traffic goes through the tun device. When that tunnel dies in a way Synology's state tracker doesn't notice, everything outbound breaks at once — DNS, `ghcr.io` pulls, the cloudflared tunnel (so all CI deploys), and every MCP integration. `synovpnc get_conn` is not a reliable signal: it has reported both "connected" for a dead tunnel and "No connection!!" while a dead interface still held the default route.

The watchdog runs from `/etc/crontab` every 10 minutes and escalates: healthy → reconnect on the current config → repoint at a live NordVPN server via their recommendations API → restore direct LAN internet, verify it, and email an alert.

**Install / update** — syntax-checks, uploads, registers the cron entry, and reloads `crond`:

```bash
bash scripts/install-vpn-watchdog.sh
```

The cron line it writes (fields must be **real tabs** — verify with `cat -A`, expect `^I`):

```
*/10	*	*	*	*	root	/usr/local/bin/vpn-watchdog.sh
```

Reload is `/usr/syno/bin/synosystemctl restart crond` — `synoservicectl` does not exist on this DSM, and the process is `synocrond`.

**Operational notes:**

- Logs to `/var/log/vpn-watchdog.log`; consecutive-failure count in `/var/lib/vpn-watchdog/`.
- Alerts by POSTing to `brian-email` on `127.0.0.1:8768` after 3 consecutive failures (~30 min), then roughly every 3 hours.
- A **group hostname** (`us.nordvpn.com`) cannot be used — `synovpnc` resolves `remote=` to a single IP itself and rejects multi-A hostnames with `SetServerIP() failed`. Only single-A server hostnames work.
- The server address lives in **three** places and all must change together or TLS fails on a CN mismatch: `ovpnclient.conf` `remote=`, `client_<id>` `remote <host> 1194`, and `client_<id>` `verify-x509-name CN=<host>`.
- Plain `synovpnc reconnect` reports "done" and no-ops. Use `kill_client` + recreate `vpnc_connecting` + `connect --id=<id>`.
- `synovpnc` is not on a non-login shell's PATH — always use `/usr/syno/bin/synovpnc`.

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `config.json not found` | Missing config file | Copy `config.example.json` → `config.json` and fill in values |
| `config.json is missing required keys` | Incomplete config | Add `host`, `username`, `password` to config.json |
| `Auth failed (code 400)` | Wrong credentials or DSM version mismatch | Verify username/password in DSM > Control Panel > User |
| `Auth failed (code 403)` | Account locked or 2FA enabled | Disable 2FA for the API user in DSM |
| `ConnectionRefusedError` on HTTP | Wrong port or firewall | Use port 5000 for HTTP, 5001 for HTTPS; check DSM firewall |
| `No 'ssh' block in config.json` | Missing SSH config | Add the `"ssh"` block as shown in Configuration above |
| SSH `Authentication failed` | Wrong SSH credentials | Verify SSH username/password; ensure SSH is enabled in DSM Terminal & SNMP |
| `docker logs` shows API error 114 | Compose container — HTTP API doesn't support it | Normal: auto-falls back to SSH |
| `docker compose up` hangs at 120s | PTY timeout on large image pull | Run `docker compose pull` first, then `up` |
| `No docker-compose.yml found` | Wrong path or filename | Use `file list <path>` to verify; DSM accepts both `compose.yml` and `docker-compose.yml` |
| `git clone` fails with `Permission denied (publickey)` | Deploy key not registered | Run `synology add-deploy-key owner/repo` first |
| SSL warnings in output | `verify_ssl: false` in config (default for self-signed certs) | Expected — set `verify_ssl: true` if your NAS has a valid cert |

## Known Limitations

| Issue | Status |
|---|---|
| `docker compose logs` truncates at 120s | PTY timeout — use `docker logs` for single containers |
| Premium/hardware packages may not install via API | Use DSM UI |

## Tested Against

DS916+, DSM 7.2.2, Container Manager 24.x

---
**Publisher:** Xity Software, LLC
