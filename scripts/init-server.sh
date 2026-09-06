#!/usr/bin/env bash
# ==============================================================================
# Script: init-server.sh
# Description: One-command bootstrap script for a fresh Ubuntu 22.04+ VPS.
# Installs: Essential tools, UFW firewall, Docker CE, Docker Compose, Nginx, Certbot.
# ==============================================================================

set -euo pipefail

# Ensure script is run with sudo or as root
if [ "$EUID" -ne 0 ]; then
  echo "❌ Please run this script with sudo: sudo ./scripts/init-server.sh"
  exit 1
fi

CURRENT_USER="${SUDO_USER:-$USER}"

echo "=========================================================="
echo "🚀 Starting VPS Provisioning for user: ${CURRENT_USER}"
echo "=========================================================="

# 1. Update and Upgrade System Packages
echo "📦 Updating system packages..."
apt update && apt upgrade -y

# 2. Install Essential Tools
echo "🛠️ Installing essential packages..."
apt install -y \
  ca-certificates \
  curl \
  wget \
  gnupg \
  lsb-release \
  git \
  ufw \
  fail2ban \
  htop \
  unzip \
  software-properties-common

# 3. Configure UFW Firewall
echo "🛡️ Configuring UFW firewall..."
ufw default deny incoming
ufw default allow outgoing
ufw allow 22/tcp comment 'SSH'
ufw allow 80/tcp comment 'HTTP'
ufw allow 443/tcp comment 'HTTPS'
# Note: Ports 8080 and custom Docker ports remain internal unless explicitly exposed.

echo "y" | ufw enable
ufw status verbose

# 4. Install Docker CE and Docker Compose Plugin
echo "🐳 Installing official Docker Engine..."
install -m 0755 -d /etc/apt/keyrings
if [ ! -f /etc/apt/keyrings/docker.asc ]; then
  curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
  chmod a+r /etc/apt/keyrings/docker.asc
fi

echo \
  "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] \
  https://download.docker.com/linux/ubuntu \
  $(. /etc/os-release && echo "$VERSION_CODENAME") stable" | \
  tee /etc/apt/sources.list.d/docker.list > /dev/null

apt update
apt install -y docker-ce docker-ce-cli containerd.io docker-compose-plugin

# Configure Docker permissions for current user
if [ "$CURRENT_USER" != "root" ]; then
  echo "👤 Adding ${CURRENT_USER} to the docker group..."
  usermod -aG docker "$CURRENT_USER"
fi

systemctl enable docker
systemctl start docker

# 5. Install Nginx and Certbot
echo "🌐 Installing Nginx and Certbot..."
apt install -y nginx certbot python3-certbot-nginx

systemctl enable nginx
systemctl start nginx

# 6. Enable and Start Fail2ban
echo "🔒 Enabling Fail2ban..."
systemctl enable fail2ban
systemctl start fail2ban

echo "=========================================================="
echo "✅ Server initialization completed successfully!"
echo ""
echo "Summary:"
echo " - Firewall: UFW enabled (Ports 22, 80, 443 allowed)"
echo " - Docker: $(docker --version 2>/dev/null || echo 'Installed')"
echo " - Docker Compose: $(docker compose version 2>/dev/null || echo 'Installed')"
echo " - Nginx: $(nginx -v 2>&1 | cut -d '/' -f 2)"
echo ""
if [ "$CURRENT_USER" != "root" ]; then
  echo "⚠️ Note: Log out and log back in (or run 'newgrp docker') to use docker without sudo."
fi
echo "=========================================================="
