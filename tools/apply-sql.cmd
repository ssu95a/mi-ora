@echo off
setlocal EnableExtensions DisableDelayedExpansion

rem ---------------------------------------------------------------------------
rem Run one or more SQL files in one SQL*Plus session.
rem
rem Usage:
rem   apply-sql.cmd <sql-file> [<sql-file> ...]
rem
rem Connection settings are read from:
rem   1) file specified by MI_ORA_ENV
rem   2) tools\oracle.env
rem
rem oracle.env format:
rem   ORA_USER=XXI
rem   ORA_PASSWORD=secret
rem   ORA_SID=DEV8I
rem
rem ORA_SID is the TNS alias used after "@", for example DEV8I.
rem ---------------------------------------------------------------------------

if "%~1"=="" goto :usage

for %%I in ("%~dp0..") do set "MI_REPO_ROOT=%%~fI"

for %%F in (%*) do (
   if not exist "%%~fF" (
      echo ERROR: SQL file not found:
      echo   "%%~fF"
      exit /b 3
   )
)

rem ---------------------------------------------------------------------------
rem Load local Oracle environment.
rem ---------------------------------------------------------------------------
set "ENV_FILE=%MI_ORA_ENV%"
if "%ENV_FILE%"=="" set "ENV_FILE=%~dp0oracle.env"

if not exist "%ENV_FILE%" (
   echo ERROR: Oracle environment file not found:
   echo   %ENV_FILE%
   echo.
   echo Create tools\oracle.env from tools\oracle.env.example
   echo or set MI_ORA_ENV to another file.
   exit /b 4
)

for /f "usebackq eol=# tokens=1,* delims==" %%A in ("%ENV_FILE%") do (
   if /I "%%A"=="ORA_USER"        set "ORA_USER=%%B"
   if /I "%%A"=="ORA_PASSWORD"    set "ORA_PASSWORD=%%B"
   if /I "%%A"=="ORA_SID"         set "ORA_SID=%%B"
   if /I "%%A"=="ORA_TNS_ADMIN"   set "TNS_ADMIN=%%B"
   if /I "%%A"=="ORACLE_IC_HOME"  set "ORACLE_IC_HOME=%%B"
   if /I "%%A"=="ORA_NLS_LANG"    set "NLS_LANG=%%B"
)

if "%ORA_USER%"=="" (
   echo ERROR: ORA_USER is not set in:
   echo   %ENV_FILE%
   exit /b 5
)

if "%ORA_PASSWORD%"=="" (
   echo ERROR: ORA_PASSWORD is not set in:
   echo   %ENV_FILE%
   exit /b 6
)

if "%ORA_SID%"=="" (
   echo ERROR: ORA_SID is not set in:
   echo   %ENV_FILE%
   exit /b 7
)

rem Stored code and smoke scripts are UTF-8. Use a separate run with
rem ORA_NLS_LANG=.CL8MSWIN1251 for Windows-1251 SQL files.
if "%NLS_LANG%"=="" set "NLS_LANG=.AL32UTF8"

rem Prefer explicitly configured Instant Client, otherwise use PATH.
if not "%ORACLE_IC_HOME%"=="" (
   set "SQLPLUS=%ORACLE_IC_HOME%\sqlplus.exe"
) else (
   set "SQLPLUS=sqlplus.exe"
)

if not "%ORACLE_IC_HOME%"=="" (
   if not exist "%SQLPLUS%" (
      echo ERROR: sqlplus.exe not found:
      echo   %SQLPLUS%
      exit /b 8
   )
) else (
   where sqlplus >nul 2>&1
   if errorlevel 1 (
      echo ERROR: sqlplus.exe not found in PATH.
      echo Set ORACLE_IC_HOME in oracle.env.
      exit /b 8
   )
)

rem Match the SQL*Plus client character set for the supported SQL encodings.
set "SQLPLUS_CP="
for /f "tokens=2 delims=." %%A in ("x%NLS_LANG%") do (
   if /I "%%A"=="AL32UTF8" set "SQLPLUS_CP=65001"
   if /I "%%A"=="CL8MSWIN1251" set "SQLPLUS_CP=1251"
)
set "OLD_CP="
if defined SQLPLUS_CP (
   for /f "tokens=2 delims=:" %%A in ('chcp') do set /a OLD_CP=%%A >nul
   chcp %SQLPLUS_CP% >nul
)

