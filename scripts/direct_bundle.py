import re,pathlib
p=pathlib.Path('Niggun/web/app.js'); s=p.read_text()
s=re.sub(r'for \(const s of await invidiousSources\(t\.id\)\)','for (const s of [{url: API + "/api/audio/" + encodeURIComponent(t.id), via: "Direct (googlevideo)"}])',s)
s=s.replace('await invidiousSources(t.id)','[]').replace('await invidiousSources(nid)','[]')
s=re.sub(r'// backup: public Invidious.*?^}\n','',s,flags=re.S|re.M)
s=re.sub(r' \|\| \[\]\[0\]','',s)
s=re.sub(r'.*res = res\.filter.*Niggun server.*\n','',s)
s=re.sub(r'(let srcs = res\?\.sources \|\| \[\];)',r'\1\n    if (window.NIGGUN_NATIVE) srcs = [{ url: "niggun-yt:" + t.id, via: "Direct (googlevideo)" }];',s)
s=s.replace('Math.min(img.width, img.height)','(Math.abs(img.width / img.height - 4 / 3) < 0.05 ? Math.round(img.width * 9 / 16) : Math.min(img.width, img.height))')
s=s.replace('const d = audio.duration;','const d = effectiveDuration();')
s=s.replace('Invidious','direct').replace('invidious','direct')
if '__niggunOpenPlayer' not in s:
    s+='''\nfunction effectiveDuration(){ const raw=audio&&isFinite(audio.duration)?audio.duration:0; const want=(S.current&&(S.current.durationSec||S.current.duration))||0; return (want>30&&raw>want*1.4)?want:raw; }\nwindow.__niggunOpenPlayer=function(){try{var b=document.querySelector('[aria-label="Open player"]');if(b){b.click();return true;}var m=document.querySelector('#mini');if(m){m.click();return true;}}catch(e){}return false;};\ndocument.addEventListener('visibilitychange',()=>{if(!document.hidden&&window.NIGGUN_NATIVE&&S.current)setTimeout(()=>window.__niggunOpenPlayer(),60);});\n'''
p.write_text(s); print('direct bundle ok')
