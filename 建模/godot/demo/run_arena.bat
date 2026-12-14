@echo off
rem Quick launcher for the creature test scene.
rem Double-click this file, or run:  run_arena.bat --shot   (auto screenshot then exit)

set "PROJ=%~dp0.."
set "GODOT=%PROJ%\..\..\tools\godot\Godot_v4.7.2-stable_win64.exe"
set "SCENE=res://demo/creature_arena.tscn"

if not exist "%GODOT%" goto no_godot
if not exist "%PROJ%\project.godot" goto no_proj

if /I "%~1"=="--shot" (
    echo [run] screenshot mode ...
    "%GODOT%" --path "%PROJ%" "%SCENE%" -- --shot
    goto done
)

echo [run] opening test scene ...
start "" "%GODOT%" --path "%PROJ%" "%SCENE%"
goto done

:no_godot
echo [ERR] Godot not found at:
echo       %GODOT%
echo       Edit the GODOT line in this .bat if your path is different.
pause
goto done

:no_proj
echo [ERR] project.godot not found at:
echo       %PROJ%
pause

:done