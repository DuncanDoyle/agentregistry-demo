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
