#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"
source "$SCRIPT_DIR/env.sh"
# agentregistry-enterprise does not require SOLO_LICENSE_KEY (only kagent-enterprise does).
# config.env is therefore not sourced here.

KEYCLOAK_IP=$(kubectl get svc keycloak -n "$KEYCLOAK_NAMESPACE" -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
KEYCLOAK_ISSUER="http://$KEYCLOAK_IP:8080/realms/agentregistry"

ADMIN_TOKEN=$(curl -sf "http://$KEYCLOAK_IP:8080/realms/master/protocol/openid-connect/token" \
  -d "client_id=admin-cli" -d "username=admin" -d "password=admin" \
  -d "grant_type=password" | jq -r '.access_token')

AR_BACKEND_UUID=$(curl -sf \
  "http://$KEYCLOAK_IP:8080/admin/realms/agentregistry/clients?clientId=ar-backend" \
  -H "Authorization: Bearer $ADMIN_TOKEN" | jq -r '.[0].id')

AR_BACKEND_SECRET=$(curl -sf \
  "http://$KEYCLOAK_IP:8080/admin/realms/agentregistry/clients/$AR_BACKEND_UUID/client-secret" \
  -H "Authorization: Bearer $ADMIN_TOKEN" | jq -r '.value')

echo "==> Installing agentregistry-enterprise v$AGENTREGISTRY_HELM_VERSION"
echo "    OIDC issuer: $KEYCLOAK_ISSUER"

# Key names verified against chart output in Task 6 Step 1.
# Note: the OIDC issuer key is "oidc.issuer" (not "oidc.issuerUrl").
# ClickHouse and telemetry (OTel collector) are both enabled by default — no --set needed.
helm upgrade --install agentregistry \
  "oci://us-docker.pkg.dev/solo-public/agentregistry-enterprise/helm/agentregistry-enterprise" \
  --version "$AGENTREGISTRY_HELM_VERSION" \
  --namespace "$AGENTREGISTRY_NAMESPACE" \
  --create-namespace \
  --set oidc.issuer="$KEYCLOAK_ISSUER" \
  --set oidc.clientId="ar-backend" \
  --set oidc.clientSecret="$AR_BACKEND_SECRET" \
  --set oidc.publicClientId="ar-ui" \
  --set oidc.superuserRole="admins" \
  --wait \
  --timeout 10m

echo ""
echo "==> AgentRegistry installation complete"
echo "    Expected pods: server, postgresql, clickhouse, telemetry-collector"
kubectl get pods -n "$AGENTREGISTRY_NAMESPACE"
echo ""
echo "    Port-forward to access UI:"
echo "    kubectl -n $AGENTREGISTRY_NAMESPACE port-forward svc/agentregistry-enterprise-server 12121:12121"
echo "    Or run: scripts/port-forward.sh"
