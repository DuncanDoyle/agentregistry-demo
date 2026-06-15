# On-Behalf-Of (OBO) Token Flow During Agent Chat

This document traces what happens to tokens at every hop when a user sends a chat message to an agent — and specifically how kagent's On-Behalf-Of mechanism threads the user's identity through the request chain.

Source: [Solo Enterprise for kagent OBO docs](https://docs.solo.io/kagent-enterprise/docs/main/security/obo)

---

## Why OBO Exists

When a user invokes an agent, the request passes through multiple services: the user's browser → AgentRegistry → kagent → agentgateway → the agent pod. Along that chain, the raw OIDC token issued by Keycloak (audience: `ar-backend`, `kagent-backend`) is appropriate for validating the user at AgentRegistry and kagent. But it is not appropriate for forwarding deeper into the stack:

- The agent pod is untrusted code — handing it the user's OIDC token gives it the user's full credentials and lets it impersonate the user to any Keycloak-secured service.
- Downstream services called by the agent (another agent, an MCP tool, an internal API) need to know *who* the original user was, but should only trust a token scoped to the specific agent making the call.

OBO solves this by having kagent issue a new token that says *"agent X is acting on behalf of user Y"*. agentgateway validates this token before routing to the agent pod, and the agent can present it to downstream services without exposing the user's original Keycloak credential.

---

## Tokens in Play

There are two tokens in an OBO-enabled chat flow.

**User OIDC token** (issued by Keycloak)

```json
{
  "iss": "http://<KEYCLOAK_IP>:8080/realms/agentregistry",
  "sub": "<user-uuid>",
  "aud": ["ar-backend", "kagent-backend", "account"],
  "azp": "ar-ui",
  "groups": ["admins"],
  "preferred_username": "admin-user",
  "exp": 1749559200
}
```

Signed with Keycloak's RS256 key. Verifiable by any service that trusts the Keycloak JWKS endpoint.

**OBO token** (issued by kagent)

```json
{
  "alg": "RS256",
  "typ": "JWT",
  "kid": "<key-id>"
}
.
{
  "iss": "kagent.kagent",
  "aud": ["kagent/myagent"],
  "iat": 1749559200,
  "nbf": 1749559200,
  "exp": 1749645600,
  "sub": "<user-uuid>",
  "act": {
    "sub": "system:serviceaccount:kagent:myagent"
  }
}
```

Signed with kagent's own RSA private key (stored in the `jwt` Kubernetes Secret in the `kagent` namespace). Key claims:

| Claim | Value | Meaning |
|---|---|---|
| `iss` | `"kagent.kagent"` | Issuer: `kagent.<namespace>` |
| `aud` | `["kagent/myagent"]` | Scoped to the target agent (`namespace/name`) |
| `sub` | `<user-uuid>` | Original user's identity, preserved from the OIDC token |
| `act.sub` | `"system:serviceaccount:kagent:myagent"` | Kubernetes service account of the agent doing the acting |
| `exp` | `iat + 24h` | OBO tokens expire after 24 hours |

> Note: When `OBO_CLAIMS_TO_PROPAGATE` is non-empty, additional claims from the user's OIDC token (e.g. `groups`, `email`) are copied into the OBO token. With `OBO_CLAIMS_TO_PROPAGATE: ""` (the current demo setting), none are propagated.

---

## Full Request Flow

### Step 1 — User sends a chat message

The user types a message in the AgentRegistry browser UI. The browser holds an OIDC access token obtained via the `ar-ui` client (authorization code + PKCE).

```
Browser
  POST http://localhost:12121/api/v1/agents/myagent/chat
  Authorization: Bearer <user OIDC token>
  Body: { "message": "Roll a dice" }
```

### Step 2 — AgentRegistry validates and forwards

AgentRegistry validates the token (`aud` contains `ar-backend` ✓, `iss` ✓, `exp` ✓). It reads the `groups` claim to determine the user's platform role.

AgentRegistry then forwards the invocation to kagent's A2A endpoint, passing the user's OIDC token through unchanged. Because the token already contains `kagent-backend` in its `aud` claim (the dual-audience mapper ensures this), kagent can validate it directly without a fresh token exchange.

```
AgentRegistry server
  POST http://kagent-controller.kagent.svc.cluster.local:8083/...
  Authorization: Bearer <user OIDC token>   ← same token forwarded
```

### Step 3 — kagent validates, authorizes, and creates the OBO token

kagent validates the user OIDC token (`aud` contains `kagent-backend` ✓). It maps the `groups` claim to an internal role (`admins` → `global.Admin`) and evaluates any `AccessPolicy` CRDs for the target agent.

If the request is authorized, kagent's `obo-jwt` controller creates the OBO token:

1. Reads the RSA private key from the `jwt` Kubernetes Secret.
2. Builds a new JWT with `iss=kagent.kagent`, `aud=["kagent/myagent"]`, `sub=<user-uuid>`, `act.sub=system:serviceaccount:kagent:myagent`.
3. Signs the JWT with RS256 using its own private key.
4. Sets the `X-User-ID` request header to the user's subject claim as a convenience for downstream services that don't want to parse the JWT.

```
kagent controller
  [builds OBO JWT]
    iss     = "kagent.kagent"
    aud     = ["kagent/myagent"]
    sub     = <user-uuid>                               ← preserved from user token
    act.sub = "system:serviceaccount:kagent:myagent"    ← agent's K8s service account
    exp     = iat + 24h
```

### Step 4 — kagent forwards to agentgateway with the OBO token

kagent forwards the A2A request to agentgateway, replacing the user's OIDC token with the OBO token. agentgateway sits in the path between kagent and the agent pod.

```
kagent controller
  POST <agentgateway>/...
  Authorization: Bearer <OBO token>
  X-User-ID: <user-uuid>
```

### Step 5 — agentgateway validates the OBO token

agentgateway fetches kagent's public key from the JWKS endpoint and validates the OBO token signature and standard claims (`iss`, `aud`, `exp`, `nbf`).

```
agentgateway
  GET http://kagent-controller.kagent.svc.cluster.local:8083/jwks.json
  ← {"keys": [{"alg":"RS256","kty":"RSA","kid":"...","n":"...","e":"..."}]}

  validates: RS256 signature ✓, aud=["kagent/myagent"] ✓, exp ✓
```

The JWKS endpoint is live and returns the RSA public key corresponding to the `jwt` secret:

```
curl http://localhost:8083/jwks.json
```

### Step 6 — agentgateway routes to the agent pod

With the OBO token validated, agentgateway forwards the request to the myagent pod on port 8080. The agent pod never sees the user's raw OIDC credential.

### Step 7 — myagent processes the request

The ADK framework inside the myagent container receives the request. It invokes Gemini using the injected `GOOGLE_API_KEY` (a service-level credential, independent of the user's identity) and calls tools as needed (`roll_dice`, or `echo` via myecho-mcp).

If myagent needed to call an OBO-aware downstream service on behalf of the user, it would present the OBO token from the incoming request. That downstream service would validate it by fetching kagent's public key from `/jwks.json` and verifying the RS256 signature.

In the current demo, neither Gemini nor myecho-mcp validates the OBO token, so it is present in the request context but not actively consumed by the agent code.

### Step 8 — Response returns through the chain

```
myagent pod → agentgateway → kagent controller → AgentRegistry server → browser
```

Traces flow via OTel from the myagent pod to the AgentRegistry telemetry collector and appear in the tracing UI.

---

## Flow Diagram

```
User browser
  │  POST /api/.../chat
  │  Bearer: <Keycloak OIDC token>   aud=[ar-backend, kagent-backend]
  ▼
AgentRegistry  ── validates: aud=ar-backend ✓
  │  POST kagent A2A :8083
  │  Bearer: <Keycloak OIDC token>   ← forwarded as-is
  ▼
kagent controller  ── validates: aud=kagent-backend ✓
  │                ── RBAC: groups → global.Admin ✓
  │                ── AccessPolicy: ALLOW ✓
  │                ── obo-jwt: signs OBO token with RSA key
  │  POST agentgateway
  │  Bearer: <OBO token>   iss=kagent.kagent, aud=[kagent/myagent], sub=<user-uuid>
  │  X-User-ID: <user-uuid>
  ▼
agentgateway  ── GET :8083/jwks.json → validates OBO token ✓
  │  POST myagent pod :8080
  ▼
myagent pod
  │  Gemini API (GOOGLE_API_KEY)
  │  myecho-mcp (stdio/agentgateway)
  └──▶ response
```

---

## Configuration

`SKIP_OBO` and `OBO_CLAIMS_TO_PROPAGATE` live in the `kagent-enterprise-config` ConfigMap in the `kagent` namespace.

| Setting | Value in this demo | Effect |
|---|---|---|
| `SKIP_OBO` | `false` | OBO is active. Setting to `true` would bypass OBO token creation. |
| `OBO_CLAIMS_TO_PROPAGATE` | `""` | No claims are copied from the user's OIDC token into the OBO token. Set to a comma-separated list of claim names (e.g. `"groups,email"`) to propagate those claims so downstream services can see them. |

The `jwt` Kubernetes Secret in the `kagent` namespace must exist before kagent starts. It contains the RSA private key used to sign OBO tokens. If the secret is missing, kagent's `obo-jwt` reconciler never loads a signing key and all A2A chat requests fail with `"obo token handler not ready"`.

---

## kagent as Its Own STS

kagent does **not** use Keycloak's token exchange endpoint (RFC 8693 `grant_type=token-exchange`) to produce OBO tokens. It signs them itself using a locally-held RSA key pair and exposes the corresponding public key at `/jwks.json` on its own HTTP server (port 8083).

This has two practical consequences:

- **No Keycloak round-trip per request.** OBO token creation is a local CPU operation, not an HTTP call to Keycloak.
- **Downstream validation uses kagent's JWKS, not Keycloak's.** Any service that needs to validate an OBO token fetches `http://kagent-controller.kagent.svc.cluster.local:8083/jwks.json`. Keycloak's JWKS endpoint cannot be used to verify these tokens.

---

## Relationship to auth.md

The broader authentication setup — Keycloak realm, OIDC clients, dual-audience tokens, AccessPolicy enforcement — is documented in `docs/auth.md`. This document focuses narrowly on the token lifecycle during a chat invocation. Section 10 of `auth.md` provides additional context on the OBO configuration values.
