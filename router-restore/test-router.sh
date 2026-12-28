#!/bin/sh
# Test on the router: backup and restore into a temporary directory in /tmp.
# Does not run sysupgrade and does not change /etc (verified at the end).
#   sh /mnt/sda5/router-restore/test-router.sh
set -u
D="$(cd "$(dirname "$0")" && pwd)"
umask 077
T="$(mktemp -d /tmp/rrtest.XXXXXX)" || exit 1
trap 'rm -rf "$T"' EXIT
P=0; F=0
eq() { if [ "$2" = "$3" ]; then P=$((P + 1)); echo "ok    $1"; else F=$((F + 1)); echo "FAIL  $1: got [$2], expected [$3]"; fi; }
has() { if grep -qF -- "$2" "$3"; then eq "$1" 1 1; else eq "$1" "missing: $2" "present"; fi; }
sum_etc() { find /etc /usr/bin -type f -exec md5sum {} + | sort | md5sum; }
E1="$(sum_etc)"
export RR_BACKUPS="$T/b"
mkdir "$T/b"

for s in "$D"/*.sh; do sh -n "$s"; eq "syntax ${s##*/}" $? 0; done

# --- backup
sh "$D/backup.sh" > "$T/o" 2>&1; eq "backup of a working router is good" $? 0; cat "$T/o"
G="$(ls "$T"/b/backup-*.tgz)"
eq "one backup created, no temporary files" "$(ls -A "$T/b" | wc -l)" 1
mkdir "$T/k"; tar xzf "$G" -C "$T/k"
for f in etc.tgz sysupgrade.tgz packages.txt apk-world.txt openwrt_release; do eq "backup contains $f" "$([ -s "$T/k/$f" ] && echo yes)" yes; done

mkdir -p "$T/x/router-restore"; cp "$D"/*.sh "$T/x/router-restore/"
( unset RR_BACKUPS; sh "$T/x/router-restore/backup.sh" > "$T/o" 2>&1 ); eq "backup refuses without a mounted disk" $? 1
eq "and writes nothing" "$([ -e "$T/x/router-restore/backups" ] && echo exists)" ""

mkdir "$T/src"; cp -a /etc "$T/src/"
: > "$T/src/etc/config/network"; rm "$T/src/etc/config/samba4"
sleep 1; RR_SRC="$T/src" sh "$D/backup.sh" > "$T/o" 2>&1; eq "empty and missing file: suspect backup" $? 2
has "reports the empty file" "empty file /etc/config/network" "$T/o"; has "reports the missing file" "missing file /etc/config/samba4" "$T/o"
eq "the good backup is still the latest" "$(. "$D/lib.sh"; latest_backup)" "$G"
rm -rf "$T/src"; mkdir "$T/src"; cp -a /etc "$T/src/"; rm "$T/src/etc/config/hd-idle"
sleep 1; RR_SRC="$T/src" sh "$D/backup.sh" > "$T/o" 2>&1; eq "file gone since the last backup: suspect" $? 2
rm -f "$T"/b/SUSPECT-*

# --- restore
sh "$D/restore.sh" < /dev/null > "$T/o" 2>&1; eq "preview on a working router" $? 0; tail -n 3 "$T/o"
mkdir "$T/r"
sh "$D/restore.sh" --root "$T/r" > "$T/o" 2>&1; eq "preview into an empty directory" $? 0
eq "the preview wrote nothing" "$(ls -A "$T/r" | wc -l)" 0
RR_ANSWER=no sh "$D/restore.sh" --apply --root "$T/r" > "$T/o" 2>&1; eq "restore, answering no" $? 0
for f in config/fstab config/samba4 config/minidlna config/nlbwmon crontabs/root rc.local strava-leaderboard.conf strava-my-activities.conf dropbear/authorized_keys; do
  cmp -s "/etc/$f" "$T/r/etc/$f"; eq "restored identically: $f" $? 0
done
eq "permissions of the file with passwords" "$(ls -l "$T/r/etc/strava-leaderboard.conf" | cut -c1-10)" "-rw-------"
for f in network wireless firewall; do eq "untouched without consent: $f" "$([ -e "$T/r/etc/config/$f" ] && echo exists)" ""; done
RR_ANSWER=yes sh "$D/restore.sh" --apply --root "$T/r" > "$T/o" 2>&1
for f in network wireless firewall; do cmp -s "/etc/config/$f" "$T/r/etc/config/$f"; eq "restored after consent: $f" $? 0; done
RR_ANSWER=yes sh "$D/restore.sh" --apply --root "$T/r" > "$T/o" 2>&1
has "a second run changes nothing" "Changes: 0, skipped: 0, errors: 0" "$T/o"

echo "# change" >> "$T/r/etc/config/samba4"; echo "# change" >> "$T/r/etc/config/network"; echo "option key 'SECRET123'" >> "$T/r/etc/config/wireless"
echo "ssh-ed25519 OTHER other" >> "$T/r/etc/dropbear/authorized_keys"
RR_ANSWER=no sh "$D/restore.sh" --apply --root "$T/r" > "$T/o" 2>&1
cmp -s /etc/config/samba4 "$T/r/etc/config/samba4"; eq "changed Samba config restored" $? 0
has "shows the network difference" "- # change" "$T/o"; eq "network kept after no" "$(tail -n 1 "$T/r/etc/config/network")" "# change"
eq "Wi-Fi password hidden in differences" "$(grep -c SECRET123 "$T/o")" 0
has "the new SSH key was kept" "OTHER" "$T/r/etc/dropbear/authorized_keys"
eq "the old file was kept" "$(cat "$T"/r/before-restore-*/etc/config/samba4 | grep -c '# change')" 1

