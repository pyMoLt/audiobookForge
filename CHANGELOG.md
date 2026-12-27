# Changelog

All notable changes to **AudiobookForge** are documented in this file.

## [5.2.2] - 2026-12-27

### Added
- **Apple Silicon hardware detection & RAM profiles (`16 / 24 / 48 / 64 GB+`)**: dynamically reads `hw.nperflevels`, `hw.perflevel{N}.name`, and core counts from macOS (e.g. `5 Super + 10 Performance` on M5 Pro, `Performance + Efficiency` on M1–M4, and 3-tier layouts on future M6+ chips), distinguishes Base / Pro / Max / Ultra tiers and Desktop Macs (iMac, Mac mini, Mac Studio, Mac Pro) without a battery, scales safe max worker caps, MLX buffer cache (`ABF_MLX_CACHE_MB`), and the physical RAM-watchdog ceiling (including 8 GB Macs) — plus a 1-click *Apply recommendations* button.
- **Optional Saver-only power limit (off / full by default)**: under *Settings → Performance → Advanced · Power Limit (Saver only)*, optionally throttle local speech-engine sustained draw (`Full / Quiet 65% / Very quiet 40%`) via inter-segment pacing and/or send oMLX's official per-request `gpu_power_limit_w` cap (`10…60 W`) exclusively when Saver mode is active.
- **Top-right Always-on-Top pin button**: quick toggle in the Library and Settings toolbar matching the Player's pin button so window pinning can be switched from anywhere in the app.
- **Selectable code-rendered app icons**: choose between *Fireplace & Book*, four *Sleeping Cat* pixel variants, *Pixel Book & Sound*, and *Minimal Soundwave Book* live under *Settings → Appearance*.
- **Batch folder import & automatic book queue**: drag-and-drop or pick entire folders of PDFs/EPUBs (recursively skipping hidden files and `__MACOSX`), configure each book, and let queued books synthesize back-to-back with automatic engine and Metal memory release between stages and books.
- **Chapter text & progress preview during creation + live pre-synthesis voice/speed switch**: click any chapter in the workshop to inspect its original and condensed text live; switch narrator voice or speed before synthesis starts.
- **Custom chat parameters & prompt template modes**: add typed `CustomChatKwarg` entries (`chat_template_kwargs` or top-level request body) globally or per Model Profile, delete saved Model Profiles directly, switch between *Default* and *Custom Templates* without losing custom drafts, and edit prompts with live syntax highlighting for `{{placeholders}}` and `## ` headings.
- **Selectable audio enhancement strength**: pick *Gentle*, *Standard*, or *Strong* de-essing under *Settings → Output*.
- **Full 5-language localization (`de`, `en`, `fr`, `es`, `it`)**: all 1,888 catalog entries translated across German, English, French, Spanish, and Italian (with technical pipeline/LLM logs kept in English for FR/ES/IT).

### Changed
- **Benchmarked engine throughput optimizations (full audio quality preserved)**: removed per-segment `mx.clear_cache()` thrashing across MLX bridges (batched cleanup every 20 segments + `finally`), switched ONNX thread sharing (`CPUShare`) to floor division to eliminate oversubscription, switched Pocket TTS to `torch.no_grad()`, and tuned hardware-aware Maximum/Balanced defaults (M5 Pro 48 GB peaks: Phonon `155×`, Piper `148×`, Supertonic CoreML `180×` Release, Kitten `109×`, Kokoro DE `50×`, Reverb `39.5×` at full 16 steps, Pocket `31×`, kikiri-de `28.5×`, ZONOS3 `17.7×`, Ming-3.0 `7.6×`).
- **Aggregated parallel LLM `Tokens/s`**: when running multiple concurrent LLM calls, the workshop now reports true combined throughput (e.g. `198 tokens/s (2× parallel)`) instead of a single stream's rate.
- **Universal PDF extraction & smart auto-splitting**: spanning-band two-column PDF ordering, paired two-column glossary/table row detection, unnumbered IMRaD paper heading detection, `ChapterHierarchyPolicy` (keeps standard papers flat while grouping large textbooks), and oversized-chapter semantic subdivision.
- **Reverb-TTS stability on long German sentences**: clause-level splitting (`reverbMaxSegmentCharacters`, default `165`), untrimmed reference token caching, and configurable diffusion steps (`16` default) eliminate tail hallucinations and silence drift.
- **Cleaner Settings layout & modernized Setup Assistant**: surfaced Appearance preview, Glass, and Pixel Detail (with live cat preview) at top level; hid engine-specific sliders when an engine is not installed; ensured runtimes always install before voices/models; modernized the 3-path Setup Assistant (Supertonic CoreML / Kokoro MLX / macOS Voices + inline LLM setup).

