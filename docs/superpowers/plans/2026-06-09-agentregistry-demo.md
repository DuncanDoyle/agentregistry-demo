# AgentRegistry Demo Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a reproducible local demo of Solo Enterprise for AgentRegistry showing the full agent lifecycle: scaffold → build → publish to catalog → deploy to kagent (via AgentRegistry) → chat → observe traces → demonstrate RBAC.

**Architecture:** minikube with MetalLB hosts Keycloak (OIDC provider), kagent-enterprise (K8s AI runtime), and agentregistry-enterprise (catalog + tracing + RBAC). A pre-scaffolded ADK dice-roll agent and echo MCP server are published to the registry then deployed via `arctl deploy` — which goes through AgentRegistry so instances appear in the UI and generate traces. Seven numbered install scripts automate the full setup end-to-end.

**Tech Stack:** bash, kubectl, helm, docker, arctl, Python 3.12, google-adk, FastMCP, Keycloak 26.1.3, kagent-enterprise Helm, agentregistry-enterprise 2026.5.4, Gemini 2.5 Flash

---

### Task 1: Project scaffolding

**Files:**
- Create: `config.env.example`
- Create: `install/env.sh`

- [ ] **Step 1: Create config.env.example**

```bash
# Copy this file to config.env and fill in your values.
# NEVER commit config.env — it contains secrets.
GOOGLE_API_KEY=<your-gemini-api-key>
SOLO_LICENSE_KEY=<your-solo-enterprise-license-key>
DOCKER_USERNAME=<your-dockerhub-username>
```

- [ ] **Step 2: Create install/env.sh**

```bash
#!/usr/bin/env bash
# Version pins and namespace constants sourced by all install scripts.
# Update version pins here when upgrading the demo stack.

export KEYCLOAK_VERSION="26.1.3"
export AGENTREGISTRY_HELM_VERSION="2026.5.4"
# Verify the latest kagent-enterprise version with:
# helm show chart oci://us-docker.pkg.dev/solo-public/kagent-enterprise-helm/charts/kagent-enterprise
export KAGENT_HELM_VERSION="2026.5.3"

export KEYCLOAK_NAMESPACE="keycloak"
export AGENTREGISTRY_NAMESPACE="agentregistry-system"
export KAGENT_NAMESPACE="kagent"
```

- [ ] **Step 3: Validate env.sh syntax**

```bash
bash -n install/env.sh
```

Expected: no output, exit 0.

- [ ] **Step 4: Commit**

```bash
git add config.env.example install/env.sh
git commit -m "chore: add project scaffolding and version pins"
```

---

### Task 2: Keycloak Kubernetes manifests

**Files:**
- Create: `keycloak/keycloak-secrets.yaml`
- Create: `keycloak/keycloak-db-pv.yaml`
- Create: `keycloak/keycloak-postgres.yaml`
- Create: `keycloak/keycloak.yaml`

- [ ] **Step 1: Create keycloak/keycloak-secrets.yaml**

```yaml
apiVersion: v1
kind: Secret
metadata:
  name: keycloak-secrets
  namespace: keycloak
type: Opaque
stringData:
  KEYCLOAK_ADMIN: admin
  KEYCLOAK_ADMIN_PASSWORD: admin
  POSTGRES_USER: keycloak
  POSTGRES_PASSWORD: keycloak
  POSTGRES_DB: keycloak
```

- [ ] **Step 2: Create keycloak/keycloak-db-pv.yaml**

```yaml
apiVersion: v1
kind: PersistentVolume
metadata:
  name: keycloak-postgres-pv
spec:
  capacity:
    storage: 5Gi
  accessModes:
    - ReadWriteOnce
  persistentVolumeReclaimPolicy: Retain
  storageClassName: standard
  hostPath:
    path: /data/keycloak-postgres
---
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: keycloak-postgres-pvc
  namespace: keycloak
spec:
  storageClassName: standard
  accessModes:
    - ReadWriteOnce
  resources:
    requests:
      storage: 5Gi
```

- [ ] **Step 3: Create keycloak/keycloak-postgres.yaml**

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: keycloak-postgres
  namespace: keycloak
spec:
  replicas: 1
  selector:
    matchLabels:
      app: keycloak-postgres
  template:
    metadata:
      labels:
        app: keycloak-postgres
    spec:
      containers:
        - name: postgres
          image: postgres:15
          env:
            - name: POSTGRES_USER
              valueFrom:
                secretKeyRef:
                  name: keycloak-secrets
                  key: POSTGRES_USER
            - name: POSTGRES_PASSWORD
              valueFrom:
                secretKeyRef:
                  name: keycloak-secrets
                  key: POSTGRES_PASSWORD
            - name: POSTGRES_DB
              valueFrom:
                secretKeyRef:
                  name: keycloak-secrets
                  key: POSTGRES_DB
          ports:
            - containerPort: 5432
          volumeMounts:
            - name: postgres-data
              mountPath: /var/lib/postgresql/data
              subPath: data
      volumes:
        - name: postgres-data
          persistentVolumeClaim:
            claimName: keycloak-postgres-pvc
---
apiVersion: v1
kind: Service
metadata:
  name: keycloak-postgres
  namespace: keycloak
spec:
  selector:
    app: keycloak-postgres
  ports:
    - port: 5432
      targetPort: 5432
```

- [ ] **Step 4: Create keycloak/keycloak.yaml**

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: keycloak
  namespace: keycloak
spec:
  replicas: 1
  selector:
    matchLabels:
      app: keycloak
  template:
    metadata:
      labels:
        app: keycloak
    spec:
      containers:
        - name: keycloak
          image: quay.io/keycloak/keycloak:26.1.3
          args:
            - start-dev
          env:
            - name: KEYCLOAK_ADMIN
              valueFrom:
                secretKeyRef:
                  name: keycloak-secrets
                  key: KEYCLOAK_ADMIN
            - name: KEYCLOAK_ADMIN_PASSWORD
              valueFrom:
                secretKeyRef:
                  name: keycloak-secrets
                  key: KEYCLOAK_ADMIN_PASSWORD
            - name: KC_DB
              value: postgres
            - name: KC_DB_URL
              value: jdbc:postgresql://keycloak-postgres:5432/keycloak
            - name: KC_DB_USERNAME
              valueFrom:
                secretKeyRef:
                  name: keycloak-secrets
                  key: POSTGRES_USER
            - name: KC_DB_PASSWORD
              valueFrom:
                secretKeyRef:
                  name: keycloak-secrets
                  key: POSTGRES_PASSWORD
            - name: KC_HTTP_ENABLED
              value: "true"
            - name: KC_HOSTNAME_STRICT
              value: "false"
          ports:
            - containerPort: 8080
          readinessProbe:
            httpGet:
              path: /realms/master
              port: 8080
            initialDelaySeconds: 30
            periodSeconds: 10
            failureThreshold: 18
---
apiVersion: v1
kind: Service
metadata:
  name: keycloak
  namespace: keycloak
spec:
  type: LoadBalancer
  selector:
    app: keycloak
  ports:
    - port: 8080
      targetPort: 8080
```

