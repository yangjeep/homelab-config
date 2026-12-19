# Observability (local): Grafana + Uptime Kuma

Source of truth for how the local monitoring stack is organized. Cloud monitoring is a later phase.

## Roles

| Layer | Owns | Does not |
|---|---|---|
| Prometheus + blackbox (`192.168.253.216`) | All metrics and HTTP/DNS/ICMP probes | — |
| Grafana (`192.168.253.228:3000`) | Dashboards and **the only pager** (Hermes on-call webhook) | — |
| Uptime Kuma (`pi4`, `kuma-home.yangjeep.net`) | Human-facing status, plus a **watchdog on the monitoring chain** (Prometheus, Grafana, Loki, InfluxDB) | Paging for anything Prometheus already probes |

Each failure should page once. Before this change Kuma and Grafana both paged for the same media, edge, HA, PVE and TrueNAS outages.

## Grafana layout

Live state after the 2026-11-10 run:

```
00 · Overview          Homelab · Overview (homelab-home, org home dashboard, one screen)
10 · Infrastructure    file-provisioned boards (titles owned by files) + UniFi UDM cooling
20 · Home & Services   file-provisioned boards (titles owned by files) + HA automation runs, Home · Temperature & Air
90 · Alerts            Grafana alert rules (folder uid homelab-alerts)
```

Folders 10, 20 and 90 were renamed in place; the uids are unchanged (`cfy08zmii2ubke`, `afy08zmx4zf9cb`, `homelab-alerts`).
The provisioner kept its boards in the renamed folders. If the provider config resolves folders by title,
a Grafana restart may recreate `Homelab · 基础设施` / `Homelab · 家庭与服务`. In that case, set the provider
`folder:` to the new names on `.228`.

17 boards are owned by **classic file provisioning** on the Grafana host, under
`/var/lib/grafana/dashboards/homelab/<NN - 分类>/*.json`. Grafana re-applies their title and folder
every 60s, so API moves and retitles revert. The script detects these through the
`grafana.app/managedBy` annotation and skips them, including any merge that has a file-managed source.

Target layout (`MERGES` / `KEEP` in `grafana/revamp.js`) is applied in the provisioning files:

```
00 · Overview        Homelab · Overview
10 · Subsystems      Network (WAN+UniFi+UDM) · Compute (PVE+IPMI) · Home (HA+automation+environment) · Edge · Storage · Power · Media · Radio · Automation
90 · Meta & Logs     Meta (Health+Coverage) · AI · Logs
99 · Archive         NOC, Availability, old overview
```

The new overview uses one status tile per triage component and does not hard-code signal counts.
A signal that existed in the last 24h but is gone now shows as **Unknown / stale**.
Severity order: Critical > Unknown > Warning > OK.

Merged boards are built from their sources. Each source becomes a row, and text panels are dropped.
Kept boards keep their uid, so links from Homepage and Hermes still work.

## Apply

Both scripts are idempotent. They default to a **dry run** that prints every write without making it.

1. Open Grafana as admin, open the DevTools console and paste `grafana/revamp.js`. Read the plan.
   Then run `globalThis.REVAMP_APPLY = true` and paste the script again.
2. Open Kuma, then do the same with `kuma/revamp.js`.

Order matters. The Grafana script adds `P2 · Service HTTP probe down`. That rule takes over paging before Kuma notifications are removed.

## Rollback

- **Dashboards:** the archived old overview (`homelab-overview-local`) and the archive folder were deleted on 2026-11-10. Restore them from Dashboards → Recently deleted while Grafana still retains them. Every other save is in Grafana version history.
- **Home dashboard:** Administration → Default preferences.
- **Alert rule:** delete `hl-service-probe-down`.
- **Kuma:** Kuma 2 has no backup feature. `kuma/snapshot-before-2026-11-10.json` records the previous names, parents, retries and notifications. Restore from it on each monitor's edit page.

## Tests

```bash
node --test observability/grafana/revamp.test.js observability/kuma/revamp.test.js
```

## Sense energy → InfluxDB (via Home Assistant)

