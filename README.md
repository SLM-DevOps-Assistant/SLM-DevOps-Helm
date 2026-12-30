# SLM DevOps Helm & Kubernetes

Kubernetes **Helm Chart** and deployment scripts for the **SLM-DevOps-Assistant** platform on Amazon EKS.

> AWS cloud infrastructure (**VPC, ECR, EKS, AWS Load Balancer Controller**) lives in the sibling Terraform repository: **`SLM-DevOps-Infrastructure`**.

## Repository Structure

```text
SLM-DevOps-Helm/
├── examples/
│   └── secrets.example.yaml        # Reference for local non-ESO installs (EKS uses AWS Secrets Manager + ESO)
├── scripts/
│   └── deploy.sh                   # Deploys Helm chart (with ESO) and syncs ALB/CloudFront OAuth & CORS URLs
└── charts/slm-devops/
    ├── Chart.yaml
    ├── values.yaml
    └── templates/
        ├── _helpers.tpl            # Shared Helm label/name helpers
        ├── NOTES.txt               # Post-install CLI instructions printed by Helm
        ├── platform/               # StorageClass, ConfigMap, ExternalSecrets, Redis, NetworkPolicy, ALB Ingress
        └── services/               # Application microservices (chat-ui, orchestrator, MCPs, SLM)
```

## Usage

```bash
# Validate locally
helm lint --strict ./charts/slm-devops

# 1. Populate AWS Secrets Manager out-of-band (first time or on manual rotation)
../SLM-DevOps-Infrastructure/scripts/sync-secrets-to-aws.sh

# 2. Deploy to EKS (ESO automatically syncs AWS Secrets Manager -> K8s Secrets)
./scripts/deploy.sh
```
