#!/usr/bin/env bash
#
# Render every upstream data/observability chart with its repository values and
# validate the output with kubeconform. Used by CI and `make validate-data`.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

KC_IMAGE="${KC_IMAGE:-ghcr.io/yannh/kubeconform:v0.6.7}"
export HELM_REPOSITORY_CONFIG="${HELM_REPOSITORY_CONFIG:-$(mktemp)}"
export HELM_REPOSITORY_CACHE="${HELM_REPOSITORY_CACHE:-$(mktemp -d)}"

helm repo add strimzi https://strimzi.io/charts/ >/dev/null 2>&1 || true
helm repo add cnpg https://cloudnative-pg.github.io/charts >/dev/null 2>&1 || true
helm repo add seaweedfs https://seaweedfs.github.io/seaweedfs/helm >/dev/null 2>&1 || true
helm repo add spark-operator https://kubeflow.github.io/spark-operator >/dev/null 2>&1 || true
helm repo add kafbat https://kafbat.github.io/helm-charts >/dev/null 2>&1 || true
helm repo add apache-airflow https://airflow.apache.org >/dev/null 2>&1 || true
helm repo add grafana-community https://grafana-community.github.io/helm-charts >/dev/null 2>&1 || true
helm repo add open-telemetry https://open-telemetry.github.io/opentelemetry-helm-charts >/dev/null 2>&1 || true
helm repo add fluent https://fluent.github.io/helm-charts >/dev/null 2>&1 || true
helm repo add metrics-server https://kubernetes-sigs.github.io/metrics-server >/dev/null 2>&1 || true
helm repo update >/dev/null

render() {
  local name="$1" chart="$2" version="$3" namespace="$4" values="$5"
  printf '\n[data-charts] %s (%s %s)\n' "$name" "$chart" "$version"
  helm template "$name" "$chart" --version "$version" -n "$namespace" -f "$values" \
    | docker run --rm -i "$KC_IMAGE" -strict -summary -ignore-missing-schemas -
}

render strimzi strimzi/strimzi-kafka-operator 1.3.1 kafka data/strimzi/values-local.yaml
render cnpg cnpg/cloudnative-pg 0.29.2 cnpg-system data/cnpg/values-local.yaml
render seaweedfs seaweedfs/seaweedfs 4.55.0 storage data/seaweedfs/values-local.yaml
render spark-operator spark-operator/spark-operator 2.6.0 spark data/spark-operator/values-local.yaml
render kafka-ui kafbat/kafka-ui 1.6.6 kafka data/kafka-ui/values-local.yaml
render airflow apache-airflow/airflow 1.22.0 airflow data/airflow/values-local.yaml
render loki grafana-community/loki 21.6.4 monitoring observability/loki/values-local.yaml
render tempo grafana-community/tempo 3.2.1 monitoring observability/tempo/values-local.yaml
render otel-collector open-telemetry/opentelemetry-collector 0.183.2 monitoring observability/otel-collector/values-local.yaml
render fluent-bit fluent/fluent-bit 0.58.3 monitoring observability/fluent-bit/values-local.yaml
render metrics-server metrics-server/metrics-server 3.14.0 kube-system observability/metrics-server/values-local.yaml

printf '\n[data-charts] all charts rendered and validated\n'
