#!/usr/bin/env bash
# arctl-based version of 06-deploy-to-kagent.sh.
# Requires arctl v2026.6.0+ in PATH (install: see README prerequisites).
# The original curl-based script (06-deploy-to-kagent.sh) remains as a working fallback.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"
source "$SCRIPT_DIR/env.sh"
source "$ROOT_DIR/config.env"

if ! command -v arctl &>/dev/null; then
  echo "ERROR: arctl not found in PATH. Install v2026.6.0+ and ensure ~/.arctl/bin is in PATH." >&2
  exit 1
fi

if [[ -z "${GOOGLE_API_KEY:-}" ]]; then
  echo "ERROR: GOOGLE_API_KEY is not set in config.env" >&2
  exit 1
fi
export GOOGLE_API_KEY  # must be exported so envsubst can substitute it in deployment YAMLs

# Verify port-forward is active
echo "==> Checking registry reachability at http://localhost:12121"
if ! curl -s --max-time 3 http://localhost:12121 -o /dev/null; then
  echo "ERROR: AgentRegistry is not reachable at http://localhost:12121" >&2
  echo "       Run scripts/port-forward.sh in a separate terminal first." >&2
  exit 1
fi

# Obtain an OIDC token via arctl and export it so subsequent arctl calls pick it up.
echo "==> Logging in to AgentRegistry as admin-user"
KEYCLOAK_IP=$(kubectl get svc keycloak -n "$KEYCLOAK_NAMESPACE" -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
if [[ -z "$KEYCLOAK_IP" ]]; then
  echo "ERROR: Cannot resolve Keycloak service IP. Has script 01 been run?" >&2
  exit 1
fi

export OIDC_ISSUER="http://$KEYCLOAK_IP:8080/realms/agentregistry"
arctl user login \
  --oidc-flow=password-credentials \
  --oidc-client-id=ar-cli-password \
  --oidc-username=admin-user \
  --oidc-password=password
export ARCTL_API_TOKEN
ARCTL_API_TOKEN=$(arctl user info --show-tokens | jq -r .access_token)

# Register the kagent Runtime with AgentRegistry (idempotent — safe to re-run).
# Only virtual-default is seeded at server startup; the Kubernetes runtime must be
# explicitly registered.
echo "==> Registering kagent runtime with AgentRegistry"
arctl apply -f "$ROOT_DIR/agentregistry/runtimes/kagent.yaml"

# Create Deployment resources. envsubst is used for files containing env var placeholders
# (${GOOGLE_API_KEY} in myagent-deployment.yaml).
echo "==> Deploying myagent via AgentRegistry → kagent"
envsubst < "$ROOT_DIR/agentregistry/deployments/myagent-deployment.yaml" | arctl apply -f -

echo "==> Deploying myecho-mcp via AgentRegistry → kagent"
arctl apply -f "$ROOT_DIR/agentregistry/deployments/myecho-mcp-deployment.yaml"

echo ""
echo "==> Deployment complete"
echo "    Check AgentRegistry UI → Instances to confirm both workloads are Running."
echo "    Check pod status: kubectl get pods -n $KAGENT_NAMESPACE"
kubectl get pods -n "$KAGENT_NAMESPACE"
