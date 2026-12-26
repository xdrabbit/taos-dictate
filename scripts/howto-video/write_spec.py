#!/usr/bin/env python3
"""The script of both videos → en/spec.json, es/spec.json. Edit the words here, run this, then build.py."""
import json
from pathlib import Path
R = Path.home() / "dev/taos-howto"
def B(clip, a, z, y0, en, es, **k): return dict(clip=clip, **{"from": a, "to": z}, y0=y0, en=en, es=es, **k)
# en/es = (narration, caption on screen). Speech beats have no narration: the person in the demo is talking.
CH = [
 ("intro", None, ("Start here", "Empieza aquí"), None, [
   dict(card="title", kick=("TAOS Dictate", "TAOS Dictate"), big=("How to use TAOS", "Cómo usar TAOS"),
     en=("This is TAOS Dictate. You talk, and it writes what you meant, in your language or in someone else's. Every part has its own chapter, so jump to the one you need.", "Jump to the part you need."),
     es=("Esto es TAOS Dictate. Tú hablas, y TAOS escribe lo que quisiste decir, en tu idioma o en el de la otra persona. Cada parte tiene su capítulo: salta al que necesites.", "Salta a la parte que necesites."), min=10.4)]),
 ("speak", "speak", ("Talk instead of typing", "Habla en vez de escribir"), ("Speak", "Dictar"), [
   B("Speak", ["open",0], ["mic",-0.7], 290, ("On the Speak tab, pick a style, then tap the mic. You can talk for up to ten minutes.", "Pick a style. Tap the mic."),
     ("En Dictar, elige un tono y toca el micrófono. Puedes hablar hasta diez minutos.", "Elige un tono. Toca el micrófono."), rings=[["mic",-0.75,220,500]]),
   B("Speak", ["mic",-0.6], ["stop",0.3], 290, (None, "Just talk. Ums and all."), (None, "Habla normal, con todo y muletillas."), speech="speak"),
   B("Speak", ["stop",0.3], ["copy",-0.2], 900, ("Tap again when you're done. The ums are gone. So is the coffee: I changed my mind, and TAOS kept the tea.", "Clean text, the way you meant it."),
     ("Toca otra vez cuando termines. Las muletillas desaparecieron, y quedó un mensaje limpio.", "Texto limpio, como lo querías decir.")),
   B("Speak", ["copy",-0.2], ["change",-0.8], 900, ("Tap Copy or Share to send it. The speaker button reads it out loud.", "Copy, Share, or hear it."),
     ("Toca Copiar o Compartir para enviarlo. El botón del altavoz lo lee en voz alta.", "Copia, comparte o escúchalo."))]),
 ("change", "change", ("Translate it, or change the style", "Tradúcelo o cambia el tono"), ("Translate", "Traducir"), [
   B("Speak", ["change",-1.2], ["output",-0.8], 560, ("Want it more formal? Tap another style, and TAOS writes it again. You don't have to repeat yourself.", "Another style, same words."),
     ("¿Lo quieres más formal? Toca otro tono, y TAOS lo vuelve a escribir. No tienes que repetirlo.", "Otro tono, sin repetir nada."), rings=[["change",-0.1,115,208]]),
   B("Speak", ["output",-1.2], ["translated",-0.8], 380, ("Need it in Spanish? Choose the language under Output.", "Choose a language under Output."),
     ("¿Lo necesitas en inglés? Elige el idioma en Resultado.", "Elige el idioma en Resultado."), rings=[["output",-0.2,383,148]]),
   B("Speak", ["translated",0.6], ["end",-0.3], 900, ("There's the translation, with what you said underneath, so you can check it.", "The translation, and what you said."),
     ("Ahí está la traducción, y debajo lo que dijiste, para que lo revises.", "La traducción, y lo que dijiste."))]),
 ("keyboard", "keyboard", ("Dictate in any app", "Dicta en cualquier app"), ("Keyboard", "Teclado"), [
   B("KeyboardSetup", ["open",0.2], ["add",0.2], 150, ("TAOS is also a keyboard, for your other apps. You turn it on once. In the iPhone's Settings, go to General, Keyboard, Keyboards, Add New Keyboard.", "Settings › General › Keyboard › Keyboards › Add New Keyboard"),
     ("TAOS también es un teclado, para tus otras apps. Lo activas una sola vez. En la Configuración del iPhone, entra a General, Teclado, Teclados, Agregar nuevo teclado.", "Configuración › General › Teclado › Teclados › Agregar nuevo teclado")),
   B("KeyboardSetup", ["add",0.3], ["added",0.3], 150, ("Scroll down and choose TAOS.", "Choose TAOS."), ("Baja y elige TAOS.", "Elige TAOS."), max=4),
   B("KeyboardSetup", ["added",0.5], ["allowed",-0.3], 150, ("Then open it, and allow full access. The keyboard needs that to reach the internet and turn your voice into text.", "Allow Full Access: it needs the internet to write what you say."),
     ("Ábrelo y permite el acceso completo. El teclado lo necesita para conectarse a internet y convertir tu voz en texto.", "Permite el acceso completo: necesita internet para escribir lo que dices.")),
   B("Keyboard", ["globe",-1.0], ["taos",1.0], 1034, ("Now, in any chat, hold the globe key and pick TAOS.", "Hold the globe. Pick TAOS."),
     ("Ahora, en cualquier chat, mantén presionado el globo y elige TAOS.", "Mantén presionado el globo. Elige TAOS."), rings=[["globe",0.5,41,915],["globe",1.0,41,915]]),
   B("Keyboard", ["taos",1.0], ["mic",-0.8], 1034, ("Tap the mic and talk, up to two minutes. Translate is on, from English to Spanish.", "Tap the mic and talk."),
     ("Toca el micrófono y habla, hasta dos minutos. La traducción está activada, de español a inglés.", "Toca el micrófono y habla."), rings=[["mic",-0.85,220,707]]),
   B("Keyboard", ["mic",-0.6], ["stop",0.2], 1034, (None, "Speaking English…"), (None, "Hablando en español…"), speech="keyboard"),
   B("Keyboard", ["stop",0.2], ["end",-3], 1034, ("And it lands in your message, in Spanish. You read it, and you press send. The buttons beside the mic change the style, and turn translation on or off.", "…and Spanish lands in your message."),
     ("Y aparece en tu mensaje, en inglés. Tú lo lees, y tú lo envías. Los botones junto al micrófono cambian el tono, y activan o desactivan la traducción.", "…y aparece en inglés en tu mensaje."))]),
 ("live", "live", ("Follow a conversation", "Sigue una conversación"), ("Live", "En vivo"), [
   B("Live", ["open",0], ["mic",-0.7], 690, ("Live is for the room: a dinner, a meeting, a class. Choose your language and theirs, and start listening.", "Your language, their language, start."),
     ("En vivo es para una cena, una reunión, una clase. Elige tu idioma y el de ellos, y empieza a escuchar.", "Tu idioma, el de ellos, y empieza."), rings=[["mic",-0.75,220,770]]),
   B("Live", ["mic",-0.4], ["stop",-0.4], 300, (None, "What was said, and what it means."), (None, "Lo que se dijo, y lo que significa."), speech="live"),
   B("Live", ["stop",-0.3], ["end",-0.5], 150, ("Tap stop, and the conversation is kept as a note, with a summary on top.", "Stop, and it's a note with a summary."),
     ("Toca detener, y la conversación se guarda como una nota, con un resumen arriba.", "Detén, y queda una nota con resumen."))]),
 ("notebooks", "notebooks", ("Keep notes by voice", "Toma notas con la voz"), ("Notebooks", "Cuadernos"), [
   B("Notebooks", ["open",0], ["mic",-0.8], 150, ("Notebooks keep what you say. Open one, like Groceries, and tap the mic.", "Open a notebook. Tap the mic."),
     ("Los cuadernos guardan lo que dices. Abre uno, como Mercado, y toca el micrófono.", "Abre un cuaderno. Toca el micrófono.")),
   B("Notebooks", ["mic",-0.4], ["stop",0.3], 1034, (None, "Say it all in one go."), (None, "Dilo todo de una vez."), speech="list"),
   B("Notebooks", ["list",-0.2], ["end",-0.3], 150, ("It comes back as a list, and you tick things off as you go. Tap the mic again to add more.", "A list you can tick off."),
     ("Se convierte en una lista, y vas marcando lo que ya tienes. Toca el micrófono otra vez para agregar más.", "Una lista que puedes ir marcando."))]),
 ("decoder", "decoder", ("Make sense of a messy message", "Entiende un mensaje confuso"), ("Decoder", "Descifrar"), [
   B("Decoder", ["open",1], ["decode",-0.6], 290, ("Got a message you can't follow? Copy it, open Decoder, and tap Paste. Then tap Decode.", "Paste it. Tap Decode."),
     ("¿Te llegó un mensaje que no se entiende? Cópialo, abre Descifrar y toca Pegar. Luego toca Descifrar.", "Pégalo. Toca Descifrar.")),
   B("Decoder", ["decode",-0.4], ["scroll2",-1.0], 290, ("You get the short version, what needs an answer, and the full translation. If something in the original isn't clear, TAOS points it out instead of guessing.", "What it says, and what needs an answer."),
     ("Ves qué necesita respuesta, y la traducción completa. Si algo del original no queda claro, TAOS te lo señala en vez de adivinar.", "Qué dice, y qué necesita respuesta."))]),
 ("yours", "yours", ("Teach TAOS your words", "Enséñale tus palabras"), ("Your words", "Tus palabras"), [
   B("Words", ["words",-2.2], ["dialect",-1.9], 150, ("In Settings, Our words, add the names and nicknames you use, so TAOS spells them your way.", "Settings › Our words"),
     ("En Ajustes, Nuestras palabras, agrega los nombres y apodos que usas, para que TAOS los escriba como tú.", "Ajustes › Nuestras palabras")),
   B("Words", ["dialects",-4.6], ["chosen",-3.5], 150, ("And choose a dialect, so words mean what they mean there.", "Choose a dialect."),
     ("Y elige una variante, para que las palabras signifiquen lo que significan allí.", "Elige una variante."))]),
 ("end", None, None, None, [
   dict(card="end", kick=("TAOS Dictate", "TAOS Dictate"), big=("Now go say something.", "Ahora, di algo."),
     en=("That's TAOS Dictate. It's on the App Store. Now go say something.", "On the App Store: TAOS: Dictate & Translate"),
     es=("Eso es TAOS Dictate. Está en la App Store. Ahora, di algo.", "En la App Store: TAOS: Dictate & Translate"), min=6)]),
]
SUBS = {  # captions for the people talking in the demos: seconds from the start of the speech
 "en": {"speak": ["Um, hey, so I'm running, like, ten minutes late.", "Can you, uh, order me a coffee? No, wait, a tea.", "And save me a seat by the window."],
        "keyboard": ["Hey, uh, we're still on for Saturday, right?", "I can bring dessert. Just tell me, um, how many people are coming."],
        "live": ["Hola Sam. El sábado hacemos una cena en casa, a las siete.", "That sounds great. What can I bring?", "Mi mamá va a cocinar. ¿Puedes traer el postre?", "Sure. I'll bring a chocolate cake."],
        "list": ["Okay, we need eggs, milk, um, two avocados, coffee, and, oh, tortillas."]},
 "es": {"speak": ["Eh, hola, mira, este, voy como diez minutos tarde.", "¿Me puedes, eh, pedir un té?", "Y, este, guárdame un lugar junto a la ventana."],
        "keyboard": ["Oye, eh, sí quedamos el sábado, ¿verdad? Yo puedo llevar el postre.", "Nada más dime, este, cuántos van a ser."],
        "live": ["Hi Lucía. We're having dinner at our place on Saturday, at seven.", "¡Qué rico! ¿Qué puedo llevar?", "My mom is cooking. Could you bring dessert?", "Claro. Llevo un pastel de chocolate."],
        "list": ["A ver, necesitamos huevos, leche, este, dos aguacates, café, y, ah, tortillas."]}}
