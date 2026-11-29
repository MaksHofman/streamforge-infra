#!/usr/bin/env bash
#
# Remove the data-platform Argo CD Applications without deleting stateful
# resources. PVCs and namespaces are intentionally left behind; use
# `make data-nuke` to destroy them.

set -euo pipefail

log() { printf '[data-down] %s\n' "$*"; }

apps=(
  streamforge-data-platform
  strimzi-kafka-operator
  streamforge-kafka
  cloudnative-pg
  streamforge-postgres
  seaweedfs
  spark-operator
  airflow-spark-rbac
  kafka-ui
)

for app in "${apps[@]}"; do
  kubectl -n argocd delete application "$app" --ignore-not-found --wait=false >/dev/null 2>&1 || true
done

log "Applications removed. Stateful resources (Kafka/Postgres/SeaweedFS PVCs) were left in place."
log "Use 'make data-nuke' to delete namespaces and PVCs."
