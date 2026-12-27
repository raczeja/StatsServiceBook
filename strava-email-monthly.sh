#!/bin/sh
# strava-email-monthly / strava-email-weekly / strava-email-yearly — leaderboard emailer.
#
# The same binary is installed under multiple names; behavior is selected by name:
#
#   strava-email-monthly  — emails last month's leaderboard on the 1st of each month.
#     Cron (added by install.sh):
#       0 8 1 * *  /usr/bin/strava-email-monthly >> /var/log/strava-email-monthly.log 2>&1
#     Recipients: STRAVA_EMAIL_TO
#     Test override: STRAVA_EMAIL_TEST_MONTH=2026-07 /usr/bin/strava-email-monthly
#
#   strava-email-weekly   — emails the current month's leaderboard every Monday.
#     Cron (added by install.sh):
#       0 8 * * 1  /usr/bin/strava-email-weekly >> /var/log/strava-email-weekly.log 2>&1
#     Recipients: STRAVA_EMAIL_WEEKLY_TO
#     Test override: STRAVA_WEEKLY_TEST_MONTH=2026-08 /usr/bin/strava-email-weekly
#
#   strava-email-yearly   — emails a full year-in-review on 1 January.
#     Cron (added by install.sh):
#       0 9 1 1 *  /usr/bin/strava-email-yearly >> /var/log/strava-email-yearly.log 2>&1
#     Recipients: STRAVA_EMAIL_YEARLY_TO (fallback: STRAVA_EMAIL_TO)
#     Test override: STRAVA_EMAIL_TEST_YEAR=2025 /usr/bin/strava-email-yearly
#     Content: one block per club — club totals (km / acts / elevation /
#              athletes / avg km/h), top-5 athletes ranked by distance,
#              single-activity highlights (with dates), a Year in Review
#              (Earth/Everest, km-per-month bars, month champions, top-5
#              climbers, biggest single-activity climbs, milestones), then that club's annual podium-points Top 5.
#
# SMTP settings come from /etc/strava-leaderboard.conf (shared by all modes).
# The script is a no-op when the relevant email vars are not configured.

set -eu

STRAVA_LIBDIR="$(dirname "$0")"
# shellcheck disable=SC1090
. "$STRAVA_LIBDIR/strava-lib.sh"

CONFIG="${STRAVA_CONFIG:-/etc/strava-leaderboard.conf}"
[ -f "$CONFIG" ] || die "config not found: $CONFIG (copy config.example and edit it)"
# shellcheck disable=SC1090
. "$CONFIG"

# --- Detect mode from invocation name ----------------------------------------
_mode="monthly"
case "$(basename "$0")" in
    *weekly*) _mode="weekly" ;;
    *yearly*) _mode="yearly" ;;
    *quarterly*)
        log "quarterly email has been removed — skipping"
        exit 0
        ;;
esac

_month_name() {
    case "$1" in
        01) printf 'January' ;; 02) printf 'February' ;;
        03) printf 'March' ;; 04) printf 'April' ;;
        05) printf 'May' ;; 06) printf 'June' ;;
        07) printf 'July' ;; 08) printf 'August' ;;
        09) printf 'September' ;; 10) printf 'October' ;;
        11) printf 'November' ;; 12) printf 'December' ;;
        *) printf '%s' "$1" ;;
    esac
}

_valid_month_key() {
    case "$1" in
        [0-9][0-9][0-9][0-9]-[0-9][0-9]) ;;
        *) return 1 ;;
    esac
    case "${1#*-}" in 0[1-9]|1[012]) return 0 ;; *) return 1 ;; esac
}

_previous_month() {
    _pm_year="${1%%-*}"
    _pm_month="$(expr "${1#*-}" + 0)"
    if [ "$_pm_month" -eq 1 ]; then
        _pm_year=$((_pm_year - 1))
        _pm_month=12
    else
        _pm_month=$((_pm_month - 1))
    fi
    printf '%04d-%02d' "$_pm_year" "$_pm_month"
}

_next_month() {
    _nm_year="${1%%-*}"
    _nm_month="$(expr "${1#*-}" + 0)"
    if [ "$_nm_month" -eq 12 ]; then
        _nm_year=$((_nm_year + 1))
        _nm_month=1
    else
        _nm_month=$((_nm_month + 1))
    fi
    printf '%04d-%02d' "$_nm_year" "$_nm_month"
}

# --- Resolve SMTP credentials (shared by both modes) -------------------------
STRAVA_EMAIL_SMTP="${STRAVA_EMAIL_SMTP:-}"
STRAVA_EMAIL_USER="${STRAVA_EMAIL_USER:-}"

# --- Mode-specific: recipient var and month target ---------------------------
if [ "$_mode" = "weekly" ]; then
    _recipients="${STRAVA_EMAIL_WEEKLY_TO:-}"
    if [ -z "$STRAVA_EMAIL_SMTP" ] || [ -z "$STRAVA_EMAIL_USER" ] || [ -z "$_recipients" ]; then
        log "STRAVA_EMAIL_SMTP / STRAVA_EMAIL_USER / STRAVA_EMAIL_WEEKLY_TO not set in $CONFIG — skipping weekly email"
        exit 0
    fi
    # Current month; override with STRAVA_WEEKLY_TEST_MONTH for testing.
    if [ -n "${STRAVA_WEEKLY_TEST_MONTH:-}" ]; then
        TARGET_MONTH="$STRAVA_WEEKLY_TEST_MONTH"
    else
        TARGET_MONTH="$(date +%Y-%m)"
    fi
    _subject_suffix=" (Weekly Update)"
    _subheader_suffix=" &mdash; Weekly Update"
    _no_data_msg_suffix=" so far in"
elif [ "$_mode" = "yearly" ]; then
    _recipients="${STRAVA_EMAIL_YEARLY_TO:-${STRAVA_EMAIL_WEEKLY_TO:-}}"
    if [ -z "$STRAVA_EMAIL_SMTP" ] || [ -z "$STRAVA_EMAIL_USER" ] || [ -z "$_recipients" ]; then
        log "STRAVA_EMAIL_SMTP / STRAVA_EMAIL_USER / STRAVA_EMAIL_YEARLY_TO not set in $CONFIG — skipping yearly email"
        exit 0
    fi
    if [ -n "${STRAVA_EMAIL_TEST_YEAR:-}" ]; then
        TARGET_YEAR="$STRAVA_EMAIL_TEST_YEAR"
    else
        TARGET_YEAR="$(($(date +%Y) - 1))"
    fi
    YEAR_LABEL="$TARGET_YEAR"
    _subject_suffix=" — Year in Review"
    _subheader_suffix=""
    _no_data_msg_suffix=" recorded for"
elif [ "$_mode" = "quarterly" ]; then
    _recipients="${STRAVA_EMAIL_QUARTERLY_TO:-${STRAVA_EMAIL_TEST_TO:-}}"
    if [ -z "$STRAVA_EMAIL_SMTP" ] || [ -z "$STRAVA_EMAIL_USER" ] || [ -z "$_recipients" ]; then
        log "STRAVA_EMAIL_SMTP / STRAVA_EMAIL_USER / STRAVA_EMAIL_QUARTERLY_TO not set in $CONFIG — skipping quarterly email"
        exit 0
    fi
    _quarter_month_count=3
    if [ "${STRAVA_EMAIL_QUARTERLY_TEST:-}" = "1" ]; then
        _quarter_month_count="${STRAVA_EMAIL_QUARTERLY_TEST_MONTHS:-3}"
        case "$_quarter_month_count" in
            [1-9]|[1-9][0-9]|1[01][0-9]|120) ;;
            *) die "quarterly month count must be a whole number from 1 to 120" ;;
        esac
    fi
    if [ -n "${STRAVA_EMAIL_QUARTERLY_TEST_END:-}" ]; then
        TARGET_MONTH="$STRAVA_EMAIL_QUARTERLY_TEST_END"
        _valid_month_key "$TARGET_MONTH" || die "invalid STRAVA_EMAIL_QUARTERLY_TEST_END: $TARGET_MONTH (expected YYYY-MM)"
    else
        _today="$(date '+%Y-%m-%d')"
        if [ "${STRAVA_EMAIL_QUARTERLY_TEST:-}" != "1" ]; then
            _anchor="${STRAVA_EMAIL_QUARTERLY_START_DATE:-}"
            case "$_anchor" in
                [0-9][0-9][0-9][0-9]-[0-9][0-9]-07) ;;
                *)
                    log "STRAVA_EMAIL_QUARTERLY_START_DATE must be YYYY-MM-07 — skipping scheduled quarterly email"
                    exit 0
                    ;;
            esac
            _anchor_month="${_anchor%-07}"
            _valid_month_key "$_anchor_month" || die "invalid STRAVA_EMAIL_QUARTERLY_START_DATE: $_anchor"
            if [ "${_today##*-}" != "07" ]; then
                log "not a quarterly send date — skipping"
                exit 0
            fi
            _anchor_year="${_anchor%%-*}"
            _anchor_mm="$(expr "${_anchor_month#*-}" + 0)"
            _today_year="${_today%%-*}"
            _today_month="${_today#*-}"
            _today_month="${_today_month%%-*}"
            _today_mm="$(expr "$_today_month" + 0)"
            _month_delta=$(((_today_year * 12 + _today_mm) - (_anchor_year * 12 + _anchor_mm)))
            if [ "$_month_delta" -lt 0 ] || [ $((_month_delta % 3)) -ne 0 ]; then
                log "not a quarterly send date from $_anchor — skipping"
                exit 0
            fi
        fi
        _today_year="${_today%%-*}"
        _today_month="${_today#*-}"
        _today_month="${_today_month%%-*}"
        TARGET_MONTH="$(_previous_month "$_today_year-$_today_month")"
    fi
    _quarter_month_start="$TARGET_MONTH"
    _quarter_month_index=1
    while [ "$_quarter_month_index" -lt "$_quarter_month_count" ]; do
        _quarter_month_start="$(_previous_month "$_quarter_month_start")"
        _quarter_month_index=$((_quarter_month_index + 1))
    done
    _subject_suffix=" ($_quarter_month_count-Month Club Top 3)"
    _subheader_suffix=""
    _no_data_msg_suffix=" recorded for"
else
    _recipients="${STRAVA_EMAIL_TO:-}"
    if [ -z "$STRAVA_EMAIL_SMTP" ] || [ -z "$STRAVA_EMAIL_USER" ] || [ -z "$_recipients" ]; then
        log "STRAVA_EMAIL_SMTP / STRAVA_EMAIL_USER / STRAVA_EMAIL_TO not set in $CONFIG — skipping monthly email"
        exit 0
    fi
    # Previous month; override with STRAVA_EMAIL_TEST_MONTH for testing.
    if [ -n "${STRAVA_EMAIL_TEST_MONTH:-}" ]; then
        TARGET_MONTH="$STRAVA_EMAIL_TEST_MONTH"
    else
        year=$(date +%Y)
        month=$(expr "$(date +%m)" + 0)
        if [ "$month" -eq 1 ]; then
            prev_year=$((year - 1))
            prev_month=12
        else
            prev_year=$year
            prev_month=$((month - 1))
        fi
        TARGET_MONTH="$(printf '%04d-%02d' "$prev_year" "$prev_month")"
    fi
    _subject_suffix=""
    _subheader_suffix=""
    _no_data_msg_suffix=" recorded for"
fi

# Test-only recipient override: STRAVA_EMAIL_TEST_TO=you@example.com /usr/bin/strava-email-weekly
# Survives config sourcing because the conf never defines STRAVA_EMAIL_TEST_TO.
[ -n "${STRAVA_EMAIL_TEST_TO:-}" ] && _recipients="$STRAVA_EMAIL_TEST_TO"

# --- Month label (monthly/weekly) or year label (yearly) --------------------
if [ "$_mode" = "yearly" ]; then
    MONTH_LABEL="$YEAR_LABEL"
    log "building yearly year-in-review email for $TARGET_YEAR"
elif [ "$_mode" = "quarterly" ]; then
    _q_start_label="$(_month_name "${_quarter_month_start#*-}") ${_quarter_month_start%%-*}"
    _q_end_label="$(_month_name "${TARGET_MONTH#*-}") ${TARGET_MONTH%%-*}"
    MONTH_LABEL="$_q_start_label to $_q_end_label"
    log "building quarterly top-three email for $_quarter_month_start through $TARGET_MONTH ($MONTH_LABEL; $_quarter_month_count months)"
else
    month_name="$(_month_name "${TARGET_MONTH#*-}")"
    MONTH_LABEL="$month_name ${TARGET_MONTH%%-*}"
    log "building $_mode leaderboard email for $TARGET_MONTH ($MONTH_LABEL)"
fi
log "merge athletes: ${MERGE_ATHLETES:-none}"

# --- Last week date range (weekly email only) ---------------------------------
LAST_WEEK_FROM="" LAST_WEEK_TO=""
if [ "$_mode" = "weekly" ]; then
    _now_ts=$(date +%s)
    _dow=$(date +%w)    # 0=Sun, 1=Mon, ..., 6=Sat
    [ "$_dow" -eq 0 ] && _dsm=6 || _dsm=$((_dow - 1))
    _this_mon=$((_now_ts - _dsm * 86400))
    LAST_WEEK_FROM=$(date -d "@$((_this_mon - 7 * 86400))" '+%Y-%m-%d')
    LAST_WEEK_TO=$(date -d "@$((_this_mon - 86400))" '+%Y-%m-%d')
    log "last week: $LAST_WEEK_FROM to $LAST_WEEK_TO"
    _wk_d1="${LAST_WEEK_FROM##*-}"
    _wk_d2="${LAST_WEEK_TO##*-}"
    _tmp="${LAST_WEEK_FROM%-*}"; _wk_m1="${_tmp##*-}"
    _tmp="${LAST_WEEK_TO%-*}";   _wk_m2="${_tmp##*-}"
    case "$_wk_m1" in 01)_wk_mn1=Jan;;02)_wk_mn1=Feb;;03)_wk_mn1=Mar;;04)_wk_mn1=Apr;;05)_wk_mn1=May;;06)_wk_mn1=Jun;;07)_wk_mn1=Jul;;08)_wk_mn1=Aug;;09)_wk_mn1=Sep;;10)_wk_mn1=Oct;;11)_wk_mn1=Nov;;12)_wk_mn1=Dec;;esac
    case "$_wk_m2" in 01)_wk_mn2=Jan;;02)_wk_mn2=Feb;;03)_wk_mn2=Mar;;04)_wk_mn2=Apr;;05)_wk_mn2=May;;06)_wk_mn2=Jun;;07)_wk_mn2=Jul;;08)_wk_mn2=Aug;;09)_wk_mn2=Sep;;10)_wk_mn2=Oct;;11)_wk_mn2=Nov;;12)_wk_mn2=Dec;;esac
    if [ "$_wk_m1" = "$_wk_m2" ]; then
        _subheader_suffix=" &mdash; Weekly Update &mdash; $_wk_mn1 ${_wk_d1#0}&#8211;${_wk_d2#0}"
    else
        _subheader_suffix=" &mdash; Weekly Update &mdash; $_wk_mn1 ${_wk_d1#0}&#8211;$_wk_mn2 ${_wk_d2#0}"
    fi
