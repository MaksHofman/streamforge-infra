#!/usr/bin/env bash
#
# Bring up the optional Observability+ stack: metrics-server, Loki, Tempo,
# OpenTelemetry Collector, Fluent Bit, datasources, dashboards and alerts.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

printf '[obs-plus] ensuring kube-prometheus-stack\n'
if ! kubectl -n argocd get application kube-prometheus-stack >/dev/null 2>&1; then
  kubectl apply -f "$ROOT_DIR/gitops/applications/optional/kube-prometheus-stack.yaml"
fi
kubectl -n argocd annotate application kube-prometheus-stack \
  argocd.argoproj.io/refresh=hard --overwrite >/dev/null 2>&1 || true
kubectl wait --for=create namespace/monitoring --timeout=300s
kubectl -n monitoring wait --for=create deploy/kube-prometheus-stack-operator --timeout=300s
kubectl -n monitoring rollout status deploy/kube-prometheus-stack-operator --timeout=300s

printf '[obs-plus] applying umbrella\n'
kubectl apply -f "$ROOT_DIR/gitops/applications/optional/observability-plus.yaml"
kubectl -n argocd wait --for=jsonpath='{.status.sync.status}'=Synced \
  application/streamforge-observability-plus --timeout=300s || true

printf '[obs-plus] waiting for components\n'
kubectl -n kube-system wait --for=create deploy/metrics-server --timeout=300s
kubectl -n kube-system rollout status deploy/metrics-server --timeout=300s
kubectl -n monitoring wait --for=create statefulset/loki --timeout=300s
kubectl -n monitoring rollout status statefulset/loki --timeout=300s
kubectl -n monitoring wait --for=create statefulset/tempo --timeout=300s
kubectl -n monitoring rollout status statefulset/tempo --timeout=300s
kubectl -n monitoring wait --for=create deploy/otel-collector --timeout=300s
kubectl -n monitoring rollout status deploy/otel-collector --timeout=300s
kubectl -n monitoring wait --for=create daemonset/fluent-bit --timeout=300s
kubectl -n monitoring rollout status daemonset/fluent-bit --timeout=300s

cat <<'EOF'

Observability+ is up.
  make obs-plus-status
  make data-port-forward   # Grafana http://localhost:3000
EOF
