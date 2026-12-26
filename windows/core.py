"""Platform-neutral Windows audio/project engine. All assets remain local."""
from __future__ import annotations
import json, math, os, re, shutil, subprocess, tempfile, uuid, queue, threading
from pathlib import Path
from fractions import Fraction
import numpy as np
from scipy import signal, ndimage
from scipy.io import wavfile

RATES={24000,44100,48000,88200,96000}
BITRATES={64,96,112,128,160,192,224,256,320}
MAX_FRAMES=96_000*60*30 # bound RAM use in preview/one export
def uid(): return str(uuid.uuid4()).upper()
def dumps(x): return json.dumps(x,ensure_ascii=False,separators=(',',':'),allow_nan=False)
def number(x,lo,hi):
    n=float(x)
    if not math.isfinite(n) or not lo<=n<=hi: raise ValueError("Invalid number in project")
    return n
def ident(x):
    if x in ('demo','sample'): return x
    return str(uuid.UUID(x)).upper()
def atomic_text(path,text):
    path=Path(path);path.parent.mkdir(parents=True,exist_ok=True)
    temp=path.with_name('.'+path.name+'-'+uid())
    try:
        temp.write_text(text,encoding='utf8');os.replace(temp,path)
    finally: temp.unlink(missing_ok=True)
def valid_file(p):
    p=Path(p)
    if not p.is_file() or p.is_symlink() or getattr(p,'is_junction',lambda:False)():raise ValueError("Missing file or unsafe link")
    return p
def normalize(a):
    a=np.asarray(a)
    if a.dtype.kind=='u': a=(a.astype(np.float32)-128)/128
    elif a.dtype.kind=='i':a=a.astype(np.float32)/max(abs(np.iinfo(a.dtype).min),np.iinfo(a.dtype).max)
    else:a=a.astype(np.float32)
    if not np.isfinite(a).all():raise ValueError("Non-finite audio")
    return a[:,None] if a.ndim==1 else a[:,:2]
def wave_read(path,mmap=True):
    try: sr,a=wavfile.read(valid_file(path),mmap=mmap)
    except ValueError: sr,a=wavfile.read(valid_file(path),mmap=False)
    if not 8000<=sr<=192000 or not len(a) or len(a)>sr*3600:raise ValueError("Audio must be shorter than one hour")
    return sr,a
