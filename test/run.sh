#!/bin/sh
# Local test harness for club + My Activities pages + bike-service CGI.
# Extracts each page from its dedicated helper script (the single source of
# truth — no copy/paste drift), lays them out like the router does, and
# serves them with lighttpd (CGI/1.1 compliant POST handling).
# Used inside the container built by Containerfile; not shipped to the router.
set -eu

# Scripts are installed by the production image at /usr/bin/ — no /opt/ copies needed.
DASHBOARD=/usr/bin/strava-my-html-dashboard.sh
DETAIL=/usr/bin/strava-my-html-detail.sh
BIKE=/usr/bin/strava-my-html-bike.sh
STATS=/usr/bin/strava-my-html-stats.sh
YEAR=/usr/bin/strava-my-html-year.sh
HEATMAP=/usr/bin/strava-my-html-heatmap.sh
DATA_QUALITY=/usr/bin/strava-my-html-data-quality.sh
SETTINGS=/usr/bin/strava-my-html-settings.sh
CLUB=/usr/bin/strava-leaderboard-html.sh
OFFLINE=/usr/bin/strava-offline.sh

WEB=/www/strava/me
DATA=/data/bike-service.json
CLUB_WEB=/www/strava

mkdir -p "$WEB/details" "$WEB/gpx" "$CLUB_WEB" /www/cgi-bin /data

# Extract each page from its helper script's <<'HTML' heredoc.
awk '/^cat > "\$WEB_DIR\/index\.html" <<.HTML.$/{f=1;next}    /^HTML$/{f=0} f' "$DASHBOARD" > "$WEB/index.html"
awk '/^cat > "\$WEB_DIR\/index\.html" <<.HTML.$/{f=1;next}    /^HTML$/{f=0} f' "$CLUB"      > "$CLUB_WEB/index.html"
awk '/^cat > "\$WEB_DIR\/monthly\.html" <<.HTML.$/{f=1;next} /^HTML$/{f=0} f' "$CLUB"      > "$CLUB_WEB/monthly.html"
awk '/^cat > "\$WEB_DIR\/activity\.html" <<.HTML.$/{f=1;next} /^HTML$/{f=0} f' "$DETAIL"    > "$WEB/activity.html"
awk '/^cat > "\$WEB_DIR\/stats\.html" <<.HTML.$/{f=1;next}    /^HTML$/{f=0} f' "$STATS"     > "$WEB/stats.html"
awk '/^cat > "\$WEB_DIR\/year\.html" <<.HTML.$/{f=1;next} /^HTML$/{f=0} f' "$YEAR" > "$WEB/year.html"
awk '/^cat > "\$WEB_DIR\/heatmap\.html" <<.HTML.$/{f=1;next} /^HTML$/{f=0} f' "$HEATMAP" > "$WEB/heatmap.html"
awk '/^cat > "\$WEB_DIR\/data-quality\.html" <<.HTML.$/{f=1;next} /^HTML$/{f=0} f' "$DATA_QUALITY" > "$WEB/data-quality.html"
awk '/^cat > "\$WEB_DIR\/settings\.html" <<.HTML.$/{f=1;next} /^HTML$/{f=0} f' "$SETTINGS" > "$WEB/settings.html"
# Offline layer (service worker + shared client script) for both page trees.
# (sourced, so sw.js/offline.js/manifest.webmanifest/icon.svg come out exactly as in production)
( WEB_DIR="$WEB"; log() { :; }; . "$OFFLINE" )
( WEB_DIR="$CLUB_WEB"; PWA_NAME="Club Leaderboard"; PWA_SHORT_NAME="Club"; log() { :; }; . "$OFFLINE" )
{
  printf '%s\n' '<!doctype html><html lang="en"><head>'
  printf '<script>var _CFG={defaultBikeName:""};</script>\n'
  awk '/^cat >> "\$WEB_DIR\/bike\.html" <<.HTML.$/{f=1;next} /^HTML$/{f=0} f' "$BIKE"
} > "$WEB/bike.html"

# CGI: prepend the two lines the main script injects (shebang + data path),
# then the body of the <<'CGI' heredoc in strava-my-html-bike.sh.
{
  echo '#!/bin/sh'
  echo "DATA_FILE=\"$DATA\""
  awk '/^cat >> "\$CGI_DIR\/bike-service" <<.CGI.$/{f=1;next} /^CGI$/{f=0} f' "$BIKE"
} > /www/cgi-bin/bike-service
chmod 0755 /www/cgi-bin/bike-service

