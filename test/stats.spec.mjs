import { test, expect } from "./coverage-fixture.mjs";
import { URLS, CGI } from "./test-urls.mjs";

// helper: find a record card by label substring and return its .rv text
async function getRecVal(page, labelFrag) {
  return page.evaluate((frag) => {
    for (const rec of document.querySelectorAll("#recs .rec")) {
      if (rec.querySelector(".rl")?.textContent.includes(frag))
        return rec.querySelector(".rv")?.textContent || "";
    }
    return null;
  }, labelFrag);
}

// helper: find a record card by label substring and return its link href (or null)
async function getRecLink(page, labelFrag) {
  return page.evaluate((frag) => {
    for (const rec of document.querySelectorAll("#recs .rec")) {
      if (rec.querySelector(".rl")?.textContent.includes(frag)) {
        const a = rec.querySelector("a[href]");
        return a ? a.getAttribute("href") : null;
      }
    }
    return null;
  }, labelFrag);
}

// helper: fire the _gf() call from a period-record link and return the parsed filter object
async function getFilterFromRecLink(page, labelFrag) {
  const json = await page.evaluate((frag) => {
    for (const rec of document.querySelectorAll("#recs .rec")) {
      if (rec.querySelector(".rl")?.textContent.includes(frag)) {
        const a = rec.querySelector("a[href='index.html']");
        if (a) {
          const oc = a.getAttribute("onclick") || "";
          const m = oc.match(/_gf\(([^)]+)\)/);
          // eslint-disable-next-line no-eval
          if (m) eval("window._gf(" + m[1] + ")");
        }
        break;
      }
    }
    return sessionStorage.getItem("activityFilter");
  }, labelFrag);
  return json ? JSON.parse(json) : null;
}

// ── Stats ──────────────────────────────────────────────────────────────────────

test.describe("stats", () => {
  let page;
  const jsErrors = [];

  test.beforeAll(async ({ browser }) => {
    page = await browser.newPage();
    page.on("pageerror", (e) => jsErrors.push(e));
    jsErrors.length = 0;
    await page.evaluate(() => {
      try {
        sessionStorage.clear();
      } catch (_) {}
    });
    await page.goto(URLS.stats, { waitUntil: "networkidle", timeout: 20000 });
    try {
      await page.waitForSelector(".kpis .kpi", { timeout: 10000 });
      await page.waitForFunction(
        () => !document.getElementById("meta")?.textContent.includes("Loading"),
        { timeout: 10000 },
      );
    } catch (_) {}
  });

  test.afterAll(async () => {
    await page.close();
  });

  test("no-js-errors", () => {
    expect(jsErrors.length, jsErrors.map((e) => e.message).join("; ")).toBe(0);
  });

  test("kpi-activities-year-total", async () => {
    // KPIs show the full selected year. Default year is 2026; sample data has 18 Ride activities.
    const val = await page.evaluate(() => {
      for (const k of document.querySelectorAll(".kpi")) {
        if (k.querySelector(".k")?.textContent.includes("Activities"))
          return k.querySelector(".v")?.textContent.trim();
      }
      return null;
    });
    const n = parseInt((val || "").replace(/\s/g, ""), 10);
    expect(
      val && n >= 10,
      `expected Activities KPI >= 10 for full year (sample has 18), got "${val}"`,
    ).toBeTruthy();
  });

  test("kpi-distance-year-total", async () => {
    // Distance KPI shows full year. Sample 2026 Ride total is 941.3 km — must not be a single month.
    const val = await page.evaluate(() => {
      for (const k of document.querySelectorAll(".kpi")) {
        if (k.querySelector(".k")?.textContent.includes("Distance"))
          return k.querySelector(".v")?.textContent.trim();
      }
      return null;
    });
    const km = parseFloat((val || "").replace(/\s/g, "").replace("km", ""));
    expect(
      val && km >= 500,
      `expected Distance KPI >= 500 km (full year ~941 km), got "${val}" — single-month filtering bug?`,
    ).toBeTruthy();
  });

  test("records-longest-102.4", async () => {
    const text = await page.$eval(".recs", (el) => el.textContent);
    expect(
      text.includes("102.4"),
      `expected "102.4" in .recs: ${text}`,
    ).toBeTruthy();
  });

  test("records-elevation-1320", async () => {
    const text = await page.$eval(".recs", (el) => el.textContent);
    expect(
      text.includes("1320") || text.includes("1 320"),
      `expected "1320" in .recs: ${text}`,
    ).toBeTruthy();
  });

  test("records-fastest-25.0", async () => {
    const text = await page.$eval(".recs", (el) => el.textContent);
    expect(
      text.includes("25.0"),
      `expected "25.0" km/h in .recs: ${text}`,
    ).toBeTruthy();
  });

  test("records-max-speed-70.0", async () => {
    const text = await page.$eval(".recs", (el) => el.textContent);
    expect(
      text.includes("70.0"),
      `expected "70.0" km/h in .recs (max speed): ${text}`,
    ).toBeTruthy();
  });

  test("records-highest-estimated-hr-effort", async () => {
    const record = await page.evaluate(() => {
      for (const rec of document.querySelectorAll("#recs .rec")) {
        if (rec.querySelector(".rl")?.textContent.includes("Highest estimated HR effort")) {
          return {
            value: rec.querySelector(".rv")?.textContent,
            details: rec.querySelector(".rs")?.textContent,
            href: rec.querySelector("a[href]")?.getAttribute("href"),
          };
        }
      }
      return null;
    });
    expect(record, "expected a highest estimated HR effort personal record").toBeTruthy();
    expect(record.value).toContain("(est.)");
    expect(Number(record.value.replace(/[^\d]/g, ""))).toBeGreaterThan(0);
    expect(record.details).toContain("Estimated from average HR");
    expect(record.href).toMatch(/^activity\.html\?id=/);
  });

  test("hr-effort-estimate-matches-strava-example", async () => {
    const score = await page.evaluate(() =>
      estimateHrEffort([
        { bpm: 105, secs: 12 * 60 + 46 },
        { bpm: 120, secs: 50 * 60 + 5 },
        { bpm: 150, secs: 9 },
      ], 176),
    );
    expect(score).toBe(16);
  });

  test("uses-gpx-sample-effort-when-cached", async () => {
    const score = await page.evaluate(() =>
      estimatedActivityHrEffort({
        average_heartrate: null,
        max_heartrate: null,
        moving_time: 9339,
        estimated_hr_effort: 42,
      }),
    );
    expect(score).toBe(42);
  });

  test("last-12-months-section-renders", async () => {
    const section = await page.$("[data-sid='last-year']");
    expect(section, "expected a 'Last 12 months' section").toBeTruthy();
    const text = await page.$eval("#lastYearSubtitle", (el) => el.textContent);
    expect(
      /→/.test(text) || /\d{4}/.test(text),
      `expected the rolling-window subtitle to show a date range, got: "${text}"`,
    ).toBeTruthy();
    const cards = await page.$$eval("#lastYearKpis .kpi", (els) => els.length);
    expect(cards >= 4, `expected last-12-months summary cards, got ${cards}`).toBeTruthy();
  });

  test("last-12-months-follows-sport-only-not-year-selection", async () => {
    await page.selectOption("#sportSel", "Ride");
    await page.selectOption("#yearSel", "2025");
    await page.evaluate(() => new Promise((r) => setTimeout(r, 200)));

    const subtitleAfterYearChange = await page.$eval("#lastYearSubtitle", (el) => el.textContent);
    expect(
      /→/.test(subtitleAfterYearChange),
      `last-12-months section should stay on the rolling date window even when year filter changes, got: "${subtitleAfterYearChange}"`,
    ).toBeTruthy();

    // The subtitle only shows the rolling date window (no sport label), but the
    // section's KPI values must still follow the sport filter.
    const kpisForRide = await page.$eval("#lastYearKpis", (el) => el.textContent);
    await page.selectOption("#sportSel", "Run");
    await page.evaluate(() => new Promise((r) => setTimeout(r, 200)));
    const subtitleAfterSportChange = await page.$eval("#lastYearSubtitle", (el) => el.textContent);
    const kpisForRun = await page.$eval("#lastYearKpis", (el) => el.textContent);
    expect(
      /→/.test(subtitleAfterSportChange),
      `last-12-months subtitle should stay on the rolling date window, got: "${subtitleAfterSportChange}"`,
    ).toBeTruthy();
    expect(
      kpisForRun !== kpisForRide,
      `last-12-months KPIs should update when sport changes from Ride to Run`,
    ).toBeTruthy();

    await page.selectOption("#sportSel", "Ride");
    await page.selectOption("#yearSel", "all");
    await page.evaluate(() => new Promise((r) => setTimeout(r, 200)));
    const finalSubtitle = await page.$eval("#lastYearSubtitle", (el) => el.textContent);
    expect(
      /→/.test(finalSubtitle) && !finalSubtitle.includes("all years"),
      `last-12-months section should remain on the rolling date window after resetting year, got: "${finalSubtitle}"`,
    ).toBeTruthy();
  });

  test("year-table-has-row", async () => {
    const n = await page.$$eval("#yearTable tbody tr", (rows) => rows.length);
    expect(n >= 1, `expected year table rows, got ${n}`).toBeTruthy();
  });

  test("year-table-one-highlighted", async () => {
    const year = await page
      .locator("#yearTable tbody tr:first-child td:first-child")
      .evaluate((cell) => cell.firstChild.textContent.trim());
    await page.selectOption("#yearSel", year);
    const n = await page.$$eval("#yearTable tr.hi", (rows) => rows.length);
    expect(n, `expected exactly 1 highlighted year row, got ${n}`).toBe(1);
  });

  test("monthly-chart-bars", async () => {
    const n = await page.$$eval("#moSvg rect", (els) => els.length);
    expect(n > 0, `expected bars in #moSvg, got ${n}`).toBeTruthy();
  });

  test("sport-table-sports", async () => {
    const n = await page.$$eval("#sportTable tbody tr", (rows) => rows.length);
    expect(n >= 4, `expected >= 4 sport rows for 2026, got ${n}`).toBeTruthy();
  });

  test("all-years-meta-shows-period", async () => {
    await page.evaluate(() => {
      const sel = document.getElementById("yearSel");
      sel.value = "all";
      sel.dispatchEvent(new Event("change", { bubbles: true }));
    });
    await page.evaluate(() => new Promise((r) => setTimeout(r, 300)));
    const meta = await page.$eval("#meta", (el) => el.textContent);
    expect(
      /\d+\s+year|\d+\s+month|\d+\s+day/.test(meta),
      `expected period in #meta when all years selected, got: "${meta}"`,
    ).toBeTruthy();
  });

  test("all-years-sport-subtitle-shows-period", async () => {
    const subtitle = await page.$eval("#sportSubtitle", (el) => el.textContent);
    expect(
      subtitle.includes("all time") &&
        /\d+\s+year|\d+\s+month|\d+\s+day/.test(subtitle),
      `expected "all time · <period>" in #sportSubtitle, got: "${subtitle}"`,
    ).toBeTruthy();
  });

  test("cmp-table-yoy-header", async () => {
    await page.evaluate(() => {
      try {
        sessionStorage.clear();
      } catch (_) {}
    });
    await page.goto(URLS.stats, { waitUntil: "networkidle", timeout: 20000 });
    try {
      await page.waitForSelector("#cmpTable th", { timeout: 10000 });
    } catch (_) {}
    const headers = await page.$$eval("#cmpTable th", (ths) =>
      ths.map((t) => t.textContent.trim()),
    );
    expect(
      headers.includes("YoY"),
      `expected "YoY" header in cmpTable, got: ${JSON.stringify(headers)}`,
    ).toBeTruthy();
  });

  test("cmp-table-yoy-cell-format", async () => {
    const cells = await page.$$eval("#cmpTable td", (tds) =>
      tds.map((t) => t.textContent.trim()),
    );
    const yoy = cells.find((c) => /^[+\-]\d/.test(c) && c.includes("km"));
    expect(
      yoy,
      `expected a YoY cell like "+N km / +N%" in cmpTable, got cells: ${JSON.stringify(cells.slice(0, 10))}`,
    ).toBeTruthy();
  });

  test("cmp-table-total-row", async () => {
    const rows = await page.$$eval("#cmpTable tbody tr", (trs) =>
      trs.map((r) => r.textContent.trim()),
    );
    const totRow = rows.find((r) => r.startsWith("Total"));
    expect(
      totRow,
      `expected a "Total" row in cmpTable, got rows: ${JSON.stringify(rows.slice(-3))}`,
    ).toBeTruthy();
  });
});

