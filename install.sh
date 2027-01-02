#!/bin/sh
# Installer for StravaStats-OpenWrt. Run on the router as root:
#   ssh root@<router-ip> mkdir -p /tmp/strava
#   scp *.sh config*.example root@<router-ip>:/tmp/strava/   (not the whole repo: .git fills /tmp)
#   ssh root@<router-ip> sh /tmp/strava/install.sh
set -eu

SRC_DIR="$(cd "$(dirname "$0")" && pwd)"
# INSTALL_ROOT lets the test suite run this installer against a fake root (default: the real /).
R="${INSTALL_ROOT:-}"
BIN="/usr/bin/strava-leaderboard"
CONF="/etc/strava-leaderboard.conf"
BIN_ME="/usr/bin/strava-my-activities"
CONF_ME="/etc/strava-my-activities.conf"
BIN_HS="/usr/bin/healthsync-activities"
CONF_HS="/etc/healthsync-activities.conf"
BIN_GUARD="/usr/bin/strava-cron-guard"
BIN_EMAIL="/usr/bin/strava-email-monthly"
BIN_EMAIL_WEEKLY="/usr/bin/strava-email-weekly"
BIN_EMAIL_YEARLY="/usr/bin/strava-email-yearly"
# Cron times. On a re-install the times already in the crontab are kept (also a
# commented-out line, i.e. a job you turned off). Defaults apply to missing jobs;
# set CRON_TIME* in the environment to change a time.
CRON_TIME="${CRON_TIME:-}"                 # leaderboard:   daily at 23:50 local time
CRON_TIME_ME="${CRON_TIME_ME:-}"           # my-activities: daily at 23:55
CRON_TIME_HS="${CRON_TIME_HS:-}"           # healthsync:    daily at 23:55
CRON_TIME_EMAIL="${CRON_TIME_EMAIL:-}"     # monthly email: 1st of each month at 08:00
CRON_TIME_EMAIL_WEEKLY="${CRON_TIME_EMAIL_WEEKLY:-}" # weekly email:  every Monday at 08:00
CRON_TIME_EMAIL_YEARLY="${CRON_TIME_EMAIL_YEARLY:-}" # yearly email:  1 January at 09:00
# POSIX TZ for Europe/Warsaw incl. DST (CET/CEST). Override with TZ_POSIX="" to skip.
TZ_POSIX="${TZ_POSIX:-CET-1CEST,M3.5.0,M10.5.0/3}"

echo "==> setting router timezone so cron times are Warsaw local"
if [ -n "$TZ_POSIX" ]; then
  uci set system.@system[0].timezone="$TZ_POSIX"
  uci set system.@system[0].zonename='Europe/Warsaw'
  uci commit system
  "$R/etc/init.d/system" reload
fi

echo "==> installing dependencies (curl, jq, ca-bundle, msmtp, openssl-util)"
# OpenWrt 24.10+/snapshots use apk; older releases use opkg.
if command -v apk >/dev/null 2>&1; then
  apk update
  apk add curl jq ca-bundle msmtp openssl-util
elif command -v opkg >/dev/null 2>&1; then
  opkg update
  opkg install curl jq ca-bundle msmtp openssl-util
else
  echo "ERROR: neither apk nor opkg found — install curl, jq, ca-bundle, msmtp, and openssl-util manually" >&2
  exit 1
fi

