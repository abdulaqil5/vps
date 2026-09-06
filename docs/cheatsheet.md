# VPS Command Cheatsheet

A detailed reference for essential Nginx, Varnish, Docker, Git, and Ubuntu commands with explanations.

---

## 🐳 Docker & Docker Compose

### Managing Containers

#### Build and start in background
```bash
docker compose up -d --build
```
- **What it does:** Builds the Docker images (if there are changes) and starts the containers defined in your `docker-compose.yml` in detached mode (`-d`).
- **When to use:** When deploying a new version of your app or starting it for the first time.

#### Stop and remove containers
```bash
docker compose down
```
- **What it does:** Stops and removes all containers, networks, and default volumes created by `up`.
- **When to use:** When you need to completely stop the application stack or before doing a clean rebuild.

#### Restart containers
```bash
docker compose restart
```
- **What it does:** Restarts the running containers without rebuilding them.
- **When to use:** If your app is stuck or you just need to reboot the container process quickly.

### Monitoring & Debugging

#### List running containers
```bash
docker compose ps
```
- **What it does:** Lists all the containers running for the current project and shows their status and port mappings.
- **When to use:** To check if your app is actually running or if it exited/crashed.

#### Follow container logs
```bash
docker compose logs -f
```
- **What it does:** Shows console output (logs) from all containers and follows them live (`-f`).
- **When to use:** When your app is throwing 500 errors or failing to start. Use `docker compose logs -f <service_name>` for a single container (e.g. `mysql`).

#### Open shell inside container
```bash
docker exec -it <container_name> sh
# Or bash if installed:
docker exec -it <container_name> bash
```
- **What it does:** Opens an interactive terminal shell session inside a running container.
- **When to use:** When you need to inspect files, check environment variables, or run database migrations manually.

### Cleaning Up Disk Space

#### Remove unused images
```bash
docker image prune -f
```
- **What it does:** Removes dangling (untagged) Docker images.
- **When to use:** Run this regularly or after deploys to prevent Docker from consuming all server disk space.

---

## 🌐 Nginx

Nginx acts as your reverse proxy and SSL terminator. All commands require `sudo`.

### Configuration Management

#### Check config syntax
```bash
sudo nginx -t
```
- **What it does:** Tests the Nginx configuration files for syntax errors.
- **When to use:** **Always** run this before reloading Nginx. If there is a syntax error, Nginx might fail to reload.

#### Reload config (zero-downtime)
```bash
sudo systemctl reload nginx
```
- **What it does:** Gracefully reloads configuration without dropping active connections.
- **When to use:** After adding a new site, changing domains, or renewing SSL certificates.

### Monitoring & Logs

#### Check Nginx status
```bash
sudo systemctl status nginx
```
- **What it does:** Shows if Nginx is active and running.
- **When to use:** If Cloudflare returns Error 521 (Web server is down).

#### View error logs
```bash
sudo tail -f /var/log/nginx/error.log
```
- **What it does:** Streams Nginx error logs in real-time.
- **When to use:** Diagnosing 502 Bad Gateway errors.

### Site Management

#### Enable a site
```bash
sudo ln -s /etc/nginx/sites-available/<site> /etc/nginx/sites-enabled/
```
- **What it does:** Creates a symlink from `sites-available` to `sites-enabled`.

---

## 🚀 Varnish Cache

### Service Management

#### Check Varnish status
```bash
sudo systemctl status varnish
```

#### Check VCL syntax
```bash
sudo varnishd -C -f /etc/varnish/default.vcl
```

#### Restart Varnish
```bash
sudo systemctl restart varnish
```
- **Note:** Varnish must be restarted to apply VCL changes, which purges the in-memory cache.

### Debugging Varnish Logs

```bash
# Live stream of all requests
sudo varnishlog

# Filter by domain
sudo varnishlog -q "ReqHeader eq 'Host: example.com'"
```

---

## 🐧 Ubuntu System & Networking

### Ports and Networking

#### Check active listening ports
```bash
sudo ss -tlnp
```
- **What it does:** Lists all TCP listening ports with process names.
- **When to use:** When Docker reports "port is already allocated".

### System Resources

#### Check disk space
```bash
df -h
```

#### Check RAM usage
```bash
free -m
```

#### Monitor CPU and processes
```bash
htop
```

---

## 🔒 Certbot (SSL)

#### Issue new certificate
```bash
sudo certbot --nginx -d example.com
```

#### Test automatic renewal (dry run)
```bash
sudo certbot renew --dry-run
```

---

## 🐙 Git

#### Pull latest changes
```bash
git pull
```

#### Discard local server modifications
```bash
git restore .
git clean -fd
```
- **When to use:** If `git pull` reports that local untracked files would be overwritten.
