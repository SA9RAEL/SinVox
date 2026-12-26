#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
workspace=$(mktemp -d /private/tmp/sinvox-full-qa.XXXXXX)
echo "Isolated QA folder: $workspace"
swift_sources=(RenderWorker.swift LivePlayback.swift ProjectPackage.swift StudioEffects.swift LoudnessMeter.swift AudioUnits.swift VideoPreview.swift RuntimePaths.swift Waveform.swift)
.venv/bin/python test-ai.py
.venv/bin/python test-voice-polish.py
.venv/bin/python test-encode-mp3.py
.venv/bin/python test-render-worker.py
.venv/bin/python test-cleanup.py
swiftc -module-cache-path /private/tmp/sinvox-module Waveform.swift test-waveform.swift -o "$workspace/waveform"
"$workspace/waveform"
swiftc -module-cache-path /private/tmp/sinvox-module "${swift_sources[@]}" test-studio-dsp.swift -o "$workspace/dsp" 2>"$workspace/dsp-build.log"
"$workspace/dsp"
swiftc -module-cache-path /private/tmp/sinvox-module "${swift_sources[@]}" test-native-export.swift -o "$workspace/native-export" 2>"$workspace/export-build.log"
swiftc -module-cache-path /private/tmp/sinvox-module "${swift_sources[@]}" test-export-quality.swift -o "$workspace/export-quality" 2>"$workspace/quality-build.log"
"$workspace/export-quality"
"$workspace/native-export"
swiftc -module-cache-path /private/tmp/sinvox-module "${swift_sources[@]}" test-au.swift -o "$workspace/au" 2>"$workspace/au-build.log"
"$workspace/au"
swiftc -module-cache-path /private/tmp/sinvox-module "${swift_sources[@]}" test-video.swift -o "$workspace/video" 2>"$workspace/video-build.log"
"$workspace/video" "$workspace/video-fixture"
swiftc -module-cache-path /private/tmp/sinvox-module "${swift_sources[@]}" test-spectrum.swift -o "$workspace/spectrum" 2>"$workspace/spectrum-build.log"
"$workspace/spectrum"
python3 - "$workspace" <<'PY'
import sys
from pathlib import Path
root=Path(sys.argv[1])
s=Path("main.swift").read_text().replace("app.setActivationPolicy(.regular)","app.setActivationPolicy(.accessory)").replace("window.makeKeyAndOrderFront(nil)","window.orderBack(nil)").replace("app.activate(ignoringOtherApps:true)","")
s=s.replace('    switch a[0] {','''    switch a[0] {
    case "testVoice": add(root.appendingPathComponent("test.wav"))
    case "testVideo":
      importVideoFile(root.appendingPathComponent("fixture.mp4"),token:a[1])
    case "testProbeVideo":
      let t=video.view.player.map{CMTimeGetSeconds($0.currentTime())} ?? -1
      web.evaluateJavaScript("window.fixtureVideoTime="+String(t.isFinite ? t:-1))
    case "testResize":
      if let w=Double(a[1]),let h=Double(a[2]) {window.setContentSize(NSSize(width:w,height:h))}
    case "testSnapshot":
      let name=["large","small","light","dark"].contains(a[1]) ? a[1]:"test"
      let config=WKSnapshotConfiguration();config.rect=web.bounds
      web.takeSnapshot(with:config){image,error in
        if let image=image,let tiff=image.tiffRepresentation,let bitmap=NSBitmapImageRep(data:tiff),let png=bitmap.representation(using:.png,properties:[:]){
          try? png.write(to:root.appendingPathComponent(name+".png"))
          web.evaluateJavaScript("window.snapshotReady=true")
        }else{print("Snapshot error");exit(1)}
      }
    case "testOK": print(a[1]);exit(a[1].hasPrefix("ERROR") ? 1 : 0)''',1)
