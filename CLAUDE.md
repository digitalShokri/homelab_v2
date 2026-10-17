# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

This is a modern, modular homelab monitoring stack built with OpenTelemetry and the Grafana observability stack. It provides comprehensive monitoring of Docker containers, host systems, network traffic, and applications using industry-standard telemetry tools.

## Architecture Pattern: Modular Service Design

**Key Principle**: Each service is self-contained in its own directory with all configurations.

```
service-name/
├── docker-compose.yml    # Service-specific compose file
├── config/              # All configuration files
└── data/               # Runtime data (gitignored)
```

Main `docker-compose.yml` uses `include:` directive to compose all services:

```yaml
include:
  - path: ./grafana/docker-compose.yml
  - path: ./prometheus/docker-compose.yml
  # ...
```

## Stack Components

### Core Observability (Grafana LGTM Stack)
- **Grafana** (port 3002): Visualization, dashboards, alerting
- **Loki** (port 3100): Log aggregation using LogQL
- **Prometheus** (port 9090): Metrics storage using PromQL
- **Alloy** (port 12345, localhost only): Log collection from the Docker API,
  `/var/log` and journald, shipped to Loki. Positions persist in `alloy/data/`.
  Label contract in `alloy/config/config.alloy`.
- **Tempo** (port 3200, internal): Trace storage using TraceQL. Fed only by the
  OTEL Collector; its OTLP ports 4317/4318 are reachable on the `monitoring`
  network only. Metrics generator remote-writes span metrics and service
  graphs to Prometheus. Retention 14d (`tempo/config/tempo.yml`).

### Telemetry Collection
- **OpenTelemetry Collector** (ports 4317/4318): Unified telemetry pipeline
  - Receives: OTLP (gRPC/HTTP), host metrics, Docker stats
  - Exports: Prometheus (metrics, scraped from `:8889`), Tempo (traces);
    OTLP logs go to `debug` only (not yet wired to Loki)
- **Node Exporter** (port 9100): Host system metrics
- **cAdvisor** (port 8080): Container resource metrics
- **ntopng** (port 3000): Network traffic analysis (host network mode)
- **NVIDIA GPU Exporter** (port 9445): GPU metrics (utilization, temperature, memory)

### Security
- **Falco** (no ports, `network_mode: none`): Runtime threat detection via
  modern eBPF (privileged, `pid: host`). JSON alerts on stdout reach Loki as
  `{service="falco"}` through Alloy. Tune noise in
  `falco/config/rules.d/homelab.yaml` (exceptions, not edits to defaults).
- **Security alerts** (`grafana/provisioning/alerting/`): Grafana-managed
  rules in folder "Security": SSH/RDP brute force, login from outside LAN,
  sudo failure, account changes, dpkg install/remove, Falco Warning+, Falco
  not running. All route to the `security-webhook` contact point
  (`SECURITY_WEBHOOK_URL`; Discord: append `/slack`). The provisioning file
  replaces the whole notification policy tree. Unset URL falls back to a
  placeholder (an empty one stops Grafana), so sends fail until it is set.
- **Security dashboard**: `grafana/provisioning/dashboards/security/`.
- **Alert links** use `GF_SERVER_ROOT_URL` (`grafana/docker-compose.yml`). Keep
  its port at the published Grafana port, 3002 (3000 on the host is ntopng).

### Management Services
- **Portainer** (port 9000): Docker management UI
- **Nginx Proxy Manager** (port 81): Reverse proxy, SSL termination

### Applications
- **Jellyfin** (port 8096): Media streaming server
- **Landing Page** (port 80): Custom service dashboard

### Optional Add-ons (Compose profiles, off by default)
- **n8n** (port 5678, profile `n8n`): Workflow automation. SQLite in
  `n8n/data/` (UID 1000). Enable with `make n8n-enable`; see "Optional Add-ons"
  below.

## Key Configuration Files

### Environment Variables (`.env`)
All environment-specific configuration. Key variables:
- `SERVER_IP`: Server IP address
- `NETWORK_INTERFACE`: LAN interface for ntopng to capture (one name, e.g. eno1)
- `GRAFANA_ADMIN_PASSWORD`: Grafana admin password
- `MEDIA_*`: Media paths for Jellyfin
- `PUID`/`PGID`: User/group IDs
- `SECURITY_WEBHOOK_URL`: Slack/Discord webhook for security alerts
- `COMPOSE_PROFILES`: Optional add-ons to start (e.g. `n8n`; empty = none)
- `N8N_ENCRYPTION_KEY`: Encrypts n8n's saved credentials. Never change it once
  set, and back it up.

