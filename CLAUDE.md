# CLAUDE.md

## Overview

A **router-native activity stats and bike service tracker** for OpenWrt. A set of POSIX shell scripts driven by cron, using `curl` and `jq` to aggregate, writing static HTML pages + JSON into uhttpd's web root. Supports three data sources: **Strava API** (OAuth), **Strava scrape mode** (`STRAVA_MY_SOURCE=scrape`, browser session cookie, no subscription required), and **HealthSync** (CSV/GPX/TCX from Google Drive, fully Strava-API-free).

## Files

| File                                                             | Purpose                                                                                                                                                                                                                                                                                                                                                                                 |
| ---------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| [strava-lib.sh](strava-lib.sh)                                   | Shared library: `log()`, `die()`, `ensure_access_token()`, `curl_retry()`, `fetch_weather_temp()`, `_rw_coords()`, `run_weather_backfill()`, `ensure_session_cookie()`. Sourced by both main scripts. Installed to `/usr/bin/strava-lib.sh` (0644 — not executable directly).                                                                                                           |
| [strava-leaderboard.sh](strava-leaderboard.sh)                   | Club leaderboard (scrape-only): session cookie → page club feed → merge store + refresh edited rows → emit JSON → render HTML. Installed to `/usr/bin/strava-leaderboard`.                                                                                                                                                                                                                                                   |
| [config.example](config.example)                                 | Config template → `/etc/strava-leaderboard.conf` (holds secrets, `chmod 600`).                                                                                                                                                                                                                                                                                                          |
| [strava-my-activities.sh](strava-my-activities.sh)               | My Activities: token refresh → page `/athlete/activities` → merge store (dedup by Strava ID) → emit JSON → source the four HTML helpers below. Installed to `/usr/bin/strava-my-activities`.                                                                                                                                                                                            |
| [strava-my-html-dashboard.sh](strava-my-html-dashboard.sh)       | Sourced by `strava-my-activities.sh`: writes `index.html` (activities dashboard with year/month/sport filter + reset button).                                                                                                                                                                                                                                                           |
| [strava-my-html-detail.sh](strava-my-html-detail.sh)             | Sourced by `strava-my-activities.sh`: writes `activity.html` (per-activity detail page with Leaflet map, splits chart, elevation chart, HR chart, cadence chart).                                                                                                                                                                                                                       |
| [strava-my-html-bike.sh](strava-my-html-bike.sh)                 | Sourced by both main scripts: writes `bike.html` + installs the bike-service CGI + installs the bike-assign CGI.                                                                                                                                                                                                                                                                        |
| [strava-my-html-stats.sh](strava-my-html-stats.sh)               | Sourced by both main scripts: writes `stats.html` (personal stats summary — yearly/monthly/records/sport breakdown).                                                                                                                                                                                                                                                                    |
| [strava-my-html-year.sh](strava-my-html-year.sh) | Sourced by `strava-render-pages.sh`: writes `year.html` (personal year in review — totals vs previous year, activity calendar, cumulative chart with goal line, highlights, milestones, weather, km per bike). Read-only; also GETs the ride-goals, bike-service and bike-assign CGIs. |
| [strava-my-html-heatmap.sh](strava-my-html-heatmap.sh)           | Sourced by both main scripts: generates `heatmap.json` (downsampled GPS points per activity) + writes `heatmap.html` (full-viewport Leaflet.heat all-activities heatmap with period filter).                                                                                                                                                                                            |
| [strava-my-html-settings.sh](strava-my-html-settings.sh)         | Sourced by `strava-render-pages.sh` (and run once by `install.sh`): writes `settings.html` + the `config-edit` CGI. The CGI parses `/usr/share/strava-config/config*.example` on every GET into a schema (sections, descriptions, `@secret`/`@public`/`@type` tags) and edits the live `/etc/*.conf` in place (secrets masked in GET, `?reveal=` fetches one). New template variables therefore appear with no page change; tag syntax is documented at the top of the script. |
| [strava-apply-paths.sh](strava-apply-paths.sh) | Installed to `/usr/bin/strava-apply-paths` (0755). No args = reconcile web symlinks, state dirs and `sysupgrade.conf` (this logic was moved out of `install.sh`, which now calls it). `--job leaderboard|my|healthsync [--copy] [--sync]` applies a pending path change recorded by the `config-edit` CGI in `<conf>.paths-from` (server-side only; the browser never chooses a copy source): validates paths (absolute, no `..`, not a system dir, not nested), copies only into an empty target and never deletes, then reconciles and optionally syncs. Started by the Settings page "Apply paths" button; log in `/tmp/strava-apply-paths.log`. |
| [strava-my-html-data-quality.sh](strava-my-html-data-quality.sh) | Sourced by `strava-render-pages.sh`: writes `data-quality.html` (activity completeness and latest Strava, HealthSync, and leaderboard sync status).                                                                                                                                                                                                                                     |
| [strava-my-feed-api.sh](strava-my-feed-api.sh)                   | Sourced by `strava-my-activities.sh` (§2 API branch): pages `/api/v3/athlete/activities`; appends NDJSON to `$TMP/all.ndjson`; sets `reached_end`.                                                                                                                                                                                                                                      |
| [strava-my-feed-scrape.sh](strava-my-feed-scrape.sh)             | Sourced by `strava-my-activities.sh` (§2 scrape branch): pages `/athlete/training_activities`; normalizes web format → store format; appends NDJSON; sets `reached_end`, increments `_sc_norm_fail`.                                                                                                                                                                                    |
| [strava-my-detail-backfill.sh](strava-my-detail-backfill.sh)     | Sourced by `strava-my-activities.sh` (§3b): rate-limited per-activity detail JSON backfill (API + scrape `case` branch inside); increments `ADDED`, `_sc_norm_fail`, `_sc_cookie_expired`, `_sc_layout_fail`.                                                                                                                                                                           |
| [strava-my-bike-alert.sh](strava-my-bike-alert.sh)               | Sourced by `strava-my-activities.sh` (§6f): bike-service threshold email alerts via msmtp.                                                                                                                                                                                                                                                                                              |
| [strava-render-pages.sh](strava-render-pages.sh)                 | Sourced by both `strava-my-activities.sh` and `healthsync-activities.sh`: wrapper that sources the dashboard, detail, bike, stats, and data-quality helpers.                                                                                                                                                                                                                            |
| [strava-offline.sh](strava-offline.sh)                           | Sourced by `strava-render-pages.sh` and `strava-leaderboard.sh` (§6): writes `$WEB_DIR/sw.js` (service worker: network-first same-origin GETs with 4 s timeout + cache fallback, cache-first Leaflet/tiles, never touches POST/other CGIs) and `$WEB_DIR/offline.js` (registers the SW, probes reachability via HEAD, shows banner, disables write controls per `window.OFFLINE_CFG={rw,keep}` set in each page's `<head>`, rejects non-GET fetches while offline). Needs HTTPS or localhost. Installed to `/usr/bin/strava-offline.sh` (0644). |
| [strava-leaderboard-html.sh](strava-leaderboard-html.sh)         | Sourced by `strava-leaderboard.sh` (§6): writes the club leaderboard `index.html`; single-quoted heredoc.                                                                                                                                                                                                                                                                               |
| [healthsync-fit-import.sh](healthsync-fit-import.sh)             | Sourced by `healthsync-activities.sh` (§3b): Magene FIT file detection, GPS Visualizer FIT→GPX conversion, dual-source merge with watch records; increments `ADDED`.                                                                                                                                                                                                                    |
| [config-my.example](config-my.example)                           | Config template → `/etc/strava-my-activities.conf` (holds secrets, `chmod 600`). Needs `activity:read` scope; `activity:read_all` for private activities. Includes `STRAVA_MY_DEFAULT_BIKE_NAME` for the initial bike-tracker seed.                                                                                                                                                     |
| [healthsync-activities.sh](healthsync-activities.sh)             | HealthSync / Google Drive data source: Drive OAuth → download CSV+GPX+TCX → parse (incl. cadence from TCX/GPX) → cache GPX → emit `activities.json` → source HTML helpers. Also processes `Magene_*.fit` files via GPS Visualizer conversion (§3b). Writes `drive-status.json` and generates the `drive-auth` re-authorization CGI (§7). Installed to `/usr/bin/healthsync-activities`. |
| [config-healthsync.example](config-healthsync.example)           | Config template → `/etc/healthsync-activities.conf`. Holds Google OAuth credentials, Drive folder ID, `HEALTHSYNC_DEFAULT_BIKE`.                                                                                                                                                                                                                                                        |
| [strava-restore.sh](strava-restore.sh)                           | Sysupgrade self-heal. Installed to `/etc/strava-restore.sh` (0755) by `install.sh`; started from `/etc/rc.local` at boot. No-op unless `/usr/bin/strava-lib.sh` is missing, then re-runs the staged bundle's `install.sh` (retrying until the network is up) and regenerates the pages.                                                                                                                                                                                                                                                                  |
| [install.sh](install.sh)                                         | Installs deps (`curl jq ca-bundle`), all scripts, all helper files, all config templates, timezone, and cron entries. Idempotent.                                                                                                                                                                                                                                                       |
| [README.md](README.md)                                           | End-user setup: Strava API app, one-time OAuth, install, scheduling, ops, limitations. Keep it in sync with behavior changes.                                                                                                                                                                                                                                                           |
| [test/Containerfile](test/Containerfile)                         | Alpine container that serves the dashboard pages via lighttpd for local testing. Build context is the repo root.                                                                                                                                                                                                                                                                        |
| [test/run.sh](test/run.sh)                                       | Container entrypoint: extracts HTML from each helper script's `<<'HTML'` heredoc, sets up the CGI, and starts lighttpd on :8080.                                                                                                                                                                                                                                                        |
| [test/screenshot.mjs](test/screenshot.mjs)                       | Node.js (puppeteer-core + system Edge) script called by `make-screenshots.ps1` to capture all five pages.                                                                                                                                                                                                                                                                               |
| [test/make-screenshots.ps1](test/make-screenshots.ps1)           | PowerShell driver: builds the container, starts it, runs the screenshot script, saves PNGs to `test/screenshots/`.                                                                                                                                                                                                                                                                      |
| [test/functional-tests.mjs](test/functional-tests.mjs)           | Node.js (puppeteer-core + system Edge) regression test script covering all five pages + CGI round-trip (includes reset-filter, column-sorting, stats-sport-filter suites). Called by `run-tests.ps1`. Exits 0 on all pass, 1 on failure.                                                                                                                                                |
| [.claude/settings.json](.claude/settings.json)                   | Claude Code project settings: `PostToolUse` hook that runs `sh -n` after every `.sh` file edit and injects a reminder to run the full test suite.                                                                                                                                                                                                                                       |
| [test/run-tests.ps1](test/run-tests.ps1)                         | PowerShell driver: builds the container, starts it, runs `functional-tests.mjs`, stops the container. Propagates exit code for CI use.                                                                                                                                                                                                                                                  |
| [test/make-test-html.ps1](test/make-test-html.ps1)               | Extracts the dashboard heredoc from `strava-my-html-dashboard.sh`, inlines `activities.json`, writes `test/test.html` for offline preview.                                                                                                                                                                                                                                              |
| [test/activities.sample.json](test/activities.sample.json)       | Sample activities dataset served inside the container (and used by `make-test-html.ps1`).                                                                                                                                                                                                                                                                                               |
| [test/bike-service.sample.json](test/bike-service.sample.json)   | Sample bike-service store served inside the container.                                                                                                                                                                                                                                                                                                                                  |
| [test/18784255013.json](test/18784255013.json)                   | Sample per-activity detail JSON (served at `details/18784255013.json` inside the container).                                                                                                                                                                                                                                                                                            |
| [test/run-healthsync-podman.ps1](test/run-healthsync-podman.ps1) | PowerShell driver: runs `healthsync-activities.sh` with real Google credentials inside Alpine (Podman), then serves output with busybox httpd. Accepts `-Config`, `-StateDir`, `-SkipImport`, `-KeepOutput`.                                                                                                                                                                            |
| [test/run-healthsync-local.ps1](test/run-healthsync-local.ps1)   | PowerShell driver: runs `healthsync-activities.sh` using local exported files (`LOCAL_DRIVE_DIR` mode, no Google credentials). Accepts `-LocalFilesDir`, `-Port`, `-StateDir`, `-SkipImport`, `-KeepOutput`, `-NoBrowser`.                                                                                                                                                              |
| [strava-email-monthly.sh](strava-email-monthly.sh)               | Also installed as `/usr/bin/strava-email-weekly` and `/usr/bin/strava-email-yearly` — there is no separate source file. The script detects its mode via `basename "$0"`. Edit this file to change email behavior. |
| [strava-cron-guard.sh](strava-cron-guard.sh)                     | Cron wrapper: network pre-flight ping → retry on failure (up to `STRAVA_CRON_RETRIES`, default 2) → msmtp alert after all retries exhausted. Config: sources leaderboard conf first, then script-specific conf (so SMTP settings can be shared).                                                                                                                                        |
| [test/screenshots/](test/screenshots/)                           | Screenshots generated by `make-screenshots.ps1`; embedded in README.md.                                                                                                                                                                                                                                                                                                                 |
| `$WEB_DIR/drive-status.json`                                     | Written by `healthsync-activities.sh` after each run: `{"ok":true}` on success, `{"ok":false,"error":"...","ts":N}` on Drive token failure. Dashboard reads it to show/hide the re-auth banner.                                                                                                                                                                                         |
| `$CGI_DIR/drive-auth`                                            | Generated CGI (POSIX sh) installed by `healthsync-activities.sh`: implements OAuth device-flow re-authorization for Google Drive. Accessed at `/cgi-bin/drive-auth`.                                                                                                                                                                                                                    |

## Router

- **IP:** `192.168.1.1` — router on the local network
- **Dashboard:** `http://192.168.1.1/strava/me/` (my activities), `http://192.168.1.1/strava/` (club leaderboard)

## Deploy (update binary only, no full reinstall)

Run from the repo root on the dev machine:

```powershell
# Push updated scripts+helpers and regenerate the dashboard immediately
scp strava-my-activities.sh root@192.168.1.1:/usr/bin/strava-my-activities `
  && scp strava-lib.sh root@192.168.1.1:/usr/bin/strava-lib.sh `
  && scp strava-my-html-dashboard.sh strava-my-html-detail.sh strava-my-html-bike.sh strava-my-html-stats.sh strava-my-html-year.sh strava-my-html-heatmap.sh strava-my-html-data-quality.sh strava-my-html-settings.sh root@192.168.1.1:/usr/bin/ `
  && ssh root@192.168.1.1 mkdir -p /usr/share/strava-config `
  && scp config.example config-my.example config-healthsync.example root@192.168.1.1:/usr/share/strava-config/ `
  && scp strava-my-feed-api.sh strava-my-feed-scrape.sh strava-my-detail-backfill.sh strava-my-bike-alert.sh strava-render-pages.sh strava-offline.sh root@192.168.1.1:/usr/bin/ `
  && ssh root@192.168.1.1 strava-my-activities
```

Also push the Settings "Apply paths" helper once (needed for the Apply paths button):

```powershell
scp strava-apply-paths.sh root@192.168.1.1:/usr/bin/strava-apply-paths `
  && ssh root@192.168.1.1 "chmod 0755 /usr/bin/strava-apply-paths; grep -qxF /usr/bin/strava-apply-paths /etc/sysupgrade.conf || echo /usr/bin/strava-apply-paths >> /etc/sysupgrade.conf"
```

For the HealthSync script (also push `strava-lib.sh` — it holds the shared weather backfill):

```powershell
scp healthsync-activities.sh root@192.168.1.1:/usr/bin/healthsync-activities `
  && scp strava-lib.sh root@192.168.1.1:/usr/bin/strava-lib.sh `
  && scp healthsync-fit-import.sh strava-render-pages.sh strava-offline.sh strava-my-html-data-quality.sh strava-my-html-settings.sh strava-my-html-dashboard.sh strava-my-html-detail.sh strava-my-html-bike.sh strava-my-html-stats.sh strava-my-html-year.sh root@192.168.1.1:/usr/bin/ `
  && ssh root@192.168.1.1 mkdir -p /usr/share/strava-config `
  && scp config.example config-my.example config-healthsync.example root@192.168.1.1:/usr/share/strava-config/ `
  && ssh root@192.168.1.1 healthsync-activities
```

For the club leaderboard script:

```powershell
scp strava-leaderboard.sh root@192.168.1.1:/usr/bin/strava-leaderboard `
  && scp strava-leaderboard-html.sh strava-offline.sh root@192.168.1.1:/usr/bin/ `
  && ssh root@192.168.1.1 strava-leaderboard
```

For the email / cron-guard scripts (push both together; no manual run needed — they are triggered by cron or by failure):

```powershell
scp strava-cron-guard.sh root@192.168.1.1:/usr/bin/strava-cron-guard `
  && scp strava-email-monthly.sh root@192.168.1.1:/usr/bin/strava-email-monthly `
  && scp strava-email-monthly.sh root@192.168.1.1:/usr/bin/strava-email-weekly `
  && ssh root@192.168.1.1 "rm -f /usr/bin/strava-email-quarterly; (crontab -l 2>/dev/null | grep -v 'strava-email-quarterly' || true) | crontab -; chmod 0755 /usr/bin/strava-cron-guard /usr/bin/strava-email-monthly /usr/bin/strava-email-weekly"
```

Test-send after deploy (override target month; last-week window is always auto-computed from today):

```powershell
# Send August monthly leaderboard now
ssh root@192.168.1.1 "STRAVA_EMAIL_TEST_MONTH=2026-08 /usr/bin/strava-email-monthly"

# Send weekly email with August month leaderboard + last-week column (Aug 24–30 when run on a Wednesday in week of Sep 1)
ssh root@192.168.1.1 "STRAVA_WEEKLY_TEST_MONTH=2026-08 /usr/bin/strava-email-weekly"

# Send a five-month top-three test only to the specified address
```

Full reinstall (first time or after `install.sh` changes):

```sh
ssh root@192.168.1.1 mkdir -p /tmp/strava && scp *.sh config*.example root@192.168.1.1:/tmp/strava/ && ssh root@192.168.1.1 "sh /tmp/strava/install.sh && rm -rf /tmp/strava"
```

Do **not** use `scp -r .`: it also copies `.git` (hundreds of MB), which fills the router's RAM-backed `/tmp`, truncates the scripts and makes every sync fail. `install.sh` only needs the `*.sh` and `config*.example` files.

### After a router sysupgrade

OpenWrt `sysupgrade` wipes `/usr/bin/`, `/usr/lib/`, and installed packages — only `/etc/` is preserved by default. `install.sh` automates recovery: it stages the repo in `<STRAVA_MY_STATE_DIR>/install-bundle` (`STRAVA_BUNDLE_DIR`), installs `/etc/strava-restore.sh` + `/etc/strava-restore.conf`, adds a hook line to `/etc/rc.local`, and appends all installed paths/state dirs to `/etc/sysupgrade.conf`. On first boot after an upgrade the hook reinstalls packages, re-runs the bundled `install.sh`, and regenerates the pages (log: `strava-restore.log` beside the bundle). Re-run `install.sh` after repo updates to refresh the bundle. Source: [strava-restore.sh](strava-restore.sh). If the automatic restore didn't run, do these manually:

1. **Re-install packages** (they are gone):
   ```sh
   ssh root@192.168.1.1 "apk update && apk add curl jq ca-bundle"   # OpenWrt 24.10+/snapshots
   # older releases: opkg update && opkg install curl jq ca-bundle
   ```
2. **Re-deploy all scripts** (full reinstall from the repo):
   ```powershell
   ssh root@192.168.1.1 mkdir -p /tmp/strava
   scp *.sh config*.example root@192.168.1.1:/tmp/strava/
   ssh root@192.168.1.1 "sh /tmp/strava/install.sh && rm -rf /tmp/strava"
   ```
   `install.sh` is idempotent and will not touch existing configs in `/etc/`.
3. **Verify state is intact** — persistent state lives under `STRAVA_STATE_DIR` (default `/usr/lib/strava-leaderboard`). If that path is on the overlay (it is on a standard OpenWrt setup), it survives sysupgrade and no data migration is needed. Confirm with:

   ```sh
   ssh root@192.168.1.1 "ls /usr/lib/strava-leaderboard/"
   ```

   The `/etc/sysupgrade.conf` on the router should list all scripts and state dirs so they are preserved across upgrades. The complete correct list is:

   ```
   /usr/bin/strava-leaderboard
   /usr/bin/strava-my-activities
   /usr/bin/healthsync-activities
   /usr/bin/strava-cron-guard
   /usr/bin/strava-email-monthly
   /usr/bin/strava-email-weekly
   /usr/bin/strava-email-yearly
   /usr/bin/strava-lib.sh
   /usr/bin/strava-my-html-dashboard.sh
   /usr/bin/strava-my-html-detail.sh
   /usr/bin/strava-my-html-bike.sh
   /usr/bin/strava-my-html-stats.sh
   /usr/bin/strava-my-html-year.sh
   /usr/bin/strava-my-html-heatmap.sh
   /usr/bin/strava-my-html-data-quality.sh
   /usr/bin/strava-my-html-settings.sh
   /usr/bin/strava-apply-paths
   /usr/share/strava-config
   /usr/bin/strava-my-feed-api.sh
   /usr/bin/strava-my-feed-scrape.sh
   /usr/bin/strava-my-detail-backfill.sh
   /usr/bin/strava-my-bike-alert.sh
   /usr/bin/strava-render-pages.sh
   /usr/bin/strava-leaderboard-html.sh
   /usr/bin/healthsync-fit-import.sh
   /usr/bin/strava-offline.sh
   /etc/uhttpd.crt
   /etc/uhttpd.key
   /etc/ssl/statsservicebook
   /etc/strava-leaderboard.conf
   /etc/strava-my-activities.conf
   /etc/healthsync-activities.conf
   /usr/lib/strava-leaderboard
   /usr/lib/strava-my-activities
   /usr/lib/healthsync
   ```

   CGI scripts (`/www/cgi-bin/bike-service`, `bike-assign`, `drive-auth`) are **not** listed — they are regenerated automatically on the first run after reinstall.

4. **Trigger a manual run** to regenerate the HTML:
   ```sh
   ssh root@192.168.1.1 strava-my-activities
   ```

## How it runs (no dev server)

The scripts target BusyBox `sh` on the router — you can't meaningfully execute
them on a Windows dev box. To validate changes:

- **Syntax / lint:** `shellcheck *.sh` if available (the scripts already carry
  `# shellcheck disable=` pragmas). Otherwise `sh -n strava-leaderboard.sh`.
  Claude Code runs `sh -n` automatically after every `.sh` edit via the
  `.claude/settings.json` hook and will remind you to run the full suite.
- **Functional regression tests (HTML + JS + CGI):** run the Playwright test suite
  against the local container — this is the primary way to catch breakage in the
  HTML helper scripts:

  ```bash
  # First-time setup (once):
  mkdir -p /tmp/strava-test-run && cd /tmp/strava-test-run && npm init -y && npm install --save @playwright/test && npx playwright install chromium

  # Each run:
  docker build -t stravame-prod . && docker build -f test/Containerfile --build-arg BASE=stravame-prod -t stravame-test .
  docker rm -f stravame-tests 2>/dev/null; docker run -d --name stravame-tests -p 8080:8080 stravame-test
  until curl -sf http://localhost:8080/strava/me/index.html > /dev/null 2>&1; do sleep 1; done
  cp /home/raczeja/projects/OS/StatsServiceBook/test/*.spec.mjs /home/raczeja/projects/OS/StatsServiceBook/test/test-urls.mjs /home/raczeja/projects/OS/StatsServiceBook/test/playwright.config.mjs /tmp/strava-test-run/
  cd /tmp/strava-test-run && TEST_PORT=8080 TEST_HOST=localhost npx playwright test
  docker stop stravame-tests && docker rm stravame-tests
  ```

  Requires Docker and Node.js ≥ 18. Uses Playwright's bundled Chromium (downloaded by `npx playwright install chromium`).

  If Chromium can't be downloaded (network-restricted WSL), install Google Chrome and set `PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH=/usr/bin/google-chrome`.

  **Running a single spec file:**

  ```bash
  cd /tmp/strava-test-run && TEST_PORT=8080 TEST_HOST=localhost npx playwright test mobile.spec.mjs
  ```

  Spec files: `club-dashboard.spec.mjs`, `my-activities.spec.mjs`, `stats.spec.mjs`, `year.spec.mjs`, `activity-detail.spec.mjs`, `bike-service.spec.mjs`, `cgi.spec.mjs`, `mobile.spec.mjs`.

  **How the test container gets its HTML:** `test/run.sh` (the container entrypoint) re-extracts each page's HTML from the production helper script's `<<'HTML'` heredoc via `awk` at startup — there are no separate HTML fixtures. This means the test always runs against the live heredoc content; changing a heredoc is reflected immediately in the next container run.

- **Screenshots of all pages** (saves PNGs to `test/screenshots/`):
  ```powershell
  powershell -ExecutionPolicy Bypass -File .\test\make-screenshots.ps1
  ```
- **Manual / interactive Podman** (keep container running to browse at `http://localhost:8080`):

  ```powershell
  # Build the image
  podman build -f test/Containerfile -t stravame-test .

  # Start the container
  podman run -d --name stravame -p 8080:8080 stravame-test

  # View logs
  podman logs stravame

  # Run shell unit tests inside the container
  podman exec stravame sh /opt/shell-tests.sh

  # Stop and remove when done
  podman stop stravame && podman rm stravame
  ```

  Pages: `http://localhost:8080/strava/me/` (dashboard), `/activity.html`, `/bike.html`, `/stats.html`, `http://localhost:8080/strava/` (club leaderboard).

- **Real testing on the router** via scp + ssh, then a manual
  `strava-leaderboard` run whose output must end in `done.` (see README §5).

## Hard constraints (do not break these)

- **Pure POSIX sh / BusyBox** — no bashisms. No arrays, no `[[ ]]`, no
  `local` (BusyBox `sh` does support `local`, but stay conservative), no
  process substitution. Stick to `[ ]`, `case`, `printf`, here-docs.
- **Only `curl` + `jq` + `msmtp`** as external deps. Don't introduce `awk`/`sed`/`python`
  dependencies for logic that `jq` can do — `jq` is already required and does
  the aggregation.
- **No regex in `jq` programs on the router.** OpenWrt's `jq` can be built without
  Oniguruma: `test`/`match`/`capture`/`sub`/`gsub`/`scan`/`splits`/`split/2` then fail
  at runtime ("compiled without ONIGURUMA"). Use `startswith`/`endswith`/`ltrimstr`/
  `rtrimstr`/`split/1`/`contains`/`explode` instead. `test/shell-tests.sh`
  (`config-edit` suite) re-runs the settings CGI with all regex builtins stubbed to
  error, so a regression there is caught.
- **Low RAM / flash.** Prefer streaming/NDJSON over loading everything. The club
  leaderboard store is append-only NDJSON so writes stay cheap on flash; the My
  Activities store is rebuilt once per run (it reconciles edits/deletions against
  the feed — see `strava-my-activities.sh` §3), which is still a single daily
  write of a small file. Don't add daemons or anything resident in memory —
  uhttpd serves the static output.
- **Persistent state must stay off `/tmp` and `/var`** (both tmpfs/RAM on
  OpenWrt, wiped on reboot). State lives under `STRAVA_STATE_DIR`
  (default `/usr/lib/strava-leaderboard`, in the overlay).
- **Config is sourced by `/bin/sh`** — `KEY="value"`, no spaces around `=`.

## strava-lib.sh shared functions

These functions exist beyond `log/die/ensure_access_token` — know them before touching weather or scrape logic:

- **`curl_retry [args…]`** — wraps every `curl` call with exponential back-off. Config: `STRAVA_CURL_RETRIES` (default 3), `STRAVA_CURL_RETRY_DELAY` (default 15 s). Exit 22 (HTTP 4xx/5xx from `curl -f`) is **not** retried — only network errors are. Retry messages go to stderr only, so `code="$(curl_retry … -w '%{http_code}')"` capture patterns stay clean.

- **`fetch_weather_temp lat lon date`** — Open-Meteo archive API (ERA5, data since 1940, ~5-day lag); falls back to forecast API for very recent dates. Sets globals: `_fw_temp_source` ("archive"/"forecast"), `_fw_apparent_temp`, `_fw_wind_speed`, `_fw_wind_dir`, `_fw_weathercode`, `_fw_precipitation`. If caller sets `_fw_archive_only=1`, forecast fallback is skipped (used by Pass 3 to avoid downgrading archive entries).

- **`_rw_coords id gpx_file detail_dir web_dir`** — resolves lat/lon for weather fetch. Five-priority chain: (1) `detail_dir/<id>.json` `.start_latlng`; (2) first `<trkpt>` in `web_dir/<gpx_file>`; (3) first `<trkpt>` in GPX referenced by detail JSON `.gpx_file` (scrape-mode path); (4) polyline decode from detail JSON `.map.summary_polyline`; (5) `WEATHER_LAT`/`WEATHER_LON` env vars. Sets `_wlat`/`_wlon`. All paths exit 0 under `set -eu`.

- **`run_weather_backfill store cache tmp detail_dir web_dir`** — fetches full Open-Meteo weather for every activity with coordinates. Cache entries with `v==2` are complete and reused; older entries are refreshed. Entries with `s=="no-coord"` are retried as detail/GPX coordinates become available. Forecast temperatures older than 7 days are re-fetched archive-only. Sets `_rw_changed` to the update count.

- **`ensure_session_cookie`** — scrape mode only. 25-day session validity window (2 160 000 s). Caches CSRF token to `$STATE_DIR/strava_csrf.txt` and cookies to `$STATE_DIR/strava_cookies.txt`. Empty or non-numeric timestamp is treated as 0 (expired).

## HTML page JS architecture

The activity pages (`index.html`, `activity.html`, `bike.html`, `stats.html`, `year.html`, `heatmap.html`, `data-quality.html`) follow the same static-page pattern — knowing this prevents reaching for Chart.js or adding `$`-expansion to heredocs:

- **Fetch** — `fetch('activities.json')` (or `heatmap.json` for the heatmap). No server-side rendering; all logic runs in the browser.
- **Filter** — year/month/sport dropdowns. State is stored in `sessionStorage` so it survives page refreshes. A Reset button clears `sessionStorage` and reloads defaults.
- **Render** — inline SVG bar charts only (no external charting library). Column sorting on table headers (↑/↓ via CSS `::after`). A `#pbar` element at the top animates during fetch (fake tick to 80%, then snap to 100%).
- **Progress bar** — `#pbar` is the only animated element; it is not a real progress indicator.
- `bike.html` is the only read/write page — all others are purely read-only renders of `activities.json`.

## Algorithm notes

- Activity dedupe by content **signature** (club leaderboard): a pipe-joined
  string of athlete name + activity shape — `firstname|lastname|name|distance|
moving_time|elapsed_time|total_elevation_gain|sport_type`. Strava's club feed
  has **no dates and no activity IDs**, so this is the only stable identity.
- Leaderboard grouping/summing/ranking: group by **`athleteKey`** (shared jq helper
  in `strava-lib.sh`) — `id:<athlete_id>` when the Strava athlete id is known,
  else `nm:<firstname>|<lastname>`. In scrape mode `athlete_id` comes from the feed
  (`athleteId`) or is parsed from the avatar URL (`.../athletes/<id>/`) and is
  stored on each row + backfilled onto old rows; the club API feed has none, so
  those rows fall back to the name key. Keying on the id prevents two athletes who
  share a first name from being merged. The surname self-heal / leaderboard-patch /
  `normArr` passes are id-aware: they never copy a surname across different
  athlete_ids. A **firstname→single-id self-heal** pass (scrape store backfill)
  handles the inverse split: when a first name maps to exactly one athlete_id, that
  id is stamped onto the same person's id-less rows so id-keyed and name-keyed
  clusters of one athlete merge instead of splitting (the case where a new feed row
  carries `athleteId` while older rows predate the feature and a non-Strava avatar —
  e.g. a Google profile URL — blocks the `/athletes/<id>/` backfill). It skips any
  first name shared by two athlete_ids, so it can never merge two people. Sum
  distance/time/elevation, rank by distance, avg speed in km/h.

**activities.ndjson store fields** (My Activities / HealthSync — the exact set projected into the store and emitted to `activities.json`):

```
id, date, name, sport_type, gear_id, distance, moving_time, elapsed_time,
total_elevation_gain, average_speed, max_speed, average_heartrate, max_heartrate,
average_cadence, average_watts, weighted_average_watts, max_watts, kilojoules,
average_temp, suffer_score, elev_high, elev_low
```

`gpx_file` is **not** in the standard Strava store record — it exists only in HealthSync store records and in detail JSONs (`$DETAIL_DIR/<id>.json`). The `activities.json` output merges in weather fields from `weather-cache.json`, gear name from detail JSONs, and `bike_id` from `bike-assignments.json`.

**Render skip + cookie status (My Activities):** `strava-my-activities.sh` skips the whole re-render (`activities.json` + HTML) when `ADDED=0`, the scripts' md5 is unchanged and `bike-assignments.json` is not newer. `scrapeMeta` (`cookieVerifiedAt` / `cookieRefreshNeededBy` = `strava_session_age.txt` + 30 d, shown on `data-quality.html`) is written **only during a render**, so anything that feeds it must be part of the skip signature — otherwise the page shows a stale "Expired" while the scrape works. `strava_session_age.txt` is only touched when the cached CSRF token (25-day TTL) is re-fetched with the cookie, so it is a "last proven valid" stamp, not a real expiry. The stamp is folded into `_scripts_md5` for this reason (the leaderboard does the same via `$_sc_meta` in `_lb_rsig`).

**Club leaderboard (scrape-only):** Strava removed the club activities API, so
`strava-leaderboard.sh` only scrapes `/clubs/{id}/feed` with `STRAVA_SESSION_COOKIE`
(a legacy `STRAVA_SOURCE` is read but ignored, with a warning). Rows are keyed by
activity id (`signature`) and carry the real start date. Each run also **refreshes
stored rows still in the feed** (distance, time, elevation, name, sport — athletes can
edit activities after posting); a feed elevation of 0 never overwrites a stored one
(Runs without an Elev Gain stat get theirs from `run_elev_cache.json`). Older
content-hash-signature rows from the API era are left as-is.

## Bike-service tracker (the one read/WRITE page)

Every other page here is static and read-only. The bike-service page
(`/www/strava/me/bike.html`, §6b of `strava-my-activities.sh`) is the exception:
the browser **saves** data back through a CGI.

- **CGI (§6c):** `strava-my-activities.sh` generates a tiny POSIX-sh CGI to
  `$CGI_DIR/bike-service` (`STRAVA_MY_CGI_DIR`, default `/www/cgi-bin` — uhttpd's
  default `cgi_prefix`). `GET` returns the stored JSON; `POST` validates the body
  with `jq -e` (must be an object with a `bikes` array, ≤1 MB), stamps
  `updatedAt`, and writes `$BIKE_DATA` atomically (`tmp` + `mv`). The CGI is the
  **only writer** of the data file, so the daily cron run that regenerates
  `bike.html` never clobbers user data. Only the data-file path is shell-injected
  into the CGI (a `DATA_FILE="…"` line prepended before a quoted `<<'CGI'` body);
  keep the rest non-expanded.
- **Data store:** `$BIKE_DATA` (`STRAVA_MY_BIKE_DATA`, default
  `$STATE_DIR/bike-service.json`) — must stay on persistent storage like the rest
  of the state.
- **Mileage** is computed **client-side** from `activities.json`: cumulative
  distance of `sport_type=="Ride"` activities up to a date, optionally filtered to
  a bike's mapped Strava `gear_id`. This required adding `gear_id` to the store
  projection (§3) and to the emitted `activities.json` (§4), plus a `gears` map
  (`gear_id → {name}`) built from the detail files' `.gear` object for labelling.
- **No auth.** Open-on-LAN trust model; the CGI accepts any valid-JSON write from
  the LAN. Fine for a private home router only.
- **First-time serving:** uhttpd serves `/www/cgi-bin` as CGI by default;
  `install.sh` sets `uhttpd.main.cgi_prefix=/cgi-bin` idempotently. A bare
  `scp + run` deploy works once that prefix is set.

## Token handling

The scripts hold a long-lived **refresh token in the config** and manage access
tokens themselves: the last token response is cached in `$STATE_DIR/token.json`,
the cached access token is reused until it's within `STRAVA_TOKEN_REFRESH_MARGIN`
of expiry, then refreshed. Strava may rotate the refresh token on refresh, so the
script persists whatever it returns and prefers that next run.

## Editing notes

- The HTML dashboards are **single quoted heredocs** (`<<'HTML'`) at the bottom
  of each script — nothing in them is shell-expanded; all runtime data flows
  through `activities.json`, which each page fetches and filters in the browser.
  Keep the heredoc quoted; don't introduce `$`-expansion into it.
- When changing config knobs for the club leaderboard, update **all three**: the
  default in [strava-leaderboard.sh](strava-leaderboard.sh) (`${VAR:-default}`),
  [config.example](config.example), and the README docs. Same for
  `strava-my-activities.sh` / `config-my.example`.
- `install.sh` must stay **idempotent**: overwrite both binaries, leave existing
  configs untouched, replace (not append) both cron lines.
- The README documents real user-facing behavior — update it whenever you
  change defaults, paths, cron times, deps, or the run output.
- The **GitHub wiki** (`https://github.com/raczeja/StatsServiceBook/wiki`) holds
  detailed documentation split across pages: Features, Installation, data-source
  setup guides, Running Locally, Email Notifications, Upgrading, Switching Data
  Sources, and Operations. Wiki source files live locally at `../StatsServiceBook.wiki/*.md`
  (sibling directory, its own git repo — commit and push changes there separately). Update the relevant
  wiki page whenever you add a feature, change behaviour, add a config option, or
  change a file path. The pages that most commonly need updating are:
  - `../StatsServiceBook.wiki/Features.md` — add/update any new feature description
  - `../StatsServiceBook.wiki/Installation.md` — new config keys, path variables, install steps
  - `../StatsServiceBook.wiki/Data-Source-*.md` — changes to a specific data source
  - `../StatsServiceBook.wiki/Operations.md` — new file paths or URLs

## After every change (Claude checklist)

When you finish implementing a new feature or behaviour change, always do the following before considering the task done:

1. **Update `Dockerfile` (and only `Dockerfile`) when scripts change.** The test image (`test/Containerfile`) is built on top of the production image — it inherits all scripts automatically. So there is only **one** place to maintain the script list:
   - **[Dockerfile](Dockerfile)** — add/remove the `COPY` line and the matching entry in the `chmod 0644` or `chmod 0755` block.
   - If the file is also needed in the web root at test time, add/remove it in [test/run.sh](test/run.sh).
   - Add/remove the script path from the `script-syntax-check` loop in [test/shell-tests.sh](test/shell-tests.sh) (paths are `/usr/bin/` — the prod install paths).
   - `test/Containerfile` only needs changes when **test-data files** (under `test/`) are added or removed.

   **Why this matters:** `shell-tests.sh`'s `script-syntax-check` suite runs `sh -n` on every script at its `/usr/bin/` path. If a script is missing from `Dockerfile`, it won't be in the image and the test will fail with "not found in container", surfacing the omission before it reaches the router.

2. **Run the functional test suite** to catch regressions — and run it yourself, do not just hand the command back to the user:

   ```bash
   docker build -t stravame-prod . && \
   docker build -f test/Containerfile --build-arg BASE=stravame-prod -t stravame-test . && \
   docker rm -f stravame-tests 2>/dev/null; docker run -d --name stravame-tests -p 8080:8080 stravame-test && \
   until curl -sf http://localhost:8080/strava/me/index.html > /dev/null 2>&1; do sleep 1; done && \
   cp /home/raczeja/projects/OS/StatsServiceBook/test/*.spec.mjs /home/raczeja/projects/OS/StatsServiceBook/test/test-urls.mjs /home/raczeja/projects/OS/StatsServiceBook/test/playwright.config.mjs /tmp/strava-test-run/ && \
   cd /tmp/strava-test-run && TEST_PORT=8080 TEST_HOST=localhost npx playwright test; \
   docker stop stravame-tests && docker rm stravame-tests
   ```

   (First time: `mkdir -p /tmp/strava-test-run && cd /tmp/strava-test-run && npm init -y && npm install --save @playwright/test && npx playwright install chromium`.)
   If any test fails, fix the regression before proceeding. Do not skip this step. Do not ask the user to run tests for you.

3. **Consider whether new tests are needed.** Don't silently assume existing tests are sufficient — the suite only proves what it asserts.
   - **Shell logic changes** (parsing, calculations, POSIX functions, skip guards, store merging): propose a new suite in `test/shell-tests.sh`. Shell tests are self-contained, run without credentials, and are the right tool for any logic that lives in `.sh` files.
   - **UI/HTML changes** (new feature, filter, chart, button, sorting, CGI endpoint): propose a new suite or assertions in `test/functional-tests.mjs`.

4. **Propose README and wiki updates.** After any feature addition or behaviour change, tell the user exactly which sections of `README.md` and which wiki page(s) (`../StatsServiceBook.wiki/*.md`) need updating, and offer to write the changes. The most commonly affected pages are listed in "Editing notes" above. Never silently skip docs.

5. **Propose a deploy command.** Once tests pass and docs are updated, offer the user the exact `scp`/`ssh` command(s) to push the changed file(s) to the router (use the per-script patterns in the "Deploy" section above). Do not run the deploy yourself without explicit user confirmation — deploying to the router is an irreversible action on shared infrastructure.

6. **Update service/install instructions if necessary.** If the change adds, renames, or removes a script or helper file; changes a default path or config key; adds a new cron entry; or changes how the service is installed or started, propose updates to:
   - `install.sh` — keep it idempotent and complete so a full reinstall still works
   - The "Deploy" section in this file — add/update the per-script `scp`/`ssh` pattern
   - `config.example` / `config-my.example` / `config-healthsync.example` — add/remove/document any new config keys
     Do not leave `install.sh` out of sync with the deployed scripts.

7. **Update `/etc/sysupgrade.conf` if new installed files are added.** Whenever a change adds a new script to `/usr/bin/`, a new state directory, or a new config file to `/etc/`, tell the user to add the path to `/etc/sysupgrade.conf` on the router so it survives firmware upgrades. The complete canonical list is documented in the "After a router sysupgrade" section above — keep it in sync. CGI scripts (`/www/cgi-bin/`) are the only exception: they are regenerated on first run and do not need to be listed. Always explicitly remind the user to update `sysupgrade.conf` when this applies.
