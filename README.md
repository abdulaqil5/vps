# VPS Setup & Provisioning Toolkit

An automated, production-ready toolkit to bootstrap Ubuntu 22.04+ VPS servers, provision Nginx reverse proxies with automated Let's Encrypt SSL, and run containerized applications with Docker Compose behind Cloudflare.

> [!NOTE]
> **Personal Script:** This repository is for my personal use and is shared as-is. Issues and pull requests are disabled—if you'd like to make changes or fixes, please **fork this repo** and customize your own copy.

---

## System Architecture

```text
Cloudflare (CDN + DDoS Protection + Full SSL)
                     ↓  HTTPS (:443)
      Host Nginx :443 (SSL Termination)
                     ↓
      Host Nginx :8080 (Reverse Proxy Backend)
                     ↓
          ┌──────────┴──────────┐
          ↓                     ↓
Docker :3001 (Next.js)    Docker :3002 (PHP-FPM + MySQL)
```

> **Note on Varnish (Port 80):**
> If your server runs Varnish on port 80 for caching legacy or PHP sites, Docker apps safely bypass Varnish by having Nginx port 443 proxy directly to port 8080. If you want Varnish caching enabled for a specific app, the toolkit also provides a Varnish-routed configuration.

---

## 🔒 Hardened Mode: Tailscale + Cloudflare Tunnel (No Public Ports)

For a **brand-new VPS with zero public inbound ports**:
- **Admin access** (SSH, dashboards, internal services) goes through **Tailscale only**.
- **Public web services** are published only via an **outbound Cloudflare Tunnel** (`cloudflared`).
- UFW denies all public inbound traffic; only the `tailscale0` interface is allowed.

```text
Internet ──HTTPS──▶ Cloudflare edge ──Tunnel──▶ cloudflared (VPS, outbound-only)
                                                       │
                                                       ▼
                                         Nginx 127.0.0.1:8080 (loopback)
                                                       │
                                                       ▼
                                           Docker 127.0.0.1:<port>

Admin laptop/phone ──Tailscale tailnet──▶ SSH / internal services on VPS
```

> **Important Docker note:** Docker publishes ports independently of UFW. In tunnel mode, always bind containers to loopback, e.g. `"127.0.0.1:3001:3000"`, so all public traffic must go through Cloudflare Tunnel.

### Quickstart

```bash
git clone https://github.com/abdulaqil5/vps.git ~/vps
cd ~/vps
chmod +x scripts/*.sh

# Create a Tailscale auth key: https://login.tailscale.com/admin/settings/keys
# Create a Cloudflare Tunnel token: Zero Trust → Networks → Tunnels → Create tunnel

sudo ./scripts/init-tunnel-server.sh \
  -k tskey-auth-xxxxxxxx \
  -t eyJhIjoi...
```

> **⚠️ Pre-flight checklist — do this BEFORE running:**
> The script prints a safety checklist and asks you to type `yes` before changing anything. Make sure you have:
> - Created a **non-root sudo user** and logged in as that user (do not run from a root shell):
>   ```bash
>   adduser deploy && usermod -aG sudo deploy
>   # copy your SSH key: ssh-copy-id deploy@<server-ip>
>   ```
> - Confirmed **SSH key login** works for that user (open a second terminal to test).
> - Disabled **root SSH login** and **SSH password auth** (e.g. `/etc/ssh/sshd_config.d/99-hardening.conf`):
>   ```text
>   PermitRootLogin no
>   PasswordAuthentication no
>   PubkeyAuthentication yes
>   ```
>   Then `sudo systemctl reload ssh`.
> - Locked the root password: `sudo passwd -l root`.
> - Keep your current SSH session open until Tailscale SSH is verified working.
>
> For unattended runs, pass `--skip-preflight` after verifying these manually.

