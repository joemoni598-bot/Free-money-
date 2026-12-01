@echo off
rem Kalshi Brain DEMO: simulated data, no internet needed. Close this window to stop.
cd /d "%~dp0"
where py >nul 2>nul && (py -3 recorder.py --demo --open %*) || (python recorder.py --demo --open %*)
pause
