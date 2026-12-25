SET SERVEROUTPUT ON SIZE UNLIMITED

DECLARE
   c_other_zip CONSTANT RAW(118) := HEXTORAW(
        '504B03041400000000000000210012006154060000000600000007000000646F632E786D6C3C646F632F3E'
     || '504B0102140314000000000000002100120061540600000006000000070000000000000000000000800100000000646F632E786D6C'
     || '504B05060000000001000100350000002B0000000000'
   );

   -- Two entries, a/doc.xml and b/doc.xml, with the same base name.
   c_zip CONSTANT RAW(222) := HEXTORAW(
        '504B03041400000000000000210012006154060000000600000009000000612F646F632E786D6C3C646F632F3E504B030414'
     || '00000000000000210012006154060000000600000009000000622F646F632E786D6C3C646F632F3E504B0102140314000000'
     || '000000002100120061540600000006000000090000000000000000000000800100000000612F646F632E786D6C504B010214'
     || '031400000000000000210012006154060000000600000009000000000000000000000080012D000000622F646F632E786D6C'
     || '504B050600000000020002006E0000005A0000000000'
   );

   l_zip        BLOB;
   l_other_zip  BLOB;
   l_received   BLOB;
   l_req_id     MI_REQ.REQ_ID%TYPE;
   l_incoming   MI_0600.ITM_ID%TYPE;
   l_incoming_604 MI_0600.ITM_ID%TYPE;
   l_incoming_req_id MI_REQ.REQ_ID%TYPE;
   l_outgoing   MI_0600.ITM_ID%TYPE;
   l_message_only MI_0600.ITM_ID%TYPE;
   l_repeated   MI_0600.ITM_ID%TYPE;
   l_zip_size   MI_0600.IZIP_SIZE%TYPE;
   l_stored     BLOB;
   l_original_request_uuid MI_REQ.ORIGINAL_REQ_UUID%TYPE := MI_Utils.uuid_V7;
   l_message_uuid MI_REQ.MESSAGE_UUID%TYPE := MI_Utils.uuid_V7;
   l_bad_uuid MI_REQ.ORIGINAL_REQ_UUID%TYPE := MI_Utils.uuid_V7;
   l_archive_name MI_0600.CZIP_NAME%TYPE := 'SMOKE_' || MI_Utils.uuid_V7 || '.zip';
   l_archive_name_604 MI_0600.CZIP_NAME%TYPE := 'SMOKE_' || MI_Utils.uuid_V7 || '.zip';
   l_message_archive_name MI_0600.CZIP_NAME%TYPE := 'SMOKE_' || MI_Utils.uuid_V7 || '.zip';
   l_ret_code   NUMBER;
   l_info       VARCHAR2(4000);
   l_names_count PLS_INTEGER;
   l_saved_count MI_0600.IZIP_FILES_COUNT%TYPE;
   l_queue_start MI_0600.CREATED_AT%TYPE;
   l_taken_id   MI_0600.ITM_ID%TYPE;
   l_taken_inf  MI_REQ.INF_ID%TYPE;
   l_taken_name MI_0600.CZIP_NAME%TYPE;
   l_taken_at   MI_0600.TAKEN_AT%TYPE;
   l_taken_after MI_0600.TAKEN_AT%TYPE;
   l_processed_at MI_0600.PROCESSED_AT%TYPE;
   l_processed_after MI_0600.PROCESSED_AT%TYPE;

   PROCEDURE assert_True(p_condition IN BOOLEAN, p_message IN VARCHAR2)
   IS
   BEGIN
      IF p_condition IS NULL OR NOT p_condition THEN
         RAISE_APPLICATION_ERROR(-20990, 'MI_0600_Inbox_Api smoke: ' || p_message);
      END IF;
   END assert_True;

   FUNCTION receive_Archive(
      p_zip IN BLOB,
      p_zip_name IN MI_0600.CZIP_NAME%TYPE DEFAULT 'SMOKE_' || MI_Utils.uuid_V7 || '.zip',
      p_original_req_uuid IN MI_REQ.ORIGINAL_REQ_UUID%TYPE DEFAULT NULL,
      p_message_uuid IN MI_REQ.MESSAGE_UUID%TYPE DEFAULT MI_Utils.uuid_V7,
      p_entry_count IN NUMBER DEFAULT 2,
      p_file_names IN SYS.ODCIVARCHAR2LIST DEFAULT SYS.ODCIVARCHAR2LIST('doc.xml'),
      p_expected_code IN NUMBER DEFAULT MI_0600_Api.RET_OK,
      p_declared_size IN NUMBER DEFAULT NULL,
      p_inf_id IN MI_REQ.INF_ID%TYPE DEFAULT 602
   )
      RETURN MI_0600.ITM_ID%TYPE
   IS
      l_itm_id     MI_0600.ITM_ID%TYPE;
      l_code       NUMBER;
      l_info       VARCHAR2(4000);
   BEGIN
      MI_0600_Inbox_Api.receive_Archive(
         p_inf_id            => p_inf_id,
         p_czip_name         => p_zip_name,
         p_bzip_data         => p_zip,
         p_izip_size         => COALESCE(p_declared_size, DBMS_LOB.getlength(p_zip)),
         p_izip_files_count  => p_entry_count,
         p_file_names        => p_file_names,
         p_original_req_uuid => p_original_req_uuid,
         p_message_uuid      => p_message_uuid,
         p_req_id            => l_req_id,
         p_itm_id            => l_itm_id,
         p_saved_files_count => l_saved_count,
         p_ret_code          => l_code,
         p_ret_info          => l_info
      );
      assert_True(l_code = p_expected_code, l_info);
      RETURN l_itm_id;
   END receive_Archive;

