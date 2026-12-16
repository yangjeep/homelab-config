# Observability (cloud): Grafana Cloud + UptimeRobot

Cloud watches the homelab from outside and holds a copy of the key metrics. Local
Grafana stays the pager for in-house services. Each failure should page once.

## Roles

| Layer | Owns | Does not |
|---|---|---|
| Grafana Cloud (`yangjeep.grafana.net`, stack 1138088, ca-east-0) | "Home unreachable" paging, dead-man on federated metrics, LeaseLab alerts, external-view dashboard | Paging for services local Grafana already probes |
| UptimeRobot (Free) | Second-opinion HTTP checks on public endpoints, email + app push | Webhooks (Free has none), heartbeat |
| Alloy (new LXC on PVE) | Federate an allowlist from Prometheus `.216` and remote_write to cloud | Scraping exporters directly |

## Inventory (2026-11-11, read-only)

- Cloud `Homelab · 总览` (`homelab-overview-cloud`) queries local Prometheus live through PDC
  (`homelab-prometheus-pdc`). It goes dark when home is down.
- Cloud Prometheus holds only 32 series: nothing from home is remote-written yet.
- All cloud routes end at `hermes-alerts.yangjeep.net`. Hermes is `192.168.253.236` at home,
  behind Cloudflare. A whole-home outage cannot reach it, so home-down alerts need an
  out-of-band receiver.
- Out-of-band receiver: Grafana native **Telegram** contact point `homelab-oob-telegram`
  (decided 2026-11-11). The user enters the bot token and chat id in the Grafana UI, and scripts
  never carry them. Only critical "home unreachable" and dead-man alerts route there.
- Synthetics: no checks. Remote-write endpoint user `1993226`; push URL
  `https://prometheus-prod-32-prod-ca-east-0.grafana.net/api/prom/push`.
- UptimeRobot: Kuma HTTPS ingress, LeaseLab www / storefront / ops / production app,
  `manage.rentwithalda` paused.
- Local Grafana `.228` (13.3): Prometheus, Loki and InfluxDB only. No Infinity plugin, no LeaseLab.

## Applied (2026-11-11)

- Synthetics: job `homelab-ingress`, checks `https://kuma-home.yangjeep.net/` (200/302) and
  `https://hermes-alerts.yangjeep.net/health` (200). Probes Montreal and NorthVirginia, every 2 min
  (about 86k executions a month, under the Free 100k).
- [`grafana-cloud.js`](grafana-cloud.js) (paste into the console on the cloud origin; it is idempotent):
  - Rules `hl-cloud-federate-deadman` and `hl-cloud-home-unreachable` in folder `homelab-cloud`, all
    labelled `oob=true`.
  - A first-position policy route `oob=true` sends those alerts to `homelab-oob-telegram`
    (Telegram bot `@yangjeep_uptime_kuma_bot`, created 2026-11-11; the user entered the token in the UI).
  - Dashboard `homelab-external-cloud` reads only `grafanacloud-prom`.
- Alloy LXC 918 `alloy` (192.168.253.206) runs with token `alloy-lxc-918` (policy `homelab-alloy-write`).
  The token lives in 1Password as "Grafana Cloud API key - Alloy" and is piped into
  `/etc/default/alloy` as `GC_PROM_TOKEN` with `op read`. Cloud receives 133 series; `up{job="prometheus"}` is 1.

Finding (deferred: Hermes has its own patrol; its Synthetics check is disabled, not deleted): from the internet, `hermes-alerts.yangjeep.net` times out after TLS, and
`immich.yangjeep.net` returns 530. Local blackbox probes stay green because they use LAN
addresses. Cloud alerts routed to Hermes may not be delivered until the tunnel ingress is fixed.

Tests: `node --test observability/cloud/grafana-cloud.test.js`

## LeaseLab on local Grafana

Applied 2026-11-11 from [`../leaselab-local/`](../leaselab-local/). Four boards are exported from cloud with
uids unchanged (`leaselab-cloudflare-workers`, `leaselab-production`, `leaselab-preview`,
`leaselab-prod`) and file-provisioned into folder `LeaseLab` on `.228`. The Infinity plugin is
installed with `grafana cli`. The single datasource `leaselab-cloudflare-newacct` reads its bearer
token from `/etc/grafana/secrets/leaselab-cf-token`, which Grafana reads only at start. The token is
the leaselab account token `grafana-leaselab-analytics-ro` (analytics read), stored in 1Password as
`grafana-leaselab-analytics-ro`. It was replaced on 2026-12-16 because the old one had been deleted
in Cloudflare; the new one returns Workers data. Cloud was set up with the old token, so check and
update its copy separately.
Search Console (`leaselab-gsc`, `leaselab-seo`) stays cloud-only. Cloud keeps the
LeaseLab alerts; local is dashboards only.

