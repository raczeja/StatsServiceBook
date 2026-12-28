#!/bin/sh
# Backs up the router settings to the USB disk.
#   sh backup.sh               normal backup (cron runs it the same way)
#   sh backup.sh --accept  accept the current state as good despite warnings
# Exit code: 0 = good backup, 2 = saved but suspect, 1 = error, no backup.
# The script never deletes old backups.
set -u
. "$(dirname "$0")/lib.sh"

ACCEPT=0
case "${1:-}" in
  '') ;;
  --accept) ACCEPT=1 ;;
  *) sed -n '2,6p' "$0"; exit 1 ;;
esac

SRC="${RR_SRC:-/}"          # a different source directory is only for tests
need_disk
umask 077
mkdir -p "$BACKUPS" || exit 1

LOCK=/tmp/router-backup.lock
mkdir "$LOCK" 2>/dev/null || { echo "ERROR: another backup is running ($LOCK)." >&2; exit 1; }
W="$(mktemp -d /tmp/rrb.XXXXXX)" || { rmdir "$LOCK"; exit 1; }
STAMP="$(date +%Y%m%d-%H%M%S)"
TMPF="$BACKUPS/.tmp-$STAMP.tgz"
trap 'rm -rf "$W"; rm -f "$TMPF"; rmdir "$LOCK" 2>/dev/null' EXIT
trap 'exit 1' INT TERM HUP
fail() { echo "ERROR: $*. Previous backups are untouched." >&2; exit 1; }

PROBLEMS="$W/problems.txt"; : > "$PROBLEMS"
problem() { echo "$*" >> "$PROBLEMS"; }

# --- 1. collect the data -----------------------------------------------------
mkdir "$W/k"
tar czf "$W/k/etc.tgz" -C "$SRC" etc || fail "could not pack /etc"
tar tzf "$W/k/etc.tgz" > "$W/k/files.txt" || fail "the /etc archive is damaged"

# Entries from USB disks would grow the archive to hundreds of MB in RAM.
if sysupgrade -l 2>/dev/null | grep -qE '^/(mnt|media)/'; then
  problem "sysupgrade.conf contains USB disk paths, the sysupgrade archive was skipped"
elif ! sysupgrade -b "$W/k/sysupgrade.tgz" >/dev/null 2>"$W/su.err" || ! tar tzf "$W/k/sysupgrade.tgz" >/dev/null 2>&1; then
  rm -f "$W/k/sysupgrade.tgz"
  problem "sysupgrade -b did not create a valid archive"
fi

cp /etc/openwrt_release "$W/k/openwrt_release" 2>/dev/null
wanted_pkgs > "$W/k/packages.txt"
[ -f /etc/apk/world ] && cp /etc/apk/world "$W/k/apk-world.txt"
installed_pkgs > "$W/k/packages-installed.txt"
block info > "$W/k/disks.txt" 2>/dev/null
df -h > "$W/k/df.txt" 2>/dev/null
( cd "$W/k" && md5sum -- *.tgz > md5.txt )

# --- 2. does the state look complete - ----------------------------------------
mkdir "$W/t"
tar xzf "$W/k/etc.tgz" -C "$W/t" || fail "could not unpack the /etc archive"
for f in $REQUIRED; do
  if [ ! -e "$W/t/$f" ]; then problem "missing file /$f"
  elif [ ! -s "$W/t/$f" ]; then problem "empty file /$f"; fi
done
for f in etc/strava-leaderboard.conf etc/strava-my-activities.conf; do
  [ -s "$W/t/$f" ] || continue
  grep -qE '^STRAVA_SESSION_COOKIE="?[^" ]' "$W/t/$f" || problem "no Strava cookie in /$f"
done
grep -qE "option ssid" "$W/t/etc/config/wireless" 2>/dev/null &&
  ! grep -E "option ssid" "$W/t/etc/config/wireless" | grep -qvE "ssid '?OpenWrt'?\$" &&
  problem "Wi-Fi only has the default name OpenWrt"
grep -qE '^[^#].*strava-' "$W/t/etc/crontabs/root" 2>/dev/null || problem "cron has no Strava jobs"
[ -s "$W/k/packages.txt" ] || problem "the package list is empty"

# What is missing compared with the last good backup?
PREV="$(latest_backup)"
if [ -n "$PREV" ] && tar xzOf "$PREV" ./files.txt > "$W/prev.txt" 2>/dev/null; then
  grep -E '^etc/(config/|strava-|crontabs/|dropbear/|rc\.local|sysupgrade\.conf|msmtprc)' "$W/prev.txt" | grep -v '/$' > "$W/prev-key.txt"
  grep -vxF -f "$W/k/files.txt" "$W/prev-key.txt" > "$W/missing.txt"
  while IFS= read -r f; do problem "file /$f was in the previous backup and is now gone"; done < "$W/missing.txt"
fi
cp "$PROBLEMS" "$W/k/problems.txt"

# --- 3. save: temporary file -> verify -> final name ----------- ---------------
NEED_KB="$(du -sk "$W/k" | cut -f1)"
FREE_KB="$(df -k "$BACKUPS" | awk 'NR > 1 {v=$4} END {print v+0}')"
[ "$FREE_KB" -gt $((NEED_KB + 1024)) ] || fail "not enough space on the disk"

tar czf "$TMPF" -C "$W/k" . || fail "could not write the backup"
sync
[ -s "$TMPF" ] || fail "the written file is empty"
mkdir "$W/v"
tar xzf "$TMPF" -C "$W/v" || fail "the written backup cannot be unpacked"
( cd "$W/v" && md5sum -c md5.txt >/dev/null 2>&1 ) || fail "the checksum of the written backup does not match"
tar tzf "$W/v/etc.tgz" >/dev/null || fail "the /etc archive in the backup is damaged"

if [ -s "$PROBLEMS" ] && [ "$ACCEPT" = 0 ]; then
  OUT="$BACKUPS/SUSPECT-$STAMP.tgz"; RC=2
else
  OUT="$BACKUPS/backup-$STAMP.tgz"; RC=0
fi
mv "$TMPF" "$OUT" || fail "could not rename the backup"
sync

echo "$(date '+%F %T') saved $OUT ($(wc -c < "$OUT") B, files in /etc: $(grep -vc '/$' "$W/k/files.txt"))"
if [ -s "$PROBLEMS" ]; then
  sed 's/^/  WARNING: /' "$PROBLEMS"
  [ "$RC" = 2 ] && echo "The backup is SUSPECT and will not be used by default. Last good one: ${PREV:-none}." &&
    echo "If this state is intended: sh $RR/backup.sh --accept"
fi
exit "$RC"
