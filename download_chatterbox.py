"""Explicit optional local model installation. No user recordings transmitted."""
import os
from pathlib import Path
root=Path(os.environ.get("SINVOX_DATA_ROOT",Path(__file__).resolve().parent))
os.environ["HF_HOME"]=str(root/"models"/"hf-cache")
os.environ["HF_HUB_OFFLINE"]="0"
os.environ["HF_HUB_DISABLE_TELEMETRY"]="1"
from huggingface_hub import snapshot_download
model=root/"models"/"chatterbox-v3"
snapshot_download("mlx-community/chatterbox-multilingual-v3",revision="03565773edd72e949572557597af8063bb49a18a",local_dir=model,max_workers=3)
assert (model/"model.safetensors").stat().st_size==2711113780
tokenizer=Path(snapshot_download("mlx-community/S3TokenizerV2",revision="e0c9886f0e1c35ae85b1f27277416fb19fc72bec",allow_patterns=["model.safetensors","config.json"]))
assert (tokenizer/"model.safetensors").stat().st_size==494868984
refs=tokenizer.parent.parent/"refs";refs.mkdir(exist_ok=True)
(refs/"main").write_text("e0c9886f0e1c35ae85b1f27277416fb19fc72bec")