set "RUNNER=%TEMP%\mi-ora-sqlplus-%RANDOM%-%RANDOM%.sql"

rem Password is written only to the temporary runner, never passed on the
rem command line. ECHO is disabled for CONNECT so the password is not printed.
(
   echo WHENEVER OSERROR EXIT FAILURE ROLLBACK
   echo WHENEVER SQLERROR EXIT SQL.SQLCODE ROLLBACK
   echo.
   echo SET ECHO OFF
   echo CONNECT %ORA_USER%/"%ORA_PASSWORD%"@%ORA_SID%
   echo SET ECHO ON
   echo SET FEEDBACK ON
   echo SET HEADING ON
   echo SET SERVEROUTPUT ON SIZE UNLIMITED
   echo SET SQLBLANKLINES ON
   echo SET VERIFY OFF
   echo SET TIMING ON
   echo SET LINESIZE 250
   echo SET PAGESIZE 100
   echo.
   echo VARIABLE MI_RUN_STARTED VARCHAR2^(14^)
   echo BEGIN
   echo    :MI_RUN_STARTED := TO_CHAR^(SYSDATE, 'YYYYMMDDHH24MISS'^);
   echo END;
   echo /
   echo.
   echo PROMPT ============================================================
   echo PROMPT Oracle alias: %ORA_SID%
   echo PROMPT Oracle user:  %ORA_USER%
   echo PROMPT ============================================================
   for %%F in (%*) do (
      echo.
      echo PROMPT Running "%%~fF"
      echo @"%%~fF"
   )
   echo.
   echo DECLARE
   echo    l_has_errors BOOLEAN := FALSE;
   echo BEGIN
   echo    FOR e IN ^(
   echo       SELECT e.name, e.type, e.line, e.position, e.text
   echo         FROM USER_ERRORS e
   echo         JOIN USER_OBJECTS o ON o.object_name = e.name AND o.object_type = e.type
   echo        WHERE e.attribute = 'ERROR'
   echo          AND o.status = 'INVALID'
   echo          AND o.last_ddl_time ^>= TO_DATE^(:MI_RUN_STARTED, 'YYYYMMDDHH24MISS'^)
   echo        ORDER BY e.name, e.type, e.sequence
   echo    ^) LOOP
   echo       l_has_errors := TRUE;
   echo       DBMS_OUTPUT.PUT_LINE^(e.name ^|^| ' [' ^|^| e.type ^|^| '] ' ^|^| e.line ^|^| ':' ^|^| e.position ^|^| ' ' ^|^| e.text^);
   echo    END LOOP;
   echo.
   echo    IF l_has_errors THEN
   echo       RAISE_APPLICATION_ERROR^(-20001, 'Compilation errors in SQL files'^);
   echo    END IF;
   echo END;
   echo /
   echo.
   echo PROMPT ============================================================
   echo PROMPT SQL files completed successfully
   echo PROMPT ============================================================
   echo.
   echo EXIT SUCCESS
) > "%RUNNER%"

rem Execute SQL*Plus from the repository root. This gives nested @script.sql
rem includes one stable base directory regardless of the caller's current
rem directory.
pushd "%MI_REPO_ROOT%" >nul
if errorlevel 1 (
   del /q "%RUNNER%" >nul 2>&1
   if defined OLD_CP chcp %OLD_CP% >nul
   echo ERROR: Cannot switch to repository root:
   echo   %MI_REPO_ROOT%
   exit /b 9
)

"%SQLPLUS%" -L /nolog @"%RUNNER%"
set "RC=%ERRORLEVEL%"

popd

del /q "%RUNNER%" >nul 2>&1

if defined OLD_CP chcp %OLD_CP% >nul

if not "%RC%"=="0" (
   echo.
   echo ============================================================
   echo SQL*Plus FAILED, RC=%RC%
   echo ============================================================
   exit /b %RC%
)

echo.
echo ============================================================
echo SQL*Plus SUCCESS
echo ============================================================

exit /b 0


:usage
echo Usage:
echo   apply-sql.cmd ^<sql-file^> [^<sql-file^> ...]
echo.
echo Configuration:
echo   tools\oracle.env
echo.
echo Optional:
echo   set MI_ORA_ENV=D:\private\mi-ora.env
echo.
echo Example:
echo   apply-sql.cmd tests\smoke\MI_ResultCtx_smoke.sql
exit /b 1
