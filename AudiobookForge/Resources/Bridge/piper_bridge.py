#!/usr/bin/env python3
"""AudiobookForge Piper bridge (v5): one process per chapter, the voice
loaded once, all planned segments spoken in a row.

Before v5 the app started the `piper` command line once per sentence, so
every sentence paid Python start-up plus loading the ONNX voice — the main
reason Piper ran at ~38x in the app versus ~70x in the lab (M5 Pro,
15.12.2026). Same PCM-on-stdout protocol as the Phonon and Pocket bridges:
MODEL_LOADED, SAMPLE_RATE, SEGMENTS_TOTAL, SEGMENT_DONE i dur, DONE, ERROR.
"""
import argparse
import json
import os
import sys
import warnings


def main() -> int:
    pcm_out = os.fdopen(os.dup(1), "wb", buffering=0)
    sys.stdout = sys.stderr

    def log(message: str) -> None:
        print(message, file=sys.stderr, flush=True)

    parser = argparse.ArgumentParser()
    parser.add_argument("--plan", required=True, help="JSON: segments, pauses_ms, lead_in_ms, tail_ms")
    parser.add_argument("--model", required=True, help="voice .onnx")
    parser.add_argument("--config", required=True, help="voice .onnx.json")
    parser.add_argument("--speaker", type=int, default=None)
    parser.add_argument("--length-scale", type=float, default=None)
    parser.add_argument("--noise-scale", type=float, default=None)
    parser.add_argument("--noise-w", type=float, default=None)
    parser.add_argument("--threads", type=int, default=0, help="onnxruntime threads per process (0 = all cores)")
    parser.add_argument("--segments-json", required=True)
    args = parser.parse_args()

    try:

        with warnings.catch_warnings():
            warnings.simplefilter("ignore", DeprecationWarning)
            try:
                from piper_tts import PiperVoice, SynthesisConfig
            except ImportError:  # piper-tts < 1.9 ships the module as `piper`
                from piper import PiperVoice, SynthesisConfig

        if args.threads > 0:
            # Several chapter workers run side by side: without a cap every
            # process spins up one onnxruntime thread per core and they
            # trample each other (measured: 4 processes 68x, 8 → 54x).
            import onnxruntime

            original = onnxruntime.InferenceSession

            def capped(path, sess_options=None, *rest, **kwargs):
                options = sess_options or onnxruntime.SessionOptions()
                options.intra_op_num_threads = args.threads
                options.inter_op_num_threads = 1
                return original(path, options, *rest, **kwargs)

            onnxruntime.InferenceSession = capped

        plan = json.load(open(args.plan, encoding="utf-8"))
        segments = plan["segments"]
        pauses = plan.get("pauses_ms", [])

        voice = PiperVoice.load(args.model, config_path=args.config)
        syn = SynthesisConfig(
            speaker_id=args.speaker,
            length_scale=args.length_scale,
            noise_scale=args.noise_scale,
            noise_w_scale=args.noise_w,
        )
        rate = int(voice.config.sample_rate)
        log("MODEL_LOADED")
        log(f"SAMPLE_RATE {rate}")
        log(f"SEGMENTS_TOTAL {len(segments)}")

        def silence(ms: int) -> bytes:
            return b"\x00\x00" * int(rate * ms / 1000)

        cursor = 0.0
        timed = []
        lead_in = int(plan.get("lead_in_ms", 0))
        if lead_in > 0:
            pcm_out.write(silence(lead_in))
            cursor += lead_in / 1000
        import time
        for index, text in enumerate(segments):
            seg_t0 = time.perf_counter()
            samples = 0
            if text.strip():
                # Piper splits a segment into its own sentences: all chunks
                # of one planned segment form one timed segment.
                for chunk in voice.synthesize(text, syn_config=syn):
                    data = chunk.audio_int16_bytes
                    samples += len(data) // 2
                    pcm_out.write(data)
            seg_dt = time.perf_counter() - seg_t0
            duration = samples / rate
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
