import { test, expect } from "./coverage-fixture.mjs";
import { URLS } from "./test-urls.mjs";

// Every request the page makes is mocked and the clock is fixed, so the numbers
// below do not depend on the shared sample data or on the day the tests run.

const act = (id, date, km, extra = {}) => ({
  id,
  date,
  name: `Act ${id}`,
  sport_type: "Ride",
  distance: km * 1000,
  moving_time: km * 144, // 25 km/h
  total_elevation_gain: km * 10,
  ...extra,
});

const ACTIVITIES = [
  // 2025: 100 km up to 15 June, 300 km more afterwards
  act("p1", "2025-02-01", 60),
  act("p2", "2025-06-15", 40),
  act("p3", "2025-06-16", 300),
  // 2026
  act("a1", "2026-01-01", 30, { average_temp: -4, precipitation: 0, gear_id: "g1" }),
  act("a2", "2026-01-02", 80, { average_temp: 2, precipitation: 6.5, gear_id: "g1", moving_time: 9600 }),
  act("a3", "2026-01-03", 20, { average_temp: 3, precipitation: 0.4 }),
  act("a4", "2026-06-10", 130, { average_temp: 31, precipitation: null, total_elevation_gain: 8849 - 1300 }),
  act("a5", "2026-06-10", 5, { average_temp: 30 }),
  act("r1", "2026-03-01", 6, { sport_type: "Run", moving_time: 1800 }),
  act("r2", "2026-03-05", 3, { sport_type: "Run", moving_time: 600 }),
];

async function open(page, { now = "2026-06-15T12:00:00", activities = ACTIVITIES, goals = { 2026: 1000 } } = {}) {
  await page.clock.setFixedTime(new Date(now));
  await page.route("**/me/activities.json", (r) =>
    r.fulfill({ json: { gears: { g1: { name: "Gear One" } }, activities } }),
  );
  await page.route("**/cgi-bin/ride-goals", (r) => r.fulfill({ json: { goals } }));
  await page.route("**/cgi-bin/bike-assign", (r) => r.fulfill({ json: { a4: "Gravel" } }));
  await page.route("**/cgi-bin/bike-service", (r) =>
    r.fulfill({
      json: {
        bikes: [
          { name: "Road", gearId: "g1" },
          { name: "Gravel", gearId: "g2" },
          { name: "Spare", isDefault: true },
        ],
      },
    }),
  );
  await page.goto(URLS.year);
  await expect(page.locator("#meta")).not.toContainText("Loading");
}
const card = (page, box, label) =>
  page.locator(`${box} > div`).filter({ has: page.getByText(label, { exact: true }) });

