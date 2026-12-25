-- Oracle 12.1. Requires MI_0054 and MI_INF entries for 54 and 56.
-- Use an existing response sig_id so no test publishes a signal.
SET SERVEROUTPUT ON SIZE UNLIMITED
WHENEVER SQLERROR EXIT SQL.SQLCODE ROLLBACK

DECLARE
   c_sig_type CONSTANT MI_0054.SIG_TYPE_ID%TYPE := '65365cdb-243e-4feb-a759-f8f133e3df58';

   l_original_uuid  MI_REQ.ORIGINAL_REQ_UUID%TYPE := 'ab' || SUBSTR(MI_Utils.uuid_V7, 3);
   l_parent_sig_id  MI_0054.SIG_ID%TYPE := 'cd' || SUBSTR(MI_Utils.uuid_V7, 3);
   l_other_sig_id   MI_0054.SIG_ID%TYPE := 'ef' || SUBSTR(MI_Utils.uuid_V7, 3);
   l_message_uuid   MI_REQ.MESSAGE_UUID%TYPE := 'ab' || SUBSTR(MI_Utils.uuid_V7, 3);
   l_correlation_id MI_REQ.CORRELATION_ID%TYPE := 'cd' || SUBSTR(MI_Utils.uuid_V7, 3);
   l_rejected_uuid  MI_REQ.ORIGINAL_REQ_UUID%TYPE := MI_Utils.uuid_V7;
   l_rejected_sig   MI_0054.SIG_ID%TYPE := MI_Utils.uuid_V7;
   l_empty_payload  CLOB;
   l_payload        CLOB := TO_CLOB('{"fixture":true}');
   l_result         MI_ResultCtx.exec_Result_t;
   l_parent_req_id  MI_REQ.REQ_ID%TYPE;
   l_other_req_id   MI_REQ.REQ_ID%TYPE;
   l_req_id         MI_REQ.REQ_ID%TYPE;
   l_itm_id         MI_0054.ITM_ID%TYPE;
   l_ret_code       NUMBER;
   l_ret_info       VARCHAR2(4000);
   l_count          PLS_INTEGER;

   PROCEDURE assert_True(p_condition IN BOOLEAN, p_info IN VARCHAR2)
   IS
   BEGIN
      IF p_condition IS NULL OR NOT p_condition THEN
         RAISE_APPLICATION_ERROR(-20990, 'MI_0054 smoke: ' || p_info);
      END IF;
   END assert_True;

   PROCEDURE assert_Receive_Rejected(
      p_original_req_uuid IN VARCHAR2,
      p_sig_id            IN VARCHAR2,
      p_payload           IN CLOB,
      p_expected_code     IN VARCHAR2,
      p_duplicate_key     IN VARCHAR2 DEFAULT NULL
   )
   IS
   BEGIN
      MI_0054_Api.apply_Signal_Received(
         p_original_req_uuid => p_original_req_uuid,
         p_message_uuid      => MI_Utils.uuid_V7,
         p_correlation_id    => NULL,
         p_sig_type_id       => c_sig_type,
         p_sig_id            => p_sig_id,
         p_sig_dt            => SYSTIMESTAMP,
         p_sig_payload       => p_payload,
         p_req_id            => l_req_id,
         p_itm_id            => l_itm_id,
         p_ret_code          => l_ret_code,
         p_ret_info          => l_ret_info
      );

      assert_True(
         l_ret_code = -1 AND l_req_id IS NULL AND l_itm_id IS NULL
         AND INSTR(l_ret_info, p_expected_code || ':') = 1
         AND (p_duplicate_key IS NULL OR INSTR(l_ret_info, '"' || p_duplicate_key || '"') > 0),
         'expected ' || p_expected_code || ', got ' || l_ret_info
      );
   END assert_Receive_Rejected;

   PROCEDURE assert_Response_Rejected(
      p_parent_id     IN VARCHAR2,
      p_expected_code IN VARCHAR2
   )
   IS
   BEGIN
      MI_0054_Api.apply_Signal_Response(
         p_sig_parent_id => p_parent_id,
         p_sig_type_id   => UPPER(c_sig_type),
         p_sig_id        => l_parent_sig_id,
         p_sig_dt        => SYSTIMESTAMP,
         p_sig_payload   => l_payload,
         p_req_id        => l_req_id,
         p_ret_code      => l_ret_code,
         p_ret_info      => l_ret_info
      );

      assert_True(
         l_ret_code = -1 AND l_req_id IS NULL AND INSTR(l_ret_info, p_expected_code || ':') = 1,
         'expected ' || p_expected_code || ', got ' || l_ret_info
      );
   END assert_Response_Rejected;

