-- Oracle 12.1 / SQL*Plus smoke for the current stand mode.
-- RD_PKG.CreateBase and RD_PKG.Parsing are called. This test needs a fixture
-- that produces an RSD_OUTFILES row to prove the 607 -> 606 transaction.
--
-- Optional 607 fixture: a valid DOCUMENT_RECEIVED payload copied from a test
-- journal REQ_ID or read from an Oracle DIRECTORY. Use a unique filename.
-- Exercise 607 -> 606 if the new base has a single capture-ready outgoing file.
-- Specify the expected total count to check fixtures with 0, 1 or several files.
-- Optional standalone 606 -> 608 fixture: a prepared RSD_OUTFILES.ID,
-- committed in the fixture session, with UUIDs, filename and nonempty FILEBODY.
-- Use a BNP row to check registration of that FILE_TYPE.
-- This path can run with no incoming file or Oracle DIRECTORY.
--
-- Use an isolated test session with no pending DML and test data only.
-- The 608 callbacks are applied directly in Oracle. No live 606 send is needed.
-- The smoke rolls back MI/RSD data. Autonomous logs can persist.

SET SERVEROUTPUT ON SIZE UNLIMITED
SET FEEDBACK ON
SET VERIFY OFF
WHENEVER SQLERROR EXIT SQL.SQLCODE ROLLBACK

ACCEPT MI607_FILE CHAR DEFAULT '-' PROMPT '607 JSON filename on DB server, or - to skip [-]: '
ACCEPT MI607_DIRECTORY CHAR DEFAULT '-' PROMPT 'Oracle DIRECTORY for 607 JSON, or - [-]: '
ACCEPT MI607_SOURCE_REQ_ID NUMBER DEFAULT 0 PROMPT 'Saved test 607 REQ_ID to reuse JSON, or 0 [0]: '
ACCEPT MI607_DOCTYPE CHAR DEFAULT 'UNO' PROMPT '607 request docType [UNO]: '
ACCEPT MI607_OUTFILE_COUNT NUMBER DEFAULT -1 PROMPT 'Expected outgoing file count (-1 to inspect actual rows) [-1]: '
ACCEPT MI606_OUTFILE_ID NUMBER DEFAULT 0 PROMPT 'Prepared OUTFILE_ID for standalone 606 -> 608, or 0 [0]: '

