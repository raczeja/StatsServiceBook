import { test, expect } from "./coverage-fixture.mjs";
import { URLS } from "./test-urls.mjs";

// ── Club Dashboard ─────────────────────────────────────────────────────────────

test.describe("club-dashboard", () => {
  let page;
  const jsErrors = [];

  test.beforeAll(async ({ browser }) => {
    page = await browser.newPage();
    page.on("pageerror", (e) => jsErrors.push(e));
    jsErrors.length = 0;
    await page.evaluate(() => { try { sessionStorage.clear(); } catch (_) {} });
    await page.goto(URLS.club, { waitUntil: "networkidle", timeout: 20000 });
    try { await page.waitForSelector("#board tbody tr", { timeout: 10000 }); } catch (_) {}
  });

  test.afterAll(async () => { await page.close(); });

  test("no-js-errors", () => {
    expect(jsErrors.length, jsErrors.map((e) => e.message).join("; ")).toBe(0);
  });

  test("meta-populated", async () => {
    const text = await page.$eval("#meta", (el) => el.textContent);
    expect(text.includes("Loading"), `#meta still says Loading: ${text}`).toBe(false);
  });

  test("table-has-rows", async () => {
    const n = await page.$$eval("#board .person-row", (rows) => rows.length);
    expect(n >= 1, `expected >= 1 person row, got ${n}`).toBeTruthy();
  });

  test("4-athlete-rows", async () => {
    const n = await page.$$eval("#board .person-row", (rows) => rows.length);
    expect(n, `expected 4 person-rows, got ${n}`).toBe(4);
  });

  test("4-detail-rows-hidden", async () => {
    const n = await page.$$eval(
      "#board .detail-row",
      (rows) => rows.filter((r) => r.style.display === "none").length,
    );
    expect(n, `expected 4 hidden detail-rows, got ${n}`).toBe(4);
  });

  test("first-place-Alex", async () => {
    const name = await page.$eval(
      "#board .person-row:first-of-type td:nth-child(2)",
      (el) => el.textContent.trim(),
    );
    expect(name.startsWith("Alex"), `expected first place "Alex…", got "${name}"`).toBeTruthy();
  });

  test("drill-down-toggle", async () => {
    await page.click("#board .person-row:first-child");
    const visible = await page.$eval(
      "#board .detail-row",
      (el) => el.style.display !== "none",
    );
    expect(visible, "detail-row should be visible after clicking person-row").toBeTruthy();
    await page.click("#board .person-row:first-child");
    const hidden = await page.$eval(
      "#board .detail-row",
      (el) => el.style.display === "none",
    );
    expect(hidden, "detail-row should be hidden after second click").toBeTruthy();
  });

  test("drill-down-activity-rows", async () => {
    await page.click("#board .person-row:first-child");
    const n = await page.$eval(
      "#board .detail-row .detail-table tbody",
      (tbody) => tbody.querySelectorAll("tr").length,
    );
    expect(n, `expected 3 detail activity rows for Alex, got ${n}`).toBe(3);
    await page.click("#board .person-row:first-child");
  });

  test("detail-table-has-avg-speed-header", async () => {
    await page.click("#board .person-row:first-child");
    const headers = await page.$eval(
      "#board .detail-row .detail-table thead tr",
      (tr) => Array.from(tr.querySelectorAll("th")).map((th) => th.textContent.trim()),
    );
    expect(
      headers.includes("Avg km/h"),
      `expected "Avg km/h" in detail table headers, got: ${JSON.stringify(headers)}`,
    ).toBeTruthy();
    await page.click("#board .person-row:first-child");
  });

  test("detail-activity-avg-speed-values", async () => {
    await page.click("#board .person-row:first-child");
    const speeds = await page.$eval(
      "#board .detail-row .detail-table tbody",
      (tbody) => Array.from(tbody.querySelectorAll("tr")).map((tr) => {
        const cells = tr.querySelectorAll("td");
        // avg speed is second-to-last; last cell is the Strava ID link
        return cells[cells.length - 2]?.textContent.trim();
      }),
    );
    for (let i = 0; i < speeds.length; i++) {
      const n = parseFloat(speeds[i]);
      expect(!isNaN(n) && n > 0, `detail row ${i} avg speed "${speeds[i]}" is not a positive number`).toBeTruthy();
    }
    await page.click("#board .person-row:first-child");
  });

  test("detail-activity-strava-link", async () => {
    await page.click("#board .person-row:first-child");
    const hrefs = await page.$eval(
      "#board .detail-row .detail-table tbody",
      (tbody) => Array.from(tbody.querySelectorAll("tr")).map((tr) => {
        const a = tr.querySelector("td:last-child a");
        return a ? a.getAttribute("href") : null;
      }),
    );
    expect(hrefs.length).toBeGreaterThan(0);
    for (const href of hrefs) {
      expect(href, "Strava link should point to strava.com/activities/").toContain("strava.com/activities/");
    }
    await page.click("#board .person-row:first-child");
  });

  test("table-no-last-week-past-month", async () => {
    const headers = await page.$$eval(
      "#board thead tr th",
      (ths) => ths.map((th) => th.textContent.trim()),
    );
    expect(
      !headers.some((h) => h.replace(/ /g, " ").includes("Last week")),
      `expected no "Last week" header for past month, got: ${JSON.stringify(headers)}`,
    ).toBeTruthy();
  });

  test("table-has-last-week-column", async () => {
    await page.evaluate(() => {
      const _Orig = window.Date;
      const fake = new _Orig(2026, 5, 15);
      window.__savedDate = _Orig;
      window.Date = class extends _Orig {
        constructor(...a) { super(...(a.length ? a : [fake.getTime()])); }
        static now() { return fake.getTime(); }
      };
      if (typeof render === "function") render();
    });
    await new Promise((r) => setTimeout(r, 100));
    const headers = await page.$$eval(
      "#board thead tr th",
      (ths) => ths.map((th) => th.textContent.trim()),
    );
    await page.evaluate(() => {
      if (window.__savedDate) { window.Date = window.__savedDate; delete window.__savedDate; }
      if (typeof render === "function") render();
    });
    await new Promise((r) => setTimeout(r, 100));
    expect(
      headers.some((h) => h.includes("Last week")),
      `expected "Last week" column header when current month matches data, got: ${JSON.stringify(headers)}`,
    ).toBeTruthy();
  });

  test("last-week-column-has-value", async () => {
    await page.evaluate(() => {
      const _Orig = window.Date;
      const fake = new _Orig(2026, 5, 15);
      window.__savedDateLw = _Orig;
      window.Date = class extends _Orig {
        constructor(...a) { super(...(a.length ? a : [fake.getTime()])); }
        static now() { return fake.getTime(); }
      };
      if (typeof render === "function") render();
    });
    await new Promise((r) => setTimeout(r, 100));
    const lwValues = await page.$$eval(
      "#board .person-row td:last-child",
      (tds) => tds.map((td) => td.textContent.trim()),
    );
    await page.evaluate(() => {
      if (window.__savedDateLw) { window.Date = window.__savedDateLw; delete window.__savedDateLw; }
      if (typeof render === "function") render();
    });
    await new Promise((r) => setTimeout(r, 100));
    const nonZero = lwValues.filter((v) => !v.startsWith("0"));
    expect(
      nonZero.length > 0,
      `expected ≥1 non-zero last-week km value, got: ${JSON.stringify(lwValues)}`,
    ).toBeTruthy();
  });

  test("detail-rows-newest-first", async () => {
    await page.click("#board .person-row:first-child");
    const dates = await page.$eval(
      "#board .detail-row .detail-table tbody",
      (tbody) => Array.from(tbody.querySelectorAll("tr")).map((tr) => tr.querySelector("td")?.textContent.trim() || ""),
    );
    expect(dates.length >= 2, `expected >= 2 detail rows to test sort, got ${dates.length}`).toBeTruthy();
    for (let i = 0; i < dates.length - 1; i++) {
      expect(
        dates[i] >= dates[i + 1],
        `detail rows not newest-first: row ${i}="${dates[i]}" should be >= row ${i+1}="${dates[i+1]}"`,
      ).toBeTruthy();
    }
    await page.click("#board .person-row:first-child");
  });

  test("top5-year-section-exists", async () => {
    const n = await page.$$eval("#board .top5-item", (els) => els.length);
    expect(n >= 1, `expected >= 1 .top5-item in #board, got ${n}`).toBeTruthy();
  });

  test("top5-since-date-in-label", async () => {
    const label = await page.$eval("#board .top5-label", (el) => el.textContent);
    expect(/since \d{4}-\d{2}-\d{2}/.test(label), `top5 label missing "since YYYY-MM-DD", got: "${label}"`).toBeTruthy();
  });

  test("top5-sub-no-since", async () => {
    const subs = await page.$$eval("#board .top5-sub", (els) => els.map((e) => e.textContent));
    const hasSince = subs.some((t) => /since/.test(t));
    expect(!hasSince, `top5 per-athlete subtitle should not contain "since", got: ${JSON.stringify(subs)}`).toBeTruthy();
  });

  test("achieve-section-exists", async () => {
    const n = await page.$$eval("#board .achieve-section", (els) => els.length);
    expect(n >= 1, `expected >= 1 .achieve-section, got ${n}`).toBeTruthy();
  });

  test("achieve-section-label-has-period", async () => {
    const label = await page.$eval("#board .achieve-section-label", (el) => el.textContent);
    expect(label.length > 5, `achieve-section label too short: "${label}"`).toBeTruthy();
  });

  test("achieve-section-label-is-highlights", async () => {
    const label = await page.$eval("#board .achieve-section-label", (el) => el.textContent);
    expect(label.startsWith("Highlights"), `expected label to start with "Highlights", got "${label}"`).toBeTruthy();
  });

  test("achieve-most-active-card-exists", async () => {
    const labels = await page.$$eval("#board .achieve-item .abl", (els) => els.map((e) => e.textContent));
    expect(labels.some((l) => l === "Most active"), `"Most active" card not found; labels: ${labels.join(", ")}`).toBeTruthy();
  });

  test("achieve-top-climber-card-exists", async () => {
    const labels = await page.$$eval("#board .achieve-item .abl", (els) => els.map((e) => e.textContent));
    expect(labels.some((l) => l === "Top climber"), `"Top climber" card not found; labels: ${labels.join(", ")}`).toBeTruthy();
  });

  test("club-alltime-section-exists", async () => {
    const n = await page.$$eval("#board .club-alltime", (els) => els.length);
    expect(n >= 1, `expected >= 1 .club-alltime, got ${n}`).toBeTruthy();
  });

  test("club-alltime-label-has-since", async () => {
    const label = await page.evaluate(() => {
      const labels = Array.from(document.querySelectorAll("#board .club-alltime-label"));
      const found = labels.find((el) => el.textContent.includes("Club all-time"));
      return found ? found.textContent : null;
    });
    expect(label !== null, `no "Club all-time" .club-alltime-label found in #board`).toBeTruthy();
    expect(/since \d{4}-\d{2}-\d{2}/.test(label), `club-alltime label missing "since DATE", got: "${label}"`).toBeTruthy();
  });

  test("leaderboard-json-links-accessible", async () => {
    const hrefs = await page.$$eval(
      '#footer-links a[href*="leaderboard_"]',
      (links) => links.map((a) => a.href),
    );
    expect(hrefs.length >= 1, `expected >= 1 leaderboard JSON link in footer, got ${hrefs.length}`).toBeTruthy();
    for (const href of hrefs) {
      const status = await page.evaluate(
        async (url) => (await fetch(url)).status,
        href,
      );
      expect(status, `leaderboard JSON at ${href} returned ${status}`).toBe(200);
    }
  });

  test("monthly-top-three-link-accessible", async () => {
    const href = await page.getAttribute('.nav a[href="monthly.html"]', "href");
    expect(href).toBe("monthly.html");
    expect(await page.evaluate(async (url) => (await fetch(url)).status, href)).toBe(200);
  });

  test("settings-link-in-nav", async () => {
    const href = await page.getAttribute('.nav a[href="me/settings.html"]', "href");
    expect(href).toBe("me/settings.html");
    expect(await page.evaluate(async (url) => (await fetch(url)).status, href)).toBe(200);
  });

  test("monthly-page-has-settings-link", async () => {
    const html = await page.evaluate(async () => (await fetch("monthly.html")).text());
    expect(html).toContain('href="me/settings.html"');
  });

  test("fmtKm-thousand-separator", async () => {
    // Club leaderboard fmtKm uses narrow no-break space (U+202F) as thousands separator.
    const formatted = await page.evaluate(() => fmtKm(1234567));
    const stripped = [...formatted].map((c) => c.charCodeAt(0) === 0x202f ? " " : c).join("");
    expect(stripped, "fmtKm(1234567) ≥ 1000 km should round to integer with separator").toBe("1 235");
    expect(formatted, "fmtKm should not use plain ASCII space (expects narrow no-break space U+202F)").not.toBe("1 235");
  });
});

