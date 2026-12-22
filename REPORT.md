# Home Lab SOC — Final Report

**Project:** Self-contained Security Operations Center lab
**Stack:** Wazuh 4.7.5 (single-node Docker) · 3 monitored Linux endpoints · custom detection rules
**Date:** 2026-07-20
**Status:** ✅ Complete — all four planned detections proven end-to-end, reproducible from a clean build.

---

## 1. Objective

Build a Home Lab SIEM that detects and alerts on common network attacks. Extend
prior Network-Copilot anomaly-detection work into hands-on detection engineering:
stand up Wazuh, feed it logs from multiple endpoints, write custom detection
rules for real attacks (SSH brute-force, port scans), generate those attacks
ourselves, confirm the alerts fire, and tune out false positives.

---

## 2. Architecture

```
[ endpoint-2 : attacker ] -- hydra / nmap --> [ endpoint-1 ]  \
[ endpoint-1 ]  -- sshd + tcpdump SYN sensor --> Wazuh Agent --> [ Wazuh Manager ]
[ endpoint-3 ]  --------------------------------------------> [ (analysisd)    ]
                                                                     |
                                                          [ Wazuh Indexer ] -> [ Dashboard :443 ]
```

- **SIEM:** Wazuh single-node — Manager (rule engine + enrollment), Indexer
  (OpenSearch), Dashboard — deployed via `docker-compose.yml` on an external
  network `homelabsoc_default`.
- **Endpoints:** 3 × Ubuntu 20.04 containers running the Wazuh agent + OpenSSH +
  `tcpdump`. `endpoint-2` additionally carries `nmap` + `hydra` as the attacker box.
- **Attack tooling:** `hydra` (SSH brute-force), `nmap` (SYN port scan).

### Why Wazuh over raw ELK
Wazuh ships with a built-in ruleset, decoders, agent management, and a dashboard,
giving a far faster path to working detections than assembling ELK from scratch.

---

## 3. How to Run

There are two ways to run the lab:

1. **One-command launcher** (recommended) — `lab.ps1` handles the entire
   lifecycle on Windows (generate certs, start the SIEM, build & enroll the
   endpoints, run the attacks, show status). See §3.1.
2. **Manual Docker Compose steps** — for understanding or non-Windows hosts.
   See §3.2–§3.6.

### 3.1 The launcher (`lab.ps1`)