### Prometheus (`prometheus/config/prometheus.yml`)
- **Scrape configs**: Defines what to monitor
- **Scrape interval**: 15s default
- **Retention**: Controlled by env var `PROMETHEUS_RETENTION` (default: 15d)
- **Alert rules**: Located in `prometheus/config/rules/alerts.yml`

### Loki (`loki/config/loki-config.yml`)
- **Retention**: 720h (30 days) via `retention_period`
- **Storage**: BoltDB (index) + Filesystem (chunks)
- **Compactor**: Runs every 10m to delete old logs

### Alloy (`alloy/config/config.alloy`)
- **Docker logs**: `loki.source.docker` reads every container on the host
  through the Docker API (socket). Labels: `container`, `stream`, `service`,
  `project` (compose service and project). No `job` label.
- **System logs**: `/var/log/*log` → `job="varlogs"`, `/var/log/syslog` →
  `job="syslog"` (plus `filename`)
- **Journal**: whole journal → `job="conky"`, `app="conky"`, plus `unit`,
  `host`, `identifier`
- **Label contract**: do not rename or add labels. The 404ambitions dashboard
  queries `{project="404ambitions", service=~"$service"}`, and Tempo's
  traces-to-logs link maps `service.name` to the `service` label.
- **UI**: `ssh -L 12345:localhost:12345 <box>`, then http://localhost:12345
- **Validate**: `docker run --rm -v "$PWD/alloy/config:/c:ro" grafana/alloy:v1.20.1 validate /c/config.alloy`

### OpenTelemetry Collector (`otel-collector/config/otel-collector-config.yml`)
- **Receivers**: OTLP, hostmetrics, prometheus, docker_stats
- **Processors**: memory_limiter, resourcedetection, resource/drop-volatile (metrics only), attributes, batch
- **Exporters**: prometheus (metrics, `:8889`), otlp/tempo (traces), debug (logs)
- **Telemetry endpoint**: `:8888` (collector's own metrics)

### ntopng (`ntopng/config/ntopng.conf`)
- **Interfaces**: `-i ${NETWORK_INTERFACE}` and `-i br-monitoring`, set in the
  `command:` of `ntopng/docker-compose.yml` (ntopng does not expand `${...}`
  in `ntopng.conf`)
- **Port**: `--http-port=3000` in `ntopng.conf`. Host network mode, so there is
  no `ports:` mapping; it listens on 3000 on every host interface, no login
- **Storage**: RRD files + SQLite (local, no external DB)
- **Runs in host network mode**: Required for packet capture
- **Data dir**: `ntopng/data/` and `ntopng/lib/`

### Grafana Provisioning
- **Datasources**: `grafana/provisioning/datasources/`
  - `prometheus.yml`: Auto-configures Prometheus datasource
  - `loki.yml`: Auto-configures Loki datasource
- **Dashboards**: `grafana/provisioning/dashboards/` (JSON files)

## Common Development Tasks

### Start/Stop Services

```bash
# Start all services
docker compose up -d

# Start specific service
docker compose up -d [service-name]

# Stop all services
docker compose down

# Restart service after config change
docker compose restart [service-name]
```

### View Logs

```bash
# All services
docker compose logs -f

# Specific service
docker compose logs -f [service-name]

# Tail last 100 lines
docker compose logs --tail=100 [service-name]
```

### Configuration Changes

**For services with hot-reload** (Prometheus, Grafana):
```bash
# Edit config file
nano [service]/config/[config-file]

# Reload without restart (Prometheus only)
curl -X POST http://localhost:9090/-/reload

# Or restart service
docker compose restart [service-name]
```

**For services without hot-reload**:
```bash
# Edit config
nano [service]/config/[config-file]

# Restart service
docker compose restart [service-name]
```

### Adding a New Service

1. Create directory structure:
   ```bash
   mkdir -p new-service/config
   ```

2. Create `new-service/docker-compose.yml`:
   ```yaml
   services:
     new-service:
       image: image-name:tag
       container_name: new-service
       restart: unless-stopped
       ports:
         - "PORT:PORT"
       volumes:
         - ./config:/config
         - ./data:/data
       networks:
         - monitoring
   ```

3. Add to main `docker-compose.yml`:
   ```yaml
   include:
     - path: ./new-service/docker-compose.yml
   ```

4. If the service exposes metrics, add Prometheus scrape job:
   ```yaml
   # prometheus/config/prometheus.yml
   scrape_configs:
     - job_name: 'new-service'
       static_configs:
         - targets: ['new-service:PORT']
   ```

5. Logs are auto-collected by Alloy (Docker logs)

6. Update landing page if user-facing service

### Optional Add-ons

An add-on is a normal service directory whose service has
`profiles: ["<name>"]`. It is listed under `include:` like the rest, but only
starts when `<name>` is in `COMPOSE_PROFILES` in `.env`. n8n is the reference
example:

```bash
make n8n-enable    # add n8n to COMPOSE_PROFILES, generate N8N_ENCRYPTION_KEY, start
make n8n-disable   # stop + remove the container; n8n/data/ and the key are kept
```

- No `${VAR:?}` in add-on compose files. Compose checks it even with the
  profile off, which breaks every `docker compose` command.
- Removing a profile doesn't stop the container. Use
  `docker compose --profile <name> stop <service>`, which is what the disable
  target does.
- Add-on Prometheus jobs are static targets, so they show down while the add-on
  is disabled. Don't add `absent()`/`up == 0` alerts for them. (`dns_sd`
  avoids the down target but logs an ERROR every refresh.)
