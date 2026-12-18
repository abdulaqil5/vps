#!/usr/bin/env bash
# ==============================================================================
# Script: setup-speedtest-vps.sh
# Description: The complete, standalone All-In-One OpenSpeedTest script for Ubuntu.
#
# Capabilities:
#   1. System Bootstrap: Updates packages, configures UFW firewall, hardens Fail2ban.
#   2. Container Runtime: Installs official Docker Engine & Docker Compose.
#   3. Web Server & SSL: Installs Nginx, obtains Let's Encrypt SSL, optimizes throughput.
#   4. Speedtest Stack: Deploys & manages the OpenSpeedTest container.
#   5. Lifecycle Control: Built-in status inspector, start, stop, restart, and logs.
#
# Usage:
#   # Setup with custom domain & automatic SSL:
#   sudo ./scripts/setup-speedtest-vps.sh -d speed.example.com -e admin@example.com
#
#   # Setup for direct IP testing (no domain/SSL needed):
#   sudo ./scripts/setup-speedtest-vps.sh --ip-only
#
#   # Interactive setup wizard:
#   sudo ./scripts/setup-speedtest-vps.sh
#
#   # Lifecycle & status management (no sudo required):
#   ./scripts/setup-speedtest-vps.sh --status
#   ./scripts/setup-speedtest-vps.sh --start
#   ./scripts/setup-speedtest-vps.sh --stop
#   ./scripts/setup-speedtest-vps.sh --restart
#   ./scripts/setup-speedtest-vps.sh --logs
# ==============================================================================

set -euo pipefail

CONTAINER_NAME="openspeedtest"
INSTALL_DIR="/opt/openspeedtest"
DEFAULT_PORT="3003"
DEFAULT_TITLE="VPS Speed Test"

