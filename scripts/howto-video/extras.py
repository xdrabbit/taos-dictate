#!/usr/bin/env python3
"""Thumbnail and YouTube text for each video: python3 extras.py (after build.py)"""
import json, subprocess, tempfile
from pathlib import Path
R = Path.home() / "dev/taos-howto"
CH = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
T = {"en": dict(big="How to use TAOS", sub="Talk. It writes what you meant.", t=30, title="How to use TAOS Dictate on iPhone: voice to text, translation, keyboard and more",
  intro="TAOS Dictate turns your voice into clean text, in your language or someone else's. This is a quick tour of everything it does. Jump to the part you need:",
  out="TAOS: Dictate & Translate on the App Store: https://apps.apple.com/app/id6840450379\nMore at https://taoslite.com\n\nThe narration uses an AI copy of a real voice. The conversations and messages shown are made up."),
 "es": dict(big="Cómo usar TAOS", sub="Habla. Escribe lo que quisiste decir.", t=36, title="Cómo usar TAOS Dictate en iPhone: voz a texto, traducción, teclado y más",
  intro="TAOS Dictate convierte tu voz en texto limpio, en tu idioma o en el de la otra persona. Este es un recorrido rápido por todo lo que hace. Salta a la parte que necesites:",
  out="TAOS: Dictate & Translate en la App Store: https://apps.apple.com/app/id6840450379\nMás en https://taoslite.com\n\nLa narración usa una copia hecha con IA de una voz real. Las conversaciones y los mensajes que se ven son inventados.")}
for L, x in T.items():
    D = R / L; ch = json.loads((D / "chapters.json").read_text())
    subprocess.run(["ffmpeg","-nostdin","-loglevel","error","-y","-ss",str(x["t"]),"-i",str(D/f"taos-howto-{L}.mp4"),"-frames:v","1","-vf","crop=720:1000:1110:40",str(D/"gfx/thumb-phone.png")],check=True)
    h = D/"gfx/thumb.html"
    h.write_text(f"""<!doctype html><meta charset=utf-8><style>@import url('https://fonts.googleapis.com/css2?family=Inter:wght@800&family=Playfair+Display:wght@700&display=swap');
body{{margin:0;width:1280px;height:720px;overflow:hidden;position:relative;background:radial-gradient(ellipse at 30% 40%,#3a2a1c,#141210 75%);color:#fff7e6;font-family:Inter}}
.l{{position:absolute;left:64px;top:0;height:720px;width:580px;display:flex;flex-direction:column;justify-content:center}}
.b{{font:700 104px/1.04 'Playfair Display'}}.s{{font-weight:800;font-size:42px;line-height:1.2;color:#FFC53D;margin-top:30px}}
img{{position:absolute;right:56px;top:34px;height:760px;border-radius:44px;box-shadow:0 0 0 8px #2a211a,0 20px 60px #000}}</style>
<div class=l><div class=b>{x['big']}</div><div class=s>{x['sub']}</div></div><img src="thumb-phone.png">""")
    with tempfile.TemporaryDirectory() as p:
        subprocess.run([CH,"--headless=new","--disable-gpu","--hide-scrollbars",f"--user-data-dir={p}","--window-size=1280,720","--virtual-time-budget=5000",f"--screenshot={D}/thumbnail-{L}.png",f"file://{h}"],check=True,capture_output=True)
    (D/f"youtube-{L}.txt").write_text(f"TITLE\n{x['title']}\n\nDESCRIPTION\n{x['intro']}\n\n" + "\n".join(f"{c['t']//60}:{c['t']%60:02d} {c['title']}" for c in ch) + f"\n\n{x['out']}\n")
