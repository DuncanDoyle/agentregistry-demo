# Authentication and Authorization in the AgentRegistry Demo

This document covers every OAuth 2.0 / OIDC moving part in the demo: how clients are configured, what tokens look like, which component validates what, how RBAC decisions are made, and where OBO and agent identity fit into the broader picture. It is intended to grow as the demo evolves.

---

## 1. Identity Provider: Keycloak

Keycloak runs in the `keycloak` namespace, exposed on a MetalLB LoadBalancer IP. It is the single source of truth for identity in this demo.

**Realm:** `agentregistry`
**Issuer URL:** `http://<KEYCLOAK_IP>:8080/realms/agentregistry`
**JWKS endpoint:** `http://<KEYCLOAK_IP>:8080/realms/agentregistry/protocol/openid-connect/certs`

Both AgentRegistry and kagent discover the JWKS endpoint automatically from the issuer URL via the standard OpenID Connect discovery document at `/.well-known/openid-configuration`. Neither is given the JWKS URL directly.

---

## 2. OIDC Clients

Six clients are registered in the realm. They fall into two categories: **backend** (confidential, server-side) and **frontend** (public, human-facing).

### Backend clients (confidential)

| Client | Grant types | Purpose |
|--------|-------------|---------|
| `ar-backend` | Service accounts (client credentials) | AgentRegistry server validates tokens against this audience |
| `kagent-backend` | Service accounts (client credentials) | kagent controller validates tokens against this audience |

Both are confidential (`publicClient: false`) with a client secret managed by Keycloak. `serviceAccountsEnabled: true` allows each service to obtain its own token (client credentials flow) if it ever needs to call out to another service as itself.

### Frontend / CLI clients (public)

| Client | Grant types | Purpose |
|--------|-------------|---------|
| `ar-cli-password` | Direct access grants (password) | arctl scripted login (used in install scripts) |
| `ar-cli-interactive` | Device authorization grant | arctl interactive login (user opens browser to authorize) |
| `ar-ui` | Authorization code + PKCE | AgentRegistry browser UI |
| `kagent-ui` | Authorization code + PKCE | kagent browser UI |

Public clients have no client secret — the security comes from PKCE (for browser flows) or the fact that password/device grants require valid user credentials.

---

## 3. Protocol Mappers

Two mappers are applied to **all six clients**. This means every token issued from this realm — regardless of which client was used to obtain it — carries these two additions.

### Groups mapper (`oidc-group-membership-mapper`)

Adds a `groups` claim to the token containing the user's Keycloak group memberships.

```json
"groups": ["admins"]        // for admin-user
"groups": ["developers"]    // for dev-user
```

`full.path: false` means the claim contains plain group names (`"admins"`) not paths (`"/admins"`).

### Audience mappers (`oidc-audience-mapper`)

Two audience mappers add both backend client IDs to every token's `aud` claim:

```json
"aud": ["ar-backend", "kagent-backend", "account"]
```

**Why both audiences on every token?** A token issued via `ar-cli-password` (for arctl) needs to be accepted by *both* AgentRegistry (`ar-backend`) and kagent (`kagent-backend`). Without both audiences in every token, a user could authenticate to AgentRegistry but have their token rejected when AgentRegistry forwards it to kagent for invocation. The dual audience means one login produces a token valid across the entire platform.

---

## 4. Users and Groups

| User | Password | Groups | Intended role |
|------|----------|--------|---------------|
| `admin-user` | `password` | `admins` | Full platform access |
| `dev-user` | `password` | `developers` | Read catalog, invoke myagent only |

---

## 5. Token Structure

A decoded access token for `admin-user` (obtained via `ar-cli-password`) looks like:

```json
{
  "iss": "http://192.168.64.50:8080/realms/agentregistry",
  "sub": "<uuid>",
  "aud": ["ar-backend", "kagent-backend", "account"],
  "exp": 1749559200,
  "iat": 1749555600,
  "azp": "ar-cli-password",
  "groups": ["admins"],
  "preferred_username": "admin-user",
  "email_verified": false
}
```

Key claims:
- `iss` — the issuer, validated by both AgentRegistry and kagent
- `aud` — must contain the validating backend's client ID
- `azp` — the client that was used to *obtain* the token (not the same as audience)
- `groups` — used for RBAC decisions by both AgentRegistry and kagent

---

## 6. Authentication Flows

### 6.1 arctl scripted login (password grant)

Used by `install/05-publish-catalog.sh` and `install/06-deploy-to-kagent.sh`.

```
arctl login --grant-type password --client-id ar-cli-password --username admin-user --password password

  → POST /realms/agentregistry/protocol/openid-connect/token
      grant_type=password
      client_id=ar-cli-password
      username=admin-user
      password=password

  ← access_token, refresh_token, expires_in
```

