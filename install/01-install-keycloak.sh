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

echo "==> Polling for LoadBalancer IP assignment (up to 2 min)"
KEYCLOAK_IP=""
for i in $(seq 1 12); do
  KEYCLOAK_IP=$(kubectl get svc keycloak -n "$KEYCLOAK_NAMESPACE" \
    -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null || true)
  if [[ -n "$KEYCLOAK_IP" ]]; then
    echo "  LoadBalancer IP: $KEYCLOAK_IP"
    break
  fi
  if [[ "$i" -eq 12 ]]; then
    echo "ERROR: LoadBalancer IP not assigned after 2 minutes" >&2
    exit 1
  fi
  echo "  waiting for IP... ($i/12)"
  sleep 10
done

echo "==> Polling Keycloak readiness at /realms/master (up to 5 min)"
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
