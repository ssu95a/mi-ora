-- Общая реализация UUID-миграции. Запускать через один из входных скриптов.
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
        UNION ALL SELECT 'MI_0007' FROM DUAL WHERE &MI_UUID_STAGE_FULL = 1
        UNION ALL SELECT 'MI_0054' FROM DUAL WHERE &MI_UUID_STAGE_FULL = 1
        UNION ALL SELECT 'MI_0202' FROM DUAL WHERE &MI_UUID_STAGE_FULL = 1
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
   $IF &MI_UUID_STAGE_FULL = 1 $THEN
      l_duplicate_index VARCHAR2(30);
   $END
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

   $IF &MI_UUID_STAGE_FULL = 1 $THEN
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
   $END
END;
/

COMMIT;

DECLARE
   PROCEDURE replace_Uuid_Index(
      p_name       IN VARCHAR2,
      p_definition IN VARCHAR2
   )
   IS
      l_new_name   CONSTANT VARCHAR2(30) := p_name || '_N';
      l_old_count  PLS_INTEGER;
      l_new_count  PLS_INTEGER;
      l_expression VARCHAR2(32767);
   BEGIN
      SELECT COUNT(*)
        INTO l_old_count
        FROM USER_INDEXES
       WHERE INDEX_NAME = p_name;

      IF l_old_count > 0 THEN
         BEGIN
            SELECT COLUMN_EXPRESSION
              INTO l_expression
              FROM USER_IND_EXPRESSIONS
             WHERE INDEX_NAME = p_name AND COLUMN_POSITION = 1;
         EXCEPTION
            WHEN NO_DATA_FOUND THEN
               NULL;
         END;

         IF NVL(INSTR(UPPER(l_expression), 'LOWER('), 0) = 0 THEN
            RETURN;
         END IF;
      END IF;

      SELECT COUNT(*)
        INTO l_new_count
        FROM USER_INDEXES
       WHERE INDEX_NAME = l_new_name;

      -- После прерванного запуска используем уже построенный индекс.
      IF l_new_count = 0 THEN
         EXECUTE IMMEDIATE 'CREATE UNIQUE INDEX ' || l_new_name || ' ON ' || p_definition || ' TABLESPACE INDEXES';
      END IF;

      IF l_old_count > 0 THEN
         EXECUTE IMMEDIATE 'DROP INDEX ' || p_name;
      END IF;

      EXECUTE IMMEDIATE 'ALTER INDEX ' || l_new_name || ' RENAME TO ' || p_name;
   END replace_Uuid_Index;
BEGIN
   $IF &MI_UUID_STAGE_FULL = 1 $THEN
      replace_Uuid_Index('U_MI_0054__SIG_ID', 'MI_0054 (SIG_ID)');
      replace_Uuid_Index(
         'U_MI_REQ__0054_ORIGINAL',
         'MI_REQ (CASE WHEN INF_ID = 54 THEN ORIGINAL_REQ_UUID END)'
      );
   $END

   replace_Uuid_Index(
      'U_MI_REQ__0600_DELIVERY',
      'MI_REQ (
         CASE WHEN INF_ID IN (602, 604, 612) THEN COALESCE(ORIGINAL_REQ_UUID, MESSAGE_UUID) END,
         CASE WHEN INF_ID IN (602, 604, 612)
               AND COALESCE(ORIGINAL_REQ_UUID, MESSAGE_UUID) IS NOT NULL THEN INF_ID END
      )'
   );
END;
/

