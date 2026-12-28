"""SinVox Windows desktop host — shared editor, explicit local native bridge."""
from __future__ import annotations
import base64, concurrent.futures, io, json, math, os, shutil, sys, tempfile, threading, time
from pathlib import Path
import numpy as np
from scipy.io import wavfile
from PySide6.QtCore import QObject, Slot, Signal, QTimer, QUrl, Qt, QLockFile
from PySide6.QtGui import QIcon, QAction, QKeySequence
from PySide6.QtWidgets import QApplication, QMainWindow, QFileDialog, QMessageBox
from PySide6.QtWebEngineCore import QWebEnginePage, QWebEngineUrlRequestInterceptor, QWebEngineSettings
from PySide6.QtWebEngineWidgets import QWebEngineView
from PySide6.QtWebChannel import QWebChannel
from PySide6.QtMultimedia import QMediaPlayer, QAudioOutput
from PySide6.QtMultimediaWidgets import QVideoWidget
from PySide6.QtGui import QDesktopServices
from core import *
from ai_runtime import AI

SOURCE=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(SOURCE))
AUDIO_FILTER="Audio (*.wav *.mp3 *.m4a *.aac *.flac *.ogg *.aiff *.aif *.opus);;All files (*)"
VIDEO_FILTER="Video (*.mp4 *.mov)"
def local_data():
    if os.environ.get('SINVOX_DATA_ROOT'):return Path(os.environ['SINVOX_DATA_ROOT']).resolve()
    return Path(os.environ.get('LOCALAPPDATA',str(Path.home()/'.local/share')))/'SinVox'
def prepare_ui(dest):
    # Use original checked-in editor assets, not a copy of the user's library.
    dest=Path(dest);dest.mkdir(parents=True,exist_ok=True)
    html=(SOURCE/'index.html').read_text(encoding='utf8')
    js=(SOURCE/'studio.js').read_text(encoding='utf8')
    html=html.replace("script-src 'self' 'unsafe-inline'","script-src 'self' 'unsafe-inline' qrc:")
    html=html.replace('<script src="studio.js"></script>','<script src="qrc:///qtwebchannel/qwebchannel.js"></script><script src="bridge.js"></script><script src="studio.js"></script>')
    html=html.replace('Qwen3-TTS 1.7B Base 4-bit','Qwen3-TTS 1.7B Base (PyTorch)').replace('2.34 GB','~4.54 GB + runtime').replace('2331531515','4540000000')
    html=html.replace('на Mac','на компьютере').replace('your Mac','your PC').replace('macOS','Windows').replace('Finder','Explorer')
    # No native Windows provider asset has passed inference validation yet.
    html=html.replace('<option value=external>TinyASR</option>','<option value=external disabled>TinyASR (пока недоступен)</option>')
    html=html.replace('При первом использовании загрузятся компоненты (~80 МБ).','Компонент TinyASR для Windows ещё не выпущен; сейчас используется Whisper.')
    # Native Windows title bar has its own chrome; do not leave macOS traffic-light padding.
    html=html.replace('-apple-system','"Segoe UI",system-ui,sans-serif')
    html=html.replace('--window-chrome:28px','--window-chrome:0px').replace('clamp(80px,10.5vh,92px)','clamp(58px,7.5vh,76px)')
    js=js.replace('Qwen3-TTS 1.7B Base 4-bit','Qwen3-TTS 1.7B Base (PyTorch)').replace('2331531515','4540000000')
    js=js.replace("if(type==='modelDownloadProgress'){","if(type==='modelDownloadStage'){if(!modelDownloadDialog.open)modelDownloadDialog.showModal();modelDownloadBar.removeAttribute('value');modelDownloadBytes.textContent=a;return}\n if(type==='modelDownloadProgress'){")
    js=js.replace("modelDownloadDialog.addEventListener('cancel',e=>e.preventDefault());","modelDownloadDialog.addEventListener('cancel',e=>e.preventDefault());")
    js=js.replace('⌘','Ctrl ').replace('⌥','Alt ').replace('⇧','Shift ').replace('macOS','Windows').replace('На Mac','На ПК').replace('на Mac','на ПК').replace('Finder','Explorer').replace('Audio Unit подключён','Plugin connected').replace('Audio Units','Audio Units (macOS only)')
    (dest/'index.html').write_text(html,encoding='utf8');(dest/'studio.js').write_text(js,encoding='utf8')
    shutil.copyfile(SOURCE/'logo.png',dest/'logo.png');shutil.copyfile(Path(__file__).with_name('bridge.js'),dest/'bridge.js')
class LocalOnly(QWebEngineUrlRequestInterceptor):
    def interceptRequest(self,info):
        if info.requestUrl().scheme() not in ('file','qrc','data','blob','about'):info.block(True)
