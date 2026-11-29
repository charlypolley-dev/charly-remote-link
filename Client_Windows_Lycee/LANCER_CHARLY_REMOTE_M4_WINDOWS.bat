@echo off
title charly_dev - CharlyRemoteLink M4 (Windows Zero-Admin Launcher)
color 0B
cls
echo =====================================================================
echo   charly_dev - CHARLY REMOTE LINK (PC WINDOWS REGION -^> MAC MINI M4)
echo   Mode Zero-Admin : Aucune installation requise sur le PC du lycee
echo =====================================================================
echo.

set "APP_HTML=%~dp0CharlyRemoteLink_App.html"

:: Optionnel : Si un fichier tunnel_url.txt existe dans le dossier, on ouvre directement l'URL HTTPS Cloudflare !
if exist "%~dp0tunnel_url.txt" (
    set /p TARGET_URL=<"%~dp0tunnel_url.txt"
) else (
    set "TARGET_URL=file:///%APP_HTML:\=/%"
)

echo [*] Lancement de la fenetre native CharlyRemoteLink M4...

:: 1. Essayer Microsoft Edge en mode Application Native (--app, present sur 100% des PC Windows 10/11 de la region)
where msedge >nul 2>nul
if %ERRORLEVEL% EQU 0 (
    start "" msedge --app="%TARGET_URL%" --window-size=1440,900
    exit /b 0
)

if exist "C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe" (
    start "" "C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe" --app="%TARGET_URL%" --window-size=1440,900
    exit /b 0
)

if exist "C:\Program Files\Microsoft\Edge\Application\msedge.exe" (
    start "" "C:\Program Files\Microsoft\Edge\Application\msedge.exe" --app="%TARGET_URL%" --window-size=1440,900
    exit /b 0
)

:: 2. Sinon essayer Google Chrome en mode Application Native
if exist "C:\Program Files\Google\Chrome\Application\chrome.exe" (
    start "" "C:\Program Files\Google\Chrome\Application\chrome.exe" --app="%TARGET_URL%" --window-size=1440,900
    exit /b 0
)

:: 3. Fallback universel
start "" "%APP_HTML%"
exit /b 0
