# Demo Follow-Ups and Known Issues

---

## 1. arctl CLI / server version mismatch — RESOLVED

**Resolution:** arctl moved to CalVer in v2026.6.0, matching the server's versioning scheme. The old `get-arctl` script installed v0.3.3 (SemVer, pre-rewrite), which was missing `apply`, `login`, `deploy` and other commands entirely.

Install the correct version:
```bash
curl -sSL https://storage.googleapis.com/agentregistry-enterprise/install.sh | ARCTL_VERSION=v2026.6.0 sh
export PATH=$HOME/.arctl/bin:$PATH
```

The install scripts (`05-publish-catalog.sh`, `06-deploy-to-kagent.sh`) currently bypass arctl and call `POST /v0/apply` via curl directly. This works fine. If you want to switch to arctl commands, v2026.6.0 supports `arctl apply`, `arctl user login`, and `arctl runtime setup` — but the curl approach has been tested and is reliable.

---

## 2. MCP server transport for containerized deployment — RESOLVED

**Resolution:** kagent runs MCP servers as co-located pods (one per agent deployment) and injects an agentgateway sidecar that bridges stdio to HTTP on localhost:3000. Separate pod boundaries are not an issue — the stdio transport works because agentgateway handles the cross-pod communication transparently. See `docs/platforms.md` section 5 for the full explanation.

---

## 3. GOOGLE_API_KEY injection for deployed agent — RESOLVED (with caveat)

**Resolution:** The `DeploymentSpec.env` map in the `ar.dev/v1alpha1 / Deployment` resource handles env injection. The deployment YAML passes `GOOGLE_API_KEY` via `spec.env` as a plain literal string; AgentRegistry includes it in the generated kagent Agent CR, and kagent injects it into the pod at runtime.

**Caveat:** The `google-api-key` Kubernetes Secret created in script 06 (and demo walkthrough step 6) is never actually consumed. The `spec.env` field is defined in the OpenAPI spec as `map[string]string` — plain key/value pairs only, no secretRef support. The secret creation step is a leftover and should be removed from both the install script and the demo walkthrough. See item 7 below for the follow-up feature request.

---

## 4. arctl deployments create — RESOLVED

**Resolution:** Script 06 uses `POST /v0/apply` with an `ar.dev/v1alpha1 / Deployment` YAML directly, which works correctly. No need for `arctl deployments create`. See `docs/platforms.md` section 4 for what the Deployment CR does.

---

## 6. Virtual runtime — purpose unconfirmed

**Status:** Inference only; docs page returns 404

`virtual-default` (type `Virtual`) is the only runtime seeded at server startup. It has no config — no endpoint, no namespace, nothing. Our working hypothesis:

- **Kagent** = full lifecycle management. AgentRegistry deploys the agent as a Kubernetes workload via the kagent controller and manages its lifecycle.
- **Virtual** = catalog-only registration for agents that are already running externally. AgentRegistry handles discovery, routing, and RBAC but does not manage the deployment. You'd point it at an existing A2A-compatible endpoint.

Supporting evidence: `virtual-default` has zero config (nothing to deploy to), is always available (seeded at startup), and the AgentRegistry server exposes an MCP endpoint on port 31313 (seen in startup logs) which likely serves agents registered against the Virtual runtime.

**Follow-up:** Find documentation or source that confirms what `type: Virtual` means and whether it supports registering an existing A2A endpoint. Also check what `type: Local` and `type: Kubernetes` do — the quickstart docs mention `kubernetes-default` and `local` as default runtimes, but only `virtual-default` is seeded in our server version.

---

## 8. kagent OBO/STS setup — RESOLVED

**Resolution:** kagent requires a pre-existing Kubernetes secret named `jwt` in its namespace containing an RSA private key. The controller's `obo-jwt` reconciler watches for this secret and uses the key to sign On-Behalf-Of tokens so agents can act on behalf of the authenticated user. Without the secret the obo-jwt handler never loads a key and all A2A chat requests fail with `"obo token handler not ready"`.

The fix is a one-time `kubectl create secret` before or after the helm install — see `install/03-install-kagent-enterprise.sh`. The controller logs `"updated OBO signing key"` on startup once the secret exists.

**Why we missed it:** Our install script was written from the helm chart values alone. The `jwt` secret prerequisite is only documented in the quickstart guide (https://docs.solo.io/agentregistry/latest/quickstart/kagent/), not in the chart itself.

**Dead ends explored before finding the fix:**
- `skipOBO: true` under `oidc:` in the kagent helm values — sets `SKIP_OBO=true` in the `kagent-enterprise-config` configmap, but `skipOBO` is nested under `oidc:` in the chart schema (not top-level). Setting it top-level is silently ignored.
- AgentRegistry `"Token provider: disabled (encryption key not set)"` log — related but separate; the AgentRegistry STS is a different component from kagent's OBO JWT handler.

---

## 7. AgentRegistry Deployment secretRef support — missing feature

**Status:** Confirmed missing; follow-up needed

The `spec.env` field in the `ar.dev/v1alpha1 / Deployment` API is a plain `map[string]string`. Verified via `GET /openapi.yaml`:

```yaml
env:
  additionalProperties:
    type: string
  type: object
```

There is no way to reference a Kubernetes Secret from a Deployment — values must be literal strings. This means API keys, credentials, and other secrets passed through `spec.env` are stored as plaintext in AgentRegistry's datastore and written verbatim into the generated kagent Agent CR.

**Why this matters:** Any operator deploying agents to production needs to manage secrets securely. Without secretRef support, teams are forced to either (a) pass secrets as plaintext env vars through AgentRegistry, or (b) bypass AgentRegistry entirely and patch the kagent CR manually after deployment — both are unacceptable for production use.

**What good looks like:** `spec.env` should support a secretRef variant alongside literal values, e.g.:

```yaml
env:
  GOOGLE_API_KEY:
    secretRef:
      name: google-api-key
      key: GOOGLE_API_KEY
```

AgentRegistry would then translate this into a proper `valueFrom.secretKeyRef` in the generated kagent Agent CR instead of embedding the raw value.

**Follow-up:** Raise this with the AgentRegistry team / file a feature request. Check whether `spec.runtimeConfig` or another field already provides an escape hatch for this.

---

## 5. OIDC token validation — not run against live cluster

**Status:** Skipped (cluster not set up at time of Task 7)

Task 7 (post-install schema discovery) included OIDC token validation steps that were skipped because Keycloak was not yet installed. The token claim structure has since been partially verified (we confirmed `groups` and dual `aud` claims during the "Account is not fully set up" debugging), but a full end-to-end token validation against both AgentRegistry and kagent has not been done.

**Follow-up:** After a complete install run (scripts 01–07), run the token validation steps from `docs/auth.md` section 5 to confirm both services accept the tokens correctly.

---

## 9. `arctl init mcp` generates incorrect schema — open

**Status:** Active workaround in place (`docs/demo-walkthrough-manual.md` step 8)

`arctl init mcp` scaffolds an `mcp.yaml` using `spec.source.package.origin.type`/`origin.identifier` nesting and HTTP transport, but the server API requires flat `spec.source.package.registryType`/`identifier` fields and stdio transport. The scaffolded file fails validation with `registryType: required field missing; identifier: required field missing`.

**Workaround:** The demo walkthrough overwrites the scaffolded file with a heredoc containing the correct schema. When this bug is fixed upstream, the workaround reduces to a simple `sed` on the image name (same as the agent step).

**Follow-up:** File a bug against arctl and link it here. Remove the workaround from the walkthrough once a fixed arctl version is available.
