
#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

echo "Creating Universal DevOps Toolkit..."

# ==================================================
# 1. DIRECTORY STRUCTURE
# ==================================================

mkdir -p scripts
mkdir -p docker/{java,python,node,go}
mkdir -p compose jenkins sonarqube
mkdir -p kubernetes
mkdir -p helm/application/templates
mkdir -p argocd harbor vault terraform ansible

# ==================================================
# 2. GITIGNORE AND ENVIRONMENT
# ==================================================

cat > .gitignore <<'EOF'
.env
.env.*
!.env.example
.terraform/
*.tfstate
*.tfstate.*
.terraform.lock.hcl
*.pem
*.key
*.log
.venv/
__pycache__/
node_modules/
target/
dist/
.idea/
.vscode/
.DS_Store
EOF

cat > .env.example <<'EOF'
APP_PORT=8000
DOCKERFILE_PATH=docker/python/Dockerfile
POSTGRES_DB=appdb
POSTGRES_USER=appuser
POSTGRES_PASSWORD=CHANGE_ME_LOCALLY
EOF

cat > .dockerignore <<'EOF'
.git
.github
.env
.venv
__pycache__
node_modules
target
dist
.terraform
*.tfstate
*.pem
EOF

# ==================================================
# 3. APPLICATION DETECTION
# ==================================================

cat > scripts/detect-app.sh <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

APP_DIR="${1:-app}"

if [[ ! -d "$APP_DIR" ]]; then
    echo "Application directory not found: $APP_DIR" >&2
    exit 1
fi

if [[ -f "$APP_DIR/pom.xml" ]]; then
    echo java
elif [[ -f "$APP_DIR/build.gradle" || -f "$APP_DIR/build.gradle.kts" ]]; then
    echo java
elif [[ -f "$APP_DIR/requirements.txt" || -f "$APP_DIR/pyproject.toml" ]]; then
    echo python
elif [[ -f "$APP_DIR/package.json" ]]; then
    echo node
elif [[ -f "$APP_DIR/go.mod" ]]; then
    echo go
else
    echo "Unsupported application type" >&2
    exit 1
fi
EOF

# ==================================================
# 4. BUILD AND TEST
# ==================================================

cat > scripts/build-test.sh <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

APP_DIR="${1:-app}"
TYPE="$(bash scripts/detect-app.sh "$APP_DIR")"

echo "Detected application: $TYPE"

case "$TYPE" in
  java)
    cd "$APP_DIR"
    if [[ -f pom.xml ]]; then
      if [[ -x ./mvnw ]]; then
        ./mvnw clean verify
      else
        mvn clean verify
      fi
    else
      if [[ -x ./gradlew ]]; then
        ./gradlew clean build
      else
        gradle clean build
      fi
    fi
    ;;
  python)
    cd "$APP_DIR"
    python3 -m venv .venv
    source .venv/bin/activate
    if [[ -f requirements.txt ]]; then
      pip install -r requirements.txt
    else
      pip install .
    fi
    if grep -qE '(^|[[:space:]])pytest([<=>[:space:]]|$)' requirements.txt 2>/dev/null; then
      python -m pytest
    elif [[ -d tests ]]; then
      python -m pytest
    else
      echo "No pytest configuration found; add the project's test command."
    fi
    ;;
  node)
    cd "$APP_DIR"
    if [[ -f package-lock.json ]]; then
      npm ci
    else
      npm install
    fi
    npm test --if-present
    npm run build --if-present
    ;;
  go)
    cd "$APP_DIR"
    go mod download
    go test ./...
    go build ./...
    ;;
esac
EOF

# ==================================================
# 5. HEALTH CHECK
# ==================================================

cat > scripts/health-check.sh <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

URL="${1:-http://localhost:8000/health}"

echo "Checking $URL"

curl --fail --silent --show-error "$URL"

echo
echo "Application health check passed."
EOF

# ==================================================
# 6. JAVA DOCKERFILE
# ==================================================

cat > docker/java/Dockerfile <<'EOF'
FROM maven:3.9-eclipse-temurin-21 AS builder
WORKDIR /app
COPY app/pom.xml .
RUN mvn dependency:go-offline
COPY app/src ./src
RUN mvn clean package -DskipTests

