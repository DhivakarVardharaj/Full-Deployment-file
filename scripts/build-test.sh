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