class LocalPage(QWebEnginePage):
    def acceptNavigationRequest(self,url,kind,main):
        return url.scheme() in ('file','qrc','about') and (not main or url.fileName()=='index.html')
    def javaScriptConsoleMessage(self,level,message,line,source):
        if level==QWebEnginePage.JavaScriptConsoleMessageLevel.ErrorMessageLevel:print(f"WebEngine error {line}: {message}",file=sys.stderr)
class View(QWebEngineView):
    def __init__(self,parent):
        super().__init__(parent);self.bridge=None;self.setAcceptDrops(True)
    def dragEnterEvent(self,event):
        if event.mimeData().hasUrls():event.acceptProposedAction()
        else:super().dragEnterEvent(event)
    def dragMoveEvent(self,event):
        if not event.mimeData().hasUrls():return super().dragMoveEvent(event)
        x,y=event.position().x(),event.position().y()
        video=any(u.toLocalFile().lower().endswith(('.mp4','.mov')) for u in event.mimeData().urls())
        self.page().runJavaScript(f"native{'Video' if video else ''}DropTarget({x},{y},true)")
        event.acceptProposedAction()
    def dragLeaveEvent(self,event):self.page().runJavaScript("clearNativeDrop()");event.accept()
    def dropEvent(self,event):
        files=[Path(u.toLocalFile()) for u in event.mimeData().urls() if u.isLocalFile()][:32]
        if not files:return super().dropEvent(event)
        x,y=event.position().x(),event.position().y()
        videos=[p for p in files if p.suffix.lower() in ('.mp4','.mov')]
        def done(value):
            if not value:return
            if videos:self.bridge.import_video(videos[0],str(value))
            elif isinstance(value,list) and len(value)==4:self.bridge.drop(files,*value)
        self.page().runJavaScript(f"native{'Video' if videos else ''}DropTarget({x},{y},false)",done)
        event.acceptProposedAction()
