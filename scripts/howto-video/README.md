# How-to videos (English and Spanish)

Everything on screen is the real app in the Simulator, signed in to the demo account; only the microphone is replaced, by recorded speech (`Shared/DemoMic.swift`, debug Simulator builds only). Work files live in `~/dev/taos-howto`; the voices come from `~/dev/taos-12days/tts.py`.

1. `python3 say.py`: what the person on screen says.
2. Build the `TaosUITests` scheme for testing, then `record.sh en|es <Scene>` for Setup (once per Simulator), Speak, KeyboardSetup, Keyboard, Live, Notebooks, Decoder, Words.
3. `sheet.sh en|es <Scene>`: a frame after each mark, to check the take. It also makes the `.cfr.mp4` that `build.py` reads. simctl sometimes stamps a frame early across a still stretch, so look before you trust a mark.
4. Edit the words in `write_spec.py` and run it; then `build.py en|es` and `extras.py` (thumbnail, YouTube title, description, chapters).
