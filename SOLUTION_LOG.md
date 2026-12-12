# Solution Log

> Fill this in as you work. Be honest and specific — we use it to understand how you think, not to judge your speed.

## Approach

How you planned the 3 hours and why.



## Log

| Time | What I did | Tool / AI prompt (summary) | Result | Did I accept, change, or reject the AI output? Why? |
|------|------------|----------------------------|--------|-----------------------------------------------------|
| 15:18–15:28 | Diagnosed and fixed `make deploy` timeout (`helm_release.citymap` `context deadline exceeded`). | Asked AI to inspect the repo and investigate why `make deploy` failed without modifying files. | AI checked `citymap` pods/logs in WSL and traced `citymap-martin` `CrashLoopBackOff` (`function postgis_lib_version() does not exist`) back to `citymap-postgis-0` first-boot logs: `postgis-3.so: undefined symbol: heap_datum_check` due to `code/db/Dockerfile` pinning `postgres:17.11-bookworm` while `apt-get` pulled a newer PGDG `postgresql-17-postgis-3` build. Because `initdb` had already created `pgdata` on the PVC before `001_schema.sql` failed, the restarted DB skipped initialization. Updated `code/db/Dockerfile` to `FROM postgres:17-bookworm` and recreated the cluster/PVC so schema initialization succeeded. | Accepted — root cause was verified directly from `citymap-postgis-0 --previous` logs and switching to `postgres:17-bookworm` resolved the ABI mismatch and unblocked deployment. |
| 17:10–17:35 | Designed, implemented, and debugged self-hosted observability (Phase 2): API Prometheus metrics (`prom-client` on internal port `9091`), `postgres-exporter` & `redis-exporter` sidecars, `ingress-nginx` metrics, local Prometheus + Grafana Helm chart, 10-panel dashboard as code (`citymap-overview.json`), and 5 alert rules (`citymap-alerts.yaml`, 3 critical + 2 warning). | Paired with AI to scaffold the instrumentation, Helm chart, dashboard JSON, and alert YAML, then required unit + end-to-end tests, manually tested Grafana in my browser, and reviewed the initial 7 alerts to trim redundant/cause-based rules down to 5. | 22/22 Jest tests + TS build passed, `promtool check rules` validated 5 alert rules, `/api/metrics` returned `404` publicly, 6/6 Prometheus targets UP, and 12/12 PromQL queries returned live data. I caught and debugged three issues along the way—Prometheus RE2 crash, missing `ingress-nginx` metric name, and Grafana opening an empty login/Home screen instead of our dashboard—fixing the last via `GF_DASHBOARDS_DEFAULT_HOME_DASHBOARD_PATH`. I also dropped `CityMapApiEventLoopBlocked` (cause-based, redundant with `CityMapHighLatencyP95`) and `CityMapApiMemorySaturation` (kept on dashboard) to reduce alert fatigue. | Changed four times after debugging live deploy/test failures, checking Grafana in the browser, and pruning alerts to 5 non-overlapping rules, then accepted once automated tests and UX both worked. |
| 11:12–11:58 | Rebuilt the entire local environment cleanly from scratch after a PC reboot, added repeatable operational scripts (`code/scripts/reproduce.sh`, `code/scripts/verify.sh` with ANSI color formatting) and `make reproduce` / `make verify` targets, and added `*.tfstate*` to `code/.gitignore`. | Asked AI to help turn my manual clean-rebuild and verification checklist into reusable colored scripts under `code/scripts/` and Makefile targets, then refined the color highlighting so only headers, pass/fail badges, and summaries stand out. | Ran `make verify` against the freshly rebuilt cluster: all citymap & monitoring pods Ready (`0` restarts), seeded endpoints & tiles OK, `/api/metrics` isolated (`404`), `promtool` validated 5 rules, 6/6 Prometheus targets UP, 12/12 PromQL queries non-empty, and Grafana proxy verified. | Accepted after running `make verify` end-to-end against my fresh cluster and confirming clean output and all checks passing. |

## Where AI was wrong or incomplete

Concrete examples and how you caught them.

- **Prometheus RE2 backreference in pod relabeling:** Initial `prometheus.yml` used `regex: "(.+);\\1"` to deduplicate multi-container pod ports, causing Prometheus to `CrashLoopBackOff` because Go's RE2 engine does not support backreferences. Caught via `kubectl -n monitoring logs` during deploy testing and replaced with standard `[__meta_kubernetes_pod_ip, __meta_kubernetes_pod_annotation_prometheus_io_port]` address replacement.
- **Ingress-NGINX metric name assumption:** Initial Grafana Panel 5 queried `nginx_ingress_controller_requests`, which returned `0` series against `ingress-nginx` chart `4.15.1`. Caught by asserting `series > 0` for every dashboard metric, inspected live `{job="ingress-nginx"}` metric names, and updated Panel 5 to `nginx_ingress_controller_nginx_process_requests_total` and `nginx_ingress_controller_nginx_process_connections`.
- **Grafana anonymous Home screen UX:** Automated API checks passed (`/grafana/api/dashboards/uid/citymap-overview`), but when I manually opened `http://localhost:8080/grafana/` in my browser, Grafana displayed its empty Home page with a "Sign in" prompt instead of the provisioned dashboard. Fixed by setting `GF_DASHBOARDS_DEFAULT_HOME_DASHBOARD_PATH=/var/lib/grafana/dashboards/citymap-overview.json`.



## What I'd ask the team

Questions you'd raise with the tech lead, product or the client.


