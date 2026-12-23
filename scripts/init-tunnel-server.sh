#!/usr/bin/env bash
# ==============================================================================
# Script: init-tunnel-server.sh
# Description: One-command bootstrap for a hardened Ubuntu 22.04+ VPS with
#              ZERO public inbound ports:
#   • Admin access : Tailscale only (SSH over tailnet; no public port 22)
#   • Public apps  : Cloudflare Tunnel (cloudflared) → Nginx 127.0.0.1:8080
#   • Firewall     : UFW default deny incoming; allows only the tailscale0 NIC
#
# Prerequisites:
#   - Tailscale auth key      : https://login.tailscale.com/admin/settings/keys
#   - Cloudflare Tunnel token : https://one.dash.cloudflare.com/ → Networks → Tunnels
#
# Usage:
#   sudo ./scripts/init-tunnel-server.sh -k tskey-auth-xxx -t eyJhIjoi...
#   sudo TS_AUTHKEY=... CF_TUNNEL_TOKEN=... ./scripts/init-tunnel-server.sh -y
# ==============================================================================

set -euo pipefail

TS_AUTHKEY="${TS_AUTHKEY:-}"
CF_TUNNEL_TOKEN="${CF_TUNNEL_TOKEN:-}"
TS_HOSTNAME="${TS_HOSTNAME:-$(hostname)}"
NON_INTERACTIVE=false

usage() {
  cat <<EOF
Usage: sudo $0 [-k <tailscale-authkey>] [-t <cloudflare-tunnel-token>] [-n <hostname>] [-y]

Required (flags or environment variables):
  -k, --ts-authkey <key>       Tailscale auth key (env: TS_AUTHKEY)
  -t, --tunnel-token <token>   Cloudflare Tunnel token (env: CF_TUNNEL_TOKEN)

Optional:
  -n, --hostname <name>        Hostname advertised in Tailscale (default: system hostname)
  -y, --non-interactive        Do not prompt; fail if required values are missing
  -h, --help                   Show this help message

Where to get credentials:
  Tailscale auth key      : https://login.tailscale.com/admin/settings/keys
  Cloudflare Tunnel token : Zero Trust → Networks → Tunnels → Create tunnel → token

Example:
  sudo $0 -k tskey-auth-xxxxxxxx -t eyJhIjoi...
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -k|--ts-authkey)
      [[ -z "${2:-}" ]] && { echo "Error: $1 requires a value"; usage; exit 1; }
      TS_AUTHKEY="$2"
      shift 2
      ;;
    -t|--tunnel-token)
      [[ -z "${2:-}" ]] && { echo "Error: $1 requires a value"; usage; exit 1; }
      CF_TUNNEL_TOKEN="$2"
      shift 2
      ;;
    -n|--hostname)
      [[ -z "${2:-}" ]] && { echo "Error: $1 requires a value"; usage; exit 1; }
      TS_HOSTNAME="$2"
      shift 2
      ;;
    -y|--non-interactive)
      NON_INTERACTIVE=true
      shift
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

if [ "$EUID" -ne 0 ]; then
  echo "❌ Please run this script with sudo: sudo $0"
  exit 1
fi

if ! command -v apt-get >/dev/null 2>&1; then
  echo "❌ This script requires an apt-based distribution (Ubuntu/Debian)."
  exit 1
fi

CURRENT_USER="${SUDO_USER:-$USER}"

# Prompt for missing credentials when interactive
if [ -z "$TS_AUTHKEY" ] && [ "$NON_INTERACTIVE" = false ] && [ -t 0 ]; then
  read -rp "🔑 Tailscale auth key (tskey-auth-...): " TS_AUTHKEY
fi
if [ -z "$CF_TUNNEL_TOKEN" ] && [ "$NON_INTERACTIVE" = false ] && [ -t 0 ]; then
  read -rsp "🔑 Cloudflare Tunnel token: " CF_TUNNEL_TOKEN
  echo ""
fi

