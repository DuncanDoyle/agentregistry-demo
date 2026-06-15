#!/usr/bin/env bash
# Log in to AgentRegistry with arctl and export ARCTL_API_TOKEN.
#
# Must be sourced, not executed:
#   source scripts/arctl-login.sh
#   . scripts/arctl-login.sh

# Detect execution vs sourcing — variables only persist when sourced
if [[ "${BASH_SOURCE[0]:-}" == "$0" && -z "${ZSH_EVAL_CONTEXT:-}" ]]; then
  echo "ERROR: This script must be sourced, not executed:" >&2
  echo "  source $0" >&2
  exit 1
fi

# Find and source set-env.sh using the same upward search as set-env.sh itself
_set_env=""
_dir="$PWD"
while [[ "$_dir" != "/" ]]; do
  if [[ -f "$_dir/scripts/set-env.sh" ]]; then
    _set_env="$_dir/scripts/set-env.sh"
    break
  fi
  _dir="$(dirname "$_dir")"
done
unset _dir

if [[ -z "$_set_env" ]]; then
  echo "ERROR: scripts/set-env.sh not found (searched from $PWD to /)." >&2
  unset _set_env
  return 1
fi

source "$_set_env"
unset _set_env

KEYCLOAK_IP=$(kubectl get svc keycloak -n keycloak \
  -o jsonpath='{.status.loadBalancer.ingress[0].ip}')

if [[ -z "$KEYCLOAK_IP" ]]; then
  echo "ERROR: Cannot resolve Keycloak service IP. Is the cluster running?" >&2
  return 1
fi

export OIDC_ISSUER="http://$KEYCLOAK_IP:8080/realms/agentregistry"

arctl user login \
  --oidc-flow=password-credentials \
  --oidc-client-id=ar-cli-password \
  --oidc-username=admin-user \
  --oidc-password=password

export ARCTL_API_TOKEN
ARCTL_API_TOKEN=$(arctl user info --show-tokens | jq -r .access_token)

echo "Logged in. ARCTL_API_TOKEN is set (expires in ~5 minutes)."
