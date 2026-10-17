# Homelab Monitoring Stack v2.0

A modern, modular monitoring stack built with OpenTelemetry and the Grafana LGTM stack (Loki, Grafana, Tempo, Mimir/Prometheus) for comprehensive homelab observability.

## 🌟 Features

- **Unified Observability**: Single pane of glass in Grafana for logs, metrics, and traces
- **OpenTelemetry Standard**: Future-proof, vendor-neutral telemetry collection
- **Modular Design**: Each service is self-contained with its own configuration
- **Network Monitoring**: ntopng for deep packet inspection and network analysis
- **Container Metrics**: Full Docker container and host resource monitoring
- **Log Aggregation**: Centralized logging with Loki and Grafana Alloy
- **Security Detection**: Falco runtime detection plus SSH/sudo/package alerts sent to Discord or Slack
- **Media Streaming**: Integrated Jellyfin media server
- **Easy Management**: Portainer for container management, Nginx Proxy Manager for reverse proxy

## 📋 Stack Components

### Core Observability
- **Grafana** - Unified visualization and dashboards
- **Loki** - Log aggregation and querying
- **Prometheus** - Metrics storage and alerting
- **Alloy** - Log collection from containers (Docker API), `/var/log` and journald
- **Tempo** - Distributed trace storage (fed by the OpenTelemetry Collector)
- **OpenTelemetry Collector** - Unified telemetry pipeline

### Monitoring & Metrics
- **Node Exporter** - Host system metrics
- **cAdvisor** - Container resource metrics
- **ntopng** - Network traffic analysis
- **NVIDIA GPU Exporter** - GPU metrics (temperature, memory, utilization)

### Security
- **Falco** - Runtime threat detection (eBPF): shells in containers, sensitive file reads, writes to system dirs
- **Security alerts** - Grafana-managed rules on auth.log, dpkg.log and Falco events, plus a Security dashboard

### Management
- **Portainer** - Docker container management UI
- **Nginx Proxy Manager** - Reverse proxy and SSL management

### Applications
- **Jellyfin** - Personal media streaming server
- **Landing Page** - Custom dashboard for all services

### Optional Add-ons
Off by default. Each is a Compose profile, enabled through `COMPOSE_PROFILES` in `.env`.
- **n8n** - Workflow automation (profile `n8n`, port 5678)

## 🚀 Quick Start

### Prerequisites

- Ubuntu Server (or any Linux distribution)
- Docker and Docker Compose V2 installed
- At least 4GB RAM and 20GB free disk space
- Root or sudo access

### Installation

1. **Clone the repository**
   ```bash
   git clone <your-repo-url> homelab_v2
   cd homelab-monitoring
   ```

2. **Copy environment template**
   ```bash
   cp .env.example .env
   ```

3. **Edit `.env` file with your configuration**
   ```bash
   nano .env
   ```

   Update the following:
   - `SERVER_IP`: Your server's IP address
   - `NETWORK_INTERFACE`: Your network interface (find with `ip a`)
   - `GRAFANA_ADMIN_PASSWORD`: Set a secure password
   - `MEDIA_*`: Paths to your media directories (for Jellyfin)
   - `COMPOSE_PROFILES`: Optional add-ons to start (e.g. `n8n`; empty = none)

4. **Start the stack**
   ```bash
   docker compose up -d
   ```

5. **Verify all services are running**
   ```bash
   docker compose ps
   ```

6. **Access the landing page**
   ```
   http://192.168.1.241
   ```

## 🔗 Service Access

Once deployed, access services at:

| Service | URL | Default Credentials |
|---------|-----|-------------------|
| **Landing Page** | http://192.168.1.241 | - |
| **Grafana** | http://192.168.1.241:3002 | admin / (see .env) |
| **Prometheus** | http://192.168.1.241:9090 | - |
| **Loki** | http://192.168.1.241:3100 | - |
| **Tempo** | Internal only (`http://tempo:3200`; use Grafana Explore) | - |
| **Portainer** | http://192.168.1.241:9000 | Create on first visit |
| **Nginx Proxy Mgr** | http://192.168.1.241:81 | admin@example.com / changeme |
| **Jellyfin** | http://192.168.1.241:8096 | Create on first visit |
| **ntopng** | http://192.168.1.241:3000 | No login required |
| **cAdvisor** | http://192.168.1.241:8080 | - |
| **NVIDIA GPU Exporter** | http://192.168.1.241:9445/metrics | - |
| **n8n** (add-on) | http://192.168.1.241:5678 | Create owner on first visit |

## 📊 Post-Deployment Configuration

### Grafana Setup

1. Login to Grafana (credentials from `.env`)
2. Datasources are auto-configured via provisioning
3. Import recommended dashboards:
   - Node Exporter Full: ID `1860`
   - Docker Container Metrics: ID `179`
   - Loki Logs Dashboard: ID `13639`
   - cAdvisor: ID `14282`
   - NVIDIA GPU Metrics: ID `14574` (for GPU monitoring)

### Alerting Setup

Security alerts are provisioned in `grafana/provisioning/alerting/` and sent to
one webhook:

1. Set `SECURITY_WEBHOOK_URL` in `.env`. Use a Slack incoming webhook, or a
   Discord webhook with `/slack` appended.
2. Run `docker compose up -d grafana`.
3. Check under Grafana → Alerting → Contact points → `security-webhook` → Test.

The rules are SSH/RDP brute force, login from outside the LAN, sudo failure,
account changes, package install/remove, Falco detections, and Falco not
running. Alert links use `GF_SERVER_ROOT_URL` in `grafana/docker-compose.yml`,
so keep its port matching the published Grafana port (3002).

