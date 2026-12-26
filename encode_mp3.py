"""Local streaming PCM WAV -> MP3 encoder; no network access."""
import argparse
from pathlib import Path
import wave
import lameenc

def encode(source,target,bitrate=256):
    source,target=Path(source),Path(target)
    if source.resolve()==target.resolve() or target.exists():raise ValueError("New MP3 output is required")
    if bitrate not in (64,96,112,128,160,192,224,256,320):raise ValueError("Invalid bitrate")
    try:
        with wave.open(str(source),"rb") as inp,target.open("xb") as out:
            if inp.getsampwidth()!=2 or inp.getnchannels() not in (1,2):raise ValueError("16-bit WAV required")
            if inp.getframerate() not in (24000,44100,48000):raise ValueError("Unsupported MP3 sample rate")
            if inp.getframerate()==24000 and bitrate>160:raise ValueError("24 kHz MP3 supports up to 160 kbps")
            enc=lameenc.Encoder();enc.set_bit_rate(bitrate);enc.set_in_sample_rate(inp.getframerate());enc.set_channels(inp.getnchannels());enc.set_quality(2);enc.silence()
            while True:
                data=inp.readframes(8192)
                if not data:break
                out.write(enc.encode(data))
            out.write(enc.flush())
    except Exception:
        target.unlink(missing_ok=True);raise

if __name__=="__main__":
    ap=argparse.ArgumentParser();ap.add_argument("source");ap.add_argument("output");ap.add_argument("bitrate",type=int,default=256)
    a=ap.parse_args();encode(a.source,a.output,a.bitrate)
