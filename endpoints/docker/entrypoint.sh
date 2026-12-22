#!/usr/bin/env bash
# Start SSH and the Wazuh agent, then tail logs (no systemd needed).
set -e

# Allow password auth for the lab (brute-force attacks need it)
sed -i 's/^#\?PasswordAuthentication.*/PasswordAuthentication yes/' /etc/ssh/sshd_config
sed -i 's/^#\?PermitRootLogin.*/PermitRootLogin yes/' /etc/ssh/sshd_config
echo "root:changeme" | chpasswd

# Ensure the lab user exists (used to demo rule 100002 — successful non-root login)
id socuser >/dev/null 2>&1 || useradd -m -s /bin/bash socuser
echo "socuser:S0cus3rPw!" | chpasswd

# Ensure auth.log exists (owned by syslog so rsyslog can write) so Wazuh can read SSH events
touch /var/log/auth.log
chown syslog:adm /var/log/auth.log
chmod 640 /var/log/auth.log
mkdir -p /var/spool/rsyslog

# Port-scan detection: capture inbound TCP SYN packets with tcpdump and write
# them to /var/log/iptables.log for the Wazuh agent (rule 100003). The
# container cannot read the kernel log ring buffer, so tcpdump (NET_ADMIN /
# NET_RAW) is used as the capture source instead of iptables -j LOG.
touch /var/log/iptables.log
chown syslog:adm /var/log/iptables.log
chmod 640 /var/log/iptables.log
/usr/sbin/tcpdump -i eth0 -n \
    'tcp[tcpflags] & tcp-syn != 0 and not host 172.18.0.1' \
    -l -tttt 2>/dev/null | \
    sed -u "s/^/$(date '+%b %e %H:%M:%S') $(hostname) tcpdump: /" \
    > /var/log/iptables.log &
rm -f /run/rsyslogd.pid
/usr/sbin/rsyslogd

/usr/sbin/sshd
rm -rf /var/ossec/var/start-script-lock
/var/ossec/bin/wazuh-control start

# Keep container alive; follow agent + auth logs
tail -F /var/ossec/logs/ossec.log /var/log/auth.log 2>/dev/null
