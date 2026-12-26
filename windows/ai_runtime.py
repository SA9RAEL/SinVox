import json, os, subprocess, sys, threading, time
from pathlib import Path
from core import uid
CREATE_NO_WINDOW=getattr(subprocess,'CREATE_NO_WINDOW',0)
AI_ROOT=Path(__file__).resolve().parent
def run_logged(args,log):
    with open(log,'ab') as f:
        p=subprocess.Popen([str(a) for a in args],stdin=subprocess.DEVNULL,stdout=f,stderr=f,creationflags=CREATE_NO_WINDOW)
        if p.wait()!=0:raise RuntimeError("AI runtime setup failed. See AI setup log in local data.")
class AI:
    def __init__(self,root,send):
        self.root=Path(root);self.send=send;self.venv=root/'ai-runtime'
        self.py=self.venv/('Scripts/python.exe' if os.name=='nt' else 'bin/python')
        self.lock=threading.Lock();self.worker=None
    def directory(self,name):return self.root/'models'/{'qwen':'qwen-torch','whisper':'whisper-base','stems':'roformer-torch'}[name]
    def ready(self,name):
        try:
            d=self.directory(name);m=json.loads((d/'sinvox-ready.json').read_text());files=m['files']
            return self.py.is_file() and (name!='whisper' or (self.venv/'installed-whisper-v2').exists()) and (name!='stems' or (self.venv/'installed-stems-v2').exists()) and bool(files) and all((d/n).is_file() and (d/n).stat().st_size==v for n,v in files.items())
        except (OSError,ValueError,KeyError):return False
    def progress(self,name):
        d=self.directory(name)
        try:
            files=json.loads((d/'sinvox-download.json').read_text());total=sum(files.values())
            done=sum(min((d/n).stat().st_size,s) for n,s in files.items() if (d/n).is_file())
            cache=d/'.cache/huggingface/download'
            if cache.is_dir():done+=sum(f.stat().st_size for f in cache.rglob('*.incomplete') if f.is_file())
            return min(done,total),total
        except (OSError,ValueError):return 0,4_540_000_000 if name=='qwen' else 1
    def setup(self,name):
        with self.lock:
            if self.ready(name):return
            self.root.mkdir(parents=True,exist_ok=True);log=self.root/'ai-setup.log'
            if name=='qwen':self.send('modelDownloadStage','Installing local PyTorch runtime…')
            if not self.py.is_file():run_logged([sys.executable,'-m','venv',self.venv],log)
            flag=self.venv/({'whisper':'installed-whisper-v2','stems':'installed-stems-v2','qwen':'installed-qwen'}[name])
            if not flag.exists():
                self.close();self.worker=None
                packages={'qwen':['qwen-tts==0.1.0'],'whisper':['faster-whisper==1.2.1','av>=18.1.1,<19'],'stems':['torch','einops>=0.8,<1','librosa>=0.10,<2','safetensors','scipy']}[name]
                run_logged([self.py,'-m','pip','install','--disable-pip-version-check','huggingface-hub>=0.30,<2',*packages],log);flag.touch()
            if name=='qwen':self.send('modelDownloadStage','Downloading model weights…')
            with log.open('ab') as f:
                p=subprocess.Popen([str(self.py),str(AI_ROOT/'ai_worker.py'),str(self.root),'setup',name],stdin=subprocess.DEVNULL,stdout=f,stderr=f,creationflags=CREATE_NO_WINDOW)
                while p.poll() is None:
                    if name=='qwen':self.send('modelDownloadProgress',*self.progress(name))
                    time.sleep(.4)
                if p.returncode or not self.ready(name):raise RuntimeError("Model download did not finish. Retry; see AI setup log.")
            if name=='qwen':self.send('modelDownloadProgress',*self.progress(name))
    def request(self,kind,**data):
        with self.lock:
            if not self.worker or self.worker.poll() is not None:
                self.worker=subprocess.Popen([str(self.py),'-u',str(AI_ROOT/'ai_worker.py'),str(self.root),'worker'],stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,encoding='utf8',creationflags=CREATE_NO_WINDOW)
            id=uid();progress=data.pop('progress',None);self.worker.stdin.write(json.dumps(dict(id=id,kind=kind,**data))+'\n');self.worker.stdin.flush()
            for line in self.worker.stdout:
                if not line.startswith('SINVOX\t'):continue
                msg=json.loads(line.split('\t',1)[1])
                if msg.get('progress') and progress:progress(*msg['progress'])
                if msg.get('id')==id:
                    if not msg['ok']:raise RuntimeError(msg.get('error','AI error'))
                    return msg
            raise RuntimeError("Local AI process stopped")
    def close(self):
        if self.worker and self.worker.poll() is None:
            self.worker.terminate()
            try:self.worker.wait(timeout=5)
            except subprocess.TimeoutExpired:self.worker.kill();self.worker.wait()
