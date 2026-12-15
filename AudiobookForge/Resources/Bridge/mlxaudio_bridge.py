#!/usr/bin/env python3
"""AudiobookForge's generic mlx-audio synthesis bridge (v5).

One bridge for the MLX models that mlx-audio runs directly — ZONOS3-Mini,
Ming-3.0-tts, VoxCPM2 and Reverb-TTS. The app passes the model repo and how
the voice is chosen:

  --voice NAME                    a built-in voice of the model
  --ref-audio F [--ref-text T]    a cloned voice (reference recording)
  --continuation                  also feed the reference as a continuation
                                  prompt (VoxCPM2: keeps the speaker constant)
  --instruct TEXT                 a voice described in words (Ming, VoxCPM2)

Speech mode speaks a speech plan (segments + pauses from the app's
PausePlanner) segment by segment and streams raw 16-bit mono PCM (s16le) on
stdout, progress on stderr — the same protocol as the Pocket and Phonon
bridges (MODEL_LOADED, SAMPLE_RATE, SEGMENTS_TOTAL, SEGMENT_DONE, DONE, ERROR).

Design mode (--design-dir DIR --design-count N --design-text T --instruct D)
renders N candidate recordings of the voice described by D, each saying T,
as WAV files, and prints "CANDIDATE <i> <path>" per file. The chosen
candidate becomes a cloned voice: designing once and then cloning keeps the
speaker constant across sentences (measured 2026-12-15: describing per
sentence 0.66 speaker similarity, design-then-clone 0.90).
"""

import argparse
import json
import os
import sys


