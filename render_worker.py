"""Persistent, local-only MLX worker. A successful first request caches the model."""
import contextlib
import json
import os
import sys
from pathlib import Path
from engine import render

ROOT = Path(os.environ.get("SINVOX_DATA_ROOT",str(Path(__file__).resolve().parent))).resolve()
PREFIX = "SINVOX_RESULT\t"

def serve(source, sink, renderer=render, root=ROOT):
    root = Path(root).resolve()
    for line in source:
        req = {}
        try:
            req = json.loads(line)
            if req.get("op") == "quit":
                return
            if req.get("op") != "render":
                raise ValueError("Unsupported operation")
            text, transcript = req["text"], req["transcript"]
            if not isinstance(text, str) or not text.strip() or not isinstance(transcript, str) or not transcript.strip():
                raise ValueError("Text and exact reference transcript are required")
            ref = Path(req["reference"]).resolve(strict=True)
            target = Path(req["output"]).resolve()
            allowed_reference = ref in (root/"test.wav", root/"demo.wav") or ref.parent == root/"Library"
            if not allowed_reference or target.parent != root/"output" or target.suffix.lower() != ".wav" or target.exists():
                raise ValueError("Invalid reference or output path")
            with contextlib.redirect_stdout(sys.stderr):
                options={}
                if req.get("language") is not None:options["language"]=req["language"]
                if req.get("temperature") is not None:options["temperature"]=float(req["temperature"])
                if req.get("engine") is not None:
                    if req["engine"] not in ("qwen","qwen-large","chatterbox"):raise ValueError("Unknown voice engine")
                    options["engine"]=req["engine"]
                if "natural" in req:
                    if not isinstance(req["natural"],bool):raise ValueError("Invalid voice finishing option")
                    options["natural"]=req["natural"]
                if "clean" in req:
                    if req["clean"] not in ("tone","off","gentle","clarity"):raise ValueError("Invalid voice quality option")
                    options["clean"]=req["clean"]
                renderer(text, str(ref), transcript, str(target), **options)
            if not target.is_file() or target.stat().st_size <= 44:
                raise ValueError("Empty render output")
            result = {"id": req["id"], "ok": True, "output":str(target)}
        except Exception as error:
            # Do not echo private text or reference contents to logs.
            result = {"id": req.get("id"), "ok": False, "error": type(error).__name__}
        sink.write(PREFIX + json.dumps(result, ensure_ascii=False) + "\n")
        sink.flush()

if __name__ == "__main__":
    serve(sys.stdin, sys.stdout)
