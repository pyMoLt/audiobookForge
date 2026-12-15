#!/usr/bin/env python3
"""Downloads one Hugging Face model snapshot into HF_HUB_CACHE (v5).

Used for the mlx-audio models (ZONOS3-Mini, Ming-3.0-tts, VoxCPM2,
Reverb-TTS). The app sets HF_HUB_CACHE to its own MLX model cache so the
models can be listed and removed from the app.

Output lines: STEP …, PROGRESS <fraction>, DONE <path>, ERROR GATED <repo> | ERROR …
"""

import argparse
import sys


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo", required=True)
    parser.add_argument("--revision", default=None)
    args = parser.parse_args()
    try:
        from huggingface_hub import snapshot_download

        print(f"STEP Lade {args.repo} …", flush=True)
        path = snapshot_download(args.repo, revision=args.revision or None)
        print(f"DONE {path}", flush=True)
        return 0
    except Exception as error:  # noqa: BLE001
        text = f"{type(error).__name__}: {error}".replace("\n", " ")
        if "gated" in text.lower() or "401" in text or "403" in text:
            print(f"ERROR GATED {args.repo}", flush=True)
        else:
            print(f"ERROR {text}", flush=True)
        return 1


if __name__ == "__main__":
    sys.exit(main())
