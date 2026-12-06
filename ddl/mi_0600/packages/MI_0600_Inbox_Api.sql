CREATE OR REPLACE PACKAGE MI_0600_Inbox_Api
AUTHID DEFINER
IS
   VERSION CONSTANT VARCHAR2(100) := '$Id: {1.1.0} {06.12.2026} Sulimoff$';

   /*
      Регистрирует и публикует ZIP для 602/604/612 в транзакции caller.
      IZIP_FILES_COUNT хранит число файловых записей ZIP, p_file_names
      содержит уникальные базовые имена. Эти количества могут различаться.
      RET_EXISTS возвращает ранее сохранённые идентификаторы и число файлов.
   */
   PROCEDURE receive_Archive (
      p_inf_id                IN  MI_REQ.INF_ID%TYPE,
      p_czip_name             IN  MI_0600.CZIP_NAME%TYPE,
      p_bzip_data             IN  BLOB,
      p_izip_size             IN  MI_0600.IZIP_SIZE%TYPE,
      p_izip_files_count      IN  MI_0600.IZIP_FILES_COUNT%TYPE,
      p_file_names            IN  SYS.ODCIVARCHAR2LIST,
      p_original_req_uuid     IN  MI_REQ.ORIGINAL_REQ_UUID%TYPE,
      p_message_uuid          IN  MI_REQ.MESSAGE_UUID%TYPE,
      p_req_id                OUT MI_REQ.REQ_ID%TYPE,
      p_itm_id                OUT MI_0600.ITM_ID%TYPE,
      p_saved_files_count     OUT MI_0600.IZIP_FILES_COUNT%TYPE,
      p_ret_code              OUT NUMBER,
      p_ret_info              OUT VARCHAR2
   );

   /*
      Возвращает исходный ZIP по ITM_ID и устанавливает TAKEN_AT.
      RET_NO_DATA, если строка недоступна, в том числе занята другим потребителем.
      Вызывающая сторона читает BLOB в этой же транзакции и фиксирует
      её после получения ZIP. При прерванном чтении выполняет ROLLBACK.
   */
   PROCEDURE take_Archive (
      p_itm_id    IN  MI_0600.ITM_ID%TYPE,
      p_bzip_data OUT MI_0600.BZIP_DATA%TYPE,
      p_ret_code  OUT NUMBER
   );
END MI_0600_Inbox_Api;
/

