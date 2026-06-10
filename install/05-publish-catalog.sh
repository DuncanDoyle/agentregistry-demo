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

# Verify port-forward is active
echo "==> Checking registry reachability at http://localhost:12121"
if ! curl -s --max-time 3 http://localhost:12121 -o /dev/null; then
  echo "ERROR: AgentRegistry is not reachable at http://localhost:12121" >&2
  echo "       Run scripts/port-forward.sh in a separate terminal first." >&2
  exit 1
fi

# Obtain a Keycloak token and set it for all subsequent arctl calls.
# arctl reads auth from ARCTL_API_TOKEN; the registry URL from ARCTL_API_BASE_URL.
echo "==> Obtaining Keycloak token for admin-user"
KEYCLOAK_IP=$(kubectl get svc keycloak -n "$KEYCLOAK_NAMESPACE" -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
ARCTL_API_TOKEN=$(curl -sf \
  "http://$KEYCLOAK_IP:8080/realms/agentregistry/protocol/openid-connect/token" \
  -d "client_id=ar-cli-password" \
  -d "username=admin-user" \
  -d "password=password" \
  -d "grant_type=password" | jq -r '.access_token')
export ARCTL_API_TOKEN
export ARCTL_API_BASE_URL="http://localhost:12121"

# --- Helper: build image and either load into minikube or push to Docker Hub ---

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

# --- Agent ---

echo "==> Building agent image: $DOCKER_USERNAME/myagent:latest"
docker build -t "$DOCKER_USERNAME/myagent:latest" "$ROOT_DIR/agents/myagent/"
push_image "$DOCKER_USERNAME/myagent:latest"

echo "==> Publishing myagent to catalog"
# agent.yaml uses ${DOCKER_USERNAME} — render it in place, publish, then restore
AGENT_YAML="$ROOT_DIR/agents/myagent/agent.yaml"
cp "$AGENT_YAML" "${AGENT_YAML}.bak"
envsubst < "${AGENT_YAML}.bak" > "$AGENT_YAML"
arctl agent publish "$ROOT_DIR/agents/myagent/" --overwrite
mv "${AGENT_YAML}.bak" "$AGENT_YAML"

# --- MCP server ---

echo "==> Building MCP server image: $DOCKER_USERNAME/myecho-mcp:latest"
docker build -t "$DOCKER_USERNAME/myecho-mcp:latest" "$ROOT_DIR/mcp/myecho-mcp/"
push_image "$DOCKER_USERNAME/myecho-mcp:latest"

echo "==> Publishing myecho-mcp to catalog"
arctl mcp publish "$ROOT_DIR/mcp/myecho-mcp/" \
  --type oci \
  --package-id "docker.io/$DOCKER_USERNAME/myecho-mcp:latest" \
  --overwrite

echo ""
echo "==> Catalog publish complete"
echo "    Agent:      myagent"
echo "    MCP server: myecho-mcp"
