import numpy as np
import unittest
from cleanup_audio import reduce_noise,attenuate_breath
class CleanupTest(unittest.TestCase):
 def test_noise_and_breath(self):
  sr=24000;rng=np.random.default_rng(7);t=np.arange(sr*3)/sr
  tone=np.zeros_like(t);tone[sr:]=.2*np.sin(2*np.pi*437*t[sr:])
  x=(tone+rng.normal(0,.025,len(t))).astype(np.float32)
  y=reduce_noise(x,sr,profile=(.1,.8))
  self.assertEqual(len(x),len(y))
  noise=lambda a:np.sqrt(np.mean(a[sr//4:sr//2]**2))
  self.assertLess(noise(y),noise(x)*.65)
  amp=lambda a:2*abs(np.mean(a[sr*2:]*np.exp(-2j*np.pi*437*t[sr*2:])))
  self.assertGreater(amp(y),amp(x)*.80)
  self.assertLess(amp(y),amp(x)*1.1)
  z=attenuate_breath(x,sr,1.2,1.6)
  self.assertEqual(len(z),len(x));np.testing.assert_array_equal(z[:sr],x[:sr])
  self.assertLess(np.sqrt(np.mean(z[int(1.25*sr):int(1.55*sr)]**2)),np.sqrt(np.mean(x[int(1.25*sr):int(1.55*sr)]**2))*.14)
if __name__=="__main__":unittest.main()
