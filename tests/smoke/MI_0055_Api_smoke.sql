-- Oracle 12.1. Apply MI_0054_API first and use a test-only XXL/Multi-Bus route.
-- Requires MI_INF(WSP_ID=54, INF_ID=55, NAMESPACE_INF='urn:xxl:stub:wsp54:55').
SET SERVEROUTPUT ON SIZE UNLIMITED
WHENEVER SQLERROR EXIT SQL.SQLCODE ROLLBACK

VARIABLE mi0055_req_id NUMBER

DECLARE
   c_sig_type_id CONSTANT MI_0054.SIG_TYPE_ID%TYPE := '65365cdb-243e-4feb-a759-f8f133e3df58';
   l_sig_id      MI_0054.SIG_ID%TYPE := 'ab' || SUBSTR(MI_Utils.uuid_V7, 3);
   l_sig_dt      TIMESTAMP WITH TIME ZONE := SYSTIMESTAMP;
   l_payload     MI_0054.PAYLOAD%TYPE;
   l_req_id      MI_REQ.REQ_ID%TYPE;
   l_dup_req_id  MI_REQ.REQ_ID%TYPE;
   l_ret_code    NUMBER;
   l_ret_info    VARCHAR2(4000);
   l_before      NUMBER;
   l_count       NUMBER;

   PROCEDURE assert_True(p_check IN BOOLEAN, p_info IN VARCHAR2)
   IS
   BEGIN
      IF p_check IS NULL OR NOT p_check THEN
         RAISE_APPLICATION_ERROR(-20990, 'MI_0055 smoke: ' || SUBSTR(p_info, 1, 400));
      END IF;
   END assert_True;
BEGIN
   SELECT COUNT(*) INTO l_count
     FROM MI_INF
    WHERE WSP_ID = 54
      AND INF_ID = 55
      AND NAMESPACE_INF = 'urn:xxl:stub:wsp54:55';

   assert_True(l_count = 1, 'expected test MI_INF namespace urn:xxl:stub:wsp54:55');

   SELECT COUNT(*) INTO l_before FROM MI_REQ WHERE INF_ID = 55;

   l_payload := TO_CLOB('{' || CHR(10)
      || '  "sig_id": "' || l_sig_id || '",' || CHR(10)
      || '  "sigtype_id": "' || c_sig_type_id || '",' || CHR(10)
      || '  "sig_dt": "' || TO_CHAR(l_sig_dt, 'YYYY-MM-DD"T"HH24:MI:SS.FF3TZH:TZM') || '"' || CHR(10)
      || '}');

   MI_0054_Api.create_Signal_Request(
      p_sig_type_id => UPPER(c_sig_type_id),
      p_sig_id      => l_sig_id,
      p_sig_dt      => l_sig_dt,
      p_sig_payload => l_payload,
      p_req_id      => l_req_id,
      p_ret_code    => l_ret_code,
      p_ret_info    => l_ret_info
   );

   assert_True(l_ret_code = 0 AND l_req_id IS NOT NULL, 'registration failed: ' || l_ret_info);

   SELECT COUNT(*) INTO l_count
     FROM MI_REQ r
     JOIN MI_0054 i ON i.REQ_ID = r.REQ_ID
    WHERE r.REQ_ID = l_req_id
      AND r.INF_ID = 55
      AND r.STATUS_CD = MI_Request_Api.STATUS_NEW
      AND r.PARENT_REQ_ID IS NULL
      AND i.SIG_PARENT_ID IS NULL
      AND i.SIG_ID = l_sig_id
      AND i.SIG_TYPE_ID = c_sig_type_id
      AND i.SIG_DT = CAST(l_sig_dt AS TIMESTAMP WITH LOCAL TIME ZONE)
      AND DBMS_LOB.compare(i.PAYLOAD, l_payload) = 0;

   assert_True(l_count = 1, 'missing registered rows, altered payload or nonempty parent');

   MI_0054_Api.create_Signal_Request(
      p_sig_type_id => c_sig_type_id,
      p_sig_id      => UPPER(l_sig_id),
      p_sig_dt      => l_sig_dt,
      p_sig_payload => l_payload,
      p_req_id      => l_dup_req_id,
      p_ret_code    => l_ret_code,
      p_ret_info    => l_ret_info
   );

   assert_True(
      l_ret_code = -1 AND l_dup_req_id IS NULL AND INSTR(l_ret_info, 'MI_0055_DUPLICATE_SIGNAL:') = 1,
      'mixed-case duplicate was not rejected: ' || l_ret_info
   );

   SELECT COUNT(*) INTO l_count FROM MI_REQ WHERE INF_ID = 55;
   assert_True(l_count = l_before + 1, 'duplicate left an extra request');

   SELECT COUNT(*) INTO l_count FROM MI_0054 WHERE LOWER(TRIM(SIG_ID)) = l_sig_id;
   assert_True(l_count = 1, 'duplicate left an extra signal');

   :mi0055_req_id := l_req_id;
   DBMS_OUTPUT.PUT_LINE('REGISTERED_REQ_ID=' || l_req_id);
END;
/

COMMIT;

DECLARE
   l_result   MI_ResultCtx.exec_Result_t;
   l_ret_code NUMBER;
   l_ret_info VARCHAR2(4000);
BEGIN
   MI_MBus.send_Request(p_req_id => :mi0055_req_id, p_result => l_result);

   IF MI_ResultCtx.is_Failed(l_result) OR NVL(l_result.result_code, '-') <> 'SEND_PUBLISHED' THEN
      MI_ResultCtx.export_Jdbc_Result(l_result, 0, -1, l_ret_code, l_ret_info);
      RAISE_APPLICATION_ERROR(
         -20990, 'MI_0055 smoke: REQ_ID=' || :mi0055_req_id || ', expected SEND_PUBLISHED: '
         || SUBSTR(l_ret_info, 1, 400)
      );
   END IF;

   DBMS_OUTPUT.PUT_LINE('REQ_ID=' || :mi0055_req_id || ' SEND_PUBLISHED');
END;
/
