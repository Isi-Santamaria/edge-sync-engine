@echo off
setlocal
cd /d "%~dp0"
echo CALL public.prune_history^(^); | docker compose -p edge-sync-cloud -f docker-compose.infra.yml exec -T postgres sh -c "exec psql -X -v ON_ERROR_STOP=1 -U \"$POSTGRES_USER\" -d \"$POSTGRES_DB\""
exit /b %errorlevel%
