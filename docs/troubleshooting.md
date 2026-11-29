# Troubleshooting and operational runbooks

Each scenario is reproducible in the local environment and follows the same structure:
**Symptom → Detection → Diagnosis → Resolution → Prevention**.

The scenarios deliberately create failure conditions. Run them in the demo cluster, never against a
shared environment.

Quick reference:

```bash
kubectl -n streamforge get pods -o wide
kubectl -n streamforge describe pod <pod>
kubectl -n streamforge logs <pod> --previous
kubectl -n streamforge get events --sort-by=.lastTimestamp
kubectl -n argocd get applications
kubectl -n argocd get application streamforge-app -o yaml | yq '.status'
```

---

## 1. Deleted Pod — self-healing

**Symptom.** `kubectl get pods` no longer shows the application Pod; the service is briefly unavailable.

**Detection.**

```bash
kubectl -n streamforge delete pod -l app=streamforge-app
kubectl -n streamforge get pods -w
```

**Diagnosis.** The Deployment controller observes that the current replica count (0) is below the
desired count (1) and creates a replacement ReplicaSet Pod.

**Resolution.** No action required. A new Pod appears within seconds and becomes `Ready` once the
readiness probe succeeds.

**Prevention.** Keep `replicaCount` at 2 or more for availability-sensitive workloads. For this demo,
one replica is intentional to keep the resource footprint small.

---

## 2. Failing readiness probe — rollout blocked

**Symptom.** A new Pod stays `Running` but never `Ready`; `kubectl rollout status` hangs.

**Detection.**

```bash
kubectl -n streamforge describe pod <pod> | sed -n '/Conditions/,/Events/p'
kubectl -n streamforge get endpoints streamforge-app
```

`Ready` is `False`, and the Service has no endpoints.

**Diagnosis.** The readiness probe points at `/health`. Simulate an application that serves a different
path by overriding the value:

```bash
kubectl -n streamforge patch deploy streamforge-app --type=json \
  -p='[{"op":"replace","path":"/spec/template/spec/containers/0/readinessProbe/httpGet/path","value":"/readyz"}]'
```

The probe receives a 404, the kubelet marks the Pod unready, and it is removed from the Service
endpoints while the container keeps running.

**Resolution.** Revert the manual change; Argo CD self-heal restores the Git value:

```bash
kubectl -n argocd get application streamforge-app -o jsonpath='{.status.sync.status} {.status.health.status}'
```

Or force a sync from the UI / CLI. The correct probe eventually returns 200 and the Pod becomes Ready.

**Prevention.** Probe the real endpoint and keep the probe path in chart values together with the
application contract. A wrong path fails CI only indirectly, so review chart value changes carefully.

---

## 3. Invalid Helm value — caught in CI

**Symptom.** A pull request changes the chart and CI fails before merge.

**Detection.** `helm-validate` job output contains a kubeconform error or `helm lint` failure.

**Diagnosis.** Reproduce locally:

```bash
helm lint helm/streamforge-app
helm template streamforge-app helm/streamforge-app --debug > /tmp/rendered.yaml
```

Common examples:

- `replicaCount: "two"` → `cannot unmarshal string into Go value of type int`;
- an invalid `image.tag` type;
- a malformed `resources` block;
- an unknown API version in a template.

**Resolution.** Fix the value, re-run `make lint`, push the corrected commit.

**Prevention.** The chart is validated on every PR with `helm lint`, `helm template` and kubeconform.
Keep values simple and typed; do not stringify numbers.

---

## 4. OOMKilled Pod — memory limit too low

**Symptom.** Pod restarts repeatedly; `kubectl describe pod` shows `Last State: Terminated, Reason: OOMKilled`.

**Detection.**

```bash
kubectl -n streamforge describe pod -l app=streamforge-app | grep -A4 'Last State'
kubectl -n streamforge get pod -l app=streamforge-app \
  -o jsonpath='{range .items[*]}{.metadata.name}{"\t"}{.status.containerStatuses[0].restartCount}{"\n"}{end}'
```

**Diagnosis.** The container exceeded its memory limit (128 MiB). This is a limit, not a node-capacity
problem. Check usage against the limit with metrics if the monitoring stack is installed:

```promql
container_memory_working_set_bytes{namespace="streamforge"}
  / kube_pod_container_resource_limits{namespace="streamforge",resource="memory"}
```

**Resolution.** Raise the limit in `helm/streamforge-app/values.yaml` (for example `256Mi`), commit, and
let Argo CD roll the Deployment. Alternatively lower the workload's memory use if the limit is correct.

**Prevention.** Set requests from observed steady-state usage and limits with headroom. Alert on
`working_set / limit > 0.9` — the rule is included in `observability/alerts/streamforge-alerts.yaml`.

