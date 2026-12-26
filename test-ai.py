import tempfile,unittest,wave
from pathlib import Path
from types import SimpleNamespace
import numpy as np
import engine
class AITest(unittest.TestCase):
 def test_pauses_and_options(self):
  self.assertEqual(engine.segments("Привет. [pause:0,5] Мир."),["Привет.",.5,"Мир."])
  calls=[]
  class Fake:
   def generate(self,**kw):
    calls.append(kw)
    yield SimpleNamespace(audio=(.1*np.sin(2*np.pi*220*np.arange(2400)/24000)).astype(np.float32),sample_rate=24000)
  original=engine.model;engine.model=lambda *args:Fake()
  try:
   with tempfile.TemporaryDirectory() as t:
    f=Path(t)/"result.wav"
    engine.render("Привет. [pause:0.5] Мир.","fake","Точная расшифровка",f,language="russian",temperature=.75,clean="off")
    with wave.open(str(f)) as w:
     self.assertEqual(w.getnframes(),16800)
     signal=np.frombuffer(w.readframes(w.getnframes()),dtype="<i2")
     self.assertTrue(np.all(signal[2400:14400]==0))
     expected=(.1*np.sin(2*np.pi*220*np.arange(2400)/24000)).astype(np.float32)
     self.assertTrue(np.array_equal(signal[:2400],(expected*32767).astype("<i2")), "dry synthesis must preserve raw PCM")
    from voice_polish import polish_voice
    toned=Path(t)/"tone.wav"
    engine.render("Привет.","fake","Точная расшифровка",toned,language="russian",temperature=.75,clean="tone")
    with wave.open(str(toned)) as w:
     wanted=(polish_voice(expected,24000,"fake").clip(-1,1)*32767).astype("<i2")
     self.assertTrue(np.array_equal(np.frombuffer(w.readframes(w.getnframes()),dtype="<i2"),wanted),"tone must restore the approved G0 processing exactly")
    calls.pop()
    self.assertEqual([x["text"] for x in calls],["Привет.","Мир."])
    self.assertTrue(all(x["temperature"]==.75 and x["lang_code"]=="russian" for x in calls))
    out=Path(t)/"chatterbox.wav"
    calls.clear()
    engine.render("Привет.","fake","Точная расшифровка",out,language="russian",engine="chatterbox")
    self.assertEqual(calls[0]["lang_code"],"ru")
    self.assertEqual(calls[0]["ref_audio"],"fake")
    self.assertNotIn("ref_text",calls[0])
    self.assertNotIn("voice",calls[0])
    self.assertTrue(out.is_file())
  finally:engine.model=original
if __name__=="__main__":unittest.main()