- Wire the add-on into `setup.sh` (`create_data_dir`), `fix-permissions.sh`
  (`fix_data_dir`), the wizard's "Optional Add-ons" section, `.env.example`
  and the landing page.
- n8n logs carry `project="homelab_v2"` and `service="n8n"` (Alloy label
  contract).

### Adding Prometheus Alerts

1. Edit `prometheus/config/rules/alerts.yml`
2. Add alert rule:
   ```yaml
   groups:
     - name: my_alerts
       interval: 30s
       rules:
         - alert: MyAlert
           expr: metric_name > threshold
           for: 5m
           labels:
             severity: warning
           annotations:
             summary: "Alert description"
             description: "{{ $labels.instance }} details"
   ```

3. Reload Prometheus:
   ```bash
   docker compose restart prometheus
   ```

4. Configure notifications in Grafana → Alerting

### Modifying Loki Log Retention

1. Edit `loki/config/loki-config.yml`:
   ```yaml
   limits_config:
     retention_period: 720h  # Change this (hours)
   ```

2. Restart Loki:
   ```bash
   docker compose restart loki
   ```

### Modifying Prometheus Retention

1. Update `.env`:
   ```bash
   PROMETHEUS_RETENTION=30d  # Change retention
   ```

2. Restart Prometheus:
   ```bash
   docker compose restart prometheus
   ```

### Updating ntopng Network Interface

1. Check available interfaces:
   ```bash
   ip a
   ```

2. Update `.env`:
   ```bash
   NETWORK_INTERFACE=ens18  # Your interface
   ```

3. Recreate ntopng (`restart` does not re-read `.env`):
   ```bash
   docker compose up -d ntopng
   ```

## Data Flow Understanding

### How Logs Flow
```
Container logs → Alloy (Docker API via socket) →
Loki (stores) → Grafana (queries via LogQL)

/var/log/*log, /var/log/syslog, journald → Alloy → Loki
```

### How Metrics Flow
```
Exporter (node-exporter, cadvisor) →
Prometheus (scrapes every 15s) →
Grafana (queries via PromQL)

OR

Application → OTEL Collector (receivers) →
OTEL Collector (exporters) → Prometheus → Grafana
```

### How Traces Flow
```
Application → OTEL Collector (OTLP 4317/4318) → Tempo → Grafana (TraceQL)
Tempo metrics generator → Prometheus (remote write) → service graph, span metrics
```

### How Network Monitoring Works
```
Network packets → ntopng (captures $NETWORK_INTERFACE and br-monitoring in host mode) →
RRD/SQLite (stores) → ntopng Web UI (displays)
```

