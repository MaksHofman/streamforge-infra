#!/usr/bin/env bash
#
# Remove the Observability+ Argo CD Application without deleting Loki/Tempo PVCs.

set -euo pipefail

apps=(
  streamforge-observability-plus
  metrics-server
  loki
  tempo
  otel-collector
  fluent-bit
  streamforge-grafana-datasources
  streamforge-grafana-dashboards
  streamforge-data-alerts
  streamforge-service-monitors
)

for app in "${apps[@]}"; do
  kubectl -n argocd delete application "$app" --ignore-not-found --wait=false >/dev/null 2>&1 || true
done

printf '[obs-plus-down] Applications removed; Loki/Tempo PVCs and monitoring resources were left in place.\n'
