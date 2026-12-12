#!/usr/bin/env bash
# Reproduces the full local CityMap + self-hosted observability environment.
# Usage:
#   ./scripts/reproduce.sh          # clean rebuild from scratch
#   ./scripts/reproduce.sh --resume # start an existing stopped k3d cluster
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
ok()     { echo -e "${GREEN}$*${RESET}"; }
fail()   { echo -e "${RED}FAIL: $*${RESET}" >&2; }

# Print the exact failing line and command if any step exits non-zero.
trap 'fail "reproduce.sh failed at line ${LINENO}: ${BASH_COMMAND}"' ERR

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CODE_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${CODE_DIR}"

MODE="${1:-clean}"

if [[ "${MODE}" == "--resume" ]]; then
  # Reuse the existing k3d cluster, PersistentVolumeClaims (seeded DB), and Terraform state.
  header "Resuming existing k3d cluster 'citymap'"
  k3d cluster start citymap
else
  # Remove old cluster and local Terraform state so Terraform creates every Helm release cleanly.
  header "1. Cleaning up previous cluster & local Terraform state"
  k3d cluster delete citymap 2>/dev/null || true
  rm -f deploy/terraform/local/terraform.tfstate deploy/terraform/local/terraform.tfstate.backup

  header "2. Creating k3d cluster"
  make cluster

  header "3. Building images and deploying CityMap + observability via Terraform"
  make deploy

  header "4. Seeding deterministic dataset"
  make seed
fi

# Block until both application pods (citymap) and observability pods (monitoring) pass readiness probes.
header "5. Waiting for pods to become Ready"
kubectl -n citymap wait --for=condition=Ready pod --all --timeout=120s
kubectl -n monitoring wait --for=condition=Ready pod --all --timeout=120s

echo ""
make status
echo ""
kubectl -n monitoring get pods -o wide

echo ""
ok "Environment is ready!"
echo "  API:        http://localhost:8080/api/health"
echo "  Tiles:      http://localhost:8080/tiles/catalog"
echo "  Grafana:    http://localhost:8080/grafana/"
echo "  Prometheus: http://localhost:8080/prometheus"
echo ""
echo "Next: run ./scripts/verify.sh (or 'make verify') to validate endpoints, alerts, and metrics."
