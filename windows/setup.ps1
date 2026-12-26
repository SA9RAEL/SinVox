# SinVox Windows source bootstrap. Python 3.12 x64 is recommended. No model download until confirmed.
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
$python = Get-Command py -ErrorAction Stop
if (-not (Test-Path ".venv\Scripts\python.exe")) { & $python.Source -3.12 -m venv .venv; if ($LASTEXITCODE) { exit $LASTEXITCODE } }
& ".venv\Scripts\python.exe" -m pip install --disable-pip-version-check -r requirements.txt
if ($LASTEXITCODE) { exit $LASTEXITCODE }
& ".venv\Scripts\python.exe" app.py
exit $LASTEXITCODE
