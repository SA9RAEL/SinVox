# SinVox Windows — development preview

This is the Windows 10/11 x64 source port of SinVox, sharing the editor with the Apple Silicon edition. It uses Qt WebEngine, PortAudio (sounddevice), NumPy/SciPy, FFmpeg for compressed media, and Qwen3-TTS 1.7B Base with PyTorch. It never uploads audio or projects. The original Mac application and its MLX backend remain unchanged.

## Run from source

Install [Python 3.12 x64](https://www.python.org/downloads/windows/) from the official installer. For MP3/compressed media/video, install FFmpeg/FFprobe from the [official download links](https://ffmpeg.org/download.html) and add them to PATH (or configure SINVOX_FFMPEG / SINVOX_FFPROBE explicitly).

From PowerShell in the checkout:
```powershell
cd windows
py -3.12 -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
.\.venv\Scripts\python.exe app.py
```
Alternatively, run the supplied setup.ps1 under your normal PowerShell policy. Run-SinVox.cmd can also bootstrap dependencies after confirmation, then launches the editor. No administrative privileges or disabling security protections are required.

A fresh launch offers to install the optional Qwen runtime and model. The official full precision model is about 4.54 GB, not the smaller macOS MLX quantization. Dependencies require additional disk space. CPU is supported (slow); a compatible NVIDIA driver and CUDA-enabled PyTorch installation are recommended for faster generation. Follow [official PyTorch installation guidance](https://pytorch.org/get-started/locally/) if your installed runtime is CPU-only. A 16 GB or larger PC is recommended; memory/speed depends on model dtype and GPU. Model installation and reference audio remain separate. A real Windows x64 CPU GitHub Actions run downloaded and validated Qwen and generated a 2.4-second English test WAV at 24 kHz (about 34 seconds after setup). Real-machine microphone, GPU performance and voice similarity still need acceptance; do not assume the Mac-approved voice sounds identical on PyTorch.

Data defaults to %LOCALAPPDATA%\SinVox, separate from the source checkout. Model weights, voice profiles and project assets never belong in Git. The first model install requires internet; after verification generation is offline. Optional Whisper transcription and Mel-Band RoFormer download on explicit consent. Only use user-provided media and voices with permission.

## Feature status

- Shared multitrack editor: editing/crossfade/select/markers/loop, zoom, shortcut labels adapted for Ctrl/Alt, theme, script and local library.
- Windows local sound devices, recording with timeline feedback, preview via PortAudio, non-destructive gain, fades and effects. Preview renders the selected remaining range on the CPU before starting; changing live controls restarts playback. See tests for verified DSP behavior. Long mixes are limited to 30 minutes per export to bound RAM.
- WAV 16/24/32-bit float, mono/stereo, range; MP3 requires FFmpeg. FFmpeg video mux attempts compressed H.264/HEVC pass-through and tries supported H.264 hardware encoders on a real successful initialization, then falls back to CPU H.264 encoding. Qt Multimedia preview is muted; extract original audio explicitly. Sample-peak and gated BS.1770 integrated LUFS metering are available. GPU encoder hardware availability must be verified on the actual PC; CPU runner does not establish hardware acceleration.
- Compatible .sinvox folder packages: copy between systems. Voice profiles remain separate local data; macOS Audio Unit plugin settings are not rendered on Windows and cannot silently be ignored. Native Windows VST3 plugin hosting is not implemented; built-in DSP is available.
- Qwen, Whisper, and Mel-Band RoFormer integrations have explicit local model-install paths. The separate actual Qwen Windows CI workflow has verified dependency setup, weight download and CPU generation. Real Russian Qwen synthesis produced 3.04 seconds at 24 kHz. The optional Whisper Windows CI also transcribed two synthetic reference cues. The matching MIT RoFormer implementation was verified on a real Windows CPU runner: a 5.34-second synthetic mixture produced two synchronous stereo stems whose sum reconstructs the source. GPU inference, physical microphones and personal voice similarity still need real-PC acceptance. The PyTorch model can differ audibly from the Mac MLX implementation.

This is a verified source preview, not a production-signed Windows installer. Latest Windows UI and seven DSP/media/project tests passed; actual Qwen English/Russian, Whisper, and RoFormer CPU integration also passed. With dependencies installed, tests use generated audio, not personal recordings. No bundled third-party runtimes or model weights are distributed.
```powershell
.\.venv\Scripts\python.exe -m unittest discover -s tests -v
```

## Licensing and credits

Original SinVox source: MIT. Qt for Python/PySide6 and Qt WebEngine have separate LGPL/GPL/commercial terms; SciPy/NumPy, sounddevice/PortAudio, PyTorch, Qwen3-TTS, Hugging Face Hub and optional models have separate terms. Distribution of prebuilt binaries requires their corresponding notices/compliance, not just SinVox's MIT license.

- [Qwen3-TTS official repo](https://github.com/QwenLM/Qwen3-TTS) and [1.7B Base model](https://huggingface.co/Qwen/Qwen3-TTS-12Hz-1.7B-Base), Apache-2.0.
- [faster-whisper](https://github.com/SYSTRAN/faster-whisper) and [Whisper Base](https://huggingface.co/Systran/faster-whisper-base).
- [Mel-Band RoFormer safetensors repack](https://huggingface.co/ai-toolkit/melbandroformer), MIT; original [Kimberley Jensen weights](https://huggingface.co/KimberleyJSN/melbandroformer), Roman Solovyev's [training config](https://github.com/ZFTurbo/Music-Source-Separation-Training), Phil Wang's [BS-RoFormer](https://github.com/lucidrains/BS-RoFormer). The pinned matching inference implementation is vendored from ai-toolkit; see [source and license notices](vendor/roformer/SOURCE.md). Legacy MDX downloads are not included.
- FFmpeg is obtained independently; its license depends on the chosen build.
