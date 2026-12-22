#!/usr/bin/env bash
#
# install-agent.sh — register and start the Wazuh agent on an endpoint.
# Run as root on each Linux endpoint you want to monitor.
#
# Usage:
#   MANAGER_IP=<manager-ip> AGENT_NAME=<hostname> ./install-agent.sh
#
set -euo pipefail

MANAGER_IP="${MANAGER_IP:-10.0.0.10}"
AGENT_NAME="${AGENT_NAME:-$(hostname)}"
WAZUH_VERSION="4.7.5"

echo "[*] Installing Wazuh agent ${WAZUH_VERSION}..."
curl -sO https://packages.wazuh.com/4.x/apt/pool/main/w/wazuh-agent/wazuh-agent_${WAZUH_VERSION}-1_amd64.deb
sudo WAZUH_MANAGER="${MANAGER_IP}" WAZUH_AGENT_NAME="${AGENT_NAME}" dpkg -i ./wazuh-agent_${WAZUH_VERSION}-1_amd64.deb

echo "[*] Enabling and starting agent..."
sudo systemctl daemon-reload
sudo systemctl enable wazuh-agent
sudo systemctl start wazuh-agent

echo "[+] Agent '${AGENT_NAME}' registered to ${MANAGER_IP}."
echo "    Verify it shows 'Active' in the Wazuh dashboard under Agents."
