@echo off
rem Entry point for the complete stored-code update.
call "%~dp0apply-code.cmd"
exit /b %ERRORLEVEL%
