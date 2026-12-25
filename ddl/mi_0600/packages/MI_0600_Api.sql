CREATE OR REPLACE PACKAGE MI_0600_Api
IS

   /*
      Регистрация ZIP-архивов МИ для видов сведений 601/602/603/604/611/612,
      обработка ответов по архивам и учёт даты отправки.
      Входящие ZIP 602/604/612 регистрирует MI_0600_Inbox_Api.
      Транзакцию завершает вызывающая сторона.
   */

   VERSION CONSTANT VARCHAR2(100) := '$Id: {1.5.0} {25.12.2026} Sulimoff$';


   RET_FAIL     CONSTANT NUMBER := -1;
   RET_OK       CONSTANT NUMBER :=  0;
   RET_NO_DATA  CONSTANT NUMBER :=  1;
   RET_EXISTS   CONSTANT NUMBER :=  4;

   ERR_DUPLICATE_ARCHIVE CONSTANT PLS_INTEGER := -20022;

   /* Версия */
   FUNCTION get_Version
      RETURN VARCHAR2;


   /*
      Регистрирует запрос MI_REQ в статусе NEW, исходный ZIP в MI_0600
      и переданный список имён в MI_0600_F. 
      Размер и число файлов берёт из параметров. 
      При NULL размер берёт из длины BLOB, а число файлов —
      из размера переданной коллекции, если она задана.
      Содержимое ZIP разбирает вызывающая сторона.

      После регистрации возвращает RET_OK, REQ_ID и ITM_ID.
      Для 602/604/612 сначала ищет повтор доставки по INF_ID
      и ORIGINAL_REQ_UUID, при его отсутствии — по MESSAGE_UUID.
      При повторе возвращает RET_EXISTS и сохранённые идентификаторы.
      Конфликт имени CZIP_NAME после проверки повтора даёт ORA-20022
      (MI_0600_DUPLICATE_ARCHIVE).

      При ошибке регистрации откатывает свои изменения до точки сохранения.
      Входящий архив становится доступен другим сессиям после COMMIT.
   */
   PROCEDURE create_Request (
      p_inf_id                IN MI_REQ.INF_ID%TYPE,
      
      p_czip_name             IN MI_0600.CZIP_NAME%TYPE,
      p_bzip_data             IN MI_0600.BZIP_DATA%TYPE,
      p_izip_size             IN MI_0600.IZIP_SIZE%TYPE,
      p_izip_files_count      IN MI_0600.IZIP_FILES_COUNT%TYPE,
      p_file_names            IN SYS.ODCIVARCHAR2LIST,

      p_req_id                OUT MI_REQ.REQ_ID%TYPE,
      p_itm_id                OUT MI_0600.ITM_ID%TYPE,
      p_ret_code              OUT NUMBER,
      p_ret_info              OUT VARCHAR2,

      p_original_req_uuid     IN MI_REQ.ORIGINAL_REQ_UUID%TYPE,
      p_message_uuid          IN MI_REQ.MESSAGE_UUID%TYPE,
      p_ctaxreq_id            IN MI_REQ.CTAXREQ_ID%TYPE,
      p_icreate_type          IN MI_0600.ICREATE_TYPE%TYPE
   );


   /*
      Захватывает один входящий ZIP по порядку создания и ставит TAKEN_AT.
      
      Если доступных ZIP нет, все OUT-параметры равны NULL.
      Вызывающая сторона читает BLOB и завершает обработку в этой транзакции.
   */
   PROCEDURE take_Zip (
      p_itm_id    OUT MI_0600.ITM_ID%TYPE,
      p_inf_id    OUT MI_REQ.INF_ID%TYPE,
      p_czip_name OUT MI_0600.CZIP_NAME%TYPE,
      p_bzip_data OUT MI_0600.BZIP_DATA%TYPE
   );


   /*
      Захватывает один входящий ZIP указанного ВС 602, 604 или 612.
      При отсутствии архива все OUT-параметры равны NULL.
      Транзакцией управляет вызывающая сторона.
   */
   PROCEDURE take_Zip_With_Itm_Id (
      p_inf_id    IN  MI_REQ.INF_ID%TYPE,
      p_itm_id    OUT MI_0600.ITM_ID%TYPE,
      p_czip_name OUT MI_0600.CZIP_NAME%TYPE,
      p_bzip_data OUT MI_0600.BZIP_DATA%TYPE
   );


   /*
      Подтверждает успешную обработку взятого ZIP.
      
      Повтор возвращает сохранённое время. 
      Для неизвестного или ещё не взятого элемента возвращает NULL. 
      COMMIT выполняет вызывающая сторона.
   */
   PROCEDURE complete_Zip (
      p_itm_id       IN  MI_0600.ITM_ID%TYPE,
      p_processed_at OUT MI_0600.PROCESSED_AT%TYPE
   );


   /*
      Возвращает дату без времени из самой поздней метки DSEND_STAMP
      архивов с указанным внутренним именем файла. При поиске убирает
      крайние пробелы и игнорирует регистр. При отсутствии метки даёт NULL.
   */
   FUNCTION get_Fns_File_Inqueue_Date (
      p_file_name IN MI_0600_F.CZIP_FILE_NAME%TYPE
   )
      RETURN DATE;


   /*
      Применяет результат обработки архива по UUID запроса, элемента
      и сообщения. MI_Item_Result_Api проверяет повтор, блокирует нужные
      записи и сохраняет результат. Для положительного ответа он вызывает
      map_Item_Result, а для отрицательного берёт код из p_response_code.
      Коды результата: 0 — применено, 1 — уже применено для того же сообщения,
      2 — применён результат другого сообщения, -1 — ошибка.
   */
   PROCEDURE apply_Item_Result (
      p_request_uuid      IN MI_REQ.EXTERNAL_UUID%TYPE,
      p_message_uuid      IN MI_REQ.MESSAGE_UUID%TYPE,
      p_item_uuid         IN MI_0600.EXTERNAL_UUID%TYPE,

      p_response_kind     IN NUMBER,

      p_response_code     IN MI_REQ.RESULT_CODE%TYPE,
      p_response_info     IN MI_REQ.RESULT_INFO%TYPE,
      p_response_details  IN CLOB,
      p_response_time     IN TIMESTAMP WITH TIME ZONE,

      p_payload_text      IN CLOB,
      p_payload_type      IN VARCHAR2,

      p_ret_code          OUT NUMBER,
      p_ret_info          OUT VARCHAR2
   );


   /*
      Разбирает JSON ответа на поля state, message и errorCode.
      При state >= 0 возвращает state и message. При отрицательном или
      отсутствующем state возвращает RESPONSE_FAIL, текст ошибки и,
      если задан, errorCode. Итоговые поля элемента сохраняет MI_Item_Result_Api.
   */
   PROCEDURE map_Item_Result (
      p_itm_id        IN  NUMBER,
      p_payload_text  IN  CLOB,
      p_payload_type  IN  VARCHAR2,
      p_ires_code     OUT NUMBER,
      p_cres_info     OUT CLOB
   );


   /*
      Триггер T_AU_MI_REQ__0600_SENT вызывает процедуру при установке SENT.
      Процедура ставит DSEND_STAMP, если метка ещё пуста.
   */
   PROCEDURE on_Request_Sent (
      p_req_id IN MI_REQ.REQ_ID%TYPE
   );

   /* */
   PROCEDURE get_Schedule_Config (
      p_use_Schedule  OUT  PLS_INTEGER,
      p_is_Workday    OUT  PLS_INTEGER,
      p_begin_time    OUT  VARCHAR2,          -- 'HH24:MI'
      p_end_time      OUT  VARCHAR2,
      p_schedule_info OUT  VARCHAR2,
      p_resolved_date OUT  DATE,
      p_ret_code      OUT  PLS_INTEGER,
      p_ret_info      OUT  VARCHAR2,
      p_on_date       IN   DATE DEFAULT NULL
   );
   
   /* 
      Принудительный сброс кэша расписания.
      
      Вызывать, когда состав сотрудников или календарь 
      изменились в течение дня и результат должен 
      пересчитаться немедленно.
   */
   PROCEDURE reset_Schedule_Cache;


