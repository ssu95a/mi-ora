-- Oracle 12.1. Requires MI_0054 and MI_INF entries for 54 and 56.
-- Duplicate cases use a journal fixture. Run live parser and transport separately.
SET SERVEROUTPUT ON SIZE UNLIMITED
WHENEVER SQLERROR EXIT SQL.SQLCODE ROLLBACK

DECLARE
   c_sig_type CONSTANT MI_0054.SIG_TYPE_ID%TYPE := '65365cdb-243e-4feb-a759-f8f133e3df58';

   l_original_uuid  MI_REQ.ORIGINAL_REQ_UUID%TYPE := 'ab' || SUBSTR(MI_Utils.uuid_V7, 3);
   l_parent_sig_id  MI_0054.SIG_ID%TYPE := 'cd' || SUBSTR(MI_Utils.uuid_V7, 3);
   l_response_sig   MI_0054.SIG_ID%TYPE := 'ef' || SUBSTR(MI_Utils.uuid_V7, 3);
   l_message_uuid   MI_REQ.MESSAGE_UUID%TYPE := MI_Utils.uuid_V7;
   l_payload        CLOB := TO_CLOB('{"fixture":true}');
   l_result         MI_ResultCtx.exec_Result_t;
   l_parent_req_id  MI_REQ.REQ_ID%TYPE;
   l_response_id    MI_REQ.REQ_ID%TYPE;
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

   PROCEDURE assert_Duplicate(
      p_original_req_uuid IN VARCHAR2,
      p_sig_id            IN VARCHAR2,
      p_duplicate_key     IN VARCHAR2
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
         p_sig_payload       => l_payload,
         p_req_id            => l_req_id,
         p_itm_id            => l_itm_id,
         p_ret_code          => l_ret_code,
         p_ret_info          => l_ret_info
      );

      assert_True(
         l_ret_code = -1 AND l_req_id IS NULL AND l_itm_id IS NULL
         AND INSTR(l_ret_info, 'MI_0054_DUPLICATE_REQUEST:') = 1
         AND INSTR(l_ret_info, '"' || p_duplicate_key || '"') > 0,
         'expected duplicate for ' || p_duplicate_key || ', got ' || l_ret_info
      );
   END assert_Duplicate;

BEGIN
   SAVEPOINT mi_0054_smoke;

   l_result := MI_Request_Api.create_Request(
      p_inf_id            => 54,
      p_original_req_uuid => UPPER(l_original_uuid),
      p_message_uuid      => l_message_uuid,
      p_status_cd         => MI_Request_Api.STATUS_DONE
   );
   assert_True(MI_ResultCtx.is_Success(l_result), 'cannot create incoming fixture: ' || l_result.result_info);
   l_parent_req_id := MI_ResultCtx.result_Number(l_result, 'req_id');

   INSERT INTO MI_0054 (EXTERNAL_UUID, REQ_ID, SIG_TYPE_ID, SIG_ID, SIG_DT, PAYLOAD, MESSAGE_UUID)
   VALUES (MI_Utils.uuid_V7(), l_parent_req_id, c_sig_type, UPPER(l_parent_sig_id), SYSTIMESTAMP,
           l_payload, l_message_uuid);

   assert_Duplicate(l_original_uuid, MI_Utils.uuid_V7, 'original_req_uuid');
   assert_Duplicate(MI_Utils.uuid_V7, l_parent_sig_id, 'sig_Id');

   MI_0054_Api.apply_Signal_Response(
      p_sig_parent_id => l_parent_sig_id,
      p_sig_type_id   => UPPER(c_sig_type),
      p_sig_id        => UPPER(l_response_sig),
      p_sig_dt        => SYSTIMESTAMP,
      p_sig_payload   => l_payload,
      p_req_id        => l_response_id,
      p_ret_code      => l_ret_code,
      p_ret_info      => l_ret_info
   );

   assert_True(l_ret_code = 0 AND l_response_id IS NOT NULL, 'response registration failed: ' || l_ret_info);

   SELECT COUNT(*)
     INTO l_count
     FROM MI_REQ r
     JOIN MI_REQ parent_req ON parent_req.REQ_ID = r.PARENT_REQ_ID
     JOIN MI_0054 i ON i.REQ_ID = r.REQ_ID
    WHERE r.REQ_ID = l_response_id
      AND r.INF_ID = 56
      AND r.STATUS_CD = MI_Request_Api.STATUS_NEW
      AND r.PARENT_REQ_ID = l_parent_req_id
      AND r.CORRELATION_ID = parent_req.CORRELATION_ID
      AND i.SIG_ID = l_response_sig
      AND i.SIG_PARENT_ID = l_parent_sig_id
      AND i.SIG_TYPE_ID = c_sig_type;
   assert_True(l_count = 1, 'expected a NEW response with its incoming parent and normalized UUIDs');

   ROLLBACK TO mi_0054_smoke;

   SELECT COUNT(*) INTO l_count FROM MI_REQ WHERE REQ_ID IN (l_parent_req_id, l_response_id);
   assert_True(l_count = 0, 'request survived caller rollback');

   DBMS_OUTPUT.put_line('MI_0054 smoke passed');
EXCEPTION
   WHEN OTHERS THEN
      ROLLBACK TO mi_0054_smoke;
      RAISE;
END;
/
