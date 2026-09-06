vcl 4.1;

# ==============================================================================
# Varnish Configuration (Varnish 4.1+)
# Architecture:
#   Port 80: Varnish Cache -> Backend 127.0.0.1:8080 (Nginx)
#   Docker apps: Bypass Varnish via Nginx :443 -> :8080 direct
# ==============================================================================

import std;

# Default backend pointing to host Nginx :8080
backend default {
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
    # Direct requests to Nginx backend on 8080
    set req.backend_hint = default;

    # Normalize Host header
    set req.http.Host = regsub(req.http.Host, ":[0-9]+", "");

    # 1. Always pass non-idempotent HTTP methods
    if (req.method != "GET" && req.method != "HEAD") {
        return (pass);
    }

    # 2. Bypass Docker apps or any request flagged to bypass cache
    if (req.http.X-Bypass-Cache == "true" ||
        req.http.X-Docker-App == "true" ||
        req.http.Authorization) {
        return (pass);
    }

    # 3. Bypass dynamic API routes (search, auth, webhooks)
    if (req.url ~ "^/api/") {
        return (pass);
    }

    # 4. Pipe WebSocket and Hot Module Replacement
    if (req.http.Upgrade ~ "(?i)websocket" || req.url ~ "^/_next/webpack-hmr") {
        return (pipe);
    }

    # 5. Strip cookies from static assets so Varnish can cache them
    if (req.url ~ "\.(js|css|png|jpg|jpeg|svg|ico|woff2|webp|gif|ttf|otf|avif)$") {
        unset req.http.Cookie;
    }

    return (hash);
}

sub vcl_backend_response {
    # Do not cache error responses or redirects
    if (beresp.status >= 300) {
        set beresp.ttl = 0s;
        set beresp.uncacheable = true;
        return (deliver);
    }

    # Cache immutable Next.js static files for 1 year
    if (bereq.url ~ "^/_next/static/") {
        set beresp.ttl = 365d;
        unset beresp.http.Set-Cookie;
    }

    # Cache content pages for 1 hour with grace period
    if (bereq.url ~ "^/(docs|guides|api-docs)") {
        set beresp.ttl = 1h;
        set beresp.grace = 24h;
    }

    # Never cache API responses
    if (bereq.url ~ "^/api/") {
        set beresp.ttl = 0s;
        set beresp.uncacheable = true;
    }
}

sub vcl_deliver {
    # Cache HIT / MISS diagnostic headers
    if (obj.hits > 0) {
        set resp.http.X-Varnish-Cache = "HIT";
        set resp.http.X-Varnish-Hits = obj.hits;
    } else {
        set resp.http.X-Varnish-Cache = "MISS";
    }
}