// ── Stats Sport Filter ─────────────────────────────────────────────────────────

test.describe("stats-sport-filter", () => {
  let page;
  const jsErrors = [];

  test.beforeAll(async ({ browser }) => {
    page = await browser.newPage();
    page.on("pageerror", (e) => jsErrors.push(e));
    await page.evaluate(() => {
      try {
        sessionStorage.clear();
      } catch (_) {}
    });
    await page.goto(URLS.stats, { waitUntil: "networkidle", timeout: 20000 });
    try {
      await page.waitForSelector(".kpis .kpi", { timeout: 10000 });
      await page.waitForFunction(
        () => !document.getElementById("meta")?.textContent.includes("Loading"),
        { timeout: 10000 },
      );
    } catch (_) {}
  });

  test.afterAll(async () => {
    await page.close();
  });

  test("default-sport-ride", async () => {
    const sport = await page.$eval("#sportSel", (el) => el.value);
    expect(sport, `expected default sport "Ride", got "${sport}"`).toBe("Ride");
  });

  test("kpi-activities-days-subtitle", async () => {
    // Activities KPI subtitle shows "N / D days" where D = days elapsed in the selected year.
    const val = await page.evaluate(() => {
      for (const k of document.querySelectorAll(".kpi")) {
        if (k.querySelector(".k")?.textContent.includes("Activities"))
          return k.querySelector(".s")?.textContent.trim() || null;
      }
      return null;
    });
    expect(
      val && /^\d+ \/ \d+ days$/.test(val),
      `expected Activities subtitle to match "N / D days", got "${val}"`,
    ).toBeTruthy();
  });

  test("kpi-activities-tooltip", async () => {
    const cardHandle = await page.evaluateHandle(() => {
      for (const k of document.querySelectorAll(".kpi")) {
        if (k.querySelector(".k")?.textContent.includes("Activities")) return k;
      }
      return null;
    });
    expect(cardHandle, "Activities KPI card not found").toBeTruthy();
    await cardHandle.hover();
    await page.evaluate(
      () =>
        new Promise(function (r) {
          setTimeout(r, 100);
        }),
    );
    const tipText = await page.$eval("#tip", function (el) {
      return el.textContent;
    });
    expect(
      tipText && tipText.includes("active days"),
      `expected tooltip to mention "active days", got "${tipText}"`,
    ).toBeTruthy();
    await page.mouse.move(0, 0);
  });

  test("switch-to-run-updates-kpis", async () => {
    const rideCounts = await page.evaluate(() => {
      for (const k of document.querySelectorAll(".kpi")) {
        if (k.querySelector(".k")?.textContent.includes("Activities"))
          return k.querySelector(".v")?.textContent.trim();
      }
      return null;
    });
    await page.evaluate(() => {
      const sel = document.getElementById("sportSel");
      const runOpt = Array.from(sel.options).find((o) => o.value === "Run");
      if (runOpt) {
        sel.value = "Run";
        sel.dispatchEvent(new Event("change", { bubbles: true }));
      }
    });
    await page.evaluate(
      () =>
        new Promise((resolve) => {
          setTimeout(resolve, 300);
        }),
    );
    const runCounts = await page.evaluate(() => {
      for (const k of document.querySelectorAll(".kpi")) {
        if (k.querySelector(".k")?.textContent.includes("Activities"))
          return k.querySelector(".v")?.textContent.trim();
      }
      return null;
    });
    expect(
      runCounts !== null,
      "Activities KPI not found after switching to Run",
    ).toBeTruthy();
    expect(runCounts).not.toBe(rideCounts);
  });

  test("records-change-on-sport-switch", async () => {
    const val = await getRecVal(page, "Longest distance");
    expect(
      val,
      "Longest distance record not found after switching to Run",
    ).toBeTruthy();
    expect(
      !val.includes("102.4"),
      `Longest distance should show Run value, not Ride 102.4 km — got: "${val}"`,
    ).toBeTruthy();
    expect(
      val.includes("km"),
      `expected "km" in Longest distance after sport switch, got: "${val}"`,
    ).toBeTruthy();
  });

  test("records-subtitle-shows-sport", async () => {
    const subtitle = await page.$eval("#recsSubtitle", (el) => el.textContent);
    expect(
      subtitle.includes("Run"),
      `expected "Run" in records subtitle after switching to Run, got: "${subtitle}"`,
    ).toBeTruthy();
  });

  test("records-render-after-sport-switch", async () => {
    const recsEl = await page.$(".recs");
    expect(recsEl, ".recs element not found after sport switch").toBeTruthy();
  });

  test("all-sports-shows-sport-table", async () => {
    await page.evaluate(() => {
      const sel = document.getElementById("sportSel");
      const allOpt = Array.from(sel.options).find(
        (o) => o.value === "All" || o.value === "",
      );
      if (allOpt) {
        sel.value = allOpt.value;
        sel.dispatchEvent(new Event("change", { bubbles: true }));
      }
    });
    await page.evaluate(
      () =>
        new Promise((resolve) => {
          setTimeout(resolve, 300);
        }),
    );
    const sportRows = await page.$$eval(
      "#sportTable tbody tr",
      (rows) => rows.length,
    );
    expect(
      sportRows >= 2,
      `expected >= 2 rows in #sportTable with All sports, got ${sportRows}`,
    ).toBeTruthy();
  });

  test("all-sports-steps-kpi-shown", async () => {
    const val = await page.evaluate(() => {
      for (const k of document.querySelectorAll(".kpi")) {
        if (k.querySelector(".k")?.textContent.includes("Steps"))
          return k.querySelector(".v")?.textContent.trim();
      }
      return null;
    });
    const digits = val ? val.replace(/[,.\s]/g, "") : "";
    expect(
      val && digits.includes("9530"),
      `expected Steps KPI with ~9530 when All sports selected, got "${val}"`,
    ).toBeTruthy();
  });

  test("walk-sport-steps-kpi-shown", async () => {
    await page.evaluate(() => {
      const sel = document.getElementById("sportSel");
      const opt = Array.from(sel.options).find((o) => o.value === "Walk");
      if (opt) {
        sel.value = "Walk";
        sel.dispatchEvent(new Event("change", { bubbles: true }));
      }
    });
    await page.evaluate(() => new Promise((r) => setTimeout(r, 300)));
    const val = await page.evaluate(() => {
      for (const k of document.querySelectorAll(".kpi")) {
        if (k.querySelector(".k")?.textContent.includes("Steps"))
          return k.querySelector(".v")?.textContent.trim();
      }
      return null;
    });
    const digitsW = val ? val.replace(/[,.\s]/g, "") : "";
    expect(
      val && digitsW.includes("9530"),
      `expected Steps KPI with ~9530 when Walk selected, got "${val}"`,
    ).toBeTruthy();
  });

  test("ride-sport-no-steps-kpi", async () => {
    await page.evaluate(() => {
      const sel = document.getElementById("sportSel");
      const opt = Array.from(sel.options).find((o) => o.value === "Ride");
      if (opt) {
        sel.value = "Ride";
        sel.dispatchEvent(new Event("change", { bubbles: true }));
      }
    });
    await page.evaluate(() => new Promise((r) => setTimeout(r, 300)));
    const found = await page.evaluate(() => {
      return Array.from(document.querySelectorAll(".kpi")).some((k) =>
        k.querySelector(".k")?.textContent.includes("Steps"),
      );
    });
    expect(
      !found,
      "Steps KPI should not appear when Ride sport is selected",
    ).toBeTruthy();
  });
});

