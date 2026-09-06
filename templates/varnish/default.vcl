vcl 4.1;

# ==============================================================================
# Varnish Configuration Template (Varnish 4.1+)
# Configured for Nginx backend (:8080) with Next.js / API rules
# ==============================================================================

import std;

# Default backend pointing to Nginx :8080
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
    # Set backend
    set req.backend_hint = default;

    # Normalize Host header
    set req.http.Host = regsub(req.http.Host, ":[0-9]+", "");

    # Bypass cache for non-GET and non-HEAD requests
    if (req.method != "GET" && req.method != "HEAD") {
        return (pass);
    }

    # Bypass dynamic search APIs
    if (req.url ~ "^/api/search") {
        return (pass);
    }

    # Bypass WebSocket / Hot Module Replacement
    if (req.http.Upgrade ~ "(?i)websocket" || req.url ~ "^/_next/webpack-hmr") {
        return (pipe);
    }

    # Strip cookies from static assets so Varnish can cache them
    if (req.url ~ "\.(js|css|png|jpg|jpeg|svg|ico|woff2|webp|gif|ttf|otf)$") {
        unset req.http.Cookie;
    }

    return (hash);
}

sub vcl_backend_response {
    # Cache Next.js static files for 1 year (immutable content-hashed assets)
    if (bereq.url ~ "^/_next/static/") {
        set beresp.ttl = 365d;
        unset beresp.http.Set-Cookie;
    }

    # Cache doc and content pages for 1 hour with 24h grace period
    if (bereq.url ~ "^/(docs|guides|api-docs)") {
        set beresp.ttl = 1h;
        set beresp.grace = 24h;
    }

    # Never cache dynamic search API responses
    if (bereq.url ~ "^/api/search") {
        set beresp.ttl = 0s;
        set beresp.uncacheable = true;
    }
}

sub vcl_deliver {
    # Add debug headers indicating cache HIT / MISS and age
    if (obj.hits > 0) {
        set resp.http.X-Cache = "HIT";
        set resp.http.X-Cache-Hits = obj.hits;
    } else {
        set resp.http.X-Cache = "MISS";
    }
}