test.describe("club-monthly-top-three", () => {
  let page;
  const jsErrors = [];

  test.beforeAll(async ({ browser }) => {
    page = await browser.newPage();
    page.on("pageerror", (e) => jsErrors.push(e));
    await page.goto(URLS.clubMonthly, { waitUntil: "networkidle", timeout: 20000 });
    await page.waitForSelector(".monthly-table tbody tr", { timeout: 10000 });
    await page.evaluate(() => {
      const runningClub = JSON.parse(JSON.stringify(DATA.clubs[0]));
      runningClub.clubId = "654321";
      runningClub.club.name = "Sample Running Club";
      runningClub.club.sport_type = "running";
      runningClub.activities = [
        { date: "2026-06-02", firstname: "Runner One", lastname: "A", distance: 35000, sport_type: "Run" },
        { date: "2026-06-10", firstname: "Runner One", lastname: "A", distance: 50000, sport_type: "Run" },
        { date: "2026-06-11", firstname: "Runner Two", lastname: "B", distance: 40000, sport_type: "Run" },
        { date: "2026-06-12", firstname: "Runner Three", lastname: "C", distance: 20000, sport_type: "Run" },
        { date: "2026-05-02", firstname: "Runner Four", lastname: "D", distance: 50000, sport_type: "Run" },
        { date: "2026-05-03", firstname: "Runner Five", lastname: "E", distance: 30000, sport_type: "Run" },
        { date: "2026-05-04", firstname: "Runner One", lastname: "A", distance: 10000, sport_type: "Run" },
      ];
      const fullYearClub = JSON.parse(JSON.stringify(DATA.clubs[0]));
      fullYearClub.clubId = "987654";
      fullYearClub.club.name = "Full Coverage Club";
      fullYearClub.activities = [];
      for (let offset = 0; offset < 12; offset++) {
        const month = String(offset + 1).padStart(2, "0");
        fullYearClub.activities.push({
          date: `2026-${month}-01`,
          firstname: "Full",
          lastname: "Year",
          distance: 10000,
          sport_type: "Ride",
        });
      }
      DATA.clubs.push(runningClub, fullYearClub);
      DATA.clubs[0].activities.push(
        { date: "2024-06-30", firstname: "Too Old", lastname: "R", distance: 999999, sport_type: "Run" },
        { date: "2025-07-01", firstname: "Window Start", lastname: "R", distance: 50000, sport_type: "Run" },
        { date: "2026-07-01", firstname: "Future", lastname: "R", distance: 999999, sport_type: "Ride" },
      );
      render(new Date(2026, 6, 15));
    });
  });

  test.afterAll(async () => { await page.close(); });

  test("no-js-errors", () => {
    expect(jsErrors.length, jsErrors.map((e) => e.message).join("; ")).toBe(0);
  });

  test("renders-selected-year-calendar", async () => {
    const months = await page.locator(".monthly-table tbody tr").evaluateAll((els) =>
      els.map((el) => el.querySelector("th[scope=row]").textContent),
    );
    // rendered as of 15 July 2026: the running month is listed, future months are not
    expect(months).toHaveLength(7);
    expect(months[0]).toBe("January 2026");
    expect(months[6]).toBe("July 2026");
  });

  test("one-table-has-one-top-three-column-per-club", async () => {
    expect(await page.locator(".monthly-table").count()).toBe(1);
    const headers = await page.locator(".monthly-table thead th").allTextContents();
    expect(headers).toHaveLength(await page.evaluate(() => DATA.clubs.length + 1));
    expect(headers[0]).toBe("Month");
    expect(headers[1]).toContain("Sample Cycling Club");
    expect(headers[2]).toContain("Sample Running Club");

    const june = page.locator(".monthly-table tbody tr").filter({ has: page.locator("th[scope=row]", { hasText: "June 2026" }) });
    expect(await june.locator("td").nth(0).locator(".rank-entry").allTextContents()).toEqual(["1. Alex R", "2. Marta K", "3. Noah L"]);
    expect(await june.locator("td").nth(1).locator(".rank-entry").allTextContents()).toEqual(["1. Runner One A", "2. Runner Two B", "3. Runner Three C"]);
  });

  test("top-five-by-km-uses-selected-year-and-club-page-style", async () => {
    const card = page.locator(".top5-card").filter({ hasText: "Sample Running Club" });
    expect(await card.locator(".top5-label").textContent()).toContain("Top 5 · 2026");
    expect(await card.locator(".top5-name").allTextContents()).toEqual([
      "Runner One A", "Runner Four D", "Runner Two B", "Runner Five E", "Runner Three C",
    ]);
    expect(await card.locator(".top5-dist").nth(0).textContent()).toBe("95.0 km");
    expect(await card.locator(".top5-bar").count()).toBe(5);
  });

  test("podium-summary-shows-top-five-and-point-graphics", async () => {
    const summaryBeforeTable = await page.evaluate(() => {
      const summary = document.querySelector("#podium-summary");
      const table = document.querySelector(".monthly-table");
      return !!(summary.compareDocumentPosition(table) & Node.DOCUMENT_POSITION_FOLLOWING);
    });
    expect(summaryBeforeTable).toBe(true);
    expect(await page.locator("#podium-heading").textContent()).toBe("Podium standings");
    expect(await page.locator("#podium-summary .podium-note").textContent()).toContain("Top 5");
    expect(await page.locator("#podium-summary .podium-note").textContent()).toContain("across 2026 through June (completed months)");
    // the running month (July) has an activity but earns no points yet
    expect(await page.locator("#podium-summary").textContent()).not.toContain("Future");

    const card = page.locator(".podium-card").filter({ hasText: "Sample Running Club" });
    const people = card.locator(".podium-person");
    expect(await people.locator(".podium-name").allTextContents()).toEqual([
      "Runner One A", "Runner Four D", "Runner Five E", "Runner Two B", "Runner Three C",
    ]);
    expect(await people.nth(0).locator(".podium-points").textContent()).toBe("4 pts");
    expect(await people.nth(0).locator(".podium-place-counts").textContent()).toContain("1st: 1");
    expect(await people.nth(0).locator(".podium-place-counts").textContent()).toContain("2nd: 0");
    expect(await people.nth(0).locator(".podium-place-counts").textContent()).toContain("3rd: 1");
    expect(await card.locator(".podium-bar").count()).toBe(5);
    expect(await people.nth(0).locator(".podium-bar[role=img]").getAttribute("aria-label"))
      .toContain("1 first-place, 0 second-place, 1 third-place");
  });

  test("podium-summary-shows-start-month-only-for-partial-year", async () => {
    const partialCard = page.locator(".podium-card").filter({ hasText: "Sample Running Club" });
    expect(await partialCard.locator(".podium-coverage").textContent())
      .toBe("Data available since May 2026 (2 of 6 months)");
    const fullCard = page.locator(".podium-card").filter({ hasText: "Full Coverage Club" });
    expect(await fullCard.locator(".podium-coverage").count()).toBe(0);
  });

  test("includes-window-start-and-excludes-out-of-window-activities", async () => {
    await page.selectOption("#year-select", "2025");
    const july = page.locator(".monthly-table tbody tr").filter({ has: page.locator("th[scope=row]", { hasText: "July 2025" }) });
    expect(await july.locator("td").nth(0).textContent()).toContain("Window Start");
    const text = await page.locator(".monthly-table").allTextContents();
    expect(text.join(" ")).not.toContain("Future");
    expect(text.join(" ")).not.toContain("Too Old");
    await page.selectOption("#year-select", "2026");
  });

  test("year-review-renders-between-podium-and-table", async () => {
    expect(await page.locator("#yr-heading").textContent()).toBe("Year in review");
    const order = await page.evaluate(() => {
      const yr = document.querySelector("#year-review");
      return !!(document.querySelector("#podium-summary").compareDocumentPosition(yr) & Node.DOCUMENT_POSITION_FOLLOWING)
        && !!(yr.compareDocumentPosition(document.querySelector(".monthly-table")) & Node.DOCUMENT_POSITION_FOLLOWING);
    });
    expect(order).toBe(true);
    expect(await page.locator("#year-select").inputValue()).toBe("2026");
    expect(await page.locator("#year-select option").allTextContents()).toContain("2025");
    expect(await page.locator(".yr-card").count()).toBe(await page.evaluate(() => DATA.clubs.length));
  });

  test("year-review-totals-chart-champions-milestones-records", async () => {
    const card = page.locator(".yr-card").filter({ hasText: "Sample Running Club" });
    const tiles = await card.locator(".yr-tile").allTextContents();
    expect(tiles[0]).toContain("235 km");
    expect(tiles[0]).toContain("0.6% of Earth");
    expect(tiles[1]).toContain("0 m");
    expect(await card.locator("svg.yr-chart rect.yr-bar").count()).toBe(12);
    expect(await card.locator("svg.yr-chart rect.yr-bar.best").count()).toBe(1);
    expect(await card.locator("svg.yr-chart rect.yr-bar.best title").textContent()).toBe("June: 145 km");
    const text = await card.textContent();
    expect(text).toContain("Runner Four D — 1 month");
    expect(text).toContain("Runner One A — 1 month");
    expect(text).toContain("765 km to 1 000 km");
    expect(text).toContain("Longest Runner One A — 50.0 km");
    expect(text).toContain("10 Jun");
  });

  test("year-review-year-selector-switches-year", async () => {
    await page.selectOption("#year-select", "2025");
    expect(await page.locator("#year-select").inputValue()).toBe("2025");
    const card = page.locator(".yr-card").filter({ hasText: "Sample Running Club" });
    expect(await card.textContent()).toContain("No activities in 2025.");
    expect(await page.locator(".monthly-table tbody tr").first().locator("th").textContent()).toBe("January 2025");
    expect(await page.locator(".top5-card").filter({ hasText: "Sample Running Club" }).textContent()).toContain("No activities in 2025.");
    await page.selectOption("#year-select", "2026");
    expect(await page.locator(".yr-card").filter({ hasText: "Sample Running Club" }).locator(".yr-tile").count()).toBe(2);
    expect(await page.locator(".monthly-table tbody tr").first().locator("th").textContent()).toBe("January 2026");
    expect(await page.locator(".top5-card").filter({ hasText: "Sample Running Club" }).locator(".top5-name").nth(0).textContent()).toBe("Runner One A");
  });

  test("january-opens-previous-year-and-current-year-has-no-podium-yet", async ({ browser }) => {
    const p = await browser.newPage();
    await p.goto(URLS.clubMonthly, { waitUntil: "networkidle" });
    await p.evaluate(() => {
      const acts = [];
      // March 2026 is a gap in an established club, not missing data
      for (const y of [2025, 2026]) for (let m = 1; m <= 12; m++) {
        if (y === 2026 && m === 3) continue;
        acts.push({ date: `${y}-${String(m).padStart(2, "0")}-05`, firstname: "Ann", lastname: "A", distance: 30000, moving_time: 3600, sport_type: "Ride" });
      }
      acts.push({ date: "2027-01-01", firstname: "Bob", lastname: "B", distance: 5000, moving_time: 900, sport_type: "Ride" });
      DATA = { clubs: [{ clubId: "1", club: { name: "Old Club", sport_type: "cycling" }, activities: acts }] };
      reviewYear = null;
      render(new Date(2027, 0, 2));
    });
    await expect(p.locator("#year-select")).toHaveValue("2026");
    await expect(p.locator(".monthly-table tbody tr")).toHaveCount(12);
    await expect(p.locator(".podium-coverage")).toHaveCount(0);

    await p.selectOption("#year-select", "2027");
    await expect(p.locator("#year-select")).toHaveValue("2027");
    await expect(p.locator(".monthly-table tbody tr")).toHaveCount(1);
    await expect(p.locator(".podium-person")).toHaveCount(0);
    await expect(p.locator(".podium-coverage")).toHaveCount(0);
    await expect(p.locator("#podium-summary .podium-note")).toContainText("no completed month yet");

    // from February on, the current year is the default
    await p.evaluate(() => { reviewYear = null; render(new Date(2027, 1, 2)); });
    await expect(p.locator("#year-select")).toHaveValue("2027");
    await expect(p.locator(".podium-points")).toHaveText("3 pts");
    await p.close();
  });

  test("monthly-page-links-back-to-leaderboard", async () => {
    expect(await page.getAttribute('.nav a[href="index.html"]', "href")).toBe("index.html");
  });
});