// ── Stats Records ──────────────────────────────────────────────────────────────

test.describe("stats-records", () => {
  let page;
  const jsErrors = [];

  test.beforeAll(async ({ browser }) => {
    page = await browser.newPage();
    page.on("pageerror", (e) => jsErrors.push(e));
    await page.evaluate(() => {
      try {
        sessionStorage.clear();
      } catch (_) {}
    });
    await page.goto(URLS.stats, { waitUntil: "networkidle", timeout: 20000 });
    try {
      await page.waitForSelector(".kpis .kpi", { timeout: 10000 });
      await page.waitForFunction(
        () => !document.getElementById("meta")?.textContent.includes("Loading"),
        { timeout: 10000 },
      );
    } catch (_) {}
  });

  test.afterAll(async () => {
    await page.close();
  });

  test("all-expected-labels-present", async () => {
    const EXPECTED_LABELS = [
      "Longest distance",
      "Longest ride",
      "Most elevation",
      "Longest climb",
      "Fastest avg speed",
      "Coldest",
      "Hottest",
      "Best week",
      "Best month",
      "Most activities",
      "Longest streak",
    ];
    const labels = await page.$$eval("#recs .rec .rl", (els) =>
      els.map((el) => el.textContent),
    );
    for (const frag of EXPECTED_LABELS) {
      expect(
        labels.some((l) => l.includes(frag)),
        `expected "${frag}" in #recs record labels, got: ${JSON.stringify(labels)}`,
      ).toBeTruthy();
    }
  });

  test("longest-distance-is-102.4km", async () => {
    const val = await getRecVal(page, "Longest distance");
    expect(
      val && val.includes("102.4"),
      `expected "102.4" in Longest distance, got: "${val}"`,
    ).toBeTruthy();
  });

  test("most-elevation-is-1320m", async () => {
    const val = await getRecVal(page, "Most elevation");
    expect(
      val && val.includes("1 320"),
      `expected "1 320" in Most elevation, got: "${val}"`,
    ).toBeTruthy();
  });

  test("fastest-speed-has-kmh", async () => {
    const val = await getRecVal(page, "Fastest avg speed");
    expect(
      val && val.includes("km/h"),
      `expected "km/h" in Fastest avg speed, got: "${val}"`,
    ).toBeTruthy();
  });

  test("coldest-temperature-is-negative", async () => {
    const val = await getRecVal(page, "Coldest");
    expect(
      val && /^-\d+ °C$/.test(val),
      `expected a negative °C value in Coldest, got: "${val}"`,
    ).toBeTruthy();
  });

  test("hottest-temperature-is-29c", async () => {
    const val = await getRecVal(page, "Hottest");
    expect(
      val && val.includes("29 °C"),
      `expected "29 °C" in Hottest, got: "${val}"`,
    ).toBeTruthy();
  });

  test("longest-ride-has-duration", async () => {
    const val = await getRecVal(page, "Longest ride");
    expect(
      val && val.match(/\d+h\s+\d+m/),
      `expected "Xh Ym" in Longest ride, got: "${val}"`,
    ).toBeTruthy();
  });

  test("link-present-for-longest-distance", async () => {
    const href = await getRecLink(page, "Longest distance");
    expect(
      href && href.includes("activity.html?id="),
      `expected activity link for "Longest distance", got: ${href}`,
    ).toBeTruthy();
  });

  test("link-present-for-longest-ride", async () => {
    const href = await getRecLink(page, "Longest ride");
    expect(
      href && href.includes("activity.html?id="),
      `expected activity link for "Longest ride", got: ${href}`,
    ).toBeTruthy();
  });

  test("link-present-for-most-elevation", async () => {
    const href = await getRecLink(page, "Most elevation");
    expect(
      href && href.includes("activity.html?id="),
      `expected activity link for "Most elevation", got: ${href}`,
    ).toBeTruthy();
  });

  test("link-present-for-fastest-avg-speed", async () => {
    const href = await getRecLink(page, "Fastest avg speed");
    expect(
      href && href.includes("activity.html?id="),
      `expected activity link for "Fastest avg speed", got: ${href}`,
    ).toBeTruthy();
  });

  test("filter-link-for-best-week", async () => {
    const href = await getRecLink(page, "Best week");
    expect(
      href && href === "index.html",
      `expected "index.html" link for "Best week", got: ${href}`,
    ).toBeTruthy();
  });

  test("filter-link-for-best-month", async () => {
    const href = await getRecLink(page, "Best month");
    expect(
      href && href === "index.html",
      `expected "index.html" link for "Best month", got: ${href}`,
    ).toBeTruthy();
  });

  test("filter-link-for-most-activities", async () => {
    const href = await getRecLink(page, "Most activities");
    expect(
      href && href === "index.html",
      `expected "index.html" link for "Most activities", got: ${href}`,
    ).toBeTruthy();
  });

  test("filter-link-for-longest-streak", async () => {
    const href = await getRecLink(page, "Longest streak");
    expect(
      href === "index.html",
      `expected "index.html" link for "Longest streak", got: ${href}`,
    ).toBeTruthy();
  });

  test("streak-filter-year-month-sport", async () => {
    const f = await getFilterFromRecLink(page, "Longest streak");
    expect(f, "activityFilter not set by Longest streak link").toBeTruthy();
    expect(f.year, `expected year "2026", got "${f.year}"`).toBe("2026");
    expect(f.month, `expected month "6" (June), got "${f.month}"`).toBe("6");
    expect(f.sport, `expected sport "Ride", got "${f.sport}"`).toBe("Ride");
  });

  test("best-month-filter-year-month-sport", async () => {
    const f = await getFilterFromRecLink(page, "Best month");
    expect(f, "activityFilter not set by Best month link").toBeTruthy();
    expect(f.year, `expected year "2026", got "${f.year}"`).toBe("2026");
    expect(f.month, `expected month "6" (June), got "${f.month}"`).toBe("6");
    expect(f.sport, `expected sport "Ride", got "${f.sport}"`).toBe("Ride");
  });

  test("best-week-filter-year-month-sport", async () => {
    const f = await getFilterFromRecLink(page, "Best week");
    expect(f, "activityFilter not set by Best week link").toBeTruthy();
    expect(f.year, `expected year "2026", got "${f.year}"`).toBe("2026");
    expect(f.month, `expected month "6" (June), got "${f.month}"`).toBe("6");
    expect(f.sport, `expected sport "Ride", got "${f.sport}"`).toBe("Ride");
  });

  test("most-activities-filter-year-month-sport", async () => {
    const f = await getFilterFromRecLink(page, "Most activities");
    expect(f, "activityFilter not set by Most activities link").toBeTruthy();
    expect(f.year, `expected year "2026", got "${f.year}"`).toBe("2026");
    expect(f.month, `expected month "6" (June), got "${f.month}"`).toBe("6");
    expect(f.sport, `expected sport "Ride", got "${f.sport}"`).toBe("Ride");
  });

  test("best-week-value-has-km", async () => {
    const val = await getRecVal(page, "Best week");
    expect(
      val && val.includes("km"),
      `expected "km" in Best week value, got: "${val}"`,
    ).toBeTruthy();
  });

  test("best-month-value-has-km", async () => {
    const val = await getRecVal(page, "Best month");
    expect(
      val && val.includes("km"),
      `expected "km" in Best month value, got: "${val}"`,
    ).toBeTruthy();
  });

  test("most-activities-value-is-number", async () => {
    const val = await getRecVal(page, "Most activities");
    expect(
      val && val.match(/\d+\s+activit/),
      `expected "N activit..." in Most activities, got: "${val}"`,
    ).toBeTruthy();
  });

  test("streak-value-has-days", async () => {
    const val = await getRecVal(page, "Longest streak");
    expect(
      val && val.includes("day"),
      `expected "day" in Longest streak value, got: "${val}"`,
    ).toBeTruthy();
  });

  test("no-power-record-without-data", async () => {
    const labels = await page.$$eval("#recs .rec .rl", (els) =>
      els.map((el) => el.textContent),
    );
    expect(
      !labels.some((l) => l.includes("Most power")),
      `"Most power" record should be absent when no watts data, got: ${JSON.stringify(labels)}`,
    ).toBeTruthy();
  });

  test("no-work-record-without-data", async () => {
    const labels = await page.$$eval("#recs .rec .rl", (els) =>
      els.map((el) => el.textContent),
    );
    expect(
      !labels.some((l) => l.includes("Most work")),
      `"Most work" record should be absent when no kJ data, got: ${JSON.stringify(labels)}`,
    ).toBeTruthy();
  });

  test("longest-label-says-ride-for-ride-sport", async () => {
    const labels = await page.$$eval("#recs .rec .rl", (els) =>
      els.map((el) => el.textContent),
    );
    expect(
      labels.some((l) => l === "Longest ride"),
      `expected "Longest ride" label when sport=Ride, got: ${JSON.stringify(labels)}`,
    ).toBeTruthy();
  });

  test("longest-label-says-walk-for-walk-sport", async () => {
    await page.evaluate(() => {
      const sel = document.getElementById("sportSel");
      const opt = Array.from(sel.options).find((o) => o.value === "Walk");
      if (opt) {
        sel.value = "Walk";
        sel.dispatchEvent(new Event("change", { bubbles: true }));
      }
    });
    await page.evaluate(() => new Promise((r) => setTimeout(r, 300)));
    const labels = await page.$$eval("#recs .rec .rl", (els) =>
      els.map((el) => el.textContent),
    );
    expect(
      labels.some((l) => l === "Longest walk"),
      `expected "Longest walk" label when sport=Walk, got: ${JSON.stringify(labels)}`,
    ).toBeTruthy();
  });

  test("most-steps-appears-for-walk", async () => {
    const val = await getRecVal(page, "Most steps");
    expect(
      val && /[\d\s]/.test(val),
      `expected a numeric steps value for Walk, got: "${val}"`,
    ).toBeTruthy();
  });

  test("most-steps-absent-for-ride", async () => {
    await page.evaluate(() => {
      const sel = document.getElementById("sportSel");
      const opt = Array.from(sel.options).find((o) => o.value === "Ride");
      if (opt) {
        sel.value = "Ride";
        sel.dispatchEvent(new Event("change", { bubbles: true }));
      }
    });
    await page.evaluate(() => new Promise((r) => setTimeout(r, 300)));
    const labels = await page.$$eval("#recs .rec .rl", (els) =>
      els.map((el) => el.textContent),
    );
    expect(
      !labels.some((l) => l.includes("Most steps")),
      `"Most steps" should be absent for Ride sport, got: ${JSON.stringify(labels)}`,
    ).toBeTruthy();
  });

  test("records-follow-year-and-sport-filters", async () => {
    await page.selectOption("#yearSel", "2025");
    await page.waitForTimeout(300);

    const yearRecord = await getRecVal(page, "Longest distance");
    const yearDetails = await page.$eval("#recs .rec .rs", (el) => el.textContent);
    const yearSubtitle = await page.$eval("#recsSubtitle", (el) => el.textContent);
    expect(yearRecord).toContain("84.1");
    expect(yearDetails).toContain("2025-10-22");
    expect(yearSubtitle).toContain("2025 · Ride");

    await page.selectOption("#yearSel", "all");
    await page.selectOption("#sportSel", "Run");
    await page.waitForTimeout(300);

    const runRecord = await getRecVal(page, "Longest distance");
    const runSubtitle = await page.$eval("#recsSubtitle", (el) => el.textContent);
    expect(runRecord).toContain("8.2");
    expect(runSubtitle).toContain("all time · Run");
  });
});