### Fixed
- **kikiri-de parallel startup race**: fixed concurrent `shorten_espeak_data_path()` directory rename collision when running multiple workers.
- **Settings scroll reset & instant installed-engine visibility**: switching Settings tabs now resets scroll position to the top, and installed engine worker rows appear immediately on first expansion.
- **Chapter split editor instant full-width layout** and close (`×`) button on the Summary Diff sheet.
- **Smart auto-split preservation**: prevented `ChapterRebundler` from re-merging freshly auto-split monolithic documents on import.

## [5.2.1] - 2026-12-27

### Added
- **Duplicate import detection**: importing a PDF or EPUB that is already in your library (same path, same filename & size, or same title & author) prompts you to open the existing book, re-voice it, or import a new copy anyway.
- **Complete & safe book deletion**: deleting a book from the sidebar, Continue Listening, or the bookcase now offers *Delete Everything (incl. Audiobook Files)* alongside *Remove from Library Only* — with strict safety guards ensuring your original PDF/EPUB and shared folders are never touched.
- **Graphical two-column chapter editor & parent sections (*Oberkapitel*)**: preserves top-level PDF outline sections as collapsible groups in the player and workshop; adds 1-click smart splitting (*Split into 2/3 parts*, *Split at subheadings*) in Review and a redesigned chapter editor with visual timeline, drag-and-drop reordering and merging, multi-select merge, movable paragraph boundary bars (`↑`/`↓`), and `⌘Z` undo.
- **Share & Export sheet**: available from the player `•••` menu and right-click menus on finished books — previews and optionally bundles fine chapter marks into parent sections via lossless `ffmpeg -c:a copy` remuxing (or MP3 chapter ZIPs), customizes metadata/cover, and shares directly via macOS AirDrop / Share (`NSSharingServicePicker`) or *Save Copy*. Settings → Output also lets you choose parent-section bundling as default for M4B/M4A exports.
- **Dedicated Vision endpoint & LM Studio lifecycle**: choose a Vision model from the fetched model dropdown under *AI & Summary* or configure a separate Vision server under *Images* (with its own Keychain API key). Automatic start and post-AI unload/stop before TTS now work for both **oMLX** and **LM Studio** (`lms` CLI).
- **AI Trench Run**: during image description and AI summarization, a code-drawn pixel starfighter flies along trench sectors toward a pixel battle station (0 % CPU when paused / reduced motion; toggleable in Appearance → Fun & Easter Eggs). The *Very Long Dog* stays for speech synthesis.
- **1-click shelving & Auto-Sort on the desk banner**: compact librarian cat banner with a direct *Auto-Sort* toggle and a 1-click arrow beside each waiting book to file it into its suggested category.

### Changed
- **Voice picker popover in Review**: replaces the flat native *Change* menu with the grouped pill popover featuring inline audio previews (using a passage from the current book), search, language switching, and proper custom-voice names.
- **Chip-agnostic cloning speed tiers**: clone engine pickers now display neutral speed symbols and tiers alongside the exact license instead of hardcoded M5-specific multipliers.
- **Cleaner AI settings**: removed the personal oMLX preset override toggle; *Server decides* now applies cleanly across all backends.
- **Small UI improvements**: matched button sizing for *Record / Import* and *Describe* in Voices, clear DE/EN auto RAM limit readout in Performance, `~`-abbreviated output path in Output, instant engine list skeleton with async size loading in Engines & Downloads, and no duplicate menu indicator on custom voice cards.

