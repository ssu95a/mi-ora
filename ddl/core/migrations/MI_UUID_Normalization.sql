-- Полная схема MI с таблицами MI_0007, MI_0054 и MI_0202.
-- Запускать под владельцем таблиц MI, в отдельной сессии SQL*Plus.
-- На время миграции и последующей установки пакетов остановить обработчики MI.
-- При конфликте уникальности обновление данных откатывается. Разрешить конфликт
-- в данных и повторить скрипт. DDL Oracle фиксируется отдельно.
SET DEFINE ON
DEFINE MI_UUID_STAGE_FULL = 1

WHENEVER OSERROR EXIT FAILURE ROLLBACK
WHENEVER SQLERROR EXIT SQL.SQLCODE ROLLBACK

DECLARE
   l_missing_tables VARCHAR2(200);
BEGIN
   SELECT LISTAGG(r.TABLE_NAME, ', ') WITHIN GROUP (ORDER BY r.TABLE_NAME)
     INTO l_missing_tables
     FROM (
        SELECT 'MI_REQ' AS TABLE_NAME FROM DUAL
        UNION ALL SELECT 'MI_RSP' FROM DUAL
        UNION ALL SELECT 'MI_LOG' FROM DUAL
        UNION ALL SELECT 'MI_0600' FROM DUAL
        UNION ALL SELECT 'MI_0007' FROM DUAL
        UNION ALL SELECT 'MI_0054' FROM DUAL
        UNION ALL SELECT 'MI_0202' FROM DUAL
     ) r
    WHERE NOT EXISTS (
       SELECT 1 FROM USER_TABLES t WHERE t.TABLE_NAME = r.TABLE_NAME
    );

   IF l_missing_tables IS NOT NULL THEN
      RAISE_APPLICATION_ERROR(-20990, 'MI UUID normalization requires tables: ' || l_missing_tables);
   END IF;
END;
/

ALTER SESSION SET NLS_COMP = BINARY;

-- Миграция использует новую функцию из MI_Utils.
@@../packages/MI_Utils.sql
SHOW ERRORS PACKAGE MI_Utils
SHOW ERRORS PACKAGE BODY MI_Utils

SELECT MI_Utils.normalyze_Uuid('  A  ') AS uuid_helper_check FROM DUAL;

UPDATE MI_REQ
   SET EXTERNAL_UUID     = MI_Utils.normalyze_Uuid(EXTERNAL_UUID),
       ORIGINAL_REQ_UUID = MI_Utils.normalyze_Uuid(ORIGINAL_REQ_UUID),
       MESSAGE_UUID      = MI_Utils.normalyze_Uuid(MESSAGE_UUID),
       CORRELATION_ID    = MI_Utils.normalyze_Uuid(CORRELATION_ID)
 WHERE DECODE(EXTERNAL_UUID, CAST(MI_Utils.normalyze_Uuid(EXTERNAL_UUID) AS CHAR(36)), 0, 1) = 1
    OR DECODE(ORIGINAL_REQ_UUID, CAST(MI_Utils.normalyze_Uuid(ORIGINAL_REQ_UUID) AS CHAR(36)), 0, 1) = 1
    OR DECODE(MESSAGE_UUID, CAST(MI_Utils.normalyze_Uuid(MESSAGE_UUID) AS CHAR(36)), 0, 1) = 1
    OR DECODE(CORRELATION_ID, CAST(MI_Utils.normalyze_Uuid(CORRELATION_ID) AS CHAR(36)), 0, 1) = 1;

UPDATE MI_RSP
   SET RSP_UUID = MI_Utils.normalyze_Uuid(RSP_UUID)
 WHERE DECODE(RSP_UUID, CAST(MI_Utils.normalyze_Uuid(RSP_UUID) AS CHAR(36)), 0, 1) = 1;

UPDATE MI_LOG
   SET CORRELATION_ID = MI_Utils.normalyze_Uuid(CORRELATION_ID)
 WHERE DECODE(CORRELATION_ID, CAST(MI_Utils.normalyze_Uuid(CORRELATION_ID) AS CHAR(36)), 0, 1) = 1;

UPDATE MI_0600
   SET EXTERNAL_UUID = MI_Utils.normalyze_Uuid(EXTERNAL_UUID),
       MESSAGE_UUID  = MI_Utils.normalyze_Uuid(MESSAGE_UUID)
 WHERE DECODE(EXTERNAL_UUID, CAST(MI_Utils.normalyze_Uuid(EXTERNAL_UUID) AS CHAR(36)), 0, 1) = 1
    OR DECODE(MESSAGE_UUID, CAST(MI_Utils.normalyze_Uuid(MESSAGE_UUID) AS CHAR(36)), 0, 1) = 1;