class NativeBridge(QObject):
    event=Signal(str);scheduled=Signal(object)
    def __init__(self,window,view,root,smoke=False):
        super().__init__();self.window=window;self.view=view;self.lib=Library(root);self.smoke=smoke
        self.pool=concurrent.futures.ThreadPoolExecutor(max_workers=4);self.ai=AI(root,self.emit);self.background_count=0;self.jobs_lock=threading.Lock()
        self.scheduled.connect(lambda fn:fn(),Qt.ConnectionType.QueuedConnection)
        self.consent=set();self.model_busy=False;self.voice_busy=False;self.export_cancel=None;self.recording=None
        self.audio_stream=None;self.play_generation=0;self.play_cursor=0;self.play_data=None;self.play_sr=48000;self.play_loop=False
        self._rec_lock=threading.Lock();self.input=None;self.output=None;self.language='ru';self.last_export=None
        self.video_widget=QVideoWidget(view);self.video_widget.hide();self.player=QMediaPlayer(self)
        self.video_audio=QAudioOutput(self);self.video_audio.setMuted(True);self.player.setAudioOutput(self.video_audio);self.player.setVideoOutput(self.video_widget)
        self.refresh=QTimer(self);self.refresh.setInterval(100);self.refresh.timeout.connect(self.tick);self.refresh.start()
        self.restart=QTimer(self);self.restart.setSingleShot(True);self.restart.setInterval(220);self.restart.timeout.connect(lambda:self.emit('routeChanged'))
        self.spectrum_track=-1;self.meter_data=None;self.spectrum_data=None;self.loudness_data=None
    def emit(self,*args):self.event.emit(dumps(list(args)))
    def job(self,fn,on_error):
        with self.jobs_lock:self.background_count+=1
        def run_task():
            try:fn()
            except Exception as e:self.emit(*on_error,str(e)[:1000])
            finally:
                with self.jobs_lock:self.background_count-=1
        return self.pool.submit(run_task)
    def on_main(self,fn):self.scheduled.emit(fn)
    def pick(self,title,filter):
        p,_=QFileDialog.getOpenFileName(self.window,title,'',filter);return Path(p) if p else None
    def save_target(self,title,name,filter):
        p,_=QFileDialog.getSaveFileName(self.window,title,name,filter);return Path(p) if p else None
    def confirm(self,message,extra):
        return QMessageBox.question(self.window,message,extra,QMessageBox.StandardButton.Yes|QMessageBox.StandardButton.No)==QMessageBox.StandardButton.Yes
    def import_audio(self,p,track,at=None,rec=None):
        def task():
            id=self.lib.store(p);summary=dumps(waveform(self.lib.ref(id)))
            if track=='voice':self.emit('voice',p.stem,id)
            else:self.emit('audioMeta',int(track),id,summary,p.name,at,rec)
            if rec and p.parent==self.lib.output:p.unlink(missing_ok=True)
        self.job(task,['recordFailed'] if rec else ['error'])
    def drop(self,paths,track,at,rate,project):
        track=int(number(track,0,63));pos=number(at,0,28800);rate=number(rate,.5,2);project=int(project)
        jobs=[(p,uid()) for p in paths]
        for p,j in jobs:self.emit('dropImportQueued',j,track,pos,project,p.name)
        def task():
            cursor=pos
            for p,j in jobs:
                try:
                    id=self.lib.store(p);w=waveform(self.lib.ref(id))
                    self.emit('dropImportProgress',j,cursor,w['duration']/rate,.95)
                    self.emit('droppedAudioMeta',track,id,dumps(w),p.name,cursor,project,j);cursor+=w['duration']/rate
                except Exception as e:self.emit('dropImportError',j,str(e))
        self.job(task,['error'])
    def import_video(self,p,token):
        def task():
            duration,_=probe_video(p);item=dict(id=uid(),name=p.name,ext=p.suffix.lower()[1:],duration=duration)
            dst=self.lib.video(item);shutil.copyfile(p,dst);self.emit('videoImported',token,dumps(item))
        self.job(task,['videoImportError',token])
    def devices(self,a):
        import sounddevice as sd
        old=self.output;devices=sd.query_devices();hosts=sd.query_hostapis();default=sd.default.device
        def key(i,d):
            return str(hosts[d['hostapi']]['name'])+'|'+str(d['name'])+'|'+str(i)
        rows=[[key(i,d),d['name'],d['max_input_channels']>0,d['max_output_channels']>0] for i,d in enumerate(devices)]
        def choose(value,index,col):return next((i for i,d in enumerate(rows) if d[0]==value and d[col]),int(default[index]))
        self.input=choose(a[1],0,2);self.output=choose('' if a[3]=='true' else a[2],1,3)
        if self.input<0:self.input=None
        if self.output<0:self.output=None
        self.emit('devices',rows,devices[self.output]['name'] if self.output is not None else 'System',devices[self.input]['name'] if self.input is not None else 'System')
        if old!=self.output and self.play_data is not None:self.emit('routeChanged')
    def stop_play(self):
        self.play_generation+=1
        if self.audio_stream:
            try:self.audio_stream.abort();self.audio_stream.close()
            except Exception:pass
        self.audio_stream=None;self.play_data=None;self.meter_data=None;self.spectrum_data=None;self.loudness_data=None
    def play(self,a,sr,token,loop=False,start=0,peaks=None,spectrum=None,loudness=None):
        import sounddevice as sd
        self.stop_play();self.play_data=a;self.play_sr=sr;self.play_cursor=min(len(a),max(0,round(start*sr)));self.play_loop=loop;self.meter_data=peaks;self.spectrum_data=spectrum;self.loudness_data=loudness
        device=sd.query_devices(self.output,'output');channels=max(1,min(2,int(device['max_output_channels'])))
        try:sd.check_output_settings(device=self.output,channels=channels,dtype='float32',samplerate=sr)
        except Exception:
            target_sr=int(device['default_samplerate']);a=resample(a,sr,target_sr)
            self.play_cursor=round(start*target_sr);self.play_sr=target_sr;self.play_data=a;sr=target_sr
            self.meter_data=None;self.spectrum_data=None
        if channels==1:a=a.mean(axis=1,keepdims=True)
        def callback(out,frames,when,status):
            if self.play_data is None:out.fill(0);raise sd.CallbackStop()
            cursor=self.play_cursor;out.fill(0);i=0
            while i<frames:
                count=min(frames-i,len(a)-cursor)
                if count<=0:
                    if loop:cursor=0;continue
                    self.play_cursor=len(a);raise sd.CallbackStop()
                out[i:i+count]=np.clip(a[cursor:cursor+count],-1,1);cursor+=count;i+=count
                if cursor>=len(a) and loop:cursor=0
            self.play_cursor=cursor
        self.audio_stream=sd.OutputStream(samplerate=sr,channels=channels,dtype='float32',device=self.output,callback=callback)
        self.audio_stream.start()
        if token is not None:self.emit('playing',token,float(self.audio_stream.latency))
    def preview(self,plan,token,loop_end=None,start=0):
        self.stop_play();gen=self.play_generation
        end=loop_end or max(plan['position']+.05,max((c['at']+c['length']/t['rate'] for t in plan['tracks'] for c in t['clips']),default=0)+1.5)
        def task():
            try:
                a,peaks,spectra=mix(plan,end,48000,self.lib.ref,cancel=lambda:gen!=self.play_generation,track_results=True)
                lufs=loudness_blocks(a,48000)
                selected=self.spectrum_track;spec=None
                if 0<=selected<len(plan['tracks']):
                    spec,_,_=mix(dict(position=plan['position'],tracks=[plan['tracks'][selected]]),end,48000,self.lib.ref,cancel=lambda:gen!=self.play_generation)
                def begin():
                    if gen!=self.play_generation:return
                    try:self.play(a,48000,token,loop_end is not None,start,spectra,spec,lufs)
                    except Exception as e:self.emit('mixError',token,str(e))
                self.on_main(begin)
            except InterruptedError:pass
            except Exception as e:self.emit('mixError',token,str(e))
        self.pool.submit(task)
    def tick(self):
        if self.recording:
            r=self.recording
            with self._rec_lock:peaks=r['peaks'][:];r['peaks'].clear();elapsed=r['frames']/r['sr']
            self.emit('recordProgress',elapsed,peaks,r['failed'])
        if self.play_data is not None:
            pos=self.play_cursor;chunk=self.play_data[max(0,pos-4800):pos];sr=self.play_sr
            if len(chunk):
                blocks=self.loudness_data
                past=blocks[:max(0,int(pos/sr*10)-3)] if blocks is not None else []
                momentary=-.691+10*np.log10(max(1e-30,past[-1])) if len(past) else -100
                self.emit('meter',db(np.max(np.abs(chunk))),float(momentary),integrated_lufs(past))
                if self.meter_data:
                    values=[];spec=[]
                    for tr in self.meter_data:
                        i=min(len(tr)-1,max(0,int(pos/(sr/10))));values.append([db(x) for x in tr[i]])
                    self.emit('trackMeters',values)
                    if self.spectrum_data is not None and self.spectrum_track>=0:
                        tr=self.spectrum_data;v=tr[max(0,pos-4096):pos]
                        if len(v)>32:
                            fft=np.abs(np.fft.rfft(v.mean(axis=1)*np.hanning(len(v))))/max(1,len(v)/2)
                            freq=np.geomspace(30,min(16000,sr/2),60)
                            values=np.interp(freq,np.fft.rfftfreq(len(v),1/sr),fft);self.emit('spectrum',self.spectrum_track,[db(x) for x in values])
    def record(self,a):
        import sounddevice as sd
        if self.recording:
            r=self.recording;self.recording=None
            r['stream'].stop();r['stream'].close()
            with self._rec_lock:r['file'].close()
            self.emit('recordStopped',r['mode'])
            if r['frames']>0:self.import_audio(r['path'],r['track'],r['at'],r['mode'])
            else:self.emit('recordFailed')
            return
        import wave
        mode=a[1] if len(a)>1 else 'voice';track=int(a[2]) if len(a)>2 else 0;at=float(a[3]) if len(a)>3 else 0
        sr=int(sd.query_devices(self.input,'input')['default_samplerate']);path=self.lib.output/('Record-'+uid()+'.wav')
        f=wave.open(str(path),'wb');f.setparams((1,2,sr,0,'NONE','not compressed'))
        r=dict(file=f,path=path,sr=sr,frames=0,mode=mode,track=track,at=at,peaks=[],failed=False)
        def callback(indata,frames,when,status):
            with self._rec_lock:
                try:
                    r['file'].writeframesraw(np.asarray(indata,dtype=np.int16).tobytes());r['frames']+=frames;r['peaks'].append(float(np.max(np.abs(indata.astype(np.float32)))/32768));r['failed']|=bool(status)
                except Exception:r['failed']=True
        try:
            r['stream']=sd.InputStream(samplerate=sr,channels=1,dtype='int16',device=self.input,callback=callback);r['stream'].start();self.recording=r;self.emit('record',mode,track,at)
        except Exception as e:f.close();path.unlink(missing_ok=True);self.emit('recordFailed');self.emit('error',str(e))
    def model_status(self):
        ready=self.ai.ready('qwen');done,total=self.ai.progress('qwen')
        self.emit('modelStatus',ready,done,'base',self.model_busy,bool(self.ai.worker),'qwen-large')
    def setup_model(self):
        if self.model_busy:return
        self.model_busy=True;self.model_status()
        def task():
            try:self.ai.setup('qwen');self.emit('modelRepairDone')
            except Exception as e:self.emit('modelDownloadFailed',str(e));self.emit('error',str(e))
            finally:self.model_busy=False;self.model_status()
        self.pool.submit(task)
    def voice_consent(self,id):
        ident(id)
        if id in self.consent:return True
        if self.confirm('Voice consent / Согласие','Confirm it is your own voice, or you have explicit permission from its owner. / Подтвердите согласие владельца голоса.'):
            self.consent.add(id);return True
        return False
    def synth(self,jobs,batch):
        if self.voice_busy or not self.ai.ready('qwen'):
            self.emit('batchError' if batch else 'error','Install Qwen first / Сначала установите Qwen.');return
        if not 1<=len(jobs)<=24:raise ValueError("Invalid batch")
        for j in jobs:
            if not self.voice_consent(j['profile']):self.emit('batchError' if batch else 'error','Voice synthesis cancelled');return
            if not j['text'].strip() or not j['transcript'].strip() or len(j['text'])>18000 or len(j['transcript'])>18000:raise ValueError("Reference transcript or script invalid")
        self.voice_busy=True
        def task():
            takes=[]
            try:
                for index,j in enumerate(jobs):
                    if batch:self.emit('batchProgress',index+1,len(jobs))
                    output=self.lib.output/('Take-'+uid()+'.wav')
                    options={k:j[k] for k in ('text','transcript','language','temperature','natural','clean') if k in j}
                    self.ai.request('render',reference=str(self.lib.ref(j['profile'])),output=str(output),**options)
                    id=self.lib.store(output);w=waveform(self.lib.ref(id));output.unlink(missing_ok=True)
                    if batch:takes.append(dict(id=id,duration=w['duration'],name=j.get('name','Take'),pause=j.get('pause',0),at=j.get('at')))
                    else:self.emit('audioMeta',0,id,dumps(w),'Voice take',None,None)
                if batch:self.emit('batchDone',dumps(takes),'')
            except Exception as e:
                self.emit('batchDone',dumps(takes),str(e)) if batch else self.emit('error',str(e))
            finally:self.voice_busy=False
        self.pool.submit(task)
    def transcript(self,src,lang,token,video=False,engine="whisper",provider=""):
        event='videoTranscriptError' if video else 'transcriptError'
        done='videoTranscriptDone' if video else 'transcriptDone'
        language={'ru-RU':'ru','en-US':'en','vi-VN':'vi'}.get(lang)
        if not language:
            self.emit(event,token,'Unsupported language');return
        def finish(result,used):
            if not result:raise RuntimeError("No speech recognized")
            self.emit(done,token,dumps(result) if video else ' '.join(c['text'] for c in result),used)
        def fallback():
            if not self.ai.ready('whisper') and not self.confirm('Install local Whisper?','The speech-recognition model is downloaded once; recordings never leave this computer.'):
                self.emit(event,token,'Cancelled');return
            def task():
                self.ai.setup('whisper')
                finish(self.ai.request('transcribe',reference=str(src),language=lang)['cues'],'Whisper')
            self.job(task,[event,token])
        if engine!='external':fallback();return
        def external():
            from managed_asr import transcribe
            result=transcribe(self.lib.root,src,language,mode='external',executable=provider)
            if result:finish(result,'TinyASR')
            else:self.on_main(fallback)
        self.job(external,[event,token])
    def split(self,job,id,mode):
        if mode not in ('both','vocals','instrumental'):raise ValueError("Invalid separator mode")
        if not self.ai.ready('stems') and not self.confirm('Install Mel-Band RoFormer?','The MIT-licensed separator downloads its model separately. Audio is processed locally.'):
            self.emit('stemsError',job,'Cancelled');return
        def task():
            self.ai.setup('stems')
            with tempfile.TemporaryDirectory(dir=self.lib.output) as d:
                self.ai.request('separate',reference=str(self.lib.ref(id)),output=d,progress=lambda a,b:self.emit('stemsProgress',job,a,b))
                v=self.lib.store(Path(d)/'vocals.wav') if mode!='instrumental' else ''
                b=self.lib.store(Path(d)/'background.wav') if mode!='vocals' else ''
                self.emit('stemsDone',job,v,dumps(waveform(self.lib.ref(v))) if v else '{}',b,dumps(waveform(self.lib.ref(b))) if b else '{}')
        self.job(task,['stemsError',job])
    def export(self,a,video=False):
        if self.export_cancel:return
        if video:
            item=json.loads(a[1]);plan=json.loads(a[2]);end=float(item['duration']);sr,bits,ch,fmt,bitrate=48000,16,2,'mp4',0;src=self.lib.video(item);token='export'
        else:
            plan=json.loads(a[1]);end=float(a[2]);sr=int(float(a[3]));token=a[5];fmt=a[7];bitrate=int(a[8]);bits=int(a[9]);ch=int(a[10])
            if a[4]=='loop':self.preview(plan,token,end,float(a[6]));return
        if fmt not in ('wav','mp3','mp4') or sr not in RATES or bits not in (16,24,32) or ch not in (1,2) or (fmt=='mp3' and bitrate not in BITRATES):raise ValueError("Invalid export settings")
        target=self.save_target('Export',f'SinVox.{fmt}',f'{fmt.upper()} (*.{fmt})')
        if target is None:self.emit('exportCancelled');return
        control=threading.Event();self.export_cancel=control
        self.emit('exportStarted',target.name,end-plan['position'],fmt,sr,bits,ch,bitrate)
        def task():
            temp=target.with_name('.sinvox-'+uid()+'.'+fmt)
            try:
                with tempfile.TemporaryDirectory(dir=self.lib.output) as d:
                    pcm=Path(d)/'mix.wav';out,_,_=mix(plan,end,sr,self.lib.ref,lambda v:self.emit('exportProgress','videoAudio' if video else 'render',v),control.is_set)
                    if control.is_set():raise InterruptedError()
                    write_wav(pcm,sr,out,bits if fmt=='wav' else 16,ch)
                    if video:
                        copied=mux_video(src,pcm,temp,end,control.is_set,lambda v:self.emit('videoExportProgress',v))
                        self.emit('videoExportProgress',1)
                    elif fmt=='mp3':
                        self.emit('exportProgress','encode',0);run([ffmpeg_path(),'-v','error','-y','-i',pcm,'-c:a','libmp3lame','-b:a',f'{bitrate}k',temp],control.is_set)
                    else:shutil.copyfile(pcm,temp)
                    if control.is_set():raise InterruptedError()
                    self.emit('exportProgress','save',0);os.replace(temp,target);self.last_export=target
                    if video:self.emit('videoExportDone',target.name,'passthrough' if copied else 'encoded')
                    else:self.emit('exportDone',target.name,db(np.max(np.abs(out))),db(np.sqrt(np.mean(out**2))),integrated_lufs(loudness_blocks(out.mean(axis=1) if ch==1 else out,sr)))
            except InterruptedError:self.emit('exportCancelled')
            except Exception as e:self.emit('videoExportError',str(e)) if video else self.emit('mixError',token,str(e))
            finally:self.export_cancel=None;temp.unlink(missing_ok=True)
        self.pool.submit(task)
    @Slot(str)
    def post(self,message):
        try:
            a=json.loads(message);cmd=a[0]
            if not isinstance(a,list) or any(not isinstance(x,str) for x in a):raise ValueError("Bad bridge message")
            if cmd=='init':
                self.emit('init',self.lib.state.read_text(encoding='utf8') if self.lib.state.exists() else '',False,False)
            elif cmd=='save':
                json.loads(a[1]);atomic_text(self.lib.state,a[1])
                if len(a)>2 and a[2]=='recording':self.emit('recordingSaved')
                elif len(a)>2 and a[2]=='yes':self.emit('saved')
            elif cmd=='asset':
                self.job(lambda:self.emit('assetMeta',a[1],dumps(waveform(self.lib.ref(a[1])))),['missing',a[1]])
            elif cmd=='assetPCM':
                def pcm():
                    p=valid_file(self.lib.ref(a[1]))
                    if p.stat().st_size>256*1024*1024:raise ValueError("Asset too large")
                    self.emit('assetPCM',a[1],base64.b64encode(p.read_bytes()).decode())
                self.job(pcm,['assetPCMError',a[1]])
            elif cmd=='waveformRange':self.job(lambda:self.emit('waveformDetail',a[2],dumps(waveform(self.lib.ref(a[1]),float(a[3]),float(a[4]),int(a[5])))),['waveformDetailError',a[2]])
            elif cmd=='open':
                p=self.pick('Import audio',AUDIO_FILTER)
                if p:self.import_audio(p,a[1])
            elif cmd=='saveProjectFile':
                p=self.save_target('Save new project','SinVox.sinvox','SinVox (*.sinvox)')
                if p and (not p.exists() or self.confirm('Replace project?','Replace the existing SinVox project folder with this saved version?')):
                    self.job(lambda:(self.lib.save_project(json.loads(a[1]),a[2],p,overwrite=True),self.emit('projectFileSaved',p.name)),['error'])
            elif cmd=='openProjectFile':
                p=QFileDialog.getExistingDirectory(self.window,'Open .sinvox folder')
                if p:
                    def task():
                        project,voice=self.lib.open_project(p);self.emit('openedProject',dumps(project),voice)
                    self.job(task,['error'])
            elif cmd=='devices':
                try:self.devices(a)
                except Exception:self.emit('devices',[],'No audio device','No microphone')
            elif cmd=='micPermission':self.emit('micPermission','undetermined')
            elif cmd=='micPrivacy':QDesktopServices.openUrl(QUrl('ms-settings:privacy-microphone'))
            elif cmd=='record':self.record(a)
            elif cmd=='stop':self.stop_play()
            elif cmd=='preview':self.preview(json.loads(a[1]),a[2])
            elif cmd=='previewLevels':
                if self.play_data is not None:self.restart.start()
            elif cmd=='play':
                sr,data=wavfile.read(io.BytesIO(base64.b64decode(a[1])));x=normalize(data);self.play(np.repeat(x,2,axis=1) if x.shape[1]==1 else x,sr,a[2],a[3]=='true',float(a[4]))
            elif cmd=='spectrumTrack':
                new=int(a[1]);changed=new!=self.spectrum_track;self.spectrum_track=new
                if changed and self.play_data is not None and new>=0:self.restart.start()
            elif cmd=='previewTake':
                sr,v=wave_read(self.lib.ref(a[1]));x=normalize(v);self.play(np.repeat(x,2,axis=1) if x.shape[1]==1 else x,sr,None)
            elif cmd=='exportVoice':
                p=self.save_target('Export voice sample',Path(a[2]).name+'.wav','WAV (*.wav)')
                if p:shutil.copyfile(self.lib.ref(a[1]),p);self.emit('voiceExported',p.name)
            elif cmd=='export':
                p=self.save_target('Export','SinVox.wav','WAV (*.wav)')
                if p:p.write_bytes(base64.b64decode(a[1]));self.emit('saved')
            elif cmd=='nativeMix':self.export(a)
            elif cmd=='cancelExport':
                if self.export_cancel:self.export_cancel.set()
            elif cmd=='showExport':
                if self.last_export:QDesktopServices.openUrl(QUrl.fromLocalFile(str(self.last_export.parent)))
            elif cmd=='folder':QDesktopServices.openUrl(QUrl.fromLocalFile(str(self.lib.media)))
            elif cmd=='importVideo':
                p=self.pick('Import video',VIDEO_FILTER)
                if p:self.import_video(p,a[1])
                else:self.emit('videoImportCancelled',a[1])
            elif cmd=='loadVideo':
                self.player.setSource(QUrl.fromLocalFile(str(valid_file(self.lib.video(json.loads(a[1]))))))
            elif cmd=='clearVideo':self.player.stop();self.player.setSource(QUrl());self.video_widget.hide()
            elif cmd=='videoLayout':
                self.video_widget.setGeometry(*[int(float(v)) for v in a[1:5]])
                self.video_widget.setVisible(a[5]=='true')
                if a[5]=='true':self.video_widget.raise_()
            elif cmd=='videoSync':
                ms=round(float(a[1])*1000)
                if abs(self.player.position()-ms)>200 or a[2]!='true':self.player.setPosition(ms)
                if a[2]=='true':self.player.play()
                else:self.player.pause()
            elif cmd=='videoAudio':
                def task():
                    src=self.lib.video(json.loads(a[1]));p=self.lib.output/(uid()+'.wav')
                    run([ffmpeg_path(),'-v','error','-y','-i',src,'-vn','-ac','2','-c:a','pcm_s16le',p]);id=self.lib.store(p);p.unlink(missing_ok=True)
                    self.emit('videoAudioDone',a[2],id,dumps(waveform(self.lib.ref(id))),'Video audio')
                self.job(task,['videoAudioError',a[2]])
            elif cmd=='videoTranscribe':self.transcript(self.lib.video(json.loads(a[1])),a[2],a[3],True,a[4] if len(a)>4 else 'whisper',a[5] if len(a)>5 else '')
            elif cmd=='exportVideo':self.export(a,True)
            elif cmd=='openSRT':
                p=self.pick('Open subtitles','Subtitles (*.srt)')
                if p:self.emit('srtImported',p.read_text(encoding='utf-8-sig'))
            elif cmd=='saveSRT':
                p=self.save_target('Save subtitles','SinVox.srt','Subtitles (*.srt)')
                if p:atomic_text(p,a[1]);self.emit('srtSaved',p.name)
            elif cmd=='modelStatus':self.model_status()
            elif cmd=='modelRepair':
                if len(a)>1 and a[1]=='confirmed' or self.confirm('Install Qwen?', 'About 4.54 GB model weights plus PyTorch dependencies; audio remains local.'):self.setup_model()
            elif cmd=='modelFolder':
                d=self.ai.directory('qwen');d.mkdir(parents=True,exist_ok=True);QDesktopServices.openUrl(QUrl.fromLocalFile(str(d)))
            elif cmd=='unloadModel':
                if not self.voice_busy:self.ai.close();self.ai.worker=None;self.model_status();self.emit('modelUnloaded')
            elif cmd=='render':
                self.synth([dict(text=a[1],profile=a[2],transcript=a[3],language='russian',natural=a[5]!='false',temperature=float(a[6]),clean=a[7])],False)
            elif cmd=='renderBatch':self.synth(json.loads(a[1]),True)
            elif cmd=='transcribe':self.transcript(self.lib.ref(a[1]),a[2],a[3],False,a[4] if len(a)>4 else 'whisper',a[5] if len(a)>5 else '')
            elif cmd=='splitClip':self.split(a[1],a[2],a[4] if len(a)>4 else 'both')
            elif cmd=='cleanupClip':
                def task():
                    src=self.lib.ref(a[2]);p=self.lib.output/(uid()+'.wav')
                    run([sys.executable,SOURCE/'cleanup_audio.py',src,p,a[3],a[4],a[5]]);id=self.lib.store(p);p.unlink(missing_ok=True)
                    self.emit('cleanupDone',a[1],id,dumps(waveform(self.lib.ref(id))))
                self.job(task,['cleanupError',a[1]])
            elif cmd=='listAudioUnits':self.emit('auList','[]')
            elif cmd=='chooseAudioUnit':self.emit('auError',a[1],'Audio Units are macOS-only. Windows VST3 is not implemented.')
            elif cmd=='language':self.language=a[1]
            elif cmd in ('drag','theme'):pass
            else:raise ValueError('Unsupported command: '+cmd)
        except Exception as e:
            print("Bridge error:",str(e),file=sys.stderr);self.emit('error',str(e)[:1000])
    def close(self):
        self.stop_play()
        if self.export_cancel:self.export_cancel.set()
        self.ai.close();self.pool.shutdown(wait=False,cancel_futures=True)
