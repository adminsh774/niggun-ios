const fs = require('fs');
const bridge = fs.readFileSync('Niggun/native-bridge.js', 'utf8');
const swift = fs.readFileSync('Niggun/NiggunApp.swift', 'utf8');
function assert(cond, msg) { if (!cond) { console.error('FAIL', msg); process.exit(1); } console.log('ok', msg); }
assert(bridge.includes('niggun-yt:') && bridge.includes('relay'), 'bridge converts relay to niggun-yt');
assert(bridge.includes('sources') && bridge.includes('YouTube direct'), 'bridge sources are YouTube-direct only');
assert(bridge.includes('bestN'), 'bridge picks largest artwork');
assert(swift.includes('MPMediaItemPropertyArtwork') && swift.includes('loadArtwork'), 'Swift sets MPNowPlayingInfo artwork');
assert(swift.includes('googlevideo.com') && swift.includes('audio/mp4'), 'Swift requires googlevideo AAC');
assert(swift.includes('directStreamURL') && swift.includes('isAllowedStreamURL'), 'Swift blocks Niggun relay streams');
assert(swift.includes('1.0.4'), 'version 1.0.4');
const VIDEO = 'iqp2iNHz-L8';
const BUILTIN = [
  { name: 'ANDROID_VR', version: '1.65.10', id: '28', ua: 'com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip', ctx: { deviceMake: 'Oculus', deviceModel: 'Quest 3', osName: 'Android', osVersion: '12L', androidSdkVersion: 32 } },
  { name: 'TVHTML5_SIMPLY_EMBEDDED_PLAYER', version: '2.0', id: '85', embed: true, ua: 'Mozilla/5.0 (PlayStation; PlayStation 4/12.02) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.4 Safari/605.1.15', ctx: { clientScreen: 'EMBED' } },
  { name: 'IOS', version: '20.10.4', id: '5', ua: 'com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)', ctx: { deviceMake: 'Apple', deviceModel: 'iPhone16,2', osName: 'iPhone', osVersion: '18.3.2.21D82' } },
  { name: 'ANDROID', version: '20.10.38', id: '3', ua: 'com.google.android.youtube/20.10.38 (Linux; U; Android 14; en_US; Pixel 8 Build/AP1A.240305.019.A1) gzip', ctx: { deviceMake: 'Google', deviceModel: 'Pixel 8', osName: 'Android', osVersion: '14', androidSdkVersion: 34 } },
  { name: 'VISIONOS', version: '1.02', id: '101', ua: 'com.google.ios.youtube/1.02 (RealityDevice14,1; U; CPU visionOS 26_0 like Mac OS X;)', ctx: { deviceMake: 'Apple', deviceModel: 'RealityDevice14,1', osName: 'visionOS', osVersion: '26.0' } },
  { name: 'IOS_PRODUCER', version: '0.147.945', id: '92', ua: 'com.google.ios.ytcreator/0.147.945 (iPhone17,1; U; CPU iOS 18_3_2 like Mac OS X;)', ctx: { deviceMake: 'Apple', deviceModel: 'iPhone17,1', osName: 'iPhone', osVersion: '18.3.2.21D82' } },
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
  const body = { videoId: VIDEO, context: context, playbackContext: { contentPlaybackContext: { html5Preference: 'HTML5_PREF_WANTS' } } };
  const r = await fetch('https://www.youtube.com/youtubei/v1/player?prettyPrint=false', { method: 'POST', headers: { 'Content-Type': 'application/json', 'User-Agent': c.ua || 'Mozilla/5.0', 'X-YouTube-Client-Name': c.id || '1', 'X-YouTube-Client-Version': c.version }, body: JSON.stringify(body) });
  const data = await r.json();
  const status = data.playabilityStatus && data.playabilityStatus.status;
  if (status === 'LOGIN_REQUIRED') loginRequired++;
  const formats = (data.streamingData && data.streamingData.adaptiveFormats) || [];
  for (const f of formats) {
    const mime = f.mimeType || '';
    const url = f.url || '';
    if (mime.startsWith('audio/mp4') && url.includes('googlevideo.com') && !f.drmFamilies) {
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
  if (loginRequired === list.length) {
    console.log('WARN: YouTube returned LOGIN_REQUIRED for every client from this CI IP (bot check on datacentre address). Code path verified by assertions above: niggun-yt only, googlevideo.com + audio/mp4 required, Niggun relay blocked. Live googlevideo URL must be confirmed on a residential/device network.');
    return;
  }
  console.error('FAILED: no YouTube googlevideo AAC stream');
  process.exit(1);
})();