- [ ] **Step 5: Validate manifests with dry-run (requires a running cluster)**

```bash
kubectl create namespace keycloak --dry-run=client -o yaml | kubectl apply -f -
kubectl apply --dry-run=client -f keycloak/keycloak-secrets.yaml
kubectl apply --dry-run=client -f keycloak/keycloak-db-pv.yaml
kubectl apply --dry-run=client -f keycloak/keycloak-postgres.yaml
kubectl apply --dry-run=client -f keycloak/keycloak.yaml
```

Expected: `... configured (dry run)` for each file, no errors.

- [ ] **Step 6: Commit**

```bash
git add keycloak/
git commit -m "feat: add Keycloak PostgreSQL-backed K8s manifests"
```

---

### Task 3: Script 01 — install-keycloak.sh

**Files:**
- Create: `install/01-install-keycloak.sh`

- [ ] **Step 1: Create install/01-install-keycloak.sh**

```bash
#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"
source "$SCRIPT_DIR/env.sh"

if [[ ! -f "$ROOT_DIR/config.env" ]]; then
  echo "ERROR: config.env not found. Copy config.env.example and fill in values." >&2
  exit 1
fi

echo "==> Creating namespace: $KEYCLOAK_NAMESPACE"
kubectl create namespace "$KEYCLOAK_NAMESPACE" --dry-run=client -o yaml | kubectl apply -f -

echo "==> Applying persistent volume"
kubectl apply -f "$ROOT_DIR/keycloak/keycloak-db-pv.yaml"

echo "==> Applying secrets"
kubectl apply -f "$ROOT_DIR/keycloak/keycloak-secrets.yaml"

echo "==> Deploying PostgreSQL"
kubectl apply -f "$ROOT_DIR/keycloak/keycloak-postgres.yaml"

echo "==> Waiting for PostgreSQL to be ready (up to 2 min)"
kubectl rollout status deployment/keycloak-postgres -n "$KEYCLOAK_NAMESPACE" --timeout=120s

echo "==> Deploying Keycloak"
kubectl apply -f "$ROOT_DIR/keycloak/keycloak.yaml"

echo "==> Waiting for Keycloak rollout (up to 5 min)"
kubectl rollout status deployment/keycloak -n "$KEYCLOAK_NAMESPACE" --timeout=300s

echo "==> Polling Keycloak readiness at /realms/master (up to 5 min)"
KEYCLOAK_IP=$(kubectl get svc keycloak -n "$KEYCLOAK_NAMESPACE" -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
for i in $(seq 1 30); do
  if curl -sf "http://$KEYCLOAK_IP:8080/realms/master" > /dev/null 2>&1; then
    echo "Keycloak ready at http://$KEYCLOAK_IP:8080"
    break
  fi
  if [[ "$i" -eq 30 ]]; then
    echo "ERROR: Keycloak not ready after 5 minutes" >&2
    exit 1
  fi
  echo "  waiting... ($i/30)"
  sleep 10
done

echo ""
echo "==> Keycloak installation complete"
echo "    URL:   http://$KEYCLOAK_IP:8080"
echo "    Admin: admin / admin"
```

- [ ] **Step 2: Make script executable and validate syntax**

```bash
chmod +x install/01-install-keycloak.sh
bash -n install/01-install-keycloak.sh
```

Expected: no output, exit 0.

- [ ] **Step 3: Commit**

```bash
git add install/01-install-keycloak.sh
git commit -m "feat: add install/01-install-keycloak.sh"
```

---

### Task 4: Script 02 — configure-keycloak-realm.sh

**Files:**
- Create: `install/02-configure-keycloak-realm.sh`

This script creates the `agentregistry` realm, 6 OIDC clients with protocol mappers, 2 groups, and 2 users. All operations are idempotent: HTTP 409 (resource already exists) is treated as success.

- [ ] **Step 1: Create install/02-configure-keycloak-realm.sh**

```bash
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
  "enabled": true,
  "credentials": [{"type":"password","value":"password","temporary":false}]
}'

kc_post "/admin/realms/$REALM/users" '{
  "username": "dev-user",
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
```

- [ ] **Step 2: Make executable and validate syntax**

```bash
chmod +x install/02-configure-keycloak-realm.sh
bash -n install/02-configure-keycloak-realm.sh
```

Expected: no output, exit 0.

- [ ] **Step 3: Commit**

```bash
git add install/02-configure-keycloak-realm.sh
git commit -m "feat: add install/02-configure-keycloak-realm.sh"
```

---

### Task 5: Script 03 — install-kagent-enterprise.sh

**Files:**
- Create: `install/03-install-kagent-enterprise.sh`

**Step 1 is blocking: run `helm show values` and confirm the exact `--set` key names before writing the script.** The values below are best-effort guesses; they must be verified against the actual chart output.

- [ ] **Step 1: Inspect kagent-enterprise Helm values (BLOCKING)**

Run this command. It does not require a cluster — it pulls chart metadata only.

```bash
source install/env.sh
helm show values \
  oci://us-docker.pkg.dev/solo-public/kagent-enterprise-helm/charts/kagent-enterprise \
  --version "$KAGENT_HELM_VERSION"
```

Find the following in the output and record the actual key paths:
- OIDC issuer URL key (look for `oidc`, `auth`, `openid`)
- OIDC client ID key
- OIDC client secret key
- Solo license key (look for `license`, `licenseKey`, `global.license`)

