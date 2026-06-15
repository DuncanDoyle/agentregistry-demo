# Platform Responsibilities and Separation of Concerns

This document describes the roles of each platform in the AgentRegistry demo, what each one owns, and how they interact. It is meant to grow as the demo evolves and new integrations are added.

---

## Platform Map

```
┌─────────────────────────────────────────────────────────────────┐
│  Developer / Sales Engineer                                     │
│  (browser, arctl CLI)                                           │
└────────────┬────────────────────────────────────────────────────┘
             │  OIDC tokens (Keycloak)
             ▼
┌─────────────────────────────────────────┐
│  AgentRegistry Enterprise               │   namespace: agentregistry-system
│                                         │
│  • Catalog (agent + MCP definitions)    │   ar.dev/v1alpha1 resources
│  • Runtime registry                     │   stored in PostgreSQL
│  • Deployment orchestration             │
│  • Tracing UI (ClickHouse + OTel)       │
│  • RBAC (publish / deploy / manage)     │
└────────────┬────────────────────────────┘
             │  arctl / A2A protocol
             ▼
┌─────────────────────────────────────────┐
│  kagent Enterprise                      │   namespace: kagent
│                                         │
│  • Kubernetes AI runtime                │   kagent.dev/v1alpha2 CRDs
│  • Agent + MCP lifecycle management     │
│  • A2A protocol endpoint (:8083)        │
│  • OIDC token validation                │
│  • AccessPolicy enforcement             │
└────────────┬────────────────────────────┘
             │  pod scheduling (kubelet)
             ▼
┌──────────────────┐   ┌───────────────────┐
│  myagent pod     │──▶│  myecho-mcp pod   │
│  (ADK / Gemini)  │   │  (FastMCP)        │
│  namespace: kagent    namespace: kagent  │
└──────────────────┘   └───────────────────┘
             │  Gemini API
             ▼
      Google AI Studio
```

---

## 1. AgentRegistry Enterprise

**Role:** The catalog and control plane for agents. Knows *what* exists, *who* can use it, and *where* it runs — but does not run agent workloads itself.

### Responsibilities

| Area | Description |
|------|-------------|
| **Catalog** | Stores `Agent` and `MCPServer` definitions as `ar.dev/v1alpha1` resources in its internal PostgreSQL. These are the source of truth for what agents and MCP servers exist and how they should be deployed. |
| **Runtime registry** | Knows about available runtimes (e.g., the kagent runtime). A `Runtime` resource registers a runtime with the catalog. |
| **Deployment orchestration** | Translates catalog entries into runtime-specific workloads via `arctl deploy`. It reads the `Agent` catalog entry and creates the corresponding kagent CRD in Kubernetes. |
| **Observability** | Built-in ClickHouse (StatefulSet) and OTel collector (Deployment) in `agentregistry-system`. Traces from agent invocations flow here and are surfaced in the UI. |
| **RBAC** | Controls who can publish, deploy, and manage catalog entries. Based on OIDC group claims. `admins` group maps to superuser access. |
| **UI** | Catalog browser, instance view, chat interface, trace viewer — all served from `agentregistry-enterprise-server` on port 12121. |

### What it owns

AgentRegistry resources are **not** Kubernetes CRDs. They live in the AgentRegistry PostgreSQL database and are managed exclusively through `arctl`:

- `ar.dev/v1alpha1 / Agent` — catalog entry describing an agent (image, framework, model, MCP dependencies, env)
- `ar.dev/v1alpha1 / MCPServer` — catalog entry describing an MCP server
- `ar.dev/v1alpha1 / Runtime` — registers a runtime (e.g., kagent) so AgentRegistry knows where to deploy

### What it does NOT do

- AgentRegistry does not run agent workloads. It delegates that entirely to kagent.
- AgentRegistry does not enforce fine-grained invocation-level access control. That is done by kagent's `AccessPolicy` CRDs.

---

## 2. kagent Enterprise

**Role:** The Kubernetes AI runtime. Knows *how* to run agents and MCP servers as Kubernetes workloads, and enforces *who can invoke them* at request time.

### Responsibilities

