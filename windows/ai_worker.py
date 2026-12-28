"""Separate optional local AI interpreter. No sample or transcript sent over network."""
import os, sys, json, re, inspect, math
from pathlib import Path
os.environ['HF_HUB_DISABLE_TELEMETRY']='1'
os.environ['HF_HUB_DISABLE_XET']='1'
os.environ['TOKENIZERS_PARALLELISM']='false'
root=Path(sys.argv[1]).resolve()
os.environ['HF_HOME']=str(root/'models'/'cache')
repo_root=Path(__file__).resolve().parents[1];sys.path.insert(0,str(repo_root))
MODEL='Qwen/Qwen3-TTS-12Hz-1.7B-Base'
REVISION='5bfe3d13eeff07b234e4c744938e5dfb5965ead4'
MODEL_DIR=root/'models'/'qwen-torch'
WHISPER_DIR=root/'models'/'whisper-base'
STEMS_DIR=root/'models'/'roformer-torch'
STEMS_FILE='melbandroformer_vocals_kj.safetensors'
PAUSE=re.compile(r'\[pause:\s*([0-9]+(?:[.,][0-9]+)?)\]',re.I)
def report(msg):print('SINVOX\t'+json.dumps(msg,ensure_ascii=True),flush=True)
def download(repo,folder,revision=None,patterns=None):
    from huggingface_hub import HfApi,snapshot_download
    import fnmatch
    info=HfApi().model_info(repo,revision=revision,files_metadata=True)
    rev=info.sha
    files={s.rfilename:s.size for s in info.siblings if s.size and (not patterns or any(fnmatch.fnmatch(s.rfilename,p) for p in patterns))}
    if not files:raise RuntimeError("No downloadable model files")
    folder.mkdir(parents=True,exist_ok=True)
    (folder/'sinvox-download.json').write_text(json.dumps(files),encoding='utf8')
    snapshot_download(repo,revision=rev,local_dir=folder,allow_patterns=patterns,max_workers=2)
    for n,size in files.items():
        f=folder/n
        if not f.is_file() or f.stat().st_size!=size:raise RuntimeError("Model integrity/size check failed: "+n)
    (folder/'sinvox-ready.json').write_text(json.dumps({'repo':repo,'revision':rev,'files':files}),encoding='utf8')
def parts(text):
    last=0;result=[]
    for m in PAUSE.finditer(text):
        if text[last:m.start()].strip():result.append(text[last:m.start()].strip())
        sec=float(m.group(1).replace(',','.'))
        if not 0<=sec<=10:raise ValueError("Pause out of range")
        result.append(sec);last=m.end()
    if text[last:].strip():result.append(text[last:].strip())
    if not any(isinstance(p,str) for p in result):raise ValueError("Empty script")
    return result
tts=None;whisper=None
def render(j):
    import torch,numpy as np
    from scipy.io import wavfile
    from qwen_tts import Qwen3TTSModel
    global tts
    if tts is None:
        device='cuda:0' if torch.cuda.is_available() else 'cpu'
        # SDPA avoids FlashAttention's Windows build requirement; CPU fallback uses fp32.
        dtype=(torch.bfloat16 if torch.cuda.is_bf16_supported() else torch.float16) if device!='cpu' else torch.float32
        tts=Qwen3TTSModel.from_pretrained(str(MODEL_DIR),device_map=device,dtype=dtype,attn_implementation="sdpa",local_files_only=True)
    chunks=[];sr=None
    for p in parts(j['text']):
        if isinstance(p,float):chunks.append(p);continue
        lang=j.get('language','russian').capitalize()
        if lang not in ('Auto','Russian','English','Chinese','Japanese','Korean','German','French','Italian','Spanish','Portuguese'):raise ValueError("Unsupported language")
        if j.get('natural',True) and (lang=='Russian' or (lang=='Auto' and re.search('[А-Яа-яЁё]',p))):
            from voice_polish import spoken_russian;p=spoken_russian(p)
        wavs,rate=tts.generate_voice_clone(text=p,language=lang,ref_audio=j['reference'],ref_text=j['transcript'],temperature=float(j.get('temperature',.65)))
        if not wavs or (sr and sr!=rate):raise RuntimeError("Invalid model audio")
        sr=rate;x=np.asarray(wavs[0],dtype=np.float32).reshape(-1)
        if j.get('clean','tone')!='off' and j.get('natural',True):
            from voice_polish import polish_voice;x=polish_voice(x,sr,j['reference'])
        if j.get('clean') in ('gentle','clarity'):
            from voice_quality import clean_take;x=clean_take(x,sr,clarity=j['clean']=='clarity')
        chunks.append(x)
    if not sr:raise RuntimeError("No speech returned")
    x=np.concatenate([np.zeros(round(sr*p),np.float32) if isinstance(p,float) else p for p in chunks])
    if not np.isfinite(x).all() or np.max(np.abs(x))<.001:raise RuntimeError("Empty or invalid voice audio")
    wavfile.write(j['output'],sr,np.round(x.clip(-1,1)*32767).astype(np.int16))
    return {'duration':len(x)/sr}
