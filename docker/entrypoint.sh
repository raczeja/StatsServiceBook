#!/bin/sh
# Docker entrypoint for StatsServiceBook.
# Seeds editable configs under /data/config (so the Settings page works with no
# mounted file), wires up crond, writes the Settings page, then starts lighttpd.
set -eu

# Overridable only so test/shell-tests.sh can run this against a scratch tree
# (SSB_PREPARE_ONLY=1 also stops before crond/lighttpd). Production uses the defaults.
DATA="${SSB_DATA:-/data}"
WEB="${SSB_WEB:-/www}"
CGI="$WEB/cgi-bin"
ETC="${SSB_ETC:-/etc}"
BIN="${SSB_BIN:-/usr/local/bin}"
CONF_DIR="$DATA/config"
TPL="${SSB_TPL:-/usr/share/strava-config/docker}"

mkdir -p \
  "$CGI" \
  "$CONF_DIR" \
  "$DATA/strava-leaderboard" \
  "$DATA/strava-my-activities" \
  "$DATA/healthsync" \
  "$WEB/strava/me/details" \
  "$WEB/strava/me/gpx" \
  "${SSB_LOG:-/var/log}"

# --- configs -----------------------------------------------------------------
# The live config is always /data/config/<name>.conf (the image sets the env vars
# the scripts and the Settings CGI read). Order of precedence per file:
#   1. a file bind-mounted at /etc/<name>.conf (legacy setup) is copied over the
#      volume copy at every start, so the mount stays the source of truth;
#   2. otherwise the volume copy is kept, seeded from the template on first start.
for _n in strava-my-activities strava-leaderboard healthsync-activities; do
  _live="$CONF_DIR/$_n.conf"
  if [ -f "$ETC/$_n.conf" ] && [ ! -L "$ETC/$_n.conf" ]; then
    cp "$ETC/$_n.conf" "$_live"
    echo "==> $_n.conf: using the mounted $ETC/$_n.conf (Settings page edits are overwritten at restart)"
  else
    if [ ! -f "$_live" ]; then
      cp "$TPL/$_n.conf.example" "$_live"
      echo "==> $_n.conf: created from template - fill it in on the Settings page"
    fi
    ln -sf "$_live" "$ETC/$_n.conf"
  fi
  chmod 600 "$_live"
done

# --- run wrapper -------------------------------------------------------------
# cron and RUN_ON_START both go through this: a source whose credentials are still
# empty is skipped quietly instead of failing, so the schedule needs no editing
# after the user fills in the Settings page.
cat > "$BIN/ssb-run" <<'WRAP'
#!/bin/sh
# usage: ssb-run leaderboard|my|healthsync
case "$1" in
  leaderboard) _c="$STRAVA_LEADERBOARD_CONF"; _b=strava-leaderboard ;;
  my)          _c="$STRAVA_MY_CONF";          _b=strava-my-activities ;;
  healthsync)  _c="$HEALTHSYNC_CONF";         _b=healthsync-activities ;;
  *) echo "usage: ssb-run leaderboard|my|healthsync" >&2; exit 2 ;;
esac
_ok=$(
  # shellcheck disable=SC1090
  . "$_c" 2>/dev/null || exit 0
  case "$1" in
    leaderboard) [ -n "${STRAVA_SESSION_COOKIE:-}" ] && [ -n "${STRAVA_CLUB_IDS:-}" ] && echo 1 ;;
    my)          { [ -n "${STRAVA_SESSION_COOKIE:-}" ] || { [ -n "${STRAVA_CLIENT_ID:-}" ] && [ -n "${STRAVA_REFRESH_TOKEN:-}" ]; }; } && echo 1 ;;
    healthsync)  { [ -n "${GOOGLE_REFRESH_TOKEN:-}" ] || [ -n "${LOCAL_DRIVE_DIR:-}" ]; } && echo 1 ;;
  esac
)
if [ "$_ok" != 1 ]; then
  echo "==> $_b: skipped - not configured yet (open /strava/me/settings.html)"
  exit 0