### Fixed
- **Bookshelf & spine colors**: fixed swapped red/blue pixel channels in `ShelfTextureCache` so wood renders warm brown and red/blue spines keep their true colors.
- **Voice Gallery gender filter**: fixed broken localized string comparison so *Female* and *Male* filters return matching voices.
- **Full localization & clean workshop log**: localized all remaining German UI labels, progress strings, error messages, storage labels, diagnostics entries (including CoreML Supertonic and optional engines), and live mini-terminal output into English, and changed the English *Standard* button label to *Default*.
- **Achievement accuracy**: fixed six edge cases across `Achievement.earned` and `ShelfDeskStore` (unfinished/zero-audio guard, narrated-only chapters for *Answer 42* & *Long Neck*, complete durations for *Espresso*, output language for *Polyglot*, deduplicated distinct titles & non-generic authors for *Fan Club*, unique shelved books for *Library Cat*), fixed XXL text clipping, and added a confirmed *Reset* button.

## [5.2.0] - 2026-12-16

### Added
- Eight more achievements to discover.

### Changed
- **Every ambient scene is now drawn from code** (no image assets): fireplace room, rain park, storm farm, forest stream, river valley, night ocean, neon city and train compartment — coarse pixel art with live motion (only while the scene plays, ~0.1–0.4 ms per frame at 15 Hz).
- **Rare events** in every scene, at random every 5–10 minutes: a mouse and a collapsing log by the fire, a duck family and a red umbrella in the rain, a lightning strike and a lit barn in the storm, a deer and a squirrel in the forest, a hot-air balloon, a leaping fish and a flock of birds over the river, a ship, a whale and a shooting star at sea, an airship, a flying car and a power flicker in the city, a tunnel and an oncoming train on the journey.
- **Library desk banner** redrawn from code: a cute pixel cat with round librarian glasses who breathes, blinks, looks at the books, flicks an ear and swishes her tail; waiting books are pixel-art books with their titles on the spine and the suggestion as a slip tucked in, plus a "+N" slip. The banner only appears while books wait.
- With the sidebar open, the scene shifts so its subject stays centred behind the book; the fireplace room is darker and cosier.
- **The server decides**: new setups send no temperature and no thinking switch until you set one. With thinking on *model default* no budget is sent, and the output length can be left to the server. Values you already saved stay as they are. If a server rejects a value, the request is sent once more without the optional ones.
- README rewritten for 5.2: the librarian cat, the code-drawn scenes, the sorting desk and fresh screenshots of a public-domain demo library.

### Fixed
- The README screenshot test no longer touches the app's own desk, wall, player and listening-time settings.
- Quitting while a book is being narrated no longer leaves it stuck: at the next launch it is paused, and *Resume* and *Cancel* work.
- The *Connect & fetch models* button keeps its shape when the server cannot be reached; the reason is shown below it.
- When several files cannot be imported, every one of them is named, not only the last.
- A narration that fails says why instead of only giving an exit code.
- Chapter texts can no longer be lost while the app tidies up or sorts books right after launch.
- The sidebar shows the new state right away when a paused book is cancelled.

### Removed
- The generated background pictures of the ambient scenes and the photo-style desk banner.

## [5.1.0] - 2026-12-16

### Added
- **Library walls**: tabs above the bookcase ("All" plus your own walls, or one wall per group); move a compartment onto a wall from its name plate; the bookcase folds away to its title.
- **Compartments that grow**: a topic is one continuous board as wide as its books need and continues on the next row when it is wider than a row — no more forced empty rows; extra rows on demand.
- **Sorting desk**: a picture banner above the case — the librarian cat with her glasses on a cushion, window light and reading lamp. She sleeps while the desk is empty and keeps watch (blinking) while books wait; click her to pet her. Newly imported books lie on the desk to her left with a note suggesting their compartment; shelve them by drag and drop, right-click (*Shelve in ▸*, *Back to the desk*) or *Accept all suggestions*; automatic shelving can be switched on; new achievement *Library cat*.
- **Decor pack**: 12 new pixel objects (reading lamp, library ladder, clock, radio, teapot, lantern, ship in a bottle, fairy lights, trophy, microscope, stethoscope, skull) — placed freely inside a compartment or on top of the bookcase, with suggestions that suit the topics on view.
- **One *Bookcase* button** with its own panel: extra rows, automatic shelving and a decor grid with pixel previews.
- The shelf cat is 1.5× larger and stretches, grooms and yawns.