The Prometheus rules in `prometheus/config/rules/alerts.yml` evaluate, but there
is no Alertmanager, so they don't notify anyone.

## 🛠️ Management Commands

### Start/Stop/Restart

```bash
# Start all services
docker compose up -d

# Stop all services
docker compose down

# Restart specific service
docker compose restart [service-name]

# Example: Restart Grafana
docker compose restart grafana
```

### View Logs

```bash
# All services
docker compose logs -f

# Specific service
docker compose logs -f [service-name]

# Example: View Prometheus logs
docker compose logs -f prometheus
```

### Update Services

```bash
# Pull latest images
docker compose pull

# Recreate containers with new images
docker compose up -d
```

### Backup Data

```bash
# Create backup directory
mkdir -p backups/$(date +%Y%m%d)

# Backup Grafana data
docker run --rm -v $(pwd)/grafana/data:/data -v $(pwd)/backups:/backup alpine tar czf /backup/grafana-$(date +%Y%m%d).tar.gz /data

# Backup Prometheus data
docker run --rm -v $(pwd)/prometheus/data:/data -v $(pwd)/backups:/backup alpine tar czf /backup/prometheus-$(date +%Y%m%d).tar.gz /data
```

### Optional Add-ons

Add-ons are services that only start when their Compose profile is listed in
`COMPOSE_PROFILES` in `.env`. Plain `docker compose up -d` then includes them.

```bash
make n8n-enable     # adds n8n to COMPOSE_PROFILES, creates N8N_ENCRYPTION_KEY, starts it
make n8n-disable    # stops and removes the container; n8n/data/ and the key are kept
```

n8n stores workflows, credentials and its SQLite DB in `n8n/data/` (owned by
UID 1000). `N8N_ENCRYPTION_KEY` in `.env` encrypts saved credentials: back it
up and never change it, or saved credentials become unreadable. `make backup`
includes `n8n/data/`.

## 📁 Directory Structure

```
homelab-monitoring/
├── docker-compose.yml          # Main orchestrator
├── .env                        # Environment variables
├── .gitignore                  # Git ignore rules
│
├── grafana/                    # Grafana service
│   ├── docker-compose.yml
│   ├── config/
│   └── provisioning/
│
├── loki/                       # Loki service
│   ├── docker-compose.yml
│   └── config/
│
├── prometheus/                 # Prometheus service
│   ├── docker-compose.yml
│   └── config/
│
├── otel-collector/             # OpenTelemetry service
│   ├── docker-compose.yml
│   └── config/
│
├── n8n/                        # Optional add-on (profile "n8n")
│   ├── docker-compose.yml
│   └── data/                   # Workflows, credentials, SQLite DB
│
└── [other services...]
```

See [ARCHITECTURE.md](ARCHITECTURE.md) for detailed architecture documentation.

## 🔒 Security Recommendations

1. **Change Default Passwords**
   - Grafana admin password (in `.env`)
   - Nginx Proxy Manager (admin@example.com)
   - Create secure Portainer admin account

2. **Configure Firewall**
   ```bash
   sudo ufw allow 22        # SSH
   sudo ufw allow 80        # HTTP
   sudo ufw allow 443       # HTTPS
   sudo ufw enable
   ```

3. **Use Nginx Proxy Manager**
   - Set up SSL certificates with Let's Encrypt
   - Add authentication to services
   - Configure reverse proxy rules

4. **Regular Updates**
   ```bash
   # Update Docker images weekly
   docker compose pull && docker compose up -d
   ```

## 🐛 Troubleshooting

### Service Won't Start

```bash
# Check logs
docker compose logs [service-name]

# Check if port is already in use
sudo netstat -tlnp | grep [port]

# Restart service
docker compose restart [service-name]
```

### ntopng Not Capturing Traffic

1. Verify network interface:
   ```bash
   ip a
   ```

2. Update `NETWORK_INTERFACE` in `.env` (one interface name)

3. Recreate ntopng (`restart` does not re-read `.env`):
   ```bash
   docker compose up -d ntopng
   ```

### Prometheus Not Scraping Targets

1. Check target status: http://192.168.1.241:9090/targets
2. Verify services are in the `monitoring` network
3. Check service names resolve:
   ```bash
   docker exec prometheus ping grafana
   ```

### Loki Not Receiving Logs

1. Check Alloy is running:
   ```bash
   docker compose ps alloy
   ```

2. Check Alloy logs (component health is also in the UI at `localhost:12345`):
   ```bash
   docker compose logs alloy
   ```

3. Verify Loki endpoint in Grafana datasources

## 📚 Additional Documentation

- [ARCHITECTURE.md](ARCHITECTURE.md) - Detailed architecture and design patterns
- [SETUP.md](SETUP.md) - Step-by-step setup guide
- [CLAUDE.md](CLAUDE.md) - Development guide for Claude Code

## 🤝 Contributing

This is a personal homelab project. Feel free to fork and adapt to your needs.

## 📝 License

MIT License - feel free to use and modify as needed.

## 🙏 Acknowledgments

Built with:
- [Grafana](https://grafana.com/)
- [Prometheus](https://prometheus.io/)
- [Loki](https://grafana.com/oss/loki/)
- [OpenTelemetry](https://opentelemetry.io/)
- [ntopng](https://www.ntop.org/)
- [Jellyfin](https://jellyfin.org/)
- [Portainer](https://www.portainer.io/)