if [ -z "$TS_AUTHKEY" ] || [ -z "$CF_TUNNEL_TOKEN" ]; then
  echo "❌ Both a Tailscale auth key and a Cloudflare Tunnel token are required."
  echo "   Tailscale  : https://login.tailscale.com/admin/settings/keys"
  echo "   Cloudflare : Zero Trust → Networks → Tunnels → Create tunnel (token)"
  exit 1
fi

echo "=========================================================="
echo "🔒 Starting Hardened VPS Provisioning (Tailscale + Tunnel)"
echo "=========================================================="
echo "👤 User:             ${CURRENT_USER}"
echo "🏷️ Tailscale host:   ${TS_HOSTNAME}"
echo "🌐 Public ports:     NONE (Cloudflare Tunnel outbound only)"
echo "🔐 Admin access:     Tailscale tailnet only"
echo "=========================================================="

# ------------------------------------------------------------------------------
# 1. Update packages & install base dependencies
# ------------------------------------------------------------------------------
echo ""
echo "📦 [1/7] Updating system and installing base dependencies..."
export DEBIAN_FRONTEND=noninteractive
apt update && apt upgrade -y
apt install -y \
  ca-certificates \
  curl \
  git \
  gnupg \
  ufw \
  fail2ban

# ------------------------------------------------------------------------------
# 2. Install Docker Engine & Docker Compose plugin
# ------------------------------------------------------------------------------
echo ""
echo "🐳 [2/7] Installing official Docker Engine & Docker Compose plugin..."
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
  echo "👤 Adding ${CURRENT_USER} to the docker group..."
  usermod -aG docker "$CURRENT_USER" || true
fi

systemctl enable docker
systemctl start docker

# ------------------------------------------------------------------------------
# 3. Install & connect Tailscale (SSH over Tailscale)
# ------------------------------------------------------------------------------
echo ""
echo "🔐 [3/7] Installing Tailscale..."
if ! command -v tailscale >/dev/null 2>&1; then
  CODENAME="$(. /etc/os-release && echo "$VERSION_CODENAME")"
  install -m 0755 -d /usr/share/keyrings
  curl -fsSL "https://pkgs.tailscale.com/stable/ubuntu/${CODENAME}.noarmor.gpg" \
    | tee /usr/share/keyrings/tailscale-archive-keyring.gpg > /dev/null
  curl -fsSL "https://pkgs.tailscale.com/stable/ubuntu/${CODENAME}.tailscale-keyring.list" \
    | tee /etc/apt/sources.list.d/tailscale.list > /dev/null
  apt update
  apt install -y tailscale
fi

systemctl enable tailscaled
systemctl start tailscaled

if [ -n "$(tailscale ip -4 2>/dev/null || true)" ]; then
  echo "✅ Tailscale is already connected: $(tailscale ip -4 | head -n 1)"
else
  echo "🚀 Connecting to Tailscale tailnet as '${TS_HOSTNAME}'..."
  tailscale up --authkey="$TS_AUTHKEY" --hostname="$TS_HOSTNAME" --ssh
fi

# ------------------------------------------------------------------------------
# 4. Install cloudflared & register Cloudflare Tunnel service
# ------------------------------------------------------------------------------
echo ""
echo "☁️ [4/7] Installing cloudflared..."
if ! command -v cloudflared >/dev/null 2>&1; then
  install -m 0755 -d /usr/share/keyrings
  curl -fsSL https://pkg.cloudflare.com/cloudflare-public-v2.gpg \
    | tee /usr/share/keyrings/cloudflare-public-v2.gpg > /dev/null
  echo "deb [signed-by=/usr/share/keyrings/cloudflare-public-v2.gpg] https://pkg.cloudflare.com/cloudflared any main" \
    | tee /etc/apt/sources.list.d/cloudflared.list > /dev/null
  apt update
  apt install -y cloudflared
fi

echo "🚇 Installing Cloudflare Tunnel service..."
if systemctl list-unit-files 2>/dev/null | grep -q '^cloudflared\.service'; then
  if grep -qsF -- "$CF_TUNNEL_TOKEN" /etc/systemd/system/cloudflared.service /lib/systemd/system/cloudflared.service; then
    echo "✅ cloudflared service already configured with the provided token."
    systemctl enable cloudflared
    systemctl restart cloudflared
  else
    echo "♻️ Updating cloudflared service with the provided token..."
    cloudflared service uninstall >/dev/null 2>&1 || true
    cloudflared service install "$CF_TUNNEL_TOKEN"
    systemctl enable cloudflared
    systemctl restart cloudflared
  fi
