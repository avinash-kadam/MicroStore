# MicroStore DevOps Pipeline — Full Local Setup

> **Stack:** Minikube · ArgoCD · Jenkins · Prometheus · Grafana  
> **Cost:** $0 — runs 100% on your local machine

---

## Architecture

```
┌─────────────────────────────────────────────────────────────────┐
│                        YOUR MACHINE                             │
│                                                                 │
│   Git Push                                                      │
│      │                                                          │
│      ▼                                                          │
│  ┌─────────┐   Webhook    ┌──────────────────────────────────┐  │
│  │ GitHub  │─────────────▶│         JENKINS (Docker)         │  │
│  │  Repo   │              │  1. Checkout code                │  │
│  └─────────┘              │  2. Lint Python                  │  │
│      ▲                    │  3. Build Docker images          │  │
│      │                    │  4. Trivy security scan          │  │
│      │ git push           │  5. Push → local registry :5000  │  │
│      │ (updated           │  6. Update k8s manifest tags     │  │
│      │  image tags)       │  7. Trigger ArgoCD sync          │  │
│      └────────────────────└──────────────────────────────────┘  │
│                                        │                        │
│                                        ▼                        │
│                           ┌────────────────────────┐           │
│                           │  LOCAL REGISTRY :5000  │           │
│                           └────────────┬───────────┘           │
│                                        │                        │
│  ┌─────────────────────────────────────▼─────────────────────┐ │
│  │                    MINIKUBE CLUSTER                        │ │
│  │                                                            │ │
│  │  ┌──────────────┐     watches      ┌──────────────────┐   │ │
│  │  │   ArgoCD     │──────────────────▶  k8s/base/*.yaml │   │ │
│  │  │  (argocd ns) │◀── auto-sync ────│  in GitHub repo  │   │ │
│  │  └──────┬───────┘                  └──────────────────┘   │ │
│  │         │ deploys                                          │ │
│  │         ▼                                                  │ │
│  │  ┌─────────────────────────────────────────────────────┐  │ │
│  │  │              microstore namespace                   │  │ │
│  │  │                                                     │  │ │
│  │  │  api-gateway:30080  →  user-service                 │  │ │
│  │  │                     →  product-service              │  │ │
│  │  │                     →  order-service                │  │ │
│  │  │                     →  payment-service              │  │ │
│  │  │                                                     │  │ │
│  │  │  postgres · mongodb · redis · rabbitmq              │  │ │
│  │  └─────────────────────────────────────────────────────┘  │ │
│  │                                                            │ │
│  │  ┌─────────────────────────────────────────────────────┐  │ │
│  │  │              monitoring namespace                   │  │ │
│  │  │                                                     │  │ │
│  │  │  Prometheus:30090  ←── scrapes all pods w/ annot.  │  │ │
│  │  │  Grafana:30030     ←── visualizes Prometheus data  │  │ │
│  │  └─────────────────────────────────────────────────────┘  │ │
│  └────────────────────────────────────────────────────────────┘ │
└─────────────────────────────────────────────────────────────────┘
```

---

## Prerequisites

| Tool | Install |
|------|---------|
| Docker Desktop | https://www.docker.com/products/docker-desktop |
| Minikube | `brew install minikube` / https://minikube.sigs.k8s.io |
| kubectl | `brew install kubectl` |
| ArgoCD CLI (optional) | `brew install argocd` |
| Trivy (optional) | `brew install trivy` |

**Minimum specs:** 8GB RAM, 4 CPU cores, 20GB free disk

---

## Quick Start

```bash
# Clone your MicroStore repo
git clone https://github.com/avinash-kadam/MicroStore.git
cd MicroStore

# Copy this devops folder into the repo root
cp -r /path/to/microstore-devops/* .

# Run setup (takes ~5 min first time)
chmod +x scripts/setup.sh
./scripts/setup.sh
```

---

## Step-by-Step Manual Setup

### Step 1 — Start Minikube

```bash
minikube start --driver=docker --cpus=4 --memory=6g --addons=ingress,metrics-server,registry
minikube ip   # note this IP, used for all URLs below
```

### Step 2 — Install ArgoCD

```bash
kubectl create namespace argocd
kubectl apply -n argocd \
    -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml

# Wait for it
kubectl wait --for=condition=available deployment/argocd-server -n argocd --timeout=180s

# Expose via NodePort
kubectl patch svc argocd-server -n argocd -p '{"spec": {"type": "NodePort"}}'

# Get password
kubectl -n argocd get secret argocd-initial-admin-secret \
    -o jsonpath="{.data.password}" | base64 -d && echo
```

### Step 3 — Register MicroStore App in ArgoCD

```bash
kubectl apply -f argocd/application.yaml
```

