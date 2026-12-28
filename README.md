<p align="center"><img src="logo.png" alt="SinVox" width="116"></p>
<h1 align="center">SinVox</h1>
<p align="center"><strong>One studio. Your voice. Your story.</strong><br>Local AI voice synthesis, audio editing and video dubbing for macOS and Windows.</p>
<p align="center">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-141720">
  <img alt="Apple silicon" src="https://img.shields.io/badge/Apple%20silicon-M1%2B-617bd1">
  <img alt="Windows 10/11 x64" src="https://img.shields.io/badge/Windows-10%2F11%20x64-1683aa">
  <img alt="On-device AI" src="https://img.shields.io/badge/AI-on--device-169b80">
  <img alt="Release candidate" src="https://img.shields.io/badge/status-release%20candidate-ffb04c">
</p>
<p align="center"><a href="README.ru.md">🇷🇺 Русская версия</a></p>

## Choose your platform / Download

<p align="center">
  <a href="https://github.com/SA9RAEL/SinVox/archive/refs/tags/v0.9.16.zip"><img alt="Download macOS source ZIP" src="https://img.shields.io/badge/Download-macOS%20%7C%20ZIP-4276d8?style=for-the-badge&logo=apple&logoColor=white"></a>
  <a href="https://github.com/SA9RAEL/SinVox/archive/refs/tags/windows-v0.9.16-preview.zip"><img alt="Download Windows source ZIP" src="https://img.shields.io/badge/Download-Windows%20%7C%20ZIP-1683aa?style=for-the-badge"></a>
</p>

