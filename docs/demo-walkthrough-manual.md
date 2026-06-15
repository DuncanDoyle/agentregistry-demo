# Manual Demo Walkthrough

A step-by-step guide for running the AgentRegistry demo manually using `arctl` and `kubectl`. Follows the same incremental flow as the [official quickstart](https://docs.solo.io/agentregistry/latest/quickstart/kagent/): deploy a working agent first, interact with it, then add an MCP server and wire it in.

All scaffolded projects go into `workspace/` (gitignored), so you work with real newly-created artifacts rather than the pre-built ones in `agents/` and `mcp/`.

---

## Prerequisites

- minikube running: `minikube status -p agentregistry-demo`
- Scripts 01–04 completed (Keycloak, kagent, AgentRegistry installed)
- Port-forward active in a separate terminal: `./scripts/port-forward.sh`
- `arctl` v2026.6.0+ in PATH: `arctl version` — must be the CalVer release, not the old v0.3.3 at `/usr/local/bin/arctl`. Check with `which arctl`; if it resolves to `/usr/local/bin`, open a new shell (v2026.6.0 is installed at `~/.arctl/bin`).
- `config.env` populated with `DOCKER_USERNAME`, `GOOGLE_API_KEY`, `SOLO_LICENSE_KEY`
- Catalog reset (clean state): `./scripts/reset-catalog.sh`

---

## Step 1: Log in

```bash
source scripts/arctl-login.sh
```

This sources `scripts/set-env.sh` (which exports `DOCKER_USERNAME`, `GOOGLE_API_KEY`, and `MINIKUBE_PROFILE` from `config.env`) and then logs in to AgentRegistry and exports `ARCTL_API_TOKEN`. All subsequent steps rely on these variables being set.

The token expires in ~5 minutes. Re-run this command whenever `arctl` starts returning 401 errors.

Verify: `arctl user whoami`

---

## Step 2: Register the kagent runtime

```bash
arctl apply -f agentregistry/runtimes/kagent.yaml
```

Verify: `arctl get runtimes`

---

## Step 3: Create a working directory

```bash
mkdir -p workspace && cd workspace
```

All scaffolded projects live here. To start fresh: `cd .. && rm -rf workspace && mkdir workspace && cd workspace`.

---

## Step 4: Scaffold the agent

```bash
arctl init agent myagent \
  --framework adk \
  --language python \
  --model-provider gemini \
  --model-name gemini-2.5-flash
```

This generates a complete ADK agent project. Show what was created:

```bash
ls myagent/
cat myagent/agent.yaml
```

The scaffolded `myagent/myagent/agent.py` already includes `roll_die` and `check_prime` tools — ready to use without any code changes.

**Fix the image reference** (scaffold defaults to `localhost:5001`):

```bash
[[ -n "$DOCKER_USERNAME" ]] || { echo "ERROR: DOCKER_USERNAME is not set — run: source scripts/set-env.sh"; exit 1; }
sed -i '' "s|localhost:5001/myagent:latest|$DOCKER_USERNAME/myagent:latest|g" \
  myagent/agent.yaml
```

---

## Step 5: Build and publish the agent

**Build the image:**

```bash
arctl build myagent/ --image "$DOCKER_USERNAME/myagent:latest"
```

**Load into minikube:**

```bash
minikube image load "$DOCKER_USERNAME/myagent:latest" -p "$MINIKUBE_PROFILE"
```

**Publish to the catalog:**

```bash
arctl apply -f myagent/agent.yaml
```

Expected: `✓ Agent/myagent (latest) configured`

Show in the UI: **Catalog** → Agents → `myagent`.

---

## Step 6: Deploy the agent

The OIDC token from Step 1 expires in ~5 minutes. Steps 2–5 typically take longer than that in a live demo, so refresh the token before deploying:

```bash
source scripts/arctl-login.sh
```

Then deploy:

```bash
arctl apply -f - << EOF
apiVersion: ar.dev/v1alpha1
kind: Deployment
metadata:
  name: myagent
spec:
  targetRef:
    kind: Agent
    name: myagent
    tag: latest
  runtimeRef:
    kind: Runtime
    name: kagent
  env:
    GOOGLE_API_KEY: "$GOOGLE_API_KEY"
EOF
```

**Watch the pod come up:**

```bash
kubectl get pods -n kagent -w
```

Wait for `myagent-latest-myagent-...` to reach `1/1 Running` (allow 30–60 seconds).

Show in the UI: **Instances** → `myagent` → status **Running**.

**If the deployment shows `phase: failed` or re-applying says "unchanged":** the token expired before AgentRegistry could forward the request to kagent. Delete the failed deployment and re-apply with a fresh token:

```bash
source scripts/arctl-login.sh
arctl delete deployment myagent
arctl apply -f - << EOF
apiVersion: ar.dev/v1alpha1
kind: Deployment
metadata:
  name: myagent
spec:
  targetRef:
    kind: Agent
    name: myagent
    tag: latest
  runtimeRef:
    kind: Runtime
    name: kagent
  env:
    GOOGLE_API_KEY: "$GOOGLE_API_KEY"
EOF
```

---

## Step 7: Chat with the agent

In the UI: **Instances** → `myagent` → **Open Chat**

Try: *"Roll a dice"* or *"Is 97 a prime number?"*

---

## Step 8: Scaffold the MCP server

Now extend the demo by adding an MCP server.

```bash
arctl init mcp myecho-mcp --framework fastmcp --language python
```

This generates a FastMCP server project. Show what was created:

```bash
ls myecho-mcp/
cat myecho-mcp/mcp.yaml
```

The scaffolded `src/tools/echo.py` already exposes an `example_echo` tool.

**Fix the scaffolded `mcp.yaml`:**

**Temporary workaround for an arctl bug** — the scaffold generates the wrong schema (`origin.type`/`origin.identifier` nesting instead of flat `registryType`/`identifier`, and HTTP transport instead of stdio). Once fixed upstream, this step reduces back to a simple `sed` on the image name. Until then, overwrite with the correct content:

```bash
[[ -n "$DOCKER_USERNAME" ]] || { echo "ERROR: DOCKER_USERNAME is not set — run: source scripts/set-env.sh"; exit 1; }
cat > myecho-mcp/mcp.yaml << EOF
apiVersion: ar.dev/v1alpha1
kind: MCPServer
metadata:
  name: myecho-mcp
spec:
  description: "Echo MCP server — returns any message unchanged"
  source:
    package:
      registryType: oci
      identifier: docker.io/$DOCKER_USERNAME/myecho-mcp:latest
      transport:
        type: http
        port: 3000
        path: /mcp
EOF
```

---

## Step 9: Build and publish the MCP server

**Build the image:**

```bash
arctl build myecho-mcp/ --image "$DOCKER_USERNAME/myecho-mcp:latest"
```

**Load into minikube:**

```bash
minikube image load "$DOCKER_USERNAME/myecho-mcp:latest" -p "$MINIKUBE_PROFILE"
```

**Publish to the catalog:**

```bash
arctl apply -f myecho-mcp/mcp.yaml
```

Expected: `✓ MCPServer/myecho-mcp (latest) configured`

Show in the UI: **Catalog** → MCP Servers → `myecho-mcp`.

---

## Step 10: Deploy the MCP server

```bash
arctl apply -f - << EOF
apiVersion: ar.dev/v1alpha1
kind: Deployment
metadata:
  name: myecho-mcp
spec:
  targetRef:
    kind: MCPServer
    name: myecho-mcp
    tag: latest
  runtimeRef:
    kind: Runtime
    name: kagent
EOF
```

Verify: `kubectl get pods -n kagent | grep myecho-mcp`

---

## Step 11: Add the MCP server to the agent

Update `myagent/agent.yaml` to declare the dependency on `myecho-mcp`:

```bash
cat > myagent/agent.yaml << EOF
apiVersion: ar.dev/v1alpha1
kind: Agent
metadata:
  name: myagent
spec:
  description: myagent agent
  modelName: gemini-2.5-flash
  modelProvider: gemini
  mcpServers:
  - kind: MCPServer
    name: myecho-mcp
    tag: latest
  source:
    image: $DOCKER_USERNAME/myagent:latest
EOF
```

**Republish the updated catalog entry:**

```bash
arctl apply -f myagent/agent.yaml
```

Verify via CLI: `arctl get agents myagent -o yaml` — confirm `mcpServers` lists `myecho-mcp`.

**Redeploy the agent** so AgentRegistry picks up the MCP dependency and co-locates an instance of `myecho-mcp` with it:

```bash
arctl apply -f - << EOF
apiVersion: ar.dev/v1alpha1
kind: Deployment
metadata:
  name: myagent
spec:
  targetRef:
    kind: Agent
    name: myagent
    tag: latest
  runtimeRef:
    kind: Runtime
    name: kagent
  env:
    GOOGLE_API_KEY: "$GOOGLE_API_KEY"
EOF
```

Wait for the pod to restart and reach `1/1 Running`.

---

## Step 12: Chat with the agent (now with MCP)

In the UI: **Instances** → `myagent` → **Open Chat**

First, ask the agent what it can do:

*"What tools do you have access to?"*

The response should list both the built-in tools (`roll_die`, `check_prime`) and the `echo` tool from `myecho-mcp`. This confirms the MCP server is wired in.

Then exercise the MCP tools directly:

*"Echo the message 'hello from myecho-mcp'"* — calls the `echo` tool and returns the message unchanged.

*"What is 42 plus 58?"* — calls the `sum` tool and returns 100.

Both tool calls are routed through the co-located `myecho-mcp` instance and will appear as child spans in the trace (step 13).

---

## Step 13: Inspect traces

In the UI: **Tracing** → open the trace for the last interaction.

Point out:
- End-to-end span from UI request to agent response
- The MCP tool call to `myecho-mcp` visible as a child span
- Token usage and latency per span

---

## Step 14: Demonstrate RBAC (optional)

```bash
cd ..  # back to repo root
./install/07-setup-rbac.sh
```

In the UI:

1. **Log out** → log in as **dev-user / password**
2. Catalog is visible; **Publish** and **Deploy** buttons are absent
3. Chat with `myagent` still works
4. Log back in as **admin-user / password**

---

## Cleanup

```bash
cd ..  # back to repo root if still in workspace/
rm -rf workspace/
./scripts/reset-catalog.sh
```

---

## Reference

| Thing | Value |
|-------|-------|
| AgentRegistry UI | [http://localhost:12121](http://localhost:12121) (requires port-forward) |
| Admin login | admin-user / password |
| Dev login | dev-user / password |
| minikube profile | `agentregistry-demo` |
| Workload namespace | `kagent` |
