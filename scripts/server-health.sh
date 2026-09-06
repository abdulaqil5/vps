#!/usr/bin/env bash
# ==============================================================================
# Script: server-health.sh
# Description: Quick diagnostic check for server resources, ports, and services.
# Usage:
#   ./scripts/server-health.sh
# ==============================================================================

set -u

echo "=========================================================="
echo "🩺 VPS System Health & Diagnostics"
echo "⏰ Date: $(date)"
echo "🖥️ Hostname: $(hostname)"
echo "=========================================================="

echo ""
echo "📈 1. System Load & Uptime:"
uptime

echo ""
echo "💾 2. Memory Usage:"
free -h

echo ""
echo "💽 3. Disk Space Usage:"
df -h /

echo ""
echo "⚙️ 4. Core Services Status:"
SERVICES=("nginx" "docker" "varnish" "fail2ban" "ufw")
for s in "${SERVICES[@]}"; do
  if systemctl is-active --quiet "$s" 2>/dev/null; then
    echo "  ✅ $s: ACTIVE"
  elif systemctl list-unit-files | grep -q "^${s}.service"; then
    echo "  ❌ $s: INACTIVE"
  else
    echo "  ⚪ $s: NOT INSTALLED"
  fi
done

echo ""
echo "🔌 5. Active Listening Ports (TCP):"
if command -v ss >/dev/null 2>&1; then
  sudo ss -tlnp | grep -E 'LISTEN' | awk '{print $4, $6}' | column -t || ss -tlnp
else
  netstat -tulpn | grep LISTEN
fi

echo ""
echo "🐳 6. Running Docker Containers:"
if command -v docker >/dev/null 2>&1; then
  docker ps --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"
else
  echo "Docker is not installed."
fi

echo ""
echo "=========================================================="
echo "🎯 Diagnostics completed."
echo "=========================================================="