# ------------------------------------------------------------------------------
# Built-in Status & Management Functions (Self-Contained)
# ------------------------------------------------------------------------------
show_status() {
  echo "=========================================================="
  echo "⚡ OpenSpeedTest Instance Status & Details"
  echo "=========================================================="

  # 1. Detect Public IP
  SERVER_IP=$(curl -s4 --connect-timeout 3 https://api.ipify.org 2>/dev/null || \
              curl -s4 --connect-timeout 3 https://ifconfig.me 2>/dev/null || \
              hostname -I 2>/dev/null | awk '{print $1}' || echo "Unknown")

  # 2. Check Docker Container
  if command -v docker >/dev/null 2>&1; then
    CONTAINER_STATUS=$(docker inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || echo "not_found")
    if [ "$CONTAINER_STATUS" = "running" ]; then
      UPTIME=$(docker ps --filter "name=${CONTAINER_NAME}" --format "{{.Status}}")
      PORTS=$(docker port "$CONTAINER_NAME" 3000 2>/dev/null || echo "127.0.0.1:${DEFAULT_PORT}")
      echo "🐳 Docker Container:    🟢 RUNNING (${UPTIME})"
      echo "🔌 Internal Port:       ${PORTS}"
    elif [ "$CONTAINER_STATUS" = "exited" ] || [ "$CONTAINER_STATUS" = "paused" ]; then
      echo "🐳 Docker Container:    🔴 STOPPED (Status: ${CONTAINER_STATUS})"
    else
      echo "🐳 Docker Container:    ⚪ NOT FOUND"
    fi
  else
    echo "🐳 Docker Engine:       ❌ NOT INSTALLED"
  fi

  # 3. Check Nginx & Domain
  NGINX_CONF="/etc/nginx/sites-enabled/openspeedtest.conf"
  DOMAIN=""
  SSL_STATUS="None"

  if [ -f "$NGINX_CONF" ]; then
    DOMAIN=$(grep -E '^\s*server_name' "$NGINX_CONF" | awk '{for(i=2;i<=NF;i++) if($i != "_" && $i !~ /;$/) {gsub(";", "", $i); print $i; exit}}' || true)
    if [ -z "$DOMAIN" ]; then
      DOMAIN=$(grep -E '^\s*server_name' "$NGINX_CONF" | head -n 1 | awk '{print $2}' | tr -d ';')
    fi

    if [ -n "$DOMAIN" ] && [ "$DOMAIN" != "_" ] && [ -f "/etc/letsencrypt/live/${DOMAIN}/fullchain.pem" ]; then
      CERT_EXPIRY=$(openssl x509 -enddate -noout -in "/etc/letsencrypt/live/${DOMAIN}/fullchain.pem" 2>/dev/null | cut -d= -f2 || echo "Unknown")
      SSL_STATUS="Valid (Expires: ${CERT_EXPIRY})"
    fi
    echo "🌐 Nginx Reverse Proxy: 🟢 ACTIVE"
  else
    echo "🌐 Nginx Reverse Proxy: ⚪ NOT CONFIGURED"
  fi

  # 4. Display Access URLs
  echo ""
  echo "🔗 Access URLs:"
  echo " 🖥️ Server Public IP:    ${SERVER_IP}"
  echo " 🌐 Direct IP Link:       http://${SERVER_IP}"
  if [ -n "$DOMAIN" ] && [ "$DOMAIN" != "_" ]; then
    echo " 🔒 Domain Link:          https://${DOMAIN}"
    echo " 🔐 SSL Certificate:      ${SSL_STATUS}"
  fi

  # 5. Check Fail2ban
  echo ""
  echo "🛡️ Security Status:"
  if command -v fail2ban-client >/dev/null 2>&1; then
    if systemctl is-active --quiet fail2ban 2>/dev/null; then
      BANNED_COUNT=$(fail2ban-client status sshd 2>/dev/null | grep "Currently banned:" | awk '{print $NF}' || echo "N/A (requires sudo)")
      echo " 🔒 Fail2ban (SSHD):      🟢 ACTIVE (Currently banned: ${BANNED_COUNT})"
    else
      echo " 🔒 Fail2ban:             🔴 INACTIVE"
    fi
  else
    echo " 🔒 Fail2ban:             ⚪ NOT INSTALLED"
  fi

  echo ""
  echo "🛠️ Quick Commands:"
  echo " • Turn OFF:   $0 --stop"
  echo " • Turn ON:    $0 --start"
  echo " • Restart:    $0 --restart"
  echo " • Live Logs:  $0 --logs"
  echo "=========================================================="
}

usage() {
  cat <<EOF
Usage: sudo $0 [OPTIONS]

All-in-one standalone VPS bootstrap & manager for OpenSpeedTest.

Setup Options:
  -d, --domain <domain>     Domain name for SSL reverse proxy (e.g. speed.example.com)
  -e, --email <email>       Email address for Let's Encrypt notifications
  -p, --port <port>         Internal Docker host port (default: 3003)
  -t, --title <title>       Speed test interface title (default: "VPS Speed Test")
      --ip-only             Skip domain/SSL and serve directly on http://<server-ip>
  -y, --non-interactive     Run non-interactively using defaults or passed flags

Management Commands (no sudo required):
  -s, --status              Show current status, URLs, domain, IP & SSL validity
      --start               Start / unpause the OpenSpeedTest container
      --stop                Stop the OpenSpeedTest container (frees all CPU & RAM)
      --restart             Restart the OpenSpeedTest container
      --logs                Stream live container logs
  -h, --help                Show this help message

Examples:
  sudo $0 -d speed.example.com -e admin@example.com
  sudo $0 --ip-only
  $0 --status
  $0 --stop
  $0 --start
EOF
  exit 0
}