## Important File Locations

### Configuration Files (tracked in Git)
- `*/config/*.yml` - Service configurations
- `*/config/*.conf` - Additional configs
- `grafana/provisioning/` - Auto-provisioned datasources/dashboards
- `.env.example` - Environment variable template
- `*/docker-compose.yml` - Service definitions

### Data Directories (gitignored)
- `*/data/` - Runtime data
- `*/cache/` - Cache data
- `*/lib/` - Libraries/additional data
- `jellyfin/config/` - Jellyfin metadata
- `nginx-proxy-manager/data/` - NPM configs
- `nginx-proxy-manager/letsencrypt/` - SSL certificates
- `n8n/data/` - n8n workflows, credentials, SQLite DB (included in `make backup`)

## Networking

### Docker Network
- **Name**: `monitoring`
- **Type**: bridge (host-side bridge name `br-monitoring`, captured by ntopng)
- **Subnet**: 172.20.0.0/16
- **Usage**: All services except ntopng

### Service Communication
Services communicate by container name (Docker DNS):
- `http://grafana:3002`
- `http://prometheus:9090`
- `http://loki:3100`
- etc.

### ntopng Special Case
- Uses `network_mode: host` for packet capture
- Accesses services via `localhost:PORT` or `172.20.0.x:PORT`
- Requires `NET_ADMIN` and `NET_RAW` capabilities

## Port Reference

| Service | Port | Protocol | Exposed |
|---------|------|----------|---------|
| Landing Page | 80 | HTTP | Yes |
| Grafana | 3002 | HTTP | Yes |
| Prometheus | 9090 | HTTP | Yes |
| Loki | 3100 | HTTP | Internal |
| OTEL Collector | 4317 | gRPC | Internal |
| OTEL Collector | 4318 | HTTP | Internal |
| OTEL Collector | 8888 | HTTP | Internal |
| OTEL Collector | 8889 | HTTP | Internal |
| Alloy | 12345 | HTTP | Localhost only |
| Tempo | 3200 | HTTP | Internal (network only) |
| Tempo OTLP | 4317/4318 | gRPC/HTTP | Internal (network only, fed by collector) |
| ntopng | 3000 | HTTP | Yes |
| Node Exporter | 9100 | HTTP | Internal |
| cAdvisor | 8080 | HTTP | Yes |
| Portainer | 9000 | HTTP | Yes |
| NPM | 81 | HTTP | Yes |
| NPM | 443 | HTTPS | Yes |
| Jellyfin | 8096 | HTTP | Yes |
| NVIDIA GPU Exporter | 9445 | HTTP | Internal |
| n8n (add-on) | 5678 | HTTP | Yes (when enabled) |

## Troubleshooting Common Issues

### Service Won't Start
```bash
# Check logs
docker compose logs [service-name]

# Check if port is in use
sudo netstat -tlnp | grep [port]

# Check service health
docker compose ps [service-name]
```

### Prometheus Not Scraping
1. Check targets: `http://localhost:9090/targets`
2. Verify service is in `monitoring` network
3. Test connectivity:
   ```bash
   docker exec prometheus ping [target-service]
   ```

### Loki Not Receiving Logs
1. Check Alloy is running: `docker compose ps alloy`
2. Check Alloy logs: `docker compose logs alloy`
3. Check component health in the Alloy UI (`localhost:12345`) and the
   Prometheus target `up{job="alloy"}` (alert `AlloyDown`)
4. Verify Loki datasource in Grafana
5. Test query in Grafana Explore: `{container="prometheus"}`

### ntopng Not Capturing Traffic
1. Verify interface: `ip a`
2. Update `NETWORK_INTERFACE` in `.env`
3. Check ntopng has proper capabilities:
   ```bash
   docker inspect ntopng | grep -A 10 CapAdd
   ```
4. Recreate: `docker compose up -d ntopng`

### OTEL Collector Not Working
1. Check OTEL Collector logs: `docker compose logs otel-collector`
2. Check health endpoint: `curl http://localhost:13133`
3. Verify receivers are accepting data
4. Check exporters are sending to Prometheus/Loki

## Security Notes

