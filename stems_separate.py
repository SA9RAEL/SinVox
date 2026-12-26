import argparse, time, pathlib, sys
import numpy as np
from scipy.io import wavfile
import os,hashlib
root=pathlib.Path(os.environ.get("SINVOX_DATA_ROOT",pathlib.Path(__file__).resolve().parent)).resolve()
runtime=root/"stems"/"Runtime"
sys.path.insert(0,str(runtime))
import onnxruntime as ort
p=argparse.ArgumentParser();p.add_argument("source");p.add_argument("model");p.add_argument("output");a=p.parse_args()
model=pathlib.Path(a.model).resolve(strict=True)
if model!=root/"stems"/"UVR-MDX-NET-Voc_FT.onnx" or model.stat().st_size!=66762490: raise ValueError("Missing or incomplete separation model")
if hashlib.sha256(model.read_bytes()).hexdigest()!="534b2070fcc7df514b13ef660dc8cbb328679c2374d04354a5c42bb14ecce111": raise ValueError("Model integrity check failed")
fs,raw=wavfile.read(a.source)
if fs!=44100 or raw.ndim!=2 or raw.shape[1]!=2 or not 0<len(raw)<=44100*3600: raise ValueError("Expected 44.1kHz stereo PCM, up to one hour")
x=raw.astype(np.float32).T / 32768 if raw.dtype==np.int16 else raw.astype(np.float32).T
N,H,T,F=7680,1024,256,3072; size=H*(T-1); pad=N//2; win=np.hanning(N+1)[:-1].astype(np.float32)
opt=ort.SessionOptions();opt.intra_op_num_threads=4;opt.inter_op_num_threads=1
s=ort.InferenceSession(a.model,sess_options=opt,providers=["CPUExecutionProvider"])
assert s.get_inputs()[0].shape[1:]==[4,3072,256]
name=s.get_inputs()[0].name
def separate(y):
    y=np.pad(y,((0,0),(pad,pad)))
    frames=np.lib.stride_tricks.sliding_window_view(y,N,axis=-1)[:,::H,:]
    spec=np.fft.rfft(frames*win,axis=-1).transpose(0,2,1)[:,:F]
    model_input=np.stack([spec[0].real,spec[0].imag,spec[1].real,spec[1].imag],axis=0)[None].astype(np.float32)
    model_input[:,:,:3,:]=0
    out=s.run(None,{name:model_input})[0][0]
    complex_out=np.stack([out[0]+1j*out[1],out[2]+1j*out[3]],axis=0)
    complex_out=np.pad(complex_out,((0,0),(0,N//2+1-F),(0,0)))
    frm=np.fft.irfft(complex_out.transpose(0,2,1),n=N,axis=-1)*win
    wave=np.zeros((2,size+2*pad),np.float32); norm=np.zeros(size+2*pad,np.float32)
    for i in range(T):
        st=i*H; wave[:,st:st+N]+=frm[:,i]; norm[st:st+N]+=win**2
    return (wave[:,pad:pad+size] / np.maximum(norm[pad:pad+size],1e-6))*1.021
length=x.shape[-1]; overlap=size//4; stride=size-overlap
xpad=np.pad(x,((0,0),(overlap,size+overlap)))
out=np.zeros_like(xpad); weights=np.zeros(xpad.shape[-1],np.float32)
w=np.ones(size,np.float32);w[:overlap]=np.linspace(0,1,overlap,endpoint=False);w[-overlap:]=np.linspace(1,0,overlap,endpoint=False)
starts=list(range(0,length+overlap,stride));start=time.time()
for k,st in enumerate(starts):
    y=separate(xpad[:,st:st+size]);out[:,st:st+size]+=y*w;weights[st:st+size]+=w
    print(f'{k+1}/{len(starts)} {time.time()-start:.1f}s',flush=True)
v=out[:,overlap:overlap+length]/np.maximum(weights[overlap:overlap+length],1e-6)
assert np.isfinite(v).all()
dest=pathlib.Path(a.output);dest.mkdir(exist_ok=True,parents=True)
def save(n,z):wavfile.write(dest/n,fs,np.clip(z.T*32767,-32768,32767).astype(np.int16))
save('vocals.wav',v);save('background.wav',x-v)
print('Done',length/fs,'seconds, voice RMS',np.sqrt(np.mean(v*v)), 'peak',np.max(np.abs(v)),flush=True)