END MI_0600_Api;
/
CREATE OR REPLACE PACKAGE BODY MI_0600_Api
IS

   /* Имя журнала пакета. */
   cLogger CONSTANT VARCHAR2(64) := 'mi.0600';

   cSchedule_Cache_Ns  CONSTANT MI_CACHE.CACHE_NS%TYPE := 'MI_0600.SCHEDULE';
   cSchedule_Lock_Ns   CONSTANT MI_CACHE.CACHE_NS%TYPE := 'MI_0600.SCHEDULE.LOCK';
   cSchedule_Lock_Key  CONSTANT MI_CACHE.CACHE_KEY%TYPE := 'REFRESH';
   cTime_Mask          CONSTANT VARCHAR2(7) := 'HH24:MI';
   cDate_Mask          CONSTANT VARCHAR2(10) := 'YYYY-MM-DD';

   /* Глобальный логгер */
   g_log CONSTANT MI_Logger_T := MI_Logger_T( p_logger_name  => cLogger, p_package_name => $$PLSQL_UNIT );
   
   /* Исключение конфликта имени архива для проброса в вызывающий код. */
   e_Duplicate_Archive EXCEPTION;
   PRAGMA EXCEPTION_INIT(e_Duplicate_Archive, -20022);

   /* Версия */
   FUNCTION get_Version
      RETURN VARCHAR2
   IS
   BEGIN
      RETURN VERSION;
   END get_Version;


   /* Выделяет входящие виды 602/604/612 для поиска повтора доставки. */
   FUNCTION is_Responder_Inf (
      p_inf_id IN MI_REQ.INF_ID%TYPE
   )
      RETURN BOOLEAN
   IS
   BEGIN
      RETURN p_inf_id IN (602, 604, 612);
   END is_Responder_Inf;


   /*
      Формирует результат регистрации или повтора для JDBC-обёртки.
   */
   FUNCTION success_Result (
      p_code             IN VARCHAR2,
      p_info             IN VARCHAR2,
      p_ret_code         IN PLS_INTEGER,

      p_req_id           IN MI_REQ.REQ_ID%TYPE,
      p_itm_id           IN MI_0600.ITM_ID%TYPE
   )
      RETURN MI_ResultCtx.exec_Result_t
   IS
      l_result MI_ResultCtx.exec_Result_t;
   BEGIN
      l_result := MI_ResultCtx.success( p_code => p_code, p_info => p_info );

      MI_ResultCtx.put_Number(l_result, 'ret_code', p_ret_code);
      MI_ResultCtx.put_Number(l_result, 'req_id', p_req_id);
      MI_ResultCtx.put_Number(l_result, 'itm_id', p_itm_id);

      RETURN l_result;
      
   END success_Result;


   /* Формирует ошибку MI_ResultCtx с кодом RET_FAIL и известными идентификаторами. */
   FUNCTION failure_Result (
      p_code      IN VARCHAR2,
      p_info      IN VARCHAR2,
      p_details   IN CLOB                 DEFAULT NULL,
      p_req_id    IN MI_REQ.REQ_ID%TYPE   DEFAULT NULL,
      p_itm_id    IN MI_0600.ITM_ID%TYPE  DEFAULT NULL
   )
      RETURN MI_ResultCtx.exec_Result_t
   IS
      l_result MI_ResultCtx.exec_Result_t;
   BEGIN
      l_result :=
         MI_ResultCtx.failure(
            p_code    => p_code,
            p_info    => p_info,
            p_details => p_details
         );

      l_result.parameters('ret_code') := TO_CHAR(RET_FAIL);

      IF p_req_id IS NOT NULL THEN
         l_result.parameters('req_id') := TO_CHAR(p_req_id);
      END IF;

      IF p_itm_id IS NOT NULL THEN
         l_result.parameters('itm_id') := TO_CHAR(p_itm_id);
      END IF;

      RETURN l_result;

   END failure_Result;


   /*
      Пишет переданные имена в MI_0600_F. Убирает крайние пробелы, пропускает
      пустые значения и повторные имена внутри одного элемента архива.
   */
   PROCEDURE insert_File_Names (
      p_itm_id      IN MI_0600.ITM_ID%TYPE,
      p_file_names  IN SYS.ODCIVARCHAR2LIST
   )
   IS
      l_file_name  MI_0600_F.CZIP_FILE_NAME%TYPE;
   BEGIN
      FOR i IN 1 .. p_file_names.COUNT LOOP
   
         l_file_name := TRIM(p_file_names(i));

         IF l_file_name IS NOT NULL THEN

            BEGIN
            
               INSERT INTO MI_0600_F 
                  ( ITM_ID, CZIP_FILE_NAME )
               VALUES 
                  ( p_itm_id, l_file_name );

            EXCEPTION
               /* Повторяющиеся имена в одном списке не дублируют ссылку. */
               WHEN DUP_VAL_ON_INDEX THEN
                  NULL;
            END;
            
         END IF;

      END LOOP;

   EXCEPTION
      /* Неинициализированная коллекция означает, что список имён не передан. */
      WHEN COLLECTION_IS_NULL THEN
           NULL;
   END insert_File_Names;


   /* Проверяет, занято ли имя CZIP_NAME в MI_0600. */
   FUNCTION archive_Exists (
      p_czip_name IN MI_0600.CZIP_NAME%TYPE
   )
      RETURN BOOLEAN
   IS
      l_exists PLS_INTEGER;
   BEGIN
   
      SELECT 1
        INTO l_exists
        FROM MI_0600
       WHERE CZIP_NAME = p_czip_name;

      RETURN TRUE;

   EXCEPTION
      WHEN NO_DATA_FOUND THEN
         RETURN FALSE;
   END archive_Exists;


   /* Поднимает ORA-20022 и включает конфликтующее имя архива в сообщение. */
   PROCEDURE raise_Duplicate_Archive (
      p_czip_name IN MI_0600.CZIP_NAME%TYPE
   )
   IS
   BEGIN
      RAISE_APPLICATION_ERROR( ERR_DUPLICATE_ARCHIVE, 'MI_0600_DUPLICATE_ARCHIVE: archive already registered: ' || p_czip_name );
   END raise_Duplicate_Archive;


   /*
      Проверяет параметры, вычисляет недостающие метаданные, ищет повтор
      доставки и проверяет уникальность имени. Перед записью ставит точку
      сохранения, затем создаёт MI_REQ, сохраняет BLOB и пишет имена файлов.
      При конфликте откатывает свои изменения и для 602/604/612 повторно
      ищет зарегистрированную доставку. Если повтор не найден, возвращает
      код ошибки либо поднимает ORA-20022 при конфликте имени.
   */
   FUNCTION create_Request_Impl (
      p_inf_id                IN MI_REQ.INF_ID%TYPE,
      
      p_czip_name             IN MI_0600.CZIP_NAME%TYPE,
      p_bzip_data             IN MI_0600.BZIP_DATA%TYPE,
      p_izip_size             IN MI_0600.IZIP_SIZE%TYPE,
      p_izip_files_count      IN MI_0600.IZIP_FILES_COUNT%TYPE,
      p_file_names            IN SYS.ODCIVARCHAR2LIST,

      p_original_req_uuid     IN MI_REQ.ORIGINAL_REQ_UUID%TYPE,
      p_message_uuid          IN MI_REQ.MESSAGE_UUID%TYPE,
      p_ctaxreq_id            IN MI_REQ.CTAXREQ_ID%TYPE,
      p_icreate_type          IN MI_0600.ICREATE_TYPE%TYPE
   )
      RETURN MI_ResultCtx.exec_Result_t
   IS
      l_czip_name          MI_0600.CZIP_NAME%TYPE;
      l_zip_size           MI_0600.IZIP_SIZE%TYPE;
      l_zip_files_count    MI_0600.IZIP_FILES_COUNT%TYPE;

      l_req_id             MI_REQ.REQ_ID%TYPE;
      l_itm_id             MI_0600.ITM_ID%TYPE;
      l_item_uuid          MI_0600.EXTERNAL_UUID%TYPE;
      l_correlation_id     MI_REQ.CORRELATION_ID%TYPE;
      l_original_req_uuid  VARCHAR2(32767);
      l_message_uuid       VARCHAR2(32767);
      l_delivery_uuid      VARCHAR2(36);

      l_request_result     MI_ResultCtx.exec_Result_t;
      l_result             MI_ResultCtx.exec_Result_t;

      l_savepoint_name     DCL.T_Name;
      l_sqlcode            PLS_INTEGER;
      l_sqlerrm            VARCHAR2(2000);

      l_log                MI_Logger_T := g_log;


      /*
         Ищет уже зарегистрированный запрос по INF_ID и нормализованному
         UUID доставки вместе со связанным элементом MI_0600. Заполняет
         l_result с RET_EXISTS. Если нашёлся только MI_REQ, ITM_ID пуст.
      */
      FUNCTION find_Responder_Duplicate
         RETURN BOOLEAN
      IS
      BEGIN
         IF l_delivery_uuid IS NULL OR NOT is_Responder_Inf(p_inf_id) THEN
            RETURN FALSE;
         END IF;

         BEGIN
            SELECT r.REQ_ID,
                   i.ITM_ID,
                   r.CORRELATION_ID
              INTO l_req_id,
                   l_itm_id,
                   l_correlation_id
              FROM MI_REQ r
              LEFT JOIN MI_0600 i ON i.REQ_ID = r.REQ_ID
             WHERE r.INF_ID = p_inf_id
               AND CASE WHEN r.INF_ID IN (602, 604, 612)
                        THEN COALESCE(r.ORIGINAL_REQ_UUID, r.MESSAGE_UUID)
                   END = l_delivery_uuid
               AND CASE WHEN r.INF_ID IN (602, 604, 612)
                         AND COALESCE(r.ORIGINAL_REQ_UUID, r.MESSAGE_UUID) IS NOT NULL
                        THEN r.INF_ID
                   END = p_inf_id;

         EXCEPTION
            WHEN NO_DATA_FOUND THEN
               RETURN FALSE;
         END;

         l_log.context (
            p_inf_id         => p_inf_id,
            p_req_id         => l_req_id,
            p_itm_id         => l_itm_id,
            p_correlation_id => l_correlation_id
         );

         l_log.info(
            p_message_text => 'Responder request already exists',
            p_action_code  => CASE WHEN l_original_req_uuid IS NULL
                                   THEN 'duplicate_message'
                                   ELSE 'duplicate_original_request' END
         );

         l_result :=
            success_Result(
               p_code         => 'MI_0600_REQUEST_EXISTS',
               p_info         => 'Incoming request already exists',
               p_ret_code     => RET_EXISTS,
               p_req_id       => l_req_id,
               p_itm_id       => l_itm_id
            );

         RETURN TRUE;

      END find_Responder_Duplicate;


   BEGIN
   
      l_log.context(p_inf_id => p_inf_id);

      l_czip_name := TRIM(p_czip_name);
      l_log.enter_f( p_function_name => 'create_Request', p_message_text  => 'inf_id=' || p_inf_id || ', zip=' || l_czip_name );

      IF p_inf_id IS NULL THEN
         RETURN failure_Result(
            p_code => 'MI_0600_INVALID_INF_ID',
            p_info => 'p_inf_id must not be NULL'
         );
      END IF;

      IF l_czip_name IS NULL THEN
         RETURN
            failure_Result(
               p_code => 'MI_0600_INVALID_ZIP_NAME',
               p_info => 'p_czip_name must not be NULL or blank'
            );
      END IF;

      IF p_bzip_data IS NULL THEN
         RETURN
            failure_Result(
               p_code => 'MI_0600_ZIP_REQUIRED',
               p_info => 'p_bzip_data must not be NULL'
            );
      END IF;

      l_original_req_uuid := MI_Utils.normalyze_Uuid(p_original_req_uuid);
      l_message_uuid      := MI_Utils.normalyze_Uuid(p_message_uuid);

      IF l_original_req_uuid IS NOT NULL AND NOT MI_Utils.is_Uuid(l_original_req_uuid)
      THEN
         RETURN
            failure_Result(
               p_code => 'MI_0600_INVALID_ORIGINAL_UUID',
               p_info => 'p_original_req_uuid must be a valid UUID'
            );
      END IF;

      IF l_message_uuid IS NOT NULL AND NOT MI_Utils.is_Uuid(l_message_uuid)
      THEN
         RETURN
            failure_Result(
               p_code => 'MI_0600_INVALID_MESSAGE_UUID',
               p_info => 'p_message_uuid must be a valid UUID'
            );
      END IF;

      l_delivery_uuid := COALESCE(l_original_req_uuid, l_message_uuid);

      IF p_icreate_type IS NULL THEN
         RETURN
            failure_Result(
               p_code => 'MI_0600_INVALID_CREATE_TYPE',
               p_info => 'p_icreate_type must not be NULL'
            );
      END IF;

      l_zip_size := p_izip_size;

      IF l_zip_size IS NULL THEN
         l_zip_size := DBMS_LOB.getlength(p_bzip_data);
      END IF;

      l_zip_files_count := p_izip_files_count;

      IF l_zip_files_count IS NULL THEN
         BEGIN
            l_zip_files_count := p_file_names.COUNT;
         EXCEPTION
            WHEN COLLECTION_IS_NULL THEN
               NULL;
         END;
      END IF;


      IF find_Responder_Duplicate THEN
         l_log.exit_f(
            p_function_name => 'create_Request',
            p_message_text  => l_result.result_code
         );

         RETURN l_result;
      END IF;

      IF archive_Exists(l_czip_name) THEN
         raise_Duplicate_Archive(l_czip_name);
      END IF;

      MI_Transaction.create_Savepoint(l_savepoint_name);

      l_request_result :=
         MI_Request_Api.create_Request(
            p_inf_id            => p_inf_id,
            p_original_req_uuid => l_original_req_uuid,
            p_ctaxreq_id        => p_ctaxreq_id,
            p_message_uuid      => l_message_uuid,
            p_status_cd         => MI_Request_Api.STATUS_NEW
         );

      IF MI_ResultCtx.is_Failed(l_request_result) THEN

         MI_Transaction.rollback_Savepoint(l_savepoint_name, l_log);

         IF find_Responder_Duplicate THEN
            RETURN l_result;
         END IF;

         l_result :=
            MI_ResultCtx.wrap_Exception(
               p_cause => l_request_result,
               p_code  => 'MI_0600_REQUEST_HEADER_FAILED',
               p_info  => 'Не удалось создать MI_REQ для MI_0600'
            );

         l_result.parameters('ret_code') := TO_CHAR(RET_FAIL);
         
         RETURN l_result;
         
      END IF;

      l_req_id         := TO_NUMBER(l_request_result.parameters('req_id'));
      l_correlation_id := l_request_result.parameters('correlation_id');
      l_item_uuid      := MI_Utils.uuid_V7;

      l_log.context(
         p_inf_id         => p_inf_id,
         p_req_id         => l_req_id,
         p_correlation_id => l_correlation_id
      );

      INSERT INTO MI_0600 (
         EXTERNAL_UUID,
         REQ_ID,
         CZIP_NAME,
         BZIP_DATA,
         IZIP_SIZE,
         IZIP_FILES_COUNT,
         ICREATE_TYPE
      )
      VALUES (
         l_item_uuid,
         l_req_id,
         l_czip_name,
         p_bzip_data,
         l_zip_size,
         l_zip_files_count,
         p_icreate_type
      )
      RETURNING ITM_ID
           INTO l_itm_id;

      l_log.context(
         p_inf_id         => p_inf_id,
         p_req_id         => l_req_id,
         p_itm_id         => l_itm_id,
         p_correlation_id => l_correlation_id
      );

      insert_File_Names(
         p_itm_id     => l_itm_id,
         p_file_names => p_file_names
      );

      l_log.info(
         p_message_text => 'MI_0600 request created',
         p_action_code  => 'create'
      );

      l_log.exit_f(
         p_function_name => 'create_Request',
         p_message_text  => 'MI_0600 request created'
      );

      RETURN
         success_Result(
            p_code     => 'MI_0600_REQUEST_CREATED',
            p_info     => 'MI_0600 request created',
            p_ret_code => RET_OK,
            p_req_id   => l_req_id,
            p_itm_id   => l_itm_id
         );

   EXCEPTION
      WHEN e_Duplicate_Archive THEN
         MI_Transaction.rollback_Savepoint(l_savepoint_name, l_log);

         IF find_Responder_Duplicate THEN
            RETURN l_result;
         END IF;

         l_log.error(
            p_message_text => 'Duplicate final archive rejected',
            p_action_code  => 'duplicate_archive',
            p_details_text => TO_CLOB('czip_name=' || l_czip_name)
         );

         RAISE;

      WHEN DUP_VAL_ON_INDEX THEN
         l_sqlcode := SQLCODE;
         l_sqlerrm := SQLERRM;

         MI_Transaction.rollback_Savepoint(l_savepoint_name, l_log);

         IF find_Responder_Duplicate THEN
            RETURN l_result;
         END IF;

         /* Ограничение UK_MI_0600__CZIP_NAME защищает при параллельной регистрации. */
         IF archive_Exists(l_czip_name) THEN
            l_log.error(
               p_message_text => 'Concurrent duplicate archive rejected',
               p_action_code  => 'duplicate_archive',
               p_details_text => TO_CLOB(l_sqlerrm)
            );

            raise_Duplicate_Archive(l_czip_name);
         END IF;

         l_log.error(
            p_message_text => 'create_Request unique constraint failed',
            p_action_code  => 'create',
            p_details_text => TO_CLOB(l_sqlerrm)
         );

         l_result :=
            MI_ResultCtx.from_Exception(
               p_sqlcode => l_sqlcode,
               p_sqlerrm => l_sqlerrm,
               p_code    => 'MI_0600_CREATE_CONFLICT',
               p_info    => 'Конфликт уникальности при создании MI_0600'
            );

         l_result.parameters('ret_code') := TO_CHAR(RET_FAIL);
         RETURN l_result;

      WHEN MI_Transaction.savepoint_Failed_Exc THEN
         MI_Transaction.rollback_Savepoint(l_savepoint_name, l_log);
         RAISE;

      WHEN OTHERS THEN
         l_sqlcode := SQLCODE;
         l_sqlerrm := SQLERRM;

         MI_Transaction.rollback_Savepoint(l_savepoint_name, l_log);

         l_log.error(
            p_message_text => 'create_Request failed',
            p_action_code  => 'create',
            p_details_text => TO_CLOB(l_sqlerrm)
         );

         l_result :=
            MI_ResultCtx.from_Exception(
               p_sqlcode => l_sqlcode,
               p_sqlerrm => l_sqlerrm,
               p_code    => 'MI_0600_CREATE_FAILED',
               p_info    => 'Не удалось создать MI_0600 request'
            );

         l_result.parameters('ret_code') := TO_CHAR(RET_FAIL);
         RETURN l_result;
   END create_Request_Impl;


   /*
      Обёртка JDBC. Вызывает create_Request_Impl и раскладывает результат
      MI_ResultCtx по OUT-параметрам. Пробрасывает ORA-20022 вызывающему коду.
   */
   PROCEDURE create_Request (
      p_inf_id                IN MI_REQ.INF_ID%TYPE,
      p_czip_name             IN MI_0600.CZIP_NAME%TYPE,
      p_bzip_data             IN MI_0600.BZIP_DATA%TYPE,
      p_izip_size             IN MI_0600.IZIP_SIZE%TYPE,
      p_izip_files_count      IN MI_0600.IZIP_FILES_COUNT%TYPE,
      p_file_names            IN SYS.ODCIVARCHAR2LIST,

      p_req_id                OUT MI_REQ.REQ_ID%TYPE,
      p_itm_id                OUT MI_0600.ITM_ID%TYPE,
      p_ret_code              OUT NUMBER,
      p_ret_info              OUT VARCHAR2,

      p_original_req_uuid     IN MI_REQ.ORIGINAL_REQ_UUID%TYPE,
      p_message_uuid          IN MI_REQ.MESSAGE_UUID%TYPE,
      p_ctaxreq_id            IN MI_REQ.CTAXREQ_ID%TYPE,
      p_icreate_type          IN MI_0600.ICREATE_TYPE%TYPE
   )
   IS
      l_result MI_ResultCtx.exec_Result_t;
   BEGIN
      p_req_id   := NULL;
      p_itm_id   := NULL;
      p_ret_code := RET_FAIL;
      p_ret_info := NULL;

      l_result :=
         create_Request_Impl(
            p_inf_id            => p_inf_id,
            p_czip_name         => p_czip_name,
            p_bzip_data         => p_bzip_data,
            p_izip_size         => p_izip_size,
            p_izip_files_count  => p_izip_files_count,
            p_file_names        => p_file_names,
            p_original_req_uuid => p_original_req_uuid,
            p_message_uuid      => p_message_uuid,
            p_ctaxreq_id        => p_ctaxreq_id,
            p_icreate_type      => p_icreate_type
         );

      p_req_id :=
         MI_ResultCtx.result_Number(
            p_result => l_result,
            p_name   => 'req_id'
         );

      p_itm_id :=
         MI_ResultCtx.result_Number(
            p_result => l_result,
            p_name   => 'itm_id'
         );

      MI_ResultCtx.export_Jdbc_Result(
         p_result        => l_result,
         p_success_code  => RET_OK,
         p_failure_code  => RET_FAIL,
         p_ret_code      => p_ret_code,
         p_ret_info      => p_ret_info
      );

   EXCEPTION
      WHEN e_Duplicate_Archive OR MI_Transaction.savepoint_Failed_Exc THEN
         RAISE;

      WHEN OTHERS THEN
         p_req_id   := NULL;
         p_itm_id   := NULL;

         p_ret_code := RET_FAIL;
         p_ret_info := SUBSTR( 'MI_0600_JDBC_WRAPPER_FAILED: ' || SQLERRM, 1, 4000 );

         g_log.error (
            p_message_text => 'create_Request JDBC wrapper failed',
            p_action_code  => 'jdbc_wrapper',
            p_details_text => TO_CLOB(SQLERRM)
         );
   END create_Request;


   PROCEDURE take_Zip_Impl (
      p_filter_inf_id IN     MI_REQ.INF_ID%TYPE,
      p_itm_id           OUT MI_0600.ITM_ID%TYPE,
      p_inf_id           OUT MI_REQ.INF_ID%TYPE,
      p_czip_name        OUT MI_0600.CZIP_NAME%TYPE,
      p_bzip_data        OUT MI_0600.BZIP_DATA%TYPE,
      p_log           IN OUT MI_Logger_T
   )
   IS
      CURSOR c_incoming IS
         SELECT i.ITM_ID, r.INF_ID, i.REQ_ID, i.CZIP_NAME
           FROM MI_0600 i
           JOIN MI_REQ r ON r.REQ_ID = i.REQ_ID
          WHERE r.INF_ID IN (602, 604, 612)
            AND (p_filter_inf_id IS NULL OR r.INF_ID = p_filter_inf_id)
            AND i.TAKEN_AT IS NULL
            AND DBMS_LOB.getlength(i.BZIP_DATA) > 0
          ORDER BY i.CREATED_AT, i.ITM_ID
          FOR UPDATE OF i.TAKEN_AT SKIP LOCKED;

      l_zip       c_incoming%ROWTYPE;
      l_bzip_data MI_0600.BZIP_DATA%TYPE;
   BEGIN
      OPEN c_incoming;
      LOOP
         FETCH c_incoming INTO l_zip;
         EXIT WHEN c_incoming%NOTFOUND;

         -- Строка могла быть обработана другой сессией после открытия курсора.
         UPDATE MI_0600
            SET TAKEN_AT = SYSTIMESTAMP
          WHERE ITM_ID = l_zip.ITM_ID
            AND TAKEN_AT IS NULL
         RETURNING BZIP_DATA INTO l_bzip_data;

         IF SQL%ROWCOUNT = 1 THEN
            p_itm_id    := l_zip.ITM_ID;
            p_inf_id    := l_zip.INF_ID;
            p_czip_name := l_zip.CZIP_NAME;
            p_bzip_data := l_bzip_data;
            p_log.context(p_inf_id => l_zip.INF_ID, p_req_id => l_zip.REQ_ID, p_itm_id => l_zip.ITM_ID);
            EXIT;
         END IF;
      END LOOP;
      CLOSE c_incoming;
   EXCEPTION
      WHEN OTHERS THEN
         IF c_incoming%ISOPEN THEN
            CLOSE c_incoming;
         END IF;
         RAISE;
   END take_Zip_Impl;


   PROCEDURE take_Zip (
      p_itm_id    OUT MI_0600.ITM_ID%TYPE,
      p_inf_id    OUT MI_REQ.INF_ID%TYPE,
      p_czip_name OUT MI_0600.CZIP_NAME%TYPE,
      p_bzip_data OUT MI_0600.BZIP_DATA%TYPE
   )
   IS
      l_log MI_Logger_T := g_log;
   BEGIN
      l_log.enter_f('take_Zip');

      take_Zip_Impl(NULL, p_itm_id, p_inf_id, p_czip_name, p_bzip_data, l_log);

      l_log.exit_f('take_Zip', CASE WHEN p_itm_id IS NULL THEN 'RET_NO_DATA' ELSE 'RET_OK' END);
   EXCEPTION
      WHEN OTHERS THEN
         l_log.log_Exception('take_Zip', SQLCODE, SQLERRM, 'take_zip');
         RAISE;
   END take_Zip;


   PROCEDURE take_Zip_With_Itm_Id (
      p_inf_id    IN  MI_REQ.INF_ID%TYPE,
      p_itm_id    OUT MI_0600.ITM_ID%TYPE,
      p_czip_name OUT MI_0600.CZIP_NAME%TYPE,
      p_bzip_data OUT MI_0600.BZIP_DATA%TYPE
   )
   IS
      l_taken_inf_id MI_REQ.INF_ID%TYPE;
      l_log          MI_Logger_T := g_log;
   BEGIN
      l_log.enter_f('take_Zip_With_Itm_Id', 'inf_id=' || NVL(TO_CHAR(p_inf_id), '<NULL>'));
      l_log.context(p_inf_id => p_inf_id);

      IF p_inf_id IS NOT NULL THEN
         take_Zip_Impl(p_inf_id, p_itm_id, l_taken_inf_id, p_czip_name, p_bzip_data, l_log);
      END IF;

      l_log.exit_f('take_Zip_With_Itm_Id', CASE WHEN p_itm_id IS NULL THEN 'RET_NO_DATA' ELSE 'RET_OK' END);
   EXCEPTION
      WHEN OTHERS THEN
         l_log.log_Exception('take_Zip_With_Itm_Id', SQLCODE, SQLERRM, 'take_zip_with_itm_id');
         RAISE;
   END take_Zip_With_Itm_Id;


   PROCEDURE complete_Zip (
      p_itm_id       IN  MI_0600.ITM_ID%TYPE,
      p_processed_at OUT MI_0600.PROCESSED_AT%TYPE
   )
   IS
      l_log MI_Logger_T := g_log;
   BEGIN
      l_log.enter_f('complete_Zip', 'itm_id=' || NVL(TO_CHAR(p_itm_id), '<NULL>'));
      l_log.context(p_itm_id => p_itm_id);

      UPDATE MI_0600
         SET PROCESSED_AT = SYSTIMESTAMP
       WHERE ITM_ID = p_itm_id
         AND TAKEN_AT IS NOT NULL
         AND PROCESSED_AT IS NULL
      RETURNING PROCESSED_AT INTO p_processed_at;

      IF SQL%ROWCOUNT = 0 THEN
         BEGIN
            SELECT PROCESSED_AT
              INTO p_processed_at
              FROM MI_0600
             WHERE ITM_ID = p_itm_id;
         EXCEPTION
            WHEN NO_DATA_FOUND THEN
               p_processed_at := NULL;
         END;
      END IF;

      l_log.exit_f('complete_Zip', CASE WHEN p_processed_at IS NULL THEN 'RET_NO_DATA' ELSE 'RET_OK' END);
   EXCEPTION
      WHEN OTHERS THEN
         l_log.log_Exception('complete_Zip', SQLCODE, SQLERRM, 'complete_zip');
         RAISE;
   END complete_Zip;


   FUNCTION get_Fns_File_Inqueue_Date (
      p_file_name IN MI_0600_F.CZIP_FILE_NAME%TYPE
   )
      RETURN DATE
   IS
      l_result DATE;
   BEGIN
      IF TRIM(p_file_name) IS NULL THEN
         RETURN NULL;
      END IF;

      SELECT MAX(TRUNC(CAST(h.DSEND_STAMP AS DATE)))
        INTO l_result
        FROM MI_0600 h
        JOIN MI_0600_F f
          ON f.ITM_ID = h.ITM_ID
       WHERE UPPER(TRIM(f.CZIP_FILE_NAME)) = UPPER(TRIM(p_file_name));

      RETURN l_result;
   END get_Fns_File_Inqueue_Date;


   /*
      Передаёт результат и маппер MI_0600 в общий обработчик.
      Возвращает результат обработки через JDBC-параметры.
   */
   PROCEDURE apply_Item_Result (
      p_request_uuid      IN MI_REQ.EXTERNAL_UUID%TYPE,
      p_message_uuid      IN MI_REQ.MESSAGE_UUID%TYPE,
      p_item_uuid         IN MI_0600.EXTERNAL_UUID%TYPE,

      p_response_kind     IN NUMBER,

      p_response_code     IN MI_REQ.RESULT_CODE%TYPE,
      p_response_info     IN MI_REQ.RESULT_INFO%TYPE,
      p_response_details  IN CLOB,
      p_response_time     IN TIMESTAMP WITH TIME ZONE,

      p_payload_text      IN CLOB,
      p_payload_type      IN VARCHAR2,

      p_ret_code          OUT NUMBER,
      p_ret_info          OUT VARCHAR2
   )
   IS
      l_response_kind PLS_INTEGER;
      l_result        MI_ResultCtx.exec_Result_t;
   BEGIN
      p_ret_code := MI_Item_Result_Api.RET_FAIL;
      p_ret_info := NULL;
      l_response_kind := p_response_kind;

      g_log.enter_f(
         p_function_name => 'apply_Item_Result',
         p_message_text  => 'item_uuid=' || MI_Utils.normalyze_Uuid(p_item_uuid)
      );

      l_result :=
         MI_Item_Result_Api.apply_Item_Result(
            p_item_table        => 'MI_0600',
            p_payload_mapper    => 'MI_0600_API.MAP_ITEM_RESULT',
            p_request_uuid      => p_request_uuid,
            p_message_uuid      => p_message_uuid,
            p_item_uuid         => p_item_uuid,
            p_response_kind     => l_response_kind,
            p_response_code     => p_response_code,
            p_response_info     => p_response_info,
            p_response_details  => p_response_details,
            p_response_time     => p_response_time,
            p_payload_text      => p_payload_text,
            p_payload_type      => p_payload_type
         );

      g_log.exit_f(
         p_function_name => 'apply_Item_Result',
         p_message_text  => NVL(l_result.result_code, '<NULL>')
      );

      MI_ResultCtx.export_Jdbc_Result(
         p_result        => l_result,
         p_success_code  => RET_OK,
         p_failure_code  => RET_FAIL,
         p_ret_code      => p_ret_code,
         p_ret_info      => p_ret_info
      );

   EXCEPTION
      WHEN MI_Transaction.savepoint_Failed_Exc THEN
         RAISE;

      WHEN OTHERS THEN

         p_ret_code := MI_Item_Result_Api.RET_FAIL;
         p_ret_info := SUBSTR( 'MI_0600_JDBC_WRAPPER_FAILED: ' || SQLERRM, 1, 4000 );

         g_log.error(
            p_message_text => 'apply_Item_Result JDBC wrapper failed',
            p_action_code  => 'jdbc_wrapper',
            p_details_text => TO_CLOB(SQLERRM)
         );

   END apply_Item_Result;


   /* */
   PROCEDURE map_Item_Result (
      p_itm_id        IN  NUMBER,
      p_payload_text  IN  CLOB,
      p_payload_type  IN  VARCHAR2,
      p_ires_code     OUT NUMBER,
      p_cres_info     OUT CLOB
   )
   IS
      l_state       NUMBER;
      l_message     VARCHAR2(2000);
      l_error_code  VARCHAR2(100);
      l_log         MI_Logger_T := g_log;
   BEGIN
      l_log.context(p_itm_id => p_itm_id);

      IF LOWER(TRIM(p_payload_type)) <> 'json' THEN
         RAISE_APPLICATION_ERROR( -20021, 'MI_0600 payload mapper supports JSON only' );
      END IF;

      SELECT JSON_VALUE( p_payload_text, '$.state' RETURNING NUMBER NULL ON ERROR  ),
             JSON_VALUE( p_payload_text, '$.message' RETURNING VARCHAR2(2000) NULL ON ERROR ),
             JSON_VALUE( p_payload_text, '$.errorCode' RETURNING VARCHAR2(100) NULL ON ERROR )
        INTO l_state,
             l_message,
             l_error_code
        FROM DUAL;

      IF l_state IS NOT NULL AND l_state >= 0 THEN
         p_ires_code := l_state;
         p_cres_info := TO_CLOB(l_message);

      ELSE
         p_ires_code := MI_Item_Result_Api.RESPONSE_FAIL;
         p_cres_info := TO_CLOB(NVL(l_message, 'Ошибка обработки запроса'));

         IF l_error_code IS NOT NULL THEN
            p_cres_info := p_cres_info || TO_CLOB(' [' || l_error_code || ']');
         END IF;
         
      END IF;

      l_log.debug(
         p_message_text => 'MI_0600 payload mapped',
         p_action_code  => 'map_payload',
         p_details_text => TO_CLOB('ires_code=' || p_ires_code)
      );

   EXCEPTION
      WHEN OTHERS THEN
         l_log.error (
            p_message_text => 'map_Item_Result failed',
            p_action_code  => 'map_payload',
            p_details_text => TO_CLOB(SQLERRM)
         );

         RAISE;

   END map_Item_Result;


   /* */
   PROCEDURE on_Request_Sent (
      p_req_id IN MI_REQ.REQ_ID%TYPE
   )
   IS
   BEGIN

      UPDATE MI_0600
         SET DSEND_STAMP = SYSTIMESTAMP
       WHERE
             REQ_ID = p_req_id
         AND DSEND_STAMP IS NULL;

      IF SQL%ROWCOUNT > 0 THEN

         g_log.info (
            p_message_text => 'MI_0600 request marked as sent, req_id=' || p_req_id,
            p_action_code  => 'request_sent'
         );

      END IF;

   END on_Request_Sent;


   /* Дневной расчёт расписания без зависимости от текущего времени. */
   FUNCTION get_Sched_Calc( p_day IN DATE )
      RETURN VARCHAR2
   IS
      c_Def_Day_Beg  CONSTANT NUMBER := 10 / 24;   -- 10:00
      c_Def_Day_End  CONSTANT NUMBER := 18 / 24;   -- 18:00

      l_use_sched    VARCHAR2(4000);
      l_use          PLS_INTEGER;
      l_currency     VARCHAR2(100);
      l_workday      PLS_INTEGER;
      l_min_frac     NUMBER;
      l_max_frac     NUMBER;
   BEGIN

      l_use_sched := mi_prp.get_wsp_property( 600, 'USE_SCHEDULE', '1' );
      l_use       := CASE WHEN MI_utils.to_bool(l_use_sched) THEN 1 ELSE 0 END;

      IF l_use = 0 THEN
         RETURN '{"use":0,"workday":null,"beg":null,"end":null}';
      END IF;

      l_currency := mi_prp.get_wsp_property( 600, 'CURRENCY', NULL );

      -- Календарь не смог ответить (свойство не задано) - считаем день рабочим
      l_workday := 1 - NVL( pcaliso.is_workday( l_currency, p_day ), 0 );
      IF l_workday > 1 THEN
         l_workday := 1;
      END IF;

      IF l_workday = 0 THEN
         RETURN '{"use":1,"workday":0,"beg":null,"end":null}';
      END IF;

      -- Доступные сотрудники: 
      --   OPEN, 
      --   не уволен, 
      --   нет блокировки НА ЭТУ ДАТУ,
      --   есть права на АРМ. 
      -- Окна - только дневные (дробь суток).
      WITH duty_staff AS (
        SELECT NVL( CAST(usr.tWRTstart AS DATE) - TRUNC(CAST(usr.tWRTstart AS DATE)),
                    c_Def_Day_Beg ) AS beg_frac,
               NVL( CAST(usr.tWRTend   AS DATE) - TRUNC(CAST(usr.tWRTend   AS DATE)),
                    c_Def_Day_End ) AS end_frac
          FROM usr
         WHERE XXI_User.Get_Account_Status( usr.cUSRlogname ) = 'OPEN'
           AND usr.dUSRfire IS NULL
           AND NOT EXISTS (
                  SELECT NULL
                    FROM usr_block_period
                   WHERE user_id = usr.iUSRid
                     AND TRUNC(p_day) BETWEEN date_from AND date_to )
           AND ODB_Pkg.Is_Action( 6144, usr.iUSRid ) > 0
      )
      SELECT MIN( s.beg_frac ),
             MAX( s.end_frac )
        INTO l_min_frac,
             l_max_frac
        FROM duty_staff s;

      IF l_min_frac IS NULL THEN
         -- Доступных сотрудников нет
         RETURN '{"use":1,"workday":1,"beg":null,"end":null}';
      END IF;

      RETURN '{"use":1,"workday":1,"beg":"' || TO_CHAR(p_day + l_min_frac, cTime_Mask)
         || '","end":"' || TO_CHAR(p_day + l_max_frac, cTime_Mask) || '"}';

   END get_Sched_Calc;


   /* Сериализует расчёт и сброс кэша расписания. */
   PROCEDURE lock_Schedule_Cache
   IS
   BEGIN
      MI_Cache_Api.lock_Global_Key(cSchedule_Lock_Ns, cSchedule_Lock_Key);
   END lock_Schedule_Cache;


   /* Считывает зафиксированные данные и публикует расчёт при промахе. */
   FUNCTION load_Schedule_Day (
      p_day IN DATE,
      p_key IN MI_CACHE.CACHE_KEY%TYPE
   ) RETURN CLOB
   IS
      PRAGMA AUTONOMOUS_TRANSACTION;
      l_calc    CLOB;
      l_payload VARCHAR2(4000);
   BEGIN
      
      lock_Schedule_Cache;
      
      l_calc := MI_Cache_Api.get_Global_Json(cSchedule_Cache_Ns, p_key);
      
      IF l_calc IS NULL THEN
      
         l_payload := get_Sched_Calc(p_day);
         
         DBMS_LOB.createTemporary(l_calc, TRUE, DBMS_LOB.SESSION);
         DBMS_LOB.writeAppend(l_calc, LENGTH(l_payload), l_payload);
         
         MI_Cache_Api.put_Global_Value( cSchedule_Cache_Ns, p_key, p_cache_json => l_calc );
         
      END IF;
      COMMIT;
      
      RETURN l_calc;
      
   EXCEPTION
      WHEN OTHERS THEN
         ROLLBACK;
         IF DBMS_LOB.isTemporary(l_calc) = 1 THEN
            DBMS_LOB.freeTemporary(l_calc);
         END IF;
         RAISE;
   END load_Schedule_Day;


   /* Считает минуты от полуночи из времени в формате HH24:MI. */
   FUNCTION schedule_Minute_Of_Day(
      p_time IN VARCHAR2
   ) 
      RETURN PLS_INTEGER
   IS
   BEGIN
   
      IF NOT REGEXP_LIKE(p_time, '^([01][0-9]|2[0-3]):[0-5][0-9]$', 'c') THEN
         MI_ResultCtx.raise_Error('MI_0600_INVALID_SCHEDULE_TIME', 'Ожидается время в формате HH24:MI');
      END IF;
      
      RETURN TO_NUMBER( SUBSTR(p_time, 1, 2)) * 60 + TO_NUMBER(SUBSTR(p_time, 4, 2));
      
   END schedule_Minute_Of_Day;


   /* */
   PROCEDURE get_Schedule_Config (
      p_use_schedule  OUT  PLS_INTEGER,
      p_is_workday    OUT  PLS_INTEGER,
      p_begin_time    OUT  VARCHAR2,          -- 'HH24:MI'
      p_end_time      OUT  VARCHAR2,
      p_schedule_info OUT  VARCHAR2,
      p_resolved_date OUT  DATE,
      p_ret_code      OUT  PLS_INTEGER,
      p_ret_info      OUT  VARCHAR2,
      p_on_date       IN   DATE DEFAULT NULL
   )
   IS
      l_moment        DATE;      -- полный момент: дата + время
      l_day           DATE;      -- обрезанная дата (ключ кэша)
      l_day_text      VARCHAR2(10);
      l_calc          CLOB;
      l_beg_f         VARCHAR2(5);
      l_end_f         VARCHAR2(5);

      l_beg_min       PLS_INTEGER;
      l_end_min       PLS_INTEGER;
      l_now_min       PLS_INTEGER;
      l_duty          PLS_INTEGER;
   BEGIN

      g_log.enter_f (
         p_function_name => 'get_schedule_config',
         p_message_text  => 'Запрос конфигурации расписания, p_on_date='
                            || 
                            CASE 
                              WHEN p_on_date IS NULL THEN '<NULL>'
                            ELSE 
                              to_char( p_on_date, cDate_Mask ) || 'T' || TO_CHAR( p_on_date, cTime_Mask )
                            END
      );

      p_use_schedule  := NULL;
      p_is_workday    := NULL;
      p_begin_time    := NULL;
      p_end_time      := NULL;
      p_schedule_info := NULL;
      p_resolved_date := NULL;
      p_ret_code      := RET_FAIL;
      p_ret_info      := NULL;

      BEGIN

         -- Полный момент (не TRUNC!): если дату не передали - "сейчас"
         l_moment       := NVL( p_on_date, SYSDATE );
         l_day          := TRUNC( l_moment );
         l_day_text     := TO_CHAR(l_day, cDate_Mask, 'NLS_CALENDAR=GREGORIAN');
         
         p_resolved_date := l_day;

         l_calc := MI_Cache_Api.get_Global_Json(cSchedule_Cache_Ns, l_day_text);
         
         IF l_calc IS NULL THEN
            l_calc := load_Schedule_Day(l_day, l_day_text);
         END IF;

         SELECT JSON_VALUE(l_calc, '$.use'     RETURNING NUMBER ERROR ON ERROR),
                JSON_VALUE(l_calc, '$.workday' RETURNING NUMBER ERROR ON ERROR),
                JSON_VALUE(l_calc, '$.beg'     RETURNING VARCHAR2(5) ERROR ON ERROR),
                JSON_VALUE(l_calc, '$.end'     RETURNING VARCHAR2(5) ERROR ON ERROR)
           INTO p_use_schedule, p_is_workday, l_beg_f, l_end_f
           FROM DUAL;
           
         DBMS_LOB.freeTemporary(l_calc);

         l_calc := NULL;

         IF p_use_schedule = 0 THEN
            -- Расписание не используется, остальные параметры игнорируются
            NULL;
         ELSIF p_is_workday = 0 THEN
            p_schedule_info := '{"working":false,"reason":"nonWorkingDay","resolvedDate":"' || l_day_text || '"}';
         ELSE

            -- Момент суток в минутах: 0..1439
            l_now_min := schedule_Minute_Of_Day(TO_CHAR(l_moment, cTime_Mask));
            l_duty    := 0;

            IF l_beg_f IS NOT NULL AND l_end_f IS NOT NULL THEN
            
               l_beg_min := schedule_Minute_Of_Day(l_beg_f);
               l_end_min := schedule_Minute_Of_Day(l_end_f);

               IF l_beg_min <= l_now_min AND l_now_min <= l_end_min THEN
                  l_duty := 1;
               END IF;
               
            END IF;

            IF l_duty = 1 THEN
            
               p_begin_time := l_beg_f;
               p_end_time   := l_end_f;

               p_schedule_info := '{"working":true'
                  || ',"resolvedDate":"' || l_day_text || '"'
                  || ',"day_beg":' ||
                     CASE WHEN p_begin_time IS NULL
                          THEN 'null'
                          ELSE '"' || p_begin_time || '"'
                     END
                  || ',"day_end":' ||
                     CASE WHEN p_end_time IS NULL
                          THEN 'null'
                          ELSE '"' || p_end_time || '"'
                     END
                  || '}';
                  
            ELSE
            
               p_schedule_info := '{"working":false'
                  || ',"reason":"noUsersOnDuty"'
                  || ',"resolvedDate":"' || l_day_text || '"}';
                  
            END IF;

         END IF;

         p_ret_code := RET_OK;

         g_log.info (
            p_message_text => 'Конфигурация получена: use=' || p_use_schedule
               || ', workday=' || NVL(TO_CHAR(p_is_workday), '<NULL>')
               || ', duty=' || l_duty
               || ', beg=' || NVL(l_beg_f, '<NULL>')
               || ', end=' || NVL(l_end_f, '<NULL>')
               || ', cache_day=' || l_day_text
         );

      EXCEPTION
         WHEN OTHERS THEN
            p_ret_info := TO_CHAR(SQLCODE) || ': ' || SUBSTR(SQLERRM, 1, 4000);
            g_log.log_Exception (
               p_function_name => 'get_Schedule_Config',
               p_sqlcode       => SQLCODE,
               p_sqlerrm       => SQLERRM,
               p_action_code   => 'get',
               p_details_text  => ''
            );
            IF DBMS_LOB.isTemporary(l_calc) = 1 THEN
               DBMS_LOB.freeTemporary(l_calc);
            END IF;
      END;

      g_log.exit_f (
         p_function_name => 'get_Schedule_Config',
         p_message_text  => 'ret_code=' || p_ret_code
           || ', use_schedule='  || NVL( TO_CHAR(p_use_schedule), '<NULL>')
           || ', is_workday='    || NVL( TO_CHAR(p_is_workday), '<NULL>')
           || ', begin_time='    || NVL( p_begin_time, '<NULL>')
           || ', end_time='      || NVL( p_end_time, '<NULL>')
           || ', resolved_date=' || NVL(l_day_text, '<NULL>')
           || ', info='          || NVL( p_ret_info, '<NULL>')
      );

   END get_Schedule_Config;



   /* 
      Принудительный сброс кэша расписания.
      
      Вызывать, когда состав сотрудников или календарь 
      изменились в течение дня и результат должен 
      пересчитаться немедленно.
   */
   PROCEDURE reset_Schedule_Cache
   IS
      PRAGMA AUTONOMOUS_TRANSACTION;
   BEGIN
      lock_Schedule_Cache;
      MI_Cache_Api.invalidate_Global_Namespace(cSchedule_Cache_Ns);
      COMMIT;
      g_log.info (
         p_message_text => 'reset_Schedule_Cache: кэш расписания сброшен'
      );
   EXCEPTION
      WHEN OTHERS THEN
         ROLLBACK;
         RAISE;
   END reset_Schedule_Cache;


END MI_0600_Api;
/
