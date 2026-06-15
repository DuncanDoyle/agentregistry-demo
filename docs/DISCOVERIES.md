# Schema Discoveries and OIDC Validation Notes

**Date:** 2026-06-09
**Method:** Offline discovery via `helm show crds`, `helm pull --untar`, and source code inspection of the public `agentregistry-dev/agentregistry` and `kagent-dev/kagent` repositories. Cluster was running (minikube with MetalLB) but scripts 01–04 had not been executed — no installed CRDs to query. All schemas sourced from authoritative chart/source artifacts.

---

## 1. CRD Inventory

### kagent-enterprise CRDs (from `kagent-enterprise-crds` Helm chart v0.4.5)

The enterprise CRDs live in a **separate chart**: `oci://us-docker.pkg.dev/solo-public/kagent-enterprise-helm/charts/kagent-enterprise-crds`. Script 03 installs `kagent-enterprise` but does NOT install `kagent-enterprise-crds`. This is a **missing install step**.

CRDs installed by `kagent-enterprise-crds`:
- `agents.kagent.dev`
- `agentharnesses.kagent.dev`
- `memories.kagent.dev`
- `modelconfigs.kagent.dev`
- `modelproviderconfigs.kagent.dev`
- `remotemcpservers.kagent.dev`
- `sandboxagents.kagent.dev`
- `toolservers.kagent.dev`
- `mcpservers.kmcp.kagent.dev` (from included `kmcp-crds` subchart)
- `accesspolicies.policy.kagent-enterprise.solo.io` ← the one we need

### agentregistry-enterprise CRDs

None. The agentregistry chart does not ship Kubernetes CRDs. The `Runtime` and `AccessPolicy` resources used by the AgentRegistry demo are **not** Kubernetes CRDs managed by the agentregistry chart:

- `Runtime` is an `ar.dev/v1alpha1` resource stored in the agentregistry server's internal PostgreSQL database. It is created with `arctl apply -f runtime.yaml` — the server receives and stores it, but it is never `kubectl apply`-ed.
- `AccessPolicy` is a true Kubernetes CRD: `accesspolicies.policy.kagent-enterprise.solo.io/v1alpha1`, installed by the `kagent-enterprise-crds` chart. It is `kubectl apply`-ed.

---

## 2. Runtime Resource Schema

**API:** `ar.dev/v1alpha1 / Runtime` (stored in agentregistry server DB, not a K8s CRD)
**Source:** `github.com/agentregistry-dev/agentregistry/pkg/api/v1alpha1/runtime.go`

```go
type RuntimeSpec struct {
    Type              string         `json:"type"`
    Config            map[string]any `json:"config,omitempty"`
    TelemetryEndpoint string         `json:"telemetryEndpoint,omitempty"`
}
```

**Known `spec.type` values:** `Local`, `Kubernetes` (case-insensitive at admission, canonicalized to CamelCase)

**Kubernetes runtime `spec.config` keys** (from `internal/registry/runtimes/kubernetes/platform.go`):
```go
type kubernetesRuntimeSettings struct {
    Kubeconfig     string `json:"kubeconfig,omitempty"`      // inline kubeconfig YAML (string)
    KubeconfigPath string `json:"kubeconfigPath,omitempty"`  // path to kubeconfig file on server
    Context        string `json:"context,omitempty"`         // kubeconfig context name
    Namespace      string `json:"namespace,omitempty"`       // target namespace
}
```

**Correct `agentregistry/runtimes/kagent.yaml`:**
```yaml
apiVersion: ar.dev/v1alpha1
kind: Runtime
metadata:
  name: kagent
spec:
  type: Kagent
  telemetryEndpoint: http://agentregistry-enterprise-telemetry-collector.agentregistry-system.svc.cluster.local:4318
  config:
    kagentUrl: http://kagent-controller.kagent:8083
    namespace: kagent
```

