#!/bin/sh
# strava-apply-paths — make relocated output/state dirs take effect.
#
#   strava-apply-paths                      reconcile only (what install.sh does):
#                                           web symlinks, state dirs, sysupgrade.conf
#   strava-apply-paths --job ID [--copy] [--sync]
#                                           apply the pending path change of one config
#                                           (ID = leaderboard | my | healthsync), started
#                                           by the Settings page ("Apply paths" button).
#
# A pending change is recorded by the config-edit CGI in "<conf>.paths-from"
# (KEY=old-value lines). --copy copies the old folder's contents into the new one
# when the new one is empty; the old folder is NEVER deleted. --sync then runs the
# matching sync script to regenerate the pages.
#
# Env overrides (used by the tests): WWW_ROOT CONF_LB CONF_ME CONF_HS
# SYSUPGRADE_CONF APPLY_LOG SYNC_BIN_DIR
set -eu

WWW="${WWW_ROOT:-/www}"
CONF_LB="${CONF_LB:-/etc/strava-leaderboard.conf}"
CONF_ME="${CONF_ME:-/etc/strava-my-activities.conf}"
CONF_HS="${CONF_HS:-/etc/healthsync-activities.conf}"
SYSUP="${SYSUPGRADE_CONF:-/etc/sysupgrade.conf}"
LOG="${APPLY_LOG:-/tmp/strava-apply-paths.log}"
SYNC_DIR="${SYNC_BIN_DIR:-/usr/bin}"

# Read one KEY="value" from a config without pulling its secrets into our env.
conf_val() { # <conf-file> <key> <default>
  ( set +eu; [ -f "$1" ] && . "$1"; eval "printf '%s' \"\${$2:-$3}\"" )
}