Update the `--set` flags in Step 2 to use the actual key names if they differ from `oidc.issuerUrl`, `oidc.clientId`, `oidc.clientSecret`, `license.key`.

- [ ] **Step 2: Create install/03-install-kagent-enterprise.sh**

Use the key names confirmed in Step 1 for the `--set` flags.

```bash
#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"
source "$SCRIPT_DIR/env.sh"
source "$ROOT_DIR/config.env"

if [[ -z "${SOLO_LICENSE_KEY:-}" ]]; then
  echo "ERROR: SOLO_LICENSE_KEY is not set in config.env" >&2
  exit 1
fi

# Determine Keycloak issuer URL from the running cluster
KEYCLOAK_IP=$(kubectl get svc keycloak -n "$KEYCLOAK_NAMESPACE" -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
KEYCLOAK_ISSUER="http://$KEYCLOAK_IP:8080/realms/agentregistry"

# Retrieve kagent-backend client secret fresh from Keycloak
ADMIN_TOKEN=$(curl -sf "http://$KEYCLOAK_IP:8080/realms/master/protocol/openid-connect/token" \
  -d "client_id=admin-cli" -d "username=admin" -d "password=admin" \
  -d "grant_type=password" | jq -r '.access_token')

KAGENT_BACKEND_UUID=$(curl -sf \
  "http://$KEYCLOAK_IP:8080/admin/realms/agentregistry/clients?clientId=kagent-backend" \
  -H "Authorization: Bearer $ADMIN_TOKEN" | jq -r '.[0].id')

KAGENT_BACKEND_SECRET=$(curl -sf \
  "http://$KEYCLOAK_IP:8080/admin/realms/agentregistry/clients/$KAGENT_BACKEND_UUID/client-secret" \
  -H "Authorization: Bearer $ADMIN_TOKEN" | jq -r '.value')

echo "==> Installing kagent-enterprise v$KAGENT_HELM_VERSION"
echo "    OIDC issuer: $KEYCLOAK_ISSUER"

# Key names verified against chart output in Task 5 Step 1.
# If a key name is wrong the helm install will still succeed but OIDC will not work.
helm upgrade --install kagent \
  "oci://us-docker.pkg.dev/solo-public/kagent-enterprise-helm/charts/kagent-enterprise" \
  --version "$KAGENT_HELM_VERSION" \
  --namespace "$KAGENT_NAMESPACE" \
  --create-namespace \
  --set license.key="$SOLO_LICENSE_KEY" \
  --set oidc.issuerUrl="$KEYCLOAK_ISSUER" \
  --set oidc.clientId="kagent-backend" \
  --set oidc.clientSecret="$KAGENT_BACKEND_SECRET" \
  --wait \
  --timeout 5m

echo ""
echo "==> kagent-enterprise installation complete"
kubectl get pods -n "$KAGENT_NAMESPACE"
```

- [ ] **Step 3: Make executable and validate syntax**

```bash
chmod +x install/03-install-kagent-enterprise.sh
bash -n install/03-install-kagent-enterprise.sh
```

Expected: no output, exit 0.

- [ ] **Step 4: Commit**

```bash
git add install/03-install-kagent-enterprise.sh
git commit -m "feat: add install/03-install-kagent-enterprise.sh"
```

---

### Task 6: Script 04 — install-agentregistry.sh

**Files:**
- Create: `install/04-install-agentregistry.sh`

**Step 1 is blocking: run `helm show values` and confirm the exact `--set` key names before writing the script.**

- [ ] **Step 1: Inspect agentregistry-enterprise Helm values (BLOCKING)**

Run this command. It does not require a cluster.

```bash
source install/env.sh
helm show values \
  oci://us-docker.pkg.dev/solo-public/agentregistry-enterprise/helm/agentregistry-enterprise \
  --version "$AGENTREGISTRY_HELM_VERSION"
```

Find the following in the output and record the actual key paths:
- OIDC issuer URL key
- OIDC client ID key
- OIDC client secret key
- Any required ClickHouse or telemetry toggles (note defaults — if enabled by default, no extra `--set` needed)

Update the `--set` flags in Step 2 if the key names differ from `oidc.issuerUrl`, `oidc.clientId`, `oidc.clientSecret`.

- [ ] **Step 2: Create install/04-install-agentregistry.sh**

Use the key names confirmed in Step 1 for the `--set` flags.

```bash
#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"
source "$SCRIPT_DIR/env.sh"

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
helm upgrade --install agentregistry \
  "oci://us-docker.pkg.dev/solo-public/agentregistry-enterprise/helm/agentregistry-enterprise" \
  --version "$AGENTREGISTRY_HELM_VERSION" \
  --namespace "$AGENTREGISTRY_NAMESPACE" \
  --create-namespace \
  --set oidc.issuerUrl="$KEYCLOAK_ISSUER" \
  --set oidc.clientId="ar-backend" \
  --set oidc.clientSecret="$AR_BACKEND_SECRET" \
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
```

- [ ] **Step 3: Make executable and validate syntax**

```bash
chmod +x install/04-install-agentregistry.sh
bash -n install/04-install-agentregistry.sh
```

Expected: no output, exit 0.

- [ ] **Step 4: Commit**

```bash
git add install/04-install-agentregistry.sh
git commit -m "feat: add install/04-install-agentregistry.sh"
```

---

### Task 7: Post-install schema discovery and OIDC token validation

**Execution order:** This task runs AFTER scripts 03 and 04 have been executed against the cluster. Its purpose is to validate that OIDC is wired up correctly and to discover the real CRD schemas for the k8s/ resources written in Tasks 11 and 12. If any step below fails, fix the root cause before proceeding.

**Files:**
- Modify: `install/03-install-kagent-enterprise.sh` (update `--set` flags if discovered key names differ)
- Modify: `install/04-install-agentregistry.sh` (update `--set` flags if discovered key names differ)
- Modify: `k8s/runtime-kagent.yaml` (update apiVersion/spec to match discovered CRD schema — Task 11 writes this file, so record discoveries here and apply them when creating the file)

- [ ] **Step 1: List installed CRDs from both charts**

