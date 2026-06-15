# Demo Setup vs Official Docs

This document records how our local minikube demo differs from the setup described in the [official AgentRegistry quickstart](https://docs.solo.io/agentregistry/latest/quickstart/kagent/), so the differences are easy to reason about when comparing behaviour or following new docs.

---

## Installation approach

The official docs use a single umbrella Helm chart that installs kagent and AgentRegistry together in one namespace:

```bash
helm upgrade -i kagent-mgmt \
  oci://us-docker.pkg.dev/solo-public/solo-enterprise-helm/charts/management \
  -n kagent --create-namespace \
  --version "$KAGENT_ENT_VERSION" \
  --set products.kagent.enabled=true \
  --set products.agentregistry.enabled=true \
  ...
```

We install two separate charts into two separate namespaces:

| Script | Chart | Namespace | Version |
|--------|-------|-----------|---------|
| `03-install-kagent-enterprise.sh` | `kagent-enterprise-crds` + `kagent-enterprise` | `kagent` | `0.4.5` |
| `04-install-agentregistry.sh` | `agentregistry-enterprise` | `agentregistry-system` | `2026.5.4` |

The `management` chart is a newer unified installer. It likely appeared at or after v0.4.0. When this demo was set up (v0.4.5), the separate-chart path was what was available and tested.

---

## Resulting pods

**Official docs (management chart, everything in `kagent`):**

```
kagent-mgmt-clickhouse-shard0-0         # ClickHouse for trace storage
solo-enterprise-telemetry-collector-0   # OTel collector
solo-enterprise-ui-...                  # UI (5 containers — combined kagent+AR UI)
```
Plus kagent controller pods (not shown in the quickstart snippet).

**Our demo (two charts, two namespaces):**

In `kagent`:
```
kagent-controller-...                   # kagent Agent/MCPServer reconciler
kagent-postgresql-...                   # kagent's internal state store
kmcp-enterprise-controller-manager-...  # MCP server lifecycle controller
```

In `agentregistry-system`:
```
agentregistry-enterprise-server-...     # AgentRegistry API + UI
agentregistry-enterprise-postgresql-... # AR catalog store
agentregistry-clickhouse-shard0-0       # ClickHouse for trace storage
agentregistry-enterprise-telemetry-collector-... # OTel collector
```

---

## Functional equivalence

All the same components are present; they're just split across two namespaces instead of one:

| Component | Docs | Our demo |
|-----------|------|----------|
| kagent controller | `kagent` ns | `kagent` ns |
| kmcp controller | `kagent` ns | `kagent` ns |
| AR API + UI | `solo-enterprise-ui` (5 containers) | `agentregistry-enterprise-server` |
| ClickHouse | `kagent` ns | `agentregistry-system` ns |
| OTel collector | `kagent` ns | `agentregistry-system` ns |
| AR PostgreSQL | `kagent` ns (embedded) | `agentregistry-system` ns |
| kagent PostgreSQL | `kagent` ns | `kagent` ns |

Nothing is missing functionally. The `solo-enterprise-ui` in the docs (5 containers) may be a newer, more integrated UI experience — our `agentregistry-enterprise-server` serves the same purpose but may look different.

---

## Version difference

The docs quickstart appears to target kagent `0.4.0`; we run `0.4.5`. Minor version bumps in this range are likely additive, but chart structure and default values may differ. When troubleshooting against the docs, check whether a discrepancy is a version difference or a chart-split difference first.

---

## OIDC configuration

The docs configure OIDC with `--set-string ui.backend.oidc.clientId=kagent-backend` — values nested under `ui.backend` and `ui.frontend`, reflecting the unified chart's combined UI.

Our scripts configure OIDC separately per chart, using the values structure of each individual chart. See `docs/auth.md` for details.