else
  cloudflared service install "$CF_TUNNEL_TOKEN"
  systemctl enable cloudflared
  systemctl restart cloudflared
fi

# ------------------------------------------------------------------------------
# 5. Install Nginx — loopback-only origin for Cloudflare Tunnel
# ------------------------------------------------------------------------------
echo ""
echo "🌐 [5/7] Installing Nginx (loopback-only origin)..."
apt install -y nginx

# Remove default public-facing site
rm -f /etc/nginx/sites-enabled/default

# Catch-all server on loopback only; rejects unknown Host headers.
cat <<'EOF' > /etc/nginx/sites-available/000-tunnel-default
# Catch-all for the Cloudflare Tunnel origin (loopback only).
server {
    listen 127.0.0.1:8080 default_server;
    server_name _;
    return 404;
}
EOF
ln -sf /etc/nginx/sites-available/000-tunnel-default /etc/nginx/sites-enabled/000-tunnel-default

nginx -t
systemctl enable nginx
systemctl restart nginx

# ------------------------------------------------------------------------------
# 6. Configure UFW firewall — deny all public inbound; allow tailscale0 only
# ------------------------------------------------------------------------------
echo ""
echo "🛡️ [6/7] Configuring UFW firewall..."
echo "⚠️  Note: after UFW is enabled, public SSH is blocked."
echo "   Reconnect using your Tailscale IP (shown at the end of this script)."

ufw default deny incoming
ufw default allow outgoing
ufw allow in on tailscale0 comment 'Tailscale tailnet'
ufw allow in on tailscale0 to any port 22 proto tcp comment 'SSH over Tailscale'
ufw --force enable
ufw status verbose

# ------------------------------------------------------------------------------
# 7. Enable Fail2ban
# ------------------------------------------------------------------------------
echo ""
echo "🔒 [7/7] Enabling Fail2ban..."
systemctl enable fail2ban
systemctl restart fail2ban

# ------------------------------------------------------------------------------
# Summary
# ------------------------------------------------------------------------------
TAILSCALE_IP="$(tailscale ip -4 2>/dev/null | head -n 1 || true)"

echo ""
echo "=========================================================="
echo "✅ Hardened VPS provisioning completed!"
echo "=========================================================="
echo " - Tailscale:   ${TAILSCALE_IP:-not connected}"
echo " - cloudflared: $(systemctl is-active cloudflared 2>/dev/null || true)"
echo " - Nginx:       loopback only (127.0.0.1:8080)"
echo " - UFW:         deny incoming; allow only tailscale0"
echo " - Fail2ban:    $(systemctl is-active fail2ban 2>/dev/null || true)"
echo ""
echo "🔐 Management access (Tailscale only):"
echo "   ssh ${CURRENT_USER}@${TAILSCALE_IP:-<tailscale-ip>}"
echo "   tailscale ssh ${CURRENT_USER}@${TS_HOSTNAME}"
echo ""
echo "🌍 Publish public services (Cloudflare Tunnel):"
echo "   1. Zero Trust → Networks → Tunnels → your tunnel → Public Hostname → Add"
echo "   2. Point the hostname to Service: HTTP → 127.0.0.1:8080"
echo "   3. On this server, provision the matching Nginx route:"
echo "      sudo ./scripts/new-site-tunnel.sh -d app.example.com -p 3001"
echo ""
echo "⚠️  Docker note: bind app ports to 127.0.0.1, e.g. \"127.0.0.1:3001:3000\"."
echo "    Docker publishes ports independently of UFW; loopback binding keeps"
echo "    containers private so all public traffic must use the tunnel."
echo "=========================================================="
if [ "$CURRENT_USER" != "root" ]; then
  echo "⚠️  Log out and back in (or run 'newgrp docker') to use docker without sudo."
fi
