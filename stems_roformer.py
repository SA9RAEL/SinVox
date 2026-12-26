"""Local MLX vocal/instrumental separation, specifically Kim Vocal 2 (MIT).
Weights are optional downloads; never upload input. Keep input/outputs local.
"""
import argparse,hashlib,os,pathlib,subprocess,tempfile,time
import numpy as np
from scipy.io import wavfile
ROOT=pathlib.Path(os.environ.get("SINVOX_DATA_ROOT",pathlib.Path(__file__).resolve().parent)).resolve()
DIR=ROOT/"stems"/"roformer-kim-vocal-2"
BASE="https://huggingface.co/mlx-community/mel-roformer-kim-vocal-2-mlx/resolve/main/"
FILES={"model.safetensors":(456483463,"312c38e5b698f8dfaa4d6064e8f79010744825828917871a9d22673a43eb7fe5")}
def verified(path,meta):
    if not path.is_file() or path.stat().st_size!=meta[0]:return False
    h=hashlib.sha256()
    with path.open("rb") as f:
        for block in iter(lambda:f.read(1<<20),b""):h.update(block)
    return h.hexdigest()==meta[1]
def setup():
    DIR.mkdir(mode=0o700,parents=True,exist_ok=True)
    if verified(DIR/"model.safetensors",FILES["model.safetensors"]):return
    with tempfile.TemporaryDirectory(prefix=".roformer-",dir=DIR) as tmp:
        d=pathlib.Path(tmp);weight=d/"model.safetensors"
        subprocess.run(["/usr/bin/curl","--fail","--location","--silent","--show-error","--max-time","900","--proto","=https",BASE+weight.name,"-o",str(weight)],check=True)
        if not verified(weight,FILES[weight.name]):raise ValueError("Model integrity check failed")
        for name in ("LICENSE","config.json"):
            subprocess.run(["/usr/bin/curl","--fail","--location","--silent","--show-error","--max-time","40","--proto","=https",BASE+name,"-o",str(d/name)],check=True)
            os.replace(d/name,DIR/name)
        os.replace(weight,DIR/weight.name)
def run(source,dest):
    os.environ.update(HF_HUB_OFFLINE="1",HF_HUB_DISABLE_TELEMETRY="1")
    if not verified(DIR/"model.safetensors",FILES["model.safetensors"]):raise ValueError("Missing or invalid Kim Vocal 2 weights")
    import mlx.core as mx
    from mlx_audio.sts.models.mel_roformer import MelRoFormer,MelRoFormerConfig
    sr,raw=wavfile.read(source)
    if sr!=44100 or raw.ndim!=2 or raw.shape[1]!=2 or not 0<len(raw)<=sr*3600:raise ValueError("Expected 44.1 kHz stereo")
    x=raw.astype(np.float32).T/(32768 if raw.dtype==np.int16 else 1)
    if not np.isfinite(x).all():raise ValueError("Non-finite input")
    model=MelRoFormer.from_pretrained(DIR,config=MelRoFormerConfig.kim_vocal_2())
    window=8*sr;hop=window//2;length=x.shape[1]
    starts=list(range(0,max(1,length-window+hop),hop))
    total=len(starts);v=np.zeros_like(x);weights=np.zeros(length,np.float32);started=time.monotonic()
    for k,i in enumerate(starts):
        q=x[:,i:i+window];n=q.shape[1];q=np.pad(q,((0,0),(0,window-n)))
        result=model(mx.array(q[None]));mx.eval(result)
        y=np.asarray(result,dtype=np.float32)[0,:,:n];del result;mx.clear_cache()
        if y.shape!=(2,n) or not np.isfinite(y).all():raise ValueError("Invalid vocal stem")
        fade=np.ones(n,np.float32)
        if k:fade[:min(hop,n)]=np.linspace(0,1,min(hop,n),endpoint=False)
        if k+1<total:fade[-min(hop,n):]=np.linspace(1,0,min(hop,n),endpoint=False)
        v[:,i:i+n]+=y*fade;weights[i:i+n]+=fade
        print(f"{k+1}/{total} {time.monotonic()-started:.1f}s",flush=True)
    v/=np.maximum(weights,1e-6);bed=x-v
    dest=pathlib.Path(dest);dest.mkdir(parents=True,exist_ok=True)
    # Float WAV retains headroom and exact complementary mixture without clipping.
    wavfile.write(dest/"vocals.wav",sr,v.T.astype(np.float32))
    wavfile.write(dest/"background.wav",sr,bed.T.astype(np.float32))
    print("Done",length/sr,"seconds",flush=True)
if __name__=="__main__":
    p=argparse.ArgumentParser();p.add_argument("--setup",action="store_true");p.add_argument("source",nargs="?");p.add_argument("dest",nargs="?");a=p.parse_args()
    if a.setup:setup()
    else:
        if not a.source or not a.dest:raise ValueError("Missing source or destination")
        run(a.source,a.dest)