Live since 2026-12-18. Sense has no local or official API. Its data reaches InfluxDB
(`192.168.253.235:8086`, v2.10.1 OSS, LXC 912 on PVE) through Home Assistant (`192.168.253.200:8123`).
There is no custom collector: HA polls about every 60s, which is enough.

```
Sense cloud → HA Sense integration → HA InfluxDB integration → bucket homeassistant on .235 → Grafana .228
```

- **Sense in HA:** config entry for monitor `276272`. Active power updates every 60s; day/week/month/year
  energy trends update every 5 min. Every device Sense infers gets `sensor.<device>_power` plus
  daily/weekly/monthly/yearly/bill energy sensors. Duplicate names get a numeric suffix
  (`sensor.dryer_power_2`).
- **Credentials:** HA's Sense config entry keeps the e-mail, the **plaintext password** and the session
  tokens in `.storage/core.config_entries`. It does not keep the 2FA code or TOTP seed, so that file alone
  cannot log in. HA backups still carry the password, so use a password unique to Sense.
- **InfluxDB side:** the existing `homeassistant` bucket (180-day retention since 2026-12-18; was 30 days. About 200k points/day, roughly 200 MB at 180 days) and `ha-writer` token. HA's
  integration is imported from `/config/homelab-influxdb.yaml` (`override_measurement: ha_state`, so
  every entity is one series in `ha_state`, tagged `entity_id`, field `value`).
- **Filter:** that file keeps its explicit `include.entities` list and adds globs, so devices that Sense
  detects later are written automatically:

  ```yaml
  include:
    entity_globs:
      - sensor.sense_276272_*     # whole-house power, L1/L2 voltage, energy trends
      - sensor.*_power            # every device's live power
      - sensor.*_power_[0-9]*     # duplicate device names
  ```

  `sensor.sense_*` is too broad: UniFi creates `sensor.sense_n237000724_rx/tx` for the monitor as a
  network client. The power globs also match a few non-Sense W sensors (smart plugs, two enabled UniFi
  PoE ports). Disabled entities emit no state, so disabled iBeacon `*_power` (dBm) sensors are not written.
  Per-device energy sensors are not written; integrate `*_power` in Flux instead.
- **Dashboard:** `Home - Sense Energy` (uid `home-sense-energy`), file-provisioned on `.228` from
  `/var/lib/grafana/dashboards/homelab/40 - Home/home-sense-energy.json`. The source of truth is
  `observability/sense/home-sense-energy.json` in this repo; copy it there with `pct push 910` after edits.
  Its plan-cost table prices hourly whole-house kWh with the 2026-11-01 RPP commodity prices; update the
  prices in the Flux when the OEB changes them (every Nov 1 and May 1).
- **Changing the filter** needs a full HA restart (`ha core restart`), not a reload. Back up the file
  first; `homelab-influxdb.yaml.bak-20261218-sense` is the pre-Sense version.
- **Renaming or merging devices in Sense:** a rename keeps the HA entity_id, so the series continues. A
  merged or deleted device's entity goes unavailable and its series stops.
- **Re-auth:** if Sense revokes the session, HA raises a re-auth repair. The owner enters the
  password and a new 2FA code there.
- **Rejected alternatives:** `luxardolabs/sense-collector` writes to InfluxDB directly, but needs the
  password **and the TOTP seed** in its env file, which defeats 2FA on that host. A custom
  `sense_energy` collector would give finer samples, but it is more code to own.

## Known gaps

- UI text is English. Exceptions: the 17 file-provisioned boards and their two folder names (owned by files on `.228`), and the triage `component` / `signal` label values (owned by the Prometheus rules on `.216`), which still show Chinese in the abnormal-signals table.

- Folder restructure and merges for the 17 file-provisioned boards are not applied. They need shell access to the Grafana host (`.228`). Steps there:
  1. Move and merge the JSON files under `/var/lib/grafana/dashboards/homelab/`.
  2. Remove NOC and Availability from the provisioned set.
  3. Copy the provisioning tree into this repo so it becomes the source of truth.
- The `homelab-triage` recording rules on `.216` are unchanged. The overview works around missing signals in queries.
- The Kuma status page `homelab` is not rebuilt yet. Regroup it in the UI after the script runs.
