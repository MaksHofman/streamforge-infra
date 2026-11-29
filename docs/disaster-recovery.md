# Disaster recovery

The environment is designed so that **Git and GHCR contain everything needed to rebuild**. The cluster is
disposable; the desired state is not.

## Recovery objectives (local environment)

| Objective | Target | Rationale |
|---|---|---|
| RPO (data loss) | 0 for desired state | every manifest and value is committed |
| RTO (time to restore) | ~5 minutes | recreate kind cluster and bootstrap |
| Runtime data loss | acceptable | the core workload is stateless; data-platform PVCs are demo data |

This is a learning environment, not a production SLA. The objectives exist to make the recovery design
explicit.

## What is authoritative

| Artifact | Location | Backup strategy |
|---|---|---|
| Deployment configuration | `streamforge-infra` Git history | remote Git repository |
| Application code and tests | `streamforge-app` Git history | remote Git repository |
| Container images | GHCR, version tags | immutable tags; rebuild from any commit |
| Data pipeline code | `data/` in this repository | remote Git repository |
| Cluster state | **not authoritative** | reconstructed by Argo CD |
| Secrets | Kubernetes Secrets created at bootstrap | out of scope for Git; documented procedure |

The **core** workload is stateless. The optional data platform has local-path PVCs for Kafka,
PostgreSQL, SeaweedFS, Loki and Tempo. Those contain demo data and are reproducible by rerunning the
pipeline; they are not backed up. A production design would use managed storage, snapshots and an
external metadata database.

## Scenario 1 — kind cluster destroyed

**Impact.** The workload and Argo CD are gone. Git and GHCR are unaffected.

**Recovery.**

```bash
make teardown
make bootstrap
make status
make app-port-forward
```

**Verification.** `streamforge-app` is `Synced` and `Healthy`; `curl localhost:8080/health` returns 200.

**Notes.** If the Docker engine also lost cached images, the node pulls the pinned image tag from GHCR
again. No image rebuild is required.

## Scenario 2 — Argo CD uninstalled or corrupted

**Impact.** GitOps delivery stops. The workload keeps running because Kubernetes reconciles existing
objects without Argo CD.

**Recovery.**

```bash
kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f -
kubectl apply --server-side --force-conflicts -n argocd \
  -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml
kubectl -n argocd rollout status deploy/argocd-server --timeout=180s
kubectl apply -f gitops/bootstrap/root-app.yaml
```

If the namespace was deleted, the `streamforge` namespace must be re-applied and the workload will be
recreated by Argo CD:

```bash
kubectl apply -f infra/namespaces/streamforge.yaml
```

**Verification.** Both Applications reach `Synced` / `Healthy`.

## Scenario 3 — bad deployment reached `main`

**Impact.** The running workload is unhealthy or misconfigured.

**Recovery (preferred).**

```bash
git revert <bad-commit>
git push origin main
kubectl -n argocd get application streamforge-app -w
```

Argo CD applies the reverted commit. This keeps the audit trail intact.

**Emergency alternative.** Set the Application's `targetRevision` to the last known-good commit SHA in
`gitops/applications/streamforge-app.yaml`, commit, and sync. Remove the pin after the root cause is
fixed.

## Scenario 4 — GHCR unavailable or image deleted

**Impact.** Existing Pods keep running. New Pods cannot pull the image; a rollout stalls in
`ImagePullBackOff`.

**Recovery.** Rebuild and republish from the application repository at the referenced tag:

```bash
cd ../streamforge-app
git checkout v0.1.0
git tag -d v0.1.0 && git push origin :refs/tags/v0.1.0
git tag v0.1.0
git push origin v0.1.0
```

If the registry is entirely unavailable, load a locally built image into kind as a temporary measure:

```bash
docker build -t ghcr.io/makshofman/streamforge-app:0.1.0 ../streamforge-app
kind load docker-image ghcr.io/makshofman/streamforge-app:0.1.0 --name streamforge
```

Set `image.pullPolicy: IfNotPresent` (the chart default) so the node uses the loaded image.

## Scenario 5 — leaked credential

**Impact.** Depends on the credential: registry read, GitHub token or cluster access.

**Recovery.**

