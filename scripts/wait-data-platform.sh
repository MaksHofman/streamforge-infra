#!/usr/bin/env bash
#
# Wait for the components of the optional data platform in dependency order.
# Fails with a readable message when a component does not become ready.

set -euo pipefail

log() { printf '[wait-data] %s\n' "$*"; }
die() { printf '[wait-data] ERROR: %s\n' "$*" >&2; exit 1; }

wait_crd() {
  local name="$1"
  log "waiting for CRD ${name}"
  kubectl wait --for=create "crd/${name}" --timeout=300s >/dev/null
  kubectl wait --for=condition=Established "crd/${name}" --timeout=120s >/dev/null
}

wait_crd kafkas.kafka.strimzi.io
wait_crd kafkanodepools.kafka.strimzi.io
wait_crd kafkatopics.kafka.strimzi.io
wait_crd clusters.postgresql.cnpg.io

log "waiting for Strimzi operator"
kubectl -n kafka rollout status deploy/strimzi-cluster-operator --timeout=300s

log "waiting for Kafka (this can take a minute)"
kubectl -n kafka wait --for=create kafka/streamforge-kafka --timeout=300s >/dev/null
kubectl -n kafka wait --for=condition=Ready kafka/streamforge-kafka --timeout=600s
kubectl -n kafka wait --for=create kafkatopic/orders --timeout=300s >/dev/null
kubectl -n kafka wait --for=condition=Ready kafkatopic/orders --timeout=300s >/dev/null || true

log "waiting for CloudNativePG operator and PostgreSQL"
kubectl -n cnpg-system rollout status deploy/cnpg-cloudnative-pg --timeout=300s
kubectl -n database wait --for=condition=Ready cluster/streamforge-pg --timeout=300s

log "waiting for SeaweedFS all-in-one"
kubectl -n storage rollout status deploy/seaweedfs-all-in-one --timeout=300s

log "waiting for Spark Operator"
kubectl -n spark rollout status deploy/spark-operator-controller --timeout=300s

log "waiting for Kafka UI"
kubectl -n kafka rollout status deploy/kafka-ui --timeout=300s

if kubectl -n airflow get deploy airflow-scheduler >/dev/null 2>&1; then
  log "waiting for Airflow"
  kubectl -n airflow rollout status deploy/airflow-scheduler --timeout=600s
  kubectl -n airflow rollout status deploy/airflow-api-server --timeout=600s
fi

log "data platform is ready"
kubectl -n kafka get kafka,kafkanodepool,kafkatopic
kubectl -n database get cluster
kubectl -n storage get pods,pvc
