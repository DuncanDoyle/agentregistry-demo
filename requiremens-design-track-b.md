# AgentRegistry Demo — Track B: Enterprise / Kubernetes (Requirements & Design)

> Feed this document to an agentic coding assistant to build the **full enterprise** AgentRegistry demo (OIDC auth, central observability, AWS Bedrock).

## 1. Goal
Extend Track A with enterprise capabilities: OIDC authentication (Microsoft Entra ID or Keycloak), central observability (ClickHouse + OpenTelemetry collector), end-to-end tracing, token cost reporting, access policies, and multi-runtime deployment including AWS Bedrock AgentCore.

## 2. Prerequisites
- Everything from Track A
- AgentRegistry **Enterprise** Helm chart + enterprise `arctl` CLI (access-gated; requires Solo GCS/GitHub credentials)
- An OIDC provider: Microsoft Entra ID **or** Keycloak
- (Optional) AWS account with Bedrock AgentCore access

## 3. Internal Solo Materials
- Demo repo: `AdminTurnedDevOps/agentic-demo-repo` → path `/agentregistry-enterprise`
  - https://github.com/AdminTurnedDevOps/agentic-demo-repo/tree/main/agentregistry-enterprise
  - Key files: `install-cli.md`, `setup-keycloak.md`, `setup-entra.md`
- Pete Muir's "POC Test Plan" Google Doc (linked in internal Slack)
- Setup scripts/companion labs authored by Michael Levan and Pete Muir

Instead of using their way to setup keycloak, etc. I would like to use my own approach (as I'm more familiar with it). My Enterprise Kgateway Portal Demo has a good example of how I setup Keycloak (including it's DB) on a local minikube environment: /Users/ddoyle/Development/github/ent-kgw-portal-demo.

Also, their demo uses EntraID, which ideally I would like to avoid. Please let me know if it is possible to do everything with "just" Keycloak and what features I would be missing by not using Entra.


## 4. Steps

### 4.1 Install enterprise CLI
Follow `install-cli.md` in the internal repo (requires Solo credentials for the gated binaries).

### 4.2 Install AgentRegistry Enterprise (Helm)
Use the Enterprise Helm chart. Public Helm baseline: https://aregistry.ai/docs/install/kubernetes/

### 4.3 Configure OIDC
- **Keycloak:** follow `setup-keycloak.md`
- **Microsoft Entra ID:** follow `setup-entra.md`

### 4.4 Central observability
Deploy ClickHouse + OpenTelemetry collector to capture end-to-end traces and token costs.

### 4.5 Multi-runtime deployment
- Local Docker
- Kubernetes via kagent
- AWS Bedrock AgentCore

### 4.6 Access policies
Demo `AccessPolicy` via **kagent** (not yet native in AgentRegistry).

## 5. Known Risks / Gaps
- Enterprise binaries are **access-gated** (Solo GCS/GitHub credentials required).
- `AccessPolicy` API not native to AgentRegistry yet — use kagent.
- Some setup steps live only in the internal repo and the POC Test Plan doc; the coding agent must reconcile these against current repo structure (the old `setup.md` now 404s — repo was restructured).

## 6. What to validate (acceptance)
- OIDC login works (Entra or Keycloak).
- Traces and token costs visible in central observability.
- Same catalog entry deploys across Docker, kagent, and Bedrock AgentCore.
- Access policies enforced via kagent.