1. Revoke the token or password at the source (GitHub / Docker / cluster).
2. Rotate the Argo CD admin password:
   ```bash
   kubectl -n argocd patch secret argocd-secret \
     -p '{"stringData":{"admin.password":null,"admin.passwordMtime":null}}'
   kubectl -n argocd rollout restart deploy/argocd-server
   ```
   The server re-initialises the admin password from `argocd-initial-admin-secret`:

   ```bash
   kubectl -n argocd get secret argocd-initial-admin-secret \
     -o jsonpath='{.data.password}' | base64 -d && echo
   ```

3. If a registry token leaked, delete the pull secret and recreate it.
4. Search Git history for the value; if it was committed, treat the repository history as compromised
   and rotate every credential it exposed.

**Prevention.** No long-lived credentials in Git. CI uses the scoped `GITHUB_TOKEN`; local secrets are
created imperatively and never committed.

## Scenario 6 — accidental deletion of a managed resource

**Impact.** One resource disappears; Argo CD reports `OutOfSync` / `Missing`.

**Recovery.** With `selfHeal: true`, Argo CD recreates it automatically. If not, sync the Application:

```bash
kubectl -n argocd patch application streamforge-app --type merge \
  -p '{"operation":{"sync":{}}}'
```

**Verification.** Resource exists and health returns to `Healthy`.

## Scenario 7 — data platform PVC or cluster loss

**Impact.** Kafka topic data, the SeaweedFS bucket and the Airflow metadata database are lost with the
kind node. Git and GHCR are unaffected.

**Recovery.**

```bash
make teardown
make bootstrap
make data-up          # recreates namespaces, secrets, PVCs and the stack
make data-run         # regenerates orders and Parquet output
```

The Airflow DAG history is lost; that is acceptable for a demo. If the cluster survived but a PVC was
deleted, the affected component will not become Ready — delete its namespace (`CONFIRM=streamforge
make data-nuke`) and re-run `make data-up`.

**Prevention.** `make data-down` intentionally keeps PVCs. Use `make data-nuke` only when data loss is
intended. For real data, use managed storage and snapshots.

## Scenario 8 — PostgreSQL metadata database lost

**Impact.** Airflow cannot start or shows migration errors after the CloudNativePG cluster is recreated.

**Recovery.**

1. Recreate the CNPG cluster (Argo CD or `make data-up`).
2. Run the migration Job (`airflow-run-airflow-migrations`) or let `make data-up` do it.
3. Re-run `make data-secrets` only if the `airflow-pg-credentials` secret was also lost; the script is
   idempotent.
4. Trigger `orders_pipeline` again.

**Prevention.** The metadata database is demo state. In a production deployment use a managed PostgreSQL
with backups/PITR and External Secrets.

## Scenario 9 — SeaweedFS bucket or object store lost

**Impact.** Spark writes fail with `NoSuchBucket` or `403`; Airflow validation fails.

**Recovery.**

```bash
kubectl -n storage rollout restart deploy/seaweedfs-all-in-one   # if the pod is healthy but stale
# or recreate the component:
CONFIRM=streamforge make data-nuke
make data-up
make data-run
```

The SeaweedFS chart bucket hook recreates the `streamforge` bucket. Parquet output is reproducible from
Kafka events (or by re-running the producer).

**Prevention.** Keep the bucket/endpoint in values and the DAG env; use `_SUCCESS` markers so a missing
run is detected instead of silently succeeding.

## Post-recovery checklist

- [ ] `kubectl -n argocd get applications` → all `Synced` / `Healthy`
- [ ] `kubectl -n streamforge get pods` → all `Running` and `Ready`
- [ ] `curl -fsS localhost:8080/health` → `{"status": "ok"}`
- [ ] `kubectl -n kafka get kafka,kafkatopic` → `READY=True`
- [ ] `kubectl -n database get cluster` → `Cluster in healthy state`
- [ ] `kubectl -n airflow exec deploy/airflow-api-server -- airflow dags list` → `orders_pipeline`
- [ ] `make data-run` → DAG success, SparkApplication `COMPLETED`, `_SUCCESS` marker exists
- [ ] Argo CD admin password rotated if credentials were involved
- [ ] Root cause recorded in the commit message or an incident note
- [ ] Preventive change (test, alert, policy, documentation) proposed
