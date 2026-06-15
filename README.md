# AgentRegistry Demo

A reproducible local demo of **Solo Enterprise for AgentRegistry**.

The demo shows the full agent lifecycle: scaffold → build → publish to catalog → deploy to kagent → chat → observe traces → demonstrate RBAC.

## Architecture

```
minikube (MetalLB)
├── namespace: keycloak              — Keycloak 26 + PostgreSQL (OIDC provider)
├── namespace: agentregistry-system  — AgentRegistry Enterprise (catalog, tracing, RBAC)
└── namespace: kagent                — kagent Enterprise (K8s AI runtime) + deployed agents
```

## Prerequisites

| Tool | Notes |
|------|-------|
| `minikube` | Running with MetalLB configured |
| `kubectl` | Configured for minikube context |
| `helm` v3.14+ | |
| `docker` | Docker Desktop running, logged in to Docker Hub |
| `arctl` | `curl -sSL https://storage.googleapis.com/agentregistry-enterprise/install.sh \| ARCTL_VERSION=v2026.6.0 sh && export PATH=$HOME/.arctl/bin:$PATH` |
| `envsubst` | macOS: `brew install gettext && brew link --force gettext` |
| `jq`, `curl` | macOS: `brew install jq` |
| `gcloud` | One-time: `gcloud auth configure-docker us-docker.pkg.dev` then `gcloud auth print-access-token \| helm registry login -u oauth2accesstoken --password-stdin us-docker.pkg.dev` |
| Google API key | [aistudio.google.com/apikey](https://aistudio.google.com/apikey) |
| Solo license key | Enterprise license for kagent |
| Docker Hub account | Images are pushed here and pulled by the cluster |

### MetalLB quick setup (if not already done)

```bash
minikube addons enable metallb
minikube addons configure metallb
# Enter an IP range from your minikube subnet, e.g. 192.168.49.100-192.168.49.120
```

## Installation

### 1. Configure

```bash
cp config.env.example config.env
# Edit config.env — fill in GOOGLE_API_KEY, SOLO_LICENSE_KEY, DOCKER_USERNAME
```

### 2. Run install scripts in order

Each script is idempotent and safe to re-run.

```bash
./install/01-install-keycloak.sh
./install/02-configure-keycloak-realm.sh
./install/03-install-kagent-enterprise.sh
./install/04-install-agentregistry.sh
```

### 3. Start the port-forward (keep this terminal open for the rest of the demo)

```bash
./scripts/port-forward.sh
```

### 4. Publish agents and deploy

```bash
./install/05-publish-catalog.sh
./install/06-deploy-to-kagent.sh
./install/07-setup-rbac.sh
```

### 5. Print URLs and credentials

```bash
./scripts/get-urls.sh
```

## Demo Walkthrough

### 1 — Browse the Catalog

Open `http://localhost:12121` → log in as **admin-user / password** → navigate to **Catalog**.

Show `myagent` (ADK, Gemini 2.5 Flash, depends on myecho-mcp) and `myecho-mcp`.

### 2 — Check Instances

Navigate to **Instances** → `myagent` is Running on the kagent runtime.

### 3 — Chat

Click **Open Chat** on myagent → ask: *"Roll a dice"*

The agent calls the roll_dice tool and reports the result.

### 4 — Tracing

Navigate to **Tracing** → open the trace for the dice-roll interaction. Show the end-to-end span including token cost and latency breakdown.

### 5 — RBAC

Log out → log in as **dev-user / password**.

- Catalog is visible
- **Publish** and **Deploy** buttons are absent
- Chat with myagent works
- Any other restricted action returns 403

Log back in as **admin-user** to restore full access.

## Repository layout

```
install/            01–07 numbered install scripts + env.sh version pins
keycloak/           K8s manifests for Keycloak + PostgreSQL
agents/             pre-scaffolded ADK dice-roll agent (myagent)
mcp/                pre-scaffolded echo MCP server (myecho-mcp)
agentregistry/      AgentRegistry CRs (Runtime, Deployment) — applied via /v0/apply, not kubectl
  runtimes/         ar.dev/v1alpha1 Runtime resources
  deployments/      ar.dev/v1alpha1 Deployment resources
k8s/                Pure Kubernetes CRs applied via kubectl
  access-policies/  policy.kagent-enterprise.solo.io AccessPolicy resources
scripts/            port-forward.sh, get-urls.sh
docs/               discoveries, auth/platform notes, future RFEs
```
