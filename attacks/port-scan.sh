#!/usr/bin/env bash
# port-scan.sh - Generate a port scan against a monitored endpoint.
# LAB-ONLY. Point TARGET at your own Wazuh-monitored endpoint.
# Requires: nmap (installed on the attacker endpoint, e.g. endpoint-2).
#
# Usage (from the attacker endpoint):
#   TARGET=endpoint-1 ./port-scan.sh
#
# The targeted endpoint must run the tcpdump SYN sensor (endpoints/docker/
# entrypoint.sh) shipping lines to /var/log/iptables.log so Wazuh rule
# 100005 -> 100003 (port scan) fires.

set -uo pipefail

TARGET="${TARGET:-endpoint-1}"

echo "[*] Running SYN scan across common ports against ${TARGET}"
nmap -sS -p 1-1024 -T4 "$TARGET"

echo "[*] Running a faster full sweep to generate more SYN volume"
nmap -sS -p 1-500 -T4 "$TARGET"

echo "[+] Done. Check the Wazuh dashboard for rule 100003 (port scan) / 100005 (SYN sensor)."
