#!/bin/sh
# Sprawdza, czy po aktualizacji wszystko dziala. Niczego nie zmienia.
# Wynik: 0 = wszystko OK, 1 = jest co najmniej jeden BLAD.
set -u
. "$(dirname "$0")/lib.sh"

ERR=0
ok()  { echo "OK     $*"; }
bad() { echo "BŁĄD   $*"; ERR=$((ERR + 1)); }
info() { echo "INFO   $*"; }
t() { # <opis> <polecenie...>
  _d="$1"; shift
  if "$@" >/dev/null 2>&1; then ok "$_d"; else bad "$_d"; fi
}
http() { # <opis> <sciezka>
  if command -v curl >/dev/null 2>&1; then
    _c="$(curl -skL -m 20 -o /dev/null -w '%{http_code}' "http://127.0.0.1$2")"
  else
    wget -q -O /dev/null "http://127.0.0.1$2" 2>/dev/null && _c=200 || _c="brak odpowiedzi"
  fi
  if [ "$_c" = 200 ]; then ok "$1"; else bad "$1 ($2: $_c)"; fi
}
mount_uuid() { # <punkt> <uuid>
  _dev="$(dev_by_uuid "$2")"
  if [ -z "$_dev" ]; then bad "$1: router nie widzi dysku o UUID $2"
  elif ! awk -v d="$1" -v s="$_dev" '$2 == d && $1 == s {f=1} END {exit !f}' /proc/mounts; then bad "$1: niezamontowany (dysk jest jako $_dev)"
  elif awk -v d="$1" '$2 == d {print $4}' /proc/mounts | grep -qE '(^|,)ro(,|$)'; then bad "$1: zamontowany tylko do odczytu"
  else ok "$1 zamontowany ($_dev)"; fi
}
service_ok() { # <nazwa> <proces>
  if pidof "$2" >/dev/null 2>&1; then ok "$1 działa"; else bad "$1 nie działa"; fi
  if /etc/init.d/"$1" enabled 2>/dev/null; then ok "$1 startuje z routerem"; else bad "$1 nie jest włączony przy starcie"; fi
}

echo "== Dyski"
mount_uuid /mnt/sda5 "$SDA5_UUID"
mount_uuid /mnt/adata "$SDA1_UUID"

echo "== Samba"
service_ok samba4 smbd
for s in adata:/mnt/adata sda5:/mnt/sda5; do
  _n="${s%%:*}"; _p="${s#*:}"; _i=0; _found=0
  while uci -q get "samba4.@sambashare[$_i]" >/dev/null; do
    [ "$(uci -q get "samba4.@sambashare[$_i].name")" = "$_n" ] && [ "$(uci -q get "samba4.@sambashare[$_i].path")" = "$_p" ] && _found=1
    _i=$((_i + 1))
  done
  if [ "$_found" = 1 ]; then ok "udział $_n -> $_p"; else bad "brak udziału $_n -> $_p"; fi
done

echo "== MiniDLNA i nlbwmon"
service_ok minidlna minidlnad
for d in $(uci -q get minidlna.config.media_dir); do
  d="${d#*,}"; if [ -d "$d" ]; then ok "folder $d"; else bad "brak folderu $d"; fi
done
service_ok nlbwmon nlbwmon
D="$(uci -q get nlbwmon.@nlbwmon[0].database_directory)"
if [ -n "$D" ] && ls "$D"/*.db* >/dev/null 2>&1; then ok "baza nlbwmon w $D"; else bad "brak bazy nlbwmon (${D:-nie ustawiono folderu})"; fi

echo "== Cron i Strava"
service_ok cron crond
for j in strava-leaderboard strava-my-activities strava-email-weekly strava-email-monthly strava-email-yearly router-restore/backup.sh; do
  if crontab -l 2>/dev/null | grep -v '^#' | grep -qF "$j"; then ok "zadanie $j"; else bad "brak zadania $j w cronie"; fi
done
for f in /etc/strava-leaderboard.conf /etc/strava-my-activities.conf; do
  if [ ! -s "$f" ]; then bad "brak pliku $f"
  elif grep -qE '^STRAVA_SESSION_COOKIE="?[^" ]' "$f"; then ok "$f z ciasteczkiem"
  else bad "$f nie ma ciasteczka Stravy"; fi
done
http "strona /strava/" /strava/
http "strona /strava/me/" /strava/me/
http "strona ustawień" /strava/me/settings.html
http "zapis ustawień (config-edit)" /cgi-bin/config-edit

echo "== System"
if [ -n "$(find /mnt/sda5/logs/syslog.log -mtime -1 2>/dev/null)" ]; then ok "logi systemowe zapisują się na dysku"; else bad "brak świeżego logu /mnt/sda5/logs/syslog.log"; fi
t "klucze SSH" test -s /etc/dropbear/authorized_keys
if grep -E "option ssid" /etc/config/wireless 2>/dev/null | grep -qvE "ssid '?OpenWrt'?\$"; then ok "nazwa Wi-Fi ustawiona"; else bad "Wi-Fi ma domyślną nazwę albo jest nieustawione"; fi
if sysupgrade -l 2>/dev/null | grep -qE '^/(mnt|media)/'; then bad "sysupgrade.conf zawiera ścieżki z dysku USB"; else ok "sysupgrade.conf bez ścieżek z dysku USB"; fi
installed_pkgs > /tmp/rr-inst.$$
for p in $KEY_PKGS; do grep -qxF "$p" /tmp/rr-inst.$$ || bad "brak pakietu $p"; done
rm -f /tmp/rr-inst.$$
L="$(latest_backup)"
if [ -z "$L" ]; then bad "nie ma żadnej dobrej kopii ustawień"
elif [ -n "$(find "$L" -mtime +2 2>/dev/null)" ]; then bad "ostatnia dobra kopia jest starsza niż 2 dni: ${L##*/}"
else ok "ostatnia dobra kopia: ${L##*/}"; fi
info "OpenWrt $(release_id /etc/openwrt_release)"

echo
if [ "$ERR" = 0 ]; then echo "WYNIK: OK, wszystko działa."; exit 0; fi
echo "WYNIK: BŁĄD, liczba problemów: $ERR."
echo "Podgląd naprawy: sh $RR/restore.sh"
exit 1
