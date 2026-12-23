#!/usr/bin/env bash
# ==============================================================================
# Script: new-site-tunnel.sh
# Description: Provisions an Nginx site for the Tailscale + Cloudflare Tunnel
#              architecture. Nginx listens ONLY on 127.0.0.1:8080 (loopback);
#              cloudflared publishes it to the internet via the tunnel.
#
# Usage:
#   sudo ./scripts/new-site-tunnel.sh -d app.example.com -p 3001
#
# After running this script, add a Public Hostname in Cloudflare Zero Trust:
#   Zero Trust → Networks → Tunnels → <your tunnel> → Public Hostname → Add
#   Hostname: app.example.com   Service: HTTP → 127.0.0.1:8080
# ==============================================================================

set -euo pipefail

if [ "$EUID" -ne 0 ]; then
  echo "❌ Please run this script with sudo: sudo $0 -d <domain> -p <port>"
  exit 1
fi

DOMAIN=""
PORT=""

usage() {
  cat <<EOF
Usage: sudo $0 -d <domain> -p <container_port>

Provisions a loopback-only Nginx vhost (127.0.0.1:8080) that proxies to your
Docker container. Expose it publicly through a Cloudflare Tunnel Public
Hostname pointing to http://127.0.0.1:8080.

Options:
  -d, --domain   Public hostname (e.g. app.example.com)
  -p, --port     Host port mapped to your Docker container (e.g. 3001)
  -h, --help     Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -d|--domain)
      [[ -z "${2:-}" ]] && { echo "Error: $1 requires a value"; usage; exit 1; }
      DOMAIN="$2"
      shift 2
      ;;
    -p|--port)
      [[ -z "${2:-}" ]] && { echo "Error: $1 requires a value"; usage; exit 1; }
      PORT="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1"
      usage
      exit 1
      ;;
  esac
done

if [ -z "$DOMAIN" ] || [ -z "$PORT" ]; then
  echo "❌ Error: Both --domain and --port are required."
  usage
  exit 1
fi

if ! [[ "$PORT" =~ ^[0-9]+$ ]] || [ "$PORT" -lt 1 ] || [ "$PORT" -gt 65535 ]; then
  echo "❌ Error: --port must be a valid TCP port number (got: $PORT)."
  exit 1
fi

if ! command -v nginx >/dev/null 2>&1; then
  echo "❌ Nginx is not installed. Run './scripts/init-tunnel-server.sh' first."
  exit 1
fi

# Warn if the target app port is bound on a non-loopback address. Docker
# publishes ports outside UFW, so containers must bind to 127.0.0.1 in tunnel
# mode.
if command -v ss >/dev/null 2>&1; then
  NON_LOOPBACK="$(ss -tln 2>/dev/null | awk -v p=":${PORT}" 'NR>1 && $4 ~ p"$" && $4 !~ /^(127\.0\.0\.1|\[::1\]):/' || true)"
  if [ -n "$NON_LOOPBACK" ]; then
    echo "⚠️  Warning: port ${PORT} appears bound on a non-loopback address:"
    echo "$NON_LOOPBACK"
    echo "   Bind Docker ports to 127.0.0.1 (e.g. \"127.0.0.1:${PORT}:3000\") so"
    echo "   containers cannot bypass the firewall and the tunnel."
  fi
fi

CONF_NAME="tunnel-${DOMAIN}"
NGINX_CONF_AVAILABLE="/etc/nginx/sites-available/${CONF_NAME}"
NGINX_CONF_ENABLED="/etc/nginx/sites-enabled/${CONF_NAME}"

echo "=========================================================="
echo "🌐 Provisioning tunnel Nginx route for: ${DOMAIN}"
echo "🔌 Target container host port:         ${PORT}"
echo "📡 Listener:                           127.0.0.1:8080 (loopback only)"
echo "=========================================================="

echo "📝 Creating Nginx configuration at: ${NGINX_CONF_AVAILABLE}"
cat <<EOF > "$NGINX_CONF_AVAILABLE"
# ==============================================================================
# Tunnel-managed Nginx config for ${DOMAIN}
# Listens on loopback only; all public traffic arrives via cloudflared.
# Generated on: $(date)
# ==============================================================================
server {
    listen 127.0.0.1:8080;
    server_name ${DOMAIN};

    client_max_body_size 0;

    location / {
        proxy_pass http://127.0.0.1:${PORT};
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

echo "🔗 Enabling site symlink..."
ln -sf "$NGINX_CONF_AVAILABLE" "$NGINX_CONF_ENABLED"

echo "🧪 Testing Nginx configuration..."
nginx -t

echo "🔄 Reloading Nginx..."
systemctl reload nginx

echo "=========================================================="
echo "🎉 Nginx route created for https://${DOMAIN}"
echo ""
echo "Next step — Cloudflare Zero Trust dashboard:"
echo "  1. Networks → Tunnels → your tunnel → Public Hostname → Add"
echo "  2. Domain / Hostname : ${DOMAIN}"
echo "  3. Service           : HTTP → 127.0.0.1:8080"
echo "     (or HTTP → 127.0.0.1:${PORT} to skip Nginx for this app)"
echo ""
echo "Security reminders:"
echo "  • Bind your Docker port to loopback: \"127.0.0.1:${PORT}:<container_port>\""
echo "  • Do NOT open 80/443/8080 in UFW; cloudflared connects outbound only."
echo "=========================================================="
