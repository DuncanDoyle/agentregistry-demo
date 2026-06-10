#!/usr/bin/env bash
# Keep this running in a separate terminal during install (needed by scripts 05 and 06) and demo.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$(dirname "$SCRIPT_DIR")/install/env.sh"

echo "==> Port-forwarding AgentRegistry server to http://localhost:12121"
echo "    Keep this terminal open. Press Ctrl+C to stop."
kubectl -n "$AGENTREGISTRY_NAMESPACE" port-forward svc/agentregistry-enterprise-server 12121:12121
