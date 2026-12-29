CREATE OR REPLACE PACKAGE MI_0202_Api
IS


   VERSION CONSTANT VARCHAR2(100) := '$Id: {1.3.0} {29.12.2026} Sukhotina$';

   RET_FAIL CONSTANT PLS_INTEGER := -1;
   RET_OK   CONSTANT PLS_INTEGER :=  0;

   /*
      Oracle-эквивалент составного результата MI_0202_srv.get_item_row.

      Коллекции p_links и p_addresses имеют одинаковые индексы: элемент
      MI_P2A с индексом N относится к MI_ADDR с тем же индексом N.
   */
   TYPE P2A_Row_List_t IS TABLE OF MI_P2A%ROWTYPE
      INDEX BY PLS_INTEGER;

   TYPE Address_Row_List_t IS TABLE OF MI_ADDR%ROWTYPE
      INDEX BY PLS_INTEGER;


   FUNCTION get_Version
      RETURN VARCHAR2;


   /*
      Создаёт item 0202 для существующего request.

      Процедура не выполняет COMMIT/ROLLBACK. При ошибке откатывает только
      собственную работу через DCL savepoint.
   */
   PROCEDURE create_Item (
      p_req_id        IN  MI_REQ.REQ_ID%TYPE,
      p_payload_text  IN  CLOB,

      p_itm_id        OUT MI_0202.ITM_ID%TYPE,
      p_ret_code      OUT NUMBER,
      p_ret_info      OUT VARCHAR2
   );


   /*
      Полный контракт PG apply_request с идентификаторами созданных строк.

      Вся операция атомарна.
      В отличие от PG-порта автономные транзакции не используются:
         Java/caller владеет COMMIT/ROLLBACK, пакет ? только своим savepoint.
         При любом отказе ФПЗ созданные MI_REQ/MI_0202/person/address

      откатываются до savepoint.
   */
   PROCEDURE apply_Request (
      p_message_uuid           IN  MI_REQ.MESSAGE_UUID%TYPE,
      p_original_request_uuid  IN  MI_REQ.ORIGINAL_REQ_UUID%TYPE,
      p_correlation_id         IN  MI_REQ.CORRELATION_ID%TYPE,
      p_request_time           IN  TIMESTAMP WITH TIME ZONE,
      p_payload_text           IN  CLOB,

      p_req_id                 OUT MI_REQ.REQ_ID%TYPE,
      p_itm_id                 OUT MI_0202.ITM_ID%TYPE,
      p_ret_code               OUT NUMBER,
      p_ret_info               OUT VARCHAR2
   );


   /* JDBC wrapper для общего Java business handler. */
   PROCEDURE apply_Request (
      p_message_uuid           IN  MI_REQ.MESSAGE_UUID%TYPE,
      p_original_request_uuid  IN  MI_REQ.ORIGINAL_REQ_UUID%TYPE,
      p_correlation_id         IN  MI_REQ.CORRELATION_ID%TYPE,
      p_request_time           IN  TIMESTAMP WITH TIME ZONE,
      p_payload_text           IN  CLOB,

      p_ret_code               OUT NUMBER,
      p_ret_info               OUT VARCHAR2
   );


   /* Oracle-эквивалент MI_0202_srv.get_item_row. */
   PROCEDURE get_Item_Row (
      p_itm_id      IN  MI_0202.ITM_ID%TYPE,
      p_item        OUT MI_0202%ROWTYPE,
      p_person      OUT MI_PERSON%ROWTYPE,
      p_links       OUT P2A_Row_List_t,
      p_addresses   OUT Address_Row_List_t
   );


   /* Oracle-эквивалент MI_0202_srv.get_item_json. */
   FUNCTION get_Item_Json (
      p_itm_id IN MI_0202.ITM_ID%TYPE
   )
      RETURN CLOB;

   /*
      Формирование и постановка в очередь (MI_RSP) уведомления клиенту
      по справочнику MI_0202_NTF.

      Идентификация заявки выполняется по одному из параметров:
      p_itm_id, p_dog_id (поиск в MI_0202.DOG_ID) или p_acc_num (поиск в MI_0202.ACC_NUM).
   */
   PROCEDURE send_Notification (
      p_type_cd        IN  MI_0202_NTM.TYPE_CD%TYPE,
      p_inum           IN  MI_0202_NTM.INUM%TYPE,
      p_itm_id         IN  MI_0202.ITM_ID%TYPE     DEFAULT NULL,
      p_dog_id         IN  MI_0202.DOG_ID%TYPE     DEFAULT NULL,
      p_acc_num        IN  MI_0202.ACC_NUM%TYPE    DEFAULT NULL,
      p_reject_reason  IN  VARCHAR2                DEFAULT NULL,
      p_extra_json     IN  VARCHAR2                DEFAULT NULL,
      p_rsp_id         OUT MI_RSP.RSP_ID%TYPE,
      p_ret_code       OUT NUMBER,
      p_ret_info       OUT VARCHAR2
   );

