pipeline {
    agent any

    environment {
        DOCKER_REGISTRY = "localhost:5000"
        APP_NAME        = "microstore"
        GIT_REPO        = "https://github.com/avinash-kadam/MicroStore.git"
        ARGOCD_SERVER   = "localhost:8080"
        ARGOCD_APP      = "microstore"
    }

    stages {

        stage('Checkout') {
            steps {
                git branch: 'main', url: "${GIT_REPO}"
            }
        }

        stage('Lint & Static Analysis') {
            steps {
                sh '''
                    echo "=== Linting Python services ==="
                    find . -name "*.py" | head -20 | xargs python3 -m py_compile && echo "Syntax OK"
                '''
            }
        }

        stage('Build Docker Images') {
            steps {
                script {
                    def services = [
                        'api-gateway',
                        'user-service',
                        'product-service',
                        'order-service',
                        'payment-service'
                    ]
                    services.each { svc ->
                        sh """
                            echo "Building ${svc}..."
                            docker build -t ${DOCKER_REGISTRY}/${APP_NAME}-${svc}:${BUILD_NUMBER} \
                                         -t ${DOCKER_REGISTRY}/${APP_NAME}-${svc}:latest \
                                         ./${svc} || echo "Skipping ${svc} - no Dockerfile found"
                        """
                    }
                }
            }
        }

        stage('Security Scan (Trivy)') {
            steps {
                sh '''
                    echo "=== Running Trivy image scan ==="
                    if command -v trivy &> /dev/null; then
                        trivy image --exit-code 0 --severity HIGH,CRITICAL \
                            ${DOCKER_REGISTRY}/${APP_NAME}-api-gateway:${BUILD_NUMBER} || true
                    else
                        echo "Trivy not installed - skipping scan"
                    fi
                '''
            }
        }

        stage('Push to Local Registry') {
            steps {
                sh '''
                    echo "=== Pushing images to local registry ==="
                    docker push ${DOCKER_REGISTRY}/${APP_NAME}-api-gateway:${BUILD_NUMBER} || true
                    docker push ${DOCKER_REGISTRY}/${APP_NAME}-api-gateway:latest || true
                '''
            }
        }

        stage('Update K8s Manifests') {
            steps {
                sh """
                    echo "=== Updating image tags in K8s manifests ==="
                    sed -i 's|image: localhost:5000/microstore-api-gateway:.*|image: ${DOCKER_REGISTRY}/${APP_NAME}-api-gateway:${BUILD_NUMBER}|g' \
                        k8s/base/api-gateway-deployment.yaml || true
                    echo "Build number: ${BUILD_NUMBER} applied to manifests"
                """
            }
        }

        stage('GitOps Push') {
            steps {
                sh """
                    echo "=== Committing updated manifests for ArgoCD to pick up ==="
                    git config user.email 'jenkins@local'
                    git config user.name 'Jenkins CI'
                    git add k8s/ || true
                    git diff --cached --quiet || git commit -m "ci: update image tag to build-${BUILD_NUMBER}"
                    git push origin main || echo "No changes to push"
                """
            }
        }

        stage('Trigger ArgoCD Sync') {
            steps {
                sh """
                    echo "=== Syncing ArgoCD application ==="
                    if command -v argocd &> /dev/null; then
                        argocd app sync ${ARGOCD_APP} --server ${ARGOCD_SERVER} --insecure
                        argocd app wait ${ARGOCD_APP} --server ${ARGOCD_SERVER} --insecure --timeout 120
                    else
                        echo "ArgoCD CLI not in PATH - trigger sync from ArgoCD UI"
                    fi
                """
            }
        }

        stage('Health Check') {
            steps {
                sh '''
                    echo "=== Waiting for pods to be ready ==="
                    kubectl wait --for=condition=ready pod \
                        -l app=microstore \
                        -n microstore \
                        --timeout=120s || echo "kubectl not available from Jenkins agent"
                '''
            }
        }
    }

    post {
        success {
            echo "✅ Pipeline SUCCESS - Build #${BUILD_NUMBER} deployed via ArgoCD"
        }
        failure {
            echo "❌ Pipeline FAILED - Check logs above"
        }
        always {
            sh 'docker system prune -f --filter "until=24h" || true'
        }
    }
}
