import tempfile,unittest,wave
from pathlib import Path
import numpy as np
from voice_polish import spoken_russian,polish_voice
class VoicePolishTests(unittest.TestCase):
 def test_russian_clitics(self):
  self.assertEqual(spoken_russian("Кое-что, что-нибудь, где-то, кто-либо; по-русски, Санкт-Петербург — пауза, 10-20."),"Коечто, чтонибудь, гдето, ктолибо; по-русски, Санкт-Петербург — пауза, 10-20.")
  self.assertEqual(spoken_russian("Просто текст. What-if?"),"Просто текст. What-if?")
 def test_audio_preserves_timing_and_reduces_excess(self):
  sr=24000;t=np.arange(sr*2)/sr
  ref=.22*np.sin(2*np.pi*220*t)+.055*np.sin(2*np.pi*465*t)+.045*np.sin(2*np.pi*3100*t)
  x=.22*np.sin(2*np.pi*220*t)+.22*np.sin(2*np.pi*465*t)+.04*np.sin(2*np.pi*3100*t)
  with tempfile.TemporaryDirectory() as d:
   p=Path(d)/"ref.wav"
   with wave.open(str(p),"wb") as f:f.setparams((1,2,sr,0,"NONE",""));f.writeframes((ref*32767).astype("<i2").tobytes())
   y=polish_voice(x,sr,p)
   self.assertEqual(len(x),len(y));self.assertTrue(np.isfinite(y).all());self.assertLessEqual(np.max(np.abs(y)),.971)
   def band(a,hz):return abs(np.dot(a,np.exp(-2j*np.pi*hz*t)))/len(a)
   self.assertLess(band(y,465)/band(y,220),band(x,465)/band(x,220)*.92)
   self.assertLess(abs(20*np.log10(band(y,220)/band(x,220))),2)
if __name__=="__main__":unittest.main()
