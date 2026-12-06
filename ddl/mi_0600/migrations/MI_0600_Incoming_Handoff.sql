-- Oracle 12.1. Apply before ddl/apply-code.sql.
-- Historic rows remain outside the incoming queue.

DECLARE
   l_exists PLS_INTEGER;
BEGIN
   SELECT COUNT(*)
     INTO l_exists
     FROM USER_TAB_COLUMNS
    WHERE TABLE_NAME = 'MI_0600'
      AND COLUMN_NAME = 'READY_AT';

   IF l_exists = 0 THEN
      EXECUTE IMMEDIATE 'ALTER TABLE MI_0600 ADD (READY_AT TIMESTAMP WITH LOCAL TIME ZONE)';
   END IF;

   SELECT COUNT(*)
     INTO l_exists
     FROM USER_TAB_COLUMNS
    WHERE TABLE_NAME = 'MI_0600'
      AND COLUMN_NAME = 'TAKEN_AT';

   IF l_exists = 0 THEN
      EXECUTE IMMEDIATE 'ALTER TABLE MI_0600 ADD (TAKEN_AT TIMESTAMP WITH LOCAL TIME ZONE)';
   END IF;

   SELECT COUNT(*)
     INTO l_exists
     FROM USER_INDEXES
    WHERE INDEX_NAME = 'I_MI_0600__INCOMING';

   IF l_exists = 0 THEN
      EXECUTE IMMEDIATE 'CREATE INDEX I_MI_0600__INCOMING ON MI_0600 (TAKEN_AT, READY_AT) TABLESPACE INDEXES';
   END IF;
END;
/

COMMENT ON COLUMN MI_0600.READY_AT IS 'Время публикации входящего ZIP для бизнес-модуля';
COMMENT ON COLUMN MI_0600.TAKEN_AT IS 'Время передачи входящего ZIP бизнес-модулю';

-- Only 602/604/612 with a delivery UUID are indexed. The leading column
-- also serves the duplicate lookup in MI_0600_Api.
-- ORA-01452 on an existing schema requires reconciliation of duplicate
-- delivery keys before deploying the new package.
DECLARE
   l_exists PLS_INTEGER;
BEGIN
   SELECT COUNT(*)
     INTO l_exists
     FROM USER_INDEXES
    WHERE INDEX_NAME = 'U_MI_REQ__0600_DELIVERY';

   IF l_exists = 0 THEN
      EXECUTE IMMEDIATE q'[
         CREATE UNIQUE INDEX U_MI_REQ__0600_DELIVERY ON MI_REQ (
            CASE WHEN INF_ID IN (602, 604, 612)
                 THEN LOWER(COALESCE(TRIM(ORIGINAL_REQ_UUID), TRIM(MESSAGE_UUID))) END,
            CASE WHEN INF_ID IN (602, 604, 612)
                    AND COALESCE(TRIM(ORIGINAL_REQ_UUID), TRIM(MESSAGE_UUID)) IS NOT NULL
                 THEN INF_ID END
         ) TABLESPACE INDEXES
      ]';
   END IF;
END;
/
