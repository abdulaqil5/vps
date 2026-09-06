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
  git \
  ufw \
  fail2ban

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

# Remove default Nginx site on port 80 to allow Varnish to bind port 80
if [ -L /etc/nginx/sites-enabled/default ] || [ -f /etc/nginx/sites-enabled/default ]; then
  echo "🧹 Removing default Nginx site to free port 80 for Varnish..."
  rm -f /etc/nginx/sites-enabled/default
fi

systemctl enable nginx
systemctl restart nginx

# 6. Install and Configure Varnish Cache (Port 80)
echo "⚡ Installing and configuring Varnish Cache..."
apt install -y varnish

# Configure Varnish to listen on port 80
mkdir -p /etc/systemd/system/varnish.service.d
cat <<'EOF' > /etc/systemd/system/varnish.service.d/override.conf
[Service]
ExecStart=
ExecStart=/usr/sbin/varnishd \
          -a :80 \
          -a 127.0.0.1:8443,PROXY \
          -p feature=+http2 \
          -f /etc/varnish/default.vcl \
          -s malloc,256m
EOF

# Copy Varnish VCL template if available or generate baseline with Docker bypass
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(dirname "$SCRIPT_DIR")"
if [ -f "${REPO_DIR}/templates/varnish/default.vcl" ]; then
  cp "${REPO_DIR}/templates/varnish/default.vcl" /etc/varnish/default.vcl
else
  cat <<'EOF' > /etc/varnish/default.vcl
vcl 4.1;

backend default {
    .host = "127.0.0.1";
    .port = "8080";
    .probe = {
        .url = "/";
        .timeout = 5s;
        .interval = 10s;
        .window = 5;
        .threshold = 3;
    }
}

sub vcl_recv {
    set req.backend_hint = default;
    set req.http.Host = regsub(req.http.Host, ":[0-9]+", "");

    # Always pass non-GET/HEAD
    if (req.method != "GET" && req.method != "HEAD") {
        return (pass);
    }

    # Bypass Docker apps, authorized requests, or explicit bypass headers
    if (req.http.X-Bypass-Cache == "true" ||
        req.http.X-Docker-App == "true" ||
        req.http.Authorization) {
        return (pass);
    }

    # Bypass dynamic APIs
    if (req.url ~ "^/api/") {
        return (pass);
    }

    # Pipe WebSocket / HMR
    if (req.http.Upgrade ~ "(?i)websocket" || req.url ~ "^/_next/webpack-hmr") {
        return (pipe);
    }

    # Strip cookies for static assets
    if (req.url ~ "\.(js|css|png|jpg|jpeg|svg|ico|woff2|webp|gif|ttf|otf|avif)$") {
        unset req.http.Cookie;
    }

    return (hash);
}

sub vcl_backend_response {
    if (beresp.status >= 300) {
        set beresp.ttl = 0s;
        set beresp.uncacheable = true;
        return (deliver);
    }
    if (bereq.url ~ "^/_next/static/") {
        set beresp.ttl = 365d;
        unset beresp.http.Set-Cookie;
    }
    if (bereq.url ~ "^/(docs|guides|api-docs)") {
        set beresp.ttl = 1h;
        set beresp.grace = 24h;
    }
    if (bereq.url ~ "^/api/") {
        set beresp.ttl = 0s;
        set beresp.uncacheable = true;
    }
}
EOF
fi

systemctl daemon-reload
systemctl enable varnish
systemctl restart varnish

# 7. Enable and Start Fail2ban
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
echo " - Varnish: $(varnishd -V 2>&1 | head -n 1 || echo 'Installed (Port 80)')"
echo ""
if [ "$CURRENT_USER" != "root" ]; then
  echo "⚠️ Note: Log out and log back in (or run 'newgrp docker') to use docker without sudo."
fi
echo "=========================================================="
