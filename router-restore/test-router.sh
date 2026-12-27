#!/bin/sh
# Test na routerze: kopia i odtwarzanie do katalogu tymczasowego w /tmp.
# Nie robi sysupgrade i nie zmienia /etc (na koncu to sprawdza).
#   sh /mnt/sda5/router-restore/test-router.sh
set -u
D="$(cd "$(dirname "$0")" && pwd)"
umask 077
T="$(mktemp -d /tmp/rrtest.XXXXXX)" || exit 1
trap 'rm -rf "$T"' EXIT
P=0; F=0
eq() { if [ "$2" = "$3" ]; then P=$((P + 1)); echo "ok    $1"; else F=$((F + 1)); echo "FAIL  $1: jest [$2], ma byc [$3]"; fi; }
has() { if grep -qF -- "$2" "$3"; then eq "$1" 1 1; else eq "$1" "brak: $2" "jest"; fi; }
sum_etc() { find /etc /usr/bin -type f -exec md5sum {} + | sort | md5sum; }
E1="$(sum_etc)"
export RR_BACKUPS="$T/b"
mkdir "$T/b"

for s in "$D"/*.sh; do sh -n "$s"; eq "skladnia ${s##*/}" $? 0; done

# --- kopia
sh "$D/backup.sh" > "$T/o" 2>&1; eq "kopia dzialajacego routera jest dobra" $? 0; cat "$T/o"
G="$(ls "$T"/b/backup-*.tgz)"
eq "powstala jedna kopia, bez plikow tymczasowych" "$(ls -A "$T/b" | wc -l)" 1
mkdir "$T/k"; tar xzf "$G" -C "$T/k"
for f in etc.tgz sysupgrade.tgz packages.txt apk-world.txt openwrt_release; do eq "w kopii jest $f" "$([ -s "$T/k/$f" ] && echo tak)" tak; done

mkdir -p "$T/x/router-restore"; cp "$D"/*.sh "$T/x/router-restore/"
( unset RR_BACKUPS; sh "$T/x/router-restore/backup.sh" > "$T/o" 2>&1 ); eq "bez zamontowanego dysku kopia odmawia" $? 1
eq "i niczego nie zapisuje" "$([ -e "$T/x/router-restore/backups" ] && echo jest)" ""

mkdir "$T/src"; cp -a /etc "$T/src/"
: > "$T/src/etc/config/network"; rm "$T/src/etc/config/samba4"
sleep 1; RR_SRC="$T/src" sh "$D/backup.sh" > "$T/o" 2>&1; eq "pusty i brakujacy plik: kopia podejrzana" $? 2
has "zglasza pusty plik" "pusty plik /etc/config/network" "$T/o"; has "zglasza brakujacy plik" "brak pliku /etc/config/samba4" "$T/o"
eq "dobra kopia nadal jest ostatnia" "$(. "$D/lib.sh"; latest_backup)" "$G"
rm -rf "$T/src"; mkdir "$T/src"; cp -a /etc "$T/src/"; rm "$T/src/etc/config/hd-idle"
sleep 1; RR_SRC="$T/src" sh "$D/backup.sh" > "$T/o" 2>&1; eq "plik zniknal od ostatniej kopii: podejrzana" $? 2
rm -f "$T"/b/SUSPECT-*

# --- odtwarzanie
sh "$D/restore.sh" < /dev/null > "$T/o" 2>&1; eq "podglad na dzialajacym routerze" $? 0; tail -n 3 "$T/o"
mkdir "$T/r"
sh "$D/restore.sh" --root "$T/r" > "$T/o" 2>&1; eq "podglad do pustego katalogu" $? 0
eq "podglad niczego nie zapisal" "$(ls -A "$T/r" | wc -l)" 0
RR_ANSWER=nie sh "$D/restore.sh" --apply --root "$T/r" > "$T/o" 2>&1; eq "odtworzenie, na pytania 'nie'" $? 0
for f in config/fstab config/samba4 config/minidlna config/nlbwmon crontabs/root rc.local strava-leaderboard.conf strava-my-activities.conf dropbear/authorized_keys; do
  cmp -s "/etc/$f" "$T/r/etc/$f"; eq "odtworzony identycznie: $f" $? 0
done
eq "prawa pliku z haslami" "$(ls -l "$T/r/etc/strava-leaderboard.conf" | cut -c1-10)" "-rw-------"
for f in network wireless firewall; do eq "bez zgody nie ruszono: $f" "$([ -e "$T/r/etc/config/$f" ] && echo jest)" ""; done
RR_ANSWER=tak sh "$D/restore.sh" --apply --root "$T/r" > "$T/o" 2>&1
for f in network wireless firewall; do cmp -s "/etc/config/$f" "$T/r/etc/config/$f"; eq "po zgodzie odtworzony: $f" $? 0; done
RR_ANSWER=tak sh "$D/restore.sh" --apply --root "$T/r" > "$T/o" 2>&1
has "ponowne uruchomienie nic nie zmienia" "Zmiany: 0, pominięte: 0, błędy: 0" "$T/o"

echo "# zmiana" >> "$T/r/etc/config/samba4"; echo "# zmiana" >> "$T/r/etc/config/network"; echo "option key 'TAJNE123'" >> "$T/r/etc/config/wireless"
echo "ssh-ed25519 OBCY obcy" >> "$T/r/etc/dropbear/authorized_keys"
RR_ANSWER=nie sh "$D/restore.sh" --apply --root "$T/r" > "$T/o" 2>&1
cmp -s /etc/config/samba4 "$T/r/etc/config/samba4"; eq "zmieniona Samba przywrocona" $? 0
has "pokazuje roznice w sieci" "- # zmiana" "$T/o"; eq "siec zostala po 'nie'" "$(tail -n 1 "$T/r/etc/config/network")" "# zmiana"
eq "haslo Wi-Fi ukryte w roznicach" "$(grep -c TAJNE123 "$T/o")" 0
has "nowy klucz SSH zostal" "OBCY" "$T/r/etc/dropbear/authorized_keys"
eq "stary plik zachowany" "$(cat "$T"/r/before-restore-*/etc/config/samba4 | grep -c '# zmiana')" 1

