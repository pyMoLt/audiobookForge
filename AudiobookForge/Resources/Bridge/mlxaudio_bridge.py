#!/usr/bin/env python3
"""AudiobookForge's generic mlx-audio synthesis bridge.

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
speaker constant across sentences.
"""

import argparse
import gc
import inspect
import json
import os
import re
import sys


CLAUSE_CONJUNCTIONS = (
    "und", "oder", "aber", "denn", "sondern", "weil", "dass", "daß",
    "obwohl", "während", "wenn", "falls", "damit", "sodass", "wobei",
    "welcher", "welche", "welches", "jedoch", "allerdings",
    "and", "but", "or", "because", "although", "while", "when", "which",
    "that", "whereas", "however", "since",
)


def split_long_segment(text: str, max_chars: int) -> list[str]:
    """Splits an overlong sentence at natural clause boundaries.

    Masked-diffusion models such as Reverb-TTS estimate total frame count from
    character ratios and lose text-to-audio alignment past ~165-180 characters,
    causing trailing gibberish or dead air. Splitting long sentences at natural
    clauses and stitching them back into one segment keeps read-along timing
    exact while keeping every single model call inside its stable duration band.
    """
    cleaned = re.sub(r"\s+", " ", text).strip()
    if max_chars <= 0 or len(cleaned) <= max_chars:
        return [cleaned] if cleaned else []

    def best_cut(chunk: str) -> int:
        # Target balanced pieces (at least ~45% of max_chars) so Reverb never
        # receives tiny 40-char fragments while still staying comfortably inside
        # its stable duration-estimation window.
        upper = min(len(chunk) - 1, max_chars)
        lower = max(55, int(max_chars * 0.45))
        mid = min(upper, max(lower, len(chunk) // 2))

        # 1. Strong clause punctuation (; : — –) inside [lower, upper]
        strong_positions = [
            m.end() for m in re.finditer(r"[;:—–]\s+", chunk[: upper + 1])
            if m.end() >= lower
        ]
        if strong_positions:
            return min(strong_positions, key=lambda pos: abs(pos - mid))

        # 2. Comma before a conjunction (", und ", ", weil ", ", which ", ...)
        conj_pattern = r",\s+(?:" + "|".join(CLAUSE_CONJUNCTIONS) + r")\b"
        conj_positions = [
            m.start() + 2 for m in re.finditer(conj_pattern, chunk[: upper + 1], flags=re.IGNORECASE)
            if (m.start() + 2) >= lower
        ]
        if conj_positions:
            return min(conj_positions, key=lambda pos: abs(pos - mid))

        # 3. Any comma inside [lower, upper]
        comma_positions = [
            m.end() for m in re.finditer(r",\s+", chunk[: upper + 1])
            if m.end() >= lower
        ]
        if comma_positions:
            return min(comma_positions, key=lambda pos: abs(pos - mid))

        # 4. Closing parenthesis / quote boundary
        paren_positions = [
            m.end() for m in re.finditer(r"[)»”\"]\s+", chunk[: upper + 1])
            if m.end() >= lower
        ]
        if paren_positions:
            return min(paren_positions, key=lambda pos: abs(pos - mid))

        # 5. Last whitespace at or before upper
        space = chunk.rfind(" ", lower, upper + 1)
        if space > 0:
            return space + 1
        space_any = chunk.rfind(" ", 1, upper + 1)
        return space_any + 1 if space_any > 0 else upper

    pieces: list[str] = []
    remaining = cleaned
    while len(remaining) > max_chars:
        cut = best_cut(remaining)
        head = remaining[:cut].strip()
        tail = remaining[cut:].strip()
        if not head or not tail:
            break
        # Avoid leaving a tiny fragment shorter than 18 chars when possible.
        if len(tail) < 18 and len(remaining) <= int(max_chars * 1.18):
            break
        pieces.append(head)
        remaining = tail
    if remaining:
        pieces.append(remaining)
    return pieces


def trim_silence(audio, rate: int, threshold_db: float = -50.0, lead_pad_s: float = 0.08, tail_pad_s: float = 0.11):
    """Trims leading and trailing near-silence with soft cosine edge fades."""
    import numpy as np

    if audio.size == 0:
        return audio
    threshold = 10.0 ** (threshold_db / 20.0)
    win = max(1, int(rate * 0.02))
    rem = len(audio) % win
    padded = np.pad(np.abs(audio), (0, (win - rem) % win))
    peaks = padded.reshape(-1, win).max(axis=1)
    loud_frames = np.nonzero(peaks > threshold)[0]
    if not loud_frames.size:
        return audio
    lead_pad = int(rate * lead_pad_s)
    tail_pad = int(rate * tail_pad_s)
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
    return trimmed


def longest_internal_silence(audio, rate: int, threshold_db: float = -48.0) -> float:
    """Returns the longest contiguous near-silent run (in seconds) inside audio."""
    import numpy as np

    if audio.size == 0:
        return 0.0
    threshold = 10.0 ** (threshold_db / 20.0)
    win = max(1, int(rate * 0.02))
    rem = len(audio) % win
    padded = np.pad(np.abs(audio), (0, (win - rem) % win))
    silent = padded.reshape(-1, win).max(axis=1) <= threshold
    if not silent.any():
        return 0.0
    longest = 0
    current = 0
    for flag in silent:
        if flag:
            current += 1
            if current > longest:
                longest = current
        else:
            current = 0
    return longest * (win / float(rate))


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
    parser.add_argument("--max-segment-chars", type=int, default=0,
                        help="split longer sentences at clause boundaries before synthesis (0 = disabled)")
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
        mx.set_cache_limit(int(os.environ.get("ABF_MLX_CACHE_MB", "256")) * 1024 * 1024)
    except Exception:  # noqa: BLE001
        pass

    try:
        generate_params = set(inspect.signature(model.generate).parameters)
    except (TypeError, ValueError):
        generate_params = set()

    rate = int(getattr(model, "sample_rate", 24000))
    is_reverb = "ref_tokens" in generate_params and "class_temperature" in generate_params

    # Pre-encode the reference clip once for Reverb-TTS so the audio codec does
    # not re-run on every sentence. Leave the clip's natural trailing breath
    # intact (never aggressively trim ref_audio), otherwise Reverb's prefix
    # boundary can eat the opening syllable of the next generated clause.
    cached_ref_tokens = None
    if is_reverb and args.ref_audio and hasattr(model, "audio_tokenizer"):
        try:
            from mlx_audio.utils import load_audio

            wav_mx = load_audio(str(args.ref_audio), sample_rate=rate)
            wav_np = np.array(wav_mx, dtype=np.float32).reshape(-1)
            max_ref_samples = int(rate * 9.8)
            if wav_np.size > max_ref_samples:
                # Only trim excessive silence if the reference clip actually exceeds
                # Reverb's 10-second reference limit, preserving a natural 250 ms tail.
                wav_np = trim_silence(wav_np, rate, threshold_db=-45.0, lead_pad_s=0.08, tail_pad_s=0.25)
                if wav_np.size > max_ref_samples:
                    wav_np = wav_np[:max_ref_samples]
            if wav_np.size >= int(rate * 0.5):
                ref_arr = mx.array(wav_np, dtype=mx.float32)
                cached_ref_tokens = model.audio_tokenizer.encode(ref_arr[None, :, None])[0]
                mx.eval(cached_ref_tokens)
        except Exception:  # noqa: BLE001
            cached_ref_tokens = None

    def voice_kwargs(instruct: str = "") -> dict:
        kwargs: dict = {}
        if cached_ref_tokens is not None:
            kwargs["ref_tokens"] = cached_ref_tokens
            if args.ref_text:
                kwargs["ref_text"] = args.ref_text
        elif args.ref_audio:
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
            audio = trim_silence(audio, rate, threshold_db=-50.0, lead_pad_s=0.08, tail_pad_s=0.11)
        return audio

    def plausible(text: str, audio: "np.ndarray") -> bool:
        chars = len(text.strip())
        if chars < 15:
            return True
        seconds = len(audio) / float(rate)
        expected = chars / 14.0 / max(0.25, args.speed or 1.0)
        if is_reverb:
            if not (0.42 * expected <= seconds <= 1.85 * expected + 0.9):
                return False
            if longest_internal_silence(audio, rate) > 1.8:
                return False
            return True
        return 0.35 * expected <= seconds <= 2.6 * expected + 1.0

    def synthesize_clause(clause: str, base_seed: int, kwargs: dict, seg_index: int) -> "np.ndarray":
        best = None
        expected = len(clause.strip()) / 14.0 / max(0.25, args.speed or 1.0)
        for attempt in range(3):
            mx.random.seed(base_seed + attempt * 7919)
            take = speak(clause, kwargs)
            if plausible(clause, take):
                return take
            seconds = len(take) / float(rate)
            log(f"RETRY {seg_index} {seconds:.2f}s für {len(clause.strip())} Zeichen (Versuch {attempt + 1})")
            if best is None or abs(seconds - expected) < abs(len(best) / float(rate) - expected):
                best = take
        return best if best is not None else np.zeros(0, dtype=np.float32)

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

    clause_gap = np.zeros(int(rate * 0.065), dtype=np.float32)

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

        import time
        for index, text in enumerate(segments):
            seg_t0 = time.perf_counter()
            audio = np.zeros(0, dtype=np.float32)
            if text.strip():
                clauses = split_long_segment(text, args.max_segment_chars) if args.max_segment_chars > 0 else [text]
                clause_audios = []
                for c_idx, clause in enumerate(clauses):
                    if not clause.strip():
                        continue
                    base_seed = (args.seed if args.seed >= 0 else 7) + index * 101 + c_idx * 17
                    piece = synthesize_clause(clause, base_seed, kwargs, index)
                    if piece.size:
                        if clause_audios:
                            clause_audios.append(clause_gap)
                        clause_audios.append(piece)
                if clause_audios:
                    audio = np.concatenate(clause_audios)
            seg_dt = time.perf_counter() - seg_t0
            pcm_out.write((np.clip(audio, -1.0, 1.0) * 32767.0).astype("<i2").tobytes())
            duration = len(audio) / rate
            pause = int(pauses[index]) if index < len(pauses) else 0
            if pause > 0:
                pcm_out.write(silence(pause))
                duration += pause / 1000
            timed.append({"index": index, "startSeconds": cursor, "durationSeconds": duration, "text": text})
            cursor += duration
            log(f"SEGMENT_DONE {index} {duration:.3f}")
            if (index + 1) % 20 == 0:
                gc.collect()
                try:
                    mx.clear_cache()
                except Exception:  # noqa: BLE001
                    pass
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
    finally:
        try:
            del model
            cached_ref_tokens = None
            gc.collect()
            mx.clear_cache()
        except Exception:  # noqa: BLE001
            pass


if __name__ == "__main__":
    sys.exit(main())
