import pathlib
p=pathlib.Path("Niggun/web/app.js"); s=p.read_text()
helper="function durScale() { const raw = audio.duration; const want = curTrack()?.duration || 0; return (isFinite(raw) && want > 30 && raw > want * 1.4) ? raw / want : 1; }\n"
if "durScale" not in s:
    s=s.replace("function curTime() {",helper+"function curTime() {",1)
    s=s.replace('S.engine === "audio" ? audio.currentTime','S.engine === "audio" ? audio.currentTime / durScale()',1)
    s=s.replace("isFinite(audio.duration) ? audio.duration","isFinite(audio.duration) ? audio.duration / durScale()",1)
    s=s.replace('if (S.engine !== "audio") return;','if (S.engine !== "audio") return; s = s * durScale();',1)
if "__niggunOpenPlayer" not in s:
    s+="\nwindow.__niggunOpenPlayer=function(){var b=document.querySelector('[aria-label=\"Open player\"]')||document.querySelector('#mini'); if(b) b.click();};\n"
p.write_text(s); print("bundle kept Invidious, duration scaled", "invidious" in s.lower(), "durScale" in s)
