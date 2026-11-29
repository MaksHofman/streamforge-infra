#!/usr/bin/env bash
#
# Destructive: remove the data-platform Applications and all of their
# namespaces, including Kafka/Postgres/SeaweedFS PVCs.
#
# Usage:
#   CONFIRM=streamforge bash scripts/data-nuke.sh

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EXPECTED="${CONFIRM:-}"

if [[ "$EXPECTED" != "streamforge" ]]; then
  cat >&2 <<'EOF'
[data-nuke] Refusing to delete data.
Set CONFIRM=streamforge explicitly:
  CONFIRM=streamforge make data-nuke
EOF
  exit 1
fi

bash "$ROOT_DIR/scripts/data-down.sh"

printf '[data-nuke] deleting data namespaces (PVCs included)\n'
for ns in kafka storage database spark airflow cnpg-system; do
  kubectl delete namespace "$ns" --ignore-not-found --wait=false
done

printf '[data-nuke] requested. Namespace deletion runs in the background.\n'
printf '[data-nuke] Core namespaces (streamforge, monitoring, argocd) were not touched.\n'
