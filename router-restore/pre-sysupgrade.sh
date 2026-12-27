#!/bin/sh
# Uruchom przed kazda aktualizacja OpenWrt. Robi swieza kopie i sprawdza, czy
# aktualizacja nie zgubi ustawien. Ostatnia linia to OK albo STOP.
# Sam niczego nie aktualizuje ani nie naprawia.
set -u
. "$(dirname "$0")/lib.sh"

IMAGE_KB=46080        # zapas w /tmp na obraz systemu (45 MB)
STOPS=0
ok()   { echo "OK     $*"; }
stop() { echo "STOP   $*"; STOPS=$((STOPS + 1)); }

need_disk
W="$(mktemp -d /tmp/rrp.XXXXXX)" || exit 1
trap 'rm -rf "$W"' EXIT
trap 'exit 1' INT TERM HUP

echo "== Kopia"
sh "$RR/backup.sh" > "$W/b.log" 2>&1; RC=$?
sed 's/^/       /' "$W/b.log"
case "$RC" in
  0) ok "świeża kopia zapisana i sprawdzona" ;;
  2) stop "kopia jest podejrzana, przeczytaj uwagi powyżej" ;;
  *) stop "nie udało się zrobić kopii" ;;
esac

echo "== Lista plików zachowywanych przez sysupgrade"
sysupgrade -l > "$W/files" 2>/dev/null
if grep -E '^/(mnt|media)/' "$W/files" > "$W/mnt" || grep -E '^/(mnt|media)(/|$)' "${RR_SYSUP:-/etc/sysupgrade.conf}" >> "$W/mnt"; then
  stop "są na niej ścieżki z dysku USB. Usuń je z /etc/sysupgrade.conf:"
  sed 's/^/         /' "$W/mnt" | sort -u | head -n 10
else
  ok "bez ścieżek z dysku USB"
  # Archiwum tworzymy tylko wtedy, gdy na pewno jest male.
  if sysupgrade -b "$W/a.tgz" >/dev/null 2>&1 && tar tzf "$W/a.tgz" >/dev/null 2>&1; then
    A_KB=$(( $(wc -c < "$W/a.tgz") / 1024 + 1 ))
    U_KB=$(( $(tar xzOf "$W/a.tgz" | wc -c) / 1024 + 1 ))
    rm -f "$W/a.tgz"
    T_KB="$(df -k /tmp | awk 'NR > 1 {v=$4} END {print v+0}')"
    O_KB="$(df -k /overlay | awk 'NR > 1 {v=$2} END {print v+0}')"
    if [ "$T_KB" -gt $((A_KB + IMAGE_KB)) ]; then ok "archiwum $A_KB KB, wolne w /tmp $T_KB KB"
    else stop "za mało miejsca w /tmp: wolne $T_KB KB, potrzeba ok. $((A_KB + IMAGE_KB)) KB. Zrestartuj router i spróbuj ponownie"; fi
    if [ "$O_KB" -gt 0 ] && [ $(( (A_KB + U_KB) * 2 )) -lt "$O_KB" ]; then ok "ustawienia ($U_KB KB po rozpakowaniu) zmieszczą się w pamięci routera ($O_KB KB)"
    else stop "ustawienia ($U_KB KB po rozpakowaniu) mogą się nie zmieścić w pamięci routera ($O_KB KB)"; fi
  else
    stop "sysupgrade nie potrafi utworzyć archiwum ustawień"
  fi
fi
for f in $REQUIRED; do
  grep -qxF "/$f" "$W/files" || stop "sysupgrade nie zachowa pliku /$f"
done

echo "== Pakiety"
installed_pkgs > "$W/inst"; M=""
for p in $KEY_PKGS; do grep -qxF "$p" "$W/inst" || M="$M $p"; done
if [ -z "$M" ]; then ok "potrzebne pakiety są zainstalowane, na liście w kopii jest $(wanted_pkgs | wc -l)"
else stop "brakuje pakietów:$M"; fi

echo "== Strava"
BUNDLE="$( STRAVA_BUNDLE_DIR=""; [ -f /etc/strava-restore.conf ] && . /etc/strava-restore.conf; echo "$STRAVA_BUNDLE_DIR" )"
if [ ! -f "$BUNDLE/install.sh" ]; then stop "brak paczki instalacyjnej Stravy (${BUNDLE:-nie ustawiono})"
elif ! grep -q '/mnt/\*' "$BUNDLE/install.sh"; then stop "paczka Stravy jest stara i znów dopisze dysk USB do sysupgrade.conf"
elif ! cmp -s "$BUNDLE/strava-lib.sh" /usr/bin/strava-lib.sh; then stop "paczka Stravy różni się od zainstalowanych skryptów, uruchom install.sh z repo"
else ok "paczka instalacyjna aktualna"; fi
if ps w | grep -E '/usr/bin/(strava-|healthsync-)' | grep -v grep >/dev/null; then stop "właśnie trwa pobieranie Stravy, poczekaj aż się skończy"
else ok "żadne pobieranie nie trwa"; fi

echo
if [ "$STOPS" = 0 ]; then
  echo "Skopiuj jeszcze kopię na komputer (pull-backups.cmd) i przy aktualizacji zostaw zaznaczone zachowanie ustawień."
  echo "OK"
  exit 0
fi
echo "Nie aktualizuj. Liczba problemów: $STOPS."
echo "STOP"
exit 1
