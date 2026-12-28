create or replace package mi_0054_api is

   -- MI edo
   -- Гис фнти-фрод
   VERSION CONSTANT VARCHAR2(100) := '$Id: {1.4.4} {28.12.2026} Sulimoff$';

   /* Версия */
   FUNCTION get_Version
      RETURN VARCHAR2;
      
   /*
      При ошибке входных данных возвращает -1, диагностический код
      и NULL в p_req_id/p_itm_id до регистрации запроса.
      При штатном отказе XXI возвращает 0 и оба ID. Причина отказа
      сохраняется в MI_0054, заголовок MI_REQ остаётся в DONE.
   */
   PROCEDURE apply_Signal_Received (

      p_original_req_uuid IN MI_REQ.ORIGINAL_REQ_UUID%TYPE,
      p_message_uuid      IN MI_REQ.MESSAGE_UUID%TYPE,
      p_correlation_id    IN MI_REQ.CORRELATION_ID%TYPE,

      p_sig_Type_Id       IN MI_0054.SIG_TYPE_ID%TYPE,
      p_sig_Id            IN MI_0054.SIG_ID%TYPE, 
      p_sig_Dt            IN MI_0054.SIG_DT%TYPE, 
   
      p_sig_payload       IN MI_0054.PAYLOAD%TYPE, 

      p_req_id           OUT MI_REQ.REQ_ID%TYPE,
      p_itm_id           OUT MI_0054.ITM_ID%TYPE,

      p_ret_code         OUT NUMBER,
      p_ret_info         OUT VARCHAR2
   );
   
   /*
      Регистрирует самостоятельный сигнал 55 в автономной транзакции.
      После фиксации MI_REQ и MI_0054 отправляет запрос через Multi-Bus.
      При ошибке отправки p_req_id содержит ID зарегистрированного сигнала.
   */
   PROCEDURE create_Signal_Request (
      p_sig_type_id IN  MI_0054.SIG_TYPE_ID%TYPE,
      p_sig_id      IN  MI_0054.SIG_ID%TYPE,
      p_sig_dt      IN  MI_0054.SIG_DT%TYPE,
      p_sig_payload IN  MI_0054.PAYLOAD%TYPE,
      p_req_id      OUT MI_REQ.REQ_ID%TYPE,
      p_ret_code    OUT NUMBER,
      p_ret_info    OUT VARCHAR2
   );


   /*
      Регистрирует ответ 56 в статусе NEW, фиксирует транзакцию и вызывает Multi-Bus.
      Вызывающая сторона выделяет отдельную транзакцию для этой процедуры.
      Пустой или отсутствующий родитель 54 даёт RET_FAIL до регистрации ответа.
      При ошибке отправки p_req_id содержит ID уже зафиксированного ответа.
   */
   PROCEDURE apply_Signal_Response (

      p_sig_Parent_Id  IN MI_0054.SIG_PARENT_ID %TYPE,

      p_sig_Type_Id    IN MI_0054.SIG_TYPE_ID%TYPE,
      p_sig_Id         IN MI_0054.SIG_ID%TYPE, 
      p_sig_Dt         IN MI_0054.SIG_DT%TYPE, 
   
      p_sig_payload    IN MI_0054.PAYLOAD%TYPE, 

      p_req_id         OUT MI_REQ.REQ_ID%TYPE,
      p_ret_code       OUT NUMBER,
      p_ret_info       OUT VARCHAR2
   );
   
   