```bash
source install/env.sh
echo "=== kagent CRDs ==="
kubectl get crds | grep -i kagent

echo ""
echo "=== agentregistry CRDs ==="
kubectl get crds | grep -i "ar\.dev\|agentregistry\|runtime\|accesspolicy"
```

Record the exact CRD names. You will need the correct `apiVersion` (group + version) for the Runtime, AccessPolicy, and any deployment resources.

- [ ] **Step 2: Inspect Runtime CRD schema**

Replace `<runtime-crd-name>` with the actual CRD name from Step 1.

```bash
kubectl explain <runtime-crd-name>
kubectl explain <runtime-crd-name> --recursive | head -60
```

Record:
- `apiVersion` (e.g., `ar.dev/v1alpha1`, `agentregistry.solo.io/v1`)
- Required `spec` fields: endpoint path, type value, any auth config

This is the schema for `k8s/runtime-kagent.yaml` (written in Task 11). Update Task 11's file content to match.

- [ ] **Step 3: Inspect AccessPolicy CRD schema**

Replace `<accesspolicy-crd-name>` with the actual CRD name from Step 1.

```bash
kubectl explain <accesspolicy-crd-name>
kubectl explain <accesspolicy-crd-name> --recursive | head -60
```

Record the actual field names for `principals`, `rules`, `actions`, and `resources`. These map to `k8s/access-policies/developers-policy.yaml` written in Task 11.

- [ ] **Step 4: Inspect kagent service endpoint**

```bash
kubectl get svc -n "$KAGENT_NAMESPACE"
kubectl get svc -n "$KAGENT_NAMESPACE" -o jsonpath='{.items[*].metadata.name}'
```

Record the service name and port that the AgentRegistry Runtime resource should point to. This is the `endpoint` value in `k8s/runtime-kagent.yaml`.

- [ ] **Step 5: Validate OIDC token for admin-user**

Get a token and decode it to verify issuer, audience, and groups claims are correct. If `python3 -c 'import jwt'` fails, install with `pip3 install pyjwt`.

```bash
source install/env.sh
KEYCLOAK_IP=$(kubectl get svc keycloak -n "$KEYCLOAK_NAMESPACE" -o jsonpath='{.status.loadBalancer.ingress[0].ip}')

TOKEN=$(curl -sf "http://$KEYCLOAK_IP:8080/realms/agentregistry/protocol/openid-connect/token" \
  -d "client_id=ar-cli-password" \
  -d "username=admin-user" \
  -d "password=password" \
  -d "grant_type=password" | jq -r '.access_token')

echo "Token obtained: ${TOKEN:0:20}..."

python3 - <<EOF
import base64, json, sys
parts = "$TOKEN".split(".")
payload = base64.urlsafe_b64decode(parts[1] + "==")
claims = json.loads(payload)
print(json.dumps(claims, indent=2))

errors = []
if "agentregistry" not in claims.get("iss", ""):
    errors.append(f"  iss is '{claims.get('iss')}' — expected agentregistry realm")
aud = claims.get("aud", [])
if isinstance(aud, str):
    aud = [aud]
if "ar-backend" not in aud:
    errors.append(f"  'ar-backend' missing from aud: {aud}")
if "kagent-backend" not in aud:
    errors.append(f"  'kagent-backend' missing from aud: {aud}")
groups = claims.get("groups", [])
if not groups:
    errors.append("  'groups' claim is empty or missing")
elif not any("admins" in g for g in groups):
    errors.append(f"  admin-user not in 'admins' group: {groups}")

if errors:
    print("\nFAIL — token claim issues:")
    for e in errors:
        print(e)
    sys.exit(1)
else:
    print("\nPASS — iss, aud (ar-backend + kagent-backend), and groups claims are correct")
EOF
```

Expected: `PASS` with no errors. If FAIL:
- Missing `ar-backend` in aud → the audience mapper was not applied to `ar-cli-password`; re-run script 02.
- Missing `groups` → the groups mapper was not applied; re-run script 02.
- Wrong `iss` → script 03/04 used the wrong issuer URL; check `$KEYCLOAK_ISSUER`.

- [ ] **Step 6: Validate OIDC token for dev-user**

```bash
source install/env.sh
KEYCLOAK_IP=$(kubectl get svc keycloak -n "$KEYCLOAK_NAMESPACE" -o jsonpath='{.status.loadBalancer.ingress[0].ip}')

TOKEN=$(curl -sf "http://$KEYCLOAK_IP:8080/realms/agentregistry/protocol/openid-connect/token" \
  -d "client_id=ar-cli-password" \
  -d "username=dev-user" \
  -d "password=password" \
  -d "grant_type=password" | jq -r '.access_token')

python3 - <<EOF
import base64, json, sys
parts = "$TOKEN".split(".")
payload = base64.urlsafe_b64decode(parts[1] + "==")
claims = json.loads(payload)
groups = claims.get("groups", [])
if not any("developers" in g for g in groups):
    print(f"FAIL — dev-user not in 'developers' group: {groups}")
    sys.exit(1)
print(f"PASS — dev-user groups: {groups}")
EOF
```

Expected: `PASS`. If FAIL, re-run script 02.

- [ ] **Step 7: Update install scripts with confirmed Helm key names (if needed)**

If the `helm show values` output in Tasks 5 and 6 showed different key names than `oidc.issuerUrl`, `oidc.clientId`, `oidc.clientSecret`, `license.key`, update the `--set` flags in `03-install-kagent-enterprise.sh` and `04-install-agentregistry.sh` now. Re-run the affected scripts to apply the corrected values.

- [ ] **Step 8: Commit discoveries**

```bash
git add install/03-install-kagent-enterprise.sh install/04-install-agentregistry.sh
git commit -m "fix: update Helm --set flag names to match chart values"
# (only commit if changes were needed; skip this step if nothing changed)
```

---

### Task 8: Pre-scaffolded agent — agents/myagent/

**Files:**
- Create: `agents/myagent/myagent/__init__.py`
- Create: `agents/myagent/myagent/agent.py`
- Create: `agents/myagent/pyproject.toml`
- Create: `agents/myagent/Dockerfile`
- Create: `agents/myagent/docker-compose.yaml`
- Create: `agents/myagent/agent.yaml`

