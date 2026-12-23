# Cloudflare Setup & Configuration

Cloudflare acts as your CDN edge, DDoS shield, and SSL terminator. This guide details how to configure Cloudflare to work seamlessly with the Nginx + Docker architecture.

---

## 1. DNS Configuration

1. Log into your Cloudflare dashboard.
2. Navigate to **DNS → Records → Add record**:

| Field | Value | Notes |
|---|---|---|
| Type | `A` | IPv4 address |
| Name | `your-subdomain` (or `@`) | e.g. `docs` or `api` |
| IPv4 address | Your VPS Public IP | |
| Proxy status | **Proxied** (Orange Cloud ☁️) | Required to mask origin IP |
| TTL | Auto | |

> **Warning:** DNS-only (Grey cloud) directly exposes your server's public IP address. Always keep it **Proxied**.

---

## 2. SSL / TLS Encryption Mode

Go to **SSL/TLS → Overview** and select **Full** (or **Full (Strict)**).

| Mode | Behavior | Verdict |
|---|---|---|
| Off | No encryption at all | ❌ Never use |
| Flexible | Cloudflare talks HTTP to Origin (:80) | ❌ **Avoid** (hits Varnish or causes redirect loops) |
| **Full** | Cloudflare talks HTTPS to Origin (:443) | ✅ **Recommended** |
| **Full (Strict)** | Validates origin certificate | ✅ Works when Let's Encrypt is active |

> **Why Flexible causes Error 521:** Flexible mode sends plain HTTP traffic to port 80. If port 80 is occupied by Varnish or redirects to HTTPS, Cloudflare encounters a redirect loop or dropped connection.

---

## 3. Cache-Control Optimization

By default, Next.js sets `Cache-Control: private, no-store, max-age=0`. Cloudflare treats this as dynamic content and does not cache it.

To enable CDN edge caching, configure response headers in `next.config.mjs`:

```javascript
async headers() {
  return [
    {
      // Cache static content and docs pages at edge for 1 hour
      source: '/(docs|guides|api-docs)(.*)',
      headers: [
        {
          key: 'Cache-Control',
          value: 'public, s-maxage=3600, stale-while-revalidate=86400',
        },
      ],
    },
    {
      // Never cache dynamic search APIs
      source: '/api/search(.*)',
      headers: [
        { key: 'Cache-Control', value: 'no-store' },
      ],
    },
    {
      // Immutable caching for hashed JS/CSS assets
      source: '/_next/static/(.*)',
      headers: [
        {
          key: 'Cache-Control',
          value: 'public, max-age=31536000, immutable',
        },
      ],
    },
  ];
}
```

---

## 4. Purging Edge Cache

When you push new content and want Cloudflare to update immediately:

1. **Via Dashboard:** Go to **Caching → Configuration → Purge Cache → Purge Everything**.
2. **Via API:**
   ```bash
   curl -X POST "https://api.cloudflare.com/client/v4/zones/{ZONE_ID}/purge_cache" \
     -H "Authorization: Bearer {API_TOKEN}" \
     -H "Content-Type: application/json" \
     --data '{"purge_everything":true}'
   ```

---

## 5. Recommended Security Settings

- **Always Use HTTPS:** Enabled
- **Minimum TLS Version:** TLS 1.2
- **Automatic HTTPS Rewrites:** Enabled
- **Bot Fight Mode:** Enabled
- **HSTS (HTTP Strict Transport Security):** Enabled (max-age 6 months)

---

## 6. Cloudflare Tunnel (Zero Trust) — No Open Origin Ports

If you want **no public inbound ports on the VPS at all**, use Cloudflare Tunnel instead of an `A` record + port 443. The bootstrap script `scripts/init-tunnel-server.sh` automates this entire section (plus Tailscale-only admin access and UFW).

### 1. Create the Tunnel
1. Go to **Zero Trust → Networks → Tunnels → Create a tunnel**.
2. Choose **Cloudflared** and name it (e.g. `vps-origin`).
3. Copy the tunnel **token** (the `eyJhIjoi...` string).

### 2. Install on the VPS
```bash
sudo ./scripts/init-tunnel-server.sh -k <tailscale-authkey> -t <tunnel-token>
```
This installs `cloudflared` and registers it as a systemd service using the token. No local ingress config file is needed — routes are managed remotely.

### 3. Add a Public Hostname
In **Zero Trust → Networks → Tunnels → your tunnel → Public Hostname → Add**:
- **Hostname:** `app.example.com`
- **Service:** `HTTP` → `127.0.0.1:8080`

On the VPS, create the matching Nginx loopback route:
```bash
sudo ./scripts/new-site-tunnel.sh -d app.example.com -p 3001
```

### Tunnel Notes
- **DNS:** Cloudflare automatically creates the proxied `CNAME` record for tunnel hostnames (`<tunnel-id>.cfargotunnel.com`). Do not point them to the VPS IP.
- **SSL/TLS:** No Certbot/Let's Encrypt needed. Cloudflare terminates TLS at the edge; `cloudflared` connects outbound only.
- **Docker ports:** Bind published ports to `127.0.0.1` (e.g. `"127.0.0.1:3001:3000"`). Docker's iptables rules bypass UFW, so non-loopback bindings would be publicly reachable.
- **Admin access:** Use Tailscale for SSH and internal dashboards; UFW only allows the `tailscale0` interface.
