@echo off
chcp 936 >nul 2>&1
title T113-i 多口并行烧录
rem 固定窗口尺寸。提权时 UAC 会新建控制台、不继承父窗口设置，
rem 不固定的话两个窗口大小不一致；工位表和失败原因列也需要足够宽高。
mode con: cols=120 lines=50 >nul 2>&1
cd /d "%~dp0"

if not exist "%~dp0tools\parallel_flash.ps1" (
    echo.
    echo [错误] 找不到 tools\parallel_flash.ps1
    echo        请确认 tools 文件夹和本脚本在一起，不要单独移动。
    echo.
    pause
    exit /b 1
)

rem -ExecutionPolicy Bypass 是必需的：Windows 默认禁止运行 .ps1
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\parallel_flash.ps1"
if errorlevel 1 pause
exit /b 0
