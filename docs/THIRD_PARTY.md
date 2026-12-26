# Third-party components and release review

The table reports package-provided license metadata for the tested standalone candidate. It is an inventory, not a completed compliance audit or a grant of rights to SinVox.

| Component | Version | License in package metadata |
| --- | --- | --- |
| annotated-doc | 0.0.7 | MIT |
| annotated-types | 0.8.0 | MIT |
| anyio | 4.16.0 | MIT |
| certifi | 2026.11.20 | MPL-2.0 |
| cffi | 2.1.1 | MIT-0 |
| charset-normalizer | 3.5.3 | MIT |
| click | 8.5.1 | BSD-3-Clause |
| filelock | 4.7.0 | MIT |
| fsspec | 2026.9.0 | BSD-3-Clause |
| h11 | 0.16.0 | MIT |
| hf-xet | 1.8.2 | Apache-2.0 |
| httpcore2 | 2.18.2 | BSD-3-Clause |
| httpx2 | 2.18.2 | BSD-3-Clause |
| huggingface_hub | 2.8.0 | Apache-2.0 |
| idna | 3.22 | BSD-3-Clause |
| Jinja2 | 3.1.6 | OSI Approved :: BSD License |
| kernels | 0.19.3 | Apache-2.0 |
| lameenc | 1.9.0 | LGPL-3.0-or-later |
| markdown-it-py | 4.4.0 | OSI Approved :: MIT License |
| MarkupSafe | 3.0.4 | BSD-3-Clause |
| mdurl | 0.1.2 | OSI Approved :: MIT License |
| miniaudio | 1.73 | MIT |
| mlx | 0.32.4 | MIT |
| mlx-audio | 0.6.13 | MIT |
| mlx-metal | 0.32.4 | MIT |
| numpy | 2.5.5 | BSD-3-Clause AND 0BSD AND MIT AND Zlib AND CC0-1.0 |
| packaging | 26.4 | Apache-2.0 OR BSD-2-Clause |
| pycparser | 3.12 | BSD-3-Clause |
| pydantic | 2.14.4 | MIT |
| pydantic_core | 2.50.5 | MIT |
| Pygments | 2.21.1 | BSD-2-Clause |
| PyYAML | 6.0.5 | MIT |
| regex | 2026.12.23 | Apache-2.0 AND CNRI-Python |
| requests | 2.34.2 | Apache-2.0 |
| rich | 15.0.0 | MIT |
| safetensors | 0.8.0 | OSI Approved :: Apache Software License |
| scipy | 1.18.1 | Copyright (c) 2001-2002 Enthought, Inc. 2003, SciPy Developers. All rights reserved. Redistribution and use in source… (see license text) |
| sentencepiece | 0.2.3 | Apache-2.0 |
| shellingham | 1.5.4 | ISC License |
| sounddevice | 0.5.6 | MIT |
| tokenizers | 0.23.3 | OSI Approved :: Apache Software License |
| tomlkit | 0.15.3 | MIT |
| tqdm | 4.70.2 | MPL-2.0 AND MIT |
| transformers | 5.27.1 | Apache 2.0 License |
| truststore | 0.10.5 | MIT |
| typer | 0.29.5 | MIT |
| typing_extensions | 4.16.0 | PSF-2.0 |
| typing-inspection | 0.4.5 | MIT |
| urllib3 | 2.8.1 | MIT |

## Separate optional model files

- Qwen3-TTS 1.7B Base 4-bit: [model card](https://huggingface.co/mlx-community/Qwen3-TTS-12Hz-1.7B-Base-4bit), Apache-2.0.
- Local transcription test: [OpenAI Whisper](https://github.com/openai/whisper), [MLX conversion](https://huggingface.co/mlx-community/whisper-base-mlx).
- Optional vocal separation: [Ultimate Vocal Remover](https://github.com/Anjok07/ultimatevocalremovergui), [official public model asset](https://github.com/TRvlvr/model_repo/releases/download/all_public_uvr_models/UVR-MDX-NET-Voc_FT.onnx). The weights are downloaded separately for local use. Do not redistribute them or offer public automated setup until the specific weights’ license is confirmed.
- Optional HQ vocal separation: Mel-Band-RoFormer Kim Vocal 2 by Kimberley Jensen, [source](https://huggingface.co/KimberleyJSN/melbandroformer), [MLX conversion and MIT license provenance](https://huggingface.co/mlx-community/mel-roformer-kim-vocal-2-mlx). Separate checked 456,483,463-byte safetensors download, not included in installer. Retain the author and conversion license notices; verify permissions again before public release.
- ONNX Runtime, flatbuffers and protobuf are optional separator dependencies obtained from official PyPI. Their distribution terms remain separate from SinVox.

## Before public distribution

- Original SinVox source is MIT licensed by its owner; retain third-party notices.
- Verify bundled Python and all binary dependencies; preserve corresponding license files.
- Review LGPL obligations for the lameenc/LAME binary (source availability, notices and replacement/relinking requirements), or substitute a compliant encoder.
- Confirm optional separator model redistribution rights and attribution; hold the public download feature if rights remain unclear.
- Developer ID signing/notarization and validation on supported macOS versions.
- Check archives and Git tree for personal media, projects, voice profiles, credentials, and model weights. None may be included.

Public distribution of the original source is authorized under MIT. Standalone binary distribution remains pending. Public auto-download of MDX weights is disabled.
