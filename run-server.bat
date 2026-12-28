@echo off
rem Starts a BlockMove dedicated server from this folder. Edit GODOT below if
rem your copy of Godot 4 lives somewhere else.
set "GODOT=%~dp0Godot_v4.7.2-stable_win64_console.exe"
if not exist "%GODOT%" set "GODOT=E:\Cpmods\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe"
if not exist "%GODOT%" (
	echo Godot was not found at:
	echo   %GODOT%
	echo Edit run-server.bat and point GODOT at your Godot 4 executable.
	pause
	exit /b 1
)
"%GODOT%" --headless --path "%~dp0." -- --server %*
