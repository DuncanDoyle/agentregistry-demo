#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/env.sh"

REALM="agentregistry"
KEYCLOAK_IP=$(kubectl get svc keycloak -n "$KEYCLOAK_NAMESPACE" -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
KEYCLOAK_URL="http://$KEYCLOAK_IP:8080"
echo "==> Keycloak URL: $KEYCLOAK_URL"

# --- Helper functions ---

get_admin_token() {
  curl -sf "$KEYCLOAK_URL/realms/master/protocol/openid-connect/token" \
    -d "client_id=admin-cli" \
    -d "username=admin" \
    -d "password=admin" \
    -d "grant_type=password" | jq -r '.access_token'
}

# POST to Keycloak Admin API; 201 = created, 409 = already exists (both OK)
kc_post() {
  local path="$1"
  local data="$2"
  local http_code
  http_code=$(curl -s -o /dev/null -w "%{http_code}" \
    -X POST "$KEYCLOAK_URL$path" \
    -H "Authorization: Bearer $TOKEN" \
    -H "Content-Type: application/json" \
    -d "$data")
  if [[ "$http_code" != "201" && "$http_code" != "409" ]]; then
    echo "ERROR: POST $path returned HTTP $http_code" >&2
    exit 1
  fi
}

get_client_uuid() {
  curl -sf "$KEYCLOAK_URL/admin/realms/$REALM/clients?clientId=$1" \
    -H "Authorization: Bearer $TOKEN" | jq -r '.[0].id'
}

get_group_id() {
  curl -sf "$KEYCLOAK_URL/admin/realms/$REALM/groups?search=$1" \
    -H "Authorization: Bearer $TOKEN" | jq -r '.[0].id'
}

get_user_id() {
  curl -sf "$KEYCLOAK_URL/admin/realms/$REALM/users?username=$1&exact=true" \
    -H "Authorization: Bearer $TOKEN" | jq -r '.[0].id'
}

# Adds an oidc-group-membership-mapper to a client (token includes a "groups" array)
add_groups_mapper() {
  local uuid
  uuid=$(get_client_uuid "$1")
  kc_post "/admin/realms/$REALM/clients/$uuid/protocol-mappers/models" '{
    "name": "groups",
    "protocol": "openid-connect",
    "protocolMapper": "oidc-group-membership-mapper",
    "config": {
      "full.path": "false",
      "id.token.claim": "true",
      "access.token.claim": "true",
      "claim.name": "groups",
      "userinfo.token.claim": "true"
    }
  }'
}

# Adds an oidc-audience-mapper so the backend's client ID appears in the token's aud claim
add_audience_mapper() {
  local uuid
  uuid=$(get_client_uuid "$1")
  kc_post "/admin/realms/$REALM/clients/$uuid/protocol-mappers/models" "{
    \"name\": \"${2}-audience\",
    \"protocol\": \"openid-connect\",
    \"protocolMapper\": \"oidc-audience-mapper\",
    \"config\": {
      \"included.client.audience\": \"${2}\",
      \"id.token.claim\": \"false\",
      \"access.token.claim\": \"true\"
    }
  }"
}

# --- Realm ---

TOKEN=$(get_admin_token)

echo "==> Creating realm: $REALM"
kc_post "/admin/realms" "{\"realm\":\"$REALM\",\"enabled\":true}"
TOKEN=$(get_admin_token)

# --- Clients ---

echo "==> Creating OIDC clients"

kc_post "/admin/realms/$REALM/clients" '{
  "clientId": "ar-backend",
  "enabled": true,
  "publicClient": false,
  "secret": "ar-backend-secret",
  "standardFlowEnabled": false,
  "directAccessGrantsEnabled": false,
  "serviceAccountsEnabled": true
}'

kc_post "/admin/realms/$REALM/clients" '{
  "clientId": "ar-cli-interactive",
  "enabled": true,
  "publicClient": true,
  "standardFlowEnabled": false,
  "directAccessGrantsEnabled": false,
  "attributes": {"oauth2.device.authorization.grant.enabled": "true"}
}'

kc_post "/admin/realms/$REALM/clients" '{
  "clientId": "ar-cli-password",
  "enabled": true,
  "publicClient": true,
  "standardFlowEnabled": false,
  "directAccessGrantsEnabled": true
}'