// ── Stats Goals ────────────────────────────────────────────────────────────────

test.describe("stats-goals", () => {
  let page;
  const jsErrors = [];

  test.beforeAll(async ({ browser }) => {
    // Reset goal state before the suite so results are deterministic.
    await fetch(`${CGI}/ride-goals`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ goals: {} }),
    }).catch(() => {});

    page = await browser.newPage();
    page.on("pageerror", (e) => jsErrors.push(e));
    await page.goto(URLS.stats, { waitUntil: "networkidle", timeout: 20000 });
    try {
      await page.waitForSelector(".kpis .kpi", { timeout: 10000 });
      await page.waitForFunction(
        () => !document.getElementById("meta")?.textContent.includes("Loading"),
        { timeout: 10000 },
      );
    } catch (_) {}
  });

  test.afterAll(async () => {
    await page.close();
  });

  test("section-visible-ride-2026", async () => {
    const el = await page.$("#goalsSection .goal-wrap");
    expect(
      el,
      "#goalsSection .goal-wrap not found for Ride + 2026",
    ).toBeTruthy();
  });

  test("section-hidden-for-run", async () => {
    await page.evaluate(() => {
      const sel = document.getElementById("sportSel");
      sel.value = "Run";
      sel.dispatchEvent(new Event("change", { bubbles: true }));
    });
    await page.evaluate(() => new Promise((r) => setTimeout(r, 200)));
    const html = await page.$eval("#goalsSection", (el) => el.innerHTML);
    expect(
      html,
      `#goalsSection should be empty for Run sport, got: "${html.slice(0, 100)}"`,
    ).toBe("");
  });

  test("section-hidden-for-all-years", async () => {
    await page.evaluate(() => {
      document.getElementById("sportSel").value = "Ride";
      document
        .getElementById("sportSel")
        .dispatchEvent(new Event("change", { bubbles: true }));
      document.getElementById("yearSel").value = "all";
      document
        .getElementById("yearSel")
        .dispatchEvent(new Event("change", { bubbles: true }));
    });
    await page.evaluate(() => new Promise((r) => setTimeout(r, 200)));
    const html = await page.$eval("#goalsSection", (el) => el.innerHTML);
    expect(
      html,
      `#goalsSection should be empty for all-years, got: "${html.slice(0, 100)}"`,
    ).toBe("");
  });

  test("section-reappears-ride-2026", async () => {
    await page.evaluate(() => {
      document.getElementById("yearSel").value = "2026";
      document
        .getElementById("yearSel")
        .dispatchEvent(new Event("change", { bubbles: true }));
    });
    await page.evaluate(() => new Promise((r) => setTimeout(r, 300)));
    const el = await page.$("#goalsSection .goal-wrap");
    expect(
      el,
      "#goalsSection .goal-wrap not found after switching back to Ride + 2026",
    ).toBeTruthy();
  });

  test("progress-bar-appears", async () => {
    await page.evaluate(() => {
      const inp = document.getElementById("goalKmInput");
      if (inp) {
        inp.value = "2000";
      }
    });
    await page.click("#goalKmSave");
    await page.evaluate(() => new Promise((r) => setTimeout(r, 800)));
    const el = await page.$(".goal-bar-inner");
    expect(el, ".goal-bar-inner not found after saving goal").toBeTruthy();
  });

  test("progress-bar-nonzero-width", async () => {
    const w = await page.$eval(".goal-bar-inner", (el) => el.style.width);
    const pct = parseFloat(w);
    expect(
      pct > 0 && pct <= 100,
      `expected 0 < progress width <= 100%, got "${w}"`,
    ).toBeTruthy();
  });

  test("stats-line-shows-percent", async () => {
    const text = await page.$eval(".goal-stats", (el) => el.textContent);
    expect(
      text.includes("%"),
      `expected "%" in .goal-stats, got: "${text}"`,
    ).toBeTruthy();
  });

  test("twelve-monthly-tiles", async () => {
    const n = await page.$$eval(".goal-mo", (els) => els.length);
    expect(n, `expected 12 .goal-mo tiles, got ${n}`).toBe(12);
  });

  test("twelve-monthly-bars", async () => {
    const n = await page.$$eval(".goal-mo-bar", (els) => els.length);
    expect(n, `expected 12 .goal-mo-bar elements, got ${n}`).toBe(12);
  });

  test("weekly-progress-shows-month-weeks", async () => {
    // Weekly section now shows only the selected month's weeks (4–6 tiles), not all 52+.
    const n = await page.$$eval(".goal-week", (els) => els.length);
    expect(
      n >= 4 && n <= 6,
      `expected 4–6 weekly tiles for the selected month, got ${n}`,
    ).toBeTruthy();
  });

  test("current-week-is-marked-when-in-selected-month", async () => {
    // The NOW marker should appear only if the current week falls in the selected month
    // and the current year is selected.
    const { yearSel, moLbl } = await page.evaluate(() => ({
      yearSel: document.getElementById("yearSel")?.value,
      moLbl: document.getElementById("moNavLabel")?.textContent || "",
    }));
    const curMoName = new Date().toLocaleString("en-US", { month: "long" });
    const curYear = String(new Date().getFullYear());
    const isCurrentMonthAndYear = yearSel === curYear && moLbl.includes(curMoName);
    const markers = await page.$$eval(
      ".goal-week.wk-current .goal-week-current",
      (els) => els.map((el) => el.textContent),
    );
    if (isCurrentMonthAndYear) {
      expect(markers, "expected NOW marker when viewing current month of current year").toContain("NOW");
    }
    // If not current month, no NOW marker is required — just no error.
  });

  test("weekly-month-targets-are-positive", async () => {
    // Each shown week tile should have a positive target.
    const totals = await page.$$eval(".goal-week", (els) =>
      els.map((el) => {
        const match = el.title.match(/ \/ ([\d ]+\.\d+) km$/);
        return match ? Number(match[1].replace(/ /g, "")) : 0;
      }),
    );
    expect(totals.length >= 4, `expected at least 4 week tiles, got ${totals.length}`).toBeTruthy();
    expect(
      totals.every((t) => t > 0),
      `all weekly targets should be > 0, got: ${JSON.stringify(totals)}`,
    ).toBeTruthy();
  });

  test("current-month-tile-uses-paced-target", async () => {
    // When the current year is selected, the in-progress month tile should pace
    // its target to the elapsed fraction of the month: its tooltip carries an
    // "On track:" line and its progress bar is measured against the paced target.
    const curYear = String(new Date().getFullYear());
    const yearSel = await page.evaluate(
      () => document.getElementById("yearSel")?.value,
    );
    if (yearSel !== curYear) return; // only meaningful for the current year

    const info = await page.evaluate(() => {
      const tiles = Array.from(document.querySelectorAll(".goal-mo"));
      const cur = tiles.find((t) =>
        t.querySelector(".goal-mo-lbl .goal-week-current"),
      );
      if (!cur) return null;
      return {
        attr: cur.getAttribute("onmouseenter") || "",
        fillWidth: cur.querySelector(".goal-mo-fill")?.style.width || "",
        paceLeft: cur.querySelector(".goal-mo-pace")?.style.left || "",
      };
    });
    expect(info, "expected a current-month tile with a NOW marker").toBeTruthy();
    expect(
      info.attr.includes("On track"),
      `current-month tooltip should include an "On track" paced line, got: ${info.attr}`,
    ).toBeTruthy();
    // A pace marker should mark the elapsed fraction of the month so the tile
    // reads as "not full yet" even when ahead of pace.
    expect(
      /%$/.test(info.paceLeft),
      `current-month tile should have a .goal-mo-pace marker positioned by percent, got: "${info.paceLeft}"`,
    ).toBeTruthy();
  });

  test("monthly-tile-hover-shows-tip", async () => {
    const visible = await page.evaluate(() => {
      const tile = document.querySelector(".goal-mo");
      if (!tile) return false;
      const r = tile.getBoundingClientRect();
      tile.dispatchEvent(
        new MouseEvent("mouseenter", {
          bubbles: true,
          cancelable: true,
          clientX: r.left + r.width / 2,
          clientY: r.top + r.height / 2,
        }),
      );
      return document.getElementById("tip").style.display === "block";
    });
    expect(
      visible,
      "#tip should be visible after mouseenter on .goal-mo tile",
    ).toBeTruthy();
  });

  test("monthly-tile-tip-has-year-lines", async () => {
    const text = await page.evaluate(
      () => document.getElementById("tip").textContent,
    );
    expect(
      text.includes("2026") && text.includes("km"),
      `#tip text should contain "2026" and "km", got: "${text}"`,
    ).toBeTruthy();
    expect(
      text.includes("Target"),
      `#tip text should contain "Target", got: "${text}"`,
    ).toBeTruthy();
  });

  test("stats-line-hover-shows-distribution-tip", async () => {
    const visible = await page.evaluate(() => {
      const el = document.querySelector(".goal-stats");
      if (!el) return false;
      const r = el.getBoundingClientRect();
      el.dispatchEvent(
        new MouseEvent("mouseenter", {
          bubbles: true,
          cancelable: true,
          clientX: r.left + r.width / 2,
          clientY: r.top + r.height / 2,
        }),
      );
      return document.getElementById("tip").style.display === "block";
    });
    expect(
      visible,
      "#tip should be visible after mouseenter on .goal-stats",
    ).toBeTruthy();
  });

  test("stats-line-tip-has-distribution-content", async () => {
    const text = await page.evaluate(
      () => document.getElementById("tip").textContent,
    );
    expect(
      text.includes("Jan") && /\d/.test(text),
      `distribution tip should contain "Jan" and a numeric value, got: "${text}"`,
    ).toBeTruthy();
    expect(
      text.toLowerCase().includes("based on") ||
        text.toLowerCase().includes("equal split"),
      `distribution tip should name the source, got: "${text}"`,
    ).toBeTruthy();
    expect(
      /\(\d+\.\d+%\)/.test(text),
      `distribution tip should contain percentage values like "(8.3%)", got: "${text}"`,
    ).toBeTruthy();
  });

  test("goal-persists-after-reload", async () => {
    await page.goto(URLS.stats, { waitUntil: "networkidle", timeout: 20000 });
    try {
      await page.waitForSelector(".kpis .kpi", { timeout: 10000 });
      await page.waitForFunction(
        () => !document.getElementById("meta")?.textContent.includes("Loading"),
        { timeout: 10000 },
      );
    } catch (_) {}
    await page.evaluate(() => new Promise((r) => setTimeout(r, 500)));
    const val = await page.evaluate(
      () => document.getElementById("goalKmInput")?.value,
    );
    expect(val, `expected input value "2000" after reload, got "${val}"`).toBe(
      "2000",
    );
  });
});

