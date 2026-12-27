export const PORT =
  process.env.TEST_PORT || process.env.STRAVA_TEST_PORT || "8080";
export const HOST = process.env.TEST_HOST || "localhost";
export const BASE = `http://${HOST}:${PORT}/strava/me`;
export const CGI = `http://${HOST}:${PORT}/cgi-bin`;
export const URLS = {
  club: `http://${HOST}:${PORT}/strava/index.html`,
  clubMonthly: `http://${HOST}:${PORT}/strava/monthly.html`,
  dash: `${BASE}/index.html`,
  stats: `${BASE}/stats.html`,
  year: `${BASE}/year.html`,
  heatmap: `${BASE}/heatmap.html`,
  dataQuality: `${BASE}/data-quality.html`,
  activity: `${BASE}/activity.html?id=18784255013`,
  activityHealthsyncRun: `${BASE}/activity.html?id=2026-06-22-15-07-running`,
  activityHealthsyncCycling: `${BASE}/activity.html?id=2026-06-22-10-30-cycling`,
  activityMagene: `${BASE}/activity.html?id=magene-2026-07-12-50671559`,
  activityMultiClimb: `${BASE}/activity.html?id=multiclimb-2026-08-01`,
  activityWalk: `${BASE}/activity.html?id=3`,
  bike: `${BASE}/bike.html`,
  settings: `${BASE}/settings.html`,
};