END MI_0202_Api;
/
CREATE OR REPLACE PACKAGE BODY MI_0202_Api
IS

   /* */
   cInf_Id    CONSTANT MI_INF.INF_ID%TYPE := 202;
   cFps_Check CONSTANT VARCHAR2(100)      := 'MIEDO.202.CHECK';
   cLogger    CONSTANT VARCHAR2(64)       := 'mi.0202';

   g_log CONSTANT MI_Logger_T := MI_Logger_T( p_logger_name  => cLogger, p_package_name => $$PLSQL_UNIT );

   -- Точки входа ФПЗ для модуля 0202 (Социальные счета и вклады)
   cFps_Client_Check CONSTANT VARCHAR2(100) := 'MIEDO.202.CLIENT.CHECK';
   cFps_Dict_Check   CONSTANT VARCHAR2(100) := 'MIEDO.202.DICT.CHECK';
   cFps_Acc_Params   CONSTANT VARCHAR2(100) := 'MIEDO.202.ACC.PARAMS';
   cFps_Acc_Tariff   CONSTANT VARCHAR2(100) := 'MIEDO.202.ACC.TARIFF';
   cFps_Acc_Report   CONSTANT VARCHAR2(100) := 'MIEDO.202.ACC.REPORT';
   cFps_Client_Kig   CONSTANT VARCHAR2(100) := 'MIEDO.202.CLIENT.KIG';
   cFps_Acc_Kig      CONSTANT VARCHAR2(100) := 'MIEDO.202.ACC.KIG';

   -- Константы КИГ (Категории и Группы счетов)
   cCat_Account      CONSTANT NUMBER := 3;
   cGrp_Soc_Account  CONSTANT NUMBER := 192; -- Социальный счёт
   cGrp_Soc_Deposit  CONSTANT NUMBER := 193; -- Социальный вклад
   cGrp_Auto_Open    CONSTANT NUMBER := 194; -- Автооткрытие зарезервированного счёта


   /* */
   TYPE Person_Data_t IS RECORD

   (
      last_name        MI_PERSON.LAST_NAME%TYPE,
      first_name       MI_PERSON.FIRST_NAME%TYPE,
      middle_name      MI_PERSON.MIDDLE_NAME%TYPE,
      inn              MI_PERSON.INN%TYPE,
      snils            MI_PERSON.SNILS%TYPE,
      birth_date       VARCHAR2(20),

      doc_type_id      MI_PERSON.DOC_TYPE_ID%TYPE,
      doc_type_code    MI_PERSON.DOC_TYPE_CODE%TYPE,
      doc_ser          MI_PERSON.DOC_SER%TYPE,
      doc_num          MI_PERSON.DOC_NUM%TYPE,
      doc_issue_date   VARCHAR2(20),
      doc_issuer_code  MI_PERSON.DOC_ISSUER_CODE%TYPE,
      doc_issuer_name  MI_PERSON.DOC_ISSUER_NAME%TYPE
   );


   /* */
   FUNCTION get_Version
      RETURN VARCHAR2
   IS
   BEGIN
      RETURN VERSION;
   END get_Version;


   -- Вспомогательная проверка ошибки отсутствия ФПЗ в справочнике AC
   FUNCTION is_Fps_Missing_Err (
      p_sqlerrm IN VARCHAR2
   )
      RETURN BOOLEAN
   IS
   BEGIN
      RETURN (
         INSTR(p_sqlerrm, 'ORA-20599') > 0 OR
         INSTR(p_sqlerrm, 'не найден идентификатор') > 0 OR
         INSTR(p_sqlerrm, '[42883]') > 0 OR
         INSTR(p_sqlerrm, 'PLS-00201') > 0 OR
         INSTR(p_sqlerrm, 'ORA-06550') > 0
      );
   END is_Fps_Missing_Err;


   /* */
   FUNCTION success_Result (
      p_code     IN VARCHAR2,
      p_info     IN VARCHAR2,
      p_req_id   IN MI_REQ.REQ_ID%TYPE     DEFAULT NULL,
      p_itm_id   IN MI_0202.ITM_ID%TYPE    DEFAULT NULL
   )
      RETURN MI_ResultCtx.exec_Result_t
   IS
      l_result MI_ResultCtx.exec_Result_t;
   BEGIN

      l_result := MI_ResultCtx.success( p_code => p_code, p_info => p_info );

      MI_ResultCtx.put_Number(l_result, 'ret_code', RET_OK);
      MI_ResultCtx.put_Number(l_result, 'req_id', p_req_id);
      MI_ResultCtx.put_Number(l_result, 'itm_id', p_itm_id);

      RETURN l_result;

   END success_Result;


   /* */
   FUNCTION failure_Result (
      p_code     IN VARCHAR2,
      p_info     IN VARCHAR2,
      p_details  IN CLOB DEFAULT NULL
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

      MI_ResultCtx.put_Number( l_result, 'ret_code', RET_FAIL);

      RETURN l_result;

   END failure_Result;


   /* */
   FUNCTION failure_From_Cause (
      p_code     IN VARCHAR2,
      p_info     IN VARCHAR2,
      p_cause    IN MI_ResultCtx.exec_Result_t,
      p_details  IN CLOB DEFAULT NULL
   )
      RETURN MI_ResultCtx.exec_Result_t
   IS
      l_result MI_ResultCtx.exec_Result_t;
   BEGIN

      l_result :=
         MI_ResultCtx.wrap_Exception(
            p_cause   => p_cause,
            p_code    => p_code,
            p_info    => p_info,
            p_details => p_details
         );

      MI_ResultCtx.put_Number(l_result, 'ret_code', RET_FAIL);

      RETURN l_result;

   END failure_From_Cause;


   /* Вспомогательная запись ошибки в лог и формирование failure_Result */
   FUNCTION log_And_Fail (
      p_log         IN OUT NOCOPY MI_Logger_T,
      p_code        IN VARCHAR2,
      p_info        IN VARCHAR2,
      p_action_code IN VARCHAR2 DEFAULT NULL,
      p_icusnum     IN NUMBER   DEFAULT NULL,
      p_acc         IN VARCHAR2 DEFAULT NULL,
      p_details     IN CLOB     DEFAULT NULL
   )
      RETURN MI_ResultCtx.exec_Result_t
   IS
      l_full_info VARCHAR2(4000);
   BEGIN
      l_full_info := SUBSTR(p_info, 1, 3900)
         || CASE WHEN p_icusnum IS NOT NULL THEN ' [icusnum=' || p_icusnum || ']' ELSE '' END
         || CASE WHEN p_acc IS NOT NULL THEN ' [acc=' || p_acc || ']' ELSE '' END;

      p_log.error(
         p_message_text => SUBSTR(l_full_info, 1, 1000),
         p_action_code  => p_action_code,
         p_details_text => TO_CLOB('code=' || p_code || '; ' || l_full_info)
                           || CASE WHEN p_details IS NOT NULL THEN TO_CLOB(CHR(10)) || p_details ELSE NULL END
      );

      RETURN failure_Result(
         p_code    => p_code,
         p_info    => l_full_info,
         p_details => p_details
      );
   END log_And_Fail;


   /* */
   FUNCTION null_If_Empty (
      p_value IN VARCHAR2
   )
      RETURN VARCHAR2
   IS
   BEGIN
      RETURN NULLIF( TRIM(p_value), '' );
   END null_If_Empty;


   /* */
   FUNCTION is_Json_Object (
      p_json IN CLOB
   )
      RETURN BOOLEAN
   IS
      l_is_json PLS_INTEGER;
      l_prefix  VARCHAR2(4000);
   BEGIN
      IF p_json IS NULL THEN
         RETURN FALSE;
      END IF;

      SELECT CASE
                WHEN p_json IS JSON STRICT THEN 1
                ELSE 0
             END
        INTO l_is_json
        FROM dual;

      IF l_is_json = 0 THEN
         RETURN FALSE;
      END IF;

      l_prefix := LTRIM(DBMS_LOB.SUBSTR(p_json, 4000, 1));

      RETURN SUBSTR(l_prefix, 1, 1) = '{';

   END is_Json_Object;


   /* */
   FUNCTION parse_Date (
      p_value IN VARCHAR2
   )
      RETURN DATE
   IS
   BEGIN
      IF p_value IS NULL THEN
         RETURN NULL;
      END IF;

      RETURN TO_DATE(p_value, 'FXYYYY-MM-DD');
   END parse_Date;


   /* */
   FUNCTION parse_Timestamp_Tz (
      p_value IN VARCHAR2
   )
      RETURN TIMESTAMP WITH TIME ZONE
   IS
      l_value VARCHAR2(100);
   BEGIN
      IF p_value IS NULL THEN
         RETURN NULL;
      END IF;

      l_value := TRIM(p_value);

      IF SUBSTR(l_value, -1) IN ('Z', 'z') THEN
         l_value := SUBSTR(l_value, 1, LENGTH(l_value) - 1) || '+00:00';
      END IF;

      BEGIN
         RETURN TO_TIMESTAMP_TZ( l_value, 'YYYY-MM-DD"T"HH24:MI:SS.FFTZH:TZM'  );
      EXCEPTION
         WHEN OTHERS THEN
            NULL;
      END;

      BEGIN
         RETURN TO_TIMESTAMP_TZ( l_value, 'YYYY-MM-DD"T"HH24:MI:SSTZH:TZM' );
      EXCEPTION
         WHEN OTHERS THEN
            NULL;
      END;

      BEGIN
         RETURN TO_TIMESTAMP_TZ( l_value, 'YYYY-MM-DD HH24:MI:SS.FFTZH:TZM' );
      EXCEPTION
         WHEN OTHERS THEN
            NULL;
      END;

      BEGIN
         RETURN FROM_TZ( TO_TIMESTAMP(l_value, 'YYYY-MM-DD"T"HH24:MI:SS.FF'), SESSIONTIMEZONE );
      EXCEPTION
         WHEN OTHERS THEN
            RETURN FROM_TZ( TO_TIMESTAMP(l_value, 'YYYY-MM-DD"T"HH24:MI:SS'), SESSIONTIMEZONE );
      END;

   END parse_Timestamp_Tz;


   /* */
   FUNCTION hex_Digit (
      p_value IN PLS_INTEGER
   )
      RETURN VARCHAR2
   IS
   BEGIN
      RETURN SUBSTR('0123456789ABCDEF', p_value + 1, 1);
   END hex_Digit;


   /* */
   FUNCTION json_Escape (
      p_value IN VARCHAR2
   )
      RETURN VARCHAR2
   IS
      l_result VARCHAR2(32767);
      l_char   VARCHAR2(1);
      l_code   PLS_INTEGER;
   BEGIN
      IF p_value IS NULL THEN
         RETURN NULL;
      END IF;

      FOR i IN 1 .. LENGTH(p_value) LOOP
         l_char := SUBSTR(p_value, i, 1);
         l_code := ASCII(l_char);

         CASE l_char
            WHEN '"'  THEN l_result := l_result || '\"';
            WHEN '\'  THEN l_result := l_result || '\\';
            WHEN CHR(8)  THEN l_result := l_result || '\b';
            WHEN CHR(9)  THEN l_result := l_result || '\t';
            WHEN CHR(10) THEN l_result := l_result || '\n';
            WHEN CHR(12) THEN l_result := l_result || '\f';
            WHEN CHR(13) THEN l_result := l_result || '\r';
            ELSE
               IF l_code BETWEEN 0 AND 31 THEN
                  l_result :=
                       l_result
                    || '\u00'
                    || hex_Digit(TRUNC(l_code / 16))
                    || hex_Digit(MOD(l_code, 16));
               ELSE
                  l_result := l_result || l_char;
               END IF;
         END CASE;
      END LOOP;

      RETURN l_result;
   END json_Escape;


   /* */
   FUNCTION json_String (
      p_value IN VARCHAR2
   )
      RETURN VARCHAR2
   IS
   BEGIN
      IF p_value IS NULL THEN
         RETURN 'null';
      END IF;

      RETURN '"' || json_Escape(p_value) || '"';
   END json_String;


   /* */
   FUNCTION json_Person (
      p_person IN Person_Data_t
   )
      RETURN CLOB
   IS
      l_json VARCHAR2(32767);
   BEGIN
      l_json :=
           '{'
        || '"last_name":'       || json_String(p_person.last_name)
        || ',"first_name":'     || json_String(p_person.first_name)
        || ',"middle_name":'    || json_String(p_person.middle_name)
        || ',"inn":'            || json_String(p_person.inn)
        || ',"snils":'          || json_String(p_person.snils)
        || ',"birth_date":'     || json_String(p_person.birth_date)
        || ',"doc_type_id":'
        || CASE
              WHEN p_person.doc_type_id IS NULL THEN 'null'
              ELSE TO_CHAR(p_person.doc_type_id, 'TM9')
           END
        || ',"doc_type_code":'  || json_String(p_person.doc_type_code)
        || ',"doc_ser":'        || json_String(p_person.doc_ser)
        || ',"doc_num":'        || json_String(p_person.doc_num)
        || ',"doc_issue_date":' || json_String(p_person.doc_issue_date)
        || ',"doc_issuer_code":'|| json_String(p_person.doc_issuer_code)
        || ',"doc_issuer_name":'|| json_String(p_person.doc_issuer_name)
        || '}';

      RETURN TO_CLOB(l_json);
   END json_Person;


   /* */
   PROCEDURE read_Person (
      p_person_json IN  VARCHAR2,
      p_person      OUT Person_Data_t
   )
   IS
   BEGIN
      SELECT CASE
                WHEN JSON_EXISTS(p_person_json, '$.lastName' ERROR ON ERROR)
                THEN JSON_VALUE(p_person_json, '$.lastName'
                        RETURNING VARCHAR2(50) ERROR ON ERROR)
             END,
             CASE
                WHEN JSON_EXISTS(p_person_json, '$.firstName' ERROR ON ERROR)
                THEN JSON_VALUE(p_person_json, '$.firstName'
                        RETURNING VARCHAR2(50) ERROR ON ERROR)
             END,
             CASE
                WHEN JSON_EXISTS(p_person_json, '$.middleName' ERROR ON ERROR)
                THEN JSON_VALUE(p_person_json, '$.middleName'
                        RETURNING VARCHAR2(50) ERROR ON ERROR)
             END,
             CASE
                WHEN JSON_EXISTS(p_person_json, '$.inn' ERROR ON ERROR)
                THEN JSON_VALUE(p_person_json, '$.inn'
                        RETURNING VARCHAR2(13) ERROR ON ERROR)
             END,
             CASE
                WHEN JSON_EXISTS(p_person_json, '$.snils' ERROR ON ERROR)
                THEN JSON_VALUE(p_person_json, '$.snils'
                        RETURNING VARCHAR2(20) ERROR ON ERROR)
             END,
             CASE
                WHEN JSON_EXISTS(p_person_json, '$.birthday' ERROR ON ERROR)
                THEN JSON_VALUE(p_person_json, '$.birthday'
                        RETURNING VARCHAR2(20) ERROR ON ERROR)
             END,
             CASE
                WHEN JSON_EXISTS(p_person_json, '$.personalDoc.documentType.code' ERROR ON ERROR)
                THEN JSON_VALUE(p_person_json, '$.personalDoc.documentType.code'
                        RETURNING VARCHAR2(20) ERROR ON ERROR)
             END,
             CASE
                WHEN JSON_EXISTS(p_person_json, '$.personalDoc.documentSeries' ERROR ON ERROR)
                THEN JSON_VALUE(p_person_json, '$.personalDoc.documentSeries'
                        RETURNING VARCHAR2(10) ERROR ON ERROR)
             END,
             CASE
                WHEN JSON_EXISTS(p_person_json, '$.personalDoc.documentNumber' ERROR ON ERROR)
                THEN JSON_VALUE(p_person_json, '$.personalDoc.documentNumber'
                        RETURNING VARCHAR2(20) ERROR ON ERROR)
             END,
             CASE
                WHEN JSON_EXISTS(p_person_json, '$.personalDoc.documentIssueDate' ERROR ON ERROR)
                THEN JSON_VALUE(p_person_json, '$.personalDoc.documentIssueDate'
                        RETURNING VARCHAR2(20) ERROR ON ERROR)
             END,
             CASE
                WHEN JSON_EXISTS(p_person_json, '$.personalDoc.documentIssuer.code' ERROR ON ERROR)
                THEN JSON_VALUE(p_person_json, '$.personalDoc.documentIssuer.code'
                        RETURNING VARCHAR2(20) ERROR ON ERROR)
             END,
             CASE
                WHEN JSON_EXISTS(p_person_json, '$.personalDoc.documentIssuer.name' ERROR ON ERROR)
                THEN JSON_VALUE(p_person_json, '$.personalDoc.documentIssuer.name'
                        RETURNING VARCHAR2(500) ERROR ON ERROR)
             END
        INTO p_person.last_name,
             p_person.first_name,
             p_person.middle_name,
             p_person.inn,
             p_person.snils,
             p_person.birth_date,
             p_person.doc_type_code,
             p_person.doc_ser,
             p_person.doc_num,
             p_person.doc_issue_date,
             p_person.doc_issuer_code,
             p_person.doc_issuer_name
        FROM dual;

      p_person.last_name       := null_If_Empty(p_person.last_name);
      p_person.first_name      := null_If_Empty(p_person.first_name);
      p_person.middle_name     := null_If_Empty(p_person.middle_name);
      p_person.inn             := null_If_Empty(p_person.inn);
      p_person.snils           := null_If_Empty(p_person.snils);
      p_person.birth_date      := null_If_Empty(p_person.birth_date);
      p_person.doc_type_id     := NULL;
      p_person.doc_type_code   := null_If_Empty(p_person.doc_type_code);
      p_person.doc_ser         := null_If_Empty(p_person.doc_ser);
      p_person.doc_num         := null_If_Empty(p_person.doc_num);
      p_person.doc_issue_date  := null_If_Empty(p_person.doc_issue_date);
      p_person.doc_issuer_code := null_If_Empty(p_person.doc_issuer_code);
      p_person.doc_issuer_name := null_If_Empty(p_person.doc_issuer_name);

      IF p_person.doc_type_code IS NOT NULL THEN

         SELECT MIN(PUD.IPUDID)
           INTO p_person.doc_type_id
           FROM PUD
          WHERE PUD.CPUDCODE9 = p_person.doc_type_code AND PUD.IPUDUSE = 0;

      END IF;

   END read_Person;


   /* */
   PROCEDURE save_Address (
      p_req_id      IN MI_REQ.REQ_ID%TYPE,
      p_itm_id      IN MI_0202.ITM_ID%TYPE,
      p_person_id   IN MI_PERSON.PERSON_ID%TYPE,
      p_addr_json   IN VARCHAR2,
      p_itype       IN MI_P2A.ITYPE%TYPE
   )
   IS
      l_addr_id      MI_ADDR.ADDR_ID%TYPE;

      l_postcode     MI_ADDR.CPOSTCODE%TYPE;
      l_region_code  MI_ADDR.CREGION_CODE%TYPE;
      l_region_type  MI_ADDR.CREGION_TYPE%TYPE;
      l_region_name  MI_ADDR.CREGION_NAME%TYPE;
      l_area_type    MI_ADDR.CAREA_TYPE%TYPE;
      l_area_name    MI_ADDR.CAREA_NAME%TYPE;
      l_city_type    MI_ADDR.CCITY_TYPE%TYPE;
      l_city_name    MI_ADDR.CCITY_NAME%TYPE;
      l_place_type   MI_ADDR.CPLACE_TYPE%TYPE;
      l_place_name   MI_ADDR.CPLACE_NAME%TYPE;
      l_street_type  MI_ADDR.CSTREET_TYPE%TYPE;
      l_street_name  MI_ADDR.CSTREET_NAME%TYPE;
      l_house        MI_ADDR.CHOUSE%TYPE;
      l_build        MI_ADDR.CBUILD%TYPE;
      l_apart        MI_ADDR.CAPART%TYPE;
      l_fias_code    MI_ADDR.CFIAS_CODE%TYPE;
      l_strct        MI_ADDR.CSTRCT%TYPE;
      l_full_address MI_ADDR.CUNSTRCT_ADDR%TYPE;

      l_dbeg_reg     MI_P2A.DBEG_REG%TYPE;
      l_dend_reg     MI_P2A.DEND_REG%TYPE;
      l_dbeg_reg_text VARCHAR2(20);
      l_dend_reg_text VARCHAR2(20);
   BEGIN

      IF p_addr_json IS NULL THEN
         RETURN;
      END IF;

      SELECT CASE
                WHEN JSON_EXISTS(p_addr_json, '$.postalCode' ERROR ON ERROR)
                THEN JSON_VALUE(p_addr_json, '$.postalCode'
                        RETURNING VARCHAR2(6) ERROR ON ERROR)
             END,
             CASE
                WHEN JSON_EXISTS(p_addr_json, '$.region.code' ERROR ON ERROR)
                THEN JSON_VALUE(p_addr_json, '$.region.code'
                        RETURNING VARCHAR2(2) ERROR ON ERROR)
             END,
             CASE
                WHEN JSON_EXISTS(p_addr_json, '$.region.type' ERROR ON ERROR)
                THEN JSON_VALUE(p_addr_json, '$.region.type'
                        RETURNING VARCHAR2(30) ERROR ON ERROR)
             END,
             CASE
                WHEN JSON_EXISTS(p_addr_json, '$.region.value' ERROR ON ERROR)
                THEN JSON_VALUE(p_addr_json, '$.region.value'
                        RETURNING VARCHAR2(50) ERROR ON ERROR)
             END,
             CASE
                WHEN JSON_EXISTS(p_addr_json, '$.area.type' ERROR ON ERROR)
                THEN JSON_VALUE(p_addr_json, '$.area.type'
                        RETURNING VARCHAR2(30) ERROR ON ERROR)
             END,
             CASE
                WHEN JSON_EXISTS(p_addr_json, '$.area.value' ERROR ON ERROR)
                THEN JSON_VALUE(p_addr_json, '$.area.value'
                        RETURNING VARCHAR2(100) ERROR ON ERROR)
             END,
             CASE
                WHEN JSON_EXISTS(p_addr_json, '$.city.type' ERROR ON ERROR)
                THEN JSON_VALUE(p_addr_json, '$.city.type'
                        RETURNING VARCHAR2(30) ERROR ON ERROR)
             END,
             CASE
                WHEN JSON_EXISTS(p_addr_json, '$.city.value' ERROR ON ERROR)
                THEN JSON_VALUE(p_addr_json, '$.city.value'
                        RETURNING VARCHAR2(50) ERROR ON ERROR)
             END,
             CASE
                WHEN JSON_EXISTS(p_addr_json, '$.place.type' ERROR ON ERROR)
                THEN JSON_VALUE(p_addr_json, '$.place.type'
                        RETURNING VARCHAR2(30) ERROR ON ERROR)
             END,
             CASE
                WHEN JSON_EXISTS(p_addr_json, '$.place.value' ERROR ON ERROR)
                THEN JSON_VALUE(p_addr_json, '$.place.value'
                        RETURNING VARCHAR2(250) ERROR ON ERROR)
             END,
             CASE
                WHEN JSON_EXISTS(p_addr_json, '$.street.type' ERROR ON ERROR)
                THEN JSON_VALUE(p_addr_json, '$.street.type'
                        RETURNING VARCHAR2(30) ERROR ON ERROR)
             END,
             CASE
                WHEN JSON_EXISTS(p_addr_json, '$.street.value' ERROR ON ERROR)
                THEN JSON_VALUE(p_addr_json, '$.street.value'
                        RETURNING VARCHAR2(200) ERROR ON ERROR)
             END,
             CASE
                WHEN JSON_EXISTS(p_addr_json, '$.house' ERROR ON ERROR)
                THEN JSON_VALUE(p_addr_json, '$.house'
                        RETURNING VARCHAR2(100) ERROR ON ERROR)
             END,
             CASE
                WHEN JSON_EXISTS(p_addr_json, '$.building1' ERROR ON ERROR)
                THEN JSON_VALUE(p_addr_json, '$.building1'
                        RETURNING VARCHAR2(100) ERROR ON ERROR)
             END,
             CASE
                WHEN JSON_EXISTS(p_addr_json, '$.apartment' ERROR ON ERROR)
                THEN JSON_VALUE(p_addr_json, '$.apartment'
                        RETURNING VARCHAR2(100) ERROR ON ERROR)
             END,
             CASE
                WHEN JSON_EXISTS(p_addr_json, '$.fiasCode' ERROR ON ERROR)
                THEN JSON_VALUE(p_addr_json, '$.fiasCode'
                        RETURNING VARCHAR2(36) ERROR ON ERROR)
             END,
             CASE
                WHEN JSON_EXISTS(p_addr_json, '$.building2' ERROR ON ERROR)
                THEN JSON_VALUE(p_addr_json, '$.building2'
                        RETURNING VARCHAR2(100) ERROR ON ERROR)
             END,
             CASE
                WHEN JSON_EXISTS(p_addr_json, '$.fullAddress' ERROR ON ERROR)
                THEN JSON_VALUE(p_addr_json, '$.fullAddress'
                        RETURNING VARCHAR2(250) ERROR ON ERROR)
             END,
             CASE
                WHEN JSON_EXISTS(p_addr_json, '$.startDateRegistration' ERROR ON ERROR)
                THEN JSON_VALUE(p_addr_json, '$.startDateRegistration'
                        RETURNING VARCHAR2(20) ERROR ON ERROR)
             END,
             CASE
                WHEN JSON_EXISTS(p_addr_json, '$.endDateRegistration' ERROR ON ERROR)
                THEN JSON_VALUE(p_addr_json, '$.endDateRegistration'
                        RETURNING VARCHAR2(20) ERROR ON ERROR)
             END
        INTO l_postcode,
             l_region_code,
             l_region_type,
             l_region_name,
             l_area_type,
             l_area_name,
             l_city_type,
             l_city_name,
             l_place_type,
             l_place_name,
             l_street_type,
             l_street_name,
             l_house,
             l_build,
             l_apart,
             l_fias_code,
             l_strct,
             l_full_address,
             l_dbeg_reg_text,
             l_dend_reg_text
        FROM dual;

      l_postcode     := null_If_Empty(l_postcode);
      l_region_code  := null_If_Empty(l_region_code);
      l_region_type  := null_If_Empty(l_region_type);
      l_region_name  := null_If_Empty(l_region_name);
      l_area_type    := null_If_Empty(l_area_type);
      l_area_name    := null_If_Empty(l_area_name);
      l_city_type    := null_If_Empty(l_city_type);
      l_city_name    := null_If_Empty(l_city_name);
      l_place_type   := null_If_Empty(l_place_type);
      l_place_name   := null_If_Empty(l_place_name);
      l_street_type  := null_If_Empty(l_street_type);
      l_street_name  := null_If_Empty(l_street_name);
      l_house        := null_If_Empty(l_house);
      l_build        := null_If_Empty(l_build);
      l_apart        := null_If_Empty(l_apart);
      l_fias_code    := null_If_Empty(l_fias_code);
      l_strct        := null_If_Empty(l_strct);
      l_full_address := null_If_Empty(l_full_address);
      l_dbeg_reg     := parse_Date(null_If_Empty(l_dbeg_reg_text));
      l_dend_reg     := parse_Date(null_If_Empty(l_dend_reg_text));

      IF l_full_address IS NULL AND l_postcode IS NULL AND l_region_name IS NULL AND l_city_name IS NULL AND l_street_name IS NULL
      THEN
         RETURN;
      END IF;

      INSERT INTO MI_ADDR (
         REQ_ID,
         ITM_ID,
         CPOSTCODE,
         CREGION_CODE,
         CREGION_TYPE,
         CREGION_NAME,
         CAREA_TYPE,
         CAREA_NAME,
         CCITY_TYPE,
         CCITY_NAME,
         CPLACE_TYPE,
         CPLACE_NAME,
         CSTREET_TYPE,
         CSTREET_NAME,
         CHOUSE,
         CBUILD,
         CAPART,
         CFIAS_CODE,
         CSTRCT,
         CUNSTRCT_ADDR
      )
      VALUES (
         p_req_id,
         p_itm_id,
         l_postcode,
         l_region_code,
         l_region_type,
         l_region_name,
         l_area_type,
         l_area_name,
         l_city_type,
         l_city_name,
         l_place_type,
         l_place_name,
         l_street_type,
         l_street_name,
         l_house,
         l_build,
         l_apart,
         l_fias_code,
         l_strct,
         l_full_address
      )
      RETURNING ADDR_ID
           INTO l_addr_id;

      INSERT INTO MI_P2A (
         PERSON_ID,
         ADDR_ID,
         ITYPE,
         DBEG_REG,
         DEND_REG
      )
      VALUES (
         p_person_id,
         l_addr_id,
         p_itype,
         l_dbeg_reg,
         l_dend_reg
      );

      g_log.variable_Value (
         p_variable_name => 'addr_id',
         p_value_text    => TO_CHAR(l_addr_id) || ' (itype=' || TO_CHAR(p_itype) || ')'
      );

   END save_Address;


   /* */
   FUNCTION create_Item_Impl (
      p_req_id        IN MI_REQ.REQ_ID%TYPE,
      p_payload_text  IN CLOB
   )
      RETURN MI_ResultCtx.exec_Result_t
   IS
      l_person_json       VARCHAR2(4000);
      l_foreign_person    VARCHAR2(4000);
      l_person            Person_Data_t;
      l_person_api_json   CLOB;
      l_person_result     MI_ResultCtx.exec_Result_t;
      l_person_id         MI_PERSON.PERSON_ID%TYPE;

      l_item_id           MI_0202.ITM_ID%TYPE;
      l_kind              MI_0202.KIND%TYPE;
      l_agreement         MI_0202.AGREEMENT_TYPE%TYPE;
      l_order_id          MI_0202.ORDER_ID%TYPE;
      l_order_timestamp   TIMESTAMP WITH TIME ZONE;
      l_order_time_text   VARCHAR2(100);
      l_subservice_code   MI_0202.SUBSERVICE_CODE%TYPE;
      l_subservice_title  MI_0202.SUBSERVICE_TITLE%TYPE;

      l_any_data          VARCHAR2(4000);
      l_variant_data      VARCHAR2(4000);
      l_subservice_data   CLOB;
      l_documents         CLOB;

      l_address           VARCHAR2(4000);
      l_temp_address      VARCHAR2(4000);
      l_fact_address      VARCHAR2(4000);

      l_result            MI_ResultCtx.exec_Result_t;
      l_savepoint_name    DCL.T_Name;
      l_sqlcode           PLS_INTEGER;
      l_sqlerrm           VARCHAR2(2000);

      l_log               MI_Logger_T := g_log;
   BEGIN

      l_log.context (
         p_inf_id => cInf_Id,
         p_req_id => p_req_id
      );

      IF p_req_id IS NULL THEN

         RETURN failure_Result (
            p_code => 'MI_0202_INVALID_REQ_ID',
            p_info => 'p_req_id must not be NULL'
         );

      END IF;

      IF NOT is_Json_Object(p_payload_text) THEN

         RETURN
            failure_Result (
               p_code => 'MI_0202_INVALID_PAYLOAD',
               p_info => 'p_payload_text must be a strict JSON object'
            );

      END IF;

      SELECT CASE
                WHEN JSON_EXISTS(p_payload_text, '$.kind' ERROR ON ERROR)
                THEN JSON_VALUE(p_payload_text, '$.kind'
                        RETURNING VARCHAR2(50) ERROR ON ERROR)
             END,
             CASE
                WHEN JSON_EXISTS(p_payload_text, '$.orderId' ERROR ON ERROR)
                THEN JSON_VALUE(p_payload_text, '$.orderId'
                        RETURNING VARCHAR2(100) ERROR ON ERROR)
             END,
             CASE
                WHEN JSON_EXISTS(p_payload_text, '$.orderTimestamp' ERROR ON ERROR)
                THEN JSON_VALUE(p_payload_text, '$.orderTimestamp'
                        RETURNING VARCHAR2(100) ERROR ON ERROR)
             END,
             CASE
                WHEN JSON_EXISTS(p_payload_text, '$.subservice.code' ERROR ON ERROR)
                THEN JSON_VALUE(p_payload_text, '$.subservice.code'
                        RETURNING VARCHAR2(100) ERROR ON ERROR)
             END,
             CASE
                WHEN JSON_EXISTS(p_payload_text, '$.subservice.title' ERROR ON ERROR)
                THEN JSON_VALUE(p_payload_text, '$.subservice.title'
                        RETURNING VARCHAR2(500) ERROR ON ERROR)
             END,
             CASE
                WHEN JSON_EXISTS(p_payload_text, '$.subservice.anyData.Product_Type.What_kind_agreement' ERROR ON ERROR)
                THEN JSON_VALUE(p_payload_text, '$.subservice.anyData.Product_Type.What_kind_agreement'
                        RETURNING VARCHAR2(50) ERROR ON ERROR)
             END,
             CASE
                WHEN NOT JSON_EXISTS(p_payload_text, '$.subjects[0].person' ERROR ON ERROR)
                THEN NULL
                WHEN JSON_QUERY(p_payload_text, '$.subjects[0].person'
                        RETURNING VARCHAR2(16) WITH ARRAY WRAPPER NULL ON ERROR) = '[null]'
                THEN NULL
                ELSE JSON_QUERY(p_payload_text, '$.subjects[0].person'
                        RETURNING VARCHAR2(4000) ERROR ON ERROR)
             END,
             CASE
                WHEN NOT JSON_EXISTS(p_payload_text, '$.subjects[0].foreignPerson' ERROR ON ERROR)
                THEN NULL
                WHEN JSON_QUERY(p_payload_text, '$.subjects[0].foreignPerson'
                        RETURNING VARCHAR2(16) WITH ARRAY WRAPPER NULL ON ERROR) = '[null]'
                THEN NULL
                ELSE JSON_QUERY(p_payload_text, '$.subjects[0].foreignPerson'
                        RETURNING VARCHAR2(4000) ERROR ON ERROR)
             END,
             CASE
                WHEN NOT JSON_EXISTS(p_payload_text, '$.subservice.anyData' ERROR ON ERROR)
                THEN NULL
                WHEN JSON_QUERY(p_payload_text, '$.subservice.anyData'
                        RETURNING VARCHAR2(16) WITH ARRAY WRAPPER NULL ON ERROR) = '[null]'
                THEN NULL
                ELSE JSON_QUERY(p_payload_text, '$.subservice.anyData'
                        RETURNING VARCHAR2(4000) ERROR ON ERROR)
             END,
             CASE
                WHEN NOT JSON_EXISTS(p_payload_text, '$.subservice.variantData' ERROR ON ERROR)
                THEN NULL
                WHEN JSON_QUERY(p_payload_text, '$.subservice.variantData'
                        RETURNING VARCHAR2(16) WITH ARRAY WRAPPER NULL ON ERROR) = '[null]'
                THEN NULL
                ELSE JSON_QUERY(p_payload_text, '$.subservice.variantData'
                        RETURNING VARCHAR2(4000) ERROR ON ERROR)
             END,
             CASE
                WHEN NOT JSON_EXISTS(p_payload_text, '$.documents' ERROR ON ERROR)
                THEN NULL
                WHEN JSON_QUERY(p_payload_text, '$.documents'
                        RETURNING VARCHAR2(16) WITH ARRAY WRAPPER NULL ON ERROR) = '[null]'
                THEN NULL
                ELSE JSON_QUERY(p_payload_text, '$.documents'
                        RETURNING VARCHAR2(4000) ERROR ON ERROR)
             END
        INTO l_kind,
             l_order_id,
             l_order_time_text,
             l_subservice_code,
             l_subservice_title,
             l_agreement,
             l_person_json,
             l_foreign_person,
             l_any_data,
             l_variant_data,
             l_documents
        FROM dual;

      l_kind             := null_If_Empty(l_kind);
      l_order_time_text  := null_If_Empty(l_order_time_text);
      l_subservice_code  := null_If_Empty(l_subservice_code);
      l_subservice_title := null_If_Empty(l_subservice_title);
      l_agreement        := null_If_Empty(l_agreement);

      IF l_person_json IS NULL THEN
         l_person_json := l_foreign_person;
      END IF;

      IF l_kind IS NULL THEN
         RETURN
            failure_Result(
               p_code => 'MI_0202_KIND_REQUIRED',
               p_info => 'kind is null or empty in payload'
            );
      END IF;

      IF l_person_json IS NULL THEN
         RETURN
            failure_Result(
               p_code => 'MI_0202_PERSON_REQUIRED',
               p_info => 'person or foreignPerson not found in payload'
            );
      END IF;

      l_order_timestamp := parse_Timestamp_Tz(l_order_time_text);

      read_Person (
         p_person_json => l_person_json,
         p_person      => l_person
      );

      l_person_api_json := json_Person(l_person);

      IF l_any_data IS NOT NULL OR l_variant_data IS NOT NULL THEN

         l_subservice_data := TO_CLOB('{');

         IF l_any_data IS NOT NULL THEN
            l_subservice_data := l_subservice_data || '"anyData":' || l_any_data;
         END IF;

         IF l_variant_data IS NOT NULL THEN

            IF l_any_data IS NOT NULL THEN
               l_subservice_data := l_subservice_data || ',';
            END IF;

            l_subservice_data := l_subservice_data || '"variantData":' || l_variant_data;

         END IF;

         l_subservice_data := l_subservice_data || '}';

      END IF;

      SELECT CASE
                WHEN NOT JSON_EXISTS(l_person_json, '$.address' ERROR ON ERROR)
                THEN NULL
                WHEN JSON_QUERY(l_person_json, '$.address'
                        RETURNING VARCHAR2(16) WITH ARRAY WRAPPER NULL ON ERROR) = '[null]'
                THEN NULL
                ELSE JSON_QUERY(l_person_json, '$.address'
                        RETURNING VARCHAR2(4000) ERROR ON ERROR)
             END,
             CASE
                WHEN NOT JSON_EXISTS(l_person_json, '$.tempRegistrationAddress' ERROR ON ERROR)
                THEN NULL
                WHEN JSON_QUERY(l_person_json, '$.tempRegistrationAddress'
                        RETURNING VARCHAR2(16) WITH ARRAY WRAPPER NULL ON ERROR) = '[null]'
                THEN NULL
                ELSE JSON_QUERY(l_person_json, '$.tempRegistrationAddress'
                        RETURNING VARCHAR2(4000) ERROR ON ERROR)
             END,
             CASE
                WHEN NOT JSON_EXISTS(l_person_json, '$.factAddress' ERROR ON ERROR)
                THEN NULL
                WHEN JSON_QUERY(l_person_json, '$.factAddress'
                        RETURNING VARCHAR2(16) WITH ARRAY WRAPPER NULL ON ERROR) = '[null]'
                THEN NULL
                ELSE JSON_QUERY(l_person_json, '$.factAddress'
                        RETURNING VARCHAR2(4000) ERROR ON ERROR)
             END
        INTO l_address,
             l_temp_address,
             l_fact_address
        FROM dual;

      MI_Transaction.create_Savepoint( l_savepoint_Name );

      l_person_result :=
         MI_Person_Api.get_Or_Create (
            p_inf_id      => cInf_Id,
            p_person_json => l_person_api_json
         );

      IF MI_ResultCtx.is_Failed(l_person_result) THEN

         MI_Transaction.rollback_Savepoint(
            p_name => l_savepoint_name,
            p_log  => l_log
         );

         RETURN
         failure_From_Cause(
               p_code  => 'MI_0202_PERSON_FAILED',
               p_info  => 'Не удалось создать или найти person для MI_0202',
               p_cause => l_person_result
            );
      END IF;

      l_person_id :=
         MI_ResultCtx.result_Number(
            p_result => l_person_result,
            p_name   => 'person_id'
         );

      IF l_person_id IS NULL THEN
         l_result :=
            failure_From_Cause(
               p_code  => 'MI_0202_PERSON_ID_MISSING',
               p_info  => 'MI_Person_Api did not return person_id',
               p_cause => l_person_result
            );

         MI_Transaction.rollback_Savepoint(
            p_name => l_savepoint_name,
            p_log  => l_log
         );

         RETURN l_result;
      END IF;

      INSERT INTO MI_0202 (
         EXTERNAL_UUID,
         REQ_ID,
         PERSON_ID,
         KIND,
         ORDER_ID,
         ORDER_TIMESTAMP,
         SUBSERVICE_CODE,
         SUBSERVICE_TITLE,
         SUBSERVICE_DATA,
         AGREEMENT_TYPE,
         DOCUMENTS,
         PAYLOAD
      )
      VALUES (
         MI_Utils.uuid_V7,
         p_req_id,
         l_person_id,
         l_kind,
         l_order_id,
         l_order_timestamp,
         l_subservice_code,
         l_subservice_title,
         l_subservice_data,
         l_agreement,
         l_documents,
         p_payload_text
      )
      RETURNING ITM_ID
           INTO l_item_id;

      save_Address(p_req_id, l_item_id, l_person_id, l_address,      1);
      save_Address(p_req_id, l_item_id, l_person_id, l_temp_address, 2);
      save_Address(p_req_id, l_item_id, l_person_id, l_fact_address, 3);

      l_log.context(
         p_inf_id    => cInf_Id,
         p_req_id    => p_req_id,
         p_itm_id    => l_item_id,
         p_person_id => l_person_id
      );

      l_log.info(
         p_message_text => 'MI_0202 item created',
         p_action_code  => 'create'
      );

      RETURN
         success_Result(
            p_code   => 'MI_0202_ITEM_CREATED',
            p_info   => 'MI_0202 item created',
            p_req_id => p_req_id,
            p_itm_id => l_item_id
         );

   EXCEPTION
      WHEN MI_Transaction.savepoint_Failed_Exc THEN
         MI_Transaction.rollback_Savepoint(l_savepoint_name, l_log);
         RAISE;

      WHEN OTHERS THEN

         l_sqlcode := SQLCODE;
         l_sqlerrm := SQLERRM;

         MI_Transaction.rollback_Savepoint(l_savepoint_name, l_log);

         l_log.error (
            p_message_text => 'create_Item failed',
            p_action_code  => 'create',
            p_details_text => TO_CLOB(l_sqlerrm)
                              || CASE WHEN l_sqlcode IN (-40480, -40462) THEN
                                    TO_CLOB(CHR(10) || 'PAYLOAD_JSON:' || CHR(10))
                                    || p_payload_text
                                 END
         );

         l_result :=
            MI_ResultCtx.from_Exception (
               p_sqlcode => l_sqlcode,
               p_sqlerrm => l_sqlerrm,
               p_code    => 'MI_0202_ITEM_CREATE_FAILED',
               p_info    => 'Не удалось создать MI_0202 item'
            );

         MI_ResultCtx.put_Number(l_result, 'ret_code', RET_FAIL);

         RETURN l_result;

   END create_Item_Impl;


   /* */
   PROCEDURE create_Item (
      p_req_id        IN  MI_REQ.REQ_ID%TYPE,
      p_payload_text  IN  CLOB,

      p_itm_id        OUT MI_0202.ITM_ID%TYPE,
      p_ret_code      OUT NUMBER,
      p_ret_info      OUT VARCHAR2
   )
   IS
      l_result MI_ResultCtx.exec_Result_t;
   BEGIN

      p_itm_id   := NULL;
      p_ret_code := RET_FAIL;
      p_ret_info := NULL;

      l_result :=
         create_Item_Impl (
            p_req_id       => p_req_id,
            p_payload_text => p_payload_text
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

   END create_Item;


   /* */
   FUNCTION call_Fps_Check (
      p_itm_id IN MI_0202.ITM_ID%TYPE
   )
      RETURN VARCHAR2
   IS
      l_parameters AC.T_TabParameter := AC.T_TabParameter(TO_CHAR(p_itm_id));
   BEGIN

      RETURN
         AC.Get_Value2(
            cDefint  => cFps_Check,
            tabParam => l_parameters
         );

   END call_Fps_Check;


   /*
      Парсинг списка КИГ из ФПЗ (формат: '3/194, 3/192' или '3.194; 3.192')
      p_target = 'CUS' -> заполняет ACCOUNT2.set_gcs_table перед ins_cus
      p_target = 'ACC' -> проставляет на счёт через ACCOUNT2.ins_acc_catnum
   */
   FUNCTION apply_Kig_String (
      p_kig_str  IN VARCHAR2,
      p_target   IN VARCHAR2,
      p_acc      IN VARCHAR2 DEFAULT NULL,
      p_cur      IN VARCHAR2 DEFAULT NULL
   )
      RETURN VARCHAR2
   IS
      l_str     VARCHAR2(4000);
      l_item    VARCHAR2(100);
      l_cat     NUMBER;
      l_grp     NUMBER;
      l_sep_pos PLS_INTEGER;
      l_err     VARCHAR2(1000);
   BEGIN
      IF p_kig_str IS NULL OR TRIM(p_kig_str) IS NULL THEN
         RETURN NULL;
      END IF;

      -- Приводим разделители элементов к запятой
      l_str := REPLACE(REPLACE(TRIM(p_kig_str), ';', ','), ' ', '');

      FOR rec IN (
         SELECT REGEXP_SUBSTR(l_str, '[^,]+', 1, LEVEL) AS token
           FROM dual
        CONNECT BY REGEXP_SUBSTR(l_str, '[^,]+', 1, LEVEL) IS NOT NULL
      ) LOOP
         l_item := TRIM(rec.token);
         IF l_item IS NOT NULL THEN
            l_sep_pos := INSTR(l_item, '/');
            IF l_sep_pos = 0 THEN
               l_sep_pos := INSTR(l_item, '.');
            END IF;

            IF l_sep_pos > 1 THEN
               l_cat := TO_NUMBER(SUBSTR(l_item, 1, l_sep_pos - 1));
               l_grp := TO_NUMBER(SUBSTR(l_item, l_sep_pos + 1));

               IF p_target = 'CUS' THEN
                  ACCOUNT2.set_gcs_table(pCat => l_cat, pNum => l_grp);
               ELSIF p_target = 'ACC' THEN
                  l_err := ACCOUNT2.ins_acc_catnum(
                     pAcc => p_acc,
                     pCur => p_cur,
                     pCat => l_cat,
                     pGrp => l_grp
                  );
                  IF l_err IS NOT NULL THEN
                     RETURN 'Ошибка простановки КИГ ' || l_cat || '/' || l_grp || ': ' || l_err;
                  END IF;
               END IF;
            END IF;
         END IF;
      END LOOP;

      RETURN NULL;
   EXCEPTION
      WHEN OTHERS THEN
         RETURN 'Ошибка разбора списка КИГ [' || p_kig_str || ']: ' || SQLERRM;
   END apply_Kig_String;


   /*
      Простановка дополнительного атрибута клиента 829 = '1'
      при открытии социального счёта или социального вклада.
   */
   FUNCTION set_Client_Social_Attr (
      p_icusnum IN CUS.ICUSNUM%TYPE,
      p_log     IN OUT NOCOPY MI_Logger_T
   )
      RETURN MI_ResultCtx.exec_Result_t
   IS
      c_Attr_Social CONSTANT NUMBER := 829;
      l_ret         NUMBER;
   BEGIN
      l_ret := PCusAttr.set_cli_add_attr(
         pCLI      => p_icusnum,
         pATR      => c_Attr_Social,
         pVALUE    => '1',
         PDATE     => SYSDATE,
         pValidate => 1
      );

      IF NVL(l_ret, -1) < 0 THEN
         RETURN log_And_Fail(
            p_log         => p_log,
            p_code        => 'MI_0202_CLIENT_ATTR_829_FAILED',
            p_info        => 'Ошибка установки доп. атрибута клиента 829=1 (код возврата ' || NVL(TO_CHAR(l_ret), 'NULL') || ')',
            p_action_code => 'client_attr_829',
            p_icusnum     => p_icusnum
         );
      END IF;

      p_log.info(
         p_message_text => 'На клиента ' || p_icusnum || ' установлен доп. атрибут 829 = 1',
         p_action_code  => 'client_attr_829'
      );

      RETURN success_Result('MI_0202_ATTR_829_OK', 'OK');
   EXCEPTION
      WHEN OTHERS THEN
         RETURN log_And_Fail(
            p_log         => p_log,
            p_code        => 'MI_0202_CLIENT_ATTR_829_ERROR',
            p_info        => 'Исключение при установке доп. атрибута 829: ' || SQLERRM,
            p_action_code => 'client_attr_829',
            p_icusnum     => p_icusnum,
            p_details     => TO_CLOB(DBMS_UTILITY.FORMAT_ERROR_BACKTRACE)
         );
   END set_Client_Social_Attr;


   /*
      Поиск клиента в АБС (через ФПЗ MIEDO.202.CLIENT.CHECK или по умолчанию по ИНН и ФИО)
      и заведение нового клиента через ACCOUNT2.ins_cus при его отсутствии.
   */
   FUNCTION resolve_Or_Create_Customer (
      p_itm_id      IN  MI_0202.ITM_ID%TYPE,
      p_person      IN  MI_PERSON%ROWTYPE,
      p_links       IN  P2A_Row_List_t,
      p_addresses   IN  Address_Row_List_t,
      p_agreement_type IN MI_0202.AGREEMENT_TYPE%TYPE,
      p_icusnum     OUT CUS.ICUSNUM%TYPE,
      p_log         IN OUT NOCOPY MI_Logger_T
   )
      RETURN MI_ResultCtx.exec_Result_t
   IS
      l_fps_res      VARCHAR2(4000);
      l_full_fio     VARCHAR2(500);
      l_cus_rec      ACCOUNT2.CUS_TYPE;
      l_err          VARCHAR2(4000);
      l_new_cusnum   NUMBER;
      l_oksm_num     NUMBER;
   BEGIN
      p_icusnum := NULL;

      -- 1. Если в MI_PERSON уже проставлен icusnum (например, при повторном прогоне)
      IF p_person.ICUSNUM IS NOT NULL THEN
         p_icusnum := p_person.ICUSNUM;
         RETURN success_Result('MI_0202_CLIENT_LINKED', 'Клиент уже привязан: ' || p_icusnum);
      END IF;

      -- 2. Попытка вызова кастомной ФПЗ проверки/поиска клиента (MIEDO.202.CLIENT.CHECK)
      BEGIN
         l_fps_res := AC.Get_Value2(
            cDefint  => cFps_Client_Check,
            tabParam => AC.T_TabParameter(
               TO_CHAR(p_itm_id),
               NVL(p_person.INN, ''),
               NVL(p_person.LAST_NAME, ''),
               NVL(p_person.FIRST_NAME, ''),
               NVL(p_person.MIDDLE_NAME, ''),
               NVL(TO_CHAR(p_person.BIRTH_DATE, 'DD.MM.YYYY'), ''),
               NVL(p_person.DOC_SER, ''),
               NVL(p_person.DOC_NUM, '')
            )
         );

         l_fps_res := TRIM(l_fps_res);
         
         p_log.info(
            p_message_text => 'Ответ ФПЗ ' || cFps_Client_Check || ': [' || NVL(l_fps_res, 'NULL') || ']',
            p_action_code  => 'client_check',
            p_details_text => TO_CLOB(
               'inn=' || NVL(p_person.INN, 'NULL')
               || '; fio=' || NVL(p_person.LAST_NAME, '') || ' ' || NVL(p_person.FIRST_NAME, '') || ' ' || NVL(p_person.MIDDLE_NAME, '')
               || '; bday=' || NVL(TO_CHAR(p_person.BIRTH_DATE, 'DD.MM.YYYY'), 'NULL')
               || '; doc=' || NVL(p_person.DOC_SER, '') || ' ' || NVL(p_person.DOC_NUM, '')
            )
         );

         -- Если ФПЗ вернула явный отказ
         IF UPPER(SUBSTR(l_fps_res, 1, 3)) = 'ERR' THEN
            RETURN log_And_Fail(
               p_log         => p_log,
               p_code        => 'MI_0202_CLIENT_CHECK_REJECTED',
               p_info        => LTRIM(SUBSTR(l_fps_res, 4), ': '),
               p_action_code => 'client_check'
            );
         END IF;

         -- Если ФПЗ вернула номер найденного клиента > 0
         IF UPPER(l_fps_res) <> 'CREATE' AND l_fps_res IS NOT NULL AND TO_NUMBER(l_fps_res) > 0 THEN
            p_icusnum := TO_NUMBER(l_fps_res);
            p_log.info(
               p_message_text => 'Клиент найден через ФПЗ ' || cFps_Client_Check || ': icusnum=' || p_icusnum,
               p_action_code  => 'client_check'
            );
            RETURN success_Result('MI_0202_CLIENT_FOUND_FPS', 'Клиент найден через ФПЗ: ' || p_icusnum);
         END IF;

      EXCEPTION
         WHEN OTHERS THEN
            IF is_Fps_Missing_Err(SQLERRM) THEN
               p_log.info(
                  p_message_text => 'ФПЗ ' || cFps_Client_Check || ' не настроена ? используем поиск по умолчанию (ИНН + ФИО)',
                  p_action_code  => 'client_check'
               );
            ELSE
               RETURN log_And_Fail(
                  p_log         => p_log,
                  p_code        => 'MI_0202_CLIENT_FPS_ERROR',
                  p_info        => 'Ошибка вызова ФПЗ проверки клиента: ' || SQLERRM,
                  p_action_code => 'client_check',
                  p_details     => TO_CLOB(SQLERRM)
               );
            END IF;
      END;

      -- 3. Поиск по умолчанию (если ФПЗ не настроена или вернула 0/NULL): по ИНН и ФИО
      IF p_icusnum IS NULL AND p_person.INN IS NOT NULL AND p_person.LAST_NAME IS NOT NULL THEN
         l_full_fio := TRIM(
            p_person.LAST_NAME || ' ' || p_person.FIRST_NAME ||
            CASE WHEN p_person.MIDDLE_NAME IS NOT NULL THEN ' ' || p_person.MIDDLE_NAME ELSE '' END
         );
         
         p_log.info(
            p_message_text => 'Поиск клиента в CUS по ИНН и ФИО: inn=' || p_person.INN || ', fio=' || p_person.LAST_NAME || ' ' || p_person.FIRST_NAME,
            p_action_code  => 'client_search'
         );

         BEGIN
            SELECT MIN(c.ICUSNUM)
              INTO p_icusnum
              FROM CUS c
             WHERE c.CCUSFLAG = '1' -- Физическое лицо
               AND TRIM(NVL(c.CCUSIIN, c.CCUSNUMNAL)) = TRIM(p_person.INN)
               AND (
                     UPPER(TRIM(c.CCUSNAME)) = UPPER(l_full_fio)
                  OR (
                        UPPER(TRIM(c.CCUSLAST_NAME))  = UPPER(TRIM(p_person.LAST_NAME))
                    AND UPPER(TRIM(c.CCUSFIRST_NAME)) = UPPER(TRIM(p_person.FIRST_NAME))
                    AND UPPER(NVL(TRIM(c.CCUSMIDDLE_NAME), '*')) = UPPER(NVL(TRIM(p_person.MIDDLE_NAME), '*'))
                     )
                   );
         EXCEPTION
            WHEN OTHERS THEN
               p_icusnum := NULL;
         END;

         IF p_icusnum IS NOT NULL THEN
            p_log.info(
               p_message_text => 'Клиент найден по ИНН и ФИО: icusnum=' || p_icusnum,
               p_action_code  => 'client_search'
            );
            RETURN success_Result('MI_0202_CLIENT_FOUND_DEFAULT', 'Клиент найден по ИНН и ФИО: ' || p_icusnum);
         END IF;
      END IF;

      -- 4. Если клиент не найден в АБС ? проверяем, разрешено ли автозаведение новых клиентов
      IF NVL(UPPER(l_fps_res), '*') <> 'CREATE' THEN
         IF NOT MI_Utils.to_Bool(MI_prp.get_Wsp_Property(202, 'AUTO_CREATE_CLIENT', 'false')) THEN
            RETURN log_And_Fail(
               p_log         => p_log,
               p_code        => 'MI_0202_CLIENT_NOT_FOUND',
               p_info        => 'Клиент не найден в АБС по ИНН и ФИО (ИНН=' || NVL(p_person.INN, 'NULL') || ', ФИО=' || NVL(p_person.LAST_NAME, '') || ')',
               p_action_code => 'client_search'
            );
         END IF;
      END IF;

      l_full_fio := TRIM(
         p_person.LAST_NAME || ' ' || p_person.FIRST_NAME ||
         CASE WHEN p_person.MIDDLE_NAME IS NOT NULL THEN ' ' || p_person.MIDDLE_NAME ELSE '' END
      );

      l_cus_rec.CCUSFLAG        := '1'; -- Физическое лицо
      l_cus_rec.CCUSREZ         := CASE WHEN NVL(p_person.CTZN_COUNTRY_CODE, '643') = '643' THEN '1' ELSE '2' END;
      l_cus_rec.ICUSSTATUS      := 0;
      l_cus_rec.CCUSNAME        := l_full_fio;
      l_cus_rec.CCUSNAME_SH     := SUBSTR(l_full_fio, 1, 60);
      l_cus_rec.CCUSLAST_NAME   := p_person.LAST_NAME;
      l_cus_rec.CCUSFIRST_NAME  := p_person.FIRST_NAME;
      l_cus_rec.CCUSMIDDLE_NAME := p_person.MIDDLE_NAME;
      l_cus_rec.CCUSIIN         := p_person.INN;
      l_cus_rec.CCUSNUMNAL      := p_person.INN;
      l_cus_rec.CCUSSNILS       := p_person.SNILS;
      l_cus_rec.DCUSBIRTHDAY    := p_person.BIRTH_DATE;
      -- l_cus_rec.CCUSPLACE_BIRTH := p_person.BIRTH_PLACE;
      l_cus_rec.CCUSPHONE1      := p_person.PHONE;
      l_cus_rec.CCUSEMAIL       := p_person.EMAIL;

      -- Документ удостоверения личности
      DECLARE
         l_doc_tp_id NUMBER := p_person.DOC_TYPE_ID;
      BEGIN
         IF l_doc_tp_id IS NULL AND p_person.DOC_TYPE_CODE IS NOT NULL THEN
            SELECT MIN(IPUDID)
              INTO l_doc_tp_id
              FROM PUD
             WHERE (CPUDCODE9 = p_person.DOC_TYPE_CODE OR TO_CHAR(IPUDID) = p_person.DOC_TYPE_CODE)
               AND IPUDUSE = 0;

            IF l_doc_tp_id IS NULL AND p_person.DOC_TYPE_CODE = '21' THEN
               SELECT MIN(IPUDID)
                 INTO l_doc_tp_id
                 FROM PUD
                WHERE UPPER(CPUDDOC) LIKE '%ПАСПОРТ%РФ%'
                  AND IPUDUSE = 0;
            END IF;
         END IF;

         IF l_doc_tp_id IS NOT NULL THEN
            l_cus_rec.CCUSDOCTYPE     := TO_CHAR(l_doc_tp_id);
            l_cus_rec.CCUSPASSP_SER   := p_person.DOC_SER;
            l_cus_rec.CCUSPASSP_NUM   := p_person.DOC_NUM;
            l_cus_rec.DCUSPASSP       := p_person.DOC_ISSUE_DATE;
            l_cus_rec.CCUSPASSP_PLACE := p_person.DOC_ISSUER_NAME;
            l_cus_rec.CCUSPASSP_SUBDIV:= p_person.DOC_ISSUER_CODE;
         ELSE
            p_log.info(
               p_message_text => 'Тип документа не найден в PUD (code=' || NVL(p_person.DOC_TYPE_CODE, 'NULL') || ') ? запись в CUS_DOCUM пропущена',
               p_action_code  => 'client_create'
            );
         END IF;
      END;

      -- Маппинг адресов из MI_ADDR в структуру CUS_TYPE (1-регистрация, 2-временный/почтовый, 3-фактический)
      IF p_links.COUNT > 0 THEN
         FOR i IN 1 .. p_links.COUNT LOOP
            BEGIN
               l_oksm_num := TO_NUMBER(NVL(p_person.CTZN_COUNTRY_CODE, '643'));
            EXCEPTION
               WHEN OTHERS THEN l_oksm_num := 643;
            END;

            IF p_links(i).ITYPE = 1 THEN
               l_cus_rec.ICUSADDR_OKSM   := l_oksm_num;
               l_cus_rec.CCUSADDR_IND    := p_addresses(i).CPOSTCODE;
               l_cus_rec.ICUSADDR_REG    := TO_NUMBER(NULLIF(p_addresses(i).CREGION_CODE, ''));
               l_cus_rec.CCUSADDR        := p_addresses(i).CAREA_NAME;
               l_cus_rec.CCUSADDR_CITY   := p_addresses(i).CCITY_NAME;
               l_cus_rec.CCUSADDR_PUNCT  := p_addresses(i).CPLACE_NAME;
               l_cus_rec.CCUSADDR_TLOC   := p_addresses(i).CPLACE_TYPE;
               l_cus_rec.CCUSADDR_STREET := p_addresses(i).CSTREET_NAME;
               l_cus_rec.CCUSADDR_TINFR  := p_addresses(i).CSTREET_TYPE;
               l_cus_rec.CCUSADDR_DOM    := p_addresses(i).CHOUSE;
               l_cus_rec.CCUSADDR_KORP   := p_addresses(i).CBUILD;
               l_cus_rec.CCUSADDR_BILD   := p_addresses(i).CSTRCT;
               l_cus_rec.CCUSADDR_KV     := p_addresses(i).CAPART;
            ELSIF p_links(i).ITYPE = 2 THEN
               l_cus_rec.ICUSADDR_PHIS_OKSM   := l_oksm_num;
               l_cus_rec.CCUSADDR_PHIS_IND    := p_addresses(i).CPOSTCODE;
               l_cus_rec.ICUSADDR_PHIS_REG    := TO_NUMBER(NULLIF(p_addresses(i).CREGION_CODE, ''));
               l_cus_rec.CCUSADDR_PHIS        := p_addresses(i).CAREA_NAME;
               l_cus_rec.CCUSADDR_PHIS_CITY   := p_addresses(i).CCITY_NAME;
               l_cus_rec.CCUSADDR_PHIS_PUNCT  := p_addresses(i).CPLACE_NAME;
               l_cus_rec.CCUSADDR_PHIS_TLOC   := p_addresses(i).CPLACE_TYPE;
               l_cus_rec.CCUSADDR_PHIS_STREET := p_addresses(i).CSTREET_NAME;
               l_cus_rec.CCUSADDR_PHIS_TINFR  := p_addresses(i).CSTREET_TYPE;
               l_cus_rec.CCUSADDR_PHIS_DOM    := p_addresses(i).CHOUSE;
               l_cus_rec.CCUSADDR_PHIS_KORP   := p_addresses(i).CBUILD;
               l_cus_rec.CCUSADDR_PHIS_BILD   := p_addresses(i).CSTRCT;
               l_cus_rec.CCUSADDR_PHIS_KV     := p_addresses(i).CAPART;
            ELSIF p_links(i).ITYPE = 3 THEN
               l_cus_rec.ICUSADDR_CONT_OKSM   := l_oksm_num;
               l_cus_rec.CCUSADDR_CONT_IND    := p_addresses(i).CPOSTCODE;
               l_cus_rec.ICUSADDR_CONT_REG    := TO_NUMBER(NULLIF(p_addresses(i).CREGION_CODE, ''));
               l_cus_rec.CCUSADDR_CONT        := p_addresses(i).CAREA_NAME;
               l_cus_rec.CCUSADDR_CONT_CITY   := p_addresses(i).CCITY_NAME;
               l_cus_rec.CCUSADDR_CONT_PUNCT  := p_addresses(i).CPLACE_NAME;
               l_cus_rec.CCUSADDR_CONT_TLOC   := p_addresses(i).CPLACE_TYPE;
               l_cus_rec.CCUSADDR_CONT_STREET := p_addresses(i).CSTREET_NAME;
               l_cus_rec.CCUSADDR_CONT_TINFR  := p_addresses(i).CSTREET_TYPE;
               l_cus_rec.CCUSADDR_CONT_DOM    := p_addresses(i).CHOUSE;
               l_cus_rec.CCUSADDR_CONT_KORP   := p_addresses(i).CBUILD;
               l_cus_rec.CCUSADDR_CONT_BILD   := p_addresses(i).CSTRCT;
               l_cus_rec.CCUSADDR_CONT_KV     := p_addresses(i).CAPART;
            END IF;
         END LOOP;
      END IF;

      ACCOUNT2.clear_gcs;

      -- Простановка КИГ при заведении клиента через ФПЗ MIEDO.202.CLIENT.KIG
      DECLARE
         l_cli_kig_str VARCHAR2(4000);
         l_cli_kig_err VARCHAR2(1000);
      BEGIN
         l_cli_kig_str := AC.Get_Value2(
            cDefint  => cFps_Client_Kig,
            tabParam => AC.T_TabParameter(
               TO_CHAR(p_itm_id),
               NVL(p_agreement_type, '')
            )
         );
         
         p_log.info(
            p_message_text => 'Получены КИГ клиента из ФПЗ ' || cFps_Client_Kig || ': [' || NVL(l_cli_kig_str, 'NULL') || ']',
            p_action_code  => 'client_kig'
         );

         l_cli_kig_err := apply_Kig_String(p_kig_str => l_cli_kig_str, p_target => 'CUS');
         IF l_cli_kig_err IS NOT NULL THEN
            RETURN log_And_Fail(
               p_log         => p_log,
               p_code        => 'MI_0202_CLIENT_KIG_FAILED',
               p_info        => l_cli_kig_err,
               p_action_code => 'client_kig'
            );
         END IF;
      EXCEPTION
         WHEN OTHERS THEN
            IF is_Fps_Missing_Err(SQLERRM) THEN
               p_log.info(
                  p_message_text => 'ФПЗ ' || cFps_Client_Kig || ' не настроена ? используются КИГ клиента по умолчанию',
                  p_action_code  => 'client_kig'
               );
            ELSE
               RETURN log_And_Fail(
                  p_log         => p_log,
                  p_code        => 'MI_0202_CLIENT_KIG_FPS_ERROR',
                  p_info        => 'Ошибка вызова ФПЗ КИГ клиента: ' || SQLERRM,
                  p_action_code => 'client_kig',
                  p_details     => TO_CLOB(SQLERRM)
               );
            END IF;
      END;

      l_new_cusnum := ACCOUNT2.ins_cus(p_err => l_err, CUS_REC => l_cus_rec);

      IF l_new_cusnum IS NULL OR l_new_cusnum <= 0 THEN
         RETURN log_And_Fail(
            p_log         => p_log,
            p_code        => 'MI_0202_CLIENT_CREATE_FAILED',
            p_info        => 'Не удалось завести клиента в АБС: ' || NVL(l_err, 'неизвестная ошибка ACCOUNT2.ins_cus'),
            p_action_code => 'client_create'
         );
      END IF;

      p_icusnum := l_new_cusnum;
      p_log.info(
         p_message_text => 'Заведён новый клиент в АБС: icusnum=' || p_icusnum,
         p_action_code  => 'client_create'
      );
      RETURN success_Result('MI_0202_CLIENT_CREATED', 'Заведён новый клиент: ' || p_icusnum);

   END resolve_Or_Create_Customer;

   /*
      Дополнительные проверки клиента по пользовательским справочникам через ФПЗ.
      При непрохождении формируется отказ от заведения продукта с указанием причины.
   */
   FUNCTION run_Additional_Dict_Check (
      p_itm_id         IN MI_0202.ITM_ID%TYPE,
      p_icusnum        IN CUS.ICUSNUM%TYPE,
      p_agreement_type IN MI_0202.AGREEMENT_TYPE%TYPE,
      p_log            IN OUT NOCOPY MI_Logger_T
   )
      RETURN MI_ResultCtx.exec_Result_t
   IS
      l_fps_res VARCHAR2(4000);
   BEGIN
      BEGIN
         l_fps_res := AC.Get_Value2(
            cDefint  => cFps_Dict_Check,
            tabParam => AC.T_TabParameter(
               TO_CHAR(p_itm_id),
               TO_CHAR(p_icusnum),
               NVL(p_agreement_type, '')
            ),
            iMaxLen  => 3999
         );
      EXCEPTION
         WHEN OTHERS THEN
            IF is_Fps_Missing_Err(SQLERRM) THEN
               p_log.info(
                  p_message_text => 'ФПЗ ' || cFps_Dict_Check || ' не настроена ? доп. проверка по справочникам пропущена',
                  p_action_code  => 'dict_check'
               );
               RETURN success_Result('MI_0202_DICT_CHECK_SKIPPED', 'ФПЗ доп. проверки не настроена');
            END IF;

            RETURN log_And_Fail(
               p_log         => p_log,
               p_code        => 'MI_0202_DICT_FPS_ERROR',
               p_info        => 'Ошибка вызова ФПЗ доп. проверки: ' || SQLERRM,
               p_action_code => 'dict_check',
               p_icusnum     => p_icusnum,
               p_details     => TO_CLOB(SQLERRM)
            );
      END;

      l_fps_res := TRIM(l_fps_res);
      
      p_log.info(
         p_message_text => 'Ответ ФПЗ доп. проверки ' || cFps_Dict_Check || ': [' || NVL(l_fps_res, 'NULL') || ']',
         p_action_code  => 'dict_check'
      );

      -- Если вернулось пусто или 'OK' ? проверка пройдена
      IF l_fps_res IS NULL OR UPPER(SUBSTR(l_fps_res, 1, 2)) IN ('OK', 'ОК') THEN
         p_log.info(
            p_message_text => 'Дополнительная проверка по справочникам пройдена',
            p_action_code  => 'dict_check'
         );
         RETURN success_Result('MI_0202_DICT_CHECK_OK', NVL(l_fps_res, 'OK'));
      END IF;

      -- Иначе возвращаем отказ с причиной, указанной в ФПЗ
      RETURN log_And_Fail(
         p_log         => p_log,
         p_code        => 'MI_0202_DICT_CHECK_REJECTED',
         p_info        => l_fps_res,
         p_action_code => 'dict_check',
         p_icusnum     => p_icusnum
      );
   END run_Additional_Dict_Check;

   /*
      Общая постобработка открытого счёта/вклада:
      - Простановка КИГ (через MIEDO.202.ACC.KIG или по умолчанию 3/194 + 3/192 или 3/193)
      - Привязка тарифной схемы РКО (при наличии l_schema_id)
      - Привязка тарифов через MIEDO.202.ACC.TARIFF
      - Привязка отчётов через MIEDO.202.ACC.REPORT
   */
   FUNCTION apply_Account_Kig_Trf_Rprt (
      p_item        IN MI_0202%ROWTYPE,
      p_icusnum     IN CUS.ICUSNUM%TYPE,
      p_acc         IN ACC.CACCACC%TYPE,
      p_cur         IN ACC.CACCCUR%TYPE,
      p_rezerv      IN NUMBER,
      p_default_grp IN NUMBER, -- 192 (Соц. счёт) или 193 (Соц. вклад)
      p_schema_id   IN NUMBER,
      p_tariff_id   IN VARCHAR2,
      p_report_id   IN VARCHAR2,
      p_log         IN OUT NOCOPY MI_Logger_T
   )
      RETURN MI_ResultCtx.exec_Result_t
   IS
      l_acc_kig_str VARCHAR2(4000);
      l_use_def_kig BOOLEAN := FALSE;
      l_kig_err     VARCHAR2(1000);
      l_post_res    VARCHAR2(4000);
   BEGIN
      -- 1. Простановка КИГ на счёт (через ФПЗ MIEDO.202.ACC.KIG или по умолчанию)
      BEGIN
         l_acc_kig_str := AC.Get_Value2(
            cDefint  => cFps_Acc_Kig,
            tabParam => AC.T_TabParameter(
               p_acc,
               p_cur,
               TO_CHAR(p_icusnum),
               TO_CHAR(p_item.ITM_ID),
               NVL(p_item.AGREEMENT_TYPE, ''),
               TO_CHAR(p_rezerv)
            )
         );

         IF l_acc_kig_str IS NULL OR TRIM(l_acc_kig_str) IS NULL THEN
            l_use_def_kig := TRUE;
         ELSE
            l_kig_err := apply_Kig_String(
               p_kig_str => l_acc_kig_str,
               p_target  => 'ACC',
               p_acc     => p_acc,
               p_cur     => p_cur
            );
            IF l_kig_err IS NOT NULL THEN
               RETURN log_And_Fail(
                  p_log         => p_log,
                  p_code        => 'MI_0202_ACC_KIG_FAILED',
                  p_info        => l_kig_err,
                  p_action_code => 'acc_kig',
                  p_icusnum     => p_icusnum,
                  p_acc         => p_acc
               );
            END IF;
            p_log.info(
               p_message_text => 'Проставлены КИГ из ФПЗ на счёт ' || p_acc || '/' || p_cur || ': ' || l_acc_kig_str,
               p_action_code  => 'acc_kig'
            );
         END IF;
      EXCEPTION
         WHEN OTHERS THEN
            IF is_Fps_Missing_Err(SQLERRM) THEN
               l_use_def_kig := TRUE;
               p_log.info(
                  p_message_text => 'ФПЗ ' || cFps_Acc_Kig || ' не настроена ? проставляем КИГ по умолчанию',
                  p_action_code  => 'acc_kig'
               );
            ELSE
               RETURN log_And_Fail(
                  p_log         => p_log,
                  p_code        => 'MI_0202_ACC_KIG_FPS_ERROR',
                  p_info        => 'Ошибка вызова ФПЗ КИГ счёта: ' || SQLERRM,
                  p_action_code => 'acc_kig',
                  p_icusnum     => p_icusnum,
                  p_acc         => p_acc,
                  p_details     => TO_CLOB(SQLERRM)
               );
            END IF;
      END;

      -- Fallback по умолчанию (если ФПЗ не настроена или вернула пустоту)
      IF l_use_def_kig THEN
         l_kig_err := ACCOUNT2.ins_acc_catnum(
            pAcc => p_acc,
            pCur => p_cur,
            pCat => cCat_Account,
            pGrp => p_default_grp
         );
         IF l_kig_err IS NOT NULL THEN
            RETURN log_And_Fail(
               p_log         => p_log,
               p_code        => 'MI_0202_KIG_PRODUCT_FAILED',
               p_info        => 'Ошибка простановки КИГ ' || cCat_Account || '/' || p_default_grp || ': ' || l_kig_err,
               p_action_code => 'acc_kig',
               p_icusnum     => p_icusnum,
               p_acc         => p_acc
            );
         END IF;
         p_log.info(
            p_message_text => 'Проставлен продуктовый КИГ ' || cCat_Account || '/' || p_default_grp || ' на счёт ' || p_acc || '/' || p_cur,
            p_action_code  => 'acc_kig'
         );
      END IF;

      -- Гарантируем наличие КИГ 3/194 при заведении счёта в состоянии ?Зарезервирован?
      IF p_rezerv = 1 THEN
         l_kig_err := ACCOUNT2.ins_acc_catnum(
            pAcc => p_acc,
            pCur => p_cur,
            pCat => cCat_Account,
            pGrp => cGrp_Auto_Open
         );
         IF l_kig_err IS NOT NULL THEN
            RETURN log_And_Fail(
               p_log         => p_log,
               p_code        => 'MI_0202_KIG_194_FAILED',
               p_info        => 'Ошибка простановки КИГ 3/194: ' || l_kig_err,
               p_action_code => 'acc_kig',
               p_icusnum     => p_icusnum,
               p_acc         => p_acc
            );
         END IF;
         p_log.info(
            p_message_text => 'Проставлен КИГ 3/194 (автооткрытие) на счёт ' || p_acc || '/' || p_cur,
            p_action_code  => 'acc_kig'
         );
      END IF;

      -- 2. Если из ФПЗ MIEDO.202.ACC.PARAMS передан ID тарифной схемы РКО ? привязываем её
      IF p_schema_id IS NOT NULL THEN
         ACCOUNT2.Parse_RKO_Schema(
            p_account  => p_acc,
            p_currency => p_cur,
            p_schema   => p_schema_id
         );
         p_log.info(
            p_message_text => 'Привязана тарифная схема РКО schema_id=' || p_schema_id || ' к счёту ' || p_acc || '/' || p_cur,
            p_action_code  => 'acc_tariff'
         );
      END IF;

      -- 3. Привязка тарифов через ФПЗ MIEDO.202.ACC.TARIFF
      BEGIN
         l_post_res := AC.Get_Value2(
            cDefint  => cFps_Acc_Tariff,
            tabParam => AC.T_TabParameter(
               p_acc,
               p_cur,
               TO_CHAR(p_icusnum),
               TO_CHAR(p_item.ITM_ID),
               NVL(p_item.AGREEMENT_TYPE, ''),
               NVL(p_tariff_id, '')
            )
         );

         IF l_post_res IS NOT NULL AND UPPER(SUBSTR(TRIM(l_post_res), 1, 3)) = 'ERR' THEN
            RETURN log_And_Fail(
               p_log         => p_log,
               p_code        => 'MI_0202_TARIFF_REJECTED',
               p_info        => 'Ошибка привязки тарифа: ' || LTRIM(SUBSTR(TRIM(l_post_res), 4), ': '),
               p_action_code => 'acc_tariff',
               p_icusnum     => p_icusnum,
               p_acc         => p_acc
            );
         END IF;

         p_log.info(
            p_message_text => 'ФПЗ привязки тарифов выполнена для счёта ' || p_acc || '/' || p_cur || ' (ответ: ' || NVL(l_post_res, 'NULL') || ')',
            p_action_code  => 'acc_tariff'
         );
      EXCEPTION
         WHEN OTHERS THEN
            IF is_Fps_Missing_Err(SQLERRM) THEN
               p_log.info(
                  p_message_text => 'ФПЗ ' || cFps_Acc_Tariff || ' не настроена ? привязка тарифа через ФПЗ пропущена',
                  p_action_code  => 'acc_tariff'
               );
            ELSE
               RETURN log_And_Fail(
                  p_log         => p_log,
                  p_code        => 'MI_0202_TARIFF_FPS_ERROR',
                  p_info        => 'Ошибка вызова ФПЗ привязки тарифа: ' || SQLERRM,
                  p_action_code => 'acc_tariff',
                  p_icusnum     => p_icusnum,
                  p_acc         => p_acc,
                  p_details     => TO_CLOB(SQLERRM)
               );
            END IF;
      END;

      -- 4. Привязка отчёта через ФПЗ MIEDO.202.ACC.REPORT
      BEGIN
         l_post_res := AC.Get_Value2(
            cDefint  => cFps_Acc_Report,
            tabParam => AC.T_TabParameter(
               p_acc,
               p_cur,
               TO_CHAR(p_icusnum),
               TO_CHAR(p_item.ITM_ID),
               NVL(p_item.AGREEMENT_TYPE, ''),
               NVL(p_report_id, '')
            )
         );

         IF l_post_res IS NOT NULL AND UPPER(SUBSTR(TRIM(l_post_res), 1, 3)) = 'ERR' THEN
            RETURN log_And_Fail(
               p_log         => p_log,
               p_code        => 'MI_0202_REPORT_REJECTED',
               p_info        => 'Ошибка привязки отчёта: ' || LTRIM(SUBSTR(TRIM(l_post_res), 4), ': '),
               p_action_code => 'acc_report',
               p_icusnum     => p_icusnum,
               p_acc         => p_acc
            );
         END IF;
         p_log.info(
            p_message_text => 'ФПЗ привязки отчётов выполнена для счёта ' || p_acc || '/' || p_cur || ' (ответ: ' || NVL(l_post_res, 'NULL') || ')',
            p_action_code  => 'acc_report'
         );
      EXCEPTION
         WHEN OTHERS THEN
            IF is_Fps_Missing_Err(SQLERRM) THEN
               p_log.info(
                  p_message_text => 'ФПЗ ' || cFps_Acc_Report || ' не настроена ? привязка отчёта через ФПЗ пропущена',
                  p_action_code  => 'acc_report'
               );
            ELSE
               RETURN log_And_Fail(
                  p_log         => p_log,
                  p_code        => 'MI_0202_REPORT_FPS_ERROR',
                  p_info        => 'Ошибка вызова ФПЗ привязки отчёта: ' || SQLERRM,
                  p_action_code => 'acc_report',
                  p_icusnum     => p_icusnum,
                  p_acc         => p_acc,
                  p_details     => TO_CLOB(SQLERRM)
               );
            END IF;
      END;

      RETURN success_Result(
         p_code => 'MI_0202_ACC_POST_OK',
         p_info => 'OK'
      );
   END apply_Account_Kig_Trf_Rprt;

   /*
      Ветка 1: Открытие (резервирование) социального счёта (КИГ 3/192 + 3/194)
   */
   FUNCTION open_Social_Account (
      p_item        IN  MI_0202%ROWTYPE,
      p_person      IN  MI_PERSON%ROWTYPE,
      p_icusnum     IN  CUS.ICUSNUM%TYPE,
      p_account     OUT ACC.CACCACC%TYPE,
      p_currency    OUT ACC.CACCCUR%TYPE,
      p_log         IN OUT NOCOPY MI_Logger_T
   )
      RETURN MI_ResultCtx.exec_Result_t
   IS
      l_params_json  VARCHAR2(4000);
      l_bs2          NUMBER;
      l_cur          VARCHAR2(3);
      l_otd          NUMBER;
      l_mask_id      NUMBER;
      l_rezerv       NUMBER;
      l_acc_name     VARCHAR2(250);
      l_schema_id    NUMBER;
      l_tariff_id    VARCHAR2(100);
      l_report_id    VARCHAR2(100);
      l_acc          ACC.CACCACC%TYPE;
      l_err          VARCHAR2(4000);
      l_ok           BOOLEAN;
   BEGIN
      p_account  := NULL;
      p_currency := NULL;

      -- 1. Читаем параметры счёта из ФПЗ MIEDO.202.ACC.PARAMS
      BEGIN
         l_params_json := AC.Get_Value2(
            cDefint  => cFps_Acc_Params,
            tabParam => AC.T_TabParameter(
               TO_CHAR(p_item.ITM_ID),
               TO_CHAR(p_icusnum),
               NVL(p_item.AGREEMENT_TYPE, ''),
               NVL(p_item.KIND, '')
            ),
            iMaxLen  => 3999
         );
      EXCEPTION
         WHEN OTHERS THEN
            IF is_Fps_Missing_Err(SQLERRM) THEN
               l_params_json := NULL;
               p_log.info(
                  p_message_text => 'ФПЗ ' || cFps_Acc_Params || ' не настроена ? берём параметры счёта из настроек РМ (MI_prp)',
                  p_action_code  => 'acc_params'
               );
            ELSE
               RETURN log_And_Fail(
                  p_log         => p_log,
                  p_code        => 'MI_0202_ACC_PARAMS_FPS_ERROR',
                  p_info        => 'Ошибка вызова ФПЗ параметров счёта: ' || SQLERRM,
                  p_action_code => 'acc_params',
                  p_icusnum     => p_icusnum,
                  p_details     => TO_CLOB(SQLERRM)
               );
            END IF;
      END;

      IF l_params_json IS NOT NULL AND is_Json_Object(TO_CLOB(l_params_json)) THEN
         SELECT JSON_VALUE(l_params_json, '$.bs2'       RETURNING NUMBER NULL ON ERROR),
                JSON_VALUE(l_params_json, '$.cur'       RETURNING VARCHAR2(3) NULL ON ERROR),
                JSON_VALUE(l_params_json, '$.otd'       RETURNING NUMBER NULL ON ERROR),
                JSON_VALUE(l_params_json, '$.mask_id'   RETURNING NUMBER NULL ON ERROR),
                JSON_VALUE(l_params_json, '$.rezerv'    RETURNING NUMBER NULL ON ERROR),
                JSON_VALUE(l_params_json, '$.name'      RETURNING VARCHAR2(250) NULL ON ERROR),
                JSON_VALUE(l_params_json, '$.schema_id' RETURNING NUMBER NULL ON ERROR),
                JSON_VALUE(l_params_json, '$.tariff_id' RETURNING VARCHAR2(100) NULL ON ERROR),
                JSON_VALUE(l_params_json, '$.report_id' RETURNING VARCHAR2(100) NULL ON ERROR)
           INTO l_bs2, l_cur, l_otd, l_mask_id, l_rezerv, l_acc_name, l_schema_id, l_tariff_id, l_report_id
           FROM dual;
      END IF;

      IF l_params_json IS NOT NULL THEN
         p_log.info(
            p_message_text => 'Получены параметры счёта из ФПЗ ' || cFps_Acc_Params,
            p_action_code  => 'acc_params',
            p_details_text => TO_CLOB(l_params_json)
         );
      END IF;

      l_bs2     := NVL(l_bs2,     TO_NUMBER(NULLIF(MI_prp.get_Wsp_Property(202, 'SOC_ACC_BS2', '40817'), '')));
      l_mask_id := NVL(l_mask_id, TO_NUMBER(NULLIF(MI_prp.get_Wsp_Property(202, 'SOC_ACC_MASK', ''), '')));
      l_cur     := NVL(l_cur,     NVL(NULLIF(MI_prp.get_Wsp_Property(202, 'SOC_ACC_CUR', 'RUR'), ''), 'RUR'));
      l_otd     := NVL(l_otd,     TO_NUMBER(NVL(NULLIF(MI_prp.get_Wsp_Property(202, 'SOC_ACC_OTD', '0'), ''), '0')));
      l_rezerv  := NVL(l_rezerv,  TO_NUMBER(NVL(NULLIF(MI_prp.get_Wsp_Property(202, 'SOC_ACC_REZERV', '1'), ''), '1')));

      IF l_acc_name IS NULL THEN
         l_acc_name := 'Социальный счет ' ||
            TRIM(p_person.LAST_NAME || ' ' || p_person.FIRST_NAME || ' ' || p_person.MIDDLE_NAME);
      END IF;

      -- 2. Открытие (резервирование) социального счёта через ACCOUNT2.ins_account
      ACCOUNT2.set_gac_cnt;

      p_log.info(
         p_message_text => 'Открытие соц. счёта: icusnum=' || p_icusnum || ', bs2=' || l_bs2 || ', cur=' || l_cur || ', otd=' || l_otd || ', mask_id=' || NVL(TO_CHAR(l_mask_id), 'NULL') || ', rezerv=' || l_rezerv,
         p_action_code  => 'acc_create'
      );

      l_ok := ACCOUNT2.ins_account(
         p_account   => l_acc,
         p_currency  => l_cur,
         p_customer  => p_icusnum,
         p_bs2       => l_bs2,
         p_prizn     => 'О',
         p_dopen     => TRUNC(SYSDATE),
         p_otd       => l_otd,
         p_name      => l_acc_name,
         p_mask_id   => l_mask_id,
         p_err       => l_err,
         p_rezerv    => l_rezerv
      );

      IF NOT l_ok OR l_acc IS NULL THEN
         RETURN log_And_Fail(
            p_log         => p_log,
            p_code        => 'MI_0202_ACC_CREATE_FAILED',
            p_info        => 'Не удалось завести социальный счёт: ' || NVL(l_err, 'ошибка ACCOUNT2.ins_account'),
            p_action_code => 'acc_create',
            p_icusnum     => p_icusnum
         );
      END IF;

      p_account  := l_acc;
      p_currency := l_cur;

      p_log.info(
         p_message_text => 'Социальный счёт заведён: ' || l_acc || '/' || l_cur || ' (rezerv=' || l_rezerv || ')',
         p_action_code  => 'acc_create'
      );

      UPDATE MI_0202
         SET ACC_NUM = l_acc
       WHERE ITM_ID  = p_item.ITM_ID;

      IF SQL%ROWCOUNT <> 1 THEN
         RETURN log_And_Fail(
            p_log         => p_log,
            p_code        => 'MI_0202_ACC_NOT_UPDATED',
            p_info        => 'Не удалось сохранить счёт ' || l_acc || ' для ITM_ID=' || p_item.ITM_ID,
            p_action_code => 'acc_create',
            p_icusnum     => p_icusnum,
            p_acc         => l_acc
         );
      END IF;

      -- Простановка доп. атрибута клиента 829 = '1' (1 - ДА)
      DECLARE
         l_attr_res MI_ResultCtx.exec_Result_t;
      BEGIN
         l_attr_res := set_Client_Social_Attr(p_icusnum => p_icusnum, p_log => p_log);
         IF MI_ResultCtx.is_Failed(l_attr_res) THEN
            RETURN l_attr_res;
         END IF;
      END;

      -- 3. Простановка КИГ (3/192 + 3/194), тарифов и отчётов
      RETURN apply_Account_Kig_Trf_Rprt(
         p_item        => p_item,
         p_icusnum     => p_icusnum,
         p_acc         => l_acc,
         p_cur         => l_cur,
         p_rezerv      => l_rezerv,
         p_default_grp => cGrp_Soc_Account,
         p_schema_id   => l_schema_id,
         p_tariff_id   => l_tariff_id,
         p_report_id   => l_report_id,
         p_log         => p_log
      );
   END open_Social_Account;

   /*
      Ветка 2: Открытие социального вклада (создание договора через dj_api.Create_Social_Dog + КИГ 3/193 + 3/194)
   */
   FUNCTION open_Social_Deposit (
      p_item        IN  MI_0202%ROWTYPE,
      p_icusnum     IN  CUS.ICUSNUM%TYPE,
      p_account     OUT ACC.CACCACC%TYPE,
      p_currency    OUT ACC.CACCCUR%TYPE,
      p_log         IN OUT NOCOPY MI_Logger_T
   )
      RETURN MI_ResultCtx.exec_Result_t
   IS
      l_params_json  VARCHAR2(4000);
      l_schema_id    NUMBER;
      l_tariff_id    VARCHAR2(100);
      l_report_id    VARCHAR2(100);
      l_acc_prc_out  ACC.CACCACC%TYPE;

      l_dog_id       NUMBER;
      l_dog_err      VARCHAR2(4000);
      l_acc          ACC.CACCACC%TYPE;
      l_cur          ACC.CACCCUR%TYPE;
      l_rezerv_fact  NUMBER;
   BEGIN
      p_account  := NULL;
      p_currency := NULL;

      -- 1. Читаем доп. параметры из ФПЗ MIEDO.202.ACC.PARAMS (если настроена)
      BEGIN
         l_params_json := AC.Get_Value2(
            cDefint  => cFps_Acc_Params,
            tabParam => AC.T_TabParameter(
               TO_CHAR(p_item.ITM_ID),
               TO_CHAR(p_icusnum),
               NVL(p_item.AGREEMENT_TYPE, ''),
               NVL(p_item.KIND, '')
            ),
            iMaxLen  => 3999
         );
      EXCEPTION
         WHEN OTHERS THEN
            IF is_Fps_Missing_Err(SQLERRM) THEN
               l_params_json := NULL;
               p_log.info(
                  p_message_text => 'ФПЗ ' || cFps_Acc_Params || ' не настроена ? используем параметры договора по умолчанию',
                  p_action_code  => 'acc_params'
               );
            ELSE
               RETURN log_And_Fail(
                  p_log         => p_log,
                  p_code        => 'MI_0202_ACC_PARAMS_FPS_ERROR',
                  p_info        => 'Ошибка вызова ФПЗ параметров вклада: ' || SQLERRM,
                  p_action_code => 'acc_params',
                  p_icusnum     => p_icusnum,
                  p_details     => TO_CLOB(SQLERRM)
               );
            END IF;
      END;

      IF l_params_json IS NOT NULL AND is_Json_Object(TO_CLOB(l_params_json)) THEN
         SELECT JSON_VALUE(l_params_json, '$.schema_id'   RETURNING NUMBER NULL ON ERROR),
                JSON_VALUE(l_params_json, '$.tariff_id'   RETURNING VARCHAR2(100) NULL ON ERROR),
                JSON_VALUE(l_params_json, '$.report_id'   RETURNING VARCHAR2(100) NULL ON ERROR),
                JSON_VALUE(l_params_json, '$.acc_prc_out' RETURNING VARCHAR2(30) NULL ON ERROR)
           INTO l_schema_id, l_tariff_id, l_report_id, l_acc_prc_out
           FROM dual;
      END IF;

      -- Извлекаем счёт (Calculated_Recipient) из subservice_data, если не задан в ФПЗ
      IF l_acc_prc_out IS NULL AND p_item.SUBSERVICE_DATA IS NOT NULL THEN
         DECLARE
            l_any_str VARCHAR2(32767);
            l_raw_acc VARCHAR2(1000);
         BEGIN
            l_any_str := REGEXP_REPLACE(
               DBMS_LOB.SUBSTR(p_item.SUBSERVICE_DATA, 32000, 1),
               '[[:space:]]+"[[:space:]]*:',
               '":'
            );

            SELECT JSON_VALUE(l_any_str, '$.anyData.Bank_Recipient.Calculated_Recipient' RETURNING VARCHAR2(1000) NULL ON ERROR)
              INTO l_raw_acc
              FROM dual;

            -- Убираем пробелы и переводы строк из самого значения счёта
            l_acc_prc_out := SUBSTR(REGEXP_REPLACE(l_raw_acc, '[[:space:]]+', ''), 1, 30);
         END;
      END IF;

      IF l_params_json IS NOT NULL THEN
         p_log.info(
            p_message_text => 'Получены параметры вклада из ФПЗ ' || cFps_Acc_Params,
            p_action_code  => 'acc_params',
            p_details_text => TO_CLOB(l_params_json)
         );
      END IF;

      p_log.info(
         p_message_text => 'Запуск создания договора соц. вклада (dj_api.Create_Social_Dog): icusnum=' || p_icusnum
                           || ', pAccPrcOut=' || NVL(l_acc_prc_out, 'NULL'),
         p_action_code  => 'deposit_dog_create',
         p_details_text => TO_CLOB(
            'icusnum=' || p_icusnum
            || '; date=' || TO_CHAR(TRUNC(SYSDATE), 'DD.MM.YYYY')
            || '; acc_prc_out=' || NVL(l_acc_prc_out, 'NULL')
            || '; schema_id=' || NVL(TO_CHAR(l_schema_id), 'NULL')
            || '; tariff_id=' || NVL(l_tariff_id, 'NULL')
            || '; report_id=' || NVL(l_report_id, 'NULL')
         )
      );

      -- 2. Создание договора социального вклада и открытие счёта через dj_api.Create_Social_Dog
      l_dog_id := dj_api.Create_Social_Dog(
         pCusId     => p_icusnum,
         pDat       => TRUNC(SYSDATE),
         rErrMsg    => l_dog_err,
         pAccPrcOut => l_acc_prc_out
      );

      IF l_dog_id IS NULL OR l_dog_id < 0 THEN
         RETURN log_And_Fail(
            p_log         => p_log,
            p_code        => 'MI_0202_DEPOSIT_DOG_FAILED',
            p_info        => NVL(l_dog_err, 'Ошибка создания договора социального вклада в dj_api.Create_Social_Dog'),
            p_action_code => 'deposit_dog_create',
            p_icusnum     => p_icusnum
         );
      END IF;

      p_log.info(
         p_message_text => 'Создан договор социального вклада: dog_id=' || l_dog_id,
         p_action_code  => 'deposit_dog_create'
      );

      -- 3. Получаем депозитный счёт, открытый при создании договора в QDG
      BEGIN
         SELECT q.CQDGACC, q.CQDGCUR
           INTO l_acc, l_cur
           FROM QDG q
          WHERE q.IQDGIDENT = l_dog_id;
      EXCEPTION
         WHEN OTHERS THEN
            l_acc := NULL;
      END;

      IF l_acc IS NULL THEN
         RETURN log_And_Fail(
            p_log         => p_log,
            p_code        => 'MI_0202_DEPOSIT_ACC_NOT_FOUND',
            p_info        => 'Договор социального вклада ' || l_dog_id || ' создан, но не найден открытый счёт в QDG',
            p_action_code => 'deposit_acc_create',
            p_icusnum     => p_icusnum
         );
      END IF;

      -- Читаем фактический признак резервирования открытого счёта из ACC
      BEGIN
         SELECT NVL(IACCREZERV, 1)
           INTO l_rezerv_fact
           FROM ACC
          WHERE CACCACC = l_acc
            AND CACCCUR = l_cur;
      EXCEPTION
         WHEN OTHERS THEN
            l_rezerv_fact := 1;
      END;

      p_account  := l_acc;
      p_currency := l_cur;

      p_log.info(
         p_message_text => 'Счёт социального вклада: ' || l_acc || '/' || l_cur || ' (dog_id=' || l_dog_id || ', rezerv=' || l_rezerv_fact || ')',
         p_action_code  => 'deposit_acc_create'
      );

      UPDATE MI_0202
         SET DOG_ID  = l_dog_id,
             ACC_NUM = l_acc
       WHERE ITM_ID  = p_item.ITM_ID;

      IF SQL%ROWCOUNT <> 1 THEN
         RETURN log_And_Fail(
            p_log         => p_log,
            p_code        => 'MI_0202_DOG_ID_NOT_UPDATED',
            p_info        => 'Не удалось сохранить договор ' || l_dog_id || ' и счёт ' || l_acc || ' для ITM_ID=' || p_item.ITM_ID,
            p_action_code => 'deposit_dog_create',
            p_icusnum     => p_icusnum,
            p_acc         => l_acc
         );
      END IF;

      -- Простановка доп. атрибута клиента 829 = '1' (1 - ДА)
      DECLARE
         l_attr_res MI_ResultCtx.exec_Result_t;
      BEGIN
         l_attr_res := set_Client_Social_Attr(p_icusnum => p_icusnum, p_log => p_log);
         IF MI_ResultCtx.is_Failed(l_attr_res) THEN
            RETURN l_attr_res;
         END IF;
      END;

      -- 4. Простановка КИГ (3/193 + 3/194), тарифов и отчётов
      RETURN apply_Account_Kig_Trf_Rprt(
         p_item        => p_item,
         p_icusnum     => p_icusnum,
         p_acc         => l_acc,
         p_cur         => l_cur,
         p_rezerv      => l_rezerv_fact,
         p_default_grp => cGrp_Soc_Deposit,
         p_schema_id   => l_schema_id,
         p_tariff_id   => l_tariff_id,
         p_report_id   => l_report_id,
         p_log         => p_log
      );
   END open_Social_Deposit;


   /*
      - Получение параметров счёта/вклада из ФПЗ MIEDO.202.ACC.PARAMS (или настроек)
      - Заведение зарезервированного счёта (ACCOUNT2.ins_account, p_rezerv => 1)
      - Простановка КИГ: 3/194 (при резервировании) + 3/192 (Соц. счёт) или 3/193 (Соц. вклад)
      - Привязка тарифов и отчётов по умолчанию через ФПЗ MIEDO.202.ACC.TARIFF и MIEDO.202.ACC.REPORT
   */
   /*
   FUNCTION open_Social_Product (
      p_item        IN  MI_0202%ROWTYPE,
      p_person      IN  MI_PERSON%ROWTYPE,
      p_icusnum     IN  CUS.ICUSNUM%TYPE,
      p_account     OUT ACC.CACCACC%TYPE,
      p_currency    OUT ACC.CACCCUR%TYPE,
      p_log         IN OUT NOCOPY MI_Logger_T
   )
      RETURN MI_ResultCtx.exec_Result_t
   IS
      l_params_json  VARCHAR2(4000);
      l_is_deposit   BOOLEAN;
      l_bs2          NUMBER;
      l_cur          VARCHAR2(3);
      l_otd          NUMBER;
      l_mask_id      NUMBER;
      l_rezerv       NUMBER;
      l_acc_name     VARCHAR2(250);
      l_schema_id    NUMBER;
      l_tariff_id    VARCHAR2(100);
      l_report_id    VARCHAR2(100);
      l_acc          ACC.CACCACC%TYPE;
      l_err          VARCHAR2(4000);
      l_ok           BOOLEAN;
      l_kig_err      VARCHAR2(1000);
      l_post_res     VARCHAR2(4000);
      l_product_grp  NUMBER;
   BEGIN
      p_account  := NULL;
      p_currency := NULL;

      -- Определяем тип продукта (вклад или счёт)
      l_is_deposit := (
         INSTR(LOWER(NVL(p_item.AGREEMENT_TYPE, '')), 'вклад') > 0 OR
         INSTR(LOWER(NVL(p_item.AGREEMENT_TYPE, '')), 'deposit') > 0
      );

      -- 1. Читаем параметры продукта из ФПЗ MIEDO.202.ACC.PARAMS (ожидаем JSON)
      BEGIN
         l_params_json := AC.Get_Value2(
            cDefint  => cFps_Acc_Params,
            tabParam => AC.T_TabParameter(
               TO_CHAR(p_item.ITM_ID),
               TO_CHAR(p_icusnum),
               NVL(p_item.AGREEMENT_TYPE, ''),
               NVL(p_item.KIND, '')
            ),
            iMaxLen  => 3999
         );
         g_has_acc_params := TRUE;
      EXCEPTION
         WHEN OTHERS THEN
            IF is_Fps_Missing_Err(SQLERRM) THEN
               g_has_acc_params := FALSE;
               l_params_json    := NULL;
               p_log.info(
                  p_message_text => 'ФПЗ ' || cFps_Acc_Params || ' не настроена ? берём параметры из настроек РМ (MI_prp)',
                  p_action_code  => 'acc_params'
               );
            ELSE
               RETURN failure_Result(
                  p_code    => 'MI_0202_ACC_PARAMS_FPS_ERROR',
                  p_info    => 'Ошибка вызова ФПЗ параметров счёта: ' || SQLERRM,
                  p_details => TO_CLOB(SQLERRM)
               );
            END IF;
      END;

      -- Разбор JSON из ФПЗ (если вернулся валидный JSON)
      IF l_params_json IS NOT NULL AND is_Json_Object(TO_CLOB(l_params_json)) THEN
         SELECT JSON_VALUE(l_params_json, '$.bs2'       RETURNING NUMBER NULL ON ERROR),
                JSON_VALUE(l_params_json, '$.cur'       RETURNING VARCHAR2(3) NULL ON ERROR),
                JSON_VALUE(l_params_json, '$.otd'       RETURNING NUMBER NULL ON ERROR),
                JSON_VALUE(l_params_json, '$.mask_id'   RETURNING NUMBER NULL ON ERROR),
                JSON_VALUE(l_params_json, '$.rezerv'    RETURNING NUMBER NULL ON ERROR),
                JSON_VALUE(l_params_json, '$.name'      RETURNING VARCHAR2(250) NULL ON ERROR),
                JSON_VALUE(l_params_json, '$.schema_id' RETURNING NUMBER NULL ON ERROR),
                JSON_VALUE(l_params_json, '$.tariff_id' RETURNING VARCHAR2(100) NULL ON ERROR),
                JSON_VALUE(l_params_json, '$.report_id' RETURNING VARCHAR2(100) NULL ON ERROR)
           INTO l_bs2, l_cur, l_otd, l_mask_id, l_rezerv, l_acc_name, l_schema_id, l_tariff_id, l_report_id
           FROM dual;
      END IF;

      -- Fallback на настройки (MI_prp), если параметры не заданы через ФПЗ
      IF l_bs2 IS NULL THEN
         IF l_is_deposit THEN
            l_bs2 := TO_NUMBER(NULLIF(MI_prp.get_Wsp_Property(202, 'SOC_DEP_BS2', '42301'), ''));
         ELSE
            l_bs2 := TO_NUMBER(NULLIF(MI_prp.get_Wsp_Property(202, 'SOC_ACC_BS2', '40817'), ''));
         END IF;
      END IF;

      IF l_mask_id IS NULL THEN
         IF l_is_deposit THEN
            l_mask_id := TO_NUMBER(NULLIF(MI_prp.get_Wsp_Property(202, 'SOC_DEP_MASK', ''), ''));
         ELSE
            l_mask_id := TO_NUMBER(NULLIF(MI_prp.get_Wsp_Property(202, 'SOC_ACC_MASK', ''), ''));
         END IF;
      END IF;

      l_cur    := NVL(l_cur,    NVL(NULLIF(MI_prp.get_Wsp_Property(202, 'SOC_ACC_CUR', 'RUR'), ''), 'RUR'));
      l_otd    := NVL(l_otd,    TO_NUMBER(NVL(NULLIF(MI_prp.get_Wsp_Property(202, 'SOC_ACC_OTD', '0'), ''), '0')));
      l_rezerv := NVL(l_rezerv, TO_NUMBER(NVL(NULLIF(MI_prp.get_Wsp_Property(202, 'SOC_ACC_REZERV', '1'), ''), '1')));

      IF l_acc_name IS NULL THEN
         l_acc_name :=
            CASE WHEN l_is_deposit THEN 'Социальный вклад ' ELSE 'Социальный счет ' END ||
            TRIM(p_person.LAST_NAME || ' ' || p_person.FIRST_NAME || ' ' || p_person.MIDDLE_NAME);
      END IF;

      -- 2. Открытие (резервирование) счёта/вклада через ACCOUNT2.ins_account
      ACCOUNT2.set_gac_cnt;

      l_ok := ACCOUNT2.ins_account(
         p_account   => l_acc,
         p_currency  => l_cur,
         p_customer  => p_icusnum,
         p_bs2       => l_bs2,
         p_prizn     => 'О',
         p_dopen     => TRUNC(SYSDATE),
         p_otd       => l_otd,
         p_name      => l_acc_name,
         p_mask_id   => l_mask_id,
         p_err       => l_err,
         p_rezerv    => l_rezerv
      );

      IF NOT l_ok OR l_acc IS NULL THEN
         RETURN failure_Result(
            p_code => 'MI_0202_ACC_CREATE_FAILED',
            p_info => 'Не удалось завести счёт/вклад: ' || NVL(l_err, 'ошибка ACCOUNT2.ins_account')
         );
      END IF;

      p_account  := l_acc;
      p_currency := l_cur;

      p_log.info(
         p_message_text => 'Счёт заведён: ' || l_acc || '/' || l_cur || ' (rezerv=' || l_rezerv || ')',
         p_action_code  => 'acc_create'
      );

      -- 3. Пункт 3 ТЗ: Простановка КИГ на счёт (через ФПЗ MIEDO.202.ACC.KIG или по умолчанию)
      DECLARE
         l_acc_kig_str  VARCHAR2(4000);
         l_use_def_kig  BOOLEAN := FALSE;
      BEGIN
         BEGIN
            l_acc_kig_str := AC.Get_Value2(
               cDefint  => cFps_Acc_Kig,
               tabParam => AC.T_TabParameter(
                  l_acc,
                  l_cur,
                  TO_CHAR(p_icusnum),
                  TO_CHAR(p_item.ITM_ID),
                  NVL(p_item.AGREEMENT_TYPE, ''),
                  TO_CHAR(l_rezerv)
               )
            );

            IF l_acc_kig_str IS NULL OR TRIM(l_acc_kig_str) IS NULL THEN
               l_use_def_kig := TRUE;
            ELSE
               l_kig_err := apply_Kig_String(
                  p_kig_str => l_acc_kig_str,
                  p_target  => 'ACC',
                  p_acc     => l_acc,
                  p_cur     => l_cur
               );
               IF l_kig_err IS NOT NULL THEN
                  RETURN failure_Result(
                     p_code => 'MI_0202_ACC_KIG_FAILED',
                     p_info => l_kig_err
                  );
               END IF;
            END IF;
         EXCEPTION
            WHEN OTHERS THEN
               IF is_Fps_Missing_Err(SQLERRM) THEN
                  l_use_def_kig := TRUE;
                  p_log.info(
                     p_message_text => 'ФПЗ ' || cFps_Acc_Kig || ' не настроена ? проставляем КИГ по умолчанию',
                     p_action_code  => 'acc_kig'
                  );
               ELSE
                  RETURN failure_Result(
                     p_code    => 'MI_0202_ACC_KIG_FPS_ERROR',
                     p_info    => 'Ошибка вызова ФПЗ КИГ счёта: ' || SQLERRM,
                     p_details => TO_CLOB(SQLERRM)
                  );
               END IF;
         END;

         -- Fallback по умолчанию, если ФПЗ MIEDO.202.ACC.KIG не настроена
         IF l_use_def_kig THEN
            IF l_rezerv = 1 THEN
               l_kig_err := ACCOUNT2.ins_acc_catnum(
                  pAcc => l_acc,
                  pCur => l_cur,
                  pCat => cCat_Account,
                  pGrp => cGrp_Auto_Open
               );
               IF l_kig_err IS NOT NULL THEN
                  RETURN failure_Result(
                     p_code => 'MI_0202_KIG_194_FAILED',
                     p_info => 'Ошибка простановки КИГ 3/194: ' || l_kig_err
                  );
               END IF;
            END IF;

            l_product_grp := CASE WHEN l_is_deposit THEN cGrp_Soc_Deposit ELSE cGrp_Soc_Account END;

            l_kig_err := ACCOUNT2.ins_acc_catnum(
               pAcc => l_acc,
               pCur => l_cur,
               pCat => cCat_Account,
               pGrp => l_product_grp
            );
            IF l_kig_err IS NOT NULL THEN
               RETURN failure_Result(
                  p_code => 'MI_0202_KIG_PRODUCT_FAILED',
                  p_info => 'Ошибка простановки КИГ ' || cCat_Account || '/' || l_product_grp || ': ' || l_kig_err
               );
            END IF;
         END IF;

         -- Гарантируем наличие КИГ 3/194 при заведении счёта в состоянии ?Зарезервирован?
         IF l_rezerv = 1 THEN
            l_kig_err := ACCOUNT2.ins_acc_catnum(
               pAcc => l_acc,
               pCur => l_cur,
               pCat => cCat_Account,
               pGrp => cGrp_Auto_Open
            );
            IF l_kig_err IS NOT NULL THEN
               RETURN failure_Result(
                  p_code => 'MI_0202_KIG_194_FAILED',
                  p_info => 'Ошибка простановки КИГ 3/194: ' || l_kig_err
               );
            END IF;
         END IF;
      END;

      -- Если из ФПЗ MIEDO.202.ACC.PARAMS передан ID тарифной схемы РКО ? привязываем её
      IF l_schema_id IS NOT NULL THEN
         ACCOUNT2.Parse_RKO_Schema(
            p_account  => l_acc,
            p_currency => l_cur,
            p_schema   => l_schema_id
         );
      END IF;

      -- 4. Пункт 4 ТЗ: Привязка тарифов к социальному счёту через ФПЗ MIEDO.202.ACC.TARIFF
      BEGIN
         l_post_res := AC.Get_Value2(
            cDefint  => cFps_Acc_Tariff,
            tabParam => AC.T_TabParameter(
               l_acc,
               l_cur,
               TO_CHAR(p_icusnum),
               TO_CHAR(p_item.ITM_ID),
               NVL(p_item.AGREEMENT_TYPE, ''),
               NVL(l_tariff_id, '')
            )
         );

         IF l_post_res IS NOT NULL AND UPPER(SUBSTR(TRIM(l_post_res), 1, 3)) = 'ERR' THEN
            RETURN failure_Result(
               p_code => 'MI_0202_TARIFF_REJECTED',
               p_info => 'Ошибка привязки тарифа: ' || LTRIM(SUBSTR(TRIM(l_post_res), 4), ': ')
            );
         END IF;
      EXCEPTION
         WHEN OTHERS THEN
            IF is_Fps_Missing_Err(SQLERRM) THEN
               p_log.info(
                  p_message_text => 'ФПЗ ' || cFps_Acc_Tariff || ' не настроена ? привязка тарифа через ФПЗ пропущена',
                  p_action_code  => 'acc_tariff'
               );
            ELSE
               RETURN failure_Result(
                  p_code    => 'MI_0202_TARIFF_FPS_ERROR',
                  p_info    => 'Ошибка вызова ФПЗ привязки тарифа: ' || SQLERRM,
                  p_details => TO_CLOB(SQLERRM)
               );
            END IF;
      END;

      -- 5. Пункт 5 ТЗ: Привязка отчёта к социальному счёту через ФПЗ MIEDO.202.ACC.REPORT
      BEGIN
         l_post_res := AC.Get_Value2(
            cDefint  => cFps_Acc_Report,
            tabParam => AC.T_TabParameter(
               l_acc,
               l_cur,
               TO_CHAR(p_icusnum),
               TO_CHAR(p_item.ITM_ID),
               NVL(p_item.AGREEMENT_TYPE, ''),
               NVL(l_report_id, '')
            )
         );

         IF l_post_res IS NOT NULL AND UPPER(SUBSTR(TRIM(l_post_res), 1, 3)) = 'ERR' THEN
            RETURN failure_Result(
               p_code => 'MI_0202_REPORT_REJECTED',
               p_info => 'Ошибка привязки отчёта: ' || LTRIM(SUBSTR(TRIM(l_post_res), 4), ': ')
            );
         END IF;
      EXCEPTION
      WHEN OTHERS THEN
         IF is_Fps_Missing_Err(SQLERRM) THEN
            p_log.info(
               p_message_text => 'ФПЗ ' || cFps_Acc_Report || ' не настроена ? привязка отчёта через ФПЗ пропущена',
               p_action_code  => 'acc_report'
            );
         ELSE
            RETURN failure_Result(
               p_code    => 'MI_0202_REPORT_FPS_ERROR',
               p_info    => 'Ошибка вызова ФПЗ привязки отчёта: ' || SQLERRM,
               p_details => TO_CLOB(SQLERRM)
            );
         END IF;
      END;

      RETURN success_Result(
         p_code => 'MI_0202_ACC_OPENED',
         p_info => 'Открыт счёт ' || l_acc || '/' || l_cur
      );
   END open_Social_Product;
   */
   
   FUNCTION render_Notification_Text (
      p_template       IN VARCHAR2,
      p_item           IN MI_0202%ROWTYPE,
      p_person         IN MI_PERSON%ROWTYPE,
      p_reject_reason  IN VARCHAR2 DEFAULT NULL,
      p_extra_json     IN VARCHAR2 DEFAULT NULL
   )
      RETURN VARCHAR2
   IS
      l_text          VARCHAR2(32767) := p_template;
      l_client_name   VARCHAR2(200);
      l_bank_name     VARCHAR2(500);
      l_dog_num       VARCHAR2(100);
      l_dog_date      VARCHAR2(20);
      l_dog_end_date  VARCHAR2(20);
      l_prc_acc       VARCHAR2(30);
      l_date_10d      VARCHAR2(20);

      l_ext_sum       VARCHAR2(50);
      l_ext_rate      VARCHAR2(50);
      l_ext_new_rate  VARCHAR2(50);
      l_ext_concl_dt  VARCHAR2(20);
      l_ext_end_dt    VARCHAR2(20);
      l_ext_new_end   VARCHAR2(20);
      l_ext_prol_dt   VARCHAR2(20);
      l_ext_chg_dt    VARCHAR2(20);
      l_ext_ret_acc   VARCHAR2(30);
      l_ext_tariff    VARCHAR2(250);
   BEGIN
      IF l_text IS NULL THEN
         RETURN NULL;
      END IF;

      l_client_name := TRIM(
         NVL(p_person.FIRST_NAME, '') ||
         CASE WHEN p_person.MIDDLE_NAME IS NOT NULL THEN ' ' || p_person.MIDDLE_NAME ELSE '' END
      );

      l_bank_name := NVL(NULLIF(MI_prp.get_Wsp_Property(202, 'BANK_NAME', ''), ''), 'Банк');

      -- 3. Данные договора вклада из QDG (если есть DOG_ID)
      IF p_item.DOG_ID IS NOT NULL THEN
         BEGIN
            SELECT TO_CHAR(q.IQDGNUM),
                   TO_CHAR(q.DQDGBEG, 'DD.MM.YYYY'),
                   TO_CHAR(q.DQDGEND, 'DD.MM.YYYY'),
                   TO_CHAR(q.DQDGPODP + 10, 'DD.MM.YYYY'),
                   q.CQDGACCPRCOUT
              INTO l_dog_num,
                   l_dog_date,
                   l_dog_end_date,
                   l_date_10d,
                   l_prc_acc
              FROM QDG q
             WHERE q.IQDGIDENT = p_item.DOG_ID;
         EXCEPTION
            WHEN OTHERS THEN
               NULL;
         END;
      END IF;

      -- Если номера договора/дат ещё нет в QDG (например, для счёта или неподписанного договора)
      l_dog_num  := NVL(l_dog_num, NVL(p_item.ACC_NUM, p_item.ORDER_ID));
      l_dog_date := NVL(l_dog_date, TO_CHAR(CAST(p_item.CREATED_AT AS DATE), 'DD.MM.YYYY'));
      l_date_10d := NVL(l_date_10d, TO_CHAR(CAST(p_item.CREATED_AT AS DATE) + 10, 'DD.MM.YYYY'));

      IF p_extra_json IS NOT NULL AND is_Json_Object(TO_CLOB(p_extra_json)) THEN
         SELECT JSON_VALUE(p_extra_json, '$.sum'           RETURNING VARCHAR2(50)  NULL ON ERROR),
                JSON_VALUE(p_extra_json, '$.rate'          RETURNING VARCHAR2(50)  NULL ON ERROR),
                JSON_VALUE(p_extra_json, '$.new_rate'      RETURNING VARCHAR2(50)  NULL ON ERROR),
                JSON_VALUE(p_extra_json, '$.conclude_date' RETURNING VARCHAR2(20)  NULL ON ERROR),
                JSON_VALUE(p_extra_json, '$.end_date'      RETURNING VARCHAR2(20)  NULL ON ERROR),
                JSON_VALUE(p_extra_json, '$.new_end_date'  RETURNING VARCHAR2(20)  NULL ON ERROR),
                JSON_VALUE(p_extra_json, '$.prolong_date'  RETURNING VARCHAR2(20)  NULL ON ERROR),
                JSON_VALUE(p_extra_json, '$.change_date'   RETURNING VARCHAR2(20)  NULL ON ERROR),
                JSON_VALUE(p_extra_json, '$.return_acc'    RETURNING VARCHAR2(30)  NULL ON ERROR),
                JSON_VALUE(p_extra_json, '$.new_tariff'    RETURNING VARCHAR2(250) NULL ON ERROR)
           INTO l_ext_sum, l_ext_rate, l_ext_new_rate, l_ext_concl_dt,
                l_ext_end_dt, l_ext_new_end, l_ext_prol_dt, l_ext_chg_dt,
                l_ext_ret_acc, l_ext_tariff
           FROM dual;
      END IF;

      l_text := REPLACE(l_text, '(Номер_Заявки)',         NVL(p_item.ORDER_ID, ''));
      l_text := REPLACE(l_text, '(Дата_Заявки)',          TO_CHAR(CAST(p_item.CREATED_AT AS DATE), 'DD.MM.YYYY'));
      l_text := REPLACE(l_text, '(Имя_Отчество)',         NVL(l_client_name, 'Клиент'));
      l_text := REPLACE(l_text, '(Наименование_Банка)',   l_bank_name);
      l_text := REPLACE(l_text, '(Номер_Договора)',       NVL(l_dog_num, ''));
      l_text := REPLACE(l_text, '(Дата_Договора)',        NVL(l_dog_date, ''));
      l_text := REPLACE(l_text, '(Номер_Счета)',          NVL(p_item.ACC_NUM, ''));
      l_text := REPLACE(l_text, '(Номер_Счета_Вклада)',   NVL(p_item.ACC_NUM, ''));
      l_text := REPLACE(l_text, '(Дата_10_Дней)',         NVL(l_date_10d, ''));
      l_text := REPLACE(l_text, '(Сумма_Вклада)',         NVL(l_ext_sum, ''));
      l_text := REPLACE(l_text, '(Ставка)',               NVL(l_ext_rate, ''));
      l_text := REPLACE(l_text, '(Новая_Ставка)',         NVL(l_ext_new_rate, ''));
      l_text := REPLACE(l_text, '(Дата_Заключения)',      NVL(l_ext_concl_dt, TO_CHAR(SYSDATE, 'DD.MM.YYYY')));
      l_text := REPLACE(l_text, '(Дата_Окончания)',       NVL(NVL(l_ext_end_dt, l_dog_end_date), ''));
      l_text := REPLACE(l_text, '(Новая_Дата_Окончания)', NVL(l_ext_new_end, ''));
      l_text := REPLACE(l_text, '(Дата_Продления)',       NVL(l_ext_prol_dt, TO_CHAR(SYSDATE, 'DD.MM.YYYY')));
      l_text := REPLACE(l_text, '(Дата_Изменения)',       NVL(l_ext_chg_dt, ''));
      l_text := REPLACE(l_text, '(Счет_Процентов)',       NVL(l_prc_acc, ''));
      l_text := REPLACE(l_text, '(Счет_Возврата)',        NVL(NVL(l_ext_ret_acc, l_prc_acc), ''));
      l_text := REPLACE(l_text, '(Новый_Тариф)',          NVL(l_ext_tariff, ''));
      l_text := REPLACE(l_text, '(Причина_Отказа)',       NVL(p_reject_reason, NVL(DBMS_LOB.SUBSTR(p_item.CRES_INFO, 1000, 1), 'Отказ Банка')));

      RETURN SUBSTR(l_text, 1, 2000);
   END render_Notification_Text;

   FUNCTION send_Notification_Impl (
      p_type_cd        IN MI_0202_NTM.TYPE_CD%TYPE,
      p_inum           IN MI_0202_NTM.INUM%TYPE,
      p_itm_id         IN MI_0202.ITM_ID%TYPE     DEFAULT NULL,
      p_dog_id         IN MI_0202.DOG_ID%TYPE     DEFAULT NULL,
      p_acc_num        IN MI_0202.ACC_NUM%TYPE    DEFAULT NULL,
      p_reject_reason  IN VARCHAR2                DEFAULT NULL,
      p_extra_json     IN VARCHAR2                DEFAULT NULL
   )
      RETURN MI_ResultCtx.exec_Result_t
   IS
      PRAGMA AUTONOMOUS_TRANSACTION;

      l_target_itm_id  MI_0202.ITM_ID%TYPE := p_itm_id;
      l_item           MI_0202%ROWTYPE;
      l_person         MI_PERSON%ROWTYPE;
      l_links          P2A_Row_List_t;
      l_addresses      Address_Row_List_t;

      l_ntf_row        MI_0202_NTM%ROWTYPE;
      l_use_full       BOOLEAN;
      l_raw_tpl        VARCHAR2(2000);
      l_msg_text       VARCHAR2(2000);
      l_event_code     VARCHAR2(30);

      l_rsp_res        MI_ResultCtx.exec_Result_t;
      l_ready_res      MI_ResultCtx.exec_Result_t;
      l_rsp_id         MI_RSP.RSP_ID%TYPE;
      l_rsp_payload    CLOB;

      l_log            MI_Logger_T := g_log;
      l_result         MI_ResultCtx.exec_Result_t;
      l_mbus_res       MI_ResultCtx.exec_Result_t;

   BEGIN
      IF l_target_itm_id IS NULL AND p_dog_id IS NOT NULL THEN
         SELECT MAX(ITM_ID)
           INTO l_target_itm_id
           FROM MI_0202
          WHERE DOG_ID = p_dog_id;
      END IF;

      IF l_target_itm_id IS NULL AND p_acc_num IS NOT NULL THEN
         SELECT MAX(ITM_ID)
           INTO l_target_itm_id
           FROM MI_0202
          WHERE ACC_NUM = p_acc_num;
      END IF;

      IF l_target_itm_id IS NULL THEN
         ROLLBACK;
         RETURN log_And_Fail(
            p_log         => l_log,
            p_code        => 'MI_0202_NTM_ITEM_NOT_FOUND',
            p_info        => 'Не найдена заявка MI_0202 для отправки уведомления (type=' || p_type_cd || ', inum=' || p_inum
                             || ', dog_id=' || NVL(TO_CHAR(p_dog_id), 'NULL') || ', acc_num=' || NVL(p_acc_num, 'NULL') || ')',
            p_action_code => 'notify'
         );
      END IF;

      get_Item_Row(
         p_itm_id    => l_target_itm_id,
         p_item      => l_item,
         p_person    => l_person,
         p_links     => l_links,
         p_addresses => l_addresses
      );

      l_log.context(
         p_inf_id  => cInf_Id,
         p_req_id  => l_item.REQ_ID,
         p_itm_id  => l_target_itm_id,
         p_icusnum => l_item.ICUSNUM
      );

      BEGIN
         SELECT *
           INTO l_ntf_row
           FROM MI_0202_NTM
          WHERE TYPE_CD = p_type_cd
            AND INUM    = p_inum;
      EXCEPTION
         WHEN NO_DATA_FOUND THEN
            ROLLBACK;
            RETURN log_And_Fail(
               p_log         => l_log,
               p_code        => 'MI_0202_NTM_TEMPLATE_NOT_FOUND',
               p_info        => 'Не найден шаблон уведомления в MI_0202_NTM для TYPE_CD=' || p_type_cd || ', INUM=' || p_inum,
               p_action_code => 'notify',
               p_icusnum     => l_item.ICUSNUM,
               p_acc         => l_item.ACC_NUM
            );
      END;

      l_use_full := MI_Utils.to_Bool(MI_prp.get_Wsp_Property(202, 'NTF_USE_FULL_TEXT', 'false'));
      l_raw_tpl  := CASE WHEN l_use_full THEN l_ntf_row.TEXT_EXT ELSE l_ntf_row.TEXT END;

      l_msg_text := render_Notification_Text(
         p_template      => l_raw_tpl,
         p_item          => l_item,
         p_person        => l_person,
         p_reject_reason => p_reject_reason,
         p_extra_json    => p_extra_json
      );

      l_event_code := TRIM(p_type_cd) || '_' || TO_CHAR(p_inum);

      l_log.info(
         p_message_text => 'Формирование уведомления ' || l_event_code || ' (ntf_cd=' || l_ntf_row.NTF_CD || ', full=' || CASE WHEN l_use_full THEN 'Y' ELSE 'N' END || ')',
         p_action_code  => 'notify',
         p_details_text => TO_CLOB(l_msg_text)
      );

      l_rsp_payload := TO_CLOB(
         '{'
         || '"event_code":' || json_String(l_event_code)
         || ',"ntf_cd":'    || json_String(TRIM(l_ntf_row.NTF_CD))
         || ',"order_id":'  || json_String(l_item.ORDER_ID)
         || ',"dog_id":'    || CASE WHEN l_item.DOG_ID IS NULL THEN 'null' ELSE TO_CHAR(l_item.DOG_ID, 'TM9') END
         || ',"acc_num":'   || json_String(l_item.ACC_NUM)
         || ',"comment":'   || json_String(l_msg_text)
         || '}'
      );

      l_rsp_res := MI_Response_Api.create_Response(
         p_req_id      => l_item.REQ_ID,
         p_itm_id      => l_target_itm_id,
         p_category_cd => TRIM(l_ntf_row.NTF_CD),
         p_result_code => l_event_code,
         p_result_info => l_msg_text,
         p_payload     => l_rsp_payload
      );

      IF MI_ResultCtx.is_Failed(l_rsp_res) THEN
         ROLLBACK;
         RETURN failure_From_Cause(
            p_code  => 'MI_0202_NTM_CREATE_RSP_FAILED',
            p_info  => 'Ошибка создания ответа в MI_Response_Api для уведомления ' || l_event_code,
            p_cause => l_rsp_res
         );
      END IF;

      l_rsp_id := MI_ResultCtx.result_Number(p_result => l_rsp_res, p_name => 'rsp_id');

      l_ready_res := MI_Response_Api.to_Ready(p_rsp_id => l_rsp_id);

      IF MI_ResultCtx.is_Failed(l_ready_res) THEN
         ROLLBACK;
         RETURN failure_From_Cause(
            p_code  => 'MI_0202_NTM_READY_FAILED',
            p_info  => 'Ошибка перевода уведомления rsp_id=' || l_rsp_id || ' в статус READY',
            p_cause => l_ready_res
         );
      END IF;

      COMMIT;

      l_log.info(
         p_message_text => 'Уведомление ' || l_event_code || ' поставлено в очередь READY: rsp_id=' || l_rsp_id || ', отправка через MI_mbus.send_Response',
         p_action_code  => 'notify'
      );

      -- Отправляем готовое READY-уведомление в шину сообщений
      MI_mbus.send_Response(
         p_rsp_id => l_rsp_id,
         p_result => l_mbus_res
      );

      IF MI_ResultCtx.is_Failed(l_mbus_res) THEN
         l_result := log_And_Fail(
            p_log         => l_log,
            p_code        => 'MI_0202_NTM_MBUS_SEND_FAILED',
            p_info        => 'Ошибка отправки в шину MI_mbus.send_Response: [' || l_mbus_res.result_code || '] ' || l_mbus_res.result_info,
            p_action_code => 'notify',
            p_icusnum     => l_item.ICUSNUM,
            p_acc         => l_item.ACC_NUM,
            p_details     => l_mbus_res.result_details
         );
         COMMIT;
         RETURN l_result;
      END IF;

      l_log.info(
         p_message_text => 'Уведомление ' || l_event_code || ' отправлено в шину (MI_mbus): rsp_id=' || l_rsp_id,
         p_action_code  => 'notify'
      );

      COMMIT;

      l_result := success_Result(
         p_code   => 'MI_0202_NTM_SENT',
         p_info   => 'Уведомление ' || l_event_code || ' сформировано и отправлено (rsp_id=' || l_rsp_id || ')',
         p_req_id => l_item.REQ_ID,
         p_itm_id => l_target_itm_id
      );
      MI_ResultCtx.put_Number(l_result, 'rsp_id', l_rsp_id);

      RETURN l_result;

   EXCEPTION
      WHEN OTHERS THEN
         ROLLBACK;
         l_result := log_And_Fail(
            p_log         => l_log,
            p_code        => 'MI_0202_NTM_UNEXPECTED_ERROR',
            p_info        => 'Непредвиденная ошибка при формировании уведомления: ' || SQLERRM,
            p_action_code => 'notify',
            p_details     => TO_CLOB(DBMS_UTILITY.FORMAT_ERROR_BACKTRACE)
         );
         COMMIT;
         RETURN l_result;
   END send_Notification_Impl;

   PROCEDURE send_Notification (
      p_type_cd        IN  MI_0202_NTM.TYPE_CD%TYPE,
      p_inum           IN  MI_0202_NTM.INUM%TYPE,
      p_itm_id         IN  MI_0202.ITM_ID%TYPE     DEFAULT NULL,
      p_dog_id         IN  MI_0202.DOG_ID%TYPE     DEFAULT NULL,
      p_acc_num        IN  MI_0202.ACC_NUM%TYPE    DEFAULT NULL,
      p_reject_reason  IN  VARCHAR2                DEFAULT NULL,
      p_extra_json     IN  VARCHAR2                DEFAULT NULL,
      p_rsp_id         OUT MI_RSP.RSP_ID%TYPE,
      p_ret_code       OUT NUMBER,
      p_ret_info       OUT VARCHAR2
   )
   IS
      l_res MI_ResultCtx.exec_Result_t;
   BEGIN
      p_rsp_id   := NULL;
      p_ret_code := RET_FAIL;
      p_ret_info := NULL;

      l_res := send_Notification_Impl(
         p_type_cd       => p_type_cd,
         p_inum          => p_inum,
         p_itm_id        => p_itm_id,
         p_dog_id        => p_dog_id,
         p_acc_num       => p_acc_num,
         p_reject_reason => p_reject_reason,
         p_extra_json    => p_extra_json
      );

      p_rsp_id := MI_ResultCtx.result_Number(p_result => l_res, p_name => 'rsp_id');

      MI_ResultCtx.export_Jdbc_Result(
         p_result       => l_res,
         p_success_code => RET_OK,
         p_failure_code => RET_FAIL,
         p_ret_code     => p_ret_code,
         p_ret_info     => p_ret_info
      );
   END send_Notification;

   /*
      Полный цикл обработки заявления 0202:
      1. Проверка вида договора (счёт или вклад)
      2. Проверка / поиск / создание клиента в АБС и привязка icusnum
      3. Проверка отсутствия у клиента второго счёта/вклада с той же категорией (3/192 или 3/193)
      4. Дополнительные проверки по справочникам
      5. Вилка: открытие социального счёта (open_Social_Account) или социального вклада (open_Social_Deposit)
      6. Вызов финальной ФПЗ MIEDO.202.CHECK (если настроена)
   */
   FUNCTION process_Social_Account_Request (
      p_itm_id IN MI_0202.ITM_ID%TYPE,
      p_log    IN OUT NOCOPY MI_Logger_T
   )
      RETURN MI_ResultCtx.exec_Result_t
   IS
      l_item         MI_0202%ROWTYPE;
      l_person       MI_PERSON%ROWTYPE;
      l_links        P2A_Row_List_t;
      l_addresses    Address_Row_List_t;

      l_agr_lower    VARCHAR2(200);
      l_product_type VARCHAR2(20); -- 'ACCOUNT' или 'DEPOSIT'
      l_target_grp   NUMBER;
      l_dup_cnt      NUMBER;

      l_step_res     MI_ResultCtx.exec_Result_t;
      l_icusnum      CUS.ICUSNUM%TYPE;
      l_account      ACC.CACCACC%TYPE;
      l_currency     ACC.CACCCUR%TYPE;
      l_fps_result   VARCHAR2(4000);
   BEGIN
      get_Item_Row(
         p_itm_id    => p_itm_id,
         p_item      => l_item,
         p_person    => l_person,
         p_links     => l_links,
         p_addresses => l_addresses
      );

      p_log.context(
         p_inf_id => cInf_Id,
         p_req_id => l_item.REQ_ID,
         p_itm_id => p_itm_id
      );

      -- Шаг 1: Определяем и валидируем тип продукта в заявке (либо счёт, либо вклад)
      l_agr_lower := LOWER(TRIM(NVL(l_item.AGREEMENT_TYPE, '')));

      IF INSTR(l_agr_lower, 'вклад') > 0 OR INSTR(l_agr_lower, 'deposit') > 0 THEN
         l_product_type := 'DEPOSIT';
         l_target_grp   := cGrp_Soc_Deposit; -- 193
      ELSIF INSTR(l_agr_lower, 'счет') > 0 OR INSTR(l_agr_lower, 'счёт') > 0 OR INSTR(l_agr_lower, 'account') > 0 THEN
         l_product_type := 'ACCOUNT';
         l_target_grp   := cGrp_Soc_Account; -- 192
      ELSE
         RETURN log_And_Fail(
            p_log         => p_log,
            p_code        => 'MI_0202_UNKNOWN_PRODUCT_TYPE',
            p_info        => 'Не удалось однозначно определить продукт (социальный счёт или вклад): ' || NVL(l_item.AGREEMENT_TYPE, 'не указан'),
            p_action_code => 'validate_product'
         );
      END IF;

      p_log.info(
         p_message_text => 'Старт обработки заявления 0202: product_type=' || l_product_type
                           || ', agreement_type=[' || NVL(l_item.AGREEMENT_TYPE, 'NULL') || ']'
                           || ', kind=[' || NVL(l_item.KIND, 'NULL') || ']'
                           || ', order_id=' || NVL(l_item.ORDER_ID, 'NULL'),
         p_action_code  => 'validate_product'
      );

      -- Шаг 2: Поиск или заведение клиента
      l_step_res := resolve_Or_Create_Customer(
         p_itm_id         => p_itm_id,
         p_person         => l_person,
         p_links          => l_links,
         p_addresses      => l_addresses,
         p_agreement_type => l_item.AGREEMENT_TYPE,
         p_icusnum        => l_icusnum,
         p_log            => p_log
      );

      IF MI_ResultCtx.is_Failed(l_step_res) THEN
         RETURN l_step_res;
      END IF;

      -- Фиксируем привязку клиента АБС в MI_0202 и MI_PERSON
      UPDATE MI_0202
         SET ICUSNUM = l_icusnum
       WHERE ITM_ID  = p_itm_id;

      IF l_person.PERSON_ID IS NOT NULL AND l_person.ICUSNUM IS NULL THEN
         UPDATE MI_PERSON
            SET ICUSNUM   = l_icusnum
          WHERE PERSON_ID = l_person.PERSON_ID;
      END IF;

      p_log.context(
         p_inf_id  => cInf_Id,
         p_req_id  => l_item.REQ_ID,
         p_itm_id  => p_itm_id,
         p_icusnum => l_icusnum
      );

      -- Шаг 3: Проверка отсутствия у клиента второго счёта/вклада с той же категорией (3/192 или 3/193)
      SELECT COUNT(1)
        INTO l_dup_cnt
        FROM ACC a
        JOIN GAC g
          ON g.CGACACC = a.CACCACC
         AND g.CGACCUR = a.CACCCUR
       WHERE a.IACCCUS = l_icusnum
         AND a.CACCPRIZN IN ('О', 'З')
         AND g.IGACCAT = cCat_Account
         AND g.IGACNUM = l_target_grp;

      IF l_dup_cnt > 0 THEN
         RETURN log_And_Fail(
            p_log         => p_log,
            p_code        => 'MI_0202_DUPLICATE_PRODUCT',
            p_info        => 'У клиента уже имеется действующий или зарезервированный ' ||
                             CASE WHEN l_product_type = 'DEPOSIT' THEN 'социальный вклад' ELSE 'социальный счёт' END,
            p_action_code => 'duplicate_check',
            p_icusnum     => l_icusnum
         );
      END IF;

      p_log.info(
         p_message_text => 'Проверка дублей пройдена: у клиента ' || l_icusnum || ' нет активных/зарезервированных продуктов категории ' || cCat_Account || '/' || l_target_grp,
         p_action_code  => 'duplicate_check'
      );

      -- Шаг 4: Дополнительные проверки клиента по справочникам
      l_step_res := run_Additional_Dict_Check(
         p_itm_id         => p_itm_id,
         p_icusnum        => l_icusnum,
         p_agreement_type => l_item.AGREEMENT_TYPE,
         p_log            => p_log
      );

      IF MI_ResultCtx.is_Failed(l_step_res) THEN
         RETURN l_step_res;
      END IF;

      -- Шаг 5: Вилка открытия продукта (Социальный счёт или Социальный вклад)
      IF l_product_type = 'DEPOSIT' THEN
         l_step_res := open_Social_Deposit(
            p_item     => l_item,
            p_icusnum  => l_icusnum,
            p_account  => l_account,
            p_currency => l_currency,
            p_log      => p_log
         );
      ELSE
         l_step_res := open_Social_Account(
            p_item     => l_item,
            p_person   => l_person,
            p_icusnum  => l_icusnum,
            p_account  => l_account,
            p_currency => l_currency,
            p_log      => p_log
         );
      END IF;

      IF MI_ResultCtx.is_Failed(l_step_res) THEN
         RETURN l_step_res;
      END IF;

      -- Шаг 6: Вызов базовой ФПЗ MIEDO.202.CHECK (если она заведена в справочнике ФПЗ)
      BEGIN
         l_fps_result := call_Fps_Check(p_itm_id);

         p_log.info(
            p_message_text => 'Ответ финальной ФПЗ ' || cFps_Check || ': [' || NVL(l_fps_result, 'NULL') || ']',
            p_action_code  => 'fps_check'
         );

         IF l_fps_result IS NOT NULL AND UPPER(SUBSTR(TRIM(l_fps_result), 1, 2)) NOT IN ('OK', 'ОК') THEN
            RETURN log_And_Fail(
               p_log         => p_log,
               p_code        => 'MI_0202_FPS_REJECTED',
               p_info        => l_fps_result,
               p_action_code => 'fps_check',
               p_icusnum     => l_icusnum,
               p_acc         => l_account,
               p_details     => TO_CLOB('definition=' || cFps_Check)
            );
         END IF;
      EXCEPTION
         WHEN OTHERS THEN
            IF is_Fps_Missing_Err(SQLERRM) THEN
               p_log.info(
                  p_message_text => 'Базовая ФПЗ ' || cFps_Check || ' не настроена ? шаг пропущен',
                  p_action_code  => 'fps_check'
               );
            ELSE
               RETURN log_And_Fail(
                  p_log         => p_log,
                  p_code        => 'MI_0202_FPS_FAILED',
                  p_info        => 'Ошибка вызова ФПЗ ' || cFps_Check || ': ' || SQLERRM,
                  p_action_code => 'fps_check',
                  p_icusnum     => l_icusnum,
                  p_acc         => l_account,
                  p_details     => TO_CLOB(SQLERRM)
               );
            END IF;
      END;

      RETURN success_Result(
         p_code   => 'MI_0202_APPLIED',
         p_info   => 'OK; Клиент=' || l_icusnum || '; Счет=' || l_account || '/' || l_currency,
         p_req_id => l_item.REQ_ID,
         p_itm_id => p_itm_id
      );
   END process_Social_Account_Request;


   /* */
   PROCEDURE apply_Request (
      p_message_uuid           IN  MI_REQ.MESSAGE_UUID%TYPE,
      p_original_request_uuid  IN  MI_REQ.ORIGINAL_REQ_UUID%TYPE,
      p_correlation_id         IN  MI_REQ.CORRELATION_ID%TYPE,
      p_request_time           IN  TIMESTAMP WITH TIME ZONE,
      p_payload_text           IN  CLOB,

      p_req_id                 OUT MI_REQ.REQ_ID%TYPE,
      p_itm_id                 OUT MI_0202.ITM_ID%TYPE,
      p_ret_code               OUT NUMBER,
      p_ret_info               OUT VARCHAR2
   )
   IS
      l_request_result      MI_ResultCtx.exec_Result_t;
      l_item_result         MI_ResultCtx.exec_Result_t;
      l_result              MI_ResultCtx.exec_Result_t;
      l_ntf_result          MI_ResultCtx.exec_Result_t;

      l_req_id              MI_REQ.REQ_ID%TYPE;
      l_itm_id              MI_0202.ITM_ID%TYPE;
      l_fps_result          VARCHAR2(4000);
      l_agr_type            MI_0202.AGREEMENT_TYPE%TYPE;
      l_ntf_type_cd         MI_0202_NTM.TYPE_CD%TYPE;
      l_error_code          MI_0202.ERROR_CODE%TYPE;
      l_reject_reason       VARCHAR2(2000);

      l_savepoint_name      DCL.T_Name;
      l_biz_savepoint_name  DCL.T_Name;
      l_item_created        BOOLEAN := FALSE;
      l_phase               VARCHAR2(30) := 'validate';
      l_sqlcode             PLS_INTEGER;
      l_sqlerrm             VARCHAR2(2000);

      l_log                 MI_Logger_T := g_log;
   BEGIN
      p_req_id   := NULL;
      p_itm_id   := NULL;
      p_ret_code := RET_FAIL;
      p_ret_info := NULL;

      l_log.context(
         p_inf_id         => cInf_Id,
         p_correlation_id => p_correlation_id
      );

      IF NOT MI_Utils.is_Uuid(p_message_uuid) THEN
         l_result := failure_Result('MI_0202_INVALID_MESSAGE_UUID', 'p_message_uuid is invalid');
      ELSIF NOT MI_Utils.is_Uuid(p_original_request_uuid) THEN
         l_result := failure_Result('MI_0202_INVALID_ORIGINAL_UUID', 'p_original_request_uuid is invalid');
      ELSIF NOT MI_Utils.is_Uuid(p_correlation_id) THEN
         l_result := failure_Result('MI_0202_INVALID_CORRELATION_ID', 'p_correlation_id is invalid');
      ELSIF p_request_time IS NULL THEN
         l_result := failure_Result('MI_0202_INVALID_REQUEST_TIME', 'p_request_time must not be NULL');
      ELSIF NOT is_Json_Object(p_payload_text) THEN
         l_result := failure_Result('MI_0202_INVALID_PAYLOAD', 'p_payload_text must be a strict JSON object');
      ELSE
         l_result := success_Result('MI_0202_VALID', 'MI_0202 request validated');
      END IF;

      IF MI_ResultCtx.is_Failed(l_result) THEN
         MI_ResultCtx.export_Jdbc_Result(
            p_result       => l_result,
            p_success_code => RET_OK,
            p_failure_code => RET_FAIL,
            p_ret_code     => p_ret_code,
            p_ret_info     => p_ret_info
         );
         RETURN;
      END IF;

      MI_Transaction.create_Savepoint( l_savepoint_name );

      l_phase := 'create_request';

      l_request_result :=
         MI_Request_Api.create_Request(
            p_inf_id            => cInf_Id,
            p_correlation_id    => p_correlation_id,
            p_original_req_uuid => p_original_request_uuid,
            p_message_uuid      => p_message_uuid,
            p_status_cd         => MI_Request_Api.STATUS_NEW
         );

      IF MI_ResultCtx.is_Failed(l_request_result) THEN
         l_result :=
            failure_From_Cause(
               p_code  => 'MI_0202_REQUEST_HEADER_FAILED',
               p_info  => 'Не удалось создать MI_REQ для MI_0202',
               p_cause => l_request_result
            );
      ELSE
         l_req_id :=
            MI_ResultCtx.result_Number(
               p_result => l_request_result,
               p_name   => 'req_id'
            );

         IF l_req_id IS NULL THEN
            l_result :=
               failure_From_Cause(
                  p_code  => 'MI_0202_REQ_ID_MISSING',
                  p_info  => 'MI_Request_Api did not return req_id',
                  p_cause => l_request_result
               );
         ELSE
            l_phase := 'create_item';

            l_item_result :=
               create_Item_Impl(
                  p_req_id       => l_req_id,
                  p_payload_text => p_payload_text
               );

            IF MI_ResultCtx.is_Failed(l_item_result) THEN
               l_result :=
                  failure_From_Cause(
                     p_code  => 'MI_0202_ITEM_FAILED',
                     p_info  => 'Не удалось создать item для MI_0202',
                     p_cause => l_item_result
                  );
            ELSE
               l_itm_id :=
                  MI_ResultCtx.result_Number(
                     p_result => l_item_result,
                     p_name   => 'itm_id'
                  );

               IF l_itm_id IS NULL THEN
                  l_result :=
                     failure_From_Cause(
                        p_code  => 'MI_0202_ITM_ID_MISSING',
                        p_info  => 'create_Item did not return itm_id',
                        p_cause => l_item_result
                     );
               ELSE
                  l_item_created := TRUE;

                  MI_Transaction.create_Savepoint( l_biz_savepoint_name );

                  l_phase  := 'process_social_account';
                  l_result := process_Social_Account_Request(
                     p_itm_id => l_itm_id,
                     p_log    => l_log
                  );

                  IF MI_ResultCtx.is_Success(l_result) THEN
                     l_fps_result := l_result.result_info;
                  END IF;
               END IF;
            END IF;
         END IF;
      END IF;

      IF MI_ResultCtx.is_Failed(l_result) THEN

         IF l_item_created THEN
            MI_Transaction.rollback_Savepoint(
               p_name => l_biz_savepoint_name,
               p_log  => l_log
            );

            IF l_result.result_code IN ('MI_0202_CLIENT_NOT_FOUND', 'MI_0202_DICT_CHECK_REJECTED', 'MI_0202_DUPLICATE_PRODUCT', 'MI_0202_UNKNOWN_PRODUCT_TYPE') THEN
               l_error_code := l_result.result_code;
            ELSE
               l_error_code := 'TECH_ERROR';
            END IF;

            l_reject_reason := l_result.result_info;

            UPDATE MI_0202
               SET IRES_CODE  = RET_FAIL,
                   ERROR_CODE = l_error_code,
                   CRES_INFO  = l_reject_reason,
                   TRES_TIME  = SYSTIMESTAMP
             WHERE ITM_ID     = l_itm_id;

            UPDATE MI_REQ
               SET STATUS_CD  = MI_Request_Api.STATUS_DONE
             WHERE REQ_ID     = l_req_id;
         ELSE
            MI_Transaction.rollback_Savepoint(
               p_name => l_savepoint_name,
               p_log  => l_log
            );

            l_req_id := NULL;
            l_itm_id := NULL;
         END IF;
      ELSE
         UPDATE MI_0202
            SET IRES_CODE = RET_OK,
                CRES_INFO = l_fps_result,
                TRES_TIME = SYSTIMESTAMP
          WHERE ITM_ID    = l_itm_id;

         UPDATE MI_REQ
            SET STATUS_CD = MI_Request_Api.STATUS_DONE
          WHERE REQ_ID    = l_req_id;
      END IF;

      p_req_id := l_req_id;
      p_itm_id := l_itm_id;

      MI_ResultCtx.export_Jdbc_Result(
         p_result       => l_result,
         p_success_code => RET_OK,
         p_failure_code => RET_FAIL,
         p_ret_code     => p_ret_code,
         p_ret_info     => p_ret_info
      );

      IF MI_ResultCtx.is_Success(l_result) THEN
         p_ret_info := l_fps_result;

         l_log.context(
            p_inf_id         => cInf_Id,
            p_req_id         => l_req_id,
            p_itm_id         => l_itm_id,
            p_correlation_id => p_correlation_id
         );

         l_log.info(
            p_message_text => 'MI_0202 request applied',
            p_action_code  => 'apply'
         );
      END IF;

      COMMIT;

      IF l_item_created AND l_itm_id IS NOT NULL THEN
         BEGIN
            SELECT AGREEMENT_TYPE
              INTO l_agr_type
              FROM MI_0202
             WHERE ITM_ID = l_itm_id;

            l_ntf_type_cd := CASE
               WHEN INSTR(LOWER(NVL(l_agr_type, '')), 'вклад') > 0
                 OR INSTR(LOWER(NVL(l_agr_type, '')), 'deposit') > 0 THEN 'D'
               ELSE 'A'
            END;

            IF MI_ResultCtx.is_Success(l_result) THEN
               l_ntf_result := send_Notification_Impl(
                  p_type_cd => l_ntf_type_cd,
                  p_inum    => 1,
                  p_itm_id  => l_itm_id
               );
            ELSE
               l_ntf_result := send_Notification_Impl(
                  p_type_cd       => l_ntf_type_cd,
                  p_inum          => 3,
                  p_itm_id        => l_itm_id,
                  p_reject_reason => l_reject_reason
               );
            END IF;

            IF MI_ResultCtx.is_Failed(l_ntf_result) THEN
               l_log.error(
                  p_message_text => 'Не удалось сформировать синхронное уведомление: ' || l_ntf_result.result_info,
                  p_action_code  => 'notify'
               );
            END IF;
         EXCEPTION
            WHEN OTHERS THEN
               l_log.error(
                  p_message_text => 'Ошибка при отправке синхронного уведомления после COMMIT: ' || SQLERRM,
                  p_action_code  => 'notify',
                  p_details_text => TO_CLOB(DBMS_UTILITY.FORMAT_ERROR_BACKTRACE)
               );
         END;
      END IF;

   EXCEPTION
      WHEN MI_Transaction.savepoint_Failed_Exc THEN
         ROLLBACK;
         RAISE;

      WHEN OTHERS THEN
         l_sqlcode := SQLCODE;
         l_sqlerrm := SQLERRM;

         IF l_item_created THEN
            MI_Transaction.rollback_Savepoint( l_biz_savepoint_name, l_log );

            UPDATE MI_0202
               SET IRES_CODE  = RET_FAIL,
                   ERROR_CODE = 'TECH_ERROR',
                   CRES_INFO  = l_sqlerrm,
                   TRES_TIME  = SYSTIMESTAMP
             WHERE ITM_ID     = l_itm_id;

            UPDATE MI_REQ
               SET STATUS_CD  = MI_Request_Api.STATUS_DONE
             WHERE REQ_ID     = l_req_id;

            COMMIT;

            BEGIN
               SELECT AGREEMENT_TYPE INTO l_agr_type FROM MI_0202 WHERE ITM_ID = l_itm_id;
               l_ntf_type_cd := CASE
                  WHEN INSTR(LOWER(NVL(l_agr_type, '')), 'вклад') > 0
                     OR INSTR(LOWER(NVL(l_agr_type, '')), 'deposit') > 0 THEN 'D'
                        ELSE 'A'
               END;
               
               l_ntf_result := send_Notification_Impl(
                  p_type_cd       => l_ntf_type_cd,
                  p_inum          => 3,
                  p_itm_id        => l_itm_id,
                  p_reject_reason => l_sqlerrm
               );
               
               IF MI_ResultCtx.is_Failed(l_ntf_result) THEN
                  l_log.error(
                     p_message_text => 'Не удалось сформировать уведомление о технической ошибке: ' || l_ntf_result.result_info,
                     p_action_code  => 'notify'
                  );
               END IF;
            EXCEPTION
               WHEN OTHERS THEN NULL;
               END;
         ELSE
            ROLLBACK;
            l_req_id := NULL;
            l_itm_id := NULL;
         END IF;
         
         p_req_id   := l_req_id;
         p_itm_id   := l_itm_id;
         p_ret_code := RET_FAIL;
         l_result :=
            MI_ResultCtx.from_Exception(
               p_sqlcode => l_sqlcode,
               p_sqlerrm => l_sqlerrm,
               p_code    => 'MI_0202_APPLY_FAILED',
               p_info    => 'Ошибка применения MI_0202 request',
               p_details => TO_CLOB('phase=' || l_phase)
            );

         MI_ResultCtx.put_Number(l_result, 'ret_code', RET_FAIL);

         MI_ResultCtx.export_Jdbc_Result (
            p_result        => l_result,
            p_success_code  => RET_OK,
            p_failure_code  => RET_FAIL,
            p_ret_code      => p_ret_code,
            p_ret_info      => p_ret_info
         );

         l_log.error(
            p_message_text => 'apply_Request failed',
            p_action_code  => l_phase,
            p_details_text => TO_CLOB(l_sqlerrm)
         );

   END apply_Request;


   /* */
   PROCEDURE apply_Request (
      p_message_uuid           IN  MI_REQ.MESSAGE_UUID%TYPE,
      p_original_request_uuid  IN  MI_REQ.ORIGINAL_REQ_UUID%TYPE,
      p_correlation_id         IN  MI_REQ.CORRELATION_ID%TYPE,
      p_request_time           IN  TIMESTAMP WITH TIME ZONE,
      p_payload_text           IN  CLOB,

      p_ret_code               OUT NUMBER,
      p_ret_info               OUT VARCHAR2
   )
   IS
      l_req_id MI_REQ.REQ_ID%TYPE;
      l_itm_id MI_0202.ITM_ID%TYPE;
   BEGIN
      apply_Request(
         p_message_uuid          => p_message_uuid,
         p_original_request_uuid => p_original_request_uuid,
         p_correlation_id        => p_correlation_id,
         p_request_time          => p_request_time,
         p_payload_text          => p_payload_text,
         p_req_id                => l_req_id,
         p_itm_id                => l_itm_id,
         p_ret_code              => p_ret_code,
         p_ret_info              => p_ret_info
      );
   END apply_Request;


   /* */
   PROCEDURE get_Item_Row (
      p_itm_id    IN  MI_0202.ITM_ID%TYPE,
      p_item      OUT MI_0202%ROWTYPE,
      p_person    OUT MI_PERSON%ROWTYPE,
      p_links     OUT P2A_Row_List_t,
      p_addresses OUT Address_Row_List_t
   )
   IS
   BEGIN
      SELECT *
        INTO p_item
        FROM MI_0202
       WHERE ITM_ID = p_itm_id;

      IF p_item.PERSON_ID IS NOT NULL THEN

         SELECT *
           INTO p_person
           FROM MI_PERSON
          WHERE PERSON_ID = p_item.PERSON_ID;

         SELECT a.*
           BULK COLLECT INTO p_links
           FROM MI_P2A a
           JOIN MI_ADDR ad
             ON ad.ADDR_ID = a.ADDR_ID
          WHERE a.PERSON_ID = p_item.PERSON_ID
            AND ad.ITM_ID = p_item.ITM_ID
          ORDER BY a.ADDR_ID, a.ITYPE;

         SELECT ad.*
           BULK COLLECT INTO p_addresses
           FROM MI_P2A a
           JOIN MI_ADDR ad
             ON ad.ADDR_ID = a.ADDR_ID
          WHERE a.PERSON_ID = p_item.PERSON_ID
            AND ad.ITM_ID = p_item.ITM_ID
          ORDER BY a.ADDR_ID, a.ITYPE;

      END IF;

   END get_Item_Row;


   /* */
   PROCEDURE append_Text (
      p_target IN OUT NOCOPY CLOB,
      p_text   IN            VARCHAR2
   )
   IS
   BEGIN
      IF p_text IS NOT NULL THEN
         DBMS_LOB.WRITEAPPEND(p_target, LENGTH(p_text), p_text);
      END IF;
   END append_Text;


   /* */
   PROCEDURE append_Clob (
      p_target IN OUT NOCOPY CLOB,
      p_value  IN            CLOB
   )
   IS
   BEGIN
      IF p_value IS NOT NULL THEN
         DBMS_LOB.APPEND(p_target, p_value);
      END IF;
   END append_Clob;


   /* */
   PROCEDURE append_Comma (
      p_target IN OUT NOCOPY CLOB,
      p_first  IN OUT NOCOPY BOOLEAN
   )
   IS
   BEGIN
      IF p_first THEN
         p_first := FALSE;
      ELSE
         append_Text(p_target, ',');
      END IF;
   END append_Comma;


   /* */
   PROCEDURE append_String_Value (
      p_target IN OUT NOCOPY CLOB,
      p_value  IN            CLOB
   )
   IS
      l_offset PLS_INTEGER := 1;
      l_chunk  VARCHAR2(4000);
   BEGIN
      IF p_value IS NULL THEN
         append_Text(p_target, 'null');
         RETURN;
      END IF;

      append_Text(p_target, '"');

      WHILE l_offset <= DBMS_LOB.GETLENGTH(p_value) LOOP
         l_chunk := DBMS_LOB.SUBSTR(p_value, 4000, l_offset);
         append_Text(p_target, json_Escape(l_chunk));
         l_offset := l_offset + LENGTH(l_chunk);
      END LOOP;

      append_Text(p_target, '"');

   END append_String_Value;


   /* */
   PROCEDURE append_String_Field (
      p_target IN OUT NOCOPY CLOB,
      p_first  IN OUT NOCOPY BOOLEAN,
      p_name   IN            VARCHAR2,
      p_value  IN            VARCHAR2
   )
   IS
   BEGIN
      append_Comma(p_target, p_first);
      append_Text(p_target, '"' || p_name || '":' || json_String(p_value));
   END append_String_Field;


   /* */
   PROCEDURE append_Clob_String_Field (
      p_target IN OUT NOCOPY CLOB,
      p_first  IN OUT NOCOPY BOOLEAN,
      p_name   IN            VARCHAR2,
      p_value  IN            CLOB
   )
   IS
   BEGIN
      append_Comma(p_target, p_first);
      append_Text(p_target, '"' || p_name || '":');
      append_String_Value(p_target, p_value);
   END append_Clob_String_Field;


   /* */
   PROCEDURE append_Number_Field (
      p_target IN OUT NOCOPY CLOB,
      p_first  IN OUT NOCOPY BOOLEAN,
      p_name   IN            VARCHAR2,
      p_value  IN            NUMBER
   )
   IS
   BEGIN
      append_Comma( p_target, p_first);
      append_Text ( p_target, '"' || p_name || '":' || CASE WHEN p_value IS NULL THEN 'null' ELSE REPLACE(TO_CHAR(p_value, 'TM9'), ',', '.') END );
   END append_Number_Field;


   /* */
   PROCEDURE append_Date_Field (
      p_target IN OUT NOCOPY CLOB,
      p_first  IN OUT NOCOPY BOOLEAN,
      p_name   IN            VARCHAR2,
      p_value  IN            DATE
   )
   IS
   BEGIN
      append_String_Field( p_target, p_first, p_name, CASE WHEN p_value IS NULL THEN NULL ELSE TO_CHAR(p_value, 'YYYY-MM-DD') END );
   END append_Date_Field;


   /* */
   PROCEDURE append_Timestamp_Field (
      p_target IN OUT NOCOPY CLOB,
      p_first  IN OUT NOCOPY BOOLEAN,
      p_name   IN            VARCHAR2,
      p_value  IN            TIMESTAMP
   )
   IS
   BEGIN
      append_String_Field( p_target, p_first, p_name, CASE WHEN p_value IS NULL THEN NULL ELSE TO_CHAR(p_value, 'YYYY-MM-DD"T"HH24:MI:SS.FF3') END );
   END append_Timestamp_Field;


   /* */
   PROCEDURE append_Timestamp_Ltz_Field (
      p_target IN OUT NOCOPY CLOB,
      p_first  IN OUT NOCOPY BOOLEAN,
      p_name   IN            VARCHAR2,
      p_value  IN            TIMESTAMP WITH LOCAL TIME ZONE
   )
   IS
   BEGIN
      append_String_Field(
         p_target,
         p_first,
         p_name,
         CASE
            WHEN p_value IS NULL THEN NULL
            ELSE TO_CHAR(CAST(p_value AS TIMESTAMP WITH TIME ZONE), 'YYYY-MM-DD"T"HH24:MI:SS.FF3TZH:TZM')
         END
      );
   END append_Timestamp_Ltz_Field;


   /* */
   PROCEDURE append_Json_Field (
      p_target IN OUT NOCOPY CLOB,
      p_first  IN OUT NOCOPY BOOLEAN,
      p_name   IN            VARCHAR2,
      p_value  IN            CLOB
   )
   IS
   BEGIN
      append_Comma(p_target, p_first);
      append_Text(p_target, '"' || p_name || '":');

      IF p_value IS NULL THEN
         append_Text(p_target, 'null');
      ELSE
         append_Clob(p_target, p_value);
      END IF;
   END append_Json_Field;


   /* */
   PROCEDURE append_Item (
      p_target IN OUT NOCOPY CLOB,
      p_item   IN            MI_0202%ROWTYPE
   )
   IS
      l_first BOOLEAN := TRUE;
   BEGIN
      append_Text(p_target, '{');
      append_Number_Field(p_target, l_first, 'itm_id', p_item.ITM_ID);
      append_String_Field(p_target, l_first, 'external_uuid', MI_Utils.normalyze_Uuid(p_item.EXTERNAL_UUID));
      append_Number_Field(p_target, l_first, 'req_id', p_item.REQ_ID);
      append_Number_Field(p_target, l_first, 'person_id', p_item.PERSON_ID);
      append_Number_Field(p_target, l_first, 'icusnum', p_item.ICUSNUM);
      append_Number_Field(p_target, l_first, 'dog_id', p_item.DOG_ID);
      append_String_Field(p_target, l_first, 'acc_num', p_item.ACC_NUM);
      append_String_Field(p_target, l_first, 'kind', p_item.KIND);
      append_String_Field(p_target, l_first, 'order_id', p_item.ORDER_ID);
      append_Timestamp_Ltz_Field(p_target, l_first, 'order_timestamp', p_item.ORDER_TIMESTAMP);
      append_String_Field(p_target, l_first, 'subservice_code', p_item.SUBSERVICE_CODE);
      append_String_Field(p_target, l_first, 'subservice_title', p_item.SUBSERVICE_TITLE);
      append_Json_Field(p_target, l_first, 'subservice_data', p_item.SUBSERVICE_DATA);
      append_String_Field(p_target, l_first, 'agreement_type', p_item.AGREEMENT_TYPE);
      append_Json_Field(p_target, l_first, 'documents', p_item.DOCUMENTS);
      append_Clob_String_Field(p_target, l_first, 'payload', p_item.PAYLOAD);
      append_Timestamp_Ltz_Field(p_target, l_first, 'created_at', p_item.CREATED_AT);
      append_Number_Field(p_target, l_first, 'ires_code', p_item.IRES_CODE);
      append_Timestamp_Ltz_Field(p_target, l_first, 'tres_time', p_item.TRES_TIME);
      append_Clob_String_Field(p_target, l_first, 'cres_info', p_item.CRES_INFO);
      append_String_Field(p_target, l_first, 'message_uuid', MI_Utils.normalyze_Uuid(p_item.MESSAGE_UUID));
      append_String_Field(p_target, l_first, 'error_code', p_item.ERROR_CODE);
      append_Text(p_target, '}');
   END append_Item;


   /* */
   PROCEDURE append_Person (
      p_target IN OUT NOCOPY CLOB,
      p_person IN            MI_PERSON%ROWTYPE
   )
   IS
      l_first BOOLEAN := TRUE;
   BEGIN
      append_Text(p_target, '{');
      append_Number_Field(p_target, l_first, 'person_id', p_person.PERSON_ID);
      append_Number_Field(p_target, l_first, 'icusnum', p_person.ICUSNUM);
      append_Timestamp_Field(p_target, l_first, 'created_at', p_person.CREATED_AT);
      append_String_Field(p_target, l_first, 'first_name', p_person.FIRST_NAME);
      append_String_Field(p_target, l_first, 'last_name', p_person.LAST_NAME);
      append_String_Field(p_target, l_first, 'middle_name', p_person.MIDDLE_NAME);
      append_String_Field(p_target, l_first, 'first_name_lat', p_person.FIRST_NAME_LAT);
      append_String_Field(p_target, l_first, 'last_name_lat', p_person.LAST_NAME_LAT);
      append_String_Field(p_target, l_first, 'middle_name_lat', p_person.MIDDLE_NAME_LAT);
      append_Number_Field(p_target, l_first, 'gender_id', p_person.GENDER_ID);
      append_Number_Field(p_target, l_first, 'ctzn_type_id', p_person.CTZN_TYPE_ID);
      append_String_Field(p_target, l_first, 'ctzn_country_code', p_person.CTZN_COUNTRY_CODE);
      append_String_Field(p_target, l_first, 'inn', p_person.INN);
      append_String_Field(p_target, l_first, 'snils', p_person.SNILS);
      append_Number_Field(p_target, l_first, 'doc_type_id', p_person.DOC_TYPE_ID);
      append_String_Field(p_target, l_first, 'doc_type_code', p_person.DOC_TYPE_CODE);
      append_String_Field(p_target, l_first, 'doc_ser', p_person.DOC_SER);
      append_String_Field(p_target, l_first, 'doc_num', p_person.DOC_NUM);
      append_Date_Field(p_target, l_first, 'doc_issue_date', p_person.DOC_ISSUE_DATE);
      append_String_Field(p_target, l_first, 'doc_issuer_code', p_person.DOC_ISSUER_CODE);
      append_Date_Field(p_target, l_first, 'doc_expire_date', p_person.DOC_EXPIRE_DATE);
      append_String_Field(p_target, l_first, 'doc_issuer_name', p_person.DOC_ISSUER_NAME);
      append_Date_Field(p_target, l_first, 'doc_invalid_from', p_person.DOC_INVALID_FROM);
      append_Date_Field(p_target, l_first, 'birth_date', p_person.BIRTH_DATE);
      append_String_Field(p_target, l_first, 'birth_date_raw', p_person.BIRTH_DATE_RAW);
      append_String_Field(p_target, l_first, 'birth_place', p_person.BIRTH_PLACE);
      append_Date_Field(p_target, l_first, 'death_date', p_person.DEATH_DATE);
      append_String_Field(p_target, l_first, 'phone', p_person.PHONE);
      append_String_Field(p_target, l_first, 'email', p_person.EMAIL);
      append_String_Field(p_target, l_first, 'region_code', p_person.REGION_CODE);
      append_String_Field(p_target, l_first, 'coid', p_person.COID);
      append_Text(p_target, '}');
   END append_Person;


   /* */
   PROCEDURE append_Address (
      p_target  IN OUT NOCOPY CLOB,
      p_address IN            MI_ADDR%ROWTYPE
   )
   IS
      l_first BOOLEAN := TRUE;
   BEGIN
      append_Text(p_target, '{');
      append_Number_Field(p_target, l_first, 'addr_id', p_address.ADDR_ID);
      append_Number_Field(p_target, l_first, 'req_id', p_address.REQ_ID);
      append_Number_Field(p_target, l_first, 'itm_id', p_address.ITM_ID);
      append_String_Field(p_target, l_first, 'ckladr_code', p_address.CKLADR_CODE);
      append_String_Field(p_target, l_first, 'cpostcode', p_address.CPOSTCODE);
      append_String_Field(p_target, l_first, 'cregion_code', p_address.CREGION_CODE);
      append_String_Field(p_target, l_first, 'cregion_type', p_address.CREGION_TYPE);
      append_String_Field(p_target, l_first, 'cregion_name', p_address.CREGION_NAME);
      append_String_Field(p_target, l_first, 'carea_type', p_address.CAREA_TYPE);
      append_String_Field(p_target, l_first, 'carea_name', p_address.CAREA_NAME);
      append_String_Field(p_target, l_first, 'ccity_type', p_address.CCITY_TYPE);
      append_String_Field(p_target, l_first, 'ccity_name', p_address.CCITY_NAME);
      append_String_Field(p_target, l_first, 'cplace_type', p_address.CPLACE_TYPE);
      append_String_Field(p_target, l_first, 'cplace_name', p_address.CPLACE_NAME);
      append_String_Field(p_target, l_first, 'cstreet_type', p_address.CSTREET_TYPE);
      append_String_Field(p_target, l_first, 'cstreet_name', p_address.CSTREET_NAME);
      append_String_Field(p_target, l_first, 'chouse', p_address.CHOUSE);
      append_String_Field(p_target, l_first, 'cbuild', p_address.CBUILD);
      append_String_Field(p_target, l_first, 'capart', p_address.CAPART);
      append_String_Field(p_target, l_first, 'cfias_code', RTRIM(p_address.CFIAS_CODE));
      append_String_Field(p_target, l_first, 'cstrct', p_address.CSTRCT);
      append_String_Field(p_target, l_first, 'cctya3', RTRIM(p_address.CCTYA3));
      append_String_Field(p_target, l_first, 'coktmo_code', p_address.COKTMO_CODE);
      append_String_Field(p_target, l_first, 'cunstrct_addr', p_address.CUNSTRCT_ADDR);
      append_Timestamp_Ltz_Field(p_target, l_first, 'created_at', p_address.CREATED_AT);
      append_Text(p_target, '}');
   END append_Address;


   /* */
   FUNCTION get_Item_Json (
      p_itm_id IN MI_0202.ITM_ID%TYPE
   )
      RETURN CLOB
   IS
      l_item       MI_0202%ROWTYPE;
      l_person     MI_PERSON%ROWTYPE;
      l_links      P2A_Row_List_t;
      l_addresses  Address_Row_List_t;

      l_json       CLOB;
      l_first      BOOLEAN := TRUE;
      l_address_first BOOLEAN := TRUE;
   BEGIN

      get_Item_Row(
         p_itm_id    => p_itm_id,
         p_item      => l_item,
         p_person    => l_person,
         p_links     => l_links,
         p_addresses => l_addresses
      );

      DBMS_LOB.CREATETEMPORARY(l_json, TRUE, DBMS_LOB.CALL);
      append_Text(l_json, '{');

      append_Comma(l_json, l_first);
      append_Text(l_json, '"item":');
      append_Item(l_json, l_item);

      append_Comma(l_json, l_first);
      append_Text(l_json, '"person":');

      IF l_item.PERSON_ID IS NULL THEN
         append_Text(l_json, 'null');
      ELSE
         append_Person(l_json, l_person);
      END IF;

      append_Comma( l_json, l_first );
      append_Text ( l_json, '"addresses":[' );

      IF l_links.COUNT > 0 THEN
         FOR i IN 1 .. l_links.COUNT LOOP
            append_Comma(l_json, l_address_first);
            append_Text( l_json, '{');
            append_Text( l_json, '"itype":' || TO_CHAR(l_links(i).ITYPE, 'TM9'));
            append_Text(
               l_json,
               ',"dbeg_reg":'
               || json_String(
                     CASE
                        WHEN l_links(i).DBEG_REG IS NULL THEN NULL
                        ELSE TO_CHAR(l_links(i).DBEG_REG, 'YYYY-MM-DD')
                     END
                  )
            );
            append_Text(
               l_json,
               ',"dend_reg":'
               || json_String(
                     CASE
                        WHEN l_links(i).DEND_REG IS NULL THEN NULL
                        ELSE TO_CHAR(l_links(i).DEND_REG, 'YYYY-MM-DD')
                     END
                  )
            );
            append_Text(l_json, ',"address":');
            append_Address(l_json, l_addresses(i));
            append_Text(l_json, '}');
         END LOOP;
      END IF;

      append_Text(l_json, ']}');

      RETURN l_json;
   END get_Item_Json;

END MI_0202_Api;
/
