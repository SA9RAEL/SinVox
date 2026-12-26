import os
import wave
import re
from pathlib import Path
import gc

os.environ["HF_HUB_OFFLINE"] = "1"
os.environ["HF_HUB_DISABLE_TELEMETRY"] = "1"

_loaded_model=None
_loaded_engine=None
def model(engine="qwen"):
    global _loaded_model,_loaded_engine
    if engine not in ("qwen","qwen-large","chatterbox"):raise ValueError("Unknown voice engine")
    if _loaded_model is not None and _loaded_engine==engine:return _loaded_model
    root=Path(os.environ.get("SINVOX_DATA_ROOT",str(Path(__file__).resolve().parent)))
    os.environ.setdefault("HF_HOME",str(root/"models"/"hf-cache"))
    _loaded_model=None;_loaded_engine=None
    gc.collect()
    import mlx.core as mx
    mx.clear_cache()
    from mlx_audio.tts.utils import load_model
    path=root/"model" if engine=="qwen" else root/"models"/("qwen-1.7b-4bit" if engine=="qwen-large" else "chatterbox-v3")
    if not (path/"model.safetensors").is_file():raise FileNotFoundError("Selected local model is not installed")
    _loaded_model=load_model(str(path));_loaded_engine=engine
    return _loaded_model

LANGUAGES={"auto","russian","english","chinese","japanese","korean","german","french","italian","spanish","portuguese"}
PAUSE=re.compile(r"\[pause:\s*([0-9]+(?:[.,][0-9]+)?)\]",re.I)

def segments(text):
    out=[];start=0
    for match in PAUSE.finditer(text):
        speech=text[start:match.start()].strip()
        if speech:out.append(speech)
        pause=float(match.group(1).replace(",","."))
        if not 0<=pause<=10:raise ValueError("Pause must be between 0 and 10 seconds")
        out.append(pause);start=match.end()
    tail=text[start:].strip()
    if tail:out.append(tail)
    if not any(isinstance(x,str) for x in out):raise ValueError("Text must contain speech")
    return out

def render(text, reference, transcript, output, *, language="russian", temperature=None, engine="qwen", natural=True, clean="tone"):
    import numpy as np
    lang=language.lower()
    if lang not in LANGUAGES:raise ValueError("Unsupported language")
    if temperature is not None and not .4<=temperature<=1.3:raise ValueError("Invalid sampling temperature")
    if engine not in ("qwen","qwen-large","chatterbox"):raise ValueError("Unknown voice engine")
    if clean not in ("tone","off","gentle","clarity"):raise ValueError("Unknown voice quality mode")
    items=[];sample_rate=None
    parts=segments(text)
    if natural and engine in ("qwen","qwen-large"):
        from voice_polish import spoken_russian,polish_voice
        if lang=="russian" or (lang=="auto" and re.search(r"[А-Яа-яЁё]",text)):
            parts=[spoken_russian(item) if isinstance(item,str) else item for item in parts]
    if engine=="chatterbox":
        selected=[]
        for item in parts:
            if not isinstance(item,str):
                selected.append(item);continue
            sentences=re.split(r"(?<=[.!?…])\s+",item)
            for i,sentence in enumerate(sentences):
                if i:selected.append(.2)
                if sentence.strip():selected.append(sentence.strip())
        parts=selected
    for part in parts:
        if isinstance(part,float):
            items.append(part);continue
        if engine=="chatterbox":
            # Chatterbox learns timbre from audio directly; no textual reference
            # or fallback preset is used. Explicit source/owner consent remains.
            codes={"russian":"ru","english":"en","chinese":"zh","japanese":"ja","korean":"ko","german":"de","french":"fr","italian":"it","spanish":"es","portuguese":"pt"}
            code=codes.get(lang,"ru" if re.search(r"[А-Яа-яЁё]",part) else "en")
            kwargs=dict(text=part,lang_code=code,ref_audio=reference,exaggeration=.12,cfg_weight=.5,temperature=temperature if temperature is not None else .65,verbose=False)
        else:
            kwargs=dict(text=part,lang_code=lang,ref_audio=reference,ref_text=transcript)
            if temperature is not None:kwargs["temperature"]=temperature
        for result in model(engine).generate(**kwargs):
            if sample_rate is not None and sample_rate!=result.sample_rate:raise ValueError("Inconsistent sample rate")
            sample_rate=result.sample_rate
            audio=np.asarray(result.audio).flatten()
            if natural and engine in ("qwen","qwen-large") and clean!="off":
                audio=polish_voice(audio,sample_rate,reference)
            if clean in ("gentle","clarity"):
                from voice_quality import clean_take
                audio=clean_take(audio,sample_rate,clarity=clean=="clarity")
            items.append(audio)
    if sample_rate is None:raise ValueError("No speech result")
    audio=np.concatenate([np.zeros(round(x*sample_rate),dtype=np.float32) if isinstance(x,float) else x for x in items])
    if not audio.size or not np.isfinite(audio).all() or np.max(np.abs(audio))<.001:
        raise ValueError("Не удалось получить звук")
    if Path(output).exists():raise ValueError("Output already exists")
    with wave.open(str(output),"wb") as wav:
        wav.setparams((1,2,sample_rate,0,"NONE",""))
        wav.writeframes((audio.clip(-1,1)*32767).astype("<i2").tobytes())

if __name__ == "__main__":
    render("Привет! Это проверка локальной студии озвучки.", "test.wav",
           "Сегодня прекрасный день для прогулки по городу.", "demo.wav")