What `init-tunnel-server.sh` automates:
1. Installs base packages, Docker CE + Compose, Nginx, fail2ban
2. Installs **Tailscale**, joins the tailnet, and enables **Tailscale SSH**
3. Installs **cloudflared** and registers the Cloudflare Tunnel as a systemd service
4. Configures Nginx to listen on **127.0.0.1:8080 only** (catch-all 404 by default)
5. Enables **UFW** denying all public inbound; allows only `tailscale0` (including SSH)
6. Never opens 22, 80, 443, or 8080 to the public internet

After setup, reconnect via Tailscale:
```bash
ssh <user>@<tailscale-ip>
# or
tailscale ssh <user>@<hostname>
```

### Publish a Site Through the Tunnel

```bash
sudo ./scripts/new-site-tunnel.sh -d app.example.com -p 3001
```

Then in **Cloudflare Zero Trust → Networks → Tunnels → <your tunnel> → Public Hostname → Add**:
- **Hostname:** `app.example.com`
- **Service:** `HTTP` → `127.0.0.1:8080` (or directly `127.0.0.1:3001` to skip Nginx)

No Let's Encrypt/Certbot is needed — Cloudflare terminates public TLS and the tunnel is encrypted end-to-end.

---

## Documentation Quick Links

| Guide | Description |
|---|---|
| [**VPS Command Cheatsheet**](docs/cheatsheet.md) | Essential everyday commands for Docker, Nginx, Varnish, Certbot, and Ubuntu networking |
| [**Cloudflare Setup & Caching**](docs/cloudflare-setup.md) | DNS configuration, SSL/TLS Full mode, edge caching rules, and cache purging |
| [**Authentication Architecture**](docs/authentication.md) | Production security guide covering Argon2id hashing, JWT, and HTTP-only cookies |
| [**Varnish Cache Integration**](docs/varnish-guide.md) | How to route Docker apps through Varnish (:80) with custom VCL bypass rules |
| [**Manual Publishing Walkthrough**](docs/publishing-docker-nginx.md) | Complete step-by-step walkthrough for manual deployment without automation scripts |

---

## Repository Structure

```text
├── scripts/
│   ├── init-tunnel-server.sh      # Hardened bootstrap: Tailscale + Cloudflare Tunnel (no public ports)
│   ├── new-site-tunnel.sh         # Loopback-only Nginx route for Cloudflare Tunnel
│   ├── init-server.sh             # One-command Ubuntu VPS bootstrap (Docker, Nginx, Certbot, UFW)
│   ├── setup-speedtest-vps.sh     # All-in-one OpenSpeedTest VPS spin-up (Fail2ban, Docker, SSL)
│   ├── speedtest-info.sh          # Inspector showing direct IP, domain, SSL, and status
│   ├── new-site.sh                # Instant site provisioner (Let's Encrypt SSL + Nginx 8080/443 blocks)
│   ├── install-openspeedtest.sh   # High-throughput HTML5 network speed test installer
│   ├── deploy.sh                  # Universal app deployer (git pull + build + prune)
│   └── server-health.sh           # Diagnostics dashboard (ports, RAM, disk, service status)
│
├── templates/
│   ├── nginx/
│   │   ├── cloudflare-tunnel-proxy.conf # Loopback :8080 vhost template for Cloudflare Tunnel
│   │   ├── reverse-proxy.conf     # Dual 8080/443 SSL template (Varnish-bypass architecture)
│   │   └── varnish-proxy.conf     # Optional template routing through Varnish (:80)
│   ├── varnish/
│   │   └── default.vcl            # Varnish 4.1 caching rules for Next.js and static assets
│   └── stacks/
│       ├── nextjs/                # 3-stage lean multi-stage Dockerfile + Compose
│       ├── php-mysql/             # PHP 8.3 FPM + MySQL 8.0 + container Nginx stack
│       └── openspeedtest/         # HTML5 network speed tester stack
│
└── docs/
    ├── cheatsheet.md              # Essential Docker, Nginx, Varnish, & Ubuntu commands
    ├── cloudflare-setup.md        # Cloudflare DNS, SSL Full mode, & Cache-Control setup
    ├── authentication.md          # Argon2id + JWT + HTTP-only cookies architecture
    ├── varnish-guide.md           # Advanced Varnish configuration & debugging
    └── publishing-docker-nginx.md # Complete manual deployment reference
```

