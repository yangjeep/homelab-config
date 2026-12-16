# homelab-config

Reusable Docker Compose examples and configuration files for common homelab services.

Stacks on the Raspberry Pi (`pi4`):

| Stack | Managed by | Notes |
| --- | --- | --- |
| [uptimekuma](uptimekuma/) | Portainer stack | Status page + watchdog, Cloudflare Tunnel via DMZ |
| [beszel](beszel/) | Portainer stack | Host/container metrics, Cloudflare Tunnel via DMZ |
| [homepage](homepage/) | Portainer stack | Dashboard; config mounted from this repo's checkout on the Pi |
| [trek](trek/) | Portainer stack | Trip planner at trek.yangjeep.net, Cloudflare Tunnel via DMZ; nightly SQLite snapshot pulled by TrueNAS |
| [immich-tunnel](immich-tunnel/) | Portainer stack | cloudflared only: publishes TrueNAS Immich at immich.yangjeep.net from the DMZ, one UniFi pinhole to .100:30041 |
| [portainer](portainer/) | `docker compose` in `~/homelab-config/portainer` | HTTPS UI on 9443 only |
| [grafana-pdc](grafana-pdc/) | `docker compose` in `~/homelab-config/grafana-pdc` | Grafana Cloud PDC agent; needs `.env` from `.env.example` |

On the Proxmox host (`pve-ec200a`): [nut](nut/) resets the UPS's USB interface when NUT can no longer read it.

See [NETWORKING.md](NETWORKING.md) for the Cloudflare Tunnel / DMZ isolation model and verification steps.

Feel free to copy, adapt, and use any stack here for your own setup. Secrets and runtime data are excluded.
