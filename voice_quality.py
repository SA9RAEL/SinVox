"""Candidate optional postprocess, no voice cloning or pitch/tempo changes.
Integration suggestion: invoke after WAV creation only if user explicitly selects Clean.
The returned array has the same length/rate; preserve the unprocessed source.
"""
import numpy as np
from scipy import signal, ndimage

def bell(rate,hz,q,db):
    a=10**(db/40); w=2*np.pi*hz/rate; alpha=np.sin(w)/(2*q); c=np.cos(w)
    b=np.array([1+alpha*a,-2*c,1-alpha*a])
    den=np.array([1+alpha/a,-2*c,1-alpha/a])
    return np.concatenate((b/den[0],den/den[0]))

def _clean_short(samples, rate, clarity=False):
    x=np.asarray(samples,dtype=np.float64)
    if x.ndim!=1 or rate<8000 or not np.isfinite(x).all():
        raise ValueError("Expected valid mono voice waveform")
    if len(x)<rate or np.max(abs(x))<1e-7:
        return x.astype(np.float32)
    n=min(1024,max(256,int(rate*.04267)))
    f,t,z=signal.stft(x,fs=rate,nperseg=n,noverlap=3*n//4)
    p=abs(z)**2; e=p.sum(0); valid=(t>.2)&(t<len(x)/rate-.38)
    if valid.sum()<12:
        return x.astype(np.float32)
    quiet=valid & (e<=np.quantile(e[valid],.14)); loud=valid & (e>=np.quantile(e[valid],.7))
    if quiet.sum()<3 or loud.sum()<3 or e[loud].mean()<10*e[quiet].mean():
        return x.astype(np.float32) # Cannot distinguish noise from voice.
    noise=np.median(p[:,quiet],axis=1,keepdims=True)
    k,floor,presence,lowmid,air=(1.65,.46,1.8,-1.1,-2.1) if clarity else (1.15,.57,.9,-.6,-1.2)
    mask=np.sqrt(ndimage.gaussian_filter(np.maximum(floor**2,1-k*noise/(p+1e-15)),sigma=(.8,1.1)))
    _,y=signal.istft(z*mask,fs=rate,nperseg=n,noverlap=3*n//4)
    y=np.pad(y,(0,max(0,len(x)-len(y))))[:len(x)]
    sos=[*signal.butter(1,47,fs=rate,btype="highpass",output="sos"),bell(rate,340,.85,lowmid/2),bell(rate,min(2800,.38*rate),.85,presence/2)]
    if rate>23000:sos.append(bell(rate,min(10400,.45*rate),1.0,air/2))
    y=signal.sosfiltfilt(np.vstack(sos),y)
    _,_,zz=signal.stft(y,fs=rate,nperseg=n,noverlap=3*n//4)
    after=(abs(zz)**2).sum(0)
    gain=np.sqrt(e[loud].mean()/max(1e-16,after[loud].mean()))
    y*=np.clip(gain,10**(-.6/20),10**(.6/20))
    peak=np.max(abs(y))
    if peak>.97:y*=.97/peak
    return y.astype(np.float32)

def clean_take(samples,rate,clarity=False):
    x=np.asarray(samples,dtype=np.float32)
    if x.ndim!=1:raise ValueError("Expected a mono channel")
    # Bound the analysis workspace for long voiceover clips. Short clips,
    # including the approved B comparison, use the original single-pass filter.
    if len(x)<=rate*120:return _clean_short(x,rate,clarity)
    step=rate*30;overlap=max(1,rate//2)
    y=np.zeros(len(x),dtype=np.float32)
    for start in range(0,len(x),step):
        lo=max(0,start-overlap);hi=min(len(x),start+step+overlap)
        chunk=_clean_short(x[lo:hi],rate,clarity)
        if start:
            n=start-lo;fade=np.linspace(0,1,n,dtype=np.float32)
            y[lo:start]=y[lo:start]*(1-fade)+chunk[:n]*fade
            y[start:hi]=chunk[n:]
        else:y[:hi]=chunk
    return y