Run from the **project root** (`Home Lab SOC\`). Actions:

| Command                | What it does |
|------------------------|--------------|
| `.\lab.ps1 up`         | First run: generate indexer certs. Then start the SIEM, build & start the 3 endpoints, clear stale agent entries, and restart endpoints so they enroll cleanly. Ends with the dashboard URL. |
| `.\lab.ps1 attack`     | Copies the attack scripts into `endpoint-2` and runs the SSH brute-force (root + socuser) and the nmap port scan. |
| `.\lab.ps1 status`     | Shows running containers + enrolled agents. |
| `.\lab.ps1 down`       | Stops & removes all containers (keeps volumes + certs). |
| `.\lab.ps1 reset`      | Full teardown including volumes (certs kept) — clean slate. |
| `.\lab.ps1 logs`       | Tails the manager + endpoint-1 logs. |

**Typical first-run session:**
```powershell
cd "C:\path\to\Home Lab SOC"
.\lab.ps1 up        # wait ~2-3 min for the stack to come up
.\lab.ps1 attack    # generate the attacks -> triggers the alerts
```
Then open `https://localhost:443` and filter
`rule.id: (100001 or 100002 or 100003 or 100004 or 100005)`.

> The launcher wraps the re-enrollment gotcha automatically: on every `up` it
> removes stale agent entries from the manager before the endpoints start, so
> rebuilds always re-enroll cleanly.

### 3.2 Prerequisites
- **Docker Desktop** (Windows) running. Host `vm.max_map_count=262144`
  (Docker Desktop ships this by default — verify with
  `docker info | findstr max-map`).
- **~4 GB RAM** free for the Wazuh stack (manager + indexer + dashboard).
- PowerShell 5.1+ (built into Windows) for `lab.ps1`. For manual steps, a shell
  with `docker compose` v2.

### 3.3 Bring up the SIEM (manual)
```bash
# From the project root:
# 1. Generate indexer TLS certs (one time; output -> config/wazuh_indexer_ssl_certs/)
docker compose -f generate-indexer-certs.yml run --rm generator

# 2. Start Wazuh (manager + indexer + dashboard)
docker compose up -d

# 3. Confirm health, then open the dashboard
docker ps                                                       # 3 wazuh containers "Up"
curl -sk -o /dev/null -w "%{http_code}\n" https://localhost:443   # -> 302 (login redirect)
#    Dashboard: https://localhost:443   (user `admin`, password: `INDEXER_PASSWORD` in `.env`)
```
The manager config, rules, and decoder are mounted read-only from
`config/ossec.fixed.conf`, `wazuh-config/local_rules.xml`, and
`wazuh-config/local_decoder.xml`.

### 3.4 Bring up the monitored endpoints (manual)
```bash
cd endpoints
docker compose up -d --build
```
The endpoint image (`endpoints/docker/Dockerfile`) is pre-baked with:
- the **Wazuh agent** (auto-enrolls to `wazuh.manager`),
- a **`tcpdump` SYN-capture sensor** → `/var/log/iptables.log` (port-scan source;
  needs `NET_ADMIN`/`NET_RAW`, set in `endpoints/docker-compose.yml`),
- **`nmap` + `hydra`** (attacker tooling, used from `endpoint-2`),
- a lab user **`socuser`** (password `S0cus3rPw!`); **`root`** password is
  `changeme`; `PermitRootLogin yes` and `PasswordAuthentication yes` are enabled.

> **Re-enrollment gotcha:** endpoints keep their hostname across rebuilds.
> Before recreating them, remove the stale agent entries on the manager or they
> fail to re-enroll ("Duplicate agent name"):
> ```bash
> docker exec homelabsoc-wazuh.manager-1 /var/ossec/bin/manage_agents -l   # list ids
> docker exec homelabsoc-wazuh.manager-1 /var/ossec/bin/manage_agents -r <id>
> ```
> Repeat per endpoint id, then `docker compose up -d` again. (The launcher does
> this for you.)

### 3.5 Generate the attacks (proof of detection)
Run from the **attacker endpoint** (`endpoint-2`, which has `nmap` + `hydra`):
```bash
# SSH brute-force -> 100001 (brute-force) + 100004 (root) / 100002 (socuser win)
docker cp attacks/brute-force-ssh.sh endpoint-2:/tmp/
docker exec endpoint-2 sh -c "TARGET=endpoint-1 USER=root    /tmp/brute-force-ssh.sh"
docker exec endpoint-2 sh -c "TARGET=endpoint-1 USER=socuser /tmp/brute-force-ssh.sh"

# Port scan -> 100005 (SYN sensor) + 100003 (port scan)
docker cp attacks/port-scan.sh endpoint-2:/tmp/
docker exec endpoint-2 sh -c "TARGET=endpoint-1 /tmp/port-scan.sh"
```
(Or simply `.\lab.ps1 attack`.)

### 3.6 Confirm the alerts
- **Dashboard:** *Security Events* / *Discover*, filter
  `rule.id: (100001 or 100002 or 100003 or 100004 or 100005)`.
  Screenshots: `screenshots/all-custom-rules.png`, `brute-force.png`, `port-scan.png`.
- **Indexer API:**
  ```bash
  curl -sk -u admin -XPOST \
    'https://wazuh.indexer:9200/wazuh-alerts-*/_search' \
    -H 'Content-Type: application/json' \
    -d '{"query":{"term":{"rule.id":"100003"}},"size":1}'
  ```
- **CLI status:** `.\lab.ps1 status` shows enrolled agents; the manager log
  (`/var/ossec/logs/ossec.log`) shows decoder/rule loads.

---



## 4. Detection Rules

Custom rules live in `wazuh-config/local_rules.xml`; the port-scan decoder in
`wazuh-config/local_decoder.xml`. Never edit the stock rules — custom rules chain
from the **actual** Wazuh 4.7.5 sids that fire for this log format:

- Failed SSH password → stock **5760** (`sshd: authentication failed`)
- Successful SSH auth → group **`authentication_success`** (rules 5715 / 40112)

| Rule ID | Name                   | Trigger logic                                                                        | Severity |
|---------|------------------------|-------------------------------------------------------------------------------------|----------|
| 100001  | SSH brute-force        | ≥ 6 failed SSH auths (rule 5760) from one IP in 120 s                               | 10       |
| 100002  | Successful login (win) | Successful SSH auth (`authentication_success`) from an attacking source              | 12       |
| 100003  | Port scan              | ≥ 10 inbound TCP SYN (rule 100005) from one source in 60 s                          | 9        |
| 100004  | Direct root login      | Successful direct root SSH login                                                    | 8        |
| 100005  | SYN sensor (base)      | Each inbound TCP SYN captured by the endpoint tcpdump sensor                         | 3        |

### Port-scan detection design
Containers cannot read the kernel log ring buffer (`/proc/kmsg` is not permitted)
and `iptables -j LOG` → rsyslog does not deliver inside a container. The working
approach is a `tcpdump` capture (requires `NET_ADMIN`/`NET_RAW`, set in
`endpoints/docker-compose.yml`) of inbound SYN packets, with the entrypoint
prepending a syslog header so the agent's `syslog` predecoder tags the lines with
`program_name: tcpdump`. The custom decoder extracts `srcip/dstip/dstport`, and
100003 correlates many SYNs from one source.

> **Decoder note (Wazuh 4.7.5 gotcha):** the field-extracting `<regex>` must live
> in a **child** decoder with `<parent>` and use **`type="pcre2"`** — a
> `prematch`-only decoder never matched these syslog-wrapped lines, and combining
> `program_name`+`regex`+`order` in one decoder throws error 2107.

---

## 5. Verification (all rules proven in the indexer)

Generated from `endpoint-2 → endpoint-1` (hydra root + socuser, then nmap):

| Rule   | Fired | Notes |
|--------|-------|-------|
| 100001 | ✓     | brute-force burst (root + socuser) |
| 100002 | ✓     | successful `socuser` login after the burst |
| 100003 | ✓     | 275 alerts in one nmap sweep (per-source via `same_source_ip`) |
| 100004 | ✓     | direct root login (`root:changeme`) |
| 100005 | ✓     | ~2,488 SYN packets captured (sensor) |

---

## 6. False-Positive Tuning

- **100001 (brute-force):** threshold 6 failures / 120 s — aggressive enough to
  fire on a single `hydra` run, quiet for normal use. Raise `frequency`/`timeframe`
  or add `<white_list>` for known-good scanners.
- **100002 (successful login):** fires on *every* `authentication_success`. In
  production, chain from stock **40112** (failures-followed-by-success) instead of
  the whole group so it only fires post-brute-force.
- **100004 (root login):** only meaningful where direct root SSH is otherwise
  disabled.
- **100003 (port scan):** needs the tcpdump sensor; tune `frequency`/`timeframe`
  or `ignore` known-good vuln scanners on busy networks.

---

## 7. Key Engineering Decisions & Lessons

1. **Wazuh over ELK** — faster path to working detections.
2. **Custom rules chain from real sids** (5760 / `authentication_success`), not the
   legacy 5710/5712 which don't fire for this log format in 4.7.5.
3. **tcpdump sensor** instead of kernel/iptables logging (container constraint).
4. **Decoder parent/child + pcre2** is required for field extraction here.
5. **Re-enrollment** must clear stale agent entries after any endpoint rebuild.
6. **`<logall>`** left `no` in production config (was enabled only for debugging).

---

## 8. Repo Layout

```
home-lab-soc/
├── docker-compose.yml            # Wazuh stack (manager/indexer/dashboard)
├── generate-indexer-certs.yml    # cert generation
├── lab.ps1                       # one-command Windows launcher (up/down/reset/status/attack/logs)
├── config/                       # manager ossec.conf, ar.conf, dashboard/indexer configs
├── wazuh-config/
│   ├── local_rules.xml           # custom rules 100001–100005
│   └── local_decoder.xml         # tcpdump-syn decoder (srcip/dstip/dstport)
├── endpoints/
│   ├── docker-compose.yml        # 3 endpoints (NET_ADMIN/NET_RAW), external network
│   ├── docker/
│   │   ├── Dockerfile            # Ubuntu + agent + sshd + tcpdump + nmap + hydra + socuser
│   │   └── entrypoint.sh         # sshd + tcpdump SYN sensor + agent
│   └── install-agent.sh          # bare-metal/VM agent registration (alt path)
├── attacks/
│   ├── brute-force-ssh.sh        # hydra SSH brute-force (run from endpoint-2)
│   └── port-scan.sh              # nmap SYN scan (run from endpoint-2)
├── screenshots/                  # dashboard evidence (all-custom-rules/brute-force/port-scan)
├── README.md                     # setup, rules, tuning
├── plan.md                       # original week-by-week plan
└── context.md                    # project context
```

---

## 9. Deliverable Checklist

- [x] Reproducible `docker-compose` Wazuh stack
- [x] 4+ custom detection rules (100001 / 100002 / 100003 / 100004, +100005 sensor)
- [x] Attack scripts that fire alerts (brute-force + port scan, from the endpoints)
- [x] Port-scan detection wired end-to-end (tcpdump sensor + decoder)
- [x] Writeup of alert triggers + false-positive tuning
- [x] Dashboard screenshots as evidence
- [x] Fully reproducible from a clean `docker compose up -d --build`
