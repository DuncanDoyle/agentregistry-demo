#!/usr/bin/env bash
# Print the URLs and credentials for all running demo components.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$(dirname "$SCRIPT_DIR")/install/env.sh"

KEYCLOAK_IP=$(kubectl get svc keycloak -n "$KEYCLOAK_NAMESPACE" \
  -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null || echo "<not running>")

echo ""
echo "=== AgentRegistry Demo URLs ==="
echo ""
echo "AgentRegistry UI:    http://localhost:12121"
echo "  (requires scripts/port-forward.sh to be running)"
echo ""
echo "Keycloak Admin UI:   http://$KEYCLOAK_IP:8080/admin"
echo "  Admin credentials: admin / admin"
echo ""
echo "OIDC Issuer:         http://$KEYCLOAK_IP:8080/realms/agentregistry"
echo ""
echo "Demo user accounts:"
echo "  admin-user / password  (full access)"
echo "  dev-user   / password  (read catalog + invoke myagent)"
echo ""
