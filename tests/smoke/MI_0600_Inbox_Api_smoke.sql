SET SERVEROUTPUT ON SIZE UNLIMITED

DECLARE
   c_zip CONSTANT RAW(118) := HEXTORAW(
        '504B03041400000000000000210012006154060000000600000007000000646F632E786D6C3C646F632F3E'
     || '504B0102140314000000000000002100120061540600000006000000070000000000000000000000800100000000646F632E786D6C'
     || '504B05060000000001000100350000002B0000000000'
   );

   l_zip        BLOB;
   l_received   BLOB;
   l_incoming   MI_0600.ITM_ID%TYPE;
   l_outgoing   MI_0600.ITM_ID%TYPE;
   l_message_only MI_0600.ITM_ID%TYPE;
   l_repeated   MI_0600.ITM_ID%TYPE;
   l_original_request_uuid MI_REQ.ORIGINAL_REQ_UUID%TYPE := MI_Utils.uuid_V7;
   l_message_uuid MI_REQ.MESSAGE_UUID%TYPE := MI_Utils.uuid_V7;
   l_archive_name MI_0600.CZIP_NAME%TYPE := 'SMOKE_' || MI_Utils.uuid_V7 || '.zip';
   l_message_archive_name MI_0600.CZIP_NAME%TYPE := 'SMOKE_' || MI_Utils.uuid_V7 || '.zip';
   l_ret_code   NUMBER;
   l_taken_at   MI_0600.TAKEN_AT%TYPE;

   PROCEDURE assert_True(p_condition IN BOOLEAN, p_message IN VARCHAR2)
   IS
   BEGIN
      IF p_condition IS NULL OR NOT p_condition THEN
         RAISE_APPLICATION_ERROR(-20990, 'MI_0600_Inbox_Api smoke: ' || p_message);
      END IF;
   END assert_True;

   FUNCTION create_Archive(
      p_inf_id IN NUMBER,
      p_zip_name IN MI_0600.CZIP_NAME%TYPE DEFAULT 'SMOKE_' || MI_Utils.uuid_V7 || '.zip',
      p_original_req_uuid IN MI_REQ.ORIGINAL_REQ_UUID%TYPE DEFAULT NULL,
      p_message_uuid IN MI_REQ.MESSAGE_UUID%TYPE DEFAULT MI_Utils.uuid_V7,
      p_expected_code IN NUMBER DEFAULT MI_0600_Api.RET_OK
   )
      RETURN MI_0600.ITM_ID%TYPE
   IS
      l_req_id     MI_REQ.REQ_ID%TYPE;
      l_itm_id     MI_0600.ITM_ID%TYPE;
      l_code       NUMBER;
      l_info       VARCHAR2(4000);
   BEGIN
      MI_0600_Api.create_Request(
         p_inf_id            => p_inf_id,
         p_czip_name         => p_zip_name,
         p_bzip_data         => l_zip,
         p_izip_size         => DBMS_LOB.getlength(l_zip),
         p_izip_files_count  => 1,
         p_file_names        => SYS.ODCIVARCHAR2LIST('doc.xml'),
         p_original_req_uuid => p_original_req_uuid,
         p_message_uuid      => p_message_uuid,
         p_ctaxreq_id        => NULL,
         p_icreate_type      => 0,
         p_req_id            => l_req_id,
         p_itm_id            => l_itm_id,
         p_ret_code          => l_code,
         p_ret_info          => l_info
      );
      assert_True(l_code = p_expected_code, l_info);
      RETURN l_itm_id;
   END create_Archive;

   FUNCTION is_Ready(p_itm_id IN MI_0600.ITM_ID%TYPE)
      RETURN BOOLEAN
   IS
      l_count NUMBER;
   BEGIN
      SELECT COUNT(*)
        INTO l_count
        FROM V_MI_0600_INCOMING_READY
       WHERE ITM_ID = p_itm_id;
      RETURN l_count = 1;
   END is_Ready;

   PROCEDURE assert_Unavailable(p_itm_id IN MI_0600.ITM_ID%TYPE)
   IS
   BEGIN
      MI_0600_Inbox_Api.take_Archive(p_itm_id, l_received, l_ret_code);
      assert_True(l_ret_code = MI_0600_Api.RET_NO_DATA, 'expected RET_NO_DATA for ' || p_itm_id);
      assert_True(l_received IS NULL, 'unavailable row exposed a BLOB');
   END assert_Unavailable;
BEGIN
   SAVEPOINT before_inbox_smoke;
   DBMS_LOB.createtemporary(l_zip, TRUE);
   DBMS_LOB.writeappend(l_zip, UTL_RAW.LENGTH(c_zip), c_zip);

   l_incoming := create_Archive(602, l_archive_name, l_original_request_uuid);
   l_outgoing := create_Archive(601);
   l_message_only := create_Archive(602, l_message_archive_name, p_message_uuid => l_message_uuid);
   l_repeated := create_Archive(602, l_message_archive_name, p_message_uuid => l_message_uuid,
                                p_expected_code => MI_0600_Api.RET_EXISTS);
   assert_True(l_repeated = l_message_only, 'duplicate MESSAGE_UUID changed ITM_ID');
   assert_True(NOT is_Ready(l_incoming), 'unpublished archive is visible');
   assert_Unavailable(l_incoming);

   UPDATE MI_0600 SET READY_AT = SYSTIMESTAMP WHERE ITM_ID IN (l_incoming, l_outgoing);
   assert_True(is_Ready(l_incoming), 'published incoming archive is missing');
   assert_True(NOT is_Ready(l_outgoing), 'outgoing archive is visible');
   assert_Unavailable(l_outgoing);

   SAVEPOINT before_take;

   MI_0600_Inbox_Api.take_Archive(l_incoming, l_received, l_ret_code);
   assert_True(l_ret_code = MI_0600_Api.RET_OK, 'take_Archive failed');
   assert_True(DBMS_LOB.compare(l_zip, l_received) = 0, 'ZIP bytes changed');

   SELECT TAKEN_AT INTO l_taken_at FROM MI_0600 WHERE ITM_ID = l_incoming;
   assert_True(l_taken_at IS NOT NULL, 'timestamp missing');
   assert_True(NOT is_Ready(l_incoming), 'taken archive is still visible');
   l_repeated := create_Archive(602, l_archive_name, l_original_request_uuid,
                                p_expected_code => MI_0600_Api.RET_EXISTS);
   assert_True(l_repeated = l_incoming, 'duplicate ORIGINAL_REQ_UUID changed ITM_ID');
   assert_True(NOT is_Ready(l_incoming), 'repeat made a taken archive ready');
   assert_Unavailable(l_incoming);

   ROLLBACK TO before_take;
   assert_True(is_Ready(l_incoming), 'rollback did not restore readiness');

   ROLLBACK TO before_inbox_smoke;
   DBMS_LOB.freetemporary(l_zip);
   DBMS_OUTPUT.put_line('MI_0600_Inbox_Api smoke PASSED');
EXCEPTION
   WHEN OTHERS THEN
      ROLLBACK TO before_inbox_smoke;
      IF DBMS_LOB.istemporary(l_zip) = 1 THEN
         DBMS_LOB.freetemporary(l_zip);
      END IF;
      RAISE;
END;
/