BEGIN
   SAVEPOINT before_inbox_smoke;
   DBMS_LOB.createtemporary(l_zip, TRUE);
   DBMS_LOB.writeappend(l_zip, UTL_RAW.LENGTH(c_zip), c_zip);
   DBMS_LOB.createtemporary(l_other_zip, TRUE);
   DBMS_LOB.writeappend(l_other_zip, UTL_RAW.LENGTH(c_other_zip), c_other_zip);

   l_incoming := receive_Archive(l_zip, l_archive_name, l_original_request_uuid);
   l_incoming_req_id := l_req_id;
   assert_True(l_incoming_req_id IS NOT NULL AND l_incoming IS NOT NULL, 'missing IDs');
   assert_True(l_saved_count = 2, 'expected ZIP entry count');

   SELECT COUNT(*) INTO l_names_count FROM MI_0600_F WHERE ITM_ID = l_incoming;
   assert_True(l_names_count = 1, 'expected one row for the shared base name');
   SELECT COUNT(*) INTO l_names_count FROM MI_0600_F WHERE ITM_ID = l_incoming AND CZIP_FILE_NAME = 'doc.xml';
   assert_True(l_names_count = 1, 'base name missing');
   l_message_only := receive_Archive(l_zip, l_message_archive_name, p_message_uuid => l_message_uuid);
   l_repeated := receive_Archive(l_other_zip, p_message_uuid => l_message_uuid, p_entry_count => 1,
                                p_expected_code => MI_0600_Api.RET_EXISTS);
   assert_True(l_repeated = l_message_only AND l_saved_count = 2, 'duplicate MESSAGE_UUID changed stored result');

   l_repeated := receive_Archive(
      l_zip, p_original_req_uuid => l_bad_uuid,
      p_file_names => SYS.ODCIVARCHAR2LIST('doc.xml', RPAD('x', 301, 'x')),
      p_expected_code => MI_0600_Api.RET_FAIL
   );
   assert_True(l_repeated IS NULL AND l_req_id IS NULL AND l_saved_count IS NULL, 'failed call returned IDs or count');
   SELECT COUNT(*) INTO l_names_count FROM MI_REQ WHERE INF_ID = 602 AND ORIGINAL_REQ_UUID = l_bad_uuid;
   assert_True(l_names_count = 0, 'file insert failure left a request behind');

   MI_0600_Api.create_Request(
      601, 'SMOKE_' || MI_Utils.uuid_V7 || '.zip', l_zip, DBMS_LOB.getlength(l_zip),
      2, SYS.ODCIVARCHAR2LIST('doc.xml'), l_req_id, l_outgoing, l_ret_code,
      l_info, NULL, NULL, NULL, 0
   );
   assert_True(l_ret_code = MI_0600_Api.RET_OK, l_info);

   l_incoming_604 := receive_Archive(l_other_zip, l_archive_name_604, p_entry_count => 1, p_inf_id => 604);

   -- The outgoing fixture is older, but take_Zip must skip it.
   SELECT MIN(CREATED_AT) INTO l_queue_start FROM MI_0600;
   UPDATE MI_0600 SET CREATED_AT = l_queue_start - INTERVAL '4' SECOND WHERE ITM_ID = l_outgoing;
   UPDATE MI_0600 SET CREATED_AT = l_queue_start - INTERVAL '3' SECOND WHERE ITM_ID = l_incoming;
   UPDATE MI_0600 SET CREATED_AT = l_queue_start - INTERVAL '2' SECOND WHERE ITM_ID = l_message_only;
   UPDATE MI_0600 SET CREATED_AT = l_queue_start - INTERVAL '1' SECOND WHERE ITM_ID = l_incoming_604;

   SAVEPOINT before_take;

   MI_0600_Api.take_Zip_With_Itm_Id(601, l_taken_id, l_taken_name, l_received);
   assert_True(l_taken_id IS NULL AND l_taken_name IS NULL AND l_received IS NULL,
               'filtered take returned an outgoing ZIP');
   MI_0600_Api.take_Zip_With_Itm_Id(NULL, l_taken_id, l_taken_name, l_received);
   assert_True(l_taken_id IS NULL AND l_taken_name IS NULL AND l_received IS NULL,
               'filtered take accepted NULL INF_ID');
   MI_0600_Api.take_Zip_With_Itm_Id(604, l_taken_id, l_taken_name, l_received);
   assert_True(l_taken_id = l_incoming_604 AND l_taken_name = l_archive_name_604,
               'filtered take did not skip older 602 archives');
   assert_True(DBMS_LOB.compare(l_other_zip, l_received) = 0, 'filtered take changed ZIP bytes');
   SELECT TAKEN_AT INTO l_taken_at FROM MI_0600 WHERE ITM_ID = l_incoming_604;
   assert_True(l_taken_at IS NOT NULL, 'filtered take did not set TAKEN_AT');

   ROLLBACK TO before_take;
   SELECT TAKEN_AT INTO l_taken_after FROM MI_0600 WHERE ITM_ID = l_incoming_604;
   assert_True(l_taken_after IS NULL, 'rollback left filtered archive claimed');

   MI_0600_Api.complete_Zip(l_incoming, l_processed_at);
   assert_True(l_processed_at IS NULL, 'unclaimed archive was completed');

   MI_0600_Api.take_Zip(l_taken_id, l_taken_inf, l_taken_name, l_received);
   assert_True(l_taken_id = l_incoming AND l_taken_inf = 602 AND l_taken_name = l_archive_name,
               'take_Zip did not return the first incoming archive');
   assert_True(DBMS_LOB.compare(l_zip, l_received) = 0, 'ZIP bytes changed');

   SELECT TAKEN_AT, PROCESSED_AT INTO l_taken_at, l_processed_at FROM MI_0600 WHERE ITM_ID = l_incoming;
   assert_True(l_taken_at IS NOT NULL AND l_processed_at IS NULL, 'take_Zip set incorrect timestamps');
   SELECT TAKEN_AT INTO l_taken_after FROM MI_0600 WHERE ITM_ID = l_message_only;
   assert_True(l_taken_after IS NULL, 'take_Zip claimed more than one archive');

   MI_0600_Api.complete_Zip(l_taken_id, l_processed_at);
   assert_True(l_processed_at IS NOT NULL, 'completion did not set PROCESSED_AT');
   MI_0600_Api.complete_Zip(l_taken_id, l_processed_after);
   assert_True(l_processed_at = l_processed_after, 'repeat completion changed PROCESSED_AT');

   l_repeated := receive_Archive(l_other_zip, p_original_req_uuid => UPPER(l_original_request_uuid),
                                p_entry_count => 1, p_expected_code => MI_0600_Api.RET_EXISTS);
   assert_True(l_repeated = l_incoming AND l_req_id = l_incoming_req_id AND l_saved_count = 2,
               'duplicate ORIGINAL_REQ_UUID changed stored result');
   SELECT BZIP_DATA, TAKEN_AT, PROCESSED_AT INTO l_stored, l_taken_after, l_processed_after
     FROM MI_0600 WHERE ITM_ID = l_incoming;
   assert_True(DBMS_LOB.compare(l_zip, l_stored) = 0, 'duplicate changed BLOB');
   assert_True(l_taken_at = l_taken_after AND l_processed_at = l_processed_after,
               'duplicate changed processing timestamps');
   MI_0600_Api.take_Zip(l_taken_id, l_taken_inf, l_taken_name, l_received);
   assert_True(l_taken_id = l_message_only, 'take_Zip picked an already taken archive');

   ROLLBACK TO before_take;
   SELECT TAKEN_AT, PROCESSED_AT INTO l_taken_after, l_processed_after
     FROM MI_0600 WHERE ITM_ID = l_incoming;
   assert_True(l_taken_after IS NULL AND l_processed_after IS NULL, 'rollback left processing timestamps');
   MI_0600_Api.take_Zip(l_taken_id, l_taken_inf, l_taken_name, l_received);
   assert_True(l_taken_id = l_incoming, 'take_Zip did not return the archive after rollback');

   l_repeated := receive_Archive(l_zip, p_entry_count => 1, p_declared_size => 1,
                                p_file_names => SYS.ODCIVARCHAR2LIST('doc.xml', 'meta.xml'));
   SELECT IZIP_SIZE INTO l_zip_size FROM MI_0600 WHERE ITM_ID = l_repeated;
   SELECT COUNT(*) INTO l_names_count FROM MI_0600_F WHERE ITM_ID = l_repeated;
   assert_True(l_zip_size = 1 AND l_saved_count = 1 AND l_names_count = 2,
               'receive_Archive did not persist declared metadata');

   ROLLBACK TO before_inbox_smoke;
   DBMS_LOB.freetemporary(l_zip);
   DBMS_LOB.freetemporary(l_other_zip);
   DBMS_OUTPUT.put_line('MI_0600_Inbox_Api smoke PASSED');
EXCEPTION
   WHEN OTHERS THEN
      ROLLBACK TO before_inbox_smoke;
      IF DBMS_LOB.istemporary(l_zip) = 1 THEN
         DBMS_LOB.freetemporary(l_zip);
      END IF;
      IF DBMS_LOB.istemporary(l_other_zip) = 1 THEN
         DBMS_LOB.freetemporary(l_other_zip);
      END IF;
      RAISE;
END;
/