### Default Credentials
- Grafana: `admin` / (from `.env`)
- NPM: `admin@example.com` / `changeme` (CHANGE IMMEDIATELY!)
- Portainer: Create on first visit
- Jellyfin: Create on first visit
- n8n (add-on): Create owner on first visit

### No Authentication (Internal Only)
- Prometheus
- Loki
- OTEL Collector
- Alloy
- Tempo
- Node Exporter
- cAdvisor

### Securing Services
Use Nginx Proxy Manager to:
1. Add SSL certificates (Let's Encrypt)
2. Add authentication layers
3. Create reverse proxy rules
4. Restrict access by IP

## Performance Tuning

### Prometheus
- Adjust scrape interval in `prometheus.yml` (trade-off: granularity vs load)
- Reduce retention if disk space limited
- Use recording rules for expensive queries

### Loki
- Adjust `ingestion_rate_mb` and `per_stream_rate_limit` for high-volume logs
- Reduce retention if disk space limited
- Use LogQL filters to reduce query load

### OTEL Collector
- Adjust batch processor `timeout` and `send_batch_size`
- Configure `memory_limiter` to prevent OOM
- Enable/disable specific receivers based on needs

## Best Practices for Modifications

1. **Always edit configs in `*/config/` directories**
2. **Test changes on non-production first**
3. **Back up before major changes**:
   ```bash
   tar czf backup-$(date +%Y%m%d).tar.gz */config/ .env
   ```
4. **Use environment variables** in `.env` instead of hardcoding
5. **Document custom dashboards** in Grafana or export to `grafana/provisioning/dashboards/`
6. **Version control all config changes** in Git
7. **Never commit data directories** (already gitignored)

## Useful Query Examples

### PromQL (Prometheus)
```promql
# CPU usage by container
rate(container_cpu_usage_seconds_total[5m]) * 100

# Memory usage by container
container_memory_usage_bytes / container_spec_memory_limit_bytes * 100

# Disk usage by mount
100 - ((node_filesystem_avail_bytes / node_filesystem_size_bytes) * 100)
```

### LogQL (Loki)
```logql
# All logs from Prometheus container
{container="prometheus"}

# Error logs across all containers
{container=~".+"} |= "error"

# Logs from specific service with level filter
{com_docker_compose_service="grafana"} | json | level="error"
```

## Documentation References

- [README.md](README.md) - Getting started and quick reference
- [SETUP.md](SETUP.md) - Detailed setup instructions
- [ARCHITECTURE.md](ARCHITECTURE.md) - Architecture details and design decisions
- [Grafana Docs](https://grafana.com/docs/)
- [Prometheus Docs](https://prometheus.io/docs/)
- [Loki Docs](https://grafana.com/docs/loki/)
- [OpenTelemetry Docs](https://opentelemetry.io/docs/)

## Development Workflow

When making changes:

1. **Read** relevant config file
2. **Edit** using Edit tool (preserving exact formatting)
3. **Test** by restarting affected service
4. **Verify** service still works (check logs, access UI)
5. **Document** significant changes in comments or docs

When adding features:

1. **Plan** the architecture change
2. **Create** new service directory if needed
3. **Configure** service-specific settings
4. **Integrate** with main compose file
5. **Add monitoring** (Prometheus scrape, Loki collection)
6. **Test** thoroughly
7. **Document** in relevant .md files

## Dependent project: 404ambitions

`~/Projects/404ambitions` (the 404ambitions.com site stack: Ghost, MySQL,
cloudflared) sends its telemetry here instead of running its own Grafana
(decided 2026-09-25). Keep these stable or update both projects together:

- The `monitoring` network name. 404ambitions joins it as an external network.
- The `otel-collector` service name and OTLP HTTP port 4318.
- The `404ambitions-mysql` and `404ambitions-cloudflared` scrape jobs in
  `prometheus/config/prometheus.yml`, which target the `ambitions-*` aliases.
- The collector's `:8889` scrape path (dashboards query `exported_job="ghost"`).
  Collector remote write stays off so metrics are not double-ingested.
- The Loki labels `project`, `service` and `container` that Alloy sets on
  Docker logs (the 404ambitions dashboard log panels).
- The 404ambitions status-reporter probes homelab services by container name
  (`status-reporter/reporter.mjs`). Renaming or replacing a service here
  shows it as down on the public status page until that list is updated.

Start this stack before 404ambitions.
