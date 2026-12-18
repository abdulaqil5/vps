#!/usr/bin/env bash
# ==============================================================================
# Script: new-site.sh
# Description: Automated Nginx site provisioning with Let's Encrypt SSL.
# Configures:
#   - Port 8080 backend (reverse proxy to Docker container port)
#   - Port 443 frontend (SSL termination, bypasses Varnish on port 80 by default)
# Usage:
#   sudo ./scripts/new-site.sh -d example.com -p 3001 [-e admin@example.com] [--varnish]
# ==============================================================================

set -euo pipefail

if [ "$EUID" -ne 0 ]; then
  echo "❌ Please run this script with sudo: sudo ./scripts/new-site.sh -d <domain> -p <port>"
  exit 1
fi

DOMAIN=""
PORT=""
EMAIL=""
USE_VARNISH=false

usage() {
  echo "Usage: sudo $0 -d <domain> -p <container_port> [-e <email>] [--varnish]"
  echo ""
  echo "Options:"
  echo "  -d, --domain       Fully qualified domain or subdomain (e.g. docs.example.com)"
  echo "  -p, --port         Host port mapped to your Docker container (e.g. 3001)"
  echo "  -e, --email        Email address for Let's Encrypt renewal notifications (optional)"
  echo "      --varnish      Route HTTPS port 443 to Varnish (:80) instead of bypassing it to :8080"
  echo "  -h, --help         Show this help message"
  exit 0
}

# Parse command line arguments
while [[ $# -gt 0 ]]; do
  case "$1" in
    -d|--domain)
      [[ -z "${2:-}" ]] && { echo "Error: $1 requires a value"; usage; }
      DOMAIN="$2"
      shift 2
      ;;
    -p|--port)
      [[ -z "${2:-}" ]] && { echo "Error: $1 requires a value"; usage; }
      PORT="$2"
      shift 2
      ;;
    -e|--email)
      [[ -z "${2:-}" ]] && { echo "Error: $1 requires a value"; usage; }
      EMAIL="$2"
      shift 2
      ;;
    --varnish)
      USE_VARNISH=true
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

if [ -z "$DOMAIN" ] || [ -z "$PORT" ]; then
  echo "❌ Error: Both --domain and --port are required."
  usage
fi

echo "=========================================================="
echo "🌐 Provisioning Nginx site for: ${DOMAIN}"
echo "🔌 Target Container Host Port:  ${PORT}"
if [ "$USE_VARNISH" = true ]; then
  echo "⚡ Varnish Caching:            ENABLED (:443 -> :80 -> :8080)"
else
  echo "⚡ Varnish Caching:            BYPASSED (:443 -> :8080 -> :${PORT})"
fi
echo "=========================================================="

# 1. Obtain Let's Encrypt SSL Certificate
echo "🔐 Requesting SSL Certificate from Let's Encrypt..."
CERTBOT_FLAGS=(certonly --nginx -d "$DOMAIN" --agree-tos --non-interactive)

if [ -n "$EMAIL" ]; then
  CERTBOT_FLAGS+=(-m "$EMAIL")
else
  CERTBOT_FLAGS+=(--register-unsafely-without-email)
fi

certbot "${CERTBOT_FLAGS[@]}" || {
  echo "❌ Certbot failed to obtain a certificate."
  echo "👉 Make sure Cloudflare DNS points '$DOMAIN' to this server and port 80 is accessible."
  exit 1
}

CERT_PATH="/etc/letsencrypt/live/${DOMAIN}/fullchain.pem"
KEY_PATH="/etc/letsencrypt/live/${DOMAIN}/privkey.pem"

if [ ! -f "$CERT_PATH" ]; then
  echo "❌ Certificate file not found at: $CERT_PATH"
  exit 1
fi

# 2. Determine Frontend Target (Varnish vs Nginx Backend)
if [ "$USE_VARNISH" = true ]; then
  FRONTEND_PROXY_PASS="http://127.0.0.1:80"
else
  FRONTEND_PROXY_PASS="http://127.0.0.1:8080"
fi

# 3. Generate Nginx Site Configuration
NGINX_CONF_AVAILABLE="/etc/nginx/sites-available/${DOMAIN}"
NGINX_CONF_ENABLED="/etc/nginx/sites-enabled/${DOMAIN}"

echo "📝 Creating Nginx configuration at: ${NGINX_CONF_AVAILABLE}"

cat <<EOF > "$NGINX_CONF_AVAILABLE"
# ==============================================================================
# Managed Nginx Configuration for ${DOMAIN}
# Generated on: $(date)
# ==============================================================================

# ── Backend block (port 8080) ─────────────────────────────────────────────────
# Receives traffic from port 443 (or Varnish) and proxies to Docker container
server {
    listen 8080;
    server_name ${DOMAIN};

    set_real_ip_from 127.0.0.1;
    real_ip_header X-Forwarded-For;
    real_ip_recursive on;

    # Enforce HTTPS
    if (\$http_x_forwarded_proto != 'https') {
        return 301 https://\$host\$request_uri;
    }

    location / {
        proxy_pass http://127.0.0.1:${PORT};
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection 'upgrade';
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$http_x_forwarded_proto;
        proxy_cache_bypass \$http_upgrade;
    }
}

# ── HTTPS Frontend (port 443) ─────────────────────────────────────────────────
# Terminates SSL and forwards traffic
server {
    listen 443 ssl;
    server_name ${DOMAIN};

    ssl_certificate ${CERT_PATH};
    ssl_certificate_key ${KEY_PATH};
    include /etc/letsencrypt/options-ssl-nginx.conf;
    ssl_dhparam /etc/letsencrypt/ssl-dhparams.pem;

    location / {
        proxy_pass ${FRONTEND_PROXY_PASS};
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection 'upgrade';
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto https;
        proxy_cache_bypass \$http_upgrade;
    }
}
EOF

# 4. Enable the Site
echo "🔗 Enabling site symlink..."
ln -sf "$NGINX_CONF_AVAILABLE" "$NGINX_CONF_ENABLED"

# 5. Test Config and Reload Nginx
echo "🧪 Testing Nginx configuration..."
nginx -t

echo "🔄 Gracefully reloading Nginx..."
systemctl reload nginx

echo "=========================================================="
echo "🎉 Successfully configured: https://${DOMAIN}"
echo "👉 Target: Docker container on host port ${PORT}"
echo ""
echo "Reminder for Cloudflare settings:"
echo " 1. SSL/TLS encryption mode -> Set to 'Full' (or Full Strict)"
echo " 2. DNS Record -> Type A pointing to server IP, Proxied (Orange cloud)"
echo "=========================================================="
