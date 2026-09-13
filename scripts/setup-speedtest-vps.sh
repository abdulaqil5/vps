#!/usr/bin/env bash
# ==============================================================================
# Script: setup-speedtest-vps.sh
# Description: All-in-one bootstrap & deployment script for OpenSpeedTest on Ubuntu.
#
# What it does:
#   1. Updates system packages
#   2. Configures UFW firewall (SSH, HTTP, HTTPS)
#   3. Installs & hardens Fail2ban (1-day ban on brute-force SSH attacks)
#   4. Installs official Docker CE & Docker Compose plugin
#   5. Installs Nginx & Let's Encrypt Certbot
#   6. Deploys OpenSpeedTest Docker container
#   7. Configures Nginx with speed-test optimizations (no buffering, 0 size limit)
#   8. Obtains SSL certificate via Let's Encrypt (if domain is specified)
#
# Usage:
#   # Interactive mode (prompts for domain & options):
#   sudo ./scripts/setup-speedtest-vps.sh
#
#   # Non-interactive / CLI mode with SSL domain:
#   sudo ./scripts/setup-speedtest-vps.sh -d speed.example.com -e admin@example.com
#
#   # Standalone IP mode (no domain, accessible on http://<server-ip>):
#   sudo ./scripts/setup-speedtest-vps.sh --ip-only
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Fast check for status or help before checking root
for arg in "$@"; do
  case "$arg" in
    -s|--status)
      if [ -f "${SCRIPT_DIR}/speedtest-info.sh" ]; then
        exec "${SCRIPT_DIR}/speedtest-info.sh"
      else
        echo "❌ speedtest-info.sh not found."
        exit 1
      fi
      ;;
    -h|--help)
      # Handled below by usage
      ;;
  esac
done

# Ensure setup/install steps are run with root privileges
if [ "$EUID" -ne 0 ]; then
  echo "❌ Error: Please run this script with sudo or as root:"
  echo "   sudo $0"
  echo "👉 Tip: To check status without sudo, run: $0 --status"
  exit 1
fi

CURRENT_USER="${SUDO_USER:-$USER}"
DOMAIN=""
EMAIL=""
CONTAINER_PORT="3003"
TITLE="VPS Speed Test"
IP_ONLY=false
NON_INTERACTIVE=false
INSTALL_DIR="/opt/openspeedtest"

usage() {
  cat <<EOF
Usage: sudo $0 [OPTIONS]

All-in-one VPS setup for OpenSpeedTest with Docker, Nginx, Certbot & Fail2ban.

Options:
  -d, --domain <domain>     Domain name for SSL reverse proxy (e.g. speed.example.com)
  -e, --email <email>       Email address for Let's Encrypt notifications
  -p, --port <port>         Internal Docker host port (default: 3003)
  -t, --title <title>       Speed test interface title (default: "VPS Speed Test")
  -s, --status              Show current status, URLs, domain, and IP of OpenSpeedTest
  -y, --non-interactive     Run non-interactively using defaults or passed flags
  -h, --help                Show this help message

Examples:
  sudo $0 -d speed.example.com -e admin@example.com
  sudo $0 --ip-only
  $0 --status
EOF
  exit 0
}

# Parse command line flags
while [[ $# -gt 0 ]]; do
  case "$1" in
    -d|--domain)
      DOMAIN="$2"
      shift 2
      ;;
    -e|--email)
      EMAIL="$2"
      shift 2
      ;;
    -p|--port)
      CONTAINER_PORT="$2"
      shift 2
      ;;
    -t|--title)
      TITLE="$2"
      shift 2
      ;;
    --ip-only)
      IP_ONLY=true
      shift
      ;;
    -y|--non-interactive)
      NON_INTERACTIVE=true
      shift
      ;;
    -h|--help)
      usage
      ;;
    *)
      echo "Unknown option: $1"
      usage
      ;;
  esac
done

