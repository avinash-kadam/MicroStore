#!/bin/bash
# ============================================================
# MicroStore DevOps - Full Local Setup Script
# Minikube + ArgoCD + Jenkins + Prometheus/Grafana
# ============================================================

set -e
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'
log()  { echo -e "${GREEN}[$(date +%T)] ✅ $1${NC}"; }
warn() { echo -e "${YELLOW}[$(date +%T)] ⚠️  $1${NC}"; }
err()  { echo -e "${RED}[$(date +%T)] ❌ $1${NC}"; exit 1; }

# ── STEP 1: Start Minikube ────────────────────────────────────────────────────
log "Starting Minikube..."
minikube status &>/dev/null && warn "Minikube already running" || \
    minikube start \
        --driver=docker \
        --cpus=4 \
        --memory=6g \
        --disk-size=20g \
        --addons=ingress,metrics-server,registry

log "Minikube started. IP: $(minikube ip)"

# Enable Minikube registry (local Docker registry on port 5000)
minikube addons enable registry
log "Local registry enabled at localhost:5000"

# ── STEP 2: Install ArgoCD ────────────────────────────────────────────────────
log "Installing ArgoCD..."
kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -n argocd \
    -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml

log "Waiting for ArgoCD pods to be ready (this takes ~2min)..."
kubectl wait --for=condition=available deployment/argocd-server \
    -n argocd --timeout=180s

# Patch ArgoCD to use NodePort for easy local access
kubectl patch svc argocd-server -n argocd \
    -p '{"spec": {"type": "NodePort"}}'

ARGOCD_PORT=$(kubectl get svc argocd-server -n argocd \
    -o jsonpath='{.spec.ports[?(@.port==443)].nodePort}')
ARGOCD_PASSWORD=$(kubectl -n argocd get secret argocd-initial-admin-secret \
    -o jsonpath="{.data.password}" | base64 -d)

log "ArgoCD is ready!"
echo -e "  URL:      https://$(minikube ip):${ARGOCD_PORT}"
echo -e "  Username: admin"
echo -e "  Password: ${ARGOCD_PASSWORD}"

# ── STEP 3: Deploy ArgoCD Application ────────────────────────────────────────
log "Registering MicroStore app in ArgoCD..."
kubectl apply -f argocd/application.yaml
log "ArgoCD will now watch your GitHub repo and auto-sync k8s/base/"

# ── STEP 4: Deploy Monitoring Stack ──────────────────────────────────────────
log "Deploying Prometheus + Grafana..."
kubectl apply -f k8s/monitoring/prometheus-grafana.yaml

kubectl wait --for=condition=available deployment/prometheus \
    -n monitoring --timeout=120s
kubectl wait --for=condition=available deployment/grafana \
    -n monitoring --timeout=120s

MINIKUBE_IP=$(minikube ip)
log "Monitoring stack ready!"
echo -e "  Prometheus: http://${MINIKUBE_IP}:30090"
echo -e "  Grafana:    http://${MINIKUBE_IP}:30030  (admin/admin)"

# ── STEP 5: Jenkins (Docker on host, NOT in Minikube) ────────────────────────
log "Starting Jenkins in Docker..."
docker run -d \
    --name jenkins \
    --restart=unless-stopped \
    -p 8090:8080 \
    -p 50000:50000 \
    -v jenkins_home:/var/jenkins_home \
    -v /var/run/docker.sock:/var/run/docker.sock \
    jenkins/jenkins:lts-jdk17 2>/dev/null || warn "Jenkins container already exists"

log "Jenkins starting up... (takes ~1min)"
sleep 30

JENKINS_PASS=$(docker exec jenkins \
    cat /var/jenkins_home/secrets/initialAdminPassword 2>/dev/null || echo "check manually")

log "Jenkins ready!"
echo -e "  URL:           http://localhost:8090"
echo -e "  Initial Pass:  ${JENKINS_PASS}"

# ── STEP 6: Local Docker Registry port-forward ───────────────────────────────
log "Setting up port-forward to Minikube registry..."
kubectl port-forward --namespace kube-system \
    service/registry 5000:80 &
REGPID=$!
echo "Registry port-forward PID: ${REGPID}"
log "You can now push images to localhost:5000"

# ── SUMMARY ──────────────────────────────────────────────────────────────────
echo ""
echo -e "${GREEN}======================================================"
echo "  🚀 MicroStore DevOps Environment Ready!"
echo "======================================================"
echo ""
echo "  Service        URL"
echo "  ─────────────────────────────────────────────────"
echo "  Jenkins        http://localhost:8090"
echo "  ArgoCD         https://$(minikube ip):${ARGOCD_PORT}"
echo "  Prometheus     http://$(minikube ip):30090"
echo "  Grafana        http://$(minikube ip):30030"
echo "  API Gateway    http://$(minikube ip):30080"
echo "  Registry       localhost:5000"
echo ""
echo "  NEXT STEPS:"
echo "  1. Open Jenkins → New Item → Pipeline → point to Jenkinsfile"
echo "  2. Open ArgoCD → microstore app should show Synced"
echo "  3. Open Grafana → Add Prometheus data source → import dashboard"
echo -e "======================================================${NC}"
