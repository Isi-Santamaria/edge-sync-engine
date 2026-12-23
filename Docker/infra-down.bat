@echo off
setlocal
cd /d "%~dp0"
docker compose -p edge-sync-cloud -f docker-compose.infra.yml down
exit /b %errorlevel%
