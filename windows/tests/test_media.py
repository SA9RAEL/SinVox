import tempfile, unittest, sys, shutil, json
from pathlib import Path
import numpy as np
from scipy.io import wavfile
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from core import *
@unittest.skipUnless(shutil.which('ffmpeg') and shutil.which('ffprobe'),'FFmpeg not installed')
class MediaTest(unittest.TestCase):
    def test_mp3_video_passthrough(self):
        with tempfile.TemporaryDirectory() as d:
            root=Path(d);pcm=root/'synthetic.wav';sr=48000
            wavfile.write(pcm,sr,np.round(np.sin(2*np.pi*437*np.arange(sr*2)/sr)*3000).astype(np.int16))
            mp3=root/'synthetic.mp3'
            run([ffmpeg_path(),'-v','error','-y','-i',pcm,'-c:a','libmp3lame','-b:a','320k',mp3])
            meta=json.loads(run([ffmpeg_path('ffprobe'),'-v','error','-show_streams','-of','json',mp3]))
            self.assertEqual(int(meta['streams'][0]['bit_rate']),320000)
            # Entirely synthetic portrait video, no third-party content.
            src=root/'source.mp4';target=root/'dubbed.mp4'
            run([ffmpeg_path(),'-v','error','-y','-f','lavfi','-i','color=blue:size=90x160:rate=24','-t','2','-c:v','libx264','-pix_fmt','yuv420p',src])
            progress=[];self.assertTrue(mux_video(src,pcm,target,2,progress=progress.append));self.assertEqual(progress[-1],1)
            self.assertGreater(len(progress),1)
            def hashes(p):
                return [x['data_hash'] for x in json.loads(run([ffmpeg_path('ffprobe'),'-v','error','-select_streams','v:0','-show_packets','-show_data_hash','sha256','-of','json',p]))['packets']]
            self.assertEqual(hashes(src),hashes(target));self.assertEqual(len(hashes(src)),48)
            self.assertAlmostEqual(probe_video(target)[0],2,places=1)
