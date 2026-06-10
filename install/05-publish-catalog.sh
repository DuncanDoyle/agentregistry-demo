#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"
source "$SCRIPT_DIR/env.sh"
source "$ROOT_DIR/config.env"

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

# Obtain a Keycloak token for all subsequent registry API calls.
# AgentRegistry accepts the OIDC token directly as a Bearer token.
echo "==> Obtaining Keycloak token for admin-user"
KEYCLOAK_IP=$(kubectl get svc keycloak -n "$KEYCLOAK_NAMESPACE" -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
if [[ -z "$KEYCLOAK_IP" ]]; then
  echo "ERROR: Cannot resolve Keycloak service IP. Has script 01 been run?" >&2
  exit 1
fi

REGISTRY_TOKEN=$(curl -sf \
  "http://$KEYCLOAK_IP:8080/realms/agentregistry/protocol/openid-connect/token" \
  -d "client_id=ar-cli-password" \
  -d "username=admin-user" \
  -d "password=password" \
  -d "grant_type=password" | jq -r '.access_token') || {
  echo "ERROR: Failed to obtain Keycloak token. Is Keycloak running and realm configured?" >&2
  exit 1
}

# Helper: POST a YAML resource to the registry via /v0/apply
registry_apply() {
  local yaml_file="$1"
  local label="$2"
  local response
  response=$(envsubst < "$yaml_file" | curl -sf \
    -X POST "http://localhost:12121/v0/apply" \
    -H "Authorization: Bearer $REGISTRY_TOKEN" \
    -H "Content-Type: application/yaml" \
    --data-binary @-)
  echo "    $label: $(echo "$response" | jq -r '.results[0].name // "applied"' 2>/dev/null)"
}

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
registry_apply "$ROOT_DIR/mcp/myecho-mcp/mcp.yaml" "myecho-mcp"

# --- Agent (published after MCP server so its mcpServers reference resolves) ---

echo "==> Building agent image: $DOCKER_USERNAME/myagent:latest"
docker build -t "$DOCKER_USERNAME/myagent:latest" "$ROOT_DIR/agents/myagent/"
push_image "$DOCKER_USERNAME/myagent:latest"

echo "==> Publishing myagent to catalog"
registry_apply "$ROOT_DIR/agents/myagent/agent.yaml" "myagent"

echo ""
echo "==> Catalog publish complete"
echo "    Agent:      myagent"
echo "    MCP server: myecho-mcp"
