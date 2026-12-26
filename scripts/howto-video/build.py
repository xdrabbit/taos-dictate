#!/usr/bin/env python3
"""TAOS how-to video builder (1920x1080): python3 build.py en|es [--draft]
Reads <lang>/spec.json, narration via ~/dev/taos-12days/tts.py (cached by text), footage raw/<lang>-<Scene>.cfr.mp4 + .marks.
Writes <lang>/taos-howto-<lang>.mp4, .srt, chapters.json.

Beat: {"say","cap","clip","from":["mark",dt],"to":["mark",dt],"y0", "speech":"speak"?, "rings":[["mark",dt,x,y]]}
"speech" beats play at 1x with the on-screen speech audio and no narration. x,y are iPhone points (440x956)."""
import hashlib, html, json, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
sys.path.insert(0, str(Path.home() / "dev/taos-12days")); import tts
ROOT = Path.home() / "dev/taos-howto"
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
PX, PY, PW, PH = 1110, 40, 720, 1000            # phone panel
CW, CH = 1320, 1834                              # crop of the 1320x2868 recording that fills it
PRE, POST = 0.3, 0.45
FPS = 30
L = sys.argv[1]; D = ROOT / L; G = D / "gfx"; V = D / "voice"; S = D / "seg"
for p in (G, V, S): p.mkdir(parents=True, exist_ok=True)
spec = json.loads((D / "spec.json").read_text())
OFF = json.loads((ROOT / "offsets.json").read_text())   # seconds a recording started late
e = html.escape

def run(*a):
    r = subprocess.run([str(x) for x in a], capture_output=True, text=True)
    if r.returncode: raise SystemExit(f"{' '.join(map(str, a))[:600]}\n{r.stderr[-1500:]}")
    return r.stdout
def dur(p): return float(run("ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", p))

CSS = """@import url('https://fonts.googleapis.com/css2?family=Inter:wght@500;600;800&family=Playfair+Display:ital,wght@0,700;1,600&display=swap');
html,body{margin:0;font-family:Inter,system-ui,sans-serif;-webkit-font-smoothing:antialiased}
.f{width:1920px;height:1080px;position:relative;overflow:hidden;color:#fff7e6;background:radial-gradient(ellipse at 30%% 40%%,#33251a,#141210 70%%)}
.l{position:absolute;left:110px;top:0;width:880px;height:1080px;display:flex;flex-direction:column;justify-content:center}
.k{font-weight:600;letter-spacing:5px;font-size:24px;color:#FF6B1A;text-transform:uppercase}
.t{font-family:'Playfair Display',serif;font-weight:700;font-size:86px;line-height:1.05;margin:22px 0 34px;height:190px;display:flex;align-items:flex-end}
.c{font-weight:600;font-size:44px;line-height:1.3;color:#FFB347;height:240px}
.p{position:absolute;left:%dpx;top:%dpx;width:%dpx;height:%dpx;border-radius:52px;background:#000;box-shadow:0 0 0 6px #2a211a,0 30px 80px rgba(0,0,0,.6)}
.m{align-items:center;text-align:center;left:0;width:1920px}
.m .t{font-size:120px;height:auto;margin:26px 0}.m .c{height:auto;max-width:1300px}
.g{display:grid;grid-template-columns:repeat(4,auto);gap:22px;margin-top:64px}.g div{font-weight:600;font-size:30px;padding:18px 30px;border-radius:40px;background:#2a211a}
.u{margin-top:60px;font-weight:800;font-size:46px;color:#141210;background:#FFC53D;border-radius:50px;padding:20px 50px}""" % (PX, PY, PW, PH)

def shot(body, out, size="1920,1080"):
    h = out.with_suffix(".html"); doc = f"<!doctype html><meta charset=utf-8><style>{CSS}</style>{body}"
    if out.exists() and h.exists() and h.read_text() == doc: return out
    h.write_text(doc)
    import tempfile
    with tempfile.TemporaryDirectory() as prof:
        run(CHROME, "--headless=new", "--disable-gpu", "--hide-scrollbars", f"--user-data-dir={prof}", "--default-background-color=00000000",
            f"--window-size={size}", "--virtual-time-budget=5000", f"--screenshot={out}", f"file://{h}")
    return out