class Window(QMainWindow):
    def __init__(self,root,ui,smoke=False):
        super().__init__();self.setWindowTitle('SinVox · Windows Preview');self.resize(1260,790);self.setMinimumSize(960,640)
        self.setWindowIcon(QIcon(str(SOURCE/'logo.png')))
        self.view=View(self);self.setCentralWidget(self.view)
        self.bridge=NativeBridge(self,self.view,root,smoke);self.view.bridge=self.bridge
        self.profile=self.view.page().profile();self.interceptor=LocalOnly(self);self.profile.setUrlRequestInterceptor(self.interceptor)
        self.page=LocalPage(self.profile,self.view);self.view.setPage(self.page)
        self.channel=QWebChannel(self.page);self.channel.registerObject('sinvox',self.bridge);self.page.setWebChannel(self.channel)
        self.page.settings().setAttribute(QWebEngineSettings.WebAttribute.LocalContentCanAccessRemoteUrls,False)
        self.view.load(QUrl.fromLocalFile(str(ui/'index.html')))
    def closeEvent(self,event):
        if self.bridge.recording or self.bridge.voice_busy or self.bridge.model_busy or self.bridge.export_cancel or self.bridge.background_count:
            QMessageBox.information(self,'SinVox','Finish recording, model download or export before closing.');event.ignore();return
        self.bridge.close();event.accept()
