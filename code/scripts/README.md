# Operational Scripts

Helper scripts for reproducing and verifying the local CityMap environment consistently (especially after a machine restart or code/Helm change).

## Scripts

### `reproduce.sh` (`make reproduce`)
Rebuilds the entire local environment cleanly from scratch:
1. Deletes any previous `citymap` k3d cluster and clears stale local Terraform state.
2. Runs `make cluster`, `make deploy` (CityMap + Prometheus/Grafana), and `make seed`.
3. Waits for all pods in `citymap` and `monitoring` to become `Ready` and prints local URLs.

```bash
cd code

# Clean rebuild from scratch
make reproduce
# or: ./scripts/reproduce.sh

# Fast resume after a PC reboot (keeps existing k3d cluster, PVC, and seed data)
./scripts/reproduce.sh --resume
```

### `verify.sh` (`make verify`)
Runs an automated end-to-end health check across the application and observability stack:
- **A. Pods & core endpoints:** Verifies `citymap` & `monitoring` pods, seeded API routes, partner API, Martin tile catalog, and confirms `/api/metrics` returns `HTTP 404` (metrics port `9091` is not exposed publicly).
- **B. Alert rule validation:** Runs `promtool check rules /etc/prometheus/citymap-alerts.yaml` inside the Prometheus pod.
- **C. Prometheus checks:** Confirms all 6 scrape targets are `up`, all 5 alert rules are loaded and healthy (`ok`), and all 12 dashboard PromQL queries return live series.
- **D. Grafana checks:** Confirms Grafana health, provisioned `Prometheus` datasource, `CityMap Reliability Overview` dashboard (10 panels), and a live Grafana → Prometheus proxy query.

```bash
cd code

# Full verification (waits 18s after sample requests for a fresh Prometheus scrape)
make verify

# Fast check without the 18s scrape wait
./scripts/verify.sh

# Disable ANSI colors (useful when piping to a log file)
NO_COLOR=1 ./scripts/verify.sh
```