test.describe("year-review", () => {
  test("no-js-errors-with-real-sample-data", async ({ page }) => {
    const errors = [];
    page.on("pageerror", (e) => errors.push(e.message));
    await page.goto(URLS.year, { waitUntil: "networkidle" });
    await expect(page.locator("#kpis .kpi")).toHaveCount(5);
    await page.selectOption("#sportSel", "All");
    await page.selectOption("#yearSel", "2025");
    await expect(page.locator("#meta")).toContainText("2025 · all sports");
    expect(errors).toEqual([]);
  });

  test("stats-page-links-here", async ({ page }) => {
    await page.goto(URLS.stats);
    await expect(page.locator('.nav a[href="year.html"]')).toBeVisible();
  });

  test("running-year-compares-with-same-period", async ({ page }) => {
    await open(page);
    const dist = card(page, "#kpis", "Distance");
    await expect(dist.locator(".v")).toHaveText("265.0 km");
    await expect(dist).toContainText("▲ +165%"); // vs 100 km, not 400 km
    await expect(dist).toContainText("2025: 100.0 km");
    await expect(page.locator("#cmpNote")).toContainText("same period of 2025 (to 15 Jun)");
    await expect(card(page, "#kpis", "Active days")).toContainText("of 166 days");
    await expect(page.locator("#fun")).toContainText("Mount Everest");
  });

  test("finished-year-compares-with-full-year", async ({ page }) => {
    await open(page, { now: "2027-01-01T09:00:00" });
    // No 2027 activity yet: opens on the year that just ended.
    await expect(page.locator("#yearSel")).toHaveValue("2026");
    await expect(card(page, "#kpis", "Distance")).toContainText("2025: 400.0 km");
    await expect(page.locator("#cmpNote")).toHaveText("— compared with 2025");
    await expect(page.locator("#nextMile")).toBeEmpty();
  });

  test("first-year-has-no-comparison", async ({ page }) => {
    await open(page);
    await page.selectOption("#yearSel", "2025");
    await expect(page.locator("#cmpNote")).toContainText("no 2024 data");
    await expect(page.locator("#kpis")).not.toContainText("2024:");
  });

  test("calendar-has-every-day-and-links-to-longest", async ({ page }) => {
    await open(page);
    await expect(page.locator("#cal rect")).toHaveCount(365);
    await expect(page.locator("#cal a")).toHaveCount(4);
    const day = page.locator('#cal a:has(rect[data-date="2026-06-10"])');
    await expect(day).toHaveAttribute("href", "activity.html?id=a4");
    await expect(day.locator("rect")).toHaveAttribute("data-level", "4");
    await expect(page.locator('#cal rect[data-date="2026-01-04"]')).toHaveAttribute("data-level", "0");
    await day.hover();
    await expect(page.locator("#tip")).toContainText("135.0 km · 2 activities");
  });

  test("leap-year-calendar", async ({ page }) => {
    await open(page, { activities: [act("l", "2024-02-29", 50)] });
    await expect(page.locator("#cal rect")).toHaveCount(366);
    await expect(page.locator('#cal rect[data-date="2024-02-29"]')).toHaveAttribute("data-level", /[1-4]/);
  });

  test("cumulative-chart-lines-goal-and-tooltip", async ({ page }) => {
    await open(page);
    await expect(page.locator(".cum-line")).toHaveCount(2);
    await expect(page.locator("#goalLine")).toHaveCount(1);
    await expect(page.locator("#cumLegend")).toContainText("Goal 1 000 km");
    await page.locator("#cumHit").hover({ position: { x: 5, y: 60 } });
    await expect(page.locator("#tip")).toContainText("2026: ");
    await expect(page.locator("#tip")).toContainText("Goal pace");
    // The table repeats the chart: June so far, July not reached yet.
    await page.locator("details summary").click();
    await expect(page.locator("#cumTable tbody tr").nth(5)).toContainText("265.0 km");
    await expect(page.locator("#cumTable tbody tr").nth(6).locator("td").nth(1)).toHaveText("—");
    await page.selectOption("#sportSel", "All");
    await expect(page.locator("#goalLine")).toHaveCount(0); // goals are Ride-only
  });

  test("goal-carried-over-from-previous-year", async ({ page }) => {
    await open(page, { goals: { 2025: 800 } });
    await expect(page.locator("#cumLegend")).toContainText("Goal 800 km");
  });

  test("highlights", async ({ page }) => {
    await open(page);
    const box = "#highlights";
    await expect(card(page, box, "Longest distance")).toContainText("130.0 km");
    await expect(card(page, box, "Fastest avg speed")).toContainText("30.0 km/h");
    await expect(card(page, box, "Best week")).toContainText("135.0 km");
    await expect(card(page, box, "Best month")).toContainText("June");
    await expect(card(page, box, "Longest streak")).toContainText("3 days");
    await page.selectOption("#sportSel", "Run");
    // 6 km run counts (5 km minimum), the faster 3 km one does not.
    await expect(card(page, box, "Fastest avg speed")).toContainText("12.0 km/h");
  });

  test("best-month-link-filters-dashboard", async ({ page }) => {
    await open(page);
    await page.locator("#highlights a[data-month]").click();
    await page.waitForURL("**/index.html");
    const f = await page.evaluate(() => JSON.parse(sessionStorage.getItem("activityFilter")));
    expect(f).toMatchObject({ year: "2026", month: "6", sport: "Ride" });
  });

  test("milestones-dated-and-next", async ({ page }) => {
    await open(page);
    await expect(page.locator("#milestones .rec")).toHaveCount(2);
    await expect(card(page, "#milestones", "100 km")).toContainText("2 Jan");
    await expect(card(page, "#milestones", "250 km")).toContainText("10 Jun");
    await expect(page.locator("#nextMile")).toHaveText("Next: 500 km — 235.0 km to go.");
  });

  test("weather-section", async ({ page }) => {
    await open(page);
    await expect(card(page, "#weather", "Coldest")).toContainText("-4 °C");
    await expect(card(page, "#weather", "Hottest")).toContainText("31 °C");
    await expect(card(page, "#weather", "Rainy days out")).toContainText("1 activity");
    await expect(card(page, "#weather", "Wettest day out")).toContainText("6.5 mm");
    await page.selectOption("#sportSel", "Run"); // no weather on the runs
    await expect(page.locator("#wxSec")).toBeHidden();
  });

  test("km-per-bike-uses-assignment-gear-and-default", async ({ page }) => {
    await open(page);
    const rows = page.locator("#bikes .bikebar");
    await expect(rows).toHaveCount(3);
    await expect(rows.nth(0)).toContainText("Gravel130.0 km · 49% · 1 ride"); // manual assignment
    await expect(rows.nth(1)).toContainText("Road110.0 km"); // mapped gear
    await expect(rows.nth(2)).toContainText("Spare25.0 km"); // default bike
    await page.selectOption("#sportSel", "Run");
    await expect(page.locator("#bikeSec")).toBeHidden();
  });

  test("empty-year-for-sport", async ({ page }) => {
    await open(page);
    await page.selectOption("#yearSel", "2025");
    await page.selectOption("#sportSel", "Run");
    await expect(page.locator("#empty")).toHaveText("No Run activities in 2025.");
    await expect(page.locator("#review")).toBeHidden();
  });

  test("no-activities-at-all", async ({ page }) => {
    await open(page, { activities: [] });
    await expect(page.locator("#empty")).toHaveText("No activities in 2026.");
  });

  test("selection-survives-reload-and-auto-refresh", async ({ page }) => {
    await open(page);
    await page.selectOption("#yearSel", "2025");
    await page.reload();
    await expect(page.locator("#yearSel")).toHaveValue("2025");
    await page.evaluate(() => window.onDataChanged());
    await expect(page.locator("#yearSel")).toHaveValue("2025");
  });

  test("works-when-cgis-are-missing", async ({ page }) => {
    await open(page);
    await page.route("**/cgi-bin/**", (r) => r.fulfill({ status: 404, body: "" }));
    await page.reload();
    await expect(page.locator("#kpis .kpi")).toHaveCount(5);
    await expect(page.locator("#bikes")).toContainText("Gear One");
  });

  test("activity-names-are-escaped", async ({ page }) => {
    await open(page, { activities: [act("x", "2026-01-05", 50, { name: '"><img src=x onerror=window.pwn=1>' })] });
    await expect(page.locator("#highlights")).toContainText("<img src=x");
    expect(await page.evaluate(() => window.pwn)).toBeUndefined();
  });

  test("mobile-page-does-not-scroll-sideways", async ({ page }) => {
    await page.setViewportSize({ width: 375, height: 812 });
    await open(page);
    const w = await page.evaluate(() => document.documentElement.scrollWidth);
    expect(w).toBeLessThanOrEqual(375);
    const bar = await page.locator("#bikes .trk").first().boundingBox();
    expect(bar.width).toBeGreaterThan(200);
  });
});
