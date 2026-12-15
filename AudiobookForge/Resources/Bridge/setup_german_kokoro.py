#!/usr/bin/env python3
"""Install a matching German Kokoro checkpoint and voice pack for mlx-audio.

The checkpoint/voice pairing follows the published Kikiri and Thorsten model
cards. Weight-key conversion uses the Kokoro-compatible naming convention
documented by the MIT-licensed litcast project (CorruptCarl/litcast).
"""

import argparse
import json
import os
import shutil
import uuid
from pathlib import Path

from huggingface_hub import HfApi, hf_hub_download
from safetensors.torch import save_file
import torch


SOURCES = {
    "martin": ("kikiri-tts/kikiri-german-martin", "kikiri_german_martin_ep10.pth", "voices/martin.pt"),
    "victoria": ("kikiri-tts/kikiri-german-victoria", "kikiri_german_victoria_ep10.pth", "voices/victoria.pt"),
    "thorsten": ("Thorsten-Voice/Kokoro", "model.pth", "voices/thorsten.pt"),
    # v5: kikiri fine-tune on the CC0 Kerstin dataset (Apache-2.0). Only the
    # stage-2 training checkpoint is published (~1.9 GB incl. optimizer); the
    # converted model is ~310 MB and the download is discarded afterwards.
    "kerstin": ("cryptomilk/kokoro-german-kerstin", "data/kikiri_german_kerstin_stage2_ep10.pth", "voices/df_kerstin.pt"),
    # v5: Software Mansion's German fine-tune (Apache-2.0) with its voice "Anna"
    # (raw float32 [510, 256] voice pack).
    "anna": ("software-mansion/Kokoro-82M-ExecuTorch", "finetunes/kokoro_german_converted.pth", "voices/df_anna.bin"),
}

# Only these sections are Kokoro weights; training checkpoints also carry
# optimizer state, discriminators and epoch counters.
MODEL_SECTIONS = ("bert", "bert_encoder", "predictor", "text_encoder", "decoder")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--voice", choices=sorted(SOURCES), required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()

    target = args.output.expanduser()
    if all((target / name).exists() for name in ("model.safetensors", "config.json", f"voices/{args.voice}.safetensors")):
        print(f"READY {target}", flush=True)
        return 0
    if target.exists():
        raise RuntimeError(f"Zielordner enthält eine unvollständige Installation: {target}")

    repo, model_name, voice_name = SOURCES[args.voice]
    revision = HfApi().model_info(repo).sha
    print(f"DOWNLOAD {repo}@{revision}", flush=True)
    # The original checkpoint is only needed for the conversion: download it
    # into a throwaway cache instead of the shared Hugging Face cache, so it
    # does not stay behind next to the converted model (~310 MB each).
    download_cache = target.parent / f".kokoro-{args.voice}-download-{uuid.uuid4().hex}"
    model_path = hf_hub_download(repo_id=repo, filename=model_name, revision=revision, cache_dir=download_cache)
    voice_path = hf_hub_download(repo_id=repo, filename=voice_name, revision=revision, cache_dir=download_cache)
    config_repo = repo if args.voice == "thorsten" else "hexgrad/Kokoro-82M"
    config_path = hf_hub_download(repo_id=config_repo, filename="config.json", cache_dir=download_cache)

    print("CONVERT checkpoint", flush=True)
    checkpoint = torch.load(model_path, map_location="cpu", weights_only=False)
    if isinstance(checkpoint.get("net"), dict):  # training checkpoint (kikiri stage 2)
        checkpoint = checkpoint["net"]
    weights = {}
    for section, section_dict in checkpoint.items():
        if section not in MODEL_SECTIONS or not isinstance(section_dict, dict):
            continue
        for key, tensor in section_dict.items():
            key = key.removeprefix("module.")
            key = key.replace(".parametrizations.weight.original0", ".weight_g")
            key = key.replace(".parametrizations.weight.original1", ".weight_v")
            weights[f"{section}.{key}"] = tensor.contiguous().float()

    staging = target.parent / f".kokoro-{args.voice}-{uuid.uuid4().hex}"
    (staging / "voices").mkdir(parents=True)
    try:
        save_file(weights, staging / "model.safetensors")
        config = json.loads(Path(config_path).read_text())
        config["model_type"] = "kokoro"
        (staging / "config.json").write_text(json.dumps(config, indent=2))

        if voice_path.endswith(".bin"):  # raw float32 voice pack [510, 256]
            import numpy as np
            voice = torch.from_numpy(np.fromfile(voice_path, dtype=np.float32).reshape(-1, 1, 256).copy())
        else:
            voice = torch.load(voice_path, map_location="cpu", weights_only=True)
        if isinstance(voice, torch.Tensor):
            voice_weights = {"voice": voice.reshape(-1, 1, 256).contiguous().float()}
        else:
            voice_weights = voice
        save_file(voice_weights, staging / "voices" / f"{args.voice}.safetensors")
        (staging / "source.json").write_text(json.dumps({"repo": repo, "revision": revision, "voice": args.voice}, indent=2))
        os.rename(staging, target)
    except BaseException:
        shutil.rmtree(staging, ignore_errors=True)
        raise
    finally:
        shutil.rmtree(download_cache, ignore_errors=True)
    print(f"DONE {target}", flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