import subprocess
def d(p): return float(subprocess.run(["ffprobe","-v","error","-show_entries","format=duration","-of","csv=p=0",str(p)],capture_output=True,text=True).stdout)
for i, L in enumerate(("en", "es")):
    out = []
    for _, topic, title, short, beats in CH:
        bs = []
        for b in beats:
            n = {k: v for k, v in b.items() if k not in ("en", "es")}; n["say"], n["cap"] = b[L]
            for k in ("kick", "big"):
                if k in n: n[k] = n[k][i]
            if n.get("speech"):
                s, lines = n["speech"], SUBS[L][n["speech"]]; t = 0; subs = []
                parts = sorted((R / "audio").glob(f"{L}-{s}.[0-9].mp3"))
                if len(parts) == len(lines) > 1:
                    for p, x in zip(parts, lines): subs.append([round(t, 2), round(t + d(p), 2), x]); t += d(p) + 2.6
                else:
                    T = d(R / "audio" / f"{L}-{s}.wav"); C = sum(map(len, lines))
                    for x in lines: subs.append([round(t, 2), round(t + T * len(x) / C, 2), x]); t += T * len(x) / C
                n["subs"] = subs
            if L == "en" and n.get("from") == ["translated", 0.6]:   # simctl stamped the closing home screen too early here: hold the last good frame
                n["from"], n["to"] = ["translated", -0.6], ["translated", -0.25]
            bs.append(n)
        if title is None: out[-1]["beats"] += bs
        else: out.append(dict(title=title[i], topic=topic, short=short and short[i], beats=bs))
    (R / L / "spec.json").write_text(json.dumps(dict(name="TAOS Dictate", url="taoslite.com", voice=("tom", "liz")[i], chapters=out), ensure_ascii=False, indent=1))