// ── Year in review: comparison, consistency, long distances, best months ───────
// Same data set as the "yearly-email-athlete-stats" suite in shell-tests.sh, so
// the page and the yearly email are held to the same numbers.

test.describe("club-year-review-stats", () => {
  let page;
  const jsErrors = [];
  const card = (name) => page.locator(".yr-card").filter({ hasText: name });
  const items = (name, list) => card(name).locator(list + " li").allTextContents();

  test.beforeAll(async ({ browser }) => {
    page = await browser.newPage();
    page.on("pageerror", (e) => jsErrors.push(e));
    await page.goto(URLS.clubMonthly, { waitUntil: "networkidle", timeout: 20000 });
    await page.waitForSelector(".monthly-table tbody tr", { timeout: 10000 });
    await page.evaluate(() => {
      const club = (id, name, sport, rows) => ({
        clubId: id, club: { name, sport_type: sport },
        activities: rows.map(([date, firstname, lastname, distance, moving_time, sport_type, total_elevation_gain]) =>
          ({ date, firstname, lastname, distance, moving_time, sport_type, total_elevation_gain })),
      });
      const runs = [
        ["2024-06-10","Import","Day",99000,36000,"Run"],
        ["2024-07-01","Ada","A",10000,3600,"Run"],
        ["2025-03-01","Ada","A",20000,7200,"Run",450],
        ["2025-07-06","Ada","A",10000,3600,"Run"],
        ["2025-07-07T06:00:00Z","Ada","A",21100,7200,"Run",1234.4],
        ["2025-07-14","Ada","A",5000,1200,"Run"],
        ["2025-07-07","Bea","B",1500,300,"Run"],
        ["2025-07-13","Bea","B",42200,15000,"Run",800],
        ["2025-08-01","Cy","C",260000,100000,"Run"],
      ];
      const rides = [
        ["2025-07-01","Dee","D",60000,7200,"Ride",900],
        ["2025-07-02","Dee","D",10000,900,"VirtualRide",100],
        ["2025-07-04","Dee","D",55000,20000,"Run"],
        ["2025-08-01","Eli","E",300000,40000,"Ride",900],
      ];
      const many = Array.from({ length: 10 }, (_, i) => ["2025-05-01", "Member" + i, "M", 1000 * (i + 1), 600, "Run", 10 * (i + 1)]);
      DATA.clubs = [club("1", "Run Club", "running", runs), club("2", "Cycle Club", "cycling", rides), club("3", "Big Club", null, many)];
      render(new Date(2026, 0, 1));
    });
  });

  test.afterAll(async () => { await page.close(); });

  test("no-js-errors", () => {
    expect(jsErrors.length, jsErrors.map((e) => e.message).join("; ")).toBe(0);
  });

  test("comparison-uses-same-window-and-skips-import-day", async () => {
    expect(await card("Run Club").textContent()).toContain("Compared with 2024 · 11 Jun – 31 Dec");
    expect(await items("Run Club", ".yr-compare")).toEqual([
      "Distance 340 km vs 10 km · +3298%",
      "Activities 6 vs 1 · +500%",
      "Moving time 35 h vs 1 h · +3436%",
      "Athletes 3 vs 1 · +200%",
    ]);
  });

  test("comparison-hidden-without-previous-year-data", async () => {
    expect(await card("Cycle Club").textContent()).not.toContain("Compared with");
    await page.selectOption("#year-select", "2024");
    expect(await page.locator("#year-review").textContent()).not.toContain("Compared with");
    await page.selectOption("#year-select", "2025");
  });

  test("comparison-for-running-year-stops-at-today", async () => {
    const cmp = await page.evaluate(() => {
      const club = { activities: DATA.clubs[0].activities, n2p: {} };
      const at = (m, d) => yearComparison(club, "2025", new Date(2025, m - 1, d));
      return { mid: at(7, 10), early: at(6, 1), beforeAny: at(6, 20) };
    });
    expect(cmp.mid.to).toBe("07-10");
    expect(cmp.mid.current.count).toBe(3);
    expect(cmp.mid.before.count).toBe(1);
    expect(cmp.early, "window has not started yet").toBeNull();
    expect(cmp.beforeAny, "previous year has nothing in the window").toBeNull();
  });

  test("consistency-counts-consecutive-monday-weeks", async () => {
    const list = await items("Run Club", ".yr-streaks");
    expect(list).toHaveLength(1);
    expect(list[0]).toContain("Ada A — 3 weeks in a row 4 active weeks");
    expect(await card("Cycle Club").locator(".yr-streaks").count()).toBe(0);
  });

  test("top-five-by-moving-time", async () => {
    const runs = await items("Run Club", ".yr-moving-time");
    expect(runs).toHaveLength(3);
    expect(runs[0]).toContain("Cy C — 27 h 46 m");
    expect(runs[1]).toContain("Ada A — 5 h 20 m");
    expect(runs[2]).toContain("Bea B — 4 h 15 m");
    const rides = await items("Cycle Club", ".yr-moving-time");
    expect(rides).toHaveLength(2);
    expect(rides[0]).toContain("Eli E — 11 h 6 m");
  });

  test("long-distances-use-club-sport-thresholds", async () => {
    const runs = await items("Run Club", ".yr-long");
    expect(runs).toHaveLength(3);
    expect(runs[0]).toContain("Ada A — 3× 10+ km · 1× 21+ km");
    expect(runs[1]).toContain("Bea B — 1× 10+ km · 1× 21+ km · 1× 42+ km");
    const rides = await items("Cycle Club", ".yr-long");
    expect(rides[1]).toContain("Dee D — 1× 50+ km");
    expect(rides[0]).toContain("Eli E — 1× 50+ km · 1× 100+ km · 1× 150+ km");
  });

  test("top-climbers-by-year-total-top-five", async () => {
    const strip = (list) => list.map((t) => t.replace(/^\S+ /, ""));
    expect(strip(await items("Run Club", ".yr-climbers"))).toEqual(["Ada A — 1 684 m 4 activities", "Bea B — 800 m 2 activities"]);
    expect(strip(await items("Cycle Club", ".yr-climbers"))).toEqual(["Dee D — 1 000 m 3 activities · including virtual rides (100 m)", "Eli E — 900 m 1 activity"]);
    const big = await items("Big Club", ".yr-climbers");
    expect(big).toHaveLength(5);
    expect(big[0]).toContain("Member9 M — 100 m");
    await page.selectOption("#year-select", "2024");
    expect(await page.locator(".yr-climbers").count()).toBe(0);
    await page.selectOption("#year-select", "2025");
  });

  test("biggest-climbs-one-per-athlete-top-five", async () => {
    const strip = (list) => list.map((t) => t.replace(/^\S+ /, ""));
    expect(strip(await items("Run Club", ".yr-climbs"))).toEqual([
      "Ada A — 1 234 m 7 Jul · Run · 21.1 km", "Bea B — 800 m 13 Jul · Run · 42.2 km",
    ]);
    expect(strip(await items("Cycle Club", ".yr-climbs"))).toEqual([
      "Dee D — 900 m 1 Jul · Ride · 60.0 km", "Eli E — 900 m 1 Aug · Ride · 300.0 km",
    ]);
    const big = await items("Big Club", ".yr-climbs");
    expect(big).toHaveLength(5);
    expect(big[0]).toContain("Member9 M — 100 m");
    await page.selectOption("#year-select", "2024");
    expect(await page.locator(".yr-climbs").count()).toBe(0);
    await page.selectOption("#year-select", "2025");
  });

  test("best-month-per-athlete", async () => {
    const list = await items("Run Club", ".yr-best");
    expect(list.map((t) => t.replace(/^\S+ /, ""))).toEqual(["Cy C — 260 km Aug", "Bea B — 44 km Jul", "Ada A — 36 km Jul"]);
  });

  test("best-month-rest-is-expandable", async () => {
    const big = card("Big Club");
    expect(await big.locator(".yr-best li").count()).toBe(8);
    expect(await big.locator(".yr-more summary").textContent()).toBe("+2 more");
    expect(await big.locator(".yr-more li").first().isVisible()).toBe(false);
    await big.locator(".yr-more summary").click();
    expect(await big.locator(".yr-more li").first().isVisible()).toBe(true);
    expect(await big.locator(".yr-more li").count()).toBe(2);
  });

  test("athlete-milestones-depend-on-sport", async () => {
    expect(await card("Run Club").textContent()).toContain("Cy C reached 250 km");
    expect(await card("Cycle Club").textContent()).not.toContain("reached");
  });

  test("fastest-needs-minimum-distance", async () => {
    expect(await card("Run Club").textContent()).toContain("Fastest Ada A — 15.0 km/h");
    expect(await card("Cycle Club").textContent()).toContain("Fastest Dee D — 30.0 km/h");
  });

  test("cards-fit-on-a-phone", async () => {
    await page.setViewportSize({ width: 375, height: 800 });
    const overflow = await page.locator(".yr-card").evaluateAll((els) => els.some((el) => el.scrollWidth > el.clientWidth + 1));
    await page.setViewportSize({ width: 1440, height: 900 });
    expect(overflow).toBe(false);
  });
});

