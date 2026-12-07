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
  - Receives: OTLP (gRPC/HTTP) and its own `:8888` metrics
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

### Search & Scraping (Claude Desktop MCP backends)
- **SearXNG** (port 8081): Metasearch with JSON API (`/search?format=json`).
  `searxng/config/settings.yml` is mounted file-only `:ro` (a dir mount gets
  chowned to UID 977). Limiter off, so LAN only. `SEARXNG_SECRET` in `.env`.
- **Firecrawl** (port 3003 → container 3002): Scrape/crawl/search API, no auth,
  LAN only. Its `/search` uses SearXNG (`SEARXNG_ENDPOINT`). Redis, RabbitMQ,
  Postgres and Playwright sit on the private `firecrawl` network; only
  `firecrawl-api` joins `monitoring`. No persistent volumes (queue only).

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
- **System logs**: `/var/log/*log` → `job="varlogs"` (plus `filename`; this
  glob covers `/var/log/syslog` too, so there is no separate syslog job)
- **Journal**: whole journal → `job="conky"`, `app="conky"`, plus `unit`,
  `host`, `identifier`
- **Label contract**: do not rename or add labels. The 404ambitions dashboard
  queries `{project="404ambitions", service=~"$service"}`, and Tempo's
  traces-to-logs link maps `service.name` to the `service` label.
- **UI**: `ssh -L 12345:localhost:12345 <box>`, then http://localhost:12345
- **Validate**: `docker run --rm -v "$PWD/alloy/config:/c:ro" grafana/alloy:v1.20.1 validate /c/config.alloy`

### OpenTelemetry Collector (`otel-collector/config/otel-collector-config.yml`)
- **Receivers**: OTLP, prometheus (self-scrape of `:8888`). Host and container
  metrics come from node-exporter and cAdvisor, not the collector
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

General Docker/Prometheus/Loki how-to lives in README.md and ARCHITECTURE.md.
Project-specific rules:

- **New service**: own directory (`docker-compose.yml`, `config/`, gitignored
  `data/`), add it to `include:` in the root `docker-compose.yml`, put it on the
  `monitoring` network, add a Prometheus scrape job if it exposes metrics, and
  add data-dir ownership to `fix-permissions.sh` (`setup.sh` calls it). Docker
  logs are collected by Alloy automatically. Update the landing page if it's
  user-facing.
- **`.env` changes** need `docker compose up -d <service>`; `restart` does not
  re-read `.env` (e.g. `NETWORK_INTERFACE` for ntopng).
- **Prometheus rules** in `prometheus/config/rules/alerts.yml` evaluate but
  notify nobody (no Alertmanager). Alerts that must reach someone go in
  `grafana/provisioning/alerting/`.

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
- Wire the add-on into `fix-permissions.sh` (`fix_data_dir`; `setup.sh` calls
  it), the wizard's "Optional Add-ons" section, `.env.example` and the landing
  page.
- n8n logs carry `project="homelab_v2"` and `service="n8n"` (Alloy label
  contract).

## Networking

### Docker Network
- **Name**: `monitoring`
- **Type**: bridge (host-side bridge name `br-monitoring`, captured by ntopng)
- **Subnet**: 172.20.0.0/16
- **Usage**: All services except ntopng

Services reach each other by container name and container port (e.g.
`http://grafana:3000`, not the host port 3002).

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
| SearXNG | 8081 | HTTP | Yes |
| Firecrawl API | 3003 | HTTP | Yes |

## Documentation

- [README.md](README.md): getting started, service URLs, alerting setup
- [SETUP.md](SETUP.md): detailed setup and troubleshooting
- [ARCHITECTURE.md](ARCHITECTURE.md): data flows, security, design decisions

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