Deploy: copy `provisioning/*/leaselab.yml` into `/etc/grafana/provisioning/` and `dashboards/*.json`
into `/var/lib/grafana/dashboards/leaselab/` on LXC 910, then restart `grafana-server`.

Hermes reads cloud Grafana through `endpoints.grafana_cloud` in `/etc/homelab-mcp/settings.json`.
It uses the token of service account `homelab-hermes-cloud-reader` (Viewer), which lives in
1Password as "Grafana Cloud hermes-cloud-reader". It was replaced on 2026-11-11 because the old
token returned 401.

## Alloy LXC

No Alloy script exists in community-scripts/ProxmoxVE. Use `ct/debian.sh`, then install `alloy`
from the Grafana apt repo, so the community `update-lxcs` tool upgrades it with everything else.
Config: [`alloy/config.alloy`](alloy/config.alloy).

## OpenRouter dashboard

Generate the importable dashboard with:

```sh
jq -n -f openrouter-dashboard.jq > openrouter-dashboard.json
```

Replace `${DS_TEMPO}` with the actual existing Cloud Tempo datasource UID at deployment. Credentials are never part of the dashboard.

The dashboard counts only native `LLM Generation` spans. Child provider attempts must not be added to request, token, or cost totals. Application identity comes from `span.trace.metadata.openrouter.api_key_name`; serving provider comes from `span.trace.metadata.openrouter.provider_name`, not the model vendor in `gen_ai.provider.name`.

Native TraceQL metrics avoids a polling exporter and a second copy of inference data. Queries are bounded by a default 24-hour window, five-minute steps, and five-minute refresh. Percentiles are approximate Tempo estimates. First-token float quantiles returned no series on this tenant; the dashboard uses an honestly labeled mean for that field.

The stat reducer explicitly selects the five configured application names. The live Tempo datasource returned exemplar frames even when requested with `exemplars: 0`; their numeric `Value` fields must never contribute to request/cost/token totals. Zero-based provider-attempt indices greater than zero count additional attempts.

Latency queries filter positive values after aggregation: this tenant fills idle quantile intervals with zero, which would otherwise display a false zero-latency reading. Usage counters have neutral colors rather than Grafana's default numeric alert thresholds.

Additional provider attempts are distinct from affected requests and from application-level cross-model fallback. The latter can be validated using an isolated Hermes invocation and its actual GLM response trace, but a GLM trace by itself does not establish why the application selected it.

Privacy Mode is OFF under the user's explicit override. OpenRouter's separate Input/Output Logging remains OFF. Raw contents may reach Cloud Tempo and are excluded from repository artifacts and operational reports. The earlier metadata-only byte estimate is not a valid forecast for full-content trace ingestion; measure actual Cloud usage before changing sampling or retention.

## Cloudflare Workers in cloud

Generate the importable dashboard with:

```sh
jq -n --rawfile graphql cloudflare-workers.graphql -f cloudflare-dashboard.jq > cloudflare-dashboard.json
```

The LeaseLab Workers run in the `leaselab` Cloudflare account (`cb18…`), read through datasource `leaselab-cloudflare-newacct`. The older `leaselab-cloudflare` datasource pointed at another account. The two boards here match the cloud exports in [`../leaselab-local/`](../leaselab-local/), which local Grafana uses.

`cloudflare-workers.graphql` is a bounded native Workers Analytics query for the six discovered LeaseLab Workers. `cloudflare-datasource.json` is the nonsecret Infinity datasource definition. Inject its account-scoped Analytics Read token into the datasource's protected bearer-token field at deployment. Preserve the allowed-host restriction.

This path queries existing analytics rather than ingesting full access logs. CPU quantiles are CPU time, not request wall duration. Free website zones do not satisfy the official zone integration's Pro-or-better prerequisite; that does not prevent the separate Workers Analytics path.

`leaselab-production-dashboard.json` is the production entry point. It filters the same real Workers query to production and links to the three existing Vercel project views. It explicitly marks Vercel telemetry as unavailable until its dedicated credential and native datasource are connected; it does not present static deployment facts as live health.

## Business alerts and lifecycle

`business-alert-rules.json` contains three native warning rules: at least three root OpenRouter errors in 15 minutes, Hermes estimated spend above USD 0.25 in one hour, and at least five production Worker errors in 15 minutes, each sustained for five minutes. These are explicit initial operational thresholds, not learned baselines. Idle/no-data windows remain OK; datasource failures remain Error. Apps Script rules live in the adjacent collector directory. Contact points and severity routing belong to the separate Hermes integration.

Deployment is complete only after live datasource health/query and rendered-dashboard checks. Source files alone are not a pass. Safe query results and deployment receipts belong in the task's evidence directory, not raw API responses containing credentials or content.

Cloud write policy `homelab-alloy-write` has only `metrics:write` and `logs:write`. Its 90-day token must be renewed before expiry. Existing Alloy handles the Apps Script forwarding configuration maintained beside its collector. No token value is tracked here.