// ── Stats Section Order ────────────────────────────────────────────────────────

test.describe("stats-section-order", () => {
  let page;
  const jsErrors = [];

  test.beforeAll(async ({ browser }) => {
    page = await browser.newPage();
    page.on("pageerror", (e) => jsErrors.push(e));
    await page.evaluate(() => {
      try {
        localStorage.removeItem("ssb-stats-sec");
      } catch (_) {}
      try {
        sessionStorage.clear();
      } catch (_) {}
    });
    await page.goto(URLS.stats, { waitUntil: "networkidle", timeout: 20000 });
    try {
      await page.waitForSelector(".sec[data-sid]", { timeout: 10000 });
    } catch (_) {}
  });

  test.afterAll(async () => {
    await page.evaluate(() => {
      try {
        localStorage.removeItem("ssb-stats-sec");
      } catch (_) {}
    });
    await page.close();
  });

  test("no-js-errors", () => {
    expect(jsErrors.length, jsErrors.map((e) => e.message).join("; ")).toBe(0);
  });

  test("all-sections-present", async () => {
    const sids = await page.$$eval("#sec-wrap .sec[data-sid]", (els) =>
      els.map((el) => el.getAttribute("data-sid")),
    );
    const expected = [
      "kpis",
      "last-year",
      "goals",
      "weekly-goals",
      "records",
      "top10",
      "year",
      "monthly-chart",
      "monthly-table",
      "comparison",
      "sport",
      "dow",
    ];
    expect(sids, `sections: ${JSON.stringify(sids)}`).toEqual(expected);
  });

  test("drag-handles-present", async () => {
    const n = await page.$$eval(
      "#sec-wrap .sec .sec-handle",
      (els) => els.length,
    );
    expect(n, `expected 12 .sec-handle elements, got ${n}`).toBe(12);
  });

  test("reset-button-present", async () => {
    const n = await page.$$eval(
      "#sec-wrap .sec-order-reset",
      (els) => els.length,
    );
    expect(n, `expected 1 .sec-order-reset button, got ${n}`).toBe(1);
  });

  test("drag-to-reorder-works", async () => {
    await page.evaluate(() => {
      const wrap = document.getElementById("sec-wrap");
      const secs = Array.from(wrap.querySelectorAll(".sec[data-sid]"));
      const src = secs.find((s) => s.getAttribute("data-sid") === "records");
      const tgt = secs.find((s) => s.getAttribute("data-sid") === "kpis");
      const handle = src ? src.querySelector(".sec-handle") : null;
      if (!handle || !tgt) return;
      handle.dispatchEvent(new Event("dragstart", { bubbles: true }));
      const rect = tgt.getBoundingClientRect();
      tgt.dispatchEvent(
        new MouseEvent("drop", {
          bubbles: true,
          cancelable: true,
          clientY: rect.top + 1,
        }),
      );
      handle.dispatchEvent(new Event("dragend", { bubbles: true }));
    });
    await page.evaluate(() => new Promise((r) => setTimeout(r, 100)));
    const sids = await page.$$eval("#sec-wrap .sec[data-sid]", (els) =>
      els.map((el) => el.getAttribute("data-sid")),
    );
    expect(
      sids[0],
      `expected "records" first after drag, got "${sids[0]}"`,
    ).toBe("records");
    expect(sids[1], `expected "kpis" second after drag, got "${sids[1]}"`).toBe(
      "kpis",
    );
  });

  test("order-persisted-in-localstorage", async () => {
    const saved = await page.evaluate(() => {
      try {
        return JSON.parse(localStorage.getItem("ssb-stats-sec"));
      } catch (_) {
        return null;
      }
    });
    expect(
      Array.isArray(saved) && saved.length === 12,
      "saved order should be 12-element array",
    ).toBeTruthy();
    expect(
      saved[0],
      `expected "records" first in saved, got "${saved[0]}"`,
    ).toBe("records");
  });

  test("order-restored-after-reload", async () => {
    await page.reload({ waitUntil: "networkidle", timeout: 20000 });
    try {
      await page.waitForSelector(".sec[data-sid]", { timeout: 10000 });
    } catch (_) {}
    const sids = await page.$$eval("#sec-wrap .sec[data-sid]", (els) =>
      els.map((el) => el.getAttribute("data-sid")),
    );
    expect(
      sids[0],
      `after reload, expected "records" first, got "${sids[0]}"`,
    ).toBe("records");
  });

  test("reset-button-restores-default-order", async () => {
    await page.evaluate(() => {
      const rb = document.querySelector("#sec-wrap .sec-order-reset");
      if (rb) rb.click();
    });
    await page.evaluate(() => new Promise((r) => setTimeout(r, 100)));
    const sids = await page.$$eval("#sec-wrap .sec[data-sid]", (els) =>
      els.map((el) => el.getAttribute("data-sid")),
    );
    expect(
      sids[0],
      `after reset, expected "kpis" first, got "${sids[0]}"`,
    ).toBe("kpis");
    const saved = await page.evaluate(() => {
      try {
        return localStorage.getItem("ssb-stats-sec");
      } catch (_) {
        return "x";
      }
    });
    expect(
      saved,
      `expected localStorage cleared after reset, got: ${saved}`,
    ).toBe(null);
  });

  test("weekly-goals-section-can-be-reordered", async () => {
    await page.evaluate(() => {
      const wrap = document.getElementById("sec-wrap");
      const sections = Array.from(wrap.querySelectorAll(".sec[data-sid]"));
      const weekly = sections.find(
        (section) => section.getAttribute("data-sid") === "weekly-goals",
      );
      const target = sections.find(
        (section) => section.getAttribute("data-sid") === "kpis",
      );
      const handle = weekly?.querySelector(".sec-handle");
      if (!handle || !target) return;
      handle.dispatchEvent(new Event("dragstart", { bubbles: true }));
      const rect = target.getBoundingClientRect();
      target.dispatchEvent(
        new MouseEvent("drop", {
          bubbles: true,
          cancelable: true,
          clientY: rect.top + 1,
        }),
      );
      handle.dispatchEvent(new Event("dragend", { bubbles: true }));
    });
    await page.evaluate(
      () => new Promise((resolve) => setTimeout(resolve, 100)),
    );
    const first = await page.$eval("#sec-wrap .sec[data-sid]", (section) =>
      section.getAttribute("data-sid"),
    );
    expect(first).toBe("weekly-goals");
  });
});