---

## 5. Replica change — GitOps reconciliation

**Symptom.** None; this is the intended happy path. It proves that Git drives the cluster.

**Detection.**

```bash
kubectl -n streamforge get deploy streamforge-app -w
```

**Diagnosis.** Edit `helm/streamforge-app/values.yaml`:

```yaml
replicaCount: 2
```

Commit and push. Argo CD detects the new commit (polling interval or webhook), renders the chart and
applies the change.

**Resolution.** Argo CD reports `Synced`; two Pods become Ready.

**Prevention.** Do not scale with `kubectl scale` for managed resources. The next reconciliation will
revert it.

---

## 6. Manual drift — self-heal

**Symptom.** A live resource differs from Git and is reverted automatically.

**Detection.**

```bash
kubectl -n streamforge scale deploy streamforge-app --replicas=3
kubectl -n argocd get application streamforge-app -w
```

**Diagnosis.** Argo CD reports `OutOfSync`. With `selfHeal: true`, it applies the Git value again.

**Resolution.** No action. The Deployment returns to the committed replica count. To make a lasting
change, change Git.

**Prevention.** Keep `selfHeal` enabled for workloads in this project. Use Argo CD's diff view to
identify drift sources.

---

## 7. Bad configuration merged — rollback by revert

**Symptom.** The workload becomes unhealthy after a configuration change reached `main`.

**Detection.**

```bash
kubectl -n argocd get application streamforge-app
kubectl -n streamforge get pods
```

Health is `Degraded` or `Missing`; Pods fail to start.

**Diagnosis.** Compare the last commits:

```bash
git log --oneline -5 -- helm/streamforge-app
git show <suspect-commit> -- helm/streamforge-app
```

**Resolution.** Revert the commit and push:

```bash
git revert <commit>
git push origin main
```

Argo CD reconciles the reverted state. This is the primary rollback mechanism: Git history is the
deployment history.

**Prevention.** Require CI checks and review on pull requests; keep commits small and single-purpose.

---

## 8. Policy violation — Kyverno audit

**Symptom.** A Pod runs with a prohibited configuration; a `PolicyReport` records it.

**Detection.** With Kyverno installed:

```bash
kubectl get policyreport -A
kubectl -n streamforge get policyreport -o yaml | yq '.results'
```

**Diagnosis.** Create a deliberately non-compliant Pod:

```bash
kubectl -n streamforge run bad-pod --image=nginx:latest
kubectl -n streamforge get policyreport -o yaml | yq \
  '.items[].results[] | select(.result=="fail") | {policy, rule, message}'
```

Expected failures: `disallow-latest-tag`, `require-run-as-non-root`,
`require-resource-requests-and-limits`.

**Resolution.** Delete the test Pod. For a real workload, fix the manifest. Once audit results are
clean, promote the ValidatingPolicy to `validationActions: [Deny, Audit]`.

**Prevention.** Keep policies in Git, review audit reports, and promote only after a clean period.
See [security/README.md](../security/README.md).

---

## 9. Grafana OOMKilled after enabling the dashboard

**Symptom.** Grafana is in `CrashLoopBackOff`, the UI is unavailable, but Prometheus and the workload
remain healthy.

**Detection.**

```bash
kubectl -n monitoring get pods
kubectl -n monitoring get pod -l app.kubernetes.io/name=grafana \
  -o jsonpath='{range .items[*]}{.metadata.name}{"  "}{.status.containerStatuses[?(@.name=="grafana")].lastState.terminated.reason}{" exit="}{.status.containerStatuses[?(@.name=="grafana")].lastState.terminated.exitCode}{"\n"}{end}'
```

Output:

```text
kube-prometheus-stack-grafana-...   OOMKilled exit=137
```

**Diagnosis.** The container exceeded its memory limit during startup. The local values file set a
256 Mi limit; Grafana 13 with the default plugin set and the provisioned dashboard exceeds it before the
HTTP server becomes ready.

**Resolution.** Raise the limit in
[`observability/kube-prometheus-stack/values-local.yaml`](../observability/kube-prometheus-stack/values-local.yaml)
to `512Mi`, commit, and let Argo CD roll the Deployment. Verify:

```bash
kubectl -n monitoring rollout status deploy/kube-prometheus-stack-grafana --timeout=300s
curl -s localhost:3000/api/health   # after port-forward
```

**Prevention.** Size limits from observed usage with headroom. The workload-level
`StreamForgeHighMemoryUsage` rule covers the app; for platform components, keep the bundled
kube-prometheus-stack alerts enabled and watch `KubeContainerWaiting`/restart metrics.

---

## 10. Kafka CR is not Ready / PVC pending