DECLARE
   l_bfile         BFILE;
   l_body          BLOB;
   l_size          INTEGER;
   l_doc_type       RSD_BASES.FILE_TYPE%TYPE;
   l_file_name      RSD_BASES.FILE_NAME%TYPE;
   l_journal_name   MI_0600.CZIP_NAME%TYPE;
   l_original_req_uuid MI_REQ.ORIGINAL_REQ_UUID%TYPE := MI_Utils.uuid_V7;
   l_message_uuid   MI_REQ.MESSAGE_UUID%TYPE := MI_Utils.uuid_V7;
   l_task_id        RSD_BASES.TASKID%TYPE := MI_Utils.uuid_V7;
   l_doc_date       RSD_BASES.DOCDATE%TYPE := SYSDATE;

   l_req_id        MI_REQ.REQ_ID%TYPE;
   l_itm_id        MI_0600.ITM_ID%TYPE;
   l_base_id       RSD_BASES.ID%TYPE;
   l_file_type     RSD_BASES.FILE_TYPE%TYPE;
   l_parse_result  NUMBER;
   l_outfile_id    RSD_OUTFILES.ID%TYPE;
   l_source_req_id NUMBER := &&MI607_SOURCE_REQ_ID;
   l_direct_req_id MI_REQ.REQ_ID%TYPE;
   l_direct_itm_id MI_0600.ITM_ID%TYPE;
   l_expected_outfile_count NUMBER := &&MI607_OUTFILE_COUNT;
   l_prepared_outfile_id NUMBER := &&MI606_OUTFILE_ID;
   l_expected_id   RSD_OUTFILES.ID%TYPE;
   l_ret_code      NUMBER;
   l_ret_info      VARCHAR2(4000);

   l_count         PLS_INTEGER;
   l_journal_body  BLOB;

   PROCEDURE fail(p_message IN VARCHAR2) IS
   BEGIN
      RAISE_APPLICATION_ERROR(-20990, 'MI_0607 real business smoke: ' || p_message);
   END;

   PROCEDURE assert_true(p_ok IN BOOLEAN, p_message IN VARCHAR2) IS
   BEGIN
      IF p_ok IS NULL OR NOT p_ok THEN
         fail(p_message);
      END IF;
   END;

   FUNCTION is_Outfile_Ready(p_outfile_id IN RSD_OUTFILES.ID%TYPE)
      RETURN BOOLEAN
   IS
      l_task_id RSD_OUTFILES.TASKID%TYPE;
      l_doc_key RSD_OUTFILES.DOCKEY%TYPE;
   BEGIN
      SELECT TASKID, DOCKEY
        INTO l_task_id, l_doc_key
        FROM RSD_OUTFILES
       WHERE ID = p_outfile_id
         AND REC_STATE IS NOT NULL
         AND TRIM(FILENAME) IS NOT NULL
         AND DBMS_LOB.getlength(FILEBODY) > 0;

      RETURN MI_Utils.is_Uuid(l_task_id) AND MI_Utils.is_Uuid(l_doc_key);
   EXCEPTION
      WHEN NO_DATA_FOUND THEN
         RETURN FALSE;
   END is_Outfile_Ready;

   PROCEDURE assert_606_Rolled_Back(p_req_id IN MI_REQ.REQ_ID%TYPE, p_itm_id IN MI_0600.ITM_ID%TYPE)
   IS
      l_count PLS_INTEGER;
   BEGIN
      SELECT COUNT(*) INTO l_count FROM MI_REQ WHERE REQ_ID = p_req_id;
      assert_true(l_count = 0, '606 MI_REQ survived test rollback');
      SELECT COUNT(*) INTO l_count FROM MI_0600 WHERE ITM_ID = p_itm_id;
      assert_true(l_count = 0, '606 MI_0600 survived test rollback');
      SELECT COUNT(*) INTO l_count FROM MI_0600_F WHERE ITM_ID = p_itm_id;
      assert_true(l_count = 0, '606 MI_0600_F survived test rollback');
   END assert_606_Rolled_Back;

   PROCEDURE check_606_Document_Status(
      p_outfile_id IN RSD_OUTFILES.ID%TYPE,
      p_req_id     OUT MI_REQ.REQ_ID%TYPE,
      p_itm_id     OUT MI_0600.ITM_ID%TYPE
   )
   IS
      l_result          MI_ResultCtx.exec_Result_t;
      l_applied_req_id  MI_REQ.REQ_ID%TYPE;
      l_applied_itm_id  MI_0600.ITM_ID%TYPE;
      l_606_doc_key     RSD_OUTFILES.DOCKEY%TYPE;
      l_source_task_id   RSD_OUTFILES.TASKID%TYPE;
      l_source_name      RSD_OUTFILES.FILENAME%TYPE;
      l_source_file_type RSD_OUTFILES.FILE_TYPE%TYPE;
      l_saved_body       MI_0600.BZIP_DATA%TYPE;
      l_prepared_task   VARCHAR2(4000);
      l_prepared_key    VARCHAR2(4000);
      l_prepared_type   VARCHAR2(4000);
      l_prepared_error  VARCHAR2(4000);
      l_prepared_name   VARCHAR2(4000);
      l_prepared_body   BLOB;
      l_reply_uuid      MI_REQ.MESSAGE_UUID%TYPE := MI_Utils.uuid_V7;
      l_reply_time      TIMESTAMP WITH TIME ZONE := SYSTIMESTAMP;
      l_state           VARCHAR2(30);
      l_target_state    RSD_OUTFILES.REC_STATE%TYPE;
      l_source_state    RSD_OUTFILES.REC_STATE%TYPE;
      l_status_cd       MI_REQ.STATUS_CD%TYPE;
      l_current_msg     MI_0600.MESSAGE_UUID%TYPE;
      l_ires_code       MI_0600.IRES_CODE%TYPE;
      l_error_code      MI_0600.ERROR_CODE%TYPE;
      l_saved_time      MI_0600.TRES_TIME%TYPE;
      l_states CONSTANT SYS.ODCIVARCHAR2LIST :=
         SYS.ODCIVARCHAR2LIST('PROCESSED', 'ERROR_STATE', 'ERROR_INTERNAL', 'ERROR_PROCESSED', 'TEST_EXTERNAL_CODE');

      PROCEDURE apply_Status(p_doc_key IN VARCHAR2, p_time IN TIMESTAMP WITH TIME ZONE)
      IS
      BEGIN
         MI_0606_Api.apply_Document_Status(
            p_message_uuid  => l_reply_uuid,
            p_doc_key       => p_doc_key,
            p_state         => l_state,
            p_message       => NULL,
            p_response_time => p_time,
            p_req_id        => l_applied_req_id,
            p_itm_id        => l_applied_itm_id,
            p_ret_code      => l_ret_code,
            p_ret_info      => l_ret_info
         );
      END apply_Status;

   BEGIN
      MI_0606_Api.create_Request(
         p_outfile_id => p_outfile_id,
         p_req_id     => p_req_id,
         p_itm_id     => p_itm_id,
         p_ret_code   => l_ret_code,
         p_ret_info   => l_ret_info
      );
      assert_true(l_ret_code = MI_0606_Api.RET_OK AND p_req_id IS NOT NULL AND p_itm_id IS NOT NULL,
                  '606 capture failed: ' || l_ret_info);
      SELECT DOCKEY, TASKID, FILENAME, REC_STATE, FILE_TYPE
        INTO l_606_doc_key, l_source_task_id, l_source_name, l_source_state, l_source_file_type
        FROM RSD_OUTFILES
       WHERE ID = p_outfile_id;
      assert_true(l_source_state = '2', '606 capture did not set REC_STATE=2');

      MI_0606_Api.prepare_Send_Document(
         p_req_id     => p_req_id,
         p_task_id    => l_prepared_task,
         p_doc_key    => l_prepared_key,
         p_doc_type   => l_prepared_type,
         p_error_code => l_prepared_error,
         p_file_name  => l_prepared_name,
         p_file_body  => l_prepared_body,
         p_ret_code   => l_ret_code,
         p_ret_info   => l_ret_info
      );
      assert_true(l_ret_code = MI_0606_Api.RET_OK AND l_prepared_type = 'IMPOSSIBILITY_RESPONSE',
                  '606 prepared unexpected docType: ' || l_prepared_type || '; ' || l_ret_info);

      SELECT BZIP_DATA INTO l_saved_body FROM MI_0600 WHERE ITM_ID = p_itm_id AND REQ_ID = p_req_id;
      assert_true(MI_Utils.normalyze_Uuid(l_prepared_task) = MI_Utils.normalyze_Uuid(l_source_task_id)
                  AND MI_Utils.normalyze_Uuid(l_prepared_key) = MI_Utils.normalyze_Uuid(l_606_doc_key)
                  AND l_prepared_name = TRIM(l_source_name)
                  AND DBMS_LOB.compare(l_prepared_body, l_saved_body) = 0,
                  '606 preparation did not return the registered file');

      SAVEPOINT mi_0606_before_callback;

      -- Apply a terminal result while MI_REQ is still NEW and REC_STATE is 0.
      UPDATE RSD_OUTFILES SET REC_STATE = '0' WHERE ID = p_outfile_id;
      l_state := 'PROCESSED';
      apply_Status(LOWER(l_606_doc_key), l_reply_time);
      SELECT REC_STATE INTO l_source_state FROM RSD_OUTFILES WHERE ID = p_outfile_id;
      SELECT STATUS_CD INTO l_status_cd FROM MI_REQ WHERE REQ_ID = p_req_id;
      assert_true(l_ret_code = MI_0606_Api.RET_OK AND l_source_state = '3'
                  AND l_status_cd = MI_Request_Api.STATUS_DONE,
                  '606 result was not applied from NEW/REC_STATE=0: ' || l_ret_info);
      ROLLBACK TO mi_0606_before_callback;

      l_result := MI_Request_Api.take_For_Proc(p_req_id);
      assert_true(MI_ResultCtx.is_Success(l_result), 'cannot take 606 request: ' || l_result.result_code);
      l_result := MI_Request_Api.to_Sent(p_req_id);
      assert_true(MI_ResultCtx.is_Success(l_result), 'cannot mark 606 request SENT: ' || l_result.result_code);

      SAVEPOINT mi_0606_before_callback;

      FOR i IN 1 .. l_states.COUNT LOOP
         l_state := l_states(i);
         l_target_state := CASE l_state WHEN 'PROCESSED' THEN '3' ELSE 'A' END;
         apply_Status(LOWER(l_606_doc_key), l_reply_time);
         assert_true(l_ret_code = MI_0606_Api.RET_OK AND l_applied_req_id = p_req_id
                     AND l_applied_itm_id = p_itm_id, l_state || ' failed: ' || l_ret_info);

         apply_Status(UPPER(l_606_doc_key), l_reply_time + INTERVAL '1' MINUTE);
         assert_true(l_ret_code = MI_0606_Api.RET_ALREADY_APPLIED AND l_applied_req_id = p_req_id
                     AND l_applied_itm_id = p_itm_id, l_state || ' replay failed: ' || l_ret_info);

         SELECT REC_STATE INTO l_source_state FROM RSD_OUTFILES WHERE ID = p_outfile_id;
         SELECT STATUS_CD INTO l_status_cd FROM MI_REQ WHERE REQ_ID = p_req_id;
         SELECT MESSAGE_UUID, IRES_CODE, ERROR_CODE, TRES_TIME
           INTO l_current_msg, l_ires_code, l_error_code, l_saved_time
           FROM MI_0600 WHERE ITM_ID = p_itm_id;

         assert_true(l_source_state = l_target_state AND l_status_cd = MI_Request_Api.STATUS_DONE
                     AND l_current_msg = l_reply_uuid AND l_saved_time = l_reply_time,
                     'unexpected persisted 606 result for ' || l_state);
         IF l_state = 'PROCESSED' THEN
            assert_true(l_ires_code = MI_Item_Result_Api.RESPONSE_OK AND l_error_code IS NULL,
                        '606 journal should contain a successful result');
         ELSE
            assert_true(l_ires_code = MI_Item_Result_Api.RESPONSE_FAIL AND l_error_code = l_state,
                        '606 journal should contain ' || l_state);
         END IF;

         MI_0606_Api.create_Request(
            p_outfile_id => p_outfile_id,
            p_req_id     => l_applied_req_id,
            p_itm_id     => l_applied_itm_id,
            p_ret_code   => l_ret_code,
            p_ret_info   => l_ret_info
         );
         assert_true(l_ret_code = MI_0606_Api.RET_EXISTS AND l_applied_req_id = p_req_id
                     AND l_applied_itm_id = p_itm_id, l_state || ' capture replay failed: ' || l_ret_info);

         ROLLBACK TO mi_0606_before_callback;
      END LOOP;

      DBMS_OUTPUT.put_line('606 -> 608: PASS, states and replay; outfile_id='
                           || p_outfile_id || '; file_type=' || NVL(TRIM(l_source_file_type), '<NULL>'));
   END check_606_Document_Status;

   PROCEDURE check_607_Document_Received
   IS
      l_linked_req_id MI_REQ.REQ_ID%TYPE;
      l_linked_itm_id MI_0600.ITM_ID%TYPE;
   BEGIN
      SAVEPOINT mi_0607_before_receive;

      l_doc_type := UPPER(TRIM('&&MI607_DOCTYPE'));
      assert_true(l_expected_outfile_count >= -1 AND l_expected_outfile_count = TRUNC(l_expected_outfile_count),
                  'expected outgoing file count must be -1 or a nonnegative integer');

      IF l_source_req_id <> 0 THEN
         SELECT i.BZIP_DATA
           INTO l_body
           FROM MI_REQ r
           JOIN MI_0600 i ON i.REQ_ID = r.REQ_ID
          WHERE r.REQ_ID = l_source_req_id AND r.INF_ID = 607;
         l_size := DBMS_LOB.getlength(l_body);
         l_file_name := NVL(NULLIF(l_file_name, '-'), 'mi607-' || l_original_req_uuid || '.json');
      ELSE
         l_bfile := BFILENAME('&&MI607_DIRECTORY', l_file_name);
         assert_true(DBMS_LOB.fileexists(l_bfile) = 1,
                     'input BFILE does not exist or is not accessible');
         DBMS_LOB.fileopen(l_bfile, DBMS_LOB.file_readonly);
         l_size := DBMS_LOB.getlength(l_bfile);
         DBMS_LOB.createtemporary(l_body, TRUE);
         DBMS_LOB.loadfromfile(l_body, l_bfile, l_size);
         DBMS_LOB.fileclose(l_bfile);
      END IF;
      assert_true(l_size > 0, 'input file is empty');

      MI_0607_Api.process_Document_Received(
         p_original_req_uuid => l_original_req_uuid,
         p_message_uuid      => l_message_uuid,
         p_correlation_id    => NULL,
         p_task_id           => l_task_id,
         p_doc_type          => l_doc_type,
         p_doc_date          => l_doc_date,
         p_file_name         => l_file_name,
         p_file_body         => l_body,
         p_req_id            => l_req_id,
         p_itm_id            => l_itm_id,
         p_base_id           => l_base_id,
         p_file_type         => l_file_type,
         p_parse_result      => l_parse_result,
         p_ret_code          => l_ret_code,
         p_ret_info          => l_ret_info,
         p_inf_id            => 607,
         p_outfile_id        => l_outfile_id
      );

      DBMS_OUTPUT.put_line('ret_code=' || l_ret_code || '; ret_info=' || l_ret_info);
      DBMS_OUTPUT.put_line('req_id=' || l_req_id || '; itm_id=' || l_itm_id
         || '; base_id=' || l_base_id || '; parse_result=' || l_parse_result
         || '; outfile_id=' || l_outfile_id);

      assert_true(l_ret_code = MI_0607_Api.RET_OK,
                  'expected RET_OK, got ' || NVL(TO_CHAR(l_ret_code), '<NULL>')
                  || ': ' || l_ret_info);
      assert_true(l_req_id IS NOT NULL AND l_itm_id IS NOT NULL,
                  'MI journal IDs are missing');
      assert_true(l_base_id IS NOT NULL, 'CreateBase ID is missing');
      assert_true(l_parse_result IS NOT NULL, 'RD_PKG.Parsing result is missing');

      l_journal_name := 'MI_0607_' || LOWER(TRIM(l_original_req_uuid));

      SELECT COUNT(*)
        INTO l_count
        FROM MI_REQ
       WHERE REQ_ID = l_req_id
         AND INF_ID = 607
         AND STATUS_CD = MI_Request_Api.STATUS_DONE
         AND LOWER(TRIM(ORIGINAL_REQ_UUID)) = LOWER(l_original_req_uuid)
         AND LOWER(TRIM(MESSAGE_UUID)) = LOWER(l_message_uuid)
         AND LOWER(TRIM(CTAXREQ_ID)) = LOWER(l_task_id);
      assert_true(l_count = 1, 'MI_REQ is not the expected DONE request');

      SELECT BZIP_DATA
        INTO l_journal_body
        FROM MI_0600
       WHERE ITM_ID = l_itm_id
         AND REQ_ID = l_req_id
         AND CZIP_NAME = l_journal_name
         AND LOWER(TRIM(MESSAGE_UUID)) = LOWER(l_message_uuid)
         AND IRES_CODE = MI_Item_Result_Api.RESPONSE_OK
         AND ERROR_CODE IS NULL
         AND TRES_TIME IS NOT NULL
         AND IZIP_SIZE = l_size
         AND IZIP_FILES_COUNT = 1;

      assert_true(DBMS_LOB.compare(l_journal_body, l_body) = 0,
                  'stored MI_0600 payload differs from source bytes');

      SELECT COUNT(*)
        INTO l_count
        FROM MI_0600_F
       WHERE ITM_ID = l_itm_id
         AND CZIP_FILE_NAME = l_file_name;
      assert_true(l_count = 1, 'MI_0600_F filename missing');

      SELECT COUNT(*)
        INTO l_count
        FROM MI_0600_F
       WHERE ITM_ID = l_itm_id;
      assert_true(l_count = 1, 'MI_0600_F contains unexpected filenames');

      SELECT COUNT(*)
        INTO l_count
        FROM RSD_BASES
       WHERE ID = l_base_id
         AND TASKID = l_task_id
         AND DECODE(UPPER(TRIM(FILE_TYPE)), UPPER(TRIM(l_file_type)), 1, 0) = 1
         AND FILE_NAME = l_file_name
         AND DOCDATE = l_doc_date;
      assert_true(l_count = 1, 'RSD_BASES metadata missing');

      SELECT COUNT(*), MIN(ID)
        INTO l_count, l_expected_id
        FROM RSD_OUTFILES
       WHERE PID = l_base_id;
      assert_true(l_expected_outfile_count = -1 OR l_count = l_expected_outfile_count,
                  'fixture outgoing file count=' || l_count || ', expected=' || l_expected_outfile_count);
      IF l_count = 1 THEN
         assert_true(l_outfile_id = l_expected_id, 'expected actual row ID in p_outfile_id');
         IF is_Outfile_Ready(l_outfile_id) THEN
            check_606_Document_Status(l_outfile_id, l_linked_req_id, l_linked_itm_id);
         ELSIF l_expected_outfile_count = 1 THEN
            fail('607 -> 606 fixture has incomplete outgoing file: outfile_id=' || l_outfile_id);
         ELSE
            DBMS_OUTPUT.put_line('607 -> 606: NOT_RUN, outgoing file is not capture-ready; outfile_id=' || l_outfile_id);
         END IF;
      ELSE
         assert_true(l_outfile_id IS NULL, 'expected NULL p_outfile_id without a unique outgoing file');
         DBMS_OUTPUT.put_line('607 -> 606: NOT_RUN, outgoing files=' || l_count);
      END IF;

      ROLLBACK TO mi_0607_before_receive;

      -- Verify rollback actually removes the newly created rows.
      SELECT COUNT(*) INTO l_count FROM MI_REQ WHERE REQ_ID = l_req_id;
      assert_true(l_count = 0, 'MI_REQ survived test rollback');

      SELECT COUNT(*) INTO l_count FROM MI_0600 WHERE ITM_ID = l_itm_id;
      assert_true(l_count = 0, 'MI_0600 survived test rollback');

      SELECT COUNT(*) INTO l_count FROM MI_0600_F WHERE ITM_ID = l_itm_id;
      assert_true(l_count = 0, 'MI_0600_F survived test rollback');

      SELECT COUNT(*) INTO l_count FROM RSD_BASES WHERE ID = l_base_id;
      assert_true(l_count = 0, 'RSD_BASES survived test rollback');

      SELECT COUNT(*) INTO l_count FROM RSD_OUTFILES WHERE PID = l_base_id;
      assert_true(l_count = 0, 'RSD_OUTFILES survived test rollback');

      DBMS_OUTPUT.put_line('607 CreateBase, Parsing, journal, outgoing file lookup and rollback: PASS');
      IF l_linked_req_id IS NOT NULL THEN
         assert_606_Rolled_Back(l_linked_req_id, l_linked_itm_id);
         DBMS_OUTPUT.put_line('607 -> 606: PASS, 606 prepared before COMMIT and both requests rolled back');
      END IF;
   END check_607_Document_Received;

