PROMPT ============================================================
PROMPT Applying MI stored code
PROMPT ============================================================

/*
   Stored-code deployment manifest.

   Order is dependency-sensitive. Do not replace this manifest with an
   alphabetical directory scan. tools/apply-code.cmd verifies that every SQL
   source under packages, types, views and triggers is listed here.

   Table DDL is intentionally outside this deployment unit.
   Apply ddl/core/migrations/MI_UUID_Normalization.sql before this manifest.
   Apply ddl/mi_0600/migrations/MI_0600_Incoming_Handoff.sql first.
*/


PROMPT ------------------------------------------------------------
PROMPT Core utility packages
PROMPT ------------------------------------------------------------

@ddl/core/packages/MI_Utils.sql
SHOW ERRORS PACKAGE MI_Utils
SHOW ERRORS PACKAGE BODY MI_Utils

@ddl/core/packages/MI_Prp.sql
SHOW ERRORS PACKAGE MI_Prp
SHOW ERRORS PACKAGE BODY MI_Prp

@ddl/core/packages/MI_ResultCtx.sql
SHOW ERRORS PACKAGE MI_ResultCtx
SHOW ERRORS PACKAGE BODY MI_ResultCtx

@ddl/core/packages/MI_Logger.sql
SHOW ERRORS PACKAGE MI_Logger
SHOW ERRORS PACKAGE BODY MI_Logger


PROMPT ------------------------------------------------------------
PROMPT SQL object types with stored methods
PROMPT ------------------------------------------------------------

@ddl/core/types/MI_Logger_T.sql
SHOW ERRORS TYPE MI_Logger_T
SHOW ERRORS TYPE BODY MI_Logger_T


PROMPT ------------------------------------------------------------
PROMPT Core transaction utilities
PROMPT ------------------------------------------------------------

@ddl/core/packages/MI_Transaction.sql
SHOW ERRORS PACKAGE MI_Transaction
SHOW ERRORS PACKAGE BODY MI_Transaction


PROMPT ------------------------------------------------------------
PROMPT Core business API packages
PROMPT ------------------------------------------------------------

@ddl/core/packages/MI_Request_Api.sql
SHOW ERRORS PACKAGE MI_Request_Api
SHOW ERRORS PACKAGE BODY MI_Request_Api

@ddl/core/packages/MI_Response_Api.sql
SHOW ERRORS PACKAGE MI_Response_Api
SHOW ERRORS PACKAGE BODY MI_Response_Api

@ddl/core/packages/MI_Person_Api.sql
SHOW ERRORS PACKAGE MI_Person_Api
SHOW ERRORS PACKAGE BODY MI_Person_Api

@ddl/core/packages/MI_Item_Result_Api.sql
SHOW ERRORS PACKAGE MI_Item_Result_Api
SHOW ERRORS PACKAGE BODY MI_Item_Result_Api

@ddl/core/packages/MI_Request_Sup.sql
SHOW ERRORS PACKAGE MI_Request_Sup
SHOW ERRORS PACKAGE BODY MI_Request_Sup


PROMPT ------------------------------------------------------------
PROMPT Multi-Bus request preparation
PROMPT ------------------------------------------------------------

@ddl/mbus/packages/MI_mbus.sql
SHOW ERRORS PACKAGE MI_mbus
SHOW ERRORS PACKAGE BODY MI_mbus


PROMPT ------------------------------------------------------------
PROMPT Business API packages
PROMPT ------------------------------------------------------------

@ddl/mi_0202/packages/MI_0202_Api.sql
SHOW ERRORS PACKAGE MI_0202_Api
SHOW ERRORS PACKAGE BODY MI_0202_Api

@ddl/mi_0054/packages/mi_0054_api.sql
SHOW ERRORS PACKAGE MI_0054_Api
SHOW ERRORS PACKAGE BODY MI_0054_Api

@ddl/mi_0600/packages/MI_0600_Api.sql
SHOW ERRORS PACKAGE MI_0600_Api
SHOW ERRORS PACKAGE BODY MI_0600_Api

@ddl/mi_0600/packages/MI_0600_Inbox_Api.sql
SHOW ERRORS PACKAGE MI_0600_Inbox_Api
SHOW ERRORS PACKAGE BODY MI_0600_Inbox_Api

@ddl/mi_0600/packages/MI_0606_Api.sql
SHOW ERRORS PACKAGE MI_0606_Api
SHOW ERRORS PACKAGE BODY MI_0606_Api

@ddl/mi_0600/packages/MI_0607_Api.sql
SHOW ERRORS PACKAGE MI_0607_Api
SHOW ERRORS PACKAGE BODY MI_0607_Api


PROMPT ------------------------------------------------------------
PROMPT Views
PROMPT ------------------------------------------------------------

@ddl/mi_0007/views/V_MI_0007.sql
SHOW ERRORS VIEW V_MI_0007

@ddl/mi_0600/views/V_MI_0600_INCOMING_READY.sql
SHOW ERRORS VIEW V_MI_0600_INCOMING_READY


PROMPT ------------------------------------------------------------
PROMPT Triggers
PROMPT ------------------------------------------------------------

@ddl/core/triggers/MI_UUID_Normalization.sql

@ddl/mi_0600/triggers/T_AU_MI_REQ__0600_SENT.sql
SHOW ERRORS TRIGGER T_AU_MI_REQ__0600_SENT

PROMPT ============================================================
PROMPT MI stored code applied
PROMPT ============================================================
