# Security

Security is layered: the image is built defensively, the workload runs with a restrictive security
context, CI scans configuration, and Kyverno can enforce admission rules.

## Layers

| Layer | Control | Where |
|---|---|---|
| Base image | `python:3.12-slim`, no build toolchain in the runtime image | `streamforge-app/Dockerfile` |
| Runtime user | non-root UID 10001, `runAsNonRoot` | Dockerfile + Helm chart |
| Pod hardening | `readOnlyRootFilesystem`, `allowPrivilegeEscalation: false`, `drop: [ALL]`, `seccompProfile: RuntimeDefault` | [Helm deployment](../helm/streamforge-app/templates/deployment.yaml) |
| Image scanning | Trivy, CRITICAL gate before push, SARIF artifact | `streamforge-app` CI |
| Config scanning | Trivy config, HIGH/CRITICAL gate | [.github/workflows/ci.yml](../.github/workflows/ci.yml) |
| Admission | Kyverno audit policies | [policies/](policies/) |
| CI permissions | `contents: read`; `packages: write` only in the app publish job | workflows |
| Secrets | none committed; pull secrets created imperatively | [deployment guide](../docs/deployment-local.md) |

## Policy catalogue

| Policy | Rule | Severity | Why |
|---|---|---|---|
| [`disallow-latest-tag`](policies/disallow-latest-tag.yaml) | no `:latest`, no untagged image | medium | mutable tags make rollbacks and provenance ambiguous |
| [`require-run-as-non-root`](policies/require-run-as-non-root.yaml) | pod-level `runAsNonRoot: true` | high | root in a container is a privilege-escalation path |
| [`require-resource-requests-and-limits`](policies/require-resource-limits.yaml) | CPU and memory requests and limits | high | predictable scheduling, no noisy-neighbour starvation |
| [`disallow-privileged-containers`](policies/disallow-privileged-containers.yaml) | `privileged: true` denied | high | privileged containers approximate node-level access |

All policies are scoped to the `streamforge` namespace and run with
`validationFailureAction: Audit` and `background: true`.

**Why audit mode first:** enforcement can break a deployment during development. Audit mode records
violations in `PolicyReport` objects without blocking, so the baseline can be observed and cleaned before
switching to `Enforce`. This is the recommended rollout path for admission policy.

## Apply

```bash
# Install Kyverno (optional Application)
kubectl apply -f ../gitops/applications/optional/kyverno.yaml
kubectl -n kyverno rollout status deploy/kyverno-admission-controller --timeout=300s

# Apply the policies through GitOps (recommended)
kubectl apply -f ../gitops/applications/optional/kyverno-policies.yaml

# Or directly
kubectl apply -f policies/
```

## Inspect results

```bash
kubectl get clusterpolicy
kubectl get policyreport -A
kubectl -n streamforge get policyreport -o yaml \
  | yq '.items[].results[] | select(.result=="fail") | {policy, rule, message, resources}'
```

The chart's Deployment is expected to comply with all four policies. A non-compliant test Pod produces
failures:

```bash
kubectl -n streamforge run bad-pod --image=nginx:latest --restart=Never
kubectl -n streamforge get policyreport -o yaml | yq '.items[].results[] | select(.result=="fail")'
kubectl -n streamforge delete pod bad-pod
```

## Promote a policy to Enforce

After a clean audit period:

```yaml
spec:
  validationFailureAction: Enforce
```

Apply the change through Git and verify that a compliant rollout still succeeds:

```bash
kubectl apply -f - <<'EOF'
apiVersion: v1
kind: Pod
metadata:
  name: good-pod
  namespace: streamforge
spec:
  securityContext:
    runAsNonRoot: true
    runAsUser: 101
  containers:
    - name: good-pod
      image: nginx:1.27
      resources:
        requests:
          cpu: 10m
          memory: 16Mi
        limits:
          cpu: 50m
          memory: 32Mi
EOF
kubectl -n streamforge delete pod good-pod
```

Start with one policy, observe, then promote the next. Enforcing everything at once makes rollback
diagnosis harder.

## Scanner details

See [scanning/README.md](scanning/README.md) for the Trivy gates, severity rationale, local commands and
known limitations.

## Not implemented

Be explicit about the gaps:

- No image signing or admission-time signature verification (cosign / Sigstore).
- No SBOM generation or attestation.
- No runtime threat detection (Falco or equivalent).
- No NetworkPolicies; the workload is reachable only through the Service and `port-forward`, but traffic
  inside the cluster is not restricted by policy.
- No secret management solution (External Secrets, Sealed Secrets); only documented manual creation.
- Kyverno policies are not enforced.

These are honest limitations of the current stage, not hidden assumptions.
