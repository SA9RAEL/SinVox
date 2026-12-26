@echo off
cd /d "%~dp0"
if not exist ".venv\Scripts\python.exe" (
  echo First run: execute setup.ps1, or follow windows/README.md.
  pause
  exit /b 1
)
".venv\Scripts\python.exe" app.py
