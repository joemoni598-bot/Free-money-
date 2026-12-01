@echo off
rem Kalshi Brain recorder: double-click to start. Close the window to stop recording.
cd /d "%~dp0"
where py >nul 2>nul && (py -3 recorder.py --open %*) || (python recorder.py --open %*)
pause
