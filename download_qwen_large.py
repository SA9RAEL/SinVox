"""Optional local 1.7B Qwen clone model."""
import os
from pathlib import Path
root=Path(os.environ.get("SINVOX_DATA_ROOT",Path(__file__).resolve().parent))
os.environ["HF_HUB_OFFLINE"]="0"
os.environ["HF_HUB_DISABLE_TELEMETRY"]="1"
os.environ["HF_HUB_DISABLE_XET"]="1"
from huggingface_hub import snapshot_download
model=root/"models"/"qwen-1.7b-4bit"
snapshot_download("mlx-community/Qwen3-TTS-12Hz-1.7B-Base-4bit",revision="37e955a1deb861c088ae5f3a67043185f3d1a60c",local_dir=model,max_workers=3)
assert (model/"model.safetensors").stat().st_size==1649238423
assert (model/"speech_tokenizer/model.safetensors").stat().st_size==682293092
