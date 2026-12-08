create or replace package mi_0054_api is

   -- MI edo
   -- Гис фнти-фрод
   VERSION CONSTANT VARCHAR2(100) := '$Id: {1.0.0} {08.12.2026} Sulimoff$';

   /* Версия */
   FUNCTION get_Version
      RETURN VARCHAR2;
      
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
   );
   
   /* Ответ на ранее полученный сигнал */
   PROCEDURE apply_Signal_Response (

      p_sig_Parent_Id  IN MI_0054.SIG_PARENT_ID %TYPE,

      p_sig_Type_Id    IN MI_0054.SIG_TYPE_ID%TYPE,
      p_sig_Id         IN MI_0054.SIG_ID%TYPE, 
      p_sig_Dt         IN MI_0054.SIG_DT%TYPE, 
   
      p_sig_payload    IN MI_0054.PAYLOAD%TYPE, 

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

   /* глобальный логгер */
   g_log CONSTANT MI_Logger_T := MI_Logger_T( p_logger_name  => cLogger, p_package_name => $$PLSQL_UNIT );

   /* версия */
   FUNCTION get_Version
      RETURN VARCHAR2
   IS
   BEGIN
      RETURN VERSION;
   END get_Version;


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


   /* Записывает результат обработки сигнала */
   PROCEDURE set_Item_Result (
      p_itm_id      IN MI_0600.ITM_ID%TYPE,
      p_ires_code   IN MI_0600.IRES_CODE%TYPE,
      p_error_code  IN MI_0600.ERROR_CODE%TYPE,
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
      l_message_uuid        MI_REQ.MESSAGE_UUID%TYPE;
      l_original_req_uuid   MI_REQ.ORIGINAL_REQ_UUID%TYPE;
      l_input_correlation   MI_REQ.CORRELATION_ID%TYPE;

      l_request_Result      MI_ResultCtx.exec_Result_t;

      l_req_id              MI_REQ.REQ_ID%TYPE;
      l_itm_id              MI_0054.ITM_ID%TYPE;

      l_item_uuid           MI_0054.EXTERNAL_UUID%TYPE;
      l_correlation_id      MI_REQ.CORRELATION_ID%TYPE;

      l_payload_Size        NUMERIC;

      l_sig_Ret             NUMERIC;
      l_sig_Err             VARCHAR2(32767);

      l_own_savePoint       DCL.T_Name;
      l_xxi_savePoint       DCL.T_Name;
      
      l_rollback_ok         BOOLEAN;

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

         l_log.warn (
            p_message_text => 'Duplicate apply_Signal_Received rejected',
            p_action_code  => 'duplicate_request',
            p_details_text => TO_CLOB(p_ret_info)
         );

         l_log.exit_f (
            p_function_name => 'apply_Signal_Received',
            p_message_text  => 'MI_0054_DUPLICATE_REQUEST'
         );
         
      END prepare_Duplicate_Return;
      
      
      /* */
      PROCEDURE prepare_Failure_Return (
         p_ret_code_value  IN PLS_INTEGER,
         p_error_code      IN MI_0600.ERROR_CODE%TYPE,
         p_info            IN VARCHAR2,
         p_log_message     IN VARCHAR2,
         p_action_code     IN VARCHAR2,
         p_error_layer     IN VARCHAR2,
         p_location        IN VARCHAR2
      )
      IS
         l_result_error_code MI_0600.ERROR_CODE%TYPE := p_error_code;
         l_diagnostics       VARCHAR2(32767) := 'layer=' || p_error_layer || '; location=' || p_location || '; ';
         l_result_prefix     VARCHAR2(32767);
         l_result_info       VARCHAR2(32767);
      BEGIN
         
         IF NOT MI_Transaction.rollback_Savepoint( p_name => l_xxi_savePoint, p_log => l_log )
         THEN
            raise_Technical_Error (
               p_code => 'MI_0054_BUSINESS_ROLLBACK_FAILED',
               p_info => 'Не удалось откатить изменения SIG; требуется полный rollback транзакции'
            );
         END IF;

         l_result_info := l_result_prefix || l_diagnostics || p_info;

         set_Item_Result (
            p_itm_id     => l_itm_id,
            p_ires_code  => MI_Item_Result_Api.RESPONSE_FAIL,
            p_error_code => l_result_error_code,
            p_info       => TO_CLOB(l_result_info)
         );

         p_ret_code     := p_ret_code_value;
         p_ret_info     := SUBSTR(l_result_info, 1, 4000);

         l_log.warn (
            p_message_text => p_log_message,
            p_action_code  => p_action_code,
            p_details_text => TO_CLOB(SUBSTR(l_diagnostics || l_result_prefix || p_info, 1, 4000))
         );

         l_log.exit_f(
            p_function_name => 'apply_Signal_Received',
            p_message_text  => l_result_error_code
         );
         
      END prepare_Failure_Return;      
      
   BEGIN 
   
      p_req_id            := NULL;
      p_itm_id            := NULL;

      p_ret_code          := RET_FAIL;
      p_ret_info          := NULL;

      l_message_uuid      := TRIM(p_message_uuid);
      l_original_req_uuid := LOWER(TRIM(p_original_req_uuid));
      l_input_correlation := TRIM(p_correlation_id);

      l_log.context (
         p_inf_id         => cInf54,
         p_correlation_id => l_input_correlation
      );

      l_log.enter_f (
         p_function_name => 'apply_Signal_Received',
         p_message_text  => 'sigType_Id=' || p_sig_Type_Id || ', sig_Id=' || p_sig_Id
      );

      /* Проверяем transport contract до любого DML. */
      IF l_message_uuid IS NULL OR NOT MI_Utils.is_Uuid(l_message_uuid)
      THEN
         raise_Technical_Error (
            p_code => 'MI_0054_INVALID_MESSAGE_UUID',
            p_info => 'DOCUMENT_RECEIVED.message_uuid must be a valid UUID'
         );
      END IF;

      IF l_original_req_uuid IS NULL OR NOT MI_Utils.is_Uuid(l_original_req_uuid)
      THEN
         raise_Technical_Error (
            p_code => 'MI_0054_INVALID_ORIGINAL_UUID',
            p_info => 'DOCUMENT_RECEIVED.original_request_uuid must be a valid UUID'
         );
      END IF;

      IF l_input_correlation IS NOT NULL AND NOT MI_Utils.is_Uuid(l_input_correlation)
      THEN
         raise_Technical_Error (
            p_code => 'MI_0054_INVALID_CORRELATION_UUID',
            p_info => 'DOCUMENT_RECEIVED.correlation_id must be a valid UUID'
         );
      END IF;

      IF p_sig_Type_Id IS NULL OR NOT MI_Utils.is_Uuid(p_sig_Type_Id)
      THEN
         raise_Technical_Error(
            p_code => 'MI_0054_INVALID_SIG_TYPE_ID',
            p_info => 'DOCUMENT_RECEIVED.sigType_ID must be a valid UUID'
         );
      END IF;

      IF p_sig_Id IS NULL OR NOT MI_Utils.is_Uuid(p_sig_Id)
      THEN
         raise_Technical_Error(
            p_code => 'MI_0054_INVALID_SIG_ID',
            p_info => 'DOCUMENT_RECEIVED.sig_ID must be a valid UUID'
         );
      END IF;


      IF p_sig_Dt IS NULL THEN
         raise_Technical_Error(
            p_code => 'MI_0054_SIG_DT_REQUIRED',
            p_info => 'DOCUMENT_RECEIVED.sig_Dt must not be NULL'
         );
      END IF;

      IF p_sig_payload IS NULL THEN
         raise_Technical_Error(
            p_code => 'MI_0054_PAYLOAD_REQUIRED',
            p_info => 'DOCUMENT_RECEIVED.payload must not be empty'
         );
      END IF;

      l_payload_Size := DBMS_LOB.getlength(p_sig_payload);

      IF l_payload_Size = 0 THEN
         raise_Technical_Error(
            p_code => 'MI_0054_FILE_REQUIRED',
            p_info => 'DOCUMENT_RECEIVED.payload must not be empty'
         );
      END IF;

      IF MI_Request_Api.exists_Original_Request( cInf54, l_original_req_uuid ) THEN
         
         prepare_Duplicate_Return( 'ORIGIN' );
         RETURN;
         
      END IF;   
      
      DECLARE
         l_dummy PLS_INTEGER;
      BEGIN
         SELECT 1 INTO l_dummy FROM MI_0054  WHERE  sig_Id = p_sig_id;
         prepare_Duplicate_Return( 'SIG_ID' );
         RETURN;
      EXCEPTION
         WHEN no_data_found THEN
              NULL;         
      END;
      
      -- запись
      DCL.SavePoint( l_own_savePoint );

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
         l_rollback_ok :=
            MI_Transaction.rollback_Savepoint(
               p_name => l_own_savepoint,
               p_log  => l_log
            );
            
         l_xxi_savePoint := NULL;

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
            p_code => 'MI_0607_REQUEST_ID_MISSING',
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

         p_sig_Type_Id,
         p_sig_Id,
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
      DCL.SavePoint( l_xxi_savePoint );

      -- 3. Business module: регистрация сигнала
      l_sig_Err := NULL;
      l_sig_Ret := afd_Pkg.parse_Sig_File( p_cMessage => l_sig_Err, p_cJson => p_sig_payload );

      IF l_sig_Ret NOT IN ( 0, -1 ) THEN
      
         prepare_Failure_Return  (
            p_ret_code_value => RET_FAIL,
            p_error_code     => 'XXI_PARSE_SIG_CONTRACT_ERROR',
            p_info           => 'afd_Pkg.parse_Sig_File failed: нарушение контракта кода возврата. Ожидается 0, -1, вернулось ' || l_sig_Ret,
            p_log_message    => 'afd_Pkg.parse_Sig_File rejected RETURN CONTRACT_ERROR',
            p_action_code    => 'parse_Sig_File',
            p_error_layer    => 'XXI',
            p_location       => 'afd_Pkg.parse_Sig_File'
         );

         RETURN;
      
      END IF;

      IF l_sig_Ret = -1 THEN

         prepare_Failure_Return  (
            p_ret_code_value => RET_FAIL,
            p_error_code     => 'XXI_PARSE_SIG_FAILED',
            p_info           => nvl( l_sig_Err, 'afd_Pkg.parse_Sig_File вернула -1. Сообщение об ошибке пустое' ),
            p_log_message    => 'afd_Pkg.parse_Sig_File rejected RETURN -1. Err: ' || l_sig_Err,
            p_action_code    => 'parse_Sig_File',
            p_error_layer    => 'XXI',
            p_location       => 'afd_Pkg.parse_Sig_File'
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

      l_log.info (
         p_message_text => 'SIGNAL_RECEIVED processed',
         p_action_code  => 'processed',
         p_details_text => TO_CLOB( p_ret_info )
      );

      l_log.exit_f (
         p_function_name => 'apply_Signal_Received',
         p_message_text  => 'OK'
      );

   EXCEPTION

      WHEN OTHERS THEN
         DECLARE
            l_sqlerrm     VARCHAR2(2000);
         BEGIN
            l_sqlerrm     := SQLERRM;
            l_rollback_ok := MI_Transaction.rollback_Savepoint(
               p_name => l_own_savepoint,
               p_log  => l_log
            );
            l_xxi_savePoint := NULL;

            l_log.error (
               p_message_text => 'apply_Signal_Received failed',
               p_action_code  => 'process',
               p_details_text => TO_CLOB( l_sqlerrm || CHR(10) || DBMS_UTILITY.format_error_backtrace || CHR(10) || 'own_rollback=' || MI_Utils.to_Char(l_rollback_ok) )
            );
            
            RAISE;
            
         END;
         
   end apply_Signal_Received;
   

   /* Ответ на ранее полученный сигнал */
   PROCEDURE apply_Signal_Response (

      p_sig_Parent_Id  IN MI_0054.SIG_PARENT_ID %TYPE,

      p_sig_Type_Id    IN MI_0054.SIG_TYPE_ID%TYPE,
      p_sig_Id         IN MI_0054.SIG_ID%TYPE, 
      p_sig_Dt         IN MI_0054.SIG_DT%TYPE, 
   
      p_sig_payload    IN MI_0054.PAYLOAD%TYPE, 

      p_ret_code       OUT NUMBER,
      p_ret_info       OUT VARCHAR2
   )
   IS

      l_request_Result      MI_ResultCtx.exec_Result_t;

      l_req_id              MI_REQ.REQ_ID%TYPE;
      l_itm_id              MI_0054.ITM_ID%TYPE;

      l_item_uuid           MI_0054.EXTERNAL_UUID%TYPE;
      l_correlation_id      MI_REQ.CORRELATION_ID%TYPE;
      l_parent_Req_Id       MI_REQ.REQ_ID%TYPE;

      l_payload_Size        NUMERIC;

      l_own_savePoint       DCL.T_Name;
      
      l_rollback_ok         BOOLEAN;

      l_log                 MI_Logger_t := g_log;
      
      PROCEDURE prepare_Duplicate_Return
      IS
      BEGIN
         p_ret_code := RET_FAIL;
         p_ret_info := 'MI_0056_DUPLICATE_SIGNAL: apply_Signal_Response "sig_Id" already registered; sig_Id=' || p_sig_Id;

         l_log.context (
            p_inf_id         => cInf56,
            p_correlation_id => l_correlation_id
         );

         l_log.warn (
            p_message_text => 'Duplicate apply_Signal_Response rejected',
            p_action_code  => 'duplicate_signal',
            p_details_text => TO_CLOB(p_ret_info)
         );

         l_log.exit_f (
            p_function_name => 'apply_Signal_Response',
            p_message_text  => 'MI_0056_DUPLICATE_SIGNAL'
         );
         
      END prepare_Duplicate_Return;
     
   BEGIN 
      p_ret_code          := RET_FAIL;
      p_ret_info          := NULL;

      l_log.context (
         p_inf_id => cInf56
      );

      l_log.enter_f (
         p_function_name => 'apply_Signal_Response',
         p_message_text  => 'sigType_Id=' || p_sig_Type_Id || ', sig_Id=' || p_sig_Id
      );

      IF p_sig_Type_Id IS NULL OR NOT MI_Utils.is_Uuid(p_sig_Type_Id)
      THEN
         raise_Technical_Error(
            p_code => 'MI_0056_INVALID_SIG_TYPE_ID',
            p_info => 'DOCUMENT_RECEIVED.sigType_ID must be a valid UUID'
         );
      END IF;

      IF p_sig_Id IS NULL OR NOT MI_Utils.is_Uuid(p_sig_Id)
      THEN
         raise_Technical_Error(
            p_code => 'MI_0056_INVALID_SIG_ID',
            p_info => 'DOCUMENT_RECEIVED.sig_ID must be a valid UUID'
         );
      END IF;

      IF p_sig_Dt IS NULL THEN
         raise_Technical_Error(
            p_code => 'MI_0056_SIG_DT_REQUIRED',
            p_info => 'DOCUMENT_RECEIVED.sig_Dt must not be NULL'
         );
      END IF;

      IF p_sig_payload IS NULL THEN
         raise_Technical_Error(
            p_code => 'MI_0056_PAYLOAD_REQUIRED',
            p_info => 'DOCUMENT_RECEIVED.payload must not be empty'
         );
      END IF;

      l_payload_Size := DBMS_LOB.getlength(p_sig_payload);

      IF l_payload_Size = 0 THEN
         raise_Technical_Error(
            p_code => 'MI_0056_FILE_REQUIRED',
            p_info => 'DOCUMENT_RECEIVED.payload must not be empty'
         );
      END IF;
      
      DECLARE
         l_dummy PLS_INTEGER;
      BEGIN
         SELECT 1 INTO l_dummy FROM MI_0054 WHERE sig_Id = p_sig_id;
         prepare_Duplicate_Return( );
         RETURN;
      EXCEPTION
         WHEN no_data_found THEN
              NULL;         
      END;
      

      BEGIN
      
         SELECT r.correlation_id, r.req_Id
           INTO l_correlation_id, l_parent_Req_Id
           FROM MI_req r
          WHERE r.req_id = (
                SELECT i.req_Id FROM mi_0054 i WHERE i.sig_id = p_sig_Parent_Id
          ); 
          
      EXCEPTION
         WHEN NO_DATA_FOUND THEN
            -- если запрос не нашли, то ответ все равно отправляем !!!
            l_log.warn( 'Не найден полученный запрос для сигнала ' || p_sig_Parent_Id );
      END;      
      
      
      -- запись
      DCL.SavePoint( l_own_savePoint );

      -- 1. MI_REQ: durable integration journal header.
      l_request_Result :=
         MI_Request_Api.create_Request (
            p_inf_id            => cInf56,
            p_correlation_id    => l_correlation_id,
            p_status_cd         => MI_Request_Api.STATUS_DONE,
            p_parent_req_id     => l_parent_Req_Id
         );

      IF MI_ResultCtx.is_Failed(l_request_Result) THEN
         /* MI_Request_Api converts INSERT failures to MI_ResultCtx. */
         l_rollback_ok :=
            MI_Transaction.rollback_Savepoint(
               p_name => l_own_savepoint,
               p_log  => l_log
            );

         MI_ResultCtx.raise_Error (
            MI_ResultCtx.wrap_Exception(
               p_cause => l_request_Result,
               p_code  => 'MI_0054_REQUEST_HEADER_FAILED',
               p_info  => 'Не удалось создать MI_REQ для apply_Signal_Response'
            )
         );

      END IF;
      
      l_req_id         := MI_ResultCtx.result_Number( l_request_Result, 'req_id' );
      l_correlation_id := MI_ResultCtx.result_Value ( l_request_Result, 'correlation_id');

      IF l_req_id IS NULL THEN
         raise_Technical_Error (
            p_code => 'MI_0607_REQUEST_ID_MISSING',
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
         
         p_sig_Parent_Id,
         p_sig_Type_Id,
         p_sig_Id,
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

      p_ret_code := RET_OK;
      p_ret_info := 'SIGNAL_RESPONSE processed successfully';

      l_log.info (
         p_message_text => 'SIGNAL_RESPONSE processed',
         p_action_code  => 'processed',
         p_details_text => TO_CLOB( p_ret_info )
      );

      COMMIT;

      -- зовем m-bus
      DECLARE
         l_result Mi_ResultCtx.exec_Result_t;
      BEGIN
      
         Mi_Mbus.send_Request( p_req_id => l_req_id, p_result => l_result );
         
         IF Mi_ResultCtx.is_Failed(l_result) THEN
      
            MI_ResultCtx.raise_Error (
               MI_ResultCtx.wrap_Exception(
                  p_cause => l_result,
                  p_code  => 'MI_0056_SEND_MBUS_FAILED',
                  p_info  => 'Не удалось завершить отправку запроса через M-bus'
               )
            );
         
         END IF;
         
      END;

      l_log.exit_f (
         p_function_name => 'apply_Signal_Response',
         p_message_text  => 'OK'
      );

   EXCEPTION

      WHEN OTHERS THEN
         DECLARE
            l_sqlerrm     VARCHAR2(2000);
         BEGIN
            l_sqlerrm     := SQLERRM;
            l_rollback_ok := MI_Transaction.rollback_Savepoint(
               p_name => l_own_savepoint,
               p_log  => l_log
            );

            l_log.error (
               p_message_text => 'apply_Signal_Received failed',
               p_action_code  => 'process',
               p_details_text => TO_CLOB( l_sqlerrm || CHR(10) || DBMS_UTILITY.format_error_backtrace || CHR(10) || 'own_rollback=' || MI_Utils.to_Char(l_rollback_ok) )
            );
            
            RAISE;
            
         END;
         
   end apply_Signal_Response;
   
end mi_0054_api;
/