# Create a router-local CA and a server certificate for the standard LAN IP.
# HTTPS is optional, so a failure here only warns: it must never block the
# install or the unattended restore after a sysupgrade.
# Files are generated under a .new name and renamed when complete, so an
# interrupted run is simply repeated next time. An existing complete CA is never
# replaced: it is the trust anchor installed on Android.
CERT_DIR="$R/etc/ssl/statsservicebook"
CERT_RENEW_SECS=2592000   # reissue the server certificate when < 30 days are left
# Body is a subshell: umask, trap and exit stay local to it.
setup_https_certs() (
  mkdir -p "$CERT_DIR" "$R/tmp" || exit 1
  umask 077
  EXT_FILE="$R/tmp/statsservicebook-server.ext.$$"
  trap 'rm -f "$EXT_FILE" "$CERT_DIR"/*.new' 0
  if [ ! -s "$CERT_DIR/ca.crt" ]; then
    if [ -s "$CERT_DIR/server.crt" ]; then
      echo "ca.crt is missing but server.crt exists - restore ca.crt in $CERT_DIR" >&2
      exit 1
    fi
    # A lone ca.key is left over from an interrupted run; no device can trust it yet.
    echo "==> generating local HTTPS CA"
    openssl genrsa -out "$CERT_DIR/ca.key.new" 3072 || exit 1
    openssl req -x509 -new -sha256 \
      -key "$CERT_DIR/ca.key.new" -days 3650 -out "$CERT_DIR/ca.crt.new" \
      -subj "/CN=StatsServiceBook Home CA" \
      -addext "basicConstraints=critical,CA:TRUE" \
      -addext "keyUsage=critical,keyCertSign,cRLSign" || exit 1
    mv "$CERT_DIR/ca.key.new" "$CERT_DIR/ca.key" || exit 1
    mv "$CERT_DIR/ca.crt.new" "$CERT_DIR/ca.crt" || exit 1
  fi
  chmod 0644 "$CERT_DIR/ca.crt"
  [ ! -f "$CERT_DIR/ca.key" ] || chmod 0600 "$CERT_DIR/ca.key"

  _renew=0
  if [ -s "$CERT_DIR/server.key" ] && [ -s "$CERT_DIR/server.crt" ]; then
    chmod 0600 "$CERT_DIR/server.key"; chmod 0644 "$CERT_DIR/server.crt"
    openssl x509 -in "$CERT_DIR/server.crt" -noout -checkend "$CERT_RENEW_SECS" >/dev/null && exit 0
    # Do not overwrite a certificate the user made for another address.
    if ! openssl x509 -in "$CERT_DIR/server.crt" -noout -text | grep -Eq 'IP Address:192\.168\.1\.1(,|[[:space:]]|$)'; then
      echo "server.crt expires soon but was not issued for 192.168.1.1 - renew it manually" >&2
      exit 1
    fi
    _renew=1
  fi
  if [ ! -s "$CERT_DIR/ca.key" ]; then
    echo "ca.key is missing - restore it in $CERT_DIR to issue a server certificate" >&2
    exit 1
  fi
  if [ "$_renew" = 1 ]; then
    echo "==> renewing local HTTPS server certificate for 192.168.1.1"
    cp "$CERT_DIR/server.key" "$CERT_DIR/server.key.new" || exit 1
  else
    echo "==> generating local HTTPS server certificate for 192.168.1.1"
    openssl genrsa -out "$CERT_DIR/server.key.new" 3072 || exit 1
  fi
  openssl req -new -key "$CERT_DIR/server.key.new" -out "$CERT_DIR/server.csr" \
    -subj "/CN=192.168.1.1" || exit 1
  cat > "$EXT_FILE" <<'CERT_EXT' || exit 1
subjectAltName=IP:192.168.1.1
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature,keyEncipherment
extendedKeyUsage=serverAuth
subjectKeyIdentifier=hash
authorityKeyIdentifier=keyid,issuer
CERT_EXT
  openssl x509 -req -in "$CERT_DIR/server.csr" \
    -CA "$CERT_DIR/ca.crt" -CAkey "$CERT_DIR/ca.key" -CAcreateserial \
    -out "$CERT_DIR/server.crt.new" -days 365 -sha256 -extfile "$EXT_FILE" || exit 1
  chmod 0644 "$CERT_DIR/server.crt.new"
  mv "$CERT_DIR/server.key.new" "$CERT_DIR/server.key" || exit 1
  mv "$CERT_DIR/server.crt.new" "$CERT_DIR/server.crt" || exit 1
  # uhttpd reads the certificate at start, so restart it if it uses this one.
  if [ "$_renew" = 1 ] && [ "$(uci -q get uhttpd.main.cert)" = /etc/ssl/statsservicebook/server.crt ]; then
    echo "==> restarting uhttpd to load the renewed certificate"
    "$R/etc/init.d/uhttpd" restart || exit 1
  fi
)
if ! setup_https_certs; then
  echo "WARNING: local HTTPS certificates were not set up (see above) - continuing; HTTPS is optional" >&2
