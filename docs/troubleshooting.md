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
