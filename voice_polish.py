"""Conservative speech preparation and reference-aware, local voice finishing.

The script is never modified in the editor. This module changes only the
spoken form of a small set of Russian clitics, and filters generated audio
before the WAV is written. It never changes pitch or speaking speed.
"""
import re
import wave
from pathlib import Path
import numpy as np
from scipy.signal import butter, sosfilt, sosfilt_zi, welch

# Not a general hyphen-removal rule: keep proper names, compound words,
# numeric ranges and all deliberate em/en-dashes. Clitics are pronounced
# continuously; writing them together avoids the model treating "-нибудь"
# as an independent, emphasized phrase.
_HYPHEN = r"[-\u2010\u2011]"
_CLITIC_ROOT = r"(?:что|кто|где|куда|откуда|когда|как|почему|зачем|сколько|чего|чему|чем|ком|кого|кому|кем|какой|какая|какое|какие|какого|какую|каким|каких|каком|чей|чья|чьё|чьи)"
_CLITIC = re.compile(r"(?<![А-Яа-яЁё])("+_CLITIC_ROOT+r")"+_HYPHEN+r"(нибудь|либо|то)(?![А-Яа-яЁё])",re.I)
_KOE = re.compile(r"(?<![А-Яа-яЁё])(кое)"+_HYPHEN+r"(что|кто|где|куда|как|когда|кого|чего|кому|какой|какая|какое|какие)(?![А-Яа-яЁё])",re.I)
def spoken_russian(text):
    return _KOE.sub(r"\1\2",_CLITIC.sub(r"\1\2",text))

def _reference_samples(path):
    try:
        with wave.open(str(path),"rb") as f:
            if f.getsampwidth()!=2:return None,None
            rate=f.getframerate();channels=f.getnchannels()
            raw=f.readframes(min(f.getnframes(),rate*45))
        x=np.frombuffer(raw,dtype="<i2").astype(np.float64)/32768
        return x.reshape(-1,channels).mean(axis=1),rate
    except (OSError,wave.Error,ValueError):
        return None,None

def _profile(x,rate):
    if x is None or rate is None or len(x)<rate*.3:return None
    # Whole-recording averages are normalized to the energy in the useful
    # voice band, so a different microphone gain is not a reason to EQ.
    f,p=welch(x,rate,nperseg=min(2048,len(x)),noverlap=min(1024,len(x)//2))
    total=float(p[(f>=150)&(f<5800)].sum())
    if not np.isfinite(total) or total<1e-12:return None
    return [10*np.log10(max(1e-12,float(p[(f>=lo)&(f<hi)].sum())/total)) for lo,hi in ((350,600),(650,1000),(1000,1500),(2300,4000))]

def _bell(rate,hz,q,db):
    # RBJ peaking biquad, normalized by a0.
    a=10**(db/40);w=2*np.pi*hz/rate;alpha=np.sin(w)/(2*q);c=np.cos(w)
    b=np.array([1+alpha*a,-2*c,1-alpha*a]);den=np.array([1+alpha/a,-2*c,1-alpha/a])
    return np.concatenate((b/den[0],den/den[0]))

def polish_voice(audio,rate,reference):
    x=np.asarray(audio,dtype=np.float64).reshape(-1)
    if x.size==0 or rate<8000:return np.asarray(x,dtype=np.float32)
    if not np.isfinite(x).all():raise ValueError("Non-finite generated audio")
    before=float(np.sqrt(np.mean(x*x)))
    if before<1e-7:return np.asarray(x,dtype=np.float32)
    # High-pass only sub-bass/DC; do not thin the fundamental of a deep voice.
    sos=list(butter(2,55,fs=rate,btype="highpass",output="sos"))
    ref,ref_sr=_reference_samples(reference)
    source,baseline=_profile(x,rate),_profile(ref,ref_sr)
    if source is not None and baseline is not None:
        # Correct only measurable excess in the low-mid/honk bands; cap all
        # changes to preserve the voice identity even for dissimilar texts.
        for i,(hz,q,max_cut) in enumerate(((465,1.15,2.8),(825,1.2,1.8),(1240,1.25,1.4))):
            excess=source[i]-baseline[i]
            db=-min(max_cut,max(0.0,(excess-.7)*.85))
            if db<-.12:sos.append(_bell(rate,hz,q,db))
        clarity=min(1.0,max(0.0,(baseline[3]-source[3]-1.0)*.35))
        if clarity>.12:sos.append(_bell(rate,3100,.9,clarity))
    else:
        # Unknown file/short sample: only a very gentle non-destructive cut.
        sos.append(_bell(rate,465,1.15,-.8))
    sos=np.asarray(sos,dtype=np.float64)
    y=sosfilt(sos,x,zi=sosfilt_zi(sos)*x[0])[0]
    # Retain nearly the same loudness, and never clip.
    after=float(np.sqrt(np.mean(y*y)))
    if after>1e-7:y*=min(10**(.7/20),max(10**(-.7/20),before/after))
    peak=float(np.max(np.abs(y)))
    if peak>.97:y*=.97/peak
    return y.astype(np.float32)
