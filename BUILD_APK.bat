@echo off
chcp 65001 >nul
 title Vahid Nemati Exchange - APK Builder
 echo.
 echo  ================================================
 echo       VAHID NEMATI EXCHANGE  -  APK BUILDER
 echo  ================================================
 echo.
 echo  This tool downloads the official Android build tools
 echo  and creates your installable APK automatically.
 echo.
 powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0BUILD_APK.ps1"
 set BUILD_RESULT=%ERRORLEVEL%
 echo.
 if not "%BUILD_RESULT%"=="0" (
   echo  APK was not created. Please send a photo of this window.
 ) else (
   echo  APK build finished successfully.
 )
 echo.
 pause
 exit /b %BUILD_RESULT%
