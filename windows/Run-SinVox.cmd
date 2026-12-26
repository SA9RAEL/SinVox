@echo off
cd /d "%~dp0"
if exist ".venv\Scripts\python.exe" goto launch
echo First run of the Windows source preview. Python 3.12 x64 is required.
echo This installs the editor libraries, but not the speech model.
choice /m "Install editor dependencies now"
if errorlevel 2 exit /b 0
py -3.12 -m venv .venv
if errorlevel 1 goto fail
".venv\Scripts\python.exe" -m pip install -r requirements.txt
if errorlevel 1 goto fail
:launch
".venv\Scripts\python.exe" app.py
exit /b %errorlevel%
:fail
echo Setup failed. Install Python 3.12 from python.org and try again.
pause
exit /b 1
