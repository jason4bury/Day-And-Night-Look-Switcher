@echo off
rem Day and Night Look Switcher - double-click to start it.
rem Each time, this makes (or refreshes) the Day and Night Look Switcher shortcut in this folder and in the Start menu,
rem then starts Day and Night Look Switcher from it. After the first run you can use the shortcut, the Start menu or
rem a pinned taskbar button instead: they start Day and Night Look Switcher without a console window.
rem The execution-policy bypass applies to Day and Night Look Switcher's own run only; no Windows settings are changed.
rem If Day and Night Look Switcher doesn't open, run   "Day and Night Look Switcher.cmd" debug   to start it in this window and see any errors.
setlocal
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if /i "%~1"=="debug" (
    "%PS%" -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0Day-And-Night-Look-Switcher.ps1"
    pause
    exit /b
)
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0New-DayAndNightLookSwitcherShortcut.ps1" -Launch
if errorlevel 1 pause