// ── Stats Top 10 ──────────────────────────────────────────────────────────────

test.describe("stats-top10", () => {
  let page;
  const jsErrors = [];

  test.beforeAll(async ({ browser }) => {
    page = await browser.newPage();
    page.on("pageerror", (e) => jsErrors.push(e));
    await page.evaluate(() => { try { sessionStorage.clear(); } catch (_) {} });
    await page.goto(URLS.stats, { waitUntil: "networkidle", timeout: 20000 });
    try {
      await page.waitForSelector("#top10Table", { timeout: 10000 });
      await page.waitForFunction(
        () => !document.getElementById("meta")?.textContent.includes("Loading"),
        { timeout: 10000 },
      );
    } catch (_) {}
  });

  test.afterAll(async () => { await page.close(); });

  test("no-js-errors", () => {
    expect(jsErrors.length, jsErrors.map((e) => e.message).join("; ")).toBe(0);
  });

  test("top10-section-exists", async () => {
    const el = await page.$('[data-sid="top10"]');
    expect(el, 'expected [data-sid="top10"] section to exist').toBeTruthy();
  });

  test("top10-select-has-options", async () => {
    const n = await page.$$eval("#top10Sel option", (opts) => opts.length);
    expect(n >= 5, `expected >= 5 options in #top10Sel, got ${n}`).toBeTruthy();
  });

  test("top10-default-metric-is-climb", async () => {
    const val = await page.$eval("#top10Sel", (el) => el.value);
    expect(val, `expected default metric "climb", got "${val}"`).toBe("climb");
  });

  test("top10-table-has-rows", async () => {
    const n = await page.$$eval("#top10Table tbody tr", (rows) => rows.length);
    expect(n > 0 && n <= 10, `expected 1-10 rows in #top10Table, got ${n}`).toBeTruthy();
  });

  test("top10-rows-have-activity-links", async () => {
    const n = await page.$$eval("#top10Table a", (els) => els.length);
    expect(n > 0, `expected at least one activity link in top10 table, got ${n}`).toBeTruthy();
  });

  test("top10-climb-lists-multiple-climbs-from-same-activity", async () => {
    // The Magene sample carries climbs:[45,38,26] — each should take its own Top-10
    // climb slot, so the same activity appears on more than one row, and the extra
    // climbs are tagged "· climb N".
    const rows = await page.$$eval("#top10Table tbody tr", (trs) =>
      trs.map((tr) => ({
        name: tr.children[2]?.textContent || "",
        href: tr.querySelector("a")?.getAttribute("href") || "",
      })),
    );
    const mageneRows = rows.filter((r) =>
      r.href.includes("magene-2026-07-12-50671559"),
    );
    expect(
      mageneRows.length >= 2,
      `expected the same activity on >=2 climb rows, got ${mageneRows.length} (${JSON.stringify(rows)})`,
    ).toBeTruthy();
    expect(
      rows.some((r) => /·\s*climb\s*\d+/i.test(r.name)),
      `expected at least one row tagged "· climb N", got ${JSON.stringify(rows.map((r) => r.name))}`,
    ).toBeTruthy();
  });

  test("top10-switch-to-distance-renders-rows", async () => {
    await page.evaluate(() => {
      const sel = document.getElementById("top10Sel");
      sel.value = "distance";
      sel.dispatchEvent(new Event("change", { bubbles: true }));
    });
    await page.evaluate(() => new Promise((r) => setTimeout(r, 200)));
    const n = await page.$$eval("#top10Table tbody tr", (rows) => rows.length);
    expect(n > 0, `expected rows after switching to distance, got ${n}`).toBeTruthy();
  });

  test("top10-has-coldest-and-hottest-options", async () => {
    const options = await page.$eval("#top10Sel", (el) =>
      Array.from(el.options).map((item) => [item.value, item.textContent]),
    );
    expect(options).toContainEqual(["coldest", "Coldest"]);
    expect(options).toContainEqual(["hottest", "Hottest"]);
  });

  test("top10-coldest-and-hottest-render-temperature-values", async () => {
    await page.selectOption("#top10Sel", "coldest");
    await page.waitForTimeout(100);
    let values = await page.$$eval("#top10Table .top10-val", (els) =>
      els.map((el) => el.textContent.trim()),
    );
    expect(values.length > 0, "expected coldest rows").toBeTruthy();
    expect(values.every((v) => /-?\d+ °C/.test(v)), `unexpected coldest values: ${values}`).toBeTruthy();

    await page.selectOption("#top10Sel", "hottest");
    await page.waitForTimeout(100);
    values = await page.$$eval("#top10Table .top10-val", (els) =>
      els.map((el) => el.textContent.trim()),
    );
    expect(values.length > 0, "expected hottest rows").toBeTruthy();
    expect(values.every((v) => /-?\d+ °C/.test(v)), `unexpected hottest values: ${values}`).toBeTruthy();
  });

  test("top10-hr-effort-has-separate-official-and-estimated-options", async () => {
    const option = await page.$eval("#top10Sel", (el) =>
      Array.from(el.options).map((item) => [item.value, item.textContent]),
    );
    expect(option).toContainEqual(["strava_effort", "Strava Relative Effort"]);
    expect(option).toContainEqual(["hr_effort_est", "Estimated HR effort"]);
    const calibratedExample = await page.evaluate(() =>
      estimateHrEffort([
        { bpm: 105, secs: 12 * 60 + 46 },
        { bpm: 120, secs: 50 * 60 + 5 },
        { bpm: 150, secs: 9 },
      ], 176),
    );
    expect(calibratedExample).toBe(16);

    const original = await page.evaluate(() => {
      const activity = ALL_ACTS.find((a) => String(a.id) === "18784255013");
      if (!activity) throw new Error("fixture activity missing");
      const previous = activity.suffer_score;
      activity.suffer_score = 9999;
      render();
      return { id: String(activity.id), previous };
    });
    try {
      await page.selectOption("#top10Sel", "strava_effort");
      const officialRows = await page.$$eval("#top10Table tbody tr", (els) =>
        els.map((el) => ({
          activity: el.children[2]?.textContent,
          effort: el.querySelector(".top10-val")?.textContent.trim(),
        })),
      );
      expect(officialRows[0].activity).toContain("West Wroclaw");
      expect(officialRows[0].effort).toBe("9 999 pts");

      await page.selectOption("#top10Sel", "hr_effort_est");
      const estimatedRows = await page.$$eval("#top10Table tbody tr", (els) =>
        els.map((el) => ({
          activity: el.children[2]?.textContent,
          effort: el.querySelector(".top10-val")?.textContent.trim(),
          link: el.querySelector("a[href]")?.getAttribute("href"),
        })),
      );
      expect(estimatedRows.length).toBeGreaterThan(0);
      expect(estimatedRows.length).toBeLessThanOrEqual(10);
      expect(estimatedRows.every((row) => row.effort.endsWith(" pts (est.)"))).toBeTruthy();
      expect(estimatedRows.some((row) => row.activity.includes("West Wroclaw"))).toBeTruthy();
      expect(estimatedRows[0].link).toMatch(/^activity\.html\?id=/);
    } finally {
      await page.evaluate(({ id, previous }) => {
        const activity = ALL_ACTS.find((a) => String(a.id) === id);
        if (activity) {
          if (previous == null) delete activity.suffer_score;
          else activity.suffer_score = previous;
          render();
        }
      }, original);
    }
  });

  test("top10-estimated-empty-state-explains-required-data", async () => {
    const originals = await page.evaluate(() => {
      const updates = [];
      ALL_ACTS.forEach((activity) => {
        if (activity.average_heartrate != null || activity.moving_time != null) {
          updates.push([String(activity.id), activity.average_heartrate, activity.moving_time]);
          activity.average_heartrate = null;
          activity.moving_time = null;
        }
      });
      render();
      return updates;
    });
    try {
      await page.selectOption("#top10Sel", "hr_effort_est");
      const text = await page.$eval("#top10Table", (el) => el.textContent);
      expect(text).toContain("No estimated HR efforts");
      expect(text).toContain("heart-rate and moving-time data");
    } finally {
      await page.evaluate((updates) => {
        updates.forEach(([id, avgHr, movingTime]) => {
          const activity = ALL_ACTS.find((item) => String(item.id) === id);
          if (!activity) return;
          if (avgHr == null) delete activity.average_heartrate;
          else activity.average_heartrate = avgHr;
          if (movingTime == null) delete activity.moving_time;
          else activity.moving_time = movingTime;
        });
        render();
      }, originals);
    }
  });

  test("top10-subtitle-updates-on-select-change", async () => {
    await page.selectOption("#top10Sel", "distance");
    const sub = await page.$eval("#top10Subtitle", (el) => el.textContent);
    expect(sub.includes("Distance"), `expected "Distance" in subtitle, got: "${sub}"`).toBeTruthy();
  });

  test("top10-climb-hint-visible-for-climb-metric", async () => {
    await page.evaluate(() => {
      const sel = document.getElementById("top10Sel");
      sel.value = "climb";
      sel.dispatchEvent(new Event("change", { bubbles: true }));
    });
    await page.evaluate(() => new Promise((r) => setTimeout(r, 100)));
    const display = await page.$eval("#top10ClimbHint", (el) => el.style.display);
    const text = await page.$eval("#top10ClimbHint", (el) => el.textContent);
    expect(display !== "none", `hint should be visible for climb metric, got display:${display}`).toBeTruthy();
    expect(text).toMatch(/≥\s*\d+\s*m gain/);
    expect(text).toMatch(/≥\s*\d+%\s*grade/);
  });

  test("top10-climb-hint-hidden-for-distance-metric", async () => {
    await page.evaluate(() => {
      const sel = document.getElementById("top10Sel");
      sel.value = "distance";
      sel.dispatchEvent(new Event("change", { bubbles: true }));
    });
    await page.evaluate(() => new Promise((r) => setTimeout(r, 100)));
    const display = await page.$eval("#top10ClimbHint", (el) => el.style.display);
    expect(display, `hint should be hidden for distance metric, got display:${display}`).toBe("none");
  });

  test("top10-sport-filter-respected", async () => {
    // switch to Walk sport — climb rows should be empty or reduced
    await page.evaluate(() => {
      const sel = document.getElementById("top10Sel");
      sel.value = "steps";
      sel.dispatchEvent(new Event("change", { bubbles: true }));
    });
    await page.evaluate(() => {
      const sportSel = document.getElementById("sportSel");
      sportSel.value = "Ride";
      sportSel.dispatchEvent(new Event("change", { bubbles: true }));
    });
    await page.evaluate(() => new Promise((r) => setTimeout(r, 200)));
    const text = await page.$eval("#top10Table", (el) => el.textContent);
    // Ride sport has no step data — should show empty message
    expect(
      text.includes("No data") || !text.includes("tbody"),
      `expected empty message for steps+Ride, got: "${text.slice(0, 80)}"`,
    ).toBeTruthy();
  });

  test("top10-follows-year-and-sport-filters", async () => {
    await page.selectOption("#sportSel", "Ride");
    await page.selectOption("#yearSel", "2025");
    await page.selectOption("#top10Sel", "distance");
    await page.evaluate(() => new Promise((resolve) => setTimeout(resolve, 200)));

    const result = await page.evaluate(() => ({
      subtitle: document.getElementById("top10Subtitle")?.textContent || "",
      rows: Array.from(document.querySelectorAll("#top10Table tbody tr")).map((tr) =>
        tr.children[1]?.textContent.trim()
      ),
    }));
    expect(result.subtitle).toContain("Distance");
    expect(result.subtitle).toContain("Ride");
    expect(result.subtitle).toContain("2025");
    expect(
      result.rows.every((date) => date.startsWith("2025-")),
      `expected Top 10 2025 dates only, got ${JSON.stringify(result.rows)}`,
    ).toBeTruthy();
  });
});

