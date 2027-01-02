import http from "node:http";
import { test, expect } from "./coverage-fixture.mjs";
import { URLS, BASE } from "./test-urls.mjs";

// Service workers need a secure context; http://localhost qualifies, so the same
// behaviour that needs https:// on the router can be verified here.

// Visit a page until the service worker controls it (first load installs it,
// the reload is the first controlled load).
async function primed(page, url) {
  await page.goto(url);
  await page.evaluate(() => navigator.serviceWorker.ready.then(() => true));
  await page.reload();
  await page.waitForFunction(() => !!navigator.serviceWorker.controller);
}

test.use({ serviceWorkers: "allow" });

test.describe("offline mode", () => {
  test("service worker registers for the my-activities scope", async ({ page }) => {
    await page.goto(URLS.dash);
    const scope = await page.evaluate(() =>
      navigator.serviceWorker.ready.then((r) => r.scope),
    );
    expect(scope).toBe(BASE + "/");
  });

  test("both page trees are installable (manifest linked, valid, icon served)", async ({ page, request }) => {
    for (const [url, name] of [[URLS.dash, "My Activities"], [BASE.replace(/\/me$/, "") + "/", "Club Leaderboard"]]) {
      await page.goto(url);
      const href = await page.locator('link[rel="manifest"]').getAttribute("href");
      expect(href).toBe("manifest.webmanifest");
      const m = await (await request.get(new URL(href, page.url()).href)).json();
      expect(m.name).toBe(name);
      expect(m.display).toBe("standalone");
      for (const sz of ["192x192", "512x512"]) {
        const ic = m.icons.find((i) => i.sizes === sz && i.type === "image/png");
        expect(ic, `PNG icon ${sz}`).toBeTruthy();
        const res = await request.get(new URL(ic.src, page.url()).href);
        expect(res.ok()).toBe(true);
        expect((await res.body()).subarray(1, 4).toString()).toBe("PNG");
      }
    }
  });

  test("a single failed reachability probe does not show the offline banner", async ({ page }) => {
    let heads = 0;
    await page.route("**/offline.js", (route) => {
      if (route.request().method() === "HEAD" && heads++ === 0) return route.abort();
      return route.continue();
    });
    await page.goto(URLS.dash);
    await expect.poll(() => heads, { timeout: 15000 }).toBeGreaterThanOrEqual(2);
    await expect(page.locator("#offline-bar")).toHaveCount(0);
  });

  test("two consecutive failed probes show the offline banner", async ({ page }) => {
    await page.route("**/offline.js", (route) =>
      route.request().method() === "HEAD" ? route.abort() : route.continue(),
    );
    await page.goto(URLS.dash);
    await expect(page.locator("#offline-bar")).toBeVisible({ timeout: 15000 });
  });

  test("dashboard still renders activities when the router is unreachable", async ({ page, context }) => {
    await primed(page, URLS.dash);
    await expect(page.locator("#board tbody tr").first()).toBeVisible();
    await context.setOffline(true);
    await page.reload();
    await expect(page.locator("#board tbody tr").first()).toBeVisible();
    await expect(page.locator("#offline-bar")).toBeVisible();
    await context.setOffline(false);
  });

  test("bike-assign dropdowns are disabled offline and re-enabled online", async ({ page, context }) => {
    await primed(page, URLS.dash);
    await context.setOffline(true);
    await page.reload();
    const sel = page.locator("select.bike-sel").first();
    await expect(sel).toBeDisabled();
    await context.setOffline(false);
    await page.evaluate(() => window.dispatchEvent(new Event("online")));
    await expect(page.locator("#offline-bar")).toHaveCount(0);
    await expect(sel).toBeEnabled();
  });

  test("bike page is readable offline but write buttons are disabled", async ({ page, context }) => {
    await primed(page, URLS.bike);
    await expect(page.locator(".tab").first()).toBeVisible();
    await context.setOffline(true);
    await page.reload();
    await expect(page.locator(".tab").first()).toBeVisible();
    await expect(page.locator("#offline-bar")).toBeVisible();
    await expect(page.locator(".tab.add")).toBeDisabled();
    // selecting a bike tab is read-only and must stay usable
    await expect(page.locator(".tab:not(.add)").first()).toBeEnabled();
    await context.setOffline(false);
  });

  test("writes are rejected client-side while offline", async ({ page, context }) => {
    await primed(page, URLS.bike);
    await context.setOffline(true);
    await page.reload();
    await expect(page.locator("#offline-bar")).toBeVisible();
    const msg = await page.evaluate(() =>
      fetch("/cgi-bin/bike-service", { method: "POST", body: "{}" }).then(
        () => "sent",
        (e) => e.message,
      ),
    );
    expect(msg).toMatch(/Offline/);
    await context.setOffline(false);
  });

  test("an already opened activity detail stays available offline", async ({ page, context }) => {
    await primed(page, URLS.activity);
    await expect(page.locator("#content")).toBeVisible();
    await context.setOffline(true);
    await page.reload();
    await expect(page.locator("#content")).toBeVisible();
    await expect(page.locator("#name")).not.toHaveText("");
    await context.setOffline(false);
  });

  test("offline banner reserves space so it does not cover page content on a phone", async ({ page, context }) => {
    await page.setViewportSize({ width: 390, height: 844 });
    await primed(page, URLS.dash);
    await context.setOffline(true);
    await page.reload();
    await expect(page.locator("#offline-bar")).toBeVisible();
    const { barH, pad } = await page.evaluate(() => ({
      barH: document.getElementById("offline-bar").offsetHeight,
      pad: parseFloat(getComputedStyle(document.body).paddingBottom) || 0,
    }));
    expect(barH).toBeGreaterThan(0);
    expect(pad).toBeGreaterThanOrEqual(barH);
    // Back online: the reserved space is released together with the banner.
    await context.setOffline(false);
    await page.evaluate(() => window.dispatchEvent(new Event("online")));
    await expect(page.locator("#offline-bar")).toHaveCount(0);
    expect(await page.evaluate(() => document.body.style.paddingBottom)).toBe("");
  });

  test("club leaderboard link stays visible on My Activities pages offline", async ({ page, context }) => {
    // Only My Activities is visited: its service worker must pre-cache the club page itself.
    await primed(page, URLS.dash);
    await context.setOffline(true);
    await page.reload();
    // Must appear right away, not only after the probe has shown the offline banner.
    await expect(page.locator("#leaderboard-link")).toBeVisible({ timeout: 3000 });
    await expect(page.locator("#offline-bar")).toHaveCount(0);
    await page.locator("#leaderboard-link").click();
    await expect(page).toHaveURL(URLS.club.replace(/index\.html$/, ""));
    await context.setOffline(false);
  });

  // page.route cannot see requests made by a service worker, so with the SW
  // controlling the page the refetch would never be counted in `gets`. Block the
  // SW here; the data-refresh logic under test does not depend on it.
  test.describe("auto-refresh signature check", () => {
    test.use({ serviceWorkers: "block" });
  for (const [label, url] of [["my activities", "dash"], ["stats", "stats"], ["club leaderboard", "club"]]) {
    test(`${label} reloads its data when a sync rewrites activities.json`, async ({ page }) => {
      let etag = "v1", heads = 0, gets = 0;
      await page.route("**/activities.json", async (route) => {
        const req = route.request();
        if (req.method() === "HEAD") {
          heads++;
          return route.fulfill({ status: 200, headers: { etag, "content-length": "1" }, body: "" });
        }
        gets++;
        // GET and HEAD must carry the same signature, as on a real server.
        const res = await route.fetch();
        return route.fulfill({ response: res, headers: { ...res.headers(), etag } });
      });
      await page.goto(URLS[url]);
      await expect.poll(() => heads, { timeout: 10000 }).toBeGreaterThanOrEqual(1); // baseline
      const getsBefore = gets;
      // Unchanged signature: a check must not reload anything.
      await page.evaluate(() => document.dispatchEvent(new Event("visibilitychange")));
      await expect.poll(() => heads, { timeout: 5000 }).toBeGreaterThanOrEqual(2);
      expect(gets).toBe(getsBefore);
      // New signature: the page refetches and shows the toast.
      etag = "v2";
      await page.evaluate(() => document.dispatchEvent(new Event("visibilitychange")));
      await expect(page.locator("#data-toast")).toHaveText("Data updated", { timeout: 10000 });
      expect(gets).toBeGreaterThan(getsBefore);
    });
  }
  });

  test("dashboard keeps its sport filter across an auto-refresh", async ({ page }) => {
    let etag = "v1";
    await page.route("**/activities.json", async (route) => {
      if (route.request().method() === "HEAD")
        return route.fulfill({ status: 200, headers: { etag, "content-length": "1" }, body: "" });
      const res = await route.fetch();
      return route.fulfill({ response: res, headers: { ...res.headers(), etag } });
    });
    await page.goto(URLS.dash);
    await expect(page.locator("#board tbody tr").first()).toBeVisible();
    const opts = await page.locator("#sport option").evaluateAll((o) => o.map((x) => x.value));
    const pick = opts.find((v) => v !== "all" && v !== (opts.includes("Ride") ? "Ride" : "all"));
    test.skip(!pick, "sample data has a single sport");
    await page.selectOption("#sport", pick);
    await page.waitForTimeout(3500); // baseline
    etag = "v2";
    await page.evaluate(() => document.dispatchEvent(new Event("visibilitychange")));
    await expect(page.locator("#data-toast")).toHaveText("Data updated", { timeout: 10000 });
    await expect(page.locator("#sport")).toHaveValue(pick);
  });

  test("club leaderboard is available offline", async ({ page, context }) => {
    await primed(page, URLS.club);
    await context.setOffline(true);
    await page.reload();
    await expect(page.locator("body")).not.toBeEmpty();
    await expect(page.locator("#offline-bar")).toBeVisible();
    await context.setOffline(false);
  });
});