DECLARE
   c_uuid_pattern CONSTANT VARCHAR2(100) :=
      '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
   c_legacy_pattern CONSTANT VARCHAR2(100) :=
      '^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$';

   PROCEDURE put_Uuid_Check(
      p_table      IN VARCHAR2,
      p_column     IN VARCHAR2,
      p_allow_text IN BOOLEAN DEFAULT FALSE
   )
   IS
      l_name       VARCHAR2(30) := 'CK_' || p_table || '__' || p_column;
      l_new_name   VARCHAR2(30);
      l_condition  VARCHAR2(32767);
      l_status     USER_CONSTRAINTS.STATUS%TYPE;
      l_validated  USER_CONSTRAINTS.VALIDATED%TYPE;
      l_new_count  PLS_INTEGER;
      l_definition VARCHAR2(1000);
   BEGIN
      IF p_allow_text THEN
         l_name := 'CK_MI_LOG__CORR_UUID_FORMAT';
      END IF;

      l_new_name := l_name || '_N';

      BEGIN
         SELECT SEARCH_CONDITION, STATUS, VALIDATED
           INTO l_condition, l_status, l_validated
           FROM USER_CONSTRAINTS
          WHERE TABLE_NAME = p_table AND CONSTRAINT_NAME = l_name AND CONSTRAINT_TYPE = 'C';
      EXCEPTION
         WHEN NO_DATA_FOUND THEN
            NULL;
      END;

      IF INSTR(l_condition, c_uuid_pattern) > 0 THEN
         IF l_status <> 'ENABLED' OR l_validated <> 'VALIDATED' THEN
            EXECUTE IMMEDIATE 'ALTER TABLE ' || p_table || ' ENABLE VALIDATE CONSTRAINT ' || l_name;
         END IF;
         RETURN;
      END IF;

      SELECT COUNT(*)
        INTO l_new_count
        FROM USER_CONSTRAINTS
       WHERE TABLE_NAME = p_table AND CONSTRAINT_NAME = l_new_name;

      IF l_status IS NOT NULL AND NVL(INSTR(l_condition, c_legacy_pattern), 0) = 0 THEN
         RAISE_APPLICATION_ERROR(-20990, 'Unexpected UUID constraint definition: ' || l_name);
      END IF;

      IF l_status IS NOT NULL THEN
         l_definition := REPLACE(l_condition, c_legacy_pattern, c_uuid_pattern);
      ELSE
         l_definition := p_column || ' IS NULL OR REGEXP_LIKE('
                        || p_column || ', ''' || c_uuid_pattern || ''', ''c'')';

         -- MI_LOG также принимает текстовые диагностические ключи.
         IF p_allow_text THEN
            l_definition := l_definition || ' OR NOT REGEXP_LIKE(TRIM('
                           || p_column || '), ''' || c_uuid_pattern || ''', ''i'')';
         END IF;
      END IF;

      IF l_new_count = 0 THEN
         EXECUTE IMMEDIATE 'ALTER TABLE ' || p_table || ' ADD CONSTRAINT '
                           || l_new_name || ' CHECK (' || l_definition || ') ENABLE VALIDATE';
      END IF;

      -- Сначала включаем новый CHECK, затем заменяем прежний под тем же именем.
      IF l_status IS NOT NULL THEN
         EXECUTE IMMEDIATE 'ALTER TABLE ' || p_table || ' DROP CONSTRAINT ' || l_name;
      END IF;

      EXECUTE IMMEDIATE 'ALTER TABLE ' || p_table || ' RENAME CONSTRAINT '
                        || l_new_name || ' TO ' || l_name;
   END put_Uuid_Check;
BEGIN
   put_Uuid_Check('MI_REQ', 'EXTERNAL_UUID');
   put_Uuid_Check('MI_REQ', 'ORIGINAL_REQ_UUID');
   put_Uuid_Check('MI_REQ', 'MESSAGE_UUID');
   put_Uuid_Check('MI_REQ', 'CORRELATION_ID');
   put_Uuid_Check('MI_RSP', 'RSP_UUID');
   put_Uuid_Check('MI_LOG', 'CORRELATION_ID', p_allow_text => TRUE);
   $IF &MI_UUID_STAGE_FULL = 1 $THEN
      put_Uuid_Check('MI_0007', 'EXTERNAL_UUID');
      put_Uuid_Check('MI_0007', 'MESSAGE_UUID');
      put_Uuid_Check('MI_0054', 'EXTERNAL_UUID');
      put_Uuid_Check('MI_0054', 'MESSAGE_UUID');
      put_Uuid_Check('MI_0054', 'SIG_ID');
      put_Uuid_Check('MI_0054', 'SIG_PARENT_ID');
      put_Uuid_Check('MI_0054', 'SIG_TYPE_ID');
      put_Uuid_Check('MI_0202', 'EXTERNAL_UUID');
      put_Uuid_Check('MI_0202', 'MESSAGE_UUID');
   $END

   put_Uuid_Check('MI_0600', 'EXTERNAL_UUID');
   put_Uuid_Check('MI_0600', 'MESSAGE_UUID');

   -- Удаляем объекты предыдущей редакции только после установки CHECK.
   FOR r IN (
      SELECT TRIGGER_NAME
        FROM USER_TRIGGERS
       WHERE TRIGGER_NAME IN (
          'T_BIU_MI_REQ__UUID', 'T_BIU_MI_RSP__UUID', 'T_BIU_MI_LOG__UUID',
          'T_BIU_MI_0600__UUID'
       )
          OR (&MI_UUID_STAGE_FULL = 1 AND TRIGGER_NAME IN (
             'T_BIU_MI_0007__UUID', 'T_BIU_MI_0054__UUID', 'T_BIU_MI_0202__UUID'
          ))
   )
   LOOP
      EXECUTE IMMEDIATE 'DROP TRIGGER ' || r.TRIGGER_NAME;
   END LOOP;
END;
/
