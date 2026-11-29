#!/usr/bin/env bash
#
# Delete the local kind cluster and everything running inside it.
# Git and GHCR are unaffected: the environment can be rebuilt with bootstrap-local.sh.

set -euo pipefail

CLUSTER_NAME="${CLUSTER_NAME:-streamforge}"

command -v kind >/dev/null 2>&1 || {
  printf 'ERROR: kind is required but was not found in PATH.\n' >&2
  exit 1
}

if kind get clusters 2>/dev/null | grep -qx "$CLUSTER_NAME"; then
  printf '[streamforge] Deleting kind cluster "%s"...\n' "$CLUSTER_NAME"
  kind delete cluster --name "$CLUSTER_NAME"
else
  printf '[streamforge] Cluster "%s" does not exist; nothing to do.\n' "$CLUSTER_NAME"
fi

printf '[streamforge] Teardown complete. Desired state remains in Git and GHCR.\n'