// ── Stats Month Navigation ─────────────────────────────────────────────────────

test.describe("stats-month-nav", () => {
  let page;
  const jsErrors = [];

  test.beforeAll(async ({ browser }) => {
    // Ensure goals exist for a past year (2025) so the weekly section renders when switching years.
    await fetch(`${CGI}/ride-goals`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ goals: { "2025": 1800, "2026": 2000 } }),
    }).catch(() => {});

    page = await browser.newPage();
    page.on("pageerror", (e) => jsErrors.push(e));
    await page.evaluate(() => { try { sessionStorage.clear(); } catch (_) {} });
    await page.goto(URLS.stats, { waitUntil: "networkidle", timeout: 20000 });
    try {
      await page.waitForSelector(".kpis .kpi", { timeout: 10000 });
      await page.waitForFunction(
        () => !document.getElementById("meta")?.textContent.includes("Loading"),
        { timeout: 10000 },
      );
    } catch (_) {}
  });

  test.afterAll(async () => { await page.close(); });

  test("no-js-errors", () => {
    expect(jsErrors.length, jsErrors.map((e) => e.message).join("; ")).toBe(0);
  });

  // Helper: get the month label from the weekly progress heading
  async function getWeeklyHeadingMonth(p) {
    return p.evaluate(() => {
      const h2 = document.querySelector("#weeklyGoalsSection h2");
      return h2 ? h2.textContent.trim() : "";
    });
  }

  test("weekly-heading-shows-month-name", async () => {
    const text = await getWeeklyHeadingMonth(page);
    const MONTHS = ["January","February","March","April","May","June",
                    "July","August","September","October","November","December"];
    expect(
      MONTHS.some((m) => text.includes(m)),
      `weekly heading should contain a month name, got: "${text}"`,
    ).toBeTruthy();
  });

  test("weekly-heading-shows-year", async () => {
    const text = await getWeeklyHeadingMonth(page);
    expect(
      /\d{4}/.test(text),
      `weekly heading should contain a 4-digit year, got: "${text}"`,
    ).toBeTruthy();
  });

  test("weekly-heading-arrows-present", async () => {
    const btns = await page.$$eval(
      "#weeklyGoalsSection h2 .mo-nav-btn",
      (els) => els.length,
    );
    expect(btns, `expected 2 nav buttons in weekly heading, got ${btns}`).toBe(2);
  });

  test("prev-arrow-in-heading-changes-month", async () => {
    const before = await getWeeklyHeadingMonth(page);
    await page.click("#weeklyGoalsSection h2 .mo-nav-btn:first-of-type");
    await page.evaluate(() => new Promise((r) => setTimeout(r, 200)));
    const after = await getWeeklyHeadingMonth(page);
    expect(
      before !== after,
      `clicking < in weekly heading should change month; before="${before}", after="${after}"`,
    ).toBeTruthy();
  });

  test("next-arrow-in-heading-changes-month", async () => {
    const before = await getWeeklyHeadingMonth(page);
    await page.click("#weeklyGoalsSection h2 .mo-nav-btn:last-of-type");
    await page.evaluate(() => new Promise((r) => setTimeout(r, 200)));
    const after = await getWeeklyHeadingMonth(page);
    expect(
      before !== after,
      `clicking > in weekly heading should change month; before="${before}", after="${after}"`,
    ).toBeTruthy();
  });

  test("month-auto-selected-for-past-year", async () => {
    // Switch to a past year → auto-selects current calendar month
    const switched = await page.evaluate(() => {
      const sel = document.getElementById("yearSel");
      const curY = String(new Date().getFullYear());
      const past = Array.from(sel.options).find(
        (o) => o.value !== "all" && o.value !== curY,
      );
      if (!past) return false;
      sel.value = past.value;
      sel.dispatchEvent(new Event("change", { bubbles: true }));
      return true;
    });
    if (!switched) return;
    await page.evaluate(() => new Promise((r) => setTimeout(r, 300)));
    const text = await getWeeklyHeadingMonth(page);
    const curMonthName = new Date().toLocaleString("en-US", { month: "long" });
    expect(
      text.includes(curMonthName),
      `past year should auto-select current calendar month "${curMonthName}", got: "${text}"`,
    ).toBeTruthy();
  });

  test("arrows-wrap-around-month-boundaries", async () => {
    // Set selMonth to January (0) explicitly, then clicking < should wrap to December
    await page.evaluate(() => { selMonth=0; });
    await page.evaluate(() => render());
    await page.evaluate(() => new Promise((r) => setTimeout(r, 200)));
    // Now at January — one more < should give December
    await page.click("#weeklyGoalsSection h2 .mo-nav-btn:first-of-type");
    await page.evaluate(() => new Promise((r) => setTimeout(r, 150)));
    const text = await getWeeklyHeadingMonth(page);
    expect(
      text.includes("December"),
      `going back from January should reach December, got: "${text}"`,
    ).toBeTruthy();
  });
});