| Platform | Source download | Branch & setup |
| --- | --- | --- |
| macOS 14+, Apple Silicon | [v0.9.16 ZIP](https://github.com/SA9RAEL/SinVox/archive/refs/tags/v0.9.16.zip) | [main](https://github.com/SA9RAEL/SinVox/tree/main) · [Build instructions](#requirements--installation) |
| Windows 10/11, x64 (source preview) | [v0.9.16 preview ZIP](https://github.com/SA9RAEL/SinVox/archive/refs/tags/windows-v0.9.16-preview.zip) | [windows-port](https://github.com/SA9RAEL/SinVox/tree/windows-port) · [Installation and test status](https://github.com/SA9RAEL/SinVox/blob/windows-port/windows/README.md) |

These are source-code archives, not prebuilt DMG/EXE installers. Both editions download their local AI model separately after confirmation. Windows starts via `windows/Run-SinVox.cmd` after installing Python 3.12 x64; macOS requires Xcode Command Line Tools and Python 3.13 for the source build. The Windows preview has passed real Windows CI, including English/Russian Qwen synthesis, Whisper and RoFormer on CPU; physical-device and GPU validation is still pending.

![SinVox dark interface, synthetic demo project](docs/screenshots/studio-dark.png)

<details><summary>Light appearance</summary>

![Light interface](docs/screenshots/studio-light.png)

</details>

**Windows development preview:** [Windows source and setup](windows/README.md). It uses Qwen via PyTorch rather than Apple MLX; see verification status.

<details><summary>Windows editor preview (actual Windows CI)</summary>

![SinVox running on Windows with synthetic clip](docs/screenshots/windows-preview.png)

</details>

## What is SinVox?

SinVox is a private, native audio workstation for creators who want to synthesize a voice they are authorized to use, edit the result in a multitrack timeline, sculpt the sound, then export audio or add it to a video. The local model runs through Apple MLX on macOS and PyTorch on Windows; recording and rendering need no cloud voice service. The detailed workflow and capabilities below describe the macOS edition; see the Windows guide for differences.

## The workflow

1. Record directly on a track (REC, Space to stop) or drop an audio file from Finder. Create a profile from the clip's context menu and review the reference transcript.
2. Choose an authorized voice profile, write a script, generate a take, and audition it.
3. Arrange clips on the timeline: split, trim, duplicate, gain, fade, crossfade, loop and markers (flag button → start/end for a colored region). Marquee-select multiple clips, use ⌘A to select all, Delete to remove and ⌘Z to undo. Pinch for horizontal zoom; bottom/right sliders independently adjust time scale and track height. ⌘I imports and ⌘E exports.
4. Balance tracks with linked timeline/mixer faders (−∞ to +6 dB), real post-effects peak meters, and a draggable three-band frequency/gain EQ. Optional gentle voice cleanup works on an existing clip or on the generated WAV; the reference and original audio are retained.
5. Click or drop MP4/MOV onto the video preview, synchronize voiceover, and export MP4. Compatible H.264/HEVC source frames are copied without recompression. Use SRT subtitles for timed dubbing.
6. Export audio for the whole project, the Loop, or precise start/end seconds. WAV supports PCM 16/24 bit or 32-bit float, 24–96 kHz and mono/stereo; MP3 supports 64–320 kbps at 44.1/48 kHz. A progress dialog reports rendering, encoding, saving and cancellation. MP3 can contain a small encoder frame-padding interval.

To separate a user-provided audio clip, open its context menu and choose **Separate vocals and instrumental · HQ (GPU)**, **Create instrumental · HQ (GPU)**, or **Isolate vocals · HQ (GPU)**. Optional local Mel-Band-RoFormer Kim Vocal 2 weights are downloaded separately (about 456 MB). The legacy MDX path is available only with an independently authorized local installation; this public source does not download MDX weights. Processing stays on the Mac.

## Feature overview

| Studio | Capabilities |
| --- | --- |
| Voice AI | Qwen3-TTS 1.7B Base (4-bit) through MLX, reusable voice profiles, takes, sentence regeneration, dialogue, pause marks, local transcript review, optional Russian clitic pronunciation preparation and gentle reference-aware EQ before the WAV is written |
| Timeline | Multitrack editing, native Finder drag-and-drop with background waveform extraction, up to 64 tracks, gain, fades/crossfades, snapping, timeline zoom, markers, regions and Loop |
| Sound design | Three-band EQ, compressor, expander, de-esser, delay, reverb, limiter, noise reduction, manual breath reduction, ducking |
| Mix | Metering, LUFS, peak, native audio graph, Audio Units, selectable audio devices |
| Video | MP4/MOV import, synchronized preview, audio extraction, SRT import/export and timed dubbing, MP4 export |
| Projects | Portable .sinvox packages, local library, UTF-8 scripts, dark/light/system appearance, Russian and English core interface |

## Requirements & installation

- **Apple silicon (M1 or newer)**. Native target: macOS 14 Sonoma or later.
- **16 GB unified memory recommended for AI generation**. Editing without AI is lighter.
- Approximately 405 MiB for the standalone application, plus about 2.34 GB for the active Qwen 1.7B model and sufficient project storage. Model files are separate.
- No additional Python installation for the standalone package.

**Build from source (Apple Silicon):**

```sh
git clone https://github.com/SA9RAEL/SinVox.git
cd SinVox
# Install Xcode Command Line Tools and Python 3.13 from their official sources first.
python3.13 -m venv .venv
.venv/bin/python -m pip install -r release-requirements.txt
./build.sh
open SinVox.app
```

On a fresh launch, SinVox offers to download Qwen3-TTS 1.7B (~2.34 GB). Choose Download or Later. The progress meter shows bytes present on disk; once verified, the model works offline. You can retry in AI Studio. The source build keeps local data in its checkout — do not commit it. Do not move only the development app bundle away from its checkout. Signed/notarized standalone DMG distribution is pending third-party binary compliance and Developer ID signing. Do not disable Gatekeeper.

The new natural-voice switch keeps the original script intact. Qwen Base conditions generation on the reference and text context; it does not offer precise emotion or prosody instructions. The finishing stage can be disabled for an unprocessed comparison.

## Privacy and responsible use

Audio, transcripts, synthesis and voice profiles remain on the local machine. Model downloads retrieve model files, not the user's samples. Only create a profile for your own voice or with the speaker's explicit consent. Do not redistribute personal voice samples or project media. Portable project files contain their included media; share them only with intended recipients.

## Benchmarks

Initial local testing on MacBook Pro M1 Pro, 16 GB unified memory:
- A 2.32 second Russian synthetic speech WAV was generated in approximately 11 seconds including cold model load.
- Peak observed memory footprint in that run was approximately 6.4 GB.
- Model warm load was approximately 3 seconds.
- 60-second stereo waveform display uses a compact ~18 KB peak summary, not an entire raw PCM copy.

These are representative measurements, not performance guarantees. macOS 14 compatibility is a deployment target; the available physical test machine runs a newer macOS.

## Acknowledgements and licensing

SinVox uses [Apple MLX](https://github.com/ml-explore/mlx), [MLX Audio](https://github.com/Blaizzy/mlx-audio), and [Qwen3-TTS](https://huggingface.co/Qwen/Qwen3-TTS-12Hz-1.7B-Base). The installed [MLX 4-bit variant](https://huggingface.co/mlx-community/Qwen3-TTS-12Hz-1.7B-Base-4bit) is separately downloaded and listed under Apache 2.0.

Dependency license metadata and distribution review are documented in [THIRD_PARTY.md](docs/THIRD_PARTY.md). SinVox original source code is available under the [MIT License](LICENSE). Third-party libraries and model weights have their own licenses. Personal voice profiles, user projects, media, model weights and bundled binary dependencies are not included.

## Roadmap

- [x] Local audio engine, editing, studio effects and AI voice workflow
- [x] Video timeline, SRT and export
- [x] Standalone macOS release candidate
- [ ] Finish integrated voice-reference and separator acceptance testing, documentation, licensing and notarization
- [x] Public macOS source repository
- [ ] Signed and notarized macOS installer
- [x] Windows x64 source preview with platform-compatible local inference
- [ ] Signed Windows installer and physical-device acceptance testing

<p align="center"><strong>SinVox</strong> · Make the voice yours.</p>


## Local ASR · TinyASR / Whisper (0.9.18)

On macOS Apple Silicon, select TinyASR in Preferences → Local ASR; its independent GPL component and models download automatically on first recognition. No executable picker, and audio stays local. Russian, English, Vietnamese; Whisper fallback. On Windows, TinyASR is not released yet; use local Whisper. [Setup, verification and licensing](docs/LOCAL-ASR.md) · [Independent GPL provider release](https://github.com/SA9RAEL/SinVox-TinyASR-Provider/releases/tag/v0.1.0).