def marks(scene):
    m = {}
    for ln in (ROOT / "raw" / f"{L}-{scene}.marks").read_text().splitlines():
        n, t = ln.split(); m[n] = float(t)
    v = m.pop("video"); o = OFF.get(f"{L}-{scene}", 0)
    return {k: t - v - o for k, t in m.items()}
M = {}
def at(scene, ref):
    if scene not in M: M[scene] = marks(scene)
    return M[scene][ref[0]] + ref[1]

# ---- plan
beats = []
for ci, c in enumerate(spec["chapters"]):
    for bi, b in enumerate(c["beats"]): beats.append(dict(b, ch=ci, first=bi == 0, c=c))
key = None
def voice(b):
    global key
    if not b.get("say"): return None
    f = V / (hashlib.sha1((spec["voice"] + b["say"]).encode()).hexdigest()[:12] + ".mp3")
    if not f.exists():
        key = key or tts.key(); tts.tts(key, spec["voice"], b["say"], f)
    return f
with ThreadPoolExecutor(3) as ex: vs = list(ex.map(voice, beats))
t = 0
for b, v in zip(beats, vs):
    b["v"] = v; n = PRE + dur(v) + POST if v else 0
    if b.get("speech"):
        n = at(b["clip"], b["to"]) - at(b["clip"], b["from"])
    n = max(n, b.get("min", 0)); b["n"] = round(n * FPS); b["s"] = t; t += b["n"] / FPS
total = t

# ---- pictures
mask = shot(f'<style>html,body{{background:#000}}</style><div style="width:{PW}px;height:{PH}px;background:#fff;border-radius:52px"></div>', G / "mask.png", f"{PW},{PH}")
ring = shot('<div style="margin:10px;width:100px;height:100px;border-radius:50%;box-sizing:border-box;border:9px solid #FF6B1A;background:rgba(255,197,61,.35)"></div>', G / "ring.png", "120,120")
topics = [c for c in spec["chapters"] if c.get("topic")]
def card(i):
    b = beats[i]; c = b["c"]
    if "clip" in b:
        k = f'{spec["name"]} · {topics.index(c)+1}/{len(topics)}'
        return shot(f'<div class=f><div class=l><div class=k>{e(k)}</div><div class=t><span>{e(c["title"])}</span></div><div class=c>{e(b["cap"])}</div></div><div class=p></div></div>', G / f"c{i:02d}.png")
    extra = '<div class=g>' + "".join(f"<div>{e(x['short'])}</div>" for x in topics) + "</div>" if b["card"] == "title" else f'<div class=u>{e(spec["url"])}</div>'
    return shot(f'<div class=f><div class="l m"><div class=k>{e(b["kick"])}</div><div class=t>{e(b["big"])}</div><div class=c>{e(b["cap"])}</div>{extra}</div></div>', G / f"c{i:02d}.png")
with ThreadPoolExecutor(4) as ex: cards = list(ex.map(card, range(len(beats))))

TAG = "scale=out_color_matrix=bt709:out_range=tv,format=yuv420p,setparams=range=tv:color_primaries=bt709:color_trc=bt709:colorspace=bt709"
def segment(i):
    b = beats[i]; n = b["n"]; LEN = n / FPS; out = S / f"{i:02d}.mp4"
    enc = ["-frames:v", n, "-r", FPS, "-c:v", "libx264", "-preset", "veryfast" if "--draft" in sys.argv else "medium", "-crf", 23 if "--draft" in sys.argv else 18, "-pix_fmt", "yuv420p", "-video_track_timescale", 15360, "-threads", 3]
    if "clip" not in b:
        run("ffmpeg", "-nostdin", "-loglevel", "error", "-y", "-loop", 1, "-framerate", FPS, "-t", LEN, "-i", cards[i], "-vf", f"fade=in:st=0:d=0.4,{TAG}", *enc, out); return out
    a, z = at(b["clip"], b["from"]), at(b["clip"], b["to"]); sp = (z - a) / LEN
    if not b.get("speech"): sp = min(max(sp, 0.5), b.get("max", 2.2))
    y0 = b.get("y0", 0); sc = PW / CW
    rs = [((at(b["clip"], r[:2]) - a) / sp, r[2] * 3 * sc - 60, (r[3] * 3 - y0) * sc - 60) for r in b.get("rings", [])]
    fc = (f"[1:v]setpts=(PTS-STARTPTS)/{sp:.5f},fps={FPS},tpad=stop_mode=clone:stop_duration=60,crop={CW}:{CH}:0:{y0},scale={PW}:{PH}:flags=lanczos[s0];")
    if rs: fc += f"[3:v]format=rgba,split={len(rs)}" + "".join(f"[r{j}]" for j in range(len(rs))) + ";"
    for j, (rt, x, y) in enumerate(rs):
        fc += f"[s{j}][r{j}]overlay={x:.0f}:{y:.0f}:enable='between(t,{rt-0.55:.2f},{rt+0.1:.2f})'[s{j+1}];"
    fc += f"[2:v]format=gray[m];[s{len(rs)}]format=rgba[x];[x][m]alphamerge[p];[0:v][p]overlay={PX}:{PY}:format=gbrp,{TAG}[v]"
    run("ffmpeg", "-nostdin", "-loglevel", "error", "-y", "-loop", 1, "-framerate", FPS, "-i", cards[i], "-ss", f"{max(a,0):.3f}", "-t", f"{max(min(LEN*sp, z-a),0.2):.3f}", "-i", ROOT / "raw" / f"{L}-{b['clip']}.cfr.mp4",
        "-loop", 1, "-framerate", FPS, "-i", mask, "-loop", 1, "-framerate", FPS, "-i", ring, "-filter_complex", fc, "-map", "[v]", *enc, out)
    return out