// ── Club Section Order ─────────────────────────────────────────────────────────

test.describe("club-section-order", () => {
  let page;
  const jsErrors = [];

  test.beforeAll(async ({ browser }) => {
    page = await browser.newPage();
    page.on("pageerror", (e) => jsErrors.push(e));
    await page.evaluate(() => {
      try { localStorage.removeItem("ssb-lb-sec"); } catch (_) {}
    });
    await page.goto(URLS.club, { waitUntil: "networkidle", timeout: 30000 });
    try { await page.waitForSelector(".club-section .sec[data-sid]", { timeout: 10000 }); } catch (_) {}
  });

  test.afterAll(async () => { await page.close(); });

  test("no-js-errors", () => {
    expect(jsErrors.length, jsErrors.map((e) => e.message).join("; ")).toBe(0);
  });

  test("sections-present-in-club", async () => {
    const n = await page.$$eval(".club-section .sec[data-sid]", (els) => els.length);
    expect(n >= 1, `expected at least 1 .sec[data-sid] in .club-section, got ${n}`).toBeTruthy();
  });

  test("drag-handles-present", async () => {
    const n = await page.$$eval(".club-section .sec .sec-handle", (els) => els.length);
    expect(n >= 1, `expected at least 1 .sec-handle in .club-section, got ${n}`).toBeTruthy();
  });

  test("reset-button-present", async () => {
    const n = await page.$$eval(".sec-order-reset", (els) => els.length);
    expect(n, `expected 1 .sec-order-reset on leaderboard page, got ${n}`).toBe(1);
  });

  test("drag-to-reorder-works", async () => {
    const secCount = await page.$$eval(".club-section:first-child .sec[data-sid]", (els) => els.length);
    if (secCount < 2) return;
    await page.evaluate(() => {
      const cs = document.querySelector(".club-section");
      if (!cs) return;
      const secs = Array.from(cs.querySelectorAll(".sec[data-sid]"));
      if (secs.length < 2) return;
      const src = secs[0], tgt = secs[1];
      const handle = src.querySelector(".sec-handle");
      if (!handle) return;
      handle.dispatchEvent(new Event("dragstart", { bubbles: true }));
      const rect = tgt.getBoundingClientRect();
      tgt.dispatchEvent(new MouseEvent("drop", { bubbles: true, cancelable: true, clientY: rect.top + rect.height - 1 }));
      handle.dispatchEvent(new Event("dragend", { bubbles: true }));
    });
    await page.evaluate(() => new Promise((r) => setTimeout(r, 100)));
    const saved = await page.evaluate(() => {
      try { return JSON.parse(localStorage.getItem("ssb-lb-sec")); } catch (_) { return null; }
    });
    expect(Array.isArray(saved) && saved.length >= 1, "expected saved order in localStorage after drag").toBeTruthy();
  });

  test("reset-button-restores-order", async () => {
    await page.evaluate(() => {
      const rb = document.querySelector(".sec-order-reset");
      if (rb) rb.click();
    });
    await page.evaluate(() => new Promise((r) => setTimeout(r, 100)));
    const sids = await page.$$eval(".club-section .sec[data-sid]", (els) =>
      els.map((el) => el.getAttribute("data-sid")),
    );
    expect(sids.length >= 1, "expected at least one .sec in club after reset").toBeTruthy();
    expect(sids[0], `after reset, expected "table" first in club, got "${sids[0]}"`).toBe("table");
    await page.evaluate(() => { try { localStorage.removeItem("ssb-lb-sec"); } catch (_) {} });
  });
});
