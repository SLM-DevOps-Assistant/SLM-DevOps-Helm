#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HELM_REPO_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
WORKSPACE_DIR="$(cd "${HELM_REPO_DIR}/.." && pwd)"

NAMESPACE="${NAMESPACE:-slm-devops}"
RELEASE_NAME="${RELEASE_NAME:-slm-devops}"
AWS_REGION="${AWS_REGION:-eu-west-1}"
AWS_ACCOUNT_ID="${AWS_ACCOUNT_ID:-$(aws sts get-caller-identity --query Account --output text)}"
ECR_REGISTRY="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com"
IMAGE_TAG="${IMAGE_TAG:-v1}"

ORCH_ENV="${WORKSPACE_DIR}/LangGraph-Agent-Orchestrator/.env"
SLM_ENV="${WORKSPACE_DIR}/SLM-Mock/.env"

read_env_var() {
  local file="$1"
  local key="$2"
  if [[ -f "${file}" ]]; then
    grep -E "^${key}=" "${file}" | head -n1 | cut -d'=' -f2- | tr -d '\r' || true
  fi
}

echo "==> Ensuring namespace '${NAMESPACE}' exists..."
kubectl create namespace "${NAMESPACE}" --dry-run=client -o yaml | kubectl apply -f -

echo "==> Syncing Kubernetes Secret 'slm-devops-secrets' out-of-band (values never logged)..."
MCP_GITHUB_TOKEN="${MCP_GITHUB_TOKEN:-$(read_env_var "${ORCH_ENV}" MCP_GITHUB_TOKEN)}"
GITHUB_OAUTH_CLIENT_ID="${GITHUB_OAUTH_CLIENT_ID:-$(read_env_var "${ORCH_ENV}" GITHUB_OAUTH_CLIENT_ID)}"
GITHUB_OAUTH_CLIENT_SECRET="${GITHUB_OAUTH_CLIENT_SECRET:-$(read_env_var "${ORCH_ENV}" GITHUB_OAUTH_CLIENT_SECRET)}"
GITLAB_OAUTH_CLIENT_ID="${GITLAB_OAUTH_CLIENT_ID:-$(read_env_var "${ORCH_ENV}" GITLAB_OAUTH_CLIENT_ID)}"
GITLAB_OAUTH_CLIENT_SECRET="${GITLAB_OAUTH_CLIENT_SECRET:-$(read_env_var "${ORCH_ENV}" GITLAB_OAUTH_CLIENT_SECRET)}"
TOKEN_ENCRYPTION_KEY="${TOKEN_ENCRYPTION_KEY:-$(read_env_var "${ORCH_ENV}" TOKEN_ENCRYPTION_KEY)}"
LLM_API_KEY="${LLM_API_KEY:-$(read_env_var "${ORCH_ENV}" LLM_API_KEY)}"
DEEPSEEK_API_KEY="${DEEPSEEK_API_KEY:-$(read_env_var "${SLM_ENV}" DEEPSEEK_API_KEY)}"

kubectl create secret generic slm-devops-secrets \
  --namespace "${NAMESPACE}" \
  --from-literal="MCP_GITHUB_TOKEN=${MCP_GITHUB_TOKEN}" \
  --from-literal="GITHUB_OAUTH_CLIENT_ID=${GITHUB_OAUTH_CLIENT_ID}" \
  --from-literal="GITHUB_OAUTH_CLIENT_SECRET=${GITHUB_OAUTH_CLIENT_SECRET}" \
  --from-literal="GITLAB_OAUTH_CLIENT_ID=${GITLAB_OAUTH_CLIENT_ID}" \
  --from-literal="GITLAB_OAUTH_CLIENT_SECRET=${GITLAB_OAUTH_CLIENT_SECRET}" \
  --from-literal="TOKEN_ENCRYPTION_KEY=${TOKEN_ENCRYPTION_KEY}" \
  --from-literal="LLM_API_KEY=${LLM_API_KEY:-internal-key}" \
  --from-literal="DEEPSEEK_API_KEY=${DEEPSEEK_API_KEY}" \
  --dry-run=client -o yaml | kubectl apply -f -

echo "==> Installing/Upgrading Helm release '${RELEASE_NAME}'..."
helm upgrade --install "${RELEASE_NAME}" "${HELM_REPO_DIR}/charts/slm-devops" \
  --namespace "${NAMESPACE}" \
  --set "ecrRegistry=${ECR_REGISTRY}" \
  --set "imageTag=${IMAGE_TAG}" \
  --wait \
  --timeout 5m

ALB_HOST="$(kubectl get ingress slm-devops-ingress -n "${NAMESPACE}" -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)"
INFRA_TF_DIR="${WORKSPACE_DIR}/SLM-DevOps-Infrastructure/terraform"
CF_URL=""
if command -v terraform >/dev/null 2>&1 && [[ -f "${INFRA_TF_DIR}/terraform.tfstate" ]]; then
  CF_URL="$(terraform -chdir="${INFRA_TF_DIR}" output -raw cloudfront_url 2>/dev/null || true)"
fi

PUBLIC_URL="${PUBLIC_BASE_URL:-${CF_URL:-}}"
if [[ -z "${PUBLIC_URL}" && -n "${ALB_HOST}" ]]; then
  PUBLIC_URL="http://${ALB_HOST}"
fi

if [[ -n "${PUBLIC_URL}" ]]; then
  PUBLIC_URL="${PUBLIC_URL%/}"
  echo "==> Syncing OAuth & CORS URLs to ${PUBLIC_URL}..."
  helm upgrade "${RELEASE_NAME}" "${HELM_REPO_DIR}/charts/slm-devops" \
    --namespace "${NAMESPACE}" \
    --reuse-values \
    --set "config.frontendUrl=${PUBLIC_URL}" \
    --set "config.corsOrigins=${PUBLIC_URL}" \
    --set "config.githubOauthCallbackUrl=${PUBLIC_URL}/api/v1/auth/github/callback" \
    --set "config.gitlabOauthCallbackUrl=${PUBLIC_URL}/api/v1/auth/gitlab/callback" \
    --wait \
    --timeout 3m
  echo "==> Application live at: ${PUBLIC_URL}"
else
  echo "==> ALB hostname is still provisioning. Check with: kubectl get ingress -n ${NAMESPACE}"
fi