with ThreadPoolExecutor(3) as ex: segs = list(ex.map(segment, range(len(beats))))
(S / "list.txt").write_text("".join(f"file '{p}'\n" for p in segs))

# ---- sound and captions
ins, fc, srt = [], [], []
def stamp(x): ms = round(x * 1000); return f"{ms//3600000:02d}:{ms//60000%60:02d}:{ms//1000%60:02d},{ms%1000:03d}"
def cue(a, z, text): srt.append(f"{len(srt)+1}\n{stamp(a)} --> {stamp(z)}\n{text}\n")
import re, textwrap
def cues(a, z, text):
    parts = [w for s in re.split(r"(?<=[.?!:]) ", text) for w in textwrap.wrap(s, 84 if len(s) <= 84 else len(s) // -(-len(s) // 78) + 10)]; tot = sum(map(len, parts))
    for p in parts: d = (z - a) * len(p) / tot; cue(a, a + d, "\n".join(textwrap.wrap(p, 42))); a += d
for b in beats:
    if b["v"]:
        ins += ["-i", b["v"]]; st = b["s"] + PRE; gain = "loudnorm=I=-16:TP=-1.5,"; cues(st, st + dur(b["v"]), b["say"])
    elif b.get("speech"):
        ins += ["-i", ROOT / "audio" / f"{L}-{b['speech']}.wav"]; st = b["s"] + at(b["clip"], ["voice", b.get("lag", 0.1)]) - at(b["clip"], b["from"]); gain = "loudnorm=I=-18:TP=-2,"
        for x in b.get("subs", []): cue(st + x[0], st + x[1], x[2])
    else: continue
    j = len(fc); fc.append(f"[{j}:a]{gain}aresample=48000,aformat=channel_layouts=stereo,adelay={round(st*1000)}:all=1[a{j}]")
fc = ";".join(fc) + ";" + "".join(f"[a{j}]" for j in range(len(fc))) + f"amix=inputs={len(fc)}:normalize=0:duration=longest,apad,atrim=0:{total:.3f}[a]"
run("ffmpeg", "-nostdin", "-loglevel", "error", "-y", *ins, "-filter_complex", fc, "-map", "[a]", "-c:a", "aac", "-b:a", "192k", D / "sound.m4a")
out = D / f"taos-howto-{L}.mp4"
run("ffmpeg", "-nostdin", "-loglevel", "error", "-y", "-f", "concat", "-safe", 0, "-i", S / "list.txt", "-i", D / "sound.m4a", "-map", "0:v", "-map", "1:a", "-c", "copy", "-movflags", "+faststart", out)
(D / f"taos-howto-{L}.srt").write_text("\n".join(srt))
ch = [{"t": int(b["s"]), "title": b["c"]["title"], "topic": b["c"].get("topic")} for b in beats if b["first"]]
(D / "chapters.json").write_text(json.dumps(ch, ensure_ascii=False, indent=1))
print(f"{out} {total:.1f}s (file {dur(out):.1f}s)"); [print(f"{c['t']//60}:{c['t']%60:02d} {c['title']}") for c in ch]
