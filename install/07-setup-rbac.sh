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

echo "==> Applying AccessPolicy for developers group"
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