echo "# zmiana" >> "$T/r/etc/config/samba4"; printf "DISTRIB_RELEASE='99.1'\nDISTRIB_REVISION='r1'\n" > "$T/rel"
RR_RELEASE="$T/rel" RR_ANSWER=nie sh "$D/restore.sh" --apply --root "$T/r" > "$T/o" 2>&1
has "inna wersja OpenWrt: ostrzezenie" "inna wersja OpenWrt" "$T/o"; eq "inna wersja: Samba tylko za zgoda" "$(tail -n 1 "$T/r/etc/config/samba4")" "# zmiana"

rm -rf "$T/src"; mkdir "$T/src" "$T/r2"; cp -a /etc "$T/src/"; echo /mnt/sda5/strava-leaderboard >> "$T/src/etc/sysupgrade.conf"
sleep 1; RR_SRC="$T/src" sh "$D/backup.sh" > "$T/o" 2>&1
sh "$D/restore.sh" --apply --root "$T/r2" < /dev/null > "$T/o" 2>&1; eq "wpis /mnt nie wraca do sysupgrade.conf" "$(grep -c '^/mnt' "$T/r2/etc/sysupgrade.conf")" 0
dd if="$G" of="$T/bad.tgz" bs=1024 count=50 2>/dev/null
sh "$D/restore.sh" --apply --root "$T/r2" --archive "$T/bad.tgz" > "$T/o" 2>&1; eq "uszkodzona kopia odrzucona" $? 1

# --- kontrola przed aktualizacja
{ cat /etc/sysupgrade.conf; echo /mnt/sda5/strava-leaderboard; } > "$T/su"
RR_SYSUP="$T/su" sh "$D/pre-sysupgrade.sh" > "$T/o" 2>&1; eq "pre-sysupgrade wykrywa /mnt" $? 1; eq "i konczy sie STOP" "$(tail -n 1 "$T/o")" STOP
has "wypisuje wpis" "/mnt/sda5/strava-leaderboard" "$T/o"

eq "/etc i /usr/bin bez zmian po testach" "$(sum_etc)" "$E1"
echo; echo "zaliczone: $P, bledy: $F"
[ "$F" = 0 ]