def transcribe(j):
    global whisper
    from faster_whisper import WhisperModel
    if whisper is None:whisper=WhisperModel(str(WHISPER_DIR),device='cpu',compute_type='int8',local_files_only=True)
    segments,_=whisper.transcribe(j['reference'],language={'ru-RU':'ru','en-US':'en','vi-VN':'vi'}[j['language']],vad_filter=True,task='transcribe',condition_on_previous_text=False)
    return {'cues':[{'start':s.start,'end':s.end,'text':s.text.strip()} for s in segments if s.text.strip()]}
def separate(j):
    import numpy as np,torch
    from scipy.io import wavfile
    from scipy.signal import resample_poly
    from fractions import Fraction
    from safetensors import safe_open
    from safetensors.torch import load_file
    from vendor.roformer.model import MelBandRoformer
    f=STEMS_DIR/STEMS_FILE
    with safe_open(str(f),framework='pt') as sf:meta=sf.metadata()
    if meta.get('klass')!='MelBandRoformer':raise ValueError("Unexpected separator architecture")
    cfg=json.loads(meta['config']);args=set(inspect.signature(MelBandRoformer.__init__).parameters)
    if set(cfg)-args:raise ValueError("Unexpected model configuration keys")
    device='cuda' if torch.cuda.is_available() else 'cpu'
    with torch.device('meta'):model=MelBandRoformer(**cfg)
    model.load_state_dict(load_file(str(f)),strict=True,assign=True)
    model.to(device).eval()
    sr,a=wavfile.read(j['reference'])
    from core import normalize
    x=normalize(a)
    if x.shape[1]==1:x=np.repeat(x,2,axis=1)
    if sr!=44100:
        r=Fraction(44100,sr);x=resample_poly(x,r.numerator,r.denominator,axis=0)
    n=len(x);chunk=352800;hop=chunk//2;pad=np.pad(x,((hop,hop+chunk),(0,0)));v=np.zeros_like(pad);w=np.zeros(len(pad),np.float32)
    window=np.hanning(chunk).astype(np.float32);starts=list(range(0,n+hop,hop))
    for i,pos in enumerate(starts):
        z=pad[pos:pos+chunk]
        with torch.inference_mode():
            y=model(torch.tensor(z.T[None],device=device,dtype=torch.float32)).detach().cpu().numpy()
        y=np.asarray(y).reshape(2,-1).T
        if len(y)!=len(z):raise ValueError("Unexpected separator output duration")
        v[pos:pos+chunk]+=y*window[:,None];w[pos:pos+chunk]+=window
        report({'progress':[i+1,len(starts)]})
    vocals=(v[hop:hop+n]/np.maximum(w[hop:hop+n,None],1e-6)).astype(np.float32)
    dst=Path(j['output']);dst.mkdir(exist_ok=True)
    wavfile.write(dst/'vocals.wav',44100,vocals);wavfile.write(dst/'background.wav',44100,(x-vocals).astype(np.float32))
    return {}
if __name__=='__main__':
    command=sys.argv[2]
    if command=='setup':
        name=sys.argv[3]
        os.environ['HF_HUB_OFFLINE']='0'
        if name=='qwen':download(MODEL,MODEL_DIR,REVISION,['*.json','*.txt','*.safetensors','LICENSE','README.md','speech_tokenizer/*'])
        elif name=='whisper':download('Systran/faster-whisper-base',WHISPER_DIR,patterns=['*.json','*.txt','*.bin','LICENSE','README.md'])
        elif name=='stems':download('ai-toolkit/melbandroformer',STEMS_DIR,patterns=[STEMS_FILE,'README.md','LICENSE'])
        else:raise ValueError("Unknown model")
    elif command=='worker':
        os.environ['HF_HUB_OFFLINE']='1';os.environ['TRANSFORMERS_OFFLINE']='1'
        for line in sys.stdin:
            try:
                j=json.loads(line);fn={'render':render,'transcribe':transcribe,'separate':separate}[j['kind']]
                result=fn(j);report({'id':j['id'],'ok':True,**result})
            except Exception as e:report({'id':j.get('id'),'ok':False,'error':str(e)[:1000]})