| Area | Description |
|------|-------------|
| **Workload lifecycle** | Watches `Agent` and `MCPServer` CRDs in the `kagent` namespace and creates/manages the corresponding pods. |
| **A2A protocol** | Exposes an HTTP API on port 8083 (`kagent-controller.kagent.svc.cluster.local:8083`) implementing the Agent-to-Agent (A2A) protocol. This is how AgentRegistry and users invoke agents. |
| **OIDC token validation** | Validates Bearer tokens on every inbound API request. Reads `OIDC_ISSUER` and `OIDC_CLIENT_ID` from `kagent-enterprise-config` ConfigMap; reads the client secret from `kagent-enterprise-oidc-secret`. |
| **Role mapping** | Maps Keycloak group claims to internal kagent roles using the `rbac-config-kagent-enterprise` ConfigMap (e.g., `admins` → `global.Admin`). |
| **AccessPolicy enforcement** | Evaluates `AccessPolicy` CRDs to control which users/groups can invoke which agents. |
| **MCP server management** | A separate controller (`kmcp-enterprise-controller-manager`) handles MCP server lifecycle (`mcpservers.kagent.dev` CRDs). |

### What it owns (Kubernetes CRDs)

All of these are true Kubernetes CRDs, managed with `kubectl`:

| CRD | Purpose |
|-----|---------|
| `agents.kagent.dev` | Defines a running agent workload. Two types: `Declarative` (kagent manages the agent logic) and `BYO` (bring your own container). |
| `mcpservers.kagent.dev` | Defines a running MCP server workload. |
| `agentharnesses.kagent.dev` | Wires agents and MCP servers together at runtime. |
| `modelconfigs.kagent.dev` | Defines LLM model configurations (provider, model name, parameters). |
| `modelproviderconfigs.kagent.dev` | Configures LLM provider credentials and endpoints. |
| `memories.kagent.dev` | Persistent memory backends for stateful agents. |
| `remotemcpservers.kagent.dev` | References MCP servers running outside the cluster. |
| `sandboxagents.kagent.dev` | Sandboxed agent execution environments. |
| `toolservers.kagent.dev` | Tool server definitions. |
| `accesspolicies.policy.kagent-enterprise.solo.io` | Fine-grained invocation-level access control (Solo Enterprise extension). |

### Two kinds of kagent Agent

The `spec.type` field of `agents.kagent.dev` determines who provides the agent logic:

**`Declarative`** — kagent owns the agent runtime. You provide `systemMessage`, `tools`, `modelConfig`, and other parameters in the CRD spec. kagent creates a workload running its own built-in agent framework. Useful for lightweight agents that fit the kagent model configuration model.

**`BYO` (Bring Your Own)** — you own the agent runtime. You supply a `deployment` spec (image, env, ports). kagent creates the pod and manages its lifecycle, but all agent logic runs inside your container. Our `myagent` ADK dice-roller is this type — kagent just starts the container; the ADK framework inside it handles Gemini calls and tool execution.

---

## 3. The AgentRegistry Agent CR vs. the kagent Agent CR

This is the most common point of confusion. They share a name but are entirely different things:

| | AgentRegistry Agent | kagent Agent |
|--|---------------------|--------------|
| **API** | `ar.dev/v1alpha1 / Agent` | `kagent.dev/v1alpha2 / Agent` |
| **Storage** | AgentRegistry PostgreSQL (not a K8s CRD) | Kubernetes etcd |
| **Applied with** | `arctl apply` | `kubectl apply` (or created by `arctl deploy`) |
| **What it represents** | Catalog entry — what the agent *is* | Runtime instance — what is *running* |
| **Effect when created** | Nothing starts; it's metadata | kagent controller starts the workload pod |
| **Contains** | Image, framework, model, MCP dependencies, env spec | Deployment spec, tool configuration, model config reference, memory config |

**The relationship:** `arctl deploy myagent --runtime kagent` reads the AgentRegistry catalog entry and creates a kagent `Agent` CR in Kubernetes. The kagent controller then starts the pod. The two CRs remain linked: if you update the catalog entry and redeploy, a new kagent CR is created (or updated).

---

## 4. The AgentRegistry Deployment CR

`ar.dev/v1alpha1 / Deployment` is the AgentRegistry resource that instructs AgentRegistry to start a catalog entry on a specific runtime. It is the bridge between the catalog and the runtime layer.

```yaml
apiVersion: ar.dev/v1alpha1
kind: Deployment
metadata:
  name: myagent
spec:
  targetRef:
    kind: Agent
    name: myagent          # must already exist in the catalog
  runtimeRef:
    kind: Runtime
    name: kagent   # registered by script 06; points to the in-cluster kagent runtime
  env:
    GOOGLE_API_KEY: "..."  # injected into the workload pod at deploy time
```

**What happens when AgentRegistry processes this resource:**

