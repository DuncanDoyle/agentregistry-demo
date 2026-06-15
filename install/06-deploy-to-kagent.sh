#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"
source "$SCRIPT_DIR/env.sh"
source "$ROOT_DIR/config.env"

if [[ -z "${GOOGLE_API_KEY:-}" ]]; then
  echo "ERROR: GOOGLE_API_KEY is not set in config.env" >&2
  exit 1
fi
export GOOGLE_API_KEY  # must be exported so envsubst can substitute it in deployment YAMLs

# Requires an active arctl session from script 05 (arctl login persists a token on disk).
# If the token has expired since running 05, re-run 05-publish-catalog.sh first.

# Verify port-forward is active — registry API calls go to :12121
echo "==> Checking registry reachability at http://localhost:12121"
if ! curl -s --max-time 3 http://localhost:12121 -o /dev/null; then
  echo "ERROR: AgentRegistry is not reachable at http://localhost:12121" >&2
  echo "       Run scripts/port-forward.sh in a separate terminal first." >&2
  exit 1
fi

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
  echo "ERROR: Failed to obtain Keycloak token." >&2
  exit 1
}

# Helper: POST a YAML resource (with envsubst expansion) to the registry via /v0/apply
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

# Register the kagent Runtime resource with AgentRegistry.
# Only virtual-default is seeded at server startup; the Kubernetes runtime must be
# explicitly registered. This step is idempotent — safe to re-run.
echo "==> Registering kagent runtime with AgentRegistry"
registry_apply "$ROOT_DIR/agentregistry/runtimes/kagent.yaml" "runtime/kagent"

# Create Deployment resources: AgentRegistry translates these into kagent Agent/MCPServer
# CRs and applies them in the kagent namespace. The kagent controller then starts the pods.
# GOOGLE_API_KEY is injected via spec.env, expanded by envsubst before posting.
echo "==> Deploying myagent via AgentRegistry → kagent"
registry_apply "$ROOT_DIR/agentregistry/deployments/myagent-deployment.yaml" "deployment/myagent"

echo "==> Deploying myecho-mcp via AgentRegistry → kagent"
registry_apply "$ROOT_DIR/agentregistry/deployments/myecho-mcp-deployment.yaml" "deployment/myecho-mcp"

echo ""
echo "==> Deployment complete"
echo "    Check AgentRegistry UI → Instances to confirm both workloads are Running."
echo "    Check pod status: kubectl get pods -n $KAGENT_NAMESPACE"
kubectl get pods -n "$KAGENT_NAMESPACE"
