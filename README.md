<p align="center">
  <img src=".github/assets/icon.png" width="128" height="128" alt="AudiobookForge icon">
</p>

<h1 align="center">AudiobookForge</h1>

<p align="center">
  <strong>Turn PDFs and EPUBs into chaptered M4B audiobooks on your Mac.</strong><br>
  Local neural TTS · voice cloning · AI summaries &amp; figure descriptions · pixel-art ambient scenes
</p>

<p align="center">
  <a href="https://github.com/pyMoLt/audiobookForge/releases/latest"><img src="https://img.shields.io/github/v/release/pyMoLt/audiobookForge?label=download&color=6c5ce7" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-555" alt="macOS 26+">
  <img src="https://img.shields.io/badge/Apple%20Silicon-only-555" alt="Apple Silicon">
  <img src="https://img.shields.io/badge/Swift-6-f05138" alt="Swift 6">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-555" alt="MIT license"></a>
</p>

<p align="center">
  <img src=".github/assets/overview.jpg" width="860" alt="AudiobookForge library with the pixel bookcase and the sorting desk">
</p>

Drop a PDF or EPUB into AudiobookForge, review the detected chapters, pick a voice and press Start: AudiobookForge produces a chaptered M4B or MP3 audiobook right on your Mac. Document parsing, speech synthesis, voice cloning, loudness normalization and the built-in ambient player all run locally on Apple Silicon. There is no cloud account, no subscription and no telemetry.

<p align="center">
  <img src=".github/assets/librarian-cat.gif" width="640" alt="The librarian cat with her round glasses at the library desk, pixel art drawn entirely from code">
  <br><sub>Meet the librarian: she keeps watch at the sorting desk while new books wait to be shelved. Every pixel of her, her desk and every ambient scene is drawn by code — no image assets.</sub>
</p>

## Features

**Document & chapter pipeline**
- Multi-column PDF layout reconstruction, automatic table-of-contents and numbered-heading detection, EPUB3 spine/TOC extraction and Apple Vision OCR fallback for scanned pages.
- Automatic clean-up of page headers, footers, citation brackets, URLs, figure callouts and front/back matter before speech synthesis.
- Calm speech normalization for abbreviations, numbers, units and dates, plus customizable pronunciation lexicons and natural pause rhythm between sentences, paragraphs and headings.
- Post-synthesis quality check with automatic retry and EBU R128 loudness normalization into chaptered `.m4b` (AAC with embedded cover and chapter markers) or tagged `.mp3` chapter files.

**Neural TTS & voice cloning**
- Thirteen local synthesis engines — CoreML / Neural Engine, MLX, PyTorch and ONNX — from >100× real-time narrators to zero-shot voice cloning; every engine shows its license (commercial / non-commercial) and backend.
- **314 bundled voice previews** included offline so you can audition every catalog voice before downloading a model.
- Create your own voices via microphone recording, audio file import or a **text description** (designed once, then cloned so the speaker stays constant), and choose the cloning engine per voice (Reverb, ZONOS3, Pocket TTS, VoxCPM2, Ming, OmniVoice).
- **Re-narrate any book**: right-click a finished audiobook and choose *Re-voice…* to switch voices or engines while keeping all chapter edits, AI summaries and figure descriptions intact.

**Optional local AI summaries & figure descriptions**
- Connect to oMLX, LM Studio or any custom OpenAI-compatible endpoint to turn dense textbooks, lecture scripts or papers into structured audio summaries.
- Optional **AI chapter outlining** merges fragmented sections and carries transition context across chunk boundaries.
- Optional **Vision pass** crops charts and diagrams from PDFs and weaves concise spoken figure descriptions into the narration.

**Your library as a pixel bookcase**
- Books stand on a pixel-art bookcase grouped by topic, folder or author; split it into **walls** you switch with tabs, and let compartments grow with their books.
- New books wait on the **sorting desk**, a little pixel-art game above the case: the librarian cat breathes, blinks, glances at the waiting books, flicks an ear and swishes her tail. Each book lies there with its title on the spine and a note suggesting its compartment; shelve it by drag and drop or right-click, take all suggestions at once — or switch on automatic shelving. Click the cat to pet her.
- Decorate with 20 pixel objects (lamps, ladder, globe, microscope, fairy lights …), placed freely in a compartment or on top of the bookcase.

<p align="center">
  <img src=".github/assets/desk.jpg" width="760" alt="The sorting desk: new books lie in pixel-art piles with suggestion slips while the librarian cat keeps watch">
</p>