- [ ] **Step 1: Create agents/myagent/myagent/agent.py**

```python
import random

from google.adk.agents import Agent


def roll_dice(sides: int = 6) -> dict:
    """Roll a fair dice and return the result.

    Args:
        sides: Number of sides on the dice. Defaults to 6.

    Returns:
        A dict with 'result' (the rolled value, 1..sides) and 'sides'.
    """
    result = random.randint(1, sides)
    return {"result": result, "sides": sides}


root_agent = Agent(
    name="myagent",
    model="gemini-2.5-flash",
    description="A dice-rolling agent. Ask it to roll a dice.",
    instruction=(
        "You are a friendly assistant that rolls dice for the user. "
        "When asked to roll a dice, call the roll_dice tool and report the result clearly."
    ),
    tools=[roll_dice],
)
```

- [ ] **Step 2: Create agents/myagent/myagent/__init__.py**

```python
from . import agent
```

- [ ] **Step 3: Create agents/myagent/pyproject.toml**

```toml
[tool.poetry]
name = "myagent"
version = "0.1.0"
description = "ADK dice-rolling agent for the AgentRegistry demo"
authors = []

[tool.poetry.dependencies]
python = "^3.12"
google-adk = "^1.0"

[build-system]
requires = ["poetry-core"]
build-backend = "poetry.core.masonry.api"
```

- [ ] **Step 4: Create agents/myagent/Dockerfile**

```dockerfile
FROM python:3.12-slim

WORKDIR /app

RUN pip install poetry==1.8.5 && \
    poetry config virtualenvs.create false

COPY pyproject.toml poetry.lock* ./
RUN poetry install --no-dev --no-interaction

COPY myagent/ ./myagent/

ENV GOOGLE_GENAI_USE_VERTEXAI=false

CMD ["adk", "api_server", "--host", "0.0.0.0", "--port", "8080", "myagent"]
```

- [ ] **Step 5: Create agents/myagent/docker-compose.yaml**

This file is generated by `arctl init` as part of the standard agent scaffold. It is retained for local development and testing only — the K8s demo does not use it.

```yaml
services:
  myagent:
    build: .
    ports:
      - "8080:8080"
    environment:
      - GOOGLE_API_KEY=${GOOGLE_API_KEY}
```

- [ ] **Step 6: Create agents/myagent/agent.yaml**

`${DOCKER_USERNAME}` is a placeholder rendered by `envsubst` in script 05 — do not hardcode a username here. The `env` block is passed through to the runtime by AgentRegistry when deploying via `arctl deploy`.

```yaml
apiVersion: ar.dev/v1alpha1
kind: Agent
metadata:
  name: myagent
spec:
  description: "ADK dice-rolling agent powered by Gemini 2.5 Flash"
  image: docker.io/${DOCKER_USERNAME}/myagent:latest
  runtime:
    framework: adk
    model: gemini-2.5-flash
  mcpServers:
    - name: myecho-mcp
  env:
    - name: GOOGLE_API_KEY
      valueFrom:
        secretKeyRef:
          name: google-api-key
          key: GOOGLE_API_KEY
```

- [ ] **Step 7: Validate Python syntax**

```bash
python3 -m py_compile agents/myagent/myagent/agent.py
```

Expected: no output, exit 0.

- [ ] **Step 8: Commit**

```bash
git add agents/myagent/
git commit -m "feat: add pre-scaffolded ADK dice-rolling agent"
```

---

### Task 9: Pre-scaffolded MCP server — mcp/myecho-mcp/

**Files:**
- Create: `mcp/myecho-mcp/myecho/__init__.py`
- Create: `mcp/myecho-mcp/myecho/server.py`
- Create: `mcp/myecho-mcp/Dockerfile`
- Create: `mcp/myecho-mcp/mcp.yaml`

- [ ] **Step 1: Create mcp/myecho-mcp/myecho/server.py**

```python
from mcp.server.fastmcp import FastMCP

mcp = FastMCP("myecho-mcp")


@mcp.tool()
def echo(message: str) -> str:
    """Echo the given message back unchanged.

    Args:
        message: The message to echo.

    Returns:
        The same message.
    """
    return message


if __name__ == "__main__":
    mcp.run()
```

- [ ] **Step 2: Create mcp/myecho-mcp/myecho/__init__.py**

```python
from . import server
```

- [ ] **Step 3: Create mcp/myecho-mcp/Dockerfile**

```dockerfile
FROM python:3.12-slim

WORKDIR /app

RUN pip install "mcp[cli]==1.9.4"

COPY myecho/ ./myecho/

CMD ["python", "-m", "myecho.server"]
```

- [ ] **Step 4: Create mcp/myecho-mcp/mcp.yaml**

`${DOCKER_USERNAME}` is rendered by `envsubst` in script 05.

```yaml
apiVersion: ar.dev/v1alpha1
kind: MCPServer
metadata:
  name: myecho-mcp
spec:
  description: "Echo MCP server — returns any message unchanged"
  image: docker.io/${DOCKER_USERNAME}/myecho-mcp:latest
  transport: stdio
```

- [ ] **Step 5: Validate Python syntax**

```bash
python3 -m py_compile mcp/myecho-mcp/myecho/server.py
```

Expected: no output, exit 0.

- [ ] **Step 6: Commit**

```bash
git add mcp/myecho-mcp/
git commit -m "feat: add pre-scaffolded echo MCP server"
```

---

### Task 10: Script 05 — publish-catalog.sh

**Files:**
- Create: `install/05-publish-catalog.sh`

Requires `scripts/port-forward.sh` to be running in a separate terminal before this script starts.

> **Note on arctl login flags:** Verify the exact password grant flags with `arctl login --help`. The flags below follow standard OAuth2 naming (`--grant-type password`).

- [ ] **Step 1: Create install/05-publish-catalog.sh**

