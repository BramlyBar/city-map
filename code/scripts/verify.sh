#!/usr/bin/env bash
# Verifies the deployed CityMap stack and self-hosted observability end-to-end:
#   A. Pods, core API/tiles/seed endpoints, and /api/metrics isolation (HTTP 404)
#   B. Prometheus alert rule validation via promtool
#   C. Prometheus scrape targets (all UP), loaded alert rules, and live PromQL metrics
#   D. Grafana health, provisioned datasource/dashboard, and live proxy query
# Usage:
#   ./scripts/verify.sh
#   ./scripts/verify.sh --wait-scrape   # wait 18s after sample requests before checking Prometheus
set -euo pipefail

# ANSI color helpers (set NO_COLOR=1 when piping output to plain-text logs).
if [[ -z "${NO_COLOR:-}" ]]; then
  YELLOW=$'\033[1;33m'
  GREEN=$'\033[1;32m'
  RED=$'\033[1;31m'
  RESET=$'\033[0m'
else
  YELLOW="" GREEN="" RED="" RESET=""
fi

header() { echo -e "\n${YELLOW}=== $* ===${RESET}"; }
pass()   { echo -e "${GREEN}PASS${RESET}  $*"; }
fail()   { echo -e "${RED}FAIL${RESET}  $*" >&2; }

# Print the exact failing line and command if any assertion exits non-zero.
trap 'fail "verify.sh failed at line ${LINENO}: ${BASH_COMMAND}"' ERR

BASE_URL="${BASE_URL:-http://localhost:8080}"
WAIT_SCRAPE="${1:-}"

# Capture curl outputs in variables before grepping to avoid SIGPIPE (exit 141) under `set -o pipefail`.
header "A. Pods & core endpoints (seed, routing, metrics isolation)"
kubectl -n citymap get pods,hpa -o wide
kubectl -n monitoring get pods -o wide

HEALTH=$(curl -sf "${BASE_URL}/api/health")
echo "${HEALTH}" | grep -q '"status":"ok"'
pass "GET /api/health -> ${HEALTH}"

LAYERS=$(curl -sf "${BASE_URL}/api/layers")
echo "${LAYERS}" | grep -q '"parcels"'
pass "GET /api/layers (seeded layers present)"

CLICK=$(curl -sf "${BASE_URL}/api/features/at?lon=4.2&lat=-42.4")
echo "${CLICK}" | grep -q '"features"'
# Second identical click ensures at least one cache hit is recorded
curl -sf "${BASE_URL}/api/features/at?lon=4.2&lat=-42.4" >/dev/null
pass "GET /api/features/at"

SEARCH=$(curl -sf "${BASE_URL}/api/search/address?q=Olive")
echo "${SEARCH}" | grep -q '"matches"'
pass "GET /api/search/address"

ANNOUNCEMENTS=$(curl -sf "${BASE_URL}/api/announcements/latest")
echo "${ANNOUNCEMENTS}" | grep -q '"version"'
pass "GET /api/announcements/latest"

PARTNER=$(curl -sf -H "X-Api-Key: pitlane-live-91d0a3f5e2c8b764" \
  "${BASE_URL}/api/partner/v1/features?layer=parcels&bbox=4.0,-42.2,4.05,-42.15")
echo "${PARTNER}" | grep -q '"FeatureCollection"'
pass "GET /api/partner/v1/features"

TILES=$(curl -sf "${BASE_URL}/tiles/catalog")
echo "${TILES}" | grep -q '"parcels"'
pass "GET /tiles/catalog"

# Internal Prometheus metrics run on port 9091 only; public /api/metrics must return 404.
METRICS_STATUS=$(curl -s -o /dev/null -w "%{http_code}" "${BASE_URL}/api/metrics")
if [[ "${METRICS_STATUS}" != "404" ]]; then
  fail "GET /api/metrics returned HTTP ${METRICS_STATUS} (expected 404)"
  exit 1
fi
pass "GET /api/metrics -> HTTP ${METRICS_STATUS} (isolated from public ingress)"

# Validate alert rule YAML syntax and PromQL expressions directly inside the Prometheus container.
header "B. Validate Prometheus alert rules (promtool)"
PROM_POD=$(kubectl -n monitoring get pod -l app.kubernetes.io/name=prometheus -o jsonpath='{.items[0].metadata.name}')
PROMTOOL_OUT=$(kubectl -n monitoring exec "${PROM_POD}" -- promtool check rules /etc/prometheus/citymap-alerts.yaml)
echo "${PROMTOOL_OUT}"
pass "promtool alert rule validation succeeded"

# Prometheus scrapes every 15s; waiting 18s guarantees the sample requests above appear in TSDB.
if [[ "${WAIT_SCRAPE}" == "--wait-scrape" ]]; then
  echo ""
  echo "Waiting 18s for Prometheus scrape cycle..."
  sleep 18