**Built-in player & ambient scenes**
- Listen inside the app with chapter navigation, playback speed control, sleep timer and automatic position memory.
- Eight **pixel-art scenes drawn entirely from code** — a fireplace room with a sleeping dog and snow at the window, rain park, storm farm, forest stream, river valley, moonlit sea, neon city and a sleeping-car compartment at sunset — with **CC0 ambient soundscapes** and randomized stereo one-shot events underneath your book.
- Everything moves live while the scene plays (flames, the dog's wagging tail, rain, waves, traffic, the landscape past the train window while the carriage knocks over the points) and stands still when you pause, run on battery saver or switch to another app. Every few minutes something rare happens: a mouse scurries past the fire, a duck family crosses the pond, a whale surfaces, an airship drifts over the city, the train crosses a steel bridge …
- **Pixel detail** in Settings → Appearance: *Low* (default) keeps the chunky pixels, *High* draws the scenes, the librarian and the shelf cat at twice the resolution with wood grain, stone and fabric texture. A small **Without animation** switch in the ambience panel keeps the scene still while the sound plays on.

<p align="center">
  <img src=".github/assets/scenes.png" width="760" alt="The eight code-drawn ambient scenes">
</p>

**Made to feel at home**
- **Flow Design System** with light, dark or system appearance, six accent colors (Violet, Coral, Teal, Amber, Rose, Slate) and scalable typography (XS to XXL).
- Interface available in **English, German, French, Spanish and Italian** (follows macOS or set manually in Settings).

<p align="center">
  <img src=".github/assets/voices.jpg" width="420" alt="Voice Gallery and TTS engines">
  <img src=".github/assets/pipeline.jpg" width="420" alt="Chapter review and conversion pipeline">
</p>
<p align="center">
  <img src=".github/assets/settings.jpg" width="420" alt="Appearance and AI server settings">
</p>

## TTS Engines

Pick the engine that matches your language, speed and voice preferences. Model weights are downloaded only when you install an engine in the app.

| Engine | Backend | Languages | Cloning | License | Max. speed* |
|---|---|---|---|---|---|
| **Supertonic 3** | CoreML / Neural Engine (MLX fallback) | DE, EN, FR, ES, IT · 10 voices | — | OpenRAIL-M | ~119× |
| **Phonon 40m / 31m** (Gradium) | CPU `q8` · Neural Engine on battery | DE, EN, FR, ES · 78 voices | — | CC BY-NC 4.0 | ~138× |
| **Piper** | ONNX (CPU) | DE, EN · per-voice downloads | — | MIT / per voice | ~127× |
| **Kitten TTS 2 nano** | ONNX (CPU) | DE, EN, FR, ES, IT · 25 voices | — | Apache 2.0 | ~90× |
| **Kokoro** (incl. German Martin, Victoria, Thorsten, Kerstin, Anna) | MLX (GPU) | EN, DE, FR, ES, IT | — | Apache 2.0 | ~53× |
| **kikiri-de** | PyTorch (MPS) | DE · 2 voices | — | Apache 2.0 | ~28× |
| **Reverb-TTS** | MLX | DE, EN, FR, ES, IT | Yes (default) | CC BY-NC 4.0 | ~28× |
| **Pocket TTS** (Kyutai) | PyTorch (CPU) | DE, EN, FR, ES, IT · 24 voices/lang | Yes | CC BY 4.0 | ~27× |
| **ZONOS3-Mini** | MLX | DE, EN, FR, ES, IT · 11 voices | Yes | Apache 2.0 | ~17× |
| **Ming-3.0 TTS 0.5B** | MLX | DE, EN, FR, ES · 2 voices | Yes + describe | MIT | ~6.5× |
| **VoxCPM2** | MLX | DE, EN, FR, ES, IT | Yes + describe | Apache 2.0 | ~3× |
| **OmniVoice** | MLX | 600+ languages | Yes (zero-shot) | CC BY-NC | ~1× |
| **macOS System Voices** | Apple Speech | system voices | — | macOS | — |

\* Real pipeline incl. mastering and M4B, "Maximum" energy mode, MacBook Pro M5 Pro (15.12.2026). *Balanced* uses half the workers and cores, *Battery saver* one worker on the efficiency cores.

## Install

1. Download `AudiobookForge-5.2.0-macos-arm64.dmg` (or `.zip`) from [Releases](https://github.com/pyMoLt/audiobookForge/releases/latest), unzip it and move **AudiobookForge.app** to `/Applications`.
2. Because the app is **ad-hoc signed** and not notarized with an Apple Developer ID, macOS Gatekeeper blocks the first launch. Either clear the quarantine attribute in Terminal:
   ```bash
   xattr -dr com.apple.quarantine /Applications/AudiobookForge.app
   ```
   or try to open the app once, then go to **System Settings → Privacy & Security** and click **Open Anyway**.
3. Install `ffmpeg` (`brew install ffmpeg`) for M4B/MP3 packaging, pick a TTS engine under **Settings → Engines & Downloads**, and drop in your first PDF or EPUB.

Requirements: a Mac with Apple Silicon (M1 or newer) and macOS 26 or newer.

## Privacy

| What | Where it goes |
|---|---|
| Books, extracted text, chapter audio, voice clones and library data | Stay on your Mac (`~/Library/Application Support/AudiobookForge`) |
| AI summaries & figure descriptions | Sent only to the local/LAN OpenAI-compatible endpoint you configure (`127.0.0.1` by default) |
| Network | Only when you download TTS models, runtimes or voices — speech synthesis itself runs strictly offline once a model is installed |

AudiobookForge never uploads your documents, voice recordings or listening history to any external service.

## Build from source

You need full Xcode 26 or newer, [Tuist](https://tuist.io) (`brew install tuist`) and `ffmpeg` (`brew install ffmpeg`).

```bash
# Generate the Xcode workspace and build Debug
tuist generate --no-open
tuist build

# Run the unit test suite (uses temporary directories and mocked LLM transport)
tuist test

# Build an ad-hoc signed Release app into ../releases/ and /Applications
scripts/build_app.sh
```

| Folder | Contents |
|---|---|
| `AudiobookForge/Sources/App/` | Application entry point, environment wiring, CLI automation hooks |
| `AudiobookForge/Sources/Models/` | `BookProject`, `Chapter`, `RunProgress`, `AppSettings`, `VoiceCatalog` |
| `AudiobookForge/Sources/Pipeline/` | PDF/EPUB extraction, chapter outlining, AI summarization, TTS engines, M4B/MP3 packager |
| `AudiobookForge/Sources/Services/` | `PipelineController`, `LibraryStore`, `AudioPlayerService`, `AmbientEngine`, model managers |
| `AudiobookForge/Sources/UI/` | Flow Design System, library shelf, chapter review, voice gallery, ambient player, settings |
| `AudiobookForge/Sources/UI/Player/Procedural/` | `PixelKit`: the code that draws every ambient scene, the librarian cat and her desk (palettes, dithering, light, noise, pixel font) |
| `AudiobookForge/Resources/` | Python bridges (MLX, PyTorch, ONNX), 314 bundled voice samples, CC0 ambient loops, shelf decor sprites, string catalog |
| `Helpers/` | Precompiled universal-M1 Core ML exporter (`phonon-coreml-export`, xn-ptts 0.9.0) for Phonon Neural Engine models |
| `AudiobookForgeTests/` | Unit, snapshot and pipeline integration tests |
| `scripts/` | Build, localization catalog (`l10n_*.json`), shelf sprites, ambient audio and the scene lab (`scripts/scene_lab`: renders the code-drawn scenes to PNG/GIF for review) |

## Versions

| Version | Highlights |
|---|---|
| **5.2.0** | Every ambient scene and the library desk drawn from code (no image assets), live motion plus rare random events, pixel detail low/high, the pixel librarian cat with pixel-art desk books |
| **5.1.0** | Library walls and growing compartments, sorting desk, decor pack, fully offline synthesis, lower energy use |
| **5.0.0** | Six new engines (Kitten, kikiri, ZONOS3, Ming, VoxCPM2, Reverb), Supertonic on the Neural Engine, cloning engine per voice + voice design, Piper/Kitten/Phonon up to 3× faster, graded energy profiles |
| **4.4.0** | Calm text normalization, post-synthesis audio quality check, configurable Phonon steps, universal M1–M4 Core ML exporter, expression sliders |
| **4.0.0** | Gradium Phonon 40m & Kyutai Pocket TTS engines, 236 bundled voice previews, re-voicing for completed books, French/Spanish/Italian UI |
| **3.0.0** | Flow Design System, voice gallery & local voice cloning, AI chapter outlines & figure descriptions, built-in player with ambient soundscapes |
| **2.0.0** | Direct compressed chapter streaming (no WAV intermediates), persistent pause/resume, automatic local LLM unloading |
| **1.0.0** | Initial PDF/EPUB to chaptered M4B/MP3 audiobook converter with Kokoro MLX and Piper |

See the [changelog](CHANGELOG.md) for full release notes.

## Credits and license

AudiobookForge is released under the [MIT License](LICENSE). It integrates [FluidAudio](https://github.com/FluidInference/FluidAudio), [gradium-ai/xn-ptts](https://github.com/gradium-ai/xn-ptts), [Kyutai Pocket TTS](https://github.com/kyutai-labs/pocket-tts), [Kokoro](https://huggingface.co/hexgrad/Kokoro-82M), [Piper](https://github.com/rhasspy/piper), [MLX Audio](https://github.com/Blaizzy/mlx-audio) and CC0 field recordings from [Freesound](https://freesound.org). See [THIRD_PARTY.md](THIRD_PARTY.md) for complete model weight licenses and audio attributions.
