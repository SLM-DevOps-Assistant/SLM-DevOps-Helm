# SLM DevOps Helm & Kubernetes

Kubernetes **Helm Chart** and deployment scripts for the **SLM-DevOps-Assistant** platform on Amazon EKS.

> AWS cloud infrastructure (**VPC, ECR, EKS, AWS Load Balancer Controller**) lives in the sibling Terraform repository: **`SLM-DevOps-Infrastructure`**.

## Repository Structure

```text
SLM-DevOps-Helm/
├── argocd/
│   ├── project.yaml                # Least-privilege Argo CD AppProject
│   └── application.yaml            # GitOps Application (prune + selfHeal) watching charts/slm-devops
├── examples/
│   └── secrets.example.yaml        # Reference for local non-ESO installs (EKS uses AWS Secrets Manager + ESO)
└── charts/slm-devops/
    ├── Chart.yaml
    ├── values.yaml
    └── templates/
        ├── _helpers.tpl            # Shared Helm label/name helpers
        ├── NOTES.txt               # Post-install CLI instructions printed by Helm
        ├── platform/               # StorageClass, ConfigMap, ExternalSecrets, Redis, NetworkPolicy, ALB Ingress
        └── services/               # Application microservices (chat-ui, orchestrator, MCPs, SLM)
```

## Usage (GitOps with Argo CD)

```bash
# Validate chart locally
helm lint --strict ./charts/slm-devops

# 1. Populate secrets directly in AWS Secrets Manager (`slm-devops/orchestrator` & `slm-devops/slm-inference`)

# 2. Bootstrap Argo CD GitOps (one-time)
kubectl apply -f argocd/project.yaml -f argocd/application.yaml

# 3. Access private Argo CD UI locally
kubectl port-forward svc/argo-cd-argocd-server -n argocd 8080:443
```

> **Note:** Once Argo CD manages the release (`selfHeal: true`), commit config changes (such as `config.frontendUrl`, `config.corsOrigins`, and OAuth callback URLs) to `charts/slm-devops/values.yaml` in Git instead of running `helm upgrade --set` manually.