arctl stores the token on disk. Subsequent `arctl apply` and `arctl deploy` calls include it as `Authorization: Bearer <token>`.

The password grant is used in scripts because it is non-interactive. It is not recommended for production use — prefer the device authorization flow for human logins.

### 6.2 arctl interactive login (device authorization grant)

Used when running `arctl login` without `--grant-type password` (i.e., the `ar-cli-interactive` client).

```
arctl login

  1. POST /realms/agentregistry/protocol/openid-connect/auth/device
     client_id=ar-cli-interactive
     ← device_code, user_code, verification_uri, expires_in, interval

  2. arctl prints: "Open https://... and enter code: ABCD-1234"

  3. User opens browser → authenticates → approves

  4. arctl polls:
     POST /realms/agentregistry/protocol/openid-connect/token
       grant_type=urn:ietf:params:oauth:grant-type:device_code
       device_code=<device_code>
       client_id=ar-cli-interactive
     ← access_token (once user has approved)
```

No redirect URI needed. The device flow is designed for CLI tools and devices without a browser.

### 6.3 Browser UI login (authorization code + PKCE)

Used by the AgentRegistry UI (`ar-ui` client) and kagent UI (`kagent-ui` client).

```
Browser → GET /realms/agentregistry/protocol/openid-connect/auth
            client_id=ar-ui
            response_type=code
            redirect_uri=http://localhost:12121/callback
            code_challenge=<SHA256(verifier)>
            code_challenge_method=S256

        ← Keycloak login page

User authenticates →

Keycloak → GET http://localhost:12121/callback?code=<auth_code>

Browser → POST /realms/agentregistry/protocol/openid-connect/token
            grant_type=authorization_code
            code=<auth_code>
            client_id=ar-ui
            code_verifier=<verifier>

        ← access_token, id_token, refresh_token
```

PKCE (Proof Key for Code Exchange, RFC 7636) prevents authorization code interception attacks. The browser generates a random verifier, hashes it into a challenge, and proves it owns the original verifier when exchanging the code for a token.

---

## 7. Token Validation at AgentRegistry

AgentRegistry validates every inbound API request using the `ar-backend` OIDC client.

**Configuration** (Helm values set by `install/04-install-agentregistry.sh`):
```
oidc.issuer       = http://<KEYCLOAK_IP>:8080/realms/agentregistry
oidc.clientId     = ar-backend
oidc.clientSecret = <from Keycloak>
oidc.superuserRole = admins
```

**Validation steps:**
1. Fetch JWKS from the issuer's discovery document
2. Verify token signature
3. Check `iss` matches the configured issuer
4. Check `aud` contains `ar-backend`
5. Check `exp` (not expired)
6. Read `groups` claim

**Authorization:**
- `oidc.superuserRole = "admins"` → users in the `admins` group get unrestricted platform access (publish, deploy, manage runtimes)
- Users not in `admins` are subject to AccessPolicies (see section 9)

The client secret is used for token introspection if needed, and potentially for the AgentRegistry server to obtain its own service token for calls to external systems.

---

## 8. Token Validation at kagent

kagent's controller validates inbound API requests on its HTTP API at port 8083 (`kagent-controller.kagent.svc.cluster.local:8083`).

**Configuration** — stored in the `kagent-enterprise-config` ConfigMap in the `kagent` namespace:
```
OIDC_ISSUER     = http://<KEYCLOAK_IP>:8080/realms/agentregistry
OIDC_CLIENT_ID  = kagent-backend
OIDC_SECRET_REF = kagent-enterprise-oidc-secret   ← name of the K8s Secret
OIDC_SECRET_KEY = clientSecret                     ← key within that Secret
K8S_JWKS_URL    =                                  ← empty: uses OIDC discovery
```

The kagent controller reads this ConfigMap and the referenced Secret **programmatically via the Kubernetes API** at startup — they are not injected as environment variables. This allows the config to be updated without restarting the pod.

**Validation steps:**
1. Discover JWKS from `OIDC_ISSUER/.well-known/openid-configuration` (since `K8S_JWKS_URL` is empty)
2. Verify token signature
3. Check `aud` contains `kagent-backend`
4. Read `groups` claim

**Role mapping** — the `rbac-config-kagent-enterprise` ConfigMap maps Keycloak group names to kagent internal roles using a CEL expression:

```json
{
  "roleMapper": "claims.Groups.transformList(i, v, v in rolesMap, rolesMap[v])",
  "roleMappings": {
    "admins":    "global.Admin",
    "readers":   "global.Reader",
    "writers":   "global.Writer"
  }
}
```

A user in the `admins` Keycloak group gets the `global.Admin` role in kagent. The `developers` group has no mapping here — it is controlled at a finer grain by `AccessPolicy` resources (section 9).

---