kc_post "/admin/realms/$REALM/clients" '{
  "clientId": "ar-ui",
  "enabled": true,
  "publicClient": true,
  "standardFlowEnabled": true,
  "directAccessGrantsEnabled": false,
  "redirectUris": ["http://localhost:12121/*"],
  "webOrigins": ["http://localhost:12121"]
}'

kc_post "/admin/realms/$REALM/clients" '{
  "clientId": "kagent-backend",
  "enabled": true,
  "publicClient": false,
  "secret": "kagent-backend-secret",
  "standardFlowEnabled": false,
  "directAccessGrantsEnabled": false,
  "serviceAccountsEnabled": true
}'

kc_post "/admin/realms/$REALM/clients" '{
  "clientId": "kagent-ui",
  "enabled": true,
  "publicClient": true,
  "standardFlowEnabled": true,
  "directAccessGrantsEnabled": false,
  "redirectUris": ["http://localhost:9090/*"],
  "webOrigins": ["http://localhost:9090"]
}'

TOKEN=$(get_admin_token)

# --- Protocol mappers ---

echo "==> Adding protocol mappers to all clients"

for client in ar-backend ar-cli-interactive ar-cli-password ar-ui kagent-backend kagent-ui; do
  add_groups_mapper "$client"
done

# All clients receive both backend audience values so tokens work with either backend
for client in ar-backend ar-cli-interactive ar-cli-password ar-ui kagent-backend kagent-ui; do
  add_audience_mapper "$client" "ar-backend"
  add_audience_mapper "$client" "kagent-backend"
done

TOKEN=$(get_admin_token)

# --- Groups ---

echo "==> Creating groups: admins, developers"
kc_post "/admin/realms/$REALM/groups" '{"name":"admins"}'
kc_post "/admin/realms/$REALM/groups" '{"name":"developers"}'

# --- Users ---

echo "==> Creating users: admin-user, dev-user"

kc_post "/admin/realms/$REALM/users" '{
  "username": "admin-user",
  "email": "admin-user@demo.local",
  "firstName": "Admin",
  "lastName": "User",
  "emailVerified": true,
  "enabled": true,
  "credentials": [{"type":"password","value":"password","temporary":false}]
}'

kc_post "/admin/realms/$REALM/users" '{
  "username": "dev-user",
  "email": "dev-user@demo.local",
  "firstName": "Dev",
  "lastName": "User",
  "emailVerified": true,
  "enabled": true,
  "credentials": [{"type":"password","value":"password","temporary":false}]
}'

TOKEN=$(get_admin_token)

# --- Group assignments ---

echo "==> Assigning users to groups"

ADMINS_ID=$(get_group_id admins)
DEVELOPERS_ID=$(get_group_id developers)
ADMIN_USER_ID=$(get_user_id admin-user)
DEV_USER_ID=$(get_user_id dev-user)

http_code=$(curl -s -o /dev/null -w "%{http_code}" \
  -X PUT "$KEYCLOAK_URL/admin/realms/$REALM/users/$ADMIN_USER_ID/groups/$ADMINS_ID" \
  -H "Authorization: Bearer $TOKEN")
[[ "$http_code" == "204" || "$http_code" == "409" ]] || { echo "ERROR: assigning admin-user to admins: HTTP $http_code" >&2; exit 1; }

http_code=$(curl -s -o /dev/null -w "%{http_code}" \
  -X PUT "$KEYCLOAK_URL/admin/realms/$REALM/users/$DEV_USER_ID/groups/$DEVELOPERS_ID" \
  -H "Authorization: Bearer $TOKEN")
[[ "$http_code" == "204" || "$http_code" == "409" ]] || { echo "ERROR: assigning dev-user to developers: HTTP $http_code" >&2; exit 1; }

echo ""
echo "==> Keycloak realm configured"
echo "    Realm:      $REALM"
echo "    Issuer URL: $KEYCLOAK_URL/realms/$REALM"
echo "    Clients:    ar-backend, ar-cli-interactive, ar-cli-password, ar-ui, kagent-backend, kagent-ui"
echo "    Users:      admin-user / password  (admins group)"
echo "                dev-user   / password  (developers group)"