echo "# change" >> "$T/r/etc/config/samba4"; printf "DISTRIB_RELEASE='99.1'\nDISTRIB_REVISION='r1'\n" > "$T/rel"
RR_RELEASE="$T/rel" RR_ANSWER=no sh "$D/restore.sh" --apply --root "$T/r" > "$T/o" 2>&1
has "different OpenWrt version: warning" "different OpenWrt version" "$T/o"; eq "different version: Samba only after consent" "$(tail -n 1 "$T/r/etc/config/samba4")" "# change"

rm -rf "$T/src"; mkdir "$T/src" "$T/r2"; cp -a /etc "$T/src/"; echo /mnt/sda5/strava-leaderboard >> "$T/src/etc/sysupgrade.conf"
sleep 1; RR_SRC="$T/src" sh "$D/backup.sh" > "$T/o" 2>&1
sh "$D/restore.sh" --apply --root "$T/r2" < /dev/null > "$T/o" 2>&1; eq "the /mnt entry does not return to sysupgrade.conf" "$(grep -c '^/mnt' "$T/r2/etc/sysupgrade.conf")" 0
dd if="$G" of="$T/bad.tgz" bs=1024 count=50 2>/dev/null
sh "$D/restore.sh" --apply --root "$T/r2" --archive "$T/bad.tgz" > "$T/o" 2>&1; eq "damaged backup rejected" $? 1

# --- check before an upgrade
{ cat /etc/sysupgrade.conf; echo /mnt/sda5/strava-leaderboard; } > "$T/su"
RR_SYSUP="$T/su" sh "$D/pre-sysupgrade.sh" > "$T/o" 2>&1; eq "pre-sysupgrade detects /mnt" $? 1; eq "and ends with STOP" "$(tail -n 1 "$T/o")" STOP
has "prints the entry" "/mnt/sda5/strava-leaderboard" "$T/o"

# --- check.sh: Wi-Fi without a password
mkdir "$T/w"
wifi() { # <encryption> <password> <disabled>
  cat > "$T/w/wireless" <<EOF
config wifi-device 'r0'

config wifi-iface 'a'
	option device 'r0'
	option mode 'ap'
	option ssid 'testnet'
	option encryption '$1'
	option key '$2'
	option disabled '$3'
EOF
  RR_WIFI_DIR="$T/w" sh "$D/check.sh" > "$T/o" 2>&1; RC=$?
}
wifi none "" 0; has "open Wi-Fi: error" "ERROR  Wi-Fi testnet is OPEN" "$T/o"; eq "open Wi-Fi: exit code 1" "$RC" 1
wifi sae-mixed "" 0; has "Wi-Fi without a key: error" "ERROR  Wi-Fi testnet has no valid password" "$T/o"
wifi sae-mixed SECRET12345 0; has "Wi-Fi with a password: OK" "OK     Wi-Fi testnet has a password" "$T/o"; eq "check.sh does not print the password" "$(grep -c SECRET12345 "$T/o")" 0
wifi none "" 1; eq "disabled network skipped" "$(grep -c testnet "$T/o")" 0

eq "/etc and /usr/bin unchanged after the tests" "$(sum_etc)" "$E1"
echo; echo "passed: $P, failed: $F"
[ "$F" = 0 ]
