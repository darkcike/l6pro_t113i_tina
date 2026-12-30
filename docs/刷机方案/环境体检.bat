@echo off
chcp 936 >nul 2>&1
title T113 产线电脑环境体检
mode con: cols=100 lines=45 >nul 2>&1
cd /d "%~dp0"

if not exist "%~dp0环境体检.ps1" (
    echo [错误] 找不到 环境体检.ps1，请确认两个文件放在一起
    pause
    exit /b 1
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0环境体检.ps1"
echo.
pause