**Symptom.** `kafka.streamforge-kafka` has no `Ready=True` condition and no broker Pod starts.

**Detection.**

```bash
kubectl -n kafka get kafka,kafkanodepool,pods,pvc
kubectl -n kafka describe kafka streamforge-kafka
kubectl -n kafka logs deploy/strimzi-cluster-operator --tail=80
```

**Diagnosis.** Check the node pool annotation and storage. The Kafka CR must carry
`strimzi.io/node-pools: enabled`, the pool must have roles `[controller, broker]`, and the storage
`volumes` list must be valid. A `Pending` PVC usually means the local-path provisioner or node disk is
the problem. An operator OOM appears as `java.lang.OutOfMemoryError` in the operator logs.

**Resolution.** Fix the CR values and commit. For a stuck PVC, check
`kubectl -n kafka describe pvc` and node free space. Do not delete the Kafka CR just to “reset” it;
Argo CD will reconcile it back.

**Prevention.** Keep the Kafka/NodePool manifests in Git, give the Strimzi operator at least 1 GiB of
memory, and use `make data-status` after changes.

---

## 11. Airflow migrations fail or metadata connection is refused

**Symptom.** `airflow-run-airflow-migrations` is `Failed` or Airflow pods stay in
`Init:CrashLoopBackOff` because `wait-for-airflow-migrations` never succeeds.

**Detection.**

```bash
kubectl -n airflow get jobs,pods
kubectl -n airflow logs job/airflow-run-airflow-migrations --tail=60
kubectl -n database get cluster,pods
kubectl -n airflow get secret airflow-metadata -o jsonpath='{.data.connection}' | base64 -d
```

**Diagnosis.** The connection string must point at `streamforge-pg-rw.database.svc.cluster.local:5432`
and use the same username/password as `airflow-pg-credentials`. A missing or stale secret, a PostgreSQL
cluster that is not `Ready`, or a namespace mismatch all produce connection errors. Argo CD does not
run Helm hook Jobs, so the chart values must set `migrateDatabaseJob.useHelmHooks: false` (as this repo
does) for the migration Job to be created at all.

**Resolution.** Re-run `bash scripts/data-secrets.sh`, verify the CNPG cluster is `Ready`, then let Argo
CD sync the Airflow Application. Delete the migration Job if it is stuck in a failed state.

**Prevention.** Run `make data-up` rather than applying Airflow alone; the script creates secrets and
waits for PostgreSQL first.

---

## 12. SparkApplication fails: driver OOM or `Failed to find data source: kafka`

**Symptom.** The `SparkApplication` is `FAILED`; the driver log ends with `OutOfMemoryError` or
`Failed to find data source: kafka`.

**Detection.**

```bash
kubectl -n spark get sparkapplication -o wide
kubectl -n spark logs <sparkapplication>-driver -c spark-kubernetes-driver --tail=80
kubectl -n spark describe pod <sparkapplication>-driver | sed -n '/Last State/,/Events/p'
```

**Diagnosis.** `Failed to find data source: kafka` means the Kafka connector JAR (and its
`kafka-clients`, token-provider and Scala dependencies) is missing from the Spark image or not readable
by UID 185. OOM means the driver/executor memory is too small for the batch.

**Resolution.** Rebuild `streamforge-data-spark` from `data/spark/Dockerfile`, confirm the JARs are
world-readable (`chmod a+r /opt/spark/jars/*.jar`), load the image into kind, and resubmit. Raise the
driver/executor memory in the SparkApplication if the data volume genuinely requires it.

**Prevention.** The custom Spark image pins all connector JARs; `data-tests` validates transforms, and
`make data-status` shows the Spark application state. Keep one executor on a laptop.

---

## 13. SeaweedFS returns 403 or NoSuchBucket

**Symptom.** Spark fails during the S3 write or Airflow validation fails with a boto3 error.

**Detection.**

```bash
kubectl -n storage get pods,jobs,pvc
echo 's3.bucket.list' | kubectl -n storage exec -i deploy/seaweedfs-all-in-one -- weed shell
curl -s 'http://localhost:8333/streamforge?list-type=2&prefix=orders/'   # after port-forward
```

**Diagnosis.** The bucket must be `streamforge`; the endpoint must be
`http://seaweedfs-all-in-one.storage.svc.cluster.local:8333` and clients must use path-style access.
With auth disabled locally, the access/secret keys are dummy but must still be present in the client
environment. A wrong endpoint or bucket name produces `NoSuchBucket`; a private/auth mismatch produces
403.

**Resolution.** Verify the SeaweedFS all-in-one pod is Ready and the bucket exists. Re-run the bucket
hook by syncing the SeaweedFS Application, or create the bucket with `weed shell`. Check the Spark
`spark.hadoop.fs.s3a.*` settings and the Airflow `S3_ENDPOINT`/`S3_BUCKET` env values.