DECLARE
   l_duplicate_count PLS_INTEGER;
   l_duplicate_index VARCHAR2(30);
BEGIN
   SELECT COUNT(*)
     INTO l_duplicate_count
     FROM (
        SELECT 1
          FROM MI_REQ
         WHERE INF_ID IN (602, 604, 612)
           AND COALESCE(ORIGINAL_REQ_UUID, MESSAGE_UUID) IS NOT NULL
         GROUP BY INF_ID, COALESCE(ORIGINAL_REQ_UUID, MESSAGE_UUID)
        HAVING COUNT(*) > 1
     )
    WHERE ROWNUM = 1;

   IF l_duplicate_count <> 0 THEN
      RAISE_APPLICATION_ERROR(-20990, 'Duplicate normalized UUID keys for U_MI_REQ__0600_DELIVERY');
   END IF;

   UPDATE MI_0007
      SET EXTERNAL_UUID = MI_Utils.normalyze_Uuid(EXTERNAL_UUID),
          MESSAGE_UUID  = MI_Utils.normalyze_Uuid(MESSAGE_UUID)
    WHERE DECODE(EXTERNAL_UUID, CAST(MI_Utils.normalyze_Uuid(EXTERNAL_UUID) AS CHAR(36)), 0, 1) = 1
       OR DECODE(MESSAGE_UUID, CAST(MI_Utils.normalyze_Uuid(MESSAGE_UUID) AS CHAR(36)), 0, 1) = 1;

   UPDATE MI_0054
      SET EXTERNAL_UUID = MI_Utils.normalyze_Uuid(EXTERNAL_UUID),
          MESSAGE_UUID  = MI_Utils.normalyze_Uuid(MESSAGE_UUID),
          SIG_ID        = MI_Utils.normalyze_Uuid(SIG_ID),
          SIG_PARENT_ID = MI_Utils.normalyze_Uuid(SIG_PARENT_ID),
          SIG_TYPE_ID   = MI_Utils.normalyze_Uuid(SIG_TYPE_ID)
    WHERE DECODE(EXTERNAL_UUID, CAST(MI_Utils.normalyze_Uuid(EXTERNAL_UUID) AS CHAR(36)), 0, 1) = 1
       OR DECODE(MESSAGE_UUID, CAST(MI_Utils.normalyze_Uuid(MESSAGE_UUID) AS CHAR(36)), 0, 1) = 1
       OR DECODE(SIG_ID, CAST(MI_Utils.normalyze_Uuid(SIG_ID) AS CHAR(36)), 0, 1) = 1
       OR DECODE(SIG_PARENT_ID, CAST(MI_Utils.normalyze_Uuid(SIG_PARENT_ID) AS CHAR(36)), 0, 1) = 1
       OR DECODE(SIG_TYPE_ID, CAST(MI_Utils.normalyze_Uuid(SIG_TYPE_ID) AS CHAR(36)), 0, 1) = 1;

   UPDATE MI_0202
      SET EXTERNAL_UUID = MI_Utils.normalyze_Uuid(EXTERNAL_UUID),
          MESSAGE_UUID  = MI_Utils.normalyze_Uuid(MESSAGE_UUID)
    WHERE DECODE(EXTERNAL_UUID, CAST(MI_Utils.normalyze_Uuid(EXTERNAL_UUID) AS CHAR(36)), 0, 1) = 1
       OR DECODE(MESSAGE_UUID, CAST(MI_Utils.normalyze_Uuid(MESSAGE_UUID) AS CHAR(36)), 0, 1) = 1;

   SELECT MAX(INDEX_NAME)
     INTO l_duplicate_index
     FROM (
        SELECT 'U_MI_0054__SIG_ID' AS INDEX_NAME
          FROM MI_0054
         GROUP BY SIG_ID
        HAVING COUNT(*) > 1

        UNION ALL

        SELECT 'U_MI_REQ__0054_ORIGINAL'
          FROM MI_REQ
         WHERE INF_ID = 54
           AND ORIGINAL_REQ_UUID IS NOT NULL
         GROUP BY ORIGINAL_REQ_UUID
        HAVING COUNT(*) > 1
     );

   IF l_duplicate_index IS NOT NULL THEN
      RAISE_APPLICATION_ERROR(-20990, 'Duplicate normalized UUID keys for ' || l_duplicate_index);
   END IF;
END;
/

COMMIT;

@@MI_UUID_Normalization_DDL.sql
UNDEFINE MI_UUID_STAGE_FULL
