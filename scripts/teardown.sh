#!/bin/bash
# Teardown script - clean up entire environment

echo "🧹 Tearing down MicroStore DevOps environment..."

# Stop Jenkins
docker stop jenkins && docker rm jenkins && echo "✅ Jenkins removed"

# Remove ArgoCD app
kubectl delete -f argocd/application.yaml --ignore-not-found=true

# Remove namespaces (this removes everything inside)
kubectl delete namespace microstore --ignore-not-found=true
kubectl delete namespace argocd --ignore-not-found=true
kubectl delete namespace monitoring --ignore-not-found=true

# Stop Minikube
minikube stop

echo "✅ Done. Run: minikube delete  (to fully wipe the cluster)"
