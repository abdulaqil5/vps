#!/usr/bin/env bash
# ==============================================================================
# Script: speedtest-info.sh
# Description: Displays status, domain, direct IP, SSL, and URLs for OpenSpeedTest.
# Usage:
#   ./scripts/speedtest-info.sh
# ==============================================================================

set -u

echo "=========================================================="
echo "⚡ OpenSpeedTest Instance Status & Details"
echo "=========================================================="

# 1. Detect Public IP
SERVER_IP=$(curl -s4 --connect-timeout 3 https://api.ipify.org 2>/dev/null || \
            curl -s4 --connect-timeout 3 https://ifconfig.me 2>/dev/null || \
            hostname -I 2>/dev/null | awk '{print $1}' || echo "Unknown")

# 2. Check Docker Container
CONTAINER_NAME="openspeedtest"
if command -v docker >/dev/null 2>&1; then
  CONTAINER_STATUS=$(docker inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || echo "not_found")
  
  if [ "$CONTAINER_STATUS" = "running" ]; then
    UPTIME=$(docker ps --filter "name=${CONTAINER_NAME}" --format "{{.Status}}")
    PORTS=$(docker port "$CONTAINER_NAME" 3000 2>/dev/null || echo "127.0.0.1:3003")
    echo "🐳 Docker Container:  🟢 RUNNING (${UPTIME})"
    echo "🔌 Internal Port:     ${PORTS}"
  elif [ "$CONTAINER_STATUS" = "exited" ] || [ "$CONTAINER_STATUS" = "paused" ]; then
    echo "🐳 Docker Container:  🔴 STOPPED (Status: ${CONTAINER_STATUS})"
  else
    echo "🐳 Docker Container:  ⚪ NOT FOUND (Container '${CONTAINER_NAME}' does not exist)"
  fi
else
  echo "🐳 Docker Engine:     ❌ NOT INSTALLED"
fi

# 3. Check Nginx & Configured Domain
NGINX_CONF="/etc/nginx/sites-enabled/openspeedtest.conf"
DOMAIN=""
SSL_STATUS="None"

if [ -f "$NGINX_CONF" ]; then
  # Extract domain from server_name line (excluding default catch-all '_')
  DOMAIN=$(grep -E '^\s*server_name' "$NGINX_CONF" | awk '{for(i=2;i<=NF;i++) if($i != "_" && $i !~ /;$/) {gsub(";", "", $i); print $i; exit}}' || true)
  if [ -z "$DOMAIN" ]; then
    # In case the line has a trailing semicolon on the domain name
    DOMAIN=$(grep -E '^\s*server_name' "$NGINX_CONF" | head -n 1 | awk '{print $2}' | tr -d ';')
  fi

  # Check SSL Cert Expiry if certbot cert exists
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
echo " 🖥️ Server Public IP:  ${SERVER_IP}"
echo " 🌐 Direct IP Link:     http://${SERVER_IP}"

if [ -n "$DOMAIN" ] && [ "$DOMAIN" != "_" ]; then
  echo " 🔒 Domain Link:        https://${DOMAIN}"
  echo " 🔐 SSL Status:         ${SSL_STATUS}"
fi

# 5. Check Fail2ban
echo ""
echo "🛡️ Security Status:"
if command -v fail2ban-client >/dev/null 2>&1; then
  if systemctl is-active --quiet fail2ban 2>/dev/null; then
    BANNED_COUNT=$(fail2ban-client status sshd 2>/dev/null | grep "Currently banned:" | awk '{print $NF}' || echo "N/A (run with sudo)")
    echo " 🔒 Fail2ban (SSHD):    🟢 ACTIVE (Currently banned: ${BANNED_COUNT})"
  else
    echo " 🔒 Fail2ban:           🔴 INACTIVE"
  fi
else
  echo " 🔒 Fail2ban:           ⚪ NOT INSTALLED"
fi

echo ""
echo "🛠️ Quick Commands:"
echo " • Turn OFF:   docker stop ${CONTAINER_NAME}"
echo " • Turn ON:    docker start ${CONTAINER_NAME}"
echo " • Restart:    docker restart ${CONTAINER_NAME}"
echo " • View Logs:  docker logs -f ${CONTAINER_NAME}"
echo "=========================================================="
