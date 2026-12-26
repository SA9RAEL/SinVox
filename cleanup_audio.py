"""Local, non-destructive cleanup. A new audio asset is written; the input is never replaced."""
import argparse
from pathlib import Path
import numpy as np
from scipy.io import wavfile
from scipy import signal, ndimage

def normalize(audio):
    if audio.dtype.kind in "iu":
        info=np.iinfo(audio.dtype)
        if audio.dtype.kind=="u":return (audio.astype(np.float32)-(info.max+1)/2)/((info.max+1)/2)
        return audio.astype(np.float32)/max(abs(info.min),info.max)
    return np.asarray(audio,dtype=np.float32)

def reduce_noise(audio,sr,strength=.75,profile=None):
    channels=np.atleast_2d(audio.T)
    n=min(2048,max(128,int(sr*.046)))
    if channels.shape[1]<n*3:raise ValueError("Clip too short for noise-profile estimation")
    hop=n//4;result=[]
    for data in channels:
        _,times,z=signal.stft(data,fs=sr,nperseg=n,noverlap=n-hop,boundary="zeros",padded=True)
        power=np.abs(z)**2
        energy=np.sum(power,axis=0)
        if profile is not None:
            use=(times>=profile[0])&(times<=profile[1])
            if np.count_nonzero(use)<3:raise ValueError("Select at least 100 ms of representative background noise")
            noise=np.median(power[:,use],axis=1,keepdims=True)
        else:
            # A conservative profile from the quietest 15% of complete frames.
            valid=(times>n/sr/2)&(times<(len(data)-n/2)/sr)
            idx=np.flatnonzero(valid)
            if idx.size<6:raise ValueError("Clip needs a longer quiet region")
            ranked=idx[np.argsort(energy[idx])]
            selected=ranked[:max(3,int(.15*idx.size))]
            if np.mean(energy[selected])>np.percentile(energy[idx],80)*.6:
                raise ValueError("No distinct quiet interval; select a noise-only section with Loop")
            noise=np.median(power[:,selected],axis=1,keepdims=True)
        # Smoothed spectral subtraction with a floor to avoid musical-noise artifacts.
        attenuation=np.maximum(.12,1-(1.0+2.0*strength)*noise/(power+1e-12))
        mask=np.sqrt(ndimage.gaussian_filter(attenuation,sigma=(.8,1.1)))
        _,clean=signal.istft(z*mask,fs=sr,nperseg=n,noverlap=n-hop,input_onesided=True,boundary=True)
        clean=np.pad(clean,(0,max(0,len(data)-len(clean))))[:len(data)]
        result.append(clean.astype(np.float32))
    out=np.stack(result,axis=1)
    return out[:,0] if audio.ndim==1 else out

def attenuate_breath(audio,sr,start,end,db=-18):
    a,b=max(0,round(start*sr)),min(len(audio),round(end*sr))
    if b-a<max(8,round(.015*sr)):raise ValueError("Select a longer breath interval")
    gain=10**(db/20);ramp=min(round(.02*sr),(b-a)//2)
    envelope=np.full(b-a,gain,dtype=np.float32)
    envelope[:ramp]=np.linspace(1,gain,ramp)
    envelope[-ramp:]=np.linspace(gain,1,ramp)
    output=audio.copy()
    output[a:b]*=envelope[:,None] if audio.ndim==2 else envelope
    return output

def main():
    ap=argparse.ArgumentParser()
    ap.add_argument("source");ap.add_argument("output");ap.add_argument("mode",choices=["noise","breath","voice-gentle","voice-clarity"])
    ap.add_argument("start",type=float);ap.add_argument("end",type=float);args=ap.parse_args()
    source,target=Path(args.source).resolve(),Path(args.output).resolve()
    if source==target or target.exists():raise ValueError("Output must be a new file")
    sr,raw=wavfile.read(source)
    audio=normalize(raw)
    if not np.isfinite(audio).all():raise ValueError("Invalid audio samples")
    if args.mode=="noise":
        profile=(args.start,args.end) if args.start>=0 and args.end>args.start else None
        clean=reduce_noise(audio,sr,profile=profile)
    elif args.mode in ("voice-gentle","voice-clarity"):
        from voice_quality import clean_take
        if audio.ndim==1:clean=clean_take(audio,sr,clarity=args.mode=="voice-clarity")
        else:clean=np.stack([clean_take(audio[:,ch],sr,clarity=args.mode=="voice-clarity") for ch in range(audio.shape[1])],axis=1)
    else:clean=attenuate_breath(audio,sr,args.start,args.end)
    wavfile.write(target,sr,(np.clip(clean,-1,1)*32767).astype(np.int16))

if __name__=="__main__": main()