### Changed — energy
- Ambient scenes run at one shared 15 Hz frame rate instead of the display's 120 Hz; sparks and raindrops are pooled layers instead of particle emitters; the scene is a still picture while nothing plays and stops entirely in *Battery saver* or while no window is visible. Measured with the fireplace scene: WindowServer ~43 % → ~30 % paused, ~49 % → ~37 % playing.
- The playback clock is split from the player: time labels update once per second, menus, controls and cover no longer re-render on every tick; the reading page and chapter list are opaque, the subtitle keeps one glass pill, the background drifts once per second.
- Mode switch (Listen/Read/Study) in its own glass track; the book title in the toolbar only shows without the sidebar and is capped in width.

### Fixed
- **Fully offline synthesis**: every engine loads its installed model strictly offline; Kokoro no longer hangs on a bad network (it asked the Hugging Face hub for a newer revision on every start). Verified with all 13 engines while the network was blocked.

---

## [5.0.0] - 2026-12-15

### Added
- **Six new TTS engines**: Kitten TTS 2 nano (ONNX, DE/EN/FR/ES/IT), kikiri-de (German, PyTorch/MPS), ZONOS3-Mini, Ming-3.0 TTS 0.5B, VoxCPM2 and Reverb-TTS (all MLX). Plus Kokoro German voices **Kerstin** and **Anna**.
- **Supertonic 3 on the Neural Engine**: CoreML runtime via FluidAudio (in-process, no Python), MLX stays as fallback.
- **Voice cloning across engines**: own voices from a recording or audio file, spoken by Reverb (default, non-commercial), ZONOS3, Pocket TTS, VoxCPM2, Ming or OmniVoice — engine choice per voice, license shown in every picker.
- **"Describe a voice"**: VoxCPM2/Ming design a voice from a text description; the chosen candidate becomes a fixed clone, so the speaker stays constant across the whole book.
- **Voice picker popover, license filter and engine/backend info**: grouped engines with speed tier and exact license, commercial/non-commercial filter in the gallery, backend + chip compatibility (M1–M5) per engine, 314 bundled voice previews mastered to −18 LUFS.
- **Engines & Downloads: "Update" button** for outdated runtimes and older Phonon Core ML exports.
- **Custom OpenAI-compatible LLM endpoint** alongside oMLX and LM Studio.

### Changed — speed (measured on an M5 Pro, "Maximum" mode, real pipeline incl. mastering and M4B)
- Supertonic 3 (CoreML, 8 steps) ~119×, Phonon ~138× (8 workers), Piper ~127× (was ~38×), Kitten ~90×, Kokoro ~53×, Pocket ~27×, kikiri ~28×, Reverb ~28×, ZONOS3 ~17×, Ming ~6.5×, VoxCPM2 ~3×.
- **Piper**: one bridge process per chapter loads the voice once (was one `piper` process per sentence); ONNX threads shared out among workers (also Kitten).
- **Post-processing**: `adeclick` removed from the TTS chain (it capped every worker at ~64× at 44.1 kHz; kept for microphone recordings), loudness measured while streaming instead of in an extra pass, write-behind between synthesis and encoding.
- **Energy profiles graded**: *Maximum* uses all cores and workers, *Balanced* half of them at normal priority, *Battery saver* one worker on the efficiency cores (Supertonic CoreML / Phonon Neural Engine).
- **Phonon**: `ptts` Swift package and Core ML exporter 0.9.0 — fresh Neural Engine exports run ~45 % faster (44× → 64× per worker).
- Ming runs 6 instead of 10 diffusion steps (+40 %, same intelligibility); per-engine worker defaults from new measurements; fresh installs no longer start with only 2 workers.
- LLM output allowance 1.25× input (was 0.6×, which cut off a third of EN→DE answers); runtimes updated (mlx-audio 0.6.11, mlx 0.32.5, ptts 0.9.0, piper-tts 1.9.1, torch 2.15, onnxruntime 1.32).

### Fixed
- Crash when a run was cancelled or paused while the background quality check still logged.
- Settings sidebar now works with VoiceOver/keyboard; wrong MLX runtime version shown under Supertonic.