```bash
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

echo "==> Building agent image: $DOCKER_USERNAME/myagent:latest"
docker build -t "$DOCKER_USERNAME/myagent:latest" "$ROOT_DIR/agents/myagent/"

echo "==> Pushing agent image"
docker push "$DOCKER_USERNAME/myagent:latest"

echo "==> Publishing myagent to catalog"
envsubst < "$ROOT_DIR/agents/myagent/agent.yaml" | arctl apply -f -

echo "==> Building MCP server image: $DOCKER_USERNAME/myecho-mcp:latest"
docker build -t "$DOCKER_USERNAME/myecho-mcp:latest" "$ROOT_DIR/mcp/myecho-mcp/"

echo "==> Pushing MCP server image"
docker push "$DOCKER_USERNAME/myecho-mcp:latest"

echo "==> Publishing myecho-mcp to catalog"
envsubst < "$ROOT_DIR/mcp/myecho-mcp/mcp.yaml" | arctl apply -f -

echo ""
echo "==> Catalog publish complete"
echo "    Agent:      myagent"
echo "    MCP server: myecho-mcp"
```

- [ ] **Step 2: Make executable and validate syntax**

```bash
chmod +x install/05-publish-catalog.sh
bash -n install/05-publish-catalog.sh
```

Expected: no output, exit 0.

- [ ] **Step 3: Commit**

```bash
git add install/05-publish-catalog.sh
git commit -m "feat: add install/05-publish-catalog.sh"
```

---

### Task 11: Kubernetes runtime and RBAC resources

**Files:**
- Create: `k8s/runtime-kagent.yaml`
- Create: `k8s/access-policies/developers-policy.yaml`

**Use the CRD schema discovered in Task 7 Steps 2–4** to fill in the correct `apiVersion`, field names, and endpoint. The YAML below uses the expected schema; update it to match the actual installed CRDs if Task 7 found differences.

- [ ] **Step 1: Create k8s/runtime-kagent.yaml**

Use the actual `apiVersion` and spec field names from `kubectl explain` in Task 7 Step 2. The endpoint value comes from `kubectl get svc` in Task 7 Step 4.

```yaml
apiVersion: ar.dev/v1alpha1
kind: Runtime
metadata:
  name: kagent
  namespace: agentregistry-system
spec:
  type: kagent
  config:
    endpoint: http://kagent.<KAGENT_NAMESPACE>.svc.cluster.local:<PORT>
```

Replace `<KAGENT_NAMESPACE>` and `<PORT>` with the service namespace and port found in Task 7 Step 4.

- [ ] **Step 2: Create k8s/access-policies/developers-policy.yaml**

Use the actual `apiVersion` and field names from `kubectl explain` in Task 7 Step 3.

```yaml
apiVersion: ar.dev/v1alpha1
kind: AccessPolicy
metadata:
  name: developers
  namespace: agentregistry-system
spec:
  description: "Developers: read catalog, invoke myagent"
  principals:
    - kind: Role
      name: developers
  rules:
    - actions:
        - "registry:read"
      resources:
        - kind: agent
          name: "*"
        - kind: runtime
          name: "*"
    - actions:
        - "runtime:invoke"
      resources:
        - kind: agent
          name: myagent
```

- [ ] **Step 3: Validate YAML syntax**

```bash
python3 -c "import yaml; yaml.safe_load(open('k8s/runtime-kagent.yaml'))"
python3 -c "import yaml; yaml.safe_load(open('k8s/access-policies/developers-policy.yaml'))"
```

Expected: no output, exit 0.

- [ ] **Step 4: Server-side dry-run (requires agentregistry CRDs to be installed)**

```bash
kubectl apply --dry-run=server -f k8s/runtime-kagent.yaml
kubectl apply --dry-run=server -f k8s/access-policies/developers-policy.yaml
```

Expected: `... configured (dry run)` for each file. If you get `no kind "Runtime" is registered`, the CRD name is wrong — check Task 7 Step 1 output and fix the `apiVersion`.

- [ ] **Step 5: Commit**

```bash
git add k8s/
git commit -m "feat: add Runtime and AccessPolicy K8s resources"
```

---

### Task 12: Script 06 — deploy-to-kagent.sh

**Files:**
- Create: `install/06-deploy-to-kagent.sh`

Deployment goes through AgentRegistry (`arctl deploy`) — **not** raw kagent CRDs. This is the correct path because:
1. AgentRegistry reads the catalog entry (which includes the env/secret spec from `agent.yaml`)
2. AgentRegistry instructs kagent to start the workload
3. The instance appears in the AgentRegistry UI and traces are captured

The `google-api-key` secret must exist in the kagent namespace before deployment so kagent can inject it per the `secretKeyRef` in `agent.yaml`.

Requires `scripts/port-forward.sh` to be running (same as script 05).

> **Note on arctl deploy flags:** Verify with `arctl deploy --help`. The flag `--runtime kagent` assumes the Runtime resource is named `kagent` (as defined in `k8s/runtime-kagent.yaml`).

- [ ] **Step 1: Create install/06-deploy-to-kagent.sh**

```bash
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

# Verify port-forward is active — arctl deploy talks to the registry at :12121
echo "==> Checking registry reachability at http://localhost:12121"
if ! curl -s --max-time 3 http://localhost:12121 -o /dev/null; then
  echo "ERROR: AgentRegistry is not reachable at http://localhost:12121" >&2
  echo "       Run scripts/port-forward.sh in a separate terminal first." >&2
  exit 1
fi

# Create the google-api-key secret in the kagent namespace.
# This secret is referenced by agent.yaml's secretKeyRef; kagent injects it into
# the agent container when AgentRegistry instructs it to deploy.
echo "==> Creating google-api-key secret in $KAGENT_NAMESPACE"
kubectl create secret generic google-api-key \
  --namespace="$KAGENT_NAMESPACE" \
  --from-literal=GOOGLE_API_KEY="$GOOGLE_API_KEY" \
  --dry-run=client -o yaml | kubectl apply -f -

# Register the kagent runtime with AgentRegistry.
# This Runtime resource tells AgentRegistry where kagent is running.
echo "==> Registering kagent Runtime with AgentRegistry"
kubectl apply -f "$ROOT_DIR/k8s/runtime-kagent.yaml"

# Deploy from the AgentRegistry catalog through to the kagent runtime.
# arctl deploy reads the catalog entry (which includes image + env spec) and
# instructs kagent to start the workload. The instance then appears in the UI.
echo "==> Deploying myagent via AgentRegistry → kagent"
# Verify flag names with: arctl deploy --help
arctl deploy myagent --runtime kagent

echo "==> Deploying myecho-mcp via AgentRegistry → kagent"
arctl deploy myecho-mcp --runtime kagent

echo ""
echo "==> Deployment complete"
echo "    Check AgentRegistry UI → Instances to confirm both workloads are Running."
echo "    Check pod status: kubectl get pods -n $KAGENT_NAMESPACE"
kubectl get pods -n "$KAGENT_NAMESPACE"
```

