#!/usr/bin/env bash
# Export demo environment variables from config.env into the current shell.
#
# Must be sourced, not executed:
#   source scripts/set-env.sh
#   . scripts/set-env.sh

# Detect execution vs sourcing — variables only persist when sourced
if [[ "${BASH_SOURCE[0]:-}" == "$0" && -z "${ZSH_EVAL_CONTEXT:-}" ]]; then
  echo "ERROR: This script must be sourced, not executed:" >&2
  echo "  source $0" >&2
  exit 1
fi

# Search upward from CWD for config.env
_config_env=""
_dir="$PWD"
while [[ "$_dir" != "/" ]]; do
  if [[ -f "$_dir/config.env" ]]; then
    _config_env="$_dir/config.env"
    break
  fi
  _dir="$(dirname "$_dir")"
done
unset _dir

if [[ -z "$_config_env" ]]; then
  echo "ERROR: config.env not found (searched from $PWD to /)." >&2
  unset _config_env
  return 1
fi

source "$_config_env"
unset _config_env

export DOCKER_USERNAME GOOGLE_API_KEY MINIKUBE_PROFILE

echo "Environment variables set: DOCKER_USERNAME=$DOCKER_USERNAME, MINIKUBE_PROFILE=$MINIKUBE_PROFILE"
