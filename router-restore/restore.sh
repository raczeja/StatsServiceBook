#!/bin/sh
# Restores the router settings from a backup on the USB disk.
#   sh restore.sh                 only shows what it would do
#   sh restore.sh --apply         restores
#   sh restore.sh --archive FILE    uses the given backup instead of the last good one
#   sh restore.sh --root DIR  test: files go to DIR, no packages or services
# Network, Wi-Fi, firewall, password and certificates: always shows the differences and asks.
# Without an answer (e.g. no terminal) it keeps what is on the router.
set -u
. "$(dirname "$0")/lib.sh"

APPLY=0; ROOT=""; ARC=""
while [ $# -gt 0 ]; do
  case "$1" in
    --apply) APPLY=1 ;;
    --archive) ARC="${2:-}"; shift ;;
    --root)  ROOT="${2:-}"; [ -d "$ROOT" ] && [ "$ROOT" != / ] || { echo "ERROR: --root needs an existing test directory" >&2; exit 1; }; shift ;;
    *) sed -n '2,8p' "$0"; exit 1 ;;
  esac
  shift
done

# Files restored without asking when the OpenWrt version is the same.
SAFE="etc/config/fstab etc/config/samba4 etc/samba/smb.conf.template etc/config/minidlna etc/config/nlbwmon
etc/config/hd-idle etc/config/adblock-fast etc/config/vnstat etc/config/luci_statistics
etc/config/attendedsysupgrade etc/msmtprc etc/syslog-ng.conf etc/logrotate.conf
etc/strava-leaderboard.conf etc/strava-my-activities.conf etc/healthsync-activities.conf
etc/strava-restore.conf etc/strava-restore.sh etc/rc.local etc/sysupgrade.conf"
# Files the script always asks about.
ASK="etc/config/network etc/config/wireless etc/config/firewall etc/config/dhcp etc/config/system
etc/config/dropbear etc/config/uhttpd etc/uhttpd.crt etc/uhttpd.key etc/dropbear/dropbear_ed25519_host_key
etc/dropbear/dropbear_ecdsa_host_key etc/dropbear/dropbear_rsa_host_key"

umask 077
W="$(mktemp -d /tmp/rrr.XXXXXX)" || exit 1
trap 'rm -rf "$W"' EXIT
trap 'exit 1' INT TERM HUP
ERR=0; CH=0; SKIP=0; CHANGED=" "; SAVE=""
bad() { echo "  ERROR: $*"; ERR=$((ERR + 1)); }

ask() { # <question>
  if [ -n "$ROOT" ] && [ -n "${RR_ANSWER:-}" ]; then _a="$RR_ANSWER"
  elif ( : < /dev/tty ) 2>/dev/null; then
    printf '  %s [yes/no]: ' "$1" > /dev/tty; IFS= read -r _a < /dev/tty || _a=no
  else _a=no; fi
  case "$_a" in yes|YES|y|Y|tak|TAK|t|T) return 0 ;; *) return 1 ;; esac
}

# --- 1. backup ---------------------------------------------------------------
[ -n "$ARC" ] || ARC="$(latest_backup)"
[ -n "$ARC" ] && [ -s "$ARC" ] || { echo "ERROR: no good backup in $BACKUPS. Choose one with --archive FILE." >&2; exit 1; }
mkdir "$W/k" "$W/b"
{ tar xzf "$ARC" -C "$W/k" && ( cd "$W/k" && md5sum -c md5.txt >/dev/null 2>&1 ) && tar xzf "$W/k/etc.tgz" -C "$W/b"; } ||
  { echo "ERROR: the backup $ARC is damaged. Nothing was changed." >&2; exit 1; }
echo "Backup:      $ARC"
[ -s "$W/k/problems.txt" ] && { echo "WARNING: there were problems when this backup was made:"; sed 's/^/  /' "$W/k/problems.txt"; }

OLD_V="$(release_id "$W/k/openwrt_release")"; NEW_V="$(release_id "${RR_RELEASE:-/etc/openwrt_release}")"
echo "Version:     backup $OLD_V, router $NEW_V"
SAMEV=1; [ "$OLD_V" = "$NEW_V" ] || { SAMEV=0; echo "WARNING: different OpenWrt version. I will ask about every file that differs."; }
if [ "$APPLY" = 1 ]; then echo "Mode:        RESTORE"; else echo "Mode:        PREVIEW, nothing is changed (changes need --apply)"; fi

# USB disks must not return to the sysupgrade list.
if [ -f "$W/b/etc/sysupgrade.conf" ]; then
  grep -vE '^/(mnt|media)(/|$)' "$W/b/etc/sysupgrade.conf" > "$W/su"; cat "$W/su" > "$W/b/etc/sysupgrade.conf"
fi

