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
        const monthIndex = 6 + offset;
        const year = 2025 + Math.floor(monthIndex / 12);
        const month = String((monthIndex % 12) + 1).padStart(2, "0");
        fullYearClub.activities.push({
          date: `${year}-${month}-01`,
          firstname: "Full",
          lastname: "Year",
          distance: 10000,
          sport_type: "Ride",
        });
      }
      DATA.clubs.push(runningClub, fullYearClub);
      DATA.clubs[0].activities.push(
        { date: "2025-06-30", firstname: "Too Old", lastname: "R", distance: 999999, sport_type: "Run" },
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

  test("renders-last-twelve-completed-months", async () => {
    const months = await page.locator(".monthly-table tbody tr").evaluateAll((els) =>
      els.map((el) => el.querySelector("th[scope=row]").textContent),
    );
    expect(months).toHaveLength(12);
    expect(months[0]).toBe("June 2026");
    expect(months[11]).toBe("July 2025");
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

  test("podium-summary-shows-top-five-and-point-graphics", async () => {
    const summaryBeforeTable = await page.evaluate(() => {
      const summary = document.querySelector("#podium-summary");
      const table = document.querySelector(".monthly-table");
      return !!(summary.compareDocumentPosition(table) & Node.DOCUMENT_POSITION_FOLLOWING);
    });
    expect(summaryBeforeTable).toBe(true);
    expect(await page.locator("#podium-heading").textContent()).toBe("Podium standings");
    expect(await page.locator(".podium-note").textContent()).toContain("Top 5");
    expect(await page.locator(".podium-note").textContent()).toContain("last 12 completed months");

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
      .toBe("Data available since May 2026 (2 of 12 months)");
    const fullCard = page.locator(".podium-card").filter({ hasText: "Full Coverage Club" });
    expect(await fullCard.locator(".podium-coverage").count()).toBe(0);
  });

  test("includes-window-start-and-excludes-out-of-window-activities", async () => {
    const july = page.locator(".monthly-table tbody tr").filter({ has: page.locator("th[scope=row]", { hasText: "July 2025" }) });
    expect(await july.locator("td").nth(0).textContent()).toContain("Window Start");
    const text = await page.locator(".monthly-table").allTextContents();
    expect(text.join(" ")).not.toContain("Future");
    expect(text.join(" ")).not.toContain("Too Old");
  });

  test("year-review-renders-between-podium-and-table", async () => {
    expect(await page.locator("#yr-heading").textContent()).toBe("Year in review");
    const order = await page.evaluate(() => {
      const yr = document.querySelector("#year-review");
      return !!(document.querySelector("#podium-summary").compareDocumentPosition(yr) & Node.DOCUMENT_POSITION_FOLLOWING)
        && !!(yr.compareDocumentPosition(document.querySelector(".monthly-table")) & Node.DOCUMENT_POSITION_FOLLOWING);
    });
    expect(order).toBe(true);
    expect(await page.locator("#yr-select").inputValue()).toBe("2026");
    expect(await page.locator("#yr-select option").allTextContents()).toContain("2025");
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
    await page.selectOption("#yr-select", "2025");
    expect(await page.locator("#yr-select").inputValue()).toBe("2025");
    const card = page.locator(".yr-card").filter({ hasText: "Sample Running Club" });
    expect(await card.textContent()).toContain("No activities in 2025.");
    await page.selectOption("#yr-select", "2026");
    expect(await page.locator(".yr-card").filter({ hasText: "Sample Running Club" }).locator(".yr-tile").count()).toBe(2);
  });

  test("monthly-page-links-back-to-leaderboard", async () => {
    expect(await page.getAttribute('.nav a[href="index.html"]', "href")).toBe("index.html");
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
