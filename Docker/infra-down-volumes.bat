@echo off
setlocal
cd /d "%~dp0"
choice /M "Permanently delete the edge-sync-cloud database volume"
if not "%errorlevel%"=="1" exit /b 1
docker compose -p edge-sync-cloud -f docker-compose.infra.yml down --volumes
exit /b %errorlevel%
