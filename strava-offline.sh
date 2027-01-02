# strava-offline.sh — sourced by strava-render-pages.sh (My Activities / HealthSync)
# and by strava-leaderboard-html.sh (club leaderboard).
# Writes $WEB_DIR/sw.js (service worker) and $WEB_DIR/offline.js (shared client
# script) so the pages stay readable when the router is unreachable (phone off
# the home Wi-Fi). Service workers need a secure context, so this only takes
# effect when the pages are opened over https:// (see README "Offline access").
# Quoted heredocs: nothing is shell-expanded.
# Variable required from caller: WEB_DIR.

cat > "$WEB_DIR/sw.js" <<'JS'
/* StatsServiceBook offline service worker. The browser installs a new version whenever
   this file changes; bump CACHE only when old entries become unusable (it drops the
   activity details saved for offline use). */
var CACHE = 'ssb-offline-v1', TILES = 'ssb-tiles-v1', TIMEOUT = 4000, SOFT = 1500, CGI_SOFT = 5000, MAX_TILES = 600;
var LEAFLET = [
  'https://unpkg.com/leaflet@1.9.4/dist/leaflet.css',
  'https://unpkg.com/leaflet@1.9.4/dist/leaflet.js',
  'https://unpkg.com/leaflet.heat@0.2.0/dist/leaflet-heat.js'
];
// Same-origin shell; entries that do not exist for this scope (e.g. activity.html
// in the club leaderboard dir) are simply skipped.
var SHELL = ['./', 'activity.html', 'bike.html', 'stats.html', 'year.html', 'heatmap.html', 'monthly.html',
  'data-quality.html', 'offline.js', 'manifest.webmanifest', 'icon-192.png', 'icon-512.png', 'activities.json', 'heatmap.json', 'drive-status.json',
  '/cgi-bin/bike-service', '/cgi-bin/bike-assign', '/cgi-bin/ride-goals'];
// My Activities (/strava/me/) links to the club leaderboard one level up. That page is
// outside this worker's scope, so pre-cache it here (shared cache) for the offline link.
if (/\/me\/sw\.js$/.test(self.location.pathname)) SHELL.push('../');
var CGI_READ =/^\/cgi-bin\/(bike-service|bike-assign|ride-goals)$/;
var SKIP = /\.(log)$|-running$|sync-status\.json$|sync-live/;
var CROSS = /(^|\.)(unpkg\.com|tile\.openstreetmap\.org|basemaps\.cartocdn\.com)$/;

// One cache entry per page: index.html is the same page as ./ and activity.html?id=N
// the same page as activity.html, so a fresh copy always replaces the old one.
function keyFor(url) {
  var u = new URL(url, self.location.href);
  u.hash = '';
  if (u.pathname.indexOf('/cgi-bin/') !== 0) u.search = '';
  u.pathname = u.pathname.replace(/\/index\.html$/, '/');
  return u.href;
}

self.addEventListener('install', function (e) {
  e.waitUntil(caches.open(CACHE).then(function (c) {
    var jobs = SHELL.map(function (u) {
      return fetch(u, { cache: 'reload' }).then(function (r) { if (r.ok) return c.put(keyFor(u), r); }).catch(function () {});
    }).concat(LEAFLET.map(function (u) {
      return fetch(u, { mode: 'cors' }).then(function (r) { if (r.ok) return c.put(u, r); }).catch(function () {});
    }));
    return Promise.all(jobs);
  }).then(function () { return self.skipWaiting(); }));
});

self.addEventListener('activate', function (e) {
  e.waitUntil(caches.keys().then(function (ks) {
    return Promise.all(ks.filter(function (k) { return /^ssb-/.test(k) && k !== CACHE && k !== TILES; })
      .map(function (k) { return caches.delete(k); }));
  }).then(function () { return self.clients.claim(); }));
});

// Tell open pages the router answered, so they can drop a false "offline" banner.
var lastOnlineMsg = 0;
function notifyOnline() {
  var now = Date.now();
  if (now - lastOnlineMsg < 5000) return;
  lastOnlineMsg = now;
  self.clients.matchAll().then(function (cs) {
    cs.forEach(function (c) { c.postMessage({ ssb: 'online' }); });
  });
}

