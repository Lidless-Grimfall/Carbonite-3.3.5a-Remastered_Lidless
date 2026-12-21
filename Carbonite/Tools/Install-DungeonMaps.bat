@echo off
rem Carbonite - install, update or remove the WDM dungeon map patch for this game client.
rem Close the game and its launcher before running this.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Install-DungeonMaps.ps1" %*
