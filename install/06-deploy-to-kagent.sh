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

# Requires an active arctl session from script 05 (arctl login persists a token on disk).
# If the token has expired since running 05, re-run 05-publish-catalog.sh first.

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
# Runtime is an ar.dev/v1alpha1 resource stored in the agentregistry server DB.
# It MUST be applied with arctl apply (NOT kubectl apply).
echo "==> Registering kagent Runtime with AgentRegistry"
arctl apply -f "$ROOT_DIR/k8s/runtime-kagent.yaml"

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