fi

# --- Other config ------------------------------------------------------------
EMAIL_FROM="${STRAVA_EMAIL_FROM:-${STRAVA_EMAIL_USER%%:*}}"
STATE_DIR="${STRAVA_STATE_DIR:-/usr/lib/strava-leaderboard}"
WEB_DIR="${STRAVA_WEB_DIR:-/www/strava}"
CLUB_IDS="${STRAVA_CLUB_IDS:-${STRAVA_CLUB_ID:-}}"
: "${CLUB_IDS:?set STRAVA_CLUB_IDS in $CONFIG}"
MERGE_ATHLETES="${STRAVA_MERGE_ATHLETES:-}"
EXCLUDE_ATHLETES="${STRAVA_EXCLUDE_ATHLETES:-}"
# jq preamble: builds $excl list and defines notExcluded filter (requires --arg exclude).
_JQ_EXCL_DEF='($exclude | if . == "" then [] else split(",") | map(ascii_downcase | ltrimstr(" ") | rtrimstr(" ")) | map(select(. != "")) end) as $excl | def notExcluded: ((.firstname // "" | ascii_downcase) + " " + (.lastname // "" | ascii_downcase)) as $name | (($excl | length) == 0 or ([$excl[] | select(. == $name)] | length == 0));'

# jq: "ride" / "run" for a sport name, "" for other sports, null when unknown.
_JQ_SPORT_DEF='def sportFamily: ((. // "") | ascii_downcase) as $sp | if $sp == "" then null elif ($sp | contains("ride")) or ($sp | contains("cycl")) then "ride" elif ($sp | contains("run")) then "run" else "" end;'

TMP="$(mktemp -d /tmp/strava-email.XXXXXX)"
_RUN_LOG="$TMP/run-log.txt"
log() { logger -t strava "$*"; _lmsg="$(date '+%Y-%m-%d %H:%M:%S') [$(basename "$0")] $*"; printf '%s\n' "$_lmsg"; printf '%s\n' "$_lmsg" >> "$_RUN_LOG"; }
_email_sent_ok=0
_email_recipients_count=0
write_email_status() {
  _rc=$?
  if [ "$_email_recipients_count" -gt 0 ]; then
    _now="$(date +%s)"
    _sfile="${WEB_DIR:-/www/strava}/email-${_mode}-status.json"
    _status_tmp="${WEB_DIR:-/www/strava}/.email-${_mode}-status.$$"
    _log_json="$(jq -Rsc 'split("\n")|map(select(length>0))|.[-50:]' "$_RUN_LOG" 2>/dev/null || printf '[]')"
    _prev_success="$(jq -r '.lastSuccess // empty' "$_sfile" 2>/dev/null || true)"
    case "$_prev_success" in ''|*[!0-9]*) _prev_success=0 ;; esac
    if [ "$_rc" -eq 0 ] && [ "$_email_sent_ok" -gt 0 ]; then
      _ls="$_now" _ok=true
    else
      _ls="$_prev_success" _ok=false
    fi
    jq -n \
      --arg mode "$_mode" \
      --arg subject "${SUBJECT:-}" \
      --argjson now "$_now" \
      --argjson lastSuccess "$_ls" \
      --argjson ok "$_ok" \
      --argjson recipientCount "$_email_recipients_count" \
      --argjson sentCount "$_email_sent_ok" \
      --argjson logs "$_log_json" \
      '{mode:$mode,ok:$ok,lastAttempt:$now,lastSuccess:(if $lastSuccess>0 then $lastSuccess else null end),subject:$subject,recipientCount:$recipientCount,sentCount:$sentCount,log:$logs}' \
      > "$_status_tmp" 2>/dev/null && mv "$_status_tmp" "$_sfile" || true
    ln -sfn "$_sfile" "/www/strava/email-${_mode}-status.json" 2>/dev/null || true
  fi
  rm -rf "$TMP"
  if [ "$_rc" -ne 0 ]; then
    printf '%s [strava-email] FATAL: strava-email exited with code %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$_rc"
  fi
  return "$_rc"
}
trap 'write_email_status' EXIT

BODY="$TMP/body.html"

# HTML shell: header + embedded CSS (inline-compatible for Gmail / Outlook web).
{
    printf '<!DOCTYPE html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">'
    if [ "$_mode" = "yearly" ]; then
        printf '<title>Strava Year in Review - %s</title>' "$YEAR_LABEL"
    elif [ "$_mode" = "quarterly" ]; then
        printf '<title>Strava Monthly Club Top 3 - %s</title>' "$MONTH_LABEL"
    else
        printf '<title>Strava Leaderboard - %s%s</title>' "$MONTH_LABEL" "$_subject_suffix"
    fi
    printf '<style>'
    printf 'body{margin:0;padding:0;background:#fafafa;font-family:Arial,Helvetica,sans-serif;color:#222}'
    printf '.w{max-width:620px;margin:0 auto;padding:20px 16px}'
    if [ "$_mode" = "quarterly" ]; then
        printf '.w{max-width:1000px}'
    fi
    printf '.hd{background:#fc4c02;color:#fff;padding:28px 32px;border-radius:6px 6px 0 0}'
    printf '.hd h1{margin:0 0 6px;font-size:21px;font-weight:700;letter-spacing:-.3px}'
    printf '.hd p{margin:0;font-size:16px;opacity:.92}'
    printf '.cb{background:#fff;border-radius:0 0 6px 6px;box-shadow:0 1px 4px rgba(0,0,0,.1);margin-bottom:20px;overflow:hidden}'
    printf '.cn{padding:11px 16px;font-size:14px;font-weight:700;background:#2a2a2a;color:#fff}'
    printf 'table{width:100%%;border-collapse:collapse}'
    if [ "$_mode" != "yearly" ]; then
        # Yearly sections carry explicit inline backgrounds; row striping would paint
        # random grey strips behind them.
        printf 'tr:nth-child(even) td{background:#fafafa}'
    fi
    printf '.nd{color:#666;padding:14px 16px;font-size:13px}'
    printf '.ft{color:#bbb;font-size:11px;text-align:center;padding:18px 0 6px}'
    printf '.yt{background:#1a1a1a;border-radius:4px;padding:4px 0;margin-bottom:12px}'
    printf '.ytc{display:inline-block;padding:10px 12px;text-align:center;min-width:80px}'
    printf '.ytv{font-size:20px;font-weight:700;color:#fc4c02;font-variant-numeric:tabular-nums}'
    printf '.ytl{font-size:10px;color:#aaa;margin-top:2px}'
    printf '.hl{background:#f9f9f9;border-radius:4px;margin-top:10px}'
    printf '.hlc{display:inline-block;padding:10px 12px;vertical-align:top;width:30%%;box-sizing:border-box}'
    printf '.hli{font-size:18px}'
    printf '.hlt{font-size:11px;font-weight:700;color:#555;margin:2px 0}'
    printf '.hln{font-size:11px;color:#222;font-weight:600}'
    printf '.hls{font-size:10px;color:#888}'
    printf '</style></head><body>\n<div class="w">\n'
    if [ "$_mode" = "yearly" ]; then
        # Table-based header: Outlook ignores div padding / <style> classes.
        printf '<table width="100%%" cellpadding="0" cellspacing="0" border="0" bgcolor="#fc4c02" style="width:100%%;background:#fc4c02"><tr><td style="padding:26px 24px;background:#fc4c02;font-family:Arial,Helvetica,sans-serif;color:#ffffff"><div style="margin:0 0 6px 0;font-size:22px;font-weight:700;line-height:1.2;color:#ffffff">&#127942; Year in Review %s</div><div style="font-size:14px;color:#ffffff">Strava Club Annual Summary</div></td></tr></table>\n' \
            "$YEAR_LABEL"
    elif [ "$_mode" = "quarterly" ]; then
        printf '<div class="hd"><h1>&#127942; Monthly Club Top 3</h1><p>%s</p></div>\n' \
            "$MONTH_LABEL"
    else
        printf '<div class="hd"><h1>&#127942; Strava Leaderboard</h1><p>%s%s</p></div>\n' \
            "$MONTH_LABEL" "$_subheader_suffix"
    fi
    printf '<div class="cb">\n'
} > "$BODY"

