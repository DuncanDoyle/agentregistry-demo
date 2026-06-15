#!/usr/bin/env bash
# arctl-based version of 05-publish-catalog.sh.
# Requires arctl v2026.6.0+ in PATH (install: see README prerequisites).
# The original curl-based script (05-publish-catalog.sh) remains as a working fallback.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"
source "$SCRIPT_DIR/env.sh"
source "$ROOT_DIR/config.env"

if ! command -v arctl &>/dev/null; then
  echo "ERROR: arctl not found in PATH. Install v2026.6.0+ and ensure ~/.arctl/bin is in PATH." >&2
  exit 1
fi

if [[ -z "${DOCKER_USERNAME:-}" ]]; then
  echo "ERROR: DOCKER_USERNAME is not set in config.env" >&2
  exit 1
fi
export DOCKER_USERNAME  # must be exported so envsubst can substitute it in YAML files

# Verify port-forward is active
echo "==> Checking registry reachability at http://localhost:12121"
if ! curl -s --max-time 3 http://localhost:12121 -o /dev/null; then
  echo "ERROR: AgentRegistry is not reachable at http://localhost:12121" >&2
  echo "       Run scripts/port-forward.sh in a separate terminal first." >&2
  exit 1
fi

# Obtain an OIDC token via arctl and export it so subsequent arctl calls pick it up.
echo "==> Logging in to AgentRegistry as admin-user"
KEYCLOAK_IP=$(kubectl get svc keycloak -n "$KEYCLOAK_NAMESPACE" -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
if [[ -z "$KEYCLOAK_IP" ]]; then
  echo "ERROR: Cannot resolve Keycloak service IP. Has script 01 been run?" >&2
  exit 1
fi

export OIDC_ISSUER="http://$KEYCLOAK_IP:8080/realms/agentregistry"
arctl user login \
  --oidc-flow=password-credentials \
  --oidc-client-id=ar-cli-password \
  --oidc-username=admin-user \
  --oidc-password=password
export ARCTL_API_TOKEN
ARCTL_API_TOKEN=$(arctl user info --show-tokens | jq -r .access_token)

# Helper: build then load into minikube or push to Docker Hub
push_image() {
  local image="$1"
  if [[ -n "${MINIKUBE_PROFILE:-}" ]]; then
    echo "==> Loading $image into minikube (profile: $MINIKUBE_PROFILE)"
    minikube image load "$image" -p "$MINIKUBE_PROFILE"
  else
    echo "==> Pushing $image to Docker Hub"
    docker push "$image"
  fi
}

# --- MCP server first (myagent depends on myecho-mcp; publish dependency before dependent) ---

echo "==> Building MCP server image: $DOCKER_USERNAME/myecho-mcp:latest"
docker build -t "$DOCKER_USERNAME/myecho-mcp:latest" "$ROOT_DIR/mcp/myecho-mcp/"
push_image "$DOCKER_USERNAME/myecho-mcp:latest"

echo "==> Publishing myecho-mcp to catalog"
envsubst < "$ROOT_DIR/mcp/myecho-mcp/mcp.yaml" | arctl apply -f -

# --- Agent (published after MCP server so its mcpServers reference resolves) ---

echo "==> Building agent image: $DOCKER_USERNAME/myagent:latest"
docker build -t "$DOCKER_USERNAME/myagent:latest" "$ROOT_DIR/agents/myagent/"
push_image "$DOCKER_USERNAME/myagent:latest"

echo "==> Publishing myagent to catalog"
envsubst < "$ROOT_DIR/agents/myagent/agent.yaml" | arctl apply -f -

echo ""
echo "==> Catalog publish complete"
echo "    Agent:      myagent"
echo "    MCP server: myecho-mcp"
