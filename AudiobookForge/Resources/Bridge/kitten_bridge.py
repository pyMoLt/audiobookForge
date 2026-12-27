#!/usr/bin/env python3
"""AudiobookForge's Kitten TTS 2 bridge (v5).

Kitten TTS 2 nano (KittenML, Apache 2.0): 17 MB per language, ONNX Runtime
on the CPU (~40x real time on an M5 Pro). The voice name picks the language
("Paul" speaks German). Speaks a speech plan segment by segment and streams
raw 16-bit mono PCM (s16le) on stdout, progress on stderr — same protocol as
the Pocket/Phonon bridges.

--install LANGS  downloads the model and the voices of the given languages
                 (comma separated) into HF_HUB_CACHE and exits.
"""

import argparse
import json
import os
import sys

MODEL = "KittenML/kitten-tts-2-nano"
SAMPLE_RATE = 24000


def main() -> int:
    pcm_out = os.fdopen(os.dup(1), "wb", buffering=0)
    sys.stdout = sys.stderr

    def log(message: str) -> None:
        print(message, file=sys.stderr, flush=True)

    parser = argparse.ArgumentParser()
    parser.add_argument("--voice", default="Paul")
    parser.add_argument("--speed", type=float, default=1.0)
    parser.add_argument("--plan", default="")
    parser.add_argument("--segments-json", default="")
    parser.add_argument("--install", default="", help="languages to download, e.g. de,en")
    parser.add_argument("--threads", type=int, default=0, help="onnxruntime threads (0 = all cores)")
    args = parser.parse_args()

    try:
        import numpy as np
        from kittenml import KittenTTS
        model = KittenTTS(MODEL)
        if args.threads > 0 and hasattr(model, "threads"):
            # The factory takes no threads argument; the nano/tiny model reads
            # it when it opens its ONNX session (lazily, at the first sentence).
            model.threads = args.threads
    except Exception as error:  # noqa: BLE001
        log(f"ERROR Kitten TTS konnte nicht geladen werden: {error}".replace("\n", " "))
        return 1

    if args.install:
        try:
            for language in [l for l in args.install.split(",") if l]:
                voices = model.voices(language)
                log(f"STEP Lade {language}: {', '.join(v['name'] for v in voices)}")
                for voice in voices:
                    model.generate("Test.", voice=voice["name"])
            log(f"DONE {MODEL}")
            return 0
        except Exception as error:  # noqa: BLE001
            log(f"ERROR {type(error).__name__}: {error}".replace("\n", " "))
            return 1

    try:
        with open(args.plan, "r", encoding="utf-8") as handle:
            plan = json.load(handle)
    except Exception as error:  # noqa: BLE001
        log(f"ERROR Sprechplan nicht lesbar: {error}")
        return 1
    segments = plan.get("segments", [])
    pauses = plan.get("pauses_ms", [])

    def silence(ms: int) -> bytes:
        return b"\x00\x00" * int(SAMPLE_RATE * ms / 1000)

    try:
        log("MODEL_LOADED")
        log(f"SAMPLE_RATE {SAMPLE_RATE}")
        log(f"SEGMENTS_TOTAL {len(segments)}")
        cursor = 0.0
        timed = []
        lead_in = int(plan.get("lead_in_ms", 0))
        if lead_in > 0:
            pcm_out.write(silence(lead_in))
            cursor += lead_in / 1000
        import time
        for index, text in enumerate(segments):
            seg_t0 = time.perf_counter()
            if text.strip():
                audio = np.asarray(model.generate(text, voice=args.voice, speed=args.speed), dtype=np.float32).reshape(-1)
            else:
                audio = np.zeros(0, dtype=np.float32)
            seg_dt = time.perf_counter() - seg_t0
            pcm_out.write((np.clip(audio, -1.0, 1.0) * 32767.0).astype("<i2").tobytes())
            duration = len(audio) / SAMPLE_RATE
            pause = int(pauses[index]) if index < len(pauses) else 0
            if pause > 0:
                pcm_out.write(silence(pause))
                duration += pause / 1000
            timed.append({"index": index, "startSeconds": cursor, "durationSeconds": duration, "text": text})
            cursor += duration
            log(f"SEGMENT_DONE {index} {duration:.3f}")
            try:
                duty = int(os.environ.get("ABF_SAVER_DUTY_PCT", "100"))
                if 10 <= duty < 100:
                    time.sleep(min(1.5, seg_dt * (100 - duty) / float(duty)))
            except ValueError:
                pass
        tail = int(plan.get("tail_ms", 0))
        if tail > 0:
            pcm_out.write(silence(tail))
            cursor += tail / 1000
        pcm_out.flush()
        if args.segments_json:
            with open(args.segments_json, "w", encoding="utf-8") as handle:
                json.dump({"segments": timed}, handle, ensure_ascii=False)
        log(f"DONE {cursor:.3f} {len(segments)}")
        return 0
    except BrokenPipeError:
        return 1
    except Exception as error:  # noqa: BLE001
        log(f"ERROR {type(error).__name__}: {error}".replace("\n", " "))
        return 1


if __name__ == "__main__":
    sys.exit(main())