# ------------------------------------------------------------------------------
# Fast Handling for Non-Root Lifecycle Commands
# ------------------------------------------------------------------------------
for arg in "$@"; do
  case "$arg" in
    -s|--status)
      show_status
      exit 0
      ;;
    --start)
      if ! docker ps -a --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"; then
        echo "❌ Container '${CONTAINER_NAME}' not found. Run setup first."
        exit 1
      fi
      echo "▶️ Starting ${CONTAINER_NAME} container..."
      docker start "$CONTAINER_NAME"
      echo "✅ Container is running."
      exit 0
      ;;
    --stop)
      if ! docker ps -a --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"; then
        echo "❌ Container '${CONTAINER_NAME}' not found. Run setup first."
        exit 1
      fi
      echo "⏹️ Stopping ${CONTAINER_NAME} container..."
      docker stop "$CONTAINER_NAME"
      echo "✅ Container stopped. (0% CPU, 0 MB RAM used)"
      exit 0
      ;;
    --restart)
      if ! docker ps -a --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"; then
        echo "❌ Container '${CONTAINER_NAME}' not found. Run setup first."
        exit 1
      fi
      echo "🔄 Restarting ${CONTAINER_NAME} container..."
      docker restart "$CONTAINER_NAME"
      echo "✅ Container restarted."
      exit 0
      ;;
    --logs)
      exec docker logs -f "$CONTAINER_NAME"
      ;;
    -h|--help)
      usage
      exit 0
      ;;
  esac
done

# ------------------------------------------------------------------------------
# Root Verification for Installation
# ------------------------------------------------------------------------------
if [ "$EUID" -ne 0 ]; then
  echo "❌ Error: Installation and server setup must be run with sudo or as root:"
  echo "   sudo $0"
  echo ""
  echo "👉 Tip: To check status or manage the container without sudo, run:"
  echo "   $0 --status"
  echo "   $0 --start / --stop / --restart / --logs"
  exit 1
fi

CURRENT_USER="${SUDO_USER:-$USER}"
DOMAIN=""
EMAIL=""
CONTAINER_PORT="$DEFAULT_PORT"
TITLE="$DEFAULT_TITLE"
IP_ONLY=false
NON_INTERACTIVE=false

# Parse installation flags
while [[ $# -gt 0 ]]; do
  case "$1" in
    -d|--domain)
      [[ -z "${2:-}" ]] && { echo "Error: $1 requires a value"; usage; }
      DOMAIN="$2"
      shift 2
      ;;
    -e|--email)
      [[ -z "${2:-}" ]] && { echo "Error: $1 requires a value"; usage; }
      EMAIL="$2"
      shift 2
      ;;
    -p|--port)
      [[ -z "${2:-}" ]] && { echo "Error: $1 requires a value"; usage; }
      CONTAINER_PORT="$2"
      shift 2
      ;;
    -t|--title)
      [[ -z "${2:-}" ]] && { echo "Error: $1 requires a value"; usage; }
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
SERVER_IP=$(curl -s4 --connect-timeout 3 https://api.ipify.org 2>/dev/null || \
            curl -s4 --connect-timeout 3 https://ifconfig.me 2>/dev/null || \
            hostname -I 2>/dev/null | awk '{print $1}' || echo "your-server-ip")

# Interactive questionnaire if flags are omitted and terminal is interactive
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
echo "👤 User:           ${CURRENT_USER}"
echo "🖥️ Server IP:      ${SERVER_IP}"
if [ "$IP_ONLY" = true ] || [ -z "$DOMAIN" ]; then
  echo "🌐 Mode:           Direct IP (http://${SERVER_IP})"
else
  echo "🌐 Mode:           Domain with SSL (https://${DOMAIN})"
  if [ -n "$EMAIL" ]; then
    echo "📧 SSL Email:      ${EMAIL}"
  fi
fi
echo "🔌 Internal Port:  ${CONTAINER_PORT}"
echo "📁 Install Path:   ${INSTALL_DIR}"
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

echo "y" | ufw enable
ufw status verbose | grep -E '22|80|443' || true

# ------------------------------------------------------------------------------
# 3. Configure & Harden Fail2ban
# ------------------------------------------------------------------------------
echo ""
echo "🔒 [3/7] Hardening Fail2ban against SSH brute-force attacks..."
cat <<'EOF' > /etc/fail2ban/jail.local
[DEFAULT]
bantime = 1d
findtime = 10m
maxretry = 3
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
# 4. Install Docker Engine & Docker Compose Plugin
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

