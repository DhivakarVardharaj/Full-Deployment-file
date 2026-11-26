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
