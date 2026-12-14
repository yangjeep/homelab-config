# Immich public tunnel

Publishes the TrueNAS Immich app at `https://immich.yangjeep.net` without giving
the connector the lab network.

```
Internet → Cloudflare → tun-immich → cloudflared-immich (pi4, DMZ 10.25.254.215)
                                       │ UniFi: allow 10.25.254.215 → 192.168.253.100:30041/tcp only
                                       ▼
                                ix-immich-server-1 (TrueNAS)
```

- Portainer Git stack `cloudflared-immich` (`refs/heads/main`, `immich-tunnel/docker-compose.yml`), env `CFD_TOKEN` from tunnel `tun-immich`.
- Tunnel routes (both → `http://192.168.253.100:30041`):
  - `immich.yangjeep.net`: people. Behind Cloudflare Access app `immich` (allow-emails policy, no bypass), since Immich itself has no 2FA (3.4.2 hard-disables passkeys, no TOTP).
  - `immich-api.yangjeep.net`: TREK only. No Access; a yangjeep.net WAF custom rule
    `immich-api: only TREK key on /api/*` blocks anything that is not GET/POST on `/api/*`
    with `x-api-key` equal to TREK's Immich key (read-only key `trek-readonly`). Rotate the key in
    Immich and the WAF rule together.
- UniFi firewall: one DMZ → lab allow rule for the address/port above; every other DMZ → lab flow stays blocked.
- LAN and Tailscale clients keep resolving `immich.yangjeep.net` to Caddy (.239) through the UDM local record; only public DNS points at Cloudflare.
- Cloudflare's free plan caps request bodies at 100 MB, so large mobile video backups should use the LAN/Tailscale URL.