# Remove default Nginx site to prevent port 80 conflicts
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
    container_name: ${CONTAINER_NAME}
    restart: unless-stopped
    ports:
      - "127.0.0.1:${CONTAINER_PORT}:3000"
    environment:
      - TITLE=${TITLE}
EOF

cd "$INSTALL_DIR"
# Verify docker compose is available
if ! command -v docker >/dev/null 2>&1 || ! docker compose version >/dev/null 2>&1; then
  echo "❌ Docker or Docker Compose not available. Installation failed."
  exit 1
fi
docker compose up -d
echo "✅ OpenSpeedTest container running:"
docker ps --filter "name=${CONTAINER_NAME}" --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"

# ------------------------------------------------------------------------------
# 7. Configure Nginx Reverse Proxy (Throughput Optimized)
# ------------------------------------------------------------------------------
echo ""
echo "⚙️ [7/7] Configuring high-throughput Nginx reverse proxy..."

NGINX_CONF_AVAILABLE="/etc/nginx/sites-available/openspeedtest.conf"
NGINX_CONF_ENABLED="/etc/nginx/sites-enabled/openspeedtest.conf"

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
    echo "⚠️ Warning: Certbot failed to obtain SSL certificate for ${DOMAIN}."
    echo "👉 Make sure your DNS record points to ${SERVER_IP} and port 80 is reachable."
    echo "Falling back to HTTP on port 80."
  }

  CERT_PATH="/etc/letsencrypt/live/${DOMAIN}/fullchain.pem"
  KEY_PATH="/etc/letsencrypt/live/${DOMAIN}/privkey.pem"

  if [ -f "$CERT_PATH" ]; then
    # Full HTTPS with HTTP redirect
    cat <<EOF > "$NGINX_CONF_AVAILABLE"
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

    # Speedtest throughput optimizations
    client_max_body_size 0;
    gzip off;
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
    # HTTP fallback
    cat <<EOF > "$NGINX_CONF_AVAILABLE"
server {
    listen 80;
    server_name ${DOMAIN};

    client_max_body_size 0;
    gzip off;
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

else
  # Direct IP Mode
  cat <<EOF > "$NGINX_CONF_AVAILABLE"
server {
    listen 80 default_server;
    server_name _;

    client_max_body_size 0;
    gzip off;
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

ln -sf "$NGINX_CONF_AVAILABLE" "$NGINX_CONF_ENABLED"
nginx -t
systemctl reload nginx

# ------------------------------------------------------------------------------
# Final Output
# ------------------------------------------------------------------------------
echo ""
echo "=========================================================="
echo "🎉 OpenSpeedTest VPS Setup Completed Successfully!"
echo "=========================================================="
echo ""
if [ -n "$DOMAIN" ] && [ "$IP_ONLY" = false ]; then
  echo "🌐 Primary URL:    https://${DOMAIN}"
  echo "🔗 Direct IP URL:  http://${SERVER_IP}"
else
  echo "🌐 Primary URL:    http://${SERVER_IP}"
fi
echo ""
echo "🛡️ Security Summary:"
echo " - UFW:      Active (Ports 22, 80, 443 allowed)"
echo " - Fail2ban: Active (1-day ban on SSH brute-force after 3 retries)"
echo " - Docker:   Running container '${CONTAINER_NAME}' on 127.0.0.1:${CONTAINER_PORT}"
echo " - Nginx:    Active with zero-buffering speedtest optimization"
echo ""
echo "🛠️ Control Commands (run anytime without sudo):"
echo " • Status:   $0 --status"
echo " • Turn OFF: $0 --stop"
echo " • Turn ON:  $0 --start"
echo " • Restart:  $0 --restart"
echo " • Logs:     $0 --logs"
echo "=========================================================="
