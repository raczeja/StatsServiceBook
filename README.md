# StravaStats for OpenWrt

[![CI](https://github.com/raczeja/StatsServiceBook/actions/workflows/ci.yml/badge.svg)](https://github.com/raczeja/StatsServiceBook/actions/workflows/ci.yml)
[![Tests](https://img.shields.io/endpoint?url=https://gist.githubusercontent.com/raczeja/6941c42a1229a771c51380029a6fd797/raw/tests.json)](https://github.com/raczeja/StatsServiceBook/actions/workflows/ci.yml)
[![JS coverage](https://img.shields.io/endpoint?url=https%3A%2F%2Fraczeja.github.io%2FStatsServiceBook%2Fcoverage%2Fbadge.json)](https://raczeja.github.io/StatsServiceBook/coverage/)
[![Docker Hub](https://img.shields.io/docker/pulls/jraczek/statsservicebook)](https://hub.docker.com/r/jraczek/statsservicebook)
[![Test stats](https://img.shields.io/badge/test%20stats-30%20days-blue)](https://raczeja.github.io/StatsServiceBook/stats/)
[![Ask DeepWiki](https://img.shields.io/badge/Ask-DeepWiki-blue)](https://deepwiki.com/raczeja/StatsServiceBook)

A router-native activity stats and bike service tracker for OpenWrt. A single POSIX shell script driven by cron uses `curl` and `jq` to fetch activity data, then writes static HTML and JSON into uhttpd's web root — no extra daemon, almost no RAM. Three data sources are supported; the router's built-in web server serves everything. Can also run locally via Docker or Windows WSL.

## Data sources

| Source                        | Config file                                                  | When to use                                                                                                                                                                               |
| ----------------------------- | ------------------------------------------------------------ | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Strava API** (OAuth)        | `/etc/strava-my-activities.conf`                             | You have a Strava API subscription. See [Data-Source-Strava-API](https://github.com/raczeja/StatsServiceBook/wiki/Data-Source-Strava-API)                                                 |
| **Strava scrape mode**        | `/etc/strava-my-activities.conf` (`STRAVA_MY_SOURCE=scrape`) | No subscription — uses the browser session cookie. See [Data-Source-Scrape-Mode](https://github.com/raczeja/StatsServiceBook/wiki/Data-Source-Scrape-Mode)                                |
| **HealthSync / Google Drive** | `/etc/healthsync-activities.conf`                            | Fully Strava-API-free — [healthsync.app](https://healthsync.app/) exports to Drive. See [Data-Source-HealthSync](https://github.com/raczeja/StatsServiceBook/wiki/Data-Source-HealthSync) |

## Pages

| Page                  | URL                            | What it shows                                                                                                |
| --------------------- | ------------------------------ | ------------------------------------------------------------------------------------------------------------ |
| **Club leaderboard**  | `/strava/`                     | Monthly/yearly distance ranking for your Strava club, filterable by year and month                           |
| **Club year summary** | `/strava/monthly.html`         | For the selected year: top-five podium-points standings with per-club bar graphics, top five by km, a per-club **Year in review**, then the monthly top-three table |
| **My Activities**     | `/strava/me/`                  | Sortable activity table with year/month/sport filters, bests strip, and monthly bar charts                   |
| **Activity detail**   | `/strava/me/activity.html`     | Stat cards, interactive route map (Leaflet + OSM), GPX download when a local track is available, per-km splits, elevation, HR, cadence, temperature charts, gradient-distribution donut |
| **Personal stats**    | `/strava/me/stats.html`        | Aggregate KPIs, personal records, Top 10 leaderboard per metric, year-over-year heatmap, sport breakdown     |
| **Year in review**    | `/strava/me/year.html`         | One year at a glance: totals vs the previous year, activity calendar, cumulative chart with goal line, highlights, milestones, weather, km per bike |
| **Activity heatmap**  | `/strava/me/heatmap.html`      | Full-viewport Leaflet heat overlay of all GPS routes; period + sport-type filter                             |
| **Data completeness** | `/strava/me/data-quality.html` | Missing GPS/HR/detail audit, excluded implausible activities, per-source sync health, Sync now buttons, email status + manual send, cookie management |
| **Settings**          | `/strava/me/settings.html`     | Edit all three config files from the browser (secrets masked but editable); generated from the shipped config templates, so new options appear automatically; hide sources you don't use; optional setting groups are collapsed until needed |
| **Bike service**      | `/strava/me/bike.html`         | Maintenance log per bike with a cross-bike queue of overdue and upcoming services, auto-mileage, and cost tracking |

## Features

**My Activities dashboard**

- Sortable table: distance, time, elevation, avg/max speed, VAM, avg HR, avg power, work (kJ)
- Year/month/sport-type filters; period "bests" strip (longest, most climbing, fastest, best VAM, most work); "Longest climb" tile shows "—" when no GPX data is available for the filtered set
- **Max speed fallback** — activities with no recorded max speed (e.g. scrape mode) get one computed from the GPX track during render (6 s smoothing, cached in `max-speeds.json`, up to `STRAVA_CLIMB_BATCH` activities per run), so the dashboard column matches the detail page
- **Implausible activity guard** — activities above sport-specific average-speed limits are excluded from personal pages, stats, charts, and totals, but listed on Data Completeness with the measured speed and reason. Limits: Swim 4 m/s; Run/Walk/Hike 15 m/s; Ride 45 m/s; other sports 100 m/s. The source activity is not modified.
- Monthly bar charts for distance, time, and elevation — all client-side from a single JSON file

**Data completeness**

- Audits activities for missing GPS, heart-rate metrics, and detail records; GPS is shown as unknown when details are unavailable.
- Lists excluded activities that exceed the implausible average-speed guard and reports their count; correcting the source record allows it to be included again once the local record is refreshed.
- The issue list can be filtered by GPS, heart rate, and details; heart-rate-only issues are hidden by default and can be enabled.
- Shows the latest Strava, HealthSync, and club leaderboard run. Failed, disabled, unreported, or more-than-48-hour-old imports are flagged; HealthSync keepalive checks do not count as activity imports.
- **Sync now** — each source card has a "↻ Sync now" button that triggers the corresponding script via `/cgi-bin/trigger-sync`; a "↻ Sync all" button triggers all sources at once. The button polls the status file and shows a live log while the run is in progress. Run IDs let the page detect completed runs even when the attempt timestamp does not change. The log follows new output unless you scroll up, in which case your reading position is preserved.
- **Email status & send** — an "Email" section is always visible. The **"Send email now"** form appears first, followed by status cards when their status files are present. On desktop, drag the heading handles to reorder these cards; the order is saved in browser `localStorage`, and **Reset order** restores the default. The form lets you trigger Monthly / Weekly / Yearly emails on demand. Optionally enter an override recipient address (leave blank to use configured recipients), then click Send — the request POSTs to `/cgi-bin/send-email`.
- The January Year in Review email is built **per club**: each club gets its own block with year totals, top five athletes by distance and single-activity highlights, then a **Year in Review** (km as % of Earth's circumference and elevation as multiples of Everest, km-per-month bars with the best month highlighted, month champions, top five climbers by total elevation, the five biggest single-activity climbs (one per athlete), club/athlete milestones; highlights also show the date), followed by that club's annual podium-points Top 5 for the previous calendar year (1st = 3, 2nd = 2, 3rd = 1). The podium block shows the club's first available month when that year has fewer than 12 months of activity data.
- **Cookie management** — when scrape mode is active, a "Session cookie" section shows the current `_strava4_session` validity (green / amber / red). An inline form lets you paste a fresh cookie value; saving calls `/cgi-bin/update-cookie` which writes it to both My Activities and leaderboard configs and clears the session cache. Previously the banner appeared on the dashboard and leaderboard pages; it now lives only on this page.
- Activity import status is recorded in `strava-sync-status.json` and `healthsync-sync-status.json`; leaderboard status is in `/strava/leaderboard-sync-status.json`; email status in `email-{monthly,weekly,yearly}-status.json`.

**Activity detail**

- Interactive route map (Leaflet + OpenStreetMap), per-km splits bar chart, elevation profile, HR chart, cadence chart
- A **Download GPX** button is shown when the activity has a locally stored GPX track.
- **Cooperative map gestures on touch devices** — a one-finger swipe scrolls the page as normal (instead of being swallowed by the map) and shows a brief "Use two fingers to move the map" hint; two fingers pan and zoom the map. This keeps the page scrollable past the full-viewport map in landscape.
- **Temperature chart** (GPX activities with device temperature — `<gpxtpx:atemp>`/`<temp>`) — plotted on the same distance x-axis as the other charts, with a Min / Avg / Max summary. The first 5 km are shown at the average temperature calculated from readings after 5 km, avoiding storage-temperature readings; rides of 5 km or less keep all readings.
- **Heart-rate zones** — six descriptive zones by % of HRmax: Relaxed (<50%), Healthy (50–60%), Fat Burn (60–70%), Aerobic (70–80%), Strength Training (80–90%), Red-line (≥90%), with time and share spent in each. HRmax is `220 − age` when `BIRTH_YEAR` is configured, else the activity's peak recorded HR.
- **Maximum average heart rate** curve (GPX activities with recorded HR samples) — the best average HR sustained over each window length (5 s … 180 min), plotted on its own log-scaled duration axis
- Stat cards: pace/speed, VAM, normalized power + variability index, work, calories, relative effort, gear; Walk/Run/Hike activities show **actual device step count** when available (scrape mode), otherwise an estimate (cadence × 2 × moving time)
- The activity detail page shows Strava's official Relative Effort from the activity summary when it is missing from the cached detail file.
- Activities with heart-rate data also show a separately labelled estimated HR effort. It weights time in zones (<60%, 60–80%, 80–90%, 90–100%, >100% of HRmax) by 1–5, then divides by 7. Recorded HR samples or split averages are used when available; otherwise average HR is used for the full moving time. If the feed and detail file lack average/max HR but a GPX track has pulse samples, the sync calculates and caches an estimate from those samples per activity; adding or changing one activity does not discard other activities' cached summaries. This is an approximation, not Strava's official score.
- The Stats page keeps the raw Strava `suffer_score` and estimated HR effort separate in its personal records and Top 10 selector. Estimated effort is calculated independently for every activity with HR data, including activities that also have an official Strava score.
- **Climb detection** — finds every qualifying continuous climb on the route and marks each one on the map (blue segment); the climb card and a dedicated **Climbing analysis** chart open on the longest climb and share ‹ › arrows to flip between climbs. The analysis chart is a per-climb elevation profile with its x-axis running 0 → the climb's own distance (km), coloured by gradient band (HC >12%, Cat1 9–12%, Cat2 6–9%, Cat3 3–6%, Cat4 0–3%), plus avg/max gradient, climb distance, accumulated climb and route-position tiles. The **currently-selected** climb is also redrawn on the map in those same gradient colours (over a dark casing for legibility), in step with the switcher, while the other climbs stay plain blue. The map opens zoomed to the shown climb (use the "Full route" button to zoom back out to the whole ride). Sport-aware grade and gain thresholds are configurable via `STRAVA_MY_CLIMB_MIN_GAIN_*`, `STRAVA_MY_CLIMB_MIN_GRADE_*`, `STRAVA_MY_CLIMB_MIN_DISTANCE`, and `STRAVA_MY_CLIMB_DESCENT_RESET` in the config
- **Gradient distribution** — a donut chart breaking the **whole activity's** distance down by gradient band (HC >12%, Cat1 9–12%, Cat2 6–9%, Cat3 3–6%, Cat4 0–3%, and flat/descending "Other"), using the same colours as the climbing-analysis chart. Built from the full GPX track (elevation smoothed into ~100 m blocks) or, for Strava-API activities, from the per-km splits. On desktop it sits next to the climbing analysis; on mobile it drops to its own row
- Weather: temperature, feels-like, wind speed + direction, WMO code icon, precipitation — from [Open-Meteo](https://open-meteo.com/) per activity date + GPS location. Open-Meteo is preferred for activity temperature and weather details; device temperature is the fallback. The per-distance temperature graph still uses device samples when available. Activities whose GPS coordinates become available after detail backfill are retried automatically.

**Club leaderboard**

- Month/year filter, multiple clubs (`STRAVA_CLUB_IDS`), ranked by distance with avg speed
- **Club year summary page** — `/strava/monthly.html` has one year selector for the whole page. It opens on the latest year with data; in January it opens on the previous year, because the new year has no completed month yet. It shows the top five per-club podium standings with stacked points graphics, the top five athletes by km, and a monthly table with one top-three-by-distance column per club. Podium scoring is 3 points for 1st, 2 for 2nd, and 1 for 3rd; only completed months count. The table includes the running month and leaves out future months. Clubs whose data starts during the year show their first available month and coverage count.
- **Year in review (Club year summary page)** — below the podium standings and the top five by km, `/strava/monthly.html` shows one card per club for the year chosen at the top of the page. Each card has: total km as a share of Earth's circumference (40 075 km) and total elevation as multiples of Mount Everest (8 849 m); a 12-bar inline-SVG chart of km per month with the best month highlighted; **month champions** (who topped distance each month, with win counts); **milestones** (club totals passing 1 000 / 2 500 / 5 000 / 10 000 … km with the date, km to go to the next one, and athletes reaching 1 000 / 2 500 / 5 000 km, or 250 / 500 / 1 000 / 2 000 km in running clubs); **consistency** (longest run of consecutive active weeks, Monday to Sunday, plus active weeks in total); **top 5 by moving time** (athletes ranked by their summed moving time for the selected year); **long rides / runs** (how many 50+ / 100+ / 150+ km rides, or 10+ / 21+ / 42+ km runs, each athlete did); **top climbers of the year** (top five athletes by total elevation gained; anyone with virtual rides gets an "including virtual rides (… m)" note); **biggest climbs in one activity** (top five athletes by the most elevation gained in a single activity, with its date, sport and distance); **best month per athlete**; and a **hall of fame** with the longest, fastest and highest-climb single activities and their dates ("fastest" counts rides from 20 km and other activities from 5 km). When the previous year has data, the card also **compares** distance, activities, moving time and athletes with the same calendar period of that year (up to today for the current year; the first day of the club's history is skipped because the initial import stamps older activities with it). The yearly email contains the same sections. Everything is computed in the browser from `activities.json` — no extra files or config.
- Per-club sections: filtered-period tiles, Top 5 year athletes, single-activity highlights (fastest / longest / most elevation), this-year summary, all-time club totals
- Scrape-only (browser session cookie — the Strava club API no longer exists); each daily run also **refreshes stored activities that an athlete edited on Strava** (elevation, distance, title, sport), so corrections show up on the leaderboard
- Missing surnames are recovered from the club leaderboard when available, matched by athlete ID to avoid confusing people with the same first name; ambiguous matches are left unchanged
- **Hide or merge athletes** — `STRAVA_EXCLUDE_ATHLETES="Jan K.,Anna N."` hides people from the rankings and emails; `STRAVA_MERGE_ATHLETES="John D.=Jon D."` joins two spellings of one name (`Canonical=Alias`). For one person with two Strava accounts use the athlete ids from their profile URLs: `id:<main account>=id:<second account>`, e.g. `id:1000001=id:1000002`. Pairs are comma-separated and both kinds can be mixed. Stored activities are not changed, so removing an entry undoes it on the next run
- When `STRAVA_SPORT_TYPE=Ride` is set, VirtualRide activities are included in the ride totals.
- Accumulating store — deduplicated daily, filter back through full history

**Personal stats**

- KPI cards, year overview table, monthly breakdown chart, year-over-year km/month heatmap (while the year is running, YoY compares with the same period of the previous year)
- **Annual Goals** — set a yearly Ride distance target; progress and year-end projection with monthly and weekly targets distributed by the previous year's activity pattern (equal split when no history is available)
- **Personal records** — longest ride, most climbing, fastest avg speed (rides from 20 km, other sports from 5 km), max speed, best VAM, most power, most energy (kJ), most steps (Walk/Hike), best week, best month by km and by count, longest streak — follows the selected year and sport filters; each record links to the activity
- **Top 10 leaderboard** — ranked table of your top 10 activities for a chosen metric (Distance, Moving time, Elevation, Avg speed, Max speed, Power, Work, VAM, Longest climb, Steps); dropdown to switch metric; default is Longest climb; respects sport + year filters; each row links to the activity detail page
- **Month ‹/› navigation** — when a past year is selected, prev/next buttons let you browse month by month without opening the dropdown

**Year in review** (linked from Personal stats)

- Year and sport selectors; opens on the newest year with data, so in early January it shows the year that just ended
- **Year in numbers** — distance, moving time, elevation, activities and active days, each compared with the previous year (the same period while the year is running), plus the share of a trip around the Earth and Everest equivalents
- **Activity calendar** — one square per day, shaded by km; click a day to open its longest activity
- **Distance through the year** — cumulative km against up to three previous years and, for Ride, the annual goal line; also available as a table
- **Highlights and milestones** — longest, fastest and hilliest activity, best week and month, longest streak, and the dates you passed 100, 250, 500, 1000, 2500, 5000 km and so on
- **Weather and bikes** — coldest, hottest and wettest day out, activities on rainy days, and km per bike
- Everything is computed in the browser from `activities.json` — no extra config

**Activity heatmap**

- Full-viewport dark map (Esri World Dark Gray + OSM fallback) showing all GPS activity routes as a heat overlay
- Period filter: Last 3 months (default), Last 30 days, Last 7 days, All time, or individual years
- Sport-type filter: defaults to Ride; dynamically populated from your data; "All sports" option
- Point count and activity count shown in the top bar; fits the map to visible tracks

**Bike service tracker**

- **Bike setup and mileage** — add any number of bikes, assign each to a Strava/HealthSync gear, and optionally enter an odometer starting value. Mileage, riding time, and elevation are calculated from matching rides in `activities.json`; select a date to review historical mileage. Parts can be dragged into a custom order.
- **Part records** — track free-form part names, vendor, model, notes, purchase cost, install date, and install mileage. Name and vendor suggestions are available, and custom entries are remembered.
- **Service schedules and history** — give each part multiple named service types, each with its own kilometre, riding-hour, and/or calendar-time interval. Log dated service work with mileage, notes, and cost. The page shows usage since installation and since the last service, progress toward each interval, and expandable ride/service history.
- **Service work queue** — one urgency-sorted list across bikes; items appear at ≥ 80% of a service interval. The queue is shown when at least one item reaches 90% (the email warning threshold — shown even if email alerts are not enabled) and includes upcoming work on other parts.
- **Part lifecycle** — log a service, replace a part (the old part is archived with its final mileage and lifespan while its successor is fitted), or move an active part to another bike. Moving preserves accumulated usage, service types, records, and costs.
- **Shared parts inventory** — keep quantities of new or previously used spares available to all bikes. Used stock can retain prior distance, service records, and alert settings. Move active or archived parts into stock, install stock on any bike, or move a used spare to a bike's archive; quantities decrease when a spare is installed or used as a replacement. A part's next interval starts from its installation on the destination bike.
- **Bike comparison** — with two or more bikes, the Bike Statistics table compares distance, ride time, elevation, average ride distance, service count, and current part count.
- **Costs and email alerts** — part purchase prices and individual service costs feed the bike's total and per-year cost summary. Set `STRAVA_MY_CURRENCY` to choose the currency (default `PLN`). Enable `STRAVA_MY_BIKE_EMAIL` and opt parts into alerts to receive a warning at ≥ 90% and an alert at ≥ 100% of any configured interval; each tier sends once, with weekly reminders for parts that remain overdue.
- **Persistent, LAN-only writes** — changes are saved through `/cgi-bin/bike-service`, which validates the JSON and atomically replaces the persistent store. This endpoint has no authentication and is intended for a trusted private LAN; the daily cron run does not overwrite bike-service data.

**Data management**

- Historical sync: renamed rides, corrected sport types, deleted activities all reflected automatically
- Strava API activity and athlete IDs prefer Strava's `id_str` values and are kept as strings, avoiding precision loss with 64-bit IDs; older stored numeric IDs remain supported.
- Per-activity detail backfill: fetches full activity JSON (`/activities/{id}`) gradually over nightly runs
- Scrape mode: auto-exports GPX per activity; Walk/Run/Hike detail pages show per-km splits computed from GPX; **health alert emails** sent to `STRAVA_MY_BIKE_EMAIL` on Strava layout changes, cookie expiry, or data-normalization failures (rate-limited to once/day); cookie health (green/amber/red) and cookie update form live on the Data completeness page
- HealthSync + Magene dual-source: watch HR merged with wheel-sensor distance from Magene FIT files

**Section reordering** _(desktop only)_

- Drag any section heading (⠿ handle) to a new position on the Personal stats, Activity detail, Bike service, Club leaderboard, and Data completeness pages
- ↺ Reset order button restores the default section layout
- Order is saved per page in `localStorage` and restored on the next visit
- Not available on touch/mobile devices (handle and reset button are hidden)

**Dark mode**

- Every page (except the always-dark heatmap) has a 🌙/☀️ toggle button in the top-right corner
- Defaults to the OS `prefers-color-scheme` setting; manual choice is remembered in `localStorage` across sessions
- Full CSS variable conversion — SVG charts, bar fills, tooltips, and all UI elements adapt without re-rendering

**Auto-refresh after a sync**

- Every page checks the data files it was drawn from with a lightweight `HEAD` request shortly after loading, every 60 s while visible, and whenever you return to the tab or reopen the installed app. When a sync has rewritten them, the page updates itself and shows a short "Data updated" toast. My Activities, Stats, Year in review, Heatmap and the club pages redraw in place and keep your filters; activity detail, bike service and data quality reload, but never while you are using the page, have a dialog open, or a save or sync is running. Settings is never refreshed automatically
- In the installed app (HTTPS) one detected sync also renews the saved offline copies of all the other pages, and new page versions are picked up after an upgrade

**Offline access** _(requires HTTPS or `localhost`)_

- A service worker (`sw.js`) caches the pages, `activities.json`, bike data and any activity details you have opened, so the club leaderboard, My Activities, opened activity details, stats and the bike page stay readable when the phone is away from your home Wi-Fi
- While the router is unreachable a banner is shown and every control that writes to the router (bike assignment, bike-service edits, ride goals, sync / cookie / email buttons) is disabled; they re-enable automatically when the router is back
- Browsers only allow service workers on secure origins, so open the pages via `https://<router>/strava/me/` (uhttpd with a locally trusted certificate) — plain `http://<ip>` works as before but without offline support. Setup steps: [Operations → Offline access](https://github.com/raczeja/StatsServiceBook/wiki/Operations). With Docker, `http://localhost:PORT` works as is; for other hosts put an HTTPS reverse proxy in front.
- The pages are installable: `offline.js` injects a web manifest (`manifest.webmanifest`, PNG icons 192/512), so browsers offer "Install app" / "Add to Home screen" (same HTTPS requirement); the club leaderboard installs as "Club Leaderboard"
- Map tiles are cached only for areas you have already viewed

**Cron self-healing** (via `strava-cron-guard`)

- Network pre-flight: pings a configurable IP before each run; if unreachable, waits up to `STRAVA_NET_CHECK_WAIT` seconds (default 2 min) for the WAN to come back, then aborts cleanly — no false-positive alerts during a brief reconnect
- Automatic retry: re-runs the script up to `STRAVA_CRON_RETRIES` times (default 2) with `STRAVA_CRON_RETRY_DELAY` seconds (default 5 min) between attempts; alert email is only sent after all retries are exhausted, and the subject line reports the total attempt count

Feature guides: [Features](https://github.com/raczeja/StatsServiceBook/wiki/Features) · [My Activities dashboard](https://github.com/raczeja/StatsServiceBook/wiki/Features-My-Activities-Dashboard) · [Activity detail](https://github.com/raczeja/StatsServiceBook/wiki/Features-Activity-Detail) · [Club leaderboard](https://github.com/raczeja/StatsServiceBook/wiki/Features-Club-Leaderboard) · [Personal stats](https://github.com/raczeja/StatsServiceBook/wiki/Features-Personal-Stats) · [Data completeness](https://github.com/raczeja/StatsServiceBook/wiki/Features-Data-Completeness) · [Bike service](https://github.com/raczeja/StatsServiceBook/wiki/Features-Bike-Service)

## Screenshots

|                                                     Club dashboard                                                     |                                               My Activities dashboard                                                |
| :--------------------------------------------------------------------------------------------------------------------: | :------------------------------------------------------------------------------------------------------------------: |
| ![Club dashboard](https://raw.githubusercontent.com/raczeja/StatsServiceBook/main/test/screenshots/club-dashboard.png) | ![My Activities](https://raw.githubusercontent.com/raczeja/StatsServiceBook/main/test/screenshots/my-activities.png) |

| Club year summary (podium standings + year in review) |
| :---: |
| <img src="https://raw.githubusercontent.com/raczeja/StatsServiceBook/main/test/screenshots/monthly-top3.png" alt="Club year summary" width="450"> |

|                                             Personal stats                                              |                                              Activity detail (map + splits)                                              |                                                Bike service tracker                                                |
| :-----------------------------------------------------------------------------------------------------: | :----------------------------------------------------------------------------------------------------------------------: | :----------------------------------------------------------------------------------------------------------------: |
| ![My Stats](https://raw.githubusercontent.com/raczeja/StatsServiceBook/main/test/screenshots/stats.png) | ![Activity detail](https://raw.githubusercontent.com/raczeja/StatsServiceBook/main/test/screenshots/activity-detail.png) | ![Bike service](https://raw.githubusercontent.com/raczeja/StatsServiceBook/main/test/screenshots/bike-service.png) |

| Bike service queue (light) | Bike service queue (dark) |
| :---: | :---: |
| ![Bike service queue](https://raw.githubusercontent.com/raczeja/StatsServiceBook/main/test/screenshots/bike-service-queue.png) | ![Bike service queue dark](https://raw.githubusercontent.com/raczeja/StatsServiceBook/main/test/screenshots/bike-service-queue-dark.png) |

| Shared parts inventory | Archived parts and service history |
| :---: | :---: |
| ![Shared parts inventory](https://raw.githubusercontent.com/raczeja/StatsServiceBook/main/test/screenshots/bike-shared-inventory.png) | ![Archived parts and service history](https://raw.githubusercontent.com/raczeja/StatsServiceBook/main/test/screenshots/bike-archived-history.png) |

| Bike comparison | Add a part with service intervals |
| :---: | :---: |
| ![Bike comparison statistics](https://raw.githubusercontent.com/raczeja/StatsServiceBook/main/test/screenshots/bike-stats-multi.png) | ![Add part form](https://raw.githubusercontent.com/raczeja/StatsServiceBook/main/test/screenshots/bike-modal-add-part.png) |

The bike tracker also has forms for logging service, replacing or moving a part, and adding stock. See the [bike-service feature guide](https://github.com/raczeja/StatsServiceBook/wiki/Features-Bike-Service) for details.

|                                             Activity heatmap                                             |
| :------------------------------------------------------------------------------------------------------: |
| ![Heatmap](https://raw.githubusercontent.com/raczeja/StatsServiceBook/main/test/screenshots/heatmap.png) |

|                                                      Settings (config editor)                                                      |
| :--------------------------------------------------------------------------------------------------------------------------------: |
| ![Settings](https://raw.githubusercontent.com/raczeja/StatsServiceBook/main/test/screenshots/settings.png) |

Edit all three config files from the browser. Secrets are masked (👁 to reveal, type to replace), unset options show the script's built-in default, and sources you don't use can be hidden.

| Offline: bike service (router unreachable) | Offline: My Activities |
| :---: | :---: |
| ![Bike service offline](https://raw.githubusercontent.com/raczeja/StatsServiceBook/main/test/screenshots/offline-bike-service.png) | ![My Activities offline](https://raw.githubusercontent.com/raczeja/StatsServiceBook/main/test/screenshots/offline-my-activities.png) |

### Dark mode

|                                                      My Activities (dark)                                                      |                                             Personal stats (dark)                                              |
| :----------------------------------------------------------------------------------------------------------------------------: | :------------------------------------------------------------------------------------------------------------: |
| ![My Activities dark](https://raw.githubusercontent.com/raczeja/StatsServiceBook/main/test/screenshots/my-activities-dark.png) | ![Stats dark](https://raw.githubusercontent.com/raczeja/StatsServiceBook/main/test/screenshots/stats-dark.png) |

|                                                       Activity detail (dark)                                                       |                                                     Bike service (dark)                                                      |
| :--------------------------------------------------------------------------------------------------------------------------------: | :--------------------------------------------------------------------------------------------------------------------------: |
| ![Activity detail dark](https://raw.githubusercontent.com/raczeja/StatsServiceBook/main/test/screenshots/activity-detail-dark.png) | ![Bike service dark](https://raw.githubusercontent.com/raczeja/StatsServiceBook/main/test/screenshots/bike-service-dark.png) |

|                                                      Club leaderboard (dark)                                                       |
| :--------------------------------------------------------------------------------------------------------------------------------: |
| ![Club leaderboard dark](https://raw.githubusercontent.com/raczeja/StatsServiceBook/main/test/screenshots/club-dashboard-dark.png) |

> Screenshots are generated from sample data. On each version-tag release, CI refreshes the screenshots from the tagged code and commits the results to the default branch. To refresh them on demand, manually run the CI workflow with **Refresh screenshots** enabled; the selected ref is captured and its screenshots are committed to the default branch. Main page screenshots show the full page; modal and feature-detail screenshots remain focused crops. To capture them locally, run `powershell -File test/make-screenshots.ps1` (Podman required), or run `node test/screenshot.mjs <output-dir>` against a running test container.

## Quick start

**1. Install on the router** (run from the repo root on your PC):

```powershell
ssh root@192.168.1.1 mkdir -p /tmp/strava
scp *.sh config*.example root@192.168.1.1:/tmp/strava/
ssh root@192.168.1.1 sh /tmp/strava/install.sh
```

Copy only these files, not the whole folder (`scp -r .`): the `.git` directory can fill the router's small RAM-backed `/tmp` and leave cut-off scripts behind.

**2. Configure — no file editing needed.** `install.sh` creates the config files and writes the Settings page, so everything (credentials, data source, clubs, paths, email/SMTP, bike defaults) can be set in the browser: open `http://<router-ip>/strava/me/settings.html`, fill in the source(s) you use (untick the ones you don't — e.g. HealthSync — to hide them) and save. Required setup groups start expanded; optional groups are collapsed, and searching opens matching groups. Every option in the config templates appears there automatically. Only the one-time credential *acquisition* happens outside the router (Strava API app / refresh token, browser session cookie, or Google OAuth — see the data-source guides linked above); you paste the results into the page. Editing by hand still works (choose one data source):

```sh
vi /etc/strava-my-activities.conf     # Strava API or scrape mode
# — or —
vi /etc/healthsync-activities.conf    # HealthSync / Google Drive
```

**3. Run once to verify:**

```sh
strava-my-activities      # (or: healthsync-activities)
strava-leaderboard
```

A healthy run ends with `done.`. Any `ERROR:` line means the run aborted — check credentials.

**4. Browse:**

- My Activities: `http://<router-ip>/strava/me/`
- Settings: `http://<router-ip>/strava/me/settings.html`
  - Changing a folder option (`*_WEB_DIR`, `*_STATE_DIR`) does **not** move existing data. After saving, the page shows an **Apply paths** button: it creates the new folders, fixes the `/www/strava` links, adds them to `sysupgrade.conf` (except folders under `/mnt` or `/media`, see [Before an OpenWrt upgrade](#before-an-openwrt-upgrade)) and (optionally) copies the old data into an empty new folder (the old folder is never deleted) and runs a sync. Same helper: `strava-apply-paths` (run with no arguments to just reconcile links).
- Data completeness: `http://<router-ip>/strava/me/data-quality.html`
- Club leaderboard: `http://<router-ip>/strava/`

**Optional Android HTTPS:** the OpenWrt installer installs `openssl-util` and creates a private CA plus a server certificate for `192.168.1.1`. On the Settings page, download `ca.crt` and follow the displayed uhttpd commands if you want to enable HTTPS; the installer does not change the active certificate. Applying those commands also changes LuCI's certificate. The certificate directory `/etc/ssl/statsservicebook` is added to `/etc/sysupgrade.conf` so its certificates and private keys survive sysupgrade; protect any exported sysupgrade backup because it contains those keys. Install the CA certificate on Android only on devices you control. The server certificate is valid for 365 days and is not renewed in the background: re-run `install.sh` when fewer than 30 days are left (or after it has expired) to reissue it from the same CA, so Android devices need no change; uhttpd is restarted if it uses that certificate. If certificate setup fails, the installer prints a warning and continues without it.

**5. Cron is already installed** (23:50 leaderboard, 23:55 my-activities, Warsaw time). Check with `crontab -l`. Re-running `install.sh` keeps the times you changed and leaves jobs you commented out turned off; to set a time explicitly, pass it in the environment, e.g. `CRON_TIME='50 7,19 * * *' sh /tmp/strava/install.sh`.

For full install options, path variables, and post-install verification see [Installation](https://github.com/raczeja/StatsServiceBook/wiki/Installation).

## Before an OpenWrt upgrade

`install.sh` lists the scripts and configs in `/etc/sysupgrade.conf` and adds a boot hook that reinstalls the scripts if an upgrade removed them.

**Keep USB-disk folders out of `/etc/sysupgrade.conf`.** Data on an external disk survives an upgrade anyway, but listing it packs everything (GPX files can be hundreds of MB) into the settings archive, which has to fit in the router's flash. If it does not, the router can lose its whole configuration. Current versions of `install.sh` and `strava-apply-paths` skip `/mnt/...` and `/media/...` and remove such entries added by older versions. To check by hand (it should print nothing):

```sh
sysupgrade -l | grep -E '^/(mnt|media)/'
```

**Optional: back up and restore the whole router.** [router-restore/](router-restore/README.md) keeps verified daily backups of the router settings on a USB disk:

| Command | What it does |
| --- | --- |
| `pre-sysupgrade` | Makes a fresh backup, checks archive size, free space and packages, then ends with `OK` or `STOP` |
| `router-check` | After an upgrade, checks disks, Samba, MiniDLNA, nlbwmon, cron and the Strava pages |
| `restore.sh` | Shows what it would restore; `--apply` does it and asks before touching network, Wi-Fi or firewall |

It is written for one specific setup: disk UUIDs, mount points and share names are set in `lib.sh`, `check.sh`, `restore.sh` and `setup.sh`, so adjust them before using it elsewhere. Its messages are in Polish. The backups contain passwords and cookies, so never commit them.

More: [Upgrading](https://github.com/raczeja/StatsServiceBook/wiki/Upgrading).

## Docker Hub

The easiest way to run StatsServiceBook on any machine (Linux, Mac, Windows, Raspberry Pi). There is no config file to create: you start the container, then type your credentials into a web page.

**Step 1 — Start it** (one command):

```sh
docker run -d --name statsservicebook -p 8080:80 -v statsservicebook_data:/data -e TZ=Europe/Warsaw -e RUN_ON_START=1 jraczek/statsservicebook:latest && echo "Started. Open http://localhost:8080/strava/me/settings.html"
```

When it finishes, the command prints the Settings URL to open. `http://localhost:8080/` redirects to the dashboard. 8080 is used because on Windows something else (IIS/http.sys) often answers on port 80 with a 404; if you want port 80, use `-p 80:80` and drop `:8080` from the URLs. If 8080 is also busy ("address already in use"), pick any free port, e.g. `-p 8081:80`.

Prefer compose? `docker compose up -d && echo "Started. Open http://localhost:8080/strava/me/settings.html"` does the same. Podman (rootless) uses the same `-p 8080:80` with the image `docker.io/jraczek/statsservicebook:latest`.

**Step 2 — Enter your credentials.** Open <http://localhost:8080/strava/me/settings.html> (on another machine use its IP instead of `localhost`). Fill in the one data source you use (Strava API, Strava scrape cookie, or HealthSync), then click save. Settings are kept in the `/data` volume, so they survive restarts and upgrades. Leave the folder options as they are.

**Step 3 — Sync and view.** Open <http://localhost:8080/strava/me/data-quality.html> and click **Sync all** (or **Sync now** next to one source) to load your data. Otherwise it happens nightly. Then open <http://localhost:8080/strava/me/>. (Terminal alternative: `docker exec statsservicebook ssb-run my`.)

Sources you don't fill in are simply skipped. That's all you need — no config file to create or mount.

Supported architectures: `amd64`, `arm64`, `arm/v7` (Raspberry Pi).
Full setup, config options, and docker-compose reference: [Docker](https://github.com/raczeja/StatsServiceBook/wiki/Docker).

## Running locally (Docker / WSL)

Quick preview with sample data — no credentials needed:

```sh
podman build -f test/Containerfile -t stravame-test .
podman run --rm -p 8080:8080 stravame-test
# Open http://localhost:8080/strava/me/
```

Run functional tests:

```powershell
powershell -ExecutionPolicy Bypass -File .\test\run-tests.ps1
```

The runner executes read-only/mocked Playwright specs in parallel (3 workers by
default), then runs specs that share writable CGI state with one worker. Adjust
parallelism with `-ParallelWorkers`; use `-Spec <file>` to run one spec.

The CI workflow publishes the latest browser-side JavaScript coverage report at [GitHub Pages](https://raczeja.github.io/StatsServiceBook/coverage/), alongside the [test reports](https://raczeja.github.io/StatsServiceBook/), the [30-day detailed test statistics](https://raczeja.github.io/StatsServiceBook/stats/), and [format-extensible normalized test statistics](https://raczeja.github.io/StatsServiceBook/reusable-stats/). CI uses the reusable [test statistics action](https://github.com/raczeja/test-stats-gh-pages-action), which accepts JUnit XML and Playwright JSON and links its GitHub Actions summary to the normalized statistics dashboard, and the generic [test report publisher](https://github.com/raczeja/test-report-gh-pages-action), which stages static HTML reports and can accommodate generated Allure reports. The coverage report measures first-party JavaScript statements executed while the Playwright functional tests run, including their clicks, filters, and other interactions. Repeated visits to the same page are merged so a statement is counted once and considered covered if any test executes it. This is statement coverage, not a measure of feature correctness; it excludes shell scripts and third-party libraries.

Full instructions for running with real credentials, HealthSync, or Windows WSL: [Running-Locally](https://github.com/raczeja/StatsServiceBook/wiki/Running-Locally).

## Requirements

- OpenWrt 21.02+ on the router, SSH access as `root`
- Free space for `curl`, `jq`, `ca-bundle` (~1–2 MB); use [extroot](https://openwrt.org/docs/guide-user/additional-software/extroot_configuration) on tight 128 MB flash
- A Strava account that is a member of the club you want to rank (for club leaderboard)
- Node.js ≥ 18 and PowerShell Core (`pwsh`) for running the test suite locally

## Documentation

| Wiki page                                                                                           | Contents                                                                                            |
| --------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------- |
| [Home](https://github.com/raczeja/StatsServiceBook/wiki)                                            | Index of all wiki pages                                                                             |
| [Features](https://github.com/raczeja/StatsServiceBook/wiki/Features)                               | Detailed description of every feature across all five pages                                         |
| [Installation](https://github.com/raczeja/StatsServiceBook/wiki/Installation)                       | Full install guide, path variables, scheduling, verification                                        |
| [Data-Source-Strava-API](https://github.com/raczeja/StatsServiceBook/wiki/Data-Source-Strava-API)   | Create Strava app, one-time OAuth, token handling                                                   |
| [Data-Source-Scrape-Mode](https://github.com/raczeja/StatsServiceBook/wiki/Data-Source-Scrape-Mode) | My Activities scrape mode, Club leaderboard scrape mode, session cookie                             |
| [Data-Source-HealthSync](https://github.com/raczeja/StatsServiceBook/wiki/Data-Source-HealthSync)   | Google Drive OAuth, HealthSync setup, Magene FIT, dual-source detection                             |
| [Docker](https://github.com/raczeja/StatsServiceBook/wiki/Docker)                                   | Docker Hub quick start, config templates, docker-compose, publishing                                |
| [Running-Locally](https://github.com/raczeja/StatsServiceBook/wiki/Running-Locally)                 | Docker preview, real-data Docker, WSL, HealthSync local test                                        |
| [Email-Notifications](https://github.com/raczeja/StatsServiceBook/wiki/Email-Notifications)         | Bike service alerts, monthly/weekly/yearly leaderboard email, cron error alerts, Gmail App Password |
| [Upgrading](https://github.com/raczeja/StatsServiceBook/wiki/Upgrading)                             | Binary-only scp deploy, full reinstall, surviving sysupgrade                                        |
| [Switching-Data-Sources](https://github.com/raczeja/StatsServiceBook/wiki/Switching-Data-Sources)   | API → scrape mode, Strava → HealthSync migration steps                                              |
| [Operations](https://github.com/raczeja/StatsServiceBook/wiki/Operations)                           | Full file/URL reference, limitations, rate limits                                                   |
