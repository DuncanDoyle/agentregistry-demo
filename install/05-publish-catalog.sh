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

# Verify port-forward is active — curl without -f so any HTTP response (200, 404) counts
echo "==> Checking registry reachability at http://localhost:12121"
if ! curl -s --max-time 3 http://localhost:12121 -o /dev/null; then
  echo "ERROR: AgentRegistry is not reachable at http://localhost:12121" >&2
  echo "       Run scripts/port-forward.sh in a separate terminal first." >&2
  exit 1
fi

echo "==> Configuring arctl"
arctl configure --url http://localhost:12121

# Verify flag names with: arctl login --help
echo "==> Logging in as admin-user (password grant)"
arctl login \
  --grant-type password \
  --client-id ar-cli-password \
  --username admin-user \
  --password password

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

echo "==> Building agent image: $DOCKER_USERNAME/myagent:latest"
docker build -t "$DOCKER_USERNAME/myagent:latest" "$ROOT_DIR/agents/myagent/"
push_image "$DOCKER_USERNAME/myagent:latest"

echo "==> Publishing myagent to catalog"
envsubst < "$ROOT_DIR/agents/myagent/agent.yaml" | arctl apply -f -

echo "==> Building MCP server image: $DOCKER_USERNAME/myecho-mcp:latest"
docker build -t "$DOCKER_USERNAME/myecho-mcp:latest" "$ROOT_DIR/mcp/myecho-mcp/"
push_image "$DOCKER_USERNAME/myecho-mcp:latest"

echo "==> Publishing myecho-mcp to catalog"
envsubst < "$ROOT_DIR/mcp/myecho-mcp/mcp.yaml" | arctl apply -f -

echo ""
echo "==> Catalog publish complete"
echo "    Agent:      myagent"
echo "    MCP server: myecho-mcp"
