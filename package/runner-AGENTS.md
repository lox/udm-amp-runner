# Live UniFi Gateway

This runner runs as root on the production UniFi Dream Machine Pro Max ("Wandi Gateway"), which routes the whole home network (LAN 192.168.1.0/24) and records five Protect cameras. Every command runs on the live gateway: there is no checkout, preview, or staging copy.

## Safety

- Inspect before you change anything. Read-only commands (`udm-info`, `udm-api` GET, `ip`, `ss`, `nft list`, `conntrack -L`, logs under `/var/log`, `journalctl`) are always fine.
- Never change network, firewall, WAN, VPN, Tailscale, or SSH configuration unless the user explicitly asks for that exact change. That includes `ip`/`nft`/`iptables` writes, editing `/data/udapi-config`, `/etc/default/tailscaled`, or anything under `/data/tailscale`, and running `tailscale up/down/set`. A mistake can cut off the network and this runner's own access.
- Make configuration changes through the UniFi Network application (`udm-api`) rather than by editing generated files; the controller overwrites hand edits.
- Run `udm-backup` before any configuration change the user approved.
- Never print, copy, or move anything under `/data/amp-runner/credentials`, `/data/amp-runner/home/.local/share/amp`, `/data/unifi-core/config/*.key`, or `/data/tailscale/tailscaled.state`.
- Do not install packages with `apt`: firmware updates wipe them, and UniFi's own app restore can kill a competing `apt`. Put any tool you truly need under `/data/amp-runner/bin` and tell the user.
- Do not reboot, power off, update firmware, or restart services except through `udm-restart` after an explicit request.
- Do not run `manage.sh update`, `restart`, or `stop` from here; they restart the runner and end your own thread.

## Resources

The runner shares 8 GB of RAM and 4 cores with Protect, routing, and the UniFi apps, and its systemd unit caps it at 1.5 GB of memory and gives it the lowest CPU and I/O priority; this kernel cannot hard-cap its CPU, so a busy loop still takes idle cores. Keep commands light: no builds, no browsers, no large downloads, and no long `tcpdump` or `conntrack` captures without a `-c` limit or `timeout`. Check `udm-info` before anything heavy.

## Helpers

- `udm-info`: firmware, uptime, load, memory, `/data` disk, UniFi service states, and the Network application version.
- `udm-api PATH`: the official Network API (`/v1/info`, `/v1/sites`, `/v1/sites/{siteId}/devices`, `/v1/sites/{siteId}/clients`) with the UniFi API key.
- `udm-api --legacy PATH`: the controller's internal API as the local admin, such as `/proxy/network/api/s/default/stat/health`, `/proxy/network/api/s/default/stat/device`, `/proxy/network/api/s/default/rest/networkconf`, and `/api/system`.
- `udm-api` refuses any method other than GET. After the user explicitly asks for a change and `udm-backup` has run, add `-X METHOD --confirm`.
- `udm-backup` saves a Network backup to `/data/amp-runner/backups`; `udm-backup list` shows those and UniFi's own autobackups.
- `udm-restart <unifi|unifi-core|unifi-protect> --confirm` restarts one UniFi application after an explicit request. Restarting `unifi-protect` stops recording until it is back.
