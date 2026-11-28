"""Generates the demo's voiceover locally with Qwen3-TTS and muxes it onto the video.

Each line has a start time on the video's timeline, the text to speak and an acting direction.
Run from the project root after build.sh:

    video/work/tts-venv/bin/python video/voiceover.py
"""
import os
import subprocess
import sys
import time

import soundfile as sf
import torch
from qwen_tts import Qwen3TTSModel

HERE = os.path.dirname(os.path.abspath(__file__))
WORK = os.path.join(HERE, "work")
MODEL = os.environ.get("CLICKAWAY_TTS_MODEL", "Qwen/Qwen3-TTS-12Hz-1.7B-CustomVoice")
SPEAKER = os.environ.get("CLICKAWAY_TTS_SPEAKER", "Ryan")

# (start second, seconds available, text, direction)
LINES = [
    (0.4, 9.4, "Every finance team still has one screen from two thousand and three. It lives in a V M. It has no A P I. So Dave retypes every invoice. Forever.",
     "Dry, deadpan documentary narrator. Slightly weary. Pause before the last word and say it flatly."),
    (10.3, 12.6, "This is Dave. Email in. Ancient software out. One invoice. And another.",
     "Wry and sympathetic, a little amused, unhurried."),
    (23.5, 8.0, "And that is when Click Away speaks up. You've done this twice. Shall I take it from here?",
     "Brighter and perkier, like a polite, eager robot butler."),
    (31.9, 3.9, "One click. Holo writes a skill from what it just watched.",
     "Quick, crisp and confident."),
    (36.2, 19.4, "A new robot joins the shelf, and H computer use finishes the batch, inside the V M. Clicking and typing just like Dave. Only it doesn't sigh. It even skips the ones Dave already did.",
     "Impressed, building excitement. Playful and teasing on: only it doesn't sigh."),
    (56.2, 5.5, "Four posted. Inbox zero. Dave typed two.",
     "Satisfied and punchy, three short beats."),
    (62.2, 8.6, "It isn't record and replay. It notices. It offers. It takes over. Click Away. Built on the H Agents API.",
     "Confident and warm. Slow down for the product name, like a tagline."),
]


def main():
    device = "mps" if torch.backends.mps.is_available() else "cpu"
    began = time.time()
    model = Qwen3TTSModel.from_pretrained(MODEL, device_map=device, dtype=torch.float32)
    print(f"model loaded on {device} in {time.time() - began:.0f}s", flush=True)
    inputs, filters = [], []
    for index, (start, room, text, direction) in enumerate(LINES):
        path = os.path.join(WORK, f"vo-{index}.wav")
        if not os.path.exists(path):
            began = time.time()
            wavs, rate = model.generate_custom_voice(text=text, language="English", speaker=SPEAKER, instruct=direction)
            sf.write(path, wavs[0], rate)
            print(f"line {index}: {len(wavs[0]) / rate:.1f}s of speech in {time.time() - began:.0f}s", flush=True)
        length = sf.info(path).duration
        tempo = min(1.35, max(1.0, length / room))   # speed up gently if a line overruns its slot
        print(f"line {index}: {length:.1f}s for a {room:.1f}s slot, tempo {tempo:.2f}", flush=True)
        inputs += ["-i", path]
        filters.append(f"[{index + 1}:a]atempo={tempo:.3f},adelay={int(start * 1000)}:all=1[a{index}]")
    mix = "".join(f"[a{i}]" for i in range(len(LINES)))
    graph = ";".join(filters) + f";{mix}amix=inputs={len(LINES)}:normalize=0,loudnorm=I=-16:TP=-1.5[out]"
    source = os.path.join(HERE, "click-away-demo.mp4")
    target = os.path.join(HERE, "click-away-demo-voiced.mp4")
    subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-i", source, *inputs, "-filter_complex", graph,
                    "-map", "0:v", "-map", "[out]", "-c:v", "copy", "-c:a", "aac", "-b:a", "160k", "-shortest", "-movflags", "+faststart", target], check=True)
    print("wrote", target)


if __name__ == "__main__":
    sys.exit(main())
