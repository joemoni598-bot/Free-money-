@echo off
rem Kalshi Brain recorder with phone access: phones on the same Wi-Fi can open the dashboard.
rem The address to type on your phone is printed below. Close the window to stop recording.
cd /d "%~dp0"
where py >nul 2>nul && (py -3 recorder.py --lan --open %*) || (python recorder.py --lan --open %*)
pause
