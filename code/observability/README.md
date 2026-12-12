# CityMap Self-Hosted Observability

CityMap uses a 100% open-source, self-hosted observability stack (Prometheus + Grafana) with **no external SaaS dependencies**, in compliance with [docs/CONSTRAINTS.md](../docs/CONSTRAINTS.md).

## How It Works

```text
  citymap-api (:9091/metrics)      ──┐
  postgis + postgres-exporter (:9187) ├──► Prometheus (monitoring ns) ──► Grafana (monitoring ns)
  redis   + redis-exporter    (:9121) │        │
  ingress-nginx               (:10254)┘        └── evaluates citymap-alerts.yaml every 15s
```

- **Metrics isolation:** The API exposes Prometheus metrics on an internal-only port (`9091`), not on the public port (`3000`). Calling `http://localhost:8080/api/metrics` returns `404` so internal metrics are never leaked to the internet.
- **No PII in metrics:** Route labels are normalized (e.g., `/layers/:id/summary`, `/search/address`) with all query strings stripped so personal data like searched addresses never enters Prometheus.
- **No external telemetry:** Grafana analytics reporting and update checks are disabled (`GF_ANALYTICS_REPORTING_ENABLED=false`).
- **Everything as code:** Deployed automatically by `make deploy` via [deploy/terraform/local/main.tf](../deploy/terraform/local/main.tf) and [deploy/helm/observability](../deploy/helm/observability).

---

## Local URLs

| Page | URL | What to look for |
|---|---|---|
| **Grafana Dashboard** | `http://localhost:8080/grafana/` | Opens directly on **CityMap Reliability Overview** (no login needed locally). |
| **Prometheus UI** | `http://localhost:8080/prometheus` | Run ad-hoc PromQL queries. |
| **Scrape Targets** | `http://localhost:8080/prometheus/targets` | All 6 targets (`api` ×2, `postgis`, `redis`, `ingress-nginx`, `prometheus`) should be green **UP**. |
| **Alert Rules** | `http://localhost:8080/prometheus/alerts` | All 5 alert rules loaded with no evaluation errors. |

---

## Grafana Dashboard Guide (`dashboards/citymap-overview.json`)

The auto-provisioned **CityMap Reliability Overview** dashboard has 10 panels grouped from user impact down to infrastructure saturation:

1. **API Request Rate by Route (req/s)** — Total traffic hitting each API endpoint.
2. **API Non-2xx Responses by Route & Status (req/s)** — Any `4xx` / `5xx` errors (including `429` partner rate-limit rejections, measured *before* `express-rate-limit` short-circuits).
3. **API Latency p95 by Route** — 95th-percentile response time per endpoint. Spikes on `/features/at`, `/layers/:id/summary`, or `/layers/:id/geojson` point directly to slow queries or blocking work.
4. **Node.js Event Loop Lag p99 & Max (by Pod)** — Measures how long the single-threaded Node.js event loop is frozen by synchronous CPU work (e.g., heavy JS geometry simplification).
5. **Ingress Total Request Rate & Active Connections** — Overall traffic and open connections entering the cluster through `ingress-nginx` (covers both `/api` and `/tiles`).
6. **Partner API Status Breakdown (200 vs 429)** — Compares successful partner calls against rate-limited (`429`) rejections.
7. **PostgreSQL Connections vs `max_connections`** — Live database connections by state (`active`, `idle`, etc.) plotted against Postgres's hard ceiling (`100` locally).
8. **API PG Pool & DB Query p95 Latency** — Node `pg.Pool` counts (`total`, `idle`, `waiting` clients) alongside SQL query latency. Any non-zero `waiting` count means API pods are queuing for DB connections.
9. **API Process Resident Memory (RSS) & Heap Used** — Tracks per-pod memory against the `1 GiB` container limit; a steady upward slope indicates a memory leak.
10. **Redis Cache Operations (Hit / Miss / Error)** — Cache effectiveness per key namespace (`features`, `layer_summary`, `announcements`).

---

## Alert Rules (`alerts/citymap-alerts.yaml`)

We intentionally keep **5 non-overlapping rules** focused on user-facing symptoms and imminent outages (rather than noisy low-level causes that belong on dashboards):

| Alert | Severity | Fires When | Why It Matters / First Step |
|---|---|---|---|
| `CityMapHigh5xxErrorRate` | `critical` (page) | 5xx ratio > 1% for 2m (with >1 req/s) | Direct user outage. Check API logs, PostGIS health, and recent deploys. |
| `CityMapPostgresConnectionExhaustion` | `critical` (page) | Connections > 80% of `max_connections` for 2m | Leading indicator of imminent full outage before Postgres rejects new clients. Check HPA replica count × `DB_POOL_MAX` and slow queries. |
| `CityMapDependencyDown` | `critical` (page) | `pg_up == 0` or `redis_up == 0` for 1m | Catches hard datastore failures even during low overnight traffic. Check pod status/logs in `citymap` namespace. |
| `CityMapHighLatencyP95` | `warning` | Non-export API route p95 > 500ms for 3m | Direct user experience degradation. Check Grafana Panels 3, 4 (event loop), 8 (DB query latency), and 10 (cache misses). |
| `CityMapPartnerRateLimitSpike` | `warning` | Partner `/partner/v1/features` 429 ratio > 5% for 2m | Invisible to 5xx/latency alerts (fast 4xx responses), yet breaks the 1,000 req/min per-partner SLA. Verify per-partner rate-limit keying vs. abusive traffic. |

---

## Updating & Validating

After editing `alerts/citymap-alerts.yaml` or `dashboards/citymap-overview.json`:

```bash
cd code
terraform -chdir=deploy/terraform/local apply -input=false -auto-approve
make verify
```

`make verify` runs `promtool check rules` inside Prometheus, checks that all scrape targets are `UP`, asserts all PromQL queries return live data, and verifies Grafana provisioning end-to-end.
