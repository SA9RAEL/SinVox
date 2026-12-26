"""Opt-in full Windows CPU smoke test. Reference is synthetic OS speech, no personal media."""
from pathlib import Path
import os, sys, tempfile, time
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from ai_runtime import AI
from core import waveform, wave_read, normalize
import numpy as np
def main():
    ref=Path(sys.argv[1]).resolve()
    root=Path(sys.argv[2]).resolve()
    root.mkdir(parents=True,exist_ok=True)
    last=-1
    def emit(*a):
        nonlocal last
        if a[0]=='modelDownloadProgress':
            pct=int(100*a[1]/max(1,a[2]))
            if pct>=last+5:print('Model download',pct,'%',flush=True);last=pct
        else:print(*a,flush=True)
    ai=AI(root,emit);started=time.monotonic()
    try:
        ai.setup('qwen')
        assert ai.ready('qwen')
        print('Qwen runtime and weights verified',round(time.monotonic()-started,1),'s',flush=True)
        out=root/'test-voice.wav'
        result=ai.request('render',reference=str(ref),transcript='The weather is clear today. I am testing a local audio workstation.',text='Hello, this is a local voice test.',language='english',temperature=.65,natural=True,clean='tone',output=str(out))
        sr,data=wave_read(out);peak=np.max(np.abs(normalize(data)))
        assert 0.25<result['duration']<20 and peak>.001 and sr>=16000
        print('Actual Qwen synthesis OK:',round(result['duration'],2),'sec at',sr,'Hz; peak',float(peak),flush=True)
        russian=root/'test-russian.wav'
        result=ai.request('render',reference=str(ref),transcript='The weather is clear today. I am testing a local audio workstation.',text='Привет! Это проверка синтеза речи.',language='russian',temperature=.65,natural=True,clean='tone',output=str(russian))
        sr,data=wave_read(russian);assert .25<result['duration']<20 and np.max(np.abs(normalize(data)))>.001
        print('Actual Russian Qwen synthesis OK:',round(result['duration'],2),'sec at',sr,'Hz',flush=True)
    finally:
        ai.close()
if __name__=='__main__':main()
