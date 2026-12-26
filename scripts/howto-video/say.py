#!/usr/bin/env python3
"""What the person on screen says: audio/<lang>-<scene>.pcm (fed to the app) and .wav (heard in the video)."""
import subprocess, sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
sys.path.insert(0, str(Path.home() / "dev/taos-12days")); import tts
A = Path.home() / "dev/taos-howto/audio"
LINES = {
 "en-speak": [("tom", "Um, hey, so I'm running, like, ten minutes late. Can you, uh, order me a coffee? No, wait, a tea. And save me a seat by the window.")],
 "en-keyboard": [("tom", "Hey, uh, we're still on for Saturday, right? I can bring dessert. Just tell me, um, how many people are coming.")],
 "en-live": [("liz", "Hola Sam. El sábado hacemos una cena en casa, a las siete."), ("tom", "That sounds great. What can I bring?"),
             ("liz", "Mi mamá va a cocinar. ¿Puedes traer el postre?"), ("tom", "Sure. I'll bring a chocolate cake.")],
 "en-list": [("tom", "Okay, we need eggs, milk, um, two avocados, coffee, and, oh, tortillas.")],
 "es-speak": [("liz", "Eh, hola, mira, este, voy como diez minutos tarde. ¿Me puedes, eh, pedir un té? Y, este, guárdame un lugar junto a la ventana.")],
 "es-keyboard": [("liz", "Oye, eh, sí quedamos el sábado, ¿verdad? Yo puedo llevar el postre. Nada más dime, este, cuántos van a ser.")],
 "es-live": [("tom", "Hi Lucía. We're having dinner at our place on Saturday, at seven."), ("liz", "¡Qué rico! ¿Qué puedo llevar?"),
             ("tom", "My mom is cooking. Could you bring dessert?"), ("liz", "Claro. Llevo un pastel de chocolate.")],
 "es-list": [("liz", "A ver, necesitamos huevos, leche, este, dos aguacates, café, y, ah, tortillas.")],
}
def one(job):
    name, i, voice, text = job
    p = A / f"{name}.{i}.mp3"
    if not p.exists(): tts.tts(K, voice, text, p)
if __name__ == "__main__":
    K = tts.key()
    with ThreadPoolExecutor(4) as ex: list(ex.map(one, [(n, i, v, t) for n, l in LINES.items() for i, (v, t) in enumerate(l)]))
    for n, l in LINES.items():
        gap = 2.6 if len(l) > 1 else 0.3
        ins = sum((["-i", str(A / f"{n}.{i}.mp3")] for i in range(len(l))), [])
        fc = ";".join(f"[{i}:a]loudnorm=I=-18:TP=-2,aresample=48000,apad=pad_dur={gap}[a{i}]" for i in range(len(l)))
        fc += ";" + "".join(f"[a{i}]" for i in range(len(l))) + f"concat=n={len(l)}:v=0:a=1[o]"
        subprocess.run(["ffmpeg", "-loglevel", "error", "-y", *ins, "-filter_complex", fc, "-map", "[o]", "-ac", "1", "-ar", "48000", str(A / f"{n}.wav")], check=True)
        subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", str(A / f"{n}.wav"), "-ar", "16000", "-ac", "1", "-f", "s16le", str(A / f"{n}.pcm")], check=True)
        print(n, round((A / f"{n}.pcm").stat().st_size / 32000, 1), "s")
