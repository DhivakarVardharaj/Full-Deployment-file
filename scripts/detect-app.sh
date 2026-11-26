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
