# udm-amp-runner

Runs an [Amp](https://ampcode.com) runner directly on a UniFi Dream Machine (built for the UDM Pro Max on UniFi OS 6), so agents get root access to the gateway to inspect and optimise the network. Everything lives under `/data/amp-runner`; the layout and lifecycle follow [tailscale-unifi](https://github.com/SierraSoftworks/tailscale-unifi).

## Security model

- Amp connects outbound to Amp's service; the runner opens no ports.
- Credentials live in `/data/amp-runner/credentials` (root only, `0700` directory, `0600` files). `manage.sh credential set` reads them from stdin, so they never appear in shell history or process arguments.
- At start, `run.sh` writes the Amp token to Amp's private profile (`home/.local/share/amp/secrets.json`) and unsets every credential variable, so agent shell commands do not inherit the Amp token or UniFi credentials.
- The `udm-*` helpers read UniFi credentials from files and pass them to curl through header files and stdin, never on its command line.
- The runner remains a trusted root process, not a sandbox: an agent can still read the credential files. The default `AGENTS.md` tells agents not to, and not to change network, firewall, WAN, Tailscale, or SSH configuration without an explicit request.
- Remote-control terminal access is off by default (`AMP_REMOTE_CONTROL_TERMINAL` in `amp-runner-env`).

## Resource limits

`amp-runner.service` covers the runner and every command its agents start: `MemoryHigh=1G`, `MemoryMax=1536M`, `MemorySwapMax=512M`, `CPUWeight=20`, `IOWeight=20`, `Nice=10`, best-effort I/O priority 7, and `TasksMax=512`. `OOMScoreAdjust=800` makes the runner the first choice of the kernel OOM killer and earlyoom, and `OOMPolicy=continue` lets an agent command die without taking the runner down. Protect, routing, and the UniFi apps win. There is no CPU cap: the UDM Pro Max kernel (4.19, built without `CONFIG_CFS_BANDWIDTH`) cannot enforce `CPUQuota`, so the runner gets little CPU whenever the UniFi services want it, but can use idle cores.

## Persistence

The Amp CLI, settings, credentials, and helpers are on `/data` (`/ssd1/.data`), which reboots and firmware updates keep. `manage.sh` copies `amp-runner.service` into `/etc/systemd/system` as a regular file rather than a symlink into `/data`: `/etc` is on the persistent overlay root, so systemd can read the unit before `/ssd1` is mounted (`RequiresMountsFor=/data/amp-runner` then waits for it). Firmware updates wipe apt-installed packages under `/usr`, but this runner installs none. On devices that run `/data/on_boot.d` scripts, `20-amp-runner.sh` also repairs and starts the unit at boot.

## Install

On the gateway, as root:

```sh
curl -fsSL https://raw.githubusercontent.com/lox/udm-amp-runner/main/install.sh | sh
```

This installs the latest [release](https://github.com/lox/udm-amp-runner/releases). Pass a tag (`sh -s v0.1.0`), a package URL, or a local `udm-amp-runner.tgz` path to install another one. Running it again upgrades in place: it keeps your `amp-runner-env`, appends settings that new releases add, and restarts the runner.

To install an unreleased checkout from a machine that can SSH to the gateway:

```sh
host=root@wandi-gateway.taildb452.ts.net
build/package.sh && ssh "$host" 'cat > /tmp/udm-amp-runner.tgz' < dist/udm-amp-runner.tgz && ssh "$host" 'sh -s /tmp/udm-amp-runner.tgz' < install.sh
```

Then, on the gateway, set the credentials and start the runner:

```sh
/data/amp-runner/manage.sh credential set amp-api-key      # Amp access token
/data/amp-runner/manage.sh credential set unifi-api-key    # UniFi Network > Settings > Control Plane > Integrations
/data/amp-runner/manage.sh credential set unifi-username   # a local admin, for legacy endpoints
/data/amp-runner/manage.sh credential set unifi-password
/data/amp-runner/manage.sh start
```

The runner appears in Amp as `wandi-gateway` (`RUNNER_ID`) and starts threads in `/data/amp-runner/workspace`, where it installs the default [`AGENTS.md`](package/runner-AGENTS.md) on first start. The runner installs the Amp CLI on first start with Amp's official installer, confined to `/data/amp-runner/home`.

## manage.sh

| Command | Effect |
| --- | --- |
| `status` | Unit state, memory use and limits, Amp CLI version, which credentials are set |
| `install` | Install the unit and boot hook and start the runner, unless it is already running |
| `install!` | Reinstall the unit and boot hook, then restart the runner |
| `update` | Update the Amp CLI and restart the runner |
| `uninstall` | Stop the runner and remove the unit and boot hook; keeps `/data/amp-runner` |
| `start`, `stop`, `restart` | Control `amp-runner.service` |
| `credential set <name>`, `credential list` | Manage `amp-api-key`, `unifi-api-key`, `unifi-username`, `unifi-password` |

## Helpers for agents

| Helper | Effect |
| --- | --- |
| `udm-info` | JSON report: model, firmware, kernel, uptime, load, memory, `/data` disk, UniFi service states, top memory users, Network application info |
| `udm-api PATH` | Official Network API under `/proxy/network/integration` with the API key, such as `udm-api /v1/sites` |
| `udm-api --legacy PATH` | Internal API as the local admin, such as `udm-api --legacy /proxy/network/api/s/default/stat/health`; the session is cached in `/run/amp-runner` |
| `udm-backup [create\|list]` | Save a Network backup (`.unf`) to `/data/amp-runner/backups`, keeping `BACKUP_KEEP`; list those and UniFi's autobackups |
| `udm-restart <unifi\|unifi-core\|unifi-protect> --confirm` | Restart one UniFi application |

`udm-api` refuses any method other than GET without `--confirm`, and `udm-restart` refuses without `--confirm`. Neither can restart or reconfigure routing, Tailscale, or SSH services.

## Releases

Push a tag such as `v0.1.0` (the Buildkite pipeline needs **Build tags** turned on in its GitHub settings). Buildkite runs the tests, builds `udm-amp-runner.tgz`, and publishes it with `install.sh` as a GitHub release.

## Tests

`tests/run.sh` runs shellcheck and lifecycle and guard checks in a sandbox with a stub `systemctl`. It needs bash, jq, and shellcheck, and runs on macOS or Linux.