// Once the router has failed to answer, serve straight from the cache for a while
// instead of making every request wait out TIMEOUT. One throttled background
// request keeps checking whether the router is back.
var offlineUntil = 0, lastProbe = 0, OFFLINE_FOR = 20000;
function markOffline() { offlineUntil = Date.now() + OFFLINE_FOR; }
function routerLooksDown() { return self.navigator.onLine === false || Date.now() < offlineUntil; }

// Tell open pages that the router has a newer copy of something they may be showing.
function tellUpdated(key) {
  return self.clients.matchAll().then(function (cs) {
    cs.forEach(function (c) { c.postMessage({ ssb: 'updated', url: key }); });
  });
}
function sigOf(r) { return r.headers.get('ETag') || r.headers.get('Last-Modified') || r.headers.get('Content-Length') || ''; }
function differs(a, b) {
  return Promise.all([a.text(), b.text()]).then(function (t) { return t[0] !== t[1]; });
}

// bg collects what must outlive the answer: bg.p (background work, kept alive with
// waitUntil because Android stops an idle worker quickly) and bg.served (the cached
// copy the page already got, compared with the router's answer once that arrives).
function fetchFresh(req, c, hard, bg) {
  var ctl = new AbortController(), t = setTimeout(function () { ctl.abort(); }, hard || TIMEOUT);
  var key = keyFor(req.url);
  var res = fetch(req.url, { signal: ctl.signal, cache: 'no-cache', credentials: 'same-origin' })
    .then(function (r) { clearTimeout(t); offlineUntil = 0; notifyOnline(); return r; },
      function (err) { clearTimeout(t); markOffline(); throw err; });
  // Registered before any other consumer, so the clones are taken from an unread body.
  bg.p = res.then(function (r) {
    if (!r.ok) return;
    var s = bg.served, mine = s && s.copy ? r.clone() : null;
    return c.put(key, r.clone()).then(function () {
      if (!s) return false;
      return mine ? differs(s.copy, mine) : s.sig !== sigOf(r);
    }).then(function (changed) { if (changed) return tellUpdated(key); });
  }).catch(function () {});
  return res;
}

function networkFirst(req, bg) {
  var path = new URL(req.url).pathname, cgi = path.indexOf('/cgi-bin/') === 0;
  // Pages and CGI answers are small and carry no reliable ETag: compare their text.
  function serve(m) {
    bg.served = { sig: sigOf(m), copy: cgi || req.mode === 'navigate' ? m.clone() : null };
    return m;
  }
  return caches.open(CACHE).then(function (c) {
    // offline.js asks for a guaranteed fresh copy after it has seen a change:
    // never answer that one from the cache, and store it before replying.
    if (req.headers.get('X-SSB-Fresh')) {
      return fetchFresh(req, c, 20000, bg).then(function (r) { return bg.p.then(function () { return r; }); });
    }
    return c.match(keyFor(req.url)).then(function (m) {
      if (routerLooksDown()) {
        if (!m) return fetchFresh(req, c, 0, bg);
        var now = Date.now();
        serve(m);
        if (now - lastProbe > 8000) { lastProbe = now; fetchFresh(req, c, 0, bg).catch(function () {}); }
        return m;
      }
      if (!m) return fetchFresh(req, c, 8000, bg);   // nothing cached: must wait for the router
      // Cached copy exists: give the router SOFT ms, then answer from the cache while
      // the request keeps running in the background and refreshes the cache. CGI data gets
      // longer: the bike page writes back what it read, so an old copy is a last resort.
      return new Promise(function (resolve) {
        var done = false;
        function finish(r) { if (!done) { done = true; clearTimeout(soft); resolve(r); } }
        var soft = setTimeout(function () { if (!done) finish(serve(m)); }, cgi ? CGI_SOFT : SOFT);
        fetchFresh(req, c, 6000, bg).then(finish, function () { finish(m); });
      });
    });
  });
}

