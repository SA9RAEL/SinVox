"""Offline recognition, optional managed independent provider and Whisper fallback."""
import json,pathlib,sys,re,math
from managed_asr import transcribe
source,model,lang,output=sys.argv[1:5]
engine,provider,fmt=(sys.argv[5:8]+['','','text'])[:3]
assert lang in ("ru","en","vi") and pathlib.Path(source).is_file() and fmt in ("","text","cues")
root=pathlib.Path(model).parent.parent
cues=transcribe(root,source,lang,mode=engine or None,executable=provider)
def acceptable(text):
    letters=[c for c in text if c.isalpha()]
    cyr=sum(bool(re.match(r"[А-Яа-яЁё]",c)) for c in letters)
    lat=sum(bool(re.match(r"[A-Za-z]",c)) for c in letters)
    return bool(letters or any(c.isdigit() for c in text)) and (not letters or lang!="ru" or cyr/len(letters)>=.75) and (not letters or lang!="en" or lat/len(letters)>=.75)
text=" ".join(cue["text"] for cue in cues) if cues else ""
used="external"
if not cues or not acceptable(text):
    used="whisper"
    from mlx_audio.stt.utils import load_model
    assert pathlib.Path(model).is_dir()
    recognizer=load_model(model)
    kwargs=dict(language=lang,task="transcribe",temperature=0.0,condition_on_previous_text=False)
    if fmt=="cues":kwargs["return_timestamps"]=True
    result=recognizer.generate(source,**kwargs)
    text=result.text.strip();cues=[]
    if fmt=="cues":
        previous=0.
        for item in result.segments or []:
            a=float(item["start"]);b=float(item["end"]);t=item["text"].strip()
            a=max(previous,a)
            if not math.isfinite(a) or not math.isfinite(b) or b<=a or not t:continue
            cues.append(dict(start=a,end=b,text=t));previous=b
if not acceptable(text):
    text="";cues=[]
pathlib.Path(output).write_text(json.dumps({"text":text,"language":lang,"cues":cues,"engine":used},ensure_ascii=False))
