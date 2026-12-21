/* Niggun Android bridge. Bundled into the APK only (never deployed to play.sh774.uk).
 * Loaded before app.js. When window.NiggunNative (the Kotlin JavascriptInterface) exists it:
 *  - provides audio-element look-alikes ("track" and "radio") that play through the native
 *    Media3 ExoPlayer service (notification, lock screen, Bluetooth, screen-off playback),
 *  - routes navigator.mediaSession metadata / actions to the native session,
 *  - native share sheet, status/navigation bar colours that follow the theme,
 *  - window.NIGGUN_SITE so share / email links point at https://play.sh774.uk.
 */
(function () {
  "use strict";
  var N = window.NiggunNative;
  if (!N) return;
  var API = String(N.apiBase() || "https://play.sh774.uk").replace(/\/$/, "");
  window.NIGGUN_SITE = API; /* Bundled UI runs from file://, so root-relative /api/ fetches must go to the live site. */ var _origFetch = window.fetch.bind(window); window.fetch = function (input, init) { try { var u = typeof input === "string" ? input : (input && input.url); var _u = u || ""; if (/\/api\/relay(?:[?#]|$)/.test(_u)) return Promise.resolve(new Response(JSON.stringify({ relay: false, available: false }), { status: 200, headers: { "Content-Type": "application/json" } })); var _sm = _u.match(/\/api\/sources\?[^#]*[?&]id=([A-Za-z0-9_-]{11})/) || _u.match(/\/api\/sources\?id=([A-Za-z0-9_-]{11})/); if (_sm) return Promise.resolve(new Response(JSON.stringify({ id: _sm[1], sources: [{ url: "niggun-yt:" + _sm[1], via: "YouTube direct" }] }), { status: 200, headers: { "Content-Type": "application/json" } })); if (u && u.charAt(0) === "/" && u.charAt(1) !== "/") { var absUrl = API + u; return _origFetch(typeof input === "string" ? absUrl : new Request(absUrl, input), init); } } catch (e) {} try { var _u = typeof input === "string" ? input : ((input && input.url) || ""); if (/\/api\/relay(?:[?#]|$)/.test(_u)) return Promise.resolve(new Response(JSON.stringify({ relay: false, available: false }), { status: 200, headers: { "Content-Type": "application/json" } })); var _sm = _u.match(/\/api\/sources\?[^#]*[?&]id=([A-Za-z0-9_-]{11})/) || _u.match(/\/api\/sources\?id=([A-Za-z0-9_-]{11})/); if (_sm) return Promise.resolve(new Response(JSON.stringify({ id: _sm[1], sources: [{ url: "niggun-yt:" + _sm[1], via: "YouTube direct" }] }), { status: 200, headers: { "Content-Type": "application/json" } })); } catch (e) {} return _origFetch(input, init); };
  window.NIGGUN_NATIVE = true;
  try { document.documentElement.classList.add("native-android"); } catch (e) {}

  /* Streaming source (Android app only). v1.0.9 (owner 2026-11-30): the app never streams from the Niggun server
     (Oracle relay); YouTube-backed songs always start with YouTube direct from the phone, then Invidious and the
     other non-relay sources. __niggunStreamSrc is kept for older callers and always answers "youtube". */
  window.NIGGUN_YT_DIRECT = typeof N.ytDirect === "function";
  window.__niggunStreamSrc = function () { return "youtube"; };

  // Relative and app-origin URLs belong to the live site (API, icons used as artwork).
  function abs(u) {
    if (!u) return "";
    u = String(u);
    if (/\/api\/audio\//.test(u) || /^https?:\/\/audio\.sh774\.uk\//i.test(u)) return ""; // Android abs(): never the Niggun relay; latest_version passes through
    if (/^data:/i.test(u) || /^blob:/i.test(u) || /^niggun-yt:/.test(u)) return u; if (/^\/\//.test(u)) return "https:" + u; // niggun-yt:<id> = YouTube audio fetched by the phone itself
    try {
      var x = new URL(u, location.href);
      if (x.origin === location.origin) return API + x.pathname + x.search;
      return x.href;
    } catch (e) { return u; }
  }

  /* ---------- audio element look-alike backed by native ExoPlayer ---------- */
  var chans = {};
  function NativeAudio(ch, el) {
    this._ch = ch; this._el = el; this._src = ""; this._seq = 0;
    this._paused = true; this._t = 0; this._tAt = 0; this._dur = NaN; this._vol = 1;
    this._ready = false; this._ended = false; this._ls = {};
    this.preload = "auto"; this.playsInline = true;
  }
  var P = NativeAudio.prototype;
  P.addEventListener = function (type, fn) { (this._ls[type] = this._ls[type] || []).push(fn); };
  P.removeEventListener = function (type, fn) { var a = this._ls[type]; if (!a) return; var i = a.indexOf(fn); if (i >= 0) a.splice(i, 1); };
  P._emit = function (type) {
    var a = (this._ls[type] || []).slice(), ev = { type: type, target: this, currentTarget: this };
    for (var i = 0; i < a.length; i++) { try { a[i].call(this, ev); } catch (e) { setTimeout(function (err) { throw err; }.bind(null, e)); } }
    var h = this["on" + type]; if (typeof h === "function") { try { h.call(this, ev); } catch (e) {} }
  };
  P._native = function () { return this._src && !/^data:/i.test(this._src); };
  Object.defineProperty(P, "src", {
    get: function () { return this._src; },
    set: function (v) {
      v = v == null ? "" : String(v);
      this._src = v; this._ready = false; this._ended = false; this._dur = NaN; this._t = 0; this._tAt = Date.now();
      var wasPlaying = !this._paused; this._paused = true;
      if (v && !/^data:/i.test(v)) this._seq = N.load(this._ch, abs(v));
      else if (this._seq) { N.stop(this._ch, this._seq); this._seq = 0; }
      if (wasPlaying) this._emit("pause");
    },
  });
  Object.defineProperty(P, "currentSrc", { get: function () { return this._src; } });
  Object.defineProperty(P, "paused", { get: function () { return this._paused; } });
  Object.defineProperty(P, "ended", { get: function () { return this._ended; } });
  Object.defineProperty(P, "readyState", { get: function () { return this._ready ? 4 : 0; } });
  Object.defineProperty(P, "duration", { get: function () { return this._dur; } });
  Object.defineProperty(P, "seekable", { get: function () { var d = isFinite(this._dur) ? this._dur : 0; return { length: d > 0 ? 1 : 0, start: function () { return 0; }, end: function () { return d; } }; } });
  Object.defineProperty(P, "buffered", { get: function () { var d = isFinite(this._dur) ? this._dur : 0; return { length: d > 0 ? 1 : 0, start: function () { return 0; }, end: function () { return d; } }; } });
  Object.defineProperty(P, "currentTime", {
    get: function () {
      var t = this._t;
      if (!this._paused && this._ready) t += (Date.now() - this._tAt) / 1000;
      if (isFinite(this._dur)) t = Math.min(t, this._dur);
      return Math.max(0, t);
    },
    set: function (s) {
      s = +s || 0; this._t = s; this._tAt = Date.now(); this._ended = false;
      if (this._native() && this._seq) N.seek(this._ch, this._seq, Math.round(s * 1000));
    },
  });
  Object.defineProperty(P, "volume", {
    get: function () { return this._vol; },
    set: function (v) { this._vol = Math.max(0, Math.min(1, +v)); N.setVolume(this._vol); },
  });
  P.load = function () {};
  P.canPlayType = function () { return "maybe"; }; // ExoPlayer plays mp3/m4a/webm/ogg and HLS natively
  P.setAttribute = function (k, v) { if (k === "src") this.src = v; };
  P.getAttribute = function (k) { return k === "src" ? this._src : null; };
  P.hasAttribute = function (k) { return k === "src" ? !!this._src : false; };
  P.removeAttribute = function (k) { if (k === "src") this.src = ""; };
  P.play = function () {
    if (!this._native()) return Promise.resolve();
    this._ended = false; this._tAt = Date.now();
    N.play(this._ch, this._seq);
    if (this._paused) { this._paused = false; this._emit("play"); }
    return Promise.resolve();
  };
  P.pause = function () {
    if (this._native() && this._seq) N.pause(this._ch, this._seq);
    if (!this._paused) { this._t = this.currentTime; this._tAt = Date.now(); this._paused = true; this._emit("pause"); }
  };
  // native -> JS
  P._on = function (type, a, b) {
    switch (type) {
      case "ready":
        this._dur = a >= 0 ? a / 1000 : NaN;
        if (window.__niggunExpectedDur > 30 && this._dur > window.__niggunExpectedDur * 1.4) this._dur = window.__niggunExpectedDur;
        if (!this._ready) { this._ready = true; this._emit("loadedmetadata"); this._emit("durationchange"); this._emit("canplay"); this._emit("canplaythrough"); }
        break;
      case "pos":
        this._t = a / 1000; this._tAt = Date.now();
        if (b >= 0) { this._dur = b / 1000; if (window.__niggunExpectedDur > 30 && this._dur > window.__niggunExpectedDur * 1.4) { this._t = this._t * window.__niggunExpectedDur / this._dur; this._dur = window.__niggunExpectedDur; } }
        this._emit("timeupdate");
        break;
      case "playing":
        this._tAt = Date.now();
        if (this._paused) { this._paused = false; this._emit("play"); }
        this._emit("playing");
        break;
      case "paused":
        if (!this._paused) { this._t = a >= 0 ? a / 1000 : this.currentTime; this._tAt = Date.now(); this._paused = true; this._emit("pause"); }
        break;
      case "waiting": this._emit("waiting"); break;
      case "ended":
        this._ended = true; this._t = isFinite(this._dur) ? this._dur : this._t;
        if (!this._paused) { this._paused = true; this._emit("pause"); }
        this._emit("ended");
        break;
      case "error": this._paused = true; this._emit("error"); break;
    }
  };
  window.__niggunAudio = function (ch, el) { var a = new NativeAudio(ch, el); chans[ch] = a; return a; };
  window.__niggunNativeEvent = function (ch, seq, type, a, b) {
    var c = chans[ch];
    if (!c || seq !== c._seq) return;
    c._on(type, a, b);
  };

  /* ---------- MediaSession -> native session (notification / lock screen / Bluetooth) ---------- */
  if (typeof window.MediaMetadata !== "function") window.MediaMetadata = function (o) { o = o || {}; this.title = o.title || ""; this.artist = o.artist || ""; this.album = o.album || ""; this.artwork = o.artwork || []; };
  var handlers = {}, md = null, podSkip = false;
  var ms = {
    playbackState: "none",
    setActionHandler: function (a, f) {
      handlers[a] = f || null;
      // v53: podcast episode (seek back/forward handlers, no previous/next) -> native skip -15/+30 buttons
      var pod = !!(handlers.seekbackward && handlers.seekforward && !handlers.nexttrack && !handlers.previoustrack);
      if (pod !== podSkip && N.setSkipMode) { podSkip = pod; try { N.setSkipMode(pod); } catch (e) {} }
    },
    setPositionState: function (state) { try { if (state && state.duration > 30) { window.__niggunExpectedDur = state.duration; if (N.setExpectedDuration) N.setExpectedDuration(state.duration); } } catch (e) {} },
  };
  Object.defineProperty(ms, "metadata", {
    get: function () { return md; },
    set: function (m) {
      md = m;
      try { var art = ""; try { var aw = (m && m.artwork) || []; var best = null, bestN = -1; for (var i = 0; i < aw.length; i++) { var mm = String((aw[i] && aw[i].sizes) || "").match(/(\d+)x(\d+)/); var nn = mm ? (+mm[1]) * (+mm[2]) : i; if (aw[i] && aw[i].src && nn >= bestN) { best = aw[i]; bestN = nn; } } art = best && best.src; } catch (e2) {} N.setMetadata(String((m && m.title) || ""), String((m && m.artist) || ""), String((m && m.album) || ""), abs(art || "/icon-512.png")); } catch (e) {}
    },
  });
  try { Object.defineProperty(navigator, "mediaSession", { value: ms, configurable: true }); } catch (e) {}
  window.__niggunAction = function (a) { var f = handlers[a]; if (!f) return false; try { f({ action: a }); } catch (e) {} return true; };

  /* ---------- share sheet ---------- */
  try {
    Object.defineProperty(navigator, "share", { configurable: true, value: function (d) { d = d || {}; N.share(String(d.title || ""), String(d.text || ""), String(d.url || "")); return Promise.resolve(); } });
  } catch (e) {}

  /* ---------- system bars follow the page colours ---------- */
  function rgb(s) { var m = /rgba?\(([^)]+)\)/.exec(s || ""); if (!m) return null; var p = m[1].split(/[ ,\/]+/).filter(Boolean).map(parseFloat); return { r: p[0], g: p[1], b: p[2], a: p.length > 3 ? p[3] : 1 }; }
  function hex(c) { return "#" + [c.r, c.g, c.b].map(function (v) { v = Math.round(Math.max(0, Math.min(255, v))); return (v < 16 ? "0" : "") + v.toString(16); }).join(""); }
  function over(top, base) { if (!top || top.a === 0) return base; var a = top.a; return { r: top.r * a + base.r * (1 - a), g: top.g * a + base.g * (1 - a), b: top.b * a + base.b * (1 - a), a: 1 }; }
  var lastBars = "";
  function syncBars() {
    try {
      if (!document.body) return;
      var bg = rgb(getComputedStyle(document.body).backgroundColor) || { r: 255, g: 255, b: 255, a: 1 };
      if (bg.a === 0) bg = rgb(getComputedStyle(document.documentElement).backgroundColor) || { r: 255, g: 255, b: 255, a: 1 };
      var nav = bg, tabs = document.getElementById("tabs");
      if (tabs && tabs.offsetParent !== null) nav = over(rgb(getComputedStyle(tabs).backgroundColor), bg);
      var key = hex(bg) + hex(nav);
      if (key !== lastBars) { lastBars = key; N.setBars(hex(bg), hex(nav)); }
    } catch (e) {}
  }
  function startBars() {
    syncBars();
    try { new MutationObserver(syncBars).observe(document.documentElement, { attributes: true, attributeFilter: ["data-theme", "class", "style"] }); } catch (e) {}
    try { matchMedia("(prefers-color-scheme: dark)").addEventListener("change", function () { setTimeout(syncBars, 50); }); } catch (e) {}
    setInterval(syncBars, 2500);
  }
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", startBars); else startBars();
})();

window.__niggunOpenPlayer=function(){try{var b=document.querySelector('[aria-label="Open player"]');if(b){b.click();return true;}var m=document.querySelector('#mini');if(m){m.click();return true;}}catch(e){}return false;};

window.__niggunDebug=function(m){try{var d=document.getElementById('niggun-debug');if(!d){d=document.createElement('div');d.id='niggun-debug';d.style.cssText='position:fixed;left:8px;top:60px;z-index:2147483647;background:rgba(0,0,0,.88);color:#0f0;font:12px monospace;padding:8px;border-radius:8px;max-width:92vw;word-break:break-all;pointer-events:none;white-space:pre-wrap';(document.documentElement||document.body).appendChild(d);}d.textContent=(d.textContent?d.textContent+"\n":"")+m;d.textContent=d.textContent.split("\n").slice(-6).join("\n");}catch(e){}};
/* 1.0.10: never open a YouTube video window/PiP in the audio app */
try{var killYt=function(){try{document.querySelectorAll('iframe[src*="youtube.com"],iframe[src*="youtu.be"],video').forEach(function(e){if(e.tagName==="VIDEO"&&e.closest&&e.closest('#niggun-debug'))return;e.remove();});}catch(e){}};new MutationObserver(killYt).observe(document.documentElement,{childList:true,subtree:true});setInterval(killYt,1000);}catch(e){}
