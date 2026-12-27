/**
 * screenshot.mjs — takes screenshots of all pages and bike-service modal states.
 * Called by make-screenshots.ps1 after the Podman test container is running.
 * Uses Playwright (installed in the same dir as the functional test suite).
 *
 * Usage:
 *   node screenshot.mjs <outputDir>
 */
import { chromium } from "@playwright/test";
import fs from "fs";
import path from "path";

const outDir = process.argv[2];
if (!outDir) {
  console.error("Usage: node screenshot.mjs <outputDir>");
  process.exit(1);
}
fs.mkdirSync(outDir, { recursive: true });

const PORT = process.env.TEST_PORT || process.env.STRAVA_TEST_PORT || "8080";
const HOST = process.env.TEST_HOST || "localhost";
const BASE = `http://${HOST}:${PORT}/strava/me`;

const PAGES = [
  { name: "club-dashboard",       url: `http://${HOST}:${PORT}/strava/index.html`, dark: false },
  { name: "club-dashboard-dark",  url: `http://${HOST}:${PORT}/strava/index.html`, dark: true  },
  { name: "monthly-top3",         url: `http://${HOST}:${PORT}/strava/monthly.html`, dark: false },
  { name: "my-activities",        url: `${BASE}/index.html`,                       dark: false },
  { name: "stats",                url: `${BASE}/stats.html`,                       dark: false },
  { name: "year",                 url: `${BASE}/year.html`,                        dark: false },
  { name: "heatmap",              url: `${BASE}/heatmap.html`,                     dark: false },
  { name: "activity-detail",      url: `${BASE}/activity.html?id=magene-2026-07-12-50671559`, dark: false },
  { name: "bike-service",         url: `${BASE}/bike.html`,                        dark: false },
  { name: "data-quality",         url: `${BASE}/data-quality.html`,                dark: false },
  { name: "settings",             url: `${BASE}/settings.html`,                    dark: false },
  // Dark mode variants
  { name: "my-activities-dark",   url: `${BASE}/index.html`,                       dark: true  },
  { name: "stats-dark",           url: `${BASE}/stats.html`,                       dark: true  },
  { name: "year-dark",            url: `${BASE}/year.html`,                        dark: true  },
  { name: "activity-detail-dark", url: `${BASE}/activity.html?id=magene-2026-07-12-50671559`, dark: true  },
  { name: "bike-service-dark",    url: `${BASE}/bike.html`,                        dark: true  },
];

// Navigate to url briefly to establish origin, then set localStorage theme.
// The caller does the full navigation separately so waits can be customised.
async function setTheme(page, url, dark) {
  await page.goto(url, { waitUntil: "domcontentloaded", timeout: 15000 });
  await page.evaluate((isDark) => {
    if (isDark) localStorage.setItem("theme", "dark"); else localStorage.removeItem("theme");
  }, dark);
}

async function shot(page, name, fullPage = false) {
  const file = path.join(outDir, `${name}.png`);
  await page.screenshot({ path: file, fullPage });
  console.log(`  saved ${file}`);
}

async function waitBikeReady(page) {
  await page.waitForSelector(".bikes .tab", { timeout: 10000 });
  await page.waitForFunction(
    () => !document.getElementById("meta")?.textContent.includes("Loading"),
    { timeout: 10000 },
  );
  await page.evaluate(() => {
    const tabs = document.querySelectorAll(".bikes .tab:not(.add)");
    const t = Array.from(tabs).find((el) => el.textContent.includes("Road Bike"));
    if (t) t.click();
  });
  await page.waitForSelector("#bikepanel .big", { timeout: 5000 });
  await page.evaluate(() => new Promise((r) => setTimeout(r, 300)));
}

