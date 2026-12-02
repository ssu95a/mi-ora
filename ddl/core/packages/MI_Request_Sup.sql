CREATE OR REPLACE PACKAGE MI_Request_Sup
IS

   VERSION CONSTANT VARCHAR2(100) :=
      '$Id: {1.1.0} {02.12.2026} Sulimoff$';


   RET_FAIL CONSTANT PLS_INTEGER := -1;
   RET_OK   CONSTANT PLS_INTEGER :=  0;


   FUNCTION get_Version
      RETURN VARCHAR2;


   /*
      Атомарно регистрирует входящий request и одну позицию в указанной
      MI_NNNN-таблице.

      При p_item_table IS NULL записывает только MI_REQ. Параметры позиции
      и подготовки ответа не используются, p_itm_id и p_rsp_id равны NULL.

      Требования к item table:
         - таблица принадлежит текущей схеме;
         - имя имеет вид MI_NNNN;
         - присутствуют ITM_ID, REQ_ID, CREATED_AT, PAYLOAD, IRES_CODE;
         - PAYLOAD имеет тип CLOB.

      Для запроса с позицией при p_send_response = 1 дополнительно создаёт
      response и переводит его в READY.
      Oracle package не вызывает BUS. Caller обязан сначала
      COMMIT созданных request/item/response, а затем публиковать READY response
      отдельной transport-операцией.
      Row lock через BUS не удерживается.

      При ошибке откатывает только собственную работу через savepoint.
      Если откат не удался, передаёт ошибку MI_ResultCtx вызывающему коду
      для полного ROLLBACK. COMMIT выполняет caller.
   */
   PROCEDURE apply_Request (
      p_inf_id                IN  MI_REQ.INF_ID%TYPE,
      p_item_table            IN  VARCHAR2,
      p_message_uuid          IN  MI_REQ.MESSAGE_UUID%TYPE,
      p_original_request_uuid IN  MI_REQ.ORIGINAL_REQ_UUID%TYPE,
      p_correlation_id        IN  MI_REQ.CORRELATION_ID%TYPE,
      p_request_time          IN  TIMESTAMP WITH TIME ZONE,
      p_payload_text          IN  CLOB,

      p_req_id                OUT MI_REQ.REQ_ID%TYPE,
      p_itm_id                OUT MI_RSP.ITM_ID%TYPE,
      p_rsp_id                OUT MI_RSP.RSP_ID%TYPE,
      p_ret_code              OUT NUMBER,
      p_ret_info              OUT VARCHAR2,

      p_send_response         IN  NUMBER DEFAULT 0,
      p_response_payload      IN  MI_RSP.PAYLOAD%TYPE DEFAULT NULL
   );