fi

# Verify all 6 scrape targets are UP, all 5 alert rules evaluate cleanly, and every dashboard metric has live data.
header "C. Prometheus targets, loaded alert rules, and live metrics"
curl -sf "${BASE_URL}/prometheus/api/v1/targets" | python3 -c '
import json, os, sys
no_color = bool(os.environ.get("NO_COLOR"))
G = "" if no_color else "\033[1;32m"
R = "" if no_color else "\033[1;31m"
N = "" if no_color else "\033[0m"
data = json.load(sys.stdin)["data"]["activeTargets"]
for t in sorted(data, key=lambda x: (x["labels"].get("job", ""), x["labels"].get("pod", ""))):
    job = t["labels"].get("job", "-")
    pod = t["labels"].get("pod", "-")
    health = t["health"]
    err = t.get("lastError", "")
    badge = f"{G}up{N}" if health == "up" else f"{R}{health}{N}"
    print(f"  job={job:<15} pod={pod:<42} health={badge} {err}".rstrip())
down = [t for t in data if t["health"] != "up"]
if len(data) < 6 or down:
    print(f"{R}FAIL{N}  Expected >= 6 healthy targets, down={len(down)}", file=sys.stderr)
    sys.exit(1)
'

curl -sf "${BASE_URL}/prometheus/api/v1/rules" | python3 -c '
import json, os, sys
no_color = bool(os.environ.get("NO_COLOR"))
G = "" if no_color else "\033[1;32m"
R = "" if no_color else "\033[1;31m"
N = "" if no_color else "\033[0m"
groups = json.load(sys.stdin)["data"]["groups"]
total = 0
for g in groups:
    for r in g["rules"]:
        total += 1
        gname, rname, state, health = g["name"], r["name"], r["state"], r["health"]
        badge = f"{G}ok{N}" if health == "ok" else f"{R}{health}{N}"
        print(f"  [{gname}] {rname} state={state} health={badge}")
        if health != "ok":
            sys.exit(1)
if total < 5:
    print(f"{R}FAIL{N}  Expected >= 5 rules, got {total}", file=sys.stderr)
    sys.exit(1)
'

QUERIES_OK=0
for q in \
  'citymap_http_requests_total' \
  'citymap_http_request_duration_seconds_bucket' \
  'citymap_api_nodejs_eventloop_lag_p99_seconds' \
  'citymap_api_process_resident_memory_bytes' \
  'citymap_db_pool_connections' \
  'citymap_db_query_duration_seconds_bucket' \
  'citymap_cache_operations_total' \
  'pg_stat_activity_count' \
  'pg_settings_max_connections' \
  'redis_up' \
  'nginx_ingress_controller_nginx_process_requests_total' \
  'nginx_ingress_controller_nginx_process_connections'
do
  COUNT=$(curl -sf --get --data-urlencode "query=${q}" "${BASE_URL}/prometheus/api/v1/query" | python3 -c 'import json,sys; print(len(json.load(sys.stdin)["data"]["result"]))')
  if [[ "${COUNT}" -le 0 ]]; then
    fail "query=${q} returned 0 series"
    exit 1
  fi
  echo "  query=${q} -> ${COUNT} series"
  QUERIES_OK=$((QUERIES_OK + 1))
done
pass "All ${QUERIES_OK}/${QUERIES_OK} PromQL dashboard queries returned live series"

header "D. Grafana health, provisioned datasource/dashboard, and live proxy"
curl -sf "${BASE_URL}/grafana/api/health" | grep -q '"database": "ok"'
pass "Grafana /api/health -> ok"
DS_INFO=$(curl -sf "${BASE_URL}/grafana/api/datasources/uid/prometheus" | python3 -c 'import json,sys; d=json.load(sys.stdin); print("datasource=" + d["name"] + " type=" + d["type"] + " url=" + d["url"])')
echo "  ${DS_INFO}"
DASH_INFO=$(curl -sf "${BASE_URL}/grafana/api/dashboards/uid/citymap-overview" | python3 -c 'import json,sys; d=json.load(sys.stdin)["dashboard"]; print("dashboard=" + d["title"] + " panels=" + str(len(d["panels"])))')
echo "  ${DASH_INFO}"
PROXY_UP=$(curl -sf "${BASE_URL}/grafana/api/datasources/proxy/uid/prometheus/api/v1/query?query=up" | python3 -c 'import json,sys; print(len(json.load(sys.stdin)["data"]["result"]))')
if [[ "${PROXY_UP}" -le 0 ]]; then
  fail "Grafana -> Prometheus proxy query returned 0 series"
  exit 1
fi
pass "Grafana -> Prometheus proxy query (up) -> ${PROXY_UP} series"

echo ""
echo -e "${GREEN}ALL VERIFICATION CHECKS PASSED!${RESET}"
