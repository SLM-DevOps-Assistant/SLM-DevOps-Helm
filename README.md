# SLM DevOps Helm & Kubernetes

Kubernetes **Helm Chart** and deployment scripts for the **SLM-DevOps-Assistant** platform on Amazon EKS.

> AWS cloud infrastructure (**VPC, ECR, EKS, AWS Load Balancer Controller**) lives in the sibling Terraform repository: **`SLM-DevOps-Infrastructure`**.

## Chart Overview (`charts/slm-devops`)

Deploys all 6 microservices into namespace `slm-devops`:
- `chat-ui` (`:3000`) — Next.js 16 frontend
- `langgraph-orchestrator` (`:8000`) — FastAPI + LangGraph multi-agent gateway (`CHECKPOINTER_BACKEND=redis`)
- `redis` (`:6379`) — StatefulSet (`gp3` EBS PVC) for LangGraph checkpoints & encrypted GitHub OAuth tokens
- `github-mcp-server` (`:8082`) — Official read-only/branch-PR GitHub MCP container
- `sandbox-mcp-server` (`:8083`) — Non-root isolated static analysis & test execution sandbox (`NetworkPolicy` isolated)
- `slm-inference` (`:8080`) — Internal OpenAI-compatible SLM service (`http://slm-inference:8080/v1`), ready to swap from proxy mode to CPU GGUF or GPU vLLM (`values.yaml` -> `slmInference.gpu.enabled`)
- `ingress` — AWS ALB Ingress (`idle_timeout.timeout_seconds=180`, routing `/api/v1/auth/github` -> orchestrator and `/` -> chat-ui)

## Usage

```bash
# Validate locally
helm lint ./charts/slm-devops

# Deploy to EKS (reads AWS account/region + creates K8s Secret out-of-band)
./scripts/deploy.sh
```