END MI_Request_Sup;
/
CREATE OR REPLACE PACKAGE BODY MI_Request_Sup
IS

   cLogger CONSTANT VARCHAR2(64) := 'mi.request.sup';

   g_log CONSTANT MI_Logger_T :=
      MI_Logger_T(
         p_logger_name  => cLogger,
         p_package_name => $$PLSQL_UNIT
      );


   /* */
   FUNCTION get_Version
      RETURN VARCHAR2
   IS
   BEGIN
      RETURN VERSION;
   END get_Version;


   /* */
   FUNCTION normalize_Item_Table (
      p_item_table IN VARCHAR2
   )
      RETURN VARCHAR2
   IS
      l_table_name    VARCHAR2(128);
      l_table_count   PLS_INTEGER;
      l_column_count  PLS_INTEGER;
      l_payload_count PLS_INTEGER;
   BEGIN
      IF TRIM(p_item_table) IS NULL
         OR NOT REGEXP_LIKE(TRIM(p_item_table), '^MI_[0-9]{4}$', 'i')
      THEN
         MI_ResultCtx.raise_Error(
            p_code => 'REQUEST_SUP_INVALID_ITEM_TABLE',
            p_info => 'p_item_table must have MI_NNNN form'
         );
      END IF;

      l_table_name := DBMS_ASSERT.SIMPLE_SQL_NAME(UPPER(TRIM(p_item_table)));

      SELECT COUNT(*)
        INTO l_table_count
        FROM USER_TABLES
       WHERE TABLE_NAME = l_table_name;

      IF l_table_count <> 1 THEN
         MI_ResultCtx.raise_Error(
            p_code => 'REQUEST_SUP_ITEM_TABLE_NOT_FOUND',
            p_info => 'Item table does not exist in current schema: ' || l_table_name
         );
      END IF;

      SELECT COUNT(*),
             SUM(
                CASE
                   WHEN COLUMN_NAME = 'PAYLOAD' AND DATA_TYPE = 'CLOB' THEN 1
                   ELSE 0
                END
             )
        INTO l_column_count,
             l_payload_count
        FROM USER_TAB_COLUMNS
       WHERE TABLE_NAME = l_table_name
         AND COLUMN_NAME IN (
                'ITM_ID',
                'REQ_ID',
                'CREATED_AT',
                'PAYLOAD',
                'IRES_CODE'
             );

      IF l_column_count <> 5 OR NVL(l_payload_count, 0) <> 1 THEN
         MI_ResultCtx.raise_Error(
            p_code => 'REQUEST_SUP_INVALID_ITEM_COLUMNS',
            p_info =>
               'Item table has incompatible columns: '
            || l_table_name
            || '; required ITM_ID, REQ_ID, CREATED_AT, PAYLOAD CLOB, IRES_CODE'
         );
      END IF;

      RETURN l_table_name;
   END normalize_Item_Table;


   /* */
   PROCEDURE apply_Request (
      p_inf_id                IN  MI_REQ.INF_ID%TYPE,
      p_item_table            IN  VARCHAR2,
      p_message_uuid          IN  MI_REQ.MESSAGE_UUID%TYPE,
      p_original_request_uuid IN  MI_REQ.ORIGINAL_REQ_UUID%TYPE,
      p_correlation_id        IN  MI_REQ.CORRELATION_ID%TYPE,
      p_request_time          IN  TIMESTAMP WITH TIME ZONE,
      p_payload_text          IN  CLOB,

      p_req_id                OUT MI_REQ.REQ_ID%TYPE,
      p_itm_id                OUT MI_RSP.ITM_ID%TYPE,
      p_rsp_id                OUT MI_RSP.RSP_ID%TYPE,
      p_ret_code              OUT NUMBER,
      p_ret_info              OUT VARCHAR2,

      p_send_response         IN  NUMBER DEFAULT 0,
      p_response_payload      IN  MI_RSP.PAYLOAD%TYPE DEFAULT NULL
   )
   IS
      l_item_table       VARCHAR2(128);
      l_prepare_response NUMBER := 0;
      l_savepoint_name   DCL.T_Name;

      l_result           MI_ResultCtx.exec_Result_t;
      l_response_payload MI_RSP.PAYLOAD%TYPE;

      l_log              MI_Logger_T := g_log;

   BEGIN
      p_req_id   := NULL;
      p_itm_id   := NULL;
      p_rsp_id   := NULL;
      p_ret_code := RET_FAIL;
      p_ret_info := NULL;

      IF p_item_table IS NOT NULL THEN
         l_prepare_response := NVL(p_send_response, 0);
      END IF;

      l_log.context(
         p_inf_id         => p_inf_id,
         p_correlation_id => p_correlation_id
      );
      l_log.enter_f(
         p_function_name => 'apply_Request',
         p_message_text  =>
               'inf_id='
            || NVL(TO_CHAR(p_inf_id, 'TM9'), '<NULL>')
            || '; item_table='
            || NVL(SUBSTR(TRIM(p_item_table), 1, 128), '<NULL>')
            || '; prepare_response='
            || TO_CHAR(l_prepare_response, 'TM9')
            || '; request_time='
            || CASE
                  WHEN p_request_time IS NULL THEN '<NULL>'
                  ELSE TO_CHAR(
                          p_request_time,
                          'YYYY-MM-DD"T"HH24:MI:SS.FF3TZH:TZM'
                       )
               END
      );

      IF p_inf_id IS NULL THEN
         MI_ResultCtx.raise_Error(
            p_code => 'REQUEST_SUP_INVALID_INF_ID',
            p_info => 'p_inf_id must not be NULL'
         );
      END IF;

      IF TRIM(p_message_uuid) IS NULL THEN
         MI_ResultCtx.raise_Error(
            p_code => 'REQUEST_SUP_INVALID_MESSAGE_UUID',
            p_info => 'p_message_uuid must not be NULL'
         );
      END IF;

      IF TRIM(p_original_request_uuid) IS NULL THEN
         MI_ResultCtx.raise_Error(
            p_code => 'REQUEST_SUP_INVALID_ORIGINAL_UUID',
            p_info => 'p_original_request_uuid must not be NULL'
         );
      END IF;

      IF TRIM(p_correlation_id) IS NULL THEN
         MI_ResultCtx.raise_Error(
            p_code => 'REQUEST_SUP_INVALID_CORRELATION_ID',
            p_info => 'p_correlation_id must not be NULL'
         );
      END IF;

      IF p_request_time IS NULL THEN
         MI_ResultCtx.raise_Error(
            p_code => 'REQUEST_SUP_INVALID_REQUEST_TIME',
            p_info => 'p_request_time must not be NULL'
         );
      END IF;

      IF p_item_table IS NOT NULL THEN
         IF p_payload_text IS NULL
            OR DBMS_LOB.getlength(p_payload_text) = 0
            OR REGEXP_LIKE(DBMS_LOB.SUBSTR(p_payload_text, 4000, 1), '^[[:space:]]*$')
         THEN
            MI_ResultCtx.raise_Error(
               p_code => 'REQUEST_SUP_INVALID_PAYLOAD',
               p_info => 'p_payload_text must not be NULL or blank'
            );
         END IF;

         IF l_prepare_response NOT IN (0, 1) THEN
            MI_ResultCtx.raise_Error(
               p_code => 'REQUEST_SUP_INVALID_RESPONSE_FLAG',
               p_info => 'p_send_response must be 0 or 1'
            );
         END IF;

         l_item_table := normalize_Item_Table(p_item_table);
      END IF;

      DCL.SavePoint(l_savepoint_name);

      IF l_savepoint_name IS NULL THEN
         MI_ResultCtx.raise_Error(
            p_code => 'REQUEST_SUP_SAVEPOINT_FAILED',
            p_info => 'DCL did not create the apply_Request savepoint'
         );
      END IF;

      l_result :=
         MI_Request_Api.create_Request(
            p_inf_id                => p_inf_id,
            p_correlation_id        => p_correlation_id,
            p_original_req_uuid     => p_original_request_uuid,
            p_message_uuid          => p_message_uuid,
            p_status_cd             => MI_Request_Api.STATUS_DONE
         );

      MI_ResultCtx.raise_Error(l_result);

      p_req_id :=
         MI_ResultCtx.result_Number(
            p_result => l_result,
            p_name   => 'req_id'
         );

      IF p_req_id IS NULL THEN
         MI_ResultCtx.raise_Error(
            p_code => 'REQUEST_SUP_MISSING_REQ_ID',
            p_info => 'MI_Request_Api.create_Request returned NULL req_id'
         );
      END IF;

      IF l_item_table IS NOT NULL THEN
         p_itm_id := S_MI_ITM.NEXTVAL;

         EXECUTE IMMEDIATE
               'INSERT INTO '
            || l_item_table
            || ' (ITM_ID, REQ_ID, CREATED_AT, PAYLOAD, IRES_CODE) '
            || 'VALUES (:1, :2, SYSTIMESTAMP, :3, 0)'
            USING p_itm_id,
                  p_req_id,
                  p_payload_text;
      END IF;

      IF l_prepare_response = 1 THEN
         l_response_payload := p_response_payload;

         IF l_response_payload IS NULL THEN
            l_response_payload :=
               TO_CLOB(
                     '{"processed_at":"'
                  || TO_CHAR(
                        SYSTIMESTAMP,
                        'YYYY-MM-DD"T"HH24:MI:SS.FF3TZH:TZM'
                     )
                  || '"}'
               );
         END IF;

         l_result :=
            MI_Response_Api.create_Response(
               p_req_id      => p_req_id,
               p_itm_id      => p_itm_id,
               p_category_cd => 'SUCCESS',
               p_result_code => 'OK',
               p_result_info => 'Запрос зарегистрирован',
               p_payload     => l_response_payload
            );

         MI_ResultCtx.raise_Error(l_result);

         p_rsp_id :=
            MI_ResultCtx.result_Number(
               p_result => l_result,
               p_name   => 'rsp_id'
            );

         IF p_rsp_id IS NULL THEN
            MI_ResultCtx.raise_Error(
               p_code => 'REQUEST_SUP_MISSING_RSP_ID',
               p_info => 'MI_Response_Api.create_Response returned NULL rsp_id'
            );
         END IF;

         MI_ResultCtx.raise_Error(MI_Response_Api.to_Ready(p_rsp_id));
      END IF;

      p_ret_code := RET_OK;
      p_ret_info :=
            'registered; req_id='
         || TO_CHAR(p_req_id, 'TM9')
         || CASE
               WHEN p_itm_id IS NOT NULL THEN '; itm_id=' || TO_CHAR(p_itm_id, 'TM9')
            END
         || CASE
               WHEN p_rsp_id IS NOT NULL
               THEN
                     '; rsp_id='
                  || TO_CHAR(p_rsp_id, 'TM9')
                  || '; response=READY; publish after caller COMMIT'
               ELSE NULL
            END;

      l_log.context(
         p_inf_id         => p_inf_id,
         p_req_id         => p_req_id,
         p_itm_id         => p_itm_id,
         p_rsp_id         => p_rsp_id,
         p_correlation_id => p_correlation_id
      );
      l_log.info(
         p_message_text => 'Request registered',
         p_action_code  => 'apply_request'
      );
      l_log.exit_f(
         p_function_name => 'apply_Request',
         p_message_text  =>
               'ret_code='
            || TO_CHAR(p_ret_code, 'TM9')
            || '; info='
            || p_ret_info
      );

   EXCEPTION
      WHEN OTHERS THEN
         l_result :=
            MI_ResultCtx.from_Exception(
               p_sqlcode => SQLCODE,
               p_sqlerrm => SQLERRM,
               p_code    => 'REQUEST_SUP_APPLY_FAILED',
               p_info    => 'Request registration failed'
            );

         IF NOT MI_Transaction.rollback_Savepoint(
                   p_name => l_savepoint_name,
                   p_log  => l_log
                )
         THEN
            MI_ResultCtx.raise_Error(
               MI_ResultCtx.wrap_Exception(
                  p_cause => l_result,
                  p_code  => 'REQUEST_SUP_ROLLBACK_FAILED',
                  p_info  => 'Request registration rollback failed; caller ROLLBACK is required'
               )
            );
         END IF;

         p_req_id := NULL;
         p_itm_id := NULL;
         p_rsp_id := NULL;

         MI_ResultCtx.put_Number(l_result, 'ret_code', RET_FAIL);
         MI_ResultCtx.export_Jdbc_Result(
            p_result       => l_result,
            p_success_code => RET_OK,
            p_failure_code => RET_FAIL,
            p_ret_code     => p_ret_code,
            p_ret_info     => p_ret_info
         );

         l_log.error(
            p_message_text => 'Request registration failed',
            p_action_code  => 'apply_request',
            p_details_text => TO_CLOB(p_ret_info)
         );
         l_log.exit_f(
            p_function_name => 'apply_Request',
            p_message_text  =>
                  'ret_code='
               || TO_CHAR(p_ret_code, 'TM9')
               || '; info='
               || p_ret_info
         );
   END apply_Request;

END MI_Request_Sup;
/
