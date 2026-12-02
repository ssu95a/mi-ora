SET SERVEROUTPUT ON SIZE UNLIMITED
WHENEVER SQLERROR EXIT SQL.SQLCODE ROLLBACK

DECLARE
   l_inf_id        MI_INF.INF_ID%TYPE;
   l_req_id        MI_REQ.REQ_ID%TYPE;
   l_header_id     MI_REQ.REQ_ID%TYPE;
   l_itm_id        MI_RSP.ITM_ID%TYPE;
   l_rsp_id        MI_RSP.RSP_ID%TYPE;
   l_message_uuid  MI_REQ.MESSAGE_UUID%TYPE := MI_Utils.uuid_V7;
   l_original_uuid MI_REQ.ORIGINAL_REQ_UUID%TYPE := MI_Utils.uuid_V7;
   l_correlation   MI_REQ.CORRELATION_ID%TYPE := MI_Utils.uuid_V7;
   l_ret_code      NUMBER;
   l_ret_info      VARCHAR2(4000);
   l_count         PLS_INTEGER;

   PROCEDURE assert_True (
      p_condition IN BOOLEAN,
      p_message   IN VARCHAR2
   )
   IS
   BEGIN
      IF p_condition IS NULL OR NOT p_condition THEN
         RAISE_APPLICATION_ERROR(-20990, 'MI_Request_Sup smoke failed: ' || p_message);
      END IF;
   END assert_True;
BEGIN
   SAVEPOINT before_request_sup_smoke;

   SELECT MIN(INF_ID)
     INTO l_inf_id
     FROM MI_INF;

   assert_True(l_inf_id IS NOT NULL, 'MI_INF is empty');

   MI_Request_Sup.apply_Request(
      p_inf_id                => l_inf_id,
      p_item_table            => NULL,
      p_message_uuid          => l_message_uuid,
      p_original_request_uuid => l_original_uuid,
      p_correlation_id        => l_correlation,
      p_request_time          => SYSTIMESTAMP,
      p_payload_text          => NULL,
      p_req_id                => l_req_id,
      p_itm_id                => l_itm_id,
      p_rsp_id                => l_rsp_id,
      p_ret_code              => l_ret_code,
      p_ret_info              => l_ret_info,
      p_send_response         => 1
   );

   assert_True(l_ret_code = MI_Request_Sup.RET_OK, l_ret_info);
   assert_True(l_req_id IS NOT NULL, 'header-only call did not return REQ_ID');
   assert_True(l_itm_id IS NULL AND l_rsp_id IS NULL, 'header-only call returned item/response IDs');
   l_header_id := l_req_id;

   SELECT COUNT(*)
     INTO l_count
     FROM MI_REQ
    WHERE REQ_ID = l_header_id
      AND INF_ID = l_inf_id
      AND MESSAGE_UUID = l_message_uuid
      AND ORIGINAL_REQ_UUID = l_original_uuid
      AND CORRELATION_ID = l_correlation
      AND STATUS_CD = MI_Request_Api.STATUS_DONE;

   assert_True(l_count = 1, 'header missing or incorrect');

   SELECT COUNT(*)
     INTO l_count
     FROM MI_RSP
    WHERE REQ_ID = l_header_id;

   assert_True(l_count = 0, 'header-only call created a response');

   MI_Request_Sup.apply_Request(
      p_inf_id                => l_inf_id,
      p_item_table            => ' ',
      p_message_uuid          => l_message_uuid,
      p_original_request_uuid => l_original_uuid,
      p_correlation_id        => l_correlation,
      p_request_time          => SYSTIMESTAMP,
      p_payload_text          => TO_CLOB('{}'),
      p_req_id                => l_req_id,
      p_itm_id                => l_itm_id,
      p_rsp_id                => l_rsp_id,
      p_ret_code              => l_ret_code,
      p_ret_info              => l_ret_info
   );

   assert_True(l_ret_code = MI_Request_Sup.RET_FAIL, 'blank table name did not fail');
   assert_True(INSTR(l_ret_info, 'REQUEST_SUP_INVALID_ITEM_TABLE:') = 1, l_ret_info);
   assert_True(l_req_id IS NULL AND l_itm_id IS NULL AND l_rsp_id IS NULL, 'failed call returned IDs');

   SELECT COUNT(*)
     INTO l_count
     FROM MI_REQ
    WHERE CORRELATION_ID = l_correlation;

   assert_True(l_count = 1, 'invalid table changed the headers in the caller transaction');

   ROLLBACK TO before_request_sup_smoke;
   DBMS_OUTPUT.put_line('MI_REQUEST_SUP_SMOKE=PASS');
END;
/
