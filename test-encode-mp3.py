import tempfile,unittest,wave,subprocess
from pathlib import Path
import numpy as np
from encode_mp3 import encode
class MP3Test(unittest.TestCase):
 def test_supported_cbr(self):
  with tempfile.TemporaryDirectory() as t:
   p=Path(t);src=p/"tone.wav";sr=44100
   with wave.open(str(src),"wb") as w:
    w.setparams((1,2,sr,0,"NONE",""));w.writeframes((4000*np.sin(2*np.pi*440*np.arange(sr)/sr)).astype("<i2").tobytes())
   for bitrate in (64,96,112,128,160,192,224,256,320):
    target=p/f"{bitrate}.mp3";encode(src,target,bitrate)
    self.assertTrue(target.stat().st_size>1000)
    actual=subprocess.check_output(["afinfo",str(target)],text=True)
    # The frame padding makes short-file estimated duration approximate,
    # but AudioFile reports the selected constant bitrate.
    self.assertIn(f"bit rate: {bitrate*1000} bits per second",actual)
if __name__=="__main__":unittest.main()
