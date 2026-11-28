@echo off
setlocal
cd /d "%~dp0"

if not exist "%~dp0tools\Ahk2Exe.exe" (
    echo [ERROR] tools\Ahk2Exe.exe not found
    pause
    exit /b 1
)
if not exist "%~dp0tools\AutoHotkey64.exe" (
    echo [ERROR] tools\AutoHotkey64.exe not found
    pause
    exit /b 1
)

echo Compiling GameIME.ahk ...
"%~dp0tools\Ahk2Exe.exe" /in "%~dp0GameIME.ahk" /out "%~dp0GameIME.exe" /base "%~dp0tools\AutoHotkey64.exe" /silent

if exist "%~dp0GameIME.exe" (
    echo [OK] GameIME.exe built
) else (
    echo [FAILED] check syntax with: tools\AutoHotkey64.exe /ErrorStdOut GameIME.ahk
)
pause