---

## [4.4.0] - 2026-10-26

### Added
- **Calm speech normalization & text clean-up**: improved abbreviation, number, unit, and date normalization across German, English, French, Spanish, and Italian.
- **Audio quality check**: automatic post-synthesis verification for clipped, silent, or truncated chapter outputs with targeted retry.
- **Configurable Phonon inference steps**: adjustable quality/speed steps for Gradium Phonon 40m synthesis.
- **Phonon Neural Engine backend (v4.1–v4.2)**: Core ML exporter (`phonon-coreml-export` compiled for `apple-m1` compatibility across M1–M4 Macs) and power-saving Neural Engine profile.
- **Phonon English 31M free option (v4.2.1)**: un-gated English Phonon model option alongside the 40m multilingual models.
- **Expression controls & Thorsten styles (v4.2)**: speaking rate, expressiveness, pause rhythm sliders, and emotional/style variants directly in the voice gallery.

### Fixed
- Smooth scrolling and inline title editing in large chapter lists (v4.2.3).
- Honest on-disk size reporting for installed TTS engines and voice packs (v4.2.2).
- Automatic rollback of interrupted re-voicing jobs on launch (v4.1).

---

## [4.0.0] - 2026-10-25

### Added
- **Gradium Phonon 40m TTS engine**: ultra-fast neural synthesis (~56× real-time per worker, up to ~130× in parallel) with 78 voices across DE, EN, FR, and ES via the native `xn-ptts` runtime.
- **Kyutai Pocket TTS engine**: high-quality synthesis (~14× real-time) with 24 voices per language (DE, EN, FR, ES, IT) and instant local voice cloning.
- **236 bundled voice previews**: offline audio previews (`Resources/VoiceSamples`) for every catalog voice so users can audition voices before downloading model weights.
- **Re-narrate completed audiobooks ("Re-voice")**: switch any finished book to a new voice or engine while preserving chapter structure, AI summaries, and figure descriptions, with automatic backup and restore on failure.
- **Expanded multi-language UI**: full interface translations in English, German, French, Spanish, and Italian.

---

## [3.0.0] - 2026-10-19

### Added
- **Flow Design System**: frosted glass cards, customizable accent colors (Violet, Coral, Teal, Amber, Rose, Slate), light/dark/system appearance, and scalable typography (XS–XXL).
- **Voice Gallery & Local Voice Cloning**: unified catalog for Kokoro MLX, Piper, Supertonic, OmniVoice MLX (zero-shot voice cloning across 600+ languages), and macOS system voices, plus microphone recording and audio file import for custom `clone:<uuid>` voices.
- **AI Chapter Outline, Summarization & Vision Figure Descriptions**: offline-capable pipeline connecting to local OpenAI-compatible servers (oMLX, LM Studio, Ollama) for intelligent chapter merging, study summaries, and textbook diagram descriptions.
- **Built-in Audiobook Player & Ambient Soundscapes**: chapter-aware M4B/MP3 player with procedural pixel-art scenes and CC0 ambient soundbeds (fireplace, rain, thunderstorm, ocean, stream, night forest, cyberpunk city, night train) with randomized spatial one-shot events.
- **Pronunciation lexicon & natural pause engine**: customizable phonetic replacements and context-aware pause durations between sentences, paragraphs, and headings.

---

## [2.0.0] - 2026-10-04

### Added
- **Streaming audio pipeline**: eliminated uncompressed WAV intermediate files in favor of direct compressed chapter audio, drastically reducing temporary disk usage.
- **Pause & resume across app launches**: persistent per-chapter progress tracking with clean subprocess lifecycle management.
- **Automatic local LLM lifecycle**: optional model unloading on local oMLX/LM Studio servers after summarization passes complete.

---

## [1.0.0] - 2026-08-29

### Added
- Initial macOS release for converting PDF and EPUB documents into chaptered M4B and MP3 audiobooks.
- Multi-column PDF layout extraction, automatic table-of-contents detection, front/back matter filtering, and OCR fallback via Apple Vision.
- Local TTS synthesis via Kokoro MLX and Piper with FFmpeg chapter packaging and cover art embedding.