# Detect Public IP
SERVER_IP=$(curl -s4 https://api.ipify.org || curl -s4 https://ifconfig.me || echo "your-server-ip")

# Interactive questionnaire if flags omitted and stdin is a terminal
if [ "$NON_INTERACTIVE" = false ] && [ "$IP_ONLY" = false ] && [ -z "$DOMAIN" ] && [ -t 0 ]; then
  echo "=========================================================="
  echo "⚡ OpenSpeedTest All-In-One VPS Setup"
  echo "=========================================================="
  echo "Detected Server IP: ${SERVER_IP}"
  echo ""
  read -rp "Do you want to configure a custom domain with Let's Encrypt SSL? [y/N]: " setup_domain_choice
  if [[ "$setup_domain_choice" =~ ^[Yy]$ ]]; then
    read -rp "Enter your domain (e.g. speed.example.com): " DOMAIN
    read -rp "Enter your email for SSL alerts (optional, press Enter to skip): " EMAIL
  else
    IP_ONLY=true
  fi
  read -rp "Custom speed test title [${TITLE}]: " title_input
  if [ -n "$title_input" ]; then
    TITLE="$title_input"
  fi
  echo ""
fi

echo "=========================================================="
echo "🚀 Starting OpenSpeedTest VPS Provisioning"
echo "=========================================================="
echo "👤 Sudo user:      ${CURRENT_USER}"
echo "🖥️ Server IP:      ${SERVER_IP}"
if [ "$IP_ONLY" = true ] || [ -z "$DOMAIN" ]; then
  echo "🌐 Mode:           IP Direct (http://${SERVER_IP})"
else
  echo "🌐 Mode:           Domain with SSL (https://${DOMAIN})"
  if [ -n "$EMAIL" ]; then
    echo "📧 SSL Email:      ${EMAIL}"
  fi
fi
echo "🔌 Internal Port:  ${CONTAINER_PORT}"
echo "📁 Path:           ${INSTALL_DIR}"
echo "=========================================================="

# ------------------------------------------------------------------------------
# 1. Update Packages & Install Essentials
# ------------------------------------------------------------------------------
echo ""
echo "📦 [1/7] Updating system and installing base dependencies..."
apt update && apt upgrade -y
apt install -y \
  ca-certificates \
  curl \
  git \
  ufw \
  fail2ban

# ------------------------------------------------------------------------------
# 2. Configure UFW Firewall
# ------------------------------------------------------------------------------
echo ""
echo "🛡️ [2/7] Configuring UFW Firewall..."
ufw default deny incoming
ufw default allow outgoing
ufw allow 22/tcp comment 'SSH'
ufw allow 80/tcp comment 'HTTP'
ufw allow 443/tcp comment 'HTTPS'

# Enable UFW non-interactively
echo "y" | ufw enable
ufw status verbose | grep -E '22|80|443'

# ------------------------------------------------------------------------------
# 3. Configure & Harden Fail2ban
# ------------------------------------------------------------------------------
echo ""
echo "🔒 [3/7] Hardening Fail2ban against SSH brute-force attacks..."
cat <<'EOF' > /etc/fail2ban/jail.local
[DEFAULT]
# Ban hosts for 1 day
bantime = 1d

# Lookback window for failed attempts: 10 minutes
findtime = 10m

# Max retry attempts before ban
maxretry = 3

# Whitelist local loopback
ignoreip = 127.0.0.1/8 ::1

[sshd]
enabled = true
port = 22
logpath = %(sshd_log)s
backend = %(sshd_backend)s
EOF

systemctl enable fail2ban
systemctl restart fail2ban
echo "✅ Fail2ban active. SSH jail status:"
fail2ban-client status sshd || true

# ------------------------------------------------------------------------------
# 4. Install Docker & Docker Compose
# ------------------------------------------------------------------------------
echo ""
echo "🐳 [4/7] Installing official Docker Engine & Docker Compose plugin..."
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

# Configure Docker permissions for current non-root user
if [ "$CURRENT_USER" != "root" ]; then
  usermod -aG docker "$CURRENT_USER" || true
fi

systemctl enable docker
systemctl start docker

# ------------------------------------------------------------------------------
# 5. Install Nginx & Certbot
# ------------------------------------------------------------------------------
echo ""
echo "🌐 [5/7] Installing Nginx & Certbot..."
apt install -y nginx certbot python3-certbot-nginx

# Clean up default Nginx site to prevent port conflicts
rm -f /etc/nginx/sites-enabled/default

systemctl enable nginx
systemctl restart nginx

# ------------------------------------------------------------------------------
# 6. Deploy OpenSpeedTest Container
# ------------------------------------------------------------------------------
echo ""
echo "⚡ [6/7] Deploying OpenSpeedTest Docker Container..."
mkdir -p "$INSTALL_DIR"
cat <<EOF > "${INSTALL_DIR}/docker-compose.yml"
services:
  openspeedtest:
    image: openspeedtest/latest:latest
    container_name: openspeedtest
    restart: unless-stopped
    ports:
      - "127.0.0.1:${CONTAINER_PORT}:3000"
    environment:
      - TITLE=${TITLE}
EOF

cd "$INSTALL_DIR"
docker compose up -d
echo "✅ OpenSpeedTest container running:"
docker ps --filter "name=openspeedtest" --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"

# ------------------------------------------------------------------------------
# 7. Configure Nginx Reverse Proxy (Optimized for High Throughput)
# ------------------------------------------------------------------------------
echo ""
echo "⚙️ [7/7] Configuring high-throughput Nginx reverse proxy..."

if [ -n "$DOMAIN" ] && [ "$IP_ONLY" = false ]; then
  # Domain with SSL mode
  echo "🔐 Requesting Let's Encrypt SSL Certificate for ${DOMAIN}..."
  CERTBOT_FLAGS=(certonly --nginx -d "$DOMAIN" --agree-tos --non-interactive)
  if [ -n "$EMAIL" ]; then
    CERTBOT_FLAGS+=(-m "$EMAIL")
  else
    CERTBOT_FLAGS+=(--register-unsafely-without-email)
  fi

  certbot "${CERTBOT_FLAGS[@]}" || {
    echo "⚠️ Warning: Certbot failed to obtain certificate for ${DOMAIN}."
    echo "👉 Make sure your DNS 'A' record points to ${SERVER_IP} and port 80 is accessible."
    echo "Falling back to HTTP on port 80 for ${DOMAIN}."
  }

  CERT_PATH="/etc/letsencrypt/live/${DOMAIN}/fullchain.pem"
  KEY_PATH="/etc/letsencrypt/live/${DOMAIN}/privkey.pem"

  NGINX_CONF="/etc/nginx/sites-available/openspeedtest.conf"

  if [ -f "$CERT_PATH" ]; then
    # Full SSL + HTTP to HTTPS redirect
    cat <<EOF > "$NGINX_CONF"
# HTTP Redirect to HTTPS
server {
    listen 80;
    server_name ${DOMAIN};
    return 301 https://\$host\$request_uri;
}

# HTTPS High-Throughput Speed Test Server
server {
    listen 443 ssl http2;
    server_name ${DOMAIN};

    ssl_certificate ${CERT_PATH};
    ssl_certificate_key ${KEY_PATH};
    include /etc/letsencrypt/options-ssl-nginx.conf;
    ssl_dhparam /etc/letsencrypt/ssl-dhparams.pem;

    # Speedtest optimizations: unlimited body size & zero buffering
    client_max_body_size 0;
    proxy_buffering off;
    proxy_request_buffering off;
    proxy_read_timeout 300s;
    proxy_send_timeout 300s;

    location / {
        proxy_pass http://127.0.0.1:${CONTAINER_PORT};
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection 'upgrade';
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto https;
    }
}
EOF
  else
    # HTTP-only fallback
    cat <<EOF > "$NGINX_CONF"
server {
    listen 80;
    server_name ${DOMAIN};

    client_max_body_size 0;
    proxy_buffering off;
    proxy_request_buffering off;
    proxy_read_timeout 300s;
    proxy_send_timeout 300s;

    location / {
        proxy_pass http://127.0.0.1:${CONTAINER_PORT};
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection 'upgrade';
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
    }
}
EOF
  fi

  ln -sf "$NGINX_CONF" /etc/nginx/sites-enabled/openspeedtest.conf
  nginx -t
  systemctl reload nginx

else
  # Direct IP Mode
  NGINX_CONF="/etc/nginx/sites-available/openspeedtest.conf"
  cat <<EOF > "$NGINX_CONF"
server {
    listen 80 default_server;
    server_name _;

    client_max_body_size 0;
    proxy_buffering off;
    proxy_request_buffering off;
    proxy_read_timeout 300s;
    proxy_send_timeout 300s;

    location / {
        proxy_pass http://127.0.0.1:${CONTAINER_PORT};
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection 'upgrade';
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
    }
}
EOF

  ln -sf "$NGINX_CONF" /etc/nginx/sites-enabled/openspeedtest.conf
  nginx -t
  systemctl reload nginx
fi

# ------------------------------------------------------------------------------
# Final Verification & Output Banner
# ------------------------------------------------------------------------------
echo ""
echo "=========================================================="
echo "🎉 OpenSpeedTest VPS Setup Completed Successfully!"
echo "=========================================================="
echo ""
if [ -n "$DOMAIN" ] && [ "$IP_ONLY" = false ]; then
  echo "🌐 Primary URL:    https://${DOMAIN}"
  echo "🔗 IP Direct URL:  http://${SERVER_IP} (if default route enabled)"
else
  echo "🌐 Primary URL:    http://${SERVER_IP}"
fi
echo ""
echo "🛡️ Security Summary:"
echo " - UFW:      Active (Ports 22, 80, 443 allowed)"
echo " - Fail2ban: Active (SSH brute force banned for 1 day after 3 retries)"
echo " - Docker:   Running container 'openspeedtest' on 127.0.0.1:${CONTAINER_PORT}"
echo " - Nginx:    Active with zero-buffering speedtest optimization"
echo ""
echo "💡 Testing Recommendations:"
echo " 1. For true line-rate speed testing without CDN bottlenecks, set your"
echo "    Cloudflare DNS record to 'DNS Only' (Grey Cloud ☁️)."
echo " 2. Cloudflare Free proxy limits client upload chunks (100MB max) and"
echo "    caches TCP streams, which skews raw latency & bandwidth measurements."
echo " 3. Check Fail2ban banned list at any time with:"
echo "    sudo fail2ban-client status sshd"
echo "=========================================================="