This is applied with `arctl apply -f agentregistry/runtimes/kagent.yaml`, NOT with `kubectl apply`. The resource has no `metadata.namespace` — it is stored in the AgentRegistry default namespace; adding a namespace breaks runtimeRef resolution in Deployment resources.

**Earlier incorrect discovery:** `spec.type: Kubernetes` appeared to work (the server accepted it) but is not the correct type for kagent. The correct type is `Kagent`. The `config.namespace` field (`kagent`) controls which Kubernetes namespace workloads are deployed into — without it, workloads land in `agentregistry-system` instead of `kagent`.

---

## 3. kagent Controller Service

From `kagent-enterprise` `values.yaml`:
```yaml
controller:
  service:
    type: ClusterIP
    ports:
      port: 8083
      targetPort: 8083
```

Service name: `kagent-controller` (fullname = `kagent`, suffix = `-controller`).

The controller service is **not needed** in the Runtime resource — the runtime adapter uses in-cluster kubeconfig, not a direct HTTP endpoint to the controller.

---

## 4. AccessPolicy CRD Schema

**API:** `policy.kagent-enterprise.solo.io/v1alpha1 / AccessPolicy`
**Source:** `kagent-enterprise-crds` chart v0.4.5, file `policy.kagent-enterprise.solo.io_accesspolicies.yaml`
**CRD name:** `accesspolicies.policy.kagent-enterprise.solo.io`
**Scope:** Namespaced

The design doc's AccessPolicy schema in section 9 is **incorrect**. The actual CRD spec is:

```yaml
spec:
  action: ALLOW | DENY              # required
  from:                             # required
    subjects:                       # required array
      - kind: UserGroup | ServiceAccount | Agent   # required
        name: string                # optional (ignored for UserGroup)
        namespace: string           # optional (ignored for UserGroup)
        userGroup:                  # required when kind == UserGroup
          claimName: string         # OIDC claim name (e.g. "groups")
          claimValue: string        # value to match
          issuer: string            # OIDC issuer URL
          audiences: [string]       # optional
          jwksKey:                  # optional; uses controller.remoteJwksConfig default when absent
            inline: string
            remote:
              serviceRef:
                name: string
                namespace: string
                port: integer
              path: string
  targetRef:                        # required
    kind: Agent | MCPServer         # required
    name: string                    # required; "*" matches all
    tools: [string]                 # optional; only valid for MCPServer
```

**Key differences from the design doc's guessed schema:**
- `apiVersion` is `policy.kagent-enterprise.solo.io/v1alpha1`, NOT `ar.dev/v1alpha1`
- No `principals` field — subjects are under `spec.from.subjects`
- No `rules[].actions` array — a single `spec.action: ALLOW` or `DENY`
- No `resources` array — a single `spec.targetRef` per policy
- `UserGroup` subjects require `spec.from.subjects[].userGroup` with OIDC claim info
- The design doc's desired behavior ("read catalog" etc.) is modeled differently — separate policies per resource type

**Corrected `k8s/access-policies/developers-policy.yaml`** for the RBAC demo step (developers can invoke myagent):
```yaml
apiVersion: policy.kagent-enterprise.solo.io/v1alpha1
kind: AccessPolicy
metadata:
  name: developers-allow-myagent
  namespace: kagent
spec:
  action: ALLOW
  from:
    subjects:
      - kind: UserGroup
        userGroup:
          claimName: groups
          claimValue: developers
          issuer: http://<KEYCLOAK_IP>:8080/realms/agentregistry
  targetRef:
    kind: Agent
    name: myagent
```

Note: The `issuer` must be the runtime Keycloak IP, which is only known after script 01 runs. Script 07 should resolve the IP at apply time and substitute it, similar to how scripts 03 and 04 do.

Note: AccessPolicy lives in the `kagent` namespace (same namespace as the Agent resource it protects), not `agentregistry-system`.

---

## 5. Missing Install Step: kagent-enterprise-crds

