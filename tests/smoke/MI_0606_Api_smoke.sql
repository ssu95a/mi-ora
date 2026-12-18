SET SERVEROUTPUT ON SIZE UNLIMITED
SET FEEDBACK ON
SET VERIFY OFF

PROMPT ============================================================
PROMPT MI_0606_Api smoke test
PROMPT ============================================================

DECLARE
   l_error_result  MI_ResultCtx.exec_Result_t;

   l_req_id        MI_REQ.REQ_ID%TYPE;
   l_itm_id        MI_0600.ITM_ID%TYPE;
   l_missing_id    MI_REQ.REQ_ID%TYPE;

   l_task_id       VARCHAR2(4000);
   l_doc_key       VARCHAR2(4000);
   l_doc_type      VARCHAR2(4000);
   l_error_code    VARCHAR2(4000);
   l_file_name     VARCHAR2(4000);
   l_file_body     BLOB;

   l_ret_code      NUMBER;
   l_ret_info      VARCHAR2(4000);
   l_argument_cnt  PLS_INTEGER;
   l_abi_match_cnt PLS_INTEGER;


   PROCEDURE fail (
      p_message IN VARCHAR2
   )
   IS
   BEGIN
      RAISE_APPLICATION_ERROR(
         -20990,
         'MI_0606_Api smoke test failed: ' || p_message
      );
   END fail;


   PROCEDURE assert_True (
      p_condition IN BOOLEAN,
      p_message   IN VARCHAR2
   )
   IS
   BEGIN
      IF p_condition IS NULL OR NOT p_condition THEN
         fail(p_message);
      END IF;
   END assert_True;


   PROCEDURE assert_Invalid_Outfile_Id(p_outfile_id IN NUMBER)
   IS
   BEGIN
      MI_0606_Api.send_Document(
         p_outfile_id => p_outfile_id,
         p_req_id     => l_req_id,
         p_ret_code   => l_ret_code,
         p_ret_info   => l_ret_info
      );

      assert_True(
         l_req_id IS NULL
         AND l_ret_code = MI_0606_Api.RET_FAIL
         AND INSTR(l_ret_info, 'MI_0606_SEND_DOCUMENT_INVALID_OUTFILE_ID:') = 1,
         'send_Document returned unexpected result for OUTFILE_ID=' || NVL(TO_CHAR(p_outfile_id), '<NULL>')
         || '; result=' || l_ret_info
      );
   END assert_Invalid_Outfile_Id;


   PROCEDURE check_Submitted_Doc_Key_Case
   IS
      l_result         MI_ResultCtx.exec_Result_t;
      l_fixture_req_id MI_REQ.REQ_ID%TYPE;
      l_fixture_itm_id MI_0600.ITM_ID%TYPE;
      l_request_uuid   MI_REQ.EXTERNAL_UUID%TYPE;
      l_status_cd      MI_REQ.STATUS_CD%TYPE;
      l_error_code     MI_0600.ERROR_CODE%TYPE;
      l_message_uuid   MI_REQ.MESSAGE_UUID%TYPE := MI_Utils.uuid_V7;
      l_mixed_doc_key  MI_0600.EXTERNAL_UUID%TYPE :=
         'AbCdEf' || SUBSTR(MI_Utils.uuid_V7, 7);
   BEGIN
      SAVEPOINT mi_0606_doc_key_smoke;

      l_result := MI_Request_Api.create_Request(p_inf_id => 606);
      assert_True(MI_ResultCtx.is_Success(l_result), 'cannot create 606 fixture: ' || l_result.result_code);
      l_fixture_req_id := TO_NUMBER(l_result.parameters('req_id'));
      l_request_uuid   := l_result.parameters('external_uuid');

      INSERT INTO MI_0600 (
         EXTERNAL_UUID, REQ_ID, CZIP_NAME, BZIP_DATA,
         IZIP_SIZE, IZIP_FILES_COUNT, ICREATE_TYPE
      )
      VALUES (
         LOWER(l_mixed_doc_key), l_fixture_req_id, 'MI_0606_SMOKE_' || l_mixed_doc_key, EMPTY_BLOB(),
         0, 1, 1
      )
      RETURNING ITM_ID INTO l_fixture_itm_id;

      BEGIN
         MI_0606_Api.apply_Document_Submitted(
            p_request_uuid  => l_request_uuid,
            p_message_uuid  => l_message_uuid,
            p_doc_key       => '0' || SUBSTR(l_mixed_doc_key, 2),
            p_status        => 'SUCCESS',
            p_response_time => SYSTIMESTAMP,
            p_req_id        => l_req_id,
            p_itm_id        => l_itm_id,
            p_ret_code      => l_ret_code,
            p_ret_info      => l_ret_info
         );
         fail('DOCUMENT_SUBMITTED accepted a different docKey');
      EXCEPTION
         WHEN MI_ResultCtx.result_Failed_Exc THEN
            l_result := MI_ResultCtx.current_Result;
            assert_True(l_result.result_code = 'MI_0606_DOC_KEY_MISMATCH',
                        'unexpected error for a different docKey: ' || l_result.result_code);
      END;

      MI_0606_Api.apply_Document_Submitted(
         p_request_uuid  => l_request_uuid,
         p_message_uuid  => l_message_uuid,
         p_doc_key       => l_mixed_doc_key,
         p_status        => 'SUCCESS',
         p_response_time => SYSTIMESTAMP,
         p_req_id        => l_req_id,
         p_itm_id        => l_itm_id,
         p_ret_code      => l_ret_code,
         p_ret_info      => l_ret_info
      );
      assert_True(
         l_ret_code = MI_0606_Api.RET_OK AND l_req_id = l_fixture_req_id AND l_itm_id = l_fixture_itm_id,
         'DOCUMENT_SUBMITTED did not accept mixed-case docKey: ' || l_ret_info
      );
      SELECT STATUS_CD INTO l_status_cd FROM MI_REQ WHERE REQ_ID = l_fixture_req_id;
      assert_True(l_status_cd = MI_Request_Api.STATUS_NEW, 'ACK changed request status');

      MI_0606_Api.apply_Document_Submitted(
         p_request_uuid  => l_request_uuid,
         p_message_uuid  => l_message_uuid,
         p_doc_key       => l_mixed_doc_key,
         p_status        => 'TEST_EXTERNAL_CODE',
         p_response_time => SYSTIMESTAMP,
         p_req_id        => l_req_id,
         p_itm_id        => l_itm_id,
         p_ret_code      => l_ret_code,
         p_ret_info      => l_ret_info
      );
      SELECT STATUS_CD INTO l_status_cd FROM MI_REQ WHERE REQ_ID = l_fixture_req_id;
      SELECT ERROR_CODE INTO l_error_code FROM MI_0600 WHERE ITM_ID = l_fixture_itm_id;
      assert_True(l_ret_code = MI_0606_Api.RET_OK AND l_status_cd = MI_Request_Api.STATUS_DONE
                  AND l_error_code = 'TEST_EXTERNAL_CODE', 'custom DOCUMENT_SUBMITTED code was not stored: ' || l_ret_info);

      ROLLBACK TO mi_0606_doc_key_smoke;
   EXCEPTION
      WHEN OTHERS THEN
         ROLLBACK TO mi_0606_doc_key_smoke;
         RAISE;
   END check_Submitted_Doc_Key_Case;


