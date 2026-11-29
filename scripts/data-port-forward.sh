#!/usr/bin/env bash
#
# Forward the data platform UIs. Missing services are skipped, so the script
# works at any stage of the rollout.

set -euo pipefail

pids=()
cleanup() {
  for pid in "${pids[@]:-}"; do
    kill "$pid" >/dev/null 2>&1 || true
  done
}
trap cleanup INT TERM EXIT

forward() {
  local label="$1" ns="$2" svc="$3" local_port="$4" remote_port="$5"
  if kubectl -n "$ns" get svc "$svc" >/dev/null 2>&1; then
    printf '[port-forward] %s: http://localhost:%s\n' "$label" "$local_port"
    kubectl -n "$ns" port-forward "svc/$svc" "${local_port}:${remote_port}" >/dev/null 2>&1 &
    pids+=("$!")
  else
    printf '[port-forward] skipping %s (service %s/%s not found)\n' "$label" "$ns" "$svc" >&2
  fi
}

forward "Airflow"   airflow    airflow-api-server              8082 8080
forward "Kafka UI"  kafka      kafka-ui                        8083 80
forward "SeaweedFS S3" storage seaweedfs-all-in-one            8333 8333
forward "Grafana"   monitoring kube-prometheus-stack-grafana   3000 80

if [[ ${#pids[@]} -eq 0 ]]; then
  printf '[port-forward] no services available yet\n' >&2
  exit 1
fi

printf '[port-forward] Ctrl+C to stop\n'
wait