end ;
/
create or replace package body mi_0054_api is

   cLogger  CONSTANT VARCHAR2(64)       := 'mi.0054';

   RET_FAIL CONSTANT PLS_INTEGER := -1;
   RET_OK   CONSTANT PLS_INTEGER :=  0;
   
   cInf54   CONSTANT MI_REQ.INF_ID%TYPE := 54;
   cInf55   CONSTANT MI_REQ.INF_ID%TYPE := 55;
   cInf56   CONSTANT MI_REQ.INF_ID%TYPE := 56;

   cLayer_Xxi    CONSTANT VARCHAR2(3) := 'XXI';
   cLayer_XxlOra CONSTANT VARCHAR2(7) := 'XXL_ORA';

   /* глобальный логгер */
   g_log CONSTANT MI_Logger_T := MI_Logger_T( p_logger_name  => cLogger, p_package_name => $$PLSQL_UNIT );

   /* версия */
   FUNCTION get_Version
      RETURN VARCHAR2
   IS
   BEGIN
      RETURN VERSION;
   END get_Version;


   /* */
   FUNCTION is_Valid_Json (
      p_payload IN CLOB
   )
      RETURN BOOLEAN
   IS
      l_is_json PLS_INTEGER;
   BEGIN
      SELECT CASE WHEN p_payload IS JSON STRICT THEN 1 ELSE 0 END
        INTO l_is_json
        FROM dual;

      RETURN l_is_json = 1;
   END is_Valid_Json;

   /* */
   FUNCTION error_Context (
      p_layer    IN VARCHAR2,
      p_location IN VARCHAR2
   )
      RETURN VARCHAR2
   IS
   BEGIN
      -- Поле layer сохраняет формат, который читают MI_Logger и XXL.
      RETURN CASE WHEN p_layer = cLayer_Xxi THEN 'layer=XXI; ' ELSE 'layer=XXL; ' END || 'error_layer=' || p_layer || '; location=' || p_location || '; ';
   END error_Context;

   /* */
   PROCEDURE log_Outcome (
      p_log       IN MI_Logger_T,
      p_operation IN VARCHAR2,
      p_action    IN VARCHAR2,
      p_ret_code  IN NUMBER,
      p_level     IN INTEGER,
      p_details   IN CLOB
   )
   IS
      l_outcome VARCHAR2(40) := 'ret_code=' || TO_CHAR(p_ret_code);
   BEGIN
      
      p_log.log(
         p_level        => p_level,
         p_message_text => p_operation || ': ' || l_outcome,
         p_action_code  => p_action,
         p_details_text => p_details
      );
      
      p_log.exit_f(p_operation, l_outcome);
      
   END log_Outcome;


   /* */
   PROCEDURE log_Send_Outcome (
      p_log       IN MI_Logger_T,
      p_operation IN VARCHAR2,
      p_ret_code  IN NUMBER,
      p_ret_info  IN VARCHAR2,
      p_result    IN MI_ResultCtx.exec_Result_t
   )
   IS
      l_details CLOB;
   BEGIN
      l_details := TO_CLOB(p_ret_info);

      IF p_ret_code <> RET_OK THEN
         l_details := TO_CLOB(error_Context(
            NVL(MI_ResultCtx.result_Value(p_result, 'error_layer'), 'XXL'),
            NVL(MI_ResultCtx.result_Value(p_result, 'error_location'), 'MI_MBus.send_Request')
         )) || l_details || CHR(10) || p_result.cause_details;
      END IF;

      log_Outcome (
         p_log, 
         p_operation, 
         'send', 
         p_ret_code, 
         CASE WHEN p_ret_code = RET_OK THEN MI_Logger.LEVEL_INFO ELSE MI_Logger.LEVEL_ERROR END, l_details 
      );
      
   END log_Send_Outcome;


   /* Бросает именованную technical error через общий result context. */
   PROCEDURE raise_Technical_Error (
      p_code     IN VARCHAR2,
      p_info     IN VARCHAR2,
      p_details  IN CLOB DEFAULT NULL
   )
   IS
   BEGIN
      MI_ResultCtx.raise_Error(
         p_code    => p_code,
         p_info    => p_info,
         p_details => p_details
      );
   END raise_Technical_Error;


   /* p_sig_id передаётся в нормализованном GUID-виде. */
   FUNCTION exists_Signal (
      p_sig_id IN MI_0054.SIG_ID%TYPE
   )
      RETURN BOOLEAN
   IS
      l_dummy PLS_INTEGER;
   BEGIN
   
      SELECT 1
        INTO l_dummy
        FROM MI_0054
       WHERE SIG_ID = p_sig_id
         AND ROWNUM = 1;

      RETURN TRUE;
      
   EXCEPTION
      WHEN NO_DATA_FOUND THEN
           RETURN FALSE;
           
   END exists_Signal;


   /* Записывает результат обработки сигнала */
   PROCEDURE set_Item_Result (
      p_itm_id      IN MI_0054.ITM_ID%TYPE,
      p_ires_code   IN MI_0054.IRES_CODE%TYPE,
      p_error_code  IN MI_0054.ERROR_CODE%TYPE,
      p_info        IN CLOB
   )
   IS
   BEGIN
   
      UPDATE MI_0054
         SET IRES_CODE  = p_ires_code,
             ERROR_CODE = p_error_code,
             CRES_INFO  = p_info,
             TRES_TIME  = SYSTIMESTAMP
       WHERE 
             ITM_ID = p_itm_id;

      IF SQL%ROWCOUNT <> 1 THEN
      
         raise_Technical_Error (
            p_code => 'MI_0054_ITEM_RESULT_NOT_UPDATED',
            p_info => 'MI_0054 result update failed: itm_id=' || p_itm_id || ', rows=' || SQL%ROWCOUNT
         );      
         
      END IF;
      
   END set_Item_Result;


   /* */
   PROCEDURE apply_Signal_Received (

      p_original_req_uuid IN MI_REQ.ORIGINAL_REQ_UUID%TYPE,
      p_message_uuid      IN MI_REQ.MESSAGE_UUID%TYPE,
      p_correlation_id    IN MI_REQ.CORRELATION_ID%TYPE,

      p_sig_Type_Id       IN MI_0054.SIG_TYPE_ID%TYPE,
      p_sig_Id            IN MI_0054.SIG_ID%TYPE, 
      p_sig_Dt            IN MI_0054.SIG_DT%TYPE, 
   
      p_sig_payload       IN MI_0054.PAYLOAD%TYPE, 

      p_req_id           OUT MI_REQ.REQ_ID%TYPE,
      p_itm_id           OUT MI_0054.ITM_ID%TYPE,

      p_ret_code         OUT NUMBER,
      p_ret_info         OUT VARCHAR2
   )
   IS
      cOperation            CONSTANT VARCHAR2(50) := 'apply_Signal_Received';
      cAfd_Location         CONSTANT VARCHAR2(50) := 'AFD_PKG.parse_Sig_File';

      l_message_uuid        VARCHAR2(32767);
      l_original_req_uuid   VARCHAR2(32767);
      l_input_correlation   VARCHAR2(32767);
      l_sig_id              MI_0054.SIG_ID%TYPE;

      l_request_Result      MI_ResultCtx.exec_Result_t;

      l_req_id              MI_REQ.REQ_ID%TYPE;
      l_itm_id              MI_0054.ITM_ID%TYPE;

      l_item_uuid           MI_0054.EXTERNAL_UUID%TYPE;
      l_correlation_id      MI_REQ.CORRELATION_ID%TYPE;

      l_sig_Ret             NUMERIC;
      l_sig_Err             VARCHAR2(32767);
      l_in_xxi_call         BOOLEAN := FALSE;
      l_xxi_call_context    VARCHAR2(1000);

      l_own_savePoint       DCL.T_Name;
      l_xxi_savePoint       DCL.T_Name;
      

      l_log                 MI_Logger_t := g_log;
      
      PROCEDURE prepare_Duplicate_Return( p_mode IN VARCHAR2 )
      IS
      BEGIN
         p_req_id       := NULL;
         p_itm_id       := NULL;
         p_ret_code     := RET_FAIL;
         
         IF p_mode = 'ORIGIN' THEN
            p_ret_info  := 'MI_0054_DUPLICATE_REQUEST: apply_Signal_Received "original_req_uuid" already registered; original_req_uuid=' || l_original_req_uuid;
         ELSE
            p_ret_info  := 'MI_0054_DUPLICATE_REQUEST: apply_Signal_Received "sig_Id" already registered; sig_Id=' || p_sig_Id;
         END IF;            

         l_log.context (
            p_inf_id         => cInf54,
            p_correlation_id => l_input_correlation
         );

         log_Outcome(l_log, cOperation, 'duplicate_request', p_ret_code, MI_Logger.LEVEL_WARN, TO_CLOB(error_Context(cLayer_XxlOra, cOperation)) || p_ret_info );
         
      END prepare_Duplicate_Return;
      
      
      /* */
      PROCEDURE prepare_Failure_Return (
         p_ret_code_value  IN PLS_INTEGER,
         p_error_code      IN MI_0054.ERROR_CODE%TYPE,
         p_info            IN VARCHAR2
      )
      IS
         l_result_info CLOB;
      BEGIN
         
         MI_Transaction.rollback_Savepoint( p_name => l_xxi_savePoint, p_log => l_log );

         l_result_info := TO_CLOB(error_Context(cLayer_Xxi, cAfd_Location)) || p_error_code || ': ' || p_info;

         set_Item_Result (
            p_itm_id     => l_itm_id,
            p_ires_code  => MI_Item_Result_Api.RESPONSE_FAIL,
            p_error_code => p_error_code,
            p_info       => l_result_info
         );

         p_ret_code     := p_ret_code_value;
         p_ret_info     := DBMS_LOB.SUBSTR(l_result_info, 4000, 1);

         log_Outcome(l_log, cOperation, 'parse_sig_file', p_ret_code, CASE WHEN p_ret_code = RET_OK THEN MI_Logger.LEVEL_WARN ELSE MI_Logger.LEVEL_ERROR END, l_result_info);
         
      END prepare_Failure_Return;      
      
   BEGIN
   
      l_log.enter_f (
         p_function_name => cOperation,
         p_message_text  => 'inf_id=54'
            || '; original_req_uuid=' || NVL(SUBSTR(p_original_req_uuid, 1, 100), '<NULL>')
            || '; sig_type_id='       || NVL(SUBSTR(p_sig_Type_Id, 1, 100), '<NULL>')
            || '; sig_id='            || NVL(SUBSTR(p_sig_Id, 1, 100), '<NULL>')
            || '; sig_dt='            || NVL(TO_CHAR(p_sig_Dt, 'YYYY-MM-DD"T"HH24:MI:SS.FF6'), '<NULL>')
      );

      p_req_id            := NULL;
      p_itm_id            := NULL;

      p_ret_code          := RET_FAIL;
      p_ret_info          := NULL;

      l_message_uuid      := MI_Utils.normalyze_Uuid(p_message_uuid);
      l_original_req_uuid := MI_Utils.normalyze_Uuid(p_original_req_uuid);
      l_input_correlation := MI_Utils.normalyze_Uuid(p_correlation_id);

      l_log.context (
         p_inf_id         => cInf54,
         p_correlation_id => l_input_correlation
      );

      /* Ожидаемые ошибки входного сообщения возвращаем до регистрации. */
      IF l_message_uuid IS NULL OR NOT MI_Utils.is_Uuid(l_message_uuid) THEN
         p_ret_info := 'MI_0054_INVALID_MESSAGE_UUID: SIGNAL_RECEIVED.message_uuid must be a valid UUID';
      ELSIF l_original_req_uuid IS NULL OR NOT MI_Utils.is_Uuid(l_original_req_uuid) THEN
         p_ret_info := 'MI_0054_INVALID_ORIGINAL_UUID: SIGNAL_RECEIVED.original_request_uuid must be a valid UUID';
      ELSIF l_input_correlation IS NOT NULL AND NOT MI_Utils.is_Uuid(l_input_correlation) THEN
         p_ret_info := 'MI_0054_INVALID_CORRELATION_UUID: SIGNAL_RECEIVED.correlation_id must be a valid UUID';
      ELSIF NOT MI_Utils.is_Uuid(p_sig_Type_Id) THEN
         p_ret_info := 'MI_0054_INVALID_SIG_TYPE_ID: SIGNAL_RECEIVED.sigType_ID must be a valid UUID';
      ELSIF NOT MI_Utils.is_Uuid(p_sig_Id) THEN
         p_ret_info := 'MI_0054_INVALID_SIG_ID: SIGNAL_RECEIVED.sig_ID must be a valid UUID';
      ELSIF p_sig_Dt IS NULL THEN
         p_ret_info := 'MI_0054_SIG_DT_REQUIRED: SIGNAL_RECEIVED.sig_Dt must not be NULL';
      ELSIF p_sig_payload IS NULL THEN
         p_ret_info := 'MI_0054_PAYLOAD_REQUIRED: SIGNAL_RECEIVED.payload must not be empty';
      ELSIF DBMS_LOB.getlength(p_sig_payload) = 0 THEN
         p_ret_info := 'MI_0054_FILE_REQUIRED: SIGNAL_RECEIVED.payload must not be empty';
      ELSIF NOT is_Valid_Json(p_sig_payload) THEN
         p_ret_info := 'MI_0054_INVALID_PAYLOAD: SIGNAL_RECEIVED.payload must be valid JSON';
      END IF;

      IF p_ret_info IS NOT NULL THEN
         
         log_Outcome(l_log, cOperation, 'validation', p_ret_code, MI_Logger.LEVEL_WARN, TO_CLOB(error_Context(cLayer_XxlOra, cOperation)) || p_ret_info);
         RETURN;
         
      END IF;

      l_sig_id := MI_Utils.normalyze_Uuid(p_sig_Id);

      IF MI_Request_Api.exists_Original_Request( cInf54, l_original_req_uuid ) THEN
         
         prepare_Duplicate_Return( 'ORIGIN' );
         RETURN;
         
      END IF;   
      
      IF exists_Signal(l_sig_id) THEN
         prepare_Duplicate_Return('SIG_ID');
         RETURN;
      END IF;
      
      -- запись
      MI_Transaction.create_Savepoint(l_own_savepoint);

      -- 1. MI_REQ: durable integration journal header.
      l_request_Result :=
         MI_Request_Api.create_Request(
            p_inf_id            => cInf54,
            p_correlation_id    => l_input_correlation,
            p_original_req_uuid => l_original_req_uuid,
            p_message_uuid      => l_message_uuid,
            p_status_cd         => MI_Request_Api.STATUS_DONE
         );

      IF MI_ResultCtx.is_Failed(l_request_Result) THEN
         /* MI_Request_Api converts INSERT failures to MI_ResultCtx. */
         MI_Transaction.rollback_Savepoint(
            p_name => l_own_savepoint,
            p_log  => l_log
         );

         IF MI_Request_Api.exists_Original_Request(cInf54, l_original_req_uuid) THEN
            prepare_Duplicate_Return('ORIGIN');
            RETURN;
         END IF;

         MI_ResultCtx.raise_Error (
            MI_ResultCtx.wrap_Exception(
               p_cause => l_request_Result,
               p_code  => 'MI_0054_REQUEST_HEADER_FAILED',
               p_info  => 'Не удалось создать MI_REQ для apply_Signal_Received'
            )
         );

      END IF;
      
      l_req_id         := MI_ResultCtx.result_Number( l_request_Result, 'req_id' );
      l_correlation_id := MI_ResultCtx.result_Value ( l_request_Result, 'correlation_id');

      IF l_req_id IS NULL THEN
         raise_Technical_Error(
            p_code => 'MI_0054_REQUEST_ID_MISSING',
            p_info => 'MI_Request_Api.create_Request returned NULL req_id'
         );
      END IF;
      
      -- 2. MI_0054: durable integration item + original payload.
      l_item_uuid := MI_Utils.uuid_V7;

      INSERT INTO MI_0054 (
         EXTERNAL_UUID,
         REQ_ID,

         SIG_TYPE_ID,
         SIG_ID,
         SIG_DT,
         
         PAYLOAD, 

         /*
            UUID transport message, которым item был создан и обработан.
         */
         MESSAGE_UUID
      )
      VALUES (
         l_item_uuid,
         l_req_id,

         MI_Utils.normalyze_Uuid(p_sig_Type_Id),
         l_sig_id,
         p_sig_Dt,
         
         p_sig_payload,

         l_message_uuid
      )
      RETURNING ITM_ID
           INTO l_itm_id;      
           
      p_req_id := l_req_id;
      p_itm_id := l_itm_id;

      l_log.context (
         p_inf_id         => cInf54,
         p_req_id         => l_req_id,
         p_itm_id         => l_itm_id,
         p_correlation_id => l_correlation_id
      );

      l_log.info (
         p_message_text => 'SIGNAL rec created',
         p_action_code  => 'create'
      );
      
      -- Далее идет вызов бизнес-модуля
      -- работа идет в своей SP и не влияет на наши сохраненные данные
      -- Business failure must not remove MI_REQ / MI_0054 rec.
      MI_Transaction.create_Savepoint(l_xxi_savepoint);

      -- 3. Business module: регистрация сигнала
      l_xxi_call_context := error_Context(cLayer_Xxi, cAfd_Location)
         || 'sig_id=' || l_sig_id
         || '; sig_type_id=' || MI_Utils.normalyze_Uuid(p_sig_Type_Id)
         || '; original_req_uuid=' || l_original_req_uuid
         || '; message_uuid=' || l_message_uuid
         || '; payload_chars=' || TO_CHAR(DBMS_LOB.getlength(p_sig_payload));

      l_log.info(
         p_message_text => cAfd_Location || ': вызов',
         p_action_code  => 'parse_sig_file_call',
         p_details_text => TO_CLOB(l_xxi_call_context)
      );

      l_sig_Err      := NULL;
      l_in_xxi_call  := TRUE;
      
      l_sig_Ret      := afd_Pkg.parse_Sig_File( p_cMessage => l_sig_Err, p_cJson => p_sig_payload );
      
      l_in_xxi_call  := FALSE;

      l_log.log(
         p_level        => CASE WHEN l_sig_Ret = 0 THEN MI_Logger.LEVEL_INFO ELSE MI_Logger.LEVEL_WARN END,
         p_message_text => cAfd_Location || ': ret=' || NVL(TO_CHAR(l_sig_Ret), '<NULL>'),
         p_action_code  => 'parse_sig_file_return',
         p_details_text => TO_CLOB(l_xxi_call_context || CHR(10) || 'p_cMessage=')
                           || NVL(l_sig_Err, '<NULL>')
      );

      IF l_sig_Ret IS NULL OR l_sig_Ret NOT IN (0, -1) THEN
      
         prepare_Failure_Return (
            p_ret_code_value => RET_FAIL,
            p_error_code     => 'XXI_PARSE_SIG_CONTRACT_ERROR',
            p_info           => 'afd_Pkg.parse_Sig_File: ожидается 0 или -1, получено ' || NVL(TO_CHAR(l_sig_Ret), '<NULL>')
         );

         RETURN;
      
      END IF;

      IF l_sig_Ret = -1 THEN

         -- Приём завершён. Бизнес-отказ хранится отдельно, в результате item.
         prepare_Failure_Return (
            p_ret_code_value => RET_OK,
            p_error_code     => 'XXI_PARSE_SIG_FAILED',
            p_info           => NVL( l_sig_Err, 'afd_Pkg.parse_Sig_File вернула -1 без сообщения' )
         );

         RETURN;
      
      END IF;
           
      -- 4. Успешная работа бизнес модуля
      set_Item_Result (
         p_itm_id     => l_itm_id,
         p_ires_code  => MI_Item_Result_Api.RESPONSE_OK,
         p_error_code => NULL,
         p_info       => CASE WHEN l_sig_Err IS NULL THEN NULL ELSE TO_CLOB(l_sig_Err) END
      );

      p_ret_code := RET_OK;
      p_ret_info := 'SIGNAL_RECEIVED processed successfully';

      log_Outcome(l_log, cOperation, 'processed', p_ret_code, MI_Logger.LEVEL_INFO, TO_CLOB(p_ret_info));

   EXCEPTION
      WHEN OTHERS THEN
         IF NOT l_in_xxi_call AND SQLCODE = -1 AND l_own_savepoint IS NOT NULL THEN
            MI_Transaction.rollback_Savepoint(l_own_savepoint, l_log);

            IF MI_Request_Api.exists_Original_Request(cInf54, l_original_req_uuid) THEN
               prepare_Duplicate_Return('ORIGIN');
               RETURN;
            ELSIF exists_Signal(l_sig_id) THEN
               prepare_Duplicate_Return('SIG_ID');
               RETURN;
            END IF;
         END IF;

         l_log.log_Exception(
            p_function_name => cOperation,
            p_sqlcode       => SQLCODE,
            p_sqlerrm       => SQLERRM,
            p_action_code   => CASE WHEN l_in_xxi_call THEN 'parse_sig_file' ELSE 'process' END,
            p_details_text  => CASE WHEN l_in_xxi_call THEN TO_CLOB(l_xxi_call_context)
                                    ELSE TO_CLOB(error_Context(cLayer_XxlOra, cOperation)) END
         );
         MI_Transaction.rollback_Savepoint(l_own_savepoint, l_log);
         RAISE;

   end apply_Signal_Received;
   

   /* Самостоятельный исходящий сигнал. */
   PROCEDURE create_Signal_Request (
      p_sig_type_id IN  MI_0054.SIG_TYPE_ID%TYPE,
      p_sig_id      IN  MI_0054.SIG_ID%TYPE,
      p_sig_dt      IN  MI_0054.SIG_DT%TYPE,
      p_sig_payload IN  MI_0054.PAYLOAD%TYPE,
      p_req_id      OUT MI_REQ.REQ_ID%TYPE,
      p_ret_code    OUT NUMBER,
      p_ret_info    OUT VARCHAR2
   )
   IS
      PRAGMA AUTONOMOUS_TRANSACTION;

      cOperation     CONSTANT VARCHAR2(50) := 'create_Signal_Request';

      l_sig_id       MI_0054.SIG_ID%TYPE;
      l_req_id       MI_REQ.REQ_ID%TYPE;
      l_itm_id       MI_0054.ITM_ID%TYPE;
      l_sqlcode      PLS_INTEGER;
      l_is_duplicate BOOLEAN := FALSE;
      l_result       MI_ResultCtx.exec_Result_t;
      l_log          MI_Logger_T := g_log;

      PROCEDURE return_Duplicate
      IS
      BEGIN
         p_ret_code := RET_FAIL;
         p_ret_info := 'MI_0055_DUPLICATE_SIGNAL: signal already registered; sig_id=' || l_sig_id;
         l_log.context(p_inf_id => cInf55);
         log_Outcome(l_log, cOperation, 'duplicate_signal', p_ret_code, MI_Logger.LEVEL_WARN, TO_CLOB(error_Context(cLayer_XxlOra, cOperation)) || p_ret_info );

      END return_Duplicate;

      PROCEDURE export_Result(p_code IN NUMBER)
      IS
         l_delivery_outcome VARCHAR2(2000);
         l_retry_safe       VARCHAR2(2000);
         l_delivery_info    VARCHAR2(100 CHAR);
      BEGIN
         MI_ResultCtx.export_Jdbc_Result(l_result, RET_OK, RET_FAIL, p_ret_code, p_ret_info);
         p_ret_code := p_code;

         l_delivery_outcome := MI_ResultCtx.result_Value(l_result, 'delivery_outcome');
         l_retry_safe := MI_ResultCtx.result_Value(l_result, 'retry_safe');
         l_delivery_info :=
              CASE WHEN l_delivery_outcome IS NOT NULL
                   THEN '; delivery_outcome=' || SUBSTR(l_delivery_outcome, 1, 32) END
           || CASE WHEN l_retry_safe IS NOT NULL
                   THEN '; retry_safe=' || SUBSTR(l_retry_safe, 1, 16) END;

         IF l_delivery_info IS NOT NULL THEN
            p_ret_info := SUBSTR(p_ret_info, 1, 4000 - LENGTH(l_delivery_info)) || l_delivery_info;
         END IF;
      END export_Result;
   
   BEGIN
   
      l_log.enter_f (
         p_function_name => cOperation,
         p_message_text  => 'inf_id=55'
            || '; sig_type_id=' || NVL(SUBSTR(p_sig_type_id, 1, 100), '<NULL>')
            || '; sig_id=' || NVL(SUBSTR(p_sig_id, 1, 100), '<NULL>')
            || '; sig_dt=' || NVL(TO_CHAR(p_sig_dt, 'YYYY-MM-DD"T"HH24:MI:SS.FF6'), '<NULL>')
      );

      p_req_id   := NULL;
      p_ret_code := RET_FAIL;
      p_ret_info := NULL;

      l_log.context(p_inf_id => cInf55);

      IF NOT MI_Utils.is_Uuid(p_sig_type_id) THEN
         raise_Technical_Error('MI_0055_INVALID_SIG_TYPE_ID', 'sig_type_id must be a valid UUID');
      END IF;

      IF NOT MI_Utils.is_Uuid(p_sig_id) THEN
         raise_Technical_Error('MI_0055_INVALID_SIG_ID', 'sig_id must be a valid UUID');
      END IF;

      IF p_sig_dt IS NULL THEN
         raise_Technical_Error('MI_0055_SIG_DT_REQUIRED', 'sig_dt is required');
      END IF;

      IF NOT is_Valid_Json(p_sig_payload) THEN
         raise_Technical_Error('MI_0055_INVALID_PAYLOAD', 'payload must be valid JSON');
      END IF;

      l_sig_id := MI_Utils.normalyze_Uuid(p_sig_id);

      IF exists_Signal(l_sig_id) THEN
         return_Duplicate;
         ROLLBACK;
         RETURN;
      END IF;

      l_result := MI_Request_Api.create_Request(
         p_inf_id        => cInf55,
         p_status_cd     => MI_Request_Api.STATUS_NEW,
         p_parent_req_id => NULL
      );

      IF MI_ResultCtx.is_Failed(l_result) THEN
         MI_ResultCtx.raise_Error(
            MI_ResultCtx.wrap_Exception(
               p_cause => l_result,
               p_code  => 'MI_0055_REQUEST_HEADER_FAILED',
               p_info  => 'Не удалось создать MI_REQ для исходящего сигнала 55'
            )
         );
      END IF;

      l_req_id := MI_ResultCtx.result_Number(l_result, 'req_id');

      IF l_req_id IS NULL THEN
         raise_Technical_Error('MI_0055_REQUEST_ID_MISSING', 'MI_Request_Api.create_Request returned NULL req_id');
      END IF;

      l_log.context(
         p_inf_id         => cInf55,
         p_req_id         => l_req_id,
         p_correlation_id => MI_ResultCtx.result_Value(l_result, 'correlation_id')
      );

      INSERT INTO MI_0054 (
         EXTERNAL_UUID,
         REQ_ID,
         SIG_TYPE_ID,
         SIG_ID,
         SIG_DT,
         SIG_PARENT_ID,
         PAYLOAD
      )
      VALUES (
         MI_Utils.uuid_V7,
         l_req_id,
         MI_Utils.normalyze_Uuid(p_sig_type_id),
         l_sig_id,
         p_sig_dt,
         NULL,
         p_sig_payload
      )
      RETURNING ITM_ID INTO l_itm_id;

      l_log.context(
         p_inf_id         => cInf55,
         p_req_id         => l_req_id,
         p_itm_id         => l_itm_id,
         p_correlation_id => MI_ResultCtx.result_Value(l_result, 'correlation_id')
      );
      l_log.info('Outgoing signal registered', 'create');

      -- XXL читает обе строки из отдельной сессии по REQ_ID.
      COMMIT;
      p_req_id := l_req_id;

      MI_MBus.send_Request(p_req_id => p_req_id, p_result => l_result);

      IF MI_ResultCtx.is_Success(l_result)
         AND l_result.result_code IN (
            'SEND_PUBLISHED',
            MI_MBus.RESULT_ALREADY_SENT,
            MI_MBus.RESULT_ALREADY_COMPLETED
         )
      THEN
         export_Result(RET_OK);
         COMMIT;
      ELSE
         export_Result(RET_FAIL);
         ROLLBACK;
      END IF;

      log_Send_Outcome(l_log, cOperation, p_ret_code, p_ret_info, l_result);

   EXCEPTION
      WHEN OTHERS THEN
         l_sqlcode := SQLCODE;
         l_result := MI_ResultCtx.from_Exception(
            p_sqlcode => l_sqlcode,
            p_sqlerrm => SQLERRM,
            p_code    => CASE WHEN p_req_id IS NULL THEN 'MI_0055_REGISTRATION_FAILED'
                              ELSE 'MI_0055_SEND_FAILED' END,
            p_info    => CASE WHEN p_req_id IS NULL THEN 'Не удалось зарегистрировать исходящий сигнал 55'
                              ELSE 'Не удалось подтвердить отправку исходящего сигнала 55' END
         );

         -- Индекс завершает конкурентный INSERT ошибкой ORA-00001.
         IF p_req_id IS NULL AND l_sqlcode = -1 THEN
            l_is_duplicate := exists_Signal(l_sig_id);
         END IF;

         IF l_is_duplicate THEN
            return_Duplicate;
         ELSE
            IF p_req_id IS NOT NULL THEN
               MI_ResultCtx.put_Parameter(l_result, 'delivery_outcome', 'UNKNOWN');
               MI_ResultCtx.put_Parameter(l_result, 'retry_safe', '0');
            END IF;

            export_Result(RET_FAIL);
            l_log.log_Exception(
               p_function_name => cOperation,
               p_sqlcode       => l_sqlcode,
               p_sqlerrm       => SQLERRM,
               p_action_code   => CASE WHEN p_req_id IS NULL THEN 'create' ELSE 'send' END,
               p_details_text  => TO_CLOB(error_Context(cLayer_XxlOra, cOperation))
                                  || p_ret_info || CHR(10) || l_result.cause_details
            );
         END IF;

         ROLLBACK;
   END create_Signal_Request;


   /* Ответ на ранее полученный сигнал */
   PROCEDURE apply_Signal_Response (

      p_sig_Parent_Id  IN MI_0054.SIG_PARENT_ID %TYPE,

      p_sig_Type_Id    IN MI_0054.SIG_TYPE_ID%TYPE,
      p_sig_Id         IN MI_0054.SIG_ID%TYPE, 
      p_sig_Dt         IN MI_0054.SIG_DT%TYPE, 
   
      p_sig_payload    IN MI_0054.PAYLOAD%TYPE, 

      p_req_id         OUT MI_REQ.REQ_ID%TYPE,
      p_ret_code       OUT NUMBER,
      p_ret_info       OUT VARCHAR2
   )
   IS
      cOperation            CONSTANT VARCHAR2(50) := 'apply_Signal_Response';

      l_request_Result      MI_ResultCtx.exec_Result_t;

      l_req_id              MI_REQ.REQ_ID%TYPE;
      l_itm_id              MI_0054.ITM_ID%TYPE;

      l_item_uuid           MI_0054.EXTERNAL_UUID%TYPE;
      l_correlation_id      MI_REQ.CORRELATION_ID%TYPE;
      l_parent_Req_Id       MI_REQ.REQ_ID%TYPE;
      l_sig_id              MI_0054.SIG_ID%TYPE;
      l_sig_parent_id       MI_0054.SIG_PARENT_ID%TYPE;

      l_send_result         MI_ResultCtx.exec_Result_t;
      l_delivery_outcome    VARCHAR2(2000);
      l_retry_safe          VARCHAR2(2000);
      l_delivery_info       VARCHAR2(100 CHAR);

      l_payload_Size        NUMERIC;

      l_own_savePoint       DCL.T_Name;
      

      l_log                 MI_Logger_t := g_log;
      
      PROCEDURE prepare_Duplicate_Return
      IS
      BEGIN
         p_req_id   := NULL;
         p_ret_code := RET_FAIL;
         p_ret_info := 'MI_0056_DUPLICATE_SIGNAL: apply_Signal_Response "sig_Id" already registered; sig_Id=' || p_sig_Id;

         l_log.context (
            p_inf_id         => cInf56,
            p_correlation_id => l_correlation_id
         );

         log_Outcome(l_log, cOperation, 'duplicate_signal', p_ret_code, MI_Logger.LEVEL_WARN,
                     TO_CLOB(error_Context(cLayer_XxlOra, cOperation)) || p_ret_info);
      END prepare_Duplicate_Return;
     
   BEGIN
      l_log.enter_f (
         p_function_name => cOperation,
         p_message_text  => 'inf_id=56'
            || '; sig_parent_id=' || NVL(SUBSTR(p_sig_Parent_Id, 1, 100), '<NULL>')
            || '; sig_type_id=' || NVL(SUBSTR(p_sig_Type_Id, 1, 100), '<NULL>')
            || '; sig_id=' || NVL(SUBSTR(p_sig_Id, 1, 100), '<NULL>')
            || '; sig_dt=' || NVL(TO_CHAR(p_sig_Dt, 'YYYY-MM-DD"T"HH24:MI:SS.FF6'), '<NULL>')
      );

      p_req_id            := NULL;
      p_ret_code          := RET_FAIL;
      p_ret_info          := NULL;

      l_log.context (
         p_inf_id => cInf56
      );

      IF MI_Utils.normalyze_Uuid(p_sig_Parent_Id) IS NULL THEN
         p_ret_info := 'MI_0056_PARENT_SIGNAL_REQUIRED: sig_parent_id is required';
         log_Outcome(l_log, cOperation, 'parent_signal', p_ret_code, MI_Logger.LEVEL_WARN,
                     TO_CLOB(error_Context(cLayer_XxlOra, cOperation)) || p_ret_info);
         RETURN;
      END IF;

      IF p_sig_Type_Id IS NULL OR NOT MI_Utils.is_Uuid(p_sig_Type_Id)
      THEN
         raise_Technical_Error(
            p_code => 'MI_0056_INVALID_SIG_TYPE_ID',
            p_info => 'SIGNAL_RESPONSE.sigType_ID must be a valid UUID'
         );
      END IF;

      IF p_sig_Id IS NULL OR NOT MI_Utils.is_Uuid(p_sig_Id)
      THEN
         raise_Technical_Error(
            p_code => 'MI_0056_INVALID_SIG_ID',
            p_info => 'SIGNAL_RESPONSE.sig_ID must be a valid UUID'
         );
      END IF;

      IF NOT MI_Utils.is_Uuid(p_sig_Parent_Id) THEN
         raise_Technical_Error(
            p_code => 'MI_0056_INVALID_SIG_PARENT_ID',
            p_info => 'SIGNAL_RESPONSE.sig_Parent_Id must be a valid UUID'
         );
      END IF;

      l_sig_id        := MI_Utils.normalyze_Uuid(p_sig_Id);
      l_sig_parent_id := MI_Utils.normalyze_Uuid(p_sig_Parent_Id);

      IF p_sig_Dt IS NULL THEN
         raise_Technical_Error(
            p_code => 'MI_0056_SIG_DT_REQUIRED',
            p_info => 'SIGNAL_RESPONSE.sig_Dt must not be NULL'
         );
      END IF;

      IF p_sig_payload IS NULL THEN
         raise_Technical_Error(
            p_code => 'MI_0056_PAYLOAD_REQUIRED',
            p_info => 'SIGNAL_RESPONSE.payload must not be empty'
         );
      END IF;

      l_payload_Size := DBMS_LOB.getlength(p_sig_payload);

      IF l_payload_Size = 0 THEN
         raise_Technical_Error(
            p_code => 'MI_0056_FILE_REQUIRED',
            p_info => 'SIGNAL_RESPONSE.payload must not be empty'
         );
      END IF;
      
      IF NOT is_Valid_Json(p_sig_payload) THEN
         raise_Technical_Error(
            p_code => 'MI_0056_INVALID_PAYLOAD',
            p_info => 'SIGNAL_RESPONSE.payload must be valid JSON'
         );
      END IF;
      
      /*
      BEGIN
         SELECT r.CORRELATION_ID, r.REQ_ID
           INTO l_correlation_id, l_parent_Req_Id
           FROM MI_0054 i
           JOIN MI_REQ r ON r.REQ_ID = i.REQ_ID
          WHERE r.INF_ID = cInf54
            AND i.SIG_ID = l_sig_parent_id;

      EXCEPTION
         WHEN NO_DATA_FOUND THEN
            p_ret_info := 'MI_0056_PARENT_SIGNAL_NOT_FOUND: signal 54 not found; sig_parent_id=' || l_sig_parent_id;
            log_Outcome(l_log, cOperation, 'parent_signal', p_ret_code, MI_Logger.LEVEL_WARN,
                        TO_CLOB(error_Context(cLayer_XxlOra, cOperation)) || p_ret_info);
            RETURN;
      END;
      */
      
      IF exists_Signal(l_sig_id) THEN
         prepare_Duplicate_Return;
         RETURN;
      END IF;
      
      -- запись
      MI_Transaction.create_Savepoint(l_own_savepoint);

      -- 1. MI_REQ: durable integration journal header.
      l_request_Result :=
         MI_Request_Api.create_Request (
            p_inf_id            => cInf56,
            p_correlation_id    => l_correlation_id,
            p_status_cd         => MI_Request_Api.STATUS_NEW,
            p_parent_req_id     => l_parent_Req_Id
         );

      IF MI_ResultCtx.is_Failed(l_request_Result) THEN
         /* MI_Request_Api converts INSERT failures to MI_ResultCtx. */
         MI_Transaction.rollback_Savepoint(
            p_name => l_own_savepoint,
            p_log  => l_log
         );

         MI_ResultCtx.raise_Error (
            MI_ResultCtx.wrap_Exception(
               p_cause => l_request_Result,
                  p_code  => 'MI_0056_REQUEST_HEADER_FAILED',
               p_info  => 'Не удалось создать MI_REQ для apply_Signal_Response'
            )
         );

      END IF;
      
      l_req_id         := MI_ResultCtx.result_Number( l_request_Result, 'req_id' );
      l_correlation_id := MI_ResultCtx.result_Value ( l_request_Result, 'correlation_id');

      IF l_req_id IS NULL THEN
         raise_Technical_Error (
            p_code => 'MI_0056_REQUEST_ID_MISSING',
            p_info => 'MI_Request_Api.create_Request returned NULL req_id'
         );
      END IF;
      
      -- 2. MI_0054: durable integration item + original payload.
      l_item_uuid := MI_Utils.uuid_V7();

      INSERT INTO MI_0054 (
         EXTERNAL_UUID,
         REQ_ID,

         SIG_PARENT_ID,
         SIG_TYPE_ID,
         SIG_ID,
         SIG_DT,
         
         PAYLOAD
      )
      VALUES (
      
         l_item_uuid,
         l_req_id,
         
         l_sig_parent_id,
         MI_Utils.normalyze_Uuid(p_sig_Type_Id),
         l_sig_id,
         p_sig_Dt,
         
         p_sig_payload
      )
      RETURNING ITM_ID
           INTO l_itm_id;      

      l_log.context (
         p_inf_id         => cInf56,
         p_req_id         => l_req_id,
         p_itm_id         => l_itm_id,
         p_correlation_id => l_correlation_id
      );

      l_log.info (
         p_message_text => 'SIGNAL response created',
         p_action_code  => 'create'
      );

      -- XXL читает ответ по REQ_ID из отдельной сессии.
      COMMIT;
      
      l_own_savepoint := NULL;
      p_req_id        := l_req_id;

      MI_MBus.send_Request( p_req_id => l_req_id, p_result => l_send_result );

      MI_ResultCtx.export_Jdbc_Result(
         p_result       => l_send_result,
         p_success_code => RET_OK,
         p_failure_code => RET_FAIL,
         p_ret_code     => p_ret_code,
         p_ret_info     => p_ret_info
      );

      p_ret_code :=
         CASE
            WHEN MI_ResultCtx.is_Success(l_send_result)
             AND l_send_result.result_code IN (
                    'SEND_PUBLISHED',
                    MI_MBus.RESULT_ALREADY_SENT,
                    MI_MBus.RESULT_ALREADY_COMPLETED
                 )
            THEN RET_OK
            ELSE RET_FAIL
         END;

      l_delivery_outcome := MI_ResultCtx.result_Value(l_send_result, 'delivery_outcome');
      l_retry_safe       := MI_ResultCtx.result_Value(l_send_result, 'retry_safe');
      l_delivery_info :=
           CASE WHEN l_delivery_outcome IS NOT NULL
                THEN '; delivery_outcome=' || SUBSTR(l_delivery_outcome, 1, 32) END
        || CASE WHEN l_retry_safe IS NOT NULL
                THEN '; retry_safe=' || SUBSTR(l_retry_safe, 1, 16) END;

      IF l_delivery_info IS NOT NULL THEN
         p_ret_info := SUBSTR(p_ret_info, 1, 4000 - LENGTH(l_delivery_info)) || l_delivery_info;
      END IF;

      log_Send_Outcome( l_log, cOperation, p_ret_code, p_ret_info, l_send_result );

   EXCEPTION
      WHEN OTHERS THEN
         IF SQLCODE = -1 AND l_own_savepoint IS NOT NULL THEN
            MI_Transaction.rollback_Savepoint(l_own_savepoint, l_log);

            IF exists_Signal(l_sig_id) THEN
               prepare_Duplicate_Return;
               RETURN;
            END IF;
         END IF;

         l_log.log_Exception(
            p_function_name => cOperation,
            p_sqlcode       => SQLCODE,
            p_sqlerrm       => SQLERRM,
            p_action_code   => CASE WHEN p_req_id IS NULL THEN 'create' ELSE 'send' END,
            p_details_text  => TO_CLOB(error_Context(cLayer_XxlOra, cOperation))
         );
         MI_Transaction.rollback_Savepoint(l_own_savepoint, l_log);
         RAISE;

   end apply_Signal_Response;
   
end mi_0054_api;
/
