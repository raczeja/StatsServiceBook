#!/bin/sh
# Checks that everything works after an upgrade. Changes nothing.
# Exit code: 0 = all OK, 1 = at least one ERROR.
set -u
. "$(dirname "$0")/lib.sh"

ERR=0
ok()  { echo "OK     $*"; }
bad() { echo "ERROR  $*"; ERR=$((ERR + 1)); }
info() { echo "INFO   $*"; }
t() { # <description> <command...>
  _d="$1"; shift
  if "$@" >/dev/null 2>&1; then ok "$_d"; else bad "$_d"; fi
}
http() { # <description> <path>
  if command -v curl >/dev/null 2>&1; then
    _c="$(curl -skL -m 20 -o /dev/null -w '%{http_code}' "http://127.0.0.1$2")"
  else
    wget -q -O /dev/null "http://127.0.0.1$2" 2>/dev/null && _c=200 || _c="no response"
  fi
  if [ "$_c" = 200 ]; then ok "$1"; else bad "$1 ($2: $_c)"; fi
}
mount_uuid() { # <mount point> <uuid>
  _dev="$(dev_by_uuid "$2")"
  if [ -z "$_dev" ]; then bad "$1: the router does not see a disk with UUID $2"
  elif ! awk -v d="$1" -v s="$_dev" '$2 == d && $1 == s {f=1} END {exit !f}' /proc/mounts; then bad "$1: not mounted (the disk is $_dev)"
  elif awk -v d="$1" '$2 == d {print $4}' /proc/mounts | grep -qE '(^|,)ro(,|$)'; then bad "$1: mounted read-only"
  else ok "$1 mounted ($_dev)"; fi
}
service_ok() { # <name> <process>
  if pidof "$2" >/dev/null 2>&1; then ok "$1 is running"; else bad "$1 is not running"; fi
  if /etc/init.d/"$1" enabled 2>/dev/null; then ok "$1 starts with the router"; else bad "$1 is not enabled at boot"; fi
}

wuci() { uci -q -c "${RR_WIFI_DIR:-/etc/config}" get "wireless.$1"; } # a different directory is only for tests
wifi_secured() { # every enabled network (AP) must have encryption and a password
  _i=0; _ap=0
  while [ "$(wuci "@wifi-iface[$_i]")" = wifi-iface ]; do
    _w="@wifi-iface[$_i]"; _i=$((_i + 1))
    [ "$(wuci "$_w.mode")" = ap ] || continue
    [ "$(wuci "$_w.disabled")" = 1 ] && continue
    [ "$(wuci "$(wuci "$_w.device").disabled")" = 1 ] && continue
    _ap=$((_ap + 1)); _s="$(wuci "$_w.ssid")"; _k="$(wuci "$_w.key")"
    case "$(wuci "$_w.encryption")" in
      ''|none|owe*) bad "Wi-Fi $_s is OPEN, no password" ;;
      wep*) bad "Wi-Fi $_s uses WEP, which is easy to break" ;;
      psk*|sae*) if [ "${#_k}" -ge 8 ]; then ok "Wi-Fi $_s has a password"; else bad "Wi-Fi $_s has no valid password (at least 8 characters)"; fi ;;
      *) ok "Wi-Fi $_s is encrypted" ;;
    esac
  done
  [ "$_ap" -gt 0 ] || info "no Wi-Fi network is enabled"
}

echo "== Disks"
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
  if [ "$_found" = 1 ]; then ok "share $_n -> $_p"; else bad "missing share $_n -> $_p"; fi
done

echo "== MiniDLNA and nlbwmon"
service_ok minidlna minidlnad
for d in $(uci -q get minidlna.config.media_dir); do
  d="${d#*,}"; if [ -d "$d" ]; then ok "folder $d"; else bad "missing folder $d"; fi
done
service_ok nlbwmon nlbwmon
D="$(uci -q get nlbwmon.@nlbwmon[0].database_directory)"
if [ -n "$D" ] && ls "$D"/*.db* >/dev/null 2>&1; then ok "nlbwmon database in $D"; else bad "no nlbwmon database (${D:-folder not set})"; fi

echo "== Cron and Strava"
service_ok cron crond
for j in strava-leaderboard strava-my-activities strava-email-weekly strava-email-monthly strava-email-yearly router-restore/backup.sh; do
  if crontab -l 2>/dev/null | grep -v '^#' | grep -qF "$j"; then ok "job $j"; else bad "no $j job in cron"; fi
done
for f in /etc/strava-leaderboard.conf /etc/strava-my-activities.conf; do
  if [ ! -s "$f" ]; then bad "missing file $f"
  elif grep -qE '^STRAVA_SESSION_COOKIE="?[^" ]' "$f"; then ok "$f has a cookie"
  else bad "$f has no Strava cookie"; fi
done
http "page /strava/" /strava/
http "page /strava/me/" /strava/me/
http "settings page" /strava/me/settings.html
http "saving settings (config-edit)" /cgi-bin/config-edit

echo "== System"
if [ -n "$(find /mnt/sda5/logs/syslog.log -mtime -1 2>/dev/null)" ]; then ok "system logs are written to the disk"; else bad "no recent log /mnt/sda5/logs/syslog.log"; fi
t "SSH keys" test -s /etc/dropbear/authorized_keys
if grep -E "option ssid" /etc/config/wireless 2>/dev/null | grep -qvE "ssid '?OpenWrt'?\$"; then ok "Wi-Fi name is set"; else bad "Wi-Fi has the default name or is not set up"; fi
wifi_secured
if sysupgrade -l 2>/dev/null | grep -qE '^/(mnt|media)/'; then bad "sysupgrade.conf contains USB disk paths"; else ok "sysupgrade.conf has no USB disk paths"; fi
installed_pkgs > /tmp/rr-inst.$$
for p in $KEY_PKGS; do grep -qxF "$p" /tmp/rr-inst.$$ || bad "missing package $p"; done
rm -f /tmp/rr-inst.$$
L="$(latest_backup)"
if [ -z "$L" ]; then bad "there is no good settings backup"
elif [ -n "$(find "$L" -mtime +2 2>/dev/null)" ]; then bad "the last good backup is older than 2 days: ${L##*/}"
else ok "last good backup: ${L##*/}"; fi
info "OpenWrt $(release_id /etc/openwrt_release)"

echo
if [ "$ERR" = 0 ]; then echo "RESULT: OK, everything works."; exit 0; fi
echo "RESULT: ERROR, problems: $ERR."
echo "Preview the repair: sh $RR/restore.sh"
exit 1