CREATE OR REPLACE PACKAGE BODY MI_0600_Inbox_Api
IS
   g_log CONSTANT MI_Logger_T := MI_Logger_T('mi.0600.inbox', $$PLSQL_UNIT);

   PROCEDURE receive_Archive (
      p_inf_id                IN  MI_REQ.INF_ID%TYPE,
      p_czip_name             IN  MI_0600.CZIP_NAME%TYPE,
      p_bzip_data             IN  BLOB,
      p_izip_size             IN  MI_0600.IZIP_SIZE%TYPE,
      p_izip_files_count      IN  MI_0600.IZIP_FILES_COUNT%TYPE,
      p_file_names            IN  SYS.ODCIVARCHAR2LIST,
      p_original_req_uuid     IN  MI_REQ.ORIGINAL_REQ_UUID%TYPE,
      p_message_uuid          IN  MI_REQ.MESSAGE_UUID%TYPE,
      p_req_id                OUT MI_REQ.REQ_ID%TYPE,
      p_itm_id                OUT MI_0600.ITM_ID%TYPE,
      p_saved_files_count     OUT MI_0600.IZIP_FILES_COUNT%TYPE,
      p_ret_code              OUT NUMBER,
      p_ret_info              OUT VARCHAR2
   )
   IS
      l_savepoint DCL.T_Name;
      l_req_id    MI_REQ.REQ_ID%TYPE;
      l_itm_id    MI_0600.ITM_ID%TYPE;
      l_ret_code  NUMBER;
      l_ret_info  VARCHAR2(4000);
      l_name_count PLS_INTEGER;
      l_rollback_ok BOOLEAN;
      l_result    MI_ResultCtx.exec_Result_t;
      l_log       MI_Logger_T := g_log;
   BEGIN
      l_log.context(p_inf_id => p_inf_id);

      IF p_inf_id IS NULL OR p_inf_id NOT IN (602, 604, 612) THEN
         MI_ResultCtx.raise_Error('MI_0600_INVALID_INCOMING_INF_ID', 'Expected INF_ID 602, 604 or 612');
      END IF;

      IF COALESCE(TRIM(p_original_req_uuid), TRIM(p_message_uuid)) IS NULL THEN
         MI_ResultCtx.raise_Error('MI_0600_DELIVERY_UUID_REQUIRED', 'Delivery UUID is required');
      END IF;

      IF p_bzip_data IS NULL OR p_izip_size IS NULL OR p_izip_size <= 0
         OR DBMS_LOB.getlength(p_bzip_data) <> p_izip_size
      THEN
         MI_ResultCtx.raise_Error('MI_0600_INVALID_ZIP_SIZE', 'ZIP size must match the BLOB length');
      END IF;

      BEGIN
         l_name_count := p_file_names.COUNT;
      EXCEPTION
         WHEN COLLECTION_IS_NULL THEN
            l_name_count := 0;
      END;

      IF l_name_count = 0 OR p_izip_files_count IS NULL
         OR p_izip_files_count < l_name_count OR p_izip_files_count <> TRUNC(p_izip_files_count)
      THEN
         MI_ResultCtx.raise_Error('MI_0600_INVALID_FILE_LIST', 'ZIP entry count and file names are inconsistent');
      END IF;

      FOR i IN 1 .. l_name_count LOOP
         IF TRIM(p_file_names(i)) IS NULL THEN
            MI_ResultCtx.raise_Error('MI_0600_INVALID_FILE_LIST', 'File name must not be blank');
         END IF;
      END LOOP;

      DCL.SavePoint(l_savepoint);
      IF l_savepoint IS NULL THEN
         MI_ResultCtx.raise_Error('MI_0600_INCOMING_SAVEPOINT_FAILED', 'Could not create receive_Archive savepoint');
      END IF;

      MI_0600_Api.create_Request(
         p_inf_id            => p_inf_id,
         p_czip_name         => p_czip_name,
         p_bzip_data         => p_bzip_data,
         p_izip_size         => p_izip_size,
         p_izip_files_count  => p_izip_files_count,
         p_file_names        => p_file_names,
         p_req_id            => l_req_id,
         p_itm_id            => l_itm_id,
         p_ret_code          => l_ret_code,
         p_ret_info          => l_ret_info,
         p_original_req_uuid => p_original_req_uuid,
         p_message_uuid      => p_message_uuid,
         p_ctaxreq_id        => NULL,
         p_icreate_type      => 0
      );

      l_log.context(p_inf_id => p_inf_id, p_req_id => l_req_id, p_itm_id => l_itm_id);

      IF l_ret_code IS NULL OR l_ret_code NOT IN (MI_0600_Api.RET_OK, MI_0600_Api.RET_EXISTS) THEN
         MI_ResultCtx.raise_Error(
            p_code       => 'MI_0600_INCOMING_REGISTRATION_FAILED',
            p_info       => 'Could not register incoming ZIP',
            p_cause_info => l_ret_info
         );
      END IF;

      IF l_req_id IS NULL OR l_itm_id IS NULL THEN
         MI_ResultCtx.raise_Error('MI_0600_INCOMING_ITEM_MISSING', 'Registration did not return REQ_ID and ITM_ID');
      END IF;

      IF l_ret_code = MI_0600_Api.RET_OK THEN
         UPDATE MI_0600
            SET READY_AT = SYSTIMESTAMP
          WHERE ITM_ID = l_itm_id
            AND REQ_ID = l_req_id
            AND READY_AT IS NULL
            AND TAKEN_AT IS NULL
         RETURNING IZIP_FILES_COUNT INTO p_saved_files_count;

         IF SQL%ROWCOUNT <> 1 THEN
            MI_ResultCtx.raise_Error('MI_0600_INCOMING_PUBLISH_FAILED', 'Could not set READY_AT');
         END IF;
      ELSE
         SELECT IZIP_FILES_COUNT
           INTO p_saved_files_count
           FROM MI_0600
          WHERE ITM_ID = l_itm_id AND REQ_ID = l_req_id;
      END IF;

      p_req_id   := l_req_id;
      p_itm_id   := l_itm_id;
      p_ret_code := l_ret_code;
      p_ret_info := l_ret_info;

      l_log.info(
         p_message_text => p_ret_info,
         p_action_code  => 'receive_archive'
      );
   EXCEPTION
      WHEN OTHERS THEN
         l_result := MI_ResultCtx.from_Exception(
            p_sqlcode => SQLCODE,
            p_sqlerrm => SQLERRM,
            p_code    => 'MI_0600_INCOMING_RECEIVE_FAILED',
            p_info    => 'Could not receive incoming ZIP'
         );

         l_rollback_ok := MI_Transaction.rollback_Savepoint(l_savepoint, l_log);
         IF NOT l_rollback_ok THEN
            l_result := MI_ResultCtx.wrap_Exception(
               p_cause => l_result,
               p_code  => 'MI_0600_INCOMING_ROLLBACK_FAILED',
               p_info  => 'Could not roll back receive_Archive. Caller ROLLBACK is required'
            );
         END IF;

         p_req_id            := NULL;
         p_itm_id            := NULL;
         p_saved_files_count := NULL;
         MI_ResultCtx.put_Number(l_result, 'ret_code', MI_0600_Api.RET_FAIL);
         MI_ResultCtx.export_Jdbc_Result(
            l_result, MI_0600_Api.RET_OK, MI_0600_Api.RET_FAIL, p_ret_code, p_ret_info
         );

         l_log.error(
            p_message_text => p_ret_info,
            p_action_code  => 'receive_archive',
            p_details_text => l_result.cause_details
         );

         IF NOT l_rollback_ok THEN
            MI_ResultCtx.raise_Error(l_result);
         END IF;
   END receive_Archive;

   PROCEDURE take_Archive (
      p_itm_id    IN  MI_0600.ITM_ID%TYPE,
      p_bzip_data OUT MI_0600.BZIP_DATA%TYPE,
      p_ret_code  OUT NUMBER
   )
   IS
      l_itm_id MI_0600.ITM_ID%TYPE;
      l_inf_id MI_REQ.INF_ID%TYPE;
      l_req_id MI_REQ.REQ_ID%TYPE;
      l_log    MI_Logger_T := g_log;
   BEGIN
      p_bzip_data := NULL;
      p_ret_code  := MI_0600_Api.RET_NO_DATA;
      l_log.context(p_itm_id => p_itm_id);

      BEGIN
         SELECT i.ITM_ID, r.INF_ID, r.REQ_ID
           INTO l_itm_id, l_inf_id, l_req_id
           FROM MI_0600 i
           JOIN MI_REQ r ON r.REQ_ID = i.REQ_ID
          WHERE i.ITM_ID = p_itm_id
            AND r.INF_ID IN (602, 604, 612)
            AND i.READY_AT IS NOT NULL
            AND i.TAKEN_AT IS NULL
            AND i.BZIP_DATA IS NOT NULL
            FOR UPDATE OF i.TAKEN_AT SKIP LOCKED;
      EXCEPTION
         WHEN NO_DATA_FOUND THEN
            l_log.debug(p_message_text => 'RET_NO_DATA', p_action_code => 'take_archive');
            RETURN;
      END;

      l_log.context(p_inf_id => l_inf_id, p_req_id => l_req_id, p_itm_id => l_itm_id);

      UPDATE MI_0600
         SET TAKEN_AT = SYSTIMESTAMP
       WHERE ITM_ID = l_itm_id
         AND READY_AT IS NOT NULL
         AND TAKEN_AT IS NULL
         AND BZIP_DATA IS NOT NULL
       RETURNING BZIP_DATA INTO p_bzip_data;

      IF SQL%ROWCOUNT = 1 THEN
         p_ret_code := MI_0600_Api.RET_OK;
         l_log.info(p_message_text => 'RET_OK', p_action_code => 'take_archive');
      ELSE
         p_bzip_data := NULL;
         l_log.debug(p_message_text => 'RET_NO_DATA', p_action_code => 'take_archive');
      END IF;
   EXCEPTION
      WHEN OTHERS THEN
         l_log.error(
            p_message_text => 'MI_0600_INCOMING_TAKE_FAILED',
            p_action_code  => 'take_archive',
            p_details_text => TO_CLOB(DBMS_UTILITY.format_error_stack)
                              || CHR(10) || DBMS_UTILITY.format_error_backtrace
         );
         RAISE;
   END take_Archive;
END MI_0600_Inbox_Api;
/
