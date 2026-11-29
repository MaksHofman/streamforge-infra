#!/usr/bin/env bash
#
# Create the local kind cluster, install Argo CD and apply the root Application.
# Idempotent: safe to re-run.
#
# Usage:
#   ./scripts/bootstrap-local.sh
#
# Environment overrides:
#   CLUSTER_NAME=streamforge
#   NAMESPACE=streamforge
#   ARGOCD_NAMESPACE=argocd
#   ARGOCD_MANIFEST=<url or local path>

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLUSTER_NAME="${CLUSTER_NAME:-streamforge}"
NAMESPACE="${NAMESPACE:-streamforge}"
ARGOCD_NAMESPACE="${ARGOCD_NAMESPACE:-argocd}"
ARGOCD_MANIFEST="${ARGOCD_MANIFEST:-https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml}"

log() { printf '\n[streamforge] %s\n' "$*"; }
die() { printf '\n[streamforge] ERROR: %s\n' "$*" >&2; exit 1; }

for tool in docker kind kubectl; do
  command -v "$tool" >/dev/null 2>&1 || die "'$tool' is required but was not found in PATH."
done

command -v helm >/dev/null 2>&1 || log "helm not found; the cluster can still bootstrap, but 'make lint' will not work."

log "Docker daemon check"
docker info >/dev/null 2>&1 || die "Docker is not running. Start Docker Desktop/Engine and retry."

log "Kind cluster: ${CLUSTER_NAME}"
if kind get clusters 2>/dev/null | grep -qx "$CLUSTER_NAME"; then
  log "Cluster already exists; reusing it."
else
  kind create cluster --config "$ROOT_DIR/infra/kind/kind-config.yaml"
fi

kubectl config use-context "kind-${CLUSTER_NAME}" >/dev/null
kubectl wait --for=condition=Ready node --all --timeout=180s

log "Namespace: ${NAMESPACE}"
kubectl apply -f "$ROOT_DIR/infra/namespaces/streamforge.yaml"

log "Argo CD: ${ARGOCD_NAMESPACE}"
kubectl create namespace "$ARGOCD_NAMESPACE" --dry-run=client -o yaml | kubectl apply -f -
# Server-side apply is required: the Argo CD CRDs exceed the client-side
# last-applied-configuration annotation limit on re-apply.
kubectl apply --server-side --force-conflicts -n "$ARGOCD_NAMESPACE" -f "$ARGOCD_MANIFEST"
kubectl -n "$ARGOCD_NAMESPACE" rollout status deploy/argocd-server --timeout=300s
kubectl wait --for=condition=Established crd/applications.argoproj.io --timeout=120s

log "Root Application (app-of-apps)"
kubectl apply -f "$ROOT_DIR/gitops/bootstrap/root-app.yaml"

log "Waiting for the workload Application to appear"
for _ in $(seq 1 30); do
  if kubectl -n "$ARGOCD_NAMESPACE" get application streamforge-app >/dev/null 2>&1; then
    break
  fi
  sleep 2
done

log "Current state"
kubectl -n "$ARGOCD_NAMESPACE" get applications || true
kubectl -n "$NAMESPACE" get deploy,pods,svc || true

cat <<EOF

Argo CD is available after:
  make argocd-port-forward     # https://localhost:8081

Initial admin password:
  kubectl -n ${ARGOCD_NAMESPACE} get secret argocd-initial-admin-secret \\
    -o jsonpath='{.data.password}' | base64 -d && echo

Workload access:
  make app-port-forward        # http://localhost:8080

If Pods are in ImagePullBackOff, publish the application image first:
  cd ../streamforge-app && git tag v0.1.0 && git push origin v0.1.0
EOF
