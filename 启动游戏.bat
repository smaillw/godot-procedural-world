@echo off
setlocal
cd /d "%~dp0"

set "GODOT_EXE=%~dp0tools\godot\Godot_v4.7.2-stable_win64.exe"
set "GAME_PROJECT="
for /d %%D in ("%~dp0*") do (
    if exist "%%~fD\godot\project.godot" set "GAME_PROJECT=%%~fD\godot"
)

if not exist "%GODOT_EXE%" (
    echo [ERROR] Godot not found: %GODOT_EXE%
    pause
    exit /b 1
)

if not defined GAME_PROJECT (
    echo [ERROR] Godot project not found under: %~dp0
    pause
    exit /b 1
)

start "AssetLibrary" "%GODOT_EXE%" --path "%GAME_PROJECT%" "res://scenes/home.tscn"
