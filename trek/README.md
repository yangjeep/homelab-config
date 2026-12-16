# TREK

Trip planner, public at `https://trek.yangjeep.net` through its own Cloudflare
Tunnel connector on the DMZ (see [../NETWORKING.md](../NETWORKING.md)).

## Deploy (Portainer on pi4)

1. Create the host dirs once: `mkdir -p /home/yangjeep/data/trek/{data,uploads,snapshot}` (owned by `yangjeep`, uid 1000).
2. Create a Portainer stack with build method **Repository**
   (`https://github.com/yangjeep/homelab-config`, ref `refs/heads/main`, compose path
   `trek/docker-compose.yml`), with the variables from `.env.example`:
   - `CFD_TOKEN`: token of the `trek` tunnel (Cloudflare dashboard → Networking → Tunnels).
   - `TREK_ADMIN_EMAIL` / `TREK_ADMIN_PASSWORD`: only read on first start to create the admin.
3. Add the tunnel's public hostname `trek.yangjeep.net` → `http://172.31.3.10:3000` only after the admin account exists.

## Backup

SQLite must not sit on NFS, so data stays on the Pi's SSD and is copied out nightly:

Times: the Pi runs on US Eastern, TrueNAS on US Pacific.

1. 01:30 ET (Pi): `trek-snapshot.timer` runs `trek-snapshot.sh`, which writes a consistent
   `sqlite3 .backup` of `data/travel.db` to `snapshot/travel.db` and checks it with `PRAGMA integrity_check`.
2. 02:00 PT (TrueNAS, 05:00 ET): an Rsync Task (SSH, PULL) copies `/home/yangjeep/data/trek/` to
   `/mnt/main/data-apps/trek/`, skipping the live `data/travel.db*` files. The NAS key is
   locked down on the Pi with `rrsync -ro` and `from="192.168.253.100"`.
3. From there the `main` snapshots and the data-apps S3 task cover it.

Install the snapshot units on the Pi:

```bash
sudo apt-get install -y sqlite3
sudo install -m 0755 trek/backup/trek-snapshot.sh /usr/local/bin/trek-snapshot.sh
sudo install -m 0644 trek/backup/trek-snapshot.service trek/backup/trek-snapshot.timer /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now trek-snapshot.timer
```

Restore: stop the stack, copy `snapshot/travel.db` to `data/travel.db` (delete any
`travel.db-wal` / `travel.db-shm`), copy `uploads/`, start the stack.