fi

echo "==> installing $BIN"
cp "$SRC_DIR/strava-leaderboard.sh" "$R$BIN"
chmod 0755 "$R$BIN"

if [ ! -f "$R$CONF" ]; then
  echo "==> installing config template to $CONF (edit it before running!)"
  cp "$SRC_DIR/config.example" "$R$CONF"
  chmod 0600 "$R$CONF"
else
  echo "==> $CONF already exists — leaving it untouched"
fi

echo "==> installing $BIN_GUARD and email scripts"
cp "$SRC_DIR/strava-cron-guard.sh"    "$R$BIN_GUARD"
chmod 0755 "$R$BIN_GUARD"
cp "$SRC_DIR/strava-email-monthly.sh" "$R$BIN_EMAIL"
chmod 0755 "$R$BIN_EMAIL"
cp "$SRC_DIR/strava-email-monthly.sh" "$R$BIN_EMAIL_WEEKLY"
chmod 0755 "$R$BIN_EMAIL_WEEKLY"
cp "$SRC_DIR/strava-email-monthly.sh" "$R$BIN_EMAIL_YEARLY"
chmod 0755 "$R$BIN_EMAIL_YEARLY"
rm -f "$R/usr/bin/strava-email-quarterly"

echo "==> installing shared library and HTML helpers"
cp "$SRC_DIR/strava-lib.sh"               "$R/usr/bin/strava-lib.sh"
chmod 0644 "$R/usr/bin/strava-lib.sh"
cp "$SRC_DIR/strava-my-html-dashboard.sh" "$R/usr/bin/strava-my-html-dashboard.sh"
chmod 0644 "$R/usr/bin/strava-my-html-dashboard.sh"
cp "$SRC_DIR/strava-my-html-detail.sh"   "$R/usr/bin/strava-my-html-detail.sh"
chmod 0644 "$R/usr/bin/strava-my-html-detail.sh"
cp "$SRC_DIR/strava-my-html-bike.sh"     "$R/usr/bin/strava-my-html-bike.sh"
chmod 0644 "$R/usr/bin/strava-my-html-bike.sh"
cp "$SRC_DIR/strava-my-html-stats.sh"    "$R/usr/bin/strava-my-html-stats.sh"
chmod 0644 "$R/usr/bin/strava-my-html-stats.sh"
cp "$SRC_DIR/strava-my-html-year.sh"     "$R/usr/bin/strava-my-html-year.sh"
chmod 0644 "$R/usr/bin/strava-my-html-year.sh"
cp "$SRC_DIR/strava-my-html-heatmap.sh" "$R/usr/bin/strava-my-html-heatmap.sh"
chmod 0644 "$R/usr/bin/strava-my-html-heatmap.sh"
cp "$SRC_DIR/strava-my-html-data-quality.sh" "$R/usr/bin/strava-my-html-data-quality.sh"
chmod 0644 "$R/usr/bin/strava-my-html-data-quality.sh"
cp "$SRC_DIR/strava-my-html-settings.sh"     "$R/usr/bin/strava-my-html-settings.sh"
chmod 0644 "$R/usr/bin/strava-my-html-settings.sh"
cp "$SRC_DIR/strava-my-feed-api.sh"        "$R/usr/bin/strava-my-feed-api.sh"
chmod 0644 "$R/usr/bin/strava-my-feed-api.sh"
cp "$SRC_DIR/strava-my-feed-scrape.sh"     "$R/usr/bin/strava-my-feed-scrape.sh"
chmod 0644 "$R/usr/bin/strava-my-feed-scrape.sh"
cp "$SRC_DIR/strava-my-detail-backfill.sh" "$R/usr/bin/strava-my-detail-backfill.sh"
chmod 0644 "$R/usr/bin/strava-my-detail-backfill.sh"
cp "$SRC_DIR/strava-my-bike-alert.sh"      "$R/usr/bin/strava-my-bike-alert.sh"
chmod 0644 "$R/usr/bin/strava-my-bike-alert.sh"
cp "$SRC_DIR/strava-render-pages.sh"       "$R/usr/bin/strava-render-pages.sh"
chmod 0644 "$R/usr/bin/strava-render-pages.sh"
cp "$SRC_DIR/strava-leaderboard-html.sh"   "$R/usr/bin/strava-leaderboard-html.sh"
chmod 0644 "$R/usr/bin/strava-leaderboard-html.sh"
cp "$SRC_DIR/strava-offline.sh"           "$R/usr/bin/strava-offline.sh"
chmod 0644 "$R/usr/bin/strava-offline.sh"
cp "$SRC_DIR/healthsync-fit-import.sh"     "$R/usr/bin/healthsync-fit-import.sh"
chmod 0644 "$R/usr/bin/healthsync-fit-import.sh"

