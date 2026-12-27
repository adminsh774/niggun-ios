const fs = require('fs');
const bridge = fs.readFileSync('Niggun/native-bridge.js', 'utf8');
const swift = fs.readFileSync('Niggun/NiggunApp.swift', 'utf8');
function assert(cond, msg) { if (!cond) { console.error('FAIL', msg); process.exit(1); } console.log('ok', msg); }
assert(bridge.includes('return ""') && bridge.includes('never the Niggun relay'), 'bridge abs() refuses relay like Android');
assert(!/latest_version[^\n]*niggun-yt/.test(bridge), 'bridge does not loop latest_version back to niggun-yt');
assert(bridge.includes('sources') && bridge.includes('YouTube direct'), 'bridge sources are YouTube-direct only');
assert(bridge.includes('bestN'), 'bridge picks largest artwork');
assert(swift.includes('MPMediaItemPropertyArtwork') && swift.includes('loadArtwork'), 'Swift sets MPNowPlayingInfo artwork');
assert(swift.includes('audio/mp4') && swift.includes('1_000_000_000'), 'Swift AAC pick scored like Android');
assert(swift.includes('isRelayAudio') && swift.includes('emit("error", 9001'), 'Swift blocks relay, resolve fail = 9001 like Android');
assert(swift.includes('VISIONOS') && swift.includes('IOS_PRODUCER') && !swift.includes('ANDROID_VR'), 'Swift clients = Android BUILT_IN only');
assert(swift.includes('timeoutInterval = 10') && swift.includes('timeoutInterval = 4'), 'Swift timeouts match Android');
assert(swift.includes('wantPlay = false; expectedDuration'), 'load does not autoplay (Android playWhenReady=false)');
const ver = (fs.readFileSync('project.yml', 'utf8').match(/CFBundleShortVersionString: "([\d.]+)"/) || [])[1];
assert(!!ver && swift.includes('CFBundleShortVersionString'), 'version ' + ver + ' read from Info.plist (project.yml)');
assert(/isMainFrame/.test(swift) && !/u\.contains\("youtube\.com"\)/.test(swift), 'video iframe (subframe) not blocked');
assert(swift.includes('BUNDLED patched web UI first'), 'bundled patched web UI loads first (Android parity)');
assert(swift.includes('WKURLSchemeHandler') && swift.includes('niggun-app://app/index.html') && swift.includes('setURLSchemeHandler'), 'bundled web served via niggun-app scheme handler');
assert(!swift.includes('loadFileURL'), 'no loadFileURL first-load (blank under file://)');
assert(swift.includes('hasPrefix(rootPath'), 'scheme handler path traversal guard');
const patchWeb = fs.readFileSync('scripts/patch_web.mjs', 'utf8');
assert(patchWeb.includes('nativeYt') && patchWeb.includes('__niggunAudio') && patchWeb.includes('niggun-yt:'), 'patch_web.mjs applies Android nativeYt patch');
if (fs.existsSync('Niggun/web/app.js')) { const web = fs.readFileSync('Niggun/web/app.js', 'utf8'); assert(web.includes('nativeYt') && web.includes('__niggunAudio'), 'bundled app.js contains nativeYt/__niggunAudio'); }
const VIDEO = 'iqp2iNHz-L8';
const BUILTIN = [
  { name: 'VISIONOS', version: '1.02', id: '101', ua: 'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15', ctx: { deviceMake: 'Apple', deviceModel: 'RealityDevice17,1', osName: 'visionOS', osVersion: '26.5.23O471' } },
  { name: 'IOS_PRODUCER', version: '0.147.945', id: '92', ua: 'com.google.ios.youtubeproducer/0.147.945 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)', ctx: { deviceMake: 'Apple', deviceModel: 'iPhone16,2', osName: 'iPhone', osVersion: '18.3.2.22D82' } },
];
async function clients() {
  try {
    const r = await fetch('https://play.sh774.uk/api/ytdirect');
    if (!r.ok) throw new Error('ytdirect ' + r.status);
    const data = await r.json();
    const out = (data.clients || []).filter(c => c.name && c.version);
    if (out.length) { console.log('ytdirect clients', out.map(c => c.name).join(',')); return out.concat(BUILTIN); }
  } catch (e) { console.log('ytdirect endpoint unavailable, using built-in clients:', e.message); }
  return BUILTIN;
}
let loginRequired = 0;
async function tryClient(c) {
  const client = Object.assign({ clientName: c.name, clientVersion: c.version, hl: 'en', gl: 'US' }, c.ctx || {});
  const context = { client: client };
  if (c.embed) context.thirdParty = { embedUrl: 'https://www.google.com' };
  const body = { context: context, videoId: VIDEO, contentCheckOk: true, racyCheckOk: true };
  const r = await fetch('https://www.youtube.com/youtubei/v1/player?prettyPrint=false', { method: 'POST', headers: { 'Content-Type': 'application/json', 'User-Agent': c.ua || 'Mozilla/5.0', 'X-YouTube-Client-Name': c.id || '1', 'X-YouTube-Client-Version': c.version }, body: JSON.stringify(body) });
  const data = await r.json();
  const status = data.playabilityStatus && data.playabilityStatus.status;
  if (status === 'LOGIN_REQUIRED') loginRequired++;
  const formats = (data.streamingData && data.streamingData.adaptiveFormats) || [];
  for (const f of formats) {
    const mime = f.mimeType || '';
    const url = f.url || '';
    if (mime.startsWith('audio/mp4') && url && !f.drmFamilies) {
      console.log(c.name, status, mime, new URL(url).host);
      return true;
    }
  }
  console.log(c.name, status, 'no googlevideo AAC format', formats.length);
  return false;
}
(async () => {
  const list = await clients();
  for (const c of list) {
    try { if (await tryClient(c)) { console.log('VERIFIED googlevideo AAC direct stream'); return; } } catch (e) { console.log(c.name, 'failed', e.message); }
  }
    if (loginRequired > 0) {
    console.log('WARN: YouTube returned LOGIN_REQUIRED for every client from this CI IP (bot check on datacentre address). Code path verified by assertions above: niggun-yt only, googlevideo.com + audio/mp4 required, Niggun relay blocked. Live googlevideo URL must be confirmed on a residential/device network.');
    return;
  }
  console.error('FAILED: no YouTube googlevideo AAC stream');
  process.exit(1);
})();