1. AgentRegistry resolves the `targetRef` — reads the `Agent` catalog entry from PostgreSQL (image, framework, MCP dependencies, model spec).
2. AgentRegistry resolves the `runtimeRef` — reads the `Runtime` record to find the target runtime (in our case, the in-cluster kagent controller).
3. AgentRegistry translates the catalog entry into a kagent-native CR (`agents.kagent.dev / Agent`, type `BYO`) and applies it in the `kagent` namespace via the runtime's Kubernetes connection.
4. The kagent controller watches for new `agents.kagent.dev` CRs, creates the pod, and manages its lifecycle.
5. AgentRegistry polls kagent for workload status and surfaces it in the **Instances** UI view.

The `Deployment` resource is stored in AgentRegistry's PostgreSQL (not in Kubernetes etcd). It is applied via `POST /v0/apply` with a Bearer token, not via `kubectl apply`.

**Relationship to `arctl deploy`:** In principle, `arctl deploy myagent --runtime kagent` would create this `Deployment` record on your behalf. In practice, our version of `arctl` (v0.3.3) does not have this command, so we POST the YAML directly via `install/06-deploy-to-kagent.sh`.

---

## 5. How MCP Servers Are Deployed and Wired to Agents

### Two deployment patterns

The MCP spec supports two transport models, and kagent supports both:

**Co-located / stdio (what this demo uses)**
The MCP server runs as a separate pod alongside the agent. Communication is over stdio (stdin/stdout), bridged by the agentgateway sidecar to HTTP on `localhost:3000`. Each agent deployment gets its own private MCP server instance. This mirrors the original MCP pattern — what Claude Desktop does with local tools.