s=s.replace('let bridge=Bridge()','let bridge=Bridge()\nbridge.consentedProfiles.insert("demo")')
s=s.replace("app.run()","")+Path("routing-test.swift").read_text()+"\napp.run()\n"
(root/"main.swift").write_text(s)
PY
swiftc -module-cache-path /private/tmp/sinvox-module "$workspace/main.swift" Devices.swift "${swift_sources[@]}" -o "$workspace/SinVox-fixture" 2>"$workspace/app-build.log"
for fixture in test-studio.js test-editing.js test-fx-ui.js test-ai-ui.js test-video-ui.js test-polish.js test-interface.js test-mic-font-stems.js test-toolbar-spectrum.js test-onboarding.js; do
 tmp="$workspace/${fixture%.js}";mkdir "$tmp"
 mkdir -p "$tmp/SinVox.app/Contents/MacOS" "$tmp/SinVox.app/Contents/Resources"
 cp SinVox.app/Contents/Info.plist "$tmp/SinVox.app/Contents/"
 cp logo.png "$tmp/SinVox.app/Contents/Resources/"
 res="$tmp/SinVox.app/Contents/Resources";cp index.html studio.js "$res/";cat "$fixture" >> "$res/studio.js"
 cp "$workspace/SinVox-fixture" "$tmp/SinVox.app/Contents/MacOS/SinVox"
 ln -s "$PWD/.venv" "$tmp/.venv";cp cleanup_audio.py "$tmp/";cp "$workspace/video-fixture/fixture.mp4" "$tmp/fixture.mp4"
 python3 - "$tmp" "$fixture" <<'PY'
import sys,wave,json
from pathlib import Path
root=Path(sys.argv[1])
if sys.argv[2]=="test-onboarding.js":
    (root/"download_qwen_large.py").write_text(
        "import time,pathlib\nroot=pathlib.Path.cwd()/\"models/qwen-1.7b-4bit\"\ncache=root/\".cache/huggingface/download\";cache.mkdir(parents=True)\nwith (cache/\"weights.incomplete\").open(\"wb\") as f:f.truncate(160000000)\ntime.sleep(1.2)\n(cache/\"weights.incomplete\").unlink()\n(root/\"speech_tokenizer\").mkdir()\nfor name in [\"model.safetensors\",\"speech_tokenizer/model.safetensors\",\"config.json\",\"tokenizer_config.json\",\"merges.txt\",\"vocab.json\",\"speech_tokenizer/config.json\",\"generation_config.json\"]: (root/name).write_text(\"fixture\")\n")
    sys.exit(0)
for name in ("demo.wav","test.wav"):
    with wave.open(str(root/name),"wb") as w:
        w.setparams((1,2,48000,0,"NONE",""));w.writeframes(b"\0\0"*172800)
model=root/"model";(model/"speech_tokenizer").mkdir(parents=True)
(root/"models").mkdir();(root/"models"/"qwen-1.7b-4bit").symlink_to(model,target_is_directory=True)
for file in ["model.safetensors","speech_tokenizer/model.safetensors","config.json","tokenizer_config.json","merges.txt","vocab.json","speech_tokenizer/config.json","generation_config.json"]:
    (model/file).write_text(json.dumps({"tts_model_type":"base"}) if file=="config.json" else "fixture")
(root/"render_worker.py").write_text('''import sys,json,wave
for line in sys.stdin:
 req=json.loads(line)
 with wave.open(req["output"],"wb") as wav:
  wav.setparams((1,2,24000,0,"NONE",""));wav.writeframes(b"\\0\\0"*4800)
 print("SINVOX_RESULT\\t"+json.dumps({"id":req["id"],"ok":True,"output":req["output"]}),flush=True)
''')
PY
 codesign --force --sign - "$tmp/SinVox.app" >/dev/null
 python3 - "$tmp/SinVox.app/Contents/MacOS/SinVox" "$fixture" <<'PY'
import subprocess,sys,os
from pathlib import Path
for _ in range(2 if sys.argv[2]=="test-studio.js" else 1):
 root=Path(sys.argv[1]).resolve().parents[3]
 result=subprocess.run([sys.argv[1]],timeout=60,check=True,env={**os.environ,"SINVOX_DATA_ROOT":str(root)},capture_output=True,text=True)
 print(result.stdout,end="")
 assert ("OK" in result.stdout or (sys.argv[2]=="test-studio.js" and result.stdout.strip() in ("first","second"))), "Fixture exited without test completion: "+result.stderr[-2000:]
PY
done
echo "All native, Python and ten WebKit suites passed. Screenshots and logs: $workspace"