def waveform(path,start=0,end=None,bins=None):
    sr,a=wave_read(path);n=len(a);duration=n/sr
    first=max(0,min(n-1,int(number(start,0,duration+1)*sr)))
    last=max(first+1,min(n,int((duration if end is None else number(end,0,duration+1))*sr)))
    frames=last-first;k=min(frames,max(16,min(16384,int(bins or (16384 if duration>1800 else 8192 if duration>300 else 4096)))))
    ch=1 if a.ndim==1 else min(2,a.shape[1]);peaks=np.zeros((k,ch),np.float32)
    for pos in range(first,last,65536):
        v=normalize(a[pos:min(last,pos+65536)])
        idx=np.minimum(k-1,(np.arange(pos,min(last,pos+65536))-first)*k//frames)
        np.maximum.at(peaks,idx,np.abs(v))
    return dict(duration=duration,sampleRate=sr,numberOfChannels=ch,start=first/sr,end=last/sr,peaks=peaks.T.tolist())
def ffmpeg_path(name='ffmpeg'):
    override=os.environ.get('SINVOX_'+name.upper())
    result=override or shutil.which(name)
    if not result:raise RuntimeError(f"{name} not installed. See windows/README.md.")
    return result
def run(argv,cancel=None):
    with tempfile.TemporaryFile() as out,tempfile.TemporaryFile() as err:
        p=subprocess.Popen([str(x) for x in argv],stdin=subprocess.DEVNULL,stdout=out,stderr=err,
                           creationflags=getattr(subprocess,'CREATE_NO_WINDOW',0))
        try:
            while p.poll() is None:
                if cancel and cancel():p.terminate();p.wait(timeout=5);raise InterruptedError("Cancelled")
                try:p.wait(timeout=.15)
                except subprocess.TimeoutExpired:pass
            out.seek(0);err.seek(0)
            if p.returncode:raise RuntimeError(err.read(8192).decode('utf8','replace') or f"Process failed: {p.returncode}")
            return out.read()
        finally:
            if p.poll() is None:p.kill();p.wait()
def probe_video(path):
    data=json.loads(run([ffmpeg_path('ffprobe'),'-v','error','-show_streams','-show_format','-of','json',valid_file(path)]))
    st=next((x for x in data.get('streams',[]) if x.get('codec_type')=='video'),None)
    if not st:raise ValueError("File has no video")
    duration=number(data.get('format',{}).get('duration',st.get('duration',0)),.01,28800)
    return duration,st.get('codec_name','')
def ffmpeg_progress(argv,duration,progress,cancel):
    """Read actual encoded timestamps. No fabricated percentage; cancel the child safely."""
    messages=queue.Queue()
    with tempfile.TemporaryFile() as err:
        p=subprocess.Popen([str(x) for x in argv],stdin=subprocess.DEVNULL,stdout=subprocess.PIPE,stderr=err,text=True,encoding='utf8',errors='replace',
                           creationflags=getattr(subprocess,'CREATE_NO_WINDOW',0))
        def read():
            try:
                for line in p.stdout:messages.put(line.strip())
            finally:messages.put(None)
        threading.Thread(target=read,daemon=True).start()
        try:
            while True:
                if cancel():p.terminate();p.wait(timeout=5);raise InterruptedError("Cancelled")
                try:line=messages.get(timeout=.15)
                except queue.Empty:continue
                if line is None:break
                if line.startswith('out_time_us='):
                    try:progress(min(.99,max(0,int(line.split('=')[1])/1e6/duration)))
                    except ValueError:pass
            if p.wait():err.seek(0);raise RuntimeError(err.read(8192).decode('utf8','replace'))
            progress(1)
        finally:
            if p.poll() is None:p.kill();p.wait()
def mux_video(source,pcm,target,end,cancel=lambda:False,progress=lambda _:None):
    _,codec=probe_video(source)
    flags=[ffmpeg_path(),'-v','error','-nostats','-progress','pipe:1','-y','-i',source,'-i',pcm,'-map','0:v:0','-map','1:a:0','-c:a','aac','-b:a','256k','-t',str(end),'-movflags','+faststart']
    if codec in ('h264','hevc'):
        try:ffmpeg_progress(flags+['-c:v','copy',target],end,progress,cancel);return True
        except InterruptedError:raise
        except RuntimeError:pass
    # Prefer a real hardware encoding attempt only when a compatible encoder is available.
    # Availability in -encoders is not evidence of working GPU hardware; a failed
    # initialization is handled by a safe CPU fallback.
    try:encoders=run([ffmpeg_path(),'-hide_banner','-encoders'],cancel).decode('utf8','replace')
    except RuntimeError:encoders=''
    candidates=[('h264_nvenc',['-preset','p5','-cq','19','-b:v','0']),('h264_qsv',['-global_quality','20']),('h264_amf',['-quality','quality','-rc','cqp','-qp_i','20','-qp_p','20'])]
    for encoder,opt in candidates:
        if encoder not in encoders:continue
        try:ffmpeg_progress(flags+['-c:v',encoder,*opt,target],end,progress,cancel);return False
        except InterruptedError:raise
        except RuntimeError:continue
    ffmpeg_progress(flags+['-c:v','libx264','-preset','medium','-crf','18',target],end,progress,cancel)
    return False
def db(x):return 20*math.log10(max(1e-7,float(x)))
def gain(x):return 10**(float(x)/20)
def resample(a,source,target):
    if source==target:return a
    r=Fraction(target,source).limit_denominator(4096);return signal.resample_poly(a,r.numerator,r.denominator,axis=0).astype(np.float32)
def clip_audio(src,clip,rate,sr,position,length):
    src_sr,a=wave_read(src);start=number(clip['start'],0,3600);dur=number(clip['length'],.000001,3600)
    at=number(clip['at'],0,28800);rate=number(rate,.5,2);end=at+dur/rate
    begin=max(position,at);finish=min(position+length/sr,end)
    if begin>=finish:return None
    left=max(0,round((begin-position)*sr));count=min(length-left,round((finish-begin)*sr))
    if count<=0:return None
    # Resample the bounded relevant slice, including speed and source offset.
    source_start=(start+(begin-at)*rate)*src_sr
    source_end=source_start+count*rate*src_sr/sr
    lo=max(0,int(source_start));hi=min(len(a),math.ceil(source_end)+2)
    if hi<=lo:return None
    samples=normalize(a[lo:hi]);data=resample(samples, max(1,round(src_sr*rate)), sr)
    data=data[:count]
    if not len(data):return None
    if data.shape[1]==1:data=np.repeat(data,2,axis=1)
    elapsed=(begin-at)*rate+np.arange(len(data))*rate/sr
    fi=number(clip.get('fadeIn',0),0,dur);fo=number(clip.get('fadeOut',0),0,dur)
    f=np.ones(len(data),np.float32)
    if fi:f=np.minimum(f,np.clip(elapsed/fi,0,1))
    if fo:f=np.minimum(f,np.clip((dur-elapsed)/fo,0,1))
    data*=f[:,None]*gain(number(clip.get('gainDb',0),-36,6))
    return left,data
def biquad(kind,hz,q,g,rate):
    hz=min(rate*.45,max(30,hz));w=2*np.pi*hz/rate;cs=np.cos(w);sn=np.sin(w);A=10**(g/40)
    if kind==1:
        alpha=sn/(2*q);b=[1+alpha*A,-2*cs,1-alpha*A];a=[1+alpha/A,-2*cs,1-alpha/A]
    else:
        beta=2*np.sqrt(A)*sn/np.sqrt(2)
        if kind==0:
            b=[A*((A+1)-(A-1)*cs+beta),2*A*((A-1)-(A+1)*cs),A*((A+1)-(A-1)*cs-beta)]
            a=[(A+1)+(A-1)*cs+beta,-2*((A-1)+(A+1)*cs),(A+1)+(A-1)*cs-beta]
        else:
            b=[A*((A+1)+(A-1)*cs+beta),-2*A*((A-1)+(A+1)*cs),A*((A+1)+(A-1)*cs-beta)]
            a=[(A+1)-(A-1)*cs+beta,2*((A-1)-(A+1)*cs),(A+1)-(A-1)*cs-beta]
    return np.array(b)/a[0],np.array(a)/a[0]
def envelope(x,sr,time=.02):
    return ndimage.uniform_filter1d(np.max(np.abs(x),axis=1),size=max(1,int(sr*time)),mode='nearest')
def effects(x,fx,eq,sr,side=None):
    fx=fx or {};eq=eq or [0,0,0]
    if fx.get('plugin'):raise ValueError("Audio Units are Apple-only. Remove the plugin or export a rendered stem on macOS.")
    for i,(g,f) in enumerate(zip(eq,fx.get('frequency',[180,1200,6500]))):
        if g:
            q=1/(2*np.sinh(np.log(2)*number(fx.get('bandwidth',1),.25,4)/2))
            b,a=biquad(i,number(f,30,16000),q,number(g,-12,12),sr);x=signal.lfilter(b,a,x,axis=0).astype(np.float32)
    if fx.get('noiseGate'):
        threshold=gain(number(fx.get('gateThreshold',-48),-80,-10));ratio=number(fx.get('gateRatio',3),1,12)
        x*=np.minimum(1,(np.maximum(envelope(x,sr),1e-8)/threshold)**(ratio-1))[:,None]
    if fx.get('deesser'):
        freq=number(fx.get('deessFrequency',6000),3000,10000)
        sos=signal.butter(2,[min(freq*.75,sr*.39),min(freq*1.3,sr*.47)],btype='bandpass',fs=sr,output='sos')
        band=signal.sosfilt(sos,x,axis=0);lev=envelope(band,sr)
        x-=band*(1-np.minimum(1,gain(number(fx.get('deessThreshold',-28),-60,-6))/np.maximum(lev,1e-7)))[:,None]
    if fx.get('compressor'):
        threshold=number(fx.get('threshold',-20),-40,0);ratio=1+(40-number(fx.get('headroom',5),.1,40))/5
        lev=20*np.log10(np.maximum(envelope(x,sr,number(fx.get('attack',.01),.0001,.2)+.015),1e-7))
        attenuation=-(np.maximum(0,lev-threshold))*(1-1/ratio)
        points=np.arange(len(x));step=max(1,int(sr*.005))
        values=attenuation[::step];release=number(fx.get('release',.15),.01,3)
        for i in range(1,len(values)):values[i]=min(values[i],values[i-1]+48*step/(sr*release))
        x*=np.power(10,np.interp(points,points[::step],values)/20)[:,None]
    if fx.get('duck') and side is not None:
        level=gain(number(fx.get('duckThreshold',-42),-65,-15));amount=gain(number(fx.get('duckDb',-12),-30,0))
        x*= (1-(1-amount)*np.clip(side/level,0,1))[:,None]
    if fx.get('delay'):
        delay=max(1,round(number(fx.get('delayTime',.25),.01,2)*sr));feedback=number(fx.get('delayFeedback',25),0,85)/100;wet=number(fx.get('delayMix',15),0,100)/100
        original=x.copy();x*=1-wet
        for k in range(1,min(128,len(x)//delay+1)):
            amount=wet*feedback**(k-1)
            if amount<1e-4:break
            x[k*delay:]+=original[:-k*delay]*amount
    if fx.get('reverb'):
        wet=number(fx.get('reverbMix',15),0,100)/100
        rng=np.random.default_rng(12345);n=round(sr*1.3);ir=(rng.standard_normal((n,2))*(1-np.arange(n)[:,None]/n)**3).astype(np.float32)
        ir/=max(1,np.sqrt(np.sum(ir**2,axis=0)).max())
        x=(1-wet)*x+wet*signal.fftconvolve(x,ir,mode='full',axes=0)[:len(x)]
    if fx.get('limiter'):
        x*=gain(number(fx.get('limiterGain',0),-12,12));x=np.clip(x,-gain(-1),gain(-1))
    return np.asarray(x,np.float32)
def mix(plan,end,sr,resolve,progress=lambda x:None,cancel=lambda:False,track_results=False):
    sr=int(sr);position=number(plan['position'],0,28800);end=number(end,position+.000001,28800)
    if sr not in RATES:raise ValueError("Unsupported sample rate")
    frames=max(1,round((end-position)*sr))
    if frames>min(MAX_FRAMES,sr*1800):raise ValueError("Export at most 30 minutes in one pass; use a custom range.")
    tracks=plan['tracks']
    if not 1<=len(tracks)<=64:raise ValueError("Invalid track count")
    out=np.zeros((frames,2),np.float32);side=None;peaks=[];spectra=[]
    for i,t in enumerate(tracks):
        if cancel():raise InterruptedError("Cancelled")
        tr=np.zeros_like(out);cliplist=t['clips']
        if len(cliplist)>1024:raise ValueError("Too many clips")
        g=number(t['gain'],0,2)
        if g:
            for clip in cliplist:
                if cancel():raise InterruptedError("Cancelled")
                piece=clip_audio(resolve(clip['id']),clip,t['rate'],sr,position,frames)
                if piece:
                    at,data=piece;tr[at:at+len(data)]+=data
            tr=effects(tr,t.get('fx'),t.get('eq'),sr,side)*g
            if i==0:side=envelope(tr,sr,.08)
            out+=tr
        peaks.append(db(np.max(np.abs(tr))))
        if track_results:
            step=max(1,sr//10);blocks=(frames+step-1)//step
            meter=np.zeros((blocks,2),dtype=np.float32)
            for j in range(blocks):meter[j]=np.max(np.abs(tr[j*step:min(frames,(j+1)*step)]),axis=0)
            spectra.append(meter)
        progress((i+1)/len(tracks))
    return out,peaks,spectra
def loudness_blocks(samples,sr):
    # Same BS.1770 K-filter parameters as the original SinVox native meter.
    k=np.tan(np.pi*1681.974450955533/sr);q=.7071752369554196
    vh=10**(3.999843853973347/20);vb=vh**.4996667741545416;d=1+k/q+k*k
    b=np.array([(vh+vb*k/q+k*k)/d,2*(k*k-vh)/d,(vh-vb*k/q+k*k)/d])
    a=np.array([1,2*(k*k-1)/d,(1-k/q+k*k)/d])
    h=np.tan(np.pi*38.13547087602444/sr);hq=.5003270373238773;hd=1+h/hq+h*h
    r=np.array([1,2*(h*h-1)/hd,(1-h/hq+h*h)/hd])
    x=np.asarray(samples);x=x[:,None] if x.ndim==1 else x
    step=max(1,round(sr*.1));z1=np.zeros((2,x.shape[1]));z2=z1.copy();energies=[]
    for pos in range(0,len(x)-step+1,step):
        y,z1=signal.lfilter(b,a,x[pos:pos+step],axis=0,zi=z1)
        y,z2=signal.lfilter([1,-2,1],r,y,axis=0,zi=z2)
        energies.append(np.mean(np.sum(y*y,axis=1)))
    return np.convolve(energies,np.ones(4)/4,mode='valid') if len(energies)>=4 else np.array([])
def integrated_lufs(blocks):
    z=np.asarray(blocks);z=z[z>=10**((-70+.691)/10)]
    if not len(z):return -100.
    z=z[z>=np.mean(z)/10]
    return float(-.691+10*np.log10(np.mean(z))) if len(z) else -100.
def write_wav(path,sr,a,bits=16,channels=2):
    if bits not in (16,24,32) or channels not in (1,2):raise ValueError("Invalid export format")
    x=a.mean(axis=1) if channels==1 else a
    if bits==16:wavfile.write(path,sr,np.round(np.clip(x,-1,1)*32767).astype(np.int16))
    elif bits==32:wavfile.write(path,sr,x.astype(np.float32))
    else:
        import wave
        a24=np.round(np.clip(x,-1,1)*8388607).astype(np.int32).reshape(-1)
        values=np.column_stack((a24&255,(a24>>8)&255,(a24>>16)&255)).astype(np.uint8)
        with wave.open(str(path),'wb') as w:w.setnchannels(channels);w.setsampwidth(3);w.setframerate(sr);w.writeframes(values.tobytes())
def validate_project(project):
    if not isinstance(project,dict) or not isinstance(project.get('name'),str) or not 1<=len(project['name'])<=512:raise ValueError("Invalid project name")
    if not isinstance(project.get('text'),str) or len(project['text'])>1_000_000:raise ValueError("Invalid script")
    number(project.get('span',5),.25,28800);number(project.get('view',0),0,28800)
    if str(project.get('speed','1')) not in ('.8','0.8','1','1.2'):raise ValueError("Unsupported speed")
    if project.get('loop') and project['loop'].get('range') is not None:
        a,b=project['loop']['range'];number(a,0,28800);number(b,a+.000001,28800)
    tracks=project['tracks']
    if not 1<=len(tracks)<=64:raise ValueError("Invalid tracks")
    for t in tracks:
        if not isinstance(t.get('name',''),str) or len(t.get('name',''))>90:raise ValueError("Invalid track name")
        number(t.get('vol',.8),0,2)
        if len(t.get('eq',[0,0,0]))!=3 or len(t.get('flags',[False,False]))!=2:raise ValueError("Invalid track controls")
        for v in t.get('eq',[0,0,0]):number(v,-12,12)
        if len(t['clips'])>1024:raise ValueError("Too many clips")
        for c in t['clips']:
            ident(c['id']);number(c['at'],0,28800);number(c['in'],0,3600);duration=number(c['len'],.000001,3600)
            number(c.get('fadeIn',0),0,duration);number(c.get('fadeOut',0),0,duration);number(c.get('gainDb',0),-36,6)
            if not isinstance(c.get('name'),str) or len(c['name'])>1024:raise ValueError("Invalid clip name")
    if project.get('video'):
        v=project['video'];ident(v['id']);number(v['duration'],.001,28800)
        if v['ext'] not in ('mov','mp4'):raise ValueError("Invalid video")
    if len(project.get('subtitles') or [])>10000 or len(project.get('markers') or [])>1000:raise ValueError("Project contains too many annotations")
class Library:
    def __init__(self,root):
        self.root=Path(root);self.media=self.root/'Library';self.media.mkdir(parents=True,exist_ok=True)
        self.output=self.root/'output';self.output.mkdir(exist_ok=True);self.state=self.media/'studio.json'
    def ref(self,id):return self.media/(ident(id)+'.wav')
    def store(self,source):
        source=valid_file(source);id=uid();p=self.ref(id);temp=p.with_suffix('.part.wav')
        try:
            if source.suffix.lower()=='.wav':
                wave_read(source);shutil.copyfile(source,temp)
            else:run([ffmpeg_path(),'-v','error','-y','-i',source,'-vn','-ac','2','-c:a','pcm_s16le',temp])
            wave_read(temp);os.replace(temp,p);return id
        finally:temp.unlink(missing_ok=True)
    def video(self,item):
        if item['ext'].lower() not in ('mp4','mov'):raise ValueError("Invalid video type")
        return self.media/(ident(item['id'])+'.'+item['ext'].lower())
    def save_project(self,project,voice,target,overwrite=False):
        validate_project(project)
        target=Path(target);stage=target.with_name('.sinvox-'+uid()+'.sinvox')
        if target.suffix.lower()!='.sinvox':raise ValueError("Choose a .sinvox project folder")
        if target.exists():
            if not overwrite or target.is_symlink() or getattr(target,'is_junction',lambda:False)():raise ValueError("Choose a new or confirmed .sinvox project")
            old=json.loads(valid_file(target/'Project.json').read_text(encoding='utf8'))
            if old.get('version')!=1:raise ValueError("Existing folder is not a recognized SinVox project")
        stage.mkdir();(stage/'Media').mkdir()
        try:
            for id in {c['id'] for t in project['tracks'] for c in t['clips']}:
                shutil.copyfile(valid_file(self.ref(id)),stage/'Media'/(ident(id)+'.wav'))
            if project.get('video'):
                p=valid_file(self.video(project['video']));shutil.copyfile(p,stage/'Media'/p.name)
            atomic_text(stage/'Project.json',dumps(dict(version=1,project=project,voiceID=voice or None)))
            if target.exists():
                backup=target.with_name('.sinvox-previous-'+uid())
                os.replace(target,backup)
                try:os.replace(stage,target)
                except Exception:os.replace(backup,target);raise
                shutil.rmtree(backup)
            else:os.replace(stage,target)
        finally:
            if stage.exists():shutil.rmtree(stage)
    def open_project(self,source):
        source=Path(source)
        if source.suffix.lower()!='.sinvox' or source.is_symlink() or (source/'Media').is_symlink() or getattr(source,'is_junction',lambda:False)() or getattr(source/'Media','is_junction',lambda:False)():raise ValueError("Select a .sinvox folder")
        manifest=valid_file(source/'Project.json')
        if manifest.stat().st_size>16*1024*1024:raise ValueError("Project too large")
        doc=json.loads(manifest.read_text(encoding='utf8'));p=doc['project'];tracks=p['tracks']
        if doc['version']!=1:raise ValueError("Unsupported project")
        validate_project(p)
        ids={c['id'] for t in tracks for c in t['clips']};mapping={};created=[]
        try:
            for id in ids:
                new=self.store(valid_file(source/'Media'/(ident(id)+'.wav')));mapping[id]=new;created.append(self.ref(new))
            for t in tracks:
                for c in t['clips']:c['id']=mapping[c['id']]
            if p.get('video'):
                old=p['video'];src=valid_file(source/'Media'/self.video(old).name);new=dict(old,id=uid());dst=self.video(new)
                shutil.copyfile(src,dst);created.append(dst);p['video']=new
            return p,doc.get('voiceID') or ''
        except Exception:
            for v in created:v.unlink(missing_ok=True)
            raise
