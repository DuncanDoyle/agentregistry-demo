#!/usr/bin/env bash
# Installs kagent-enterprise via Helm and configures OIDC against the Keycloak
# realm set up by 02-configure-keycloak-realm.sh.
#
# Key names verified against chart version 0.4.5 with `helm show values`:
#   oidc.issuer          — OIDC issuer URL  (NOT oidc.issuerUrl)
#   oidc.clientId        — OIDC client ID
#   oidc.secret          — OIDC client secret  (NOT oidc.clientSecret)
#   global.licensing.licenseKey — Solo license key  (NOT license.key)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"
source "$SCRIPT_DIR/env.sh"
source "$ROOT_DIR/config.env"

if [[ -z "${SOLO_LICENSE_KEY:-}" ]]; then
  echo "ERROR: SOLO_LICENSE_KEY is not set in config.env" >&2
  exit 1
fi

# Determine Keycloak issuer URL from the running cluster.
KEYCLOAK_IP=$(kubectl get svc keycloak -n "$KEYCLOAK_NAMESPACE" \
  -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
KEYCLOAK_ISSUER="http://$KEYCLOAK_IP:8080/realms/agentregistry"

# Retrieve an admin token so we can look up the kagent-backend client secret
# fresh from Keycloak.  This does NOT depend on script 02 having been run in
# the same shell session.
ADMIN_TOKEN=$(curl -sf \
  "http://$KEYCLOAK_IP:8080/realms/master/protocol/openid-connect/token" \
  -d "client_id=admin-cli" \
  -d "username=admin" \
  -d "password=admin" \
  -d "grant_type=password" \
  | jq -r '.access_token')

# Look up the internal UUID of the kagent-backend client, then fetch its secret.
KAGENT_BACKEND_UUID=$(curl -sf \
  "http://$KEYCLOAK_IP:8080/admin/realms/agentregistry/clients?clientId=kagent-backend" \
  -H "Authorization: Bearer $ADMIN_TOKEN" \
  | jq -r '.[0].id')

KAGENT_BACKEND_SECRET=$(curl -sf \
  "http://$KEYCLOAK_IP:8080/admin/realms/agentregistry/clients/$KAGENT_BACKEND_UUID/client-secret" \
  -H "Authorization: Bearer $ADMIN_TOKEN" \
  | jq -r '.value')

echo "==> Installing kagent-enterprise CRDs v$KAGENT_HELM_VERSION"
# The AccessPolicy CRD lives in a separate chart (kagent-enterprise-crds).
# Without this step, `kubectl apply -f k8s/access-policies/` fails with
# "no kind AccessPolicy registered".
helm upgrade --install kagent-crds \
  "oci://us-docker.pkg.dev/solo-public/kagent-enterprise-helm/charts/kagent-enterprise-crds" \
  --version "$KAGENT_HELM_VERSION" \
  --namespace "$KAGENT_NAMESPACE" \
  --create-namespace \
  --wait \
  --timeout 2m

echo "==> Installing kagent-enterprise v$KAGENT_HELM_VERSION"
echo "    OIDC issuer: $KEYCLOAK_ISSUER"

# Key names are verified against `helm show values` for chart version 0.4.5.
# Updating KAGENT_HELM_VERSION in env.sh requires re-verification.
helm upgrade --install kagent \
  "oci://us-docker.pkg.dev/solo-public/kagent-enterprise-helm/charts/kagent-enterprise" \
  --version "$KAGENT_HELM_VERSION" \
  --namespace "$KAGENT_NAMESPACE" \
  --create-namespace \
  --set global.licensing.licenseKey="$SOLO_LICENSE_KEY" \
  --set oidc.issuer="$KEYCLOAK_ISSUER" \
  --set oidc.clientId="kagent-backend" \
  --set oidc.secret="$KAGENT_BACKEND_SECRET" \
  --wait \
  --timeout 5m

echo ""
echo "==> kagent-enterprise installation complete"
kubectl get pods -n "$KAGENT_NAMESPACE"