BIKE_ASSIGN=/data/bike-assignments.json
[ -f "$BIKE_ASSIGN" ] || printf '{}' > "$BIKE_ASSIGN"
{
  echo '#!/bin/sh'
  echo "DATA_FILE=\"$BIKE_ASSIGN\""
  awk '/^cat >> "\$CGI_DIR\/bike-assign" <<.CGI.$/{f=1;next} /^CGI$/{f=0} f' "$BIKE"
} > /www/cgi-bin/bike-assign
chmod 0755 /www/cgi-bin/bike-assign

GOALS_DATA=/data/ride-goals.json
{
  echo '#!/bin/sh'
  echo "DATA_FILE=\"$GOALS_DATA\""
  awk '/^cat >> "\$CGI_DIR\/ride-goals" <<.CGI.$/{f=1;next} /^CGI$/{f=0} f' "$STATS"
} > /www/cgi-bin/ride-goals
chmod 0755 /www/cgi-bin/ride-goals

# trigger-sync CGI: extracted directly from strava-my-html-data-quality.sh
# (the heredoc already contains #!/bin/sh; no prefix needed).
awk '/^cat > "\$CGI_DIR\/trigger-sync" <<.CGI.$/{f=1;next} /^CGI$/{f=0} f' "$DATA_QUALITY" > /www/cgi-bin/trigger-sync
chmod 0755 /www/cgi-bin/trigger-sync

# update-cookie CGI: mirror the production config preamble and extract its body.
{
  echo '#!/bin/sh'
  echo 'MY_CONF="/etc/strava-my-activities.conf"'
  echo 'LB_CONF="/etc/strava-leaderboard.conf"'
  echo 'MY_STATE_DIR="/data/strava-my-activities"'
  awk '/^  cat <<.CGI.$/{f=1;next} f && /^CGI$/{exit} f' "$DATA_QUALITY"
} > /www/cgi-bin/update-cookie
chmod 0755 /www/cgi-bin/update-cookie

# config-edit CGI (Settings page): same preamble the generator prints, but pointed at
# throw-away confs under /data/settings-test so tests never touch real config.
# Templates are the real config*.example files shipped by the production image.
SCONF=/data/settings-test; mkdir -p "$SCONF"
for _p in "leaderboard:config.example" "my:config-my.example" "healthsync:config-healthsync.example"; do
  _id="${_p%%:*}"; _tpl="${_p#*:}"
  case "$_id" in leaderboard) _cf=strava-leaderboard.conf ;; my) _cf=strava-my-activities.conf ;; healthsync) _cf=healthsync-activities.conf ;; esac
  # healthsync stays an untouched template -> exercises the "not configured" hiding
  [ -f "$SCONF/$_cf" ] || cp "/usr/share/strava-config/$_tpl" "$SCONF/$_cf"
done
# leaderboard + my: pretend the user edited them (differs from the template)
grep -q '^STRAVA_CLUB_IDS="777"' "$SCONF/strava-leaderboard.conf" || sed -i 's/^STRAVA_CLUB_IDS=.*/STRAVA_CLUB_IDS="777"/' "$SCONF/strava-leaderboard.conf"
grep -q '^STRAVA_CLIENT_ID="4242"' "$SCONF/strava-my-activities.conf" || sed -i 's/^STRAVA_CLIENT_ID=.*/STRAVA_CLIENT_ID="4242"/' "$SCONF/strava-my-activities.conf"
{
  echo '#!/bin/sh'
  echo 'TPL_DIR="/usr/share/strava-config"'
  echo "CONF_LB=\"$SCONF/strava-leaderboard.conf\""
  echo "CONF_ME=\"$SCONF/strava-my-activities.conf\""
  echo "CONF_HS=\"$SCONF/healthsync-activities.conf\""
  awk '/^  cat <<.CGI.$/{f=1;next} f && /^CGI$/{exit} f' "$SETTINGS"
} > /www/cgi-bin/config-edit
chmod 0755 /www/cgi-bin/config-edit

# drive-auth CGI stub (no real Google credentials in the test container).
{
  echo '#!/bin/sh'
  echo 'printf "Content-Type: text/html\r\nCache-Control: no-cache\r\n\r\n"'
  echo 'printf "<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\"><title>Authorize Google Drive</title></head><body><h1>Re-authorize Google Drive</h1><p>Test stub.</p></body></html>\n"'
} > /www/cgi-bin/drive-auth
chmod 0755 /www/cgi-bin/drive-auth

