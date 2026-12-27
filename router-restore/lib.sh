#!/bin/sh
# Wspolne funkcje dla backup.sh, pre-sysupgrade.sh, restore.sh i check.sh.
# Wczytywane przez ". lib.sh"; dziala z dysku, bez niczego z /etc.
# Zmienne RR_* sluza tylko do testow.
# shellcheck disable=SC2034

RR="${RR_DIR:-$(cd "$(dirname "$0")" && pwd)}"
DISK="$(dirname "$RR")"
BACKUPS="${RR_BACKUPS:-$RR/backups}"
SDA5_UUID="481d50d2-70d7-ce9a-8f50-1cbf3177c3b7"
SDA1_UUID="0EFD-28CB"

# Pliki, bez ktorych kopia jest podejrzana (sciezki wzgledem /).
REQUIRED="etc/config/network etc/config/wireless etc/config/firewall etc/config/dhcp etc/config/system
etc/config/fstab etc/config/samba4 etc/config/minidlna etc/config/nlbwmon etc/config/dropbear
etc/crontabs/root etc/rc.local etc/sysupgrade.conf etc/shadow etc/dropbear/authorized_keys
etc/strava-leaderboard.conf etc/strava-my-activities.conf"

# Pakiety, bez ktorych router nie wroci do obecnego dzialania.
KEY_PKGS="block-mount kmod-usb-storage kmod-fs-ext4 kmod-fs-exfat samba4-server minidlna nlbwmon curl jq msmtp"

is_mounted() { awk -v d="$1" '$2 == d {f=1} END {exit !f}' /proc/mounts; }

# Urzadzenie (/dev/sdXN) o podanym UUID; puste, gdy go nie ma.
dev_by_uuid() { block info 2>/dev/null | grep -F "UUID=\"$1\"" | head -n 1 | cut -d: -f1; }

need_disk() {
  is_mounted "$DISK" || { echo "BŁĄD: $DISK nie jest zamontowany. Nic nie zapisuję." >&2; exit 1; }
}

# Najnowsza dobra kopia (podejrzane maja inna nazwe, wiec sa pomijane).
latest_backup() {
  for _lb in "$BACKUPS"/backup-*.tgz; do [ -f "$_lb" ] && echo "$_lb"; done | sort | tail -n 1
}

# Nazwy zainstalowanych pakietow, po jednej w linii.
installed_pkgs() {
  if command -v apk >/dev/null 2>&1; then apk info 2>/dev/null
  elif command -v opkg >/dev/null 2>&1; then opkg list-installed | cut -d' ' -f1
  fi | sort -u
}

# Pakiety wybrane przez uzytkownika lub obraz, bez bibliotek i numerow wersji
# (biblioteki maja wersje w nazwie; menedzer pakietow sam je dobierze).
wanted_pkgs() {
  if [ -f /etc/apk/world ]; then cat /etc/apk/world
  elif [ -f /usr/lib/opkg/status ]; then
    awk '/^Package:/ {p=$2} /^Status:.* user / {print p}' /usr/lib/opkg/status
  fi | sed 's/[=<>~@].*//' | grep -vE '^(lib|kernel$|base-files$|wpad)' | sort -u
}

release_id() { # <plik openwrt_release>
  ( DISTRIB_RELEASE=""; DISTRIB_REVISION=""; [ -f "$1" ] && . "$1"; echo "$DISTRIB_RELEASE $DISTRIB_REVISION" )
}

# Ukrywa hasla, klucze, tokeny i ciasteczka w pokazywanych roznicach.
mask() { sed -E "s/((key|passw|pass|secret|token|cookie|psk|email_user|username)[A-Za-z0-9_]*['\"]?[ =]+).*/\1***/I"; }

# Router nie ma polecenia diff: pokaz linie, ktore sa tylko po jednej stronie.
show_diff() { # <plik na routerze> <plik z kopii>
  { grep -vxF -f "$2" "$1" | sed 's/^/      - /'
    grep -vxF -f "$1" "$2" | sed 's/^/      + /'; } 2>/dev/null | mask | head -n "${3:-20}"
}

md5_of() { md5sum < "$1" | cut -c1-32; }
