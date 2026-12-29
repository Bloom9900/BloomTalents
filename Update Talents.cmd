@echo off
title BloomTalents updater
where python >nul 2>nul || (echo Python 3 is needed: https://www.python.org/downloads/ & pause & exit /b 1)
python "%~dp0updater\update.py" %*
echo.
pause
