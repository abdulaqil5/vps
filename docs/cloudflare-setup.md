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