---

## Quickstart: Bootstrapping a Fresh VPS

### 1. Clone the Toolkit on your VPS
```bash
git clone https://github.com/abdulaqil5/vps.git ~/vps
cd ~/vps
chmod +x scripts/*.sh
```

### 2. Run the Initialization Script
```bash
sudo ./scripts/init-server.sh
```
**What this automates:**
- Runs `apt update && apt upgrade -y`
- Installs `curl`, `git`, `fail2ban`, `ufw`
- Configures UFW firewall (allows SSH `:22`, HTTP `:80`, HTTPS `:443`)
- Installs official Docker CE & Docker Compose plugin
- Grants the non-root user permission to run Docker
- Installs Nginx and Certbot (`python3-certbot-nginx`)
- Installs Varnish Cache on port `:80` with Nginx backend (`:8080`) and Docker cache bypass rules

---

## Turnkey OpenSpeedTest VPS Spin-Up

If you want to spin up a fresh VPS **specifically for network speed testing** with full hardening (Fail2ban, UFW, Docker, Nginx, Certbot SSL) in one command:

```bash
# Option A: Interactive setup (prompts for domain & options)
sudo ./scripts/setup-speedtest-vps.sh

# Option B: Automated with custom domain & Let's Encrypt SSL
sudo ./scripts/setup-speedtest-vps.sh -d speed.example.com -e admin@example.com

# Option C: Direct IP testing (no domain, opens on port 80)
sudo ./scripts/setup-speedtest-vps.sh --ip-only
```

### What `setup-speedtest-vps.sh` configures:
1. **System & Firewall:** Runs package updates and configures UFW to allow only SSH (`22`), HTTP (`80`), and HTTPS (`443`).
2. **Fail2ban Hardening:** Automatically creates `/etc/fail2ban/jail.local` with strict SSH protection (3 failed attempts ➔ 24-hour ban).
3. **Docker Engine:** Installs official Docker CE and Docker Compose plugin.
4. **Nginx & Let's Encrypt:** Installs Nginx and obtains CA-signed certificates via Certbot.
5. **OpenSpeedTest Container:** Runs `openspeedtest/latest` on internal port `127.0.0.1:3003`.
6. **Throughput-Optimized Reverse Proxy:** Configures Nginx with:
   - `client_max_body_size 0;` (unlimited upload payload)
   - `proxy_buffering off;` and `proxy_request_buffering off;` (real-time stream testing)
   - 300s timeout thresholds to prevent test aborts during high-bandwidth runs.

### Check OpenSpeedTest Status & Details
To view your live public IP, domain, SSL validity, and container status anytime:
```bash
# Option 1: Standalone inspector (does not require sudo)
./scripts/speedtest-info.sh

# Option 2: Via setup script
./scripts/setup-speedtest-vps.sh --status
```

---

## Provisioning a New Site in Seconds

Once your application container is running on a host port (e.g. `3001`), add it to Nginx with SSL in one command:

```bash
sudo ./scripts/new-site.sh -d app.example.com -p 3001 -e admin@example.com
```

### What this command does:
1. Obtains a free Let's Encrypt SSL certificate automatically via Certbot.
2. Creates the `/etc/nginx/sites-available/app.example.com` configuration.
3. Automatically sets up:
   - **Port 8080 backend:** Proxies to `127.0.0.1:3001` with `X-Forwarded-Proto`, WebSocket support, and Real-IP headers.
   - **Port 443 frontend:** Terminates SSL with your certificate and points to `:8080` (bypassing Varnish on port 80).
4. Links the config to `/etc/nginx/sites-enabled/`.
5. Runs `nginx -t` to test syntax and reloads Nginx with zero downtime.

> **Optional:** If you want traffic to pass through Varnish caching on port 80, add the `--varnish` flag:
> ```bash
> sudo ./scripts/new-site.sh -d app.example.com -p 3001 --varnish
> ```