FROM eclipse-temurin:21-jre
WORKDIR /app
RUN useradd --system --uid 10001 appuser
COPY --from=builder /app/target/*.jar app.jar
USER 10001
EXPOSE 8080
ENTRYPOINT ["java", "-jar", "app.jar"]
EOF

# ==================================================
# 7. PYTHON DOCKERFILE
# ==================================================

cat > docker/python/Dockerfile <<'EOF'
FROM python:3.12-slim
ENV PYTHONDONTWRITEBYTECODE=1
ENV PYTHONUNBUFFERED=1
WORKDIR /app
RUN useradd --system --uid 10001 appuser
COPY app/requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY app/ .
RUN chown -R appuser:appuser /app
USER 10001
EXPOSE 8000
CMD ["python", "app.py"]
EOF

# ==================================================
# 8. NODE DOCKERFILE
# ==================================================

cat > docker/node/Dockerfile <<'EOF'
FROM node:22-alpine AS builder
WORKDIR /app
COPY app/package*.json ./
RUN npm ci
COPY app/ .
RUN npm run build --if-present

FROM node:22-alpine
WORKDIR /app
ENV NODE_ENV=production
RUN addgroup -S app && adduser -S app -G app
COPY --from=builder --chown=app:app /app ./
USER app
EXPOSE 3000
CMD ["npm", "start"]
EOF

# ==================================================
# 9. GO DOCKERFILE
# ==================================================

cat > docker/go/Dockerfile <<'EOF'
FROM golang:1.24-alpine AS builder
WORKDIR /app
COPY app/go.mod app/go.sum* ./
RUN go mod download
COPY app/ .
RUN CGO_ENABLED=0 GOOS=linux go build -o server .

FROM alpine:3.21
WORKDIR /app
RUN adduser -D -u 10001 appuser
COPY --from=builder /app/server .
USER 10001
EXPOSE 8080
ENTRYPOINT ["./server"]
EOF

# ==================================================
# 10. DOCKER COMPOSE
# ==================================================

cat > compose/docker-compose.yml <<'EOF'
services:
  app:
    build:
      context: ..
      dockerfile: ${DOCKERFILE_PATH:-docker/python/Dockerfile}
    ports:
      - "${APP_PORT:-8000}:8000"
    environment:
      DATABASE_HOST: database
      DATABASE_PORT: 5432
      DATABASE_NAME: ${POSTGRES_DB:-appdb}
      DATABASE_USER: ${POSTGRES_USER:-appuser}
      DATABASE_PASSWORD: ${POSTGRES_PASSWORD:?Set POSTGRES_PASSWORD}
    depends_on:
      database:
        condition: service_healthy
    restart: unless-stopped

  database:
    image: postgres:17-alpine
    environment:
      POSTGRES_DB: ${POSTGRES_DB:-appdb}
      POSTGRES_USER: ${POSTGRES_USER:-appuser}
      POSTGRES_PASSWORD: ${POSTGRES_PASSWORD:?Set POSTGRES_PASSWORD}
    volumes:
      - postgres_data:/var/lib/postgresql/data
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U $${POSTGRES_USER}"]
      interval: 10s
      timeout: 5s
      retries: 5

volumes:
  postgres_data:
EOF

# ==================================================
# 11. SONARQUBE
# ==================================================

cat > sonarqube/sonar-project.properties <<'EOF'
sonar.projectKey=universal-devops-app
sonar.projectName=Universal DevOps Application
sonar.sources=app
sonar.sourceEncoding=UTF-8
sonar.exclusions=**/node_modules/**,**/.venv/**,**/target/**,**/build/**,**/dist/**
sonar.qualitygate.wait=true
EOF

# ==================================================
# 12. JENKINS PIPELINE
# ==================================================

cat > jenkins/Jenkinsfile <<'EOF'
pipeline {
    agent any

    options {
        timestamps()
        disableConcurrentBuilds()
    }

    environment {
        REGISTRY = 'harbor.example.com'
        IMAGE_NAME = 'library/assessment-app'
        SONARQUBE = 'SonarQube'
    }

    stages {
        stage('Checkout') {
            steps {
                checkout scm
            }
        }

        stage('Detect Application') {
            steps {
                script {
                    env.APP_TYPE = sh(
                        script: 'bash scripts/detect-app.sh app',
                        returnStdout: true
                    ).trim()

                    echo "Detected: ${env.APP_TYPE}"

                    env.DOCKERFILE = "docker/${env.APP_TYPE}/Dockerfile"
                }
            }
        }

        stage('Build and Test') {
            steps {
                sh 'bash scripts/build-test.sh app'
            }
        }

        stage('SonarQube Analysis') {
            steps {
                withSonarQubeEnv("${SONARQUBE}") {
                    sh 'sonar-scanner'
                }
            }
        }

        stage('Build Image') {
            when {
                branch 'main'
            }
            steps {
                script {
                    env.IMAGE_TAG =
                        "${REGISTRY}/${IMAGE_NAME}:${BUILD_NUMBER}"
                }

                sh '''
                    docker build \
                      -f "$DOCKERFILE" \
                      -t "$IMAGE_TAG" .
                '''
            }
        }

        stage('Push to Harbor') {
            when {
                branch 'main'
            }
            steps {
                withCredentials([
                    usernamePassword(
                        credentialsId: 'harbor-credentials',
                        usernameVariable: 'HARBOR_USER',
                        passwordVariable: 'HARBOR_PASSWORD'
                    )
                ]) {
                    sh '''
                        echo "$HARBOR_PASSWORD" |
                          docker login "$REGISTRY" \
                          -u "$HARBOR_USER" --password-stdin

                        docker push "$IMAGE_TAG"
                        docker logout "$REGISTRY"
                    '''
                }
            }
        }
    }

    post {
        success {
            echo 'Pipeline completed successfully.'
        }
        failure {
            echo 'Pipeline failed. Check console output.'
        }
    }
}
EOF

# ==================================================
# 13. KUBERNETES
# ==================================================

cat > kubernetes/namespace.yaml <<'EOF'
apiVersion: v1
kind: Namespace
metadata:
  name: assessment
EOF

cat > kubernetes/configmap.yaml <<'EOF'
apiVersion: v1
kind: ConfigMap
metadata:
  name: assessment-config
  namespace: assessment
data:
  APP_ENV: "production"
  LOG_LEVEL: "INFO"
EOF

cat > kubernetes/deployment.yaml <<'EOF'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: assessment-app
  namespace: assessment
spec:
  replicas: 2
  selector:
    matchLabels:
      app: assessment-app
  template:
    metadata:
      labels:
        app: assessment-app
    spec:
      containers:
        - name: application
          image: harbor.example.com/library/assessment-app:v1
          ports:
            - containerPort: 8000
          envFrom:
            - configMapRef:
                name: assessment-config
          resources:
            requests:
              cpu: 100m
              memory: 128Mi
            limits:
              cpu: 500m
              memory: 512Mi
          readinessProbe:
            httpGet:
              path: /health
              port: 8000
            periodSeconds: 5
          livenessProbe:
            httpGet:
              path: /health
              port: 8000
            periodSeconds: 10
EOF

cat > kubernetes/service.yaml <<'EOF'
apiVersion: v1
kind: Service
metadata:
  name: assessment-service
  namespace: assessment
spec:
  type: ClusterIP
  selector:
    app: assessment-app
  ports:
    - port: 80
      targetPort: 8000
EOF

cat > kubernetes/ingress.yaml <<'EOF'
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: assessment-ingress
  namespace: assessment
spec:
  ingressClassName: nginx
  rules:
    - host: app.example.com
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: assessment-service
                port:
                  number: 80
EOF

# ==================================================
# 14. HELM
# ==================================================

cat > helm/application/Chart.yaml <<'EOF'
apiVersion: v2
name: assessment-app
description: Reusable Kubernetes application chart
type: application
version: 0.1.0
appVersion: "1.0.0"
EOF

cat > helm/application/values.yaml <<'EOF'
replicaCount: 2

image:
  repository: harbor.example.com/library/assessment-app
  tag: "v1"
  pullPolicy: IfNotPresent

imagePullSecrets: []

containerPort: 8000

service:
  type: ClusterIP
  port: 80

resources:
  requests:
    cpu: 100m
    memory: 128Mi
  limits:
    cpu: 500m
    memory: 512Mi

health:
  enabled: true
  path: /health

environment:
  APP_ENV: production
  LOG_LEVEL: INFO

ingress:
  enabled: false
  className: nginx
  host: app.example.com
  path: /
EOF

cat > helm/application/templates/deployment.yaml <<'EOF'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: {{ .Release.Name }}
spec:
  replicas: {{ .Values.replicaCount }}
  selector:
    matchLabels:
      app: {{ .Release.Name }}
  template:
    metadata:
      labels:
        app: {{ .Release.Name }}
    spec:
      {{- with .Values.imagePullSecrets }}
      imagePullSecrets:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      containers:
        - name: application
          image: "{{ .Values.image.repository }}:{{ .Values.image.tag }}"
          imagePullPolicy: {{ .Values.image.pullPolicy }}
          ports:
            - containerPort: {{ .Values.containerPort }}
          env:
            - name: APP_ENV
              value: {{ .Values.environment.APP_ENV | quote }}
            - name: LOG_LEVEL
              value: {{ .Values.environment.LOG_LEVEL | quote }}
          resources:
            {{- toYaml .Values.resources | nindent 12 }}
          {{- if .Values.health.enabled }}
          readinessProbe:
            httpGet:
              path: {{ .Values.health.path }}
              port: {{ .Values.containerPort }}
          livenessProbe:
            httpGet:
              path: {{ .Values.health.path }}
              port: {{ .Values.containerPort }}
          {{- end }}
EOF

cat > helm/application/templates/service.yaml <<'EOF'
apiVersion: v1
kind: Service
metadata:
  name: {{ .Release.Name }}
spec:
  type: {{ .Values.service.type }}
  selector:
    app: {{ .Release.Name }}
  ports:
    - port: {{ .Values.service.port }}
      targetPort: {{ .Values.containerPort }}
EOF

cat > helm/application/templates/ingress.yaml <<'EOF'
{{- if .Values.ingress.enabled }}
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: {{ .Release.Name }}
spec:
  ingressClassName: {{ .Values.ingress.className }}
  rules:
    - host: {{ .Values.ingress.host | quote }}
      http:
        paths:
          - path: {{ .Values.ingress.path }}
            pathType: Prefix
            backend:
              service:
                name: {{ .Release.Name }}
                port:
                  number: {{ .Values.service.port }}
{{- end }}
EOF

# ==================================================
# 15. ARGO CD
# ==================================================

cat > argocd/application.yaml <<'EOF'
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: assessment-app
  namespace: argocd
spec:
  project: default
  source:
    repoURL: https://github.com/YOUR_USERNAME/YOUR_APP_REPOSITORY.git
    targetRevision: main
    path: helm/application
  destination:
    server: https://kubernetes.default.svc
    namespace: assessment
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
    syncOptions:
      - CreateNamespace=true
EOF

# ==================================================
# 16. HARBOR
# ==================================================

cat > harbor/README.md <<'EOF'
# Harbor Registry

1. Create a Harbor project called library.
2. Create a dedicated robot account.
3. Configure Jenkins credentials as harbor-credentials.
4. Authenticate:

docker login harbor.example.com

5. Build:

docker build -f docker/python/Dockerfile \
  -t harbor.example.com/library/assessment-app:v1 .

6. Push:

docker push harbor.example.com/library/assessment-app:v1

7. Pull:

docker pull harbor.example.com/library/assessment-app:v1

Use TLS, robot accounts, immutable tags and vulnerability scanning.
Never commit registry passwords.
EOF

# ==================================================
# 17. VAULT
# ==================================================

cat > vault/policy.hcl <<'EOF'
path "secret/data/assessment/*" {
  capabilities = ["read"]
}
EOF

cat > vault/README.md <<'EOF'
# HashiCorp Vault

Example KV v2 setup:

vault secrets enable -path=secret kv-v2

vault kv put secret/assessment/app \
  database_username=appuser \
  database_password=REPLACE_WITH_SECRET

vault policy write assessment-policy policy.hcl

Integrate Kubernetes authentication and Vault Agent Injector
or Secrets Store CSI Driver before using secrets in workloads.

Never commit actual credentials.
EOF

# ==================================================
# 18. TERRAFORM
# ==================================================

cat > terraform/versions.tf <<'EOF'
terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = var.aws_region
}
EOF

cat > terraform/variables.tf <<'EOF'
variable "aws_region" {
  type    = string
  default = "ap-south-1"
}

variable "ami_id" {
  description = "Valid Ubuntu AMI ID for selected region"
  type        = string
}

variable "instance_type" {
  type    = string
  default = "t3.micro"
}

variable "ssh_cidr" {
  description = "Trusted IP CIDR, for example your public IP /32"
  type        = string
}
EOF

cat > terraform/main.tf <<'EOF'
resource "aws_security_group" "app" {
  name        = "assessment-app-sg"
  description = "Assessment application security group"

  ingress {
    description = "SSH from trusted IP"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.ssh_cidr]
  }

  ingress {
    description = "HTTP"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_instance" "app" {
  ami                    = var.ami_id
  instance_type          = var.instance_type
  vpc_security_group_ids = [aws_security_group.app.id]

  tags = {
    Name = "assessment-app"
  }
}
EOF

cat > terraform/outputs.tf <<'EOF'
output "instance_id" {
  value = aws_instance.app.id
}

output "public_ip" {
  value = aws_instance.app.public_ip
}
EOF

# ==================================================
# 19. ANSIBLE
# ==================================================

cat > ansible/inventory.ini.example <<'EOF'
[app_servers]
YOUR_SERVER_IP ansible_user=ubuntu
EOF

cat > ansible/playbook.yml <<'EOF'
---
- name: Configure Ubuntu application servers
  hosts: app_servers
  become: true

  tasks:
    - name: Update apt cache
      ansible.builtin.apt:
        update_cache: true

    - name: Install Docker prerequisites
      ansible.builtin.apt:
        name:
          - ca-certificates
          - curl
        state: present

    - name: Install Docker
      ansible.builtin.apt:
        name: docker.io
        state: present

    - name: Start Docker
      ansible.builtin.service:
        name: docker
        state: started
        enabled: true
EOF

# ==================================================
# 20. README
# ==================================================

cat > README.md <<'EOF'
# Universal DevOps Toolkit

Reusable starting templates for deploying unfamiliar applications.

## Supported application types

- Java / Maven / Gradle
- Python
- Node.js
- Go

## Workflow

Inspect -> Build -> Test -> Scan -> Containerize -> Push -> Deploy -> Verify

## Add an assessment application

Place its source code inside the app/ directory.

Run:

bash scripts/detect-app.sh app

bash scripts/build-test.sh app

## Docker

Choose the correct Dockerfile:

docker build -f docker/python/Dockerfile -t assessment-app .

Change python to java, node or go when appropriate.

## Docker Compose

Copy .env.example to .env and set a secure local password.

docker compose --env-file .env \
  -f compose/docker-compose.yml config

docker compose --env-file .env \
  -f compose/docker-compose.yml up --build

## Kubernetes

kubectl apply -f kubernetes/namespace.yaml
kubectl apply -f kubernetes/

Change image, ports, namespace and health endpoint first.

## Helm

helm lint helm/application

helm template assessment-app helm/application

helm upgrade --install assessment-app \
  helm/application \
  --namespace assessment \
  --create-namespace

## Terraform

Review variables and infrastructure before applying.

terraform -chdir=terraform init
terraform -chdir=terraform validate
terraform -chdir=terraform plan

## Ansible

Copy inventory.ini.example to inventory.ini.
Replace the server address.

ansible-playbook \
  -i ansible/inventory.ini \
  ansible/playbook.yml

## Important

This repository contains reusable templates, not a universal
zero-configuration deployment system.

Inspect every supplied project and adapt its build command,
Dockerfile, ports, dependencies, environment variables and
health checks.

Configure Jenkins, SonarQube, Harbor, Vault, Argo CD and
Kubernetes credentials separately.

Never commit passwords, private keys, tokens or .env files.
EOF

# ==================================================
# 21. SCRIPT PERMISSIONS
# ==================================================

chmod +x scripts/*.sh

echo
echo "=============================================="
echo " UNIVERSAL DEVOPS TOOLKIT CREATED SUCCESSFULLY"
echo "=============================================="
echo
echo "Repository: $ROOT"
echo
find . -maxdepth 4 -type f | sort
