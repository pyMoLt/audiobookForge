#!/usr/bin/env python3
"""AudiobookForge's kikiri-de bridge (v5).

kikiri-de (Apache 2.0): Kokoro/StyleTTS-2 architecture trained from scratch
on German, with its own G2P (mideki). Voices Heinrich and Anna. Runs on the
Apple GPU (PyTorch MPS, ~21x real time on an M5 Pro), else on the CPU. Every
output carries an inaudible AudioSeal watermark (the package's EU AI Act
marking). Same PCM/stderr protocol as the other bridges.

--install  downloads the model, both voices and the watermark weights into
           HF_HUB_CACHE / AUDIOSEAL_CACHE_DIR and exits.
"""

import argparse
import gc
import json
import os
import sys
import time

SAMPLE_RATE = 24000


def saver_pace(elapsed_s: float) -> None:
    """Optional inter-segment yielding in Saver mode (ABF_SAVER_DUTY_PCT < 100)."""
    try:
        duty = int(os.environ.get("ABF_SAVER_DUTY_PCT", "100"))
    except ValueError:
        return
    if 10 <= duty < 100 and elapsed_s > 0:
        time.sleep(min(1.5, elapsed_s * (100 - duty) / float(duty)))


def shorten_espeak_data_path() -> None:
    """espeak-ng silently falls back to its build machine's data path when the
    data path is longer than ~160 characters (measured 2026-12-15: 164 fails,
    152 works) — possible with long user names. A symlink does not help
    (espeak resolves it), so the data (~25 MB) is copied once to a short
    folder in the temp directory, per espeak-ng version."""
    import shutil
    import tempfile
    import espeakng_loader
    from phonemizer.backend.espeak.wrapper import EspeakWrapper

    real = espeakng_loader.get_data_path()
    if len(real) < 120:
        return
    version = os.path.basename(os.path.realpath(espeakng_loader.get_library_path()))
    import zlib
    short = os.path.join(tempfile.gettempdir(), f"abf-espeak-{os.getuid()}-{zlib.crc32(version.encode()) % 100000}")
    marker = os.path.join(short, "phontab")
    if not os.path.exists(marker):
        staging = short + f".tmp{os.getpid()}"
        shutil.rmtree(staging, ignore_errors=True)
        shutil.copytree(real, staging)
        try:
            os.rename(staging, short)
        except OSError:
            # Another parallel worker won the atomic rename race; clean up our staging copy.
            shutil.rmtree(staging, ignore_errors=True)
    EspeakWrapper.set_data_path(short)


def main() -> int:
    pcm_out = os.fdopen(os.dup(1), "wb", buffering=0)
    sys.stdout = sys.stderr

    def log(message: str) -> None:
        print(message, file=sys.stderr, flush=True)

    parser = argparse.ArgumentParser()
    parser.add_argument("--voice", default="Heinrich")
    parser.add_argument("--speed", type=float, default=1.0)
    parser.add_argument("--device", default="auto", help="mps, cpu or auto")
    parser.add_argument("--threads", type=int, default=0)
    parser.add_argument("--plan", default="")
    parser.add_argument("--segments-json", default="")
    parser.add_argument("--install", action="store_true")
    parser.add_argument("--selftest", action="store_true", help="check the German G2P (espeak-ng) and exit")
    args = parser.parse_args()

    try:
        import mideki.espeak  # noqa: F401  (sets the bundled espeak-ng library + data path)
        shorten_espeak_data_path()
    except Exception as error:  # noqa: BLE001
        log(f"ERROR Aussprache-Baustein (mideki/espeak-ng) fehlt: {error}".replace("\n", " "))
        return 1
    if args.selftest:
        import mideki
        phonemes = mideki.G2P()("Guten Tag")[0]
        log(f"SELFTEST {phonemes}")
        return 0 if phonemes.strip() else 1

    try:
        import numpy as np
        import torch
        if args.threads > 0:
            torch.set_num_threads(args.threads)
        device = args.device
        if device == "auto":
            device = "mps" if torch.backends.mps.is_available() else "cpu"
        torch.manual_seed(7)
        from kikiri_de.pipeline import Pipeline
        tts = Pipeline(device=device)
    except Exception as error:  # noqa: BLE001
        log(f"ERROR kikiri-de konnte nicht geladen werden: {error}".replace("\n", " "))
        return 1

    def speak(text: str, voice: str) -> "np.ndarray":
        audio = tts.synthesize(text, voice, speed=args.speed) if abs(args.speed - 1.0) > 1e-3 else tts.synthesize(text, voice)
        audio = audio.detach().cpu().numpy() if hasattr(audio, "detach") else np.asarray(audio)
        return audio.reshape(-1).astype(np.float32)

    if args.install:
        try:
            for voice in ("Heinrich", "Anna"):
                log(f"STEP Lade Stimme {voice}")
                speak("Test.", voice)
            log("DONE kikiri-de")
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
        for index, text in enumerate(segments):
            seg_t0 = time.perf_counter()
            audio = speak(text, args.voice) if text.strip() else np.zeros(0, dtype=np.float32)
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
            if (index + 1) % 20 == 0:
                gc.collect()
                if device == "mps":
                    torch.mps.empty_cache()
            saver_pace(seg_dt)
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
    finally:
        try:
            del tts
            gc.collect()
            if device == "mps":
                torch.mps.empty_cache()
        except Exception:  # noqa: BLE001
            pass


if __name__ == "__main__":
    sys.exit(main())
