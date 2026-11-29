#!/usr/bin/env bash
#
# Remove the Observability+ Argo CD Application without deleting Loki/Tempo PVCs.

set -euo pipefail

kubectl -n argocd delete application streamforge-observability-plus \
  --ignore-not-found --wait=false >/dev/null 2>&1 || true

printf '[obs-plus-down] Application removed; Loki/Tempo PVCs and monitoring resources were left in place.\n'