BEGIN
   SAVEPOINT mi_0607_real_smoke;

   DBMS_OUTPUT.put_line('docType comparison: NOT_RUN (disabled on this stand)');
   l_file_name := TRIM('&&MI607_FILE');
   IF l_source_req_id = 0 AND (l_file_name IS NULL OR l_file_name = '-') THEN
      DBMS_OUTPUT.put_line('607 CreateBase and 607 -> 606: NOT_RUN, no incoming fixture');
   ELSE
      check_607_Document_Received;
   END IF;

   assert_true(l_prepared_outfile_id >= 0 AND l_prepared_outfile_id = TRUNC(l_prepared_outfile_id),
               'prepared OUTFILE_ID must be 0 or a positive integer');
   IF l_prepared_outfile_id = 0 THEN
      DBMS_OUTPUT.put_line('Standalone 606 -> 608: NOT_RUN, no prepared OUTFILE_ID');
   ELSE
      -- The 607 branch has already rolled back. Only the precommitted fixture must survive.
      COMMIT;
      SAVEPOINT mi_0607_real_smoke;
      DECLARE
         l_original_state RSD_OUTFILES.REC_STATE%TYPE;
         l_restored_state RSD_OUTFILES.REC_STATE%TYPE;
      BEGIN
         assert_true(is_Outfile_Ready(l_prepared_outfile_id), 'invalid committed fixture: ' || l_prepared_outfile_id);
         SELECT REC_STATE INTO l_original_state FROM RSD_OUTFILES WHERE ID = l_prepared_outfile_id;
         check_606_Document_Status(l_prepared_outfile_id, l_direct_req_id, l_direct_itm_id);
         ROLLBACK TO mi_0607_real_smoke;
         assert_606_Rolled_Back(l_direct_req_id, l_direct_itm_id);
         SELECT REC_STATE INTO l_restored_state FROM RSD_OUTFILES WHERE ID = l_prepared_outfile_id;
         assert_true(l_restored_state = l_original_state, 'direct 606 did not restore REC_STATE');
         DBMS_OUTPUT.put_line('Direct 606: PASS, committed source registered and prepared');
      END;
   END IF;

   IF l_body IS NOT NULL AND DBMS_LOB.istemporary(l_body) = 1 THEN
      DBMS_LOB.freetemporary(l_body);
   END IF;

