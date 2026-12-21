// iOS 1.0.11: apply Android sync_web.mjs patches to the bundled web UI (Niggun/web).
// Adapted faithfully from adminsh774/niggun android/tools/sync_web.mjs (nativeYt path).
// Every patch must match exactly once; fails loudly if live web shape changes.
import { readFileSync, writeFileSync, existsSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
const out = join(dirname(fileURLToPath(import.meta.url)), "..", "Niggun", "web");
function patch(file, edits) {
  const p = join(out, file);
  let s = readFileSync(p, "utf8");
  for (const [from, to, n = 1] of edits) {
    const count = s.split(from).length - 1;
    if (count !== n) { console.error(`PATCH FAILED: ${file}: expected ${n} x ${JSON.stringify(from)}, found ${count}`); process.exit(1); }
    s = s.split(from).join(to);
  }
  writeFileSync(p, s);
}
patch("app.js", [
  ['const audio = $("#audio");', 'const audio = window.__niggunAudio ? window.__niggunAudio("track", $("#audio")) : $("#audio");'],
  ['const radioEl = $("#radio");', 'const radioEl = window.__niggunAudio ? window.__niggunAudio("radio", $("#radio")) : $("#radio");'],
  ['if ("serviceWorker" in navigator) {', 'if ("serviceWorker" in navigator && !window.NIGGUN_NATIVE) {'], // v50: service worker block (update bar) stays off in the app
  // ---- v1.0.9 (owner 2026-11-30): the Android app never streams from the Niggun Oracle relay. ----
  // No /api/audio (play, prefetch/warm, downloads), no "Niggun server" source, no /api/relay check.
  // YouTube-backed songs go through nativeYt() (appended below): YouTube direct from the phone (Kotlin YtDirect),
  // then Invidious (called from the phone), then the Worker's own mirror list (/api/sources, relay entries dropped),
  // then the YouTube player. Podcasts (tochen1), Chabad.org / Internet Archive / SoundCloud (xplay) and radio are
  // unchanged: they never used the relay. The web client (public/) is not touched.
  ['  directDownUntil: 0,\n', '  directDownUntil: 0,\n  relay: window.NIGGUN_NATIVE ? false : undefined, // Android app: the Niggun relay is never used\n'],
  ['getJSON("/api/relay", 6000).then((r) => { S.relay = !!r?.relay; if (S.relay) S.directDownUntil = 0; }).catch(() => {});',
   'if (!window.NIGGUN_NATIVE) getJSON("/api/relay", 6000).then((r) => { S.relay = !!r?.relay; if (S.relay) S.directDownUntil = 0; }).catch(() => {});'],
  // v51: YouTube-backed = a catalog song or a podcast episode with a YouTube copy (t.yt), as in the web client.
  // v52: podcast episodes (src tochen1) never take the YouTube path; anchors follow the web client's guard.
  ['  if (t.src !== "tochen1" && (!XSRC[t.src] || t.yt) && S.relay !== false && S.directDownUntil <= Date.now() && /^[\\w-]{11}$/.test(id)) return { url: `/api/audio/${id}`, via: "Niggun server", wait: 15000 };',
   '  if (window.NIGGUN_NATIVE && t.src !== "tochen1" && (!XSRC[t.src] || t.yt) && /^[\\w-]{11}$/.test(id)) return null; // Android app: nativeYt() picks the source, never the relay\n  if (!window.NIGGUN_NATIVE && t.src !== "tochen1" && (!XSRC[t.src] || t.yt) && S.relay !== false && S.directDownUntil <= Date.now() && /^[\\w-]{11}$/.test(id)) return { url: `/api/audio/${id}`, via: "Niggun server", wait: 15000 };'],
  ['if (!t || preUrl(nid) || store.videoMode || IS_DESKTOP) return;', 'if (!t || preUrl(nid) || store.videoMode || IS_DESKTOP || (window.NIGGUN_NATIVE && t.src !== "tochen1" && (!XSRC[t.src] || t.yt))) return;'],
  ['if (S.relay === false || store.videoMode || IS_DESKTOP) return;', 'if (window.NIGGUN_NATIVE || S.relay === false || store.videoMode || IS_DESKTOP) return; // Android app: no warm fetches to /api/audio'],
  ['if (n < 0 || n === S.cur || !nid || S.relay === false || !/^[\\w-]{11}$/.test(nid)) return;', 'if (window.NIGGUN_NATIVE || n < 0 || n === S.cur || !nid || S.relay === false || !/^[\\w-]{11}$/.test(nid)) return;'],
  // /api/sources answers with the relay (/api/audio) while the Worker has it on: never use that entry in the app
  ['      const s = r?.sources?.[0] || (await invidiousSources(nid))[0];', '      const s = (r?.sources || []).filter((x) => !(window.NIGGUN_NATIVE && /\\/api\\/audio\\//.test(x.url)))[0] || (await invidiousSources(nid))[0];'],
  ['  let srcs = res?.sources || [];', '  let srcs = (res?.sources || []).filter((x) => !(window.NIGGUN_NATIVE && /\\/api\\/audio\\//.test(x.url)));'],
  // downloads were already off in the app (no service worker: swReady() is false); YouTube songs never offer one
  ['  return !XSRC[t.src] && /^[\\w-]{11}$/.test(t.id) && !!S.relay;', '  return !window.NIGGUN_NATIVE && !XSRC[t.src] && /^[\\w-]{11}$/.test(t.id) && !!S.relay;'],
  ['const dlSrcUrl = (t) => (XSRC[t.src] ? `/api/xdl?id=${encodeURIComponent(t.id)}` : `/api/audio/${t.id}`);', 'const dlSrcUrl = (t) => (XSRC[t.src] ? `/api/xdl?id=${encodeURIComponent(t.id)}` : window.NIGGUN_NATIVE ? "about:blank" : `/api/audio/${t.id}`);'],
  ['  if (XSRC[t.src] && (!t.yt || t.src === "tochen1")) return playExtra(t, gen, startAt);', '  if (XSRC[t.src] && (!t.yt || t.src === "tochen1")) return playExtra(t, gen, startAt);\n  if (window.NIGGUN_NATIVE && !store.videoMode && /^[\\w-]{11}$/.test(t.id)) { setNote(""); if (await nativeYt(t, gen, startAt)) return; if (gen !== S.gen) return; if (bgNoAudio(gen)) return; setNote(tx("Mirrors unavailable · playing through YouTube (keep the screen on)")); return playYT(t, startAt, gen, true); }'],
  // v1.0.9: the Settings "Streaming source" row (Niggun server / YouTube) is gone from the app: only YouTube direct is left.
]);
writeFileSync(join(out, "app.js"), readFileSync(join(out, "app.js"), "utf8") + `
/* ---- Android app: YouTube-backed songs (appended by android/tools/sync_web.mjs) ----
   v1.0.9 (owner 2026-11-30): never the Niggun Oracle relay (/api/audio). In order: YouTube direct from the phone
   ("niggun-yt:<id>", resolved and fetched by Kotlin YtDirect just before it plays), then Invidious (called from the
   phone), then the Worker's own mirror list (/api/sources without relay entries; empty while the relay is on).
   false = all failed and playIndex falls back to the YouTube player. */
async function nativeYt(t, gen, startAt) {
  const tryOne = async (s) => {
    if (gen !== S.gen) return true;
    if (!s?.url || s.url.includes("/api/audio/") || s.url.includes("audio.sh774.uk")) return false; // never the relay
    stopYT(); stopHls();
    S.engine = "audio"; S.aLive = false;
    audio.src = s.url;
    if (startAt) try { audio.currentTime = startAt; } catch {}
    audio.play().catch(() => {});
    setSrc(s.via);
    const ok = await waitPlayable(audio, document.hidden ? 30000 : Math.max(s.wait || 0, s.url.startsWith("niggun-yt:") ? 20000 : 12000));
    if (gen !== S.gen) return true;
    if (ok) return true;
    audio.pause();
    return false;
  };
  if (await tryOne({ url: "niggun-yt:" + t.id, via: "YouTube (direct)", wait: 20000 })) return true;
  if (gen !== S.gen) return true;
  for (const s of await invidiousSources(t.id)) if (await tryOne(s)) return true;
  if (gen !== S.gen) return true;
  const r = await getJSON("/api/sources?id=" + t.id, 9000).catch(() => null);
  for (const s of (r?.sources || []).slice(0, 4)) if (await tryOne(s)) return true;
  return gen !== S.gen;
}
`);

if (existsSync(join(out, "account.js"))) patch("account.js", [
  ['const SITE = location.origin + "/";', 'const SITE = (window.NIGGUN_SITE || location.origin) + "/";'],
]);
const app = readFileSync(join(out, "app.js"), "utf8");
for (const needle of ["nativeYt", "__niggunAudio", "niggun-yt:"]) {
  if (!app.includes(needle)) { console.error("PATCH FAILED: app.js missing " + needle); process.exit(1); }
}
console.log("patched bundled web UI ->", out);