put() { # <file in the backup> <target>; the old file is kept in $SAVE
  if [ -z "$SAVE" ]; then
    SAVE="${ROOT:-$RR}/before-restore-$(date +%Y%m%d-%H%M%S)"; mkdir -p "$SAVE" || { bad "cannot create $SAVE"; return 1; }
  fi
  if [ -e "$2" ]; then
    _rel="${2#"$ROOT"/}"; mkdir -p "$SAVE/$(dirname "$_rel")"
    cp -p "$2" "$SAVE/$_rel" || { bad "cannot keep the old $2, skipping"; return 1; }
  fi
  mkdir -p "$(dirname "$2")"
  if cp -p "$1" "$2.rr-new" && mv "$2.rr-new" "$2"; then CH=$((CH + 1)); CHANGED="$CHANGED${2#"$ROOT"/} "; echo "  restored /${2#"$ROOT"/}"
  else rm -f "$2.rr-new"; bad "could not write $2"; fi
}

restore_file() { # <path> <safe|ask>
  s="$W/b/$1"; d="$ROOT/$1"
  [ -f "$s" ] || return 0
  [ -f "$d" ] && cmp -s "$s" "$d" && return 0
  mode="$2"
  if [ -f "$d" ]; then
    [ "$SAMEV" = 1 ] || mode=ask
    echo "  /$1 differs (- on the router, + in the backup):"
    case "$1" in *_host_key|*.crt|*.key) echo "      (key file, contents not shown)" ;; *) show_diff "$d" "$s" ;; esac
  else
    echo "  /$1: missing on the router, present in the backup"
  fi
  if [ "$APPLY" = 0 ]; then
    CH=$((CH + 1)); if [ "$mode" = ask ]; then echo "    -> will ask with --apply"; else echo "    -> to be restored"; fi
  elif [ "$mode" = safe ] || ask "Restore /$1 from the backup?"; then put "$s" "$d"
  else echo "    -> keeping the current one"; SKIP=$((SKIP + 1)); fi
}
has_changed() { case "$CHANGED" in *" $1 "*) return 0 ;; *) return 1 ;; esac; }

# --- 2. packages -------------------------------------------------------------
echo; echo "== Packages"
installed_pkgs > "$W/inst"
grep -vxF -f "$W/inst" "$W/k/packages.txt" > "$W/miss"
if [ ! -s "$W/miss" ]; then echo "  complete"
else
  echo "  missing: $(tr '\n' ' ' < "$W/miss")"
  if [ -n "$ROOT" ]; then echo "  test: skipping installation"
  elif [ "$APPLY" = 0 ]; then CH=$((CH + 1)); echo "    -> to be installed"
  else
    if command -v apk >/dev/null 2>&1; then PM_UP="apk update"; PM_ADD="apk add"; else PM_UP="opkg update"; PM_ADD="opkg install"; fi
    if $PM_UP > "$W/pm.log" 2>&1; then
      # All at once first; if that fails, one by one, so one bad package does not block the rest.
      # shellcheck disable=SC2046
      if ! $PM_ADD $(cat "$W/miss") >> "$W/pm.log" 2>&1; then
        while IFS= read -r p; do $PM_ADD "$p" >> "$W/pm.log" 2>&1 < /dev/null || bad "package $p was not installed"; done < "$W/miss"
      fi
      CH=$((CH + 1)); echo "  installation finished"
    else bad "cannot download the package list. Is the router online? Connect it and run the script again"; fi
  fi
fi

# --- 3. files ----------------------------------------------------------------
echo; echo "== Settings"
B0=$CH
for f in $SAFE; do restore_file "$f" safe; done
# New packages leave their own settings under the same names; the step above replaced them.

K="$W/b/etc/dropbear/authorized_keys"; KD="$ROOT/etc/dropbear/authorized_keys"
if [ -s "$K" ]; then
  if [ -f "$KD" ]; then grep -vxF -f "$KD" "$K" > "$W/keys"; else cp "$K" "$W/keys"; fi
  if [ -s "$W/keys" ]; then
    echo "  SSH keys to add: $(grep -c . "$W/keys")"
    CH=$((CH + 1))
    if [ "$APPLY" = 1 ]; then
      mkdir -p "$ROOT/etc/dropbear"
      { [ -f "$KD" ] && cat "$KD"; echo; cat "$W/keys"; } | grep . > "$W/keys.all"
      cat "$W/keys.all" > "$KD" && chmod 600 "$KD" && echo "  SSH keys added, existing ones kept" || bad "SSH keys were not added"
    fi
  fi
fi
[ "$CH" = "$B0" ] && [ "$SKIP" = 0 ] && echo "  no differences"

echo; echo "== Network, Wi-Fi, firewall and other settings I ask about"
B0=$CH; S0=$SKIP
for f in $ASK; do restore_file "$f" ask; done
R1="$(grep '^root:' "$W/b/etc/shadow" 2>/dev/null)"; R2="$(grep '^root:' "$ROOT/etc/shadow" 2>/dev/null)"
if [ -n "$R1" ] && [ -f "$ROOT/etc/shadow" ] && [ "$(echo "$R1" | cut -d: -f2)" != "$(echo "$R2" | cut -d: -f2)" ]; then
  echo "  the administrator (root) password differs from the backup"
  if [ "$APPLY" = 0 ]; then CH=$((CH + 1)); echo "    -> will ask with --apply"
  elif ask "Restore the administrator password from the backup?"; then
    { echo "$R1"; grep -v '^root:' "$ROOT/etc/shadow"; } > "$W/shadow" && put "$W/shadow" "$ROOT/etc/shadow"
  else echo "    -> keeping the current one"; SKIP=$((SKIP + 1)); fi
