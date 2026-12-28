"""MIT SinVox host: independently distributed, pinned local ASR component.
No GPL source, executable, or model weights are included in this module.
"""
from pathlib import Path
import array, wave, gzip, hashlib, json, math, os, platform, shutil, ssl, subprocess, sys, tempfile, urllib.request, zipfile

REVISION="39021c5372df3d311c9968583c60331e03ab097b"
RELEASE="https://github.com/SA9RAEL/SinVox-TinyASR-Provider/releases/download/v0.1.0/"
ARCHIVES={
    ("Darwin","arm64"):("tinyasr-provider-macos-arm64.zip","730d702a95bc246383ea4375b31108d3947726b67f7e83be02388c5d62975762"),
}
MODEL_BASE=f"https://raw.githubusercontent.com/dkaraush/tinyasr/{REVISION}/models/"
MODELS={
 "en-ru-uk.tzf":(38257705,"78ab8bfdf294829dcc804ec9403283bb9ce4e69483ea59812c49ea5934b7ee69"),
 "vi.tzf":(41179177,"6c4f2ad58ad6444bae8c636c98d0ed6ef8305f266bac5769d948dcb366ade31f"),
 "silero_vad.onnx":(2204103,"f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31")
}
MEMBERS={"tinyasr-worker","provider.py","SOURCE.zip","LICENSE","SILERO-LICENSE","NOTICE.txt"}
def sha(p):
    with Path(p).open("rb") as f:return hashlib.file_digest(f,"sha256").hexdigest()
def component_dir(root):return Path(root)/"models"/"tinyasr-managed"/REVISION
def available_platform():return (platform.system(),platform.machine().lower()) in ARCHIVES
def valid_model(path,n,digest):return path.is_file() and not path.is_symlink() and path.stat().st_size==n and sha(path)==digest
def valid(p):
    try:
        if not available_platform():return False
        if p.is_symlink() or not p.is_dir():return False
        archive=p/"provider.zip"
        if archive.is_symlink() or sha(archive)!=ARCHIVES[(platform.system(),platform.machine().lower())][1]:return False
        with zipfile.ZipFile(archive) as z:
            if set(z.namelist())!=MEMBERS or len(z.infolist())!=len(MEMBERS):return False
            for name in MEMBERS:
                f=p/name
                if not f.is_file() or f.is_symlink() or f.stat().st_size!=z.getinfo(name).file_size:return False
                if sha(f)!=hashlib.sha256(z.read(name)).hexdigest():return False
        return os.access(p/"tinyasr-worker",os.X_OK) and all(valid_model(p/"models"/name,*expected) for name,expected in MODELS.items())
    except (OSError,ValueError,KeyError,zipfile.BadZipFile):return False