reconcile() {
  ME_WEB="$(conf_val "$CONF_ME" STRAVA_MY_WEB_DIR "$WWW/strava/me")"
  LB_WEB="$(conf_val "$CONF_LB" STRAVA_WEB_DIR "$WWW/strava")"
  HS_STATE="$(conf_val "$CONF_HS" HEALTHSYNC_STATE_DIR /usr/lib/healthsync)"
  HS_WEB="$(conf_val "$CONF_HS" HEALTHSYNC_WEB_DIR "$WWW/strava/me")"
  LB_STATE="$(conf_val "$CONF_LB" STRAVA_STATE_DIR /usr/lib/strava-leaderboard)"
  ME_STATE="$(conf_val "$CONF_ME" STRAVA_MY_STATE_DIR /usr/lib/strava-my-activities)"

  # My activities is served at a leaf path -> a single directory symlink.
  if [ "$ME_WEB" != "$WWW/strava/me" ]; then
    echo "==> linking $WWW/strava/me -> $ME_WEB (relocated web dir)"
    mkdir -p "$WWW/strava" "$ME_WEB"
    [ -e "$WWW/strava/me" ] && [ ! -L "$WWW/strava/me" ] && rm -rf "$WWW/strava/me"
    ln -sfn "$ME_WEB" "$WWW/strava/me"
  fi

  # /www/strava also holds the 'me' entry, so keep it a real dir and symlink only
  # the files the leaderboard generates into the relocated web dir.
  if [ "$LB_WEB" != "$WWW/strava" ]; then
    LB_CLUB_IDS="$(conf_val "$CONF_LB" STRAVA_CLUB_IDS "$(conf_val "$CONF_LB" STRAVA_CLUB_ID "")")"
    echo "==> linking $WWW/strava/{activities.json,index.html,monthly.html,sw.js,offline.js,manifest.webmanifest,icon-192.png,icon-512.png,leaderboard-sync-status.json,leaderboard-sync-live.log,leaderboard-sync-running,leaderboard_<club>.json} -> $LB_WEB"
    mkdir -p "$WWW/strava" "$LB_WEB"
    for f in activities.json index.html monthly.html sw.js offline.js manifest.webmanifest icon-192.png icon-512.png leaderboard-sync-status.json leaderboard-sync-live.log leaderboard-sync-running; do
      [ -e "$WWW/strava/$f" ] && [ ! -L "$WWW/strava/$f" ] && rm -f "$WWW/strava/$f"
      ln -sfn "$LB_WEB/$f" "$WWW/strava/$f"
    done
    old_IFS="$IFS"; IFS=","
    for club_id in $LB_CLUB_IDS; do
      club_id="$(printf '%s' "$club_id" | tr -d ' \t')"
      [ -n "$club_id" ] || continue
      f="leaderboard_${club_id}.json"
      [ -e "$WWW/strava/$f" ] && [ ! -L "$WWW/strava/$f" ] && rm -f "$WWW/strava/$f"
      ln -sfn "$LB_WEB/$f" "$WWW/strava/$f"
    done
    IFS="$old_IFS"
  fi

  # HealthSync state dir — must exist before the first run (may be on a USB mount).
  echo "==> ensuring HealthSync state dir: $HS_STATE"
  mkdir -p "$HS_STATE"

  # HealthSync shares the served path /www/strava/me with My Activities.
  # Coexistence (ME_WEB still the default real dir): only symlink drive-status.json.
  # HealthSync-primary (ME_WEB also relocated): symlink the whole directory.
  if [ "$HS_WEB" != "$WWW/strava/me" ]; then
    mkdir -p "$WWW/strava" "$HS_WEB"
    if [ "$ME_WEB" = "$WWW/strava/me" ]; then
      echo "==> coexistence: linking $WWW/strava/me/drive-status.json -> $HS_WEB/drive-status.json"
      mkdir -p "$WWW/strava/me"
      ln -sf "$HS_WEB/drive-status.json" "$WWW/strava/me/drive-status.json"
    elif [ "$ME_WEB" != "$HS_WEB" ] && [ -f "$ME_WEB/activities.json" ] && \
         { [ ! -f "$HS_WEB/activities.json" ] || [ "$ME_WEB/activities.json" -nt "$HS_WEB/activities.json" ]; }; then
      echo "==> keeping $WWW/strava/me -> $ME_WEB ($ME_WEB has newer output than $HS_WEB)"
    else
      echo "==> linking $WWW/strava/me -> $HS_WEB (relocated HealthSync web dir)"
      [ -e "$WWW/strava/me" ] && [ ! -L "$WWW/strava/me" ] && rm -rf "$WWW/strava/me"
      ln -sfn "$HS_WEB" "$WWW/strava/me"
    fi
  fi

  # Keep state dirs across a firmware upgrade (append missing only). Dirs on an
  # external disk survive anyway and must stay out of the settings backup (see
  # install.sh), so entries added by older versions are removed.
  touch "$SYSUP"
  for _p in "$LB_STATE" "$ME_STATE" "$HS_STATE"; do
    case "$_p" in
      /mnt/*|/media/*)
        if grep -qxF "$_p" "$SYSUP"; then
          grep -vxF "$_p" "$SYSUP" > "$SYSUP.new" || true
          cat "$SYSUP.new" > "$SYSUP"; rm -f "$SYSUP.new"
          echo "==> removed $_p from sysupgrade.conf (external disk, not part of the backup)"
        fi
        continue ;;
    esac
    grep -qxF "$_p" "$SYSUP" || echo "$_p" >> "$SYSUP"
  done
}

# Only ever touch plain, absolute, non-system paths.
safe_path() { # <path>
  case "$1" in
    /*) ;;
    *) return 1 ;;
  esac
  case "$1" in
    *..*) return 1 ;;
    *[!A-Za-z0-9._/+-]*) return 1 ;;
  esac
  case "$1" in
    /|/etc|/usr|/usr/bin|/usr/lib|/usr/share|/bin|/sbin|/lib|/proc|/sys|/dev|/root|/boot|/www|/www/cgi-bin|/tmp|/var|/overlay|/rom|/mnt) return 1 ;;
    /proc/*|/sys/*|/dev/*|/etc/*|/bin/*|/sbin/*|/boot/*|/rom/*|/www/cgi-bin/*) return 1 ;;
  esac
  return 0
}

nested() { # <a> <b>: 0 when one path is inside the other
  case "$1/" in "$2"/*) return 0 ;; esac
  case "$2/" in "$1"/*) return 0 ;; esac
  return 1
}

# copy_dir <from> <to> <copy 0|1>
copy_dir() {
  from="$1"; to="$2"; do_copy="$3"
  safe_path "$from" || { echo "!! refusing old path: $from"; return 1; }
  safe_path "$to"   || { echo "!! refusing new path: $to"; return 1; }
  [ "$from" != "$to" ] || return 0
  if nested "$from" "$to"; then
    echo "!! $from and $to are nested — refusing"; return 1
  fi
  mkdir -p "$to"
  if [ "$do_copy" != 1 ]; then
    echo "==> $to ready (copy not requested; $from left untouched)"
    return 0
  fi
  if [ ! -d "$from" ]; then
    echo "==> nothing to copy: $from does not exist"; return 0
  fi
  if [ -n "$(ls -A "$to" 2>/dev/null)" ]; then
    echo "==> skipped copy: $to is not empty (left as is; $from untouched)"; return 0
  fi
  echo "==> copying $from -> $to (the old folder is kept)"
  cp -a "$from"/. "$to"/
  _a="$(find "$from" -type f | wc -l)"; _b="$(find "$to" -type f | wc -l)"
  if [ "$_a" != "$_b" ]; then
    echo "!! file count differs ($_a vs $_b) — keeping the change pending"; return 1
  fi
  echo "==> copied $_b files"
}

job() { # <id> <copy> <sync>
  id="$1"; do_copy="$2"; do_sync="$3"
  case "$id" in
    leaderboard) conf="$CONF_LB"; wk=STRAVA_WEB_DIR;       wd="$WWW/strava"
                 sk=STRAVA_STATE_DIR;    sd=/usr/lib/strava-leaderboard; sync_bin=strava-leaderboard ;;
    my)          conf="$CONF_ME"; wk=STRAVA_MY_WEB_DIR;    wd="$WWW/strava/me"
                 sk=STRAVA_MY_STATE_DIR; sd=/usr/lib/strava-my-activities; sync_bin=strava-my-activities ;;
    healthsync)  conf="$CONF_HS"; wk=HEALTHSYNC_WEB_DIR;   wd="$WWW/strava/me"
                 sk=HEALTHSYNC_STATE_DIR; sd=/usr/lib/healthsync; sync_bin=healthsync-activities ;;
    *) echo "!! unknown job id: $id"; return 2 ;;
  esac
  pend="$conf.paths-from"
  [ -s "$pend" ] || { echo "!! nothing pending for $id"; return 2; }
  rc=0
  for k in "$wk" "$sk"; do
    old="$(grep "^$k=" "$pend" | tail -n 1 | cut -d= -f2-)" || old=""
    [ -n "$old" ] || continue
    case "$k" in "$wk") dflt="$wd" ;; *) dflt="$sd" ;; esac
    new="$(conf_val "$conf" "$k" "$dflt")"
    echo "==> $k: $old -> $new"
    copy_dir "$old" "$new" "$do_copy" || rc=1
  done
  [ "$rc" = 0 ] || return 1
  reconcile
  rm -f "$pend"
  if [ "$do_sync" = 1 ]; then
    echo "==> running $sync_bin"
    "$SYNC_DIR/$sync_bin" || { echo "!! $sync_bin failed"; return 1; }
  fi
  echo "==> done."
}

case "${1:-}" in
  "") reconcile ;;
  --job)
    id="${2:-}"; shift 2 || true
    c=0; s=0
    for a in "$@"; do
      case "$a" in --copy) c=1 ;; --sync) s=1 ;; esac
    done
    mkdir -p "$(dirname "$LOG")"
    : > "$LOG.running"
    rc=0
    job "$id" "$c" "$s" >"$LOG" 2>&1 || rc=$?
    [ "$rc" = 0 ] || echo "!! failed (exit $rc)" >>"$LOG"
    rm -f "$LOG.running"
    exit "$rc"
    ;;
  *) echo "usage: strava-apply-paths [--job leaderboard|my|healthsync [--copy] [--sync]]" >&2; exit 2 ;;
esac