- [ ] **Step 2: Make executable and validate syntax**

```bash
chmod +x install/06-deploy-to-kagent.sh
bash -n install/06-deploy-to-kagent.sh
```

Expected: no output, exit 0.

- [ ] **Step 3: Commit**

```bash
git add install/06-deploy-to-kagent.sh
git commit -m "feat: add install/06-deploy-to-kagent.sh"
```

---

### Task 13: Script 07 — setup-rbac.sh

**Files:**
- Create: `install/07-setup-rbac.sh`

- [ ] **Step 1: Create install/07-setup-rbac.sh**

```bash
#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"
source "$SCRIPT_DIR/env.sh"

echo "==> Applying AccessPolicy for developers group"
kubectl apply -f "$ROOT_DIR/k8s/access-policies/developers-policy.yaml"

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
```

- [ ] **Step 2: Make executable and validate syntax**

```bash
chmod +x install/07-setup-rbac.sh
bash -n install/07-setup-rbac.sh
```

Expected: no output, exit 0.

- [ ] **Step 3: Commit**

```bash
git add install/07-setup-rbac.sh
git commit -m "feat: add install/07-setup-rbac.sh"
```

---

### Task 14: Helper scripts

**Files:**
- Create: `scripts/port-forward.sh`
- Create: `scripts/get-urls.sh`

- [ ] **Step 1: Create scripts/port-forward.sh**

```bash
#!/usr/bin/env bash
# Keep this running in a separate terminal during install (needed by scripts 05 and 06) and demo.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$(dirname "$SCRIPT_DIR")/install/env.sh"

echo "==> Port-forwarding AgentRegistry server to http://localhost:12121"
echo "    Keep this terminal open. Press Ctrl+C to stop."
kubectl -n "$AGENTREGISTRY_NAMESPACE" port-forward svc/agentregistry-enterprise-server 12121:12121
```

- [ ] **Step 2: Create scripts/get-urls.sh**

```bash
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
```

- [ ] **Step 3: Make scripts executable and validate syntax**

```bash
chmod +x scripts/port-forward.sh scripts/get-urls.sh
bash -n scripts/port-forward.sh
bash -n scripts/get-urls.sh
```

Expected: no output, exit 0 for both.

- [ ] **Step 4: Commit**

```bash
git add scripts/
git commit -m "feat: add port-forward and get-urls helper scripts"
```

---

### Task 15: Future RFE document

**Files:**
- Create: `docs/demo-rfe-registry-as-mcp.md`

- [ ] **Step 1: Create docs/demo-rfe-registry-as-mcp.md**

```markdown
# RFE: Registry-as-MCP-Server Demo

**Status:** Out of scope for the current demo iteration. Captured here for future planning.

## Goal

Expose the AgentRegistry catalog as an MCP server endpoint so AI assistants and agents can discover and invoke registered agents directly via the MCP protocol — without a human-facing UI.

## Motivation

The current demo shows a human-driven workflow: log into the UI, browse the catalog, click to deploy, open the chat panel. The registry-as-MCP-server pattern makes the catalog machine-accessible: an LLM can query "what agents are available?" and invoke them, turning AgentRegistry into a capability-discovery layer for multi-agent workflows.

## Proposed Architecture

```
LLM (Claude / Gemini / GPT)
  │  MCP protocol
  ▼
AgentRegistry MCP endpoint   ← new; serves tool list + invocation
  │  REST / gRPC
  ▼
AgentRegistry catalog backend
  │
  ├── myagent (deployed on kagent)
  └── myecho-mcp (deployed on kagent)
```

## Open Questions

1. Does agentregistry-enterprise already expose an MCP endpoint? Check `/.well-known/mcp` or `/mcp` on port 12121.
2. What authentication does the MCP endpoint use — same OIDC as the REST API?
3. Which MCP transport is supported: HTTP SSE, streamable HTTP, or stdio?

## Proposed Demo Steps

1. Configure `mcp` CLI or Claude Desktop to point at the AgentRegistry MCP endpoint.
2. Ask the LLM: "What agents are available in the registry?"
3. Ask the LLM: "Roll a dice for me." — LLM discovers myagent via catalog, invokes it, returns result.
4. Show traces in AgentRegistry UI for the LLM-initiated invocation.
```

- [ ] **Step 2: Commit**

```bash
git add docs/demo-rfe-registry-as-mcp.md
git commit -m "docs: add registry-as-MCP-server future RFE"
```

---

### Task 16: README.md

**Files:**
- Create: `README.md`

- [ ] **Step 1: Create README.md**

