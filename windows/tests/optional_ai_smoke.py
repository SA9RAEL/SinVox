"""Windows integration for optional local transcription and separation; no personal audio."""
from pathlib import Path
import sys,tempfile,time
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from ai_runtime import AI
from core import wave_read,normalize,resample
import numpy as np
from scipy.io import wavfile
def main():
    ref=Path(sys.argv[1]).resolve();root=Path(sys.argv[2]).resolve()
    root.mkdir(parents=True,exist_ok=True);ai=AI(root,lambda *a:print(*a,flush=True))
    try:
        ai.setup('whisper');assert ai.ready('whisper')
        cues=ai.request('transcribe',reference=str(ref),language='en-US')['cues']
        text=' '.join(c['text'] for c in cues).lower()
        assert cues and 'weather' in text and 'audio' in text, text
        print('Actual Whisper transcription OK:',len(cues),'cue(s)',flush=True)
        # With speech and generic test tone only, validate stem duration and recombination.
        sr,a=wave_read(ref);x=resample(normalize(a),sr,44100)
        if x.shape[1]==1:x=np.repeat(x,2,axis=1)
        x=x*.5+np.sin(2*np.pi*437*np.arange(len(x))/44100)[:,None]*.03
        fixture=root/'synthetic-mix.wav';wavfile.write(fixture,44100,x.astype(np.float32))
        ai.setup('stems');assert ai.ready('stems')
        out=root/'test-stems';out.mkdir(exist_ok=True)
        ai.request('separate',reference=str(fixture),output=str(out),progress=lambda i,n:print('RoFormer chunk',i,'/',n,flush=True))
        r,v=wave_read(out/'vocals.wav');r2,b=wave_read(out/'background.wav')
        assert r==r2==44100 and len(v)==len(x)==len(b)
        v=normalize(v);b=normalize(b)
        assert np.max(np.abs(v+b-x))<1e-5 and np.max(np.abs(v))>.001 and np.max(np.abs(b))>.001
        print('Actual RoFormer separation OK: two synchronous stereo stems,',round(len(x)/44100,2),'sec',flush=True)
    finally:ai.close()
if __name__=='__main__':main()