// A proxy in front of the test server plays the router: it can answer slowly (phone that
// has just woken up), and serve rewritten files. page.route() cannot do this, because it
// does not see what the service worker itself requests.
async function startRouter() {
  const target = new URL(BASE);
  const st = { delay: 0, version: "v1", edit: {}, log: [] };
  const server = http.createServer((req, res) => {
    const path = req.url.split("?")[0];
    st.log.push(req.method + " " + path);
    const chunks = [];
    req.on("data", (c) => chunks.push(c)).on("end", () => {
      const headers = { ...req.headers, host: target.host };
      for (const h of ["if-none-match", "if-modified-since", "accept-encoding"]) delete headers[h];
      const up = http.request(
        { host: target.hostname, port: target.port, path: req.url, method: req.method, headers },
        (r) => {
          const body = [];
          r.on("data", (c) => body.push(c)).on("end", () => {
            let out = Buffer.concat(body);
            const h = { ...r.headers };
            delete h["content-length"];
            delete h["transfer-encoding"];
            delete h["last-modified"];
            const edit = st.edit[path];
            if (edit && req.method === "GET") out = Buffer.from(edit(out.toString()));
            if (/\.json$/.test(path)) h.etag = '"' + st.version + '"';
            // HEAD stays fast: this is the case where the page is old but the check is not.
            setTimeout(() => { res.writeHead(r.statusCode, h); res.end(out); }, req.method === "GET" ? st.delay : 0);
          });
        },
      );
      up.on("error", () => res.destroy());
      up.end(Buffer.concat(chunks));
    });
  });
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  st.origin = "http://localhost:" + server.address().port;
  st.close = () => { server.closeAllConnections(); return new Promise((r) => server.close(r)); };
  return st;
}
const rename = (name) => (t) => {
  const d = JSON.parse(t);
  d.activities.forEach((a) => { a.name = name; });
  return JSON.stringify(d);
};

