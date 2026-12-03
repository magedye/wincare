@echo off
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -STA -NonInteractive -File "%~dp0WinCare.ps1"
exit /b %ERRORLEVEL%
