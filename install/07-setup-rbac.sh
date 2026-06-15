#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"
source "$SCRIPT_DIR/env.sh"

# Resolve Keycloak IP for the OIDC issuer in the AccessPolicy.
# This IP is used in the OIDC issuer URL within the AccessPolicy resource.
echo "==> Resolving Keycloak service IP"
KEYCLOAK_IP=$(kubectl get svc keycloak -n "$KEYCLOAK_NAMESPACE" -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
if [[ -z "$KEYCLOAK_IP" ]]; then
  echo "ERROR: Could not resolve Keycloak IP from service in namespace '$KEYCLOAK_NAMESPACE'" >&2
  exit 1
fi
echo "    Keycloak IP: $KEYCLOAK_IP"
export KEYCLOAK_IP

# --- Layer 1: AgentRegistry AccessPolicy ---
# Controls catalog visibility (registry:read) and chat invocation (runtime:invoke)
# in AgentRegistry itself.  Without this, non-admin users see nothing at all.
# Applied via the AgentRegistry /v0/apply API using an admin token.

echo "==> Obtaining AgentRegistry admin token"
KEYCLOAK_ISSUER="http://${KEYCLOAK_IP}:8080/realms/agentregistry"
ARCTL_API_TOKEN=$(curl -sf "${KEYCLOAK_ISSUER}/protocol/openid-connect/token" \
  -d "grant_type=password&client_id=ar-cli-password&username=admin-user&password=password" \
  | jq -r '.access_token')
if [[ -z "$ARCTL_API_TOKEN" ]]; then
  echo "ERROR: Failed to obtain admin token from Keycloak" >&2
  exit 1
fi

echo "==> Applying AgentRegistry AccessPolicy for developers group"
curl -sf -X POST http://localhost:12121/v0/apply \
  -H "Authorization: Bearer $ARCTL_API_TOKEN" \
  -H "Content-Type: application/yaml" \
  --data-binary @"$ROOT_DIR/agentregistry/access-policies/developers-policy.yaml"
echo ""

# --- Layer 2: kagent AccessPolicy ---
# Controls which agents dev-user can invoke at the kagent runtime level.
# Applied via kubectl — this is a kagent-native CRD, not an AgentRegistry resource.

echo "==> Applying kagent AccessPolicy for developers group"
envsubst < "$ROOT_DIR/k8s/access-policies/developers-policy.yaml" | kubectl apply -n "$KAGENT_NAMESPACE" -f -

echo ""
echo "==> RBAC setup complete"
echo ""
echo "Demo credentials:"
echo "  admin-user / password  — full access (catalog + publish + deploy + invoke all agents)"
echo "  dev-user   / password  — read catalog + invoke myagent only (no Publish/Deploy buttons)"
echo ""
echo "RBAC demo steps:"
echo "  1. Log in as admin-user — show full catalog and controls"
echo "  2. Log out, log in as dev-user"
echo "  3. Catalog is visible, but Publish/Deploy buttons are absent"
echo "  4. Chat with myagent — works"
echo "  5. Attempt any restricted action — returns 403"
