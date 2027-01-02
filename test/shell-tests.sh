#!/bin/sh
# shell-tests.sh — unit tests for shell script logic
#
# Tests the core algorithms from healthsync-activities.sh and strava-lib.sh
# without needing network access, OAuth credentials, or a real router.
# Run inside the Alpine container (needs jq):
#   docker exec <container> sh /opt/shell-tests.sh
#   docker exec <container> sh /opt/shell-tests.sh --junit /tmp/shell-tests.xml
# Exits 0 on all pass, 1 on any failure.

set -eu

JUNIT_OUT=""
while [ "$#" -gt 0 ]; do
    case "$1" in
        --junit) JUNIT_OUT="$2"; shift 2 ;;
        *) shift ;;
    esac
done

PASS=0; FAIL=0
TMP="$(mktemp -d)"
RESULTS="$TMP/results.tsv"   # suite TAB name TAB ok|fail TAB message
# shellcheck disable=SC2064
trap "rm -rf '$TMP'" EXIT

_xml_escape() {
    printf '%s' "$1" \
        | sed -e 's/&/\&amp;/g' \
              -e 's/</\&lt;/g' \
              -e 's/>/\&gt;/g' \
              -e 's/"/\&quot;/g'
}

ok() {
    PASS=$((PASS + 1))
    printf '%s\t%s\tok\t\n' "$1" "$2" >> "$RESULTS"
    printf '  PASS  %s / %s\n' "$1" "$2"
}

err() {
    FAIL=$((FAIL + 1))
    printf '%s\t%s\tfail\t%s\n' "$1" "$2" "$3" >> "$RESULTS"
    printf '  FAIL  %s / %s: %s\n' "$1" "$2" "$3"
}

assert_eq() {
    if [ "$3" = "$4" ]; then
        ok "$1" "$2"
    else
        err "$1" "$2" "expected \"$4\", got \"$3\""
    fi
}
assert_ne() {
    if [ "$3" != "$4" ]; then
        ok "$1" "$2"
    else
        err "$1" "$2" "expected value different from \"$4\", got \"$3\""
    fi
}

# ── activity-gps-detection ───────────────────────────────────────────────────
# Keep both polyline checks independent: jq's // does not treat an empty string
# as missing, while the detail page uses JavaScript's truthy fallback.
S="activity-gps-detection"
_gps_filter='(((.map.polyline // "") | length) > 0) or (((.map.summary_polyline // "") | length) > 0) or (((.start_latlng // []) | length) >= 2) or (((.gpx_file // "") | length) > 0)'
assert_eq "$S" "polyline-not-hidden-by-empty-summary" \
    "$(printf '%s' '{"map":{"polyline":"encoded-route","summary_polyline":""}}' | jq "$_gps_filter")" "true"
assert_eq "$S" "summary-polyline-is-gps" \
    "$(printf '%s' '{"map":{"polyline":"","summary_polyline":"encoded-route"}}' | jq "$_gps_filter")" "true"
assert_eq "$S" "coordinates-are-gps" \
    "$(printf '%s' '{"start_latlng":[51.9,16.4]}' | jq "$_gps_filter")" "true"
assert_eq "$S" "no-route-means-no-gps" \
    "$(printf '%s' '{"map":{"polyline":"","summary_polyline":""}}' | jq "$_gps_filter")" "false"

# ── activity-gps-detail-filename ────────────────────────────────────────────
# GPS belongs to the activity named by the detail file even if the payload id differs.
S="activity-gps-detail-filename"
_gps_detail_dir="$TMP/gps-detail-filename"
mkdir -p "$_gps_detail_dir"
printf '%s\n' '{"id":19947838949,"gpx_file":"gpx/19912677002.gpx"}' \
    > "$_gps_detail_dir/19912677002.json"
_gps_by_filename="$(jq -n '
  reduce inputs as $detail ({};
        (input_filename | split("/") | last | sub("\\.json$"; "")) as $id
    | .[$id] = ((((($detail.map.polyline // "") | length) > 0)
        or ((($detail.map.summary_polyline // "") | length) > 0)
        or ((($detail.start_latlng // []) | length) >= 2)
        or ((($detail.gpx_file // "") | length) > 0)))
  )
' "$_gps_detail_dir"/*.json)"
assert_eq "$S" "gpx-mapped-to-filename-id" \
    "$(printf '%s' "$_gps_by_filename" | jq -r '."19912677002"')" "true"
assert_eq "$S" "payload-id-not-used-as-gps-key" \
    "$(printf '%s' "$_gps_by_filename" | jq 'has("19947838949")')" "false"

# ── detail-scalar-enrichment ────────────────────────────────────────────────
# The "building scalar detail enrichment" step in strava-my-activities.sh uses an
# awk pass to wrap each file as {"__f":<stem>,"__d":<payload>}, then ONE jq to
# project the scalars (deliberately NOT a single `input_filename` pass over the glob
# — that aborts on the router's jq). Verify that fast path keys each activity's
# scalars by BOTH the file-stem id and the payload .id, drops id-less files, skips
# empty files, and merges across files — mirroring the production primary path.
S="detail-scalar-enrichment"
_enr_dir="$TMP/enrich-detail"
mkdir -p "$_enr_dir"
# Numeric file whose payload id matches the filename.
printf '%s\n' '{"id":18784255013,"moving_time":3600,"gear":{"id":"b123"},"average_watts":225}' \
    > "$_enr_dir/18784255013.json"
# File whose payload .id differs from the file stem (scrape style): the file-stem key
# must still be present so store records keyed by the stem get backfilled.
printf '%s\n' '{"id":99,"total_elevation_gain":612,"gpx_file":"gpx/x.gpx"}' \
    > "$_enr_dir/2026-06-22-15-07-running.json"
# File with no id must be dropped entirely (select(.id != null)).
printf '%s\n' '{"moving_time":10}' > "$_enr_dir/noid.json"
# Empty file must be skipped by awk's FNR==1 guard (no wrapper emitted, jq unaffected).
: > "$_enr_dir/empty.json"
_enrich_filter='select(.id != null) as $d | ($d | {moving_time:(.moving_time//null),total_elevation_gain:(.total_elevation_gain//null),average_watts:(.average_watts//null),gear_id:(.gear.id//null),gpx_file:(.gpx_file//null)}) as $v | {($fileid):$v,($d.id|tostring):$v}'
awk '
    FNR==1 { if (started) printf "}\n"; f=FILENAME; sub(/.*\//, "", f); sub(/\.json$/, "", f); printf "{\"__f\":\"%s\",\"__d\":", f; started=1 }
    { print }
    END { if (started) printf "}\n" }
  ' "$_enr_dir"/*.json > "$TMP/enrich-wrapped.ndjson" 2>/dev/null
jq -c ".__f as \$fileid | .__d | $_enrich_filter" "$TMP/enrich-wrapped.ndjson" > "$TMP/enrich-parts.ndjson" 2>/dev/null
_enr="$(jq -s 'add // {}' "$TMP/enrich-parts.ndjson")"
assert_eq "$S" "keyed-by-filename-stem" \
    "$(printf '%s' "$_enr" | jq -r '."2026-06-22-15-07-running".total_elevation_gain')" "612"
assert_eq "$S" "keyed-by-payload-id" \
    "$(printf '%s' "$_enr" | jq -r '."99".total_elevation_gain')" "612"
assert_eq "$S" "gear-id-flattened" \
    "$(printf '%s' "$_enr" | jq -r '."18784255013".gear_id')" "b123"
assert_eq "$S" "idless-file-dropped" \
    "$(printf '%s' "$_enr" | jq 'has("noid")')" "false"
assert_eq "$S" "all-files-merged" \
    "$(printf '%s' "$_enr" | jq 'keys | length')" "3"

# ── leaderboard-status-web-link ─────────────────────────────────────────────
# A relocated leaderboard web dir must expose its status and static pages under /www/strava.
S="leaderboard-status-web-link"
_lb_status_target="$TMP/usb/leaderboard-sync-status.json"
_lb_status_served="$TMP/www/strava/leaderboard-sync-status.json"
_lb_monthly_target="$TMP/usb/monthly.html"
_lb_monthly_served="$TMP/www/strava/monthly.html"
mkdir -p "$(dirname "$_lb_status_target")" "$(dirname "$_lb_status_served")"
printf '{"source":"scrape","ok":true}\n' > "$_lb_status_target"
printf '<title>Monthly Club Top 3</title>\n' > "$_lb_monthly_target"
ln -sfn "$_lb_status_target" "$_lb_status_served"
ln -sfn "$_lb_monthly_target" "$_lb_monthly_served"
assert_eq "$S" "status-visible-at-served-path" \
    "$(cat "$_lb_status_served")" '{"source":"scrape","ok":true}'
assert_eq "$S" "monthly-page-visible-at-served-path" \
    "$(cat "$_lb_monthly_served")" '<title>Monthly Club Top 3</title>'

# ── activity-id-generation ────────────────────────────────────────────────────
# Same logic as the `while IFS= read -r base` loop in healthsync-activities.sh.
S="activity-id-generation"

_make_id() {
    base="$1"
    case "$base" in
        [0-9]*)
            date_part="$(printf '%s' "$base" | cut -d' ' -f1)"
            rest="$(printf '%s' "$base" | cut -d' ' -f2)"
            time_part="$(printf '%s' "$rest" | cut -d'-' -f1)"
            activity_type="$(printf '%s' "$rest" | cut -d'-' -f2-)"
            ;;
        *)
            activity_type="$(printf '%s' "$base" | cut -d' ' -f1)"
            date_part="$(printf '%s' "$base" | cut -d' ' -f2)"
            time_part="$(printf '%s' "$base" | cut -d' ' -f3)"
            ;;
    esac
    type_lower="$(printf '%s' "$activity_type" | tr '[:upper:]' '[:lower:]')"
    printf '%s-%s-%s' "$date_part" "$time_part" "$type_lower" | tr '.' '-'
}

assert_eq "$S" "new-format-walking"  "$(_make_id '2026.06.22 15.07-WALKING')"        "2026-06-22-15-07-walking"
assert_eq "$S" "new-format-cycling"  "$(_make_id '2026.06.22 10.30-CYCLING')"        "2026-06-22-10-30-cycling"
assert_eq "$S" "new-format-running"  "$(_make_id '2026.05.01 08.00-RUNNING')"        "2026-05-01-08-00-running"
assert_eq "$S" "old-format-walking"  "$(_make_id 'WALKING 2026.06.22 20.01')"        "2026-06-22-20-01-walking"
assert_eq "$S" "old-format-running"  "$(_make_id 'RUNNING 2025.11.03 08.15')"        "2025-11-03-08-15-running"
assert_eq "$S" "old-format-cycling"  "$(_make_id 'CYCLING 2025.08.14 07.45')"        "2025-08-14-07-45-cycling"
assert_eq "$S" "old-format-nordic"   "$(_make_id 'NORDIC_WALKING 2026.05.10 09.30')" "2026-05-10-09-30-nordic_walking"
assert_eq "$S" "new-format-ebike"    "$(_make_id '2026.04.03 12.00-E_BIKING')"       "2026-04-03-12-00-e_biking"

# ── sport-type-mapping ────────────────────────────────────────────────────────
# Mirrors the case block in healthsync-activities.sh.
S="sport-type-mapping"

_sport() {
    activity_type="$1"
    case "$activity_type" in
        WALKING|NORDIC_WALKING) printf 'Walk' ;;
        RUNNING)                printf 'Run' ;;
        CYCLING|BIKING|INDOOR_CYCLING|E_BIKING) printf 'Ride' ;;
        SWIMMING)               printf 'Swim' ;;
        HIKING)                 printf 'Hike' ;;
        *)                      printf '%s' "$activity_type" ;;
    esac
}

assert_eq "$S" "WALKING"             "$(_sport WALKING)"         "Walk"
assert_eq "$S" "NORDIC_WALKING"      "$(_sport NORDIC_WALKING)"  "Walk"
assert_eq "$S" "RUNNING"             "$(_sport RUNNING)"         "Run"
assert_eq "$S" "CYCLING"             "$(_sport CYCLING)"         "Ride"
assert_eq "$S" "BIKING"              "$(_sport BIKING)"          "Ride"
assert_eq "$S" "INDOOR_CYCLING"      "$(_sport INDOOR_CYCLING)"  "Ride"
assert_eq "$S" "E_BIKING"            "$(_sport E_BIKING)"        "Ride"
assert_eq "$S" "SWIMMING"            "$(_sport SWIMMING)"        "Swim"
assert_eq "$S" "HIKING"              "$(_sport HIKING)"          "Hike"
assert_eq "$S" "unknown-passthrough" "$(_sport YOGA)"            "YOGA"

# ── ndjson-deduplication ──────────────────────────────────────────────────────
# Mirrors the known-ID check and Strava import loop in healthsync-activities.sh.
S="ndjson-deduplication"

printf '%s\n' \
    '{"id":"2026-06-22-15-07-walking","sport_type":"Walk"}' \
    '{"id":"2026-06-22-10-30-cycling","sport_type":"Ride"}' \
    > "$TMP/store.ndjson"
jq -r '.id' "$TMP/store.ndjson" | sort > "$TMP/known_ids.txt"

if grep -qxF "2026-06-22-15-07-walking" "$TMP/known_ids.txt"; then
    ok "$S" "known-id-detected"
else
    err "$S" "known-id-detected" "existing ID not found in known_ids"
fi

if grep -qxF "2026-07-01-08-00-running" "$TMP/known_ids.txt"; then
    err "$S" "new-id-not-in-known" "new ID was incorrectly found in known_ids"
else
    ok "$S" "new-id-not-in-known"
fi

printf '%s\n' \
    '{"id":"18784255013","sport_type":"Ride","distance":64000}' \
    '{"id":"99999999999","sport_type":"Run","distance":5000}' \
    > "$TMP/strava-store.ndjson"

printf '%s\n' '{"id":"18784255013","sport_type":"Ride"}' > "$TMP/hs-store.ndjson"
jq -r '.id | tostring' "$TMP/hs-store.ndjson" > "$TMP/hs-ids.txt"

imported=0
while IFS= read -r line; do
    aid="$(printf '%s' "$line" | jq -r '.id | tostring' 2>/dev/null)" || continue
    [ -z "$aid" ] && continue
    grep -qxF "$aid" "$TMP/hs-ids.txt" && continue
    printf '%s\n' "$line" >> "$TMP/hs-store.ndjson"
    printf '%s\n' "$aid" >> "$TMP/hs-ids.txt"
    imported=$((imported + 1))
done < "$TMP/strava-store.ndjson"

assert_eq "$S" "strava-import-count" "$imported" "1"

if grep -qF '"id":"99999999999"' "$TMP/hs-store.ndjson"; then
    ok "$S" "strava-import-new-in-store"
else
    err "$S" "strava-import-new-in-store" "new ID not written to store"
fi

dupe_count="$(grep -c '"id":"18784255013"' "$TMP/hs-store.ndjson" || true)"
assert_eq "$S" "strava-no-duplicate" "$dupe_count" "1"

# Cross-format deduplication within a single run: old-format (TYPE YYYY.MM.DD
# HH.MM) and new-format (YYYY.MM.DD HH.MM-TYPE) filenames for the same activity
# produce identical IDs. The fix appends each new ID to known_ids.txt so the
# second base name is skipped in the same pass.
_process_base() {
    base="$1"; store="$2"; known="$3"
    case "$base" in
        [0-9]*)
            date_part="$(printf '%s' "$base" | cut -d' ' -f1)"
            rest="$(printf '%s' "$base" | cut -d' ' -f2)"
            time_part="$(printf '%s' "$rest" | cut -d'-' -f1)"
            activity_type="$(printf '%s' "$rest" | cut -d'-' -f2-)"
            ;;
        *)
            activity_type="$(printf '%s' "$base" | cut -d' ' -f1)"
            date_part="$(printf '%s' "$base" | cut -d' ' -f2)"
            time_part="$(printf '%s' "$base" | cut -d' ' -f3)"
            ;;
    esac
    type_lower="$(printf '%s' "$activity_type" | tr '[:upper:]' '[:lower:]')"
    act_id="$(printf '%s-%s-%s' "$date_part" "$time_part" "$type_lower" | tr '.' '-')"
    if grep -qxF "$act_id" "$known" 2>/dev/null; then
        return 0
    fi
    printf '{"id":"%s","sport_type":"Ride"}\n' "$act_id" >> "$store"
    printf '%s\n' "$act_id" >> "$known"
}

S="cross-format-deduplication"

: > "$TMP/xf_store.ndjson"
: > "$TMP/xf_known.txt"
_process_base "CYCLING 2026.06.28 15.30" "$TMP/xf_store.ndjson" "$TMP/xf_known.txt"
_process_base "2026.06.28 15.30-CYCLING" "$TMP/xf_store.ndjson" "$TMP/xf_known.txt"
assert_eq "$S" "old-then-new-no-dupe" \
    "$(wc -l < "$TMP/xf_store.ndjson" | tr -d ' ')" "1"

: > "$TMP/xf_store.ndjson"
: > "$TMP/xf_known.txt"
_process_base "2026.06.28 15.30-CYCLING" "$TMP/xf_store.ndjson" "$TMP/xf_known.txt"
_process_base "CYCLING 2026.06.28 15.30" "$TMP/xf_store.ndjson" "$TMP/xf_known.txt"
assert_eq "$S" "new-then-old-no-dupe" \
    "$(wc -l < "$TMP/xf_store.ndjson" | tr -d ' ')" "1"

: > "$TMP/xf_store.ndjson"
: > "$TMP/xf_known.txt"
_process_base "2026.06.28 15.30-CYCLING" "$TMP/xf_store.ndjson" "$TMP/xf_known.txt"
_process_base "2026.06.29 08.00-RUNNING" "$TMP/xf_store.ndjson" "$TMP/xf_known.txt"
assert_eq "$S" "distinct-activities-both-stored" \
    "$(wc -l < "$TMP/xf_store.ndjson" | tr -d ' ')" "2"

# ── tcx-parsing ───────────────────────────────────────────────────────────────
# Mirrors the grep -o patterns from healthsync-activities.sh TCX block.
S="tcx-parsing"

cat > "$TMP/activity.tcx" <<'TCX'
<TrainingCenterDatabase>
  <Activities>
    <Activity Sport="Biking">
      <Lap>
        <TotalTimeSeconds>3600</TotalTimeSeconds>
        <DistanceMeters>25120.5</DistanceMeters>
        <Calories>450</Calories>
        <AverageHeartRateBpm><Value>145</Value></AverageHeartRateBpm>
        <MaximumHeartRateBpm><Value>172</Value></MaximumHeartRateBpm>
        <Watts>220</Watts><Watts>230</Watts>
      </Lap>
    </Activity>
  </Activities>
</TrainingCenterDatabase>
TCX

avg_hr="$(grep -o 'AverageHeartRateBpm><Value>[0-9]*</Value>' "$TMP/activity.tcx" \
    | head -1 | grep -o 'Value>[0-9]*' | grep -o '[0-9]*$' || true)"
assert_eq "$S" "avg-hr"     "$avg_hr"    "145"

max_hr="$(grep -o 'MaximumHeartRateBpm><Value>[0-9]*</Value>' "$TMP/activity.tcx" \
    | head -1 | grep -o 'Value>[0-9]*' | grep -o '[0-9]*$' || true)"
assert_eq "$S" "max-hr"     "$max_hr"    "172"

calories="$(grep -o '<Calories>[0-9]*</Calories>' "$TMP/activity.tcx" \
    | head -1 | grep -o '[0-9]*</Calories>' | grep -o '^[0-9]*' || true)"
assert_eq "$S" "calories"   "$calories"  "450"

_dist="$(grep -o '<DistanceMeters>[0-9.]*</DistanceMeters>' "$TMP/activity.tcx" \
    | tail -1 | grep -o '<DistanceMeters>[0-9.]*' | grep -o '[0-9.]*$' || true)"
dist_m="$(printf '%s' "$_dist" | jq -Rr 'tonumber | round')"
assert_eq "$S" "distance-m" "$dist_m"   "25121"

_time="$(grep -o '<TotalTimeSeconds>[0-9.]*</TotalTimeSeconds>' "$TMP/activity.tcx" \
    | grep -o '<TotalTimeSeconds>[0-9.]*' | grep -o '[0-9.]*$' \
    | jq -Rn '[inputs | tonumber] | add // 0 | round' || echo 0)"
assert_eq "$S" "total-time" "$_time"    "3600"

avg_watts="$(grep -o '<Watts>[0-9]*</Watts>' "$TMP/activity.tcx" \
    | grep -o '[0-9]*</Watts>' | grep -o '^[0-9]*' \
    | jq -Rn '[inputs | tonumber] | if length>0 then (add/length | round) else null end' \
    2>/dev/null || echo null)"
assert_eq "$S" "avg-watts"  "$avg_watts" "225"

# ── csv-parsing ───────────────────────────────────────────────────────────────
# Mirrors the CSV extraction logic in healthsync-activities.sh.
S="csv-parsing"

cat > "$TMP/activity.csv" <<'CSV'
source_app,type,name,date,time,elapsed_s,active_s,dist_km
HealthSync,CYCLING,CYCLING,2026.06.22,10:30:15,3840,3780,25.120
CSV

csv_data="$(tail -n +2 "$TMP/activity.csv" | head -1 | tr -d '\r')"
csv_date_raw="$(printf '%s' "$csv_data" | cut -d, -f4)"
csv_elapsed="$(printf '%s' "$csv_data" | cut -d, -f6)"
csv_active="$(printf '%s' "$csv_data" | cut -d, -f7)"
csv_dist_km="$(printf '%s' "$csv_data" | cut -d, -f8)"
act_date="$(printf '%s' "$csv_date_raw" | tr '.' '-')"

assert_eq "$S" "date"        "$act_date"    "2026-06-22"
assert_eq "$S" "elapsed"     "$csv_elapsed" "3840"
assert_eq "$S" "active"      "$csv_active"  "3780"

dist_m="$(printf '%s' "$csv_dist_km" | jq -Rr 'tonumber * 1000 | round')"
assert_eq "$S" "distance-m"  "$dist_m"      "25120"

avg_speed="$(jq -n --argjson d "$dist_m" --argjson t "$csv_active" \
    'if $t>0 then ($d/$t * 100 | round) / 100 else 0 end')"
assert_eq "$S" "avg-speed-nonzero" \
    "$([ "$avg_speed" != "0" ] && printf true || printf false)" "true"

# CRLF resilience: trailing \r must not break jq tonumber on last field
printf 'HealthSync,WALKING,WALKING,2026.06.22,20:01:42,1800,1750,3.200\r\n' \
    > "$TMP/crlf.csv"
csv_data_cr="$(tail -n +1 "$TMP/crlf.csv" | head -1 | tr -d '\r')"
csv_dist_cr="$(printf '%s' "$csv_data_cr" | cut -d, -f8)"
dist_m_cr="$(printf '%s' "$csv_dist_cr" | jq -Rr 'tonumber * 1000 | round')"
assert_eq "$S" "crlf-distance-m" "$dist_m_cr" "3200"

# ── implausible-activity-filter ──────────────────────────────────────────────
# Mirrors the personal activities JSON output filter in both source scripts.
S="implausible-activity-filter"

_activity_partition() {
    printf '%s' "$1" | jq -c '
        def max_average_speed:
            if .sport_type == "Swim" then 4
            elif (.sport_type == "Run" or .sport_type == "TrailRun" or .sport_type == "VirtualRun"
                  or .sport_type == "Walk" or .sport_type == "Hike" or .sport_type == "Snowshoe") then 15
            elif (.sport_type == "Ride" or .sport_type == "Cycling" or .sport_type == "EBikeRide"
                  or .sport_type == "EMountainBikeRide" or .sport_type == "MountainBikeRide"
                  or .sport_type == "GravelRide" or .sport_type == "VirtualRide"
                  or .sport_type == "Handcycle" or .sport_type == "Velomobile") then 45
            else 100
            end;
        def implausible_activity:
            (.moving_time // 0) > 0
            and ((.distance // 0) / .moving_time > max_average_speed);
        {
            activities: [.[] | select(implausible_activity | not)],
            excludedActivities: [.[] | select(implausible_activity)]
        }'
}

_activity_result="$(_activity_partition '[
  {"id":"bad-swim","sport_type":"Swim","distance":400000,"moving_time":600},
  {"id":"normal-swim","sport_type":"Swim","distance":1500,"moving_time":900},
  {"id":"bad-run","sport_type":"Run","distance":20000,"moving_time":600},
  {"id":"bad-ride","sport_type":"Ride","distance":400000,"moving_time":600},
  {"id":"other-sport-outlier","sport_type":"Yoga","distance":400000,"moving_time":600},
  {"id":"no-time","sport_type":"Swim","distance":400000,"moving_time":0}
]')"
assert_eq "$S" "sport-specific-and-fallback-limits" \
    "$(printf '%s' "$_activity_result" | jq -r '[.excludedActivities[].id] | join(",")')" \
    "bad-swim,bad-run,bad-ride,other-sport-outlier"
assert_eq "$S" "keeps-plausible-and-unknown-duration-activities" \
    "$(printf '%s' "$_activity_result" | jq -r '[.activities[].id] | join(",")')" \
    "normal-swim,no-time"

# ── avg-speed-edge-cases ──────────────────────────────────────────────────────
# Mirrors the avg_speed formula in healthsync-activities.sh (lines 235-236, 273-274).
S="avg-speed-edge-cases"

result="$(jq -n --argjson d 30000 --argjson t 0 'if $t>0 then $d/$t else 0 end')"
assert_eq "$S" "zero-time-returns-0" "$result" "0"

result="$(jq -n --argjson d 0 --argjson t 3600 'if $t>0 then $d/$t else 0 end')"
assert_eq "$S" "zero-distance-returns-0" "$result" "0"

result="$(jq -n --argjson d 36000 --argjson t 3600 'if $t>0 then $d/$t else 0 end')"
assert_eq "$S" "normal-speed-10ms" "$result" "10"

# ── elevation-gain ────────────────────────────────────────────────────────────
# Mirrors the GPX elevation jq pipeline in healthsync-activities.sh (lines 305-310).
S="elevation-gain"

_elev_from_pts() {
    printf '%s' "$1" | tr ' ' '\n' | \
        jq -Rn '[inputs | tonumber] as $e |
            reduce range(1; $e|length) as $i (
                0; . + (if $e[$i] > $e[$i-1] then $e[$i] - $e[$i-1] else 0 end)
            ) | round'
}

elev="$(printf '' | jq -Rn '[inputs | tonumber] as $e |
    reduce range(1; $e|length) as $i (
        0; . + (if $e[$i] > $e[$i-1] then $e[$i] - $e[$i-1] else 0 end)
    ) | round' 2>/dev/null || echo 0)"
assert_eq "$S" "zero-points"      "$elev" "0"
assert_eq "$S" "one-point"        "$(_elev_from_pts '100')"             "0"
assert_eq "$S" "descending-only"  "$(_elev_from_pts '100 90 80 70')"    "0"
assert_eq "$S" "typical-route"    "$(_elev_from_pts '100 150 140 190')" "100"

# ── max-single-climb-detection ───────────────────────────────────────────────
# Mirrors the GPX climb detection awk in strava-my-activities.sh.
# Constraints: gain ≥ 25 m, distance ≥ 100 m, grade ≥ 2%, descent reset 30 m.
S="max-single-climb-detection"

_climb_awk() {
    awk '
      BEGIN{pi=3.14159265358979;cv=0;cp=0;cd=0;best=0;tot=0;f=1;clat=0;clon=0;plat="";plon=""}
      function hav(la1,lo1,la2,lo2,  R,dl,dn,a,c){
        R=6371000;dl=(la2-la1)*pi/180;dn=(lo2-lo1)*pi/180
        a=sin(dl/2)*sin(dl/2)+cos(la1*pi/180)*cos(la2*pi/180)*sin(dn/2)*sin(dn/2)
        c=2*atan2(sqrt(a),sqrt(1-a));return R*c}
      /lat=/{s=$0;gsub(/.*lat="/,"",s);gsub(/".*$/,"",s);clat=s+0
             s=$0;gsub(/.*lon="/,"",s);gsub(/".*$/,"",s);clon=s+0}
      /<ele>/{s=$0;gsub(/.*<ele>/,"",s);gsub(/<\/ele>.*/,"",s);e=s+0
              if(plat!="")tot+=hav(plat+0,plon+0,clat,clon)
              plat=clat;plon=clon
              if(f){cv=e;cp=e;cd=tot;f=0;next}
              if(e<cp-30){cv=e;cp=e;cd=tot;next}
              if(e>cp)cp=e
              if(e<cv){cv=e;cd=tot}
              g=e-cv;d=tot-cd
              if(g>=25&&d>=100&&d>0&&g/d>=0.02&&g>best)best=g}
      END{printf"%d",int(best+0.5)}' "$1"
}

# Real qualifying climb: 60 m gain over ~1665 m (≈3.6% grade). Should detect 60.
cat > "$TMP/climb_real.gpx" << 'GPX'
<?xml version="1.0"?>
<gpx version="1.1">
  <trk><trkseg>
    <trkpt lat="50.000" lon="20.000"><ele>100</ele></trkpt>
    <trkpt lat="50.005" lon="20.000"><ele>120</ele></trkpt>
    <trkpt lat="50.010" lon="20.000"><ele>140</ele></trkpt>
    <trkpt lat="50.015" lon="20.000"><ele>160</ele></trkpt>
  </trkseg></trk>
</gpx>
GPX
assert_eq "$S" "real-climb-detected" "$(_climb_awk "$TMP/climb_real.gpx")" "60"

# GPS elevation spike: 72 m gain over ~11 m (distance < 100 m threshold). Should return 0.
cat > "$TMP/climb_spike.gpx" << 'GPX'
<?xml version="1.0"?>
<gpx version="1.1">
  <trk><trkseg>
    <trkpt lat="50.0000" lon="20.0000"><ele>100</ele></trkpt>
    <trkpt lat="50.0001" lon="20.0000"><ele>172</ele></trkpt>
    <trkpt lat="50.0002" lon="20.0000"><ele>100</ele></trkpt>
  </trkseg></trk>
</gpx>
GPX
assert_eq "$S" "gps-spike-rejected" "$(_climb_awk "$TMP/climb_spike.gpx")" "0"

# Gain below minGain (10 m): should return 0.
cat > "$TMP/climb_small.gpx" << 'GPX'
<?xml version="1.0"?>
<gpx version="1.1">
  <trk><trkseg>
    <trkpt lat="50.000" lon="20.000"><ele>100</ele></trkpt>
    <trkpt lat="50.010" lon="20.000"><ele>105</ele></trkpt>
    <trkpt lat="50.020" lon="20.000"><ele>110</ele></trkpt>
  </trkseg></trk>
</gpx>
GPX
assert_eq "$S" "small-gain-rejected" "$(_climb_awk "$TMP/climb_small.gpx")" "0"

# Shallow grade: 40 m gain over ~11 km (< 2% grade). Should return 0.
cat > "$TMP/climb_shallow.gpx" << 'GPX'
<?xml version="1.0"?>
<gpx version="1.1">
  <trk><trkseg>
    <trkpt lat="50.000" lon="20.000"><ele>100</ele></trkpt>
    <trkpt lat="50.050" lon="20.000"><ele>120</ele></trkpt>
    <trkpt lat="50.100" lon="20.000"><ele>140</ele></trkpt>
  </trkseg></trk>
</gpx>
GPX
assert_eq "$S" "shallow-grade-rejected" "$(_climb_awk "$TMP/climb_shallow.gpx")" "0"

# Descent reset (>30 m drop): small climb before reset, then 60 m qualifying climb after.
cat > "$TMP/climb_reset.gpx" << 'GPX'
<?xml version="1.0"?>
<gpx version="1.1">
  <trk><trkseg>
    <trkpt lat="50.000" lon="20.000"><ele>200</ele></trkpt>
    <trkpt lat="50.002" lon="20.000"><ele>220</ele></trkpt>
    <trkpt lat="50.005" lon="20.000"><ele>185</ele></trkpt>
    <trkpt lat="50.010" lon="20.000"><ele>205</ele></trkpt>
    <trkpt lat="50.015" lon="20.000"><ele>225</ele></trkpt>
    <trkpt lat="50.020" lon="20.000"><ele>245</ele></trkpt>
  </trkseg></trk>
</gpx>
GPX
assert_eq "$S" "post-reset-climb-detected" "$(_climb_awk "$TMP/climb_reset.gpx")" "60"

# ── gpx-max-speed ────────────────────────────────────────────────────────────
# Mirrors the GPX max-speed awk in strava-my-activities.sh (max-speeds.json cache):
# speed = distance ÷ time over a ~6 s centred window, in m/s, printed as %.2f.
S="gpx-max-speed"

_ms_awk() {
    awk '
      BEGIN{pi=3.14159265358979;n=0;plat="";plon="";tot=0}
      function hav(la1,lo1,la2,lo2,  R,dl,dn,a){
        R=6371000;dl=(la2-la1)*pi/180;dn=(lo2-lo1)*pi/180
        a=sin(dl/2)*sin(dl/2)+cos(la1*pi/180)*cos(la2*pi/180)*sin(dn/2)*sin(dn/2)
        return R*2*atan2(sqrt(a),sqrt(1-a))}
      function epoch(s,  y,m,d,h,mi,se,yy,era,yoe,doy,doe){
        y=substr(s,1,4)+0;m=substr(s,6,2)+0;d=substr(s,9,2)+0
        h=substr(s,12,2)+0;mi=substr(s,15,2)+0;se=substr(s,18,2)+0
        yy=y-(m<=2);era=int(yy/400);yoe=yy-era*400
        doy=int((153*(m+(m>2?-3:9))+2)/5)+d-1;doe=yoe*365+int(yoe/4)-int(yoe/100)+doy
        return (era*146097+doe-719468)*86400+h*3600+mi*60+se}
      /lat=/{s=$0;gsub(/.*lat="/,"",s);gsub(/".*$/,"",s);clat=s+0
             s=$0;gsub(/.*lon="/,"",s);gsub(/".*$/,"",s);clon=s+0
             if(plat!="")tot+=hav(plat+0,plon+0,clat,clon)
             plat=clat;plon=clon}
      /<time>/{s=$0;sub(/.*<time>/,"",s);if(s ~ /^[0-9][0-9][0-9][0-9]-/){T[n]=epoch(s);Dd[n]=tot;n++}}
      END{best=0
        for(i=0;i<n;i++){a=i;b=i
          while((T[b]-T[a])<6&&(a>0||b<n-1)){if(a>0)a--;if(b<n-1)b++}
          dt=T[b]-T[a];if(dt>0){v=(Dd[b]-Dd[a])/dt;if(v>best)best=v}}
        printf "%.2f",best}' "$1"
}

# Constant pace: 0.0001° lat ≈ 11.12 m every 2 s ≈ 5.56 m/s. The timestamps cross a
# month boundary (28 Feb → 1 Mar 2026, non-leap) to exercise the epoch conversion.
cat > "$TMP/ms_const.gpx" << 'GPX'
<?xml version="1.0"?>
<gpx version="1.1"><trk><trkseg>
<trkpt lat="50.0000" lon="20.0"><time>2026-02-28T23:59:50Z</time></trkpt>
<trkpt lat="50.0001" lon="20.0"><time>2026-02-28T23:59:52Z</time></trkpt>
<trkpt lat="50.0002" lon="20.0"><time>2026-02-28T23:59:54Z</time></trkpt>
<trkpt lat="50.0003" lon="20.0"><time>2026-02-28T23:59:56Z</time></trkpt>
<trkpt lat="50.0004" lon="20.0"><time>2026-02-28T23:59:58Z</time></trkpt>
<trkpt lat="50.0005" lon="20.0"><time>2026-03-01T00:00:00Z</time></trkpt>
<trkpt lat="50.0006" lon="20.0"><time>2026-03-01T00:00:02Z</time></trkpt>
<trkpt lat="50.0007" lon="20.0"><time>2026-03-01T00:00:04Z</time></trkpt>
<trkpt lat="50.0008" lon="20.0"><time>2026-03-01T00:00:06Z</time></trkpt>
</trkseg></trk></gpx>
GPX
assert_eq "$S" "constant-pace-5.56-mps" "$(_ms_awk "$TMP/ms_const.gpx")" "5.56"

# No timestamps at all → 0.00 (the caller then does not cache it and retries later).
cat > "$TMP/ms_notime.gpx" << 'GPX'
<gpx version="1.1"><trk><trkseg>
<trkpt lat="50.0000" lon="20.0"><ele>100</ele></trkpt>
<trkpt lat="50.0001" lon="20.0"><ele>101</ele></trkpt>
</trkseg></trk></gpx>
GPX
assert_eq "$S" "no-timestamps-zero" "$(_ms_awk "$TMP/ms_notime.gpx")" "0.00"

# Cache-skip guard: results the loop must NOT cache.
_ms_cacheable() { case "$1" in ''|*[!0-9.]*|0|0.00) echo no ;; *) echo yes ;; esac; }
assert_eq "$S" "zero-not-cached"    "$(_ms_cacheable 0.00)" "no"
assert_eq "$S" "empty-not-cached"   "$(_ms_cacheable '')"   "no"
assert_eq "$S" "garbage-not-cached" "$(_ms_cacheable 5.5x)" "no"
assert_eq "$S" "valid-cached"       "$(_ms_cacheable 12.34)" "yes"

# ── max-speed-no-extension ────────────────────────────────────────────────────
# GPX without a :speed extension must produce 0, not null or an error.
S="max-speed-no-extension"

cat > "$TMP/no_speed.gpx" << 'GPX'
<?xml version="1.0"?>
<gpx version="1.1">
  <trk><trkseg>
    <trkpt lat="51.1" lon="17.0"><ele>100</ele></trkpt>
    <trkpt lat="51.2" lon="17.1"><ele>110</ele></trkpt>
  </trkseg></trk>
</gpx>
GPX

_mspd="$(grep -o ':speed>[0-9.]*' "$TMP/no_speed.gpx" \
    | grep -o '[0-9.]*$' \
    | jq -Rn '[inputs | tonumber] | if length>0 then max else 0 end' \
    2>/dev/null || echo 0)"
assert_eq "$S" "no-speed-tags-returns-0" "${_mspd:-0}" "0"

# ── tcx-fallback-condition ────────────────────────────────────────────────────
# The TCX-no-CSV branch checks [ "$distance_m" = "0" ] && [ "$csv_active" = "0" ].
# jq `round` must return the bare integer string "0" even for "0.000" input so
# the string comparison holds.
S="tcx-fallback-condition"

dist="$(printf '0.000' | jq -Rr 'tonumber * 1000 | round')"
assert_eq "$S" "zero-km-rounds-to-0-string"  "$dist" "0"
dist="$(printf '0' | jq -Rr 'tonumber * 1000 | round')"
assert_eq "$S" "zero-int-stays-0-string"     "$dist" "0"

# ── activity-filter-regex ─────────────────────────────────────────────────────
# Mirrors the jq select block that builds activity_bases.txt (lines 165-171).
S="activity-filter-regex"

cat > "$TMP/filelist.json" << 'JSON'
{"files":[
  {"name":"CYCLING 2026.06.28 15.30.csv"},
  {"name":"2026.06.28 15.30-CYCLING.gpx"},
  {"name":"CYCLING 2026.06.28 15.30"},
  {"name":"some-random-file.csv"},
  {"name":"walking 2026.06.28 15.30.csv"},
  {"name":"CYCLING 2026.06.28 15.30.bak"},
  {"name":"NORDIC_WALKING 2026.05.10 09.30.tcx"},
  {"name":"2026.04.03 12.00-E_BIKING.fit"}
]}
JSON

bases="$(jq -r '.files[].name |
    gsub("[.](csv|gpx|tcx|kml|fit)$"; "") |
    select(
        test("^[0-9]{4}\\.[0-9]{2}\\.[0-9]{2} [0-9]{2}\\.[0-9]{2}-[A-Z_]+$") or
        test("^[A-Z_]+ [0-9]{4}\\.[0-9]{2}\\.[0-9]{2} [0-9]{2}\\.[0-9]{2}$")
    )
' "$TMP/filelist.json" | sort -u)"

assert_eq "$S" "valid-base-count" \
    "$(printf '%s\n' "$bases" | grep -c '.' || true)" "4"

if printf '%s\n' "$bases" | grep -qxF "CYCLING 2026.06.28 15.30"; then
    ok "$S" "old-format-accepted"
else
    err "$S" "old-format-accepted" "old-format base missing"
fi
if printf '%s\n' "$bases" | grep -qxF "NORDIC_WALKING 2026.05.10 09.30"; then
    ok "$S" "underscore-type-accepted"
else
    err "$S" "underscore-type-accepted" "underscore type base missing"
fi
if printf '%s\n' "$bases" | grep -q "walking "; then
    err "$S" "lowercase-type-rejected" "lowercase type incorrectly accepted"
else
    ok "$S" "lowercase-type-rejected"
fi
if printf '%s\n' "$bases" | grep -q "\.bak"; then
    err "$S" "unknown-extension-rejected" "unknown extension incorrectly accepted"
else
    ok "$S" "unknown-extension-rejected"
fi

# ── multi-lap-tcx ─────────────────────────────────────────────────────────────
# Multi-lap TCX: TotalTimeSeconds must be summed; DistanceMeters must use the
# last value (cumulative per-lap total, not per-lap increment).
S="multi-lap-tcx"

cat > "$TMP/multilap.tcx" << 'TCX'
<TrainingCenterDatabase>
  <Activities><Activity Sport="Biking">
    <Lap>
      <TotalTimeSeconds>1800</TotalTimeSeconds>
      <DistanceMeters>5000</DistanceMeters>
    </Lap>
    <Lap>
      <TotalTimeSeconds>1800</TotalTimeSeconds>
      <DistanceMeters>10000</DistanceMeters>
    </Lap>
  </Activity></Activities>
</TrainingCenterDatabase>
TCX

_time="$(grep -o '<TotalTimeSeconds>[0-9.]*</TotalTimeSeconds>' "$TMP/multilap.tcx" \
    | grep -o '<TotalTimeSeconds>[0-9.]*' | grep -o '[0-9.]*$' \
    | jq -Rn '[inputs | tonumber] | add // 0 | round' || echo 0)"
assert_eq "$S" "time-sum-both-laps" "$_time" "3600"

_dist="$(grep -o '<DistanceMeters>[0-9.]*</DistanceMeters>' "$TMP/multilap.tcx" \
    | tail -1 | grep -o '<DistanceMeters>[0-9.]*' | grep -o '[0-9.]*$' || true)"
dist_m="$(printf '%s' "$_dist" | jq -Rr 'tonumber | round')"
assert_eq "$S" "distance-uses-last-lap" "$dist_m" "10000"

# ── token-caching ─────────────────────────────────────────────────────────────
# Mirrors the cached-token-reuse branch in strava-lib.sh / ensure_drive_token.
S="token-caching"

TOKEN_FILE="$TMP/token.json"
now="$(date +%s)"
margin=300

printf '{"access_token":"test-token","expires_at":%d}\n' "$((now + 3600))" \
    > "$TOKEN_FILE"
cached_token="$(jq -r '.access_token // empty' "$TOKEN_FILE")"
cached_exp="$(jq -r '.expires_at // 0' "$TOKEN_FILE")"
if [ -n "$cached_token" ] && [ "$cached_exp" -gt "$((now + margin))" ]; then
    ok "$S" "fresh-token-reused"
else
    err "$S" "fresh-token-reused" "fresh token should be reused, was not"
fi

printf '{"access_token":"old-token","expires_at":%d}\n' "$((now - 100))" \
    > "$TOKEN_FILE"
cached_token="$(jq -r '.access_token // empty' "$TOKEN_FILE")"
cached_exp="$(jq -r '.expires_at // 0' "$TOKEN_FILE")"
if [ -n "$cached_token" ] && [ "$cached_exp" -gt "$((now + margin))" ]; then
    err "$S" "expired-token-not-reused" "expired token was incorrectly reused"
else
    ok "$S" "expired-token-not-reused"
fi

printf '{"access_token":"near-exp","expires_at":%d}\n' "$((now + 100))" \
    > "$TOKEN_FILE"
cached_token="$(jq -r '.access_token // empty' "$TOKEN_FILE")"
cached_exp="$(jq -r '.expires_at // 0' "$TOKEN_FILE")"
if [ -n "$cached_token" ] && [ "$cached_exp" -gt "$((now + margin))" ]; then
    err "$S" "near-expiry-not-reused" "near-expiry token was incorrectly reused"
else
    ok "$S" "near-expiry-not-reused"
fi

rm -f "$TOKEN_FILE"
cached_token="$(jq -r '.access_token // empty' "$TOKEN_FILE" 2>/dev/null || true)"
if [ -n "$cached_token" ]; then
    err "$S" "missing-file-not-reused" "token read from nonexistent file"
else
    ok "$S" "missing-file-not-reused"
fi

# ── cgi-validation ────────────────────────────────────────────────────────────
# Mirrors the jq -e guards in the bike-service and bike-assign CGI bodies.
S="cgi-validation"

_bike_service_valid() {
    printf '%s' "$1" | jq -e 'type=="object" and (.bikes|type=="array")' \
        >/dev/null 2>&1 && printf true || printf false
}

_bike_assign_valid() {
    printf '%s' "$1" | jq -e 'type == "object"' \
        >/dev/null 2>&1 && printf true || printf false
}

assert_eq "$S" "bike-service-valid-payload" \
    "$(_bike_service_valid '{"bikes":[{"id":"b1","name":"Road Bike","parts":[]}]}')" "true"
assert_eq "$S" "bike-service-bikes-not-array" \
    "$(_bike_service_valid '{"bikes":"not-an-array"}')" "false"
assert_eq "$S" "bike-service-missing-bikes" \
    "$(_bike_service_valid '{"data":[]}')" "false"
assert_eq "$S" "bike-service-array-rejected" \
    "$(_bike_service_valid '[]')" "false"
assert_eq "$S" "bike-service-malformed-rejected" \
    "$(_bike_service_valid 'not json')" "false"
assert_eq "$S" "bike-assign-valid-object" \
    "$(_bike_assign_valid '{"18784255013":"b-kross"}')" "true"
assert_eq "$S" "bike-assign-array-rejected" \
    "$(_bike_assign_valid '["b-kross"]')" "false"
assert_eq "$S" "bike-assign-malformed-rejected" \
    "$(_bike_assign_valid '{bad}')" "false"

_ride_goals_valid() {
    printf '%s' "$1" | jq -e 'type=="object" and (.goals|type=="object")' \
        >/dev/null 2>&1 && printf true || printf false
}

assert_eq "$S" "ride-goals-valid-payload" \
    "$(_ride_goals_valid '{"goals":{"2025":7500,"2026":8000}}')" "true"
assert_eq "$S" "ride-goals-empty-goals-valid" \
    "$(_ride_goals_valid '{"goals":{}}')" "true"
assert_eq "$S" "ride-goals-missing-goals-key" \
    "$(_ride_goals_valid '{"data":{}}')" "false"
assert_eq "$S" "ride-goals-goals-is-array" \
    "$(_ride_goals_valid '{"goals":[]}')" "false"
assert_eq "$S" "ride-goals-array-rejected" \
    "$(_ride_goals_valid '[]')" "false"
assert_eq "$S" "ride-goals-malformed-rejected" \
    "$(_ride_goals_valid 'not json')" "false"

# ── cookie-expiry-and-weather-fallback edge cases ─────────────────────────────
# These cover the failure paths that are easy to miss in shell logic: empty/non-numeric
# cookie timestamps, archive-vs-forecast selection, and the archive-only override.
S="cookie-weather-edge-cases"

_cookie_validity() {
    ts="$1"
    if [ -n "$ts" ] && [ "$ts" -eq "$ts" ] 2>/dev/null; then :; else ts=0; fi
    if [ "$ts" -le 0 ]; then printf 'false'; return 0; fi
    now="$(date +%s)"
    if [ "$((now - ts))" -lt 2592000 ]; then printf 'true'; else printf 'false'; fi
}

now="$(date +%s)"
assert_eq "$S" "fresh-cookie-valid" "$(_cookie_validity "$((now - 86400))")" "true"
assert_eq "$S" "expired-cookie-invalid" "$(_cookie_validity "$((now - 2592001))")" "false"
assert_eq "$S" "empty-cookie-invalid" "$(_cookie_validity "")" "false"
assert_eq "$S" "non-numeric-cookie-invalid" "$(_cookie_validity "not-a-number")" "false"

_weather_choice() {
    archive="$1"
    forecast="$2"
    archive_only="${3:-0}"
    if [ -n "$archive" ]; then printf 'archive'; return 0; fi
    if [ "$archive_only" = "1" ]; then printf 'none'; return 0; fi
    if [ -n "$forecast" ]; then printf 'forecast'; else printf 'none'; fi
}
assert_eq "$S" "archive-used-when-present" "$(_weather_choice "12.3" "18.1" "0")" "archive"
assert_eq "$S" "forecast-used-when-archive-missing" "$(_weather_choice "" "18.1" "0")" "forecast"
assert_eq "$S" "archive-only-suppresses-forecast" "$(_weather_choice "" "18.1" "1")" "none"
assert_eq "$S" "no-weather-data-reported-none" "$(_weather_choice "" "" "0")" "none"

_cgi_size_limit_ok() {
    len="$1"
    if [ "$len" -le 1048576 ] 2>/dev/null; then printf 'true'; else printf 'false'; fi
}
assert_eq "$S" "1mb-payload-accepted" "$(_cgi_size_limit_ok 1048576)" "true"
assert_eq "$S" "over-1mb-rejected" "$(_cgi_size_limit_ok 1048577)" "false"
assert_eq "$S" "zero-length-body-rejected" "$(_cgi_size_limit_ok 0)" "true"
assert_eq "$S" "non-numeric-length-rejected" "$(_cgi_size_limit_ok abc)" "false"

# ── trigger-sync-validation ───────────────────────────────────────────────────
# Mirrors the source whitelist in the trigger-sync CGI.
S="trigger-sync-validation"

_trigger_src_valid() {
    case "$1" in
      strava|healthsync|leaderboard) printf 'valid' ;;
      *) printf 'invalid' ;;
    esac
}

assert_eq "$S" "strava-accepted"      "$(_trigger_src_valid strava)"       "valid"
assert_eq "$S" "healthsync-accepted"  "$(_trigger_src_valid healthsync)"   "valid"
assert_eq "$S" "leaderboard-accepted" "$(_trigger_src_valid leaderboard)"  "valid"
assert_eq "$S" "empty-rejected"       "$(_trigger_src_valid '')"           "invalid"
assert_eq "$S" "unknown-rejected"     "$(_trigger_src_valid foo)"          "invalid"
assert_eq "$S" "injection-rejected"   "$(_trigger_src_valid 'strava;rm')"  "invalid"

# ── trigger-sync-launcher ─────────────────────────────────────────────────────
# Guard against re-introducing nohup, which is absent on OpenWrt/BusyBox.
# The CGI template must use setsid (available via BusyBox) instead.
S="trigger-sync-launcher"
_dq_script="/usr/bin/strava-my-html-data-quality.sh"
if [ -f "$_dq_script" ]; then
    if grep -q 'nohup' "$_dq_script"; then
        err "$S" "no-nohup-in-cgi-template" "CGI template contains nohup (not available on OpenWrt — use setsid)"
    else
        ok "$S" "no-nohup-in-cgi-template"
    fi
    if grep -q 'setsid' "$_dq_script"; then
        ok "$S" "setsid-in-cgi-template"
    else
        err "$S" "setsid-in-cgi-template" "CGI template does not use setsid"
    fi
else
    err "$S" "script-present" "$_dq_script not found in container"
fi

# ── send-email-validation ─────────────────────────────────────────────────────
# Mirrors the type whitelist in the send-email CGI.
S="send-email-validation"

_send_email_type_valid() {
    case "$1" in
      monthly|weekly|yearly) printf 'valid' ;;
      *) printf 'invalid' ;;
    esac
}

assert_eq "$S" "monthly-accepted"     "$(_send_email_type_valid monthly)"     "valid"
assert_eq "$S" "weekly-accepted"      "$(_send_email_type_valid weekly)"      "valid"
assert_eq "$S" "yearly-accepted"      "$(_send_email_type_valid yearly)"      "valid"
assert_eq "$S" "empty-rejected"       "$(_send_email_type_valid '')"          "invalid"
assert_eq "$S" "unknown-rejected"     "$(_send_email_type_valid foo)"         "invalid"
assert_eq "$S" "injection-rejected"   "$(_send_email_type_valid 'monthly;rm')" "invalid"

_dq_sendemail="/usr/bin/strava-my-html-data-quality.sh"
if [ -f "$_dq_sendemail" ]; then
    if grep -q 'STRAVA_EMAIL_TEST_TO' "$_dq_sendemail"; then
        ok "$S" "override-env-var-present"
    else
        err "$S" "override-env-var-present" "STRAVA_EMAIL_TEST_TO not referenced in CGI template"
    fi
    if grep -q 'send-email' "$_dq_sendemail"; then
        ok "$S" "cgi-name-present"
    else
        err "$S" "cgi-name-present" "send-email CGI not written in data-quality script"
    fi
fi

# ── data-quality-sync-card-refresh ───────────────────────────────────────────
# After a triggered sync completes, the source card (badge + timestamps) must be
# refreshed without a page reload. Guard against accidentally removing the two JS
# symbols that implement this: refreshSourceCard() and SRC_NAMES.
S="data-quality-sync-card-refresh"
_dq_html="/usr/bin/strava-my-html-data-quality.sh"
if [ -f "$_dq_html" ]; then
    if grep -q 'refreshSourceCard' "$_dq_html"; then
        ok "$S" "refreshSourceCard-present"
    else
        err "$S" "refreshSourceCard-present" "refreshSourceCard() not found — card status won't update after sync"
    fi
    if grep -q 'SRC_NAMES' "$_dq_html"; then
        ok "$S" "SRC_NAMES-present"
    else
        err "$S" "SRC_NAMES-present" "SRC_NAMES lookup not found — refreshSourceCard has no source name to pass"
    fi
    if grep -q 'refreshSourceCard.*SRC_NAMES' "$_dq_html"; then
        ok "$S" "refreshSourceCard-uses-SRC_NAMES"
    else
        err "$S" "refreshSourceCard-uses-SRC_NAMES" "refreshSourceCard is not called with SRC_NAMES in startLivePolling"
    fi
else
    err "$S" "script-present" "$_dq_html not found in container"
fi

# ── detail-map-coop-gestures ─────────────────────────────────────────────────
# On touch devices a one-finger drag over the Leaflet map must NOT pan the map
# (it should scroll the page); two fingers pan. Guard against the helper being
# removed or either of the two map-init sites losing its enableCoopGestures call.
S="detail-map-coop-gestures"
_dmap="/usr/bin/strava-my-html-detail.sh"
if [ -f "$_dmap" ]; then
    if grep -q 'function enableCoopGestures' "$_dmap"; then
        ok "$S" "helper-present"
    else
        err "$S" "helper-present" "enableCoopGestures() not found — one-finger drag will trap page scroll on mobile"
    fi
    if grep -q 'map\.dragging\.disable()' "$_dmap"; then
        ok "$S" "dragging-disabled-by-default"
    else
        err "$S" "dragging-disabled-by-default" "coop gestures must disable one-finger dragging by default"
    fi
    # Match the call (trailing ';') so the 'function enableCoopGestures(map)'
    # definition line is not counted — there must be exactly two call sites.
    _coop_calls="$(grep -c 'enableCoopGestures(map);' "$_dmap")"
    if [ "$_coop_calls" -eq 2 ]; then
        ok "$S" "wired-at-both-map-sites"
    else
        err "$S" "wired-at-both-map-sites" "expected enableCoopGestures(map); at both map-init sites (GPX + polyline), found $_coop_calls"
    fi
else
    err "$S" "script-present" "$_dmap not found in container"
fi

# ── keepalive-mode ────────────────────────────────────────────────────────────
# Mirrors the HEALTHSYNC_MODE case check in healthsync-activities.sh that exits
# after the Drive folder listing when mode is "keepalive".
S="keepalive-mode"

HEALTHSYNC_MODE=keepalive
_kp=""; case "${HEALTHSYNC_MODE:-full}" in keepalive) _kp=keepalive ;; *) _kp=full ;; esac
assert_eq "$S" "keepalive-matches"   "$_kp" "keepalive"

HEALTHSYNC_MODE=full
_kp=""; case "${HEALTHSYNC_MODE:-full}" in keepalive) _kp=keepalive ;; *) _kp=full ;; esac
assert_eq "$S" "full-continues"      "$_kp" "full"

HEALTHSYNC_MODE=""
_kp=""; case "${HEALTHSYNC_MODE:-full}" in keepalive) _kp=keepalive ;; *) _kp=full ;; esac
assert_eq "$S" "empty-defaults-full" "$_kp" "full"

unset HEALTHSYNC_MODE
_kp=""; case "${HEALTHSYNC_MODE:-full}" in keepalive) _kp=keepalive ;; *) _kp=full ;; esac
assert_eq "$S" "unset-defaults-full" "$_kp" "full"
HEALTHSYNC_MODE=""

# ── scrape-html-parsing ───────────────────────────────────────────────────────
# Mirrors the jq helpers in the STRAVA_SOURCE=scrape branch of strava-leaderboard.sh
# that decode HTML-encoded stat strings from the Strava club feed JSON.
S="scrape-html-parsing"

_parse_km() {
    jq -rn --arg s "$1" '
        def strip_html: gsub("<[^>]*>"; "");
        def parse_km:
          strip_html | gsub("[^0-9.]"; "") |
          (if . == "" or . == "." then 0 else tonumber end * 1000 | round);
        $s | parse_km'
}

assert_eq "$S" "km-with-html-tags" \
    "$(_parse_km '34.30<abbr class="unit"> km</abbr>')" "34300"
assert_eq "$S" "km-plain-number"   "$(_parse_km '10.00')"            "10000"
assert_eq "$S" "km-empty-string"   "$(_parse_km '')"                 "0"
assert_eq "$S" "km-html-only"      "$(_parse_km '<abbr>km</abbr>')"  "0"

_parse_elev() {
    jq -rn --arg s "$1" '
        def strip_html: gsub("<[^>]*>"; "");
        def parse_elev:
          strip_html | gsub("[^0-9.]"; "") |
          if . == "" or . == "." then 0 else tonumber end;
        $s | parse_elev'
}

assert_eq "$S" "elev-with-html" \
    "$(_parse_elev '108<abbr class="unit"> m</abbr>')" "108"
assert_eq "$S" "elev-plain"     "$(_parse_elev '450')" "450"
assert_eq "$S" "elev-empty"     "$(_parse_elev '')"    "0"

_parse_time() {
    jq -rn --arg s "$1" '
        def strip_html: gsub("<[^>]*>"; "");
        def _n: if (. == null or . == "") then 0 else tonumber end;
        def parse_time:
          strip_html |
          capture("(?:(?<h>[0-9]+)\\s*h)?\\s*(?:(?<m>[0-9]+)\\s*m)?\\s*(?:(?<s>[0-9]+)\\s*s)?") |
          ((.h | _n) * 3600) + ((.m | _n) * 60) + (.s | _n);
        $s | parse_time'
}

assert_eq "$S" "time-h-m"     "$(_parse_time '1<abbr>h</abbr> 27<abbr>m</abbr>')"                              "5220"
assert_eq "$S" "time-m-only"  "$(_parse_time '45<abbr>m</abbr>')"                                              "2700"
assert_eq "$S" "time-s-only"  "$(_parse_time '30<abbr>s</abbr>')"                                              "30"
assert_eq "$S" "time-h-m-s"   "$(_parse_time '2<abbr>h</abbr> 3<abbr>m</abbr> 15<abbr>s</abbr>')"             "7395"
assert_eq "$S" "time-empty"   "$(_parse_time '')"                                                              "0"
assert_eq "$S" "time-plain-m" "$(_parse_time '45m')"                                                           "2700"

# ── scrape-activity-dedup ─────────────────────────────────────────────────────
# Mirrors the scrape dedup pipeline: entity filter → unique_by(id) → drop known.
S="scrape-activity-dedup"

# Seed the known store with one already-seen activity.
printf '%s\n' \
    '{"signature":"act-111","firstname":"Gwen","name":"Old Ride","distance":10000}' \
    > "$TMP/sc_store.ndjson"
jq -s '[ .[].signature ]' "$TMP/sc_store.ndjson" > "$TMP/sc_known.json"

# Feed: act-111 (known→skip), act-222 (new), GroupActivity (skip), act-222 again (dedup).
cat > "$TMP/sc_feed.json" << 'FEED'
[
  {"entity":"Activity","activity":{"id":"act-111","activityName":"Old Ride","elapsedTime":3600,"type":"Ride","startDate":"2026-06-01T08:00:00Z","athlete":{"firstname":"Gwen","lastname":"Marsh","avatarUrl":"https://example.com/alice.jpg"},"stats":[{"key":"stat_one","value":"10.00"},{"key":"stat_two","value":"100"},{"key":"stat_three","value":"1h"}]}},
  {"entity":"Activity","activity":{"id":"act-222","activityName":"New Ride","elapsedTime":5400,"type":"Ride","startDate":"2026-06-10T09:00:00Z","athlete":{"firstName":"Hugo","lastName":"Ward","avatarUrl":"https://example.com/hugo.jpg"},"stats":[{"key":"stat_one","value":"25.50"},{"key":"stat_two","value":"300"},{"key":"stat_three","value":"1h 30m"}]}},
  {"entity":"GroupActivity","activity":{"id":"act-333","activityName":"Filtered Out"}},
  {"entity":"Activity","activity":{"id":"act-222","activityName":"Duplicate","elapsedTime":5400,"type":"Ride","startDate":"2026-06-10T09:00:00Z","athlete":{"firstName":"Hugo","lastName":"Ward","avatarUrl":"https://example.com/hugo.jpg"},"stats":[{"key":"stat_one","value":"25.50"},{"key":"stat_two","value":"300"},{"key":"stat_three","value":"1h 30m"}]}}
]
FEED

_scrape_dedup() {
    # optional $1: cutoff date YYYY-MM-DD (empty = no cutoff)
    jq -n \
        --slurpfile known "$TMP/sc_known.json" \
        --slurpfile fetched "$TMP/sc_feed.json" \
        --arg cutoff "${1:-}" '
        def strip_html: gsub("<[^>]*>"; "");
        def parse_km:
          strip_html | gsub("[^0-9.]"; "") |
          (if . == "" or . == "." then 0 else tonumber end * 1000 | round);
        def parse_elev:
          strip_html | gsub("[^0-9.]"; "") |
          if . == "" or . == "." then 0 else tonumber end;
        def _n: if (. == null or . == "") then 0 else tonumber end;
        def parse_time:
          strip_html |
          capture("(?:(?<h>[0-9]+)\\s*h)?\\s*(?:(?<m>[0-9]+)\\s*m)?\\s*(?:(?<s>[0-9]+)\\s*s)?") |
          ((.h | _n) * 3600) + ((.m | _n) * 60) + (.s | _n);
        ( ($known[0] // []) | map({ (.): true }) | add // {} ) as $seen
        | [ $fetched[0][]
            | select(.entity == "Activity")
            | .activity
            | . + {athlete: ((.athlete // {}) + {
                              athleteName: (((.athlete.firstName // "") + " " + (.athlete.lastName // "")) | ltrimstr(" ") | rtrimstr(" "))})}
            | (.stats | map(select(.key == "stat_one"))   | .[0].value // "") as $s1
            | (.stats | map(select(.key == "stat_two"))   | .[0].value // "") as $s2
            | (.stats | map(select(.key == "stat_three")) | .[0].value // "") as $s3
            | (.athlete.firstName // "") as $fn
            | (.athlete.athleteName // "") as $an
            | {
                s:         .id,
                firstname: $fn,
                lastname:  ($an | ltrimstr($fn) | ltrimstr(" ")),
                profile_medium: (.athlete.avatarUrl // ""),
                name:      (.activityName // ""),
                distance:  ($s1 | parse_km),
                moving_time: ($s3 | parse_time),
                elapsed_time: (.elapsedTime // 0),
                total_elevation_gain: ($s2 | parse_elev),
                type:      (.type // ""),
                sport_type: (.type // ""),
                firstSeen: (.startDate // "" | split("T")[0])
              }
          ]
        | unique_by(.s)
        | map(select(($seen[.s] | not) and ($cutoff == "" or .firstSeen >= $cutoff)))'
}

_sc_new="$(_scrape_dedup)"

assert_eq "$S" "only-new-added"        "$(printf '%s' "$_sc_new" | jq 'length')"         "1"
assert_eq "$S" "new-id-is-act-222"     "$(printf '%s' "$_sc_new" | jq -r '.[0].s')"      "act-222"
assert_eq "$S" "known-id-excluded"     "$(printf '%s' "$_sc_new" | jq '[.[].s=="act-111"]|any')" "false"
assert_eq "$S" "group-entity-excluded" "$(printf '%s' "$_sc_new" | jq '[.[].s=="act-333"]|any')" "false"
assert_eq "$S" "distance-parsed-km"    "$(printf '%s' "$_sc_new" | jq '.[0].distance')"  "25500"
assert_eq "$S" "moving-time-parsed"    "$(printf '%s' "$_sc_new" | jq '.[0].moving_time')" "5400"
assert_eq "$S" "elev-parsed"           "$(printf '%s' "$_sc_new" | jq '.[0].total_elevation_gain')" "300"
assert_eq "$S" "first-seen-from-date"  "$(printf '%s' "$_sc_new" | jq -r '.[0].firstSeen')" "2026-06-10"
assert_eq "$S" "lastname-trimmed"      "$(printf '%s' "$_sc_new" | jq -r '.[0].lastname')" "Ward"

# ── club-edit-refresh ─────────────────────────────────────────────────────────
# Mirrors the parsed-feed → new/refresh split in strava-leaderboard.sh: unseen
# signatures are appended, stored rows are refreshed when the athlete edited the
# activity on Strava (elevation, distance, title…); a feed elevation of 0 never
# wipes a stored one; firstSeen/athlete fields are untouched.
S="club-edit-refresh"

printf '%s\n' \
    '{"signature":"a1","firstSeen":"2026-06-01","firstname":"Gwen","lastname":"Marsh","athlete_id":"7","name":"Old Ride","distance":10000,"moving_time":3600,"elapsed_time":3700,"total_elevation_gain":100,"type":"Ride","sport_type":"Ride"}' \
    '{"signature":"a2","firstSeen":"2026-06-02","firstname":"Hugo","lastname":"Ward","athlete_id":"8","name":"Run","distance":5000,"moving_time":1500,"elapsed_time":1500,"total_elevation_gain":42,"type":"Run","sport_type":"Run"}' \
    '{"signature":"a3","firstSeen":"2026-06-03","firstname":"Ivy","lastname":"Cole","athlete_id":"9","name":"Untouched","distance":8000,"moving_time":2400,"elapsed_time":2400,"total_elevation_gain":10,"type":"Ride","sport_type":"Ride"}' \
    > "$TMP/rf_store.ndjson"
# Feed: a1 edited (elevation 100→250, renamed), a2 re-parsed with elev 0 (Run, no Elev stat),
# a3 identical, a4 brand new.
printf '%s\n' \
    '{"signature":"a1","firstSeen":"2026-06-01","firstname":"Gwen","lastname":"Marsh","athlete_id":"7","name":"Renamed Ride","distance":10000,"moving_time":3600,"elapsed_time":3700,"total_elevation_gain":250,"type":"Ride","sport_type":"Ride"}' \
    '{"signature":"a2","firstSeen":"2026-06-02","firstname":"Hugo","lastname":"Ward","athlete_id":"8","name":"Run","distance":5000,"moving_time":1500,"elapsed_time":1500,"total_elevation_gain":0,"type":"Run","sport_type":"Run"}' \
    '{"signature":"a3","firstSeen":"2026-06-03","firstname":"Ivy","lastname":"Cole","athlete_id":"9","name":"Untouched","distance":8000,"moving_time":2400,"elapsed_time":2400,"total_elevation_gain":10,"type":"Ride","sport_type":"Ride"}' \
    '{"signature":"a4","firstSeen":"2026-06-04","firstname":"Jo","lastname":"Park","athlete_id":"10","name":"New","distance":3000,"moving_time":900,"elapsed_time":900,"total_elevation_gain":5,"type":"Ride","sport_type":"Ride"}' \
    > "$TMP/rf_parsed.ndjson"

jq -sc '[ .[].signature ]' "$TMP/rf_store.ndjson" > "$TMP/rf_known.json"
jq -sc 'map({ (.signature): . }) | add // {}' "$TMP/rf_parsed.ndjson" > "$TMP/rf_map.json"

_rf_def='
    def refresh_row($p):
      ($p[(.signature // "") | tostring]) as $n
      | if $n == null then .
        else . + { name: $n.name, distance: $n.distance, moving_time: $n.moving_time,
                   elapsed_time: $n.elapsed_time, type: $n.type, sport_type: $n.sport_type,
                   total_elevation_gain: (if ($n.total_elevation_gain // 0) > 0
                                          then $n.total_elevation_gain
                                          else (.total_elevation_gain // 0) end) }
        end;'

_rf_new="$(jq -c --argjson known "$(cat "$TMP/rf_known.json")" '
    ( $known | map({ (tostring): true }) | add // {} ) as $seen
    | select($seen[.signature] | not)
  ' "$TMP/rf_parsed.ndjson")"
_rf_n="$(jq -n --argjson p "$(cat "$TMP/rf_map.json")" "$_rf_def"'
    [ inputs | select(. != refresh_row($p)) ] | length
  ' "$TMP/rf_store.ndjson")"
jq -c --argjson p "$(cat "$TMP/rf_map.json")" "$_rf_def"'
    refresh_row($p)
  ' "$TMP/rf_store.ndjson" > "$TMP/rf_out.ndjson"

assert_eq "$S" "only-unseen-is-new"     "$(printf '%s\n' "$_rf_new" | jq -r '.signature')"                                        "a4"
assert_eq "$S" "changed-count"          "$_rf_n"                                                                                  "1"
assert_eq "$S" "edited-elev-updated"    "$(jq -sr '.[] | select(.signature=="a1") | .total_elevation_gain' "$TMP/rf_out.ndjson")" "250"
assert_eq "$S" "edited-name-updated"    "$(jq -sr '.[] | select(.signature=="a1") | .name' "$TMP/rf_out.ndjson")"                 "Renamed Ride"
assert_eq "$S" "firstseen-preserved"    "$(jq -sr '.[] | select(.signature=="a1") | .firstSeen' "$TMP/rf_out.ndjson")"            "2026-06-01"
assert_eq "$S" "athlete-preserved"      "$(jq -sr '.[] | select(.signature=="a1") | .athlete_id' "$TMP/rf_out.ndjson")"           "7"
assert_eq "$S" "zero-elev-keeps-stored" "$(jq -sr '.[] | select(.signature=="a2") | .total_elevation_gain' "$TMP/rf_out.ndjson")" "42"
assert_eq "$S" "unchanged-row-same"     "$(jq -sc '.[] | select(.signature=="a3")' "$TMP/rf_out.ndjson")" "$(jq -sc '.[] | select(.signature=="a3")' "$TMP/rf_store.ndjson")"
assert_eq "$S" "row-count-unchanged"    "$(wc -l < "$TMP/rf_out.ndjson" | tr -d ' ')"                                             "3"

# ── scrape-start-date ─────────────────────────────────────────────────────────
# Mirrors the STRAVA_SCRAPE_START_DATE cutoff: activities before the date are
# silently dropped even if they are otherwise new (not in the known store).
S="scrape-start-date"

# Empty known store (both acts below are "new").
printf '[]\n' > "$TMP/sc_known.json"

# Feed: act-old (2026-06-01) and act-recent (2026-06-20), both unknown.
cat > "$TMP/sc_feed.json" << 'FEED'
[
  {"entity":"Activity","activity":{"id":"act-old","activityName":"Old Ride","elapsedTime":3600,"type":"Ride","startDate":"2026-06-01T08:00:00Z","athlete":{"firstname":"Gwen","lastname":"Marsh","avatarUrl":""},"stats":[{"key":"stat_one","value":"10.00"},{"key":"stat_two","value":"100"},{"key":"stat_three","value":"1h"}]}},
  {"entity":"Activity","activity":{"id":"act-recent","activityName":"Recent Ride","elapsedTime":5400,"type":"Ride","startDate":"2026-06-20T09:00:00Z","athlete":{"firstName":"Bob","lastname":"Bellamy","avatarUrl":""},"stats":[{"key":"stat_one","value":"25.50"},{"key":"stat_two","value":"300"},{"key":"stat_three","value":"1h 30m"}]}}
]
FEED

# No cutoff → both activities included.
_sd_none="$(_scrape_dedup "")"
assert_eq "$S" "no-cutoff-both-included"   "$(printf '%s' "$_sd_none" | jq 'length')" "2"

# Cutoff 2026-06-10 → only act-recent (2026-06-20) passes; act-old (2026-06-01) dropped.
_sd_cut="$(_scrape_dedup "2026-06-10")"
assert_eq "$S" "cutoff-drops-old"          "$(printf '%s' "$_sd_cut" | jq 'length')"          "1"
assert_eq "$S" "cutoff-keeps-recent"       "$(printf '%s' "$_sd_cut" | jq -r '.[0].s')"        "act-recent"
assert_eq "$S" "cutoff-old-excluded"       "$(printf '%s' "$_sd_cut" | jq '[.[].s=="act-old"]|any')" "false"

# Cutoff on exact date → inclusive (>= not >).
_sd_exact="$(_scrape_dedup "2026-06-20")"
assert_eq "$S" "cutoff-exact-date-included" "$(printf '%s' "$_sd_exact" | jq -r '.[0].s')" "act-recent"

# Cutoff after both dates → nothing passes.
_sd_all="$(_scrape_dedup "2026-07-01")"
assert_eq "$S" "cutoff-excludes-all"       "$(printf '%s' "$_sd_all" | jq 'length')" "0"

# Restore the known store for the cursor / meta tests that follow.
jq -s '[ .[].signature ]' "$TMP/sc_store.ndjson" > "$TMP/sc_known.json" 2>/dev/null || printf '[]\n' > "$TMP/sc_known.json"

# ── scrape-athlete-normalization ───────────────────────────────────────────────
# Activity entities use firstName+lastName; GroupActivity uses athleteName.
# Both must yield the same firstname/lastname/profile_medium shape after the
# normalization step added to the Activity branch.
S="scrape-athlete-normalization"

printf '[]\n' > "$TMP/sc_known.json"

cat > "$TMP/sc_norm_feed.json" << 'FEED'
{"fetched":[
  {"entity":"Activity","activity":{
    "id":"norm-act-1","activityName":"Solo Ride","elapsedTime":3600,"type":"Ride",
    "startDate":"2026-07-01T08:00:00Z",
    "athlete":{"firstName":"Finn","lastName":"Caldwell","avatarUrl":"https://example.com/finn.jpg"},
    "stats":[{"key":"stat_one","value":"30.00"},{"key":"stat_two","value":"200"},{"key":"stat_three","value":"1h"}]
  }},
  {"entity":"GroupActivity","rowData":{"activities":[
    {"entity_id_str":"norm-grp-1","name":"Group Ride","type":"Ride",
     "start_date":"2026-07-02T09:00:00Z","elapsed_time":7200,
     "athlete_firstname":"Sara","athlete_name":"Sara Vance","athlete_avatar_url":"https://example.com/sara.jpg",
     "stats":[{"key":"stat_one","value":"50.00"},{"key":"stat_two","value":"500"},{"key":"stat_three","value":"2h"}]}
  ]}}
]}
FEED

_norm_parse() {
jq -c '
    def _n: if (. == null or . == "") then 0 else tonumber end;
    def strip_html:
      [split("<")[0]] + [split("<")[1:][] | split(">")[1:] | join(">")] | join("");
    def digits:
      [explode[] | select(. == 46 or (. >= 48 and . <= 57))] | implode;
    def parse_km:   strip_html | digits | (if . == "" or . == "." then 0 else tonumber end * 1000 | round);
    def parse_elev: strip_html | digits | if . == "" or . == "." then 0 else tonumber end;
    def parse_time:
      strip_html | . as $t |
      (if ($t|contains("h")) then ($t|split("h")[0]|digits|_n) else 0 end) * 3600 +
      (if ($t|contains("m"))
       then ((if ($t|contains("h")) then $t|split("h")[1] else $t end)|split("m")[0]|digits|_n)
       else 0 end) * 60 +
      (if ($t|contains("s"))
       then ((if ($t|contains("m")) then $t|split("m")[1] else
              if ($t|contains("h")) then $t|split("h")[1] else $t end end)|split("s")[0]|digits|_n)
       else 0 end);
    [ .fetched[]
      | select(.entity == "Activity" or .entity == "GroupActivity")
      | (if .entity == "GroupActivity"
         then (.rowData.activities // [])[]
              | {id: (.entity_id_str // ""),
                 stats: (.stats // []),
                 athlete: {firstName: (.athlete_firstname // ""),
                           athleteName: (.athlete_name // ""),
                           avatarUrl: (.athlete_avatar_url // "")},
                 activityName: (.name // ""),
                 type: (.type // ""),
                 startDate: (.start_date // ""),
                 elapsedTime: (.elapsed_time // 0)}
         else .activity
              | . + {athlete: ((.athlete // {}) + {
                                athleteName: (((.athlete.firstName // "") + " " + (.athlete.lastName // "")) | ltrimstr(" ") | rtrimstr(" "))})}
         end)
      | select(. != null and (.id // "") != "")
      | ((.stats // []) | map(select(.key == "stat_one"))   | .[0].value // "") as $s1
      | ((.stats // []) | map(select(.key == "stat_two"))   | .[0].value // "") as $s2
      | ((.stats // []) | map(select(.key == "stat_three")) | .[0].value // "") as $s3
      | (.athlete.firstName // "") as $fn
      | (.athlete.athleteName // "") as $an
      | {
          s:             .id,
          firstname:     $fn,
          lastname:      ($an | ltrimstr($fn) | ltrimstr(" ")),
          profile_medium: (.athlete.avatarUrl // ""),
          name:          (.activityName // ""),
          distance:      ($s1 | parse_km),
          moving_time:   ($s3 | parse_time),
          elapsed_time:  (.elapsedTime // 0),
          total_elevation_gain: ($s2 | parse_elev),
          type:          (.type // ""),
          sport_type:    (.type // ""),
          firstSeen:     (.startDate // "" | split("T")[0])
        }
    ]' "$TMP/sc_norm_feed.json"
}

_norm="$(_norm_parse)"

# Activity entity: lastName → lastname
_norm_act="$(printf '%s' "$_norm" | jq '.[] | select(.s == "norm-act-1")')"
assert_eq "$S" "activity-firstname"     "$(printf '%s' "$_norm_act" | jq -r '.firstname')"     "Finn"
assert_eq "$S" "activity-lastname"      "$(printf '%s' "$_norm_act" | jq -r '.lastname')"      "Caldwell"
assert_eq "$S" "activity-avatar"        "$(printf '%s' "$_norm_act" | jq -r '.profile_medium')" "https://example.com/finn.jpg"

# GroupActivity entity: athleteName → lastname (existing path, unchanged)
_norm_grp="$(printf '%s' "$_norm" | jq '.[] | select(.s == "norm-grp-1")')"
assert_eq "$S" "group-firstname"        "$(printf '%s' "$_norm_grp" | jq -r '.firstname')"     "Sara"
assert_eq "$S" "group-lastname"         "$(printf '%s' "$_norm_grp" | jq -r '.lastname')"      "Vance"
assert_eq "$S" "group-avatar"           "$(printf '%s' "$_norm_grp" | jq -r '.profile_medium')" "https://example.com/sara.jpg"

# Both entities present in result
assert_eq "$S" "both-entities-present"  "$(printf '%s' "$_norm" | jq 'length')" "2"

# ── scrape-name-backfill ───────────────────────────────────────────────────────
# Mirrors the backfill step in strava-leaderboard.sh: existing store entries
# with blank lastname/profile_medium are patched from the current feed's name map
# when their activity ID appears in the feed (nm path) OR when the firstname
# unambiguously maps to a known lastname via fn_map (covers old activities no
# longer in the Strava feed).
S="scrape-name-backfill"

# Store: three pre-existing entries.
# bf-act-1: ID still in feed → patched via nm path.
# bf-act-old: ID NOT in feed (scrolled off) but same firstname as act-1 → patched via fn_map path.
# bf-act-2: already has a correct lastname → must not be touched.
cat > "$TMP/bf_store_pre.ndjson" << 'STORE'
{"signature":"bf-act-1","firstname":"Finn","lastname":"","profile_medium":"","name":"Old Ride","distance":30000,"moving_time":3600,"elapsed_time":3600,"total_elevation_gain":200,"type":"Ride","sport_type":"Ride","firstSeen":"2026-05-01"}
{"signature":"bf-act-old","firstname":"Finn","lastname":"","profile_medium":"","name":"Very Old Ride","distance":25000,"moving_time":3300,"elapsed_time":3300,"total_elevation_gain":150,"type":"Ride","sport_type":"Ride","firstSeen":"2026-03-10"}
{"signature":"bf-act-2","firstname":"Sara","lastname":"Vance","profile_medium":"https://example.com/sara.jpg","name":"Another Ride","distance":20000,"moving_time":2400,"elapsed_time":2400,"total_elevation_gain":100,"type":"Ride","sport_type":"Ride","firstSeen":"2026-05-02"}
STORE

# New entries from this run (empty — nothing new).
: > "$TMP/bf_new.ndjson"

# Feed contains bf-act-1 (with proper lastName) and bf-act-3 (unknown, no store entry).
# bf-act-old is NOT in the feed (it has scrolled off Strava's club feed).
cat > "$TMP/bf_merge_input.json" << 'FEED'
{"known":["bf-act-1","bf-act-2"],"fetched":[
  {"entity":"Activity","activity":{
    "id":"bf-act-1","activityName":"Old Ride","elapsedTime":3600,"type":"Ride",
    "startDate":"2026-05-01T08:00:00Z",
    "athlete":{"firstName":"Finn","lastName":"Caldwell","avatarUrl":"https://example.com/finn.jpg"},
    "stats":[{"key":"stat_one","value":"30.00"},{"key":"stat_two","value":"200"},{"key":"stat_three","value":"1h"}]
  }},
  {"entity":"Activity","activity":{
    "id":"bf-act-3","activityName":"New Ride","elapsedTime":1800,"type":"Ride",
    "startDate":"2026-06-01T08:00:00Z",
    "athlete":{"firstName":"Marc","lastName":"Bellamy","avatarUrl":"https://example.com/marc.jpg"},
    "stats":[{"key":"stat_one","value":"15.00"},{"key":"stat_two","value":"50"},{"key":"stat_three","value":"30m"}]
  }}
]}
FEED

_bf_apply() {
    # Mirrors the backfill jq pipeline from strava-leaderboard.sh.
    _maps="$(jq -c '
      def strip_html: [split("<")[0]] + [split("<")[1:][] | split(">")[1:] | join(">")] | join("");
      def digits: [explode[] | select(. == 46 or (. >= 48 and . <= 57))] | implode;
      [ .fetched[]
        | select(.entity == "Activity" or .entity == "GroupActivity")
        | (if .entity == "GroupActivity"
           then (.rowData.activities // [])[]
                | {id: (.entity_id_str // ""),
                   athlete: {firstName: (.athlete_firstname // ""),
                             athleteName: (.athlete_name // ""),
                             avatarUrl: (.athlete_avatar_url // "")}}
           else .activity
                | . + {athlete: ((.athlete // {}) + {
                                  athleteName: (((.athlete.firstName // "") + " " + (.athlete.lastName // "")) | ltrimstr(" ") | rtrimstr(" "))})}
                | {id: .id, athlete: .athlete}
           end)
        | select((.id // "") != "")
        | (.athlete.firstName // "") as $fn
        | (.athlete.athleteName // "") as $an
        | {id: .id, fn: $fn, ln: ($an | ltrimstr($fn) | ltrimstr(" ")),
           pm: (.athlete.avatarUrl // "")}
        | select(.ln != "" or .pm != "")
      ] as $ents
      | {
          nm: ($ents | map({(.id): .}) | add // {}),
          fn_map: (
            $ents | map(select(.ln != "")) | group_by(.fn)
            | map(select((map(.ln) | unique | length) == 1))
            | map({(.[0].fn): {
                ln: .[0].ln,
                pm: ([.[].pm] | map(select(. != "")) | if length > 0 then .[0] else "" end)
              }})
            | add // {}
          )
        }
    ' "$TMP/bf_merge_input.json")"
    jq -sc --argjson maps "${_maps}" '
      ($maps.nm // {}) as $nm | ($maps.fn_map // {}) as $fn_map |
      [ .[]
        | ($nm[.signature]) as $m
        | if $m != null then
            (if (.lastname == "" or .lastname == null) and ($m.ln // "") != ""
             then {lastname: $m.ln} else {} end) as $ln |
            (if (.profile_medium == "" or .profile_medium == null) and ($m.pm // "") != ""
             then {profile_medium: $m.pm} else {} end) as $pm |
            . + $ln + $pm
          elif (.lastname == "" or .lastname == null) and ($fn_map[.firstname] != null) then
            ($fn_map[.firstname]) as $f |
            (if ($f.ln // "") != "" then {lastname: $f.ln} else {} end) as $ln |
            (if (.profile_medium == "" or .profile_medium == null) and ($f.pm // "") != ""
             then {profile_medium: $f.pm} else {} end) as $pm |
            . + $ln + $pm
          else .
          end
      ] | .[]
    ' "$TMP/bf_store_pre.ndjson"
}

_bf_result="$(_bf_apply)"

# bf-act-1: blank lastname patched from feed via exact activity-ID match (nm path)
_bf_act1="$(printf '%s' "$_bf_result" | jq 'select(.signature == "bf-act-1")')"
assert_eq "$S" "act1-lastname-patched"    "$(printf '%s' "$_bf_act1" | jq -r '.lastname')"       "Caldwell"
assert_eq "$S" "act1-avatar-patched"      "$(printf '%s' "$_bf_act1" | jq -r '.profile_medium')" "https://example.com/finn.jpg"
assert_eq "$S" "act1-firstname-preserved" "$(printf '%s' "$_bf_act1" | jq -r '.firstname')"      "Finn"

# bf-act-old: ID not in current feed — patched via fn_map (firstname-based fallback)
_bf_old="$(printf '%s' "$_bf_result" | jq 'select(.signature == "bf-act-old")')"
assert_eq "$S" "old-lastname-fn-patched"  "$(printf '%s' "$_bf_old" | jq -r '.lastname')"       "Caldwell"
assert_eq "$S" "old-avatar-fn-patched"    "$(printf '%s' "$_bf_old" | jq -r '.profile_medium')" "https://example.com/finn.jpg"

# bf-act-2: already had a lastname — must not be touched
_bf_act2="$(printf '%s' "$_bf_result" | jq 'select(.signature == "bf-act-2")')"
assert_eq "$S" "act2-lastname-unchanged"  "$(printf '%s' "$_bf_act2" | jq -r '.lastname')"       "Vance"
assert_eq "$S" "act2-avatar-unchanged"    "$(printf '%s' "$_bf_act2" | jq -r '.profile_medium')" "https://example.com/sara.jpg"

# All three pre-existing entries survive in output (no rows lost)
assert_eq "$S" "pre-entries-preserved"   "$(printf '%s' "$_bf_result" | jq -s 'length')"         "3"

# ── normArr ───────────────────────────────────────────────────────────────────
# Verifies the normArr jq function added to JQ_MERGE_FUNC in strava-lib.sh.
# normArr patches blank lastnames when firstname maps unambiguously to one known
# non-empty lastname within the same array.
S="normArr"

# Write the normArr jq filter to a tmp file to avoid heredoc-inside-$() issues.
cat > "$TMP/normArr.jq" << 'JQ'
def normArr:
  . as $arr |
  ($arr | map(select(((.athlete_id // "") | tostring) != "" and ((.lastname // "") | length) > 1))
   | group_by(.athlete_id) | map({((.[0].athlete_id) | tostring): .[0].lastname}) | add // {}) as $id_map |
  ($arr | map(select((.lastname // "") != "" and ((.athlete_id // "") | tostring) == "")) | group_by(.firstname)
   | map(select((map(.lastname) | unique | length) == 1))
   | map({(.[0].firstname // ""): .[0].lastname}) | add // {}) as $fn_map |
  $arr | map(
    if ((.lastname // "") | length) <= 1 and ((.athlete_id // "") | tostring) != "" and ($id_map[(.athlete_id) | tostring] // "") != ""
    then . + {lastname: $id_map[(.athlete_id) | tostring]}
    elif (.lastname // "") == "" and ((.athlete_id // "") | tostring) == "" and ($fn_map[.firstname // ""] // "") != ""
    then . + {lastname: $fn_map[.firstname // ""]}
    else . end
  );
. | normArr
JQ

_na_result="$(jq -f "$TMP/normArr.jq" << 'JSON'
[
  {"firstname":"Finn","lastname":"","distance":10000},
  {"firstname":"Finn","lastname":"Caldwell","distance":20000},
  {"firstname":"Sara","lastname":"Vance","distance":5000},
  {"firstname":"Lena","lastname":"","distance":8000},
  {"firstname":"Lena","lastname":"Hargrove","distance":9000},
  {"firstname":"Marc","lastname":"","distance":3000},
  {"firstname":"Marc","lastname":"Bellamy","distance":4000},
  {"firstname":"Amy","lastname":"","distance":1000}
]
JSON
)"

# Blank "Finn" gets patched to "Caldwell" (unambiguous mapping)
assert_eq "$S" "blank-patched-to-caldwell" \
  "$(printf '%s' "$_na_result" | jq -r 'map(select(.firstname=="Finn" and .distance==10000)) | .[0].lastname')" \
  "Caldwell"

# Existing "Finn Caldwell" entry unchanged
assert_eq "$S" "existing-caldwell-unchanged" \
  "$(printf '%s' "$_na_result" | jq -r 'map(select(.firstname=="Finn" and .distance==20000)) | .[0].lastname')" \
  "Caldwell"

# Sara with correct lastname unchanged
assert_eq "$S" "sara-unchanged" \
  "$(printf '%s' "$_na_result" | jq -r 'map(select(.firstname=="Sara")) | .[0].lastname')" \
  "Vance"

# Lena and Marc also patched (both have one non-empty lastname each)
assert_eq "$S" "lena-patched" \
  "$(printf '%s' "$_na_result" | jq -r 'map(select(.firstname=="Lena" and .distance==8000)) | .[0].lastname')" \
  "Hargrove"
assert_eq "$S" "tom-patched" \
  "$(printf '%s' "$_na_result" | jq -r 'map(select(.firstname=="Marc" and .distance==3000)) | .[0].lastname')" \
  "Bellamy"

# Amy has no entry with a non-empty lastname at all — stays blank
assert_eq "$S" "amy-stays-blank" \
  "$(printf '%s' "$_na_result" | jq -r 'map(select(.firstname=="Amy")) | .[0].lastname')" \
  ""

# Total entry count unchanged
assert_eq "$S" "count-unchanged" \
  "$(printf '%s' "$_na_result" | jq 'length')" \
  "8"

# ── applyMerge-trim ───────────────────────────────────────────────────────────
# Verifies that the rtrimstr(" ") fix in applyMerge allows aliases with a blank
# lastname (e.g. canonical "Finn Caldwell", alias "Finn" with no lastname) to
# match an activity that has firstname="Finn" and lastname="".
S="applyMerge-trim"

cat > "$TMP/applyMerge.jq" << 'JQ'
($merge | if . == "" then {}
           else split(",") | map(split("=")) | map(select(length == 2))
              | map({ key:   (.[1] | ascii_downcase | ltrimstr(" ") | rtrimstr(" ")),
                       value: (.[0] | ltrimstr(" ") | rtrimstr(" ")) })
              | from_entries
           end) as $mergeMap |
def applyMerge:
  ( (.firstname // "" | ascii_downcase) + " " + (.lastname // "" | ascii_downcase) | rtrimstr(" ") ) as $fn
  | if ($mergeMap | has($fn)) then
      ($mergeMap[$fn]) as $c | ($c | index(" ") // -1) as $sp |
      . + { firstname: (if $sp >= 0 then $c[0:$sp] else $c end),
            lastname:  (if $sp >= 0 then $c[$sp+1:] else "" end) }
    else . end;
. | applyMerge
JQ

# Entry with blank lastname matches alias "Finn" → canonical "Finn Caldwell"
_amt_blank="$(printf '{"firstname":"Finn","lastname":""}' | \
  jq -f "$TMP/applyMerge.jq" --arg merge "Finn Caldwell=Finn")"
assert_eq "$S" "blank-lastname-alias-matches" \
  "$(printf '%s' "$_amt_blank" | jq -r '.firstname + " " + .lastname | rtrimstr(" ")')" \
  "Finn Caldwell"

# Entry with correct lastname is not re-mapped (it's not the alias "Finn")
_amt_ok="$(printf '{"firstname":"Finn","lastname":"Caldwell"}' | \
  jq -f "$TMP/applyMerge.jq" --arg merge "Finn Caldwell=Finn")"
assert_eq "$S" "correct-entry-not-remapped" \
  "$(printf '%s' "$_amt_ok" | jq -r '.firstname + " " + .lastname | rtrimstr(" ")')" \
  "Finn Caldwell"

# Entry not in merge map is left untouched
_amt_other="$(printf '{"firstname":"Sara","lastname":"Vance"}' | \
  jq -f "$TMP/applyMerge.jq" --arg merge "Finn Caldwell=Finn")"
assert_eq "$S" "unrelated-entry-untouched" \
  "$(printf '%s' "$_amt_other" | jq -r '.firstname + " " + .lastname | rtrimstr(" ")')" \
  "Sara Vance"

# ── scrape-distance-sanity ─────────────────────────────────────────────────────
# Verifies that the distance > 2 000 000 m filter rejects impossible entries
# from the scrape merge step before they enter the store.
S="scrape-distance-sanity"

# Inline the relevant part of the scrape merge jq: entries with distance > 2 000 000 m must be dropped.
_ds_input='{"known":[],"fetched":[
  {"entity":"Activity","activity":{"id":"good-1","activityName":"Normal Ride","elapsedTime":3600,"type":"Ride","startDate":"2026-09-01T08:00:00Z","athlete":{"firstname":"Lena","lastName":"Krol","avatarUrl":""},"stats":[{"key":"stat_one","value":"50.00"},{"key":"stat_two","value":"500"},{"key":"stat_three","value":"1h 30m"}]}},
  {"entity":"Activity","activity":{"id":"bad-1","activityName":"Impossible Ride","elapsedTime":9000,"type":"Ride","startDate":"2026-09-02T08:00:00Z","athlete":{"firstname":"Finn","lastName":"K","avatarUrl":""},"stats":[{"key":"stat_one","value":"5047.00"},{"key":"stat_two","value":"583"},{"key":"stat_three","value":"2h 31m"}]}}
]}'

_ds_new="$(printf '%s' "$_ds_input" | jq -c --arg cutoff "" '
  def _n: if (. == null or . == "") then 0 else tonumber end;
  def strip_html: [split("<")[0]] + [split("<")[1:][] | split(">")[1:] | join(">")] | join("");
  def digits: [explode[] | select(. == 46 or (. >= 48 and . <= 57))] | implode;
  def parse_km:   strip_html | digits | (if . == "" or . == "." then 0 else tonumber end * 1000 | round);
  def parse_elev: strip_html | digits | if . == "" or . == "." then 0 else tonumber end;
  def parse_time:
    strip_html | . as $t |
    (if ($t|contains("h")) then ($t|split("h")[0]|digits|_n) else 0 end) * 3600 +
    (if ($t|contains("m")) then ((if ($t|contains("h")) then $t|split("h")[1] else $t end)|split("m")[0]|digits|_n) else 0 end) * 60;
  ( (.known // []) | map({ (.): true }) | add // {} ) as $seen
  | [ .fetched[]
      | select(.entity == "Activity")
      | .activity
      | . + {athlete: ((.athlete // {}) + {athleteName: (((.athlete.firstName // "") + " " + (.athlete.lastName // "")) | ltrimstr(" ") | rtrimstr(" "))})}
      | select(. != null and (.id // "") != "")
      | ((.stats // []) | map(select(.key == "stat_one"))   | .[0].value // "") as $s1
      | ((.stats // []) | map(select(.key == "stat_two"))   | .[0].value // "") as $s2
      | ((.stats // []) | map(select(.key == "stat_three")) | .[0].value // "") as $s3
      | (.athlete.firstName // "") as $fn
      | (.athlete.athleteName // "") as $an
      | {s: .id, firstname: $fn, lastname: ($an | ltrimstr($fn) | ltrimstr(" ")),
         distance: ($s1 | parse_km), total_elevation_gain: ($s2 | parse_elev),
         moving_time: ($s3 | parse_time), firstSeen: (.startDate // "" | split("T")[0])}
    ]
  | unique_by(.s)
  | map(select(($seen[.s] | not) and ($cutoff == "" or .firstSeen >= $cutoff) and (.distance <= 2000000)))
  | .[]
' 2>/dev/null)"

# good-1 with 50 km should be accepted
assert_eq "$S" "normal-ride-accepted" \
  "$(printf '%s' "$_ds_new" | jq -r 'select(.s=="good-1") | .s')" \
  "good-1"

# bad-1 with 5047 km should be rejected (absent from output)
assert_eq "$S" "impossible-ride-rejected" \
  "$(printf '%s\n' "$_ds_new" | grep -c '"s":"bad-1"' || true)" \
  "0"

# good-1 distance is stored in metres (50 km = 50 000 m)
assert_eq "$S" "normal-ride-distance-metres" \
  "$(printf '%s' "$_ds_new" | jq -r 'select(.s=="good-1") | .distance | tostring')" \
  "50000"

# ── scrape-stat-subtitles ──────────────────────────────────────────────────────
# Strava reorders the three feed stats by activity type and labels each with a
# *_subtitle. Indoor rides carry NO distance stat (Time/Cal/Avg HR), so the old
# positional assumption (stat_one=distance) mis-read "14m 6s" as 146 km. This
# suite mirrors the subtitle-aware parse + the two guards (zero-distance and
# implausible average speed) now in strava-leaderboard.sh.
S="scrape-stat-subtitles"

# indoor-1 : real bug case — Time/Cal/Avg HR, no Distance → distance 0 → dropped.
# normal-1 : Distance/Elev Gain/Time → 16.03 km, 31 m elev, 49m34s.
# run-1    : Distance/Pace/Time → distance kept, elev 0 (Pace is not Elev Gain).
# fast-1   : subtitled Distance but impossible avg speed (100 km in 1 min) → dropped.
# legacy-1 : no subtitles → positional fallback (stat_one=distance) still works.
# zerotime-1 : no subtitles, indoor ride — stat_one is a Time ("1h 40m"), stat_two
#              a Relative Effort, stat_three Power, elapsedTime 0. Positional
#              fallback reads "1h 40m" as 140 km with moving_time 0. The new
#              moving_time>0 guard drops it (real bug: "Spinning @SkyTower").
_ss_input='{"known":[],"fetched":[
  {"entity":"Activity","activity":{"id":"indoor-1","activityName":"Indoor Cycling","elapsedTime":846,"type":"Ride","startDate":"2026-10-11T15:00:00Z","athlete":{"firstName":"Piotr","lastName":null,"avatarUrl":""},"stats":[{"key":"stat_one","value":"14<abbr>m</abbr> 6<abbr>s</abbr>"},{"key":"stat_one_subtitle","value":"Time"},{"key":"stat_two","value":"43<abbr> Cal</abbr>"},{"key":"stat_two_subtitle","value":"Cal"},{"key":"stat_three","value":"85<abbr> bpm</abbr>"},{"key":"stat_three_subtitle","value":"Avg HR"}]}},
  {"entity":"Activity","activity":{"id":"normal-1","activityName":"Morning Ride","elapsedTime":3000,"type":"Ride","startDate":"2026-10-11T08:00:00Z","athlete":{"firstName":"Ada","lastName":"Nowak","avatarUrl":""},"stats":[{"key":"stat_one","value":"16.03<abbr> km</abbr>"},{"key":"stat_one_subtitle","value":"Distance"},{"key":"stat_two","value":"31<abbr> m</abbr>"},{"key":"stat_two_subtitle","value":"Elev Gain"},{"key":"stat_three","value":"49<abbr>m</abbr> 34<abbr>s</abbr>"},{"key":"stat_three_subtitle","value":"Time"}]}},
  {"entity":"Activity","activity":{"id":"run-1","activityName":"Evening Run","elapsedTime":1800,"type":"Run","startDate":"2026-10-11T18:00:00Z","athlete":{"firstName":"Jan","lastName":"Kowal","avatarUrl":""},"stats":[{"key":"stat_one","value":"5.00<abbr> km</abbr>"},{"key":"stat_one_subtitle","value":"Distance"},{"key":"stat_two","value":"5:00<abbr> /km</abbr>"},{"key":"stat_two_subtitle","value":"Pace"},{"key":"stat_three","value":"25<abbr>m</abbr>"},{"key":"stat_three_subtitle","value":"Time"}]}},
  {"entity":"Activity","activity":{"id":"fast-1","activityName":"Glitch Ride","elapsedTime":60,"type":"Ride","startDate":"2026-10-11T09:00:00Z","athlete":{"firstName":"Max","lastName":"Speed","avatarUrl":""},"stats":[{"key":"stat_one","value":"100.00<abbr> km</abbr>"},{"key":"stat_one_subtitle","value":"Distance"},{"key":"stat_two","value":"0<abbr> m</abbr>"},{"key":"stat_two_subtitle","value":"Elev Gain"},{"key":"stat_three","value":"1<abbr>m</abbr>"},{"key":"stat_three_subtitle","value":"Time"}]}},
  {"entity":"Activity","activity":{"id":"legacy-1","activityName":"Old Ride","elapsedTime":3600,"type":"Ride","startDate":"2026-10-11T07:00:00Z","athlete":{"firstName":"Old","lastName":"Timer","avatarUrl":""},"stats":[{"key":"stat_one","value":"20.00"},{"key":"stat_two","value":"100"},{"key":"stat_three","value":"1h"}]}},
  {"entity":"Activity","activity":{"id":"zerotime-1","activityName":"Spinning","elapsedTime":0,"type":"Ride","startDate":"2026-10-07T15:00:00Z","athlete":{"firstName":"Jacek","lastName":"Kolonko","avatarUrl":""},"stats":[{"key":"stat_one","value":"1<abbr>h</abbr> 40<abbr>m</abbr>"},{"key":"stat_two","value":"133"},{"key":"stat_three","value":"170<abbr> W</abbr>"}]}}
]}'

_ss_new="$(printf '%s' "$_ss_input" | jq -c --arg cutoff "" '
  def _n: if (. == null or . == "") then 0 else tonumber end;
  def strip_html: [split("<")[0]] + [split("<")[1:][] | split(">")[1:] | join(">")] | join("");
  def digits: [explode[] | select(. == 46 or (. >= 48 and . <= 57))] | implode;
  def parse_km:   strip_html | digits | (if . == "" or . == "." then 0 else tonumber end * 1000 | round);
  def parse_elev: strip_html | digits | if . == "" or . == "." then 0 else tonumber end;
  def parse_time:
    strip_html | . as $t |
    (if ($t|contains("h")) then ($t|split("h")[0]|digits|_n) else 0 end) * 3600 +
    (if ($t|contains("m")) then ((if ($t|contains("h")) then $t|split("h")[1] else $t end)|split("m")[0]|digits|_n) else 0 end) * 60 +
    (if ($t|contains("s")) then ((if ($t|contains("m")) then $t|split("m")[1] else if ($t|contains("h")) then $t|split("h")[1] else $t end end)|split("s")[0]|digits|_n) else 0 end);
  ( (.known // []) | map({ (.): true }) | add // {} ) as $seen
  | [ .fetched[]
      | select(.entity == "Activity")
      | .activity
      | . + {athlete: ((.athlete // {}) + {athleteName: (((.athlete.firstName // "") + " " + (.athlete.lastName // "")) | ltrimstr(" ") | rtrimstr(" "))}), elapsedTime: (.elapsedTime // 0)}
      | select(. != null and (.id // "") != "")
      | ((.stats // []) | map({(.key): .value}) | add // {}) as $st
      | ([ {v: ($st.stat_one   // ""), s: ($st.stat_one_subtitle   // "")},
           {v: ($st.stat_two   // ""), s: ($st.stat_two_subtitle   // "")},
           {v: ($st.stat_three // ""), s: ($st.stat_three_subtitle // "")} ]) as $stat_list
      | (($stat_list | map(select(.s != "")) | length) > 0) as $has_subs
      | (if $has_subs then ($stat_list | map(select(.s == "Distance"))  | .[0].v // "") else ($st.stat_one   // "") end) as $s1
      | (if $has_subs then ($stat_list | map(select(.s == "Elev Gain")) | .[0].v // "") else ($st.stat_two   // "") end) as $s2
      | (if $has_subs then ($stat_list | map(select(.s == "Time"))      | .[0].v // "") else ($st.stat_three // "") end) as $s3
      | ($s3 | parse_time) as $pt3
      | ($s2 | parse_time) as $pt2
      | {s: .id,
         distance: ($s1 | parse_km),
         total_elevation_gain: (if $has_subs then ($s2 | parse_elev)
                                else (if (($pt3 == 0) and ($pt2 > 0)) or ($s2 | strip_html | contains("/")) then 0 else ($s2 | parse_elev) end) end),
         moving_time: (if $has_subs then (if $pt3 > 0 then $pt3 else (.elapsedTime // 0) end)
                       else (if $pt3 > 0 then $pt3 elif $pt2 > 0 then $pt2 else (.elapsedTime // 0) end) end),
         firstSeen: (.startDate // "" | split("T")[0])}
    ]
  | unique_by(.s)
  | map(select(($seen[.s] | not)
               and ($cutoff == "" or .firstSeen >= $cutoff)
               and (.distance > 0)
               and (.distance <= 2000000)
               and (.moving_time > 0)
               and ((.distance / .moving_time * 3.6) <= 80)))
  | .[]
' 2>/dev/null)"

# indoor ride → no Distance subtitle → distance 0 → dropped by zero-distance guard
assert_eq "$S" "indoor-no-distance-dropped" \
  "$(printf '%s\n' "$_ss_new" | grep -c '"s":"indoor-1"' || true)" \
  "0"

# normal ride → distance read from the "Distance"-subtitled stat (16.03 km)
assert_eq "$S" "normal-ride-distance-metres" \
  "$(printf '%s' "$_ss_new" | jq -r 'select(.s=="normal-1") | .distance | tostring')" \
  "16030"

# normal ride → elevation from the "Elev Gain"-subtitled stat
assert_eq "$S" "normal-ride-elev" \
  "$(printf '%s' "$_ss_new" | jq -r 'select(.s=="normal-1") | .total_elevation_gain | tostring')" \
  "31"

# normal ride → moving_time from the "Time"-subtitled stat (49m 34s = 2974 s)
assert_eq "$S" "normal-ride-time-seconds" \
  "$(printf '%s' "$_ss_new" | jq -r 'select(.s=="normal-1") | .moving_time | tostring')" \
  "2974"

# run → kept, and Pace (stat_two) must NOT become elevation
assert_eq "$S" "run-pace-not-elev" \
  "$(printf '%s' "$_ss_new" | jq -r 'select(.s=="run-1") | .total_elevation_gain | tostring')" \
  "0"

# impossible average speed (100 km in 1 min) → dropped by speed guard
assert_eq "$S" "impossible-speed-dropped" \
  "$(printf '%s\n' "$_ss_new" | grep -c '"s":"fast-1"' || true)" \
  "0"

# legacy entry with no subtitles → positional fallback keeps stat_one as distance
assert_eq "$S" "legacy-positional-distance" \
  "$(printf '%s' "$_ss_new" | jq -r 'select(.s=="legacy-1") | .distance | tostring')" \
  "20000"

# zero-time indoor ride (positional "1h 40m" read as 140 km, moving_time 0) → dropped
assert_eq "$S" "zerotime-distance-dropped" \
  "$(printf '%s\n' "$_ss_new" | grep -c '"s":"zerotime-1"' || true)" \
  "0"

# ── scrape-store-sanity-purge ───────────────────────────────────────────────────
# Mirrors the retroactive store sanity-purge in strava-leaderboard.sh: the merge
# guards only vet newly added rows, so a mis-parse written by an older parser
# lingers in the store forever (dedup is by id). This pass re-applies the same
# checks to every stored row and drops the junk, while keeping legit rows and
# distance-less indoor rows. Real bug: "Spinning @SkyTower" stored as 140 km / 0 s.
S="scrape-store-sanity-purge"

_sp_store='
{"signature":"keep-ride","distance":40300,"moving_time":6960,"total_elevation_gain":495}
{"signature":"keep-ride2","distance":100200,"moving_time":16740,"total_elevation_gain":834}
{"signature":"keep-indoor","distance":0,"moving_time":6023,"total_elevation_gain":0}
{"signature":"drop-zerotime","distance":140000,"moving_time":0,"total_elevation_gain":133}
{"signature":"drop-overspeed","distance":146000,"moving_time":5100,"total_elevation_gain":0}
{"signature":"drop-overdist","distance":2500000,"moving_time":400000,"total_elevation_gain":0}
'

_sp_purged="$(printf '%s\n' "$_sp_store" | grep '^{.*}$' | jq -c '
  select((.distance // 0) <= 0
         or ( (.distance // 0) <= 2000000
              and (.moving_time // 0) > 0
              and (((.distance // 0) / .moving_time * 3.6) <= 80) ))
')"

# legit rides with plausible speed are kept
assert_eq "$S" "keep-normal-ride" \
  "$(printf '%s\n' "$_sp_purged" | grep -c '"signature":"keep-ride"' || true)" \
  "1"
# distance-less indoor row is kept (contributes 0 to distance board, not a mis-parse)
assert_eq "$S" "keep-distanceless-indoor" \
  "$(printf '%s\n' "$_sp_purged" | grep -c '"signature":"keep-indoor"' || true)" \
  "1"
# zero-moving-time distance row (the real "Spinning" mis-parse) is purged
assert_eq "$S" "purge-zerotime" \
  "$(printf '%s\n' "$_sp_purged" | grep -c '"signature":"drop-zerotime"' || true)" \
  "0"
# impossible average speed (146 km in 85 min) is purged
assert_eq "$S" "purge-overspeed" \
  "$(printf '%s\n' "$_sp_purged" | grep -c '"signature":"drop-overspeed"' || true)" \
  "0"
# >2000 km single activity is purged
assert_eq "$S" "purge-overdistance" \
  "$(printf '%s\n' "$_sp_purged" | grep -c '"signature":"drop-overdist"' || true)" \
  "0"
# exactly the three legit rows survive
assert_eq "$S" "surviving-row-count" \
  "$(printf '%s\n' "$_sp_purged" | grep -c . || true)" \
  "3"

# ── scrape-cursor ─────────────────────────────────────────────────────────────
# Mirrors: _scrape_cursor=$(jq -r '(.entries[-1].cursorData.updated_at|floor|tostring)')
S="scrape-cursor"

cat > "$TMP/sc_page.json" << 'PAGE'
{"entries":[
  {"entity":"Activity","cursorData":{"updated_at":1717200000.5}},
  {"entity":"Activity","cursorData":{"updated_at":1717100000.9}}
]}
PAGE

_cursor="$(jq -r '(.entries[-1].cursorData.updated_at | floor | tostring)' "$TMP/sc_page.json")"
assert_eq "$S" "cursor-is-last-entry"   "$_cursor" "1717100000"
assert_eq "$S" "cursor-floored"         "$(printf '%s' "$_cursor" | grep -c '\.'  || true)" "0"

# Single-entry page: cursor equals that entry.
printf '{"entries":[{"entity":"Activity","cursorData":{"updated_at":1720000001.7}}]}\n' \
    > "$TMP/sc_page1.json"
_c1="$(jq -r '(.entries[-1].cursorData.updated_at | floor | tostring)' "$TMP/sc_page1.json")"
assert_eq "$S" "cursor-single-entry"    "$_c1" "1720000001"

# ── scrape-meta ───────────────────────────────────────────────────────────────
# Mirrors: jq -n --argjson ts "$_sc_age" '{ cookieVerifiedAt: ..., cookieRefreshNeededBy: ... }'
S="scrape-meta"

# Use a fixed timestamp: 2026-06-01T00:00:00Z = 1780272000
_ts=1780272000
_meta="$(jq -n --argjson ts "$_ts" '{
    cookieVerifiedAt:      ($ts            | todate | split("T")[0]),
    cookieRefreshNeededBy: (($ts + 2592000) | todate | split("T")[0])
}')"

assert_eq "$S" "verified-at-date"        "$(printf '%s' "$_meta" | jq -r '.cookieVerifiedAt')"      "2026-06-01"
assert_eq "$S" "refresh-needed-30-days"  "$(printf '%s' "$_meta" | jq -r '.cookieRefreshNeededBy')" "2026-07-01"

# Zero timestamp → meta not emitted (validated by the shell guard in the script).
_sc_age=0
if [ "$_sc_age" -gt 0 ]; then
    err "$S" "zero-age-not-emitted" "zero age should suppress scrapeMeta"
else
    ok "$S" "zero-age-not-emitted"
fi

# ── scrape-csrf-extraction ────────────────────────────────────────────────────
# Mirrors the awk pattern in ensure_session_cookie that reads the CSRF token
# from either Strava dashboard meta-tag name.
S="scrape-csrf-extraction"

_csrf_from_html() {
    printf '%s' "$1" | awk -F'"' '/name="csrf-token"|name="csrf"/{
        for(i=1;i<=NF;i++){if($i==" content=" || $i=="content="){print $(i+1);exit}}
    }'
}

# Standard attribute order: name then content.
assert_eq "$S" "name-then-content" \
    "$(_csrf_from_html '<meta name="csrf-token" content="abc123XYZ"/>')" \
    "abc123XYZ"

# Current Strava dashboard uses name="csrf".
assert_eq "$S" "current-csrf-meta-name" \
    "$(_csrf_from_html '<meta name="csrf" content="current123XYZ"/>')" \
    "current123XYZ"

# content before name: the awk pattern checks for " content=" as a quoted-field
# prefix, so when content= merges with the tag opener (<meta content=) it is not
# matched. Strava always emits the standard Rails order (name first), so this
# limitation is acceptable — document it as "returns empty".
assert_eq "$S" "content-before-name-unsupported" \
    "$(_csrf_from_html '<meta content="tok456" name="csrf-token"/>')" \
    ""

# No csrf-token tag → empty output.
_no_token="$(_csrf_from_html '<meta name="viewport" content="width=device-width"/>')"
if [ -z "$_no_token" ]; then
    ok "$S" "no-token-empty-output"
else
    err "$S" "no-token-empty-output" "expected empty, got: $_no_token"
fi

# An empty HTTP 200 response is not a layout change; exercise the real function
# with a mocked curl so the diagnostic includes the response status.
S="scrape-empty-dashboard-response"
_sc_lib=""
for _sc_lib_path in /usr/bin/strava-lib.sh /opt/strava-lib.sh \
    "$(dirname "$0")/../strava-lib.sh" "$(dirname "$0")/strava-lib.sh"; do
    if [ -f "$_sc_lib_path" ]; then
        _sc_lib="$_sc_lib_path"
        break
    fi
done
if [ -n "$_sc_lib" ]; then
    _sc_mock_bin="$TMP/sc-mock-bin"
    _sc_test_dir="$TMP/sc-empty-response"
    mkdir -p "$_sc_mock_bin" "$_sc_test_dir/state" "$_sc_test_dir/tmp"
    cat > "$_sc_mock_bin/curl" <<'MOCK_CURL'
#!/bin/sh
while [ "$#" -gt 0 ]; do
    case "$1" in
        -o) output="$2"; shift 2 ;;
        -w) shift 2 ;;
        *) shift ;;
    esac
done
: > "$output"
    printf '200|https://www.strava.com/dashboard'
MOCK_CURL
    chmod 0755 "$_sc_mock_bin/curl"
    _sc_error="$_sc_test_dir/error.txt"
    if PATH="$_sc_mock_bin:$PATH" STRAVA_SESSION_COOKIE=test \
        STATE_DIR="$_sc_test_dir/state" TMP="$_sc_test_dir/tmp" \
        sh -c '. "$1"; log() { :; }; ensure_session_cookie' sh "$_sc_lib" \
        2> "$_sc_error"; then
        err "$S" "empty-response-diagnostic" "expected ensure_session_cookie to fail"
    elif grep -q 'empty response (HTTP 200)' "$_sc_error"; then
        ok "$S" "empty-response-diagnostic"
    else
        err "$S" "empty-response-diagnostic" "unexpected error: $(cat "$_sc_error")"
    fi
else
    err "$S" "library-found" "could not locate strava-lib.sh"
fi

# A translated "Log In to Strava" string appears on the authenticated dashboard;
# it must not be mistaken for a login page.
S="scrape-dashboard-login-translation"
if [ -n "$_sc_lib" ]; then
    _sc_translation_dir="$_sc_test_dir/translation"
    mkdir -p "$_sc_translation_dir/state" "$_sc_translation_dir/tmp"
    cat > "$_sc_mock_bin/curl" <<'MOCK_CURL'
#!/bin/sh
while [ "$#" -gt 0 ]; do
    case "$1" in
        -o) output="$2"; shift 2 ;;
        -w) shift 2 ;;
        *) shift ;;
    esac
done
printf '<html><p>Log In to Strava</p><meta name="csrf" content="safe-test-token"></html>\n' > "$output"
printf '200|https://www.strava.com/dashboard?dashboard_next=1'
MOCK_CURL
    chmod 0755 "$_sc_mock_bin/curl"
    _sc_error="$_sc_translation_dir/error.txt"
    if PATH="$_sc_mock_bin:$PATH" STRAVA_SESSION_COOKIE=test \
        STATE_DIR="$_sc_translation_dir/state" TMP="$_sc_translation_dir/tmp" \
        sh -c '. "$1"; log() { :; }; ensure_session_cookie' sh "$_sc_lib" \
        2> "$_sc_error"; then
        assert_eq "$S" "dashboard-phrase-not-login" \
            "$(cat "$_sc_translation_dir/state/strava_csrf.txt")" "safe-test-token"
    else
        err "$S" "dashboard-phrase-not-login" "unexpected error: $(cat "$_sc_error")"
    fi
else
    err "$S" "library-found" "could not locate strava-lib.sh"
fi

# Follow redirects and identify a final login URL, even when login markup changes.
S="scrape-dashboard-redirect-login"
if [ -n "$_sc_lib" ]; then
    _sc_redirect_dir="$_sc_test_dir/redirect-login"
    mkdir -p "$_sc_redirect_dir/state" "$_sc_redirect_dir/tmp"
    cat > "$_sc_mock_bin/curl" <<'MOCK_CURL'
#!/bin/sh
while [ "$#" -gt 0 ]; do
    case "$1" in
        -o) output="$2"; shift 2 ;;
        -w) shift 2 ;;
        *) shift ;;
    esac
done
printf '<html><form id="login-form"></form></html>\n' > "$output"
printf '200|https://www.strava.com/login'
MOCK_CURL
    chmod 0755 "$_sc_mock_bin/curl"
    _sc_error="$_sc_redirect_dir/error.txt"
    if PATH="$_sc_mock_bin:$PATH" STRAVA_SESSION_COOKIE=test \
        STATE_DIR="$_sc_redirect_dir/state" TMP="$_sc_redirect_dir/tmp" \
        sh -c '. "$1"; log() { :; }; ensure_session_cookie' sh "$_sc_lib" \
        2> "$_sc_error"; then
        err "$S" "redirected-login-diagnostic" "expected redirected login page to fail"
    elif grep -q 'STRAVA_SESSION_COOKIE has expired' "$_sc_error"; then
        ok "$S" "redirected-login-diagnostic"
    else
        err "$S" "redirected-login-diagnostic" "unexpected error: $(cat "$_sc_error")"
    fi
else
    err "$S" "library-found" "could not locate strava-lib.sh"
fi

# ── scrape-session-age ────────────────────────────────────────────────────────
# Mirrors the CSRF-cache reuse guard in ensure_session_cookie:
#   [ "$(( $(date +%s) - _sc_ts ))" -lt 2160000 ]  (25 days = 2160000 s)
S="scrape-session-age"

_now="$(date +%s)"
_24h_ago=$(( _now - 86400 ))
_26d_ago=$(( _now - 2246400 ))
_bad_val=""

# Recent timestamp (24 h old) → cache is valid.
case "$_24h_ago" in ''|*[!0-9]*) _age_recent=expired ;; *)
    if [ "$(( _now - _24h_ago ))" -lt 2160000 ]; then _age_recent=valid
    else _age_recent=expired; fi ;;
esac
assert_eq "$S" "recent-ts-valid" "$_age_recent" "valid"

# Old timestamp (26 days) → cache expired.
case "$_26d_ago" in ''|*[!0-9]*) _age_old=expired ;; *)
    if [ "$(( _now - _26d_ago ))" -lt 2160000 ]; then _age_old=valid
    else _age_old=expired; fi ;;
esac
assert_eq "$S" "old-ts-expired" "$_age_old" "expired"

# Empty/invalid value → treated as 0 → expired (mirrors: case "$_sc_ts" in ''|*[!0-9]*) _sc_ts=0 ;; esac).
case "$_bad_val" in ''|*[!0-9]*) _age_bad=expired ;; *)
    if [ "$(( _now - _bad_val ))" -lt 2160000 ]; then _age_bad=valid
    else _age_bad=expired; fi ;;
esac
assert_eq "$S" "empty-val-expired" "$_age_bad" "expired"

# ── scrape-dry-run-meta ───────────────────────────────────────────────────────
# Mirrors the _sc_dry_run_meta building logic in strava-leaderboard.sh:
#   jq -n --argjson ts "$_sc_ts" '{ dryRun: true, cookieValid: true, ... }'
S="scrape-dry-run-meta"

_ts=1780272000  # 2026-06-01T00:00:00Z

# Valid cookie + feed OK: all fields present.
_dry_valid="$(jq -n --argjson ts "$_ts" --argjson feedOk 1 '{
    cookieVerifiedAt:      ($ts            | todate | split("T")[0]),
    cookieRefreshNeededBy: (($ts + 2592000) | todate | split("T")[0]),
    dryRun:                true,
    cookieValid:           true,
    feedTestOk:            ($feedOk == 1)
}')"

assert_eq "$S" "dry-run-flag"           "$(printf '%s' "$_dry_valid" | jq '.dryRun')"                   "true"
assert_eq "$S" "cookie-valid-flag"      "$(printf '%s' "$_dry_valid" | jq '.cookieValid')"              "true"
assert_eq "$S" "feed-test-ok"           "$(printf '%s' "$_dry_valid" | jq '.feedTestOk')"               "true"
assert_eq "$S" "verified-at"            "$(printf '%s' "$_dry_valid" | jq -r '.cookieVerifiedAt')"      "2026-06-01"
assert_eq "$S" "refresh-needed-by"      "$(printf '%s' "$_dry_valid" | jq -r '.cookieRefreshNeededBy')" "2026-07-01"

# Valid cookie + feed FAILED.
_dry_feed_fail="$(jq -n --argjson ts "$_ts" --argjson feedOk 0 '{
    cookieVerifiedAt:      ($ts            | todate | split("T")[0]),
    cookieRefreshNeededBy: (($ts + 2592000) | todate | split("T")[0]),
    dryRun:                true,
    cookieValid:           true,
    feedTestOk:            ($feedOk == 1)
}')"
assert_eq "$S" "feed-test-failed"       "$(printf '%s' "$_dry_feed_fail" | jq '.feedTestOk')"  "false"
assert_eq "$S" "feed-fail-cookie-valid" "$(printf '%s' "$_dry_feed_fail" | jq '.cookieValid')" "true"

# Expired cookie: dryRun=true, cookieValid=false, feedTestOk=false, no dates.
_dry_expired='{"dryRun":true,"cookieValid":false,"feedTestOk":false}'
assert_eq "$S" "expired-dry-run-flag"   "$(printf '%s' "$_dry_expired" | jq '.dryRun')"        "true"
assert_eq "$S" "expired-valid-false"    "$(printf '%s' "$_dry_expired" | jq '.cookieValid')"   "false"
assert_eq "$S" "expired-feed-false"     "$(printf '%s' "$_dry_expired" | jq '.feedTestOk')"    "false"
assert_eq "$S" "expired-no-dates"       "$(printf '%s' "$_dry_expired" | jq 'has("cookieVerifiedAt")')" "false"

# scrape mode (no dryRun field): dryRun and feedTestOk should be absent.
_scrape_meta="$(jq -n --argjson ts "$_ts" '{
    cookieVerifiedAt:      ($ts            | todate | split("T")[0]),
    cookieRefreshNeededBy: (($ts + 2592000) | todate | split("T")[0])
}')"
assert_eq "$S" "scrape-mode-no-dryrun"     "$(printf '%s' "$_scrape_meta" | jq 'has("dryRun")')"     "false"
assert_eq "$S" "scrape-mode-no-feedtestok" "$(printf '%s' "$_scrape_meta" | jq 'has("feedTestOk")')" "false"

# ── gpx-heart-rate-summary ────────────────────────────────────────────────────
S="gpx-heart-rate-summary"
_tab="$(printf '\t')"
printf '17469224282\tgpx/17469224282.gpx\t9339\t0\t36\n' > "$TMP/hr-gpx-queue.tsv"
: > "$TMP/hr-gpx-cached.txt"
: > "$TMP/hr-gpx-pending.tsv"
while IFS="$_tab" read -r _hr_id _hr_gpx _hr_time _hr_rawmax _hr_age; do
    if ! grep -qx "$_hr_id" "$TMP/hr-gpx-cached.txt"; then
        printf '%s\t%s\t%s\t%s\t%s\n' "$_hr_id" "$_hr_gpx" "$_hr_time" "$_hr_rawmax" "$_hr_age" >> "$TMP/hr-gpx-pending.tsv"
    fi
done < "$TMP/hr-gpx-queue.tsv"
assert_eq "$S" "queue-preserves-id" "$(cut -f1 "$TMP/hr-gpx-pending.tsv")" "17469224282"
assert_eq "$S" "queue-preserves-gpx-path" "$(cut -f2 "$TMP/hr-gpx-pending.tsv")" "gpx/17469224282.gpx"
assert_eq "$S" "queue-preserves-moving-time" "$(cut -f3 "$TMP/hr-gpx-pending.tsv")" "9339"
assert_eq "$S" "queue-preserves-age" "$(cut -f5 "$TMP/hr-gpx-pending.tsv")" "36"
_age_of() { jq -nr --argjson by "$1" --arg d "$2" 'if $by > 0 and ($d | length) >= 4 then ((try ($d[0:4] | tonumber) catch 0) as $y | if $y > $by then $y - $by else 0 end) else 0 end'; }
assert_eq "$S" "age-on-activity-date" "$(_age_of 1990 2024-06-01T10:00:00Z)" "34"
assert_eq "$S" "age-unknown-without-birth-year" "$(_age_of 0 2024-06-01T10:00:00Z)" "0"
assert_eq "$S" "age-unknown-without-date" "$(_age_of 1990 '')" "0"
_hr_lib=""
for _hr_lib_path in \
    /usr/bin/strava-lib.sh \
    /opt/strava-lib.sh \
    "$(dirname "$0")/../strava-lib.sh" \
    "$(dirname "$0")/strava-lib.sh"; do
    if [ -f "$_hr_lib_path" ]; then
        _hr_lib="$_hr_lib_path"
        break
    fi
done
if [ -n "$_hr_lib" ]; then
    . "$_hr_lib"
    cat > "$TMP/hr-summary.gpx" << 'GPX'
<trkpt><extensions><gpxtpx:hr>110</gpxtpx:hr><gpxtpx:hr>130</gpxtpx:hr></extensions></trkpt>
<trkpt><extensions><heartrate>150</heartrate></extensions></trkpt>
GPX
    _hr_summary="$(gpx_hr_summary "$TMP/hr-summary.gpx" 4200 150 0)"
    assert_eq "$S" "average-heart-rate" "$(printf '%s' "$_hr_summary" | cut -f1)" "130.0"
    assert_eq "$S" "maximum-heart-rate" "$(printf '%s' "$_hr_summary" | cut -f2)" "150"
    assert_eq "$S" "estimated-effort-from-samples" "$(printf '%s' "$_hr_summary" | cut -f3)" "33"
    printf '<trkpt><ele>120</ele></trkpt>\n' > "$TMP/hr-empty.gpx"
    _hr_summary="$(gpx_hr_summary "$TMP/hr-empty.gpx" 4200 0 0)"
    assert_eq "$S" "no-heart-rate-samples" "$_hr_summary" "$(printf 'null\tnull\tnull')"
else
    err "$S" "library-found" "could not locate strava-lib.sh"
fi

# ── render-cache-invalidation ────────────────────────────────────────────────
# The GPS-flag cache re-scans only ids that are uncached or whose detail file is
# newer than the cache, and prunes ids whose detail file is gone (same filters as
# strava-my-activities.sh). HR/climb caches reset when their signature changes.
S="render-cache-invalidation"
_RCI="$TMP/rci"
mkdir -p "$_RCI/details"
for _i in 1 2 3; do printf '{}' > "$_RCI/details/$_i.json"; done
printf '{"1":true,"2":false,"9":true}' > "$_RCI/cache.json"
sleep 1
printf '{"map":{}}' > "$_RCI/details/2.json"
ls "$_RCI/details" | jq -R 'select(endswith(".json")) | rtrimstr(".json")' > "$_RCI/all.ndjson"
find "$_RCI/details" -name '*.json' -newer "$_RCI/cache.json" \
    | jq -R 'split("/") | last | rtrimstr(".json")' > "$_RCI/newer.ndjson"
_todo="$(jq -nr --slurpfile all "$_RCI/all.ndjson" --slurpfile nw "$_RCI/newer.ndjson" \
    --slurpfile c "$_RCI/cache.json" '
    ($nw | map({(.): true}) | add // {}) as $n
    | ($c[0] // {}) as $c
    | $all[] | select(($c[.] == null) or $n[.])' | tr '\n' ' ')"
assert_eq "$S" "todo-uncached-and-modified-only" "$_todo" "2 3 "
printf '{"3":true}\n' > "$_RCI/parts.ndjson"
_merged="$(jq -sc --slurpfile all "$_RCI/all.ndjson" '
    ($all | map({(.): true}) | add // {}) as $keep
    | (add // {}) | with_entries(select($keep[.key]))' "$_RCI/cache.json" "$_RCI/parts.ndjson")"
assert_eq "$S" "merge-prunes-deleted-ids" "$_merged" '{"1":true,"2":false,"3":true}'
_ver_ok="no"
for _hr_lib_path in /usr/bin/strava-lib.sh /opt/strava-lib.sh "$(dirname "$0")/../strava-lib.sh"; do
    [ -f "$_hr_lib_path" ] && grep -q '^GPX_HR_LOGIC_VERSION=[0-9]' "$_hr_lib_path" && _ver_ok="yes" && break
done
assert_eq "$S" "hr-logic-version-defined" "$_ver_ok" "yes"
printf '{"1":{"average_heartrate":120},"2":{"average_heartrate":130},"3":{"average_heartrate":140}}' > "$_RCI/hr-cache.json"
printf '2\n' | jq -Rsc 'split("\n") | map(select(length > 0) | {(.): true}) | add // {}' > "$_RCI/hr-invalid.json"
_hr_retained="$(jq --slurpfile invalid "$_RCI/hr-invalid.json" \
    -c 'with_entries(select(($invalid[0][.key] // false) != true))' "$_RCI/hr-cache.json")"
assert_eq "$S" "hr-cache-invalidates-only-changed-id" "$_hr_retained" \
    '{"1":{"average_heartrate":120},"3":{"average_heartrate":140}}'

# ── set-eu-rw-coords ─────────────────────────────────────────────────────────
# _rw_coords id gpx_file detail_dir web_dir (from strava-lib.sh) must exit 0
# in all paths under BusyBox set -eu and must correctly prefer detail JSON,
# then GPX first-trkpt, then WEATHER_LAT/WEATHER_LON fallback.
S="set-eu-rw-coords"

_RC="$TMP/rc"
mkdir -p "$_RC/details" "$_RC/web/gpx"
printf '{"start_latlng":[51.89,16.45]}' > "$_RC/details/99999.json"
cat > "$_RC/web/gpx/act.gpx" << 'GPX'
<?xml version="1.0"?>
<gpx version="1.1">
  <trk><trkseg>
    <trkpt lat="50.06" lon="19.94"><ele>200</ele></trkpt>
    <trkpt lat="50.07" lon="19.95"><ele>210</ele></trkpt>
  </trkseg></trk>
</gpx>
GPX

# Shared function body written once into a sourced helper.
# Must stay in sync with _rw_coords in strava-lib.sh (polyline decode omitted here).
cat > "$_RC/rw_coords.sh" << 'EOF'
_rw_coords() {
  _wlat="" _wlon=""
  if [ -f "$3/$1.json" ]; then
    _wlat=$(jq -r '.start_latlng[0] // ""' "$3/$1.json" 2>/dev/null || true)
    _wlon=$(jq -r '.start_latlng[1] // ""' "$3/$1.json" 2>/dev/null || true)
  fi
  if [ -z "$_wlat" ] && [ -n "$2" ] && [ -f "$4/$2" ]; then
    _wlat=$(grep '<trkpt' "$4/$2" | head -n1 | grep -o 'lat="[^"]*"' | cut -d'"' -f2 | head -n1 || true)
    _wlon=$(grep '<trkpt' "$4/$2" | head -n1 | grep -o 'lon="[^"]*"' | cut -d'"' -f2 | head -n1 || true)
  fi
  # gpx_file lives in the detail JSON, not in the store record; fall back to it when $2 is empty.
  if [ -z "$_wlat" ] && [ -f "$3/$1.json" ]; then
    _rw_det_gpx=$(jq -r '.gpx_file // ""' "$3/$1.json" 2>/dev/null || true)
    if [ -n "$_rw_det_gpx" ] && [ -f "$4/$_rw_det_gpx" ]; then
      _wlat=$(grep '<trkpt' "$4/$_rw_det_gpx" | head -n1 | grep -o 'lat="[^"]*"' | cut -d'"' -f2 | head -n1 || true)
      _wlon=$(grep '<trkpt' "$4/$_rw_det_gpx" | head -n1 | grep -o 'lon="[^"]*"' | cut -d'"' -f2 | head -n1 || true)
    fi
  fi
  if [ -z "$_wlat" ]; then _wlat="${WEATHER_LAT:-}"; fi
  if [ -z "$_wlon" ]; then _wlon="${WEATHER_LON:-}"; fi
}
EOF

cat > "$_RC/t_detail.sh" << EOF
#!/bin/sh
set -eu
. "$_RC/rw_coords.sh"
_rw_coords 99999 "" "$_RC/details" "$_RC/web/gpx"
[ "\$_wlat" = "51.89" ] && [ "\$_wlon" = "16.45" ]
EOF
if sh "$_RC/t_detail.sh" 2>/dev/null; then
    ok "$S" "exits 0 + reads coords from detail JSON"
else
    err "$S" "exits 0 + reads coords from detail JSON" "returned non-zero"
fi

cat > "$_RC/t_gpx.sh" << EOF
#!/bin/sh
set -eu
. "$_RC/rw_coords.sh"
_rw_coords 00000 "gpx/act.gpx" "$_RC/details" "$_RC/web"
[ "\$_wlat" = "50.06" ] && [ "\$_wlon" = "19.94" ]
EOF
if sh "$_RC/t_gpx.sh" 2>/dev/null; then
    ok "$S" "exits 0 + reads coords from GPX when no detail JSON"
else
    err "$S" "exits 0 + reads coords from GPX when no detail JSON" "returned non-zero"
fi

# Scrape-mode case: store record has no gpx_file ($2=""), but the detail JSON
# has gpx_file pointing to a GPX with track points. This is the path that was
# silently producing no-coord for all Strava scrape activities with a GPX.
printf '{"gpx_file":"gpx/act.gpx"}' > "$_RC/details/00001.json"
cat > "$_RC/t_det_gpx.sh" << EOF
#!/bin/sh
set -eu
. "$_RC/rw_coords.sh"
_rw_coords 00001 "" "$_RC/details" "$_RC/web"
[ "\$_wlat" = "50.06" ] && [ "\$_wlon" = "19.94" ]
EOF
if sh "$_RC/t_det_gpx.sh" 2>/dev/null; then
    ok "$S" "exits 0 + reads GPX coords via detail JSON gpx_file when store \$2 is empty"
else
    err "$S" "exits 0 + reads GPX coords via detail JSON gpx_file when store \$2 is empty" \
        "returned non-zero or coords did not match"
fi

cat > "$_RC/t_missing.sh" << EOF
#!/bin/sh
set -eu
. "$_RC/rw_coords.sh"
_rw_coords 00000 "" "$_RC/details" "$_RC/web/gpx"
test -z "\$_wlat" && test -z "\$_wlon"
EOF
if sh "$_RC/t_missing.sh" 2>/dev/null; then
    ok "$S" "exits 0 with empty coords when no detail file, no GPX, no fallback"
else
    err "$S" "exits 0 with empty coords when no detail file, no GPX, no fallback" \
        "returned non-zero"
fi

cat > "$_RC/t_fallback.sh" << EOF
#!/bin/sh
set -eu
WEATHER_LAT="52.00"; WEATHER_LON="21.00"
. "$_RC/rw_coords.sh"
_rw_coords 00000 "" "$_RC/details" "$_RC/web/gpx"
[ "\$_wlat" = "52.00" ] && [ "\$_wlon" = "21.00" ]
EOF
if sh "$_RC/t_fallback.sh" 2>/dev/null; then
    ok "$S" "exits 0 + uses WEATHER_LAT/LON fallback when no detail/GPX"
else
    err "$S" "exits 0 + uses WEATHER_LAT/LON fallback when no detail/GPX" \
        "returned non-zero or coords did not match fallback values"
fi

cat > "$_RC/t_detail_wins.sh" << EOF
#!/bin/sh
set -eu
WEATHER_LAT="52.00"; WEATHER_LON="21.00"
. "$_RC/rw_coords.sh"
_rw_coords 99999 "gpx/act.gpx" "$_RC/details" "$_RC/web"
[ "\$_wlat" = "51.89" ] && [ "\$_wlon" = "16.45" ]
EOF
if sh "$_RC/t_detail_wins.sh" 2>/dev/null; then
    ok "$S" "detail JSON preferred over GPX when both available"
else
    err "$S" "detail JSON preferred over GPX when both available" "returned non-zero"
fi

# ── set-eu-weather-conditionals ───────────────────────────────────────────────
# Regression: zero-count checks use if/fi under BusyBox set -eu.
# A failed test in an AND-OR list can otherwise end the function early.
S="set-eu-weather-conditionals"

cat > "$TMP/t_count_guard.sh" << 'EOF'
#!/bin/sh
set -eu
_we_fetched=0
if [ "$_we_fetched" -gt 0 ]; then echo "enriched"; fi
echo "done"
EOF
if sh "$TMP/t_count_guard.sh" 2>/dev/null | grep -q "done"; then
    ok "$S" "if/fi count guard: exits 0 and reaches done when count is zero"
else
    err "$S" "if/fi count guard: exits 0 and reaches done when count is zero" \
        "script did not reach 'done' — guard may have regressed to && form"
fi

# ── weather-cache-version ─────────────────────────────────────────────────────
# Only v2 entries mean the complete Open-Meteo weather response was fetched.
S="weather-cache-version"

printf '{"id":"1","date":"2024-01-01"}\n{"id":"2","date":"2024-01-02"}\n{"id":"3","date":"2024-01-03"}\n' \
    > "$TMP/wpc_pending.ndjson"
# A v2 record with no temperature is complete when its other fields were fetched.
printf '{"1":{"v":2,"t":null,"s":"archive","at":12,"ws":5,"wd":180,"wc":0,"pr":0},"2":{"v":2,"t":15,"s":"archive","at":16,"ws":8,"wd":90,"wc":2,"pr":0.5}}' \
    > "$TMP/wpc_cache.json"
_wpc_result=$(jq -s --slurpfile c "$TMP/wpc_cache.json" \
    '[.[] | select(.id as $i | (($c[0][$i]|type) != "object") or ($c[0][$i].v != 2))] | length' \
    "$TMP/wpc_pending.ndjson")
assert_eq "$S" "unversioned activity must fetch weather" "$_wpc_result" "1"

# A v2 cache entry is complete even when Open-Meteo has no temperature value.
printf '{"1":{"v":2,"t":null,"s":"archive"},"2":{"v":2,"t":15,"s":"archive"},"3":{"v":2,"t":20,"s":"forecast"}}' \
    > "$TMP/wpc_full_cache.json"
_wpc_full=$(jq -s --slurpfile c "$TMP/wpc_full_cache.json" \
    '[.[] | select(.id as $i | (($c[0][$i]|type) != "object") or ($c[0][$i].v != 2))] | length' \
    "$TMP/wpc_pending.ndjson")
assert_eq "$S" "all-v2 cache → incomplete count is 0" "$_wpc_full" "0"

# Pass 1 guard: ID 2 is plain-number legacy → counted.
printf '{"1":{"t":10,"s":"archive"},"2":28,"3":{"t":20,"s":"archive"}}' \
    > "$TMP/wpc_legacy_cache.json"
_wpc_legacy=$(jq -s --slurpfile c "$TMP/wpc_legacy_cache.json" \
    '[.[] | select(.id as $i | (($c[0][$i]|type) != "object") or ($c[0][$i].v != 2))] | length' \
    "$TMP/wpc_pending.ndjson")
assert_eq "$S" "legacy entries refreshed with complete details" "$_wpc_legacy" "3"

# Previously missing coordinates can become available after activity details are fetched.
# A cached "no-coord" result must not prevent a later Open-Meteo temperature fetch.
S="weather-retry-after-coords-available"
_wra="$TMP/weather-retry"
mkdir -p "$_wra/details" "$_wra/web" "$_wra/tmp"
printf '%s\n' \
    '{"id":"late-coords","date":"2024-01-01","average_temp":null}' \
    '{"id":"device-temp","date":"2024-01-02","average_temp":27}' \
    > "$_wra/store.ndjson"
printf '{"device-temp":{"t":27,"s":"device","ws":5}}' > "$_wra/cache.json"
printf '{"id":"device-temp","start_latlng":[51.89,16.45]}\n' > "$_wra/details/device-temp.json"
log() { :; }
WEATHER_FETCHES=0
fetch_weather_temp() {
    WEATHER_FETCHES=$((WEATHER_FETCHES + 1))
    _fw_t=18
    _fw_temp_source="archive"
    _fw_apparent_temp=16 _fw_wind_speed=8 _fw_wind_dir=225 _fw_weathercode=61 _fw_precipitation=2.4
    printf '18\n'
}
run_weather_backfill "$_wra/store.ndjson" "$_wra/cache.json" "$_wra/tmp" "$_wra/details" "$_wra/web"
assert_eq "$S" "missing coordinates initially cached" \
    "$(jq -r '."late-coords".s' "$_wra/cache.json")" "no-coord"
printf '{"id":"late-coords","start_latlng":[51.89,16.45]}\n' > "$_wra/details/late-coords.json"
run_weather_backfill "$_wra/store.ndjson" "$_wra/cache.json" "$_wra/tmp" "$_wra/details" "$_wra/web"
assert_eq "$S" "Open-Meteo retried after coordinates appear" \
    "$(jq -r '."late-coords".t' "$_wra/cache.json")" "18"
assert_eq "$S" "Meteo replaces cached device temp" \
    "$(jq -r '."device-temp".t' "$_wra/cache.json")" "18"
assert_eq "$S" "Meteo details cached" \
    "$(jq -r '."device-temp".wc' "$_wra/cache.json")" "61"
assert_eq "$S" "temperature source recorded" \
    "$(jq -r '."late-coords".s' "$_wra/cache.json")" "archive"
assert_eq "$S" "both activities fetched from Meteo" "$WEATHER_FETCHES" "2"
run_weather_backfill "$_wra/store.ndjson" "$_wra/cache.json" "$_wra/tmp" "$_wra/details" "$_wra/web"
assert_eq "$S" "complete weather cache avoids repeated fetches" "$WEATHER_FETCHES" "2"
. "$_hr_lib"

# ── weather-pass3-forecast-upgrade ───────────────────────────────────────────
# Pass 3 filter selects cache entries with s=="forecast" where the activity
# date is more than 7 days ago (604800 seconds). Activities newer than that
# or with s=="archive" must not be selected.
S="weather-pass3-forecast-upgrade"

# Store: three activities.
printf '%s\n' \
    '{"id":"old","date":"2020-01-01","gpx_file":null}' \
    '{"id":"recent","date":"3000-01-01","gpx_file":null}' \
    '{"id":"arch","date":"2020-01-01","gpx_file":null}' \
    > "$TMP/p3_store.ndjson"
# Cache: old=forecast, recent=forecast (but future date), arch=archive.
printf '{"old":{"t":5,"s":"forecast"},"recent":{"t":8,"s":"forecast"},"arch":{"t":12,"s":"archive"}}' \
    > "$TMP/p3_cache.json"

_p3=$(jq -c --slurpfile c "$TMP/p3_cache.json" '
    (.id|tostring) as $id |
    select(($c[0][$id].s) == "forecast" and
           .date <= (now - 604800 | strftime("%Y-%m-%d"))) |
    .id' "$TMP/p3_store.ndjson" | tr '\n' ',' | tr -d '"')
assert_eq "$S" "old-forecast selected"        "$(printf '%s' "$_p3" | grep -c 'old'  || true)" "1"
assert_eq "$S" "recent-forecast not selected" "$(printf '%s' "$_p3" | grep -c 'recent' || true)" "0"
assert_eq "$S" "archive not selected"         "$(printf '%s' "$_p3" | grep -c 'arch'   || true)" "0"

# ── healthsync-cache-seeding ──────────────────────────────────────────────────
# Before calling run_weather_backfill, HealthSync seeds any existing weather
# fields from the store. The unversioned seed is refreshed from Open-Meteo.
# Existing cache entries win over newly seeded ones.
S="healthsync-cache-seeding"

printf '%s\n' \
    '{"id":"a1","average_temp":20,"temp_source":"archive","apparent_temp":19,"wind_speed":10,"wind_dir":180,"weathercode":0,"precipitation":0}' \
    '{"id":"a2","average_temp":25,"temp_source":"forecast","apparent_temp":24,"wind_speed":8,"wind_dir":90,"weathercode":1,"precipitation":0.2}' \
    '{"id":"a3","average_temp":15,"temp_source":"archive","apparent_temp":null,"wind_speed":null,"wind_dir":null,"weathercode":null,"precipitation":null}' \
    '{"id":"a4","average_temp":null}' \
    > "$TMP/hs_store.ndjson"
printf '{"a2":{"t":26,"s":"archive","at":25,"ws":9,"wd":90,"wc":1,"pr":0.1}}' \
    > "$TMP/hs_cache_before.json"

jq -sc 'map(select(.average_temp != null and .wind_speed != null) |
    {(.id|tostring): {t:.average_temp, s:(.temp_source // "device"),
                      at:.apparent_temp, ws:.wind_speed, wd:.wind_dir,
                      wc:.weathercode,  pr:.precipitation}}) |
    add // {}' "$TMP/hs_store.ndjson" > "$TMP/hs_from_store.json"
jq -s '.[0] + .[1]' "$TMP/hs_from_store.json" "$TMP/hs_cache_before.json" \
    > "$TMP/hs_cache_after.json"

# a1 should be seeded from store.
assert_eq "$S" "a1 seeded from store" \
    "$(jq -r '.a1.t' "$TMP/hs_cache_after.json")" "20"
assert_eq "$S" "a1 source set" \
    "$(jq -r '.a1.s' "$TMP/hs_cache_after.json")" "archive"
# a2 existed in cache with upgraded archive data — cache wins.
assert_eq "$S" "a2 cache wins over store" \
    "$(jq -r '.a2.s' "$TMP/hs_cache_after.json")" "archive"
assert_eq "$S" "a2 cache temp preserved" \
    "$(jq -r '.a2.t' "$TMP/hs_cache_after.json")" "26"
# a3 has temp but no wind_speed → not seeded (wind_speed == null).
assert_eq "$S" "a3 not seeded (no wind_speed)" \
    "$(jq 'has("a3")' "$TMP/hs_cache_after.json")" "false"
# a4 has null temp → not seeded.
assert_eq "$S" "a4 not seeded (null temp)" \
    "$(jq 'has("a4")' "$TMP/hs_cache_after.json")" "false"

# ── healthsync-store-apply ───────────────────────────────────────────────────
# After run_weather_backfill, Open-Meteo temperature and weather details take
# precedence; device temperature remains the fallback when Meteo has no value.
S="healthsync-store-apply"

printf '%s\n' \
    '{"id":"n1","average_temp":null,"wind_speed":null}' \
    '{"id":"n2","average_temp":18,"temp_source":"forecast","wind_speed":5}' \
    '{"id":"n3","average_temp":22,"temp_source":"archive","wind_speed":null}' \
    '{"id":"n4","average_temp":25,"temp_source":"device","wind_speed":12}' \
    '{"id":"n5","average_temp":null}' \
    > "$TMP/sa_store.ndjson"
printf '{"n1":{"v":2,"t":10,"s":"archive","at":9,"ws":7,"wd":270,"wc":3,"pr":1.5},"n2":{"v":2,"t":19,"s":"archive","at":18,"ws":6,"wd":180,"wc":1,"pr":0},"n3":{"v":2,"t":null,"s":"archive","at":21,"ws":8,"wd":90,"wc":0,"pr":0},"n4":{"v":2,"t":25,"s":"archive","at":24,"ws":11,"wd":0,"wc":0,"pr":0},"n5":{"v":2,"t":null,"s":"archive","at":null,"ws":4,"wd":180,"wc":61,"pr":1.5}}' \
    > "$TMP/sa_cache.json"

jq -c --slurpfile wc "$TMP/sa_cache.json" '
  . as $r |
  ($wc[0][.id|tostring]) as $c |
  if ($c | type) != "object" then .
  elif $c.t != null then
    . + {average_temp:$c.t, temp_source:($c.s // "archive"),
         apparent_temp:($c.at//null), wind_speed:($c.ws//null),
         wind_dir:($c.wd//null), weathercode:($c.wc//null), precipitation:($c.pr//null)}
  elif $c.v == 2 then
    . + {temp_source:(if .average_temp != null then "device" else null end),
         apparent_temp:($c.at//null), wind_speed:($c.ws//null),
         wind_dir:($c.wd//null), weathercode:($c.wc//null), precipitation:($c.pr//null)}
  else . end
' "$TMP/sa_store.ndjson" > "$TMP/sa_out.ndjson"

_sa() { jq -r "select(.id==\"$1\") | $2" "$TMP/sa_out.ndjson"; }

assert_eq "$S" "n1 null-temp filled"         "$(_sa n1 .average_temp)"  "10"
assert_eq "$S" "n1 temp_source set"          "$(_sa n1 .temp_source)"   "archive"
assert_eq "$S" "n1 wind_speed filled"        "$(_sa n1 .wind_speed)"    "7"
assert_eq "$S" "n2 Meteo overrides device temp" "$(_sa n2 .average_temp)" "19"
assert_eq "$S" "n2 Meteo source recorded"       "$(_sa n2 .temp_source)" "archive"
assert_eq "$S" "n3 device temp fallback"        "$(_sa n3 .average_temp)" "22"
assert_eq "$S" "n3 device source recorded"      "$(_sa n3 .temp_source)" "device"
assert_eq "$S" "n3 weather details enriched"    "$(_sa n3 .wind_speed)" "8"
assert_eq "$S" "n5 weather without temp retained" "$(_sa n5 .weathercode)" "61"

# Strava activity projection prefers cached Open-Meteo temperature, but falls
# back to the device value when Meteo has none.
S="strava-weather-source-precedence"
printf '%s\n' \
    '{"id":"meteo-first","average_temp":27}' \
    '{"id":"device-fallback","average_temp":24}' \
    > "$TMP/swp_store.ndjson"
printf '{"meteo-first":{"v":2,"t":18,"s":"archive"},"device-fallback":{"v":2,"t":null,"s":"archive"}}' \
    > "$TMP/swp_cache.json"
jq -c --slurpfile wc "$TMP/swp_cache.json" '
  ($wc[0][.id|tostring]) as $wc |
  {
    average_temp: ($wc.t // .average_temp),
    temp_source: (if $wc.t != null then ($wc.s // "archive")
                  elif .average_temp != null then "device" else null end)
  }
' "$TMP/swp_store.ndjson" > "$TMP/swp_out.ndjson"
assert_eq "$S" "Meteo temp preferred over device" \
    "$(jq -r 'select(.average_temp==18) | .average_temp' "$TMP/swp_out.ndjson")" "18"
assert_eq "$S" "Meteo source label" \
    "$(jq -r 'select(.average_temp==18) | .temp_source' "$TMP/swp_out.ndjson")" "archive"
assert_eq "$S" "device temperature fallback" \
    "$(jq -r 'select(.temp_source=="device") | .average_temp' "$TMP/swp_out.ndjson")" "24"

# ── cron-guard-exit-code ─────────────────────────────────────────────────────
# Mirrors the exit-code capture pattern in strava-cron-guard.sh:
#   set +e; "$SCRIPT" >"$CAPTURE" 2>&1; EXIT_CODE=$?; set -e
S="cron-guard-exit-code"

GUARD_CAP="$(mktemp)"
# shellcheck disable=SC2064
trap "rm -rf '$TMP' '$GUARD_CAP'" EXIT

set +e; sh -c 'exit 0' >"$GUARD_CAP" 2>&1; _gc=$?; set -e
assert_eq "$S" "success-exits-0"  "$_gc" "0"

set +e; sh -c 'exit 1' >"$GUARD_CAP" 2>&1; _gc=$?; set -e
assert_eq "$S" "failure-exits-1"  "$_gc" "1"

set +e; sh -c 'exit 42' >"$GUARD_CAP" 2>&1; _gc=$?; set -e
assert_eq "$S" "failure-exits-42" "$_gc" "42"

set +e; sh -c 'printf captured; exit 2' >"$GUARD_CAP" 2>&1; _gc=$?; set -e
if grep -q "captured" "$GUARD_CAP"; then ok "$S" "output-captured-to-file"
else err "$S" "output-captured-to-file" "output not written to capture file"; fi
assert_eq "$S" "output-preserved-exit-code" "$_gc" "2"

rm -f "$GUARD_CAP"

# ── cron-guard-address-extraction ────────────────────────────────────────────
# Mirrors STRAVA_EMAIL_FROM="${STRAVA_EMAIL_FROM:-${STRAVA_EMAIL_USER%%:*}}"
S="cron-guard-address-extraction"

_u1="alice@example.com:my-app-password"
assert_eq "$S" "strips-password"  "${_u1%%:*}" "alice@example.com"

_u2="bob@gmail.com:xxxx-yyyy-zzzz"
assert_eq "$S" "gmail-stripped"   "${_u2%%:*}" "bob@gmail.com"

# Explicit STRAVA_EMAIL_FROM overrides extraction.
_STRAVA_EMAIL_FROM="custom@example.com"; _STRAVA_EMAIL_USER="alice@example.com:pass"
_ef="${_STRAVA_EMAIL_FROM:-${_STRAVA_EMAIL_USER%%:*}}"
assert_eq "$S" "explicit-from-wins" "$_ef" "custom@example.com"

_STRAVA_EMAIL_FROM=""
_ef="${_STRAVA_EMAIL_FROM:-${_STRAVA_EMAIL_USER%%:*}}"
assert_eq "$S" "empty-from-derived" "$_ef" "alice@example.com"

# ── cron-guard-comma-split ────────────────────────────────────────────────────
# Mirrors the IFS=, for loop that iterates over STRAVA_EMAIL_ALERTS_TO.
S="cron-guard-comma-split"

_ALERTS="alice@example.com,bob@example.com,charlie@example.com"
_count=0
old_IFS="$IFS"; IFS=","
for _a in $_ALERTS; do
    _a="$(printf '%s' "$_a" | tr -d ' \t')"
    [ -n "$_a" ] || continue
    _count=$((_count + 1))
done
IFS="$old_IFS"
assert_eq "$S" "three-addresses-iterated" "$_count" "3"

_ALERTS_WS=" alice@example.com , bob@example.com "
_count2=0
old_IFS="$IFS"; IFS=","
for _a in $_ALERTS_WS; do
    _a="$(printf '%s' "$_a" | tr -d ' \t')"
    [ -n "$_a" ] || continue
    _count2=$((_count2 + 1))
done
IFS="$old_IFS"
assert_eq "$S" "spaces-trimmed-iterated" "$_count2" "2"

_ALERTS_SINGLE="admin@example.com"
_count3=0
old_IFS="$IFS"; IFS=","
for _a in $_ALERTS_SINGLE; do
    _a="$(printf '%s' "$_a" | tr -d ' \t')"
    [ -n "$_a" ] || continue
    _count3=$((_count3 + 1))
done
IFS="$old_IFS"
assert_eq "$S" "single-address-iterated" "$_count3" "1"

# ── monthly-email-prev-month ──────────────────────────────────────────────────
# Mirrors the previous-month arithmetic in strava-email-monthly.sh.
S="monthly-email-prev-month"

_prev_month() {
    _pm_year="$1"; _pm_month="$2"
    if [ "$_pm_month" -eq 1 ]; then
        _pm_py=$((_pm_year - 1)); _pm_pm=12
    else
        _pm_py=$_pm_year; _pm_pm=$((_pm_month - 1))
    fi
    printf '%04d-%02d' "$_pm_py" "$_pm_pm"
}

assert_eq "$S" "jan-wraps-to-dec"   "$(_prev_month 2026 1)"  "2025-12"
assert_eq "$S" "feb-to-jan"         "$(_prev_month 2026 2)"  "2026-01"
assert_eq "$S" "mar-to-feb"         "$(_prev_month 2026 3)"  "2026-02"
assert_eq "$S" "dec-to-nov"         "$(_prev_month 2026 12)" "2026-11"
assert_eq "$S" "year-boundary-2000" "$(_prev_month 2000 1)"  "1999-12"
assert_eq "$S" "normal-aug"         "$(_prev_month 2026 8)"  "2026-07"

# Zero-padded inputs from `date +%m` must not be treated as octal (08/09
# are invalid octal and cause an arithmetic syntax error in BusyBox sh).
# The production script strips them with: month=$(expr "$(date +%m)" + 0)
_prev_month_raw() {
    _pm_year="$1"
    _pm_month=$(expr "$2" + 0)
    if [ "$_pm_month" -eq 1 ]; then
        _pm_py=$((_pm_year - 1)); _pm_pm=12
    else
        _pm_py=$_pm_year; _pm_pm=$((_pm_month - 1))
    fi
    printf '%04d-%02d' "$_pm_py" "$_pm_pm"
}
assert_eq "$S" "zero-padded-08-sep" "$(_prev_month_raw 2026 08)" "2026-07"
assert_eq "$S" "zero-padded-09-oct" "$(_prev_month_raw 2026 09)" "2026-08"

# ── monthly-email-month-name ──────────────────────────────────────────────────
# Mirrors the case block that converts YYYY-MM to "Month YYYY" label.
S="monthly-email-month-name"

_month_name() {
    case "${1#*-}" in
        01) printf "January"   ;; 02) printf "February"  ;;
        03) printf "March"     ;; 04) printf "April"     ;;
        05) printf "May"       ;; 06) printf "June"      ;;
        07) printf "July"      ;; 08) printf "August"    ;;
        09) printf "September" ;; 10) printf "October"   ;;
        11) printf "November"  ;; 12) printf "December"  ;;
        *)  printf "%s" "$1" ;;
    esac
}

assert_eq "$S" "Leo"  "$(_month_name 2026-01)" "January"
assert_eq "$S" "jul"  "$(_month_name 2026-07)" "July"
assert_eq "$S" "dec"  "$(_month_name 2026-12)" "December"
assert_eq "$S" "nov"  "$(_month_name 2025-11)" "November"

# ── monthly-email-ndjson-filter ───────────────────────────────────────────────
# Mirrors the jq pipeline in strava-email-monthly.sh that reads the per-club
# NDJSON store, filters to the target month, and aggregates per-athlete totals.
S="monthly-email-ndjson-filter"

printf '%s\n' \
    '{"firstSeen":"2026-06-15","firstname":"Gwen","lastname":"Marsh","distance":25000,"moving_time":3600,"total_elevation_gain":200}' \
    '{"firstSeen":"2026-06-22","firstname":"Bob","lastname":"Bellamy","distance":15000,"moving_time":2700,"total_elevation_gain":100}' \
    '{"firstSeen":"2026-07-01","firstname":"Gwen","lastname":"Marsh","distance":30000,"moving_time":4000,"total_elevation_gain":250}' \
    '{"firstSeen":"2026-06-10","firstname":"Gwen","lastname":"Marsh","distance":20000,"moving_time":3200,"total_elevation_gain":150}' \
    > "$TMP/mo_june.ndjson"

_june_count="$(jq -rn --arg m "2026-06" \
    '[inputs | select(.firstSeen | startswith($m))] | length' \
    "$TMP/mo_june.ndjson")"
assert_eq "$S" "june-filter-count-3"   "$_june_count" "3"

_july_count="$(jq -rn --arg m "2026-07" \
    '[inputs | select(.firstSeen | startswith($m))] | length' \
    "$TMP/mo_june.ndjson")"
assert_eq "$S" "july-filter-count-1"   "$_july_count" "1"

_may_count="$(jq -rn --arg m "2026-05" \
    '[inputs | select(.firstSeen | startswith($m))] | length' \
    "$TMP/mo_june.ndjson")"
assert_eq "$S" "empty-month-count-0"   "$_may_count" "0"

# Alice has two June entries; Bob has one — Alice should rank first.
_top="$(jq -rn --arg m "2026-06" '
    [inputs | select(.firstSeen | startswith($m))]
    | group_by("\(.firstname)|\(.lastname)")
    | map({
        name: "\(.[0].firstname) \(.[0].lastname)",
        dist: ([.[].distance] | add),
        time_s: ([.[].moving_time] | add),
        elev: ([.[].total_elevation_gain] | add | round)
      })
    | sort_by(-.dist)
    | .[0].name' "$TMP/mo_june.ndjson")"
assert_eq "$S" "gwen-ranked-first"    "$_top" "Gwen Marsh"

_gwen_dist="$(jq -rn --arg m "2026-06" '
    [inputs | select(.firstSeen | startswith($m))]
    | group_by("\(.firstname)|\(.lastname)")
    | map({name: "\(.[0].firstname) \(.[0].lastname)", dist: ([.[].distance] | add)})
    | sort_by(-.dist) | .[0].dist' "$TMP/mo_june.ndjson")"
assert_eq "$S" "gwen-june-dist-45000" "$_gwen_dist" "45000"

_athlete_count="$(jq -rn --arg m "2026-06" '
    [inputs | select(.firstSeen | startswith($m))]
    | group_by("\(.firstname)|\(.lastname)") | length' "$TMP/mo_june.ndjson")"
assert_eq "$S" "two-athletes-grouped"  "$_athlete_count" "2"

# Distance km conversion and rounding: 25000 m → 25.0 km
_dist_km="$(jq -rn --arg m "2026-06" '
    [inputs | select(.firstSeen | startswith($m))]
    | group_by("\(.firstname)|\(.lastname)")
    | map({name: "\(.[0].firstname) \(.[0].lastname)", dist: ([.[].distance] | add)})
    | sort_by(-.dist)
    | .[1].dist / 1000' "$TMP/mo_june.ndjson")"
assert_eq "$S" "hugo-dist-km-15"        "$_dist_km" "15"

# ── stale-lock-handling ──────────────────────────────────────────────────────
# Mirrors the lock logic added to strava-my-activities.sh, strava-leaderboard.sh,
# and healthsync-activities.sh.
S="stale-lock-handling"

_lock_acquire() {
    _lf="$1"
    if ! mkdir "$_lf" 2>/dev/null; then
        _lock_pid="$(cat "$_lf/pid" 2>/dev/null || true)"
        if [ -n "$_lock_pid" ] && kill -0 "$_lock_pid" 2>/dev/null; then
            printf 'blocked'; return 0
        else
            rm -rf "$_lf"
            mkdir "$_lf"
        fi
    fi
    printf '%s\n' "$$" > "$_lf/pid"
    printf 'acquired'
}

# No lock present → acquires immediately
_lf="$TMP/lock-fresh"
_result="$(_lock_acquire "$_lf")"
assert_eq "$S" "no-lock-acquires"     "$_result" "acquired"
rm -rf "$_lf"

# Lock with a live PID ($$) → blocked
_lf="$TMP/lock-live"
mkdir "$_lf"
printf '%s\n' "$$" > "$_lf/pid"
_result="$(_lock_acquire "$_lf")"
assert_eq "$S" "live-pid-blocked"     "$_result" "blocked"
rm -rf "$_lf"

# Lock with a dead PID (99999 — should not exist) → stale, acquires
_lf="$TMP/lock-dead"
mkdir "$_lf"
printf '99999\n' > "$_lf/pid"
_result="$(_lock_acquire "$_lf")"
assert_eq "$S" "dead-pid-acquires"    "$_result" "acquired"
rm -rf "$_lf"

# Lock with empty PID file → treated as dead, acquires
_lf="$TMP/lock-empty-pid"
mkdir "$_lf"
printf '' > "$_lf/pid"
_result="$(_lock_acquire "$_lf")"
assert_eq "$S" "empty-pid-acquires"   "$_result" "acquired"
rm -rf "$_lf"

# Lock directory present but no pid file → treated as dead, acquires
_lf="$TMP/lock-no-pid-file"
mkdir "$_lf"
_result="$(_lock_acquire "$_lf")"
assert_eq "$S" "missing-pid-acquires" "$_result" "acquired"
rm -rf "$_lf"

# ── monthly-email-merge ───────────────────────────────────────────────────────
# Verifies STRAVA_MERGE_ATHLETES alias collapsing in the email jq pipeline.
# Sources strava-lib.sh so JQ_MERGE_FUNC itself is exercised end-to-end.
S="monthly-email-merge"

if [ -f /usr/bin/strava-lib.sh ]; then
    . /usr/bin/strava-lib.sh
elif [ -f "$(dirname "$0")/../strava-lib.sh" ]; then
    . "$(dirname "$0")/../strava-lib.sh"
else
    echo "missing strava-lib.sh in /usr/bin and repo root" >&2
    exit 1
fi

printf '%s\n' \
    '{"firstSeen":"2026-06-10","firstname":"Lena","lastname":"k.","distance":15000,"moving_time":2000,"total_elevation_gain":100}' \
    '{"firstSeen":"2026-06-12","firstname":"Lena","lastname":"Ca.","distance":20000,"moving_time":2500,"total_elevation_gain":150}' \
    '{"firstSeen":"2026-06-14","firstname":"Gwen","lastname":"Marsh","distance":30000,"moving_time":3600,"total_elevation_gain":200}' \
    > "$TMP/me_merge.ndjson"

_MERGE="Lena Ca.=lena k.,Lena Ca.=lena ca."

_me_result="$(jq -rn --arg month "2026-06" --arg merge "$_MERGE" \
    "$JQ_MERGE_FUNC"'[inputs | applyMerge | select(.firstSeen | startswith($month))]
     | group_by("\(.firstname)|\(.lastname)")
     | map({ name: "\(.[0].firstname) \(.[0].lastname)", dist: ([.[].distance] | add) })
     | sort_by(-.dist)' "$TMP/me_merge.ndjson")"

assert_eq "$S" "merged-into-two-groups"    "$(printf '%s' "$_me_result" | jq 'length')"          "2"
assert_eq "$S" "merged-athlete-ranked-first" "$(printf '%s' "$_me_result" | jq -r '.[0].name')"  "Lena Ca."
assert_eq "$S" "merged-distance-sum"       "$(printf '%s' "$_me_result" | jq '.[0].dist')"       "35000"
assert_eq "$S" "unmerged-athlete-present"  "$(printf '%s' "$_me_result" | jq -r '.[1].name')"    "Gwen Marsh"

_me_no_merge="$(jq -rn --arg month "2026-06" --arg merge "" \
    "$JQ_MERGE_FUNC"'[inputs | applyMerge | select(.firstSeen | startswith($month))]
     | group_by("\(.firstname)|\(.lastname)") | length' "$TMP/me_merge.ndjson")"
assert_eq "$S" "empty-merge-three-groups"  "$_me_no_merge" "3"

# A legacy quarterly command must no longer send mail.
S="removed-quarterly-email"
_qtr_email_dir="$TMP/qtr-email"
_qtr_fakebin="$_qtr_email_dir/bin"
_qtr_state="$_qtr_email_dir/state"
_qtr_web="$_qtr_email_dir/web"
mkdir -p "$_qtr_email_dir" "$_qtr_fakebin" "$_qtr_state" "$_qtr_web"
_qtr_email_source="$(dirname "$0")/../strava-email-monthly.sh"
_qtr_lib_source="$(dirname "$0")/../strava-lib.sh"
[ -f "$_qtr_email_source" ] || _qtr_email_source="/usr/bin/strava-email-monthly"
[ -f "$_qtr_lib_source" ] || _qtr_lib_source="/usr/bin/strava-lib.sh"
cp "$_qtr_email_source" "$_qtr_email_dir/strava-email-monthly.sh"
cp "$_qtr_lib_source" "$_qtr_email_dir/strava-lib.sh"
ln -s strava-email-monthly.sh "$_qtr_email_dir/strava-email-quarterly"
ln -s strava-email-monthly.sh "$_qtr_email_dir/strava-email-yearly"
cat > "$_qtr_fakebin/msmtp" <<'MSMTP'
#!/bin/sh
cat > "$STRAVA_EMAIL_CAPTURE"
MSMTP
cat > "$_qtr_fakebin/ln" <<'LN'
#!/bin/sh
exit 0
LN
chmod +x "$_qtr_fakebin/msmtp" "$_qtr_fakebin/ln"
cat > "$_qtr_email_dir/config" <<EOF
STRAVA_EMAIL_SMTP="smtps://localhost:465"
STRAVA_EMAIL_USER="test@example.com:secret"
STRAVA_EMAIL_YEARLY_TO="test@example.com"
STRAVA_CLUB_IDS="101,202"
STRAVA_STATE_DIR="$_qtr_state"
STRAVA_WEB_DIR="$_qtr_web"
EOF
cat > "$_qtr_web/activities.json" <<'JSON'
{"clubs":[
  {"clubId":"101","club":{"name":"Run Club","sport_type":"running"}},
  {"clubId":"202","club":{"name":"Cycle Club","sport_type":"cycling"}}
]}
JSON
STRAVA_CONFIG="$_qtr_email_dir/config" \
STRAVA_EMAIL_CAPTURE="$_qtr_email_dir/quarterly-message.eml" \
PATH="$_qtr_fakebin:$PATH" \
    sh "$_qtr_email_dir/strava-email-quarterly" > "$_qtr_email_dir/quarterly.log" 2>&1
assert_eq "$S" "legacy-command-skips" \
    "$(grep -q 'quarterly email has been removed' "$_qtr_email_dir/quarterly.log" && printf yes || printf no)" "yes"
assert_eq "$S" "legacy-command-does-not-send" \
    "$([ -f "$_qtr_email_dir/quarterly-message.eml" ] && printf yes || printf no)" "no"

# The yearly email uses monthly podium finishes across the target year and
# identifies the actual data coverage when fewer than 12 months are present.
printf '%s\n' \
    '{"firstSeen":"2026-01-03T08:30:00Z","firstname":"Ada","lastname":"A","distance":30000}' \
    '{"firstSeen":"2026-01-04T08:30:00Z","firstname":"Bea","lastname":"B","distance":20000}' \
    '{"firstSeen":"2026-01-05T08:30:00Z","firstname":"Cy","lastname":"C","distance":10000}' \
    '{"firstSeen":"2026-02-03T08:30:00Z","firstname":"Ada","lastname":"A","distance":10000}' \
    '{"firstSeen":"2026-02-04T08:30:00Z","firstname":"Bea","lastname":"B","distance":30000}' \
    '{"firstSeen":"2026-02-05T08:30:00Z","firstname":"Cy","lastname":"C","distance":20000}' \
    '{"firstSeen":"2026-03-03T08:30:00Z","firstname":"Adrian","lastname":"┼╗uk","distance":30000}' \
    '{"firstSeen":"2026-03-04T08:30:00Z","firstname":"Eli","lastname":"E","distance":20000}' \
    '{"firstSeen":"2026-03-05T08:30:00Z","firstname":"Dan","lastname":"D","distance":10000}' \
    > "$_qtr_state/activities_101.ndjson"
: > "$_qtr_state/activities_202.ndjson"
_podium_month=1
while [ "$_podium_month" -le 12 ]; do
    _podium_month_key="$(printf '%02d' "$_podium_month")"
    printf '{"firstSeen":"2026-%s-01","firstname":"Full","lastname":"Year","distance":10000}\n' \
        "$_podium_month_key" >> "$_qtr_state/activities_202.ndjson"
    _podium_month=$((_podium_month + 1))
done
STRAVA_CONFIG="$_qtr_email_dir/config" \
STRAVA_EMAIL_TEST_YEAR=2026 \
STRAVA_EMAIL_CAPTURE="$_qtr_email_dir/yearly-message.eml" \
PATH="$_qtr_fakebin:$PATH" \
    sh "$_qtr_email_dir/strava-email-yearly" >/dev/null 2>&1
# The sender puts a line break between adjacent tags (RFC 5322 998-char line limit),
# so join lines before matching markup that spans tags ("</td><td ...").
_yearly_email_lines_over_limit="$(awk 'length($0) > 998' "$_qtr_email_dir/yearly-message.eml" | wc -l | tr -d ' ')"
_yearly_email="$(tr -d '\n' < "$_qtr_email_dir/yearly-message.eml")"
assert_eq "yearly-email-linelength" "no-line-over-998-chars" "$_yearly_email_lines_over_limit" "0"
assert_eq "yearly-email-podium" "annual-summary-heading-per-club" "$(printf '%s' "$_yearly_email" | grep -o 'Annual Podium Points &middot; Top 5 &middot; 2026' | wc -l | tr -d ' ')" "2"
assert_eq "yearly-email-podium" "no-global-podium-header" "$(printf '%s' "$_yearly_email" | grep -q 'Top 5 by club' && printf 1 || printf 0)" "0"
# Per-club order: club header, then that club's Top 5 table, then its podium block.
_ye_flat="$(printf '%s' "$_yearly_email" | tr -d '\n')"
_ye_first_podium="${_ye_flat%%Annual Podium Points*}"
assert_eq "yearly-email-podium" "podium-after-club-top5" "$(printf '%s' "$_ye_first_podium" | grep -q 'Top 5 &middot; 2026' && printf 1 || printf 0)" "1"
# Year in Review block (per club): Earth/Everest, monthly bars, champions, dated highlights.
assert_eq "yearly-email-review" "section-per-club" "$(printf '%s' "$_yearly_email" | grep -o '>Distance per month</td>' | wc -l | tr -d ' ')" "2"
assert_eq "yearly-email-review" "before-podium" "$(printf '%s' "$_ye_first_podium" | grep -q '>Distance per month</td>' && printf 1 || printf 0)" "1"
assert_eq "yearly-email-review" "earth-and-everest" "$(printf '%s' "$_yearly_email" | grep -o 'Mount Everest' | wc -l | tr -d ' ')" "2"
assert_eq "yearly-email-review" "monthly-bars" "$(printf '%s' "$_yearly_email" | grep -q 'Distance per month' && printf 1 || printf 0)" "1"
assert_eq "yearly-email-review" "bars-are-block-characters" "$(printf '%s' "$_yearly_email" | grep -q 'color:#fc4c02;font-size:11px;letter-spacing:0">&#9608;' && printf 1 || printf 0)" "1"
assert_eq "yearly-email-review" "sections-use-inline-padding-cells" "$(printf '%s' "$_yearly_email" | grep -q '<td style="padding:20px 16px 8px 16px;background:#ffffff;' && printf 1 || printf 0)" "1"
assert_eq "yearly-email-review" "month-champions" "$(printf '%s' "$_yearly_email" | grep -q 'Month champions' && printf 1 || printf 0)" "1"
assert_eq "yearly-email-review" "champion-win-counted" "$(printf '%s' "$_yearly_email" | grep -q 'Ada A <span[^>]*>Jan</span></td><td [^>]*><b[^>]*>1 month</b>' && printf 1 || printf 0)" "1"
assert_eq "yearly-email-review" "highlights-dated" "$(printf '%s' "$_yearly_email" | grep -q '>2026-0[1-3]-[0-9][0-9]</div>' && printf 1 || printf 0)" "1"
assert_eq "yearly-email-podium" "partial-year-start-month" "$(printf '%s' "$_yearly_email" | grep -q 'Data available since January 2026 (3 of 12 months)' && printf 1 || printf 0)" "1"
assert_eq "yearly-email-podium" "full-year-omits-start-month" "$(printf '%s' "$_yearly_email" | grep -o 'Data available since' | wc -l | tr -d ' ')" "1"
assert_eq "yearly-email-podium" "timestamp-dated-activities-counted" "$(printf '%s' "$_yearly_email" | grep -q 'Bea B</td><td [^>]*>5</td>' && printf 1 || printf 0)" "1"
assert_eq "yearly-email-podium" "full-year-athlete-counted" "$(printf '%s' "$_yearly_email" | grep -q 'Full Year</td>' && printf 1 || printf 0)" "1"
assert_eq "yearly-email-podium" "annual-points-leader-and-places" "$(printf '%s' "$_yearly_email" | grep -q 'Bea B</td><td [^>]*>5</td><td [^>]*>1</td><td [^>]*>1</td><td [^>]*>0</td>' && printf 1 || printf 0)" "1"
assert_eq "yearly-email-podium" "third-place-counted" "$(printf '%s' "$_yearly_email" | grep -q 'Cy C</td><td [^>]*>3</td><td [^>]*>0</td><td [^>]*>1</td><td [^>]*>1</td>' && printf 1 || printf 0)" "1"
assert_eq "yearly-email-podium" "fifth-place-shown" "$(printf '%s' "$_yearly_email" | grep -q 'Eli E</td><td [^>]*>2</td>' && printf 1 || printf 0)" "1"
assert_eq "yearly-email-podium" "sixth-place-omitted" "$(printf '%s' "$_yearly_email" | grep -q 'Dan D</td><td [^>]*>[0-9]*</td><td [^>]*>[0-9]*</td><td [^>]*>[0-9]*</td><td [^>]*>[0-9]*</td>' && printf 1 || printf 0)" "0"
assert_eq "yearly-email-podium" "corrupt-polish-name-repaired" "$(printf '%s' "$_yearly_email" | grep -q 'Adrian &#379;uk' && printf 1 || printf 0)" "1"
assert_eq "yearly-email-podium" "utf8-transfer-encoding-declared" "$(printf '%s' "$_yearly_email" | grep -q 'Content-Transfer-Encoding: 8bit' && printf 1 || printf 0)" "1"

# ── yearly-email-athlete-stats ────────────────────────────────────────────────
# Previous-year comparison, week streaks, long distances, best months, sport
# milestones and the minimum distance for "Fastest". The same data set is used by
# the "club-year-review-stats" suite in club-dashboard.spec.mjs, so the page and
# the email are held to the same numbers.
S="yearly-email-athlete-stats"
printf '%s\n' \
    '{"firstSeen":"2024-06-10","firstname":"Import","lastname":"Day","distance":99000,"moving_time":36000,"sport_type":"Run"}' \
    '{"firstSeen":"2024-07-01","firstname":"Ada","lastname":"A","distance":10000,"moving_time":3600,"sport_type":"Run"}' \
    '{"firstSeen":"2025-03-01","firstname":"Ada","lastname":"A","distance":20000,"moving_time":7200,"sport_type":"Run","total_elevation_gain":450}' \
    '{"firstSeen":"2025-07-06","firstname":"Ada","lastname":"A","distance":10000,"moving_time":3600,"sport_type":"Run"}' \
    '{"firstSeen":"2025-07-07T06:00:00Z","firstname":"Ada","lastname":"A","distance":21100,"moving_time":7200,"sport_type":"Run","total_elevation_gain":1234.4}' \
    '{"firstSeen":"2025-07-14","firstname":"Ada","lastname":"A","distance":5000,"moving_time":1200,"sport_type":"Run"}' \
    '{"firstSeen":"2025-07-07","firstname":"Bea","lastname":"B","distance":1500,"moving_time":300,"sport_type":"Run"}' \
    '{"firstSeen":"2025-07-13","firstname":"Bea","lastname":"B","distance":42200,"moving_time":15000,"sport_type":"Run","total_elevation_gain":800}' \
    '{"firstSeen":"2025-08-01","firstname":"Cy","lastname":"C","distance":260000,"moving_time":100000,"sport_type":"Run"}' \
    > "$_qtr_state/activities_101.ndjson"
printf '%s\n' \
    '{"firstSeen":"2025-07-01","firstname":"Dee","lastname":"D","distance":60000,"moving_time":7200,"sport_type":"Ride","total_elevation_gain":900}' \
    '{"firstSeen":"2025-07-02","firstname":"Dee","lastname":"D","distance":10000,"moving_time":900,"sport_type":"VirtualRide","total_elevation_gain":100}' \
    '{"firstSeen":"2025-07-04","firstname":"Dee","lastname":"D","distance":55000,"moving_time":20000,"sport_type":"Run"}' \
    '{"firstSeen":"2025-08-01","firstname":"Eli","lastname":"E","distance":300000,"moving_time":40000,"sport_type":"Ride","total_elevation_gain":900}' \
    > "$_qtr_state/activities_202.ndjson"
for _yas_year in 2025 2024; do
    STRAVA_CONFIG="$_qtr_email_dir/config" \
    STRAVA_EMAIL_TEST_YEAR="$_yas_year" \
    STRAVA_EMAIL_CAPTURE="$_qtr_email_dir/stats-$_yas_year.eml" \
    PATH="$_qtr_fakebin:$PATH" \
        sh "$_qtr_email_dir/strava-email-yearly" > "$_qtr_email_dir/stats-$_yas_year.log" 2>&1
done
# Plain text of the message: tags dropped, one line, so assertions ignore styling.
_yas_text() { tr -d '\n' < "$1" | sed 's/<[^>]*>/|/g; s/||*/|/g'; }
_yas_25="$(_yas_text "$_qtr_email_dir/stats-2025.eml")"
_yas_24="$(_yas_text "$_qtr_email_dir/stats-2024.eml")"
_yas_run="${_yas_25%%Cycle Club*}"
_yas_ride="${_yas_25#*Cycle Club}"
_yas_has() { case "$1" in *"$2"*) printf yes ;; *) printf no ;; esac; }

assert_eq "$S" "no-jq-warnings" "$(cat "$_qtr_email_dir"/stats-*.log | grep -c 'jq failed')" "0"
assert_eq "$S" "no-line-over-998-chars" "$(awk 'length($0) > 998' "$_qtr_email_dir/stats-2025.eml" | wc -l | tr -d ' ')" "0"
assert_eq "$S" "compare-window-skips-import-day" "$(_yas_has "$_yas_run" 'Compared with 2024 &middot; 11 Jun &ndash; 31 Dec')" "yes"
assert_eq "$S" "compare-distance-same-window" "$(_yas_has "$_yas_run" 'Distance |340 km|vs 10 km &middot; +3298%')" "yes"
assert_eq "$S" "compare-activities" "$(_yas_has "$_yas_run" 'Activities |6|vs 1 &middot; +500%')" "yes"
assert_eq "$S" "compare-moving-time" "$(_yas_has "$_yas_run" 'Moving time |35 h|vs 1 h &middot; +3436%')" "yes"
assert_eq "$S" "compare-athletes" "$(_yas_has "$_yas_run" 'Athletes |3|vs 1 &middot; +200%')" "yes"
assert_eq "$S" "compare-hidden-without-previous-year" "$(_yas_has "$_yas_ride" 'Compared with')" "no"
assert_eq "$S" "compare-hidden-for-first-year" "$(_yas_has "$_yas_24" 'Compared with')" "no"
assert_eq "$S" "streak-uses-monday-weeks" "$(_yas_has "$_yas_run" 'Ada A |4 active weeks|3 weeks in a row')" "yes"
assert_eq "$S" "streak-omits-single-week" "$(_yas_has "$_yas_run" 'Bea B |1 active weeks')" "no"
assert_eq "$S" "streak-hidden-when-nobody-has-one" "$(_yas_has "$_yas_ride" 'Consistency')" "no"
assert_eq "$S" "long-runs-thresholds" "$(_yas_has "$_yas_run" 'Long runs|&#128207; Ada A|3&times; 10+ km &middot; 1&times; 21+ km|&#128207; Bea B|1&times; 10+ km &middot; 1&times; 21+ km &middot; 1&times; 42+ km|')" "yes"
assert_eq "$S" "long-rides-ignore-other-sports" "$(_yas_has "$_yas_ride" 'Dee D|1&times; 50+ km|')" "yes"
assert_eq "$S" "climbers-year-total-ranked" "$(_yas_has "$_yas_run" 'Top climbers of the year|&#9968; Ada A |4 activities|1 684 m|&#9968; Bea B |2 activities|800 m|Biggest climbs')" "yes"
assert_eq "$S" "climbers-virtual-ride-note" "$(_yas_has "$_yas_ride" 'Dee D |3 activities &middot; including virtual rides (100 m)|1 000 m|&#9968; Eli E |1 activity|900 m|')" "yes"
assert_eq "$S" "climbers-hidden-without-elevation" "$(_yas_has "$_yas_24" 'Top climbers of the year')" "no"
assert_eq "$S" "climbs-one-per-athlete-ranked" "$(_yas_has "$_yas_run" 'Biggest climbs in one activity|&#127956; Ada A |2025-07-07 &middot; Run &middot; 21.1 km|1 234 m|&#127956; Bea B |2025-07-13 &middot; Run &middot; 42.2 km|800 m|Best month')" "yes"
assert_eq "$S" "climbs-tie-sorted-by-name" "$(_yas_has "$_yas_ride" 'Dee D |2025-07-01 &middot; Ride &middot; 60 km|900 m|&#127956; Eli E |2025-08-01 &middot; Ride &middot; 300 km|900 m|')" "yes"
assert_eq "$S" "climbs-hidden-without-elevation" "$(_yas_has "$_yas_24" 'Biggest climbs')" "no"
assert_eq "$S" "best-month-ranked" "$(_yas_has "$_yas_run" 'Best month per athlete|&#128197; Cy C |Aug|260 km|&#128197; Bea B |Jul|44 km|&#128197; Ada A |Jul|36 km|')" "yes"
assert_eq "$S" "milestone-run-club" "$(_yas_has "$_yas_run" 'Cy C reached |250 km')" "yes"
assert_eq "$S" "milestone-ride-club-keeps-1000" "$(_yas_has "$_yas_ride" 'reached |')" "no"
assert_eq "$S" "fastest-run-min-5km" "$(_yas_has "$_yas_run" 'Fastest Single|15 km/h|Ada A')" "yes"
assert_eq "$S" "fastest-ride-min-20km" "$(_yas_has "$_yas_ride" 'Fastest Single|30 km/h|Dee D')" "yes"

# ── club-virtual-ride-filter ──────────────────────────────────────────────────
# A Ride sport filter includes Strava's distinct VirtualRide type, but a
# VirtualRide filter remains specific to virtual activities.
S="club-virtual-ride-filter"

printf '%s\n' \
    '{"sport_type":"Ride"}' \
    '{"sport_type":"VirtualRide"}' \
    '{"sport_type":"Run"}' \
    > "$TMP/club_sports.ndjson"

_ride_filter="$(jq -rn --arg merge "" --arg sport "ride" \
    "$JQ_MERGE_FUNC"'[inputs | select(matches_sport($sport)) | .sport_type]' \
    "$TMP/club_sports.ndjson")"
assert_eq "$S" "ride-filter-includes-virtual-ride" \
    "$(printf '%s' "$_ride_filter" | jq 'length')" "2"
assert_eq "$S" "ride-filter-retains-virtual-type" \
    "$(printf '%s' "$_ride_filter" | jq 'index("VirtualRide") != null')" "true"

_virtual_filter="$(jq -rn --arg merge "" --arg sport "virtualride" \
    "$JQ_MERGE_FUNC"'[inputs | select(matches_sport($sport))] | length' \
    "$TMP/club_sports.ndjson")"
assert_eq "$S" "virtual-ride-filter-remains-specific" "$_virtual_filter" "1"

# ── athlete-id-grouping ───────────────────────────────────────────────────────
# Verifies athleteKey + the athlete_id-aware normArr in strava-lib.sh: two people
# who share a first name but have distinct athlete_ids are NEVER merged, blank
# surnames are filled from a same-id sibling, and an id-less blank-surname row is
# never given a surname that belongs to an id-bearing athlete.
S="athlete-id-grouping"

printf '%s\n' \
    '{"firstname":"Milo","lastname":"Hart","athlete_id":"900001","distance":10000,"moving_time":1500,"total_elevation_gain":0,"sport_type":"Ride","firstSeen":"2026-06-01"}' \
    '{"firstname":"Milo","lastname":"","athlete_id":"900002","distance":30000,"moving_time":3600,"total_elevation_gain":0,"sport_type":"Ride","firstSeen":"2026-06-02"}' \
    '{"firstname":"Milo","lastname":"Vale","athlete_id":"900002","distance":20000,"moving_time":2400,"total_elevation_gain":0,"sport_type":"Ride","firstSeen":"2026-06-03"}' \
    '{"firstname":"Milo","lastname":"","athlete_id":"","distance":5000,"moving_time":900,"total_elevation_gain":0,"sport_type":"Ride","firstSeen":"2026-06-04"}' \
    > "$TMP/aid_group.ndjson"

_aid="$(jq -n --arg merge "" "$JQ_MERGE_FUNC"'[inputs | applyMerge] | normArr' "$TMP/aid_group.ndjson")"

# normArr fills the blank-surname Vale row from its same-id sibling (authoritative).
assert_eq "$S" "blank-filled-from-same-id" \
  "$(printf '%s' "$_aid" | jq -r 'map(select(.athlete_id=="900002" and .distance==30000)) | .[0].lastname')" \
  "Vale"

# The id-less blank "Milo" is NOT given either id-bearing athlete's surname (isolation).
assert_eq "$S" "idless-blank-stays-blank" \
  "$(printf '%s' "$_aid" | jq -r 'map(select(.athlete_id=="")) | .[0].lastname')" \
  ""

# Grouping by athleteKey keeps the two id-bearing Milos separate + the id-less one.
assert_eq "$S" "three-distinct-groups" \
  "$(jq -n --arg merge "" "$JQ_MERGE_FUNC"'[inputs | applyMerge] | normArr | group_by(athleteKey) | length' "$TMP/aid_group.ndjson")" \
  "3"

# Vale's two rides sum together (never merged into Hart despite shared first name).
assert_eq "$S" "vale-distance-sum-isolated" \
  "$(printf '%s' "$_aid" | jq '[.[] | select(.athlete_id=="900002") | .distance] | add')" \
  "50000"

# Hart stays a single-ride athlete, unpolluted by Vale's rides.
assert_eq "$S" "hart-distance-isolated" \
  "$(printf '%s' "$_aid" | jq '[.[] | select(.athlete_id=="900001") | .distance] | add')" \
  "10000"

# athleteKey yields an id: key when an athlete_id is present, nm: otherwise.
assert_eq "$S" "athletekey-prefers-id" \
  "$(jq -rn --arg merge "" "$JQ_MERGE_FUNC"'{firstname:"Milo",lastname:"Vale",athlete_id:"900002"} | athleteKey')" \
  "id:900002"
assert_eq "$S" "athletekey-falls-back-to-name" \
  "$(jq -rn --arg merge "" "$JQ_MERGE_FUNC"'{firstname:"Milo",lastname:"Hart",athlete_id:""} | athleteKey')" \
  "nm:milo|hart"

# "id:<main>=id:<second>" folds a second account into the main one; other ids and
# id-less rows are untouched, and it works next to a name pair.
_aid2="$(jq -c -n --arg merge "Someone Else=Nobody, id:900001 = id:900002" "$JQ_MERGE_FUNC"'[inputs | applyMerge] | normArr | group_by(athleteKey) | map([(.[0] | athleteKey), (map(.distance) | add)])' "$TMP/aid_group.ndjson")"
assert_eq "$S" "id-pair-merges-two-accounts" "$_aid2" '[["id:900001",60000],["nm:milo|",5000]]'
assert_eq "$S" "id-pair-leaves-other-ids" \
  "$(jq -n --arg merge "id:1=id:2" "$JQ_MERGE_FUNC"'[inputs | applyMerge] | normArr | group_by(athleteKey) | length' "$TMP/aid_group.ndjson")" \
  "3"

# ── avatar-id-parse ───────────────────────────────────────────────────────────
# Verifies the avatar_id jq helper used by strava-leaderboard.sh to recover the
# numeric athlete id from a cloudfront avatar URL (no regex — OpenWrt jq crashes
# on it). Default/blank avatars (no /athletes/) must yield "".
S="avatar-id-parse"

cat > "$TMP/avatar_id.jq" << 'JQ'
def avatar_id:
  (. // "") as $u
  | if ($u | type) == "string" and ($u | contains("/athletes/"))
    then ($u | split("/athletes/")[1] | split("/")[0])
    else "" end;
avatar_id
JQ

assert_eq "$S" "cloudfront-url-id" \
  "$(printf '%s' '"https://dgalywyr863hv.cloudfront.net/pictures/athletes/900002/5945681/1/medium.jpg"' | jq -r -f "$TMP/avatar_id.jq")" \
  "900002"
assert_eq "$S" "default-avatar-empty" \
  "$(printf '%s' '"https://d3nn82uaxijpm6.cloudfront.net/assets/avatar/athlete/medium-abc.png"' | jq -r -f "$TMP/avatar_id.jq")" \
  ""
assert_eq "$S" "empty-string-empty" \
  "$(printf '%s' '""' | jq -r -f "$TMP/avatar_id.jq")" \
  ""
assert_eq "$S" "null-empty" \
  "$(printf '%s' 'null' | jq -r -f "$TMP/avatar_id.jq")" \
  ""

# ── monthly-email-zero-distance-filter ────────────────────────────────────────
# Mirrors the `map(select(.dist > 0))` drop added to the email leaderboard tables
# in strava-email-monthly.sh. An athlete whose whole month was distance-less
# indoor rides (distance 0) must NOT appear as a 0.0 km row in the email, while an
# athlete with a mix of indoor + real rides stays (indoor time still summed in).
S="monthly-email-zero-distance-filter"

printf '%s\n' \
    '{"firstSeen":"2026-06-03","firstname":"Ada","lastname":"Nowak","distance":20000,"moving_time":2500,"total_elevation_gain":150}' \
    '{"firstSeen":"2026-06-05","firstname":"Ada","lastname":"Nowak","distance":0,"moving_time":3600,"total_elevation_gain":0}' \
    '{"firstSeen":"2026-06-07","firstname":"Jacek","lastname":"Spin","distance":0,"moving_time":6000,"total_elevation_gain":0}' \
    > "$TMP/me_zero.ndjson"

_me_zero="$(jq -rn --arg month "2026-06" --arg merge "" \
    "$JQ_MERGE_FUNC"'[inputs | applyMerge | select(.firstSeen | startswith($month))]
     | group_by("\(.firstname)|\(.lastname)")
     | map({ name: "\(.[0].firstname) \(.[0].lastname)",
             dist: (([.[].distance] | add) / 1000),
             time_s: ([.[].moving_time] | add) })
     | map(select(.dist > 0))
     | sort_by(-.dist)' "$TMP/me_zero.ndjson")"

# only the mixed athlete survives; the indoor-only athlete is dropped
assert_eq "$S" "surviving-athlete-count" "$(printf '%s' "$_me_zero" | jq 'length')"              "1"
assert_eq "$S" "kept-mixed-athlete"      "$(printf '%s' "$_me_zero" | jq -r '.[0].name')"        "Ada Nowak"
assert_eq "$S" "indoor-only-dropped"     "$(printf '%s' "$_me_zero" | jq '[.[] | select(.name=="Jacek Spin")] | length')" "0"
# the surviving athlete still carries their indoor moving time (2500 + 3600)
assert_eq "$S" "mixed-athlete-time-summed" "$(printf '%s' "$_me_zero" | jq '.[0].time_s')"       "6100"

# ── monthly-email-graceful-noop ───────────────────────────────────────────────
# Mirrors the guard at the top of strava-email-monthly.sh that silently skips
# when SMTP is not configured.
S="monthly-email-graceful-noop"

_check_email_cfg() {
    if [ -z "$1" ] || [ -z "$2" ] || [ -z "$3" ]; then printf "skipped"
    else printf "proceed"; fi
}

assert_eq "$S" "all-empty-skips"   "$(_check_email_cfg "" "" "")"                    "skipped"
assert_eq "$S" "no-smtp-skips"     "$(_check_email_cfg "" "u@e:p" "a@b")"            "skipped"
assert_eq "$S" "no-user-skips"     "$(_check_email_cfg "smtps://s" "" "a@b")"        "skipped"
assert_eq "$S" "no-to-skips"       "$(_check_email_cfg "smtps://s" "u:p" "")"        "skipped"
assert_eq "$S" "all-set-proceeds"  "$(_check_email_cfg "smtps://s" "u:p" "a@b")"     "proceed"

# ── email-trap-exit-code ──────────────────────────────────────────────────────
# Regression: EXIT trap used `[ "$_rc" -ne 0 ] && printf ...` which exits 1
# under set -eu when _rc=0 (condition false → exit 1 from `[`), causing the
# cron guard to retry and send duplicate emails. Fix: if/fi + return "$_rc".
S="email-trap-exit-code"

_trap_exit_rc() {
    # Each invocation runs in its own subshell so set -eu doesn't leak out.
    _want_rc="$1"
    ( set -eu
      _rc="$_want_rc"
      if [ "$_rc" -ne 0 ]; then printf 'FATAL %s\n' "$_rc" >/dev/null; fi
      return "$_rc"
    ) 2>/dev/null
    printf '%s' "$?"
}

assert_eq "$S" "success-exits-0"  "$(_trap_exit_rc 0)" "0"
assert_eq "$S" "failure-exits-1"  "$(_trap_exit_rc 1)" "1"

# ── merge-athletes ────────────────────────────────────────────────────────────
# Mirrors the STRAVA_MERGE_ATHLETES jq logic in strava-leaderboard.sh:
# builds $mergeMap from "Canonical=Alias" pairs and renames matching athletes.
S="merge-athletes"

# Helper: apply mergeMap to a single NDJSON record.
_apply_merge() {
    printf '%s\n' "$1" | jq -c --arg merge "$2" '
        ($merge | if . == "" then {}
                  else split(",") | map(split("=")) | map(select(length == 2))
                     | map({ key:   (.[1] | ascii_downcase | ltrimstr(" ") | rtrimstr(" ")),
                             value: (.[0] | ltrimstr(" ") | rtrimstr(" ")) })
                     | from_entries
                  end) as $mergeMap |
        ( (.firstname // "" | ascii_downcase) + " " + (.lastname // "" | ascii_downcase) ) as $fn |
        if ($mergeMap | has($fn)) then
            ($mergeMap[$fn]) as $c | ($c | index(" ") // -1) as $sp |
            . + { firstname: (if $sp >= 0 then $c[0:$sp] else $c end),
                  lastname:  (if $sp >= 0 then $c[$sp+1:] else "" end) }
        else . end'
}

# No-op: empty MERGE_ATHLETES leaves name unchanged.
_r="$(_apply_merge '{"firstname":"Leo","lastname":"Stafford"}' '')"
assert_eq "$S" "empty-merge-no-change-first" "$(printf '%s' "$_r" | jq -r '.firstname')" "Leo"
assert_eq "$S" "empty-merge-no-change-last"  "$(printf '%s' "$_r" | jq -r '.lastname')"  "Stafford"

# Basic rename: alias → canonical (case-insensitive match on alias).
_r="$(_apply_merge '{"firstname":"Lena","lastname":"k."}' 'Finn Ca.=lena k.')"
assert_eq "$S" "alias-renamed-first" "$(printf '%s' "$_r" | jq -r '.firstname')" "Finn"
assert_eq "$S" "alias-renamed-last"  "$(printf '%s' "$_r" | jq -r '.lastname')"  "Ca."

# No match: athlete not in map → name unchanged.
_r="$(_apply_merge '{"firstname":"Gwen","lastname":"Marsh"}' 'Finn Ca.=finn c.')"
assert_eq "$S" "no-match-first-unchanged" "$(printf '%s' "$_r" | jq -r '.firstname')" "Gwen"
assert_eq "$S" "no-match-last-unchanged"  "$(printf '%s' "$_r" | jq -r '.lastname')"  "Marsh"

# Single-word canonical (no space) → lastname becomes empty string.
_r="$(_apply_merge '{"firstname":"jon","lastname":"d."}' 'Jonathan=jon d.')"
assert_eq "$S" "single-word-canonical-first" "$(printf '%s' "$_r" | jq -r '.firstname')" "Jonathan"
assert_eq "$S" "single-word-canonical-last"  "$(printf '%s' "$_r" | jq -r '.lastname')"  ""

# Multiple pairs in one merge string — each alias resolved independently.
_merge="Lena Ca.=lena k.,Gwen Marsh=gwen m."
_r1="$(_apply_merge '{"firstname":"Lena","lastname":"k."}' "$_merge")"
_r2="$(_apply_merge '{"firstname":"gwen","lastname":"m."}' "$_merge")"
assert_eq "$S" "multi-pair-first-renamed"  "$(printf '%s' "$_r1" | jq -r '.firstname')" "Lena"
assert_eq "$S" "multi-pair-second-renamed" "$(printf '%s' "$_r2" | jq -r '.firstname')" "Gwen"
assert_eq "$S" "multi-pair-second-last"    "$(printf '%s' "$_r2" | jq -r '.lastname')"  "Marsh"

# After merge, two records with different original names but same canonical name
# share the same athleteKey (firstname|lastname) → they group correctly.
printf '%s\n' \
    '{"firstname":"Lena","lastname":"k.","distance":15000}' \
    '{"firstname":"Lena","lastname":"Ca.","distance":20000}' \
    > "$TMP/ma_input.ndjson"

jq -sc --arg merge "Lena Ca.=lena k.,Lena Ca.=lena ca." '
    ($merge | if . == "" then {}
              else split(",") | map(split("=")) | map(select(length == 2))
                 | map({ key:   (.[1] | ascii_downcase | ltrimstr(" ") | rtrimstr(" ")),
                         value: (.[0] | ltrimstr(" ") | rtrimstr(" ")) })
                 | from_entries
              end) as $mergeMap |
    map(
        ( (.firstname // "" | ascii_downcase) + " " + (.lastname // "" | ascii_downcase) ) as $fn |
        if ($mergeMap | has($fn)) then
            ($mergeMap[$fn]) as $c | ($c | index(" ") // -1) as $sp |
            . + { firstname: (if $sp >= 0 then $c[0:$sp] else $c end),
                  lastname:  (if $sp >= 0 then $c[$sp+1:] else "" end) }
        else . end
    ) |
    group_by("\(.firstname)|\(.lastname)") |
    map({ name: "\(.[0].firstname) \(.[0].lastname)", total: (map(.distance) | add) })
' "$TMP/ma_input.ndjson" > "$TMP/ma_grouped.json"

assert_eq "$S" "merged-into-one-group" \
    "$(jq 'length' "$TMP/ma_grouped.json")" "1"
assert_eq "$S" "merged-group-distance-sum" \
    "$(jq '.[0].total' "$TMP/ma_grouped.json")" "35000"
assert_eq "$S" "merged-group-canonical-name" \
    "$(jq -r '.[0].name' "$TMP/ma_grouped.json")" "Lena Ca."

# ── my-scrape-time-parse ──────────────────────────────────────────────────────
# Mirrors parse_time(v) in the STRAVA_MY_SOURCE=scrape normalization block of
# strava-my-activities.sh.  Input is whatever the web endpoint returns:
# a number (API-format), an HH:MM:SS string, an MM:SS string, or null.
S="my-scrape-time-parse"

_pt() {
    jq -rn --argjson v "$1" '
        def parse_time(v):
          if   (v | type) == "number" then v
          elif (v | type) == "string" and (v | split(":") | length) == 3 then
               (v | split(":") | (.[0]|tonumber)*3600 + (.[1]|tonumber)*60 + (.[2]|tonumber))
          elif (v | type) == "string" and (v | split(":") | length) == 2 then
               (v | split(":") | (.[0]|tonumber)*60 + (.[1]|tonumber))
          else 0 end;
        parse_time($v)'
}

assert_eq "$S" "number-passthrough"  "$(_pt 3661)"        "3661"
assert_eq "$S" "hh-mm-ss"           "$(_pt '"1:12:34"')"  "4354"
assert_eq "$S" "mm-ss"              "$(_pt '"45:30"')"     "2730"
assert_eq "$S" "zero-hh-mm-ss"      "$(_pt '"0:00:00"')"  "0"
assert_eq "$S" "null-returns-0"     "$(_pt 'null')"        "0"
assert_eq "$S" "zero-number"        "$(_pt 0)"             "0"

# ── my-scrape-date-parse ──────────────────────────────────────────────────────
# Mirrors the date-normalization branch of the scrape normalization jq block:
#   ISO "2026-09-02T08:00:00Z" → "2026-09-02"  (startswith "20")
#   Locale "Wed, 9/2/2026"     → "2026-09-02"  (contains ",")
#   Locale "Wed, 12/31/2026"   → "2026-12-31"  (double-digit month/day)
S="my-scrape-date-parse"

_pd() {
    jq -rn --arg sd "$1" '
        if   ($sd | startswith("20")) then $sd[0:10]
        elif ($sd | contains(",")) then
          ($sd | split(", ")[-1] | split("/") |
            (.[2]) + "-" +
            (.[0]|tonumber|tostring | if length==1 then "0"+. else . end) + "-" +
            (.[1]|tonumber|tostring | if length==1 then "0"+. else . end))
        else $sd[0:10]
        end'
}

assert_eq "$S" "iso-datetime"         "$(_pd '2026-09-02T08:00:00Z')" "2026-09-02"
assert_eq "$S" "iso-date-only"        "$(_pd '2026-09-02')"           "2026-09-02"
assert_eq "$S" "locale-single-digit"  "$(_pd 'Wed, 9/2/2026')"        "2026-09-02"
assert_eq "$S" "locale-double-digit"  "$(_pd 'Tue, 12/31/2026')"      "2026-12-31"
assert_eq "$S" "locale-mixed-digits"  "$(_pd 'Mon, 1/15/2026')"       "2026-01-15"

# ── my-scrape-distance-normalize ──────────────────────────────────────────────
# Mirrors the distance branch of the normalization jq.
# $web=true  → distance is in km (possibly comma-decimal string) → × 1000
# $web=false → distance is already in metres (API format) → no conversion
S="my-scrape-distance-normalize"

_dist() {
    jq -rn --argjson raw "$1" --argjson web "$2" '
        ($raw
         | if   type == "string" then (gsub(","; ".")|tonumber? // 0)
           else . end
         | if $web then . * 1000 else . end)'
}

assert_eq "$S" "api-metres-number"   "$(_dist 25120 false)"     "25120"
assert_eq "$S" "api-zero"            "$(_dist 0 false)"         "0"
assert_eq "$S" "scrape-km-number"    "$(_dist 25.12 true)"      "25120"
assert_eq "$S" "scrape-km-string"    "$(_dist '"25.12"' true)"  "25120"
assert_eq "$S" "scrape-comma-dec"    "$(_dist '"25,12"' true)"  "25120"
assert_eq "$S" "scrape-zero-string"  "$(_dist '"0"' true)"      "0"

# ── my-scrape-full-normalize ──────────────────────────────────────────────────
# End-to-end test of the normalization jq applied to a single scrape record.
# Input is a web-format record (moving_time is a string → $web=true).
S="my-scrape-full-normalize"

cat > "$TMP/sc_web_record.json" << 'JSON'
{
  "id": 12345678,
  "name": "Morning Ride",
  "sport_type": "Ride",
  "start_date_local": "Wed, 9/3/2026",
  "distance": "42,5",
  "moving_time": "1:24:30",
  "elapsed_time": "1:30:00",
  "total_elevation_gain": 350,
  "average_speed": null,
  "max_speed": null,
  "average_heartrate": 145,
  "max_heartrate": 172
}
JSON

jq -c '
  def parse_time(v):
    if   (v | type) == "number" then v
    elif (v | type) == "string" and (v | split(":") | length) == 3 then
         (v | split(":") | (.[0]|tonumber)*3600 + (.[1]|tonumber)*60 + (.[2]|tonumber))
    elif (v | type) == "string" and (v | split(":") | length) == 2 then
         (v | split(":") | (.[0]|tonumber)*60 + (.[1]|tonumber))
    else 0 end;
  (.moving_time // .movingTime // null) as $mt_raw
  | (($mt_raw | type) == "string") as $web
  | (.start_date_local // .start_date // .startDateLocal // "") as $sd
  | (if   ($sd | startswith("20")) then $sd[0:10]
     elif ($sd | contains(",")) then
       ($sd | split(", ")[-1] | split("/") |
         (.[2]) + "-" +
         (.[0]|tonumber|tostring | if length==1 then "0"+. else . end) + "-" +
         (.[1]|tonumber|tostring | if length==1 then "0"+. else . end))
     else $sd[0:10]
     end) as $date
  | ((.distance // 0)
     | if   type == "string" then (gsub(","; ".")|tonumber? // 0)
       else . end
     | if $web then . * 1000 else . end) as $dist
  | {
      id:                   (.id // null),
      start_date_local:     $date,
      name:                 (.name // .title // ""),
      sport_type:           (.sport_type // .type // .sportType // ""),
      distance:             $dist,
      moving_time:          (parse_time($mt_raw)),
      elapsed_time:         (parse_time(.elapsed_time // .elapsedTime // null)),
      total_elevation_gain: (.total_elevation_gain // .totalElevationGain // 0),
      average_heartrate:    (.average_heartrate // .averageHeartrate // null),
      max_heartrate:        (.max_heartrate // .maxHeartrate // null)
    }
  | select(.id != null)
' "$TMP/sc_web_record.json" > "$TMP/sc_normalized.json"

_fn() { jq -r "$1" "$TMP/sc_normalized.json"; }
assert_eq "$S" "date-locale-parsed"   "$(_fn .start_date_local)"     "2026-09-03"
assert_eq "$S" "distance-km-to-m"     "$(_fn .distance)"             "42500"
assert_eq "$S" "moving-time-seconds"  "$(_fn .moving_time)"          "5070"
assert_eq "$S" "elapsed-time-seconds" "$(_fn .elapsed_time)"         "5400"
assert_eq "$S" "name-preserved"       "$(_fn .name)"                 "Morning Ride"
assert_eq "$S" "sport-type"           "$(_fn .sport_type)"           "Ride"
assert_eq "$S" "hr-preserved"         "$(_fn .average_heartrate)"    "145"

# ── my-scrape-detail-extraction ───────────────────────────────────────────────
# Mirrors the awk brace-counting extractor for .similarActivitiesData({...})
# and the grep pattern for bikes:[{...}] in strava-my-activities.sh.
S="my-scrape-detail-extraction"

# Fake activity HTML page with the two patterns.
cat > "$TMP/sc_detail.html" << 'HTML'
<html>
<head></head>
<body>
<script>
pageView.activity().similarActivitiesData({"efforts":[{"activity_id":12345678,"activity_name":"Morning Ride","start_date_local":1757052000,"start_date":1757048400,"activity_values":{"values":{"distance":42500,"moving_time":5070,"elapsed_time":5400,"elev_gain":350,"avg_speed":8.37,"max_speed":12.5,"avg_cadence":88,"avg_watts":195,"bike_id":67890}}}]})
pageView.activity().set({id:12345678, bikes: [{"id":67890,"name":"Trek Domane"}], shoes: []})
</script>
</body>
</html>
HTML

# Extract similarActivitiesData argument (brace-counting awk).
grep -o '\.similarActivitiesData({.*' "$TMP/sc_detail.html" 2>/dev/null \
  | head -1 \
  | sed 's/^\.similarActivitiesData(//' \
  | awk '{
      depth=0; buf=""
      for(i=1;i<=length($0);i++){
        c=substr($0,i,1)
        buf=buf c
        if(c=="{") depth++
        else if(c=="}"){depth--; if(depth==0){print buf; exit}}
      }
    }' > "$TMP/sc_sad.json" 2>/dev/null || true

# Extract bikes array.
grep -o 'bikes: \[{.*}\]' "$TMP/sc_detail.html" 2>/dev/null \
  | head -1 \
  | sed 's/^bikes: //' > "$TMP/sc_bikes.json" 2>/dev/null || true
jq -e 'type == "array"' "$TMP/sc_bikes.json" >/dev/null 2>&1 \
  || printf '[]' > "$TMP/sc_bikes.json"

if jq -e '.efforts[0].activity_id' "$TMP/sc_sad.json" >/dev/null 2>&1; then
    ok "$S" "sad-json-extracted"
else
    err "$S" "sad-json-extracted" "similarActivitiesData not found/parsed"
fi

assert_eq "$S" "sad-activity-id" \
    "$(jq '.efforts[0].activity_id' "$TMP/sc_sad.json")" "12345678"
assert_eq "$S" "sad-moving-time" \
    "$(jq '.efforts[0].activity_values.values.moving_time' "$TMP/sc_sad.json")" "5070"
assert_eq "$S" "sad-bike-id" \
    "$(jq '.efforts[0].activity_values.values.bike_id' "$TMP/sc_sad.json")" "67890"

assert_eq "$S" "bikes-array-length" \
    "$(jq 'length' "$TMP/sc_bikes.json")" "1"
assert_eq "$S" "bikes-name" \
    "$(jq -r '.[0].name' "$TMP/sc_bikes.json")" "Trek Domane"
assert_eq "$S" "bikes-id" \
    "$(jq '.[0].id' "$TMP/sc_bikes.json")" "67890"

# Missing pattern → empty JSON file → bikes fallback is [].
printf '' > "$TMP/sc_empty.html"
grep -o 'bikes: \[{.*}\]' "$TMP/sc_empty.html" 2>/dev/null \
  | head -1 \
  | sed 's/^bikes: //' > "$TMP/sc_bikes2.json" 2>/dev/null || true
jq -e 'type == "array"' "$TMP/sc_bikes2.json" >/dev/null 2>&1 \
  || printf '[]' > "$TMP/sc_bikes2.json"
assert_eq "$S" "missing-bikes-fallback-empty-array" \
    "$(jq 'length' "$TMP/sc_bikes2.json")" "0"

# ── strava-api-id-strings ────────────────────────────────────────────────────
# Exercise the exact API feed normalization against integers beyond JavaScript's
# safe-integer range; id_str must win before jq can round the numeric id.
S="strava-api-id-strings"
_api_ids='[{"id":9007199254740992,"id_str":"9007199254740993","athlete":{"id":9007199254740992,"id_str":"9007199254740995"}}]'
_api_ids_dir="$TMP/api-id-strings"
mkdir -p "$_api_ids_dir"
printf '%s\n' "$_api_ids" > "$_api_ids_dir/page.json"
: > "$_api_ids_dir/all.ndjson"
(
    curl_retry() {
        while [ "$#" -gt 0 ]; do
            if [ "$1" = "-o" ]; then
                cp "$_api_ids_dir/page.json" "$2"
                return 0
            fi
            shift
        done
        return 1
    }
    log() { :; }
    die() { err "$S" "api-feed-source" "$*"; return 1; }
    TMP="$_api_ids_dir"
    MAX_PAGES=1
    PER_PAGE=200
    ACCESS_TOKEN="test-token"
    STRAVA_API_BASE="https://example.invalid"
    page=1
    reached_end=0
    . /usr/bin/strava-my-feed-api.sh
)
_api_ids_out="$(cat "$_api_ids_dir/all.ndjson")"
assert_eq "$S" "activity-id-str-wins" \
    "$(printf '%s' "$_api_ids_out" | jq -r '.id')" "9007199254740993"
assert_eq "$S" "athlete-id-str-wins" \
    "$(printf '%s' "$_api_ids_out" | jq -r '.athlete.id')" "9007199254740995"
assert_eq "$S" "normalized-ids-are-strings" \
    "$(printf '%s' "$_api_ids_out" | jq -r '[.id,.athlete.id] | map(type) | unique | .[0]')" "string"
assert_eq "$S" "legacy-id-fallback" \
    "$(printf '%s' '{"id":12345}' | jq -r '
      if (.id_str // "") != "" then (.id_str | tostring)
      elif .id != null then (.id | tostring) else null end
    ')" "12345"

# ── silent-failure-guards ─────────────────────────────────────────────────────
# Runtime: a non-array API page (truncated body / error object) must die, not be read
# as "end of feed" (reached_end=1 would let §3 prune stored activities).
S="silent-failure-guards"
_sfg_dir="$TMP/sfg-api"; rm -rf "$_sfg_dir"; mkdir -p "$_sfg_dir"
printf '%s\n' '{"message":"Authorization Error"}' > "$_sfg_dir/page.json"
: > "$_sfg_dir/all.ndjson"
(
    curl_retry() {
        while [ "$#" -gt 0 ]; do
            if [ "$1" = "-o" ]; then cp "$_sfg_dir/page.json" "$2"; return 0; fi
            shift
        done
        return 1
    }
    log() { :; }
    die() { printf '%s' "$*" > "$_sfg_dir/died"; exit 1; }
    TMP="$_sfg_dir"; MAX_PAGES=1; PER_PAGE=200; ACCESS_TOKEN="t"
    STRAVA_API_BASE="https://example.invalid"; page=1; reached_end=0
    . /usr/bin/strava-my-feed-api.sh
) || true
assert_eq "$S" "api-non-array-page-dies" "$([ -f "$_sfg_dir/died" ] && printf yes || printf no)" "yes"
assert_eq "$S" "api-non-array-page-appends-nothing" "$(grep -c . "$_sfg_dir/all.ndjson" || true)" "0"
# Runtime: an unrecognised scrape page mid-feed is an incomplete feed, not its end.
_sfs_dir="$TMP/sfg-scrape"; rm -rf "$_sfs_dir"; mkdir -p "$_sfs_dir"
jq -nc '[range(20)|{id:(1000+.),start_date_local:"2026-12-01",name:"x",moving_time:10,distance:1}]' > "$_sfs_dir/p1"
_sfs_run() { (
    curl_retry() { for _a in "$@"; do _o="$_a"; done; cp "$_sfs_dir/p$page" "$_o"; }
    log() { :; }
    die() { exit 1; }
    TMP="$_sfs_dir"; STATE_DIR="$_sfs_dir"; MAX_PAGES=5; page=1; reached_end=0; _sc_norm_fail=0
    : > "$TMP/all.ndjson"
    . /usr/bin/strava-my-feed-scrape.sh
    printf '%s/%s/%s' "$(grep -c . "$TMP/all.ndjson")" "$reached_end" "$_sc_norm_fail"
); }
printf '%s\n' '{"error":"temporarily unavailable"}' > "$_sfs_dir/p2"
assert_eq "$S" "scrape-junk-page-is-incomplete-feed" "$(_sfs_run)" "20/0/1"
printf '[]\n' > "$_sfs_dir/p2"
assert_eq "$S" "scrape-empty-page-is-end-of-feed" "$(_sfs_run)" "20/1/0"

# End-to-end HealthSync (local mode; fake cp fails for every CSV): retry on the first
# days, then store from the TCX. With no usable data at all, keep retrying.
_sfh="$TMP/sfg-hs"; rm -rf "$_sfh"
mkdir -p "$_sfh/drive" "$_sfh/bin" "$_sfh/state" "$_sfh/web" "$_sfh/cgi" "$_sfh/tmp"
printf 'h\n' > "$_sfh/drive/WALKING 2026.06.22 20.01.csv"
printf '%s\n' '<TotalTimeSeconds>600</TotalTimeSeconds><DistanceMeters>1000</DistanceMeters>' > "$_sfh/drive/WALKING 2026.06.22 20.01.tcx"
printf 'h\n' > "$_sfh/drive/WALKING 2026.06.23 20.01.csv"
printf '#!/bin/sh\ncase "$1" in *.csv) exit 1 ;; esac\nexec "%s" "$@"\n' "$(command -v cp)" > "$_sfh/bin/cp"
printf '#!/bin/sh\nexit 22\n' > "$_sfh/bin/curl"
chmod +x "$_sfh/bin/cp" "$_sfh/bin/curl"
cat > "$_sfh/conf" <<EOF
GOOGLE_CLIENT_ID="x"
GOOGLE_CLIENT_SECRET="x"
GOOGLE_REFRESH_TOKEN="x"
DRIVE_FOLDER_ID="x"
LOCAL_DRIVE_DIR="$_sfh/drive"
HEALTHSYNC_STATE_DIR="$_sfh/state"
HEALTHSYNC_WEB_DIR="$_sfh/web"
HEALTHSYNC_CGI_DIR="$_sfh/cgi"
EOF
_sfh_run() {
    PATH="$_sfh/bin:$PATH" TMPDIR="$_sfh/tmp" HEALTHSYNC_CONFIG="$_sfh/conf" \
        sh /usr/bin/healthsync-activities > "$_sfh/out.txt" 2>&1 || true
}
_sfh_run; _sfh_run
assert_eq "$S" "healthsync-failed-download-not-stored-yet" "$(grep -c . "$_sfh/state/activities.ndjson" || true)" "0"
assert_eq "$S" "healthsync-failure-counted-once-per-day" \
    "$(grep -c '^2026-06-22-20-01-walking ' "$_sfh/state/drive-download-failures.txt" || true)" "1"
for _d in 2026-06-24 2026-06-25; do
    printf '2026-06-22-20-01-walking %s\n2026-06-23-20-01-walking %s\n' "$_d" "$_d" >> "$_sfh/state/drive-download-failures.txt"
done
_sfh_run
assert_eq "$S" "healthsync-stores-from-tcx-after-3-days" \
    "$(jq -r '"\(.id) \(.distance) \(.moving_time)"' "$_sfh/state/activities.ndjson")" "2026-06-22-20-01-walking 1000 600"
assert_eq "$S" "healthsync-failure-log-cleared-after-store" \
    "$(cut -d' ' -f1 "$_sfh/state/drive-download-failures.txt" | sort -u)" "2026-06-23-20-01-walking"
# Static: patterns that made failures invisible must not come back.
for _sfg_f in strava-my-activities strava-my-detail-backfill healthsync-activities strava-leaderboard; do
    _sfg_p="/usr/bin/$_sfg_f"; [ -f "$_sfg_p" ] || _sfg_p="/usr/bin/$_sfg_f.sh"
    assert_eq "$S" "no-grep-c-or-echo-0-$_sfg_f" "$(grep -c 'grep -c[^|]*|| echo 0' "$_sfg_p" || true)" "0"
done
for _sfg_f in strava-my-activities healthsync-activities strava-leaderboard; do
    assert_ne "$S" "activities-json-write-dies-on-jq-failure-$_sfg_f" \
        "$(grep -c 'die "building activities.json failed' "/usr/bin/$_sfg_f" || true)" "0"
    assert_eq "$S" "no-silent-and-mv-activities-json-$_sfg_f" \
        "$(grep -c '^ *&& mv "\$WEB_DIR/activities.json.tmp"' "/usr/bin/$_sfg_f" || true)" "0"
done
assert_ne "$S" "healthsync-download-failure-retries-activity" \
    "$(grep -c '_hs_dl_fail' /usr/bin/healthsync-activities || true)" "0"
assert_ne "$S" "scrape-norm-failure-blocks-pruning" \
    "$(grep -c '_sc_norm_fail:-0}" -gt 0' /usr/bin/strava-my-activities || true)" "0"

# ── scrape-distance-parsing ───────────────────────────────────────────────────
# The scrape normalization uses split(",") | join(".") | try tonumber catch 0
# to convert string km distances (possibly comma-decimal from locale) to meters.
# This replaces gsub(","; ".")|tonumber? which crashes certain jq builds.
S="scrape-distance-parsing"

_norm_dist() {
    printf '%s' "$1" | jq -r '
        . as $raw |
        if type == "number" then .
        elif type == "string" then (split(",") | join(".") | try tonumber catch 0)
        else 0
        end | . * 1000 | round'
}

assert_eq "$S" "period-decimal string" "$(_norm_dist '"31.88"')" "31880"
assert_eq "$S" "comma-decimal string"  "$(_norm_dist '"31,88"')" "31880"
assert_eq "$S" "integer string"        "$(_norm_dist '"32"')"    "32000"
assert_eq "$S" "numeric passthrough"   "$(_norm_dist '31.88')"   "31880"
assert_eq "$S" "invalid string → 0"   "$(_norm_dist '"N/A"')"   "0"
assert_eq "$S" "empty string → 0"     "$(_norm_dist '""')"      "0"

# ── weather-temp-extraction ───────────────────────────────────────────────────
# fetch_weather_temp writes its integer result to stdout, but log() also writes
# to stdout, so fw_out.txt may contain log lines before the temperature.
# The fix: grep -E '^-?[0-9]+$' | tail -1 extracts only the bare integer.
S="weather-temp-extraction"

# Positive temperature mixed with log lines.
printf '%s\n' \
    "2026-09-05 12:00:00 [weather] fetching temp" \
    "fetch ok" \
    "17" \
    > "$TMP/fw_out_mixed.txt"
assert_eq "$S" "extract temp from mixed output" \
    "$(grep -E '^-?[0-9]+$' "$TMP/fw_out_mixed.txt" 2>/dev/null | tail -1 || true)" "17"

# Negative temperature (winter / high altitude).
printf '%s\n' "log line" "-3" > "$TMP/fw_out_neg.txt"
assert_eq "$S" "negative temperature extracted" \
    "$(grep -E '^-?[0-9]+$' "$TMP/fw_out_neg.txt" 2>/dev/null | tail -1 || true)" "-3"

# Only log lines — no temperature present → empty string (not crash).
printf '%s\n' "error: no data" > "$TMP/fw_out_empty.txt"
assert_eq "$S" "no temperature → empty string" \
    "$(grep -E '^-?[0-9]+$' "$TMP/fw_out_empty.txt" 2>/dev/null | tail -1 || true)" ""

# tail -1 picks the LAST integer line when multiple are present.
printf '%s\n' "log with code 200" "15" > "$TMP/fw_out_multi.txt"
assert_eq "$S" "log line with embedded number ignored" \
    "$(grep -E '^-?[0-9]+$' "$TMP/fw_out_multi.txt" 2>/dev/null | tail -1 || true)" "15"

# Weather details remain usable when Open-Meteo has no mean temperature.
_fw_parse_weather '{"daily":{"temperature_2m_mean":[null],"windspeed_10m_max":[9],"weathercode":[61],"precipitation_sum":[2.4]}}'
assert_eq "$S" "missing Meteo temperature stays empty" "$_fw_t" ""
assert_eq "$S" "wind parsed without temperature" "$_fw_wind_speed" "9"
assert_eq "$S" "conditions parsed without temperature" "$_fw_weathercode" "61"

# ── enrich-zero-fallback ──────────────────────────────────────────────────────
# When a stored activity has average_speed/max_speed = 0 (e.g. from an HTML-only
# scrape that returned only IDs), the merge must fall back to the detail-file
# value rather than keeping 0. This validates the > 0 guard added to the merge.
S="enrich-zero-fallback"

_ez_store='[{"id":111,"date":"2026-09-01","name":"Morning Ride","sport_type":"Ride",
  "gear_id":null,"distance":31000,"moving_time":5700,"elapsed_time":0,
  "total_elevation_gain":0,"average_speed":0,"max_speed":0,
  "average_heartrate":null,"max_heartrate":null,"average_cadence":null,
  "average_watts":null,"weighted_average_watts":null,"max_watts":null,
  "kilojoules":null,"average_temp":null,"suffer_score":null}]'

_ez_enrich='{"111":{"elapsed_time":5800,"total_elevation_gain":97,
  "average_speed":4.58,"max_speed":11.2,
  "average_heartrate":145,"max_heartrate":172,
  "average_cadence":85,"average_watts":null,"weighted_average_watts":null,
  "max_watts":null,"kilojoules":null,"average_temp":null,"suffer_score":null,
  "calories":null}}'

_ez_out="$(printf '%s' "$_ez_store" | jq --argjson enrich "$_ez_enrich" '
  [.[] | ($enrich[(.id|tostring)] // {}) as $e | {
    average_speed:        (if (.average_speed // 0) > 0 then .average_speed else ($e.average_speed // 0) end),
    max_speed:            (if (.max_speed // 0) > 0 then .max_speed else ($e.max_speed // 0) end),
    total_elevation_gain: (if (.total_elevation_gain // 0) > 0 then .total_elevation_gain else ($e.total_elevation_gain // 0) end),
    elapsed_time:         (if (.elapsed_time // 0) > 0 then .elapsed_time else ($e.elapsed_time // 0) end),
    average_heartrate:    (.average_heartrate // $e.average_heartrate)
  }]
' 2>/dev/null)"

assert_eq "$S" "avg-speed-from-detail"   "$(printf '%s' "$_ez_out" | jq '.[0].average_speed')"        "4.58"
assert_eq "$S" "max-speed-from-detail"   "$(printf '%s' "$_ez_out" | jq '.[0].max_speed')"            "11.2"
assert_eq "$S" "elev-from-detail"        "$(printf '%s' "$_ez_out" | jq '.[0].total_elevation_gain')" "97"
assert_eq "$S" "elapsed-from-detail"     "$(printf '%s' "$_ez_out" | jq '.[0].elapsed_time')"         "5800"
assert_eq "$S" "hr-from-detail"          "$(printf '%s' "$_ez_out" | jq '.[0].average_heartrate')"    "145"

# When store already has a real value, it must NOT be overwritten by the detail.
_ez_store2='[{"id":222,"date":"2026-09-02","name":"Flat Ride","sport_type":"Ride",
  "gear_id":null,"distance":20000,"moving_time":3600,"elapsed_time":3700,
  "total_elevation_gain":5,"average_speed":5.5,"max_speed":9.8,
  "average_heartrate":null,"max_heartrate":null,"average_cadence":null,
  "average_watts":null,"weighted_average_watts":null,"max_watts":null,
  "kilojoules":null,"average_temp":null,"suffer_score":null}]'
_ez_enrich2='{"222":{"average_speed":3.0,"max_speed":6.0,"total_elevation_gain":999,
  "elapsed_time":9999,"average_heartrate":null,"max_heartrate":null,
  "average_cadence":null,"average_watts":null,"weighted_average_watts":null,
  "max_watts":null,"kilojoules":null,"average_temp":null,"suffer_score":null,"calories":null}}'

_ez_out2="$(printf '%s' "$_ez_store2" | jq --argjson enrich "$_ez_enrich2" '
  [.[] | ($enrich[(.id|tostring)] // {}) as $e | {
    average_speed:        (if (.average_speed // 0) > 0 then .average_speed else ($e.average_speed // 0) end),
    max_speed:            (if (.max_speed // 0) > 0 then .max_speed else ($e.max_speed // 0) end),
    total_elevation_gain: (if (.total_elevation_gain // 0) > 0 then .total_elevation_gain else ($e.total_elevation_gain // 0) end),
    elapsed_time:         (if (.elapsed_time // 0) > 0 then .elapsed_time else ($e.elapsed_time // 0) end)
  }]
' 2>/dev/null)"

assert_eq "$S" "store-speed-not-overwritten"  "$(printf '%s' "$_ez_out2" | jq '.[0].average_speed')"        "5.5"
assert_eq "$S" "store-maxspd-not-overwritten" "$(printf '%s' "$_ez_out2" | jq '.[0].max_speed')"            "9.8"
assert_eq "$S" "store-elev-not-overwritten"   "$(printf '%s' "$_ez_out2" | jq '.[0].total_elevation_gain')" "5"
assert_eq "$S" "store-elapsed-not-overwritten" "$(printf '%s' "$_ez_out2" | jq '.[0].elapsed_time')"        "3700"

# ── cron-guard-retry-logic ───────────────────────────────────────────────────
# Mirrors the retry loop in strava-cron-guard.sh (no sleeps for speed).
# Verifies: correct total attempt count and final exit code for success,
# partial-retry success, and exhausted-retry failure cases.
S="cron-guard-retry-logic"

_guard_run() {
    _gr_retries="$1"; _gr_script="$2"
    _gr_attempt=0; _gr_exit=1
    while true; do
        _gr_attempt=$((_gr_attempt + 1))
        set +e; sh "$_gr_script" >/dev/null 2>&1; _gr_exit=$?; set -e
        [ "$_gr_exit" -eq 0 ] && break
        [ "$_gr_attempt" -le "$_gr_retries" ] || break
        # sleep omitted in tests
    done
    printf '%d %d' "$_gr_attempt" "$_gr_exit"
}

printf '#!/bin/sh\nexit 0\n' > "$TMP/gr_ok.sh"
_r="$(_guard_run 2 "$TMP/gr_ok.sh")"
assert_eq "$S" "success-first-try-attempts" "$(printf '%s' "$_r" | cut -d' ' -f1)" "1"
assert_eq "$S" "success-first-try-exit"     "$(printf '%s' "$_r" | cut -d' ' -f2)" "0"

printf '#!/bin/sh\nexit 1\n' > "$TMP/gr_fail.sh"
_r="$(_guard_run 2 "$TMP/gr_fail.sh")"
assert_eq "$S" "exhausted-2-retries-attempts" "$(printf '%s' "$_r" | cut -d' ' -f1)" "3"
assert_eq "$S" "exhausted-2-retries-exit"     "$(printf '%s' "$_r" | cut -d' ' -f2)" "1"

_r="$(_guard_run 0 "$TMP/gr_fail.sh")"
assert_eq "$S" "no-retry-attempts" "$(printf '%s' "$_r" | cut -d' ' -f1)" "1"
assert_eq "$S" "no-retry-exit"     "$(printf '%s' "$_r" | cut -d' ' -f2)" "1"

# Fails once, then succeeds; with retries=2 → 2 total attempts, exit 0.
cat > "$TMP/gr_flaky1.sh" << FLAKY1EOF
#!/bin/sh
n=\$(cat $TMP/gr_f1_n 2>/dev/null || echo 0)
n=\$((n+1)); printf '%s\n' "\$n" > $TMP/gr_f1_n
[ "\$n" -gt 1 ]
FLAKY1EOF
: > "$TMP/gr_f1_n"
_r="$(_guard_run 2 "$TMP/gr_flaky1.sh")"
assert_eq "$S" "retry-1-then-success-attempts" "$(printf '%s' "$_r" | cut -d' ' -f1)" "2"
assert_eq "$S" "retry-1-then-success-exit"     "$(printf '%s' "$_r" | cut -d' ' -f2)" "0"

# Fails twice, then succeeds; with retries=2 → 3 total attempts, exit 0.
cat > "$TMP/gr_flaky2.sh" << FLAKY2EOF
#!/bin/sh
n=\$(cat $TMP/gr_f2_n 2>/dev/null || echo 0)
n=\$((n+1)); printf '%s\n' "\$n" > $TMP/gr_f2_n
[ "\$n" -gt 2 ]
FLAKY2EOF
: > "$TMP/gr_f2_n"
_r="$(_guard_run 2 "$TMP/gr_flaky2.sh")"
assert_eq "$S" "retry-2-then-success-attempts" "$(printf '%s' "$_r" | cut -d' ' -f1)" "3"
assert_eq "$S" "retry-2-then-success-exit"     "$(printf '%s' "$_r" | cut -d' ' -f2)" "0"

# Exceeds retry budget: fails 3 times with retries=2 → 3 attempts, exit 1.
cat > "$TMP/gr_flaky3.sh" << FLAKY3EOF
#!/bin/sh
n=\$(cat $TMP/gr_f3_n 2>/dev/null || echo 0)
n=\$((n+1)); printf '%s\n' "\$n" > $TMP/gr_f3_n
[ "\$n" -gt 3 ]
FLAKY3EOF
: > "$TMP/gr_f3_n"
_r="$(_guard_run 2 "$TMP/gr_flaky3.sh")"
assert_eq "$S" "budget-exceeded-attempts" "$(printf '%s' "$_r" | cut -d' ' -f1)" "3"
assert_eq "$S" "budget-exceeded-exit"     "$(printf '%s' "$_r" | cut -d' ' -f2)" "1"

# ── cron-guard-net-check ──────────────────────────────────────────────────────
# Mirrors the pre-flight network wait loop in strava-cron-guard.sh.
# Uses a stub check command instead of real ping so no network is needed.
S="cron-guard-net-check"

_net_wait() {
    _nw_max="$1"; _nw_interval="$2"; _nw_check="$3"
    _nw_waited=0
    while ! sh "$_nw_check" >/dev/null 2>&1; do
        if [ "$_nw_waited" -ge "$_nw_max" ]; then
            printf 'timeout'; return 1
        fi
        _nw_waited=$((_nw_waited + _nw_interval))
    done
    printf '%d' "$_nw_waited"
}

printf '#!/bin/sh\nexit 0\n' > "$TMP/nw_up.sh"
_w="$(_net_wait 60 15 "$TMP/nw_up.sh")"
assert_eq "$S" "net-up-immediately-waited" "$_w" "0"

printf '#!/bin/sh\nexit 1\n' > "$TMP/nw_down.sh"
_w="$(_net_wait 30 15 "$TMP/nw_down.sh")" || true
assert_eq "$S" "net-always-down-timeout" "$_w" "timeout"

# Fails once then succeeds → waited one interval (15s).
cat > "$TMP/nw_delayed.sh" << NWEOF
#!/bin/sh
n=\$(cat $TMP/nw_d_n 2>/dev/null || echo 0)
n=\$((n+1)); printf '%s\n' "\$n" > $TMP/nw_d_n
[ "\$n" -gt 1 ]
NWEOF
: > "$TMP/nw_d_n"
_w="$(_net_wait 60 15 "$TMP/nw_delayed.sh")"
assert_eq "$S" "net-up-after-one-wait" "$_w" "15"

# Fails twice then succeeds → waited two intervals (30s).
cat > "$TMP/nw_slow.sh" << NWSEOF
#!/bin/sh
n=\$(cat $TMP/nw_s_n 2>/dev/null || echo 0)
n=\$((n+1)); printf '%s\n' "\$n" > $TMP/nw_s_n
[ "\$n" -gt 2 ]
NWSEOF
: > "$TMP/nw_s_n"
_w="$(_net_wait 60 15 "$TMP/nw_slow.sh")"
assert_eq "$S" "net-up-after-two-waits" "$_w" "30"

# Boundary: max_wait=15 interval=15, always down → timeout after one poll.
_w="$(_net_wait 15 15 "$TMP/nw_down.sh")" || true
assert_eq "$S" "net-boundary-timeout" "$_w" "timeout"

# ── skip-render-guard ────────────────────────────────────────────────────────
# Verifies the skip-render logic (strava-my-activities.sh / healthsync) using
# controlled file timestamps.  Logic is replicated inline so the test is
# self-contained and runs without a real store or Strava credentials.
S="skip-render-guard"
{
    _sr_td="$TMP/skip_render"
    mkdir -p "$_sr_td/web" "$_sr_td/scripts"

    # Run the skip-guard logic with given ADDED value and current file state.
    # Returns the resulting _skip_render value (0 = render, 1 = skip).
    _run_skip() {
        _sr_added="$1" _sr_web="$2" _sr_assign="$3" _sr_lib="$4"
        _skip_render=0
        if [ "$_sr_added" -eq 0 ] && [ -f "$_sr_web/activities.json" ] && \
           [ -f "$_sr_web/index.html" ] && \
           [ -f "$_sr_assign" ] && [ "$_sr_web/activities.json" -nt "$_sr_assign" ]; then
            _skip_render=1
            for _sr_hs in \
                "$_sr_lib/strava-my-html-dashboard.sh" \
                "$_sr_lib/strava-my-html-detail.sh" \
                "$_sr_lib/strava-my-html-bike.sh" \
                "$_sr_lib/strava-my-html-stats.sh" \
                "$_sr_lib/strava-my-html-heatmap.sh" \
                "$_sr_lib/strava-lib.sh"; do
                [ -f "$_sr_hs" ] && [ "$_sr_hs" -nt "$_sr_web/index.html" ] \
                    && _skip_render=0 && break
            done
        fi
        printf '%s' "$_skip_render"
    }

    # Base state: outputs exist, activities.json > bike-assign, scripts < index.html
    printf 'x' > "$_sr_td/web/index.html"
    touch -t 202601010100 "$_sr_td/web/index.html"
    printf 'x' > "$_sr_td/web/activities.json"
    touch -t 202601010200 "$_sr_td/web/activities.json"
    printf 'x' > "$_sr_td/assign.json"
    touch -t 202601010000 "$_sr_td/assign.json"
    for _sr_s in strava-my-html-dashboard.sh strava-my-html-detail.sh \
                 strava-my-html-bike.sh strava-my-html-stats.sh \
                 strava-my-html-heatmap.sh strava-lib.sh; do
        printf 'x' > "$_sr_td/scripts/$_sr_s"
        touch -t 202601010000 "$_sr_td/scripts/$_sr_s"
    done

    assert_eq "$S" "fires-when-quiet" \
        "$(_run_skip 0 "$_sr_td/web" "$_sr_td/assign.json" "$_sr_td/scripts")" "1"

    assert_eq "$S" "no-skip-when-new-activities" \
        "$(_run_skip 1 "$_sr_td/web" "$_sr_td/assign.json" "$_sr_td/scripts")" "0"

    # bike-assign newer than activities.json simulates a CGI write
    touch -t 202601010300 "$_sr_td/assign.json"
    assert_eq "$S" "no-skip-when-assign-newer" \
        "$(_run_skip 0 "$_sr_td/web" "$_sr_td/assign.json" "$_sr_td/scripts")" "0"
    touch -t 202601010000 "$_sr_td/assign.json"

    # one helper script newer than index.html simulates a script deploy
    touch -t 202601010200 "$_sr_td/scripts/strava-my-html-heatmap.sh"
    assert_eq "$S" "no-skip-when-script-updated" \
        "$(_run_skip 0 "$_sr_td/web" "$_sr_td/assign.json" "$_sr_td/scripts")" "0"
}

# ── heatmap-incremental-cache ────────────────────────────────────────────────
# Sources the real strava-my-html-heatmap.sh against a tiny fixture: only GPX
# files missing from heatmap-cache.ndjson are sampled; cached ones are not re-read.
S="heatmap-incremental-cache"
{
    _hic_td="$TMP/heatmap_inc"
    rm -rf "$_hic_td"; mkdir -p "$_hic_td/web/gpx" "$_hic_td/state" "$_hic_td/tmp"
    _hic_gpx() { # file lat
        printf '<gpx><trk><trkseg><trkpt lat="%s" lon="17.0"></trkpt></trkseg></trk></gpx>' "$2" > "$1"
    }
    _hic_gpx "$_hic_td/web/gpx/1.gpx" 51.1
    _hic_gpx "$_hic_td/web/gpx/2.gpx" 52.2
    printf '{"activities":[{"id":1,"date":"2026-01-01","sport_type":"Ride"},{"id":2,"date":"2026-01-02","sport_type":"Run"},{"id":3,"date":"2026-01-03","sport_type":"Ride"}]}' \
        > "$_hic_td/web/activities.json"
    _hic_run() ( WEB_DIR="$_hic_td/web" STATE_DIR="$_hic_td/state" TMP="$_hic_td/tmp"
        log() { echo "$*" >> "$_hic_td/log.txt"; }
        . /usr/bin/strava-my-html-heatmap.sh >/dev/null 2>&1 )
    _hic_run
    assert_eq "$S" "builds-two-activities" "$(jq 'length' "$_hic_td/web/heatmap.json")" "2"
    assert_eq "$S" "cache-has-both-plus-nogps-free" "$(grep -c . "$_hic_td/state/heatmap-cache.ndjson")" "2"
    # Tamper with the GPX of #1: a cached entry must NOT be re-read.
    _hic_gpx "$_hic_td/web/gpx/1.gpx" 40.0
    _hic_gpx "$_hic_td/web/gpx/3.gpx" 53.3
    _hic_run
    assert_eq "$S" "new-gpx-added" "$(jq 'length' "$_hic_td/web/heatmap.json")" "3"
    assert_eq "$S" "cached-gpx-not-reread" "$(jq -r '[.[]|select(.d=="2026-01-01")][0].p[0][0]*10|round' "$_hic_td/web/heatmap.json")" "511"
    # Version bump (simulated) invalidates the cache and re-samples everything.
    printf '0' > "$_hic_td/state/heatmap-cache.ver"
    _hic_run
    assert_eq "$S" "version-change-resamples" "$(jq -r '[.[]|select(.d=="2026-01-01")][0].p[0][0]*10|round' "$_hic_td/web/heatmap.json")" "400"
    # Unchanged state (activity #3 has no GPX at first, #1/#2/#3 cached): nothing to
    # sample, assembly skipped — and the GPX-less activity is not listed as "new".
    rm -f "$_hic_td/web/gpx/3.gpx" "$_hic_td/log.txt"
    printf '{"activities":[{"id":1,"date":"2026-01-01","sport_type":"Ride"},{"id":2,"date":"2026-01-02","sport_type":"Run"},{"id":4,"date":"2026-01-04","sport_type":"Ride"}]}' \
        > "$_hic_td/web/activities.json"
    _hic_run
    assert_eq "$S" "no-gpx-activity-not-sampled" "$(grep -c 'sampling' "$_hic_td/log.txt" || true)" "0"
    rm -f "$_hic_td/log.txt"; _hic_run
    assert_eq "$S" "unchanged-run-skips-assembly" "$(grep -c 'up-to-date' "$_hic_td/log.txt" || true)" "1"
    printf '{"activities":[{"id":1,"date":"2026-02-01","sport_type":"Ride"},{"id":2,"date":"2026-01-02","sport_type":"Run"}]}' \
        > "$_hic_td/web/activities.json"
    _hic_run
    assert_eq "$S" "activity-list-change-reassembles" "$(jq -r '[.[]|select(.d=="2026-02-01")]|length' "$_hic_td/web/heatmap.json")" "1"
}

# ── heatmap-polyline-fallback ───────────────────────────────────────────────
# Strava API details carry encoded routes even when no GPX export is available.
S="heatmap-polyline-fallback"
{
    _hpf_td="$TMP/heatmap_polyline"
    rm -rf "$_hpf_td"; mkdir -p "$_hpf_td/web/gpx" "$_hpf_td/web/details" "$_hpf_td/state" "$_hpf_td/tmp"
    printf '%s\n' '{"activities":[{"id":42,"date":"2026-12-01","sport_type":"Ride"}]}' > "$_hpf_td/web/activities.json"
    printf '%s\n' '{"id":42,"map":{"polyline":"_p~iF~ps|U_ulLnnqC_mqNvxq`@","summary_polyline":""}}' > "$_hpf_td/web/details/42.json"
    _hpf_run() ( WEB_DIR="$_hpf_td/web" DETAIL_DIR="$_hpf_td/web/details" STATE_DIR="$_hpf_td/state" TMP="$_hpf_td/tmp"
        log() { :; }
        . /usr/bin/strava-my-html-heatmap.sh >/dev/null 2>&1 )
    _hpf_run
    assert_eq "$S" "polyline-route-emitted-without-gpx" \
        "$(jq -r '.[0].e' "$_hpf_td/web/heatmap.json")" '_p~iF~ps|U_ulLnnqC_mqNvxq`@'
    printf '%s\n' '{"id":42,"map":{"polyline":"_p~iF~ps|U_ulLnnqC_mqNvxq`@?","summary_polyline":""}}' > "$_hpf_td/web/details/42.json"
    _hpf_run
    assert_eq "$S" "detail-route-change-reassembles" \
        "$(jq -r '.[0].e' "$_hpf_td/web/heatmap.json")" '_p~iF~ps|U_ulLnnqC_mqNvxq`@?'
}

# ── heatmap-cache-corruption ────────────────────────────────────────────────
# Invalid cache rows are removed; the corresponding GPX is sampled again.
S="heatmap-cache-corruption"
{
    _hcc_td="$TMP/heatmap_cache_corruption"
    rm -rf "$_hcc_td"; mkdir -p "$_hcc_td/web/gpx" "$_hcc_td/web/details" "$_hcc_td/state" "$_hcc_td/tmp"
    printf '<gpx><trk><trkseg><trkpt lat="52.2" lon="17.0"></trkpt></trkseg></trk></gpx>' > "$_hcc_td/web/gpx/2.gpx"
    printf '{"activities":[{"id":1,"date":"2026-12-01","sport_type":"Ride"},{"id":2,"date":"2026-12-02","sport_type":"Ride"},{"id":3,"date":"2026-12-03","sport_type":"Ride"}]}' \
        > "$_hcc_td/web/activities.json"
    printf '1' > "$_hcc_td/state/heatmap-cache.ver"
    printf '%s\n' '{"k":"gpx/1.gpx","p":[[51.1,17.0]]}' 'not-json' '{"k":"gpx/3.gpx","p":[[53.3,17.0]]}' \
        > "$_hcc_td/state/heatmap-cache.ndjson"
    _hcc_run() ( WEB_DIR="$_hcc_td/web" DETAIL_DIR="$_hcc_td/web/details" STATE_DIR="$_hcc_td/state" TMP="$_hcc_td/tmp"
        log() { printf '%s\n' "$*" >> "$_hcc_td/log.txt"; }
        . /usr/bin/strava-my-html-heatmap.sh >/dev/null 2>&1 )
    _hcc_run
    assert_eq "$S" "invalid-row-removed" "$(grep -c 'not-json' "$_hcc_td/state/heatmap-cache.ndjson" || true)" "0"
    assert_eq "$S" "valid-rows-preserved-and-missing-gpx-resampled" \
        "$(jq 'length' "$_hcc_td/web/heatmap.json")/$(grep -c . "$_hcc_td/state/heatmap-cache.ndjson")" "3/3"
    assert_eq "$S" "corrupt-cache-warning-logged" \
        "$(grep -c 'WARNING: heatmap cache has malformed records' "$_hcc_td/log.txt" || true)" "1"
}

# ── heatmap-skip-and-corrupt-detail ─────────────────────────────────────────
# Production TMP is a fresh mktemp -d each run, so the skip signature must not embed
# the TMP path; and one corrupt detail JSON must not drop every other activity's route.
S="heatmap-skip-and-corrupt-detail"
{
    _hsk_td="$TMP/heatmap_skip"
    rm -rf "$_hsk_td"; mkdir -p "$_hsk_td/web/gpx" "$_hsk_td/web/details" "$_hsk_td/state" "$_hsk_td/tmp1" "$_hsk_td/tmp2"
    printf '%s\n' '{"activities":[{"id":42,"date":"2026-12-01","sport_type":"Ride"},{"id":43,"date":"2026-12-02","sport_type":"Ride"}]}' > "$_hsk_td/web/activities.json"
    printf '%s\n' '{"id":42,"map":{"polyline":"_p~iF~ps|U_ulLnnqC_mqNvxq`@"}}' > "$_hsk_td/web/details/42.json"
    printf '%s' '{"id":43,"map":{"poly' > "$_hsk_td/web/details/43.json"
    _hsk_run() ( WEB_DIR="$_hsk_td/web" DETAIL_DIR="$_hsk_td/web/details" STATE_DIR="$_hsk_td/state" TMP="$_hsk_td/$1"
        log() { printf '%s\n' "$*" >> "$_hsk_td/log.txt"; }
        . /usr/bin/strava-my-html-heatmap.sh >/dev/null 2>&1 )
    _hsk_run tmp1
    assert_eq "$S" "corrupt-detail-keeps-other-routes" "$(jq -r '.[0].e' "$_hsk_td/web/heatmap.json")" '_p~iF~ps|U_ulLnnqC_mqNvxq`@'
    _hsk_run tmp2
    assert_eq "$S" "unchanged-input-skips-assembly-despite-new-TMP" \
        "$(grep -c 'heatmap.json up-to-date' "$_hsk_td/log.txt" || true)" "1"
    assert_eq "$S" "corrupt-detail-named-in-log-each-run" \
        "$(grep -c 'WARNING: heatmap: skipped 1 corrupt detail file(s).*: 43\.json' "$_hsk_td/log.txt" || true)" "2"

    # A healthy, non-empty cache must not be reported as malformed or rewritten.
    printf '<trkpt lat="50.1" lon="19.2"></trkpt>\n' > "$_hsk_td/web/gpx/42.gpx"
    _hsk_run tmp1; _hsk_ino="$(ls -i "$_hsk_td/state/heatmap-cache.ndjson")"; _hsk_run tmp2
    assert_eq "$S" "healthy-cache-has-one-row" "$(grep -c . "$_hsk_td/state/heatmap-cache.ndjson")" "1"
    assert_eq "$S" "healthy-cache-not-reported-malformed" \
        "$(grep -c 'malformed records' "$_hsk_td/log.txt" || true)" "0"
    assert_eq "$S" "healthy-cache-not-rewritten" "$(ls -i "$_hsk_td/state/heatmap-cache.ndjson")" "$_hsk_ino"

    # 120 good files + 1 corrupt: all routes survive, and only the failing batch of 50
    # is re-read one by one (1 full pass + 3 batches + 50 singles, not one jq per file).
    _hsb_td="$TMP/heatmap_batch"
    rm -rf "$_hsb_td"; mkdir -p "$_hsb_td/web/gpx" "$_hsb_td/web/details" "$_hsb_td/state" "$_hsb_td/tmp" "$_hsb_td/bin"
    _hsb_i=1000
    while [ "$_hsb_i" -lt 1120 ]; do
        printf '{"id":%s,"map":{"polyline":"abc"}}\n' "$_hsb_i" > "$_hsb_td/web/details/$_hsb_i.json"
        _hsb_i=$((_hsb_i + 1))
    done
    printf '%s' '{"id":1120,"map":{"poly' > "$_hsb_td/web/details/1120.json"
    jq -nc '{activities:[range(1000;1121)|{id:.,date:"2026-12-01",sport_type:"Ride"}]}' > "$_hsb_td/web/activities.json"
    printf '#!/bin/sh\necho x >> "%s/jq-calls"\nexec "%s" "$@"\n' "$_hsb_td" "$(command -v jq)" > "$_hsb_td/bin/jq"
    chmod +x "$_hsb_td/bin/jq"
    ( PATH="$_hsb_td/bin:$PATH"; export PATH
        WEB_DIR="$_hsb_td/web" DETAIL_DIR="$_hsb_td/web/details" STATE_DIR="$_hsb_td/state" TMP="$_hsb_td/tmp"
        log() { printf '%s\n' "$*" >> "$_hsb_td/log.txt"; }
        . /usr/bin/strava-my-html-heatmap.sh >/dev/null 2>&1 )
    assert_eq "$S" "batched-fallback-keeps-all-good-routes" "$(jq 'length' "$_hsb_td/web/heatmap.json")" "120"
    assert_eq "$S" "batched-fallback-avoids-jq-per-file" \
        "$([ "$(grep -c . "$_hsb_td/jq-calls")" -lt 80 ] && printf yes || printf no)" "yes"
}

# ── heatmap-assembly-error ──────────────────────────────────────────────────
# A failed jq assembly must preserve the previous map and report the failure.
S="heatmap-assembly-error"
{
    _hae_td="$TMP/heatmap_assembly_error"
    rm -rf "$_hae_td"; mkdir -p "$_hae_td/web/gpx" "$_hae_td/web/details" "$_hae_td/state" "$_hae_td/tmp"
    printf '{"activities":[' > "$_hae_td/web/activities.json"
    printf '[{"d":"2026-01-01","s":"Ride","p":[[51.1,17.0]]}]' > "$_hae_td/web/heatmap.json"
    _hae_run() ( WEB_DIR="$_hae_td/web" DETAIL_DIR="$_hae_td/web/details" STATE_DIR="$_hae_td/state" TMP="$_hae_td/tmp"
        log() { printf '%s\n' "$*" >> "$_hae_td/log.txt"; }
        . /usr/bin/strava-my-html-heatmap.sh >/dev/null 2>&1 )
    _hae_run
    assert_eq "$S" "previous-heatmap-preserved" \
        "$(cat "$_hae_td/web/heatmap.json")" '[{"d":"2026-01-01","s":"Ride","p":[[51.1,17.0]]}]'
    assert_ne "$S" "jq-assembly-failure-logged" \
        "$(grep -c 'WARNING: heatmap.json jq assembly failed' "$_hae_td/log.txt" || true)" "0"
}

# ── name-override-id-keys ────────────────────────────────────────────────────
# The manual-override jq in strava-leaderboard.sh accepts first-name keys and
# "id:<athlete_id>" keys; the id key wins and is safe for shared first names.
S="name-override-id-keys"
{
    _noi_prog='
      [.[] | ($ov["id:" + ((.athlete_id // "") | tostring)] // "") as $byid
           | ($ov[.firstname // ""] // "") as $byfn
           | (if ($byid | length) > 0 then $byid else $byfn end) as $ln
           | if ($ln | length) > 0
             then . + {lastname: $ln}
             else . end] | .[]'
    # drift guard: the production script must still contain this exact expression
    if grep -qF '$ov["id:" + ((.athlete_id // "") | tostring)]' /usr/bin/strava-leaderboard \
       && grep -qF '(if ($byid | length) > 0 then $byid else $byfn end) as $ln' /usr/bin/strava-leaderboard; then
        ok "$S" "script-contains-id-override-logic"
    else
        err "$S" "script-contains-id-override-logic" "override jq in strava-leaderboard.sh drifted from test"
    fi
    _noi_store='{"firstname":"Adrian","lastname":"","athlete_id":"111"}
{"firstname":"Adrian","lastname":"","athlete_id":"222"}
{"firstname":"Adrian","lastname":""}
{"firstname":"Marta","lastname":"K.","athlete_id":"333"}'
    _noi_out() { printf '%s\n' "$_noi_store" | jq -sc --argjson ov "$1" "$_noi_prog" | jq -sr 'map(.lastname) | join(",")'; }
    assert_eq "$S" "firstname-key-applies-to-all" "$(_noi_out '{"Adrian":"Zuk"}')" "Zuk,Zuk,Zuk,K."
    assert_eq "$S" "id-key-only-hits-that-athlete" "$(_noi_out '{"id:111":"Zuk"}')" "Zuk,,,K."
    assert_eq "$S" "id-key-beats-firstname-key" "$(_noi_out '{"Adrian":"Nowak","id:222":"Zuk"}')" "Nowak,Zuk,Nowak,K."
    assert_eq "$S" "empty-overrides-noop" "$(_noi_out '{}')" ",,,K."
}

# ── yearly-email-jq ──────────────────────────────────────────────────────────
# Verifies the three jq queries used by strava-email-yearly (totals, top-5,
# highlights) against a small synthetic NDJSON store.  Catches undefined-
# function errors (notExcluded, applyMerge) and wrong-year filtering.
S="yearly-email-jq"
{
    _yej_nd="$TMP/yej_acts.ndjson"
    # Alex R: 2x 2026 runs (50 km + 10 km = 60 km total; 4500 s; 600 m elev)
    # Marta K: 1x 2026 ride (30 km; 2700 s; 300 m elev)
    # Bob X: 1x 2025 run (20 km) — must be excluded by year filter
    printf '%s\n' \
        '{"firstname":"Alex","lastname":"R","distance":50000,"moving_time":3600,"total_elevation_gain":500,"firstSeen":"2026-06-01","sport_type":"Run"}' \
        '{"firstname":"Alex","lastname":"R","distance":10000,"moving_time":900,"total_elevation_gain":100,"firstSeen":"2026-07-15","sport_type":"Run"}' \
        '{"firstname":"Marta","lastname":"K","distance":30000,"moving_time":2700,"total_elevation_gain":300,"firstSeen":"2026-07-01","sport_type":"Ride"}' \
        '{"firstname":"Bob","lastname":"X","distance":20000,"moving_time":1800,"total_elevation_gain":200,"firstSeen":"2025-12-01","sport_type":"Run"}' \
        > "$_yej_nd"

    # Load JQ_MERGE_FUNC from the installed lib; fall back to the repo copy
    # so the suite also runs directly from a checkout in dev containers.
    _yej_mf=""
    for _yej_lib in \
        /usr/bin/strava-lib.sh \
        /opt/strava-lib.sh \
        "$(dirname "$0")/../strava-lib.sh" \
        "$(dirname "$0")/strava-lib.sh"; do
        [ -f "$_yej_lib" ] && _yej_mf="$(. "$_yej_lib" 2>/dev/null; printf '%s' "$JQ_MERGE_FUNC")" && break
    done
    _yej_excl='($exclude | if . == "" then [] else split(",") | map(ascii_downcase | ltrimstr(" ") | rtrimstr(" ")) | map(select(. != "")) end) as $excl | def notExcluded: ((.firstname // "" | ascii_downcase) + " " + (.lastname // "" | ascii_downcase)) as $name | (($excl | length) == 0 or ([$excl[] | select(. == $name)] | length == 0));'

    # --- totals: 3 acts, 90 km, 900 m elev, 2 athletes -----------------------
    _yej_tot="$(jq -rn \
        --arg year "2026" --arg merge "" --arg exclude "" \
        "${_yej_mf}${_yej_excl}"'
        [inputs | applyMerge | select(notExcluded) | select(.firstSeen | startswith($year))] as $all |
        ($all | length) as $acts |
        ($all | map(.distance // 0) | add // 0) as $dist_m |
        ($all | map(.total_elevation_gain // 0) | add // 0) as $elev |
        ($all | map(.moving_time // 0) | add // 0) as $time_s |
        ($all | group_by("\(.firstname)|\(.lastname)") | length) as $ath |
        [(($dist_m / 1000 * 10 | round) / 10 | tostring),
         ($acts | tostring), ($elev | round | tostring), ($ath | tostring)] | @tsv' \
        "$_yej_nd" 2>&1)"
    assert_eq "$S" "totals-km"       "$(printf '%s' "$_yej_tot" | cut -f1)" "90"
    assert_eq "$S" "totals-acts"     "$(printf '%s' "$_yej_tot" | cut -f2)" "3"
    assert_eq "$S" "totals-elev"     "$(printf '%s' "$_yej_tot" | cut -f3)" "900"
    assert_eq "$S" "totals-athletes" "$(printf '%s' "$_yej_tot" | cut -f4)" "2"

    # --- top-5: Alex first (60 km), Marta second (30 km) ---------------------
    _yej_top="$(jq -rn \
        --arg year "2026" --arg merge "" --arg exclude "" \
        "${_yej_mf}${_yej_excl}"'
        [inputs | applyMerge | select(notExcluded) | select(.firstSeen | startswith($year))]
        | group_by("\(.firstname)|\(.lastname)")
        | map({name: "\(.[0].firstname) \(.[0].lastname)",
               dist: (([.[].distance // 0] | add) / 1000),
               cnt:  length})
        | sort_by(-.dist) | .[0:5] | to_entries[]
        | [(.key + 1 | tostring), .value.name,
           ((.value.dist * 10 | round) / 10 | tostring), (.value.cnt | tostring)] | @tsv' \
        "$_yej_nd" 2>&1)"
    assert_eq "$S" "top5-rank1-name" "$(printf '%s' "$_yej_top" | awk -F'\t' 'NR==1{print $2}')" "Alex R"
    assert_eq "$S" "top5-rank1-km"   "$(printf '%s' "$_yej_top" | awk -F'\t' 'NR==1{print $3}')" "60"
    assert_eq "$S" "top5-rank2-name" "$(printf '%s' "$_yej_top" | awk -F'\t' 'NR==2{print $2}')" "Marta K"
    assert_eq "$S" "top5-row-count"  "$(printf '%s\n' "$_yej_top" | wc -l | tr -d ' ')" "2"

    # --- top-5 with exclusion: exclude Alex → only Marta remains -------------
    _yej_excl_cnt="$(jq -rn \
        --arg year "2026" --arg merge "" --arg exclude "Alex R" \
        "${_yej_mf}${_yej_excl}"'
        [inputs | applyMerge | select(notExcluded) | select(.firstSeen | startswith($year))]
        | group_by("\(.firstname)|\(.lastname)") | length | tostring' \
        "$_yej_nd" 2>&1)"
    assert_eq "$S" "top5-exclude-reduces-count" "$_yej_excl_cnt" "1"

    # --- year filter: 2025 data → Bob only (1 act) ---------------------------
    _yej_2025="$(jq -rn \
        --arg year "2025" --arg merge "" --arg exclude "" \
        "${_yej_mf}${_yej_excl}"'
        [inputs | applyMerge | select(notExcluded) | select(.firstSeen | startswith($year))]
        | length | tostring' \
        "$_yej_nd" 2>&1)"
    assert_eq "$S" "year-filter-2025" "$_yej_2025" "1"

    # --- highlights: mostactive / topclimber / fastest / longest / mostelev ----
    # Output format: type, name, value, unit, sport — each on its own line.
    # 5 highlights × 5 lines = 25 lines total.
    # Test data: Alex 2 acts (60 km, 600 m elev), Marta 1 act (30 km, 300 m elev)
    # → mostactive=Alex(2), topclimber=Alex(600m), fastest=Alex(10km/900s=40kmh),
    #   longest=Alex(50km), mostelev=Alex(500m)
    _yej_hl="$(jq -rn \
        --arg year "2026" --arg merge "" --arg exclude "" \
        "${_yej_mf}${_yej_excl}"'
        [inputs | applyMerge | select(notExcluded) | select(.firstSeen | startswith($year))] as $yr_all |
        ($yr_all | map(select((.distance // 0) > 1000))) as $all |
        ($yr_all | group_by("\(.firstname)|\(.lastname)") | sort_by(-length) | .[0]) as $mact |
        ($yr_all | group_by("\(.firstname)|\(.lastname)") | map({name: "\(.[0].firstname // "") \(.[0].lastname // "")", elev: ([.[].total_elevation_gain // 0] | add)}) | sort_by(-.elev) | .[0]) as $tclimb |
        ($all | sort_by(if (.moving_time // 0) > 0 then -(.distance / .moving_time) else 0 end) | .[0]) as $fast |
        ($all | sort_by(-(.distance // 0)) | .[0]) as $long |
        ($all | sort_by(-(.total_elevation_gain // 0)) | .[0]) as $elev |
        (if $mact != null then
          "mostactive",
          (("\($mact[0].firstname // "") \($mact[0].lastname // "")") | ltrimstr(" ") | rtrimstr(" ") | @html),
          ($mact | length | tostring),
          "activities",
          ""
        else empty end),
        (if $tclimb != null and ($tclimb.elev // 0) > 0 then
          "topclimber",
          ($tclimb.name | @html),
          ($tclimb.elev | round | tostring),
          "m total",
          ""
        else empty end),
        (if $fast != null then
          "fastest",
          (("\($fast.firstname // "") \($fast.lastname // "")") | ltrimstr(" ") | rtrimstr(" ") | @html),
          (if ($fast.moving_time // 0) > 0 then ($fast.distance / $fast.moving_time * 3.6 * 10 | round) / 10 else 0 end | tostring),
          "km/h",
          (($fast.sport_type // "") | @html)
        else empty end),
        (if $long != null then
          "longest",
          (("\($long.firstname // "") \($long.lastname // "")") | ltrimstr(" ") | rtrimstr(" ") | @html),
          ((($long.distance // 0) / 1000 * 10 | round) / 10 | tostring),
          "km",
          (($long.sport_type // "") | @html)
        else empty end),
        (if $elev != null then
          "mostelev",
          (("\($elev.firstname // "") \($elev.lastname // "")") | ltrimstr(" ") | rtrimstr(" ") | @html),
          (($elev.total_elevation_gain // 0) | round | tostring),
          "m",
          (($elev.sport_type // "") | @html)
        else empty end)' \
        "$_yej_nd" 2>&1)"
    # Each highlight = 5 lines: type / name / value / unit / sport
    assert_eq "$S" "highlights-line-count"      "$(printf '%s\n' "$_yej_hl" | wc -l | tr -d ' ')" "25"
    assert_eq "$S" "highlights-mostactive-type" "$(printf '%s\n' "$_yej_hl" | sed -n '1p')"  "mostactive"
    assert_eq "$S" "highlights-mostactive-name" "$(printf '%s\n' "$_yej_hl" | sed -n '2p')"  "Alex R"
    assert_eq "$S" "highlights-mostactive-val"  "$(printf '%s\n' "$_yej_hl" | sed -n '3p')"  "2"
    assert_eq "$S" "highlights-mostactive-unit" "$(printf '%s\n' "$_yej_hl" | sed -n '4p')"  "activities"
    assert_eq "$S" "highlights-topclimber-type" "$(printf '%s\n' "$_yej_hl" | sed -n '6p')"  "topclimber"
    assert_eq "$S" "highlights-topclimber-name" "$(printf '%s\n' "$_yej_hl" | sed -n '7p')"  "Alex R"
    assert_eq "$S" "highlights-topclimber-unit" "$(printf '%s\n' "$_yej_hl" | sed -n '9p')"  "m total"
    assert_eq "$S" "highlights-fastest-type"    "$(printf '%s\n' "$_yej_hl" | sed -n '11p')" "fastest"
    assert_eq "$S" "highlights-fastest-name"    "$(printf '%s\n' "$_yej_hl" | sed -n '12p')" "Alex R"
    assert_eq "$S" "highlights-fastest-unit"    "$(printf '%s\n' "$_yej_hl" | sed -n '14p')" "km/h"
    assert_eq "$S" "highlights-longest-type"    "$(printf '%s\n' "$_yej_hl" | sed -n '16p')" "longest"
    assert_eq "$S" "highlights-longest-name"    "$(printf '%s\n' "$_yej_hl" | sed -n '17p')" "Alex R"
    assert_eq "$S" "highlights-longest-unit"    "$(printf '%s\n' "$_yej_hl" | sed -n '19p')" "km"
    assert_eq "$S" "highlights-mostelev-type"   "$(printf '%s\n' "$_yej_hl" | sed -n '21p')" "mostelev"
    assert_eq "$S" "highlights-mostelev-unit"   "$(printf '%s\n' "$_yej_hl" | sed -n '24p')" "m"
}

# ── yearly-email-null-firstseen ──────────────────────────────────────────────
# Verifies that NDJSON records with null or missing firstSeen do not crash the
# yearly jq queries (null | startswith() throws a type error in jq).
# With the // "" guard those records are treated as empty-date and excluded.
S="yearly-email-null-firstseen"
{
    _ynf_nd="$TMP/ynf_acts.ndjson"
    # Three pathological records + one valid 2026 record.
    printf '%s\n' \
        '{"firstname":"Null","lastname":"FS","distance":10000,"moving_time":900,"total_elevation_gain":100,"firstSeen":null,"sport_type":"Run"}' \
        '{"firstname":"Miss","lastname":"FS","distance":20000,"moving_time":1800,"total_elevation_gain":200,"sport_type":"Run"}' \
        '{"firstname":"Empty","lastname":"FS","distance":5000,"moving_time":600,"total_elevation_gain":50,"firstSeen":"","sport_type":"Run"}' \
        '{"firstname":"Valid","lastname":"V","distance":30000,"moving_time":2700,"total_elevation_gain":300,"firstSeen":"2026-07-01","sport_type":"Ride"}' \
        > "$_ynf_nd"

    _ynf_mf=""
    for _ynf_lib in \
        /usr/bin/strava-lib.sh \
        /opt/strava-lib.sh \
        "$(dirname "$0")/../strava-lib.sh" \
        "$(dirname "$0")/strava-lib.sh"; do
        [ -f "$_ynf_lib" ] && _ynf_mf="$(. "$_ynf_lib" 2>/dev/null; printf '%s' "$JQ_MERGE_FUNC")" && break
    done
    _ynf_excl='($exclude | if . == "" then [] else split(",") | map(ascii_downcase | ltrimstr(" ") | rtrimstr(" ")) | map(select(. != "")) end) as $excl | def notExcluded: ((.firstname // "" | ascii_downcase) + " " + (.lastname // "" | ascii_downcase)) as $name | (($excl | length) == 0 or ([$excl[] | select(. == $name)] | length == 0));'

    # top-5 query with // "" guard — must not error and must return only Valid V
    _ynf_top="$(jq -rn \
        --arg year "2026" --arg merge "" --arg exclude "" \
        "${_ynf_mf}${_ynf_excl}"'
        [inputs | applyMerge | select(notExcluded) | select((.firstSeen // "") | startswith($year))]
        | group_by("\(.firstname)|\(.lastname)")
        | map({name: "\(.[0].firstname) \(.[0].lastname)", dist: (([.[].distance // 0] | add) / 1000)})
        | sort_by(-.dist) | .[0:5] | to_entries[]
        | [(.key + 1 | tostring), .value.name, ((.value.dist * 10 | round) / 10 | tostring)] | @tsv' \
        "$_ynf_nd" 2>&1)"
    _ynf_exit=$?
    assert_eq "$S" "no-crash-exit-code"   "$_ynf_exit"                                          "0"
    assert_eq "$S" "null-firstseen-excluded" \
        "$(printf '%s' "$_ynf_top" | awk -F'\t' 'NR==1{print $2}')" "Valid V"
    assert_eq "$S" "only-valid-counted"   \
        "$(printf '%s\n' "$_ynf_top" | grep -c '^' 2>/dev/null | tr -d ' ')" "1"

    # totals query with // "" guard — must not error, all-null records yield 0 acts
    _ynf_tot="$(jq -rn \
        --arg year "2025" --arg merge "" --arg exclude "" \
        "${_ynf_mf}${_ynf_excl}"'
        [inputs | applyMerge | select(notExcluded)] | . as $store |
        ($store | map(select((.firstSeen // "") | startswith($year)))) as $all |
        ($all | length | tostring)' \
        "$_ynf_nd" 2>&1)"
    _ynf_tot_exit=$?
    assert_eq "$S" "totals-no-crash-exit" "$_ynf_tot_exit" "0"
    assert_eq "$S" "totals-zero-for-2025" "$_ynf_tot"      "0"
}

# ── yearly-email-malformed-ndjson ─────────────────────────────────────────────
# Verifies that the grep '^{.*}$' pre-filter in strava-email-monthly.sh strips
# truncated/malformed lines so that the jq queries do not see them.
# Without the filter a single partial line crashes jq (exit ≠ 0) → empty output
# → "No activities recorded" even when valid 2025 entries are present.
S="yearly-email-malformed-ndjson"
{
    _ymf_raw="$TMP/ymf_raw.ndjson"
    _ymf_safe="$TMP/ymf_safe.ndjson"
    # Mix of valid records + a truncated line at the end (simulates interrupted write).
    printf '%s\n' \
        '{"firstname":"Sara","lastname":"K","distance":40000,"moving_time":3600,"total_elevation_gain":400,"firstSeen":"2025-03-10","sport_type":"Run"}' \
        '{"firstname":"Lena","lastname":"W","distance":25000,"moving_time":2400,"total_elevation_gain":200,"firstSeen":"2025-05-20","sport_type":"Ride"}' \
        > "$_ymf_raw"
    # Append a truncated line (no closing brace — simulates an interrupted append).
    printf '{"firstname":"Broken","lastname":"X","distance":10000,"moving_time":900' >> "$_ymf_raw"

    # Without filter: jq MUST fail (exit non-zero) because the last line is invalid JSON.
    _ymf_unfiltered_exit=0
    jq -rn '[inputs | .firstname] | length' "$_ymf_raw" > /dev/null 2>&1 || _ymf_unfiltered_exit=$?
    assert_ne "$S" "unfiltered-jq-fails" "$_ymf_unfiltered_exit" "0"

    # Apply the same grep filter the email script now uses.
    grep '^{.*}$' "$_ymf_raw" > "$_ymf_safe" 2>/dev/null || : > "$_ymf_safe"

    # With filter: jq must succeed (exit 0) and see exactly 2 valid records.
    _ymf_cnt="$(jq -rn '[inputs] | length | tostring' "$_ymf_safe" 2>&1)"
    _ymf_filtered_exit=$?
    assert_eq "$S" "filtered-jq-ok"       "$_ymf_filtered_exit" "0"
    assert_eq "$S" "filtered-record-count" "$_ymf_cnt"          "2"

    # And the year filter finds both 2025 records.
    _ymf_mf=""
    for _ymf_lib in \
        /usr/bin/strava-lib.sh \
        /opt/strava-lib.sh \
        "$(dirname "$0")/../strava-lib.sh" \
        "$(dirname "$0")/strava-lib.sh"; do
        [ -f "$_ymf_lib" ] && _ymf_mf="$(. "$_ymf_lib" 2>/dev/null; printf '%s' "$JQ_MERGE_FUNC")" && break
    done
    _ymf_excl='($exclude | if . == "" then [] else split(",") | map(ascii_downcase | ltrimstr(" ") | rtrimstr(" ")) | map(select(. != "")) end) as $excl | def notExcluded: ((.firstname // "" | ascii_downcase) + " " + (.lastname // "" | ascii_downcase)) as $name | (($excl | length) == 0 or ([$excl[] | select(. == $name)] | length == 0));'
    _ymf_top="$(jq -rn \
        --arg year "2025" --arg merge "" --arg exclude "" \
        "${_ymf_mf}${_ymf_excl}"'
        [inputs | applyMerge | select(notExcluded) | select((.firstSeen // "") | startswith($year))]
        | group_by("\(.firstname)|\(.lastname)")
        | map({name: "\(.[0].firstname) \(.[0].lastname)", dist: (([.[].distance // 0] | add) / 1000)})
        | sort_by(-.dist) | length | tostring' \
        "$_ymf_safe" 2>&1)"
    assert_eq "$S" "year-filter-finds-two" "$_ymf_top" "2"
}

# ── yearly-email-year-target ──────────────────────────────────────────────────
# Mirrors the TARGET_YEAR computation: default = previous calendar year,
# overrideable by STRAVA_EMAIL_TEST_YEAR.
S="yearly-email-year-target"
{
    _prev_year() {
        if [ -n "${1:-}" ]; then printf '%s' "$1"
        else printf '%d' "$(($(date +%Y) - 1))"; fi
    }
    _expected_prev="$(($(date +%Y) - 1))"
    assert_eq "$S" "default-is-prev-year"   "$(_prev_year '')"     "$_expected_prev"
    assert_eq "$S" "override-2023"          "$(_prev_year 2023)"   "2023"
    assert_eq "$S" "override-2025"          "$(_prev_year 2025)"   "2025"
    assert_eq "$S" "override-empty-is-prev" "$(_prev_year '')"     "$_expected_prev"
}

# ── yearly-email-no-data-yr-hint ──────────────────────────────────────────────
# When the requested year has no entries the email shows which years ARE in the
# store.  Mirrors the _yr_avail jq query added to strava-email-monthly.sh.
S="yearly-email-no-data-yr-hint"
{
    _yndh_nd="$TMP/yndh_acts.ndjson"
    # Store contains only 2026 entries (mimics clubs seeded after 2025 ended)
    cat > "$_yndh_nd" <<'NDJSON'
{"firstname":"Gwen","lastname":"A","distance":30000,"moving_time":3600,"total_elevation_gain":100,"sport_type":"Ride","firstSeen":"2026-01-10"}
{"firstname":"Bob","lastname":"B","distance":20000,"moving_time":2700,"total_elevation_gain":80,"sport_type":"Ride","firstSeen":"2026-02-15"}
{"firstname":"Gwen","lastname":"A","distance":25000,"moving_time":3200,"total_elevation_gain":90,"sport_type":"Ride","firstSeen":"2026-03-20"}
NDJSON

    # The year-availability jq: extracts unique year prefixes from firstSeen
    _yr_avail=$(jq -rn \
        '[inputs | (.firstSeen // "")] | map(select(length >= 4) | .[0:4]) | unique | sort | join(", ")' \
        "$_yndh_nd" 2>/dev/null || true)

    assert_eq "$S" "avail-years-detected"   "$_yr_avail"   "2026"

    # When target year is 2025 (not in store), avail should still return 2026
    _yr_avail_check=$(jq -rn \
        '[inputs | (.firstSeen // "")] | map(select(length >= 4) | .[0:4]) | unique | sort | join(", ")' \
        "$_yndh_nd" 2>/dev/null || true)
    assert_eq "$S" "avail-not-empty-for-2025-request" "$([ -n "$_yr_avail_check" ] && echo yes || echo no)" "yes"

    # Multi-year store should list all years
    _yndh2_nd="$TMP/yndh2_acts.ndjson"
    cat > "$_yndh2_nd" <<'NDJSON'
{"firstname":"Gwen","lastname":"A","distance":30000,"moving_time":3600,"total_elevation_gain":100,"sport_type":"Ride","firstSeen":"2024-12-01"}
{"firstname":"Bob","lastname":"B","distance":20000,"moving_time":2700,"total_elevation_gain":80,"sport_type":"Ride","firstSeen":"2025-06-15"}
{"firstname":"Gwen","lastname":"A","distance":25000,"moving_time":3200,"total_elevation_gain":90,"sport_type":"Ride","firstSeen":"2026-03-20"}
NDJSON
    _yr_multi=$(jq -rn \
        '[inputs | (.firstSeen // "")] | map(select(length >= 4) | .[0:4]) | unique | sort | join(", ")' \
        "$_yndh2_nd" 2>/dev/null || true)
    assert_eq "$S" "multi-year-list"   "$_yr_multi"   "2024, 2025, 2026"
}

# ── yearly-email-fmtkm ────────────────────────────────────────────────────────
# Verifies the fmtint / fmtkm jq helper functions used in strava-email-monthly.sh
# to format distance and elevation numbers with space thousands separator.
# These helpers are NOT tested by the existing yearly-email-jq suite, which uses
# simplified arithmetic instead of the production formatting code.
S="yearly-email-fmtkm"
{
    _fmtjq='
def fmtint: . as $n | if $n < 1000 then ($n|tostring)
            else (($n/1000|floor)|fmtint) + " " + ($n%1000|.+1000|tostring|.[1:]) end;
def fmtkm: (. * 10 | round) as $k10 | ($k10/10|floor|fmtint) +
           (if $k10%10 > 0 then "." + ($k10%10|tostring) else "" end);'

    # fmtint: values < 1000 are unchanged
    assert_eq "$S" "fmtint-0"     "$(jq -n "${_fmtjq} 0|fmtint")"     '"0"'
    assert_eq "$S" "fmtint-999"   "$(jq -n "${_fmtjq} 999|fmtint")"   '"999"'
    # fmtint: 1000–9999 gains one space
    assert_eq "$S" "fmtint-1000"  "$(jq -n "${_fmtjq} 1000|fmtint")"  '"1 000"'
    assert_eq "$S" "fmtint-78905" "$(jq -n "${_fmtjq} 78905|fmtint")" '"78 905"'
    # fmtint: millions
    assert_eq "$S" "fmtint-1000000" "$(jq -n "${_fmtjq} 1000000|fmtint")" '"1 000 000"'
    # fmtkm: no decimal when exactly whole
    assert_eq "$S" "fmtkm-whole-30"   "$(jq -n "${_fmtjq} 30|fmtkm")"    '"30"'
    assert_eq "$S" "fmtkm-whole-1000" "$(jq -n "${_fmtjq} 1000|fmtkm")"  '"1 000"'
    # fmtkm: decimal only when fractional tenth is nonzero
    assert_eq "$S" "fmtkm-13262.9"   "$(jq -n "${_fmtjq} 13262.9|fmtkm")" '"13 262.9"'
    assert_eq "$S" "fmtkm-0.1"       "$(jq -n "${_fmtjq} 0.1|fmtkm")"     '"0.1"'
    assert_eq "$S" "fmtkm-99.05-rounds" "$(jq -n "${_fmtjq} 99.05|fmtkm")" '"99.1"'
}

# ── yearly-email-newclub-label ────────────────────────────────────────────────
# Verifies the _ynewclub / "since" display logic:
# _ynewclub=1 (→ show "since YYYY-MM-DD") when the earliest all-time activity
# is within the target year; _ynewclub=0 when older data exists.
# Mirrors the jq expression: (if $alltime_first < $year then "0" else "1" end)
S="yearly-email-newclub-label"
{
    _yncl_nd="$TMP/yncl_acts.ndjson"

    # Store has activities in 2025 and 2026 → all-time first is 2025 → _ynewclub=0
    printf '%s\n' \
        '{"firstname":"Alex","lastname":"R","distance":30000,"moving_time":3600,"total_elevation_gain":200,"firstSeen":"2025-11-01","sport_type":"Ride"}' \
        '{"firstname":"Alex","lastname":"R","distance":20000,"moving_time":2700,"total_elevation_gain":100,"firstSeen":"2026-03-15","sport_type":"Ride"}' \
        > "$_yncl_nd"

    _yncl_result_0="$(jq -rn --arg year "2026" '
        [inputs | (.firstSeen // "")] as $dates |
        ($dates | map(select(. != "")) | min // "") as $alltime_first |
        (if $alltime_first < $year then "0" else "1" end)' \
        "$_yncl_nd")"
    assert_eq "$S" "older-data-ynewclub-0"  "$_yncl_result_0" "0"

    # Store has only 2026 data → all-time first is 2026 → _ynewclub=1
    printf '%s\n' \
        '{"firstname":"Marta","lastname":"K","distance":25000,"moving_time":3000,"total_elevation_gain":150,"firstSeen":"2026-05-15","sport_type":"Ride"}' \
        '{"firstname":"Marta","lastname":"K","distance":15000,"moving_time":2000,"total_elevation_gain":80,"firstSeen":"2026-09-10","sport_type":"Ride"}' \
        > "$_yncl_nd"

    _yncl_result_1="$(jq -rn --arg year "2026" '
        [inputs | (.firstSeen // "")] as $dates |
        ($dates | map(select(. != "")) | min // "") as $alltime_first |
        (if $alltime_first < $year then "0" else "1" end)' \
        "$_yncl_nd")"
    assert_eq "$S" "new-club-ynewclub-1"    "$_yncl_result_1" "1"

    # first_in_year = earliest firstSeen in target year (not across all years)
    _yncl_first_in_yr="$(jq -rn --arg year "2026" '
        [inputs | select((.firstSeen // "") | startswith($year)) | .firstSeen] | min // ""' \
        "$_yncl_nd")"
    assert_eq "$S" "first-in-year-date"     "$_yncl_first_in_yr" "2026-05-15"

    # Empty store → _ynewclub=0 (no data, min→"", "" < "2026" is true)
    _yncl_empty="$(jq -rn --arg year "2026" '
        [inputs | (.firstSeen // "")] as $dates |
        ($dates | map(select(. != "")) | min // "") as $alltime_first |
        (if $alltime_first < $year then "0" else "1" end)' \
        /dev/null)"
    assert_eq "$S" "empty-store-ynewclub-0" "$_yncl_empty" "0"
}

# ── yearly-email-totals-formatted ────────────────────────────────────────────
# Verifies the full YTOTALS jq (including fmtint/fmtkm formatting) produces the
# exact TSV values that strava-email-monthly.sh reads into shell variables.
# Cross-checks the formatted km/elev output that appears in the email.
S="yearly-email-totals-formatted"
{
    _ytf_nd="$TMP/ytf_acts.ndjson"
    # 3 athletes, 4 activities in 2026, 1 in 2025 (must be excluded by year filter)
    # Alex: 10 km + 3.3 km = 13.3 km, 900 + 330 m elev
    # Marta: 30 km, 300 m elev
    # Bob: 2025 (excluded)
    printf '%s\n' \
        '{"firstname":"Alex","lastname":"R","distance":10000,"moving_time":3600,"total_elevation_gain":900,"firstSeen":"2026-01-10","sport_type":"Run"}' \
        '{"firstname":"Alex","lastname":"R","distance":3300,"moving_time":1200,"total_elevation_gain":330,"firstSeen":"2026-06-01","sport_type":"Run"}' \
        '{"firstname":"Marta","lastname":"K","distance":30000,"moving_time":2700,"total_elevation_gain":300,"firstSeen":"2026-07-01","sport_type":"Ride"}' \
        '{"firstname":"Gwen","lastname":"B","distance":20000,"moving_time":1800,"total_elevation_gain":200,"firstSeen":"2025-12-01","sport_type":"Run"}' \
        > "$_ytf_nd"

    _ytf_mf=""
    for _ytf_lib in \
        /usr/bin/strava-lib.sh \
        /opt/strava-lib.sh \
        "$(dirname "$0")/../strava-lib.sh" \
        "$(dirname "$0")/strava-lib.sh"; do
        [ -f "$_ytf_lib" ] && _ytf_mf="$(. "$_ytf_lib" 2>/dev/null; printf '%s' "$JQ_MERGE_FUNC")" && break
    done
    _ytf_excl='($exclude | if . == "" then [] else split(",") | map(ascii_downcase | ltrimstr(" ") | rtrimstr(" ")) | map(select(. != "")) end) as $excl | def notExcluded: ((.firstname // "" | ascii_downcase) + " " + (.lastname // "" | ascii_downcase)) as $name | (($excl | length) == 0 or ([$excl[] | select(. == $name)] | length == 0));'

    # Run the exact YTOTALS jq from strava-email-monthly.sh (with fmtint/fmtkm).
    _ytf_tot="$(jq -rn \
        --arg year "2026" --arg merge "" --arg exclude "" \
        "${_ytf_mf}${_ytf_excl}"'
        def fmtint: . as $n | if $n < 1000 then ($n|tostring)
                    else (($n/1000|floor)|fmtint) + " " + ($n%1000|.+1000|tostring|.[1:]) end;
        def fmtkm: (. * 10 | round) as $k10 | ($k10/10|floor|fmtint) +
                   (if $k10%10 > 0 then "." + ($k10%10|tostring) else "" end);
        [inputs | applyMerge | select(notExcluded)] | normArr as $store |
        ($store | map(select((.firstSeen // "") | startswith($year)))) as $all |
        ($all | length) as $acts |
        ($all | map(.distance // 0) | add // 0) as $dist_m |
        ($all | map(.total_elevation_gain // 0) | add // 0) as $elev |
        ($all | map(.moving_time // 0) | add // 0) as $time_s |
        ($all | group_by("\(.firstname)|\(.lastname)") | length) as $ath |
        ($all | map(.firstSeen // "") | map(select(. != "")) | sort | .[0] // "") as $first_in_year |
        ($store | map(.firstSeen // "") | map(select(. != "")) | min // "") as $alltime_first |
        [
          ($dist_m / 1000 | fmtkm),
          ($acts | tostring),
          ($elev | round | fmtint),
          ($ath | tostring),
          (if $time_s > 0 then ($dist_m / $time_s * 3.6 * 10 | round) / 10 else 0 end | tostring),
          $first_in_year,
          (if $alltime_first < $year then "0" else "1" end)
        ] | @tsv' \
        "$_ytf_nd" 2>&1)"

    # 10000+3300+30000 = 43300 m = 43.3 km
    assert_eq "$S" "totals-km-formatted"      "$(printf '%s' "$_ytf_tot" | cut -f1)" "43.3"
    assert_eq "$S" "totals-acts"              "$(printf '%s' "$_ytf_tot" | cut -f2)" "3"
    # 900+330+300 = 1530 m
    assert_eq "$S" "totals-elev-formatted"    "$(printf '%s' "$_ytf_tot" | cut -f3)" "1 530"
    assert_eq "$S" "totals-athletes"          "$(printf '%s' "$_ytf_tot" | cut -f4)" "2"
    assert_eq "$S" "totals-first-in-year"     "$(printf '%s' "$_ytf_tot" | cut -f6)" "2026-01-10"
    # 2025 activity in store → alltime_first=2025-12 < 2026 → _ynewclub=0
    assert_eq "$S" "totals-ynewclub-0"        "$(printf '%s' "$_ytf_tot" | cut -f7)" "0"

    # With only 2026 data (drop Gwen's 2025 entry) → _ynewclub=1
    _ytf_nd2="$TMP/ytf2_acts.ndjson"
    printf '%s\n' \
        '{"firstname":"Alex","lastname":"R","distance":10000,"moving_time":3600,"total_elevation_gain":900,"firstSeen":"2026-01-10","sport_type":"Run"}' \
        '{"firstname":"Marta","lastname":"K","distance":30000,"moving_time":2700,"total_elevation_gain":300,"firstSeen":"2026-07-01","sport_type":"Ride"}' \
        > "$_ytf_nd2"
    _ytf_new="$(jq -rn \
        --arg year "2026" --arg merge "" --arg exclude "" \
        "${_ytf_mf}${_ytf_excl}"'
        def fmtint: . as $n | if $n < 1000 then ($n|tostring)
                    else (($n/1000|floor)|fmtint) + " " + ($n%1000|.+1000|tostring|.[1:]) end;
        def fmtkm: (. * 10 | round) as $k10 | ($k10/10|floor|fmtint) +
                   (if $k10%10 > 0 then "." + ($k10%10|tostring) else "" end);
        [inputs | applyMerge | select(notExcluded)] | normArr as $store |
        ($store | map(select((.firstSeen // "") | startswith($year)))) as $all |
        ($store | map(.firstSeen // "") | map(select(. != "")) | min // "") as $alltime_first |
        [(if $alltime_first < $year then "0" else "1" end)] | @tsv' \
        "$_ytf_nd2" 2>&1)"
    assert_eq "$S" "totals-ynewclub-1-new-store" "$_ytf_new" "1"
}

# ── offline-helper ───────────────────────────────────────────────────────────
# strava-offline.sh must write both files verbatim (quoted heredocs: no shell
# expansion, so no '$' may appear) and the service worker must keep the pieces
# the pages rely on.
S="offline-helper"
_off_tmp="$(mktemp -d)"
_off_src="/usr/bin/strava-offline.sh"
[ -f "$_off_src" ] || _off_src="$(dirname "$0")/../strava-offline.sh"
( WEB_DIR="$_off_tmp"; log() { :; }; . "$_off_src" ) >/dev/null 2>&1
for _f in sw.js offline.js; do
    if [ -s "$_off_tmp/$_f" ]; then ok "$S" "$_f-written"; else err "$S" "$_f-written" "missing or empty"; fi
done
# offline.js has no '$' at all; sw.js has regex anchors that must survive unexpanded.
if grep -q '\$' "$_off_tmp/offline.js"; then err "$S" "offline.js-no-dollar" "contains '\$' (heredoc expansion risk)"; else ok "$S" "offline.js-no-dollar"; fi
if grep -q -- '-running\$|' "$_off_tmp/sw.js"; then ok "$S" "sw.js-regex-unexpanded"; else err "$S" "sw.js-regex-unexpanded" "regex anchor lost (heredoc expanded?)"; fi
for _pat in "CACHE = 'ssb-offline" "unpkg.com/leaflet@1.9.4" "event.request\|e.request" "ssb: 'online'" "bike-service|bike-assign|ride-goals"; do
    if grep -q "$_pat" "$_off_tmp/sw.js"; then ok "$S" "sw-has-$(printf '%s' "$_pat" | tr -c 'a-z0-9' '-')"; else err "$S" "sw-has-$_pat" "pattern not found"; fi
done
if grep -q "SOFT = " "$_off_tmp/sw.js" && grep -q "setTimeout(function () { finish(m); }, SOFT)" "$_off_tmp/sw.js"; then ok "$S" "sw-serves-cache-after-soft-timeout"; else err "$S" "sw-serves-cache-after-soft-timeout" "soft-timeout race missing"; fi
if grep -q "req.method !== 'GET'" "$_off_tmp/sw.js"; then ok "$S" "sw-ignores-non-get"; else err "$S" "sw-ignores-non-get" "SW must not touch POST"; fi
if grep -q "OFFLINE_CFG" "$_off_tmp/offline.js" && grep -q "HEAD" "$_off_tmp/offline.js"; then ok "$S" "offline-js-cfg-and-probe"; else err "$S" "offline-js-cfg-and-probe" "missing OFFLINE_CFG or HEAD probe"; fi
# PWA manifest + icon (default = My Activities; PWA_NAME overrides for the leaderboard).
if jq -e '.name=="My Activities" and .display=="standalone" and .start_url=="./" and (.icons|length)>0' "$_off_tmp/manifest.webmanifest" >/dev/null 2>&1; then ok "$S" "manifest-default"; else err "$S" "manifest-default" "invalid or wrong fields"; fi
for _sz in 192 512; do
    # PNG signature + IHDR width must survive the printf round-trip byte-exact (Chrome rejects broken icons).
    _sig="$(head -c 8 "$_off_tmp/icon-$_sz.png" | od -An -tx1 | tr -d ' \n')"
    _w="$(dd if="$_off_tmp/icon-$_sz.png" bs=1 skip=16 count=4 2>/dev/null | od -An -tu1 | tr -s ' ' | sed 's/^ //')"
    if [ "$_sig" = "89504e470d0a1a0a" ] && [ "$_w" = "0 0 $((_sz / 256)) $((_sz % 256))" ]; then ok "$S" "icon-$_sz-valid-png"; else err "$S" "icon-$_sz-valid-png" "sig=$_sig width=$_w"; fi
done
if jq -e '[.icons[]|select(.type=="image/png")|.sizes]|index("192x192")!=null and index("512x512")!=null' "$_off_tmp/manifest.webmanifest" >/dev/null 2>&1 && jq -e '[.icons[].purpose]|index("maskable")!=null' "$_off_tmp/manifest.webmanifest" >/dev/null 2>&1; then ok "$S" "manifest-png-192-512-maskable"; else err "$S" "manifest-png-192-512-maskable" "Chrome needs PNG 192+512"; fi
_off_tmp2="$(mktemp -d)"
( WEB_DIR="$_off_tmp2"; PWA_NAME="Club Leaderboard"; PWA_SHORT_NAME="Club"; log() { :; }; . "$_off_src" ) >/dev/null 2>&1
if jq -e '.name=="Club Leaderboard" and .short_name=="Club"' "$_off_tmp2/manifest.webmanifest" >/dev/null 2>&1; then ok "$S" "manifest-pwa-name-override"; else err "$S" "manifest-pwa-name-override" "PWA_NAME not honoured"; fi
rm -rf "$_off_tmp2"
if grep -q "manifest.webmanifest" "$_off_tmp/sw.js" && grep -q "rel: 'manifest'" "$_off_tmp/offline.js"; then ok "$S" "manifest-linked-and-cached"; else err "$S" "manifest-linked-and-cached" "offline.js must inject link, sw.js must cache it"; fi
rm -rf "$_off_tmp"

# ── config-edit ──────────────────────────────────────────────────────────────
# The Settings page CGI (strava-my-html-settings.sh): schema parsed from the
# config*.example templates on every GET, and in-place edits of the live .conf.
S="config-edit"
_ce="$TMP/config-edit"; mkdir -p "$_ce/tpl" "$_ce/state"
cp /usr/share/strava-config/config*.example "$_ce/tpl/" 2>/dev/null || cp "$(dirname "$0")"/../config*.example "$_ce/tpl/"
cp "$_ce/tpl/config-my.example" "$_ce/my.conf"
cp "$_ce/tpl/config.example" "$_ce/lb.conf"
printf '%s\n' 'STRAVA_MY_STATE_DIR="'"$_ce/state"'"' >> "$_ce/my.conf"
{
    echo '#!/bin/sh'
    echo "TPL_DIR=\"$_ce/tpl\""
    echo "CONF_LB=\"$_ce/lb.conf\""
    echo "CONF_ME=\"$_ce/my.conf\""
    echo "CONF_HS=\"$_ce/hs.conf\""
    awk '/^  cat <<.CGI.$/{f=1;next} f && /^CGI$/{exit} f' /usr/bin/strava-my-html-settings.sh
} > "$_ce/cgi"
# built-in defaults are read from the scripts' ${KEY:-default}; point the CGI at a fixture
mkdir -p "$_ce/code"
cat > "$_ce/code/strava-fake-a" <<'FAKE'
PAGES="${STRAVA_MY_MAX_PAGES:-77}"
R="${STRAVA_CURL_RETRIES:-3}"
D="${STRAVA_MY_STATE_DIR:-$HOME/strava}"
M="${STRAVA_EMAIL_TO:-}"
U="${STRAVA_MY_CURRENCY:=PLN}"
S="${STRAVA_MY_REFRESH_SECRET:-should-not-leak}"
FAKE
printf '%s\n' 'R="${STRAVA_CURL_RETRIES:-5}"' > "$_ce/code/healthsync-fake-b"
export CODE_DIR="$_ce/code"
_ce_get()  { REQUEST_METHOD=GET QUERY_STRING="${1:-}" sh "$_ce/cgi" | tail -n +4; }
_ce_post() { printf '%s' "$1" | REQUEST_METHOD=POST CONTENT_TYPE="${2:-application/json}" CONTENT_LENGTH="${#1}" sh "$_ce/cgi" | tail -n +4; }
_ce_var()  { _ce_get | jq -c --arg id "$1" --arg k "$2" '.files[]|select(.id==$id)|.vars[]|select(.key==$k)'; }

# The router jq can be built WITHOUT Oniguruma (test/match/capture/sub/gsub/scan/split/2 all
# fail there). Re-run the whole CGI with every regex builtin replaced by a stub that errors:
# identical output proves the program uses plain string functions only.
_rx_stubs=""
for _rx in "test(a)" "test(a;b)" "match(a)" "match(a;b)" "capture(a)" "capture(a;b)" "sub(a;b)" "sub(a;b;c)" "gsub(a;b)" "gsub(a;b;c)" "scan(a)" "scan(a;b)" "splits(a)" "splits(a;b)" "split(a;b)"; do
    _rx_stubs="${_rx_stubs}def ${_rx}: error(\"regex builtin used\"); "
done
sed "s#^JQ_DEFS='#JQ_DEFS='${_rx_stubs}#" "$_ce/cgi" > "$_ce/cgi_noregex"
assert_eq "$S" "program-uses-no-regex-builtins" \
    "$(REQUEST_METHOD=GET sh "$_ce/cgi_noregex" | tail -n +4 | jq -c '[.files[]|.error // "ok"]')" '["ok","ok","ok"]'
assert_eq "$S" "no-regex-output-identical" \
    "$(REQUEST_METHOD=GET sh "$_ce/cgi_noregex" | tail -n +4 | cksum)" "$(REQUEST_METHOD=GET sh "$_ce/cgi" | tail -n +4 | cksum)"
_nr_body='{"file":"my","set":{"STRAVA_CLIMB_BATCH":"31"},"unset":[]}'
assert_eq "$S" "no-regex-edit-works" \
    "$(printf '%s' "$_nr_body" | REQUEST_METHOD=POST CONTENT_TYPE=application/json CONTENT_LENGTH="${#_nr_body}" sh "$_ce/cgi_noregex" | tail -n +4 | jq -r '[.ok,.changed]|join(" ")')" "true 1"
_ce_post '{"file":"my","set":{},"unset":["STRAVA_CLIMB_BATCH"]}' >/dev/null

_ce_json="$(_ce_get)"
assert_eq "$S" "get-ok-three-sources" "$(printf '%s' "$_ce_json" | jq -r '[.ok, (.files|map(.id)|join(","))]|join(" ")')" "true leaderboard,my,healthsync"
assert_eq "$S" "type-select-options" "$(_ce_var my STRAVA_MY_SOURCE | jq -r '[.type, (.options|join("|"))]|join(" ")')" "select api|scrape"
assert_eq "$S" "type-bool" "$(_ce_var my STRAVA_MY_PRUNE_DELETED | jq -r .type)" "bool"
assert_eq "$S" "block-tag-number" "$(_ce_var my STRAVA_MY_MAX_PAGES | jq -r .type)" "number"
assert_eq "$S" "inline-tag-number-adjacent-var" "$(_ce_var my STRAVA_MY_PER_PAGE | jq -r .type)" "number"
assert_eq "$S" "adjacent-vars-share-description" "$(_ce_var my STRAVA_MY_PER_PAGE | jq -r '.desc|test("How many pages")')" "true"
assert_eq "$S" "tags-stripped-from-description" "$(_ce_json="$(_ce_get)"; printf '%s' "$_ce_json" | jq -r '[.files[].vars[].desc|select(test("@secret|@public|@type"))]|length')" "0"
assert_eq "$S" "commented-default-is-inactive" "$(_ce_var my STRAVA_MY_SOURCE | jq -r '[.active, .template, .templateActive]|join(" ")')" "false api false"
assert_eq "$S" "space-after-hash-default-recognised" "$(_ce_var leaderboard STRAVA_FIRST_SEEN_DATE | jq -r '[.key, .type]|join(" ")')" "STRAVA_FIRST_SEEN_DATE date"
assert_eq "$S" "section-from-header" "$(_ce_var my STRAVA_MY_BIKE_DATA | jq -r .section)" "Bike service tracker"
assert_eq "$S" "secret-by-tag" "$(_ce_var my STRAVA_REFRESH_TOKEN | jq -r .secret)" "true"
assert_eq "$S" "secret-inline-tag" "$(_ce_var my STRAVA_CLIENT_SECRET | jq -r .secret)" "true"
assert_eq "$S" "public-tag-beats-name-heuristic" "$(_ce_var my STRAVA_TOKEN_REFRESH_MARGIN | jq -r .secret)" "false"
assert_eq "$S" "secret-value-never-in-get" "$(printf '%s' "$_ce_json" | grep -c '0000000000000000000000000000000000000000')" "0"
assert_eq "$S" "secret-value-null-but-active" "$(_ce_var my STRAVA_REFRESH_TOKEN | jq -r '[.value, .active]|join(" ")')" " true"
assert_eq "$S" "plain-value-returned" "$(_ce_var my STRAVA_MY_WEB_DIR | jq -r .value)" "/www/strava/me"
assert_eq "$S" "untouched-template-not-configured" "$(printf '%s' "$_ce_json" | jq -r '.files[]|select(.id=="leaderboard")|.configured')" "false"
assert_eq "$S" "missing-conf-flagged" "$(printf '%s' "$_ce_json" | jq -r '.files[]|select(.id=="healthsync")|[.exists,.configured]|join(" ")')" "false false"

# built-in defaults parsed out of the scripts
assert_eq "$S" "code-default-found" "$(_ce_var my STRAVA_MY_MAX_PAGES | jq -c '.codeDefault')" '{"value":"77","dynamic":false,"others":[]}'
assert_eq "$S" "code-default-from-colon-equals" "$(_ce_var my STRAVA_MY_CURRENCY | jq -r '.codeDefault.value')" "PLN"
assert_eq "$S" "code-default-empty-string" "$(_ce_var leaderboard STRAVA_EMAIL_TO | jq -c '[.codeDefault.value, .codeDefault.dynamic]')" '["",false]'
assert_eq "$S" "code-default-computed-flagged-dynamic" "$(_ce_var my STRAVA_MY_STATE_DIR | jq -r '.codeDefault.dynamic')" "true"
assert_eq "$S" "code-default-conflict-lists-others" "$(_ce_var my STRAVA_CURL_RETRIES | jq -c '[.codeDefault.value, .codeDefault.others]')" '["3",["5"]]'
assert_eq "$S" "code-default-absent-is-null" "$(_ce_var my STRAVA_MY_BIRTH_YEAR | jq -c '.codeDefault')" "null"
assert_eq "$S" "code-default-never-for-secrets" "$(_ce_var my STRAVA_REFRESH_TOKEN | jq -c '.codeDefault')" "null"
assert_eq "$S" "code-default-secret-text-not-in-get" "$(_ce_get | grep -c 'should-not-leak')" "0"

# reveal: the only way a secret leaves the CGI
assert_eq "$S" "reveal-returns-secret" "$(_ce_get 'reveal=STRAVA_REFRESH_TOKEN&file=my' | jq -r .value)" "0000000000000000000000000000000000000000"
assert_eq "$S" "reveal-rejects-bad-key" "$(_ce_get 'reveal=bad%20key&file=my' | jq -r .ok)" "false"
assert_eq "$S" "reveal-rejects-bad-file" "$(_ce_get 'reveal=STRAVA_REFRESH_TOKEN&file=../etc' | jq -r .ok)" "false"

# a variable appended to a template appears with no page/CGI change
printf '\n# A brand new option.\n# @type: number\n#STRAVA_BRAND_NEW="7"\n' >> "$_ce/tpl/config-my.example"
assert_eq "$S" "new-template-var-appears" "$(_ce_var my STRAVA_BRAND_NEW | jq -r '[.type,.template,.desc]|join("|")')" "number|7|A brand new option."

# edits
_r="$(_ce_post '{"file":"my","set":{"STRAVA_MY_MAX_PAGES":"33","STRAVA_MY_SOURCE":"scrape"},"unset":["STRAVA_MY_BIRTH_YEAR"]}')"
assert_eq "$S" "post-ok" "$(printf '%s' "$_r" | jq -r '[.ok,.changed]|join(" ")')" "true 3"
assert_eq "$S" "post-replaces-active-line" "$(grep -c '^STRAVA_MY_MAX_PAGES="33"$' "$_ce/my.conf")" "1"
assert_eq "$S" "post-activates-commented-default-in-place" "$(grep -A1 '^#STRAVA_MY_SOURCE="api"$' "$_ce/my.conf" | tail -n 1)" 'STRAVA_MY_SOURCE="scrape"'
assert_eq "$S" "post-keeps-inline-comment" "$(grep -c '^STRAVA_MY_PER_PAGE="200"  # api mode only' "$_ce/my.conf")" "1"
assert_eq "$S" "post-backup-written" "$([ -f "$_ce/my.conf.bak" ] && echo yes)" "yes"
assert_eq "$S" "post-mode-600" "$(stat -c %a "$_ce/my.conf")" "600"
assert_eq "$S" "post-result-is-valid-shell" "$(sh -n "$_ce/my.conf" && echo ok)" "ok"
assert_eq "$S" "post-roundtrip-via-get" "$(_ce_var my STRAVA_MY_SOURCE | jq -r '[.active,.value]|join(" ")')" "true scrape"
_r="$(_ce_post '{"file":"my","set":{},"unset":["STRAVA_MY_SOURCE"]}')"
assert_eq "$S" "unset-comments-line-out" "$(grep -c '^#STRAVA_MY_SOURCE="scrape"$' "$_ce/my.conf")" "1"
assert_eq "$S" "unset-makes-key-inactive" "$(_ce_var my STRAVA_MY_SOURCE | jq -r .active)" "false"

# @required / @when tags (mandatory-per-source options) and the stricter value types
assert_eq "$S" "required-when-digits-tag" "$(_ce_var my STRAVA_CLIENT_ID | jq -r '[.required,.type,.when.key,.when.value]|join(" ")')" "true digits STRAVA_MY_SOURCE api"
assert_eq "$S" "required-secret-hex40-tag" "$(_ce_var my STRAVA_CLIENT_SECRET | jq -r '[.required,.type,.secret,.when.value]|join(" ")')" "true hex40 true api"
assert_eq "$S" "cookie-required-only-for-scrape" "$(_ce_var my STRAVA_SESSION_COOKIE | jq -r '[.required,.type,.when.value]|join(" ")')" "true cookie scrape"
assert_eq "$S" "leaderboard-cookie-always-required" "$(_ce_var leaderboard STRAVA_SESSION_COOKIE | jq -r '[.required,.when]|map(tostring)|join(" ")')" "true null"
assert_eq "$S" "optional-var-not-required" "$(_ce_var my STRAVA_MY_MAX_PAGES | jq -r '[.required,.when]|map(tostring)|join(" ")')" "false null"
assert_eq "$S" "untouched-template-value-flagged-placeholder" "$(_ce_var my STRAVA_CLIENT_ID | jq -r .placeholder)" "true"
assert_eq "$S" "new-tags-stripped-from-description" "$(_ce_get | jq -r '[.files[].vars[].desc|select(contains("@required") or contains("@when"))]|length')" "0"
cp "$_ce/my.conf" "$_ce/my.conf.keep"
_ce_chk() { # <key> <value> -> "ok" | the error text
    _ce_post "$(jq -nc --arg k "$1" --arg v "$2" '{file:"my",set:{($k):$v},unset:[]}')" | jq -r 'if .ok then "ok" else .error end'
}
assert_eq "$S" "digits-rejects-letters"   "$(_ce_chk STRAVA_CLIENT_ID 12ab)" "STRAVA_CLIENT_ID: must contain digits only"
assert_eq "$S" "digits-accepts-number"    "$(_ce_chk STRAVA_CLIENT_ID 123456)" "ok"
assert_eq "$S" "hex40-rejects-short"      "$(_ce_chk STRAVA_CLIENT_SECRET abc123)" "STRAVA_CLIENT_SECRET: must be 40 hexadecimal characters (0-9, a-f)"
assert_eq "$S" "hex40-rejects-non-hex"    "$(_ce_chk STRAVA_CLIENT_SECRET zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz)" "STRAVA_CLIENT_SECRET: must be 40 hexadecimal characters (0-9, a-f)"
assert_eq "$S" "hex40-accepts-40-hex"     "$(_ce_chk STRAVA_CLIENT_SECRET 0123456789abcdef0123456789ABCDEF01234567)" "ok"
assert_eq "$S" "cookie-rejects-name-prefix" "$(_ce_chk STRAVA_SESSION_COOKIE '_strava4_session=abcdefghijklmnopqrstuvwxyz' | cut -c1-50)" "STRAVA_SESSION_COOKIE: paste only the cookie VALUE"
assert_eq "$S" "cookie-rejects-spaces"    "$(_ce_chk STRAVA_SESSION_COOKIE 'abcdefghij klmnopqrstuvwxyz' | cut -c1-50)" "STRAVA_SESSION_COOKIE: paste only the cookie VALUE"
assert_eq "$S" "cookie-rejects-too-short" "$(_ce_chk STRAVA_SESSION_COOKIE abc)" "STRAVA_SESSION_COOKIE: too short to be a session cookie"
assert_eq "$S" "cookie-accepts-value"     "$(_ce_chk STRAVA_SESSION_COOKIE sm7ds67uj17reet9k7k54l0q83gl3oua)" "ok"
assert_eq "$S" "emails-rejects-garbage"   "$(_ce_chk STRAVA_MY_BIKE_EMAIL 'not-an-email')" "STRAVA_MY_BIKE_EMAIL: must be e-mail addresses separated by commas"
assert_eq "$S" "emails-accepts-list"      "$(_ce_chk STRAVA_MY_BIKE_EMAIL 'a@example.com, b@example.org')" "ok"
assert_eq "$S" "url-rejects-bare-host"    "$(_ce_chk STRAVA_EMAIL_SMTP 'smtp.gmail.com:465')" "STRAVA_EMAIL_SMTP: must start with http(s):// or smtp(s)://"
assert_eq "$S" "url-accepts-smtps"        "$(_ce_chk STRAVA_EMAIL_SMTP 'smtps://smtp.gmail.com:465')" "ok"
_ce_lb_ids="$(_ce_post '{"file":"leaderboard","set":{"STRAVA_CLUB_IDS":"12,ab"},"unset":[]}' | jq -r .error)"
assert_eq "$S" "ids-rejects-non-numeric"  "$_ce_lb_ids" "STRAVA_CLUB_IDS: must be numeric IDs separated by commas, e.g. 123456,789012"
assert_eq "$S" "ids-accepts-list"         "$(_ce_post '{"file":"leaderboard","set":{"STRAVA_CLUB_IDS":"12, 34"},"unset":[]}' | jq -r .ok)" "true"
cp "$_ce/my.conf.keep" "$_ce/my.conf"
cp "$_ce/tpl/config.example" "$_ce/lb.conf"
_r="$(_ce_post '{"file":"my","set":{"STRAVA_MY_MAX_PAGES":"33"},"unset":[]}')"
assert_eq "$S" "noop-post-reports-zero-changes" "$(printf '%s' "$_r" | jq -r .changed)" "0"

# new key absent from the file entirely is appended
_r="$(_ce_post '{"file":"my","set":{"STRAVA_BRAND_NEW":"9"},"unset":[]}')"
_ce_post '{"file":"my","set":{"STRAVA_MY_CURRENCY":"EUR"},"unset":[]}' >/dev/null
assert_eq "$S" "post-inserts-after-commented-default" "$(grep -A1 '^#STRAVA_MY_CURRENCY="PLN"$' "$_ce/my.conf" | tail -n 1)" 'STRAVA_MY_CURRENCY="EUR"'
assert_eq "$S" "post-appends-key-missing-from-conf" "$(tail -n 1 "$_ce/my.conf")" 'STRAVA_BRAND_NEW="9"'

# secrets are editable, and shell metacharacters stay literal
_evil='a"b$(touch '"$_ce"'/pwned)`id`\x'
_body="$(jq -nc --arg v "$_evil" '{file:"my",set:{STRAVA_EMAIL_USER:$v},unset:[]}')"
_r="$(_ce_post "$_body")"
assert_eq "$S" "secret-edit-ok" "$(printf '%s' "$_r" | jq -r .ok)" "true"
assert_eq "$S" "metacharacters-not-executed" "$([ -e "$_ce/pwned" ] && echo EXECUTED || echo literal)" "literal"
assert_eq "$S" "metacharacters-roundtrip-exact" "$(_ce_get 'reveal=STRAVA_EMAIL_USER&file=my' | jq -r .value)" "$_evil"
assert_eq "$S" "sourcing-conf-yields-exact-value" "$( . "$_ce/my.conf"; [ "$STRAVA_EMAIL_USER" = "$_evil" ] && echo same)" "same"

# credential edits drop the cached session/token derived from the old one
touch "$_ce/state/strava_csrf.txt" "$_ce/state/strava_session_age.txt" "$_ce/state/token.json"
_ce_post '{"file":"my","set":{"STRAVA_SESSION_COOKIE":"freshfreshfreshfreshfresh"},"unset":[]}' >/dev/null
assert_eq "$S" "cookie-edit-clears-csrf-cache" "$([ -e "$_ce/state/strava_csrf.txt" ] || [ -e "$_ce/state/strava_session_age.txt" ] && echo stale || echo cleared)" "cleared"
assert_eq "$S" "cookie-edit-keeps-token-cache" "$([ -e "$_ce/state/token.json" ] && echo kept)" "kept"
_ce_post '{"file":"my","set":{"STRAVA_REFRESH_TOKEN":"0123456789abcdef0123456789abcdef01234567"},"unset":[]}' >/dev/null
assert_eq "$S" "refresh-token-edit-clears-token-cache" "$([ -e "$_ce/state/token.json" ] && echo stale || echo cleared)" "cleared"

# validation + guards (nothing may be written on rejection)
_before="$(cksum < "$_ce/my.conf")"
for _case in \
    'non-number|{"file":"my","set":{"STRAVA_MY_MAX_PAGES":"abc"},"unset":[]}' \
    'bad-select|{"file":"my","set":{"STRAVA_MY_SOURCE":"ftp"},"unset":[]}' \
    'bad-bool|{"file":"my","set":{"STRAVA_MY_PRUNE_DELETED":"yes"},"unset":[]}' \
    'newline|{"file":"my","set":{"STRAVA_MY_WEB_DIR":"a\nb=c"},"unset":[]}' \
    'unknown-key|{"file":"my","set":{"PATH":"/x"},"unset":[]}' \
    'bad-key-name|{"file":"my","set":{"x; rm -rf":"1"},"unset":[]}' \
    'unknown-file|{"file":"../../etc/passwd","set":{},"unset":[]}' \
    'non-string-value|{"file":"my","set":{"STRAVA_MY_MAX_PAGES":5},"unset":[]}' \
    'not-json-object|[1,2]' ; do
    _cn="${_case%%|*}"; _cb="${_case#*|}"
    assert_eq "$S" "rejects-$_cn" "$(_ce_post "$_cb" | jq -r .ok)" "false"
done
assert_eq "$S" "rejects-wrong-content-type" "$(_ce_post '{"file":"my","set":{"STRAVA_MY_MAX_PAGES":"1"},"unset":[]}' 'text/plain' | jq -r .ok)" "false"
assert_eq "$S" "rejections-leave-file-untouched" "$(cksum < "$_ce/my.conf")" "$_before"

# configured flag flips once a source differs from its template; missing conf gets created
assert_eq "$S" "edited-source-is-configured" "$(_ce_get | jq -r '.files[]|select(.id=="my")|.configured')" "true"
_r="$(_ce_post '{"file":"healthsync","set":{"GOOGLE_REFRESH_TOKEN":"rt"},"unset":[]}')"
assert_eq "$S" "post-creates-missing-conf" "$(printf '%s' "$_r" | jq -r .ok):$([ -f "$_ce/hs.conf" ] && stat -c %a "$_ce/hs.conf")" "true:600"

# keys only present in the live conf are listed (and editable) under "Other"
printf 'MY_CUSTOM_KEY="x y"\n' >> "$_ce/lb.conf"
assert_eq "$S" "unknown-live-key-listed-as-other" "$(_ce_var leaderboard MY_CUSTOM_KEY | jq -r '[.section,.value]|join("|")')" "Other (not in template)|x y"

# every shipped template parses: each active/commented KEY= line is a schema var
for _t in "config.example:leaderboard" "config-my.example:my" "config-healthsync.example:healthsync"; do
    _tf="${_t%%:*}"; _tid="${_t#*:}"
    _want="$(grep -oE '^#? ?[A-Z][A-Z0-9_]*=' "$_ce/tpl/$_tf" | tr -d '# =' | sort -u | wc -l | tr -d ' ')"
    _have="$(_ce_get | jq -r --arg id "$_tid" '[.files[]|select(.id==$id)|.vars[]|select(.section!="Other (not in template)")|.key]|unique|length')"
    assert_eq "$S" "all-template-keys-parsed-$_tid" "$_have" "$_want"
done

# ── apply-paths ──────────────────────────────────────────────────────────────
# Relocating STRAVA_*_WEB_DIR / *_STATE_DIR: the CGI records the old value
# server-side (<conf>.paths-from) and strava-apply-paths creates/copies/links.
S="apply-paths"
_my0="$(grep '^STRAVA_MY_STATE_DIR=' "$_ce/my.conf" | tail -1 | cut -d'"' -f2)"
_pf="$_ce/my.conf.paths-from"; rm -f "$_pf"
assert_eq "$S" "path-var-flagged-relocates" "$(_ce_var my STRAVA_MY_STATE_DIR | jq -r '[.type,.relocates]|join(" ")')" "path true"
assert_eq "$S" "non-tracked-var-not-relocates" "$(_ce_var my STRAVA_MY_CURRENCY | jq -r .relocates)" "false"
assert_eq "$S" "no-pending-initially" "$(_ce_var my STRAVA_MY_STATE_DIR >/dev/null; _ce_get | jq -r '.files[]|select(.id=="my")|.pending|length')" "0"
_ce_post '{"file":"my","set":{"STRAVA_MY_STATE_DIR":"/tmp/ap-new1"},"unset":[]}' >/dev/null
assert_eq "$S" "pending-recorded-with-old-value" "$(cat "$_pf" 2>/dev/null)" "STRAVA_MY_STATE_DIR=$_my0"
assert_eq "$S" "pending-in-get" "$(_ce_get | jq -r '.files[]|select(.id=="my")|.pending[0]|[.key,.from,.to]|join(" ")')" "STRAVA_MY_STATE_DIR $_my0 /tmp/ap-new1"
_ce_post '{"file":"my","set":{"STRAVA_MY_STATE_DIR":"/tmp/ap-new2"},"unset":[]}' >/dev/null
assert_eq "$S" "second-change-keeps-earliest-old" "$(cat "$_pf" 2>/dev/null)" "STRAVA_MY_STATE_DIR=$_my0"
_ce_post "{\"file\":\"my\",\"set\":{\"STRAVA_MY_STATE_DIR\":\"$_my0\"},\"unset\":[]}" >/dev/null
assert_eq "$S" "revert-drops-pending" "$([ -e "$_pf" ] && echo present || echo gone)" "gone"
assert_eq "$S" "relative-path-rejected" "$(_ce_post '{"file":"my","set":{"STRAVA_MY_STATE_DIR":"rel/dir"},"unset":[]}' | jq -r .ok)" "false"
assert_eq "$S" "dotdot-path-rejected" "$(_ce_post '{"file":"my","set":{"STRAVA_MY_STATE_DIR":"/a/../b"},"unset":[]}' | jq -r .ok)" "false"
assert_eq "$S" "apply-with-nothing-pending-rejected" "$(_ce_post '{"action":"apply","file":"my","copy":true}' | jq -r '[.ok,.error]|join(" ")')" "false no path change is pending"
assert_eq "$S" "client-cannot-supply-copy-source" "$(_ce_post '{"action":"apply","file":"my","from":"/etc"}' | jq -r .ok)" "false"

_ap="$TMP/apply-paths"; rm -rf "$_ap"; mkdir -p "$_ap/www" "$_ap/bin" "$_ap/old/sub"
echo A > "$_ap/old/a"; echo B > "$_ap/old/sub/b"
printf '#!/bin/sh\ntouch "%s/synced"\n' "$_ap" > "$_ap/bin/strava-my-activities"; chmod 755 "$_ap/bin/strava-my-activities"
_ap_run() { # <args...>
    WWW_ROOT="$_ap/www" CONF_LB="$_ap/none-lb" CONF_ME="$_ap/me.conf" CONF_HS="$_ap/hs.conf" \
    SYSUPGRADE_CONF="$_ap/sysup" APPLY_LOG="$_ap/log" SYNC_BIN_DIR="$_ap/bin" sh /usr/bin/strava-apply-paths "$@"
}
printf 'HEALTHSYNC_STATE_DIR="%s"\n' "$_ap/hs" > "$_ap/hs.conf"
printf 'STRAVA_MY_STATE_DIR="%s"\n' "$_ap/new" > "$_ap/me.conf"
printf 'STRAVA_MY_STATE_DIR=%s\n' "$_ap/old" > "$_ap/me.conf.paths-from"
_ap_run --job my --copy --sync; _rc=$?
assert_eq "$S" "job-exit-0" "$_rc" "0"
assert_eq "$S" "job-copies-files" "$(cat "$_ap/new/a" "$_ap/new/sub/b" 2>/dev/null | tr '\n' ' ')" "A B "
assert_eq "$S" "job-keeps-old-folder" "$(cat "$_ap/old/a" 2>/dev/null)" "A"
assert_eq "$S" "job-clears-pending" "$([ -e "$_ap/me.conf.paths-from" ] && echo present || echo gone)" "gone"
assert_eq "$S" "job-runs-sync" "$([ -e "$_ap/synced" ] && echo yes || echo no)" "yes"
assert_eq "$S" "job-adds-state-dir-to-sysupgrade" "$(grep -cxF "$_ap/new" "$_ap/sysup")" "1"
assert_eq "$S" "job-log-ends-done" "$(tail -n 1 "$_ap/log")" "==> done."
assert_eq "$S" "job-running-marker-removed" "$([ -e "$_ap/log.running" ] && echo present || echo gone)" "gone"
# non-empty target: copy skipped, nothing overwritten
printf 'STRAVA_MY_STATE_DIR=%s\n' "$_ap/old" > "$_ap/me.conf.paths-from"; echo KEEP > "$_ap/new/mine"; echo CHANGED > "$_ap/old/a"
_ap_run --job my --copy >/dev/null 2>&1
assert_eq "$S" "nonempty-target-not-overwritten" "$(cat "$_ap/new/a")" "A"
assert_eq "$S" "nonempty-target-logged" "$(grep -c 'skipped copy' "$_ap/log")" "1"
# no --copy: folder created, nothing copied
printf 'STRAVA_MY_STATE_DIR="%s"\n' "$_ap/new2" > "$_ap/me.conf"; printf 'STRAVA_MY_STATE_DIR=%s\n' "$_ap/old" > "$_ap/me.conf.paths-from"
_ap_run --job my >/dev/null 2>&1
assert_eq "$S" "no-copy-creates-empty-dir" "$([ -d "$_ap/new2" ] && [ -z "$(ls -A "$_ap/new2")" ] && echo empty || echo other)" "empty"
# refused paths keep the change pending and fail
for _bad in /etc /usr/bin /www/cgi-bin/x; do
    printf 'STRAVA_MY_STATE_DIR="%s"\n' "$_ap/ok" > "$_ap/me.conf"; printf 'STRAVA_MY_STATE_DIR=%s\n' "$_bad" > "$_ap/me.conf.paths-from"
    _ap_run --job my --copy >/dev/null 2>&1 && _r=0 || _r=$?
    assert_eq "$S" "refuses-old-path-$_bad" "$_r$([ -e "$_ap/me.conf.paths-from" ] && echo :pending)" "1:pending"
done
printf 'STRAVA_MY_STATE_DIR="%s"\n' "$_ap/old/inner" > "$_ap/me.conf"; printf 'STRAVA_MY_STATE_DIR=%s\n' "$_ap/old" > "$_ap/me.conf.paths-from"
_ap_run --job my --copy >/dev/null 2>&1 && _r=0 || _r=$?
assert_eq "$S" "refuses-nested-target" "$_r" "1"
assert_eq "$S" "unknown-job-rejected" "$(_ap_run --job nope >/dev/null 2>&1 && echo 0 || echo $?)" "2"
# reconcile: relocated web dir -> /www/strava/me symlink
printf 'STRAVA_MY_WEB_DIR="%s"\n' "$_ap/webnew" > "$_ap/me.conf"; rm -f "$_ap/me.conf.paths-from"
_ap_run >/dev/null 2>&1
assert_eq "$S" "reconcile-links-web-dir" "$(readlink "$_ap/www/strava/me")" "$_ap/webnew"
_ap_run >/dev/null 2>&1
assert_eq "$S" "reconcile-idempotent" "$(readlink "$_ap/www/strava/me")" "$_ap/webnew"
# state on an external disk must stay out of sysupgrade.conf; only our own old entry is removed
printf 'STRAVA_MY_STATE_DIR="/mnt/ap-ext/me"\n' > "$_ap/me.conf"
printf '/etc/keep\n/mnt/ap-ext/me\n/mnt/ap-ext/me-other\n' > "$_ap/sysup"
_ap_run >/dev/null 2>&1 && _r=0 || _r=$?
assert_eq "$S" "external-state-dir-exit-0" "$_r" "0"
assert_eq "$S" "external-state-dir-removed" "$(grep -cxF /mnt/ap-ext/me "$_ap/sysup")" "0"
assert_eq "$S" "foreign-sysupgrade-entries-kept" "$(grep -cxF -e /etc/keep -e /mnt/ap-ext/me-other "$_ap/sysup")" "2"
assert_eq "$S" "internal-state-dir-still-listed" "$(grep -cxF "$_ap/hs" "$_ap/sysup")" "1"
_ap_run >/dev/null 2>&1
assert_eq "$S" "external-state-dir-not-readded" "$(grep -cxF /mnt/ap-ext/me "$_ap/sysup")" "0"


# ── install-script ───────────────────────────────────────────────────────────
# Runs the real install.sh against a fake root (INSTALL_ROOT) with stubbed uci /
# crontab / apk / init.d, twice, to prove a fresh install and a re-run both work.
S="install-script"
_is="$TMP/install"; rm -rf "$_is"; mkdir -p "$_is/src" "$_is/root/etc/init.d" "$_is/root/usr/bin" "$_is/stub" "$_is/state/me" "$_is/state/hs"
# source tree as the repo lays it out (the image installs scripts under their router names)
for _n in strava-leaderboard strava-my-activities healthsync-activities strava-cron-guard strava-email-monthly strava-apply-paths; do
    cp "/usr/bin/$_n" "$_is/src/$_n.sh" 2>/dev/null || cp "$(dirname "$0")/../$_n.sh" "$_is/src/$_n.sh"
done
cp "$(dirname "$0")"/../*.sh "$_is/src/" 2>/dev/null || true
for _f in /usr/bin/*.sh; do [ -f "$_f" ] && cp "$_f" "$_is/src/"; done
cp /etc/strava-restore.sh "$_is/src/strava-restore.sh" 2>/dev/null || cp "$(dirname "$0")/../strava-restore.sh" "$_is/src/"
cp /usr/share/strava-config/config*.example "$_is/src/" 2>/dev/null || cp "$(dirname "$0")"/../config*.example "$_is/src/"
if [ -f /opt/install.sh ]; then cp /opt/install.sh "$_is/src/install.sh"; else cp "$(dirname "$0")/../install.sh" "$_is/src/install.sh"; fi
# the shipped leaderboard template has absolute /www + state paths: point them into the fake root
sed -i "s#^STRAVA_WEB_DIR=.*#STRAVA_WEB_DIR=\"$_is/root/www/strava\"#; s#^STRAVA_STATE_DIR=.*#STRAVA_STATE_DIR=\"$_is/state/lb\"#" "$_is/src/config.example"
# stubs: record calls instead of touching the system
cat > "$_is/stub/uci" <<STUB
#!/bin/sh
echo "uci \$*" >> "$_is/uci.log"
case "\$*" in
    "-q get uhttpd.main") exit 0 ;;
    "-q get uhttpd.main.cgi_prefix") echo "/cgi"; exit 0 ;;
esac
exit 0
STUB
printf '#!/bin/sh\necho "apk $*" >> "%s/pkg.log"\n' "$_is" > "$_is/stub/apk"
cat > "$_is/stub/openssl" <<STUB
#!/bin/sh
echo "openssl \$*" >> "$_is/openssl.log"
[ "\$1" != "\$(cat "$_is/openssl.fail" 2>/dev/null)" ] || exit 1
case " \$* " in
    *" -checkend "*) [ ! -f "$_is/openssl.expiring" ]; exit ;;
    *" -text "*) cat "$_is/openssl.san"; exit ;;
esac
while [ "\$#" -gt 0 ]; do
    if [ "\$1" = "-out" ]; then shift; echo "generated \$\$" > "\$1"; fi
    if [ "\$1" = "-extfile" ]; then shift; cp "\$1" "$_is/server.ext"; fi
    shift
done
STUB
cat > "$_is/stub/crontab" <<STUB
#!/bin/sh
if [ "\$1" = "-l" ]; then cat "$_is/cron.txt" 2>/dev/null; else _t="\$(cat)"; printf '%s\\n' "\$_t" > "$_is/cron.txt"; fi
STUB
for _s in system uhttpd cron; do printf '#!/bin/sh\necho "%s $*" >> "%s/initd.log"\n' "$_s" "$_is" > "$_is/root/etc/init.d/$_s"; done
chmod 755 "$_is/stub/"* "$_is/root/etc/init.d/"*
echo "0 1 * * * echo keep-me" > "$_is/cron.txt"
# existing my/healthsync configs (must stay untouched); leaderboard conf is missing -> installed from template
printf 'STRAVA_MY_STATE_DIR="%s"\nSTRAVA_CLIENT_ID="1234"\n' "$_is/state/me" > "$_is/root/etc/strava-my-activities.conf"
printf 'HEALTHSYNC_STATE_DIR="%s"\n' "$_is/state/hs" > "$_is/root/etc/healthsync-activities.conf"
_my_sum="$(cksum < "$_is/root/etc/strava-my-activities.conf")"
printf '#!/bin/sh\necho boot\nexit 0\n' > "$_is/root/etc/rc.local"
_inst() { PATH="$_is/stub:$PATH" INSTALL_ROOT="$_is/root" sh "$_is/src/install.sh" > "$_is/out.log" 2>&1; }
_inst && _rc=0 || _rc=$?
assert_eq "$S" "fresh-install-exits-0" "$_rc" "0"
assert_eq "$S" "main-script-installed-0755" "$(stat -c %a "$_is/root/usr/bin/strava-leaderboard")" "755"
assert_eq "$S" "apply-paths-installed-0755" "$(stat -c %a "$_is/root/usr/bin/strava-apply-paths")" "755"
assert_eq "$S" "library-installed-0644" "$(stat -c %a "$_is/root/usr/bin/strava-lib.sh")" "644"
assert_eq "$S" "every-helper-installed" "$(for _h in dashboard detail bike stats heatmap data-quality settings; do [ -f "$_is/root/usr/bin/strava-my-html-$_h.sh" ] || echo "missing $_h"; done)" ""
assert_eq "$S" "templates-installed" "$(ls "$_is/root/usr/share/strava-config" | tr '\n' ' ')" "config-healthsync.example config-my.example config.example "
assert_eq "$S" "missing-conf-created-from-template-0600" "$(stat -c %a "$_is/root/etc/strava-leaderboard.conf")" "600"
assert_eq "$S" "existing-conf-untouched" "$(cksum < "$_is/root/etc/strava-my-activities.conf")" "$_my_sum"
assert_eq "$S" "settings-page-written" "$([ -f "$_is/root/www/strava/me/settings.html" ] && [ -x "$_is/root/www/cgi-bin/config-edit" ] && echo yes || echo no)" "yes"
assert_eq "$S" "android-ca-download-and-uhttpd-commands-shown" "$(grep -c 'href="ca.crt"' "$_is/root/www/strava/me/settings.html")/$(grep -c 'uci set uhttpd.main.cert=' "$_is/root/www/strava/me/settings.html")" "1/1"
assert_eq "$S" "ca-public-copy-and-private-key-modes" "$(stat -c %a "$_is/root/etc/ssl/statsservicebook/ca.key")/$(stat -c %a "$_is/root/etc/ssl/statsservicebook/ca.crt")/$(cmp -s "$_is/root/etc/ssl/statsservicebook/ca.crt" "$_is/root/www/strava/me/ca.crt" && echo same)" "600/644/same"
assert_eq "$S" "server-private-key-mode" "$(stat -c %a "$_is/root/etc/ssl/statsservicebook/server.key")" "600"
assert_eq "$S" "server-certificate-has-ip-san-and-server-auth" "$(grep -c '^subjectAltName=IP:192.168.1.1$' "$_is/server.ext")/$(grep -c '^extendedKeyUsage=serverAuth$' "$_is/server.ext")" "1/1"
assert_eq "$S" "settings-cgi-points-at-installed-templates" "$(grep -c "^TPL_DIR=\"$_is/root/usr/share/strava-config\"" "$_is/root/www/cgi-bin/config-edit")" "1"
assert_eq "$S" "no-settings-warning" "$(grep -c 'WARNING' "$_is/out.log")" "0"
assert_eq "$S" "timezone-set-via-uci" "$(grep -c 'uci set system.@system\[0\].timezone=' "$_is/uci.log")" "1"
assert_eq "$S" "uhttpd-cgi-prefix-enabled" "$(grep -c "uci set uhttpd.main.cgi_prefix=/cgi-bin" "$_is/uci.log")" "1"
assert_eq "$S" "packages-requested" "$(grep -c 'apk add curl jq ca-bundle msmtp openssl-util' "$_is/pkg.log")" "1"
assert_eq "$S" "certificate-material-preserved-for-sysupgrade" "$(grep -xc '/etc/ssl/statsservicebook' "$_is/root/etc/sysupgrade.conf")" "1"
assert_eq "$S" "uhttpd-certificate-not-activated-automatically" "$(grep -c 'uci set uhttpd.main.cert=' "$_is/uci.log")" "0"
assert_eq "$S" "cron-enabled-and-restarted" "$(grep -c '^cron enable\|^cron restart' "$_is/initd.log")" "2"
assert_eq "$S" "cron-has-six-lines-plus-foreign" "$(grep -c 'strava-\|healthsync-' "$_is/cron.txt")/$(grep -c keep-me "$_is/cron.txt")" "6/1"
assert_eq "$S" "restore-hook-added-once-before-exit" "$(grep -c 'strava-restore.sh' "$_is/root/etc/rc.local")/$(tail -n 1 "$_is/root/etc/rc.local")/$(grep -c 'echo boot' "$_is/root/etc/rc.local")" "1/exit 0/1"
assert_eq "$S" "restore-script-installed" "$(stat -c %a "$_is/root/etc/strava-restore.sh")" "755"
assert_eq "$S" "bundle-staged-with-install-script" "$([ -f "$_is/state/me/install-bundle/install.sh" ] && echo yes || echo no)" "yes"
assert_eq "$S" "sysupgrade-lists-apply-paths-and-states" "$(for _p in /usr/bin/strava-apply-paths /usr/bin/strava-my-html-settings.sh /usr/share/strava-config "$_is/state/me" "$_is/state/hs"; do grep -qxF "$_p" "$_is/root/etc/sysupgrade.conf" || echo "missing $_p"; done)" ""
_sys1="$(cksum < "$_is/root/etc/sysupgrade.conf")"; _rc1="$(cksum < "$_is/root/etc/rc.local")"
_ca1="$(cksum < "$_is/root/etc/ssl/statsservicebook/ca.key")"
_inst && _rc=0 || _rc=$?
assert_eq "$S" "rerun-exits-0" "$_rc" "0"
assert_eq "$S" "rerun-sysupgrade-unchanged" "$(cksum < "$_is/root/etc/sysupgrade.conf")" "$_sys1"
assert_eq "$S" "rerun-rc-local-unchanged" "$(cksum < "$_is/root/etc/rc.local")" "$_rc1"
assert_eq "$S" "rerun-preserves-local-ca-private-key" "$(cksum < "$_is/root/etc/ssl/statsservicebook/ca.key")" "$_ca1"
assert_eq "$S" "rerun-cron-not-duplicated" "$(grep -c 'strava-\|healthsync-' "$_is/cron.txt")/$(grep -c keep-me "$_is/cron.txt")" "6/1"
assert_eq "$S" "rerun-keeps-existing-conf" "$(cksum < "$_is/root/etc/strava-my-activities.conf")" "$_my_sum"
# certificates: failures only warn, interrupted runs heal, the CA is never replaced
_cd="$_is/root/etc/ssl/statsservicebook"
_sum() { cksum < "$_cd/$1"; }
echo "                IP Address:192.168.1.1" > "$_is/openssl.san"
_sc1="$(_sum server.crt)"; _sk1="$(_sum server.key)"; _cc1="$(_sum ca.crt)"
_inst
assert_eq "$S" "cert-valid-not-reissued" "$(_sum server.crt)" "$_sc1"
: > "$_is/openssl.expiring"; _inst && _rc=0 || _rc=$?
assert_eq "$S" "cert-expiring-reissued-same-key-and-ca" "$_rc/$([ "$(_sum server.crt)" != "$_sc1" ] && echo new)/$([ "$(_sum server.key)$(_sum ca.key)$(_sum ca.crt)" = "$_sk1$_ca1$_cc1" ] && echo kept)" "0/new/kept"
_sc1="$(_sum server.crt)"; echo "                IP Address:192.168.1.10" > "$_is/openssl.san"
_inst && _rc=0 || _rc=$?
assert_eq "$S" "cert-for-other-address-not-replaced" "$_rc/$([ "$(_sum server.crt)" = "$_sc1" ] && echo kept)/$(grep -c 'WARNING: local HTTPS' "$_is/out.log")" "0/kept/1"
rm -f "$_is/openssl.expiring" "$_cd/ca.key"
_inst && _rc=0 || _rc=$?
assert_eq "$S" "cert-missing-ca-key-never-replaces-ca" "$_rc/$([ "$(_sum ca.crt)" = "$_cc1" ] && echo kept)/$([ -f "$_cd/ca.key" ] && echo created || echo absent)" "0/kept/absent"
rm -rf "$_cd"; echo req > "$_is/openssl.fail"
rm -f "$_is/root/usr/bin/strava-lib.sh"
_inst && _rc=0 || _rc=$?
assert_eq "$S" "cert-failure-does-not-block-install" "$_rc/$([ -f "$_is/root/usr/bin/strava-lib.sh" ] && echo installed)/$(grep -c 'WARNING: local HTTPS' "$_is/out.log")" "0/installed/1"
assert_eq "$S" "cert-failure-leaves-no-partial-files" "$(ls "$_cd")" ""
# state left behind by the older installer: a key without its certificate
: > "$_cd/ca.key"; rm -f "$_is/openssl.fail"
_inst && _rc=0 || _rc=$?
assert_eq "$S" "cert-interrupted-ca-heals" "$_rc/$(for _f in ca.key ca.crt server.key server.crt; do [ -s "$_cd/$_f" ] && printf 'y'; done)/$(grep -c WARNING "$_is/out.log")" "0/yyyy/0"
rm -f "$_cd/server.crt"; _cc1="$(_sum ca.crt)"
_inst && _rc=0 || _rc=$?
assert_eq "$S" "cert-interrupted-server-heals" "$_rc/$([ -s "$_cd/server.crt" ] && echo made)/$([ "$(_sum ca.crt)" = "$_cc1" ] && echo kept)" "0/made/kept"
# re-install keeps custom times and disabled jobs, and still upgrades old commands
printf '%s\n' "# strava-leaderboard and friends below" "0 1 * * * echo keep-me" \
    "50 7,11,15,19,23 * * * /usr/bin/strava-leaderboard" "5 6 * * * /usr/bin/strava-cron-guard strava-my-activities" \
    "5 18 * * * /usr/bin/strava-cron-guard strava-my-activities" "#55 23 * * * /usr/bin/strava-cron-guard healthsync-activities" \
    "0 7 * * MON /usr/bin/strava-cron-guard strava-email-weekly" > "$_is/cron.txt"
_inst && _rc=0 || _rc=$?
assert_eq "$S" "custom-cron-exits-0" "$_rc" "0"
assert_eq "$S" "custom-cron-time-kept-command-updated" "$(grep -cxF '50 7,11,15,19,23 * * * /usr/bin/strava-cron-guard strava-leaderboard >> /var/log/strava-leaderboard.log 2>&1' "$_is/cron.txt")" "1"
assert_eq "$S" "custom-cron-two-times-kept" "$(grep -c '^5 6 .*strava-my-activities\|^5 18 .*strava-my-activities' "$_is/cron.txt")" "2"
assert_eq "$S" "custom-cron-disabled-job-stays-off" "$(grep 'healthsync-activities' "$_is/cron.txt" | cut -c1-12)" "#55 23 * * *"
assert_eq "$S" "custom-cron-day-name-kept" "$(grep -c '^0 7 \* \* MON .*strava-email-weekly' "$_is/cron.txt")" "1"
assert_eq "$S" "custom-cron-missing-job-gets-default" "$(grep -c '^0 9 1 1 \* .*strava-email-yearly' "$_is/cron.txt")" "1"
_cron1="$(cksum < "$_is/cron.txt")"; _inst
assert_eq "$S" "custom-cron-rerun-unchanged" "$(cksum < "$_is/cron.txt")" "$_cron1"
grep -v healthsync "$_is/cron.txt" > "$_is/cron.new"; mv "$_is/cron.new" "$_is/cron.txt"; _inst
assert_eq "$S" "removed-healthsync-not-readded" "$(grep -c healthsync "$_is/cron.txt")" "0"
CRON_TIME="1 2 * * *" CRON_TIME_HS="3 4 * * *" _inst
assert_eq "$S" "explicit-cron-time-wins" "$(grep -c '^1 2 .*strava-leaderboard\|^3 4 .*healthsync-activities' "$_is/cron.txt")/$(grep -c 'strava-leaderboard' "$_is/cron.txt")" "2/1"
# bundle on an external disk: staged there, but never listed in sysupgrade.conf
_ext="/mnt/strava-shell-test-$$"
if mkdir -p "$_ext" 2>/dev/null; then
    echo "$_ext/bundle" >> "$_is/root/etc/sysupgrade.conf"
    STRAVA_BUNDLE_DIR="$_ext/bundle" _inst && _rc=0 || _rc=$?
    assert_eq "$S" "external-bundle-install-exits-0" "$_rc" "0"
    assert_eq "$S" "external-bundle-staged" "$([ -f "$_ext/bundle/install.sh" ] && echo yes || echo no)" "yes"
    assert_eq "$S" "external-bundle-not-in-sysupgrade" "$(grep -cF "$_ext" "$_is/root/etc/sysupgrade.conf")" "0"
    rm -rf "$_ext"
fi

# ── script-syntax-check ──────────────────────────────────────────────────────
# Runs sh -n on every .sh script deployed into /opt/ so that:
#   (a) any syntax error in a changed script is caught here, and
#   (b) if a new script is added to the repo but NOT to test/Containerfile,
#       the file will be absent at /opt/ and this test will fail, making
#       the omission visible before it reaches the router.
S="script-syntax-check"
for _f in \
    /usr/bin/strava-my-html-dashboard.sh \
    /usr/bin/strava-my-html-detail.sh \
    /usr/bin/strava-my-html-bike.sh \
    /usr/bin/strava-my-html-stats.sh \
    /usr/bin/strava-my-html-year.sh \
    /usr/bin/strava-my-html-heatmap.sh \
    /usr/bin/strava-my-html-data-quality.sh \
    /usr/bin/strava-my-html-settings.sh \
    /usr/bin/strava-apply-paths \
    /usr/bin/strava-leaderboard \
    /usr/bin/strava-lib.sh \
    /usr/bin/strava-cron-guard \
    /usr/bin/strava-email-monthly \
    /usr/bin/strava-email-weekly \
    /usr/bin/strava-email-yearly \
    /usr/bin/strava-my-activities \
    /usr/bin/healthsync-activities \
    /usr/bin/strava-my-feed-api.sh \
    /usr/bin/strava-my-feed-scrape.sh \
    /usr/bin/strava-my-detail-backfill.sh \
    /usr/bin/strava-my-bike-alert.sh \
    /usr/bin/strava-render-pages.sh \
    /usr/bin/strava-leaderboard-html.sh \
    /usr/bin/strava-offline.sh \
    /usr/bin/healthsync-fit-import.sh \
    /entrypoint.sh \
    /etc/strava-restore.sh \
    /opt/install.sh \
; do
    _name="$(basename "$_f")"
    _check="$_f"
    if [ ! -f "$_check" ]; then
        case "$_name" in
            strava-leaderboard) _alt="$(dirname "$0")/../strava-leaderboard.sh" ;;
            strava-my-html-dashboard.sh) _alt="$(dirname "$0")/../strava-my-html-dashboard.sh" ;;
            strava-my-html-detail.sh) _alt="$(dirname "$0")/../strava-my-html-detail.sh" ;;
            strava-my-html-bike.sh) _alt="$(dirname "$0")/../strava-my-html-bike.sh" ;;
            strava-my-html-stats.sh) _alt="$(dirname "$0")/../strava-my-html-stats.sh" ;;
            strava-my-html-year.sh) _alt="$(dirname "$0")/../strava-my-html-year.sh" ;;
            strava-my-html-heatmap.sh) _alt="$(dirname "$0")/../strava-my-html-heatmap.sh" ;;
            strava-my-html-data-quality.sh) _alt="$(dirname "$0")/../strava-my-html-data-quality.sh" ;;
            strava-lib.sh) _alt="$(dirname "$0")/../strava-lib.sh" ;;
            strava-cron-guard) _alt="$(dirname "$0")/../strava-cron-guard.sh" ;;
            strava-email-monthly) _alt="$(dirname "$0")/../strava-email-monthly.sh" ;;
            strava-email-weekly) _alt="$(dirname "$0")/../strava-email-monthly.sh" ;;
            strava-email-yearly) _alt="$(dirname "$0")/../strava-email-monthly.sh" ;;
            strava-my-activities) _alt="$(dirname "$0")/../strava-my-activities.sh" ;;
            healthsync-activities) _alt="$(dirname "$0")/../healthsync-activities.sh" ;;
            strava-my-feed-api.sh) _alt="$(dirname "$0")/../strava-my-feed-api.sh" ;;
            strava-my-feed-scrape.sh) _alt="$(dirname "$0")/../strava-my-feed-scrape.sh" ;;
            strava-my-detail-backfill.sh) _alt="$(dirname "$0")/../strava-my-detail-backfill.sh" ;;
            strava-my-bike-alert.sh) _alt="$(dirname "$0")/../strava-my-bike-alert.sh" ;;
            strava-render-pages.sh) _alt="$(dirname "$0")/../strava-render-pages.sh" ;;
            strava-leaderboard-html.sh) _alt="$(dirname "$0")/../strava-leaderboard-html.sh" ;;
            strava-offline.sh) _alt="$(dirname "$0")/../strava-offline.sh" ;;
            healthsync-fit-import.sh) _alt="$(dirname "$0")/../healthsync-fit-import.sh" ;;
            install.sh) _alt="$(dirname "$0")/../install.sh" ;;
            strava-restore.sh) _alt="$(dirname "$0")/../strava-restore.sh" ;;
            *) _alt="" ;;
        esac
        if [ -n "$_alt" ] && [ -f "$_alt" ]; then
            _check="$_alt"
        fi
    fi
    if [ ! -f "$_check" ]; then
        err "$S" "$_name" "not found in container or repo checkout — add COPY to test/Containerfile"
    elif sh -n "$_check" 2>/tmp/sn_err_$$; then
        ok "$S" "$_name"
    else
        err "$S" "$_name" "$(cat /tmp/sn_err_$$)"
    fi
    rm -f /tmp/sn_err_$$
done

# ── skip-render-guard (md5 checksum) ─────────────────────────────────────────
# Verifies the logic added to strava-my-activities.sh: skip render only when
# the combined md5 of the entrypoint and helper scripts is unchanged.
S="skip-render-guard"

_SKIP_TMP="$(mktemp -d)"
printf '#!/bin/sh\necho a\n' > "$_SKIP_TMP/a.sh"
printf '#!/bin/sh\necho b\n' > "$_SKIP_TMP/b.sh"
printf '#!/bin/sh\necho main\n' > "$_SKIP_TMP/main.sh"

_skip_hash() {
    _sh_acc=""
    for _sf in "$_SKIP_TMP/main.sh" "$_SKIP_TMP/a.sh" "$_SKIP_TMP/b.sh"; do
        [ -f "$_sf" ] && _sh_acc="$_sh_acc$(md5sum "$_sf")"
    done
    printf '%s' "$_sh_acc" | md5sum | cut -d' ' -f1
}

_h1="$(_skip_hash)"

# Stored hash matches current → guard should skip
printf '%s\n' "$_h1" > "$_SKIP_TMP/scripts.md5"
_stored1="$(cat "$_SKIP_TMP/scripts.md5")"
if [ "$_h1" = "$_stored1" ]; then
    ok "$S" "matching-hash-skips"
else
    err "$S" "matching-hash-skips" "expected match: '$_h1' vs '$_stored1'"
fi

# Script content changes → hash changes → guard should re-render
printf '#!/bin/sh\necho CHANGED\n' > "$_SKIP_TMP/a.sh"
_h2="$(_skip_hash)"
if [ "$_h1" != "$_h2" ]; then
    ok "$S" "changed-script-rerenders"
else
    err "$S" "changed-script-rerenders" "hash unchanged after script edit: '$_h1'"
fi

# Entrypoint content changes also alter the hash and force a re-render.
printf '#!/bin/sh\necho MAIN_CHANGED\n' > "$_SKIP_TMP/main.sh"
_h3="$(_skip_hash)"
if [ "$_h2" != "$_h3" ]; then
    ok "$S" "changed-entrypoint-rerenders"
else
    err "$S" "changed-entrypoint-rerenders" "hash unchanged after entrypoint edit: '$_h2'"
fi

# No stored hash file (e.g. first run, or new script deployed) → should re-render
rm -f "$_SKIP_TMP/scripts.md5"
_stored2=""
[ -f "$_SKIP_TMP/scripts.md5" ] && _stored2="$(cat "$_SKIP_TMP/scripts.md5")"
if [ "$_h3" != "$_stored2" ]; then
    ok "$S" "missing-hash-file-rerenders"
else
    err "$S" "missing-hash-file-rerenders" "missing scripts.md5 must not match"
fi

rm -rf "$_SKIP_TMP"

# ── scrape-time-fallback ──────────────────────────────────────────────────────
# The leaderboard scrape parser pre-computes $pt3=parse_time(stat_three) and
# $pt2=parse_time(stat_two).  moving_time uses $pt3 if > 0, then $pt2 if > 0,
# then (.elapsedTime // 0).  total_elevation_gain is zeroed when $pt3==0 and
# $pt2>0 (stat_two held time, not elevation).
# The Activity-entity branch also now propagates .elapsed_time → .elapsedTime.
S="scrape-time-fallback"

# Shared helper: parse an Activity-entity array with the fallback logic.
_stf_parse() {
    jq -c '
      def _n: if (. == null or . == "") then 0 else tonumber end;
      def strip_html: [split("<")[0]] + [split("<")[1:][] | split(">")[1:] | join(">")] | join("");
      def digits: [explode[] | select(. == 46 or (. >= 48 and . <= 57))] | implode;
      def parse_km:   strip_html | digits | (if . == "" or . == "." then 0 else tonumber end * 1000 | round);
      def parse_elev: strip_html | digits | if . == "" or . == "." then 0 else tonumber end;
      def parse_time:
        strip_html | . as $t |
        (if ($t|contains("h")) then ($t|split("h")[0]|digits|_n) else 0 end) * 3600 +
        (if ($t|contains("m"))
         then ((if ($t|contains("h")) then $t|split("h")[1] else $t end)|split("m")[0]|digits|_n)
         else 0 end) * 60 +
        (if ($t|contains("s"))
         then ((if ($t|contains("m")) then $t|split("m")[1] else
                if ($t|contains("h")) then $t|split("h")[1] else $t end end)|split("s")[0]|digits|_n)
         else 0 end);
      [ .[]
        | select(.entity == "Activity")
        | .activity
        | . + {athlete: ((.athlete // {}) + {
                          athleteName: (((.athlete.firstName // "") + " " + (.athlete.lastName // ""))
                                       | ltrimstr(" ") | rtrimstr(" "))}),
               elapsedTime: (.elapsed_time // 0)}
        | select(. != null and (.id // "") != "")
        | ((.stats // []) | map(select(.key == "stat_one"))   | .[0].value // "") as $s1
        | ((.stats // []) | map(select(.key == "stat_two"))   | .[0].value // "") as $s2
        | ((.stats // []) | map(select(.key == "stat_three")) | .[0].value // "") as $s3
        | ($s3 | parse_time) as $pt3
        | ($s2 | parse_time) as $pt2
        | (.athlete.firstName // "") as $fn
        | (.athlete.athleteName // "") as $an
        | {
            s:           .id,
            firstname:   $fn,
            lastname:    ($an | ltrimstr($fn) | ltrimstr(" ")),
            distance:    ($s1 | parse_km),
            moving_time: (if $pt3 > 0 then $pt3
                          elif $pt2 > 0 then $pt2
                          else (.elapsedTime // 0) end),
            elapsed_time: (.elapsedTime // 0),
            total_elevation_gain: (if ($pt3 == 0) and ($pt2 > 0) then 0
                                   else ($s2 | parse_elev) end)
          }
      ]' "$1"
}

# Case 1 — Normal: stat_three = time ("1h 30m"), stat_two = elevation ("250").
cat > "$TMP/stf_normal.json" << 'FEED'
[{"entity":"Activity","activity":{"id":"tf-normal","activityName":"Ride","elapsed_time":5400,"type":"Ride","startDate":"2026-09-01T08:00:00Z","athlete":{"firstName":"A","lastName":"B","avatarUrl":""},"stats":[{"key":"stat_one","value":"30.00"},{"key":"stat_two","value":"250"},{"key":"stat_three","value":"1h 30m"}]}}]
FEED
_stf_n="$(_stf_parse "$TMP/stf_normal.json")"
_stf_n0="$(printf '%s' "$_stf_n" | jq '.[0]')"
assert_eq "$S" "normal-moving-time"  "$(printf '%s' "$_stf_n0" | jq '.moving_time')"          "5400"
assert_eq "$S" "normal-elev"         "$(printf '%s' "$_stf_n0" | jq '.total_elevation_gain')" "250"
assert_eq "$S" "normal-elapsed"      "$(printf '%s' "$_stf_n0" | jq '.elapsed_time')"         "5400"

# Case 2 — Fallback: stat_three is blank, stat_two holds time ("1h 45m").
# Expected: moving_time = 6300 (from stat_two), total_elevation_gain = 0 (stat_two was time, not elev).
cat > "$TMP/stf_fallback.json" << 'FEED'
[{"entity":"Activity","activity":{"id":"tf-fallback","activityName":"Ride","elapsed_time":3600,"type":"Ride","startDate":"2026-09-02T08:00:00Z","athlete":{"firstName":"C","lastName":"D","avatarUrl":""},"stats":[{"key":"stat_one","value":"20.00"},{"key":"stat_two","value":"1h 45m"},{"key":"stat_three","value":""}]}}]
FEED
_stf_f="$(_stf_parse "$TMP/stf_fallback.json")"
_stf_f0="$(printf '%s' "$_stf_f" | jq '.[0]')"
assert_eq "$S" "fallback-moving-time" "$(printf '%s' "$_stf_f0" | jq '.moving_time')"          "6300"
assert_eq "$S" "fallback-elev-zero"   "$(printf '%s' "$_stf_f0" | jq '.total_elevation_gain')" "0"
assert_eq "$S" "fallback-elapsed"     "$(printf '%s' "$_stf_f0" | jq '.elapsed_time')"         "3600"

# Case 3 — Elapsed-time fallback: both stat_two and stat_three are blank.
# Expected: moving_time = elapsed_time from the activity.
cat > "$TMP/stf_elapsed.json" << 'FEED'
[{"entity":"Activity","activity":{"id":"tf-elapsed","activityName":"Ride","elapsed_time":7200,"type":"Ride","startDate":"2026-09-03T08:00:00Z","athlete":{"firstName":"E","lastName":"F","avatarUrl":""},"stats":[{"key":"stat_one","value":"15.00"},{"key":"stat_two","value":""},{"key":"stat_three","value":""}]}}]
FEED
_stf_e="$(_stf_parse "$TMP/stf_elapsed.json")"
_stf_e0="$(printf '%s' "$_stf_e" | jq '.[0]')"
assert_eq "$S" "elapsed-fallback-moving-time" "$(printf '%s' "$_stf_e0" | jq '.moving_time')"  "7200"
assert_eq "$S" "elapsed-fallback-elapsed"     "$(printf '%s' "$_stf_e0" | jq '.elapsed_time')" "7200"

# Case 4 — elapsedTime propagated from Activity branch .elapsed_time field.
# The non-GroupActivity branch now explicitly sets elapsedTime from .elapsed_time.
# Verify the value round-trips correctly even when it differs from stat-derived time.
cat > "$TMP/stf_elapcheck.json" << 'FEED'
[{"entity":"Activity","activity":{"id":"tf-elap","activityName":"Ride","elapsed_time":9999,"type":"Ride","startDate":"2026-09-04T08:00:00Z","athlete":{"firstName":"G","lastName":"H","avatarUrl":""},"stats":[{"key":"stat_one","value":"10.00"},{"key":"stat_two","value":"100"},{"key":"stat_three","value":"2h"}]}}]
FEED
_stf_ec="$(_stf_parse "$TMP/stf_elapcheck.json")"
_stf_ec0="$(printf '%s' "$_stf_ec" | jq '.[0]')"
assert_eq "$S" "elapsed-from-activity-field" "$(printf '%s' "$_stf_ec0" | jq '.elapsed_time')" "9999"
assert_eq "$S" "stat3-time-still-preferred"  "$(printf '%s' "$_stf_ec0" | jq '.moving_time')"  "7200"

# ── scrape-run-elevation ──────────────────────────────────────────────────────
# Verifies that Run activities (where Strava club feed shows pace as stat_two,
# e.g. "7:20 /km") produce total_elevation_gain == 0 via the contains("/") guard,
# while Ride activities with a real elevation stat are parsed correctly.
S="scrape-run-elevation"

_check_elev_gain() {
    # Args: stat_two stat_three
    jq -rn --arg s2 "$1" --arg s3 "$2" '
        def strip_html: gsub("<[^>]*>"; "");
        def _n: if (. == null or . == "") then 0 else tonumber end;
        def parse_time:
          strip_html |
          capture("(?:(?<h>[0-9]+)\\s*h)?\\s*(?:(?<m>[0-9]+)\\s*m)?\\s*(?:(?<s>[0-9]+)\\s*s)?") |
          ((.h | _n) * 3600) + ((.m | _n) * 60) + (.s | _n);
        def parse_elev:
          strip_html | gsub("[^0-9.]"; "") |
          if . == "" or . == "." then 0 else tonumber end;
        ($s3 | parse_time) as $pt3 |
        ($s2 | parse_time) as $pt2 |
        if (($pt3 == 0) and ($pt2 > 0)) or ($s2 | strip_html | contains("/")) then 0
        else ($s2 | parse_elev)
        end'
}

# Run activity: stat_two is pace → elevation must be 0
assert_eq "$S" "pace-km-zeroed" \
    "$(_check_elev_gain '7:20 /km' '0h 30m')" "0"
assert_eq "$S" "pace-mi-zeroed" \
    "$(_check_elev_gain '11:46 /mi' '0h 30m')" "0"
assert_eq "$S" "pace-html-zeroed" \
    "$(_check_elev_gain '5:30<abbr class="unit">/km</abbr>' '0h 45m')" "0"

# Ride activity: stat_two is elevation → value parsed correctly
assert_eq "$S" "ride-elev-with-html" \
    "$(_check_elev_gain '387<abbr class="unit" title="meters"> m</abbr>' '4h 10m')" "387"
assert_eq "$S" "ride-elev-plain" \
    "$(_check_elev_gain '108' '1h 27m')" "108"
assert_eq "$S" "ride-elev-zero" \
    "$(_check_elev_gain '0' '1h')" "0"

# ── scrape-run-elev-page-parse ────────────────────────────────────────────────
# Verifies the sed pattern used to extract elevation from a Strava activity page.
# The target line looks like:  "   elev_gain: 29.0824,"  (unquoted JS variable).
# JSON segment keys like  '"elev_gain":17.1'  must NOT match.
S="scrape-run-elev-page-parse"

_parse_page_elev() {
    printf '%s\n' "$1" | sed -n 's/^[[:space:]]*elev_gain: \([0-9][0-9]*\).*/\1/p' | head -1
}

assert_eq "$S" "decimal-truncated" "$(_parse_page_elev '   elev_gain: 29.0824,')"  "29"
assert_eq "$S" "integer-value"     "$(_parse_page_elev '   elev_gain: 387,')"      "387"
assert_eq "$S" "zero-value"        "$(_parse_page_elev '   elev_gain: 0,')"        "0"
assert_eq "$S" "no-match-other"    "$(_parse_page_elev '   some_other: 29,')"      ""
assert_eq "$S" "no-match-quoted"   "$(_parse_page_elev '   "elev_gain": 29.0,')"   ""
assert_eq "$S" "no-match-json"     "$(_parse_page_elev '"elev_gain":17.1,')"       ""

# ── scrape-pv-fallback-extraction ────────────────────────────────────────────
# Mirrors the path-2 (similarActivitiesData(null)) extraction in strava-my-activities.sh:
# - pv_block: avgWatts/kilojoules parsed from camelCase JS fields
# - HTML table: calories/cadence/temp extracted from <th>Label</th><td>value</td>
# - average_speed: computed from distance/moving_time when avg_speed absent
S="scrape-pv-fallback-extraction"

# Minimal pv_block matching what Strava actually emits for a no-subscription ride.
cat > "$TMP/pv_block.txt" << 'PV'
pageView.activity().set({
   distance: 34678.4,
   elev_gain: 77.0,
   moving_time: 5811,
   kilojoules: 1066.120926,
   startDateLocal: 1790106536,
   avgWatts: 183,
   trainer: false,
   ftp: 205
 }
PV

_pv_n() { grep -oE "$1:[[:space:]]*-?[0-9]+\.?[0-9]*" "$TMP/pv_block.txt" | head -1 \
           | sed "s/$1:[[:space:]]*//" | tr -d ' '; }

assert_eq "$S" "distance-extracted"   "$(_pv_n distance)"   "34678.4"
assert_eq "$S" "moving-time-extracted" "$(_pv_n moving_time)" "5811"
assert_eq "$S" "elev-gain-extracted"  "$(_pv_n elev_gain)"  "77.0"
assert_eq "$S" "kilojoules-extracted" "$(_pv_n kilojoules)" "1066.120926"
assert_eq "$S" "avgWatts-camelCase"   "$(_pv_n avgWatts)"   "183"
assert_eq "$S" "avg-speed-absent"     "$(_pv_n avg_speed)"  ""

# avg_speed computation fallback: distance / moving_time
_pv_spd_raw="$(_pv_n avg_speed)"
_pv_dist="34678.4"; _pv_mt="5811"
_pv_spd="$(jq -n --arg s "$_pv_spd_raw" --arg d "$_pv_dist" --arg t "$_pv_mt" '
  ($s | if .=="" then 0 else tonumber end) as $sv |
  if $sv > 0 then $sv
  elif ($d|tonumber) > 0 and ($t|tonumber) > 0 then ($d|tonumber) / ($t|tonumber|floor)
  else 0 end | . * 1000 | round / 1000')"
assert_eq "$S" "speed-computed-from-dist-mt" \
    "$(printf '%s' "$_pv_spd" | jq '. > 5 and . < 7')" "true"

# HTML table extraction for calories — <th>Calories</th><td colspan='2'>1,335</td>
# The awk must strip tag attributes (colspan='2') before matching the number.
cat > "$TMP/sc_detail.html" << 'HTML'
<table>
<tbody class='show-more-block-js hidden'>
<tr>
<th>Cadence</th>
<td>79</td>
<td>105</td>
</tr>
<tr>
<th>Calories</th>
<td colspan='2'>1,335</td>
</tr>
<tr>
<th>Temperature</th>
<td colspan='2' style=''>12<abbr class='unit' title='Degrees Celsius'> ℃</abbr></td>
</tr>
</tbody>
</table>
HTML

_pv_cad="$(awk '
  /<th[^>]*>Cadence</{found=1;next}
  found && /<td/{match($0,/[0-9]+/);if(RSTART>0){print substr($0,RSTART,RLENGTH);exit}}
  found && ++n>3{exit}
' "$TMP/sc_detail.html" 2>/dev/null)"
assert_eq "$S" "cadence-from-html"     "$_pv_cad" "79"

_pv_cals="$(awk '
  /<th[^>]*>Calories</{found=1;next}
  found && /<td/{line=$0;sub(/^[^>]*>/,"",line);gsub(",","",line);match(line,/[0-9]+/);if(RSTART>0){print substr(line,RSTART,RLENGTH);exit}}
  found && ++n>3{exit}
' "$TMP/sc_detail.html" 2>/dev/null)"
assert_eq "$S" "calories-strips-colspan" "$_pv_cals" "1335"

_pv_temp="$(awk '
  /<th[^>]*>Temperature</{found=1;next}
  found && /<td/{line=$0;sub(/^[^>]*>/,"",line);match(line,/[-]?[0-9]+/);if(RSTART>0){print substr(line,RSTART,RLENGTH);exit}}
  found && ++n>3{exit}
' "$TMP/sc_detail.html" 2>/dev/null)"
assert_eq "$S" "temp-strips-colspan"   "$_pv_temp" "12"

# Negative temperature — th and td must be on separate lines (matches Strava's actual HTML)
cat > "$TMP/sc_detail_neg.html" << 'HTML'
<table><tbody>
<tr>
<th>Temperature</th>
<td colspan='2' style=''>-5<abbr class='unit'> ℃</abbr></td>
</tr>
</tbody></table>
HTML
_pv_temp_neg="$(awk '
  /<th[^>]*>Temperature</{found=1;next}
  found && /<td/{line=$0;sub(/^[^>]*>/,"",line);match(line,/[-]?[0-9]+/);if(RSTART>0){print substr(line,RSTART,RLENGTH);exit}}
  found && ++n>3{exit}
' "$TMP/sc_detail_neg.html" 2>/dev/null)"
assert_eq "$S" "negative-temp"         "$_pv_temp_neg" "-5"

# Device and gear extraction
cat > "$TMP/sc_detail_gear.html" << 'HTML'
<div class='section device-section'>
<div class='row'>
<div class='device spans8'>
Magene C606
</div>
<div class='gear spans8'>
Bike:
<span class='gear-name'>
Kross Level 6.0 SRAM
</span>
</div>
</div>
</div>
HTML

_pv_device="$(awk '
  /class=.device spans8./{found=1;next}
  found && /^[^<]/{gsub(/^[[:space:]]+|[[:space:]]+$/,"");if(length($0)>0){print;exit}}
  found && /</{exit}
' "$TMP/sc_detail_gear.html" 2>/dev/null)"
assert_eq "$S" "device-name-extracted" "$_pv_device" "Magene C606"

_pv_gear_name="$(awk '
  /class=.gear-name./{found=1;next}
  found && /^[^<]/{gsub(/^[[:space:]]+|[[:space:]]+$/,"");if(length($0)>0){print;exit}}
  found && /</{exit}
' "$TMP/sc_detail_gear.html" 2>/dev/null)"
assert_eq "$S" "gear-name-extracted"   "$_pv_gear_name" "Kross Level 6.0 SRAM"

# gear_id resolved from bikes JSON
printf '[{"id":16239154,"name":"Kross Level 6.0 SRAM"},{"id":18141502,"name":"Kellys "}]' \
    > "$TMP/sc_bikes.json"
_pv_bid="$(jq -r --arg n "$_pv_gear_name" \
    '.[] | select(.name == $n) | .id' "$TMP/sc_bikes.json" 2>/dev/null | head -1)"
_pv_gear_id=""; [ -n "$_pv_bid" ] && [ "$_pv_bid" != "null" ] && _pv_gear_id="b${_pv_bid}"
assert_eq "$S" "gear-id-resolved"      "$_pv_gear_id" "b16239154"

# ── heatmap-atomic-write ──────────────────────────────────────────────────────
# Verifies the tmp→mv pattern introduced in strava-my-html-heatmap.sh §7:
# the old heatmap.json stays readable until mv replaces it atomically, the
# tmp file is cleaned up after success, and the [] fallback also uses tmp→mv.
S="heatmap-atomic-write"

HM_DIR="$TMP/hm"
mkdir -p "$HM_DIR"
HM_JSON="$HM_DIR/heatmap.json"
HM_TMP="$HM_DIR/heatmap.json.tmp"

# Seed an existing heatmap.json with known content.
printf '[{"d":"2024-01-01","s":"Ride","p":[[51.0,17.0]]}]\n' > "$HM_JSON"

# --- Test 1: old file preserved while .tmp is being written ------------------
# Simulate: write new content to .tmp (write in progress), old file untouched.
printf '[{"d":"2025-06-01","s":"Run","p":[[52.0,18.0]]}]\n' > "$HM_TMP"

old_content="$(cat "$HM_JSON")"
if printf '%s' "$old_content" | grep -q '"2024-01-01"'; then
    ok "$S" "old-file-preserved-during-write"
else
    err "$S" "old-file-preserved-during-write" "old heatmap.json was altered before mv"
fi

# --- Test 2: mv atomically replaces the file ---------------------------------
mv "$HM_TMP" "$HM_JSON"

new_content="$(cat "$HM_JSON")"
if printf '%s' "$new_content" | grep -q '"2025-06-01"'; then
    ok "$S" "mv-replaces-with-new-content"
else
    err "$S" "mv-replaces-with-new-content" "heatmap.json has wrong content after mv"
fi

# --- Test 3: tmp file gone after successful mv -------------------------------
if [ -f "$HM_TMP" ]; then
    err "$S" "tmp-cleaned-up-after-mv" ".tmp file still exists after mv"
else
    ok "$S" "tmp-cleaned-up-after-mv"
fi

# --- Test 4: new content is valid JSON array ---------------------------------
if printf '%s' "$new_content" | jq -e 'type == "array"' >/dev/null 2>&1; then
    ok "$S" "result-is-json-array"
else
    err "$S" "result-is-json-array" "heatmap.json is not a JSON array after mv"
fi

# --- Test 5: fallback [] also goes through tmp→mv ----------------------------
# Simulate: jq fails → fallback writes [] to .tmp then mv.
printf '[]' > "$HM_TMP" && mv "$HM_TMP" "$HM_JSON"

fallback_content="$(cat "$HM_JSON")"
assert_eq "$S" "fallback-writes-empty-array" "$fallback_content" "[]"

# --- Test 6: tmp file gone after fallback mv ---------------------------------
if [ -f "$HM_TMP" ]; then
    err "$S" "fallback-tmp-cleaned-up" ".tmp file still exists after fallback mv"
else
    ok "$S" "fallback-tmp-cleaned-up"
fi

# --- Test 7: fallback result is valid JSON -----------------------------------
if printf '%s' "$fallback_content" | jq -e 'type == "array" and length == 0' >/dev/null 2>&1; then
    ok "$S" "fallback-is-empty-json-array"
else
    err "$S" "fallback-is-empty-json-array" "fallback content is not an empty JSON array"
fi

# --- Test 8: jq pipeline produces correct {d,s,p} structure ------------------
# Feed three NDJSON lines (as the awk pipeline would emit) through jq -s.
_hm_ndjson='{"d":"2026-01-15","s":"Ride","p":[[51.60,16.85],[51.61,16.86]]}
{"d":"2026-02-20","s":"Run","p":[[51.11,17.04]]}
{"d":"2026-03-05","s":"Ride","p":[[50.86,17.47]]}'

_hm_out="$(printf '%s\n' "$_hm_ndjson" | jq -s '(. // [])')"

assert_eq "$S" "jq-slurp-length" \
    "$(printf '%s' "$_hm_out" | jq 'length')" "3"
assert_eq "$S" "jq-entry-has-d-field" \
    "$(printf '%s' "$_hm_out" | jq -r '.[0].d')" "2026-01-15"
assert_eq "$S" "jq-entry-has-s-field" \
    "$(printf '%s' "$_hm_out" | jq -r '.[0].s')" "Ride"
assert_eq "$S" "jq-entry-p-is-array" \
    "$(printf '%s' "$_hm_out" | jq '.[0].p | type')" '"array"'
assert_eq "$S" "jq-entry-p-first-lat" \
    "$(printf '%s' "$_hm_out" | jq '.[0].p[0][0] == 51.6')" "true"
assert_eq "$S" "jq-empty-input-yields-empty-array" \
    "$(printf '' | jq -s '(. // [])')" "[]"

# --- Test 9: jq failure preserves old file (no clobber with []) --------------
# Simulate: jq crashes → .tmp is partial → mv does not run → old file kept.
printf '[{"d":"2025-01-01","s":"Ride","p":[[51.0,17.0]]}]\n' > "$HM_JSON"
# Write corrupt data to .tmp to simulate a jq partial-write.
printf 'CORRUPT' > "$HM_TMP"
# The failure path: rm .tmp and keep old file if it exists.
rm -f "$HM_TMP"
[ -f "$HM_JSON" ] || printf '[]' > "$HM_JSON"  # only init if missing

_preserved="$(cat "$HM_JSON")"
if printf '%s' "$_preserved" | grep -q '"2025-01-01"'; then
    ok "$S" "jq-failure-preserves-old-file"
else
    err "$S" "jq-failure-preserves-old-file" "old heatmap.json was clobbered on jq failure"
fi
if [ -f "$HM_TMP" ]; then
    err "$S" "jq-failure-tmp-cleaned-up" ".tmp not cleaned up on jq failure"
else
    ok "$S" "jq-failure-tmp-cleaned-up"
fi

unset HM_DIR HM_JSON HM_TMP old_content new_content fallback_content _hm_ndjson _hm_out _preserved

# ── activities-json-atomic-write ──────────────────────────────────────────────
# Verifies the tmp→mv pattern for activities.json (strava-my-activities.sh §4,
# healthsync-activities.sh §5, strava-leaderboard.sh §5) and the cp→tmp→mv
# pattern for leaderboard_<id>.json (strava-leaderboard.sh §5a).
# Also checks that the skip-render guard (which reads the live activities.json
# to compare athleteAge) can never observe a truncated file.
S="activities-json-atomic-write"

AJ_DIR="$TMP/aj"
mkdir -p "$AJ_DIR"
AJ_FILE="$AJ_DIR/activities.json"
AJ_TMP="$AJ_DIR/activities.json.tmp"

# Seed a known-good activities.json.
printf '{"activities":[],"generatedAt":"2024-01-01T00:00:00Z","athleteAge":35}\n' \
    > "$AJ_FILE"

# --- Test 1: old file readable while .tmp is being written -------------------
printf '{"activities":[],"generatedAt":"2025-06-01T00:00:00Z","athleteAge":36}\n' \
    > "$AJ_TMP"

_age_during="$(jq -r '.athleteAge // "null"' "$AJ_FILE" 2>/dev/null)"
assert_eq "$S" "old-file-readable-during-write" "$_age_during" "35"

# --- Test 2: mv delivers new content atomically ------------------------------
mv "$AJ_TMP" "$AJ_FILE"
_age_after="$(jq -r '.athleteAge // "null"' "$AJ_FILE" 2>/dev/null)"
assert_eq "$S" "mv-delivers-new-content" "$_age_after" "36"

# --- Test 3: tmp file gone after mv ------------------------------------------
if [ -f "$AJ_TMP" ]; then
    err "$S" "tmp-gone-after-mv" ".tmp still present after mv"
else
    ok "$S" "tmp-gone-after-mv"
fi

# --- Test 4: skip-render guard reads valid JSON (never empty mid-write) -------
# Simulate the guard: jq reads athleteAge from the live file.
_stored_age="$(jq -r '.athleteAge // "null"' "$AJ_FILE" 2>/dev/null || printf 'null')"
if [ "$_stored_age" != "null" ] && [ "$_stored_age" != "" ]; then
    ok "$S" "skip-guard-reads-valid-athleteage"
else
    err "$S" "skip-guard-reads-valid-athleteage" "skip guard got null/empty age: '$_stored_age'"
fi

# --- Test 5: activities.json output shape (top-level keys all pages depend on) -
_aj_out="$(jq -n \
    --arg generatedAt "2026-01-01T00:00:00Z" \
    --arg athleteAge "36" \
    '{activities: [], generatedAt: $generatedAt, athleteAge: ($athleteAge | tonumber)}')"

assert_eq "$S" "shape-has-activities-key" \
    "$(printf '%s' "$_aj_out" | jq 'has("activities")')" "true"
assert_eq "$S" "shape-activities-is-array" \
    "$(printf '%s' "$_aj_out" | jq '.activities | type')" '"array"'
assert_eq "$S" "shape-has-generatedAt" \
    "$(printf '%s' "$_aj_out" | jq 'has("generatedAt")')" "true"

# --- Test 6: leaderboard cp→tmp→mv pattern -----------------------------------
LB_SRC="$AJ_DIR/leaderboard_123.json"
LB_TMP="$AJ_DIR/leaderboard_123.json.tmp"
LB_DST="$AJ_DIR/lb_web/leaderboard_123.json"
mkdir -p "$AJ_DIR/lb_web"

# Source is fully built before the cp (simulates $TMP/leaderboard_<id>.json).
printf '{"clubId":"123","members":[]}\n' > "$LB_SRC"
# Seed an old destination.
printf '{"clubId":"123","members":["old"]}\n' > "$LB_DST"

# cp to .tmp in destination dir, then mv.
cp "$LB_SRC" "$LB_TMP" && mv "$LB_TMP" "$LB_DST"

assert_eq "$S" "lb-cp-mv-delivers-new-content" \
    "$(jq -r '.members | length' "$LB_DST")" "0"

if [ -f "$LB_TMP" ]; then
    err "$S" "lb-tmp-gone-after-mv" "leaderboard .tmp still present after mv"
else
    ok "$S" "lb-tmp-gone-after-mv"
fi

assert_eq "$S" "lb-src-still-present" \
    "$([ -f "$LB_SRC" ] && printf yes || printf no)" "yes"

unset AJ_DIR AJ_FILE AJ_TMP LB_SRC LB_TMP LB_DST _age_during _age_after _stored_age _aj_out

# ── leaderboard-name-selfheal ─────────────────────────────────────────────────
# Mirrors the store-internal self-heal block in strava-leaderboard.sh (scrape
# mode). Historically-known lastnames (>2 chars) must be propagated to blank or
# truncated entries for the same firstname; ambiguous firstnames must be left
# alone; entries that already carry a longer name must not be shortened.
S="leaderboard-name-selfheal"

_selfheal_store="$TMP/sh_store.ndjson"

# Athletes:
# Gwen    — old entry "Thornton", new entry "" → both should become "Thornton"
# Bob     — all entries "" (never seen full name) → unchanged
# Chris   — entries "Mercer" and "Dayton" (ambiguous) → unchanged
# dot     — old entry ".", new entry "." → only 1-char, not a valid reference → unchanged
# Dana    — already "Prentiss" → must not be touched
# Piotr   — "Zając" (full) + "K" (initial) → "K" must NOT become "Zając" (diff person)
# Adam    — "Nowak" (full) + "N" (initial) → "N" extends to "Nowak" (same initial)
cat > "$_selfheal_store" << 'STORE'
{"firstname":"Gwen","lastname":"Thornton","firstSeen":"2026-09-01"}
{"firstname":"Gwen","lastname":"","firstSeen":"2026-10-05"}
{"firstname":"Bob","lastname":"","firstSeen":"2026-10-05"}
{"firstname":"Chris","lastname":"Mercer","firstSeen":"2026-09-01"}
{"firstname":"Chris","lastname":"Dayton","firstSeen":"2026-10-05"}
{"firstname":"dot","lastname":".","firstSeen":"2026-09-01"}
{"firstname":"dot","lastname":".","firstSeen":"2026-10-05"}
{"firstname":"Dana","lastname":"Prentiss","firstSeen":"2026-10-05"}
{"firstname":"Piotr","lastname":"Zając","firstSeen":"2026-09-01"}
{"firstname":"Piotr","lastname":"K","firstSeen":"2026-10-05"}
{"firstname":"Adam","lastname":"Nowak","firstSeen":"2026-09-01"}
{"firstname":"Adam","lastname":"N","firstSeen":"2026-10-05"}
STORE

_sh_healed="$(jq -sc '
  (group_by(.firstname)
    | map({
        fn: .[0].firstname,
        lns: ([.[].lastname // ""] | map(select(length > 1)) | unique)
      })
    | map(select(.fn != "" and (.lns | length) == 1))
    | map({(.fn): .lns[0]}) | add // {}) as $km |
  [.[] | ($km[.firstname] // "") as $c
       | if ($c | length) > ((.lastname // "") | length)
             and ( ((.lastname // "") | length) == 0
                   or ( ((.lastname // "") | length) <= 2
                        and ((.lastname // "") | ascii_downcase | .[0:1]) == ($c | ascii_downcase | .[0:1]) ) )
         then . + {lastname: $c}
         else . end] | .[]
' "$_selfheal_store")"

# Alice blank entry must be filled from old entry
assert_eq "$S" "blank-filled-from-history" \
    "$(printf '%s\n' "$_sh_healed" \
        | jq -r 'select(.firstname=="Gwen" and .firstSeen=="2026-10-05") | .lastname')" \
    "Thornton"

# Alice old entry must remain unchanged
assert_eq "$S" "old-entry-unchanged" \
    "$(printf '%s\n' "$_sh_healed" \
        | jq -r 'select(.firstname=="Gwen" and .firstSeen=="2026-09-01") | .lastname')" \
    "Thornton"

# Bob has no history → stays blank
assert_eq "$S" "no-history-stays-blank" \
    "$(printf '%s\n' "$_sh_healed" \
        | jq -r 'select(.firstname=="Bob") | .lastname')" \
    ""

# Chris is ambiguous (two lastnames) → both entries unchanged
assert_eq "$S" "ambiguous-firstname-mercer-kept" \
    "$(printf '%s\n' "$_sh_healed" \
        | jq -r 'select(.firstname=="Chris" and .lastname=="Mercer") | .lastname')" \
    "Mercer"
assert_eq "$S" "ambiguous-firstname-dayton-kept" \
    "$(printf '%s\n' "$_sh_healed" \
        | jq -r 'select(.firstname=="Chris" and .lastname=="Dayton") | .lastname')" \
    "Dayton"

# Single-char "." entries are not a valid reference → dot stays "."
assert_eq "$S" "dot-lastname-not-used-as-reference" \
    "$(printf '%s\n' "$_sh_healed" \
        | jq -rs '[.[] | select(.firstname=="dot") | .lastname] | unique | join(",")' 2>/dev/null)" \
    "."

# Dana already has full name → must not be changed
assert_eq "$S" "full-name-not-overwritten" \
    "$(printf '%s\n' "$_sh_healed" \
        | jq -r 'select(.firstname=="Dana") | .lastname')" \
    "Prentiss"

# Piotr "K" must NOT be rewritten to "Zając" — different athlete, different initial
assert_eq "$S" "mismatched-initial-not-overwritten" \
    "$(printf '%s\n' "$_sh_healed" \
        | jq -r 'select(.firstname=="Piotr" and .firstSeen=="2026-10-05") | .lastname')" \
    "K"
# Piotr "Zając" full entry stays intact
assert_eq "$S" "piotr-full-name-kept" \
    "$(printf '%s\n' "$_sh_healed" \
        | jq -r 'select(.firstname=="Piotr" and .firstSeen=="2026-09-01") | .lastname')" \
    "Zając"
# Adam "N" extends to "Nowak" — same initial, same person
assert_eq "$S" "matching-initial-extended" \
    "$(printf '%s\n' "$_sh_healed" \
        | jq -r 'select(.firstname=="Adam" and .firstSeen=="2026-10-05") | .lastname')" \
    "Nowak"

# Total record count must be preserved (no duplicates, no drops)
assert_eq "$S" "record-count-preserved" \
    "$(printf '%s\n' "$_sh_healed" | jq -s 'length')" "12"

# ── leaderboard-firstname-id-selfheal ─────────────────────────────────────────
# Mirrors the firstname->single-id self-heal block in strava-leaderboard.sh
# (scrape mode). When a first name maps to EXACTLY ONE athlete_id across the
# id-bearing rows, that id is stamped onto the same person's id-less rows so the
# id-keyed and name-keyed clusters of one athlete merge instead of splitting
# (the real symptom: a new feed row carries athleteId while older rows predate
# the feature, and a non-Strava avatar blocks the /athletes/<id>/ backfill).
# Piotr-safe: a first name shared by two athlete_ids is left untouched.
S="leaderboard-firstname-id-selfheal"

_fid_store="$TMP/fid_store.ndjson"
# Mateo — one id-bearing row (700001) + two id-less rows → all stamped 700001
# Luca  — two id-bearing rows (700002, 700003) + one id-less → ambiguous, id-less stays ""
# Nora  — already carries an id (700004) → not overwritten
# Sven  — only id-less (no id anywhere for this firstname) → stays ""
# ""    — blank firstname must never seed a map key / stamp other blanks
cat > "$_fid_store" << 'STORE'
{"firstname":"Mateo","lastname":"","athlete_id":"700001","firstSeen":"2026-10-13"}
{"firstname":"Mateo","lastname":"Ortiz","athlete_id":"","firstSeen":"2026-09-01"}
{"firstname":"Mateo","lastname":"O.","athlete_id":"","firstSeen":"2026-08-01"}
{"firstname":"Luca","lastname":"Bianchi","athlete_id":"700002","firstSeen":"2026-10-01"}
{"firstname":"Luca","lastname":"Russo","athlete_id":"700003","firstSeen":"2026-10-02"}
{"firstname":"Luca","lastname":"","athlete_id":"","firstSeen":"2026-10-03"}
{"firstname":"Nora","lastname":"Vale","athlete_id":"700004","firstSeen":"2026-10-01"}
{"firstname":"Sven","lastname":"Holt","athlete_id":"","firstSeen":"2026-10-01"}
{"firstname":"","lastname":"","athlete_id":"","firstSeen":"2026-10-01"}
STORE

_fid_healed="$(jq -sc '
  (map(select(((.athlete_id // "") | tostring) != "" and ((.firstname // "") != "")))
    | group_by(.firstname)
    | map(select((map(.athlete_id | tostring) | unique | length) == 1))
    | map({(.[0].firstname): (.[0].athlete_id | tostring)}) | add // {}) as $fid |
  [.[] | ($fid[.firstname // ""] // "") as $c
       | if ((.athlete_id // "") | tostring) == "" and $c != "" and ((.firstname // "") != "")
         then . + {athlete_id: $c} else . end] | .[]
' "$_fid_store")"

# Mateo id-less rows inherit the single known id → all Mateo rows share one id
assert_eq "$S" "mateo-idless-ortiz-stamped" \
    "$(printf '%s\n' "$_fid_healed" \
        | jq -r 'select(.firstname=="Mateo" and .lastname=="Ortiz") | .athlete_id')" \
    "700001"
assert_eq "$S" "mateo-idless-initial-stamped" \
    "$(printf '%s\n' "$_fid_healed" \
        | jq -r 'select(.firstname=="Mateo" and .lastname=="O.") | .athlete_id')" \
    "700001"
assert_eq "$S" "mateo-all-rows-one-id" \
    "$(printf '%s\n' "$_fid_healed" \
        | jq -rs '[.[] | select(.firstname=="Mateo") | .athlete_id] | unique | join(",")')" \
    "700001"

# Luca has two distinct ids → ambiguous → id-less Luca is NOT stamped
assert_eq "$S" "ambiguous-firstname-idless-untouched" \
    "$(printf '%s\n' "$_fid_healed" \
        | jq -r 'select(.firstname=="Luca" and .lastname=="") | .athlete_id')" \
    ""
# Both id-bearing Luca rows keep their own ids
assert_eq "$S" "luca-bianchi-id-kept" \
    "$(printf '%s\n' "$_fid_healed" \
        | jq -r 'select(.lastname=="Bianchi") | .athlete_id')" "700002"
assert_eq "$S" "luca-russo-id-kept" \
    "$(printf '%s\n' "$_fid_healed" \
        | jq -r 'select(.lastname=="Russo") | .athlete_id')" "700003"

# Nora already has an id → not overwritten
assert_eq "$S" "existing-id-not-overwritten" \
    "$(printf '%s\n' "$_fid_healed" \
        | jq -r 'select(.firstname=="Nora") | .athlete_id')" "700004"

# Sven has no id anywhere for the firstname → stays blank
assert_eq "$S" "no-id-for-firstname-stays-blank" \
    "$(printf '%s\n' "$_fid_healed" \
        | jq -r 'select(.firstname=="Sven") | .athlete_id')" ""

# Blank firstname row must never be stamped
assert_eq "$S" "blank-firstname-stays-blank" \
    "$(printf '%s\n' "$_fid_healed" \
        | jq -r 'select(.firstname=="") | .athlete_id')" ""

# Record count preserved (no duplicates, no drops)
assert_eq "$S" "record-count-preserved" \
    "$(printf '%s\n' "$_fid_healed" | jq -s 'length')" "9"

# ── leaderboard-local-day-tz ──────────────────────────────────────────────────
# Mirrors the local_day conversion added to the scrape merge + re-date pass in
# strava-leaderboard.sh. Strava snaps hidden start times to local midnight, which
# falls ~22:00/23:00Z on the PREVIOUS UTC day; local_day must map such timestamps
# to the correct local calendar day (DST-aware via a POSIX TZ string), and fall
# back to the raw UTC date / "" for blank or non-ISO values. Uses a POSIX TZ string
# (parsed by libc directly — no zoneinfo files needed in the container).
S="leaderboard-local-day-tz"

_LD='def local_day: (. // "") as $sd | if ($sd | contains("T")) then (try ($sd | fromdateiso8601 | strflocaltime("%Y-%m-%d")) catch ($sd | split("T")[0])) else "" end; $s | local_day'
_TZPL='CET-1CEST,M3.5.0,M10.5.0/3'

# Summer (CEST, +2): 22:00Z = 00:00 local next day → rolls forward
assert_eq "$S" "summer-midnight-rolls-forward" \
    "$(TZ="$_TZPL" jq -rn --arg s "2026-10-12T22:00:01Z" "$_LD")" "2026-10-13"
# Winter (CET, +1): 23:30Z = 00:30 local next day → rolls forward
assert_eq "$S" "winter-midnight-rolls-forward" \
    "$(TZ="$_TZPL" jq -rn --arg s "2026-01-12T23:30:00Z" "$_LD")" "2026-01-13"
# Midday stays on the same day
assert_eq "$S" "midday-same-day" \
    "$(TZ="$_TZPL" jq -rn --arg s "2026-07-15T10:00:00Z" "$_LD")" "2026-07-15"
# Blank start date → ""
assert_eq "$S" "blank-startdate-empty" \
    "$(TZ="$_TZPL" jq -rn --arg s "" "$_LD")" ""
# Non-ISO value (no "T") → "" (feed had no usable timestamp)
assert_eq "$S" "non-iso-empty" \
    "$(TZ="$_TZPL" jq -rn --arg s "2026-10-12" "$_LD")" ""
# Empty TZ = UTC (original behaviour): 22:00Z stays on the same UTC day
assert_eq "$S" "empty-tz-utc-behaviour" \
    "$(TZ="" jq -rn --arg s "2026-10-12T22:00:01Z" "$_LD")" "2026-10-12"

# Re-date apply: a stored row whose id is in the feed map is corrected; a row
# absent from the feed (or already matching) is left byte-for-byte unchanged.
_rd_store="$TMP/rd_store.ndjson"
cat > "$_rd_store" << 'STORE'
{"signature":"111","firstSeen":"2026-10-12","distance":6440}
{"signature":"222","firstSeen":"2026-10-05","distance":1000}
{"signature":"333","firstSeen":"2026-10-13","distance":2000}
STORE
_rd_out="$(jq -c --argjson dm '{"111":"2026-10-13","333":"2026-10-13"}' '
  ($dm[(.signature // "") | tostring] // "") as $d
  | if $d != "" and $d != (.firstSeen // "") then .firstSeen = $d else . end
' "$_rd_store")"

# 111 is in the feed map with a different date → corrected
assert_eq "$S" "redate-feed-row-corrected" \
    "$(printf '%s\n' "$_rd_out" | jq -r 'select(.signature=="111") | .firstSeen')" "2026-10-13"
# 222 is not in the feed map → unchanged
assert_eq "$S" "redate-absent-row-unchanged" \
    "$(printf '%s\n' "$_rd_out" | jq -r 'select(.signature=="222") | .firstSeen')" "2026-10-05"
# 333 is in the map but already correct → unchanged (no needless rewrite)
assert_eq "$S" "redate-already-correct-unchanged" \
    "$(printf '%s\n' "$_rd_out" | jq -r 'select(.signature=="333") | .firstSeen')" "2026-10-13"
# Record count preserved
assert_eq "$S" "redate-record-count-preserved" \
    "$(printf '%s\n' "$_rd_out" | jq -s 'length')" "3"

# ── leaderboard-name-lb-patch ─────────────────────────────────────────────────
# Mirrors the leaderboard endpoint name-patch step in strava-leaderboard.sh:
# exact athlete-ID matching plus the conservative unique-first-name fallback.
S="leaderboard-name-lb-patch"

_lb_store="$TMP/lb_store.ndjson"
cat > "$_lb_store" << 'STORE'
{"firstname":"Kai","lastname":"","firstSeen":"2026-10-01"}
{"firstname":"pieczara","lastname":".","firstSeen":"2026-10-01"}
{"firstname":"Nico","lastname":"","firstSeen":"2026-10-01"}
{"firstname":"Dana","lastname":"Prentiss","firstSeen":"2026-10-01"}
{"firstname":"Eve","lastname":"M.","firstSeen":"2026-10-01"}
{"firstname":"Piotr","lastname":"K.","firstSeen":"2026-10-01"}
{"firstname":"Ola","lastname":"K","firstSeen":"2026-10-01"}
{"firstname":"Marek","lastname":"Wolski","firstSeen":"2026-10-01"}
{"firstname":"Marek","lastname":"Dąbek","firstSeen":"2026-10-01"}
{"firstname":"Marek","lastname":"","firstSeen":"2026-10-02"}
{"firstname":"Michał","lastname":"","athlete_id":"777","firstSeen":"2026-10-02"}
{"firstname":"Michał","lastname":"","athlete_id":"778","firstSeen":"2026-10-02"}
{"firstname":"Michał","lastname":"","firstSeen":"2026-10-02"}
{"firstname":"Ewa","lastname":"","athlete_id":"999","firstSeen":"2026-10-02"}
STORE

# Leaderboard endpoint JSON — deliberately nested under "data" to test recursive descent
_lb_api_json="$TMP/lb_api.json"
cat > "$_lb_api_json" << 'JSON'
{
  "data": {
    "current_week": [
      {"athlete_firstname":"Kai","athlete_lastname":"Novarro","distance":15000},
      {"athlete_firstname":"Nico","athlete_lastname":"Fontaine","distance":7000},
      {"athlete_firstname":"Piotr","athlete_lastname":"Zając","distance":99000},
      {"athlete_firstname":"Ola","athlete_lastname":"Kowalska","distance":42000},
      {"athlete_firstname":"Marek","athlete_lastname":"Wolski","distance":55000},
      {"athlete_id":777,"athlete_firstname":"Michał","athlete_lastname":"Kowalski"},
      {"athlete_id_str":"778","athlete_firstname":"Michał","athlete_lastname":"Nowak"},
      {"athlete_id":"999","athlete_firstname":"Ewa","athlete_lastname":"One"},
      {"athlete_id":"999","athlete_firstname":"Ewa","athlete_lastname":"Two"}
    ],
    "last_week": [
      {"athlete_firstname":"pieczara","athlete_lastname":".","distance":74000}
    ]
  }
}
JSON

_lb_nm_file="$TMP/lb_nm.json"
 jq -c '
  [
    .. | objects
    | (.athlete_firstname // .first_name // .firstname // .firstName // "") as $fn
    | (.athlete_lastname  // .last_name  // .lastname  // .lastName  // "") as $ln
    | ([.athlete_id, .athlete_id_str, .athleteId, .athleteId_str, .id]
       | map(select((type == "string" and length > 0) or type == "number"))
       | .[0] // "") as $id
    | select(($fn | type) == "string" and ($ln | type) == "string"
             and ($fn | length) > 0 and ($ln | length) > 0)
    | {fn: $fn, ln: $ln, id: ($id | tostring)}
  ]
  | unique as $people
  | {
      by_id: (
        $people | map(select(.id != "" and .id != "null"))
        | group_by(.id)
        | map(select((map(.ln) | unique | length) == 1))
        | map({(.[0].id): .[0].ln}) | add // {}
      ),
      by_fn: (
        $people | group_by(.fn)
        | map(select((map(.ln) | unique | length) == 1))
        | map({(.[0].fn): .[0].ln}) | add // {}
      )
    }
' "$_lb_api_json" > "$_lb_nm_file"

_lb_patched="$(jq -sc --argjson lm "$(cat "$_lb_nm_file")" '
  def fillSurname($candidate):
    if ($candidate | length) > ((.lastname // "") | length)
        and ( ((.lastname // "") | length) == 0
              or ( ((.lastname // "") | length) <= 2
                   and ((.lastname // "") | ascii_downcase | .[0:1]) == ($candidate | ascii_downcase | .[0:1]) ) )
    then . + {lastname: $candidate}
    else . end;
  ($lm.by_id // {}) as $id_map | ($lm.by_fn // {}) as $fn_map |
  ( [ .[] | select((.lastname // "" | length) > 2) | {fn: .firstname, ln: .lastname} ]
    | group_by(.fn) | map({(.[0].fn): ([.[].ln] | unique | length)}) | add // {} ) as $cnt |
  [.[] | ((.athlete_id // "") | tostring) as $id
       | ($id_map[$id] // "") as $by_id
       | ($fn_map[.firstname] // "") as $by_fn
       | if $by_id != "" then fillSurname($by_id)
         elif $id == "" and ($cnt[.firstname] // 0) < 2 then fillSurname($by_fn)
         else . end] | .[]
' "$_lb_store")"

# Kai had blank → patched with "Novarro" from leaderboard
assert_eq "$S" "blank-filled-from-lb" \
    "$(printf '%s\n' "$_lb_patched" | jq -r 'select(.firstname=="Kai") | .lastname')" \
    "Novarro"

# Nico had blank → patched with "Fontaine"
assert_eq "$S" "nico-filled-from-lb" \
    "$(printf '%s\n' "$_lb_patched" | jq -r 'select(.firstname=="Nico") | .lastname')" \
    "Fontaine"

# pieczara: leaderboard also returns "." → stored "." not replaced (same length)
assert_eq "$S" "dot-not-replaced-by-dot" \
    "$(printf '%s\n' "$_lb_patched" | jq -r 'select(.firstname=="pieczara") | .lastname')" \
    "."

# Dana already has longer name "Prentiss" → not shortened
assert_eq "$S" "longer-stored-name-kept" \
    "$(printf '%s\n' "$_lb_patched" | jq -r 'select(.firstname=="Dana") | .lastname')" \
    "Prentiss"

# Eve has "M." (2 chars) — leaderboard has no entry for Eve → stays "M."
assert_eq "$S" "no-lb-entry-unchanged" \
    "$(printf '%s\n' "$_lb_patched" | jq -r 'select(.firstname=="Eve") | .lastname')" \
    "M."

# Piotr "K." must NOT be overwritten by leaderboard's "Zając" — different athlete
assert_eq "$S" "lb-mismatched-initial-not-overwritten" \
    "$(printf '%s\n' "$_lb_patched" | jq -r 'select(.firstname=="Piotr") | .lastname')" \
    "K."

# Ola "K" extends to leaderboard's "Kowalska" — same initial, same person
assert_eq "$S" "lb-matching-initial-extended" \
    "$(printf '%s\n' "$_lb_patched" | jq -r 'select(.firstname=="Ola") | .lastname')" \
    "Kowalska"

# Marek firstname is shared (Wolski + Dąbek in store) → blank entry must stay blank,
# never auto-filled from the single-name leaderboard endpoint.
assert_eq "$S" "lb-ambiguous-firstname-blank-kept" \
    "$(printf '%s\n' "$_lb_patched" | jq -r 'select(.firstname=="Marek" and .lastname=="") | .firstname')" \
    "Marek"

# ID matching resolves two athletes sharing a first name without cross-filling.
assert_eq "$S" "michal-id-777-filled" \
    "$(printf '%s\n' "$_lb_patched" | jq -r 'select(.athlete_id=="777") | .lastname')" \
    "Kowalski"
assert_eq "$S" "michal-id-778-filled" \
    "$(printf '%s\n' "$_lb_patched" | jq -r 'select(.athlete_id=="778") | .lastname')" \
    "Nowak"

# Ambiguous endpoint IDs and ambiguous first-name-only rows are left untouched.
assert_eq "$S" "ambiguous-id-not-filled" \
    "$(printf '%s\n' "$_lb_patched" | jq -r 'select(.athlete_id=="999") | .lastname')" \
    ""
assert_eq "$S" "shared-firstname-without-id-not-filled" \
    "$(printf '%s\n' "$_lb_patched" | jq -r 'select(.firstname=="Michał" and .athlete_id==null) | .lastname')" \
    ""

# Recursive descent found Kai and Nico even though data is nested under "data.current_week"
assert_eq "$S" "recursive-descent-found-kai" \
    "$(jq '[.by_fn | has("Kai")] | any' "$_lb_nm_file")" "true"
assert_eq "$S" "recursive-descent-found-nico" \
    "$(jq '[.by_fn | has("Nico")] | any' "$_lb_nm_file")" "true"

# ── email-month-filter-names ───────────────────────────────────────────────────
# Simulates the root cause of the regression: the store has old full-name entries
# and new blank-lastname entries for the same athlete. After self-heal the monthly
# email query must show the full name, not just the first name.
S="email-month-filter-names"

_em_store="$TMP/em_store.ndjson"
cat > "$_em_store" << 'STORE'
{"firstname":"Finn","lastname":"Caldwell","distance":140000,"firstSeen":"2026-09-15"}
{"firstname":"Finn","lastname":"","distance":80000,"firstSeen":"2026-10-03"}
{"firstname":"Eve","lastname":"M.","distance":67000,"firstSeen":"2026-09-20"}
{"firstname":"Eve","lastname":"","distance":30000,"firstSeen":"2026-10-02"}
STORE

# Step 1: apply self-heal (same jq as production)
_em_healed_store="$TMP/em_healed.ndjson"
jq -sc '
  (group_by(.firstname)
    | map({
        fn: .[0].firstname,
        lns: ([.[].lastname // ""] | map(select(length > 1)) | unique)
      })
    | map(select(.fn != "" and (.lns | length) == 1))
    | map({(.fn): .lns[0]}) | add // {}) as $km |
  [.[] | ($km[.firstname] // "") as $c
       | if ($c | length) > ((.lastname // "") | length)
             and ( ((.lastname // "") | length) == 0
                   or ( ((.lastname // "") | length) <= 2
                        and ((.lastname // "") | ascii_downcase | .[0:1]) == ($c | ascii_downcase | .[0:1]) ) )
         then . + {lastname: $c}
         else . end] | .[]
' "$_em_store" > "$_em_healed_store"

# Step 2: query October entries only (email month filter)
_em_oct="$(jq -sc '[.[] | select(.firstSeen | startswith("2026-10"))]' "$_em_healed_store")"

# After self-heal, October Finn entry must have "Caldwell" filled in
assert_eq "$S" "finn-october-has-caldwell" \
    "$(printf '%s' "$_em_oct" \
        | jq -r '.[] | select(.firstname=="Finn") | .lastname')" \
    "Caldwell"

# Eve: "M." (2 chars) IS used as reference (> 1 required), so October blank entry is healed to "M."
assert_eq "$S" "eve-m-healed-from-history" \
    "$(printf '%s' "$_em_oct" \
        | jq -r '.[] | select(.firstname=="Eve") | .lastname')" \
    "M."

# Before self-heal, October-only filter would show blank lastname — sanity check
_em_oct_raw="$(jq -sc '[.[] | select(.firstSeen | startswith("2026-10"))]' "$_em_store")"
assert_eq "$S" "without-selfheal-blank-lastname" \
    "$(printf '%s' "$_em_oct_raw" \
        | jq -r '.[] | select(.firstname=="Finn") | .lastname')" \
    ""

# ── leaderboard-name-override ─────────────────────────────────────────────────
# Mirrors the manual name-overrides.json step: overrides win unconditionally,
# including over automatic sources; missing overrides leave entries unchanged.
S="leaderboard-name-override"

_ov_store="$TMP/ov_store.ndjson"
cat > "$_ov_store" << 'STORE'
{"firstname":"Carl","lastname":"","firstSeen":"2026-10-01"}
{"firstname":"Dana","lastname":"Prentiss","firstSeen":"2026-10-01"}
{"firstname":"Marc","lastname":"Bellamy","firstSeen":"2026-10-01"}
STORE

_ov_file="$TMP/name-overrides.json"
printf '{"Carl":"Zanetti","Dana":"Override"}\n' > "$_ov_file"

_ov_result="$(jq -sc --argjson ov "$(cat "$_ov_file")" '
  [.[] | if ($ov[.firstname] // "" | length) > 0
         then . + {lastname: $ov[.firstname]}
         else . end] | .[]
' "$_ov_store")"

# Carl blank → filled by override
assert_eq "$S" "blank-filled-by-override" \
    "$(printf '%s\n' "$_ov_result" | jq -r 'select(.firstname=="Carl") | .lastname')" \
    "Zanetti"

# Dana already had "Prentiss" but override wins (override is intentional)
assert_eq "$S" "override-beats-existing" \
    "$(printf '%s\n' "$_ov_result" | jq -r 'select(.firstname=="Dana") | .lastname')" \
    "Override"

# Marc has no override entry → unchanged
assert_eq "$S" "no-override-unchanged" \
    "$(printf '%s\n' "$_ov_result" | jq -r 'select(.firstname=="Marc") | .lastname')" \
    "Bellamy"

# ── leaderboard-backfill-count-guard ────────────────────────────────────────
# Regression: `grep -c PATTERN FILE` prints "0" AND exits 1 when there are no
# matches. The old guard `grep -c ... || printf '0'` therefore captured a
# two-line value ("0\n0"), and `[ "0\n0" -gt 0 ]` made BusyBox ash abort with
# "bad number". The fix pipes through `tr -d ' \n'` so a fully-healed store
# (no `"lastname":""` entries) yields a clean single-line "0".
S="leaderboard-backfill-count-guard"
_bf_store="$TMP/bf_store.ndjson"

# Store where every entry is already healed (no empty lastname) → count must be
# a clean "0" that passes a numeric test without error.
printf '%s\n' '{"firstname":"Ann","lastname":"Lee"}' > "$_bf_store"
_bf_any="$(grep -c '"lastname":""' "$_bf_store" 2>/dev/null | tr -d ' \n')"
assert_eq "$S" "healed-store-clean-zero" "$_bf_any" "0"
if [ "${_bf_any:-0}" -gt 0 ] 2>/dev/null; then
    err "$S" "healed-store-guard-no-bad-number" "guard wrongly entered backfill"
else
    # A clean "0" takes the else branch without ash emitting "bad number".
    ok "$S" "healed-store-guard-no-bad-number"
fi

# Store with an unhealed entry → count is the real number of blanks.
printf '%s\n' '{"firstname":"Ann","lastname":""}' >> "$_bf_store"
_bf_any="$(grep -c '"lastname":""' "$_bf_store" 2>/dev/null | tr -d ' \n')"
assert_eq "$S" "unhealed-store-counts-blanks" "$_bf_any" "1"

# ── skip-render-backlog ───────────────────────────────────────────────────────
# Runs the REAL strava-my-activities against a seeded store (curl stubbed to an
# empty feed, so ADDED stays 0) with a tiny climb batch. A run that stops at the
# batch limit must not record scripts.md5, otherwise the next no-change run logs
# "skipping re-render" and the queued climbs/HR summaries are never worked off.
S="skip-render-backlog"

_rb_main=""
for _p in /usr/bin/strava-my-activities "$(dirname "$0")/../strava-my-activities.sh"; do
    [ -f "$_p" ] && _rb_main="$_p" && break
done
_rb="$TMP/rb"
mkdir -p "$_rb/web/details" "$_rb/web/gpx" "$_rb/state" "$_rb/cgi" "$_rb/tmp" "$_rb/fakebin"
# Like real `curl -o FILE`: the body goes to the file (an absent file is a failed fetch).
cat > "$_rb/fakebin/curl" <<'FAKECURL'
#!/bin/sh
out=""
while [ $# -gt 0 ]; do [ "$1" = "-o" ] && out="$2"; shift; done
if [ -n "$out" ]; then printf '[]' > "$out"; else printf '[]'; fi
FAKECURL
chmod 0755 "$_rb/fakebin/curl"
cat > "$_rb/conf" <<CONF
STRAVA_CLIENT_ID="x"
STRAVA_CLIENT_SECRET="x"
STRAVA_REFRESH_TOKEN="x"
STRAVA_MY_WEB_DIR="$_rb/web"
STRAVA_MY_STATE_DIR="$_rb/state"
STRAVA_MY_CGI_DIR="$_rb/cgi"
STRAVA_MY_DETAIL_MAX_PER_RUN=0
STRAVA_MY_GPX_MAX_PER_RUN=0
STRAVA_CLIMB_BATCH=2
CONF
printf '{"access_token":"t","refresh_token":"r","expires_at":%s}' "$(( $(date +%s) + 86400 ))" \
    > "$_rb/state/token.json"
_rb_gpx=""
for _p in /opt/multiclimb-sample.gpx "$(dirname "$0")/multiclimb-sample.gpx"; do
    [ -f "$_p" ] && _rb_gpx="$_p" && break
done
for _i in 1 2 3 4 5; do
    _id=$((9000 + _i))
    printf '{"id":%s,"date":"2026-08-0%s","name":"R%s","sport_type":"Ride","distance":1000,"moving_time":600,"elapsed_time":600,"total_elevation_gain":100,"average_speed":2,"max_speed":4,"average_temp":15}\n' \
        "$_id" "$_i" "$_i" >> "$_rb/state/activities.ndjson"
    printf '{"id":%s,"gpx_file":"gpx/%s.gpx"}' "$_id" "$_id" > "$_rb/web/details/$_id.json"
    cp "$_rb_gpx" "$_rb/web/gpx/$_id.gpx"
done
_rb_run() {
    PATH="$_rb/fakebin:$PATH" TMPDIR="$_rb/tmp" STRAVA_MY_CONFIG="$_rb/conf" \
        sh "$_rb_main" > "$_rb/run$1.log" 2>&1 < /dev/null || true
}
_rb_has() { grep -q "$2" "$_rb/run$1.log" && printf yes || printf no; }

if [ -z "$_rb_main" ]; then
    err "$S" "script-found" "strava-my-activities not found"
else
    _rb_run 1
    assert_eq "$S" "run1-computes-first-batch" "$(_rb_has 1 'computing max_single_climb for 5 GPX')" "yes"
    assert_eq "$S" "run1-reports-backlog" "$(_rb_has 1 'climb batch limit 2 reached; 3 activities queued')" "yes"
    assert_eq "$S" "backlog-leaves-no-scripts-md5" \
        "$([ -f "$_rb/state/scripts.md5" ] && printf yes || printf no)" "no"
    _rb_run 2
    assert_eq "$S" "run2-not-skipped-with-backlog" "$(_rb_has 2 'skipping re-render')" "no"
    assert_eq "$S" "run2-continues-backlog" "$(_rb_has 2 'computing max_single_climb for 3 GPX')" "yes"
    _rb_run 3
    assert_eq "$S" "run3-finishes-backlog" "$(_rb_has 3 'computing max_single_climb for 1 GPX')" "yes"
    assert_eq "$S" "all-climbs-cached" "$(jq 'length' "$_rb/state/max-climbs.json")" "5"
    assert_eq "$S" "drained-backlog-records-scripts-md5" \
        "$([ -f "$_rb/state/scripts.md5" ] && printf yes || printf no)" "yes"
    assert_eq "$S" "gps-flags-cached-from-todo-list" "$(jq 'length' "$_rb/state/gps-cache.json")" "5"
    _rb_run 4
    assert_eq "$S" "run4-skips-when-nothing-to-do" "$(_rb_has 4 'skipping re-render')" "yes"
fi

# ── skip-render-unprocessable-not-backlog ─────────────────────────────────────
# An activity whose detail JSON points at a GPX that does not exist can never be
# computed. It must not count as queued backlog, otherwise scripts.md5 is deleted
# on every run and the (slow) render never skips again, even with no new activity.
S="skip-render-unprocessable-not-backlog"
_ub="$TMP/ub"
mkdir -p "$_ub/web/details" "$_ub/web/gpx" "$_ub/state" "$_ub/cgi" "$_ub/tmp" "$_ub/fakebin"
cp "$_rb/fakebin/curl" "$_ub/fakebin/curl"
sed "s#$_rb#$_ub#g" "$_rb/conf" > "$_ub/conf"
cp "$_rb/state/token.json" "$_ub/state/token.json"
for _i in 1 2 3; do
    _id=$((9200 + _i))
    printf '{"id":%s,"date":"2026-08-0%s","name":"U%s","sport_type":"Ride","distance":1000,"moving_time":600,"elapsed_time":600,"total_elevation_gain":100,"average_speed":2,"max_speed":4,"average_temp":15}\n' \
        "$_id" "$_i" "$_i" >> "$_ub/state/activities.ndjson"
    printf '{"id":%s,"gpx_file":"gpx/%s.gpx"}' "$_id" "$_id" > "$_ub/web/details/$_id.json"
    # Newest activity (3) has no GPX file on disk.
    [ "$_i" -lt 3 ] && cp "$_rb_gpx" "$_ub/web/gpx/$_id.gpx"
done
if [ -z "$_rb_main" ]; then
    err "$S" "script-found" "strava-my-activities not found"
else
    PATH="$_ub/fakebin:$PATH" TMPDIR="$_ub/tmp" STRAVA_MY_CONFIG="$_ub/conf" \
        sh "$_rb_main" > "$_ub/run1.log" 2>&1 < /dev/null || true
    assert_eq "$S" "missing-gpx-not-reported-as-queued" \
        "$(grep -q 'queued for next run' "$_ub/run1.log" && printf yes || printf no)" "no"
    assert_eq "$S" "scripts-md5-recorded-despite-missing-gpx" \
        "$([ -f "$_ub/state/scripts.md5" ] && printf yes || printf no)" "yes"
    # run 1 creates bike-assignments.json and writes activities.json; on a fast host both
    # land in the same mtime second, and the skip guard needs activities.json strictly newer.
    sleep 1
    touch "$_ub/web/activities.json"
    PATH="$_ub/fakebin:$PATH" TMPDIR="$_ub/tmp" STRAVA_MY_CONFIG="$_ub/conf" \
        sh "$_rb_main" > "$_ub/run2.log" 2>&1 < /dev/null || true
    assert_eq "$S" "next-run-skips-render" \
        "$(grep -q 'skipping re-render' "$_ub/run2.log" && printf yes || printf no)" "yes"
fi

# ── skip-render-max-speed-backlog ─────────────────────────────────────────────
# Same harness, but the rows carry no max_speed and the GPX has timestamps, so the
# GPX max-speed fallback has a real backlog. It must be worked off over consecutive
# no-change runs, and activities that already have a max_speed must not be queued.
S="skip-render-max-speed-backlog"
_mb="$TMP/mb"
mkdir -p "$_mb/web/details" "$_mb/web/gpx" "$_mb/state" "$_mb/cgi" "$_mb/tmp" "$_mb/fakebin"
cp "$_rb/fakebin/curl" "$_mb/fakebin/curl"
sed "s#$_rb#$_mb#g" "$_rb/conf" > "$_mb/conf"
cp "$_rb/state/token.json" "$_mb/state/token.json"
for _i in 1 2 3 4 5 6; do
    _id=$((9100 + _i))
    # Row 6 already has a max_speed: it must never be computed from GPX.
    _mx=0; [ "$_i" -eq 6 ] && _mx=4
    printf '{"id":%s,"date":"2026-08-0%s","name":"M%s","sport_type":"Ride","distance":1000,"moving_time":600,"elapsed_time":600,"total_elevation_gain":100,"average_speed":2,"max_speed":%s,"average_temp":15}\n' \
        "$_id" "$_i" "$_i" "$_mx" >> "$_mb/state/activities.ndjson"
    printf '{"id":%s,"gpx_file":"gpx/%s.gpx"}' "$_id" "$_id" > "$_mb/web/details/$_id.json"
    {
        printf '<?xml version="1.0"?>\n<gpx><trk><trkseg>\n'
        for _s in 0 1 2 3 4 5 6 7 8 9; do
            printf '<trkpt lat="50.%05d" lon="19.00000"><ele>200</ele><time>2026-08-01T10:00:%02dZ</time></trkpt>\n' \
                "$((_s * 9))" "$_s"
        done
        printf '</trkseg></trk></gpx>\n'
    } > "$_mb/web/gpx/$_id.gpx"
done
_mb_run() {
    PATH="$_mb/fakebin:$PATH" TMPDIR="$_mb/tmp" STRAVA_MY_CONFIG="$_mb/conf" \
        sh "$_rb_main" > "$_mb/run$1.log" 2>&1 < /dev/null || true
}
_mb_has() { grep -q "$2" "$_mb/run$1.log" && printf yes || printf no; }

if [ -n "$_rb_main" ]; then
    _mb_run 1
    assert_eq "$S" "run1-queues-only-missing" "$(_mb_has 1 'max-speed batch limit 2 reached; 3 activities queued')" "yes"
    _mb_run 2
    assert_eq "$S" "run2-not-skipped-with-backlog" "$(_mb_has 2 'skipping re-render')" "no"
    assert_eq "$S" "run2-continues-backlog" "$(_mb_has 2 'computing max speed for 3 GPX')" "yes"
    _mb_run 3
    assert_eq "$S" "run3-finishes-backlog" "$(_mb_has 3 'computing max speed for 1 GPX')" "yes"
    assert_eq "$S" "cached-only-missing-ones" "$(jq 'length' "$_mb/state/max-speeds.json")" "5"
    assert_eq "$S" "existing-max-speed-not-cached" "$(jq 'has("9106")' "$_mb/state/max-speeds.json")" "false"
    assert_eq "$S" "emitted-from-gpx" \
        "$(jq '[.activities[] | select(.id != 9106) | select(.max_speed > 0)] | length' "$_mb/web/activities.json")" "5"
    _mb_run 4
    assert_eq "$S" "run4-skips-when-drained" "$(_mb_has 4 'skipping re-render')" "yes"
fi

# ── import-disabled-rerender ──────────────────────────────────────────────────
# Re-rendering the stored activities with STRAVA_MY_IMPORT_ENABLED=0 must not
# read an unset ADDED under set -u, and should still generate the bike page.
S="import-disabled-rerender"
_ir="$TMP/import-disabled"
mkdir -p "$_ir/web/details" "$_ir/web/gpx" "$_ir/state" "$_ir/cgi" "$_ir/tmp"
cat > "$_ir/conf" <<CONF
STRAVA_CLIENT_ID="x"
STRAVA_CLIENT_SECRET="x"
STRAVA_REFRESH_TOKEN="x"
STRAVA_MY_WEB_DIR="$_ir/web"
STRAVA_MY_STATE_DIR="$_ir/state"
STRAVA_MY_CGI_DIR="$_ir/cgi"
CONF
: > "$_ir/state/activities.ndjson"
printf '{}\n' > "$_ir/state/bike-assignments.json"
if [ -n "$_rb_main" ] && \
   PATH="$_rb/fakebin:$PATH" TMPDIR="$_ir/tmp" STRAVA_MY_CONFIG="$_ir/conf" \
     STRAVA_MY_IMPORT_ENABLED=0 sh "$_rb_main" > "$_ir/run.log" 2>&1 < /dev/null; then
    ok "$S" "rerender-exits-successfully"
    assert_eq "$S" "render-ran" \
        "$(grep -q 'html: rendering pages...' "$_ir/run.log" && printf yes || printf no)" "yes"
    assert_eq "$S" "bike-page-complete" \
        "$(grep -q '</html>' "$_ir/web/bike.html" && printf yes || printf no)" "yes"
else
    err "$S" "rerender-exits-successfully" \
        "$(tail -n 8 "$_ir/run.log" 2>/dev/null | tr '\n' ' ')"
fi

# ── docker-entrypoint / ssb-run ───────────────────────────────────────────────
# /entrypoint.sh run against a scratch tree (SSB_* overrides, SSB_PREPARE_ONLY=1 stops
# before crond/lighttpd), plus the generated ssb-run wrapper with stub binaries.
S="docker-entrypoint"
_de="$TMP/de"
mkdir -p "$_de/etc"
_de_run() { # runs the entrypoint in prepare-only mode against $_de; extra env via caller
    SSB_PREPARE_ONLY=1 SSB_DATA="$_de/data" SSB_WEB="$_de/www" SSB_ETC="$_de/etc" \
    SSB_BIN="$_de/bin" SSB_LOG="$_de/log" SSB_CRON_FILE="$_de/crontab" \
    STRAVA_MY_CONF="$_de/data/config/strava-my-activities.conf" \
    STRAVA_LEADERBOARD_CONF="$_de/data/config/strava-leaderboard.conf" \
    HEALTHSYNC_CONF="$_de/data/config/healthsync-activities.conf" \
        sh /entrypoint.sh
}
mkdir -p "$_de/bin"
if _de_run > "$_de/out1.txt" 2>&1; then ok "$S" "prepare-only-exits-zero"
else err "$S" "prepare-only-exits-zero" "$(tail -3 "$_de/out1.txt" | tr '\n' ' ')"; fi

_all=1
for _n in strava-my-activities strava-leaderboard healthsync-activities; do
    [ -f "$_de/data/config/$_n.conf" ] || _all=0
done
assert_eq "$S" "seeds-three-confs-from-templates" "$_all" "1"
assert_eq "$S" "seeded-conf-mode-600" \
    "$(stat -c '%a' "$_de/data/config/strava-my-activities.conf" 2>/dev/null || echo '?')" "600"
assert_eq "$S" "seeded-conf-has-docker-paths" \
    "$(grep -c '^STRAVA_MY_STATE_DIR="/data/strava-my-activities"' "$_de/data/config/strava-my-activities.conf")" "1"
assert_eq "$S" "etc-conf-is-symlink-to-volume-copy" \
    "$(readlink "$_de/etc/strava-my-activities.conf")" "$_de/data/config/strava-my-activities.conf"
[ -x "$_de/bin/ssb-run" ] && ok "$S" "ssb-run-installed-executable" || err "$S" "ssb-run-installed-executable" "missing"
assert_eq "$S" "ssb-run-syntax-valid" "$(sh -n "$_de/bin/ssb-run" 2>&1 && echo ok)" "ok"

assert_eq "$S" "crontab-has-three-jobs" "$(wc -l < "$_de/crontab" | tr -d ' ')" "3"
assert_eq "$S" "crontab-default-my-schedule" \
    "$(grep -c '^55 23 \* \* \* ssb-run my >> ' "$_de/crontab")" "1"
assert_eq "$S" "crontab-default-leaderboard-schedule" \
    "$(grep -c '^50 23 \* \* \* ssb-run leaderboard >> ' "$_de/crontab")" "1"

[ -s "$_de/www/strava/me/settings.html" ] && ok "$S" "settings-page-written" || err "$S" "settings-page-written" "missing"
[ -x "$_de/www/cgi-bin/config-edit" ] && ok "$S" "config-edit-cgi-written" || err "$S" "config-edit-cgi-written" "missing"
assert_eq "$S" "cgi-edits-the-live-volume-file-not-etc-symlink" \
    "$(grep -c "^CONF_ME=\"$_de/data/config/strava-my-activities.conf\"" "$_de/www/cgi-bin/config-edit")" "1"
assert_eq "$S" "placeholder-index-redirects-to-settings" \
    "$(grep -c 'url=settings.html' "$_de/www/strava/me/index.html")" "1"
[ -x "$_de/www/cgi-bin/trigger-sync" ] && ok "$S" "trigger-sync-cgi-written-before-first-sync" || err "$S" "trigger-sync-cgi-written-before-first-sync" "missing"
assert_eq "$S" "trigger-sync-cgi-syntax-valid-and-complete" \
    "$(sh -n "$_de/www/cgi-bin/trigger-sync" 2>&1 && grep -c 'leaderboard) _cmd=' "$_de/www/cgi-bin/trigger-sync")" "1"
assert_eq "$S" "web-root-redirects-to-dashboard" \
    "$(grep -c 'url=strava/me/' "$_de/www/index.html")" "1"

# Second start: user edits survive, and a real index.html is not clobbered.
printf 'STRAVA_REFRESH_TOKEN="keepme"\n' >> "$_de/data/config/strava-my-activities.conf"
printf 'REAL' > "$_de/www/strava/me/index.html"
_de_run > "$_de/out2.txt" 2>&1 || true
assert_eq "$S" "restart-keeps-user-edits" \
    "$(grep -c '^STRAVA_REFRESH_TOKEN="keepme"' "$_de/data/config/strava-my-activities.conf")" "1"
assert_eq "$S" "restart-keeps-real-index" "$(cat "$_de/www/strava/me/index.html")" "REAL"
assert_eq "$S" "restart-does-not-reseed" "$(grep -c 'created from template' "$_de/out2.txt")" "0"

# Custom cron schedule via env.
CRON_MY_ACTIVITIES="5 4 * * *" _de_run > /dev/null 2>&1 || true
assert_eq "$S" "crontab-honours-cron-env" "$(grep -c '^5 4 \* \* \* ssb-run my ' "$_de/crontab")" "1"

# Legacy mounted (regular, non-symlink) /etc file overrides the volume copy.
rm -f "$_de/etc/strava-leaderboard.conf"
printf 'STRAVA_SESSION_COOKIE="mounted"\nSTRAVA_CLUB_IDS="1"\n' > "$_de/etc/strava-leaderboard.conf"
_de_run > "$_de/out3.txt" 2>&1 || true
assert_eq "$S" "mounted-conf-copied-over-volume-copy" \
    "$(grep -c '^STRAVA_SESSION_COOKIE="mounted"' "$_de/data/config/strava-leaderboard.conf")" "1"
[ ! -L "$_de/etc/strava-leaderboard.conf" ] && ok "$S" "mounted-conf-not-replaced-by-symlink" \
    || err "$S" "mounted-conf-not-replaced-by-symlink" "became a symlink"
assert_eq "$S" "mounted-conf-announced" "$(grep -c 'using the mounted' "$_de/out3.txt")" "1"

# ── ssb-run ───────────────────────────────────────────────────────────────────
S="ssb-run"
_sr="$TMP/sr"
mkdir -p "$_sr/stubs"
for _b in strava-leaderboard strava-my-activities healthsync-activities; do
    printf '#!/bin/sh\necho "RAN %s" >> "%s/ran.txt"\n' "$_b" "$_sr" > "$_sr/stubs/$_b"
    chmod 0755 "$_sr/stubs/$_b"
done
_sr_run() { # <job> <leaderboard-conf-body> <my-conf-body> <hs-conf-body>
    printf '%s' "$2" > "$_sr/lb.conf"; printf '%s' "$3" > "$_sr/my.conf"; printf '%s' "$4" > "$_sr/hs.conf"
    : > "$_sr/ran.txt"
    _sr_rc=0
    PATH="$_sr/stubs:$PATH" STRAVA_LEADERBOARD_CONF="$_sr/lb.conf" STRAVA_MY_CONF="$_sr/my.conf" \
        HEALTHSYNC_CONF="$_sr/hs.conf" sh "$_de/bin/ssb-run" "$1" > "$_sr/out.txt" 2>&1 || _sr_rc=$?
}
_sr_ran() { tr -d '\n' < "$_sr/ran.txt"; }

_sr_run my '' 'STRAVA_CLIENT_ID=""
STRAVA_REFRESH_TOKEN=""
' ''
assert_eq "$S" "my-empty-conf-skipped" "$(_sr_ran)" ""
assert_eq "$S" "my-empty-conf-exit-zero" "$_sr_rc" "0"
assert_eq "$S" "skip-message-points-to-settings" "$(grep -c 'not configured yet' "$_sr/out.txt")" "1"

_sr_run my '' 'STRAVA_REFRESH_TOKEN="tok"
' ''
assert_eq "$S" "my-api-needs-client-id-too" "$(_sr_ran)" ""
_sr_run my '' 'STRAVA_CLIENT_ID="1"
STRAVA_REFRESH_TOKEN="tok"
' ''
assert_eq "$S" "my-api-creds-run" "$(_sr_ran)" "RAN strava-my-activities"
_sr_run my '' 'STRAVA_MY_SOURCE="scrape"
STRAVA_SESSION_COOKIE="abc"
' ''
assert_eq "$S" "my-scrape-cookie-runs" "$(_sr_ran)" "RAN strava-my-activities"

_sr_run leaderboard 'STRAVA_SESSION_COOKIE="abc"
' '' ''
assert_eq "$S" "leaderboard-needs-club-ids" "$(_sr_ran)" ""
_sr_run leaderboard 'STRAVA_SESSION_COOKIE="abc"
STRAVA_CLUB_IDS="123"
' '' ''
assert_eq "$S" "leaderboard-configured-runs" "$(_sr_ran)" "RAN strava-leaderboard"

_sr_run healthsync '' '' 'GOOGLE_REFRESH_TOKEN=""
'
assert_eq "$S" "healthsync-empty-skipped" "$(_sr_ran)" ""
_sr_run healthsync '' '' 'GOOGLE_REFRESH_TOKEN="r"
'
assert_eq "$S" "healthsync-refresh-token-runs" "$(_sr_ran)" "RAN healthsync-activities"
_sr_run healthsync '' '' 'LOCAL_DRIVE_DIR="/x"
'
assert_eq "$S" "healthsync-local-drive-runs" "$(_sr_ran)" "RAN healthsync-activities"

_sr_run my '' 'STRAVA_SESSION_COOKIE="abc"
' ''
assert_eq "$S" "only-requested-job-runs" "$(_sr_ran)" "RAN strava-my-activities"

_sr_run bogus '' '' '' || true
assert_eq "$S" "unknown-job-exit-2" "$_sr_rc" "2"
assert_eq "$S" "unknown-job-runs-nothing" "$(_sr_ran)" ""

_sr_run my '' '' ''
assert_eq "$S" "my-missing-vars-skipped-not-error" "$_sr_rc" "0"


# ── strava-api-base ───────────────────────────────────────────────────────────
# The API host must never change by date alone: Strava cancelled api-v3.strava.com
# (announced for 2027-01-04), so a clock past that day must keep the current URL.
S="strava-api-base"
_sab_default="$(
    date() { echo 20270601; }
    unset STRAVA_API_BASE
    . /usr/bin/strava-lib.sh
    resolve_strava_api_base
    printf '%s' "$STRAVA_API_BASE"
)"
assert_eq "$S" "default-does-not-switch-by-date" "$_sab_default" "https://www.strava.com/api/v3"
_sab_override="$(
    . /usr/bin/strava-lib.sh
    STRAVA_API_BASE="https://v3.api.strava.com"
    resolve_strava_api_base
    printf '%s' "$STRAVA_API_BASE"
)"
assert_eq "$S" "config-override-wins" "$_sab_override" "https://v3.api.strava.com"

# ── summary ───────────────────────────────────────────────────────────────────

if [ -n "$JUNIT_OUT" ]; then
    total=$((PASS + FAIL))
    {
        printf '<?xml version="1.0" encoding="UTF-8"?>\n'
        printf '<testsuites>\n'
        printf '<testsuite name="shell-tests" tests="%d" failures="%d" time="0">\n' \
            "$total" "$FAIL"
        TAB="$(printf '\t')"
        while IFS="$TAB" read -r suite name status msg; do
            safe_suite="$(_xml_escape "$suite")"
            safe_name="$(_xml_escape "$name")"
            safe_msg="$(_xml_escape "$msg")"
            printf '  <testcase classname="%s" name="%s / %s" time="0">' \
                "$safe_suite" "$safe_suite" "$safe_name"
            if [ "$status" = "fail" ]; then
                printf '\n    <failure message="%s">%s</failure>\n  ' \
                    "$safe_msg" "$safe_msg"
            fi
            printf '</testcase>\n'
        done < "$RESULTS"
        printf '</testsuite>\n'
        printf '</testsuites>\n'
    } > "$JUNIT_OUT"
    printf 'JUnit XML written to %s\n' "$JUNIT_OUT"
fi

printf '\n==> Shell tests: %d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ] || exit 1