## 9. Fine-Grained Authorization: AccessPolicy

The `AccessPolicy` CRD (`policy.kagent-enterprise.solo.io/v1alpha1`) is installed by the `kagent-enterprise-crds` Helm chart. It lives in the `kagent` namespace alongside the resources it protects.

**Current policy** (`k8s/access-policies/developers-policy.yaml`):

```yaml
apiVersion: policy.kagent-enterprise.solo.io/v1alpha1
kind: AccessPolicy
metadata:
  name: developers-allow-myagent
  namespace: kagent
spec:
  action: ALLOW
  from:
    subjects:
      - kind: UserGroup
        userGroup:
          claimName: groups
          claimValue: developers
          issuer: http://<KEYCLOAK_IP>:8080/realms/agentregistry
  targetRef:
    kind: Agent
    name: myagent
```

**What it does:** Users whose token contains `"groups": ["developers"]` (from the specified issuer) are allowed to interact with the `myagent` Agent resource.

The kagent controller evaluates AccessPolicies by inspecting the `groups` claim in the incoming JWT. The `issuer` field pins which Keycloak realm the claim must originate from — preventing tokens from a different realm from matching even if they happen to contain the same group name.

**Demo effect:** `dev-user` can chat with myagent, but cannot publish, deploy, or invoke any other agent. `admin-user` bypasses AccessPolicy evaluation entirely via the `global.Admin` role.

---

## 10. On-Behalf-Of (OBO)

OBO is configured but not yet active in this demo.

From `kagent-enterprise-config`:
```
SKIP_OBO:               false    ← OBO is enabled in principle
OBO_CLAIMS_TO_PROPAGATE: ""      ← no claims propagated yet
```

**What OBO is:** When an agent (running as a workload) needs to call a downstream service on behalf of the human user who triggered the invocation, it uses OAuth 2.0 Token Exchange (RFC 8693). The agent exchanges the user's token for a new, scoped token that it can use to call the downstream API — while preserving the user's identity in the token's `sub` and `act` claims.

**Why it matters for agentic workflows:** Without OBO, an agent either runs with a static service account (losing the user's identity in downstream calls) or passes the user's raw token around (which has security implications and doesn't scope down permissions). OBO threads the needle: the downstream service sees "this request is on behalf of `admin-user`" without the agent having the user's original credentials.

**Flow sketch (when enabled):**
```
User → AgentRegistry (with user token)
  → kagent (user token forwarded)
    → Agent pod wants to call External API
      → POST /realms/agentregistry/protocol/openid-connect/token
          grant_type=urn:ietf:params:oauth:grant-type:token-exchange
          subject_token=<user's token>
          requested_token_type=urn:ietf:params:oauth:token-type:access_token
          audience=external-api-client
        ← new token: sub=<user-uuid>, act.sub=<agent-service-account>
      → calls External API with exchanged token
```

`OBO_CLAIMS_TO_PROPAGATE` controls which claims from the original user token are copied into the exchanged token (e.g., `groups`, custom attributes).

---

## 11. Agent Identity

In the current demo, the deployed agent (`myagent`) runs with a fixed identity:

- **Google API key** — injected as a K8s Secret (`google-api-key` in the `kagent` namespace), referenced by `agent.yaml`'s `secretKeyRef`. The agent authenticates to Gemini as the demo's service identity, not as the invoking user.

There is no per-user credential isolation at the LLM layer today. All users who invoke myagent share the same Gemini API key.

**Future consideration (elicitation):** In a production agentic system, the agent may need to request credentials at runtime — for example, prompting the user to authorize access to their Google Drive, or acquiring a token for a specific API the user has access to. This "elicitation" pattern is not yet modeled in this demo.

---

## 12. Summary: Which Component Validates What

| Component | Validates using | Checks `aud` contains | RBAC source |
|-----------|----------------|----------------------|-------------|
| AgentRegistry server | `ar-backend` client / JWKS | `ar-backend` | `oidc.superuserRole` + AccessPolicies |
| kagent controller (port 8083) | `kagent-backend` client / JWKS | `kagent-backend` | `rbac-config-kagent-enterprise` + AccessPolicy CRDs |
| Keycloak itself | N/A (it is the IdP) | N/A | Realm admin credentials |

---

## 13. Open Questions / Future Sections

- **Refresh token behavior** — how long do tokens live, and what happens when arctl's token expires mid-demo?
- **OBO flows in practice** — when AgentRegistry forwards a user token to kagent, is it raw forwarding or a token exchange?
- **Agent-to-agent identity** — when myagent calls myecho-mcp, what identity does it present?
- **Elicitation patterns** — how to model dynamic credential acquisition for agents that need user-delegated access to external APIs
- **mTLS / workload identity** — is there any mesh-level authentication between the kagent controller and agent pods, or is it purely token-based?
