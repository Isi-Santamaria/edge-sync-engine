@echo off
setlocal
cd /d "%~dp0"
dotnet run --project "..\src\EdgeSync.Cloud.DbMigrator"
exit /b %errorlevel%
