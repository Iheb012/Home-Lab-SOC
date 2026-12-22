# Home Lab SOC

A self-contained Security Operations Center lab: Wazuh SIEM in Docker, multiple
monitored Linux endpoints, custom detection rules, and self-generated attacks to
prove the detections work.

## Architecture

```
[ Attacker box ] -- hydra / nmap --> [ Endpoint 1 ]  \
                                          [ Endpoint 2 ]  --> Wazuh Agent --> [ Wazuh Manager ]
                                          [ Endpoint 3 ]  /                         |
                                                                                   v
                                                                         [ Wazuh Indexer ]
                                                                                   |
                                                                                   v
                                                                         [ Wazuh Dashboard :443 ]
```

- **SIEM:** Wazuh single-node (Manager + Indexer + Dashboard) via Docker Compose.
- **Endpoints:** 2–3 Linux hosts running the Wazuh agent + OpenSSH.
- **Attack tooling:** hydra (SSH brute-force), nmap (port scan).

## Quick Start

**First, create your secrets** (once, Docker must be running):
```powershell
.\setup-secrets.ps1
```
It writes `.env`, `wazuh.yml` and `internal_users.yml`. Git ignores all three.
On other platforms, copy the `.example` files and replace the placeholders.

**Easiest path (Windows):** use the launcher from the project root —
```powershell
.\lab.ps1 up       # generate certs (first run) + start SIEM + build & enroll endpoints
.\lab.ps1 attack   # run the SSH brute-force + port scan to trigger alerts
```
Then open `https://localhost:443` (user `admin`, password: `INDEXER_PASSWORD` in `.env`) and filter
`rule.id: (100001 or 100002 or 100003 or 100004 or 100005)`.

**Manual steps** (any platform):
1. Generate indexer certs: `docker compose -f generate-indexer-certs.yml run --rm generator`
   (output lands in `config/wazuh_indexer_ssl_certs/`).
2. Ensure host `vm.max_map_count=262144` (Docker Desktop on Windows ships this by default).
3. `docker compose up -d`
4. Log into the dashboard at `https://localhost:443` (user `admin`, password: `INDEXER_PASSWORD` in `.env`).
5. Build & start the monitored endpoints (they auto-enroll to the manager):
   `cd endpoints && docker compose up -d --build`
   - Endpoint images bake in `nmap` + `hydra` (attacker tooling) and a lab
     user `socuser` (password `S0cus3rPw!`); `root` password is `changeme`.
     These are deliberately weak, lab-only passwords. The endpoints publish no
     ports. Never reuse them on a real or internet-facing machine.
   - Because endpoints keep their hostname across rebuilds, remove the stale
     agent entries on the manager first or they fail to re-enroll:
     `docker exec homelabsoc-wazuh.manager-1 /var/ossec/bin/manage_agents -r <id>`
     (repeat for each endpoint id), then recreate the containers.

See `REPORT.md` for the full walkthrough and `plan.md` for the day-by-day build plan.

## Running the attacks (proof of detection)

From the **attacker endpoint** (`endpoint-2`, which has `nmap` + `hydra`):

```bash
# SSH brute-force -> rules 100001 (brute-force) + 100004 (root) / 100002 (socuser win)
docker cp attacks/brute-force-ssh.sh endpoint-2:/tmp/
docker exec endpoint-2 sh -c "TARGET=endpoint-1 USER=root /tmp/brute-force-ssh.sh"
docker exec endpoint-2 sh -c "TARGET=endpoint-1 USER=socuser /tmp/brute-force-ssh.sh"

# Port scan -> rules 100005 (SYN sensor) + 100003 (port scan)
docker cp attacks/port-scan.sh endpoint-2:/tmp/
docker exec endpoint-2 sh -c "TARGET=endpoint-1 /tmp/port-scan.sh"
```

Confirm in the dashboard (Security Events / Discover, filter `rule.id: (100001 or 100002 or 100003 or 100004 or 100005)`)
or via the indexer API.

## Configuration Notes (Wazuh 4.7.5 single-node)

The official single-node `wazuh_manager.conf` ships with a commented-out
`<active-response>` placeholder, which makes `wazuh-analysisd` fail to start
(Error 1103: `etc/shared/ar.conf`). The working fix applied here:

- `config/ossec.fixed.conf` — full `ossec.conf` with valid `<active-response>`
  blocks mounted at `/var/ossec/etc/ossec.conf`.
- `config/ar.conf` — mounted at `/var/ossec/etc/shared/ar.conf`.
- Custom rules/decoders mounted read-only from `wazuh-config/`.

**Do not mount the stock `wazuh_manager.conf`**: it breaks
the manager. If the manager fails to start, remove the `homelabsoc_wazuh_etc`
volume and recreate so config regenerates cleanly.

