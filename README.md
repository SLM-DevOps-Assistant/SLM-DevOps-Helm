# SLM DevOps Helm & Kubernetes

Kubernetes **Helm Chart** and deployment scripts for the **SLM-DevOps-Assistant** platform on Amazon EKS.

> AWS cloud infrastructure (**VPC, ECR, EKS, AWS Load Balancer Controller**) lives in the sibling Terraform repository: **`SLM-DevOps-Infrastructure`**.

## Repository Structure

```text
SLM-DevOps-Helm/
├── examples/
│   └── secrets.example.yaml        # Template only — real secrets applied out-of-band
├── scripts/
│   └── deploy.sh                   # Syncs K8s Secret from local .env + runs helm upgrade --install
└── charts/slm-devops/
    ├── Chart.yaml
    ├── values.yaml
    └── templates/
        ├── _helpers.tpl            # Shared Helm label/name helpers
        ├── NOTES.txt               # Post-install CLI instructions printed by Helm
        ├── platform/               # Cluster storage, config, Redis, NetworkPolicy, ALB Ingress
        └── services/               # Application microservices (chat-ui, orchestrator, MCPs, SLM)
```

## Usage

```bash
# Validate locally
helm lint --strict ./charts/slm-devops

# Deploy to EKS (reads AWS account/region + creates K8s Secret out-of-band)
./scripts/deploy.sh
```
