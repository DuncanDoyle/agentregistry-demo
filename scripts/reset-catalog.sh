#!/usr/bin/env bash
# Deletes all agents, MCP servers, deployments, and runtimes from the AgentRegistry catalog.
# Useful for resetting between demo runs without reinstalling the full stack.
# Requires scripts/port-forward.sh to be running.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"
source "$ROOT_DIR/install/env.sh"

echo "==> Checking registry reachability at http://localhost:12121"
if ! curl -s --max-time 3 http://localhost:12121 -o /dev/null; then
  echo "ERROR: AgentRegistry is not reachable. Run scripts/port-forward.sh first." >&2
  exit 1
fi

echo "==> Obtaining Keycloak token"
KEYCLOAK_IP=$(kubectl get svc keycloak -n "$KEYCLOAK_NAMESPACE" -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
TOKEN=$(curl -sf \
  "http://$KEYCLOAK_IP:8080/realms/agentregistry/protocol/openid-connect/token" \
  -d "client_id=ar-cli-password" \
  -d "username=admin-user" \
  -d "password=password" \
  -d "grant_type=password" | jq -r '.access_token') || {
  echo "ERROR: Failed to obtain Keycloak token." >&2
  exit 1
}

# Delete a resource, treating 404 as success (already gone)
delete_resource() {
  local path="$1"
  local label="$2"
  local code
  code=$(curl -s -o /dev/null -w "%{http_code}" -X DELETE \
    -H "Authorization: Bearer $TOKEN" \
    "http://localhost:12121$path")
  if [[ "$code" == "200" || "$code" == "204" || "$code" == "404" ]]; then
    echo "    $label (HTTP $code)"
  else
    echo "    $label — unexpected HTTP $code" >&2
  fi
}

echo "==> Deleting deployments"
curl -s -H "Authorization: Bearer $TOKEN" http://localhost:12121/v0/deployments \
  | jq -r '.items[]?.metadata.name' \
  | while read -r name; do
      delete_resource "/v0/deployments/$name" "deployment/$name"
    done

echo "==> Deleting agents"
curl -s -H "Authorization: Bearer $TOKEN" http://localhost:12121/v0/agents \
  | jq -r '.items[] | "\(.metadata.name)/\(.metadata.tag)"' \
  | while read -r name_tag; do
      delete_resource "/v0/agents/$name_tag" "agent/$name_tag"
    done

echo "==> Deleting MCP servers"
curl -s -H "Authorization: Bearer $TOKEN" http://localhost:12121/v0/mcpservers \
  | jq -r '.items[] | "\(.metadata.name)/\(.metadata.tag)"' \
  | while read -r name_tag; do
      delete_resource "/v0/mcpservers/$name_tag" "mcpserver/$name_tag"
    done

echo "==> Deleting runtimes (skipping: virtual-default, kagent)"
# Only virtual-default is seeded at server startup. The kagent runtime is registered
# by install/06-deploy-to-kagent.sh and represents infrastructure, not catalog content —
# skip it here so a catalog reset does not require re-running the full deploy script.
BUILTIN_RUNTIMES="virtual-default kagent"
curl -s -H "Authorization: Bearer $TOKEN" http://localhost:12121/v0/runtimes 2>/dev/null \
  | jq -r '.items[]?.metadata.name' \
  | while read -r name; do
      if echo "$BUILTIN_RUNTIMES" | grep -qw "$name"; then
        echo "    runtime/$name (skipped — built-in)"
      else
        delete_resource "/v0/runtimes/$name" "runtime/$name"
      fi
    done

echo ""
echo "==> Catalog reset complete"
