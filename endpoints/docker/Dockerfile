# Endpoint container: Ubuntu + OpenSSH + Wazuh agent (version-pinned to manager).
# The agent is started via wazuh-control (no systemd needed in container).
ARG WAZUH_VERSION=4.7.5
FROM ubuntu:20.04

ENV DEBIAN_FRONTEND=noninteractive \
    WAZUH_VERSION=4.7.5 \
    WAZUH_MANAGER=wazuh.manager

RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates curl gnupg apt-transport-https openssh-server rsyslog iptables tcpdump nmap hydra \
    && mkdir -p /var/run/sshd /usr/share/keyrings \
    && curl -s https://packages.wazuh.com/key/GPG-KEY-WAZUH | \
        gpg --no-default-keyring --keyring gnupg-ring:/usr/share/keyrings/wazuh.gpg --import \
    && chmod 644 /usr/share/keyrings/wazuh.gpg \
    && echo "deb [signed-by=/usr/share/keyrings/wazuh.gpg] https://packages.wazuh.com/4.x/apt/ stable main" \
        > /etc/apt/sources.list.d/wazuh.list \
    && apt-get update \
    && WAZUH_MANAGER=${WAZUH_MANAGER} apt-get install -y wazuh-agent=${WAZUH_VERSION}-1 \
    && apt-get clean && rm -rf /var/lib/apt/lists/*

# Point the agent at the manager (overridable at runtime via WAZUH_MANAGER env).
RUN sed -i "s|<address>.*</address>|<address>${WAZUH_MANAGER}</address>|" /var/ossec/etc/ossec.conf

# Forward SSH/auth + tcpdump SYN-capture logs to the agent.
# The wazuh-agent deb ships an ossec.conf with several <ossec_config> blocks,
# so we append our own clean block at the end of the file (Wazuh accepts
# multiple <ossec_config> roots). Idempotent: skip if already present.
RUN if ! grep -q '/var/log/auth.log' /var/ossec/etc/ossec.conf; then \
      printf '\n<ossec_config>\n  <localfile>\n    <log_format>syslog</log_format>\n    <location>/var/log/auth.log</location>\n  </localfile>\n  <localfile>\n    <log_format>syslog</log_format>\n    <location>/var/log/iptables.log</location>\n  </localfile>\n</ossec_config>\n' >> /var/ossec/etc/ossec.conf; \
    fi

# Lab user used by the brute-force attack to demonstrate rule 100002
# (successful non-root login). Password is intentionally weak for the demo.
RUN useradd -m -s /bin/bash socuser 2>/dev/null || true \
    && echo 'socuser:S0cus3rPw!' | chpasswd

COPY entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

EXPOSE 22
ENTRYPOINT ["/entrypoint.sh"]
