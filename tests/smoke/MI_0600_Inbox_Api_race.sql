-- SQL*Plus, test database, two sessions in the same schema.
-- Run @tests/smoke/MI_0600_Inbox_Api_race.sql <fresh-uuid> A C in session A.
-- At the pause run the same command with B C in session B (same UUID).
-- B must wait for A. Press Enter in A so A commits. B must report RET_EXISTS.
-- Repeat with a different UUID and roles A R / B R to exercise MESSAGE_UUID
-- fallback and verify that B registers after A rolls back.
-- Session B cleans up the committed test rows in case C on success.

SET SERVEROUTPUT ON SIZE UNLIMITED
SET VERIFY OFF
WHENEVER SQLERROR EXIT SQL.SQLCODE ROLLBACK

VARIABLE req_id NUMBER
VARIABLE itm_id NUMBER

DECLARE
   c_zip CONSTANT RAW(118) := HEXTORAW(
        '504B03041400000000000000210012006154060000000600000007000000646F632E786D6C3C646F632F3E'
     || '504B0102140314000000000000002100120061540600000006000000070000000000000000000000800100000000646F632E786D6C'
     || '504B05060000000001000100350000002B0000000000'
   );
   l_zip           BLOB;
   l_key           VARCHAR2(36) := LOWER('&1');
   l_role          CHAR(1)      := UPPER('&2');
   l_outcome       CHAR(1)      := UPPER('&3');
   l_archive_name  MI_0600.CZIP_NAME%TYPE;
   l_original_uuid MI_REQ.ORIGINAL_REQ_UUID%TYPE;
   l_message_uuid  MI_REQ.MESSAGE_UUID%TYPE;
   l_ret_code      NUMBER;
   l_ret_info      VARCHAR2(4000);
   l_saved_count   NUMBER;
   l_expected_code NUMBER := MI_0600_Api.RET_OK;
   l_matches       PLS_INTEGER;
BEGIN
   IF l_key IS NULL OR NOT MI_Utils.is_Uuid(l_key)
      OR l_role IS NULL OR l_role NOT IN ('A', 'B')
      OR l_outcome IS NULL OR l_outcome NOT IN ('C', 'R')
   THEN
      RAISE_APPLICATION_ERROR(-20990, 'Expected a fresh UUID, role A/B and outcome C/R');
   END IF;

   -- Different archive names force the delivery key to arbitrate the race.
   l_archive_name := 'MI_0600_RACE_' || l_role || '_' || l_key || '.zip';
   IF l_outcome = 'C' THEN
      l_original_uuid := l_key;
      l_message_uuid := MI_Utils.uuid_V7;
      IF l_role = 'B' THEN
         l_expected_code := MI_0600_Api.RET_EXISTS;
      END IF;
   ELSE
      l_message_uuid := l_key;
   END IF;

   DBMS_LOB.createtemporary(l_zip, TRUE);
   DBMS_LOB.writeappend(l_zip, UTL_RAW.LENGTH(c_zip), c_zip);
   MI_0600_Inbox_Api.receive_Archive(
      602, l_archive_name, l_zip, UTL_RAW.LENGTH(c_zip), 1,
      SYS.ODCIVARCHAR2LIST('doc.xml'), l_original_uuid, l_message_uuid,
      :req_id, :itm_id, l_saved_count, l_ret_code, l_ret_info
   );
   DBMS_LOB.freetemporary(l_zip);

   IF l_ret_code IS NULL OR l_ret_code <> l_expected_code
      OR :req_id IS NULL OR :itm_id IS NULL OR l_saved_count IS NULL OR l_saved_count <> 1
   THEN
      RAISE_APPLICATION_ERROR(-20990, 'Unexpected race result: ' || l_ret_info);
   END IF;

   SELECT COUNT(*) INTO l_matches
     FROM MI_REQ
    WHERE INF_ID = 602 AND LOWER(COALESCE(TRIM(ORIGINAL_REQ_UUID), TRIM(MESSAGE_UUID))) = l_key;
   IF l_matches <> 1 THEN
      RAISE_APPLICATION_ERROR(-20990, 'Expected one request for the delivery key');
   END IF;

   DBMS_OUTPUT.put_line('role=' || l_role || ' code=' || l_ret_code
                       || ' req_id=' || :req_id || ' itm_id=' || :itm_id);
END;
/

-- Only A pauses. SQL*Plus runs the selected command using substitution.
COLUMN wait_cmd NEW_VALUE wait_cmd NOPRINT
SELECT CASE UPPER('&2') WHEN 'A' THEN 'PAUSE Start session B and wait until it blocks, then press Enter.'
       ELSE 'PROMPT Session B finished' END AS wait_cmd FROM DUAL;
&wait_cmd

BEGIN
   IF UPPER('&2') = 'A' AND UPPER('&3') = 'C' THEN
      COMMIT;
   ELSIF UPPER('&2') = 'B' AND UPPER('&3') = 'C' THEN
      DELETE FROM MI_0600
       WHERE ITM_ID = :itm_id AND REQ_ID = :req_id
         AND CZIP_NAME = 'MI_0600_RACE_A_' || LOWER('&1') || '.zip';
      IF SQL%ROWCOUNT <> 1 THEN
         RAISE_APPLICATION_ERROR(-20990, 'Repeat did not return the archive registered by A');
      END IF;
      DELETE FROM MI_REQ WHERE REQ_ID = :req_id AND INF_ID = 602 AND ORIGINAL_REQ_UUID = LOWER('&1');
      IF SQL%ROWCOUNT <> 1 THEN
         RAISE_APPLICATION_ERROR(-20990, 'Repeat did not return the request registered by A');
      END IF;
      COMMIT;
   ELSE
      ROLLBACK;
   END IF;
   DBMS_OUTPUT.put_line('MI_0600_Inbox_Api race role ' || UPPER('&2') || ' PASSED');
END;
/