## Detection Rules

Custom rules live in `wazuh-config/local_rules.xml`. They chain from the
**actual** Wazuh 4.7.5 stock rules that fire for this log format:

- Failed SSH password → stock rule **5760** (`sshd: authentication failed`)
- Successful SSH auth → stock rules **5715 / 40112** (group `authentication_success`)

| Rule ID | Name                    | Trigger logic                                                                 | Severity |
|---------|-------------------------|-------------------------------------------------------------------------------|----------|
| 100001  | SSH brute-force         | >= 6 failed SSH auths (rule 5760) from one IP in 120s                         | 10       |
| 100002  | Successful login (win)  | Successful SSH auth (`authentication_success` group) from an attacking source | 12       |
| 100003  | Port scan               | >= 10 inbound TCP SYN packets (rule 100005) from one IP in 60s                | 9        |
| 100004  | Direct root login       | Successful direct root SSH login                                              | 8        |

> Note: an earlier version chained 100001/100002/100004 from stock rules
> 5710/5712. In Wazuh 4.7.5 those sids do **not** fire for the standard
> `auth.log` "Failed/Accepted password" lines (5710 is a different message and
> 5712/5715's `^Accepted` anchor never matches the timestamp-prefixed log line),
> so the custom rules silently never triggered. They were re-chained to 5760 /
> the `authentication_success` group and verified end-to-end.

## Attacks & Results

Run the attack scripts against a monitored endpoint, then confirm alerts in the
dashboard.

| Attack            | Script                  | Expected alert(s)         | Screenshot |
|-------------------|-------------------------|---------------------------|------------|
| SSH brute-force   | `attacks/brute-force-ssh.sh` | 100001 (+100002 on win) | screenshots/brute-force.png |
| Port scan         | `attacks/port-scan.sh`       | 100003 (+100005 sensor) | screenshots/port-scan.png |

> The attack scripts run **from the attacker endpoint** (e.g. `endpoint-2`, which
> has `nmap` + `hydra` installed). Example: `TARGET=endpoint-1 USER=root ./brute-force-ssh.sh`.
> `screenshots/all-custom-rules.png` shows all five custom rules (100001–100005)
> firing in the Wazuh Dashboard / Discover view.

## False-Positive Tuning

- **100001 (brute-force):** threshold is 6 failures / 120s. In the lab this is
  aggressive enough to fire on a single `hydra` run but quiet for normal use.
  Raise `frequency`/`timeframe` or `ignore` repeated-src noise for busier
  endpoints. Add `<white_list>IP</white_list>` in `ossec.conf` for known-good
  scanners/health checks.
- **100002 (successful login):** fires on *every* success in the
  `authentication_success` group, so on a busy box it is noisy. In production
  scope it to post-brute-force by chaining from stock **40112** instead of the
  whole group (the lab keeps the broader form so it is demonstrable).
- **100004 (root login):** only meaningful if direct root SSH is disabled in
  hardening. Expect noise where root login is permitted.
- **100003 (port scan):** relies on the custom `tcpdump-syn` / `tcpdump-syn-fields`
  decoder (`wazuh-config/local_decoder.xml`), which extracts `srcip/dstip/dstport`
  from tcpdump SYN-capture lines shipped by the endpoint sensor. The endpoints
  (`endpoints/docker/`) run `tcpdump` (needs `NET_ADMIN`/`NET_RAW`) and forward
  inbound SYN packets to `/var/log/iptables.log`, which the agent monitors. Rule
  **100005** (level 3) flags each SYN; **100003** (level 9) fires when >= 10 SYNs
  from the same source hit in 60s — i.e. an nmap-style scan. To tune, raise
  `frequency`/`timeframe` or `ignore` known-good scanners (e.g. internal vuln
  scanners).

### Verification (proven in this lab)
`attacks/brute-force-ssh.sh` (8 bad + 1 good login) produced:
`5760` xN → **100001** (brute-force) → success → **100004** (root) / **100002**
(non-root user). All three custom alerts confirmed in the Wazuh indexer.

Port scan verified with `nmap -sS -p 1-300 endpoint-1` from endpoint-2:
tcpdump SYN lines → **100005** (x100s) → **100003** fired 168× in a single scan,
each carrying `data.srcip` (scanner), `data.dstip`, and the scanned `data.dstport`.

## Deliverable Checklist

- [x] `docker-compose.yml` — reproducible Wazuh stack
- [x] 3+ custom detection rules (100001/100002/100003/100004)
- [x] Attack scripts confirmed firing alerts (brute-force 100001/100002/100004)
- [x] Port-scan detection (100003) wired end-to-end via tcpdump sensor + decoder
- [x] Writeup of alert triggers + tuning notes
- [x] Screenshots as evidence (screenshots/*.png)