// A sync rewrites the data behind every page, and an update of the scripts the pages
// themselves. Renew all saved copies, one at a time to go easy on the router.
function refreshShell() {
  return caches.open(CACHE).then(function (c) {
    return SHELL.reduce(function (prev, u) {
      return prev.then(function () {
        var key = keyFor(u), page = /(\/|\.html|\.js)$/.test(key);
        return Promise.all([c.match(key), fetch(u, { cache: 'no-cache', credentials: 'same-origin' })]).then(function (x) {
          var old = x[0], r = x[1];
          if (!r.ok) return;
          var mine = page && old ? r.clone() : null;
          return c.put(key, r).then(function () { return mine ? differs(old, mine) : false; })
            .then(function (changed) { if (changed) return tellUpdated(key); });
        }).catch(function () {});
      });
    }, Promise.resolve());
  });
}
self.addEventListener('message', function (e) {
  if (e.data && e.data.ssb === 'refresh-shell') e.waitUntil(refreshShell());
});

function cacheFirst(req, name) {
  return caches.open(name).then(function (c) {
    return c.match(req).then(function (m) {
      if (m) return m;
      return fetch(req).then(function (r) {
        if (r.ok || r.type === 'opaque') {
          c.put(req, r.clone());
          if (name === TILES) c.keys().then(function (ks) {
            for (var i = 0; i < ks.length - MAX_TILES; i++) c.delete(ks[i]);
          });
        }
        return r;
      });
    });
  });
}

self.addEventListener('fetch', function (e) {
  var req = e.request;
  if (req.method !== 'GET') return;
  var u = new URL(req.url);
  if (u.origin !== self.location.origin) {
    if (CROSS.test(u.hostname)) e.respondWith(cacheFirst(req, /unpkg/.test(u.hostname) ? CACHE : TILES));
    return;
  }
  if (u.pathname.indexOf('/cgi-bin/') === 0 && !CGI_READ.test(u.pathname)) return;
  if (SKIP.test(u.pathname) || /\/sw\.js$/.test(u.pathname)) return;
  var bg = { p: null, served: null }, answer = networkFirst(req, bg);
  e.respondWith(answer);
  e.waitUntil(answer.then(function () { return bg.p; }, function () {}));
});
JS

cat > "$WEB_DIR/offline.js" <<'JS'
/* StatsServiceBook offline helper: registers the service worker, detects whether
   the router is reachable, shows a banner and disables write controls while it is
   not. Pages may set window.OFFLINE_CFG = { rw: "<selector of write controls>",
   keep: "<selector of rw matches that stay enabled>",
   busy: function () { return true while a reload would lose the user's work },
   noReload: true (never reload this page automatically) } before loading this file. */
