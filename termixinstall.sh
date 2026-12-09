#!/usr/bin/env bash
set -euo pipefail

[[ -z "${1:-}" ]] && { echo "Использование: $0 <домен>"; exit 1; }
DOMAIN="$1"

mkdir -p /opt/termix

cat > /opt/termix/docker-compose.yml <<EOF
services:
  termix:
    image: ghcr.io/termix-ssh/termix:latest
    container_name: termix
    restart: unless-stopped
    ports:
      - "8443:8443"
    volumes:
      - termix-data:/app/data
    environment:
      ENABLE_SSL: "true"
      SSL_PORT: "8443"
      SSL_DOMAIN: "${DOMAIN}"

volumes:
  termix-data:
EOF

echo "Готово: /opt/termix/docker-compose.yml (домен: ${DOMAIN})"