jq '(.activities[] |= (. + {has_gps:(if .gpx_file then true elif .id == 18784255013 then true elif .id == 1 then false else null end)}))' \
  /opt/activities.sample.json > "$WEB/activities.json"
# Heatmap sample: stamp the newest entry (the single recent Ride the heatmap
# tests expect in the "last 3 months" window) with a date ~30 days ago, so it
# stays inside the 90-day default window and outside the 7-day window no matter
# when the tests run. Without this the hardcoded date drifts out of range.
HM_RECENT="$(jq -rn '(now - 30*86400) | gmtime | strftime("%Y-%m-%d")')"
jq --arg d "$HM_RECENT" 'map(if .d=="2026-07-12" then .d=$d else . end)' \
  /opt/heatmap.sample.json > "$WEB/heatmap.json"
cp /opt/cities.sample.json     "$WEB/cities.json"
# Drive auth status: ok=true with token info so the dashboard can render the status line.
printf '{"ok":true,"checked_at":%s,"file_count":42,"expires_at":%s}\n' \
    "$(date +%s)" "$(($(date +%s) + 7200))" > "$WEB/drive-status.json"
printf '{"source":"api","ok":true,"importEnabled":true,"lastAttempt":%s,"lastSuccess":%s,"duration":154,"recentDurations":[154,162,148,171,155,160,143,168,152,158,147,165,153,159,146,167,151,157,144,169],"log":["starting strava-my-activities","fetching activities page 1","143 activities loaded, 0 new","weather backfill: 0 updated","html: writing index.html...","html: writing stats.html...","html: writing bike.html...","html: writing heatmap.html...","html: writing data-quality.html...","done."]}\n' \
  "$(date +%s)" "$(date +%s)" > "$WEB/strava-sync-status.json"
printf '{"source":"HealthSync","mode":"full","ok":true,"importEnabled":true,"lastAttempt":%s,"lastSuccess":%s,"duration":87,"recentDurations":[87,92,84,95,89,91,83,96,88,93,85,97,90,94,86,98,91,95,87,92],"log":["starting healthsync-activities","downloading CSV from Drive","parsed 156 activities","0 new activities added","weather backfill: 2 updated","html: writing index.html...","done."]}\n' \
  "$(date +%s)" "$(date +%s)" > "$WEB/healthsync-sync-status.json"
cp /opt/club-activities.sample.json "$CLUB_WEB/activities.json"
printf '{"source":"scrape","ok":true,"lastAttempt":%s,"lastSuccess":%s,"duration":43,"recentDurations":[43,47,41,49,44,46,40,50,45,48,42,51,44,47,41,52,46,49,43,48],"log":["starting strava-leaderboard","club feed: 45 activities fetched","leaderboard: 8 athletes ranked","html: writing index.html...","done."]}\n' \
  "$(date +%s)" "$(date +%s)" > "$CLUB_WEB/leaderboard-sync-status.json"
printf '{"mode":"monthly","ok":true,"lastAttempt":%s,"lastSuccess":%s,"subject":"Strava Leaderboard - August 2026","recipientCount":3,"sentCount":3,"log":["building monthly leaderboard email for 2026-08 (August 2026)","club 123456: 45 activities in store","club 123456: 8 athletes in table","sending to athlete1@example.com","sent OK to athlete1@example.com","sending to athlete2@example.com","sent OK to athlete2@example.com","sending to athlete3@example.com","sent OK to athlete3@example.com","done."]}\n' \
  "$(date +%s)" "$(date +%s)" > "$CLUB_WEB/email-monthly-status.json"
printf '{"mode":"weekly","ok":true,"lastAttempt":%s,"lastSuccess":%s,"subject":"Strava Leaderboard - September 2026 (Weekly Update)","recipientCount":3,"sentCount":3,"log":["building weekly leaderboard email for 2026-09 (September 2026)","last week: 2026-09-21 to 2026-09-27","club 123456: 12 athletes in table","sending to athlete1@example.com","sent OK to athlete1@example.com","done."]}\n' \
  "$(($(date +%s) - 86400))" "$(($(date +%s) - 86400))" > "$CLUB_WEB/email-weekly-status.json"