Open ArgoCD UI → `https://<minikube-ip>:<nodeport>` → login `admin` / password above.
You should see **microstore** app. It will auto-sync from your GitHub `k8s/base/` folder.

### Step 4 — Deploy Monitoring

```bash
kubectl apply -f k8s/monitoring/prometheus-grafana.yaml
```

- Prometheus: `http://<minikube-ip>:30090`
- Grafana: `http://<minikube-ip>:30030` → login `admin/admin`

**Add Prometheus datasource in Grafana:**
1. Settings → Data Sources → Add → Prometheus
2. URL: `http://prometheus.monitoring.svc.cluster.local:9090`
3. Import dashboard ID `3662` (Kubernetes Pod Monitoring) or `1860` (Node Exporter)

### Step 5 — Start Jenkins

```bash
docker run -d \
    --name jenkins \
    -p 8090:8080 \
    -p 50000:50000 \
    -v jenkins_home:/var/jenkins_home \
    -v /var/run/docker.sock:/var/run/docker.sock \
    jenkins/jenkins:lts-jdk17

# Get initial password
docker exec jenkins cat /var/jenkins_home/secrets/initialAdminPassword
```

Open `http://localhost:8090` → install suggested plugins → create admin user.

**Install extra plugins:**
- Kubernetes CLI Plugin
- Docker Pipeline
- GitHub Integration

### Step 6 — Create Jenkins Pipeline

1. New Item → `microstore-pipeline` → Pipeline
2. Definition: `Pipeline script from SCM`
3. SCM: Git → `https://github.com/avinash-kadam/MicroStore.git`
4. Script Path: `Jenkinsfile`
5. Save → Build Now

### Step 7 — Set Up Local Registry Port-Forward

```bash
# Run this in a separate terminal (keep it open)
kubectl port-forward --namespace kube-system service/registry 5000:80
```

---

## GitOps Flow (How it works end-to-end)

```
You push code to GitHub
        ↓
Jenkins webhook fires (or manual trigger)
        ↓
Jenkins builds Docker image → tags with BUILD_NUMBER
        ↓
Jenkins pushes image to localhost:5000
        ↓
Jenkins updates k8s/base/api-gateway-deployment.yaml with new tag
        ↓
Jenkins commits + pushes manifest change to GitHub
        ↓
ArgoCD detects Git change (polls every 3 min or webhook)
        ↓
ArgoCD applies updated manifests to Minikube
        ↓
Kubernetes rolling-updates the pods
        ↓
Prometheus scrapes new pods, Grafana shows metrics
```

---

## Access URLs Summary

| Service | URL | Credentials |
|---------|-----|-------------|
| Jenkins | http://localhost:8090 | admin / (set during setup) |
| ArgoCD | https://\<minikube-ip\>:\<nodeport\> | admin / (from secret) |
| Prometheus | http://\<minikube-ip\>:30090 | none |
| Grafana | http://\<minikube-ip\>:30030 | admin / admin |
| API Gateway | http://\<minikube-ip\>:30080 | none |

Get your Minikube IP anytime: `minikube ip`

---

## Useful Commands

```bash
# See all pods across namespaces
kubectl get pods -A

# Watch MicroStore pods
kubectl get pods -n microstore -w

# Check ArgoCD app status
kubectl get application -n argocd

# Port-forward Grafana locally if NodePort doesn't work
kubectl port-forward svc/grafana 3000:3000 -n monitoring

# Jenkins logs
docker logs -f jenkins

# Restart a deployment
kubectl rollout restart deployment/api-gateway -n microstore

# Check events (debug pod issues)
kubectl describe pod <pod-name> -n microstore
```

---

## Troubleshooting

| Problem | Fix |
|---------|-----|
| Minikube won't start | `minikube delete && minikube start` |
| Registry push fails | Make sure port-forward `5000:80` is running |
| ArgoCD shows OutOfSync | Click Sync in UI or `argocd app sync microstore` |
| Jenkins can't reach registry | Use `host.minikube.internal` instead of `localhost` |
| Pods stuck in Pending | `kubectl describe pod <name> -n microstore` → check resources |
| Grafana no data | Check Prometheus datasource URL in Grafana settings |

---

## Resume Bullet Points This Project Earns You

- Built end-to-end GitOps pipeline using Jenkins, ArgoCD, and Minikube
- Containerized 10-service microservices app with Docker; deployed to Kubernetes
- Implemented automated CI/CD with image building, security scanning (Trivy), and rolling deployments
- Configured Prometheus auto-discovery with pod annotations; built Grafana dashboards for service observability
- Applied GitOps methodology with ArgoCD self-healing and automated sync from GitHub

---

*Teardown: `./scripts/teardown.sh`*
