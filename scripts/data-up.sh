#!/usr/bin/env bash
#
# Bring up the optional data platform: preflight, local secrets, then the
# Argo CD umbrella and ordered waits.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export PROFILE="${PROFILE:-data}"

bash "$ROOT_DIR/scripts/data-preflight.sh"
bash "$ROOT_DIR/scripts/data-secrets.sh"

printf '\n[data-up] applying data platform umbrella\n'
kubectl apply -f "$ROOT_DIR/gitops/applications/optional/data-platform.yaml"

printf '\n[data-up] waiting for Argo CD applications\n'
kubectl -n argocd wait --for=jsonpath='{.status.sync.status}'=Synced \
  application/streamforge-data-platform --timeout=300s || true

bash "$ROOT_DIR/scripts/wait-data-platform.sh"

cat <<'EOF'

Data platform is up.
  make data-status
  make data-port-forward    # Airflow 8082, Kafka UI 8083, SeaweedFS 8333, Grafana 3000
EOF
