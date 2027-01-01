import { test, expect } from "./coverage-fixture.mjs";
import { URLS, CGI } from "./test-urls.mjs";

// Settings page + /cgi-bin/config-edit. In the test container the CGI points at
// throw-away confs (test/run.sh): leaderboard + my are "edited" (differ from the
// template), healthsync is an untouched template -> hidden by default.
const ENDPOINT = `${CGI}/config-edit`;
const post = (body) =>
  fetch(ENDPOINT, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body),
  }).then((r) => r.json());
const getAll = () => fetch(ENDPOINT, { cache: "no-store" }).then((r) => r.json());
const field = (page, id, key) => page.locator(`#f-${id}-${key}`);
const openField = async (page, id, key) => {
  const input = field(page, id, key);
  await input.evaluate((el) => {
    const section = el.closest("details.sec");
    if (section) section.open = true;
  });
  return input;
};

test.describe("settings-cgi", () => {
  test("GET-schema-covers-all-sources-and-masks-secrets", async () => {
    const d = await getAll();
    expect(d.ok).toBe(true);
    expect(d.files.map((f) => f.id)).toEqual(["leaderboard", "my", "healthsync"]);
    const my = d.files.find((f) => f.id === "my");
    const tok = my.vars.find((v) => v.key === "STRAVA_REFRESH_TOKEN");
    expect(tok.secret).toBe(true);
    expect(tok.value).toBeNull();
    expect(tok.active).toBe(true);
    expect(JSON.stringify(d)).not.toContain("0000000000000000000000000000000000000000");
    expect(my.vars.find((v) => v.key === "STRAVA_MY_SOURCE").options).toEqual(["api", "scrape"]);
  });

  test("only-edited-sources-are-configured", async () => {
    const d = await getAll();
    const cfg = Object.fromEntries(d.files.map((f) => [f.id, f.configured]));
    expect(cfg.leaderboard).toBe(true);
    expect(cfg.my).toBe(true);
    expect(cfg.healthsync).toBe(false);
  });

  test("POST-roundtrip-and-validation", async () => {
    let r = await post({ file: "my", set: { STRAVA_MY_MAX_PAGES: "abc" }, unset: [] });
    expect(r.ok).toBe(false);
    expect(r.error).toContain("must be a number");
    r = await post({ file: "my", set: { STRAVA_MY_MAX_PAGES: "21" }, unset: [] });
    expect(r.ok).toBe(true);
    let v = (await getAll()).files.find((f) => f.id === "my").vars.find((x) => x.key === "STRAVA_MY_MAX_PAGES");
    expect(v.value).toBe("21");
    r = await post({ file: "my", set: { STRAVA_MY_MAX_PAGES: "20" }, unset: [] });
    expect(r.ok).toBe(true);
  });

  test("rejects-form-posts-and-unknown-keys", async () => {
    const f = await fetch(ENDPOINT, {
      method: "POST",
      headers: { "Content-Type": "text/plain" },
      body: JSON.stringify({ file: "my", set: { STRAVA_MY_MAX_PAGES: "1" }, unset: [] }),
    }).then((r) => r.json());
    expect(f.ok).toBe(false);
    expect((await post({ file: "my", set: { PATH: "/x" }, unset: [] })).ok).toBe(false);
  });

  test("reveal-returns-secret-only-on-request", async () => {
    const d = await fetch(`${ENDPOINT}?reveal=STRAVA_REFRESH_TOKEN&file=my`).then((r) => r.json());
    expect(d.ok).toBe(true);
    expect(d.value).toMatch(/^0+$/);
  });
});