**Prevention.** Keep bucket/endpoint values in the chart values and the DAG env; the marker
`_runs/run_id=.../_SUCCESS` makes empty/missing output explicit.

---

## 14. Data Pods stay Pending / the cluster is the wrong Kubernetes version

**Symptom.** Airflow, Kafka or Spark Pods are `Pending`, or a chart/CRD reports an unsupported
Kubernetes version.

**Detection.**

```bash
kubectl get nodes -o wide
kubectl -n kafka describe pod <pod> | sed -n '/Events:/,$p'
kubectl -n airflow describe pod <pod> | sed -n '/Events:/,$p'
```

**Diagnosis.** The data stack is pinned to Kubernetes **v1.35.5** (Airflow 1.22 is tested to 1.35,
CloudNativePG supports `<1.37`). A cluster created before the pin is v1.37 and is not supported. Pending
Pods can also mean the node has run out of memory or the requested resources exceed allocatable.

**Resolution.** Recreate the cluster:

```bash
make teardown
make bootstrap
```

Then re-run `make data-up`. If the version is correct, lower the requests/limits or free Docker memory.

**Prevention.** The preflight script rejects a non-v1.35 node; `make cluster-recreate` is the documented
version change.

---

## 15. Data image pull failure

**Symptom.** `ImagePullBackOff` for `ghcr.io/makshofman/streamforge-data-*:0.1.0`.

**Detection.**

```bash
kubectl -n airflow describe pod <pod> | grep -A5 'Failed to pull'
docker manifest inspect ghcr.io/makshofman/streamforge-data-spark:0.1.0
```

**Diagnosis.** The tag was not published (no `data-v*` tag), the GHCR package is private, or a local
image was loaded into the wrong kind cluster.

**Resolution.** Push a `data-v0.1.0` tag and let `Data pipeline images` publish the images. Make the
GHCR packages public, or create a pull secret and reference it. For local testing, build and load:

```bash
docker build -t ghcr.io/makshofman/streamforge-data-spark:0.1.0 data/spark
kind load docker-image ghcr.io/makshofman/streamforge-data-spark:0.1.0 --name streamforge
```

**Prevention.** `scripts/data-preflight.sh` warns about missing images; values pin `0.1.0`; the image
workflow scans before pushing.

---

## 16. Airflow task is up_for_retry with `state=None` / `ts_nodash` is undefined

**Symptom.** The KubernetesExecutor marks a task `up_for_retry` even though the task Pod succeeded, or
the task log shows `'ts_nodash' is undefined`.

**Detection.**

```bash
kubectl -n airflow get pods --show-labels | grep orders-pipeline
kubectl -n airflow logs <task-pod> -c base --tail=80
kubectl -n airflow exec deploy/airflow-api-server -c api-server -- \
  airflow tasks states-for-dag-run orders_pipeline '<run_id>'
```

**Diagnosis.** A manual DAG run with `schedule=None` can have `logical_date=None`, so template variables
derived from it (`ts_nodash`) are undefined. The DAG must use a sanitized `run_id` instead. A succeeded
task Pod with no reported state usually means the worker Pod was deleted before Airflow could read its
final state, or the executor could not update the Pod annotation.

**Resolution.** Use the `sanitize_run_id` macro in the DAG (as this repo does). For state reporting,
keep failed worker Pods (`delete_worker_pods_on_failure: "False"`) and inspect the `airflow-worker`
container log. Clear the run with `airflow tasks clear` only after the cause is fixed.

**Prevention.** The DAG uses `sanitize_run_id` everywhere, task Pods are kept on failure, and the
`data-tests` job compiles the DAG on every change.

---

## Diagnostic cheat sheet

| Question | Command |
|---|---|
| Why is the Pod pending? | `kubectl -n streamforge describe pod <pod>` — check Events and resource requests |
| Why is it restarting? | `kubectl -n streamforge logs <pod> --previous`; `describe` shows the termination reason |
| Is the image pull failing? | `describe pod` → `Failed to pull image` / `ImagePullBackOff`; verify tag and package visibility |
| Is the Service routing? | `kubectl -n streamforge get endpoints streamforge-app` |
| Is Argo CD out of sync? | `kubectl -n argocd get application streamforge-app -o jsonpath='{.status.sync}'` |
| What did Argo CD change? | Argo CD UI → Application → App Diff |
| Are nodes healthy? | `kubectl get nodes`; `kubectl describe node streamforge-control-plane` |
| Is the cluster low on memory? | `kubectl top nodes` and `kubectl top pods -A` (metrics-server required) |