def main():
    app=QApplication(sys.argv);app.setApplicationName('SinVox')
    smoke='--smoke' in sys.argv
    with tempfile.TemporaryDirectory(prefix='sinvox-ui-') as d:
        ui=Path(d);prepare_ui(ui)
        root=(ui/'smoke-data') if smoke else local_data();root.mkdir(parents=True,exist_ok=True)
        lock=QLockFile(str(root/'sinvox.lock'));lock.setStaleLockTime(0)
        if not lock.tryLock(0):return 2
        w=Window(root,ui,smoke);w.show()
        if smoke:
            # Real Chromium/Qt window and bridge; generated tone, never real user media.
            # Substitute a tiny local model fixture ONLY for simulated download progress.
            fake=w.bridge.ai
            def fake_setup(name):
                d=fake.directory(name);d.mkdir(parents=True,exist_ok=True)
                fake.py.parent.mkdir(parents=True,exist_ok=True);fake.py.touch()
                w.bridge.emit('modelDownloadStage','Installing test runtime')
                w.bridge.emit('modelDownloadProgress',1800000000,4540000000);time.sleep(1)
                (d/'model.safetensors').write_bytes(b'ok')
                (d/'sinvox-ready.json').write_text(json.dumps({'files':{'model.safetensors':2}}))
                w.bridge.emit('modelDownloadProgress',4540000000,4540000000);time.sleep(.2)
            fake.setup=fake_setup
            path=root/'synthetic.wav';sr=48000
            wavfile.write(path,sr,(np.sin(2*np.pi*437*np.arange(sr)/sr)*3000).astype(np.int16))
            start=time.monotonic();stage=0
            def check():
                nonlocal stage
                query=[
                    "Boolean(typeof ready!=='undefined'&&ready)&&modelOfferDialog.open&&tracks.length===3",
                    "tracks[0].clips.length===1&&buffers.has(tracks[0].clips[0].id)&&!modelOfferDialog.open",
                    "modelDownloadDialog.open&&Number(modelDownloadBar.value)>0",
                    "!modelDownloadDialog.open&&!modelOfferDialog.open&&!modelRepair.disabled&&modelInfo.textContent.includes('локальная модель установлена')"
                ][stage]
                def got(v):
                    nonlocal stage
                    if v is True:
                        stage+=1
                        if stage==1:
                            w.page.runJavaScript("modelOfferDialog.close()");w.bridge.import_audio(path,0,0)
                        elif stage==2:w.page.runJavaScript("modelOfferDialog.showModal();acceptModelOffer()")
                        elif stage==4:
                            def finish():
                                shot=os.environ.get('SINVOX_SMOKE_SCREENSHOT')
                                if shot:w.grab().save(shot,'PNG')
                                print('WINDOWS UI SMOKE OK: shared editor, prompt, native import, actual progress event and model ready state',flush=True);app.exit(0)
                            QTimer.singleShot(1800,finish);return
                    if time.monotonic()-start>35:print(f'WINDOWS UI SMOKE FAILED at stage {stage}',file=sys.stderr);app.exit(3)
                    else:QTimer.singleShot(150,check)
                w.page.runJavaScript(query,got)
            QTimer.singleShot(300,check)
        code=app.exec();w.bridge.close();lock.unlock();return code
if __name__=='__main__':raise SystemExit(main())
