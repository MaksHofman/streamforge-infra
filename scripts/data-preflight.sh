#!/usr/bin/env bash
#
# Preflight checks before bringing up the optional data platform.
# Warns about missing images (they are published on data-v* tags) but does not
# fail on them, so the platform can be tested with local images.

set -euo pipefail

PROFILE="${PROFILE:-data}"
CLUSTER_NAME="${CLUSTER_NAME:-streamforge}"
STRICT_MEMORY="${STRICT_MEMORY:-0}"

log() { printf '[data-preflight] %s\n' "$*"; }
warn() { printf '[data-preflight] WARNING: %s\n' "$*" >&2; }
die() { printf '[data-preflight] ERROR: %s\n' "$*" >&2; exit 1; }

command -v kubectl >/dev/null 2>&1 || die "kubectl is required."
command -v docker >/dev/null 2>&1 || die "docker is required."
docker info >/dev/null 2>&1 || die "Docker is not running."

CONTEXT="$(kubectl config current-context 2>/dev/null || true)"
log "kubectl context: ${CONTEXT:-<none>}"
[[ -n "$CONTEXT" ]] || die "No kubectl context. Run: make bootstrap"

NODE_VERSION="$(kubectl get nodes -o jsonpath='{.items[0].status.nodeInfo.kubeletVersion}' 2>/dev/null || true)"
[[ -n "$NODE_VERSION" ]] || die "Cannot read node version. Is the cluster up? Run: make bootstrap"
log "node version: ${NODE_VERSION}"
if [[ "$NODE_VERSION" != v1.35.* ]]; then
  die "Data platform requires Kubernetes v1.35.x (Airflow/CloudNativePG support). Run: make cluster-recreate"
fi

MEM_BYTES="$(docker info --format '{{.MemTotal}}')"
MEM_GIB=$(( MEM_BYTES / 1024 / 1024 / 1024 ))
if [[ "$PROFILE" == "full" ]]; then
  REQUIRED_GIB=20
  RECOMMENDED_GIB=24
else
  REQUIRED_GIB=15
  RECOMMENDED_GIB=18
fi
log "Docker memory: ${MEM_GIB} GiB (profile=${PROFILE}, required=${REQUIRED_GIB}, recommended=${RECOMMENDED_GIB})"
if (( MEM_GIB < REQUIRED_GIB )); then
  if [[ "$STRICT_MEMORY" == "1" ]]; then
    die "Not enough Docker memory for profile '${PROFILE}'. Raise Docker Desktop memory to >=${RECOMMENDED_GIB} GiB."
  fi
  warn "Docker memory is below the required ${REQUIRED_GIB} GiB for profile '${PROFILE}'. Pods may be OOM-killed."
fi
if (( MEM_GIB < RECOMMENDED_GIB )); then
  warn "Recommended Docker memory is ${RECOMMENDED_GIB} GiB for profile '${PROFILE}'. Spark jobs are serialized."
fi

AVAIL_KB="$(docker exec "${CLUSTER_NAME}-control-plane" df -Pk / 2>/dev/null | awk 'NR==2 {print $4}' || true)"
if [[ -n "$AVAIL_KB" ]]; then
  AVAIL_GIB=$(( AVAIL_KB / 1024 / 1024 ))
  log "node ephemeral storage available: ${AVAIL_GIB} GiB"
  if (( AVAIL_GIB < 20 )); then
    warn "Less than 20 GiB free in the kind node; image pulls and PVCs may fail."
  fi
else
  warn "Could not read node disk usage (is the kind node running?)."
fi

log "checking data images (missing images only warn; publish with a data-v* tag)"
for image in \
  "ghcr.io/makshofman/streamforge-data-events:0.1.0" \
  "ghcr.io/makshofman/streamforge-data-spark:0.1.0" \
  "ghcr.io/makshofman/streamforge-data-airflow:0.1.0"; do
  if docker manifest inspect "$image" >/dev/null 2>&1; then
    log "  present: $image"
  else
    warn "  missing or private: $image"
  fi
done

if ! kubectl top nodes >/dev/null 2>&1; then
  warn "metrics-server is not available; 'kubectl top' will fail until make obs-plus-up."
fi

log "preflight passed"