# Config templates: the Settings page (settings.html) parses these on every request
# to build its form, so a variable added to a template appears there automatically.
echo "==> installing config templates to /usr/share/strava-config"
mkdir -p "$R/usr/share/strava-config/"
cp "$SRC_DIR/config.example" "$SRC_DIR/config-my.example" "$SRC_DIR/config-healthsync.example" "$R/usr/share/strava-config/"

echo "==> installing $BIN_ME"
cp "$SRC_DIR/strava-my-activities.sh" "$R$BIN_ME"
chmod 0755 "$R$BIN_ME"

if [ ! -f "$R$CONF_ME" ]; then
  echo "==> installing config template to $CONF_ME (edit it before running!)"
  cp "$SRC_DIR/config-my.example" "$R$CONF_ME"
  chmod 0600 "$R$CONF_ME"
else
  echo "==> $CONF_ME already exists — leaving it untouched"
fi

echo "==> installing $BIN_HS"
cp "$SRC_DIR/healthsync-activities.sh" "$R$BIN_HS"
chmod 0755 "$R$BIN_HS"

if [ ! -f "$R$CONF_HS" ]; then
  echo "==> installing config template to $CONF_HS (edit it before running!)"
  cp "$SRC_DIR/config-healthsync.example" "$R$CONF_HS"
  chmod 0600 "$R$CONF_HS"
else
  echo "==> $CONF_HS already exists — leaving it untouched"
fi

# --- Reconcile web symlinks when output dirs are relocated off flash ----------
# By default each dashboard is written straight into uhttpd's web root
# (/www/strava and /www/strava/me). If a config points STRAVA_WEB_DIR /
# STRAVA_MY_WEB_DIR elsewhere (e.g. a USB disk, to spare the 16 MB flash
# overlay), uhttpd still only serves /www — so recreate the symlinks that bridge
# the served path to the relocated output. Idempotent: a no-op when the dirs are
# the defaults, and safe to re-run.

# Read one KEY="value" from a config without pulling its secrets into our env.
conf_val() { # <conf-file> <key> <default>
  ( set +eu; [ -f "$1" ] && . "$1"; eval "printf '%s' \"\${$2:-$3}\"" )
}

# Install the apply-paths helper (also used by the Settings page "Apply paths"
# button) and run its reconcile: web symlinks, state dirs, sysupgrade entries.
cp "$SRC_DIR/strava-apply-paths.sh" "$R/usr/bin/strava-apply-paths"
chmod 0755 "$R/usr/bin/strava-apply-paths"
HS_STATE="$(conf_val "$R$CONF_HS" HEALTHSYNC_STATE_DIR /usr/lib/healthsync)"
ME_WEB="$(conf_val "$R$CONF_ME" STRAVA_MY_WEB_DIR "$R/www/strava/me")"
CONF_LB="$R$CONF" CONF_ME="$R$CONF_ME" CONF_HS="$R$CONF_HS" WWW_ROOT="$R/www" SYSUPGRADE_CONF="$R/etc/sysupgrade.conf" "$R/usr/bin/strava-apply-paths"


# --- Ensure uhttpd serves the bike-service CGI --------------------------------
# The My Activities "Bike service" page (http://<router>/strava/me/bike.html)
# saves its data through a CGI that strava-my-activities writes to /www/cgi-bin.
# uhttpd serves that prefix as CGI by default; set it idempotently in case a
# custom config dropped it. Only commits + reloads when a change was needed.
if command -v uci >/dev/null 2>&1 && uci -q get uhttpd.main >/dev/null 2>&1; then
  CUR_CGI="$(uci -q get uhttpd.main.cgi_prefix || true)"
  if [ "$CUR_CGI" != "/cgi-bin" ]; then
    echo "==> enabling uhttpd CGI (cgi_prefix=/cgi-bin) for the bike-service page"
    uci set uhttpd.main.cgi_prefix='/cgi-bin'
    uci commit uhttpd
    "$R/etc/init.d/uhttpd" reload
  else
    echo "==> uhttpd CGI already enabled (cgi_prefix=/cgi-bin)"
  fi
