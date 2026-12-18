#!/usr/bin/env bash
# ==============================================================================
# Script: deploy.sh
# Description: Universal deployment script for Docker Compose applications.
# Actions:
#   1. Fetches latest code from Git
#   2. Rebuilds and starts containers in detached mode
#   3. Prunes dangling images to conserve disk space
#   4. Checks container health status
# Usage:
#   ./scripts/deploy.sh [/path/to/app]
# ==============================================================================

set -euo pipefail

TARGET_DIR="${1:-.}"

if [ ! -d "$TARGET_DIR" ]; then
  echo "❌ Directory $TARGET_DIR does not exist."
  exit 1
fi

cd "$TARGET_DIR"

if [ ! -f "docker-compose.yml" ] && [ ! -f "compose.yaml" ]; then
  echo "❌ No docker-compose.yml found in $(pwd)."
  exit 1
fi

# Verify docker compose is available
if ! command -v docker >/dev/null 2>&1 || ! docker compose version >/dev/null 2>&1; then
  echo "❌ Docker or Docker Compose not available. Install with init-server.sh."
  exit 1
fi

echo "=========================================================="
echo "🚀 Deploying app in: $(pwd)"
echo "⏰ Started at: $(date)"
echo "=========================================================="

# 1. Git Pull (if directory is a git repository)
if [ -d ".git" ]; then
  echo "🐙 Pulling latest changes from Git..."
  git fetch origin
  git pull
else
  echo "ℹ️ Not a git repository or running standalone; skipping git pull."
fi

# 2. Build and restart containers
echo "🐳 Rebuilding and starting containers..."
docker compose up -d --build

# 3. Clean up dangling images
echo "🧹 Pruning unused and dangling images..."
docker image prune -f

# 4. Check status
echo ""
echo "📊 Current Container Status:"
docker compose ps

echo "=========================================================="
echo "✅ Application deployed successfully!"
echo "=========================================================="