const browser = await chromium.launch({ headless: true });
try {
  const page = await browser.newPage();
  await page.setViewportSize({ width: 1440, height: 900 });

  // ── Standard full-page screenshots ───────────────────────────────────────────
  for (const { name, url, dark } of PAGES) {
    console.log(`→ ${name}: ${url}${dark ? " [dark]" : ""}`);
    await setTheme(page, url, dark);

    if (name === "heatmap") {
      // Use 'load' — map tiles keep requests in flight so networkidle would block.
      await page.goto(url, { waitUntil: "load", timeout: 45000 });
      try {
        await page.waitForFunction(() => typeof L !== "undefined", { timeout: 15000 });
      } catch (_) { console.warn("  Leaflet did not load from CDN"); }
      try {
        await page.waitForFunction(
          () => (document.getElementById("count")?.textContent || "").length > 0,
          { timeout: 12000 },
        );
      } catch (_) {}
      await page.evaluate(() => {
        const ssel = document.getElementById("sport");
        if (ssel) { ssel.value = ""; ssel.dispatchEvent(new Event("change", { bubbles: true })); }
        const psel = document.getElementById("period");
        if (psel) { psel.value = "all"; psel.dispatchEvent(new Event("change", { bubbles: true })); }
      });
      // Wait for all tiles to finish after fitBounds + tile reload from filter change.
      try {
        await page.waitForFunction(
          () => {
            const loaded  = document.querySelectorAll(".leaflet-tile-loaded");
            const loading = document.querySelectorAll(".leaflet-tile:not(.leaflet-tile-loaded)");
            return loaded.length > 0 && loading.length === 0;
          },
          { timeout: 20000 },
        );
      } catch (_) { console.warn("  Tiles still loading after 20 s — taking screenshot anyway"); }
      await page.evaluate(() => new Promise((r) => setTimeout(r, 1200)));
    } else {
      await page.goto(url, { waitUntil: "networkidle", timeout: 45000 });
    }

    if (name.startsWith("activity-detail")) {
      // Wait for GPX fetch → climb detection so the "Climbing analysis" section is in the shot.
      try {
        await page.waitForFunction(
          () => {
            const box = document.getElementById("climb-profile-box");
            return box && box.style.display !== "none" && box.querySelector("#svg-climbprof polygon");
          },
          { timeout: 15000 },
        );
      } catch (_) { console.warn("  climb-profile box did not render"); }
      await page.evaluate(() => new Promise((r) => setTimeout(r, 800)));
    }

    await shot(page, name, true);
  }

  // ── Bike-service modal screenshots (light mode) ──────────────────────────────
  console.log("→ bike modal screenshots");
  await page.evaluate(() => { try { localStorage.removeItem("theme"); } catch (_) {} });
  await page.goto(`${BASE}/bike.html`, { waitUntil: "networkidle", timeout: 20000 });
  await waitBikeReady(page);

  await page.evaluate(() => {
    window.__bikeQueueScreenshotState = { model: MODEL, selected: selBike, rides: RIDES };
    const today = todayStr();
    const makeBike = (id, name, mileage) => ({
      id, name, gearId: "", baseMileage: mileage, parts: [{
        id: `${id}-chain`, name: "Chain", installedDate: today, installedMileage: 0,
        status: "new", serviceTypes: [{
          id: `${id}-clean`, name: "Clean & Lube", alertKm: 100, alertH: null, services: [],
        }],
      }],
    });
    RIDES = [];
    MODEL = {
      version: 1,
      bikes: [makeBike("queue-road", "Road Bike", 120), makeBike("queue-gravel", "Gravel Bike", 85)],
      inventory: [],
    };
    selBike = "queue-road";
    render();
  });
  const queue = page.locator('.sec[data-sid="service-queue"]');
  await queue.waitFor({ state: "visible", timeout: 5000 });
  console.log("  → bike-service-queue");
  await queue.screenshot({ path: path.join(outDir, "bike-service-queue.png") });
  await page.evaluate(() => { document.documentElement.dataset.theme = "dark"; });
  console.log("  → bike-service-queue-dark");
  await queue.screenshot({ path: path.join(outDir, "bike-service-queue-dark.png") });
  await page.evaluate(() => {
    document.documentElement.dataset.theme = "light";
    const saved = window.__bikeQueueScreenshotState;
    MODEL = saved.model;
    selBike = saved.selected;
    RIDES = saved.rides;
    delete window.__bikeQueueScreenshotState;
    render();
  });
  await waitBikeReady(page);

  console.log("  → bike-modal-add-bike");
  await page.evaluate(() => showAddBike());
  await page.waitForSelector("#b-name", { timeout: 3000 });
  await shot(page, "bike-modal-add-bike");
  await page.evaluate(() => closeModal());
  await page.evaluate(() => new Promise((r) => setTimeout(r, 200)));

  console.log("  → bike-modal-edit-bike");
  await page.evaluate(() => {
    const btns = document.querySelectorAll("#bikepanel .btn.sm");
    const b = Array.from(btns).find((el) => el.textContent.includes("Edit bike"));
    if (b) b.click();
  });
  await page.waitForSelector("#b-name", { timeout: 3000 });
  await shot(page, "bike-modal-edit-bike");
  await page.evaluate(() => closeModal());
  await page.evaluate(() => new Promise((r) => setTimeout(r, 200)));

  console.log("  → bike-modal-add-part");
  await page.evaluate(() => showAddPart());
  await page.waitForSelector("#p-name", { timeout: 3000 });
  await shot(page, "bike-modal-add-part");
  await page.evaluate(() => closeModal());
  await page.evaluate(() => new Promise((r) => setTimeout(r, 200)));

  console.log("  → bike-modal-edit-part");
  await page.evaluate(() => {
    const btns = document.querySelectorAll('#bikepanel tbody tr:not(.ridesrow) button[onclick*="editPart"]');
    if (btns[0]) btns[0].click();
  });
  await page.waitForSelector("#p-name", { timeout: 3000 });
  await shot(page, "bike-modal-edit-part");
  await page.evaluate(() => closeModal());
  await page.evaluate(() => new Promise((r) => setTimeout(r, 200)));

  console.log("  → bike-modal-service-part");
  await page.evaluate(() => {
    const btns = document.querySelectorAll('#bikepanel tbody tr:not(.ridesrow) button[onclick*="showService"]');
    if (btns[0]) btns[0].click();
  });
  await page.waitForSelector("#f-date", { timeout: 3000 });
  await shot(page, "bike-modal-service-part");
  await page.evaluate(() => closeModal());
  await page.evaluate(() => new Promise((r) => setTimeout(r, 200)));

  console.log("  → bike-modal-replace-part");
  await page.evaluate(() => {
    const btns = document.querySelectorAll('#bikepanel tbody tr:not(.ridesrow) button[onclick*="showReplace"]');
    if (btns[0]) btns[0].click();
  });
  await page.waitForSelector("#r-note", { timeout: 3000 });
  await shot(page, "bike-modal-replace-part");
  await page.evaluate(() => closeModal());
  await page.evaluate(() => new Promise((r) => setTimeout(r, 200)));

  console.log("  → bike-modal-move-part");
  await page.evaluate(() => {
    const button = document.querySelector('#bikepanel tbody tr:not(.ridesrow) button[onclick*="showMovePart"]');
    if (button) button.click();
  });
  await page.waitForSelector("#move-target", { timeout: 3000 });
  await shot(page, "bike-modal-move-part");
  await page.evaluate(() => closeModal());
  await page.evaluate(() => new Promise((r) => setTimeout(r, 200)));

  console.log("  → bike-modal-add-stock");
  await page.evaluate(() => showAddStock());
  await page.waitForSelector("#stock-distance", { timeout: 3000 });
  await shot(page, "bike-modal-add-stock");
  await page.evaluate(() => closeModal());
  await page.evaluate(() => new Promise((r) => setTimeout(r, 200)));

  // ── Bike inventory and archived service-history showcases ───────────────────
  console.log("→ bike inventory and archive screenshots");
  await page.evaluate(() => {
    const bike = MODEL.bikes.find((item) => item.name === "Road Bike");
    if (!bike) throw new Error("Road Bike sample is required for bike screenshots");
    bike.baseMileage = 4620;
    MODEL.inventory = MODEL.inventory.filter((item) => item.id !== "screenshot-stock-chain");
    MODEL.inventory.push({
      id: "screenshot-stock-chain",
      name: "Chain",
      vendor: "Shimano",
      model: "CN-HG601",
      quantity: 2,
      cost: 89.99,
      note: "11-speed spare, ready to fit",
      usageHistory: [{
        bikeId: bike.id,
        bikeName: bike.name,
        gearId: bike.gearId,
        fromDate: "2026-04-01",
        toDate: "2026-05-12",
        fromMileage: 0,
        toMileage: 850,
        distance: 850,
        time: 72000,
      }],
      serviceTypes: [{
        id: "screenshot-stock-chain-clean",
        name: "Clean & lube",
        alertKm: 500,
        alertH: null,
        services: [{ id: "screenshot-stock-service", date: "2026-05-12", mileage: 850, note: "Cleaned and waxed" }],
      }],
      archiveHistory: [{ bikeId: bike.id, bikeName: bike.name, date: "2026-05-12", mileage: 850 }],
    });

    bike.parts = bike.parts.filter((part) => part.status !== "archived" && part.id !== "screenshot-archived-chain");
    bike.parts.push({
      id: "screenshot-archived-chain",
      name: "Previous chain",
      vendor: "Shimano",
      model: "CN-HG601",
      note: "11-speed chain",
      installedDate: "2025-01-15",
      installedMileage: 1200,
      archivedDate: "2026-05-12",
      archivedMileage: 4620,
      archiveNote: "Replaced at wear limit",
      status: "archived",
      cost: 49.9,
      serviceTypes: [{
        id: "screenshot-archived-chain-clean",
        name: "Clean & lube",
        alertKm: 500,
        alertH: null,
        services: [
          { id: "screenshot-archived-service-1", date: "2025-04-10", mileage: 1850, note: "Cleaned and waxed", cost: 5.5 },
          { id: "screenshot-archived-service-2", date: "2025-08-21", mileage: 3100, note: "Checked wear, re-waxed", cost: 5.5 },
        ],
      }],
    });
    render();
  });
  const inventory = page.locator('.sec[data-sid="inventory"]');
  await inventory.waitFor({ state: "visible", timeout: 5000 });
  await inventory.getByText("11-speed spare, ready to fit").waitFor({ state: "visible", timeout: 3000 });
  await inventory.screenshot({ path: path.join(outDir, "bike-shared-inventory.png") });
  const archived = page.locator('.sec[data-sid="archived"]');
  await archived.waitFor({ state: "visible", timeout: 5000 });
  await archived.getByText("Replaced at wear limit").waitFor({ state: "visible", timeout: 3000 });
  await archived.screenshot({ path: path.join(outDir, "bike-archived-history.png") });

  // ── Multi-bike overview screenshots ──────────────────────────────────────────
  async function shotMultiBike(darkMode, shotName) {
    await page.evaluate((isDark) => {
      try { if (isDark) localStorage.setItem("theme", "dark"); else localStorage.removeItem("theme"); } catch (_) {}
    }, darkMode);
    await page.goto(`${BASE}/bike.html`, { waitUntil: "networkidle", timeout: 20000 });
    await page.waitForSelector(".bikes .tab", { timeout: 10000 });
    await page.waitForFunction(
      () => !document.getElementById("meta")?.textContent.includes("Loading"),
      { timeout: 10000 },
    );
    await page.evaluate(() => new Promise((r) => setTimeout(r, 400)));
    const file = path.join(outDir, `${shotName}.png`);
    await page.screenshot({ path: file, fullPage: true });
    console.log(`  saved ${file}`);
  }

  console.log("  → bike-stats-multi");
  await shotMultiBike(false, "bike-stats-multi");

  console.log("  → bike-stats-multi-dark");
  await shotMultiBike(true, "bike-stats-multi-dark");

  // ── Section-reorder screenshots ──────────────────────────────────────────────
  console.log("→ stats-section-reorder");
  await page.evaluate(() => { try { localStorage.removeItem("theme"); localStorage.removeItem("ssb-stats-sec"); } catch (_) {} });
  await page.goto(`${BASE}/stats.html`, { waitUntil: "networkidle", timeout: 30000 });
  try { await page.waitForSelector(".sec[data-sid]", { timeout: 10000 }); } catch (_) {}
  try {
    await page.waitForFunction(
      () => !document.getElementById("meta")?.textContent.includes("Loading"),
      { timeout: 10000 },
    );
  } catch (_) {}
  await page.evaluate(() => {
    const wrap = document.getElementById("sec-wrap");
    const secs = Array.from(wrap ? wrap.querySelectorAll(".sec[data-sid]") : []);
    const src = secs.find((s) => s.getAttribute("data-sid") === "kpis");
    const tgt = secs.find((s) => s.getAttribute("data-sid") === "records");
    const handle = src ? src.querySelector(".sec-handle") : null;
    if (!handle || !tgt) return;
    handle.dispatchEvent(new Event("dragstart", { bubbles: true }));
    const rect = tgt.getBoundingClientRect();
    tgt.dispatchEvent(new MouseEvent("drop", { bubbles: true, cancelable: true, clientY: rect.top + rect.height - 1 }));
    handle.dispatchEvent(new Event("dragend", { bubbles: true }));
  });
  await page.evaluate(() => new Promise((r) => setTimeout(r, 200)));
  await shot(page, "stats-section-reorder");
  await page.evaluate(() => { try { localStorage.removeItem("ssb-stats-sec"); } catch (_) {} });

  console.log("→ detail-section-reorder");
  await page.evaluate(() => { try { localStorage.removeItem("ssb-detail-sec"); } catch (_) {} });
  await page.goto(`${BASE}/activity.html?id=18784255013`, { waitUntil: "networkidle", timeout: 30000 });
  try {
    await page.waitForFunction(
      () => document.getElementById("content")?.style.display !== "none",
      { timeout: 10000 },
    );
  } catch (_) {}
  await page.evaluate(() => {
    const wrap = document.getElementById("sec-wrap");
    const secs = Array.from(wrap ? wrap.querySelectorAll(".sec[data-sid]") : []);
    const src = secs.find((s) => s.getAttribute("data-sid") === "splits");
    const tgt = secs.find((s) => s.getAttribute("data-sid") === "hrzone");
    const handle = src ? src.querySelector(".sec-handle") : null;
    if (!handle || !tgt) return;
    handle.dispatchEvent(new Event("dragstart", { bubbles: true }));
    const rect = tgt.getBoundingClientRect();
    tgt.dispatchEvent(new MouseEvent("drop", { bubbles: true, cancelable: true, clientY: rect.top + 1 }));
    handle.dispatchEvent(new Event("dragend", { bubbles: true }));
  });
  await page.evaluate(() => new Promise((r) => setTimeout(r, 200)));
  await shot(page, "detail-section-reorder");
  await page.evaluate(() => { try { localStorage.removeItem("ssb-detail-sec"); } catch (_) {} });

  // ── Targeted: stats Top-10 section ───────────────────────────────────────────
  console.log("→ stats-top10");
  await page.evaluate(() => { try { localStorage.removeItem("theme"); } catch (_) {} });
  await page.goto(`${BASE}/stats.html`, { waitUntil: "networkidle", timeout: 30000 });
  try {
    await page.waitForFunction(
      () => document.getElementById("top10-table") !== null,
      { timeout: 10000 },
    );
  } catch (_) {}
  await page.evaluate(() => {
    const el = document.getElementById("top10-table") || document.querySelector("[data-sid='top10']");
    if (el) el.scrollIntoView({ block: "start" });
  });
  await page.evaluate(() => new Promise((r) => setTimeout(r, 300)));
  await shot(page, "stats-top10");

  // ── Targeted: activity detail with climbing map ───────────────────────────────
  // Uses the Magene sample (84.6 km, 303 m elevation) which has a GPX with a
  // detectable 60 m / 1.56 km climb at 3.8% grade → blue polyline on map.
  console.log("→ activity-detail-climbing");
  await page.evaluate(() => { try { localStorage.removeItem("theme"); } catch (_) {} });
  await page.goto(`${BASE}/activity.html?id=magene-2026-07-12-50671559`, { waitUntil: "networkidle", timeout: 30000 });
  try {
    await page.waitForFunction(
      () => document.getElementById("content")?.style.display !== "none",
      { timeout: 10000 },
    );
  } catch (_) {}
  // Wait for GPX fetch → climb detection → blue polyline to render on the map.
  try {
    await page.waitForFunction(
      () => {
        const card = document.getElementById("longest-climb-card");
        return card && card.style.display !== "none" && (card.querySelector(".v")?.textContent || "").length > 0;
      },
      { timeout: 15000 },
    );
  } catch (_) { console.warn("  climb card did not appear — taking screenshot anyway"); }
  // Allow map tiles at the zoomed-in climb view to load.
  try {
    await page.waitForFunction(
      () => {
        const loading = document.querySelectorAll(".leaflet-tile:not(.leaflet-tile-loaded)");
        const loaded  = document.querySelectorAll(".leaflet-tile-loaded");
        return loaded.length > 0 && loading.length === 0;
      },
      { timeout: 10000 },
    );
  } catch (_) {}
  await page.evaluate(() => new Promise((r) => setTimeout(r, 600)));
  await page.evaluate(() => {
    const mapEl = document.getElementById("map") || document.querySelector(".leaflet-container");
    if (mapEl) mapEl.scrollIntoView({ block: "center" });
  });
  await page.evaluate(() => new Promise((r) => setTimeout(r, 400)));
  await shot(page, "activity-detail-climbing");

  // ── Targeted: per-climb "Climbing analysis" gradient profile chart ─────────────
  // Same Magene sample; the profile box renders once climbs are detected. Crop to
  // just the chart section so the feature reads clearly in the docs.
  console.log("→ activity-detail-climb-profile");
  try {
    await page.waitForFunction(
      () => {
        const box = document.getElementById("climb-profile-box");
        return box && box.style.display !== "none" && box.querySelector("#svg-climbprof polygon");
      },
      { timeout: 15000 },
    );
    const box = page.locator("#climb-profile-box");
    await box.scrollIntoViewIfNeeded();
    await page.evaluate(() => new Promise((r) => setTimeout(r, 300)));
    const file = path.join(outDir, "activity-detail-climb-profile.png");
    await box.screenshot({ path: file });
    console.log(`  saved ${file}`);
  } catch (_) {
    console.warn("  climb-profile box did not render — skipping that screenshot");
  }

  // ── Offline mode (phone viewport, router unreachable) ────────────────────────
  // Service workers are only active on secure origins; http://localhost counts.
  // Visit the pages online first so the service worker caches them, then go offline.
  console.log("→ offline mode screenshots");
  const offCtx = await browser.newContext({
    viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, serviceWorkers: "allow",
  });
  try {
    const op = await offCtx.newPage();
    const prime = async (url) => {
      await op.goto(url, { waitUntil: "networkidle", timeout: 30000 });
      await op.evaluate(() => navigator.serviceWorker.ready.then(() => true));
      await op.reload({ waitUntil: "networkidle" });
    };
    await prime(`http://${HOST}:${PORT}/strava/index.html`);
    await prime(`${BASE}/index.html`);
    await prime(`${BASE}/bike.html`);
    await offCtx.setOffline(true);

    await op.reload({ waitUntil: "domcontentloaded" });
    await op.waitForSelector("#offline-bar", { timeout: 20000 });
    await waitBikeReady(op);
    await shot(op, "offline-bike-service");

    await op.goto(`${BASE}/index.html`, { waitUntil: "domcontentloaded" });
    await op.waitForSelector("#offline-bar", { timeout: 20000 });
    await op.waitForSelector("#board tbody tr", { timeout: 10000 });
    await shot(op, "offline-my-activities");
  } catch (e) {
    console.warn(`  offline screenshots failed: ${e.message}`);
  } finally {
    await offCtx.close();
  }

} finally {
  await browser.close();
}