test.describe("settings-page", () => {
  test.beforeEach(async ({ page }) => {
    // Clear once per tab (sessionStorage survives reload) so tests can verify persistence.
    await page.addInitScript(() => {
      if (!sessionStorage.getItem("__cleared")) {
        localStorage.removeItem("settingsVisibleSources");
        sessionStorage.setItem("__cleared", "1");
      }
    });
  });

  test("renders-configured-sources-and-hides-unused-one", async ({ page }) => {
    await page.goto(URLS.settings, { waitUntil: "networkidle" });
    await expect(page.getByRole("heading", { name: "Settings" })).toBeVisible();
    await expect(page.locator('.src[data-src="my"]')).toBeVisible();
    await expect(page.locator('.src[data-src="leaderboard"]')).toBeVisible();
    await expect(page.locator('.src[data-src="healthsync"]')).toBeHidden();
    await expect(page.locator("#chips .chip")).toHaveCount(3);
    await expect(page.locator("#chips .chip", { hasText: "HealthSync" })).toContainText("not configured");
  });

  test("settings-groups-collapse-and-search-opens-matches", async ({ page }) => {
    await page.goto(URLS.settings, { waitUntil: "networkidle" });
    const optional = page.locator('.src[data-src="my"] details.sec[data-section="Optional"]');
    await expect(optional).toHaveCount(1);
    expect(await optional.evaluate((el) => el.open)).toBe(false);
    await page.locator("#q").fill("birth year");
    await expect(field(page, "my", "STRAVA_MY_BIRTH_YEAR")).toBeVisible();
    expect(await optional.evaluate((el) => el.open)).toBe(true);
  });

  test("android-https-instructions-appear-when-ca-is-available", async ({ page }) => {
    await page.route("**/ca.crt", async (route) => {
      await route.fulfill({ status: 200, headers: { "content-type": "application/x-x509-ca-cert" } });
    });
    await page.goto(URLS.settings, { waitUntil: "networkidle" });
    const setup = page.locator("#android-https");
    await expect(setup).toBeVisible();
    await expect(setup.getByRole("link", { name: "Download the public CA certificate" })).toHaveAttribute("href", "ca.crt");
    await expect(setup).toContainText("uci set uhttpd.main.cert=");
    await expect(setup).toContainText("including LuCI");
  });

  test("source-toggle-shows-hidden-source-and-is-remembered", async ({ page }) => {
    await page.goto(URLS.settings, { waitUntil: "networkidle" });
    await page.locator("#chips .chip", { hasText: "HealthSync" }).locator("input").check();
    await expect(page.locator('.src[data-src="healthsync"]')).toBeVisible();
    await expect(await openField(page, "healthsync", "GOOGLE_REFRESH_TOKEN")).toBeVisible();
    await page.reload({ waitUntil: "networkidle" });
    await expect(page.locator('.src[data-src="healthsync"]')).toBeVisible();
    await page.locator("#chips .chip", { hasText: "Club leaderboard" }).locator("input").uncheck();
    await expect(page.locator('.src[data-src="leaderboard"]')).toBeHidden();
  });

  test("secret-is-masked-revealable-and-editable", async ({ page }) => {
    await page.goto(URLS.settings, { waitUntil: "networkidle" });
    const inp = await openField(page, "my", "STRAVA_REFRESH_TOKEN");
    await expect(inp).toHaveAttribute("type", "password");
    await expect(inp).toHaveValue("");
    await expect(inp).toHaveAttribute("placeholder", /set/);
    await expect(page.locator("#save-btn")).toBeDisabled();
    await inp.locator("xpath=..").locator(".reveal-btn").click();
    await expect(inp).toHaveAttribute("type", "text");
    await expect(inp).toHaveValue(/^0+$/);
    // revealing alone is not a change
    await expect(page.locator("#save-btn")).toBeDisabled();
    await inp.fill("new-secret-value");
    await expect(page.locator("#save-btn")).toBeEnabled();
    await expect(page.locator("#dirty")).toHaveText("1 unsaved change");
  });

  test("edit-save-reload-and-restore", async ({ page }) => {
    await page.goto(URLS.settings, { waitUntil: "networkidle" });
    const inp = await openField(page, "my", "STRAVA_MY_MAX_PAGES");
    await expect(inp).toHaveValue("20");
    await inp.fill("23");
    const reqPromise = page.waitForRequest((r) => r.url().endsWith("/cgi-bin/config-edit") && r.method() === "POST");
    await page.locator("#save-btn").click();
    const body = (await reqPromise).postDataJSON();
    expect(body).toEqual({ file: "my", set: { STRAVA_MY_MAX_PAGES: "23" }, unset: [] });
    await expect(page.locator("#msg")).toContainText("Saved");
    await expect(await openField(page, "my", "STRAVA_MY_MAX_PAGES")).toHaveValue("23");
    await expect(page.locator("#dirty")).toHaveText("No changes");
    await (await openField(page, "my", "STRAVA_MY_MAX_PAGES")).fill("20");
    await page.locator("#save-btn").click();
    await expect(page.locator("#msg")).toContainText("Saved");
  });

  test("invalid-value-shows-error-and-saves-nothing", async ({ page }) => {
    await page.goto(URLS.settings, { waitUntil: "networkidle" });
    await (await openField(page, "my", "STRAVA_MY_MAX_PAGES")).fill("many");
    await page.locator("#save-btn").click();
    await expect(page.locator("#msg")).toContainText("must be a number");
    await expect(page.locator("#msg")).toHaveClass(/err/);
    expect((await getAll()).files.find((f) => f.id === "my").vars.find((v) => v.key === "STRAVA_MY_MAX_PAGES").value).toBe("20");
  });

  test("unset-button-sends-unset-and-discard-reverts", async ({ page }) => {
    await page.goto(URLS.settings, { waitUntil: "networkidle" });
    await openField(page, "my", "STRAVA_MY_MAX_PAGES");
    const row = page.locator('.src[data-src="my"] .row', { has: page.locator("#f-my-STRAVA_MY_MAX_PAGES") });
    await row.locator(".unset-btn").click();
    await expect(page.locator("#dirty")).toHaveText("1 unsaved change");
    await expect(await openField(page, "my", "STRAVA_MY_MAX_PAGES")).toBeDisabled();
    await page.locator("#discard-btn").click();
    await expect(page.locator("#dirty")).toHaveText("No changes");
    await expect(await openField(page, "my", "STRAVA_MY_MAX_PAGES")).toBeEnabled();
  });

  test("long-text-values-wrap-and-are-fully-visible", async ({ page }) => {
    const long = Array.from({ length: 12 }, (_, i) => `Person Number${i}=Alias Name${i}`).join(",");
    expect((await post({ file: "leaderboard", set: { STRAVA_MERGE_ATHLETES: long }, unset: [] })).ok).toBe(true);
    try {
      await page.goto(URLS.settings, { waitUntil: "networkidle" });
      const ta = await openField(page, "leaderboard", "STRAVA_MERGE_ATHLETES");
      expect(await ta.evaluate((e) => e.tagName)).toBe("TEXTAREA");
      await expect(ta).toHaveValue(long);
      // nothing clipped: the box grew to its content
      expect(await ta.evaluate((e) => e.scrollHeight <= e.clientHeight + 2)).toBe(true);
      expect(await ta.evaluate((e) => e.clientHeight)).toBeGreaterThan(40);
      // Enter must not inject a newline into a single-line config value
      await ta.click();
      await page.keyboard.press("End");
      await page.keyboard.press("Enter");
      await expect(ta).toHaveValue(long);
    } finally {
      await post({ file: "leaderboard", set: {}, unset: ["STRAVA_MERGE_ATHLETES"] });
    }
  });

  test("buttons-have-explanatory-tooltips", async ({ page }) => {
    await page.goto(URLS.settings, { waitUntil: "networkidle" });
    for (const sel of ["#save-btn", "#discard-btn", '.src[data-src="my"] .sync-btn', "#f-my-STRAVA_REFRESH_TOKEN ~ .reveal-btn", "#f-my-STRAVA_MY_MAX_PAGES ~ .unset-btn", "#chips .chip"]) {
      const title = await page.locator(sel).first().getAttribute("title");
      expect(title && title.length > 40, `tooltip missing/too short on ${sel}: ${title}`).toBeTruthy();
    }
    await openField(page, "my", "STRAVA_MY_MAX_PAGES");
    const ub = page.locator("#f-my-STRAVA_MY_MAX_PAGES ~ .unset-btn");
    const before = await ub.getAttribute("title");
    await ub.click();
    expect(await ub.getAttribute("title")).not.toBe(before);
    expect(await ub.textContent()).toBe("↺");
  });

  test("unset-options-show-built-in-default-read-from-scripts", async ({ page }) => {
    const d = await getAll();
    const src = d.files.find((f) => f.id === "my").vars.find((v) => v.key === "STRAVA_MY_SOURCE");
    expect(src.codeDefault.value).toBe("api");
    await page.goto(URLS.settings, { waitUntil: "networkidle" });
    const row = page.locator('.src[data-src="my"] .row', { has: page.locator("#f-my-STRAVA_MY_SOURCE") });
    await expect(row.locator(".defnote")).toContainText("built-in default");
    await expect(row.locator(".defnote")).toContainText("api");
    await expect(page.locator("#f-my-STRAVA_MY_SOURCE option:checked")).toHaveText("(not set)");
    // a variable that IS set shows no default note
    await openField(page, "my", "STRAVA_MY_MAX_PAGES");
    const set = page.locator('.src[data-src="my"] .row', { has: page.locator("#f-my-STRAVA_MY_MAX_PAGES") });
    await expect(set.locator(".defnote")).toHaveCount(0);
  });

  test("progress-bar-runs-and-finishes-on-load", async ({ page }) => {
    await page.goto(URLS.settings, { waitUntil: "networkidle" });
    await expect(page.locator("#pbar")).toHaveCount(1);
    // finished: snapped to full width, then faded out
    await expect(page.locator("#pbar")).toHaveCSS("opacity", "0");
    expect(await page.locator("#pbar").evaluate((e) => e.style.width)).toBe("100%");
  });

  test("typed-controls-select-and-bool", async ({ page }) => {
    await page.goto(URLS.settings, { waitUntil: "networkidle" });
    const src = await openField(page, "my", "STRAVA_MY_SOURCE");
    expect(await src.evaluate((e) => e.tagName)).toBe("SELECT");
    expect(await src.locator("option").allTextContents()).toEqual(["(not set)", "api", "scrape"]);
    const prune = await openField(page, "my", "STRAVA_MY_PRUNE_DELETED");
    expect(await prune.evaluate((e) => e.tagName)).toBe("SELECT");
    await expect(prune).toHaveValue("1");
  });

  test("filter-narrows-rows", async ({ page }) => {
    await page.goto(URLS.settings, { waitUntil: "networkidle" });
    await page.locator("#q").fill("birth year");
    await expect(page.locator('.src[data-src="my"] .row:not(.hidden)')).toHaveCount(1);
    await expect(await openField(page, "my", "STRAVA_MY_BIRTH_YEAR")).toBeVisible();
    // underscores in names match spaces in the query
    await page.locator("#q").fill("max pages");
    await expect(await openField(page, "my", "STRAVA_MY_MAX_PAGES")).toBeVisible();
    await page.locator("#q").fill("zzz-no-such-setting");
    await expect(page.locator("#state")).toContainText("No settings match");
  });


  test("source-mode-switches-required-options", async ({ page }) => {
    await page.goto(URLS.settings, { waitUntil: "networkidle" });
    const id = await openField(page, "my", "STRAVA_CLIENT_ID");
    const cookie = await openField(page, "my", "STRAVA_SESSION_COOKIE");
    const src = await openField(page, "my", "STRAVA_MY_SOURCE");
    const rowOf = (k) => page.locator('.src[data-src="my"] .row', { has: page.locator(`#f-my-${k}`) });
    // default source = api: API credentials shown + marked required, cookie hidden
    await expect(id).toBeVisible();
    await expect(rowOf("STRAVA_CLIENT_ID").locator(".badge.req")).toBeVisible();
    await expect(cookie).toBeHidden();
    // switch to scrape: cookie appears (required), API credentials disappear
    await src.selectOption("scrape");
    await expect(cookie).toBeVisible();
    await expect(rowOf("STRAVA_SESSION_COOKIE").locator(".badge.req")).toBeVisible();
    await expect(id).toBeHidden();
    await expect(page.locator('.src[data-src="my"] .alert').filter({ hasText: "Still needed" })).toContainText("STRAVA_SESSION_COOKIE");
    // back to api
    await src.selectOption("api");
    await expect(id).toBeVisible();
    await expect(cookie).toBeHidden();
  });

  test("live-validation-flags-bad-values-and-blocks-save", async ({ page }) => {
    await page.goto(URLS.settings, { waitUntil: "networkidle" });
    const src = await openField(page, "my", "STRAVA_MY_SOURCE");
    const cookie = await openField(page, "my", "STRAVA_SESSION_COOKIE");
    const rowOf = (k) => page.locator('.src[data-src="my"] .row', { has: page.locator(`#f-my-${k}`) });
    await src.selectOption("scrape");
    await cookie.fill("_strava4_session=abcdefghijklmnopqrstuvwxyz");
    await expect(rowOf("STRAVA_SESSION_COOKIE").locator(".errmsg")).toContainText("paste only the cookie VALUE");
    await page.locator("#save-btn").click();
    await expect(page.locator("#msg")).toContainText("Not saved");
    await expect(page.locator("#msg")).toContainText("STRAVA_SESSION_COOKIE");
    // fixing the value clears the error
    await cookie.fill("sm7ds67uj17reet9k7k54l0q83gl3oua");
    await expect(rowOf("STRAVA_SESSION_COOKIE").locator(".errmsg")).toHaveText("");
    // numeric id: letters rejected
    await src.selectOption("api");
    await (await openField(page, "my", "STRAVA_CLIENT_ID")).fill("12ab");
    await expect(rowOf("STRAVA_CLIENT_ID").locator(".errmsg")).toContainText("digits only");
    await page.locator("#discard-btn").click();
  });
  test("dashboard-links-to-settings", async ({ page }) => {
    await page.goto(URLS.dash, { waitUntil: "networkidle" });
    expect(await page.getAttribute('.nav a[href="settings.html"]', "href")).toBe("settings.html");
  });
});

