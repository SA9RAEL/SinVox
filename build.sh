#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
test -x .venv/bin/python || { echo "Create .venv and install release-requirements.txt first"; exit 1; }
mkdir -p SinVox.app/Contents/{MacOS,Resources}
res=SinVox.app/Contents/Resources
cp Info.plist SinVox.app/Contents/
swiftc -O -target arm64-apple-macos14.0 -module-cache-path /private/tmp/sinvox-module main.swift Devices.swift RenderWorker.swift LivePlayback.swift ProjectPackage.swift StudioEffects.swift LoudnessMeter.swift AudioUnits.swift VideoPreview.swift RuntimePaths.swift Waveform.swift -o SinVox.app/Contents/MacOS/SinVox
cp index.html studio.js logo.png "$res/"
iconutil -c icns SinVox.iconset -o "$res/SinVox.icns"
codesign --force --sign - SinVox.app
codesign --verify --deep --strict SinVox.app