test.describe("updates in the installed app", () => {
  let router;
  test.beforeEach(async () => { router = await startRouter(); });
  test.afterEach(async () => { await router.close(); });

  test("a page drawn from the cache after a slow start is replaced by the new data", async ({ page }) => {
    await primed(page, router.origin + "/strava/me/");
    await expect(page.locator("#board tbody tr").first()).toBeVisible();
    router.version = "v2";
    router.edit["/strava/me/activities.json"] = rename("Synced overnight");
    router.delay = 2500; // longer than the worker's 1.5 s: the old copy is shown first
    await page.reload();
    await expect(page.locator("#board tbody tr").first()).toBeVisible();
    await expect(page.locator("#board")).not.toContainText("Synced overnight");
    await expect(page.locator("#board")).toContainText("Synced overnight", { timeout: 15000 });
  });

  test("new page code is picked up although the old page was served first", async ({ page }) => {
    await primed(page, router.origin + "/strava/me/");
    router.edit["/strava/me/"] = (t) => t.replace("</body>", '<i id="new-release">x</i></body>');
    router.delay = 2500;
    await page.reload();
    await expect(page.locator("#new-release")).toHaveCount(0);
    router.delay = 0;
    await expect(page.locator("#new-release")).toHaveCount(1, { timeout: 15000 });
  });

  test("a sync seen on one page renews the saved copies of the others", async ({ page }) => {
    await primed(page, router.origin + "/strava/me/");
    await page.waitForTimeout(4000); // first check done
    router.version = "v2";
    router.log.length = 0;
    await page.evaluate(() => document.dispatchEvent(new Event("visibilitychange")));
    for (const f of ["stats.html", "year.html", "bike.html", "activity.html", "heatmap.json"])
      await expect.poll(() => router.log.includes("GET /strava/me/" + f), { timeout: 15000 }).toBe(true);
  });

  test("offline activity page uses the newest saved code, not the one from installation", async ({ page }) => {
    await primed(page, router.origin + "/strava/me/activity.html?id=18784255013");
    router.edit["/strava/me/activity.html"] = (t) => t.replace("</body>", '<i id="new-release">x</i></body>');
    await page.reload();
    await expect(page.locator("#new-release")).toHaveCount(1);
    await page.waitForTimeout(500);
    await page.context().setOffline(true);
    await page.goto(router.origin + "/strava/me/activity.html?id=3");
    await expect(page.locator("#new-release")).toHaveCount(1);
    await page.context().setOffline(false);
  });
});