fi
exec "$_b"
WRAP
chmod 0755 "$BIN/ssb-run"

CRON_FILE="${SSB_CRON_FILE:-/tmp/crontab}"
: > "$CRON_FILE"
echo "${CRON_LEADERBOARD:-50 23 * * *} ssb-run leaderboard >> /var/log/strava-leaderboard.log 2>&1" >> "$CRON_FILE"
echo "${CRON_MY_ACTIVITIES:-55 23 * * *} ssb-run my >> /var/log/strava-my-activities.log 2>&1" >> "$CRON_FILE"
echo "${CRON_HEALTHSYNC:-55 23 * * *} ssb-run healthsync >> /var/log/healthsync-activities.log 2>&1" >> "$CRON_FILE"
if [ "${SSB_PREPARE_ONLY:-0}" != 1 ]; then
  crontab "$CRON_FILE"
  crond
fi

# --- Settings page -------------------------------------------------------------
# Written now so a fresh container is usable before the first sync. Later runs
# regenerate it. Until then, /strava/me/ redirects to it.
(
  CGI_DIR="$CGI"
  WEB_DIR="$WEB/strava/me"
  log() { echo "==> $*"; }
  # shellcheck disable=SC1091
  . "${SSB_SETTINGS_SH:-/usr/bin/strava-my-html-settings.sh}"
) || echo "WARNING: could not write the Settings page"
# The Settings page's "Run sync now" button POSTs to /cgi-bin/trigger-sync, which the
# renderer only writes after a *successful* sync - so on a fresh container (or while the
# credentials are still wrong) it would 404. Extract that one CGI from the installed
# helper now (single source of truth) so the button works from the very first start.
_dq="${SSB_DQ_SH:-/usr/bin/strava-my-html-data-quality.sh}"
if [ -f "$_dq" ] && [ ! -x "$CGI/trigger-sync" ]; then
  sed -n '/^cat > "\$CGI_DIR\/trigger-sync" <<.CGI.$/,/^CGI$/p' "$_dq" | sed '1d;$d' > "$CGI/trigger-sync"
  chmod 0755 "$CGI/trigger-sync"
  echo "==> wrote $CGI/trigger-sync"
fi
if [ ! -f "$WEB/strava/me/index.html" ]; then
  printf '<!doctype html><meta charset="utf-8"><meta http-equiv="refresh" content="0;url=settings.html"><a href="settings.html">Open Settings</a>\n' \
    > "$WEB/strava/me/index.html"
fi

# Landing page at the web root, so http://localhost/ (or whatever host port was
# mapped) lands on the dashboard instead of a directory listing / 404.
printf '<!doctype html><meta charset="utf-8"><meta http-equiv="refresh" content="0;url=strava/me/"><a href="strava/me/">StatsServiceBook</a>\n' \
  > "$WEB/index.html"

[ "${SSB_PREPARE_ONLY:-0}" = 1 ] && exit 0

cat <<'BANNER'
==> serving on :80 inside the container
==>
==>   Open (replace PORT with the host port you mapped with -p PORT:80;
==>   leave it out if you mapped 80):
==>     Settings (first-time setup): http://localhost:PORT/strava/me/settings.html
==>     My activities dashboard:     http://localhost:PORT/strava/me/
==>     Club leaderboard:            http://localhost:PORT/strava/
==>
==>   Port 80 busy or answering 404 (e.g. Windows IIS)? Use -p 8080:80
BANNER

# Optional first-run: execute each configured source once before handing off.
if [ "${RUN_ON_START:-0}" = "1" ]; then
  echo "==> RUN_ON_START=1: running initial sync (pages are available once it finishes)"
  for _j in leaderboard my healthsync; do
    ssb-run "$_j" 2>&1 || echo "ERROR: $_j failed"
  done
  echo "==> initial sync finished"
fi

exec lighttpd -D -f /etc/lighttpd/lighttpd.conf
