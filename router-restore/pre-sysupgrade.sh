#!/bin/sh
# Run before every OpenWrt upgrade. Makes a fresh backup and checks that the
# upgrade will not lose settings. The last line is OK or STOP.
# It does not upgrade or repair anything itself.
set -u
. "$(dirname "$0")/lib.sh"

IMAGE_KB=46080        # room in /tmp for the system image (45 MB)
STOPS=0
ok()   { echo "OK     $*"; }
stop() { echo "STOP   $*"; STOPS=$((STOPS + 1)); }

need_disk
W="$(mktemp -d /tmp/rrp.XXXXXX)" || exit 1
trap 'rm -rf "$W"' EXIT
trap 'exit 1' INT TERM HUP

echo "== Backup"
sh "$RR/backup.sh" > "$W/b.log" 2>&1; RC=$?
sed 's/^/       /' "$W/b.log"
case "$RC" in
  0) ok "fresh backup saved and verified" ;;
  2) stop "the backup is suspect, read the warnings above" ;;
  *) stop "could not make a backup" ;;
esac

echo "== Files kept by sysupgrade"
sysupgrade -l > "$W/files" 2>/dev/null
if grep -E '^/(mnt|media)/' "$W/files" > "$W/mnt" || grep -E '^/(mnt|media)(/|$)' "${RR_SYSUP:-/etc/sysupgrade.conf}" >> "$W/mnt"; then
  stop "the list contains USB disk paths. Remove them from /etc/sysupgrade.conf:"
  sed 's/^/         /' "$W/mnt" | sort -u | head -n 10
else
  ok "no USB disk paths"
  # Create the archive only when it is certain to be small.
  if sysupgrade -b "$W/a.tgz" >/dev/null 2>&1 && tar tzf "$W/a.tgz" >/dev/null 2>&1; then
    A_KB=$(( $(wc -c < "$W/a.tgz") / 1024 + 1 ))
    U_KB=$(( $(tar xzOf "$W/a.tgz" | wc -c) / 1024 + 1 ))
    rm -f "$W/a.tgz"
    T_KB="$(df -k /tmp | awk 'NR > 1 {v=$4} END {print v+0}')"
    O_KB="$(df -k /overlay | awk 'NR > 1 {v=$2} END {print v+0}')"
    if [ "$T_KB" -gt $((A_KB + IMAGE_KB)) ]; then ok "archive $A_KB KB, free in /tmp $T_KB KB"
    else stop "not enough space in /tmp: $T_KB KB free, about $((A_KB + IMAGE_KB)) KB needed. Reboot the router and try again"; fi
    if [ "$O_KB" -gt 0 ] && [ $(( (A_KB + U_KB) * 2 )) -lt "$O_KB" ]; then ok "the settings ($U_KB KB unpacked) fit in the router's memory ($O_KB KB)"
    else stop "the settings ($U_KB KB unpacked) may not fit in the router's memory ($O_KB KB)"; fi
  else
    stop "sysupgrade cannot create the settings archive"
  fi
fi
for f in $REQUIRED; do
  grep -qxF "/$f" "$W/files" || stop "sysupgrade will not keep /$f"
done

echo "== Packages"
installed_pkgs > "$W/inst"; M=""
for p in $KEY_PKGS; do grep -qxF "$p" "$W/inst" || M="$M $p"; done
if [ -z "$M" ]; then ok "the required packages are installed, the backup lists $(wanted_pkgs | wc -l)"
else stop "missing packages:$M"; fi

echo "== Strava"
BUNDLE="$( STRAVA_BUNDLE_DIR=""; [ -f /etc/strava-restore.conf ] && . /etc/strava-restore.conf; echo "$STRAVA_BUNDLE_DIR" )"
if [ ! -f "$BUNDLE/install.sh" ]; then stop "no Strava install bundle (${BUNDLE:-not set})"
elif ! grep -q '/mnt/\*' "$BUNDLE/install.sh"; then stop "the Strava bundle is old and would add the USB disk to sysupgrade.conf again"
elif ! cmp -s "$BUNDLE/strava-lib.sh" /usr/bin/strava-lib.sh; then stop "the Strava bundle differs from the installed scripts, run install.sh from the repo"
else ok "the install bundle is up to date"; fi
if ps w | grep -E '/usr/bin/(strava-|healthsync-)' | grep -v grep >/dev/null; then stop "a Strava sync is running, wait until it finishes"
else ok "no sync is running"; fi

echo
if [ "$STOPS" = 0 ]; then
  echo "Also copy the backup to the computer (pull-backups.cmd), and leave keep settings ticked when upgrading."
  echo "OK"
  exit 0
fi
echo "Do not upgrade. Problems: $STOPS."
echo "STOP"
exit 1
