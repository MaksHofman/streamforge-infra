#!/usr/bin/env bash
#
# Create the local, non-Git secrets used by the data platform.
# Idempotent: existing secrets are reused; the metadata connection is rebuilt
# from the existing PostgreSQL password. No secret values are printed.

set -euo pipefail

log() { printf '[data-secrets] %s\n' "$*"; }
die() { printf '[data-secrets] ERROR: %s\n' "$*" >&2; exit 1; }

command -v kubectl >/dev/null 2>&1 || die "kubectl is required."
command -v python >/dev/null 2>&1 || die "python is required for secret generation."

ensure_ns() {
  kubectl create namespace "$1" --dry-run=client -o yaml | kubectl apply -f - >/dev/null
}

secret_exists() {
  kubectl -n "$1" get secret "$2" >/dev/null 2>&1
}

rand_hex() { python -c 'import secrets,sys; print(secrets.token_hex(int(sys.argv[1])))' "$1"; }
fernet_key() { python -c 'import base64,os; print(base64.urlsafe_b64encode(os.urandom(32)).decode())'; }

for ns in kafka storage database spark airflow; do
  ensure_ns "$ns"
done
log "namespaces ensured: kafka storage database spark airflow"

# PostgreSQL application credentials. CNPG reads this secret during initdb.
if secret_exists database airflow-pg-credentials; then
  PG_PASS="$(kubectl -n database get secret airflow-pg-credentials -o jsonpath='{.data.password}' | base64 -d)"
  log "reusing database/airflow-pg-credentials"
else
  PG_PASS="$(rand_hex 16)"
  kubectl -n database create secret generic airflow-pg-credentials \
    --from-literal=username=airflow \
    --from-literal=password="$PG_PASS" >/dev/null
  log "created database/airflow-pg-credentials"
fi

# Airflow metadata connection string.
CONN="postgresql://airflow:${PG_PASS}@streamforge-pg-rw.database.svc.cluster.local:5432/airflow"
kubectl -n airflow create secret generic airflow-metadata \
  --from-literal=connection="$CONN" \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null
log "applied airflow/airflow-metadata"

# Airflow 3 secrets. webserver-secret-key is not used by Airflow 3.
if secret_exists airflow airflow-fernet-key; then
  log "reusing airflow/airflow-fernet-key"
else
  kubectl -n airflow create secret generic airflow-fernet-key \
    --from-literal=fernet-key="$(fernet_key)" >/dev/null
  log "created airflow/airflow-fernet-key"
fi

if secret_exists airflow airflow-api-secret-key; then
  log "reusing airflow/airflow-api-secret-key"
else
  kubectl -n airflow create secret generic airflow-api-secret-key \
    --from-literal=api-secret-key="$(rand_hex 32)" >/dev/null
  log "created airflow/airflow-api-secret-key"
fi

if secret_exists airflow airflow-jwt-secret; then
  log "reusing airflow/airflow-jwt-secret"
else
  kubectl -n airflow create secret generic airflow-jwt-secret \
    --from-literal=jwt-secret="$(rand_hex 64)" >/dev/null
  log "created airflow/airflow-jwt-secret"
fi

# S3 credentials are a stable contract for Spark and boto3. SeaweedFS auth is
# disabled locally, so these values are dummy placeholders, not real secrets.
for ns in storage spark airflow; do
  if secret_exists "$ns" seaweedfs-s3-credentials; then
    log "reusing ${ns}/seaweedfs-s3-credentials"
  else
    kubectl -n "$ns" create secret generic seaweedfs-s3-credentials \
      --from-literal=accessKey=streamforge \
      --from-literal=secretKey=streamforge-local-secret >/dev/null
    log "created ${ns}/seaweedfs-s3-credentials"
  fi
done

log "secrets ready (values are never echoed)"
