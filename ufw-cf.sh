#!/usr/bin/env bash
# Ubuntu/Debian: UFW + только IP Cloudflare на нужных портах.
# Идемпотентно, БЕЗ сброса существующих правил.
#
#   bash ufw-cf.sh                запуск (скачивает списки и пересобирает правила cf-auto)
#   CF_PORTS="80 443 8443 2053"   свои порты для Cloudflare
#
# ВНИМАНИЕ: скрипт НЕ трогает SSH. Откройте свой SSH-порт в UFW заранее,
# иначе после включения UFW (политика deny incoming) вы потеряете доступ.
set -Eeuo pipefail
trap 'echo "ОШИБКА: строка $LINENO (код $?)" >&2' ERR
die() { echo "Ошибка: $*" >&2; exit 1; }
say() { echo "==> $*"; }

for a in "$@"; do
  case "$a" in
    -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
    *) die "неизвестный аргумент: $a" ;;
  esac
done

[[ $EUID -eq 0 ]] || die "нужен root (sudo bash ufw-cf.sh)"
[[ -r /etc/os-release ]] || die "не вижу /etc/os-release"
. /etc/os-release
case "${ID:-}${ID_LIKE:-}" in
  *ubuntu*|*debian*) : ;;
  *) die "скрипт для Ubuntu/Debian, у вас ${PRETTY_NAME:-unknown}" ;;
esac
say "Система: ${PRETTY_NAME:-unknown}"

CF_PORTS=${CF_PORTS:-"80 443 8443"}
read -r -a PORTS <<< "$CF_PORTS"
for p in "${PORTS[@]}"; do
  if [[ ! "$p" =~ ^[0-9]+$ ]] || (( p < 1 || p > 65535 )); then die "плохой порт: $p"; fi
done

# --- 1. Установка только недостающего ---
need=()
command -v ufw  >/dev/null 2>&1 || need+=(ufw)
command -v curl >/dev/null 2>&1 || need+=(curl)
dpkg -s ca-certificates >/dev/null 2>&1 || need+=(ca-certificates)
if (( ${#need[@]} )); then
  say "Устанавливаю: ${need[*]}"
  export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a NEEDRESTART_SUSPEND=1
  apt-get update -qq
  apt-get install -y -qq "${need[@]}"
else
  say "Пакеты на месте, установка не требуется"
fi

# --- 2. Скачиваем списки Cloudflare ---
LIST=$(mktemp); trap 'rm -f "$LIST"' EXIT
say "Загружаю списки Cloudflare"
curl -fsSL --retry 3 --max-time 20 https://www.cloudflare.com/ips-v4/ >  "$LIST" || die "не скачался ips-v4"
printf '\n' >> "$LIST"
curl -fsSL --retry 3 --max-time 20 https://www.cloudflare.com/ips-v6/ >> "$LIST" || die "не скачался ips-v6"

n=0
while IFS= read -r ip || [[ -n "$ip" ]]; do
  [[ -z "$ip" ]] && continue
  [[ "$ip" =~ ^[0-9a-fA-F:.]+/[0-9]{1,3}$ ]] || die "мусор вместо CIDR: $ip"
  n=$((n+1))
done < "$LIST"
(( n >= 10 )) || die "подозрительно мало диапазонов: $n"
say "Получено диапазонов: $n"

# --- 3. Удаляем все старые правила cf-auto (по номерам, в обратном порядке) ---
mapfile -t OLD < <(
  ufw status numbered 2>/dev/null \
    | grep '# cf-auto' \
    | grep -oP '^\[\s*\K[0-9]+' \
    | sort -rn || true
)
if (( ${#OLD[@]} )); then
  say "Удаляю старых правил cf-auto: ${#OLD[@]}"
  for num in "${OLD[@]}"; do
    printf 'y\n' | ufw delete "$num" >/dev/null 2>&1 || true
  done
fi

# --- 4. Добавляем свежие правила Cloudflare ---
added=0
while IFS= read -r ip || [[ -n "$ip" ]]; do
  [[ -z "$ip" ]] && continue
  for p in "${PORTS[@]}"; do
    ufw allow from "$ip" to any port "$p" proto tcp comment 'cf-auto' >/dev/null
    added=$((added+1))
  done
done < "$LIST"
say "Cloudflare: добавлено $added (порты: ${PORTS[*]})"

# --- 5. Политики, IPv6, включение ---
ufw status verbose | grep -q 'deny (incoming)'  || ufw default deny incoming
ufw status verbose | grep -q 'allow (outgoing)' || ufw default allow outgoing

v6changed=0
if [[ -f /etc/default/ufw ]] && ! grep -q '^IPV6=yes' /etc/default/ufw; then
  sed -i 's/^IPV6=.*/IPV6=yes/' /etc/default/ufw
  v6changed=1
  say "Включена поддержка IPv6 в /etc/default/ufw"
fi

if ufw status | grep -q '^Status: active'; then
  if (( v6changed )); then ufw --force disable; ufw --force enable; else ufw reload >/dev/null; fi
  say "UFW уже был включён - правила обновлены"
else
  ufw --force enable
  say "UFW включён"
fi

echo
ufw status verbose
echo
say "Готово. Порты Cloudflare: ${PORTS[*]}"
