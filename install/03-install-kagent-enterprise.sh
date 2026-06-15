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

# Create the JWT signing key secret that kagent uses for OBO (On-Behalf-Of) token exchange.
# The controller watches for a secret named `jwt` in its own namespace and uses the RSA
# private key to sign OBO tokens so agents can act on behalf of the authenticated user.
# Without this secret the obo-jwt controller never loads a key and all A2A chat requests
# fail with "obo token handler not ready".
echo "==> Creating jwt secret for OBO token signing in $KAGENT_NAMESPACE"
openssl genrsa -out /tmp/kagent-jwt-key.pem 2048 2>/dev/null
kubectl create secret generic jwt \
  --namespace="$KAGENT_NAMESPACE" \
  --from-file=jwt=/tmp/kagent-jwt-key.pem \
  --dry-run=client -o yaml | kubectl apply -f -
rm -f /tmp/kagent-jwt-key.pem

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
#
# rbac.roleMapping.roleMapper: the chart default uses claims.Groups (uppercase)
# but Keycloak issues claims with groups (lowercase).  The --set value contains
# commas so it must be passed via a values file, not --set.
KAGENT_VALUES=$(mktemp /tmp/kagent-values-XXXXXX.yaml)
cat > "$KAGENT_VALUES" <<'YAML'
rbac:
  roleMapping:
    # The chart default uses claims.Groups (uppercase) but Keycloak issues groups (lowercase).
    roleMapper: "claims.groups.transformList(i, v, v in rolesMap, rolesMap[v])"
YAML

helm upgrade --install kagent \
  "oci://us-docker.pkg.dev/solo-public/kagent-enterprise-helm/charts/kagent-enterprise" \
  --version "$KAGENT_HELM_VERSION" \
  --namespace "$KAGENT_NAMESPACE" \
  --create-namespace \
  --set global.licensing.licenseKey="$SOLO_LICENSE_KEY" \
  --set oidc.issuer="$KEYCLOAK_ISSUER" \
  --set oidc.clientId="kagent-backend" \
  --set oidc.secret="$KAGENT_BACKEND_SECRET" \
  -f "$KAGENT_VALUES" \
  --wait \
  --timeout 5m

rm -f "$KAGENT_VALUES"

echo ""
echo "==> kagent-enterprise installation complete"
kubectl get pods -n "$KAGENT_NAMESPACE"
