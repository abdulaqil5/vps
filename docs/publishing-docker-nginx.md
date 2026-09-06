# Publishing a Docker App with Nginx & SSL

This guide covers the manual end-to-end process of deploying a Docker Compose application on an Ubuntu VPS behind Nginx with Let's Encrypt SSL and Cloudflare.

---

## Architecture Overview

```
Cloudflare (CDN + DDoS)
        ↓  (HTTPS :443)
Nginx :443 (SSL termination)
        ↓
Nginx :8080 (Reverse proxy backend)
        ↓
Docker :PORT (Your application container)
```

> **Why Port 8080?**
> Port 80 on this server may be used by Varnish for other cached websites. Docker applications bypass Varnish by having port 443 proxy directly to Nginx's backend listener on port 8080.

---

## Step 1: Clone Your Project on the VPS

```bash
cd ~
git clone https://github.com/your-username/your-app.git
cd your-app
```

---

## Step 2: Configure the Port

Check that your planned host port (e.g. `3001`) is available:
```bash
sudo ss -tlnp | grep 3001
```

If free, map it in `docker-compose.yml`:
```yaml
ports:
  - "3001:3000"   # host:container
```

---

## Step 3: Build and Start Containers

```bash
docker compose up -d --build
docker compose ps
docker compose logs -f
```

---

## Step 4: Obtain SSL Certificate

Ensure your domain points to the VPS IP in Cloudflare (Proxied), then run:
```bash
sudo certbot certonly --nginx -d your-domain.com
```

---

## Step 5: Configure Nginx Reverse Proxy

Create `/etc/nginx/sites-available/your-domain.com`:

```nginx
# Backend (port 8080)
server {
    listen 8080;
    server_name your-domain.com;

    set_real_ip_from 127.0.0.1;
    real_ip_header X-Forwarded-For;
    real_ip_recursive on;

    if ($http_x_forwarded_proto != 'https') {
        return 301 https://$host$request_uri;
    }

    location / {
        proxy_pass http://127.0.0.1:3001;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection 'upgrade';
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $http_x_forwarded_proto;
    }
}

# Frontend (port 443 SSL)
server {
    listen 443 ssl;
    server_name your-domain.com;

    ssl_certificate /etc/letsencrypt/live/your-domain.com/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/your-domain.com/privkey.pem;
    include /etc/letsencrypt/options-ssl-nginx.conf;
    ssl_dhparam /etc/letsencrypt/ssl-dhparams.pem;

    location / {
        proxy_pass http://127.0.0.1:8080;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection 'upgrade';
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto https;
    }
}
```

Enable the configuration:
```bash
sudo ln -s /etc/nginx/sites-available/your-domain.com /etc/nginx/sites-enabled/
sudo nginx -t
sudo systemctl reload nginx
```

---

## Step 6: Troubleshooting

### Error 521: Web Server is Down
- Confirm Nginx is running: `sudo systemctl status nginx`
- Check listening ports: `sudo ss -tlnp | grep -E '443|8080'`
- Ensure the 443 block points to `:8080`, not `:80` (Varnish).

### Error 502: Bad Gateway
- Check Docker container health: `docker compose ps`
- Check container logs: `docker compose logs -f`