test.describe("auto-refresh on pages that are reloaded", () => {
  test.use({ serviceWorkers: "block" });
  let router;
  test.beforeEach(async () => { router = await startRouter(); });
  test.afterEach(async () => { await router.close(); });
  const loads = (p) => router.log.filter((l) => l === "GET /strava/me/" + p).length;

  for (const p of ["activity.html?id=18784255013", "bike.html", "data-quality.html"]) {
    test(p.split("?")[0] + " reloads once after a sync", async ({ page }) => {
      await page.goto(router.origin + "/strava/me/" + p);
      await page.waitForTimeout(3500);
      const file = p.split("?")[0];
      expect(loads(file)).toBe(1); // nothing changed: no reload
      router.version = "v2";
      await page.evaluate(() => document.dispatchEvent(new Event("visibilitychange")));
      await expect.poll(() => loads(file), { timeout: 10000 }).toBe(2);
      await expect(page.locator("#data-toast")).toHaveText("Data updated");
      await page.waitForTimeout(3500);
      expect(loads(file)).toBe(2); // and no reload loop
    });
  }

  test("bike page is not reloaded while a dialog is open", async ({ page }) => {
    await page.goto(router.origin + "/strava/me/bike.html");
    await page.waitForTimeout(3500);
    await page.locator(".tab.add").click();
    await expect(page.locator("#ovl")).toBeVisible();
    await page.locator("#b-name").fill("Half-typed name");
    await page.waitForTimeout(10500); // past the "recently touched" grace period
    router.version = "v2";
    await page.evaluate(() => document.dispatchEvent(new Event("visibilitychange")));
    await page.waitForTimeout(3000);
    expect(loads("bike.html")).toBe(1);
    await expect(page.locator("#b-name")).toHaveValue("Half-typed name");
  });

  test("heatmap redraws in place and keeps its period filter", async ({ page }) => {
    await page.goto(router.origin + "/strava/me/heatmap.html");
    await expect(page.locator("#count")).toContainText("activit");
    await page.selectOption("#period", "all");
    await page.waitForTimeout(3000);
    router.version = "v2";
    router.edit["/strava/me/heatmap.json"] = (t) => JSON.stringify(JSON.parse(t).concat(JSON.parse(t)));
    const before = await page.locator("#count").textContent();
    await page.evaluate(() => document.dispatchEvent(new Event("visibilitychange")));
    await expect(page.locator("#data-toast")).toHaveText("Data updated");
    expect(await page.locator("#count").textContent()).not.toBe(before);
    await expect(page.locator("#period")).toHaveValue("all");
    expect(loads("heatmap.html")).toBe(1);
  });
});
