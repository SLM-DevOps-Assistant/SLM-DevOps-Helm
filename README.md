# SLM-DevOps-Helm — Cloud-Native Kubernetes Orchestration & GitOps Documentation

> **Production Kubernetes Helm Chart and Argo CD GitOps configuration for the _SLM-DevOps-Assistant_ multi-agent AI software engineering platform on Amazon EKS.**

---

## Table of Contents

1. [Executive Overview & Cloud Vision](#1-executive-overview--cloud-vision)
2. [Three-Layer Cloud Architecture](#2-three-layer-cloud-architecture)
3. [Kubernetes System Architecture](#3-kubernetes-system-architecture)
4. [Repository Structure & Chart Anatomy](#4-repository-structure--chart-anatomy)
5. [Microservices & Workloads Deep Dive](#5-microservices--workloads-deep-dive)
6. [Runtime Execution Flows](#6-runtime-execution-flows)
7. [Platform Primitives (Ingress, Storage, Config & Secrets)](#7-platform-primitives-ingress-storage-config--secrets)
8. [Security Architecture & LLM Security Controls](#8-security-architecture--llm-security-controls)
9. [Cost Optimization & SLM Inference Strategy](#9-cost-optimization--slm-inference-strategy)
10. [Cloud-Native & Kubernetes Best Practices](#10-cloud-native--kubernetes-best-practices)
11. [Helm Values Configuration Reference](#11-helm-values-configuration-reference)
12. [Deployment, Operations & Troubleshooting Guide](#12-deployment-operations--troubleshooting-guide)

---

## 1. Executive Overview & Cloud Vision

### Project Context
The **SLM-DevOps-Assistant** platform implements an end-to-end AI-powered software engineering, automated testing, code quality, and DevOps assistant powered by **Small Language Models (SLMs)** (such as fine-tuned Qwen and Phi families). As specified in the project architecture (*Efficient Small Language Models for Intelligent Software Engineering, Testing and DevOps*), the platform delivers a full lifecycle pipeline:

```text
Repository -> Code Analysis -> AI Review -> Test Generation -> Automated Testing
           -> Bug/Fix Suggestions -> Quality Assessment -> CI/CD -> Deployment Assistance -> Monitoring/Audit
```

### Why a Cloud-Native Open-Source SLM Platform?
Running frontier proprietary LLMs at scale for continuous code analysis, repository scanning, and multi-agent workflows introduces high per-token costs, vendor lock-in, and data-privacy concerns. Conversely, running an AI software engineering stack locally requires heavy developer workstations and manual setup.

**`SLM-DevOps-Helm`** bridges this gap by orchestrating the entire multi-agent platform as a **turnkey, low-cost, high-performance cloud deployment on Amazon EKS**:

- **Ultra-Low Inference Cost:** Uses compact, domain-specialized open-source SLMs (currently `forge-qwen2.5-coder-3b` served over an OpenAI-compatible vLLM endpoint, with drop-in support for in-cluster GPU vLLM inference), drastically lowering GPU memory consumption, latency, and cost per task compared to large general-purpose LLMs.
- **Lean Compute Footprint:** The entire control plane, UI, LangGraph orchestrator, background security scanner, Redis state store, and polyglot execution sandbox request only **1.40 vCPU** and **2.5 GiB RAM** combined — fitting comfortably on two Free-Tier-eligible `m7i-flex.large` CPU nodes.
- **Zero-Touch SaaS Experience:** Developers authenticate via GitHub or GitLab OAuth through a unified React/TypeScript web application fronted by an AWS Application Load Balancer (ALB), with zero local tool installation required.
- **Defense-in-Depth Security:** Enforces strict Kubernetes `NetworkPolicy` isolation, non-root execution, dropped Linux capabilities, MCP tool allow-listing, AWS Secrets Manager synchronization, and least-privilege GitOps.

---

## 2. Three-Layer Cloud Architecture

To enforce strict separation of concerns and independent lifecycles, the cloud platform is split across three layers:

| Layer | Repository / Scope | Responsibility | Automation Mechanism |
| :--- | :--- | :--- | :--- |
| **Layer 1: Cloud Infrastructure** | `SLM-DevOps-Infrastructure` | Provisions AWS VPC (2-AZ public/private subnets, single NAT Gateway), 4 private ECR repos, EKS `1.33` cluster (`2 × m7i-flex.large` private worker nodes), IRSA/OIDC, EBS CSI driver, AWS Load Balancer Controller, Metrics Server, External Secrets Operator (ESO), Argo CD, and empty AWS Secrets Manager containers. | Terraform CI/CD via GitHub Actions + S3 remote state + keyless GitHub OIDC + manual production approval gate. |
| **Layer 2: Application CI/CD** | Microservice repos (`chat_ui`, `agent_orchestrator`, `sandbox_mcp`, `slm-inference`) | Runs static analysis (Ruff), unit & integration tests, Docker Buildx builds, pushes immutable 7-char Git SHA images to Amazon ECR via OIDC, and commits the updated tag into `SLM-DevOps-Helm/charts/slm-devops/values.yaml`. | Per-repo GitHub Actions (`ci.yml`) with `yq` GitOps tag bump (`[skip ci]`). |
| **Layer 3: Kubernetes & GitOps** | **`SLM-DevOps-Helm` (this repository)** | Declaratively defines all Kubernetes workloads, Services, Ingress, ConfigMaps, ExternalSecrets, StatefulSets, StorageClasses, NetworkPolicies, and Argo CD manifests. | Argo CD continuous reconciliation (`prune: true`, `selfHeal: true`, `ServerSideApply=true`). |

---

## 3. Kubernetes System Architecture

All application pods run inside private VPC subnets with zero public IP addresses. Only the AWS Application Load Balancer resides in public subnets, routing external HTTP traffic directly to pod IPs (`target-type: ip`).

```mermaid
flowchart TB
    User["Developer Browser / OAuth Client"]

    subgraph AWS_Public["AWS VPC — Public Subnets"]
        ALB["AWS Application Load Balancer<br/>slm-devops-ingress (target-type: ip, idle: 240s)"]
    end

    subgraph EKS["Amazon EKS Cluster (Private Subnets)"]
        subgraph NS_Argo["Namespace: argocd"]
            ArgoCD["Argo CD Controller<br/>AppProject: slm-devops<br/>prune + selfHeal"]
        end

        subgraph NS_App["Namespace: slm-devops"]
            ChatUI["chat-ui<br/>Deployment :3000<br/>React/TypeScript"]
            Orch["langgraph-orchestrator<br/>Deployment :8000<br/>FastAPI + LangGraph"]
            Scanner["scanner-worker<br/>Deployment (no svc)<br/>Scheduled Trivy + SLM"]

            subgraph MCP["MCP Tool & Execution Plane"]
                GHMCP["github-mcp-server<br/>Deployment :8082<br/>13-Tool Allow-List"]
                Sandbox["sandbox-mcp-server<br/>Deployment :8083<br/>Semgrep/Trivy/Linters/Tests<br/>emptyDir: /tmp (2Gi), /cache/trivy (1Gi)"]
            end

            subgraph State["Persistence & Inference"]
                Redis["redis<br/>StatefulSet :6379<br/>AOF + 5Gi gp3 EBS"]
                SLM["slm-inference<br/>Deployment :8080<br/>Optional In-Cluster SLM / vLLM"]
            end

            CM["ConfigMap<br/>slm-devops-config"]
            ESO["ExternalSecrets (ESO)<br/>5m sync interval"]
            K8sSec["K8s Secrets<br/>orchestrator / slm-inference"]
        end
    end

    subgraph External["External Cloud Services"]
        SM["AWS Secrets Manager<br/>slm-devops/orchestrator<br/>slm-devops/slm-inference"]
        ForgeSLM["External Open-Source SLM Endpoint<br/>vLLM (forge-qwen2.5-coder-3b)"]
        GitProviders["GitHub / GitLab APIs & OAuth"]
        GitHelm["GitHub: SLM-DevOps-Helm (main)"]
    end

    User -->|"HTTP / OAuth"| ALB
    ALB -->|"/* (default)"| ChatUI
    ALB -->|"/api/v1/auth/github<br/>/api/v1/auth/gitlab"| Orch
    ChatUI -->|"Internal HTTP (:8000)"| Orch

    Orch -->|"Checkpointing"| Redis
    Orch -->|"MCP HTTP (:8082)"| GHMCP
    Orch -->|"MCP HTTP (:8083)"| Sandbox
    Orch -->|"OpenAI API (default)"| ForgeSLM
    Orch -.->|"Fallback / Local Mode (:8080)"| SLM

    Scanner -->|"State / Coordination"| Redis
    Scanner -->|"Trivy Scan (:8083)"| Sandbox
    Scanner -->|"Remediation SLM"| ForgeSLM
    Scanner -.->|"Fallback (:8080)"| SLM

    GHMCP -->|"HTTPS :443"| GitProviders
    Sandbox -->|"HTTPS :443 ONLY<br/>(RFC1918 & IMDS blocked)"| GitProviders

    CM -.->|"envFrom + sha256 rollout"| Orch
    CM -.->|"envFrom + sha256 rollout"| Scanner
    CM -.->|"ORCHESTRATOR_URL"| ChatUI

    SM -->|"IRSA"| ESO
    ESO -->|"Owner"| K8sSec
    K8sSec -.->|"envFrom"| Orch
    K8sSec -.->|"envFrom"| Scanner
    K8sSec -.->|"DEEPSEEK_API_KEY"| SLM

    GitHelm -->|"GitOps Sync"| ArgoCD
    ArgoCD -->|"Reconcile"| NS_App
```

---

## 4. Repository Structure & Chart Anatomy

```text
SLM-DevOps-Helm/
├── argocd/
│   ├── project.yaml                       # Least-privilege Argo CD AppProject (repo, namespace & cluster whitelists)
│   └── application.yaml                   # GitOps Application (prune, selfHeal, ServerSideApply, PVC ignoreDifferences)
├── examples/
│   └── secrets.example.yaml               # Template for manual Secret creation in local non-AWS/non-ESO clusters
└── charts/
    └── slm-devops/
        ├── Chart.yaml                     # Helm v2 metadata (chart v0.1.0, appVersion 0.2.0)
        ├── values.yaml                    # Single source of truth for images, tags, config, resources & toggles
        └── templates/
            ├── _helpers.tpl               # Reusable Helm helpers (name, standard K8s labels, image URI builder)
            ├── NOTES.txt                  # Post-install CLI verification & ALB URL discovery instructions
            ├── platform/                  # Cluster-level & shared platform primitives
            │   ├── storageclass.yaml      # Encrypted AWS EBS gp3 default StorageClass (WaitForFirstConsumer)
            │   ├── configmap.yaml         # Shared non-secret runtime configuration (slm-devops-config)
            │   ├── external-secrets.yaml  # ESO SecretStore + 2 least-privilege ExternalSecret resources
            │   ├── redis.yaml             # Redis 8 StatefulSet (AOF enabled) + ClusterIP Service + gp3 PVC
            │   ├── networkpolicy.yaml     # Zero-trust Pod-to-Pod Ingress & Sandbox Egress isolation policies
            │   └── ingress.yaml           # AWS ALB Ingress with OAuth prefix routing & 240s idle timeout
            └── services/                  # Application microservices
                ├── chat-ui.yaml           # React/TypeScript frontend Deployment + ClusterIP Service
                ├── orchestrator.yaml      # FastAPI + LangGraph multi-agent Deployment + ClusterIP Service
                ├── scanner-worker.yaml    # Background automated Trivy/SLM repository scanner Deployment
                ├── github-mcp.yaml        # Official GitHub MCP Server Deployment + ClusterIP Service
                ├── sandbox-mcp.yaml       # Isolated polyglot static-analysis & test sandbox Deployment + Service
                └── slm-inference.yaml     # Flexible in-cluster SLM/vLLM inference Deployment + Service (CPU/GPU)
```

### Design Principle: `platform/` vs. `services/`
Separating manifests into `templates/platform/` and `templates/services/` keeps shared infrastructure concerns (storage, secrets, networking, ingress, state) cleanly decoupled from stateless application microservices. Standard Kubernetes recommended labels (`app.kubernetes.io/part-of: slm-devops-assistant`, `app.kubernetes.io/managed-by`, `helm.sh/chart`) are injected uniformly across all resources via `_helpers.tpl`.

---

## 5. Microservices & Workloads Deep Dive

### 5.1 Workload Inventory & Resource Budget

| Workload | Kind | Service / Port | Image Source | CPU (Req / Lim) | Memory (Req / Lim) | Health Probes |
| :--- | :--- | :--- | :--- | :---: | :---: | :--- |
| **`chat-ui`** | `Deployment` | `chat-ui:3000` | ECR `slm-devops/chat-ui:<sha>` | `150m` / `500m` | `256Mi` / `512Mi` | HTTP `GET /` |
| **`langgraph-orchestrator`** | `Deployment` | `langgraph-orchestrator:8000` | ECR `slm-devops/orchestrator:<sha>` | `250m` / `1000m` | `512Mi` / `1Gi` | HTTP `GET /health` |
| **`scanner-worker`** | `Deployment` | *(None — background worker)* | ECR `slm-devops/orchestrator:<sha>` | `100m` / `500m` | `256Mi` / `512Mi` | Process lifecycle (`SIGINT`/`SIGTERM`) |
| **`github-mcp-server`** | `Deployment` | `github-mcp-server:8082` | `ghcr.io/github/github-mcp-server:latest` | `100m` / `500m` | `128Mi` / `512Mi` | TCP `:8082` |
| **`sandbox-mcp-server`** | `Deployment` | `sandbox-mcp-server:8083` | ECR `slm-devops/sandbox-mcp:<sha>` | `500m` / `2000m` | `1Gi` / `4Gi` | HTTP `GET /health` |
| **`slm-inference`** | `Deployment` | `slm-inference:8080` | ECR `slm-devops/slm-inference:<sha>` *(or custom vLLM)* | `200m` / `1000m` | `256Mi` / `1Gi` *(+ optional GPU)* | Startup (30×10s) + HTTP `GET /health` |
| **`redis`** | `StatefulSet` | `redis:6379` | `redis:8-alpine` | `100m` / `500m` | `128Mi` / `1Gi` | Exec `redis-cli ping` |
| **Total Baseline** | **7 Workloads** | **6 Services** | — | **1.40 vCPU** / **6.00 vCPU** | **2.50 GiB** / **8.50 GiB** | — |

---

### 5.2 Component Responsibilities

#### 1. `chat-ui` (`templates/services/chat-ui.yaml`)
- **Role:** Serves the React/TypeScript web application where developers authenticate, select repositories, converse with specialized AI agents, inspect diffs/test results, and review automated security scan dashboards.
- **Wiring:** Injects only `ORCHESTRATOR_URL` (`http://langgraph-orchestrator:8000`) from `slm-devops-config` — adhering to least privilege by keeping all secrets and backend credentials completely absent from the frontend pod.

#### 2. `langgraph-orchestrator` (`templates/services/orchestrator.yaml`)
- **Role:** The FastAPI + LangGraph core control plane. Manages OAuth sessions (GitHub & GitLab), routes user prompts through specialized software engineering agents (Code Analysis, Test Generation, Debugging, Code Review, DevOps), invokes MCP tool servers, enforces guardrails (`MAX_TOOL_CALLS_PER_RUN=16`, `MCP_READONLY=true`), and persists conversation checkpoints in Redis.
- **Automatic Config Rollouts:** Includes `checksum/config: {{ include (print $.Template.BasePath "/platform/configmap.yaml") . | sha256sum }}` in Pod template annotations so any change to `slm-devops-config` automatically triggers a clean Kubernetes rolling restart.

#### 3. `scanner-worker` (`templates/services/scanner-worker.yaml`)
- **Role:** Dedicated background worker (`python -m app.workers.scanner_worker`) that continuously polls for on-demand and scheduled repository security scans (Trivy vulnerability & misconfiguration scanning + SLM-powered remediation guidance).
- **Architecture Pattern:** Reuses the exact same ECR image, ConfigMap, and Secret as `langgraph-orchestrator` with an overridden container `command`, avoiding duplicate image builds while isolating background scan load from interactive user API latency.
- **Concurrency & Rate Controls:** Bounded by `asyncio.Semaphore` using `SCANNER_MAX_CONCURRENT` (`2`), `SCANNER_POLL_INTERVAL_SECONDS` (`60`), and `SCANNER_MIN_INTERVAL_MINUTES` / `SCANNER_DEFAULT_INTERVAL_MINUTES` (`360`). Gracefully handles `SIGTERM`/`SIGINT` during rolling updates.

#### 4. `github-mcp-server` (`templates/services/github-mcp.yaml`)
- **Role:** Runs the official GitHub Model Context Protocol server in HTTP mode (`--port 8082`) to provide structured, controlled access to GitHub repositories, commits, pull requests, and GitHub Actions job logs.
- **Strict Tool Allow-List:** Explicitly passes `--tools` with only 13 approved operations (`get_file_contents`, `get_repository_tree`, `get_commit`, `search_code`, `list_pull_requests`, `pull_request_read`, `actions_list`, `actions_get`, `get_job_logs`, `create_or_update_file`, `push_files`, `create_branch`, `create_pull_request`), preventing unauthorized or destructive GitHub API calls.

#### 5. `sandbox-mcp-server` (`templates/services/sandbox-mcp.yaml`)
- **Role:** Isolated polyglot execution and static-analysis sandbox built on a 3-stage minimal image (`python:3.12-slim`) with Python, Node.js, Go, Java/Maven, CMake/GCC, Semgrep, Trivy (`v0.77.0`), Hadolint (`v2.12.0`), Actionlint (`v1.7.7`), and ShellCheck.
- **Resource & Disk Isolation:** Allocated the highest burst headroom (`500m–2000m` CPU, `1Gi–4Gi` RAM) for compilations and test suites. Uses two bounded `emptyDir` volumes:
  - `/tmp` (`sizeLimit: 2Gi`) for ephemeral cloned repositories and build artifacts.
  - `/cache/trivy` (`sizeLimit: 1Gi`) to persist the Trivy vulnerability database across scans within the pod lifecycle without redownloading on every run.
- **Privacy:** Explicitly sets `SEMGREP_SEND_METRICS=off`.

#### 6. `slm-inference` (`templates/services/slm-inference.yaml`)
- **Role:** Provides an OpenAI-compatible (`/v1`) in-cluster inference endpoint. Supports three modes seamlessly via `values.yaml`:
  1. **External Open-Source GPU Endpoint (Default Production):** `config.llmBaseUrl` points directly to a hosted vLLM server (`forge-qwen2.5-coder-3b`), keeping EKS CPU-only and ultra-low-cost.
  2. **In-Cluster GPU vLLM Mode:** Setting `slmInference.customImage: "vllm/vllm-openai:latest"`, `slmInference.gpu.enabled: true`, and `config.llmBaseUrl: ""` schedules a GPU-accelerated vLLM pod with `nvidia.com/gpu: 1` limits, `nvidia.com/gpu:NoSchedule` tolerations, and a generous `startupProbe` (`30 × 10s = 300s`) for model weight loading.
  3. **In-Cluster Proxy/Mock Mode:** Runs the lightweight `slm-devops/slm-inference` image for CI testing or fallback proxying (using optional `DEEPSEEK_API_KEY` from `slm-devops-slm-inference-secrets`).

#### 7. `redis` (`templates/platform/redis.yaml`)
- **Role:** Stateful persistence layer for LangGraph agent checkpoints (`CHECKPOINTER_BACKEND: "redis"`) and session/token caching.
- **Durability:** Deployed as a `StatefulSet` running `redis:8-alpine` with Append-Only File persistence (`--appendonly yes`) backed by a `5Gi` encrypted `gp3` EBS volume (`volumeClaimTemplates`). Runs non-root (`runAsUser: 999`, `fsGroup: 1000`).

---

## 6. Runtime Execution Flows

### 6.1 Interactive Multi-Agent Request Flow

```mermaid
sequenceDiagram
    autonumber
    actor Dev as Developer
    participant ALB as AWS ALB (:80)
    participant UI as chat-ui (:3000)
    participant Orch as langgraph-orchestrator (:8000)
    participant Redis as redis (:6379)
    participant SLM as vLLM SLM (forge-qwen2.5-coder-3b)
    participant MCP as github-mcp / sandbox-mcp

    Dev->>ALB: Opens Web App / Signs in via GitHub or GitLab OAuth
    ALB->>Orch: /api/v1/auth/{github,gitlab}/* (OAuth Callback)
    Orch->>Redis: Store encrypted session & OAuth token
    Dev->>ALB: Submits coding / review / test / DevOps task
    ALB->>UI: Route /* (idle timeout: 240s)
    UI->>Orch: Proxy API request to ORCHESTRATOR_URL
    Orch->>Redis: Load LangGraph thread checkpoint
    loop Up to MAX_TOOL_CALLS_PER_RUN (16)
        Orch->>SLM: OpenAI-compatible completion (timeout: 120s, temp: 0.2)
        SLM-->>Orch: Structured tool call / reasoning step
        Orch->>MCP: Execute allow-listed GitHub or Sandbox tool (timeout: 45s / 210s)
        MCP-->>Orch: Code, logs, lint, Trivy, or test execution output
    end
    Orch->>Redis: Save updated checkpoint
    Orch-->>UI: Final synthesized response & artifacts
    UI-->>Dev: Render results in React dashboard
```

### 6.2 Automated Background Repository Scanning Flow

```mermaid
sequenceDiagram
    autonumber
    participant Worker as scanner-worker
    participant DB as State Store / Redis
    participant Sandbox as sandbox-mcp-server (:8083)
    participant SLM as vLLM SLM (forge-qwen2.5-coder-3b)

    loop Every SCANNER_POLL_INTERVAL_SECONDS (60s)
        Worker->>DB: Claim queued manual runs & due scheduled repos
        Note over Worker: Bounded by asyncio.Semaphore(SCANNER_MAX_CONCURRENT=2)
        Worker->>Sandbox: Trigger Trivy scan (uses /cache/trivy & /tmp)
        Sandbox-->>Worker: Structured vulnerability & IaC findings
        Worker->>SLM: Generate prioritized remediation & fix suggestions
        SLM-->>Worker: Actionable security report
        Worker->>DB: Persist scan results & update next schedule (min 360m)
    end
```

### 6.3 End-to-End GitOps Continuous Delivery Flow

```mermaid
flowchart LR
    Commit["1. Merge PR to Service Repo (main)"]
    CI["2. GitHub Actions<br/>Ruff + Pytest + Docker Buildx"]
    ECR["3. Push Immutable Image<br/>OIDC -> ECR (:7-char SHA)"]
    Bump["4. GitOps Tag Bump<br/>yq updates values.yaml<br/>commit [skip ci]"]
    Argo["5. Argo CD Sync<br/>Detects Git diff<br/>ServerSideApply + Prune"]
    EKS["6. EKS Rolling Update<br/>ReadinessProbe verified<br/>Zero-downtime rollout"]

    Commit --> CI --> ECR --> Bump --> Argo --> EKS
```

---

## 7. Platform Primitives (Ingress, Storage, Config & Secrets)

### 7.1 AWS ALB Ingress (`templates/platform/ingress.yaml`)
- **Controller:** Managed by the AWS Load Balancer Controller (`ingressClassName: alb`).
- **Direct Pod Routing:** `alb.ingress.kubernetes.io/target-type: ip` registers pod IPs directly as ALB targets, eliminating an extra `kube-proxy` network hop and preserving client IP visibility.
- **Long-Lived AI Request Support:** `idle_timeout.timeout_seconds=240` aligns with `SANDBOX_MCP_TIMEOUT_SECONDS=210` and `LLM_TIMEOUT_SECONDS=120`, preventing premature `504 Gateway Timeout` errors during heavy test-suite runs or multi-step agent loops.
- **Path-Based Routing:**
  - `/api/v1/auth/github` → `langgraph-orchestrator:8000`
  - `/api/v1/auth/gitlab` → `langgraph-orchestrator:8000`
  - `/` → `chat-ui:3000`

### 7.2 Encrypted EBS StorageClass (`templates/platform/storageclass.yaml`)
- Uses the AWS EBS CSI driver (`provisioner: ebs.csi.aws.com`) with `type: gp3` (better baseline IOPS/throughput and ~20% lower cost than `gp2`).
- `encrypted: "true"` enforces encryption at rest for all persistent volumes (Redis checkpoints/AOF).
- `volumeBindingMode: WaitForFirstConsumer` delays EBS provisioning until the scheduler places the pod, guaranteeing the volume is created in the exact same Availability Zone as the pod.
- `allowVolumeExpansion: true` enables online volume resizing without downtime.

### 7.3 Centralized Configuration (`templates/platform/configmap.yaml`)
- Consolidates all non-secret runtime settings into `slm-devops-config`.
- Dynamically wires Kubernetes DNS service endpoints (`http://langgraph-orchestrator:8000`, `redis://redis:6379`, `http://github-mcp-server:8082`, `http://sandbox-mcp-server:8083`).
- Smart `LLM_BASE_URL` fallback:
  ```yaml
  LLM_BASE_URL: {{ default (printf "http://slm-inference:%v/v1" .Values.slmInference.port) .Values.config.llmBaseUrl | quote }}
  ```
  If `config.llmBaseUrl` is set, traffic routes to the external SLM endpoint; if cleared (`""`), it automatically falls back to the in-cluster `slm-inference` Kubernetes Service.

### 7.4 External Secrets Operator (`templates/platform/external-secrets.yaml`)
- **Zero Secrets in Git:** Real credentials are never committed to Git or Terraform state.
- **Least-Privilege Secret Partitioning:** Uses a namespace-scoped `SecretStore` (`aws-secrets-manager`, region `eu-west-1`, authenticated via IRSA) to synchronize two distinct AWS Secrets Manager entries every `5m`:
  1. `slm-devops/orchestrator` → K8s Secret `slm-devops-orchestrator-secrets` (consumed only by `langgraph-orchestrator` and `scanner-worker`): `LLM_API_KEY`, `MCP_GITHUB_TOKEN`, `GITHUB_OAUTH_CLIENT_ID`, `GITHUB_OAUTH_CLIENT_SECRET`, `GITLAB_OAUTH_CLIENT_ID`, `GITLAB_OAUTH_CLIENT_SECRET`, `TOKEN_ENCRYPTION_KEY`, and optional `DATABASE_URL` / GitHub App credentials.
  2. `slm-devops/slm-inference` → K8s Secret `slm-devops-slm-inference-secrets` (consumed only by `slm-inference`): `DEEPSEEK_API_KEY` (optional proxy fallback).
- **Lifecycle Ownership:** `creationPolicy: Owner` and `deletionPolicy: Delete` ensure Kubernetes Secrets are garbage-collected cleanly if the `ExternalSecret` is removed.
- **Local Fallback:** Setting `externalSecrets.enabled=false` disables ESO manifests so developers can apply `examples/secrets.example.yaml` manually in Minikube/Kind clusters.

---

## 8. Security Architecture & LLM Security Controls

The project specification identifies **LLM Security** as a first-class requirement (prompt injection, data leakage, malicious code generation, unsafe commands, MCP over-privileging, and excessive agent autonomy). `SLM-DevOps-Helm` enforces defense-in-depth at the Kubernetes orchestration layer:

### 8.1 Zero-Trust Network Policies (`templates/platform/networkpolicy.yaml`)

| NetworkPolicy | Target Pod | Allowed Ingress | Allowed Egress | Security Rationale |
| :--- | :--- | :--- | :--- | :--- |
| **`sandbox-mcp-isolation`** | `sandbox-mcp-server` | `langgraph-orchestrator`, `scanner-worker` on `:8083` | `kube-dns` (`UDP/TCP :53`) + Public HTTPS (`TCP :443`) **ONLY**; **explicitly blocks** `10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`, and `169.254.0.0/16` | **Critical AI Sandbox Containment:** Even if untrusted repository code or a prompt-injected agent executes arbitrary commands inside the sandbox, it **cannot** reach Redis, the orchestrator, internal VPC services, or the AWS EC2 Instance Metadata Service (IMDS `169.254.169.254`). |
| **`redis-ingress-only-orchestrator`** | `redis` | `langgraph-orchestrator`, `scanner-worker` on `:6379` | Unrestricted | Prevents `chat-ui`, `sandbox-mcp-server`, or any compromised pod from reading/poisoning checkpoints or OAuth tokens. |
| **`slm-inference-ingress-only-orchestrator`** | `slm-inference` | `langgraph-orchestrator`, `scanner-worker` on `:8080` | Unrestricted | Prevents direct unauthenticated LLM abuse or prompt bypass from frontend or sandbox pods. |
| **`github-mcp-ingress-only-orchestrator`** | `github-mcp-server` | `langgraph-orchestrator` on `:8082` | Unrestricted | Restricts GitHub API tool execution exclusively to the authenticated orchestrator. |

### 8.2 Pod & Container Hardening (Applied Universally)
- **`automountServiceAccountToken: false`** on **all 7 workloads**: No pod mounts a Kubernetes API bearer token, eliminating cluster privilege escalation if a container is compromised.
- **Non-Root & Least-Privilege Linux Context:** `runAsNonRoot: true`, `allowPrivilegeEscalation: false`, and `capabilities: { drop: ["ALL"] }` across application workloads.
- **Disk Exhaustion Prevention:** Bounded `emptyDir.sizeLimit` (`2Gi` for `/tmp`, `1Gi` for `/cache/trivy`) protects EKS worker node root disks against malicious repositories or runaway build outputs.

### 8.3 Agentic & GitOps Guardrails
- **Tool Allow-Listing & Autonomy Caps:** `github-mcp-server` restricts operations to 13 explicit `--tools`; `MCP_READONLY: "true"` defaults to read-only safety; `MAX_TOOL_CALLS_PER_RUN: "16"` prevents infinite agent loops and runaway token spend.
- **Least-Privilege Argo CD `AppProject` (`argocd/project.yaml`):**
  - `sourceRepos` locked strictly to `https://github.com/SLM-DevOps-Assistant/SLM-DevOps-Helm.git`.
  - `destinations` locked strictly to namespace `slm-devops` on the local cluster.
  - `clusterResourceWhitelist` permits **only** `Namespace` and `StorageClass` (`storage.k8s.io`), blocking unauthorized cluster-wide RBAC or CRD changes.

---

## 9. Cost Optimization & SLM Inference Strategy

A core design goal of this cloud platform is delivering **high software-engineering quality at a fraction of traditional cloud LLM costs**:

1. **Open-Source Specialized SLM (`forge-qwen2.5-coder-3b`):** A 3B-parameter code-specialized model served via vLLM delivers fast Time-to-First-Token (TTFT) and high tokens/sec on a single budget GPU (e.g., NVIDIA T4), eliminating expensive per-token proprietary API bills while capping output length (`LLM_MAX_TOKENS: "1536"`) and using deterministic low temperature (`LLM_TEMPERATURE: "0.2"`).
2. **Zero Idle EKS GPU Spend (Decoupled Inference):** By default (`slmInference.gpu.enabled: false`), EKS runs exclusively on **2× `m7i-flex.large` CPU nodes** while `config.llmBaseUrl` points to the external T4 vLLM endpoint. Organizations avoid paying 24/7 for idle AWS GPU EC2 instances (`g5.xlarge` / `g4dn.xlarge`).
3. **One-Flag In-Cluster GPU Promotion:** When data residency or dedicated throughput requires in-cluster inference, simply enable the Terraform GPU node group (`enable_gpu_node_group = true`) and update `values.yaml`:
   ```yaml
   config:
     llmBaseUrl: "" # Automatically falls back to http://slm-inference:8080/v1
   slmInference:
     customImage: "vllm/vllm-openai:latest"
     args: ["--model", "Qwen/Qwen2.5-Coder-3B-Instruct", "--port", "8080"]
     gpu:
       enabled: true
       count: 1
   ```
4. **Right-Sized Infrastructure:** `gp3` EBS volumes, 5-image ECR retention policies, a single shared NAT Gateway, and tight CPU/Memory requests keep total AWS infrastructure overhead minimal.

---

## 10. Cloud-Native & Kubernetes Best Practices

| Category | Implemented Best Practice | Where It Lives |
| :--- | :--- | :--- |
| **GitOps Reconciliation** | Automated sync with `prune: true`, `selfHeal: true`, `ServerSideApply=true`, `PruneLast=true`, and exponential retry backoff (`5s` → `3m`, 5 retries). | `argocd/application.yaml` |
| **Drift Hygiene** | `RespectIgnoreDifferences=true` with `jqPathExpressions` ignoring Kubernetes API-server-defaulted `StatefulSet` `volumeClaimTemplates` fields (`apiVersion`, `kind`, `status`, `volumeMode`) to eliminate perpetual Argo CD `OutOfSync` noise. | `argocd/application.yaml` |
| **Immutable Artifacts** | Per-service 7-character Git SHA tags (`chatUi.tag`, `orchestrator.tag`, `sandboxMcp.tag`, `slmInference.tag`) pushed via OIDC and bumped atomically via `yq`. | `charts/slm-devops/values.yaml` |
| **Config Rollout Safety** | `checksum/config` SHA-256 pod template annotation triggers automatic rolling restarts of `orchestrator` and `scanner-worker` whenever `ConfigMap` values change. | `orchestrator.yaml`, `scanner-worker.yaml` |
| **Probe Strategy** | Distinct `readinessProbe` (traffic gating), `livenessProbe` (self-healing), and `startupProbe` (300s window for slow SLM model weight loading). | `templates/services/*.yaml`, `redis.yaml` |
| **Zero-Trust Security** | 4 Kubernetes `NetworkPolicy` resources (including sandbox IMDS/RFC1918 egress block), `automountServiceAccountToken: false`, `runAsNonRoot: true`, `drop: ["ALL"]`, ESO + AWS Secrets Manager. | `networkpolicy.yaml`, `external-secrets.yaml`, all workloads |
| **AZ-Aware Encrypted Storage** | `gp3` EBS `StorageClass` with `encrypted: "true"`, `WaitForFirstConsumer`, and `allowVolumeExpansion: true`. | `storageclass.yaml` |

---

## 11. Helm Values Configuration Reference

Key parameters in `charts/slm-devops/values.yaml`:

### Global, Storage & Secrets
| Parameter | Default | Description |
| :--- | :--- | :--- |
| `ecrRegistry` | `240797212774.dkr.ecr.eu-west-1.amazonaws.com` | Private Amazon ECR registry URI. |
| `imageTag` | `"v1"` | Global fallback tag when a service-specific `tag` is omitted. |
| `imagePullPolicy` | `Always` | Container image pull policy. |
| `storageClass.create` / `name` | `true` / `gp3` | Creates encrypted AWS EBS `gp3` default `StorageClass`. |
| `externalSecrets.enabled` | `true` | Enables ESO `SecretStore` and `ExternalSecret` resources. |
| `externalSecrets.awsRegion` | `"eu-west-1"` | AWS region for Secrets Manager. |
| `externalSecrets.refreshInterval` | `"5m"` | Polling interval for secret rotation from AWS Secrets Manager. |
| `externalSecrets.orchestratorRemoteSecret` | `"slm-devops/orchestrator"` | AWS Secrets Manager key for orchestrator & scanner secrets. |
| `externalSecrets.slmInferenceRemoteSecret` | `"slm-devops/slm-inference"` | AWS Secrets Manager key for SLM inference secrets. |

### Application Runtime (`config.*`)
| Parameter | Default | Description |
| :--- | :--- | :--- |
| `config.environment` / `logLevel` | `"production"` / `"INFO"` | Runtime environment and logging verbosity. |
| `config.authMode` | `"github"` | Primary authentication mode. |
| `config.llmBaseUrl` | `https://...trycloudflare.com/v1` | External OpenAI-compatible SLM endpoint (leave `""` to use in-cluster `slm-inference`). |
| `config.llmModel` | `"forge-qwen2.5-coder-3b"` | Target SLM identifier. |
| `config.llmTemperature` / `llmMaxTokens` | `"0.2"` / `"1536"` | Sampling temperature and max generation token budget. |
| `config.llmTimeoutSeconds` | `"120.0"` | HTTP timeout for LLM completion calls. |
| `config.mcpTimeoutSeconds` / `mcpReadonly` | `"45.0"` / `"true"` | GitHub MCP timeout and read-only safety guardrail. |
| `config.sandboxMcpTimeoutSeconds` | `"210.0"` | Timeout for polyglot sandbox test/lint/scan executions. |
| `config.maxToolCallsPerRun` | `"16"` | Upper bound on agent tool invocations per run. |
| `config.frontendUrl` / `corsOrigins` | `http://<ALB_DNS>` | Public frontend origin and CORS allow-list. |
| `config.githubOauthCallbackUrl` / `gitlabOauthCallbackUrl` | `http://<ALB_DNS>/api/v1/auth/.../callback` | OAuth callback endpoints registered with GitHub/GitLab Apps. |
| `config.scannerEnabled` | `"true"` | Enables background repository security scanning. |
| `config.scannerPollIntervalSeconds` | `"60"` | Worker polling cadence in seconds. |
| `config.scannerMinIntervalMinutes` / `Default` | `"360"` / `"360"` | Minimum and default interval between scheduled repo scans (6 hours). |
| `config.scannerMaxConcurrent` | `"2"` | Maximum concurrent Trivy/SLM scans per worker pod. |

### Services, Networking & Ingress
| Parameter | Default | Description |
| :--- | :--- | :--- |
| `chatUi.replicas` / `port` / `tag` | `1` / `3000` / `"d7feca0"` | Frontend replicas, container port, and pinned Git SHA. |
| `orchestrator.replicas` / `port` / `tag` | `1` / `8000` / `"22aab8b"` | Orchestrator replicas, port, and pinned Git SHA. |
| `scannerWorker.enabled` / `replicas` | `true` / `1` | Toggles and scales the background Trivy scanner worker. |
| `slmInference.customImage` / `gpu.enabled` | `""` / `false` | Optional vLLM image override and NVIDIA GPU scheduling toggle. |
| `githubMcp.tools` | *(13 allow-listed tools)* | Explicit comma-separated MCP tool allow-list. |
| `sandboxMcp.tmpSizeLimit` / `trivyCacheSizeLimit` | `"2Gi"` / `"1Gi"` | Bounded `emptyDir` quotas for sandbox workspace and Trivy DB cache. |
| `redis.image` / `storageSize` | `"redis:8-alpine"` / `"5Gi"` | Redis container image and persistent EBS PVC size. |
| `networkPolicy.enabled` | `true` | Enables all 4 zero-trust Kubernetes `NetworkPolicy` manifests. |
| `ingress.enabled` / `className` / `scheme` | `true` / `alb` / `internet-facing` | AWS ALB Ingress configuration. |
| `ingress.idleTimeoutSeconds` | `"240"` | ALB connection idle timeout in seconds. |

---

## 12. Deployment, Operations & Troubleshooting Guide

### Prerequisites
1. **AWS EKS Cluster** provisioned via `SLM-DevOps-Infrastructure` (with AWS Load Balancer Controller, EBS CSI Driver, External Secrets Operator, and Argo CD installed).
2. **AWS Secrets Manager** populated with JSON payloads in `slm-devops/orchestrator` and `slm-devops/slm-inference` (refer to `examples/secrets.example.yaml` for required keys).
3. Local CLI tools: `kubectl`, `helm` (v3.12+), and AWS CLI configured for the target EKS cluster.

### 12.1 Local Chart Validation
```bash
# Strict Helm lint check
helm lint --strict ./charts/slm-devops

# Render all Kubernetes manifests locally for inspection
helm template slm-devops ./charts/slm-devops -n slm-devops
```

### 12.2 Production GitOps Bootstrap (Argo CD on EKS)
```bash
# 1. Apply the least-privilege AppProject and GitOps Application (one-time)
kubectl apply -f argocd/project.yaml -f argocd/application.yaml

# 2. Monitor pod readiness and External Secrets synchronization
kubectl get pods,externalsecrets,ingress -n slm-devops

# 3. Retrieve the public AWS ALB hostname
ALB_HOST=$(kubectl get ingress slm-devops-ingress -n slm-devops \
  -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')
echo "Application URL: http://${ALB_HOST}"
```

> **GitOps Rule (`selfHeal: true`):** Once Argo CD manages the release, **do not** run manual `helm upgrade --set` commands — Argo CD will immediately revert drift. Commit all configuration changes (such as `config.frontendUrl`, `config.corsOrigins`, `config.llmBaseUrl`, and OAuth callback URLs) to `charts/slm-devops/values.yaml` in Git.

### 12.3 Local / Non-AWS Kubernetes Deployment (Kind / Minikube)
```bash
# 1. Create namespace and apply local Secrets manually
kubectl create namespace slm-devops
# Edit examples/secrets.example.yaml with real local credentials first:
kubectl apply -f examples/secrets.example.yaml

# 2. Install chart with ESO and AWS StorageClass/ALB disabled
helm upgrade --install slm-devops ./charts/slm-devops -n slm-devops \
  --set externalSecrets.enabled=false \
  --set storageClass.create=false \
  --set ingress.enabled=false
```

### 12.4 Day-2 Operations & Debugging
```bash
# Access the private Argo CD UI locally (ClusterIP — never exposed publicly)
kubectl port-forward svc/argo-cd-argocd-server -n argocd 8080:443

# Inspect ExternalSecret sync errors (if secrets fail to populate)
kubectl describe externalsecret slm-devops-orchestrator-secrets -n slm-devops

# Stream orchestrator and scanner-worker logs
kubectl logs -f deploy/langgraph-orchestrator -n slm-devops
kubectl logs -f deploy/scanner-worker -n slm-devops

# Verify sandbox-mcp NetworkPolicy & Trivy cache usage
kubectl describe networkpolicy sandbox-mcp-isolation -n slm-devops
kubectl exec -it deploy/sandbox-mcp-server -n slm-devops -- df -h /tmp /cache/trivy

# Verify Redis AOF persistence health
kubectl exec -it statefulset/redis -n slm-devops -- redis-cli ping
```
