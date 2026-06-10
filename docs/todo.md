# Demo Follow-Ups and Known Issues

---

## 1. arctl CLI / server version mismatch

**Status:** Workaround in place

**Problem:** arctl v0.3.3 (April 2026) is out of sync with the AgentRegistry server v2026.5.4 (May 2026). Specifically:

- `arctl agent publish` and `arctl mcp publish` call API endpoints that no longer exist on the server. The server has no `POST /v0/agents` — publishing goes via `POST /v0/apply` with an `ar.dev/v1alpha1` YAML body.
- `arctl login` does not exist. Authentication is token-based via the `ARCTL_API_TOKEN` environment variable.

**Current workaround:** `install/05-publish-catalog.sh` obtains a Keycloak token directly and calls `POST /v0/apply` via curl, bypassing arctl entirely for publish operations.

**Why the server is ahead:** The `get-arctl` install script confirmed v0.3.3 is already the latest published release. The server was updated in May 2026 but the CLI update has not been published yet. The server itself prints "Server version is newer than CLI version. Consider updating the CLI."

**Follow-up:** Build arctl from source and test against the running server.

```bash
git clone https://github.com/agentregistry-dev/agentregistry
cd agentregistry
# arctl source is in cmd/cli
make build-cli        # check Makefile for the exact target
# or:
go build -o arctl ./cmd/cli
```

Once a working arctl build is available:
- Replace the `curl POST /v0/apply` calls in `05-publish-catalog.sh` with the appropriate arctl commands
- Verify `arctl deployments create` works for script 06 (it may have the same version issue)
- Check whether `arctl agent list` and `arctl mcp list` work correctly (read paths likely unaffected)

---

## 2. MCP server transport for containerized deployment

**Status:** Unverified — may not work

**Problem:** `mcp/myecho-mcp/mcp.yaml` registers the MCP server with `transport.type: stdio`. Stdio transport requires the MCP client to spawn the server as a subprocess and communicate via stdin/stdout. For a server running as a separate Kubernetes pod, this does not work across pod boundaries — inter-pod communication requires HTTP/SSE or streamable-HTTP transport.

**Unknown:** Whether kagent runs MCP servers as sidecars within the agent pod (where stdio would work) or as separate pods (where it wouldn't). This needs to be tested when the full deploy flow is exercised.

**Follow-up:** Run the full demo end-to-end (scripts 05–07), open a chat session in the AgentRegistry UI, and verify:
1. The `echo` tool from `myecho-mcp` is invoked by `myagent`
2. The trace shows a successful MCP tool call

If stdio doesn't work, change `mcp.yaml` transport to `streamable-http` or `sse` and update `mcp/myecho-mcp/myecho/server.py` to call `mcp.run(transport="sse")` (or `"streamable-http"`) and expose port 8000.

---

## 3. GOOGLE_API_KEY injection for deployed agent

**Status:** Unverified

**Problem:** `agents/myagent/agent.yaml` previously included an `env` block with a `secretKeyRef` for `GOOGLE_API_KEY`. The real `AgentSpec` schema has no `env` field — environment variable injection is not part of the catalog entry. It is unclear how the GOOGLE_API_KEY is passed to the running `myagent` pod.

**Follow-up:** When testing the full deploy flow, check whether:
1. kagent picks up the `google-api-key` Secret from the kagent namespace automatically
2. Or whether the deployment step (`arctl deployments create` / script 06) needs to pass env vars explicitly via `--env`
3. Or whether the secret needs to be referenced in the kagent `Agent` CRD directly

---

## 4. arctl deployments create — untested

**Status:** Not yet run

**Script 06** (`06-deploy-to-kagent.sh`) uses `arctl deployments create` to deploy catalog entries to kagent. The `GET /v0/deployments` endpoint exists on the server, but `POST /v0/deployments` has not been tested. Given the publish mismatch, this may also need a direct API call.

**Follow-up:** Run script 06 and check whether `arctl deployments create myagent --type agent` works, or whether it needs the same curl workaround as the publish step.

---

## 5. OIDC token validation — not run against live cluster

**Status:** Skipped (cluster not set up at time of Task 7)

Task 7 (post-install schema discovery) included OIDC token validation steps that were skipped because Keycloak was not yet installed. The token claim structure has since been partially verified (we confirmed `groups` and dual `aud` claims during the "Account is not fully set up" debugging), but a full end-to-end token validation against both AgentRegistry and kagent has not been done.

**Follow-up:** After a complete install run (scripts 01–07), run the token validation steps from `docs/auth.md` section 5 to confirm both services accept the tokens correctly.
