# AgentRegistry Demo — Track A: OSS Local Setup (Requirements & Design)

> Feed this document to an agentic coding assistant (e.g. Claude Code) to scaffold and run Keith Babo's AgentRegistry demo **locally** using only public OSS artifacts.

## 1. Goal
Replicate the AI artifact-catalog demo locally: scaffold agents and MCP servers, run/test them locally, publish them to the catalog, then deploy the same catalog entries to local Docker and to a local Kubernetes cluster (kind) running kagent.

## 2. Prerequisites
- Docker Desktop (running)
- `minikube` (local Kubernetes)
- `kubectl`, `helm`
- The `arctl` CLI (AgentRegistry control CLI)

## 3. Reference Docs (public)
- Quickstart: https://aregistry.ai/docs/quickstart
- Install (Docker): https://aregistry.ai/docs/install/docker
- Install (Kubernetes/Helm): https://aregistry.ai/docs/install/kubernetes/
- Build & Publish agents: https://aregistry.ai/docs/agents/publish/
- Deploy agents to Kubernetes: https://aregistry.ai/docs/agents/deploy/kubernetes/

## 4. Steps

### 4.1 Install AgentRegistry locally (Docker)
Follow https://aregistry.ai/docs/install/docker to bring up the registry via Docker.

I like the setup of my standard demos. I recently did an agentevals setup here: `/Users/ddoyle/Development/claude/agentevals-blog-demo-claude`. I want this demo to use a similar structure.


### 4.2 Scaffold an agent
```bash
arctl agent init
```

### 4.3 Run & test locally
```bash
arctl agent run
```

### 4.4 Publish to the catalog
Follow https://aregistry.ai/docs/agents/publish/ to build and publish the agent image to the registry catalog.

### 4.5 Deploy
- **Local Docker:** deploy via Docker Compose from the catalog entry.
- **Kubernetes (kind + kagent):** load the built image into the kind cluster and deploy following https://aregistry.ai/docs/agents/deploy/kubernetes/

## 5. Known Risks / Gaps
- The `AccessPolicy` API is **not yet natively supported** in AgentRegistry — demo access policies in **kagent** instead.
- Exact demo scripts/companion labs live in an internal Solo repo (see Track B).

## 6. What to validate (acceptance)
- Agent scaffolds, runs, and responds locally.
- Agent publishes and appears in the catalog.
- Same catalog entry deploys to both Docker and kind/kagent.