```markdown
# AgentRegistry Demo

A reproducible local demo of **Solo Enterprise for AgentRegistry**, replicating the AI vision pitch.

The demo shows the full agent lifecycle: scaffold → build → publish to catalog → deploy to kagent → chat → observe traces → demonstrate RBAC.

## Architecture

```
minikube (MetalLB)
├── namespace: keycloak              — Keycloak 26 + PostgreSQL (OIDC provider)
├── namespace: agentregistry-system  — AgentRegistry Enterprise (catalog, tracing, RBAC)
└── namespace: kagent                — kagent Enterprise (K8s AI runtime) + deployed agents
```

## Prerequisites

| Tool | Notes |
|------|-------|
| `minikube` | Running with MetalLB configured |
| `kubectl` | Configured for minikube context |
| `helm` v3.14+ | |
| `docker` | Docker Desktop running, logged in to Docker Hub |
| `arctl` | `curl -fsSL https://raw.githubusercontent.com/agentregistry-dev/agentregistry/main/scripts/get-arctl \| bash` |
| `envsubst` | macOS: `brew install gettext && brew link --force gettext` |
| `jq`, `curl` | macOS: `brew install jq` |
| `gcloud` | One-time: `gcloud auth configure-docker us-docker.pkg.dev` |
| Google API key | [aistudio.google.com/apikey](https://aistudio.google.com/apikey) |
| Solo license key | Enterprise license for kagent |
| Docker Hub account | Images are pushed here and pulled by the cluster |

### MetalLB quick setup (if not already done)

```bash
minikube addons enable metallb
minikube addons configure metallb
# Enter an IP range from your minikube subnet, e.g. 192.168.49.100-192.168.49.120
```

## Installation

### 1. Configure

```bash
cp config.env.example config.env
# Edit config.env — fill in GOOGLE_API_KEY, SOLO_LICENSE_KEY, DOCKER_USERNAME
```

### 2. Run install scripts in order

Each script is idempotent and safe to re-run.

```bash
./install/01-install-keycloak.sh
./install/02-configure-keycloak-realm.sh
./install/03-install-kagent-enterprise.sh
./install/04-install-agentregistry.sh
```

### 3. Start the port-forward (keep this terminal open for the rest of the demo)

```bash
./scripts/port-forward.sh
```

### 4. Publish agents and deploy

```bash
./install/05-publish-catalog.sh
./install/06-deploy-to-kagent.sh
./install/07-setup-rbac.sh
```

### 5. Print URLs and credentials

```bash
./scripts/get-urls.sh
```

## Demo Walkthrough

### 1 — Browse the Catalog

Open `http://localhost:12121` → log in as **admin-user / password** → navigate to **Catalog**.

Show `myagent` (ADK, Gemini 2.5 Flash, depends on myecho-mcp) and `myecho-mcp`.

### 2 — Check Instances

Navigate to **Instances** → `myagent` is Running on the kagent runtime.

### 3 — Chat

Click **Open Chat** on myagent → ask: *"Roll a dice"*

The agent calls the roll_dice tool and reports the result.

### 4 — Tracing

Navigate to **Tracing** → open the trace for the dice-roll interaction. Show the end-to-end span including token cost and latency breakdown.

### 5 — RBAC

Log out → log in as **dev-user / password**.

- Catalog is visible
- **Publish** and **Deploy** buttons are absent
- Chat with myagent works
- Any other restricted action returns 403

Log back in as **admin-user** to restore full access.

## Repository layout

```
install/      01–07 numbered install scripts + env.sh version pins
keycloak/     K8s manifests for Keycloak + PostgreSQL
agents/       pre-scaffolded ADK dice-roll agent (myagent)
mcp/          pre-scaffolded echo MCP server (myecho-mcp)
k8s/          Runtime resource + AccessPolicy
scripts/      port-forward.sh, get-urls.sh
docs/         future RFE: registry-as-MCP-server
```
```

- [ ] **Step 2: Validate README renders correctly**

Open in VS Code with `Cmd+Shift+V` (Markdown preview) and verify the prerequisites table and code blocks render without errors.

- [ ] **Step 3: Commit**

```bash
git add README.md
git commit -m "docs: add README with prerequisites, install guide, and demo walkthrough"
```

---

## Self-review

**Review findings addressed:**

| Finding | Resolution |
|---------|-----------|
| Script 06 bypassed AgentRegistry catalog→runtime path | Script 06 now uses `arctl deploy --runtime kagent`; deployment flows through AgentRegistry so instances appear in UI and traces are captured |
| Helm values and CRD schemas guessed without validation | Tasks 5+6: `helm show values` is now Step 1 (blocking, no-cluster required). Task 7: post-install schema discovery with `kubectl explain` + server-side dry-run before writing k8s/ YAML. Task 11: writes k8s/ YAML only after Task 7 discoveries. |
| `docker-compose.yaml` inclusion inconsistent with K8s-only track | Kept per design spec; Task 8 Step 5 now notes it is for local dev only, not part of the K8s demo |
| OIDC token validation not explicit | Task 7 Steps 5+6: explicit token validation — obtains token via password grant, decodes JWT, checks `iss`, `aud` (ar-backend + kagent-backend), `groups` claim for both users |

**Spec coverage check:**

| Spec requirement | Covered in |
|-----------------|-----------|
| config.env.example with 3 vars | Task 1 |
| install/env.sh sourced by all scripts | Tasks 1, 3–6, 10, 12–14 |
| Keycloak PostgreSQL-backed manifests | Task 2 |
| Script 01 install-keycloak | Task 3 |
| Script 02 realm config via REST API | Task 4 |
| 6 OIDC clients + correct grant types | Task 4 |
| Groups: admins, developers; users: admin-user, dev-user | Task 4 |
| Script 03 kagent-enterprise Helm | Task 5 |
| Script 04 agentregistry-enterprise Helm | Task 6 |
| Post-install schema + OIDC validation | Task 7 |
| ADK dice-roll agent pre-scaffolded | Task 8 |
| Echo MCP server pre-scaffolded | Task 9 |
| Script 05 publish-catalog (build+push+publish) | Task 10 |
| k8s/runtime-kagent.yaml (schema-verified) | Task 11 |
| k8s/access-policies/developers-policy.yaml | Task 11 |
| Script 06 deploy via AgentRegistry → kagent | Task 12 |
| Script 07 setup-rbac | Task 13 |
| port-forward.sh, get-urls.sh | Task 14 |
| docs/demo-rfe-registry-as-mcp.md | Task 15 |
| README with prereqs, install, demo walkthrough | Task 16 |
| Scripts 03/04 query Keycloak independently for client secrets | Tasks 5, 6 |

**Type/name consistency:**
- Secret `keycloak-secrets` — defined in Task 2, referenced in Task 2 deployments ✓
- Namespace vars `$KEYCLOAK_NAMESPACE / $AGENTREGISTRY_NAMESPACE / $KAGENT_NAMESPACE` — defined in Task 1, used in Tasks 3–14 ✓
- Secret `google-api-key` key `GOOGLE_API_KEY` — created in Task 12, referenced in Task 8 agent.yaml ✓
- Service names `keycloak` / `keycloak-postgres` — defined in Task 2, used in Tasks 3–6 ✓
- Runtime name `kagent` — defined in Task 11 runtime-kagent.yaml, referenced in Task 12 `arctl deploy --runtime kagent` ✓
- AccessPolicy name `developers` — defined in Task 11, applied by Task 13 ✓
