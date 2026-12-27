#!/bin/sh
# Kopia ustawien routera na dysk USB.
#   sh backup.sh               zwykla kopia (tak samo uruchamia ja cron)
#   sh backup.sh --accept  uznaj obecny stan za dobry mimo ostrzezen
# Wynik: 0 = dobra kopia, 2 = zapisana, ale podejrzana, 1 = blad, kopii nie ma.
# Starych kopii skrypt nigdy nie kasuje.
set -u
. "$(dirname "$0")/lib.sh"

ACCEPT=0
case "${1:-}" in
  '') ;;
  --accept) ACCEPT=1 ;;
  *) sed -n '2,6p' "$0"; exit 1 ;;
esac

SRC="${RR_SRC:-/}"          # inny katalog zrodlowy tylko w testach
need_disk
umask 077
mkdir -p "$BACKUPS" || exit 1

LOCK=/tmp/router-backup.lock
mkdir "$LOCK" 2>/dev/null || { echo "BŁĄD: inna kopia właśnie trwa ($LOCK)." >&2; exit 1; }
W="$(mktemp -d /tmp/rrb.XXXXXX)" || { rmdir "$LOCK"; exit 1; }
STAMP="$(date +%Y%m%d-%H%M%S)"
TMPF="$BACKUPS/.tmp-$STAMP.tgz"
trap 'rm -rf "$W"; rm -f "$TMPF"; rmdir "$LOCK" 2>/dev/null' EXIT
trap 'exit 1' INT TERM HUP
fail() { echo "BŁĄD: $*. Poprzednie kopie są nietknięte." >&2; exit 1; }

PROBLEMS="$W/problems.txt"; : > "$PROBLEMS"
problem() { echo "$*" >> "$PROBLEMS"; }

# --- 1. zebranie danych ------------------------------------------------------
mkdir "$W/k"
tar czf "$W/k/etc.tgz" -C "$SRC" etc || fail "nie udało się spakować /etc"
tar tzf "$W/k/etc.tgz" > "$W/k/files.txt" || fail "archiwum /etc jest uszkodzone"

# Wpisy z dyskow USB rozdelyby archiwum do setek MB w pamieci RAM.
if sysupgrade -l 2>/dev/null | grep -qE '^/(mnt|media)/'; then
  problem "sysupgrade.conf zawiera ścieżki z dysku USB, pominięto archiwum sysupgrade"
elif ! sysupgrade -b "$W/k/sysupgrade.tgz" >/dev/null 2>"$W/su.err" || ! tar tzf "$W/k/sysupgrade.tgz" >/dev/null 2>&1; then
  rm -f "$W/k/sysupgrade.tgz"
  problem "polecenie sysupgrade -b nie utworzyło poprawnego archiwum"
fi

cp /etc/openwrt_release "$W/k/openwrt_release" 2>/dev/null
wanted_pkgs > "$W/k/packages.txt"
[ -f /etc/apk/world ] && cp /etc/apk/world "$W/k/apk-world.txt"
installed_pkgs > "$W/k/packages-installed.txt"
block info > "$W/k/disks.txt" 2>/dev/null
df -h > "$W/k/df.txt" 2>/dev/null
( cd "$W/k" && md5sum -- *.tgz > md5.txt )

# --- 2. czy stan wyglada na kompletny ----------------------------------------
mkdir "$W/t"
tar xzf "$W/k/etc.tgz" -C "$W/t" || fail "nie da się rozpakować archiwum /etc"
for f in $REQUIRED; do
  if [ ! -e "$W/t/$f" ]; then problem "brak pliku /$f"
  elif [ ! -s "$W/t/$f" ]; then problem "pusty plik /$f"; fi
done
for f in etc/strava-leaderboard.conf etc/strava-my-activities.conf; do
  [ -s "$W/t/$f" ] || continue
  grep -qE '^STRAVA_SESSION_COOKIE="?[^" ]' "$W/t/$f" || problem "brak ciasteczka Stravy w /$f"
done
grep -qE "option ssid" "$W/t/etc/config/wireless" 2>/dev/null &&
  ! grep -E "option ssid" "$W/t/etc/config/wireless" | grep -qvE "ssid '?OpenWrt'?\$" &&
  problem "Wi-Fi ma tylko domyślną nazwę OpenWrt"
grep -qE '^[^#].*strava-' "$W/t/etc/crontabs/root" 2>/dev/null || problem "w cronie nie ma zadań Stravy"
[ -s "$W/k/packages.txt" ] || problem "lista pakietów jest pusta"

# Czego brakuje w porownaniu z ostatnia dobra kopia?
PREV="$(latest_backup)"
if [ -n "$PREV" ] && tar xzOf "$PREV" ./files.txt > "$W/prev.txt" 2>/dev/null; then
  grep -E '^etc/(config/|strava-|crontabs/|dropbear/|rc\.local|sysupgrade\.conf|msmtprc)' "$W/prev.txt" | grep -v '/$' > "$W/prev-key.txt"
  grep -vxF -f "$W/k/files.txt" "$W/prev-key.txt" > "$W/missing.txt"
  while IFS= read -r f; do problem "plik /$f był w poprzedniej kopii, a teraz go nie ma"; done < "$W/missing.txt"
fi
cp "$PROBLEMS" "$W/k/problems.txt"

# --- 3. zapis: plik tymczasowy -> sprawdzenie -> wlasciwa nazwa ---------------
NEED_KB="$(du -sk "$W/k" | cut -f1)"
FREE_KB="$(df -k "$BACKUPS" | awk 'NR > 1 {v=$4} END {print v+0}')"
[ "$FREE_KB" -gt $((NEED_KB + 1024)) ] || fail "za mało miejsca na dysku"

tar czf "$TMPF" -C "$W/k" . || fail "nie udało się zapisać kopii"
sync
[ -s "$TMPF" ] || fail "zapisany plik jest pusty"
mkdir "$W/v"
tar xzf "$TMPF" -C "$W/v" || fail "zapisanej kopii nie da się rozpakować"
( cd "$W/v" && md5sum -c md5.txt >/dev/null 2>&1 ) || fail "suma kontrolna zapisanej kopii się nie zgadza"
tar tzf "$W/v/etc.tgz" >/dev/null || fail "archiwum /etc w kopii jest uszkodzone"

if [ -s "$PROBLEMS" ] && [ "$ACCEPT" = 0 ]; then
  OUT="$BACKUPS/SUSPECT-$STAMP.tgz"; RC=2
else
  OUT="$BACKUPS/backup-$STAMP.tgz"; RC=0
fi
mv "$TMPF" "$OUT" || fail "nie udało się nadać nazwy kopii"
sync

echo "$(date '+%F %T') zapisano $OUT ($(wc -c < "$OUT") B, plików w /etc: $(grep -vc '/$' "$W/k/files.txt"))"
if [ -s "$PROBLEMS" ]; then
  sed 's/^/  UWAGA: /' "$PROBLEMS"
  [ "$RC" = 2 ] && echo "Kopia jest PODEJRZANA i nie będzie używana domyślnie. Ostatnia dobra: ${PREV:-brak}." &&
    echo "Jeśli ten stan jest celowy: sh $RR/backup.sh --accept"
fi
exit "$RC"
