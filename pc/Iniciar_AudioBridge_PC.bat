@echo off
title SinalLivre PC (Windows Nativo)
start "" /B powershell -WindowStyle Hidden -NoProfile -ExecutionPolicy Bypass -File "%~dp0AudioBridgeWin.ps1" %*