EXCEPTION
   WHEN OTHERS THEN
      -- Cleanup must not mask the original business/Oracle exception.
      BEGIN
         IF l_bfile IS NOT NULL AND DBMS_LOB.fileisopen(l_bfile) = 1 THEN
            DBMS_LOB.fileclose(l_bfile);
         END IF;
      EXCEPTION
         WHEN OTHERS THEN
            DBMS_OUTPUT.put_line('WARNING: BFILE cleanup failed: ' || SQLERRM);
      END;

      BEGIN
         ROLLBACK TO mi_0607_real_smoke;
      EXCEPTION
         WHEN OTHERS THEN
            DBMS_OUTPUT.put_line('WARNING: ROLLBACK TO SAVEPOINT FAILED: ' || SQLERRM);
      END;

      BEGIN
         IF l_body IS NOT NULL AND DBMS_LOB.istemporary(l_body) = 1 THEN
            DBMS_LOB.freetemporary(l_body);
         END IF;
      EXCEPTION
         WHEN OTHERS THEN
            DBMS_OUTPUT.put_line('WARNING: temporary BLOB cleanup failed: ' || SQLERRM);
      END;

      RAISE;
END;
/

UNDEFINE MI607_FILE
UNDEFINE MI607_DIRECTORY
UNDEFINE MI607_SOURCE_REQ_ID
UNDEFINE MI607_DOCTYPE
UNDEFINE MI607_OUTFILE_COUNT
UNDEFINE MI606_OUTFILE_ID