# Minimal per-club leaderboard JSON — mirrors what strava-leaderboard writes to
# $WEB_DIR/leaderboard_<clubId>.json; install.sh symlinks that into /www/strava/.
# Without this file the footer link returns 404, which install.sh's symlink bug
# (leaderboard.json vs leaderboard_<id>.json) previously masked.
printf '{"generatedAt":"2026-01-01T00:00:00Z","sportType":null,"totals":{"member_count":0,"distance":0,"moving_time":0,"elevation_gain":0,"activity_count":0},"members":[]}\n' \
  > "$CLUB_WEB/leaderboard_123456.json"

# Sample per-activity detail JSON (served at details/<id>.json, linked from the dashboard).
cp /opt/18784255013.json "$WEB/details/18784255013.json"

# HealthSync sample: detail JSON + GPX file for testing the GPX map path.
cp /opt/healthsync-20260622.json "$WEB/details/2026-06-22-15-07-running.json"
cp /opt/healthsync-sample.gpx "$WEB/gpx/healthsync-sample.gpx"

# HealthSync bike/cycling sample: detail JSON + GPX for testing gear_id assignment.
cp /opt/healthsync-bike.json "$WEB/details/2026-06-22-10-30-cycling.json"
cp /opt/healthsync-bike.gpx "$WEB/gpx/2026.06.22_10.30-CYCLING.gpx"

# Magene C606 sample: detail JSON + GPX (GPS Visualizer-converted, no HR).
cp /opt/magene-sample.json "$WEB/details/magene-2026-07-12-50671559.json"
cp /opt/magene-sample.gpx  "$WEB/gpx/magene_2026-07-12_50671559.gpx"

# Multi-climb sample: detail JSON + GPX with two separate qualifying climbs
# (for the "show all qualifying climbs" detail-page feature).
cp /opt/multiclimb-sample.json "$WEB/details/multiclimb-2026-08-01.json"
cp /opt/multiclimb-sample.gpx  "$WEB/gpx/multiclimb-sample.gpx"

# Walk sample: detail JSON for testing Steps card (cadence-based step count).
cp /opt/walk-sample.json "$WEB/details/3.json"

# Seed the bike-service store with sample parts/services so the page has data on
# first load. Only seed if absent: once the CGI has written real edits we don't clobber them.
if [ ! -f "$DATA" ] && [ -f /opt/bike-service.sample.json ]; then
  cp /opt/bike-service.sample.json "$DATA"
  echo "seeded $DATA from bike-service.sample.json"
fi

echo "extracted pages:"
echo "  club/index.html: $(wc -l < "$CLUB_WEB/index.html") lines"
echo "  index.html:    $(wc -l < "$WEB/index.html") lines"
echo "  activity.html: $(wc -l < "$WEB/activity.html") lines"
echo "  stats.html:    $(wc -l < "$WEB/stats.html") lines"
echo "  year.html:     $(wc -l < "$WEB/year.html") lines"
echo "  heatmap.html:  $(wc -l < "$WEB/heatmap.html") lines"
echo "  bike.html:     $(wc -l < "$WEB/bike.html") lines"
echo "  CGI:           $(wc -l < /www/cgi-bin/bike-service) lines"
echo "serving on :8080:"
echo "  Club leaderboard ->  http://localhost:8080/strava/"
echo "  My Activities  ->  http://localhost:8080/strava/me/"
echo "  Stats          ->  http://localhost:8080/strava/me/stats.html"
echo "  Year in review ->  http://localhost:8080/strava/me/year.html"
echo "  Activity       ->  http://localhost:8080/strava/me/activity.html?id=18784255013"
echo "  GPX activity   ->  http://localhost:8080/strava/me/activity.html?id=2026-06-22-15-07-running"
echo "  Bike activity  ->  http://localhost:8080/strava/me/activity.html?id=2026-06-22-10-30-cycling"
echo "  Bike service   ->  http://localhost:8080/strava/me/bike.html"
cat > /tmp/lighttpd.conf <<'CONF'
server.document-root = "/www"
server.port          = 8080
server.bind          = "0.0.0.0"
server.modules       = ("mod_cgi", "mod_indexfile", "mod_staticfile", "mod_dirlisting")
server.errorlog      = "/dev/stderr"
server.pid-file      = "/tmp/lighttpd.pid"
index-file.names     = ("index.html")
$HTTP["url"] =~ "^/cgi-bin/" {
  cgi.assign = ("" => "/bin/sh")
}
CONF
exec lighttpd -D -f /tmp/lighttpd.conf
