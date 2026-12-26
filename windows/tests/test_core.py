import tempfile, unittest, sys
from pathlib import Path
import numpy as np
from scipy.io import wavfile
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from core import *
class CoreTest(unittest.TestCase):
 def setUp(self):
  self.tmp=tempfile.TemporaryDirectory();self.lib=Library(Path(self.tmp.name));self.sr=48000
  t=np.arange(2*self.sr)/self.sr
  self.a=(np.sin(2*np.pi*437*t)*.1).astype(np.float32)
  p=self.lib.output/'fixture.wav';wavfile.write(p,self.sr,self.a);self.id=self.lib.store(p)
 def tearDown(self):self.tmp.cleanup()
 def plan(self,eq=None,clipgain=0,trackgain=1,fx=None):
  return {'position':0,'tracks':[{'gain':trackgain,'eq':eq or [0,0,0],'fx':fx or {},'rate':1,'clips':[{'id':self.id,'at':1,'start':0,'length':2,'fadeIn':.2,'fadeOut':.2,'gainDb':clipgain}]}]}
 def test_waveform(self):
  w=waveform(self.lib.ref(self.id));self.assertEqual(w['duration'],2);self.assertAlmostEqual(max(w['peaks'][0]),.1,places=3)
 def test_mix_timing_gain_eq(self):
  out,_,_=mix(self.plan(),3,self.sr,self.lib.ref)
  self.assertEqual(out.shape,(144000,2));self.assertEqual(np.max(np.abs(out[:48000])),0)
  peak=lambda x:np.max(np.abs(x[60000:100000]))
  hot,_,_=mix(self.plan(clipgain=6,trackgain=10**(.3)),3,self.sr,self.lib.ref)
  self.assertAlmostEqual(peak(hot)/peak(out),10**(.6),places=2)
  filtered,_,_=mix(self.plan([0,-12,0],fx={'frequency':[180,437,6500]}),3,self.sr,self.lib.ref)
  self.assertAlmostEqual(peak(filtered)/peak(out),10**(-.6),places=2)
 def test_range_and_format(self):
  plan=self.plan();plan['position']=1.5
  a,_,_=mix(plan,2.5,48000,self.lib.ref)
  for bits in (16,24,32):
   p=self.lib.output/f'{bits}.wav';write_wav(p,48000,a,bits,1)
   sr,data=wavfile.read(p);self.assertEqual((sr,len(data)),(48000,48000))
 def test_portable(self):
  p={'name':'Fixture','text':'','speed':'1','span':5,'view':0,'tracks':[{'name':'Voice','clips':[{'id':self.id,'at':0,'in':0,'len':2,'name':'Fixture'}]}]};target=self.lib.root/'test.sinvox'
  self.lib.save_project(p,'',target);q,_=self.lib.open_project(target)
  self.assertNotEqual(q['tracks'][0]['clips'][0]['id'],self.id)
  self.assertEqual(self.lib.ref(q['tracks'][0]['clips'][0]['id']).read_bytes(),self.lib.ref(self.id).read_bytes())
  self.lib.save_project(p,'',target,overwrite=True);self.assertTrue((target/'Project.json').is_file())
 def test_lufs(self):
  sr=48000;t=np.arange(sr*2)/sr;a=np.sin(2*np.pi*997*t)*.7079
  # Stereo reference, calibrated near -3 LUFS at this amplitude.
  stereo=np.repeat(a[:,None],2,axis=1)
  self.assertAlmostEqual(integrated_lufs(loudness_blocks(stereo,sr)),-3,delta=.2)
  self.assertEqual(integrated_lufs(loudness_blocks(np.zeros_like(stereo),sr)),-100)
 def test_invalid(self):
  with self.assertRaises(ValueError):self.lib.ref('../outside')
  with self.assertRaises(InterruptedError):mix(self.plan(),3,48000,self.lib.ref,cancel=lambda:True)
if __name__=='__main__':unittest.main()