# Inline styles — Outlook's Word renderer ignores <style> blocks; these must be on every element.
_TH='nowrap style="background:#fc4c02;color:#fff;padding:5px 6px;font-size:11px;white-space:nowrap;text-align:left"'
_THR='nowrap style="background:#fc4c02;color:#fff;padding:5px 6px;font-size:11px;white-space:nowrap;text-align:right"'
_TD='nowrap style="padding:5px 6px;font-size:11px;border-bottom:1px solid #eee;vertical-align:middle;white-space:nowrap"'
_TDR='nowrap style="padding:5px 6px;font-size:11px;border-bottom:1px solid #eee;vertical-align:middle;text-align:right;white-space:nowrap"'

_get_year_month_coverage() {
    _gym_file="$1"
    _gym_year="$2"
    if ! _gym_json="$(jq -rn \
        --arg year "$_gym_year" \
        --arg merge "$MERGE_ATHLETES" \
        --arg exclude "$EXCLUDE_ATHLETES" \
        "$JQ_MERGE_FUNC$_JQ_EXCL_DEF"'
        [inputs | applyMerge | select(notExcluded)
         | select((.firstSeen // "") | startswith($year))
         | .firstSeen[0:7]]
        | unique | sort as $months
        | [($months | length), ($months[0] // "")]
        | @tsv' "$_gym_file" 2>/dev/null)"; then
        log "WARNING: jq failed checking activity-month coverage for year $_gym_year"
        _year_coverage_count=0
        _year_first_month=""
        return
    fi
    IFS="$(printf '\t')" read -r _gym_count _gym_first_month <<EOF
$_gym_json
EOF
    _year_coverage_count="${_gym_count:-0}"
    _year_first_month="${_gym_first_month:-}"
}

_yr_sec=""
# ---- Yearly email layout helpers ---------------------------------------------
# Outlook's Word renderer ignores <style> blocks, div padding and most CSS
# layout, so the yearly body is built from tables with inline styles: each
# section is a table whose cells carry the padding and an explicit white
# background (the global row-striping rule is not emitted in yearly mode).
# Every element is written on its own line: SMTP/MTAs fold lines over ~1000
# chars, and a fold inside a tag ("< /tr>") breaks the markup.
_YF='font-family:Arial,Helvetica,sans-serif'
# List rows (month champions / milestones): label cell + right-aligned value cell.
_LD='style="padding:6px 6px 6px 0;font-size:12px;color:#222222;border-bottom:1px solid #eeeeee;vertical-align:middle"'
_LDR='align="right" style="padding:6px 0 6px 6px;font-size:11px;color:#888888;border-bottom:1px solid #eeeeee;vertical-align:middle;text-align:right;white-space:nowrap"'
_TDRB='nowrap style="padding:5px 6px;font-size:11px;border-bottom:1px solid #eee;vertical-align:middle;text-align:right;white-space:nowrap;font-weight:700;color:#fc4c02"'

# _ys_open LABEL — starts a section: uppercase label row, then a padded content cell.
_ys_open() {
    printf '<table width="100%%" cellpadding="0" cellspacing="0" border="0" bgcolor="#ffffff" style="width:100%%;background:#ffffff">\n' >> "$BODY"
    printf '<tr><td style="padding:20px 16px 8px 16px;background:#ffffff;%s;font-size:10px;font-weight:700;color:#888888;text-transform:uppercase;letter-spacing:1px">%s</td></tr>\n' "$_YF" "$1" >> "$BODY"
    printf '<tr><td style="padding:0 16px;background:#ffffff;%s">\n' "$_YF" >> "$BODY"
}
_ys_note() {
    printf '<p style="margin:0 0 8px 0;font-size:11px;color:#888888">%s</p>\n' "$1" >> "$BODY"
}
_ys_close() {
    printf '</td></tr></table>\n' >> "$BODY"
}
_ys_spacer() {
    printf '<table width="100%%" cellpadding="0" cellspacing="0" border="0" bgcolor="#ffffff" style="width:100%%;background:#ffffff"><tr><td height="20" style="height:20px;font-size:1px;line-height:1px;background:#ffffff">&nbsp;</td></tr></table>\n' >> "$BODY"
}
# _yn_cell VALUE CAPTION COLSPAN BORDER_LEFT BORDER_TOP — stat tile cell.
_yn_cell() {
    _yn_b=""
    [ "$4" = "1" ] && _yn_b="border-left:1px solid #e0e0e0;"
    [ "$5" = "1" ] && _yn_b="${_yn_b}border-top:1px solid #e0e0e0;"
    printf '<td align="center" colspan="%s" style="padding:12px 6px;background:#f5f5f5;%s%s"><div style="font-size:18px;font-weight:700;color:#fc4c02">%s</div><div style="font-size:10px;color:#888888;margin-top:2px">%s</div></td>\n' \
        "$3" "$_yn_b" "$_YF" "$1" "$2" >> "$BODY"
}
# Section switching inside the "Year in Review" pass: a new section (label +
# list table) opens whenever the label changes; _yr_end closes the last one.
_yr_switch() {
    [ "$_yr_sec" = "$1" ] && return 0
    _yr_end
    _yr_sec="$1"
    _ys_open "$1"
    printf '<table width="100%%" cellpadding="0" cellspacing="0" border="0" style="width:100%%;border-collapse:collapse">\n' >> "$BODY"
}
_yr_end() {
    if [ -n "$_yr_sec" ]; then
        printf '</table>\n' >> "$BODY"
        _ys_close
        _yr_sec=""
    fi
}

_render_podium_summary() {
    _ps_club_id="$1"
    _ps_ndjson="$2"
    _ps_club_name="$3"
    _ps_rows="$TMP/podium_${_ps_club_id}.tsv"
    _ps_jq_error="$TMP/podium_${_ps_club_id}.jq-error"

    if ! jq -rn \
        --arg year "$TARGET_YEAR" \
        --arg merge "$MERGE_ATHLETES" \
        --arg exclude "$EXCLUDE_ATHLETES" \
        "$JQ_MERGE_FUNC$_JQ_EXCL_DEF"'
        try (
        [inputs | applyMerge | select(notExcluded)
         | select((.firstSeen // "") | startswith($year))]
        | normArr as $all
        | ($all | group_by((.firstSeen // "")[0:7])
           | map(
               group_by(athleteKey)
               | map({
                   key: (.[0] | athleteKey),
                   name: ((.[0].firstname // "") + " " + ([.[].lastname // ""] | map(select(length > 0)) | first // "") | rtrimstr(" ")),
                   distance: ([.[].distance // 0] | add // 0)
                 })
               | map(select(.distance > 0))
               | sort_by(-.distance)
               | .[0:3]
               | to_entries
               | map({key: .value.key, name: .value.name, place: (.key + 1)})
             )
           | add // [])
        | group_by(.key)
        | map({
            name: .[0].name,
            first: (map(select(.place == 1)) | length),
            second: (map(select(.place == 2)) | length),
            third: (map(select(.place == 3)) | length),
            points: (map(if .place == 1 then 3 elif .place == 2 then 2 else 1 end) | add // 0)
          })
        | sort_by([-.points, -.first, -.second, -.third, (.name | ascii_downcase)])
        | .[0:5]
        | to_entries[]
        | [(.key + 1 | tostring), (.value.name | split("┼╗") | join("Ż") | explode | map(
             if . == 38 then "&amp;"
             elif . == 60 then "&lt;"
             elif . == 62 then "&gt;"
             elif . == 34 then "&quot;"
             elif . == 39 then "&#39;"
             elif . > 127 then "&#\(.);"
             else [.] | implode end
           ) | join("")), (.value.points | tostring),
           (.value.first | tostring), (.value.second | tostring), (.value.third | tostring)]
        | @tsv
        ) catch ("__PODIUM_JQ_ERROR__: " + tostring)' \
        "$_ps_ndjson" > "$_ps_rows" 2> "$_ps_jq_error"; then
        _ps_jq_message="$(tr '\n' ' ' < "$_ps_jq_error")"
        log "WARNING: jq failed building podium summary for club $_ps_club_id: ${_ps_jq_message:-unknown jq error}"
        : > "$_ps_rows"
    else
        IFS= read -r _ps_jq_first < "$_ps_rows" || _ps_jq_first=""
        case "$_ps_jq_first" in
              __PODIUM_JQ_ERROR__:*)
                  _ps_jq_message="${_ps_jq_first#__PODIUM_JQ_ERROR__: }"
                  log "WARNING: jq failed building podium summary for club $_ps_club_id: $_ps_jq_message"
                  : > "$_ps_rows"
                  ;;
        esac
    fi

    # A regular section of the club's block (same look as the Top 5 table).
    _ys_open "Annual Podium Points &middot; Top 5 &middot; $TARGET_YEAR"
    _get_year_month_coverage "$_ps_ndjson" "$TARGET_YEAR"
    if [ "$_year_coverage_count" -gt 0 ] && [ "$_year_coverage_count" -lt 12 ]; then
        _ps_first_label="$(_month_name "${_year_first_month#*-}")"
        _ys_note "$(printf 'Data available since %s %s (%s of 12 months)' "$_ps_first_label" "$TARGET_YEAR" "$_year_coverage_count")"
    elif [ "$_year_coverage_count" -eq 0 ]; then
        _ys_note "No activity data recorded for $TARGET_YEAR."
    fi
    _ys_note "Monthly podium points: 1st = 3, 2nd = 2, 3rd = 1."
    if [ -s "$_ps_rows" ]; then
        {
            printf '<table width="100%%" cellpadding="0" cellspacing="0" border="0" style="width:100%%;border-collapse:collapse;font-size:11px">\n<thead><tr>\n'
            printf '<th %s width="26">#</th><th %s>Athlete</th>' "$_TH" "$_TH"
            printf '<th %s width="52">Points</th><th %s width="36">1st</th><th %s width="36">2nd</th><th %s width="36">3rd</th>' "$_THR" "$_THR" "$_THR" "$_THR"
            printf '</tr></thead><tbody>\n'
        } >> "$BODY"
        while IFS="$(printf '\t')" read -r _ps_rank _ps_athlete _ps_points _ps_first _ps_second _ps_third; do
            [ -n "$_ps_rank" ] || continue
            case "$_ps_rank" in
                1) _ps_medal="&#129351;" ;; 2) _ps_medal="&#129352;" ;; 3) _ps_medal="&#129353;" ;;
                *) _ps_medal="$_ps_rank" ;;
            esac
            printf '<tr><td %s>%s</td><td %s>%s</td><td %s>%s</td><td %s>%s</td><td %s>%s</td><td %s>%s</td></tr>\n' \
                "$_TD" "$_ps_medal" "$_TD" "$_ps_athlete" "$_TDRB" "$_ps_points" \
                "$_TDR" "$_ps_first" "$_TDR" "$_ps_second" "$_TDR" "$_ps_third" >> "$BODY"
        done < "$_ps_rows"
        printf '</tbody></table>\n' >> "$BODY"
    else
        _ys_note "&mdash; No podium results in this period."
    fi
    _ys_close
}

if [ "$_mode" = "quarterly" ]; then
    ACTIVITIES_JSON="$WEB_DIR/activities.json"
    _QTH='style="padding:8px 7px;background:#f2f2f2;color:#222;font-size:12px;font-weight:700;text-align:left;border:1px solid #ddd;vertical-align:top"'
    _QTD='style="padding:7px;border:1px solid #ddd;font-size:12px;line-height:1.55;vertical-align:top"'
    _quarter_coverage_year=""
    case "${TARGET_MONTH#*-}" in
        12) _quarter_coverage_year="${TARGET_MONTH%%-*}" ;;
    esac
    printf '<table class="quarterly-table" style="width:100%%;border-collapse:collapse"><thead><tr><th %s>Month</th>' \
        "$_QTH" >> "$BODY"
    old_IFS="$IFS"; IFS=","
    for club_id in $CLUB_IDS; do
        club_id="$(printf '%s' "$club_id" | tr -d ' \t')"
        [ -n "$club_id" ] || continue
        club_name=""
        club_sport=""
        if [ -f "$ACTIVITIES_JSON" ]; then
            club_name="$(jq -r --arg id "$club_id" \
                '.clubs[] | select(.clubId == $id) | (.club.name // empty) | @html' \
                "$ACTIVITIES_JSON" 2>/dev/null || true)"
            club_sport="$(jq -r --arg id "$club_id" \
                '.clubs[] | select(.clubId == $id) | (.club.sport_type // empty)' \
                "$ACTIVITIES_JSON" 2>/dev/null | tr '[:upper:]' '[:lower:]' || true)"
        fi
        club_name="${club_name:-Club $club_id}"
        case "$club_sport" in
            *cycl*) _club_icon="🚴" ;;
            *run*)  _club_icon="🏃" ;;
            *)      _club_icon="🏆" ;;
        esac
        _club_coverage_html=""
        if [ -n "$_quarter_coverage_year" ]; then
            _coverage_ndjson="$TMP/safe_coverage_${club_id}.ndjson"
            NDJSON="$STATE_DIR/activities_${club_id}.ndjson"
            if [ -f "$NDJSON" ]; then
                grep '^{.*}$' "$NDJSON" > "$_coverage_ndjson" 2>/dev/null || : > "$_coverage_ndjson"
            else
                : > "$_coverage_ndjson"
            fi
            _get_year_month_coverage "$_coverage_ndjson" "$_quarter_coverage_year"
            if [ "$_year_coverage_count" -gt 0 ] && [ "$_year_coverage_count" -lt 12 ]; then
                _coverage_month_name="$(_month_name "${_year_first_month#*-}")"
                _club_coverage_html="<small>Data available since $_coverage_month_name $_quarter_coverage_year ($_year_coverage_count of 12 months)</small>"
            elif [ "$_year_coverage_count" -eq 0 ]; then
                _club_coverage_html="<small>No activity data recorded for $_quarter_coverage_year.</small>"
            fi
        fi
        printf '<th %s><span>%s %s<small>Top 3 by distance</small>%s</span></th>' \
            "$_QTH" "$_club_icon" "$club_name" "$_club_coverage_html" >> "$BODY"
    done
    printf '</tr></thead><tbody>\n' >> "$BODY"

    _quarter_month="$TARGET_MONTH"
    _quarter_month_index=1
    while [ "$_quarter_month_index" -le "$_quarter_month_count" ]; do
        _quarter_month_label="$(_month_name "${_quarter_month#*-}") ${_quarter_month%%-*}"
        printf '<tr><th %s>%s</th>' "$_QTH" "$_quarter_month_label" >> "$BODY"
        for club_id in $CLUB_IDS; do
            club_id="$(printf '%s' "$club_id" | tr -d ' \t')"
            [ -n "$club_id" ] || continue
            NDJSON="$STATE_DIR/activities_${club_id}.ndjson"
            _safe_ndjson="$TMP/safe_ndjson_${club_id}.ndjson"
            if [ -f "$NDJSON" ]; then
                grep '^{.*}$' "$NDJSON" > "$_safe_ndjson" 2>/dev/null || : > "$_safe_ndjson"
            else
                : > "$_safe_ndjson"
            fi
            _quarter_top="$TMP/quarter_${club_id}_${_quarter_month}.tsv"
            jq -rn \
                --arg month "$_quarter_month" \
                --arg merge "$MERGE_ATHLETES" \
                --arg exclude "$EXCLUDE_ATHLETES" \
                "$JQ_MERGE_FUNC$_JQ_EXCL_DEF"'
                [inputs | applyMerge | select(notExcluded) | select((.firstSeen // "") | startswith($month))]
                | normArr
                | group_by(athleteKey)
                | map({
                    name: ((.[0].firstname // "") + " " + ([.[].lastname // ""] | map(select(length > 0)) | first // "") | rtrimstr(" ")),
                    dist: ([.[].distance // 0] | add // 0)
                  })
                | map(select(.dist > 0))
                | sort_by(-.dist)
                | .[0:3]
                | to_entries[]
                | [(.key + 1 | tostring), (.value.name | @html)]
                | @tsv' \
                "$_safe_ndjson" > "$_quarter_top" \
                || log "WARNING: jq failed building quarterly top-three for club $club_id in $_quarter_month"
            printf '<td %s>' "$_QTD" >> "$BODY"
            if [ -s "$_quarter_top" ]; then
                while IFS="$(printf '\t')" read -r _rank _athlete; do
                    [ -n "$_rank" ] || continue
                    printf '<div style="white-space:nowrap">%s. %s</div>' \
                        "$_rank" "$_athlete" >> "$BODY"
                done < "$_quarter_top"
            else
                printf '<span style="color:#777">&mdash;</span>' >> "$BODY"
            fi
            printf '</td>' >> "$BODY"
        done
        printf '</tr>\n' >> "$BODY"
        _quarter_month="$(_previous_month "$_quarter_month")"
        _quarter_month_index=$((_quarter_month_index + 1))
    done
    IFS="$old_IFS"
    printf '</tbody></table>\n' >> "$BODY"
fi

# (Yearly mode: the annual podium-points Top 5 is rendered inside each club's
# block below, after that club's totals / top-5 / highlights.)

# --- Per-club leaderboard blocks ---------------------------------------------
if [ "$_mode" != "quarterly" ]; then
old_IFS="$IFS"; IFS=","
for club_id in $CLUB_IDS; do
    club_id="$(printf '%s' "$club_id" | tr -d ' \t')"
    [ -n "$club_id" ] || continue

    NDJSON="$STATE_DIR/activities_${club_id}.ndjson"
    if [ -f "$NDJSON" ]; then
        log "club $club_id: $(wc -l < "$NDJSON" | tr -d ' ') activities in store"
    else
        log "club $club_id: NDJSON store not found"
    fi

    club_name=""
    ACTIVITIES_JSON="$WEB_DIR/activities.json"
    if [ -f "$ACTIVITIES_JSON" ]; then
        club_name="$(jq -r --arg id "$club_id" \
            '.clubs[] | select(.clubId == $id) | .club.name // empty' \
            "$ACTIVITIES_JSON" 2>/dev/null || true)"
    fi
    club_name="${club_name:-Club $club_id}"
    club_sport=""
    if [ "$_mode" = "yearly" ] && [ -f "$ACTIVITIES_JSON" ]; then
        club_sport="$(jq -r --arg id "$club_id" \
            '.clubs[] | select(.clubId == $id) | .club.sport_type // empty' \
            "$ACTIVITIES_JSON" 2>/dev/null || true)"
    fi

    if [ "$_mode" = "yearly" ]; then
        printf '<table width="100%%" cellpadding="0" cellspacing="0" border="0" bgcolor="#2a2a2a" style="width:100%%;background:#2a2a2a"><tr><td style="padding:12px 16px;background:#2a2a2a;font-family:Arial,Helvetica,sans-serif;font-size:14px;font-weight:700;color:#ffffff">%s</td></tr></table>\n' "$club_name" >> "$BODY"
    else
        printf '<div class="cn">%s</div>\n' "$club_name" >> "$BODY"
    fi

    if [ ! -f "$NDJSON" ]; then
        printf '<p class="nd">Activity store not found.</p>' >> "$BODY"
        continue
    fi

    # Pre-filter: strip any truncated/malformed lines (same guard the leaderboard
    # script applies before its own jq calls — one interrupted append can leave a
    # partial record that makes jq exit with a parse error).
    _safe_ndjson="$TMP/safe_ndjson_${club_id}.ndjson"
    grep '^{.*}$' "$NDJSON" > "$_safe_ndjson" 2>/dev/null || : > "$_safe_ndjson"
    log "club $club_id: $(wc -l < "$_safe_ndjson" | tr -d ' ') valid lines after pre-filter"

    # ---- Yearly rendering (totals + top-5 + highlights) ---------------------
    if [ "$_mode" = "yearly" ]; then
        YTOTALS="$TMP/ytotals_${club_id}.tsv"
        YTOP5="$TMP/ytop5_${club_id}.tsv"
        YHL="$TMP/yhl_${club_id}.tsv"

        # Totals: km / acts / elev / athletes / avg_kmh / first-in-year / new-club(1=yes)
        jq -rn \
            --arg year "$TARGET_YEAR" \
            --arg merge "$MERGE_ATHLETES" \
            --arg exclude "$EXCLUDE_ATHLETES" \
            "$JQ_MERGE_FUNC$_JQ_EXCL_DEF"'
            def fmtint: . as $n | if $n < 1000 then ($n|tostring) else (($n/1000|floor)|fmtint) + " " + ($n%1000|.+1000|tostring|.[1:]) end;
            def fmtkm: (. * 10 | round) as $k10 | ($k10/10|floor|fmtint) + (if $k10%10 > 0 then "." + ($k10%10|tostring) else "" end);
            [inputs | applyMerge | select(notExcluded)] | normArr as $store |
            ($store | map(select((.firstSeen // "") | startswith($year)))) as $all |
            ($all | length) as $acts |
            ($all | map(.distance // 0) | add // 0) as $dist_m |
            ($all | map(.total_elevation_gain // 0) | add // 0) as $elev |
            ($all | map(.moving_time // 0) | add // 0) as $time_s |
            ($all | group_by(athleteKey) | length) as $ath |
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
            "$_safe_ndjson" > "$YTOTALS" \
            || log "WARNING: jq failed building yearly totals for club $club_id"

        # Top 5: rank / name / km / time_h / time_m / elev / acts / km/h
        jq -rn \
            --arg year "$TARGET_YEAR" \
            --arg merge "$MERGE_ATHLETES" \
            --arg exclude "$EXCLUDE_ATHLETES" \
            "$JQ_MERGE_FUNC$_JQ_EXCL_DEF"'
            def fmtint: . as $n | if $n < 1000 then ($n|tostring) else (($n/1000|floor)|fmtint) + " " + ($n%1000|.+1000|tostring|.[1:]) end;
            def fmtkm: (. * 10 | round) as $k10 | ($k10/10|floor|fmtint) + (if $k10%10 > 0 then "." + ($k10%10|tostring) else "" end);
            [inputs | applyMerge | select(notExcluded) | select((.firstSeen // "") | startswith($year))]
            | normArr | group_by(athleteKey)
            | map({
                name: ("\(.[0].firstname) \(([.[].lastname // ""] | map(select(length > 0)) | first // ""))" | rtrimstr(" ")),
                dist: (([.[].distance // 0] | add) / 1000),
                time_s: ([.[].moving_time // 0] | add),
                elev: (([.[].total_elevation_gain // 0] | add) | round),
                cnt: length
              })
            | map(select(.dist > 0))
            | sort_by(-.dist)
            | .[0:5]
            | to_entries[]
            | [
                (.key + 1 | tostring),
                (.value.name | @html),
                (.value.dist | fmtkm),
                (.value.time_s / 3600 | floor | tostring),
                (.value.time_s % 3600 / 60 | floor | tostring),
                (.value.elev | fmtint),
                (.value.cnt | tostring),
                (if .value.time_s > 0 then
                   (.value.dist / (.value.time_s / 3600) * 10 | round) / 10
                 else 0 end | tostring)
              ]
            | @tsv' \
            "$_safe_ndjson" > "$YTOP5" \
            || log "WARNING: jq failed building yearly top-5 for club $club_id"

        # Highlights: type / name / value / unit / sport
        # "Fastest" needs a minimum distance so short sprints cannot win:
        # 20 km for rides, 5 km for everything else.
        jq -rn \
            --arg year "$TARGET_YEAR" \
            --arg merge "$MERGE_ATHLETES" \
            --arg exclude "$EXCLUDE_ATHLETES" \
            --arg csport "$club_sport" \
            "$JQ_MERGE_FUNC$_JQ_EXCL_DEF$_JQ_SPORT_DEF"'
            def fmtint: . as $n | if $n < 1000 then ($n|tostring) else (($n/1000|floor)|fmtint) + " " + ($n%1000|.+1000|tostring|.[1:]) end;
            def fmtkm: (. * 10 | round) as $k10 | ($k10/10|floor|fmtint) + (if $k10%10 > 0 then "." + ($k10%10|tostring) else "" end);
            ([inputs | applyMerge | select(notExcluded) | select((.firstSeen // "") | startswith($year))] | normArr) as $yr_all |
            ($yr_all | map(select((.distance // 0) > 1000))) as $all |
            ($yr_all | group_by(athleteKey) | sort_by(-length) | .[0]) as $mact |
            ($yr_all | group_by(athleteKey) | map({name: "\(.[0].firstname // "") \(.[0].lastname // "")", elev: ([.[].total_elevation_gain // 0] | add)}) | sort_by(-.elev) | .[0]) as $tclimb |
            ($all | map(select((.moving_time // 0) > 0)
               | select(.distance >= (if ((.sport_type | sportFamily) // ($csport | sportFamily)) == "ride" then 20000 else 5000 end)))
             | sort_by(-(.distance / .moving_time)) | .[0]) as $fast |
            ($all | sort_by(-(.distance // 0)) | .[0]) as $long |
            ($all | sort_by(-(.total_elevation_gain // 0)) | .[0]) as $elev |
            (
              if $mact != null then
                "mostactive",
                (("\($mact[0].firstname // "") \($mact[0].lastname // "")") | ltrimstr(" ") | rtrimstr(" ") | @html),
                ($mact | length | tostring),
                "activities",
                "",
                ""
              else empty end
            ),
            (
              if $tclimb != null and ($tclimb.elev // 0) > 0 then
                "topclimber",
                ($tclimb.name | @html),
                ($tclimb.elev | round | fmtint),
                "m total",
                "",
                ""
              else empty end
            ),
            (
              if $fast != null then
                "fastest",
                (("\($fast.firstname // "") \($fast.lastname // "")") | ltrimstr(" ") | rtrimstr(" ") | @html),
                (if ($fast.moving_time // 0) > 0 then ($fast.distance / $fast.moving_time * 3.6 * 10 | round) / 10 else 0 end | tostring),
                "km/h",
                (($fast.sport_type // "") | @html),
                (($fast.firstSeen // "")[0:10])
              else empty end
            ),
            (
              if $long != null then
                "longest",
                (("\($long.firstname // "") \($long.lastname // "")") | ltrimstr(" ") | rtrimstr(" ") | @html),
                (($long.distance // 0) / 1000 | fmtkm),
                "km",
                (($long.sport_type // "") | @html),
                (($long.firstSeen // "")[0:10])
              else empty end
            ),
            (
              if $elev != null then
                "mostelev",
                (("\($elev.firstname // "") \($elev.lastname // "")") | ltrimstr(" ") | rtrimstr(" ") | @html),
                (($elev.total_elevation_gain // 0) | round | fmtint),
                "m",
                (($elev.sport_type // "") | @html),
                (($elev.firstSeen // "")[0:10])
              else empty end
            )' \
            "$_safe_ndjson" > "$YHL" \
            || log "WARNING: jq failed building yearly highlights for club $club_id"

        if [ ! -s "$YTOP5" ]; then
            _yr_avail=$(jq -rn \
                '[inputs | (.firstSeen // "")] | map(select(length >= 4) | .[0:4]) | unique | sort | join(", ")' \
                "$_safe_ndjson" 2>/dev/null || true)
            if [ -n "$_yr_avail" ]; then
                printf '<p class="nd">No activities recorded for %s. (Store contains data for: %s)</p>' \
                    "$TARGET_YEAR" "$_yr_avail" >> "$BODY"
            else
                printf '<p class="nd">No activities recorded for %s.</p>' "$TARGET_YEAR" >> "$BODY"
            fi
            continue
        fi

        # Year in Review data: Earth/Everest, monthly km, previous-year comparison,
        # champions, week streaks, long distances, top climbers, biggest climbs, best months,
        # milestones.
        # The comparison uses the same calendar window in both years and is emitted
        # only when the previous year has activities in it. The first day of the
        # store is left out: the initial import stamps older activities with it.
        YREV="$TMP/yrev_${club_id}.tsv"
        jq -rn \
            --arg year "$TARGET_YEAR" \
            --arg merge "$MERGE_ATHLETES" \
            --arg exclude "$EXCLUDE_ATHLETES" \
            --arg csport "$club_sport" \
            --arg today "$(date +%Y-%m-%d)" \
            "$JQ_MERGE_FUNC$_JQ_EXCL_DEF$_JQ_SPORT_DEF"'
            def fmtint: . as $n | if $n < 1000 then ($n|tostring) else (($n/1000|floor)|fmtint) + " " + ($n%1000|.+1000|tostring|.[1:]) end;
            def fmtkm: (. * 10 | round) as $k10 | ($k10/10|floor|fmtint) + (if $k10%10 > 0 then "." + ($k10%10|tostring) else "" end);
            def r1: (. * 10 | round) / 10;
            def nm: ("\(.firstname // "") \(.lastname // "")" | ltrimstr(" ") | rtrimstr(" "));
            def pad2: tostring | if length < 2 then "0" + . else . end;
            # Monday-based week number counted from the epoch (days-from-civil).
            def weekno: (.[0:4] | tonumber) as $y0 | (.[5:7] | tonumber) as $m | (.[8:10] | tonumber) as $d
              | (if $m <= 2 then $y0 - 1 else $y0 end) as $y
              | (((153 * (if $m > 2 then $m - 3 else $m + 9 end) + 2) / 5 | floor) + $d - 1) as $doy
              | ($y * 365 + ($y / 4 | floor) - ($y / 100 | floor) + ($y / 400 | floor) + $doy - 719468) as $days
              | (($days + 3) / 7 | floor);
            # Longest run of consecutive week numbers in a sorted unique list.
            def streak: reduce .[] as $w ({p: null, c: 0, b: 0};
                .c = (if .p != null and $w == .p + 1 then .c + 1 else 1 end) | .p = $w | .b = ([.b, .c] | max)) | .b;
            ["Jan","Feb","Mar","Apr","May","Jun","Jul","Aug","Sep","Oct","Nov","Dec"] as $mn |
            [1000,2500,5000,10000,25000,50000,100000] as $ct |
            def mdlabel: (.[3:5] | tonumber | tostring) + " " + $mn[(.[0:2] | tonumber) - 1];
            ([inputs | applyMerge | select(notExcluded)] | normArr) as $store |
            ($store | map(select((.firstSeen // "") | startswith($year)))) as $yr |
            (($csport | sportFamily) as $cf | if $cf == "ride" or $cf == "run" then $cf
             elif ($yr | map(select((.sport_type | sportFamily) == "run")) | length)
                > ($yr | map(select((.sport_type | sportFamily) == "ride")) | length) then "run"
             else "ride" end) as $fam |
            (if $fam == "run" then [250,500,1000,2000] else [1000,2500,5000] end) as $at |
            (if $fam == "run" then [10,21,42] else [50,100,150] end) as $lt |
            if ($yr | length) == 0 then empty else
            ($yr | map(.distance // 0) | add // 0) as $dist |
            ($yr | map(.total_elevation_gain // 0) | add // 0) as $elev |
            ([range(1;13)] | map(. as $m | ($m | tostring | if length < 2 then "0" + . else . end) as $mm
               | ($yr | map(select((.firstSeen // "")[5:7] == $mm) | (.distance // 0)) | add // 0))) as $mk |
            ($mk | max) as $mx |
            ($yr | sort_by(.firstSeen // "")) as $s |
            (reduce $s[] as $a ({club:0, chit:{}, ath:{}, names:{}};
               ($a | athleteKey) as $k | ($a.distance // 0) as $d | (($a.firstSeen // "")[0:10]) as $dt
               | .club += $d
               | reduce $ct[] as $t (.; if (.chit[$t|tostring] == null) and .club >= $t * 1000 then .chit[$t|tostring] = $dt else . end)
               | .ath[$k].total = ((.ath[$k].total // 0) + $d)
               | reduce $at[] as $t (.; if (.ath[$k].hit[$t|tostring] == null) and .ath[$k].total >= $t * 1000 then .ath[$k].hit[$t|tostring] = $dt else . end)
               | .names[$k] //= ($a | nm)
            )) as $st |
            ($yr | group_by((.firstSeen // "")[0:7])
               | map((.[0].firstSeen[5:7] | tonumber) as $m
                   | (group_by(athleteKey) | map({k: (.[0] | athleteKey), name: (.[0] | nm), d: (map(.distance // 0) | add // 0)})
                      | map(select(.d > 0)) | sort_by(-.d) | .[0]) as $top
                   | select($top != null) | {k: $top.k, name: $top.name, mon: $mn[$m - 1]})
               | group_by(.k)
               | map({name: .[0].name, wins: length, mons: (map(.mon) | join(", "))})
               | sort_by([-.wins, (.name | ascii_downcase)])) as $champs |
            ($st.ath | to_entries
               | map(. as $e | ([$at[] | select($e.value.hit[tostring] != null)] | max) as $top
                   | select($top != null) | {name: $st.names[$e.key], t: $top, date: $e.value.hit[$top | tostring]})
               | sort_by([-.t, .date])) as $am |
            ([$ct[] | select($st.chit[tostring] == null)] | first) as $nx |
            ($yr | group_by(athleteKey) | map({
               name: ("\(.[0].firstname // "") \([.[].lastname // ""] | map(select(length > 0)) | first // "")" | ltrimstr(" ") | rtrimstr(" ")),
               wk: (map((.firstSeen // "") | select(length >= 10) | weekno) | unique),
               long: (map(select((.sport_type | sportFamily) as $f | $f == null or $f == $fam) | (.distance // 0)) as $ds
                      | $lt | map(. as $t | $ds | map(select(. >= $t * 1000)) | length)),
               acts: length,
               gain: (map(.total_elevation_gain // 0) | add // 0),
               vgain: (map(select((.sport_type // "" | ascii_downcase | split(" ") | join("")) == "virtualride") | (.total_elevation_gain // 0)) | add // 0),
               climb: (sort_by([-(.total_elevation_gain // 0), (.firstSeen // "")]) | .[0]),
               best: (group_by((.firstSeen // "")[0:7])
                      | map({m: (.[0].firstSeen[5:7] | tonumber), d: (map(.distance // 0) | add // 0)}) | sort_by([-.d, .m]) | .[0])
             })) as $ppl |
            ($ppl | map(. + {st: (.wk | streak)}) | map(select(.st > 1))
               | sort_by([-.st, -(.wk | length), (.name | ascii_downcase)]) | .[0:5]) as $streaks |
            ($ppl | map(select(.long[0] > 0))
               | sort_by([-.long[0], -.long[1], -.long[2], (.name | ascii_downcase)]) | .[0:5]) as $longs |
            ($ppl | map(select(.gain > 0)) | sort_by([-.gain, (.name | ascii_downcase)]) | .[0:5]) as $gains |
            ($ppl | map(select((.climb.total_elevation_gain // 0) > 0))
               | sort_by([-.climb.total_elevation_gain, (.name | ascii_downcase)]) | .[0:5]) as $climbs |
            ($ppl | map(select(.best.d > 0)) | sort_by([-.best.d, (.name | ascii_downcase)])) as $bests |
            (($year | tonumber) - 1 | tostring) as $py |
            ($store | map((.firstSeen // "") | select(length >= 10) | .[0:10]) | min // "") as $first |
            (if $first == "" or $first[0:4] > $py then "99-99"
             elif $first[0:4] < $py then "01-01"
             else ($first[5:7] | tonumber) as $m | ($first[8:10] | tonumber) as $d
               | if $d < ([31,28,31,30,31,30,31,31,30,31,30,31][$m - 1]) then ($m | pad2) + "-" + ($d + 1 | pad2)
                 else ($m + 1 | pad2) + "-01" end
             end) as $from |
            (if $today[0:4] == $year then $today[5:10] else "12-31" end) as $to |
            def window($y): $store | map(select((.firstSeen // "") | startswith($y)))
              | map(select(.firstSeen[5:10] >= $from and .firstSeen[5:10] <= $to))
              | {km: ((map(.distance // 0) | add // 0) / 1000), acts: length,
                 h: ((map(.moving_time // 0) | add // 0) / 3600), ath: (group_by(athleteKey) | length)};
            (if $from <= $to then window($py) else {acts: 0} end) as $old |
            (if $old.acts > 0 then window($year) else null end) as $cur |
            def cmprow($label; $c; $o; $unit): if $c == 0 and $o == 0 then empty else
              ["cmp", $label, ($c | round | fmtint) + $unit, ($o | round | fmtint) + $unit,
               (if $o > 0 then (($c - $o) / $o * 100 | round) as $p | (if $p > 0 then "+" else "" end) + ($p | tostring) + "%" else "-" end)] | @tsv end;
            (["tot", ($dist / 40075000 * 100 | r1 | tostring), ($elev / 8849 | r1 | tostring)] | @tsv),
            ($mk | to_entries[]
               | ["month", $mn[.key], (.value / 1000 | fmtkm),
                  (if $mx > 0 and .value > 0 then ([1, (.value / $mx * 180 | round)] | max) else 0 end | tostring),
                  (if .value == $mx and .value > 0 then "1" else "0" end)] | @tsv),
            (if $cur != null then
               (["cmphead", $py, ($from | mdlabel), ($to | mdlabel)] | @tsv),
               cmprow("Distance"; $cur.km; $old.km; " km"),
               cmprow("Activities"; $cur.acts; $old.acts; ""),
               cmprow("Moving time"; $cur.h; $old.h; " h"),
               cmprow("Athletes"; $cur.ath; $old.ath; "")
             else empty end),
            ($champs[] | ["champ", (.name | @html), (.wins | tostring), .mons] | @tsv),
            ($streaks[] | ["streak", (.name | @html), (.st | tostring), (.wk | length | tostring)] | @tsv),
            ($longs[] | . as $p | ["long", $fam, ($p.name | @html),
               ([range(0; 3) | select($p.long[.] > 0) | "\($p.long[.])&times; \($lt[.])+ km"] | join(" &middot; "))] | @tsv),
            ($gains[] | ["gain", (.name | @html), (.gain | round | fmtint),
               "\(.acts) \(if .acts == 1 then "activity" else "activities" end)" +
               (if .vgain > 0 then " &middot; including virtual rides (\(.vgain | round | fmtint) m)" else "" end)] | @tsv),
            ($climbs[] | ["climb", (.name | @html), (.climb.total_elevation_gain | round | fmtint),
               ([.climb.firstSeen[0:10], (.climb.sport_type // "" | @html), ((.climb.distance // 0) / 1000 | fmtkm) + " km"]
                | map(select(length > 0)) | join(" &middot; "))] | @tsv),
            ($bests[0:8][] | ["best", (.name | @html), (.best.d / 1000 | round | fmtint), $mn[.best.m - 1]] | @tsv),
            (if ($bests | length) > 8 then (["bestmore", (($bests | length) - 8 | tostring)] | @tsv) else empty end),
            ([$ct[] | select($st.chit[tostring] != null) | ["club", (. | fmtint), $st.chit[tostring]]] | .[-3:][] | @tsv),
            (if $nx != null then (["next", ($nx | fmtint), (($nx * 1000 - $st.club) / 1000 | round | fmtint)] | @tsv) else empty end),
            ($am[0:8][] | ["ath", (.name | @html), (.t | fmtint), .date] | @tsv),
            (if ($am | length) > 8 then (["athmore", (($am | length) - 8 | tostring)] | @tsv) else empty end)
            end' \
            "$_safe_ndjson" > "$YREV" \
            || { log "WARNING: jq failed building yearly year-in-review for club $club_id"; : > "$YREV"; }

        # ---- Layout -----------------------------------------------------------
        # Every section is a table with inline styles (see "Yearly email layout
        # helpers"): Outlook ignores <style>, div padding and most CSS layout.
        _y_earth=""; _y_ever=""
        if [ -s "$YREV" ]; then
            IFS="$(printf '\t')" read -r _y_tot _y_earth _y_ever < "$YREV" || true
        fi

        # Year in Numbers (+ Earth / Everest tiles in the same style)
        if [ -s "$YTOTALS" ]; then
            IFS="$(printf '\t')" read -r _ykm _yacts _yelev _yath _yavg _yfirst _ynewclub < "$YTOTALS" || true
        fi
        if [ -s "$YTOTALS" ]; then
            _ys_open "Year in Numbers"
            printf '<table width="100%%" cellpadding="0" cellspacing="0" border="0" bgcolor="#f5f5f5" style="width:100%%;border-collapse:collapse;background:#f5f5f5">\n<tr>\n' >> "$BODY"
            _yn_cell "$_ykm"   "km"         1 0 0
            _yn_cell "$_yacts" "activities" 1 1 0
            _yn_cell "$_yelev" "m elev"     1 1 0
            _yn_cell "$_yath"  "athletes"   1 1 0
            _yn_cell "$_yavg"  "avg km/h"   1 1 0
            printf '</tr>\n' >> "$BODY"
            if [ -n "$_y_earth" ]; then
                printf '<tr>\n' >> "$BODY"
                _yn_cell "${_y_earth}%" "of Earth&#39;s circumference" 3 0 1
                _yn_cell "${_y_ever}&times;" "Mount Everest of climbing" 2 1 1
                printf '</tr>\n' >> "$BODY"
            fi
            printf '</table>\n' >> "$BODY"
            _ys_close
        fi

        # Top 5 table
        _ys_open "Top 5 &middot; $TARGET_YEAR"
        if [ "${_ynewclub:-0}" = "1" ] && [ -n "${_yfirst:-}" ]; then
            _ys_note "Club data since ${_yfirst%%T*}"
        fi
        {
            printf '<table width="100%%" cellpadding="0" cellspacing="0" border="0" style="width:100%%;border-collapse:collapse;font-size:11px">\n<thead><tr>\n'
            printf '<th %s width="26">#</th><th %s>Athlete</th>' "$_TH" "$_TH"
            printf '<th %s width="60">km</th><th %s width="68">Time</th>' "$_THR" "$_THR"
            printf '<th %s width="52">m&#8593;</th><th %s width="38">Acts</th><th %s width="48">km/h</th>' "$_THR" "$_THR" "$_THR"
            printf '</tr></thead><tbody>\n'
        } >> "$BODY"

        while IFS="$(printf '\t')" read -r _yr _yn _yd _yth _ytm _yel _yc _ya; do
            _ytm_pad="$(printf '%02d' "$_ytm")"
            case "$_yr" in
                1) _ym="&#129351;" ;; 2) _ym="&#129352;" ;; 3) _ym="&#129353;" ;;
                *) _ym="$_yr" ;;
            esac
            _yr_style="$_TD"
            [ "$_yr" = "1" ] && _yr_style='nowrap style="padding:5px 6px;font-size:11px;border-bottom:1px solid #eee;vertical-align:middle;white-space:nowrap;color:#fc4c02;font-weight:700"'
            printf '<tr><td %s>%s</td><td %s>%s</td><td %s>%s</td><td %s>%sh&thinsp;%sm</td><td %s>%s</td><td %s>%s</td><td %s>%s</td></tr>\n' \
                "$_yr_style" "$_ym" "$_TD" "$_yn" "$_TDR" "$_yd" \
                "$_TDR" "$_yth" "$_ytm_pad" "$_TDR" "$_yel" "$_TDR" "$_yc" "$_TDR" "$_ya" >> "$BODY"
        done < "$YTOP5"

        printf '</tbody></table>\n' >> "$BODY"
        _ys_close

        # Single-activity highlights (with dates)
        if [ -s "$YHL" ]; then
            _ys_open "Highlights"
            printf '<table width="100%%" cellpadding="0" cellspacing="4" border="0" style="width:100%%"><tr>\n' >> "$BODY"
            while IFS= read -r _htype && \
                  IFS= read -r _hname && \
                  IFS= read -r _hval  && \
                  IFS= read -r _hunit && \
                  IFS= read -r _hsport  && \
                  IFS= read -r _hdate; do
                _hsub="$_hsport"
                if [ -n "$_hdate" ]; then _hsub="${_hsub:+$_hsub &middot; }$_hdate"; fi
                case "$_htype" in
                    mostactive) _hicon="&#128293;"; _hlabel="Most Active"      ;;
                    topclimber) _hicon="&#128304;"; _hlabel="Top Climber"      ;;
                    fastest)    _hicon="&#9889;" ; _hlabel="Fastest Single"    ;;
                    longest)    _hicon="&#128207;"; _hlabel="Longest Single"   ;;
                    mostelev)   _hicon="&#127956;"; _hlabel="Best Elev. Single" ;;
                    *)          _hicon="&#9679;"  ; _hlabel="$_htype"           ;;
                esac
                printf '<td width="20%%" style="padding:10px 8px;vertical-align:top;border:1px solid #eeeeee;background:#fafafa;font-family:Arial,Helvetica,sans-serif"><div style="font-size:18px;line-height:1.2">%s</div><div style="font-size:9px;font-weight:700;color:#888;text-transform:uppercase;letter-spacing:.06em;margin:3px 0 2px">%s</div><div style="font-size:15px;font-weight:700;color:#fc4c02;line-height:1.1">%s %s</div><div style="font-size:10px;color:#444;margin-top:2px">%s</div>%s</td>\n' \
                    "$_hicon" "$_hlabel" "$_hval" "$_hunit" "$_hname" \
                    "$([ -n "$_hsub" ] && printf '<div style="font-size:9px;color:#aaa">%s</div>' "$_hsub")" >> "$BODY"
            done < "$YHL"
            printf '</tr></table>\n' >> "$BODY"
            _ys_close
        fi

        # Year in Review sections: monthly km bars, month champions, milestones.
        # One pass over $YREV; _yr_switch opens a new section when the type changes.
        if [ -s "$YREV" ]; then
            _yr_sec=""
            while IFS="$(printf '\t')" read -r _yt _y1 _y2 _y3 _y4; do
                case "$_yt" in
                    month)
                        _yr_switch "Distance per month"
                        _yb_col='#f7b79b'; [ "$_y4" = "1" ] && _yb_col='#fc4c02'
                        _yb_km="$_y2 km"; [ "$_y2" = "0" ] && _yb_km='&ndash;'
                        # The bar is a run of block characters (U+2588), 1..40 of them,
                        # scaled to the best month. Text length cannot be overridden by
                        # a mail client's table/width rules, unlike cell or table widths.
                        _yb_n=0
                        if [ "$_y3" -gt 0 ] 2>/dev/null; then
                            _yb_n=$(( (_y3 * 40 + 90) / 180 ))
                            [ "$_yb_n" -ge 1 ] || _yb_n=1
                        fi
                        _yb_bar=""
                        _yb_i=0
                        while [ "$_yb_i" -lt "$_yb_n" ]; do
                            _yb_bar="${_yb_bar}&#9608;"
                            _yb_i=$((_yb_i + 1))
                        done
                        printf '<tr>\n<td width="34" style="padding:2px 6px 2px 0;font-size:11px;color:#666666;white-space:nowrap">%s</td>\n' "$_y1" >> "$BODY"
                        printf '<td style="padding:2px 0;font-size:11px;color:#666666;white-space:nowrap;line-height:12px"><span style="color:%s;font-size:11px;letter-spacing:0">%s</span> %s</td>\n</tr>\n' \
                            "$_yb_col" "$_yb_bar" "$_yb_km" >> "$BODY"
                        ;;
                    cmphead)
                        _yr_switch "Compared with $_y1 &middot; $_y2 &ndash; $_y3"
                        ;;
                    cmp)
                        printf '<tr>\n<td %s>%s <b>%s</b></td>\n<td %s>vs %s &middot; %s</td>\n</tr>\n' \
                            "$_LD" "$_y1" "$_y2" "$_LDR" "$_y3" "$_y4" >> "$BODY"
                        ;;
                    champ)
                        _yr_switch "Month champions"
                        printf '<tr>\n<td %s>&#127942; %s <span style="color:#888888;font-size:10px">%s</span></td>\n<td %s><b style="color:#222222">%s %s</b></td>\n</tr>\n' \
                            "$_LD" "$_y1" "$_y3" "$_LDR" "$_y2" "$([ "$_y2" = "1" ] && printf month || printf months)" >> "$BODY"
                        ;;
                    streak)
                        _yr_switch "Consistency"
                        printf '<tr>\n<td %s>&#128293; %s <span style="color:#888888;font-size:10px">%s active weeks</span></td>\n<td %s><b style="color:#222222">%s weeks in a row</b></td>\n</tr>\n' \
                            "$_LD" "$_y1" "$_y3" "$_LDR" "$_y2" >> "$BODY"
                        ;;
                    long)
                        _yr_switch "$([ "$_y1" = "run" ] && printf 'Long runs' || printf 'Long rides')"
                        printf '<tr>\n<td %s>&#128207; %s</td>\n<td %s>%s</td>\n</tr>\n' "$_LD" "$_y2" "$_LDR" "$_y3" >> "$BODY"
                        ;;
                    gain)
                        _yr_switch "Top climbers of the year"
                        printf '<tr>\n<td %s>&#9968; %s <span style="color:#888888;font-size:10px">%s</span></td>\n<td %s><b style="color:#222222">%s m</b></td>\n</tr>\n' \
                            "$_LD" "$_y1" "$_y3" "$_LDR" "$_y2" >> "$BODY"
                        ;;
                    climb)
                        _yr_switch "Biggest climbs in one activity"
                        printf '<tr>\n<td %s>&#127956; %s <span style="color:#888888;font-size:10px">%s</span></td>\n<td %s><b style="color:#222222">%s m</b></td>\n</tr>\n' \
                            "$_LD" "$_y1" "$_y3" "$_LDR" "$_y2" >> "$BODY"
                        ;;
                    best)
                        _yr_switch "Best month per athlete"
                        printf '<tr>\n<td %s>&#128197; %s <span style="color:#888888;font-size:10px">%s</span></td>\n<td %s><b style="color:#222222">%s km</b></td>\n</tr>\n' \
                            "$_LD" "$_y1" "$_y3" "$_LDR" "$_y2" >> "$BODY"
                        ;;
                    bestmore)
                        printf '<tr>\n<td colspan="2" %s>+%s more</td>\n</tr>\n' "$_LDR" "$_y1" >> "$BODY"
                        ;;
                    club)
                        _yr_switch "Milestones"
                        printf '<tr>\n<td %s>&#127937; Club passed <b>%s km</b></td>\n<td %s>%s</td>\n</tr>\n' "$_LD" "$_y1" "$_LDR" "$_y2" >> "$BODY"
                        ;;
                    next)
                        _yr_switch "Milestones"
                        printf '<tr>\n<td %s>&#127919; %s km to %s km</td>\n<td %s>next goal</td>\n</tr>\n' "$_LD" "$_y2" "$_y1" "$_LDR" >> "$BODY"
                        ;;
                    ath)
                        _yr_switch "Milestones"
                        printf '<tr>\n<td %s>&#127941; %s reached <b>%s km</b></td>\n<td %s>%s</td>\n</tr>\n' "$_LD" "$_y1" "$_y2" "$_LDR" "$_y3" >> "$BODY"
                        ;;
                    athmore)
                        _yr_switch "Milestones"
                        printf '<tr>\n<td colspan="2" %s>+%s more</td>\n</tr>\n' "$_LDR" "$_y1" >> "$BODY"
                        ;;
                esac
            done < "$YREV"
            _yr_end
        fi

        # Annual podium points (Top 5) for this club, below its other summaries
        _render_podium_summary "$club_id" "$_safe_ndjson" "$club_name"
        _ys_spacer

        continue
    fi
    # ---- End yearly rendering ------------------------------------------------

    TABLE="$TMP/table_${club_id}.tsv"
    MHL="$TMP/mhl_${club_id}.txt"
    if [ "$_mode" = "weekly" ]; then
        jq -rn \
            --arg month "$TARGET_MONTH" \
            --arg wfrom "$LAST_WEEK_FROM" \
            --arg wto   "$LAST_WEEK_TO" \
            --arg merge "$MERGE_ATHLETES" \
            --arg exclude "$EXCLUDE_ATHLETES" \
            "$JQ_MERGE_FUNC$_JQ_EXCL_DEF"'[ inputs | applyMerge | select(notExcluded) ] | normArr as $all
             | ($all | map(select((.firstSeen // "") | startswith($month)))) as $ma
             | ($all | map(select((.firstSeen // "") >= $wfrom and (.firstSeen // "") <= $wto))) as $wa
             | ($ma | group_by(athleteKey)
                  | map({
                      key:    (.[0] | athleteKey),
                      name:   ("\(.[0].firstname) \(([.[].lastname // ""] | map(select(length > 0)) | first // ""))" | rtrimstr(" ")),
                      dist:   (([.[].distance]             | add) / 1000),
                      time_s: ([.[].moving_time]            | add),
                      elev:   (([.[].total_elevation_gain] | add) | round),
                      count:  length
                    }))
             | map(. as $a | . + {
                   week_dist: ([$wa[] | select((. | athleteKey) == $a.key) | .distance] | add // 0) / 1000
                 })
             | map(select(.dist > 0))
             | sort_by(-.dist)
             | to_entries[]
             | [
                 (.key + 1 | tostring),
                 (.value.name | @html),
                 ((.value.dist      * 10 | round) / 10 | tostring),
                 (.value.time_s / 3600 | floor | tostring),
                 (.value.time_s % 3600 / 60 | floor | tostring),
                 (.value.elev | tostring),
                 (if .value.time_s > 0 then ((.value.dist / (.value.time_s / 3600) * 10 | round) / 10) else 0 end | tostring),
                 ((.value.week_dist * 10 | round) / 10 | tostring)
               ]
             | @tsv' \
            "$_safe_ndjson" > "$TABLE" || log "WARNING: jq failed building weekly email table for club $club_id — table may be empty"
    else
        jq -rn \
            --arg month "$TARGET_MONTH" \
            --arg merge "$MERGE_ATHLETES" \
            --arg exclude "$EXCLUDE_ATHLETES" \
            "$JQ_MERGE_FUNC$_JQ_EXCL_DEF"'[inputs | applyMerge | select(notExcluded) | select((.firstSeen // "") | startswith($month))]
             | normArr | group_by(athleteKey)
             | map({
                 name: ("\(.[0].firstname) \(([.[].lastname // ""] | map(select(length > 0)) | first // ""))" | rtrimstr(" ")),
                 dist: (([.[].distance] | add) / 1000),
                 time_s: ([.[].moving_time] | add),
                 elev: (([.[].total_elevation_gain] | add) | round),
                 count: length
               })
             | map(select(.dist > 0))
             | sort_by(-.dist)
             | to_entries[]
             | [
                 (.key + 1 | tostring),
                 (.value.name | @html),
                 ((.value.dist * 10 | round) / 10 | tostring),
                 (.value.time_s / 3600 | floor | tostring),
                 (.value.time_s % 3600 / 60 | floor | tostring),
                 (.value.elev | tostring),
                 (if .value.time_s > 0 then ((.value.dist / (.value.time_s / 3600) * 10 | round) / 10) else 0 end | tostring)
               ]
             | @tsv' \
            "$_safe_ndjson" > "$TABLE" || log "WARNING: jq failed building monthly email table for club $club_id — table may be empty"
    fi
    log "club $club_id: $(wc -l < "$TABLE" 2>/dev/null | tr -d ' ') athletes in table"

    # Monthly/weekly highlights: most-active / top-climber / fastest / longest / most-elevation
    jq -rn \
        --arg month "$TARGET_MONTH" \
        --arg merge "$MERGE_ATHLETES" \
        --arg exclude "$EXCLUDE_ATHLETES" \
        "$JQ_MERGE_FUNC$_JQ_EXCL_DEF"'
        ([inputs | applyMerge | select(notExcluded) | select((.firstSeen // "") | startswith($month))] | normArr) as $all |
        ($all | group_by(athleteKey) | sort_by(-length) | .[0]) as $mact |
        ($all | group_by(athleteKey) | map({name: "\(.[0].firstname // "") \(.[0].lastname // "")", elev: ([.[].total_elevation_gain // 0] | add)}) | sort_by(-.elev) | .[0]) as $tclimb |
        ($all | map(select((.moving_time // 0) > 0 and (.distance // 0) > 1000)) | sort_by(-(.distance / .moving_time)) | .[0]) as $fast |
        ($all | sort_by(-(.distance // 0)) | .[0]) as $long |
        ($all | sort_by(-(.total_elevation_gain // 0)) | .[0]) as $elev |
        (
          if $mact != null then
            "mostactive",
            (("\($mact[0].firstname // "") \($mact[0].lastname // "")") | ltrimstr(" ") | rtrimstr(" ") | @html),
            ($mact | length | tostring),
            "activities",
            ""
          else empty end
        ),
        (
          if $tclimb != null and ($tclimb.elev // 0) > 0 then
            "topclimber",
            ($tclimb.name | @html),
            ($tclimb.elev | round | tostring),
            "m total",
            ""
          else empty end
        ),
        (
          if $fast != null then
            "fastest",
            (("\($fast.firstname // "") \($fast.lastname // "")") | ltrimstr(" ") | rtrimstr(" ") | @html),
            (($fast.distance / $fast.moving_time * 3.6 * 10 | round) / 10 | tostring),
            "km/h",
            (($fast.sport_type // "") | @html)
          else empty end
        ),
        (
          if $long != null then
            "longest",
            (("\($long.firstname // "") \($long.lastname // "")") | ltrimstr(" ") | rtrimstr(" ") | @html),
            ((($long.distance // 0) / 1000 * 10 | round) / 10 | tostring),
            "km",
            (($long.sport_type // "") | @html)
          else empty end
        ),
        (
          if $elev != null then
            "mostelev",
            (("\($elev.firstname // "") \($elev.lastname // "")") | ltrimstr(" ") | rtrimstr(" ") | @html),
            (($elev.total_elevation_gain // 0) | round | tostring),
            "m",
            (($elev.sport_type // "") | @html)
          else empty end
        )' \
        "$_safe_ndjson" > "$MHL" || log "WARNING: jq failed building monthly highlights for club $club_id"

    if [ ! -s "$TABLE" ]; then
        printf '<p class="nd">No activities%s %s.</p>' \
            "$_no_data_msg_suffix" "$MONTH_LABEL" >> "$BODY"
        continue
    fi

    {
        printf '<table style="width:100%%;border-collapse:collapse;font-size:11px">\n<thead><tr>\n'
        printf '<th %s width="26">#</th>\n<th %s width="180">Athlete</th>\n' "$_TH" "$_TH"
        printf '<th %s width="55">km</th>\n<th %s width="68">Time</th>\n' "$_THR" "$_THR"
        printf '<th %s width="54">m&#8593;</th>\n' "$_THR"
        printf '<th %s width="48">km/h</th>\n' "$_THR"
        [ "$_mode" = "weekly" ] && printf '<th %s width="54">Wk&nbsp;km</th>\n' "$_THR"
        printf '</tr>\n</thead>\n<tbody>\n'
    } >> "$BODY"

    while IFS="$(printf '\t')" read -r rank name dist time_h time_m elev avg_speed week_dist; do
        time_m_pad="$(printf '%02d' "$time_m")"
        case "$rank" in
            1) medal="&#129351;" ;; 2) medal="&#129352;" ;; 3) medal="&#129353;" ;;
            *) medal="$rank"     ;;
        esac
        _rk_style="$_TD"
        [ "$rank" = "1" ] && _rk_style='nowrap style="padding:5px 6px;font-size:11px;border-bottom:1px solid #eee;vertical-align:middle;white-space:nowrap;color:#fc4c02;font-weight:700"'
        if [ "$_mode" = "weekly" ]; then
            printf '<tr>\n<td %s>%s</td>\n<td %s>%s</td>\n<td %s>%s</td>\n<td %s>%sh&thinsp;%sm</td>\n<td %s>%s</td>\n<td %s>%s</td>\n<td %s>%s</td>\n</tr>\n' \
                "$_rk_style" "$medal" "$_TD" "$name" "$_TDR" "$dist" "$_TDR" "$time_h" "$time_m_pad" "$_TDR" "$elev" "$_TDR" "$avg_speed" "$_TDR" "$week_dist" >> "$BODY"
        else
            printf '<tr>\n<td %s>%s</td>\n<td %s>%s</td>\n<td %s>%s</td>\n<td %s>%sh&thinsp;%sm</td>\n<td %s>%s</td>\n<td %s>%s</td>\n</tr>\n' \
                "$_rk_style" "$medal" "$_TD" "$name" "$_TDR" "$dist" "$_TDR" "$time_h" "$time_m_pad" "$_TDR" "$elev" "$_TDR" "$avg_speed" >> "$BODY"
        fi
    done < "$TABLE"

    printf '</tbody>\n</table>\n' >> "$BODY"

    # Highlights block
    if [ -s "$MHL" ]; then
        {
            printf '<div style="padding:0 16px 14px">'
            printf '<div style="font-size:10px;font-weight:700;color:#888;text-transform:uppercase;letter-spacing:.06em;margin-bottom:6px">Highlights</div>'
            printf '<table style="width:100%%;border-collapse:separate;border-spacing:4px 0"><tr>'
        } >> "$BODY"
        while IFS= read -r _htype && \
              IFS= read -r _hname && \
              IFS= read -r _hval  && \
              IFS= read -r _hunit && \
              IFS= read -r _hsport; do
            case "$_htype" in
                mostactive) _hicon="&#128293;"; _hlabel="Most Active"       ;;
                topclimber) _hicon="&#128304;"; _hlabel="Top Climber"       ;;
                fastest)    _hicon="&#9889;" ; _hlabel="Fastest Single"     ;;
                longest)    _hicon="&#128207;"; _hlabel="Longest Single"    ;;
                mostelev)   _hicon="&#127956;"; _hlabel="Best Elev. Single" ;;
                *)          _hicon="&#9679;"  ; _hlabel="$_htype"           ;;
            esac
            printf '<td style="padding:10px 8px;vertical-align:top;border:1px solid #eee;border-radius:4px"><div style="font-size:18px;line-height:1.2">%s</div><div style="font-size:9px;font-weight:700;color:#888;text-transform:uppercase;letter-spacing:.06em;margin:3px 0 2px">%s</div><div style="font-size:15px;font-weight:700;color:#fc4c02;line-height:1.1">%s %s</div><div style="font-size:10px;color:#444;margin-top:2px">%s</div>%s</td>\n' \
                "$_hicon" "$_hlabel" "$_hval" "$_hunit" "$_hname" \
                "$([ -n "$_hsport" ] && printf '<div style="font-size:9px;color:#aaa">%s</div>' "$_hsport")" >> "$BODY"
        done < "$MHL"
        printf '</tr></table></div>\n' >> "$BODY"
    fi
done
IFS="$old_IFS"
fi

printf '</div>\n' >> "$BODY"
printf '<div class="ft">Generated by StatsServiceBook &middot; %s</div>\n' \
    "$(date '+%Y-%m-%d %H:%M')" >> "$BODY"
printf '</div>\n</body>\n</html>\n' >> "$BODY"

# --- Send one email per recipient -------------------------------------------
SUBJECT="Strava Leaderboard - $MONTH_LABEL${_subject_suffix}"
log "sending to: $_recipients"

_smtp_authority="${STRAVA_EMAIL_SMTP#*://}"
_smtp_host="${_smtp_authority%%:*}"
_smtp_port="${_smtp_authority##*:}"
[ "$_smtp_port" = "$_smtp_authority" ] && _smtp_port="465"
_smtp_starttls="off"
case "$STRAVA_EMAIL_SMTP" in smtp://*) _smtp_starttls="on" ;; esac
_smtp_user="${STRAVA_EMAIL_USER%%:*}"
_smtp_pass="${STRAVA_EMAIL_USER#*:}"

_send_failed=0
old_IFS="$IFS"; IFS=","
for addr in $_recipients; do
    addr="$(printf '%s' "$addr" | tr -d ' \t')"
    [ -n "$addr" ] || continue
    _email_recipients_count=$((_email_recipients_count + 1))
    log "sending to $addr"
    {
        printf 'From: %s\r\n' "$EMAIL_FROM"
        printf 'To: %s\r\n' "$addr"
        printf 'Subject: %s\r\n' "$SUBJECT"
        printf 'Date: %s\r\n' "$(date '+%a, %d %b %Y %H:%M:%S %z')"
        printf 'MIME-Version: 1.0\r\n'
        printf 'Content-Type: text/html; charset=utf-8\r\n'
        printf 'Content-Transfer-Encoding: 8bit\r\n'
        printf '\r\n'
        # RFC 5322 caps lines at 998 chars and MTAs/mail clients fold longer ones,
        # which can split a tag ("< /tr>") and leave elements open (strikethrough,
        # broken layout). Put a line break between adjacent tags ("><" -> ">\n<");
        # that is whitespace-neutral for HTML. No regex (jq may lack Oniguruma).
        # CSS rules in the <style> block are split after "}" for the same reason.
        jq -Rsj 'split("><") | join(">\n<") | split("}") | join("}\n")' "$BODY" 2>/dev/null || cat "$BODY"
    } | msmtp \
        --host="$_smtp_host" \
        --port="$_smtp_port" \
        --tls \
        --tls-starttls="$_smtp_starttls" \
        --auth=plain \
        --user="$_smtp_user" \
        --passwordeval="printf '%s' '$_smtp_pass'" \
        --from="$EMAIL_FROM" \
        "$addr" \
        && { log "sent OK to $addr"; _email_sent_ok=$((_email_sent_ok + 1)); } \
        || { log "WARNING: failed to send to $addr"; _send_failed=1; }
done
IFS="$old_IFS"

log "done."
exit "$_send_failed"
