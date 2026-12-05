@echo off
rem Obsidian CLI helper for the recorder vault. Example: start_obsidian.bat journal "skipped 9:30"
rem With no arguments it checks the CLI, then opens today's day note.
cd /d "%~dp0"
set PY=python
where py >nul 2>nul && set PY=py -3
if "%~1"=="" (%PY% obsidian.py check && %PY% obsidian.py open) else (%PY% obsidian.py %*)
pause
