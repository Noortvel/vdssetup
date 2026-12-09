#!/usr/bin/env bash
set -euo pipefail

PORT=52931

[[ $EUID -eq 0 ]] || { echo "Запустите через sudo"; exit 1; }

# Socket-активация (Ubuntu 22.10+)
if systemctl is-enabled --quiet ssh.socket 2>/dev/null || systemctl is-active --quiet ssh.socket 2>/dev/null; then
    mkdir -p /etc/systemd/system/ssh.socket.d
    printf '[Socket]\nListenStream=\nListenStream=%s\n' "$PORT" \
        > /etc/systemd/system/ssh.socket.d/port.conf
    systemctl daemon-reload
    systemctl restart ssh.socket
else
    # Обычный sshd
    sed -i -E "s/^\s*#?\s*Port\s+.*/Port $PORT/" /etc/ssh/sshd_config
    grep -qE "^\s*Port\s+$PORT" /etc/ssh/sshd_config || echo "Port $PORT" >> /etc/ssh/sshd_config
    sshd -t
    systemctl restart ssh
fi

# UFW
if command -v ufw >/dev/null && ufw status | grep -q "Status: active"; then
    ufw allow "$PORT/tcp"
    ufw delete allow 22/tcp
fi

echo "Готово. SSH на порту $PORT. Проверьте: ssh -p $PORT user@host"