def download(url,dest,cap):
    if not url.startswith("https://"):raise ValueError("HTTPS required")
    if platform.system()=="Darwin":
        subprocess.run(["/usr/bin/curl","--fail","--silent","--show-error","--location","--proto","=https","--proto-redir","=https","--connect-timeout","15","--max-time","180","--max-filesize",str(cap),"--output",str(dest),url],check=True,stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
        if Path(dest).stat().st_size>cap:raise ValueError("Component download too large")
        return
    try:
        import certifi
        context=ssl.create_default_context(cafile=certifi.where())
    except ImportError:
        context=ssl.create_default_context()
    req=urllib.request.Request(url,headers={"User-Agent":"SinVox-Local-ASR/0.9.18"})
    with urllib.request.urlopen(req,context=context,timeout=25) as src,Path(dest).open("xb") as out:
        if not src.geturl().startswith("https://"):raise ValueError("Unsafe redirect")
        total=0
        while chunk:=src.read(1024*1024):
            total+=len(chunk)
            if total>cap:raise ValueError("Component download too large")
            out.write(chunk)
def unpack_models(out,model_source=None):
    models=out/"models";models.mkdir()
    for name,(n,digest) in MODELS.items():
        dest=models/name
        if model_source is not None:
            shutil.copyfile(Path(model_source)/name,dest)
        else:
            compressed=out/(name+".gz")
            download(MODEL_BASE+name+".gz",compressed,n+5*1024*1024)
            with gzip.open(compressed,"rb") as src,dest.open("xb") as file:
                total=0
                while chunk:=src.read(1024*1024):
                    total+=len(chunk)
                    if total>n:raise ValueError("Model exceeds expected size")
                    file.write(chunk)
            compressed.unlink()
        if not valid_model(dest,n,digest):raise ValueError("Model failed integrity check")
def install(root,*,archive_override=None,model_source=None):
    """Install one known component. Offline inputs are test/deployment-only, never GUI-controlled."""
    key=(platform.system(),platform.machine().lower())
    if key not in ARCHIVES:return None
    dest=component_dir(root)
    if valid(dest):return dest
    parent=dest.parent
    parent.mkdir(parents=True,exist_ok=True)
    if dest.is_symlink() or parent.is_symlink():raise ValueError("Unsafe component path")
    with tempfile.TemporaryDirectory(prefix=".tinyasr-stage-",dir=parent) as staging:
        stage=Path(staging);archive=stage/"provider.zip"
        name,digest=ARCHIVES[key]
        if archive_override is not None:shutil.copyfile(archive_override,archive)
        else:download(RELEASE+name,archive,8*1024*1024)
        if sha(archive)!=digest:raise ValueError("Provider failed integrity check")
        with zipfile.ZipFile(archive) as z:
            if set(z.namelist())!=MEMBERS or len(z.infolist())!=len(MEMBERS):raise ValueError("Unexpected component contents")
            for item in z.infolist():
                if item.file_size>8*1024*1024:raise ValueError("Oversized component member")
                (stage/item.filename).write_bytes(z.read(item))
        (stage/"tinyasr-worker").chmod(0o700)
        unpack_models(stage,model_source)
        if not valid(stage):raise ValueError("Verification failed")
        if valid(dest):return dest
        if dest.exists():
            dest.rename(parent/(".invalid-"+os.urandom(8).hex()))
        stage.rename(dest)
    return dest
def transcribe(root,source,language,mode=None,executable=None):
    """Only pinned managed component; old executable preference is intentionally ignored."""
    if mode!="external" or language not in ("ru","en","vi"):return None
    try:
        component=install(root)
        if component is None:return None
        with tempfile.TemporaryDirectory(prefix="sinvox-asr-") as td:
            directory=Path(td);output=directory/"result.json";wav=directory/"mono.wav";raw=directory/"mono.f32"
            # macOS system AudioConverter: no third-party ffmpeg or private path needed.
            if platform.system()!="Darwin":return None
            subprocess.run(["/usr/bin/afconvert","-f","WAVE","-d","LEI16@16000","-c","1",str(Path(source).resolve(strict=True)),str(wav)],check=True,timeout=600,stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
            with wave.open(str(wav),"rb") as src,raw.open("xb") as dst:
                if (src.getnchannels(),src.getsampwidth(),src.getframerate())!=(1,2,16000):return None
                while chunk:=src.readframes(16000):
                    pcm=array.array("h");pcm.frombytes(chunk)
                    if sys.byteorder!="little":pcm.byteswap()
                    floats=array.array("f",(v/32768.0 for v in pcm))
                    if sys.byteorder!="little":floats.byteswap()
                    dst.write(floats.tobytes())
            subprocess.run([sys.executable,str(component/"provider.py"),"--pcm",str(raw),"--language",language,"--output",str(output)],check=True,timeout=600,stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,creationflags=getattr(subprocess,"CREATE_NO_WINDOW",0))
            if output.stat().st_size>32*1024*1024:return None
            result=json.loads(output.read_text(encoding="utf-8"))
        if result.get("language")!=language:return None
        cues=[];previous=0.
        for item in result["cues"]:
            a,b,t=item["start"],item["end"],item["text"]
            if type(a) not in (int,float) or type(b) not in (int,float) or not math.isfinite(a) or not math.isfinite(b) or a<previous or b<=a or not isinstance(t,str) or not t.strip():return None
            cues.append(dict(start=a,end=b,text=t.strip()));previous=b
        return cues or None
    except (OSError,ValueError,KeyError,TypeError,AttributeError,RuntimeError,ImportError,subprocess.SubprocessError,zipfile.BadZipFile):return None