**Remote / HTTP**
The MCP server runs as a standalone service reachable over the network via SSE or Streamable HTTP (the MCP 2025-11-25 spec's primary transport for multi-client use). Multiple agents connect to the same server. kagent supports this via the `remotemcpservers.kagent.dev` CRD. Use this for shared tool sets (databases, ticketing systems, APIs) that multiple agents should share without spinning up a copy per agent.

### What gets created when you deploy an agent with MCP dependencies

When AgentRegistry processes the `myagent` Deployment, it sees `spec.mcpServers` in the Agent catalog entry. For each MCP dependency it creates a **dedicated kagent MCPServer CR** named `<mcp-name>-<agent-name>` (e.g. `myecho-mcp-myagent`), annotated with `aregistry.ai/deployment-id: <agent-name>`.

This results in two MCPServer CRs in this demo:

| CR name | Created by deployment | Purpose |
|---------|-----------------------|---------|
| `myecho-mcp-myecho-mcp` | the `myecho-mcp` Deployment | standalone deployment of the MCP server itself |
| `myecho-mcp-myagent` | the `myagent` Deployment | dedicated instance co-located with myagent |

The agent uses the dedicated instance (`myecho-mcp-myagent`). The standalone instance (`myecho-mcp-myecho-mcp`) is created by the explicit MCP Deployment and could serve other agents or direct invocations.

### kagent does not call AgentRegistry at runtime

This is an important boundary. When AgentRegistry translates a Deployment into kagent CRs, it reads the MCP server catalog entry from its own PostgreSQL and writes the full image reference directly into the generated `MCPServer` CR (`spec.deployment.image`). By the time kagent sees the CR, it is entirely self-contained — kagent pulls the container image directly from the container registry (Docker Hub in this demo) and has no awareness of AgentRegistry at runtime.

```
AgentRegistry  →  reads MCPServer catalog entry (image, runtimeArgs, transport)
               →  writes fully-resolved kagent MCPServer CR to Kubernetes
kagent         →  sees CR, pulls image from Docker Hub, starts pod
               (never calls AgentRegistry again)
```

AgentRegistry is the translator. kagent is the executor. The two platforms only interact at deploy time via the Kubernetes API.

---

## 6. The Agent Workloads

The actual agent code runs as plain Kubernetes pods in the `kagent` namespace, managed by the kagent controller.

### myagent (BYO, ADK)

- **Image:** `docker.io/$DOCKER_USERNAME/myagent:latest`
- **Framework:** Google ADK (`adk api_server`)
- **Port:** 8080 (HTTP, serving the ADK API endpoint)
- **LLM:** Gemini 2.5 Flash via Google AI Studio (API key injected from the `google-api-key` K8s Secret)
- **MCP dependency:** calls `myecho-mcp` for the `echo` tool
- **Awareness of kagent/AgentRegistry:** none — it is a plain HTTP server that the A2A protocol calls into

### myecho-mcp (MCP server)

- **Image:** `docker.io/$DOCKER_USERNAME/myecho-mcp:latest`
- **Framework:** FastMCP (`python -m myecho.server`)
- **Transport:** stdio (MCP standard)
- **Tools:** a single `echo(message) → message` tool
- **Purpose:** demo dependency; shows MCP tool integration in traces

---

## 5. How the Platforms Interact

### Publishing an agent to the catalog

```
Developer runs: arctl apply -f agent.yaml

arctl → POST /api/v1/agents  (AgentRegistry server, port 12121)
         Bearer token: admin-user JWT
         Body: Agent spec (image, framework, model, MCP deps)

AgentRegistry → stores Agent record in PostgreSQL
              ← 200 OK

Catalog now shows myagent. No workload running yet.
```

### Deploying from catalog to kagent

```
Developer runs: install/06-deploy-to-kagent.sh
  (posts agentregistry/deployments/myagent-deployment.yaml to /v0/apply)

curl → POST http://localhost:12121/v0/apply
        Authorization: Bearer <admin-user JWT>
        Body: ar.dev/v1alpha1 / Deployment resource

AgentRegistry → stores Deployment record in PostgreSQL
              → reads Agent catalog entry (image, framework, MCP deps)
              → reads Runtime record (kubernetes-default → in-cluster kagent)
              → translates to kagent Agent CR (type: BYO) with env injected
              → applies kagent Agent CR: kubectl apply -n kagent -f <generated>

kagent controller → watches agents.kagent.dev
                  → sees new Agent CR
                  → creates pod: myagent container
                  → pod pulls image, starts ADK server on :8080

AgentRegistry UI → polls kagent for pod status
                → shows myagent as Running in Instances view
```

### User invokes an agent (chat)

```
User → AgentRegistry UI (browser, PKCE token via ar-ui client)
     → POST /api/v1/agents/myagent/invoke  (AgentRegistry server)
       Bearer token: user JWT (aud: [ar-backend, kagent-backend])

AgentRegistry → validates token (aud: ar-backend ✓)
              → forwards request to kagent A2A endpoint:
                POST http://kagent-controller.kagent.svc.cluster.local:8083/...
                  Bearer token: same user JWT (or exchanged token via OBO)

kagent controller → validates token (aud: kagent-backend ✓)
                  → maps groups claim to role (admins → global.Admin)
                  → evaluates any AccessPolicy for this agent
                  → routes request to myagent pod on :8080

myagent (ADK) → calls Gemini API with user message
              → Gemini decides to call roll_dice tool
              → ADK executes roll_dice(), returns result
              → Gemini produces final response

Response flows back up the chain to the user's browser.

Trace: myagent pod → OTel collector → ClickHouse → AgentRegistry UI
```

---

## 6. RBAC Split

Authorization is enforced at two layers by two different platforms:

| Layer | Enforced by | Mechanism | Controls |
|-------|------------|-----------|----------|
| Catalog / platform | AgentRegistry | `oidc.superuserRole` + internal role system | Who can publish agents, register runtimes, manage the catalog |
| Invocation | kagent | `AccessPolicy` CRDs + role mapping ConfigMap | Who can invoke specific agents or MCP servers at runtime |

A user in `admins` gets `global.Admin` in kagent (via `rbac-config-kagent-enterprise`) and superuser in AgentRegistry (via `oidc.superuserRole`). A user in `developers` gets no kagent role by default but can be granted invocation rights on specific agents via `AccessPolicy`.

---

## 7. Observability: Where Traces Come From

Traces are generated by the agent workloads themselves (OTel instrumentation in ADK/Gemini SDK) and collected by the built-in AgentRegistry OTel collector:

```
myagent pod
  (OTel SDK auto-instrumentation via ADK/Gemini)
  → OTLP export → agentregistry-enterprise-telemetry-collector
                → agentregistry-clickhouse-shard0 (ClickHouse StatefulSet)
                → AgentRegistry server reads from ClickHouse
                → rendered in Tracing UI
```

Note: OTel tracing in the kagent controller itself is currently disabled (`OTEL_TRACING_ENABLED: false` in `kagent-controller` ConfigMap). Traces originate from the agent pods, not from the kagent control plane.

---

## 8. Open Questions / Future Sections

- **How does `arctl deploy` communicate back when the workload is running?** Does it poll kagent, or does AgentRegistry watch the kagent Agent CR status?
- **Declarative agents in practice** — what does a kagent-native declarative agent look like, and when would you choose it over BYO?
- **AgentHarness** — the `agentharnesses.kagent.dev` CRD wires agents and MCP servers together; how does this relate to the `mcpServers` dependency in the AgentRegistry catalog entry?
- **Multi-runtime** — can AgentRegistry manage agents on multiple runtimes simultaneously (e.g., kagent on two different clusters)? What does the Runtime resource look like for a remote cluster?
- **OBO between AgentRegistry and kagent** — when AgentRegistry forwards a user invocation to kagent, is it passing the user's token directly (audience allows it) or exchanging it first?