// ── Stats Weekly Goals Visibility ──────────────────────────────────────────────

test.describe("stats-weekly-visibility", () => {
  let page;
  const jsErrors = [];

  test.beforeAll(async ({ browser }) => {
    await fetch(`${CGI}/ride-goals`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ goals: { "2025": 1800, "2026": 2000 } }),
    }).catch(() => {});

    page = await browser.newPage();
    page.on("pageerror", (e) => jsErrors.push(e));
    await page.evaluate(() => { try { sessionStorage.clear(); } catch (_) {} });
    await page.goto(URLS.stats, { waitUntil: "networkidle", timeout: 20000 });
    try {
      await page.waitForSelector(".kpis .kpi", { timeout: 10000 });
      await page.waitForFunction(
        () => !document.getElementById("meta")?.textContent.includes("Loading"),
        { timeout: 10000 },
      );
    } catch (_) {}
  });

  test.afterAll(async () => { await page.close(); });

  test("no-js-errors", () => {
    expect(jsErrors.length, jsErrors.map((e) => e.message).join("; ")).toBe(0);
  });

  test("weekly-shows-month-tiles-for-current-year", async () => {
    // Weekly shows only the selected month's weeks (4–6 tiles) for any year.
    const n = await page.$$eval(".goal-week", (els) => els.length);
    expect(
      n >= 4 && n <= 6,
      `expected 4–6 weekly tiles for current year's selected month, got ${n}`,
    ).toBeTruthy();
  });

  test("weekly-shows-month-tiles-for-past-year", async () => {
    const switched = await page.evaluate(() => {
      const sel = document.getElementById("yearSel");
      const curY = String(new Date().getFullYear());
      const past = Array.from(sel.options).find(
        (o) => o.value !== "all" && o.value !== curY,
      );
      if (!past) return false;
      sel.value = past.value;
      sel.dispatchEvent(new Event("change", { bubbles: true }));
      return true;
    });
    if (!switched) return;
    await page.evaluate(() => new Promise((r) => setTimeout(r, 300)));
    const n = await page.$$eval(".goal-week", (els) => els.length);
    expect(
      n >= 4 && n <= 6,
      `expected 4–6 weekly tiles for past year's selected month, got ${n}`,
    ).toBeTruthy();
  });

  test("weekly-still-shows-after-switching-back-to-current-year", async () => {
    await page.evaluate(() => {
      const curY = String(new Date().getFullYear());
      const sel = document.getElementById("yearSel");
      if (Array.from(sel.options).some((o) => o.value === curY)) {
        sel.value = curY;
        sel.dispatchEvent(new Event("change", { bubbles: true }));
      }
    });
    await page.evaluate(() => new Promise((r) => setTimeout(r, 300)));
    const n = await page.$$eval(".goal-week", (els) => els.length);
    expect(
      n >= 4 && n <= 6,
      `expected 4–6 weekly tiles after switching back to current year, got ${n}`,
    ).toBeTruthy();
  });
});

// ── Stats: new year, same-period YoY, fastest-speed threshold ──────────────────

test.describe("stats-period-fixes", () => {
  const act = (id, date, km, extra = {}) => ({
    id,
    date,
    name: id,
    sport_type: "Ride",
    distance: km * 1000,
    moving_time: km * 144,
    total_elevation_gain: 0,
    ...extra,
  });
  async function open(page, now, activities) {
    await page.clock.setFixedTime(new Date(now));
    await page.route("**/me/activities.json", (r) => r.fulfill({ json: { activities } }));
    await page.goto(URLS.stats);
    await expect(page.locator("#kpis .kpi").first()).toBeVisible();
  }
  const DATA = [
    act("p1", "2025-02-01", 60),
    act("p2", "2025-06-10", 40),
    act("p3", "2025-06-20", 50),
    act("p4", "2025-09-01", 250),
    act("c1", "2026-02-01", 60),
    act("c2", "2026-06-12", 60),
  ];

  test("new-year-opens-on-latest-year-with-data", async ({ page }) => {
    await open(page, "2027-01-01T09:00:00", DATA);
    await expect(page.locator("#yearSel")).toHaveValue("2026");
    await expect(page.locator("#kpis")).toContainText("120.0 km");
    // The new year can still be picked, e.g. to set its goal.
    await page.selectOption("#yearSel", "2027");
    await expect(page.locator("#goalKmInput")).toBeVisible();
  });

  test("yoy-uses-same-period-while-year-is-running", async ({ page }) => {
    await open(page, "2026-06-15T12:00:00", DATA);
    await expect(page.locator("#cmpSubtitle")).toContainText("same period of 2025 (to 15 Jun)");
    const rows = page.locator("#cmpTable tbody tr");
    await expect(rows.nth(5).locator("td").nth(1)).toHaveText("+20.0 km+50.0%"); // 60 vs 40
    const total = rows.last().locator("td");
    await expect(total.nth(1)).toHaveText("+20.0 km+20.0%"); // 120 vs 100
    await expect(total.nth(3)).toHaveText("400.0"); // the 2025 column keeps the full year
  });

  test("yoy-uses-full-year-once-finished", async ({ page }) => {
    await open(page, "2027-01-01T09:00:00", DATA);
    await expect(page.locator("#cmpSubtitle")).not.toContainText("same period");
    await expect(page.locator("#cmpTable tbody tr").last().locator("td").nth(1)).toHaveText("-280.0 km-70.0%");
  });

  test("fastest-speed-counts-runs-from-5-km", async ({ page }) => {
    await open(page, "2026-06-15T12:00:00", [
      act("r1", "2026-03-01", 6, { sport_type: "Run", moving_time: 1800 }),
      act("r2", "2026-03-05", 3, { sport_type: "Run", moving_time: 600 }),
      act("b1", "2026-03-06", 10, { moving_time: 900 }),
    ]);
    expect(await getRecVal(page, "Fastest avg speed")).toBeNull(); // 10 km ride is too short
    await page.selectOption("#sportSel", "Run");
    expect(await getRecVal(page, "Fastest avg speed")).toBe("12.0 km/h");
    await page.selectOption("#top10Sel", "avg_speed");
    await expect(page.locator("#top10Table tbody tr")).toHaveCount(1);
  });
});
