# Security detection: review notes (2026-10-16)

Adds detection for outside attacks and compromised packages. Falco watches
what processes do on the host and in containers. Grafana alerts on attack and
compromise signals. A new Security dashboard is for reviewing logs.

Status: all of it is running on the box, and none of it is committed.

## Before it's useful: set the webhook

Alerts reach you only after `SECURITY_WEBHOOK_URL` is set in `.env`:

- Slack: the incoming-webhook URL.
- Discord: the webhook URL with `/slack` appended.

Then run `docker compose up -d grafana`.

Until then Grafana fires alerts but can't send them. A test event already
fired and failed to send for this reason.

**Done 2026-10-16:** the Discord URL (`.../slack`) is in `.env` and Grafana has
been recreated. A Falco test alert (`/etc/shadow` read in the grafana
container) went out with no send error logged. Confirm it arrived in Discord.

Grafana sent the earlier `prometheus` test alert while the placeholder URL was
still in place. Grafana won't resend that group (`repeat_interval` is 4h), so
ignore it.

**Alert link port fixed:** `GF_SERVER_ROOT_URL` pointed at `:3000`, which is
ntopng on the host. It's now `:3002`, the published Grafana port. Rule of thumb:
the link host and port must be what you type into the browser.

## What changed

| File | Change |
|---|---|
| `falco/docker-compose.yml` | New Falco service (`0.45.0`, modern eBPF, privileged, `pid: host`, `network_mode: none`) |
| `falco/config/rules.d/homelab.yaml` | Empty place for noise exceptions. Tune here, don't edit the default rules |
| `docker-compose.yml` | Includes Falco under a "Security" section |
| `grafana/provisioning/alerting/contact-points.yml` | `security-webhook` contact point (Slack type) and the notification policy |
| `grafana/provisioning/alerting/security-rules.yml` | Seven alert rules in the Grafana folder "Security" |
| `grafana/provisioning/dashboards/security/security.json` | Security dashboard |
| `grafana/docker-compose.yml` | Passes `SECURITY_WEBHOOK_URL` to Grafana |
| `.env.example`, `CLAUDE.md` | Docs for the above |

### How events flow

```
sshd/sudo/useradd/dpkg -> auth.log, dpkg.log -> Alloy (existing) -> Loki
Falco (syscalls)       -> JSON on stdout     -> Alloy docker source (existing) -> Loki {service="falco"}
Loki / cAdvisor        -> Grafana alert rules -> security-webhook -> Slack/Discord
```

Nothing changed in Alloy, so the label contract is untouched.

### Alerts

| Alert | Fires when | Severity |
|---|---|---|
| SSH/RDP brute force | more than 10 failed SSH/xrdp logins in 5m | critical |
| Login from outside LAN | SSH `Accepted` from outside 192.168.1.x, 172.20.x, 127.x | critical |
| Sudo failure | wrong password, auth failure, or "NOT in sudoers" | warning |
| User or group created/changed | `useradd`/`groupadd`/`usermod`/`passwd`/`chpasswd` | warning |
| Package installed or removed | dpkg `install`/`remove`/`purge`. Upgrades are excluded to keep unattended-upgrades quiet | info |
| Falco detection | any Falco event at Warning or above, grouped by rule and container | critical |
| Falco not running | the cAdvisor series for `falco` is missing or more than 2 minutes stale | critical |

### Dashboard (Grafana, folder "security")

The dashboard has five panels:

- failed SSH/RDP logins by source IP
- Falco events by rule
- Falco event log
- logins, sudo and account changes
- dpkg package changes

## What was verified

- Falco loads the modern eBPF probe with no errors. Mounting tracefs removed the TOCTOU warnings it logged at first.
- Reading `/etc/shadow` inside the prometheus container produced a Falco event (`Read sensitive file untrusted`, Warning). It showed up in Loki and fired "Falco detection" in Grafana.
- Every alert query and dashboard query runs against Loki without errors.
- Grafana provisions the alerting files with no errors.
- After the first start, Falco's only event was the test above, so there's no noise so far.

### Bugs fixed during testing

- An empty webhook URL fails Grafana's provisioning check and stops Grafana. Compose now defaults the variable to a placeholder URL, so Grafana keeps running and only the sends fail.
- "Falco not running" fired while Falco was up. Recreating the container left a stale cAdvisor series behind. The query now takes `max()` across series, and the alert has stayed quiet since.

## Not yet tested (do this after setting the webhook)

Run these on the server itself, in a host shell (at the machine or over SSH),
not inside a container. The alerts read the host's own `/var/log/auth.log` and
`/var/log/dpkg.log`. The SSH test is the only exception: run it from another
LAN machine.


- [ ] In Grafana, go to Alerting > Contact points > `security-webhook` > Test. A message should arrive.
- [ ] From another LAN machine: `for i in $(seq 12); do ssh -o BatchMode=yes -o ConnectTimeout=3 nosuchuser@192.168.1.241 true; done`. Brute force should fire.
- [ ] `sudo useradd sectest && sudo userdel sectest`. User or group created/changed should fire.
- [ ] `sudo -k; sudo -S true <<< wrong`. Sudo failure should fire.
- [ ] `sudo apt install -y sl && sudo apt remove -y sl`. Package alert should fire. Don't use `--reinstall`: dpkg logs it as `upgrade`, which is excluded.
- [ ] `docker stop falco`, wait about 5 minutes, and Falco not running should fire. Then run `docker compose up -d falco`.
- [ ] After about 24 hours, check the dashboard for noisy Falco rules and add exceptions in `falco/config/rules.d/homelab.yaml`.

I couldn't view the rules in Grafana's UI because the admin password in `.env` doesn't match the live one. Grafana only reads it the first time it starts. To reset it, run `docker exec -it grafana grafana cli admin reset-admin-password '<new>'`, then put the same value in `.env`.

## Behavior to know about

- `contact-points.yml` replaces Grafana's whole notification policy tree, so every Grafana-managed alert goes to this webhook. The Prometheus rules in `prometheus/config/rules/alerts.yml` still notify nobody, because there's no Alertmanager.
- Traces (Tempo) don't help with this. They only cover requests inside apps that send traces (Ghost, n8n), not host activity.
- The first Falco start left an unused `homelab_v2_default` Docker network. Remove it with `docker network rm homelab_v2_default`. I wasn't permitted to remove it.

## Bigger risks this doesn't fix

Alerts don't close these gaps. Tightening them would be a separate piece of work:

- Services anyone on the LAN can open without logging in: Prometheus `:9090`, cAdvisor `:8080`, ntopng `:3000` (`--disable-login=1`).
- Nginx Proxy Manager's default credentials, if they were never changed.
- xrdp listens on `:3389` on all interfaces. Failed RDP logins count toward the brute-force alert.

## Left out on purpose

- **auditd on the host:** Falco already covers syscall-level detection. Add auditd if you want a forensic trail.
- **Package file integrity (`dpkg --verify`/debsums):** skipped at your request. Falco's write-below-binary-dir rule catches the live case.
- **ntopng alerting:** the community edition has no usable export. Use ntopng for manual traffic review.
- **Falcosidekick and Falco Prometheus metrics:** not needed while every event already lands in Loki.
- **Unrelated finding:** `/var/log/syslog` is ingested twice, once by the `varlogs` glob and once by the `syslog` job.
