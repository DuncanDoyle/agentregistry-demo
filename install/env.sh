#!/usr/bin/env bash
# Version pins and namespace constants sourced by all install scripts.
# Update version pins here when upgrading the demo stack.

export KEYCLOAK_VERSION="26.1.3"
export AGENTREGISTRY_HELM_VERSION="2026.5.4"
# Verify the latest kagent-enterprise version with:
# gcloud artifacts tags list --repository=kagent-enterprise-helm --location=us --project=solo-public --package="charts/kagent-enterprise"
# The chart uses semver (e.g. 0.4.5), not calver.
export KAGENT_HELM_VERSION="0.4.5"

export KEYCLOAK_NAMESPACE="keycloak"
export AGENTREGISTRY_NAMESPACE="agentregistry-system"
export KAGENT_NAMESPACE="kagent"