---

## Starter Stacks

### 1. Next.js Production Stack
Located in `templates/stacks/nextjs/`:
- **3-Stage Dockerfile:** `deps` ➔ `builder` ➔ `runner` (lean alpine image).
- Runs under a dedicated non-root `nextjs:nodejs` user.
- Pre-configured `docker-compose.yml` with healthcheck on port `3001:3000`.

### 2. PHP 8.3 + MySQL 8.0 Stack
Located in `templates/stacks/php-mysql/`:
- **PHP 8.3 FPM:** Includes `pdo_mysql`, `mysqli`, `gd`, `zip`, `opcache`, and Composer.
- **In-Container Nginx:** Handles FastCGI dispatch and serves static files directly.
- **MySQL 8.0:** Includes persistent named volume, automatic `.env` config, and `/mysql/init.sql` seed script.
- **PDO Healthcheck:** Includes `src/index.php` database connection test script.

### 3. OpenSpeedTest Stack
Located in `templates/stacks/openspeedtest/`:
- **HTML5 Network Speed Tester:** Standalone network speed benchmark container.
- Run locally on port `3003` or provision with domain & SSL in one command:
  ```bash
  # Local only (accessible on port 3003)
  ./scripts/install-openspeedtest.sh

  # With custom domain, Let's Encrypt SSL, and speed-optimized reverse proxy
  sudo ./scripts/install-openspeedtest.sh -d speed.example.com -p 3003 -e admin@example.com
  ```
- *Note:* Configures Nginx with `client_max_body_size 0` and disabled proxy buffering to allow unrestricted gigabit upload/download tests.

---

## Universal Application Deployment

Copy `scripts/deploy.sh` to your app folder or run it from anywhere:

```bash
./scripts/deploy.sh /path/to/your/app
```

**Actions performed:**
1. Pulls latest commits from Git (`git pull`).
2. Builds and starts updated containers in detached mode (`docker compose up -d --build`).
3. Prunes dangling images (`docker image prune -f`) to save disk space.
4. Verifies container health.

---

## System Diagnostics

Run the health check script to view active ports, services, memory, and container status:

```bash
./scripts/server-health.sh
```

---

## Cloudflare Settings Checklist

| Setting | Recommended Value | Why |
|---|---|---|
| **DNS Record** | Type `A`, Proxied (☁️ Orange Cloud) | Masks server origin IP |
| **SSL/TLS Mode** | **Full** (or Full Strict) | Encrypts Cloudflare ↔ Nginx :443 connection |
| **Always Use HTTPS** | **On** | Enforces secure protocol |
| **Minimum TLS** | **TLS 1.2** | Modern cipher security |

---

## Common Troubleshooting

### 1. Cloudflare Error 521 (Web Server is Down)
- **Check if Nginx is active:** `sudo systemctl status nginx`
- **Check ports:** `sudo ss -tlnp | grep -E '443|8080'`
- **Verify Nginx upstream:** Ensure the `443` server block points to `http://127.0.0.1:8080`, **not** `:80`.

### 2. 502 Bad Gateway
- The host Nginx cannot reach the Docker container.
- Check if container is running: `docker compose ps`
- Inspect container startup logs: `docker compose logs -f`

### 3. Git Pull Untracked Files Conflict
- If files on the server conflict with git:
  ```bash
  git restore .
  git clean -fd
  git pull
  ```

---

## ⚠️ Disclaimer

**Disclaimer: Personal Scripts & AI-Assisted Code**

* This collection of `.sh` automation scripts was created with the assistance of AI agents primarily for **my own personal usage and environment**. While they work for my setup, they may contain system-specific assumptions, hardcoded paths, or edge cases.

* If you choose to use any of them, please **review the code carefully** and test in a safe environment before running. Everything in this repository is provided "as is" without warranty of any kind, and not responsible for any data loss or unintended system changes.

## License
MIT License. 
