from pathlib import Path
from subprocess import run
from concurrent.futures import ThreadPoolExecutor

base = "https://huggingface.co/mlx-community/Qwen3-TTS-12Hz-0.6B-Base-4bit/resolve/0d6bb6fe33f92d47a507e23b9148940e8366ab5b/"
files = "model.safetensors speech_tokenizer/model.safetensors config.json generation_config.json merges.txt model.safetensors.index.json preprocessor_config.json speech_tokenizer/config.json speech_tokenizer/configuration.json speech_tokenizer/preprocessor_config.json tokenizer_config.json vocab.json"

def fetch(name):
    path = Path("model", name)
    path.parent.mkdir(exist_ok=True, parents=True)
    if not path.exists() or path.stat().st_size == 0:
        tmp = str(path) + ".part"
        run(["curl", "-fsSL", "--retry", "4", "-C", "-", "-o", tmp, base + name], check=True)
        Path(tmp).replace(path)

with ThreadPoolExecutor(4) as pool:
    list(pool.map(fetch, files.split()))
