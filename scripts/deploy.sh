#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HELM_REPO_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
WORKSPACE_DIR="$(cd "${HELM_REPO_DIR}/.." && pwd)"
INFRA_TF_DIR="${WORKSPACE_DIR}/SLM-DevOps-Infrastructure/terraform"

NAMESPACE="${NAMESPACE:-slm-devops}"
RELEASE_NAME="${RELEASE_NAME:-slm-devops}"
AWS_REGION="${AWS_REGION:-eu-west-1}"
AWS_ACCOUNT_ID="${AWS_ACCOUNT_ID:-$(aws sts get-caller-identity --query Account --output text)}"
ECR_REGISTRY="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com"
IMAGE_TAG="${IMAGE_TAG:-v1}"
USE_ESO="${USE_ESO:-true}"

ORCH_REMOTE_SECRET="${ORCH_REMOTE_SECRET:-slm-devops/orchestrator}"
SLM_REMOTE_SECRET="${SLM_REMOTE_SECRET:-slm-devops/slm-inference}"

if command -v terraform >/dev/null 2>&1 && [[ -f "${INFRA_TF_DIR}/terraform.tfstate" ]]; then
  ORCH_REMOTE_SECRET="$(terraform -chdir="${INFRA_TF_DIR}" output -raw orchestrator_secret_name 2>/dev/null || echo "${ORCH_REMOTE_SECRET}")"
  SLM_REMOTE_SECRET="$(terraform -chdir="${INFRA_TF_DIR}" output -raw slm_inference_secret_name 2>/dev/null || echo "${SLM_REMOTE_SECRET}")"
fi

echo "==> Ensuring namespace '${NAMESPACE}' exists..."
kubectl create namespace "${NAMESPACE}" --dry-run=client -o yaml | kubectl apply -f -

if [[ "${USE_ESO}" == "true" ]]; then
  echo "==> Using External Secrets Operator (AWS Secrets Manager -> K8s Secrets)."
  echo "    (Make sure you ran SLM-DevOps-Infrastructure/scripts/sync-secrets-to-aws.sh at least once.)"
else
  echo "==> USE_ESO=false: Skipping External Secrets Operator (expects pre-created K8s Secrets)."
fi

echo "==> Installing/Upgrading Helm release '${RELEASE_NAME}'..."
helm upgrade --install "${RELEASE_NAME}" "${HELM_REPO_DIR}/charts/slm-devops" \
  --namespace "${NAMESPACE}" \
  --set "ecrRegistry=${ECR_REGISTRY}" \
  --set "imageTag=${IMAGE_TAG}" \
  --set "externalSecrets.enabled=${USE_ESO}" \
  --set "externalSecrets.awsRegion=${AWS_REGION}" \
  --set "externalSecrets.orchestratorRemoteSecret=${ORCH_REMOTE_SECRET}" \
  --set "externalSecrets.slmInferenceRemoteSecret=${SLM_REMOTE_SECRET}" \
  --wait \
  --timeout 5m

ALB_HOST="$(kubectl get ingress slm-devops-ingress -n "${NAMESPACE}" -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)"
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