BEGIN
   SAVEPOINT mi_0054_smoke;

   assert_Receive_Rejected(l_rejected_uuid, l_rejected_sig, NULL, 'MI_0054_PAYLOAD_REQUIRED');
   DBMS_LOB.createtemporary(l_empty_payload, FALSE, DBMS_LOB.CALL);
   assert_Receive_Rejected(l_rejected_uuid, l_rejected_sig, l_empty_payload, 'MI_0054_FILE_REQUIRED');
   DBMS_LOB.freetemporary(l_empty_payload);
   assert_Receive_Rejected(l_rejected_uuid, l_rejected_sig, TO_CLOB('{'), 'MI_0054_INVALID_PAYLOAD');

   SELECT COUNT(*) INTO l_count
     FROM MI_REQ
    WHERE INF_ID = 54
      AND ORIGINAL_REQ_UUID = l_rejected_uuid;
   assert_True(l_count = 0, 'invalid payload registered a request');

   SELECT COUNT(*) INTO l_count
     FROM MI_0054
    WHERE SIG_ID = l_rejected_sig;
   assert_True(l_count = 0, 'invalid payload registered a signal');

   l_result := MI_Request_Api.create_Request(
      p_inf_id            => 54,
      p_original_req_uuid => ' ' || UPPER(l_original_uuid) || ' ',
      p_message_uuid      => UPPER(l_message_uuid),
      p_correlation_id    => UPPER(l_correlation_id),
      p_status_cd         => MI_Request_Api.STATUS_DONE
   );
   assert_True(MI_ResultCtx.is_Success(l_result), 'cannot create incoming fixture: ' || l_result.result_info);
   l_parent_req_id := MI_ResultCtx.result_Number(l_result, 'req_id');
   assert_True(l_result.parameters('correlation_id') = l_correlation_id, 'returned correlation_id differs');

   SELECT COUNT(*)
     INTO l_count
     FROM MI_REQ
    WHERE REQ_ID = l_parent_req_id
      AND ORIGINAL_REQ_UUID = l_original_uuid
      AND MESSAGE_UUID = l_message_uuid
      AND CORRELATION_ID = l_correlation_id;
   assert_True(l_count = 1, 'request UUIDs were not normalized');

   INSERT INTO MI_0054 (EXTERNAL_UUID, REQ_ID, SIG_TYPE_ID, SIG_ID, SIG_DT, PAYLOAD, MESSAGE_UUID)
   VALUES (l_parent_sig_id, l_parent_req_id, c_sig_type, l_parent_sig_id, SYSTIMESTAMP,
           l_payload, l_message_uuid);

   BEGIN
      UPDATE MI_0054 SET SIG_PARENT_ID = UPPER(l_other_sig_id) WHERE REQ_ID = l_parent_req_id;
      assert_True(FALSE, 'direct DML accepted a noncanonical UUID');
   EXCEPTION
      WHEN OTHERS THEN
         IF SQLCODE <> -2290 THEN
            RAISE;
         END IF;
   END;

   UPDATE MI_0054 SET SIG_PARENT_ID = l_other_sig_id WHERE REQ_ID = l_parent_req_id;

   assert_Receive_Rejected(
      l_original_uuid, MI_Utils.uuid_V7, l_payload, 'MI_0054_DUPLICATE_REQUEST', 'original_req_uuid'
   );
   assert_Receive_Rejected(
      MI_Utils.uuid_V7, l_parent_sig_id, l_payload, 'MI_0054_DUPLICATE_REQUEST', 'sig_Id'
   );

   l_result := MI_Request_Api.create_Request(
      p_inf_id            => 56,
      p_original_req_uuid => l_original_uuid,
      p_status_cd         => MI_Request_Api.STATUS_NEW
   );
   assert_True(MI_ResultCtx.is_Success(l_result), 'requestId is allowed for another INF_ID: ' || l_result.result_info);
   l_other_req_id := MI_ResultCtx.result_Number(l_result, 'req_id');

   INSERT INTO MI_0054 (EXTERNAL_UUID, REQ_ID, SIG_TYPE_ID, SIG_ID, SIG_DT, PAYLOAD)
   VALUES (MI_Utils.uuid_V7(), l_other_req_id, c_sig_type, l_other_sig_id, SYSTIMESTAMP, l_payload);

   assert_Response_Rejected(NULL, 'MI_0056_PARENT_SIGNAL_REQUIRED');
   assert_Response_Rejected('   ', 'MI_0056_PARENT_SIGNAL_REQUIRED');
   assert_Response_Rejected(MI_Utils.uuid_V7, 'MI_0056_PARENT_SIGNAL_NOT_FOUND');
   assert_Response_Rejected(l_other_sig_id, 'MI_0056_PARENT_SIGNAL_NOT_FOUND');

   BEGIN
      MI_0054_Api.apply_Signal_Response(
         p_sig_parent_id => l_parent_sig_id,
         p_sig_type_id   => c_sig_type,
         p_sig_id        => MI_Utils.uuid_V7,
         p_sig_dt        => SYSTIMESTAMP,
         p_sig_payload   => TO_CLOB('{'),
         p_req_id        => l_req_id,
         p_ret_code      => l_ret_code,
         p_ret_info      => l_ret_info
      );
      assert_True(FALSE, 'response accepted malformed JSON');
   EXCEPTION
      WHEN OTHERS THEN
         IF SQLCODE <> -20002 OR INSTR(SQLERRM, 'MI_0056_INVALID_PAYLOAD:') = 0 THEN
            RAISE;
         END IF;
   END;

   -- This reaches the duplicate response check only after resolving the uppercase input.
   assert_Response_Rejected(UPPER(l_parent_sig_id), 'MI_0056_DUPLICATE_SIGNAL');

   ROLLBACK TO mi_0054_smoke;

   SELECT COUNT(*) INTO l_count FROM MI_REQ WHERE REQ_ID IN (l_parent_req_id, l_other_req_id);
   assert_True(l_count = 0, 'response rejection committed a fixture');

   DBMS_OUTPUT.put_line('MI_0054 smoke passed');
EXCEPTION
   WHEN OTHERS THEN
      ROLLBACK TO mi_0054_smoke;
      RAISE;
END;
/