fi

# --- Settings page (fresh-install bootstrap) -----------------------------------
# settings.html + the config-edit CGI are normally regenerated by every sync run,
# but a sync can't render until its credentials are filled in - so write them now.
# That makes http://<router>/strava/me/settings.html usable straight after install,
# which is where you enter those credentials. Safe to re-run.
echo "==> writing the Settings page (http://<router-ip>/strava/me/settings.html)"
(
  CGI_DIR="${STRAVA_MY_CGI_DIR:-$R/www/cgi-bin}"; WEB_DIR="$ME_WEB"
  STRAVA_CONFIG_TEMPLATES="$R/usr/share/strava-config"
  STRAVA_LEADERBOARD_CONF="$R$CONF"; STRAVA_MY_CONF="$R$CONF_ME"; HEALTHSYNC_CONF="$R$CONF_HS"
  log() { echo "    $*"; }
  mkdir -p "$CGI_DIR" "$WEB_DIR"
  # shellcheck disable=SC1091
  . "$R/usr/bin/strava-my-html-settings.sh"
  # shellcheck disable=SC1091
  . "$R/usr/bin/strava-offline.sh"
) || echo "WARNING: could not write the Settings page (it is rewritten on the next sync run)"

# --- Sysupgrade self-heal -----------------------------------------------------
# sysupgrade wipes /usr/bin and packages but keeps /etc. Stage a copy of this
# repo on persistent storage and install a boot hook (/etc/rc.local ->
# /etc/strava-restore.sh) that re-runs install.sh when the scripts are gone.
ME_STATE="$(conf_val "$R$CONF_ME" STRAVA_MY_STATE_DIR /usr/lib/strava-my-activities)"
BUNDLE_DIR="${STRAVA_BUNDLE_DIR:-$ME_STATE/install-bundle}"
echo "==> staging install bundle in $BUNDLE_DIR"
mkdir -p "$BUNDLE_DIR"
if [ "$SRC_DIR" != "$BUNDLE_DIR" ]; then
  cp "$SRC_DIR"/*.sh "$SRC_DIR"/config*.example "$BUNDLE_DIR"/
fi

cp "$SRC_DIR/strava-restore.sh" "$R/etc/strava-restore.sh"
chmod 0755 "$R/etc/strava-restore.sh"
printf 'STRAVA_BUNDLE_DIR="%s"\n' "$BUNDLE_DIR" > "$R/etc/strava-restore.conf"

RESTORE_LINE='[ -f /usr/bin/strava-lib.sh ] || sh /etc/strava-restore.sh >/dev/null 2>&1 &'
if ! grep -qF 'strava-restore.sh' "$R/etc/rc.local" 2>/dev/null; then
  echo "==> adding sysupgrade restore hook to /etc/rc.local"
  _rc_tmp="$R/etc/rc.local.new"
  _rc_done=0
  : > "$_rc_tmp"
  if [ -f "$R/etc/rc.local" ]; then
    while IFS= read -r _line || [ -n "$_line" ]; do
      if [ "$_rc_done" = 0 ] && [ "$_line" = "exit 0" ]; then
        printf '%s\n' "$RESTORE_LINE" >> "$_rc_tmp"; _rc_done=1
      fi
      printf '%s\n' "$_line" >> "$_rc_tmp"
    done < "$R/etc/rc.local"
  fi
  if [ "$_rc_done" = 0 ]; then
    printf '%s\nexit 0\n' "$RESTORE_LINE" >> "$_rc_tmp"
  fi
  chmod 0755 "$_rc_tmp"
  mv "$_rc_tmp" "$R/etc/rc.local"
else
  echo "==> /etc/rc.local restore hook already present"
fi

# Keep everything the restore needs across sysupgrade (append missing only).
# Paths on an external disk are never listed: sysupgrade does not touch the disk,
# but would pack them (hundreds of MB of GPX) into the settings backup, which can
# cost the router its whole configuration. Entries added by older versions go away.
echo "==> ensuring /etc/sysupgrade.conf lists installed files and state"
touch "$R/etc/sysupgrade.conf"
for _p in \
    "$BIN" "$BIN_ME" "$BIN_HS" "$BIN_GUARD" "$BIN_EMAIL" "$BIN_EMAIL_WEEKLY" "$BIN_EMAIL_YEARLY" \
    /usr/bin/strava-lib.sh /usr/bin/strava-my-html-dashboard.sh /usr/bin/strava-my-html-detail.sh \
    /usr/bin/strava-my-html-bike.sh /usr/bin/strava-my-html-stats.sh /usr/bin/strava-my-html-year.sh /usr/bin/strava-my-html-heatmap.sh \
    /usr/bin/strava-my-html-data-quality.sh /usr/bin/strava-my-html-settings.sh /usr/bin/strava-apply-paths /usr/share/strava-config /usr/bin/strava-my-feed-api.sh /usr/bin/strava-my-feed-scrape.sh \
    /usr/bin/strava-my-detail-backfill.sh /usr/bin/strava-my-bike-alert.sh /usr/bin/strava-render-pages.sh \
    /usr/bin/strava-leaderboard-html.sh /usr/bin/healthsync-fit-import.sh /usr/bin/strava-offline.sh \
    /etc/uhttpd.crt /etc/uhttpd.key "$CONF" "$CONF_ME" "$CONF_HS" \
    /etc/ssl/statsservicebook \
    /etc/rc.local /etc/strava-restore.sh /etc/strava-restore.conf \
    "$(conf_val "$R$CONF" STRAVA_STATE_DIR /usr/lib/strava-leaderboard)" "$ME_STATE" "$HS_STATE" "$BUNDLE_DIR"; do
  case "$_p" in
    /mnt/*|/media/*)
      if grep -qxF "$_p" "$R/etc/sysupgrade.conf"; then
        grep -vxF "$_p" "$R/etc/sysupgrade.conf" > "$R/etc/sysupgrade.conf.new" || true
        cat "$R/etc/sysupgrade.conf.new" > "$R/etc/sysupgrade.conf"; rm -f "$R/etc/sysupgrade.conf.new"
        echo "==> removed $_p from sysupgrade.conf (external disk, not part of the backup)"
      fi
      continue ;;
  esac
  grep -qxF "$_p" "$R/etc/sysupgrade.conf" || echo "$_p" >> "$R/etc/sysupgrade.conf"
done

echo "==> scheduling runs (existing cron times are kept)"
CRON_OLD="$(crontab -l 2>/dev/null || true)"

# Print the schedule(s) a job has in the current crontab, "#"-prefixed when the
# line is commented out. Plain comments that only mention the job are ignored.
cron_times() { # <job>
  printf '%s\n' "$CRON_OLD" | awk -v job="$1" '
    index($0, job) {
      line = $0; off = ""
      if (line ~ /^[ \t]*#/) { off = "#"; sub(/^[ \t#]+/, "", line) }
      n = split(line, f, " ")
      if (f[1] ~ /^@[a-z]+$/ && n > 1) t = f[1]
      else {
        if (n < 6) next
        for (i = 1; i <= 5; i++) if (f[i] !~ /^[0-9A-Za-z*\/,-]+$/ || (i < 4 && f[i] !~ /^[0-9*]/)) next
        t = f[1] " " f[2] " " f[3] " " f[4] " " f[5]
      }
      if (!seen[off t]++) print off t
    }'
}
# Print the crontab line(s) for a job: explicit time, else current time, else default.
cron_job() { # <job> <explicit time> <default time>
  _ct="$2"
  [ -n "$_ct" ] || _ct="$(cron_times "$1")"
  [ -n "$_ct" ] || _ct="$3"
  [ -n "$_ct" ] || return 0
  printf '%s\n' "$_ct" | while IFS= read -r _t; do
    echo "$_t $BIN_GUARD $1 >> /var/log/$1.log 2>&1"
  done
}

# No HealthSync line although my-activities is scheduled: it was removed on purpose.
CRON_DEF_HS="55 23 * * *"
if [ -n "$(cron_times strava-my-activities)" ] && [ -z "$(cron_times healthsync-activities)" ] && [ -z "$CRON_TIME_HS" ]; then
  CRON_DEF_HS=""
  echo "    healthsync-activities is not scheduled - leaving it off (enable: CRON_TIME_HS='55 23 * * *' sh install.sh)"
fi
CRON_NEW="$(
  printf '%s\n' "$CRON_OLD" \
    | grep -v 'strava-leaderboard' \
    | grep -v 'strava-my-activities' \
    | grep -v 'healthsync-activities' \
    | grep -v 'strava-email-monthly' \
    | grep -v 'strava-email-weekly' \
    | grep -v 'strava-email-yearly' \
    | grep -v 'strava-email-quarterly' \
    || true
  cron_job strava-leaderboard "$CRON_TIME" "50 23 * * *"
  cron_job strava-my-activities "$CRON_TIME_ME" "55 23 * * *"
  cron_job healthsync-activities "$CRON_TIME_HS" "$CRON_DEF_HS"
  cron_job strava-email-monthly "$CRON_TIME_EMAIL" "0 8 1 * *"
  cron_job strava-email-weekly "$CRON_TIME_EMAIL_WEEKLY" "0 8 * * 1"
  cron_job strava-email-yearly "$CRON_TIME_EMAIL_YEARLY" "0 9 1 1 *"
)"
printf '%s\n' "$CRON_NEW" | grep -E 'strava-|healthsync-' | sed 's/^/    /' || true
printf '%s\n' "$CRON_NEW" | crontab -
"$R/etc/init.d/cron" enable
"$R/etc/init.d/cron" restart

cat <<EOF

==> Done. Next steps:

    Easiest: open http://<router-ip>/strava/me/settings.html and fill in the
    configuration of the sources you use there (hide the ones you don't).
    Or edit the files by hand, as below.

    Android HTTPS: download the CA certificate from Settings and use the
    displayed uhttpd commands if you want to enable HTTPS (this also changes LuCI).

    Club leaderboard:
    1) Edit your secrets:        vi $CONF
    2) Run once to verify:       $BIN          (output should end with 'done.')
    3) Open the dashboard:       http://<router-ip>/strava/

    My activities (Strava API — active until subscription lapses):
    1) Edit your secrets:        vi $CONF_ME
    2) Run once to verify:       $BIN_ME       (output should end with 'done.')
    3) Open the dashboard:       http://<router-ip>/strava/me/
    4) Track bike maintenance:   http://<router-ip>/strava/me/bike.html

    My activities (HealthSync / Google Drive — Strava-API-free):
    1) Edit your secrets:        vi $CONF_HS
    2) Run once to verify:       $BIN_HS       (output should end with 'done.')
    3) When Strava API access ends, remove the my-activities cron line:
         crontab -l | grep -v 'strava-my-activities' | crontab -

    Email (optional — configure in $CONF):
      STRAVA_EMAIL_SMTP / STRAVA_EMAIL_USER / STRAVA_EMAIL_FROM
      STRAVA_EMAIL_TO         — monthly leaderboard recipients (comma-separated, sent 1st of month)
      STRAVA_EMAIL_WEEKLY_TO  — weekly leaderboard recipients  (comma-separated, sent every Monday)
      STRAVA_EMAIL_ALERTS_TO  — cron error alert recipients    (comma-separated)
      Test monthly email:  STRAVA_EMAIL_TEST_MONTH=YYYY-MM $BIN_EMAIL
      Test weekly email:   STRAVA_WEEKLY_TEST_MONTH=YYYY-MM $BIN_EMAIL_WEEKLY

    Logs:
      /var/log/strava-leaderboard.log    (in RAM; cleared on reboot)
      /var/log/strava-my-activities.log  (in RAM; cleared on reboot)
      /var/log/healthsync-activities.log (in RAM; cleared on reboot)
      /var/log/strava-email-monthly.log  (in RAM; cleared on reboot)
      /var/log/strava-email-weekly.log   (in RAM; cleared on reboot)
    Cron:    crontab -l
EOF