(function () {
  var cfg = window.OFFLINE_CFG || {}, off = false, bar = null, timer = null;
  var rawFetch = window.fetch ? window.fetch.bind(window) : null;
  if (!rawFetch || location.protocol === 'file:') return;

  // Installable web app: add manifest + theme + iOS icon tags once per page.
  if (!document.querySelector('link[rel="manifest"]') && document.head) {
    [['link', { rel: 'manifest', href: 'manifest.webmanifest' }],
     ['link', { rel: 'apple-touch-icon', href: 'icon-192.png' }],
     ['meta', { name: 'theme-color', content: '#fc4c02' }],
     ['meta', { name: 'mobile-web-app-capable', content: 'yes' }],
     ['meta', { name: 'apple-mobile-web-app-capable', content: 'yes' }]].forEach(function (t) {
      var el = document.createElement(t[0]);
      for (var k in t[1]) el.setAttribute(k, t[1][k]);
      document.head.appendChild(el);
    });
  }

  if ('serviceWorker' in navigator && window.isSecureContext)
    navigator.serviceWorker.register('sw.js').then(function (reg) {
      // An installed app is resumed, not reopened, for days: look for a new version then too.
      var last = Date.now();
      document.addEventListener('visibilitychange', function () {
        if (document.hidden || Date.now() - last < 3600000) return;
        last = Date.now();
        reg.update().catch(function () {});
      });
    }).catch(function () {});

  // What this page was drawn from: watched = data files and the signature of the copy
  // shown (which may be an old one from the cache), used = every address read.
  var watched = {}, used = {}, preloaded = {}, soonTimer = null;
  function absUrl(input) {
    try { var u = new URL(typeof input === 'string' ? input : input.url, location.href); u.hash = ''; return u.href; }
    catch (e) { return ''; }
  }
  function isData(url) {
    var p = new URL(url).pathname;
    function ends(s) { return p.slice(-s.length) === s; }
    return ends('/activities.json') || ends('/heatmap.json') || (p.indexOf('/details/') >= 0 && ends('.json'));
  }
  function sigOf(r) {
    return (r.headers.get('ETag') || '').replace('W/', '') || r.headers.get('Last-Modified') || r.headers.get('Content-Length') || '';
  }
  function noteLoaded(url, r) {
    if (!url || (r && !r.ok)) return;
    used[url] = 1;
    if (!isData(url)) return;
    if (r) watched[url] = sigOf(r);
    else if (!(url in watched)) watched[url] = '';   // failed to load: anything is newer
    clearTimeout(soonTimer);
    soonTimer = setTimeout(checkData, 2000);
  }

  // Safety net: while offline, writes fail immediately and visibly.
  window.fetch = function (input, init) {
    var m = String((init && init.method) || (input && input.method) || 'GET').toUpperCase();
    if (off && m !== 'GET' && m !== 'HEAD')
      return Promise.reject(new Error('Offline: router unreachable, changes are disabled'));
    var url = m === 'GET' ? absUrl(input) : '';
    if (url && preloaded[url]) { var ready = preloaded[url]; delete preloaded[url]; return Promise.resolve(ready); }
    return rawFetch(input, init).then(function (r) { if (url) noteLoaded(url, r); return r; },
      function (e) { if (m === 'GET') { noteLoaded(url, null); probeSoon(); } throw e; });
  };

  var css = document.createElement('style');
  css.textContent = '#offline-bar{position:fixed;left:0;right:0;bottom:0;z-index:99999;background:#b45309;color:#fff;' +
    'font:600 .85rem system-ui,Arial,sans-serif;padding:.5rem .8rem;text-align:center}' +
    '.offline-disabled{opacity:.45;cursor:not-allowed!important}';
  (document.head || document.documentElement).appendChild(css);

  function showBar(v) {
    if (v && !bar && document.body) {
      bar = document.createElement('div');
      bar.id = 'offline-bar';
      bar.textContent = 'Offline – router unreachable. Showing saved data; saving is disabled.';
      document.body.appendChild(bar);
      // Reserve room so the fixed banner never covers the last lines of the page.
      document.body.style.paddingBottom = (bar.offsetHeight + 8) + 'px';
    } else if (!v && bar) { bar.remove(); bar = null; document.body.style.paddingBottom = ''; }
  }

  function apply() {
    var els = [];
    if (cfg.rw) {
      els = [].filter.call(document.querySelectorAll(cfg.rw), function (el) {
        return !(cfg.keep && el.matches(cfg.keep));
      });
    }
    if (off) {
      els.forEach(function (el) {
        if (el.hasAttribute('data-off')) return;
        el.setAttribute('data-off', el.disabled ? '1' : '0');
        el.disabled = true;
        el.classList.add('offline-disabled');
      });
    } else {
      [].forEach.call(document.querySelectorAll('[data-off]'), function (el) {
        el.disabled = el.getAttribute('data-off') === '1';
        el.removeAttribute('data-off');
        el.classList.remove('offline-disabled');
      });
    }
  }

  // The pages reveal #leaderboard-link after a HEAD request to ../, which the service
  // worker never intercepts, so it fails offline. Show the link when the club page is cached.
  function showClubLink() {
    var el = document.getElementById('leaderboard-link');
    if (!el || el.style.display === '' || !window.caches) return;
    caches.match(new URL('../', location.href).href, { ignoreSearch: true })
      .then(function (m) { if (m) el.style.display = ''; });
  }

  function setOffline(v) {
    if (v === off) return;
    off = v;
    document.documentElement.classList.toggle('offline', v);
    showBar(v);
    apply();
    if (v && document.readyState !== 'loading') showClubLink();
    window.dispatchEvent(new CustomEvent('routerstatus', { detail: { offline: v } }));
  }
  window.isRouterOffline = function () { return off; };

  // A slow router must not look offline: allow a generous timeout and only declare
  // offline after two failed probes in a row (navigator.onLine === false is trusted).
  var fails = 0;
  function probe() {
    if (navigator.onLine === false) { fails = 2; setOffline(true); return; }
    var ctl = new AbortController(), t = setTimeout(function () { ctl.abort(); }, 8000);
    // HEAD is never intercepted by the service worker, so this reflects the real network.
    rawFetch('offline.js', { method: 'HEAD', cache: 'no-store', signal: ctl.signal })
      .then(function (r) { clearTimeout(t); fails = r.ok ? 0 : fails + 1; if (r.ok || fails >= 2) setOffline(!r.ok); else setTimeout(probe, 2000); })
      .catch(function () { clearTimeout(t); if (++fails >= 2) setOffline(true); else setTimeout(probe, 2000); });
  }
  if ('serviceWorker' in navigator)
    navigator.serviceWorker.addEventListener('message', function (e) {
      if (e.data && e.data.ssb === 'online') { fails = 0; setOffline(false); }
      if (e.data && e.data.ssb === 'updated') onUpdated(e.data.url);
    });
  function probeSoon() { clearTimeout(timer); timer = setTimeout(probe, 300); }

  window.addEventListener('online', probe);
  window.addEventListener('offline', function () { setOffline(true); });
  document.addEventListener('visibilitychange', function () { if (!document.hidden) probe(); });
  setInterval(function () { if (!document.hidden) probe(); }, 20000);

  // Auto-refresh. Every data file the page was drawn from is compared with the router's
  // current one by a cheap HEAD (ETag / Last-Modified / size): shortly after loading, every
  // 60 s while visible and whenever the app is reopened. Comparing with the copy actually
  // shown matters: after a slow start the page may have been drawn from the cache.
  // A page with window.onDataChanged redraws in place; any other page is reloaded, but
  // not while the user is busy with it.
  var wasOff = false, POLL_MS = 60000, toast = null;
  var checking = false, again = false, retries = 0, needPage = false, needData = false, lastInput = 0, edited = [];
  function showToast(msg) {
    if (!document.body) return;
    if (!toast) {
      toast = document.createElement('div');
      toast.id = 'data-toast';
      toast.style.cssText = 'position:fixed;right:.8rem;top:.8rem;z-index:99998;background:#166534;color:#fff;' +
        'font:600 .8rem system-ui,Arial,sans-serif;padding:.4rem .7rem;border-radius:6px;opacity:0;transition:opacity .3s';
      document.body.appendChild(toast);
    }
    toast.textContent = msg;
    toast.style.opacity = '1';
    setTimeout(function () { if (toast) toast.style.opacity = '0'; }, 4000);
  }
  function store(kind, k, v) {
    try { if (v === undefined) return window[kind].getItem(k); window[kind].setItem(k, v); } catch (e) {}
    return null;
  }

  ['pointerdown', 'keydown', 'wheel', 'touchmove'].forEach(function (n) {
    window.addEventListener(n, function () { lastInput = Date.now(); }, { capture: true, passive: true });
  });
  document.addEventListener('input', function (e) {
    var el = e.target;
    if (el && /^(INPUT|TEXTAREA)/.test(el.tagName) && !/^(checkbox|radio|range)/.test(el.type) && edited.indexOf(el) < 0) edited.push(el);
  }, true);
  function userBusy() {
    if (cfg.busy && cfg.busy()) return true;
    if (Date.now() - lastInput < 10000) return true;
    return edited.some(function (el) { return el.isConnected && el.offsetParent && el.value !== ''; });
  }

  // tag identifies what made the reload necessary; the same reason never reloads twice,
  // so a server with inconsistent headers cannot cause a reload loop.
  function reloadPage(tag) {
    var k = 'ssb-reload:' + location.pathname + location.search;
    var last = (store('sessionStorage', k) || '').split('\n');
    if (tag ? last[1] === tag : Date.now() - Number(last[0]) < 60000) return false;
    store('sessionStorage', k, Date.now() + '\n' + tag);
    store('sessionStorage', 'ssb-reloaded', '1');
    if (typeof window.onBeforeDataReload === 'function') { try { window.onBeforeDataReload(); } catch (e) {} }
    location.reload();
    return true;
  }

  // The service worker answered from its cache and the router's copy turned out different.
  function onUpdated(url) {
    if (cfg.noReload) return;
    var me = (location.origin + location.pathname).replace('/index.html', '/');
    if (url === me || url === new URL('offline.js', location.href).href) needPage = true;
    else if (used[url] && url.indexOf('/cgi-bin/') > 0) needData = true;
    else if (!(url in watched)) return;
    checkData();
  }

  function timed(url, init, ms) {
    var ctl = new AbortController(), t = setTimeout(function () { ctl.abort(); }, ms);
    init.signal = ctl.signal;
    return rawFetch(url, init).then(function (r) { clearTimeout(t); return r; }, function (e) { clearTimeout(t); throw e; });
  }
  function head(url) {
    return timed(url, { method: 'HEAD', cache: 'no-store' }, 8000).then(function (r) {
      var age = (Date.parse(r.headers.get('Date')) - Date.parse(r.headers.get('Last-Modified'))) / 1000;
      return { url: url, sig: r.ok ? sigOf(r) : '', age: age };
    }, function () { return null; });
  }

  // After a sync, have the service worker renew its copies of all the other pages too.
  // A file younger than 2 minutes means the sync may still be writing pages: next check.
  function renewOthers(h) {
    var sw = navigator.serviceWorker && navigator.serviceWorker.controller;
    if (!sw || !h.sig || h.age < 120 || h.url !== new URL('activities.json', location.href).href) return;
    var k = 'ssb-shell:' + h.url;
    if (store('localStorage', k) === h.sig) return;
    store('localStorage', k, h.sig);
    sw.postMessage({ ssb: 'refresh-shell' });
  }

  function refresh(changed) {
    var hook = typeof window.onDataChanged === 'function';
    if (!hook && cfg.noReload) return;
    if ((!hook || needPage) && userBusy()) { setTimeout(checkData, 15000); return; }
    // Download complete fresh copies first: a failure leaves the page as it is, and the
    // next check tries again.
    return Promise.all(changed.map(function (h) {
      return timed(h.url, { cache: 'no-cache', headers: { 'X-SSB-Fresh': '1' } }, 25000).then(function (r) {
        if (!r.ok) throw new Error('HTTP ' + r.status);
        return r.clone().arrayBuffer().then(function () { return r; });
      });
    })).then(function (rs) {
      function accept() { changed.forEach(function (h) { watched[h.url] = h.sig; }); needData = needPage = false; }
      if (!hook || needPage) {
        // Something may have been opened while the download was running.
        if (userBusy()) { setTimeout(checkData, 15000); return; }
        var tag = needPage || needData ? '' : changed.map(function (h) { return h.url + ' ' + h.sig; }).join(' ');
        if (!reloadPage(tag)) accept();
        return;
      }
      changed.forEach(function (h, i) { preloaded[h.url] = rs[i]; });
      return Promise.resolve(window.onDataChanged()).then(function () {
        accept();
        showToast('Data updated');
      }).then(function () { preloaded = {}; }, function () { preloaded = {}; });
    }).catch(function () {});
  }

  function checkData() {
    if (off || document.hidden) return;
    if (checking) { again = true; return; }
    var urls = Object.keys(watched);
    if (!urls.length && !needPage && !needData) return;
    checking = true;
    Promise.all(urls.map(head)).then(function (hs) {
      hs = hs.filter(Boolean);
      // Right after the phone wakes up Wi-Fi may not be ready: try again shortly.
      if (urls.length && !hs.length) { if (retries++ < 3) setTimeout(checkData, 3000); return; }
      retries = 0;
      hs.forEach(renewOthers);
      var changed = hs.filter(function (h) { return h.sig && h.sig !== watched[h.url]; });
      // Back online: a redraw is cheap and also picks up data read from the CGIs.
      if (wasOff) { wasOff = false; if (typeof window.onDataChanged === 'function') needData = true; }
      if (changed.length || needPage || needData) return refresh(changed);
    }).catch(function () {}).then(function () {
      checking = false;
      if (again) { again = false; checkData(); }
    });
  }
  window.addEventListener('routerstatus', function (e) { if (e.detail.offline) wasOff = true; else checkData(); });
  document.addEventListener('visibilitychange', function () { if (!document.hidden) { retries = 0; checkData(); } });
  window.addEventListener('pageshow', function (e) { if (e.persisted) checkData(); });
  setInterval(checkData, POLL_MS);

  document.addEventListener('DOMContentLoaded', function () {
    if (store('sessionStorage', 'ssb-reloaded') === '1') { store('sessionStorage', 'ssb-reloaded', ''); showToast('Data updated'); }
    if (off) showBar(true);
    showClubLink();   // don't wait for the offline probe: a cached club page is enough
    if (cfg.rw && window.MutationObserver) {
      var pend = false;
      new MutationObserver(function () {
        if (!off || pend) return;
        pend = true;
        requestAnimationFrame(function () { pend = false; apply(); });
      }).observe(document.body, { childList: true, subtree: true });
    }
    // First probe after the page's own requests have had a chance to finish.
    setTimeout(probe, 2000);
  });
})();
JS

