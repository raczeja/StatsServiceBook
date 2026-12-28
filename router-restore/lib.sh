#!/bin/sh
# Shared functions for backup.sh, pre-sysupgrade.sh, restore.sh and check.sh.
# Loaded with ". lib.sh"; runs from the disk and needs nothing from /etc.
# The RR_* variables are only for tests.
# shellcheck disable=SC2034

RR="${RR_DIR:-$(cd "$(dirname "$0")" && pwd)}"
DISK="$(dirname "$RR")"
BACKUPS="${RR_BACKUPS:-$RR/backups}"
SDA5_UUID="481d50d2-70d7-ce9a-8f50-1cbf3177c3b7"
SDA1_UUID="0EFD-28CB"

# A backup without these files is suspect (paths relative to /).
REQUIRED="etc/config/network etc/config/wireless etc/config/firewall etc/config/dhcp etc/config/system
etc/config/fstab etc/config/samba4 etc/config/minidlna etc/config/nlbwmon etc/config/dropbear
etc/crontabs/root etc/rc.local etc/sysupgrade.conf etc/shadow etc/dropbear/authorized_keys
etc/strava-leaderboard.conf etc/strava-my-activities.conf"

# Packages the router needs to work as it does now.
KEY_PKGS="block-mount kmod-usb-storage kmod-fs-ext4 kmod-fs-exfat samba4-server minidlna nlbwmon curl jq msmtp"

is_mounted() { awk -v d="$1" '$2 == d {f=1} END {exit !f}' /proc/mounts; }

# Device (/dev/sdXN) with the given UUID; empty when it is not present.
dev_by_uuid() { block info 2>/dev/null | grep -F "UUID=\"$1\"" | head -n 1 | cut -d: -f1; }

need_disk() {
  is_mounted "$DISK" || { echo "ERROR: $DISK is not mounted. Nothing was written." >&2; exit 1; }
}

# Newest good backup (suspect ones have a different name, so they are skipped).
latest_backup() {
  for _lb in "$BACKUPS"/backup-*.tgz; do [ -f "$_lb" ] && echo "$_lb"; done | sort | tail -n 1
}

# Names of installed packages, one per line.
installed_pkgs() {
  if command -v apk >/dev/null 2>&1; then apk info 2>/dev/null
  elif command -v opkg >/dev/null 2>&1; then opkg list-installed | cut -d' ' -f1
  fi | sort -u
}

# Packages chosen by the user or the image, without libraries and version numbers
# (libraries have the version in their name; the package manager picks them itself).
wanted_pkgs() {
  if [ -f /etc/apk/world ]; then cat /etc/apk/world
  elif [ -f /usr/lib/opkg/status ]; then
    awk '/^Package:/ {p=$2} /^Status:.* user / {print p}' /usr/lib/opkg/status
  fi | sed 's/[=<>~@].*//' | grep -vE '^(lib|kernel$|base-files$|wpad)' | sort -u
}

release_id() { # <openwrt_release file>
  ( DISTRIB_RELEASE=""; DISTRIB_REVISION=""; [ -f "$1" ] && . "$1"; echo "$DISTRIB_RELEASE $DISTRIB_REVISION" )
}

# Hides passwords, keys, tokens and cookies in displayed differences.
mask() { sed -E "s/((key|passw|pass|secret|token|cookie|psk|email_user|username)[A-Za-z0-9_]*['\"]?[ =]+).*/\1***/I"; }

# The router has no diff command: show the lines present on one side only.
show_diff() { # <file on the router> <file from the backup>
  { grep -vxF -f "$2" "$1" | sed 's/^/      - /'
    grep -vxF -f "$1" "$2" | sed 's/^/      + /'; } 2>/dev/null | mask | head -n "${3:-20}"
}

md5_of() { md5sum < "$1" | cut -c1-32; }