Script `03-install-kagent-enterprise.sh` installs the `kagent-enterprise` chart but the `AccessPolicy` CRD is in a **separate** chart: `kagent-enterprise-crds`. Without it, `kubectl apply -f k8s/access-policies/developers-policy.yaml` will fail with "no kind AccessPolicy registered".

**Fix for `03-install-kagent-enterprise.sh`:** Add a CRD install step before the main chart:

```bash
echo "==> Installing kagent-enterprise CRDs"
helm upgrade --install kagent-crds \
  "oci://us-docker.pkg.dev/solo-public/kagent-enterprise-helm/charts/kagent-enterprise-crds" \
  --version "$KAGENT_HELM_VERSION" \
  --namespace "$KAGENT_NAMESPACE" \
  --create-namespace \
  --wait
```

---

## 6. OIDC Configuration Notes

### roleClaim capitalization

The agentregistry `oidc.roleClaim` must match the exact claim name in the JWT. The `02-configure-keycloak-realm.sh` script uses `"claim.name": "groups"` (lowercase) in the `oidc-group-membership-mapper`. The demo repo guide and the chart values both confirm `roleClaim: "groups"` (lowercase).

Script 04's current `helm upgrade` call does not set `oidc.roleClaim`. It defaults to `"groups"` per the chart `values.yaml`:
```yaml
oidc:
  roleClaim: "groups"
```
This matches our Keycloak mapper, so no fix needed.

### superuserRole

Script 04 does not set `oidc.superuserRole`. The chart default is `""`, which means the server falls back to `"admin"` as the superuser role. Our Keycloak realm uses `"admins"` (plural). **This is a mismatch.**

**Fix for `04-install-agentregistry.sh`:** Add `--set oidc.superuserRole="admins"`.

### OIDC token validation (not run — cluster not set up)

Scripts 01 and 02 had not been executed at the time of this task. The token validation steps in Task 7 Steps 5–6 were not run. The OIDC configuration in scripts 02–04 looks correct based on code inspection, with the `superuserRole` exception noted above.

When Keycloak is running, run the token validation commands from the task description to confirm:
1. `admin-user` token has `iss` containing `agentregistry`, `aud` containing both `ar-backend` and `kagent-backend`, and `groups: ["admins"]`
2. `dev-user` token has `groups: ["developers"]`

---

## 7. Script 04 Key Name Verification

Script 04 uses `--set oidc.clientSecret="$AR_BACKEND_SECRET"`. The `agentregistry-enterprise` chart `values.yaml` confirms the correct key is `oidc.clientSecret`:
```yaml
oidc:
  clientSecret: ""
```
This is correct — no change needed.

Script 04 uses `--set oidc.issuer="$KEYCLOAK_ISSUER"`. The chart confirms the correct key is `oidc.issuer`:
```yaml
oidc:
  issuer: ""
```
This is correct — no change needed.

---

## 8. Summary of Changes Required for Task 11

| File | Change |
|------|--------|
| `agentregistry/runtimes/kagent.yaml` | `spec.type: Kagent`; `config.kagentUrl` + `config.namespace: kagent` + `telemetryEndpoint`; no metadata.namespace; applied via `arctl`, not `kubectl` |
| `k8s/access-policies/developers-policy.yaml` | Use `policy.kagent-enterprise.solo.io/v1alpha1`; use `spec.action`, `spec.from.subjects`, `spec.targetRef`; move to `kagent` namespace |
| `install/03-install-kagent-enterprise.sh` | Add CRD chart install step before main chart |
| `install/04-install-agentregistry.sh` | Add `--set oidc.superuserRole="admins"` |
| `install/06-deploy-to-kagent.sh` (Task 12) | Apply `k8s/runtime-kagent.yaml` via `arctl apply`, not `kubectl apply` |
| `install/07-setup-rbac.sh` (Task 13) | Apply `k8s/access-policies/developers-policy.yaml` via `kubectl apply -n kagent`; resolve Keycloak IP for OIDC issuer in policy |
