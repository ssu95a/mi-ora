@echo off
setlocal EnableExtensions DisableDelayedExpansion

rem Compile stored code in dependency order against the installed schema.
rem Add new stored-code files to this list in dependency order.
rem On first deployment apply ddl\core\tables\MI_CACHE.sql separately.

pushd "%~dp0.." || exit /b 9

call "%~dp0apply-sql.cmd" ^
   "ddl\core\packages\MI_Utils.sql" ^
   "ddl\core\packages\MI_Prp.sql" ^
   "ddl\core\packages\MI_ResultCtx.sql" ^
   "ddl\core\packages\MI_Logger.sql" ^
   "ddl\core\types\MI_Logger_T.sql" ^
   "ddl\core\packages\MI_Cache_Api.sql" ^
   "ddl\core\packages\MI_Transaction.sql" ^
   "ddl\core\packages\MI_Request_Api.sql" ^
   "ddl\core\packages\MI_Response_Api.sql" ^
   "ddl\core\packages\MI_Person_Api.sql" ^
   "ddl\core\packages\MI_Item_Result_Api.sql" ^
   "ddl\core\packages\MI_Request_Sup.sql" ^
   "ddl\mbus\packages\MI_mbus.sql" ^
   "ddl\mi_0202\packages\MI_0202_Api.sql" ^
   "ddl\mi_0054\packages\mi_0054_api.sql" ^
   "ddl\mi_0600\packages\MI_0600_Api.sql" ^
   "ddl\mi_0600\packages\MI_0600_Inbox_Api.sql" ^
   "ddl\mi_0600\packages\MI_0606_Api.sql" ^
   "ddl\mi_0600\packages\MI_0607_Api.sql" ^
   "ddl\mi_0007\views\V_MI_0007.sql" ^
   "ddl\mi_0600\triggers\T_AU_MI_REQ__0600_SENT.sql"
set "RC=%ERRORLEVEL%"
popd
exit /b %RC%
