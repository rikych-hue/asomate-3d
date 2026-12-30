@echo off
rem Doble clic para abrir, o arrastra un video encima de este archivo.
start "" "%~dp0herramientas\godot\Godot_v4.8-stable_win64.exe" --path "%~dp0godot" -- %*