BEGIN
   DBMS_OUTPUT.put_line('1. package version');

   assert_True(
      MI_0606_Api.get_Version IS NOT NULL,
      'get_Version returned NULL'
   );

   DBMS_OUTPUT.put_line('   OK');


   ---------------------------------------------------------------------------
   DBMS_OUTPUT.put_line('2. capture JDBC boundary contains four OUT arguments');

   SELECT COUNT(*)
     INTO l_argument_cnt
     FROM USER_ARGUMENTS
    WHERE PACKAGE_NAME = 'MI_0606_API'
      AND OBJECT_NAME = 'CAPTURE_PENDING'
      AND DATA_LEVEL = 0
      AND IN_OUT = 'OUT'
      AND ARGUMENT_NAME IN (
             'P_CAPTURED_COUNT',
             'P_SKIPPED_COUNT',
             'P_RET_CODE',
             'P_RET_INFO'
          );

   assert_True(
      l_argument_cnt = 4,
      'capture_Pending JDBC OUT contract is incomplete; count='
      || l_argument_cnt
   );

   DBMS_OUTPUT.put_line('   OK');


   ---------------------------------------------------------------------------
   DBMS_OUTPUT.put_line('3. NULL source id returns RET_NO_DATA');

   MI_0606_Api.create_Request(
      p_outfile_id => NULL,
      p_req_id     => l_req_id,
      p_itm_id     => l_itm_id,
      p_ret_code   => l_ret_code,
      p_ret_info   => l_ret_info
   );

   assert_True(
      l_ret_code = MI_0606_Api.RET_NO_DATA,
      'NULL source id ret_code=' || NVL(TO_CHAR(l_ret_code), '<NULL>')
   );

   assert_True(
      l_req_id IS NULL AND l_itm_id IS NULL,
      'NULL source id returned request/item identity'
   );

   DBMS_OUTPUT.put_line('   OK');


   ---------------------------------------------------------------------------
   DBMS_OUTPUT.put_line('4. missing request returns RET_NO_DATA');

   SELECT NVL(MIN(REQ_ID), 0) - 1
     INTO l_missing_id
     FROM MI_REQ;

   MI_0606_Api.prepare_Send_Document(
      p_req_id     => l_missing_id,
      p_task_id    => l_task_id,
      p_doc_key    => l_doc_key,
      p_doc_type   => l_doc_type,
      p_error_code => l_error_code,
      p_file_name  => l_file_name,
      p_file_body  => l_file_body,
      p_ret_code   => l_ret_code,
      p_ret_info   => l_ret_info
   );

   assert_True(
      l_ret_code = MI_0606_Api.RET_NO_DATA,
      'missing request ret_code=' || NVL(TO_CHAR(l_ret_code), '<NULL>')
   );

   assert_True(
      l_task_id IS NULL
      AND l_doc_key IS NULL
      AND l_doc_type IS NULL
      AND l_error_code IS NULL
      AND l_file_name IS NULL
      AND l_file_body IS NULL,
      'missing request returned SEND_DOCUMENT data'
   );

   DBMS_OUTPUT.put_line('   OK');


   ---------------------------------------------------------------------------
   DBMS_OUTPUT.put_line('5. invalid protocol input raises named technical error');

   MI_ResultCtx.clear_Current;

   BEGIN
      MI_0606_Api.apply_Document_Status(
         p_message_uuid  => 'not-a-uuid',
         p_doc_key       => MI_Utils.uuid_V7,
         p_state         => 'PROCESSED',
         p_message       => NULL,
         p_response_time => SYSTIMESTAMP,
         p_req_id        => l_req_id,
         p_itm_id        => l_itm_id,
         p_ret_code      => l_ret_code,
         p_ret_info      => l_ret_info
      );

      fail('invalid message UUID was accepted');

   EXCEPTION
      WHEN MI_ResultCtx.result_Failed_Exc THEN
         l_error_result := MI_ResultCtx.current_Result;

         assert_True(
            l_error_result.result_code = 'MI_0606_INVALID_MESSAGE_UUID',
            'unexpected validation result_code='
            || NVL(l_error_result.result_code, '<NULL>')
         );
   END;

   DBMS_OUTPUT.put_line('   OK');


   ---------------------------------------------------------------------------
   DBMS_OUTPUT.put_line('6. NULL DOCUMENT_STATUS state is rejected');

   MI_ResultCtx.clear_Current;

   BEGIN
      MI_0606_Api.apply_Document_Status(
         p_message_uuid  => MI_Utils.uuid_V7,
         p_doc_key       => MI_Utils.uuid_V7,
         p_state         => NULL,
         p_message       => NULL,
         p_response_time => SYSTIMESTAMP,
         p_req_id        => l_req_id,
         p_itm_id        => l_itm_id,
         p_ret_code      => l_ret_code,
         p_ret_info      => l_ret_info
      );

      fail('NULL DOCUMENT_STATUS state was accepted');

   EXCEPTION
      WHEN MI_ResultCtx.result_Failed_Exc THEN
         l_error_result := MI_ResultCtx.current_Result;

         assert_True(
            l_error_result.result_code =
               'MI_0606_UNSUPPORTED_DOCUMENT_STATE',
            'unexpected NULL-state result_code='
            || NVL(l_error_result.result_code, '<NULL>')
         );
   END;

   DBMS_OUTPUT.put_line('   OK');


   ---------------------------------------------------------------------------
   DBMS_OUTPUT.put_line('7. send_Document JDBC ABI');

   SELECT COUNT(*),
          COUNT(CASE
                   WHEN POSITION = 1 AND ARGUMENT_NAME = 'P_OUTFILE_ID'
                        AND IN_OUT = 'IN' AND DATA_TYPE = 'NUMBER' THEN 1
                   WHEN POSITION = 2 AND ARGUMENT_NAME = 'P_REQ_ID'
                        AND IN_OUT = 'OUT' AND DATA_TYPE = 'NUMBER' THEN 1
                   WHEN POSITION = 3 AND ARGUMENT_NAME = 'P_RET_CODE'
                        AND IN_OUT = 'OUT' AND DATA_TYPE = 'NUMBER' THEN 1
                   WHEN POSITION = 4 AND ARGUMENT_NAME = 'P_RET_INFO'
                        AND IN_OUT = 'OUT' AND DATA_TYPE = 'VARCHAR2' THEN 1
                END)
     INTO l_argument_cnt, l_abi_match_cnt
     FROM USER_ARGUMENTS
    WHERE PACKAGE_NAME = 'MI_0606_API'
      AND OBJECT_NAME = 'SEND_DOCUMENT'
      AND DATA_LEVEL = 0;

   assert_True(l_argument_cnt = 4 AND l_abi_match_cnt = 4,
               'unexpected send_Document JDBC arguments');

   DBMS_OUTPUT.put_line('   OK');

   ---------------------------------------------------------------------------
   DBMS_OUTPUT.put_line('8. send_Document rejects NULL OUTFILE_ID before calling the bus');
   assert_Invalid_Outfile_Id(NULL);
   DBMS_OUTPUT.put_line('   OK');

   ---------------------------------------------------------------------------
   DBMS_OUTPUT.put_line('9. DOCUMENT_SUBMITTED matches UUID docKey regardless of letter case');
   check_Submitted_Doc_Key_Case;
   DBMS_OUTPUT.put_line('   OK');

   DBMS_OUTPUT.put_line('MI_0606_Api smoke test passed');
END;
/
