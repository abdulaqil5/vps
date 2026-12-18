#!/usr/bin/env bash
# ==============================================================================
# Script: install-openspeedtest.sh
# Description: Installs and runs OpenSpeedTest in Docker with optional Nginx SSL reverse proxy.
# Usage:
#   ./scripts/install-openspeedtest.sh [-p <host_port>] [-d <domain>] [-e <email>]
# Examples:
#   # Run locally on port 3003
#   ./scripts/install-openspeedtest.sh
#
#   # Run with domain and SSL
#   sudo ./scripts/install-openspeedtest.sh -d speed.example.com -p 3003 -e admin@example.com
# ==============================================================================

set -euo pipefail

PORT=3003
DOMAIN=""
EMAIL=""
INSTALL_DIR="${HOME}/openspeedtest"

usage() {
  echo "Usage: $0 [-p <host_port>] [-d <domain>] [-e <email>] [--dir <path>]"
  echo ""
  echo "Options:"
  echo "  -p, --port     Host port to expose OpenSpeedTest (default: 3003)"
  echo "  -d, --domain   Optional domain name for Nginx SSL reverse proxy"
  echo "  -e, --email    Email for Let's Encrypt SSL certificate (optional)"
  echo "      --dir      Directory to install docker-compose.yml (default: ~/openspeedtest)"
  echo "  -h, --help     Show this help message"
  exit 1
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -p|--port)
      [[ -z "${2:-}" ]] && { echo "Error: $1 requires a value"; usage; }
      PORT="$2"
      shift 2
      ;;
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
    --dir)
      [[ -z "${2:-}" ]] && { echo "Error: $1 requires a value"; usage; }
      INSTALL_DIR="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1"
      usage
      ;;
  esac
done

# Check Docker is available
if ! command -v docker >/dev/null 2>&1; then
  echo "❌ Docker is not installed. Please run './scripts/init-server.sh' first."
  exit 1
fi

echo "=========================================================="
echo "⚡ Setting up OpenSpeedTest"
echo "📁 Install directory: ${INSTALL_DIR}"
echo "🔌 Host port:         ${PORT}"
if [ -n "$DOMAIN" ]; then
  echo "🌐 Domain:            https://${DOMAIN}"
fi
echo "=========================================================="

mkdir -p "$INSTALL_DIR"
cd "$INSTALL_DIR"

# 1. Create docker-compose.yml
cat <<EOF > docker-compose.yml
services:
  openspeedtest:
    image: openspeedtest/latest:latest
    container_name: openspeedtest
    restart: unless-stopped
    ports:
      - "${PORT}:3000"
    environment:
      - TITLE=VPS Speed Test
EOF

# 2. Pull image and start container
echo "🐳 Pulling and starting OpenSpeedTest container..."
# Ensure docker compose is available
if ! command -v docker >/dev/null 2>&1 || ! docker compose version >/dev/null 2>&1; then
  echo "❌ Docker or Docker Compose not available. Please run './scripts/init-server.sh' first."
  exit 1
fi
docker compose up -d

# 3. Configure Nginx and SSL if domain is provided
if [ -n "$DOMAIN" ]; then
  if [ "$EUID" -ne 0 ]; then
    echo "⚠️ Sudo privileges required to configure Nginx. Please run with sudo to setup domain."
    exit 1
  fi

  echo "🔐 Obtaining SSL Certificate for ${DOMAIN}..."
  CERTBOT_FLAGS=(certonly --nginx -d "$DOMAIN" --agree-tos --non-interactive)
  if [ -n "$EMAIL" ]; then
    CERTBOT_FLAGS+=(-m "$EMAIL")
  else
    CERTBOT_FLAGS+=(--register-unsafely-without-email)
  fi

  certbot "${CERTBOT_FLAGS[@]}" || {
    echo "❌ Certbot failed to obtain certificate. Check Cloudflare DNS and ensure port 80 is reachable."
    exit 1
  }

  NGINX_CONF_AVAILABLE="/etc/nginx/sites-available/${DOMAIN}"
  NGINX_CONF_ENABLED="/etc/nginx/sites-enabled/${DOMAIN}"

  echo "📝 Creating Nginx reverse proxy configuration for speed test..."
  cat <<EOF > "$NGINX_CONF_AVAILABLE"
# ── Backend block (port 8080) ─────────────────────────────────────────────────
server {
    listen 8080;
    server_name ${DOMAIN};

    set_real_ip_from 127.0.0.1;
    real_ip_header X-Forwarded-For;
    real_ip_recursive on;

    if (\$http_x_forwarded_proto != 'https') {
        return 301 https://\$host\$request_uri;
    }

    # Speed test throughput optimizations: unlimited body size & disable buffering
    client_max_body_size 0;
    proxy_buffering off;
    proxy_request_buffering off;
    proxy_read_timeout 300s;
    proxy_send_timeout 300s;

    location / {
        proxy_pass http://127.0.0.1:${PORT};
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection 'upgrade';
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$http_x_forwarded_proto;
    }
}

# ── HTTPS Frontend (port 443) ─────────────────────────────────────────────────
server {
    listen 443 ssl;
    server_name ${DOMAIN};

    ssl_certificate /etc/letsencrypt/live/${DOMAIN}/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/${DOMAIN}/privkey.pem;
    include /etc/letsencrypt/options-ssl-nginx.conf;
    ssl_dhparam /etc/letsencrypt/ssl-dhparams.pem;

    client_max_body_size 0;
    proxy_buffering off;
    proxy_request_buffering off;
    proxy_read_timeout 300s;
    proxy_send_timeout 300s;

    location / {
        proxy_pass http://127.0.0.1:8080;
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

  ln -sf "$NGINX_CONF_AVAILABLE" "$NGINX_CONF_ENABLED"
  nginx -t
  systemctl reload nginx
fi

echo "=========================================================="
echo "🎉 OpenSpeedTest is up and running!"
if [ -n "$DOMAIN" ]; then
  echo "🌐 Live URL: https://${DOMAIN}"
else
  echo "🌐 Local Access: http://<server-ip>:${PORT} (or via SSH tunnel)"
fi
echo ""
echo "💡 Tip for Speed Testing behind Cloudflare:"
echo "   For true 1Gbps+ network benchmarks, set your DNS record in Cloudflare"
echo "   to 'DNS Only' (Grey Cloud ☁️) to bypass CDN packet throttling."
echo "=========================================================="