fi
[ "$CH" = "$B0" ] && [ "$SKIP" = "$S0" ] && echo "  no differences"

# --- 4. disks, Strava, cron, services -----------------------------------------
echo; echo "== Disks, Strava, cron and services"
CRON_B="$W/b/etc/crontabs/root"; CRON_D="$ROOT/etc/crontabs/root"
if [ "$APPLY" = 1 ] && [ -z "$ROOT" ]; then
  if ! is_mounted /mnt/sda5 || ! is_mounted /mnt/adata; then
    /etc/init.d/fstab enable 2>/dev/null; block mount 2>/dev/null; sleep 3
  fi
  for p in /mnt/sda5 /mnt/adata; do if is_mounted "$p"; then echo "  $p mounted"; else bad "$p is still not mounted"; fi; done
fi

BUNDLE="$( STRAVA_BUNDLE_DIR=""; [ -f "$W/b/etc/strava-restore.conf" ] && . "$W/b/etc/strava-restore.conf"; echo "$STRAVA_BUNDLE_DIR" )"
[ -f "$BUNDLE/install.sh" ] || BUNDLE="$DISK${BUNDLE#/mnt/sda5}"
NEED=0
if [ ! -f "$BUNDLE/install.sh" ]; then bad "no Strava bundle: $BUNDLE"
else
  for f in "$BUNDLE"/strava-my-html-*.sh "$BUNDLE/strava-lib.sh"; do cmp -s "$f" "/usr/bin/${f##*/}" || NEED=1; done
  for p in "strava-leaderboard.sh /usr/bin/strava-leaderboard" "strava-my-activities.sh /usr/bin/strava-my-activities"; do cmp -s "$BUNDLE/${p%% *}" "${p#* }" || NEED=1; done
  [ -x /www/cgi-bin/config-edit ] && [ -e /www/strava/me/index.html ] && [ -e /www/strava/index.html ] || NEED=1
  if [ "$NEED" = 0 ]; then echo "  Strava scripts are up to date"
  elif [ -n "$ROOT" ]; then echo "  test: skipping install.sh"
  elif [ "$APPLY" = 0 ]; then CH=$((CH + 1)); echo "  Strava scripts -> to be installed (install.sh)"
  elif ! is_mounted /mnt/sda5; then bad "skipping Strava because /mnt/sda5 is not mounted"
  elif sh "$BUNDLE/install.sh" > "$RR/last-install.log" 2>&1; then CH=$((CH + 1)); echo "  Strava scripts installed"
  else bad "install.sh did not finish, details: $RR/last-install.log"; fi
fi

# Cron goes last because install.sh writes its own default times.
if [ -s "$CRON_B" ] && ! cmp -s "$CRON_B" "$CRON_D"; then
  echo "  cron differs (- on the router, + in the backup):"; [ -f "$CRON_D" ] && show_diff "$CRON_D" "$CRON_B"
  if [ "$APPLY" = 0 ]; then CH=$((CH + 1)); echo "    -> to be restored"
  else put "$CRON_B" "$CRON_D"; [ -n "$ROOT" ] || { chmod 600 "$CRON_D"; /etc/init.d/cron enable; /etc/init.d/cron restart; }; fi
else echo "  cron unchanged"; fi

if [ "$APPLY" = 1 ] && [ -z "$ROOT" ]; then
  sh "$RR/setup.sh" >/dev/null || bad "could not enable the daily backup"
  for s in samba4:smbd minidlna:minidlnad nlbwmon:nlbwmon; do
    n="${s%%:*}"
    [ -x "/etc/init.d/$n" ] || { bad "service $n is not installed"; continue; }
    /etc/init.d/"$n" enabled || /etc/init.d/"$n" enable
    if has_changed "etc/config/$n" || ! pidof "${s#*:}" >/dev/null 2>&1; then /etc/init.d/"$n" restart >/dev/null 2>&1; echo "  $n restarted"; fi
  done
  for f in network wireless firewall dhcp system dropbear; do
    has_changed "etc/config/$f" && { echo "  WARNING: network or system changes take effect after a reboot. Reboot the router when it suits you."; break; }
  done
fi

# --- 5. summary ---------------------------------------------------------------
echo
if [ "$APPLY" = 0 ]; then
  [ "$ERR" = 0 ] || echo "Problems: $ERR."
  if [ "$CH" = 0 ]; then echo "Nothing to do: the router matches the backup."
  else echo "To do: $CH. To restore: sh $RR/restore.sh --apply"; fi
else
  echo "Changes: $CH, skipped: $SKIP, errors: $ERR."
  [ -z "$SAVE" ] || echo "Previous files: $SAVE"
  if [ -z "$ROOT" ]; then echo; sleep 5; sh "$RR/check.sh" || ERR=$((ERR + 1)); fi
fi
[ "$ERR" = 0 ]