def main() -> int:
    pcm_out = os.fdopen(os.dup(1), "wb", buffering=0)
    sys.stdout = sys.stderr

    def log(message: str) -> None:
        print(message, file=sys.stderr, flush=True)

    parser = argparse.ArgumentParser()
    parser.add_argument("--model", required=True, help="Hugging Face repo id (resolved in HF_HUB_CACHE) or local folder")
    parser.add_argument("--lang", default="de")
    parser.add_argument("--voice", default="")
    parser.add_argument("--instruct", default="")
    parser.add_argument("--ref-audio", default="")
    parser.add_argument("--ref-text", default="")
    parser.add_argument("--continuation", action="store_true")
    parser.add_argument("--seed", type=int, default=-1)
    parser.add_argument("--speed", type=float, default=1.0)
    parser.add_argument("--plan", default="")
    parser.add_argument("--segments-json", default="")
    parser.add_argument("--design-dir", default="")
    parser.add_argument("--design-count", type=int, default=3)
    parser.add_argument("--design-text", default="")
    parser.add_argument("--no-trim", action="store_true", help="keep the model's own silence around each segment")
    parser.add_argument("--steps", type=int, default=0,
                        help="diffusion/flow steps per audio token (Ming, VoxCPM2: ddpm_steps; Reverb: num_steps); 0 = model default")
    args = parser.parse_args()

    try:
        import numpy as np
        import mlx.core as mx
        from mlx_audio.tts.utils import load_model
    except Exception as error:  # noqa: BLE001
        log(f"ERROR mlx-audio fehlt in der Bridge-Umgebung: {error}")
        return 1

    try:
        model = load_model(model_path=args.model)
    except Exception as error:  # noqa: BLE001
        log(f"ERROR Modell {args.model} konnte nicht geladen werden: {error}".replace("\n", " "))
        return 1
    try:
        # The app passes the energy profile's cap (512 MB in "Maximal").
        mx.set_cache_limit(int(os.environ.get("ABF_MLX_CACHE_MB", "256")) * 1024 * 1024)
    except Exception:  # noqa: BLE001
        pass

    import inspect

    try:
        generate_params = set(inspect.signature(model.generate).parameters)
    except (TypeError, ValueError):
        generate_params = set()

    rate = int(getattr(model, "sample_rate", 24000))

    def voice_kwargs(instruct: str = "") -> dict:
        kwargs: dict = {}
        if args.ref_audio:
            kwargs["ref_audio"] = args.ref_audio
            if args.ref_text:
                kwargs["ref_text"] = args.ref_text
            if args.continuation and args.ref_text:
                kwargs["prompt_audio"] = args.ref_audio
                kwargs["prompt_text"] = args.ref_text
        elif instruct or args.instruct:
            kwargs["instruct"] = instruct or args.instruct
        elif args.voice:
            kwargs["voice"] = args.voice
        if args.speed and abs(args.speed - 1.0) > 1e-3:
            kwargs["speed"] = args.speed
        if args.steps > 0:
            if "ddpm_steps" in generate_params:
                kwargs["ddpm_steps"] = args.steps
            elif "num_steps" in generate_params:
                kwargs["num_steps"] = args.steps
        return kwargs

    def speak(text: str, kwargs: dict) -> "np.ndarray":
        parts = []
        for result in model.generate(text=text, lang_code=args.lang, verbose=False, **kwargs):
            parts.append(np.array(result.audio, dtype=np.float32).reshape(-1))
        mx.eval()
        audio = np.concatenate(parts) if parts else np.zeros(0, dtype=np.float32)
        if not args.no_trim and audio.size:
            # Models pad sentences with silence (Reverb: up to ~45 % of the
            # output); the app's pause engine decides the pauses instead.
            # Use a gentle -50 dB sliding window + generous margins + soft
            # cosine edge fades so soft consonants and sentence endings are
            # never chopped ("abgehackt").
            threshold = 10.0 ** (-50.0 / 20.0)
            win = max(1, int(rate * 0.02))
            rem = len(audio) % win
            padded = np.pad(np.abs(audio), (0, (win - rem) % win))
            peaks = padded.reshape(-1, win).max(axis=1)
            loud_frames = np.nonzero(peaks > threshold)[0]
            if loud_frames.size:
                lead_pad = int(rate * 0.08)
                tail_pad = int(rate * 0.11)
                start = max(0, int(loud_frames[0]) * win - lead_pad)
                end = min(len(audio), (int(loud_frames[-1]) + 1) * win + tail_pad)
                trimmed = audio[start:end].copy()
                fade_in = min(int(rate * 0.012), len(trimmed) // 4)
                fade_out = min(int(rate * 0.020), len(trimmed) // 4)
                if start > 0 and fade_in > 1:
                    ramp = 0.5 * (1.0 - np.cos(np.linspace(0.0, np.pi, fade_in, dtype=np.float32)))
                    trimmed[:fade_in] *= ramp
                if end < len(audio) and fade_out > 1:
                    ramp = 0.5 * (1.0 + np.cos(np.linspace(0.0, np.pi, fade_out, dtype=np.float32)))
                    trimmed[-fade_out:] *= ramp
                audio = trimmed
        try:
            mx.clear_cache()
        except Exception:  # noqa: BLE001
            pass
        return audio

    if args.seed >= 0:
        mx.random.seed(args.seed)

    # ---- Design mode: candidate recordings of a described voice ----------
    if args.design_dir:
        if not args.instruct or not args.design_text:
            log("ERROR Für Stimmentwürfe werden --instruct und --design-text gebraucht.")
            return 1
        try:
            import soundfile as sf
            os.makedirs(args.design_dir, exist_ok=True)
            log("MODEL_LOADED")
            for index in range(max(1, args.design_count)):
                mx.random.seed((args.seed if args.seed >= 0 else 7) + index * 101)
                audio = speak(args.design_text, voice_kwargs(args.instruct))
                path = os.path.join(args.design_dir, f"candidate-{index + 1}.wav")
                sf.write(path, audio, rate, subtype="PCM_16")
                log(f"CANDIDATE {index + 1} {path}")
            log(f"DONE 0 {args.design_count}")
            return 0
        except Exception as error:  # noqa: BLE001
            log(f"ERROR {type(error).__name__}: {error}".replace("\n", " "))
            return 1

    # ---- Speech mode -------------------------------------------------------
    try:
        with open(args.plan, "r", encoding="utf-8") as handle:
            plan = json.load(handle)
    except Exception as error:  # noqa: BLE001
        log(f"ERROR Sprechplan nicht lesbar: {error}")
        return 1
    segments = plan.get("segments", [])
    pauses = plan.get("pauses_ms", [])

    def silence(ms: int) -> bytes:
        return b"\x00\x00" * int(rate * ms / 1000)

    try:
        kwargs = voice_kwargs()
        log("MODEL_LOADED")
        log(f"SAMPLE_RATE {rate}")
        log(f"SEGMENTS_TOTAL {len(segments)}")
        cursor = 0.0
        timed = []
        lead_in = int(plan.get("lead_in_ms", 0))
        if lead_in > 0:
            pcm_out.write(silence(lead_in))
            cursor += lead_in / 1000
        def plausible(text: str, seconds: float) -> bool:
            # German/English narration runs ~10–18 characters per second.
            # Autoregressive models occasionally derail on one sentence
            # (silence, a loop, the previous sentence again — seen with
            # Reverb, 15.12.2026): such a take is far off this range.
            chars = len(text.strip())
            if chars < 15:
                return True
            expected = chars / 14.0 / max(0.25, args.speed or 1.0)
            return 0.35 * expected <= seconds <= 2.6 * expected + 1.0

        for index, text in enumerate(segments):
            audio = np.zeros(0, dtype=np.float32)
            if text.strip():
                base_seed = (args.seed if args.seed >= 0 else 7) + index * 101
                best = None
                for attempt in range(3):
                    # Per-segment seeds: every take is reproducible on its own
                    # and a retry gets a fresh one.
                    mx.random.seed(base_seed + attempt * 7919)
                    take = speak(text, kwargs)
                    seconds = len(take) / rate
                    if plausible(text, seconds):
                        best = take
                        break
                    log(f"RETRY {index} {seconds:.2f}s für {len(text.strip())} Zeichen (Versuch {attempt + 1})")
                    expected = len(text.strip()) / 14.0
                    if best is None or abs(len(take) / rate - expected) < abs(len(best) / rate - expected):
                        best = take
                audio = best if best is not None else audio
            pcm_out.write((np.clip(audio, -1.0, 1.0) * 32767.0).astype("<i2").tobytes())
            duration = len(audio) / rate
            pause = int(pauses[index]) if index < len(pauses) else 0
            if pause > 0:
                pcm_out.write(silence(pause))
                duration += pause / 1000
            timed.append({"index": index, "startSeconds": cursor, "durationSeconds": duration, "text": text})
            cursor += duration
            log(f"SEGMENT_DONE {index} {duration:.3f}")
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