# --- Installable web app (PWA): manifest + icons ----------------------------------
# offline.js injects <link rel="manifest"> so the pages need no per-file edits.
# Caller may set PWA_NAME / PWA_SHORT_NAME / PWA_THEME (leaderboard does); defaults suit My Activities.
_pwa_name="${PWA_NAME:-My Activities}"
_pwa_theme="${PWA_THEME:-#fc4c02}"
_pwa_short="${PWA_SHORT_NAME:-Activities}"
jq -n --arg n "$_pwa_name" --arg s "$_pwa_short" --arg c "$_pwa_theme" '{
  name: $n, short_name: $s, start_url: "./", scope: "./", display: "standalone",
  background_color: "#111111", theme_color: $c,
  icons: [
    {src: "icon-192.png", sizes: "192x192", type: "image/png", purpose: "any"},
    {src: "icon-512.png", sizes: "512x512", type: "image/png", purpose: "any"},
    {src: "icon-512.png", sizes: "512x512", type: "image/png", purpose: "maskable"}
  ]
}' > "$WEB_DIR/manifest.webmanifest"

# Chrome/Android only accepts PNG icons (192 + 512) for installability. These are
# 1-bit palette PNGs (orange square, three white bars; full-bleed, glyph inside the
# maskable safe zone) written byte-exact with printf octal escapes: no extra tools.
printf '\211\120\116\107\015\012\032\012\000\000\000\015\111\110\104\122\000\000\000\300\000\000\000\300\001\003\000\000\000\150\022\376\104\000\000\000\006\120\114\124\105\374\114\002\377\377\377\360\203\073\174\000\000\000\061\111\104\101\124\170\332\355\311\061\022\000\020\020\004\101\367\163\136\276\002\271\000\211\252\356\160\246\065\000\270\125\111\067\214\223\121\311\060\214\315\130\325\060\214\067\003\340\133\023\131\060\245\347\034\210\203\112\000\000\000\000\111\105\116\104\256\102\140\202' > "$WEB_DIR/icon-192.png"
printf '\211\120\116\107\015\012\032\012\000\000\000\015\111\110\104\122\000\000\002\000\000\000\002\000\001\003\000\000\000\316\266\106\271\000\000\000\006\120\114\124\105\374\114\002\377\377\377\360\203\073\174\000\000\000\153\111\104\101\124\170\332\355\314\261\011\000\100\010\300\100\367\137\132\341\373\027\354\004\357\372\044\002\000\000\000\000\000\000\000\000\000\000\356\312\307\300\300\300\300\300\300\300\300\300\300\300\300\300\300\340\027\032\030\030\030\030\030\030\030\030\030\030\030\030\030\030\364\241\201\201\201\201\201\201\201\201\201\201\201\201\201\201\201\201\201\201\201\201\201\301\356\001\000\000\000\000\000\000\000\000\023\005\207\040\202\013\012\256\353\072\000\000\000\000\111\105\116\104\256\102\140\202' > "$WEB_DIR/icon-512.png"

log "wrote $WEB_DIR/sw.js, offline.js, manifest.webmanifest and icon-192.png/icon-512.png"