test.describe("settings-apply-paths", () => {
  const getMy = async () => (await getAll()).files.find((f) => f.id === "my");
  const waitIdle = async () => {
    for (let i = 0; i < 40; i++) {
      const s = await fetch(`${ENDPOINT}?apply_status=1`).then((r) => r.json());
      if (!s.running) return s;
      await new Promise((r) => setTimeout(r, 250));
    }
    throw new Error("apply did not finish");
  };

  test("path-fields-show-a-no-move-warning", async ({ page }) => {
    await page.goto(URLS.settings, { waitUntil: "networkidle" });
    const state = page.locator('.row:has(#f-my-STRAVA_MY_STATE_DIR) .pathwarn');
    await expect(state).toContainText("does not move your existing data");
    await expect(state).toContainText("Apply paths");
    const bike = page.locator('.row:has(#f-my-STRAVA_MY_BIKE_DATA) .pathwarn');
    await expect(bike).toContainText("copy it yourself");
    // not a path -> no warning
    await expect(page.locator('.row:has(#f-my-STRAVA_MY_MAX_PAGES) .pathwarn')).toHaveCount(0);
  });

  test("path-validation-and-relocates-flag", async () => {
    const my = await getMy();
    const v = my.vars.find((x) => x.key === "STRAVA_MY_STATE_DIR");
    expect(v.type).toBe("path");
    expect(v.relocates).toBe(true);
    expect(my.vars.find((x) => x.key === "STRAVA_MY_BIKE_DATA").relocates).toBe(false);
    let r = await post({ file: "my", set: { STRAVA_MY_STATE_DIR: "relative/dir" }, unset: [] });
    expect(r.ok).toBe(false);
    r = await post({ file: "my", set: { STRAVA_MY_STATE_DIR: "/a/../b" }, unset: [] });
    expect(r.ok).toBe(false);
  });

  test("apply-needs-a-pending-change-and-ignores-client-paths", async () => {
    await waitIdle();
    let r = await post({ action: "apply", file: "my", copy: true });
    expect(r.ok).toBe(false);
    expect(r.error).toContain("no path change is pending");
    r = await post({ action: "apply", file: "my", from: "/etc" });
    expect(r.ok).toBe(false);
  });

  test("changing-the-state-dir-then-apply-paths", async ({ page }) => {
    const orig = (await getMy()).vars.find((x) => x.key === "STRAVA_MY_STATE_DIR").value;
    const dest = "/tmp/ssb-apply-test-new";
    page.on("dialog", (d) => d.accept());
    await page.goto(URLS.settings, { waitUntil: "networkidle" });
    await expect(page.locator(".applybox")).toHaveCount(0);
    await (await openField(page, "my", "STRAVA_MY_STATE_DIR")).fill(dest);
    await page.locator("#save-btn").click();
    const box = page.locator('.src[data-src="my"] .applybox');
    await expect(box).toBeVisible();
    await expect(box).toContainText(orig);
    await expect(box).toContainText(dest);
    await expect(box.locator("input[type=checkbox]").first()).toBeChecked();
    await expect(box.locator("input[type=checkbox]").nth(1)).not.toBeChecked();
    await box.locator(".apply-btn").click();
    await expect(page.locator("#msg")).toContainText("Paths applied", { timeout: 20000 });
    await expect(page.locator(".applybox")).toHaveCount(0, { timeout: 10000 });
    expect((await getMy()).pending).toEqual([]);
    // restore the original value; clear the resulting pending record with a no-copy apply
    expect((await post({ file: "my", set: { STRAVA_MY_STATE_DIR: orig }, unset: [] })).ok).toBe(true);
    expect((await getMy()).pending.length).toBe(1);
    expect((await post({ action: "apply", file: "my" })).ok).toBe(true);
    await waitIdle();
    expect((await getMy()).pending).toEqual([]);
  });

  test("reverting-before-apply-drops-the-banner", async () => {
    const orig = (await getMy()).vars.find((x) => x.key === "STRAVA_MY_STATE_DIR").value;
    expect((await post({ file: "my", set: { STRAVA_MY_STATE_DIR: "/tmp/ssb-apply-test-x" }, unset: [] })).ok).toBe(true);
    expect((await getMy()).pending.length).toBe(1);
    expect((await post({ file: "my", set: { STRAVA_MY_STATE_DIR: orig }, unset: [] })).ok).toBe(true);
    expect((await getMy()).pending).toEqual([]);
  });
});
