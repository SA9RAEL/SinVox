"""Offline Whisper transcription with an explicit language and conservative decoding."""
import json,pathlib,sys,re
from mlx_audio.stt.utils import load_model
source,model,lang,output=sys.argv[1:]
assert lang in ("ru","en") and pathlib.Path(source).is_file() and pathlib.Path(model).is_dir()
recognizer=load_model(model)
result=recognizer.generate(source,language=lang,task="transcribe",temperature=0.0,condition_on_previous_text=False)
text=result.text.strip()
letters=[c for c in text if c.isalpha()]
cyr=sum(bool(re.match(r"[А-Яа-яЁё]",c)) for c in letters)
lat=sum(bool(re.match(r"[A-Za-z]",c)) for c in letters)
# Wrong-script hallucinations cannot become voice references implicitly.
if (not letters and not any(c.isdigit() for c in text)) or (letters and lang=="ru" and cyr/len(letters)<.75) or (letters and lang=="en" and lat/len(letters)<.75):
    text=""
pathlib.Path(output).write_text(json.dumps({"text":text,"language":lang},ensure_ascii=False))
