# Using Varnish Cache with Docker Applications

By default on this server architecture, Docker applications bypass Varnish on port 80:
```
Cloudflare (:443) ──> Nginx :443 ──> Nginx :8080 ──> Docker :APP_PORT
```

If you wish to route traffic through Varnish for in-memory HTTP acceleration:
```
Cloudflare (:443) ──> Nginx :443 ──> Varnish :80 ──> Nginx :8080 ──> Docker :APP_PORT
```

---

## When to Use Varnish

- **Dynamic sites without Cloudflare edge caching:** PHP, WordPress, Magento, or custom backends.
- **High-traffic APIs with static cacheable endpoints.**

> **Note:** For Next.js static sites behind Cloudflare, Varnish is usually redundant since Cloudflare caches pages at the edge.

---

## 1. Adding a Backend in `/etc/varnish/default.vcl`

Edit the VCL file:
```bash
sudo nano /etc/varnish/default.vcl
```

Add your backend definition:
```vcl
vcl 4.1;

backend myapp {
    .host = "127.0.0.1";
    .port = "8080";
    .probe = {
        .url = "/";
        .timeout = 5s;
        .interval = 10s;
        .window = 5;
        .threshold = 3;
    }
}

sub vcl_recv {
    if (req.http.host == "app.example.com") {
        set req.backend_hint = myapp;
    }

    # Pass search or dynamic query endpoints
    if (req.url ~ "^/api/") {
        return (pass);
    }

    # Strip cookies on static assets
    if (req.url ~ "\.(js|css|png|jpg|jpeg|svg|ico|woff2|webp)$") {
        unset req.http.Cookie;
    }
}
```

---

## 2. Pointing Nginx Port 443 to Varnish

In `/etc/nginx/sites-available/app.example.com`, change the `location /` proxy pass in the `443` server block:

```nginx
server {
    listen 443 ssl;
    server_name app.example.com;

    # ... ssl certificates ...

    location / {
        proxy_pass http://127.0.0.1:80;   # <-- Points to Varnish
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto https;
    }
}
```

---

## 3. Reload Services

```bash
# Validate Nginx
sudo nginx -t
sudo systemctl reload nginx

# Test and Restart Varnish
sudo varnishd -C -f /etc/varnish/default.vcl
sudo systemctl restart varnish
```

---

## 4. Verification

Test using curl:
```bash
curl -I https://app.example.com
```

Look for `X-Varnish` or `Age` response headers:
- `Age: 0` = Cache MISS
- `Age: > 0` = Cache HIT
