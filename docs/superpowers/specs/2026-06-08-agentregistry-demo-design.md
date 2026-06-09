# AgentRegistry Demo — Design Spec

**Date:** 2026-06-08
**Status:** Approved
**Scope:** Track A (OSS) dropped; single Enterprise demo on minikube

---

## 1. Goal

Build a reproducible local demo of Solo Enterprise for agentregistry that replicates Keith Babo's AI vision pitch. The demo shows the full agent lifecycle: scaffold → build → publish to catalog → deploy to Kubernetes (kagent) → chat → observe traces → demonstrate RBAC.

Audience: Solo sales/field, internal SE team, potential customers.

---

## 2. Decisions

| Question | Decision |
|----------|----------|
| Track structure | Single Enterprise track (no OSS Track A) |
| Kubernetes runtime | minikube with MetalLB (user's preferred pattern) |
| LLM provider | Google Gemini (ADK framework, gemini-2.5-flash) |
| Demo agent | Default ADK dice-rolling scaffold from `arctl init` |
| Demo MCP server | Default echo MCP server from `arctl mcp init` |
| Image registry | Docker Hub (`$DOCKER_USERNAME`) |
| OIDC provider | Keycloak (PostgreSQL-backed, portal demo style) |
| Keycloak config | REST API-driven realm script (portal demo pattern) |
| Enterprise features demoed | Catalog, tracing (built-in ClickHouse), RBAC/AccessPolicy |
| Future goal (not in scope) | Registry-as-MCP-server — documented in `docs/demo-rfe-registry-as-mcp.md` |

---

## 3. Architecture

```
minikube (MetalLB for LoadBalancer IPs)
│
├── namespace: keycloak
│   ├── postgres            ← Keycloak's PostgreSQL database
│   └── keycloak            ← LoadBalancer; reachable by browser + in-cluster
│
├── namespace: agentregistry-system
│   ├── agentregistry-enterprise-server            ← port-forwarded :12121
│   ├── agentregistry-enterprise-postgresql
│   ├── agentregistry-clickhouse-shard0-0          ← built-in trace storage
│   └── agentregistry-enterprise-telemetry-collector  ← built-in OTel collector
│
└── namespace: kagent
    ├── kagent-enterprise   ← Kubernetes AI runtime (OIDC-aware)
    ├── myagent-*           ← deployed from catalog by script 06
    └── myecho-mcp-*        ← deployed from catalog by script 06
```

`arctl` CLI runs on the Mac, talking to the registry via `kubectl port-forward`. Keycloak's LoadBalancer IP serves OIDC both in-browser (login/redirect) and in-cluster (token validation by the registry server).

---

## 4. Configuration

`config.env` (copied from `config.env.example`, not committed):

```bash
GOOGLE_API_KEY=<gemini-api-key>
SOLO_LICENSE_KEY=<kagent-enterprise-license-key>
DOCKER_USERNAME=<dockerhub-username>
```

**Additional prerequisite (one-time):** `gcloud auth configure-docker us-docker.pkg.dev` — needed to pull Solo's enterprise Helm charts from `us-docker.pkg.dev/solo-public/`.

---

## 5. Directory Structure

```
agentregistry-demo/
├── README.md                            # Install guide + demo walkthrough
├── config.env.example
├── install/
│   ├── 01-install-keycloak.sh           # namespace + postgres + keycloak pods
│   ├── 02-configure-keycloak-realm.sh   # REST API realm config
│   ├── 03-install-kagent-enterprise.sh  # kagent Enterprise Helm
│   ├── 04-install-agentregistry.sh      # AgentRegistry Enterprise Helm
│   ├── 05-publish-catalog.sh            # build + push + publish agent & MCP
│   ├── 06-deploy-to-kagent.sh           # Runtime resource + Deployments
│   └── 07-setup-rbac.sh                 # AccessPolicy for developers group
├── keycloak/
│   ├── keycloak-db-pv.yaml              # PV + PVC (minikube hostPath)
│   ├── keycloak-postgres.yaml           # PostgreSQL Deployment + ClusterIP Service
│   ├── keycloak-secrets.yaml            # K8s Secret: admin + DB creds
│   └── keycloak.yaml                    # Keycloak Deployment + LoadBalancer Service
├── agents/
│   └── myagent/                         # pre-scaffolded ADK dice-roll agent
│       ├── agent.yaml                   # image: docker.io/${DOCKER_USERNAME}/myagent:latest
│       ├── Dockerfile
│       ├── docker-compose.yaml
│       ├── pyproject.toml
│       └── myagent/
│           └── agent.py
├── mcp/
│   └── myecho-mcp/                      # pre-scaffolded echo MCP server
│       ├── mcp.yaml                     # image: docker.io/${DOCKER_USERNAME}/myecho-mcp:latest
│       ├── Dockerfile
│       └── myecho/
│           └── server.py
├── k8s/
│   ├── runtime-kagent.yaml              # Runtime resource (applied by script 06)
│   └── access-policies/
│       └── developers-policy.yaml       # AccessPolicy: developers group
├── scripts/
│   ├── port-forward.sh                  # port-forward agentregistry-enterprise-server :12121
│   └── get-urls.sh                      # print Keycloak + kagent UI URLs
└── docs/
    └── demo-rfe-registry-as-mcp.md      # future goal: registry-as-MCP-server demo
```

---

## 6. Install Scripts Detail

### 01-install-keycloak.sh
- `source config.env` — no API keys needed here, just validates file exists
- `kubectl create namespace keycloak --dry-run=client -o yaml | kubectl apply -f -`
- Apply `keycloak/keycloak-db-pv.yaml`, `keycloak/keycloak-secrets.yaml`, `keycloak/keycloak-postgres.yaml`
- Wait for postgres deployment to be Available
- Apply `keycloak/keycloak.yaml` (Keycloak Deployment + LoadBalancer Service)
- Wait for Keycloak rollout; poll readiness probe at `/realms/master`

### 02-configure-keycloak-realm.sh
- Determine Keycloak LoadBalancer IP via `kubectl get svc keycloak -n keycloak`
- Get Keycloak admin token (`admin-cli`, password grant)
- Create realm: `agentregistry`
- Create clients via REST API:
  - `ar-backend` (confidential)
  - `ar-cli-interactive` (public, device auth grant)
  - `ar-cli-password` (public, direct access grants)
  - `ar-ui` (public, PKCE)
  - `kagent-backend` (confidential)
  - `kagent-ui` (public, PKCE)
- Add protocol mappers to each client: `groups` (oidc-group-membership-mapper) and `ar-backend-audience` / `kagent-backend-audience` (oidc-audience-mapper)
- Create groups: `admins`, `developers`
- Create users:
  - `admin-user / password` → `admins` group
  - `dev-user / password` → `developers` group (for RBAC demo step)
- Print summary: Keycloak URL, realm name, client IDs, user credentials

### 03-install-kagent-enterprise.sh
- Read `SOLO_LICENSE_KEY` from config.env; fail fast if missing
- Determine `KEYCLOAK_ISSUER` fresh from Keycloak LoadBalancer IP (each script queries Keycloak independently so they are safe to re-run without running 02 first)
- Retrieve `KAGENT_BACKEND_SECRET` fresh from Keycloak API
- `helm upgrade --install kagent oci://us-docker.pkg.dev/solo-public/kagent-enterprise-helm/charts/kagent-enterprise` with OIDC values and license key
- Wait for kagent pods to be ready

### 04-install-agentregistry.sh
- Read config.env; determine `KEYCLOAK_ISSUER`
- Retrieve `AR_BACKEND_SECRET` fresh from Keycloak API (independent of script 03)
- `helm upgrade --install agentregistry oci://us-docker.pkg.dev/solo-public/agentregistry-enterprise/helm/agentregistry-enterprise` with OIDC values
- Wait for all agentregistry-system pods (server + postgresql + clickhouse + otel-collector)
- Print: `kubectl -n agentregistry-system port-forward svc/agentregistry-enterprise-server 12121:12121`

### 05-publish-catalog.sh
- Requires `scripts/port-forward.sh` to be running in a separate terminal before this script is started (script checks that :12121 is reachable and fails with a helpful message if not)
- `arctl configure --url http://localhost:12121`
- Login as `admin-user` using password grant (`ar-cli-password` client)
- The source `agent.yaml` and `mcp.yaml` contain `${DOCKER_USERNAME}` as a placeholder for the image reference; `envsubst` is used to render a temp file that is passed to `arctl apply`
- Build + push agent image: `docker build -t $DOCKER_USERNAME/myagent:latest agents/myagent/ && docker push $DOCKER_USERNAME/myagent:latest`
- Publish agent: `envsubst < agents/myagent/agent.yaml | arctl apply -f -`
- Build + push MCP image: `docker build -t $DOCKER_USERNAME/myecho-mcp:latest mcp/myecho-mcp/ && docker push $DOCKER_USERNAME/myecho-mcp:latest`
- Publish MCP: `envsubst < mcp/myecho-mcp/mcp.yaml | arctl apply -f -`

### 06-deploy-to-kagent.sh
- Determine kagent API URL from kagent service
- Apply `k8s/runtime-kagent.yaml` (Runtime resource pointing at kagent)
- Apply Deployment resources for myagent and myecho-mcp (with `GOOGLE_API_KEY` injected)
- Wait for pods to appear in kagent namespace

### 07-setup-rbac.sh
- Apply `k8s/access-policies/developers-policy.yaml`
- Print demo credentials summary:
  - `admin-user / password` — full access
  - `dev-user / password` — read catalog + invoke myagent only

---

## 7. Version Pins

Defined in `install/env.sh` (sourced by all install scripts):

| Component | Version |
|-----------|---------|
| Keycloak | `26.1.3` (quay.io/keycloak/keycloak) |
| kagent-enterprise Helm | latest stable at time of writing; pin in env.sh |
| agentregistry-enterprise Helm | `2026.5.4` (latest as of 2026-06-08) |

The `install/env.sh` file is committed and versioned so the demo is reproducible.

---

## 8. Keycloak Resources (portal demo style)

Follows the pattern in `ent-kgw-portal-demo`:

- **keycloak-db-pv.yaml**: PersistentVolume (hostPath on minikube) + PersistentVolumeClaim for PostgreSQL
- **keycloak-postgres.yaml**: PostgreSQL 15 Deployment + ClusterIP Service; credentials from Secret
- **keycloak-secrets.yaml**: K8s Secret with `KEYCLOAK_ADMIN`, `KEYCLOAK_ADMIN_PASSWORD`, `POSTGRES_USER`, `POSTGRES_PASSWORD`, `POSTGRES_DB`
- **keycloak.yaml**: Keycloak 26.x Deployment (postgres-backed via `KC_DB=postgres` env) + LoadBalancer Service on port 8080

---

## 9. RBAC Design

**`developers-policy.yaml`:**
```yaml
apiVersion: ar.dev/v1alpha1
kind: AccessPolicy
metadata:
  name: developers
spec:
  description: "Developers: read catalog, invoke myagent"
  principals:
    - kind: Role
      name: developers
  rules:
    - actions: ["registry:read"]
      resources:
        - kind: agent
          name: "*"
        - kind: runtime
          name: "*"
    - actions: ["runtime:invoke"]
      resources:
        - kind: agent
          name: myagent
```

**Demo narrative for RBAC step:** log out as admin-user, log in as dev-user — catalog is visible but Publish/Deploy buttons are absent; Chat with myagent works; attempting to reach any other agent's chat returns a 403.

---

## 10. README Structure

### Prerequisites table

| Tool | Notes |
|------|-------|
| `minikube` | running, MetalLB configured |
| `kubectl` | configured for minikube |
| `helm` v3.14+ | |
| `docker` | Docker Desktop running, logged in to Docker Hub |
| `arctl` | install: `curl -fsSL https://raw.githubusercontent.com/agentregistry-dev/agentregistry/main/scripts/get-arctl \| bash` |
| `envsubst` | `brew install gettext && brew link --force gettext` |
| `jq`, `curl` | |
| `gcloud` | `gcloud auth configure-docker us-docker.pkg.dev` (one-time) |
| Google API key | [aistudio.google.com/apikey](https://aistudio.google.com/apikey) |
| Solo license key | Enterprise license for kagent |
| Docker Hub account | images pushed here; cluster pulls from here |

### Install section

1. `cp config.env.example config.env` and fill in 3 values
2. Run scripts 01–07 in order (each is safe to re-run)
3. Run `scripts/port-forward.sh` in a separate terminal

### Demo walkthrough section

1. Open AgentRegistry UI at `http://localhost:12121` → log in as `admin-user / password`
2. Browse the **Catalog** → show `myagent` (ADK, Gemini, myecho-mcp dependency) and `myecho-mcp`
3. Open **Instances** → `myagent` is Running on the kagent runtime
4. Click **Open Chat** on myagent → ask it a question (e.g. "Roll a dice")
5. Open **Tracing** → show the end-to-end trace for that interaction, including token cost
6. Log out → log in as `dev-user / password` → show restricted view: catalog readable, no Publish/Deploy, Chat on myagent works
7. Log back in as `admin-user`

---

## 11. Out of Scope (this iteration)

- Track A OSS demo
- AWS Bedrock AgentCore deployment
- Track C: AgentEvals integration
- Registry-as-MCP-server (documented in `docs/demo-rfe-registry-as-mcp.md` as a future RFE)
