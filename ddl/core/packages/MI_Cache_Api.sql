CREATE OR REPLACE PACKAGE MI_Cache_Api AUTHID DEFINER
IS
   /*
      Кэш текущей Oracle-сессии использует DBMS_SESSION.UNIQUE_SESSION_ID.
      Методы Global работают с общими записями (SESSION_ID = '*').
      Все операции с таблицей автономны. Некорректные данные журналируются.
      Чтение возвращает NULL при промахе или другом типе записи.
      Временный CLOB от функций чтения JSON освобождает вызывающая сторона.
   */
   FUNCTION get_Value (
      p_cache_ns  IN MI_CACHE.CACHE_NS%TYPE,
      p_cache_key IN MI_CACHE.CACHE_KEY%TYPE
   ) RETURN VARCHAR2;

   FUNCTION get_Global_Value (
      p_cache_ns  IN MI_CACHE.CACHE_NS%TYPE,
      p_cache_key IN MI_CACHE.CACHE_KEY%TYPE
   ) RETURN VARCHAR2;

   FUNCTION get_Json (
      p_cache_ns  IN MI_CACHE.CACHE_NS%TYPE,
      p_cache_key IN MI_CACHE.CACHE_KEY%TYPE
   ) RETURN CLOB;

   FUNCTION get_Global_Json (
      p_cache_ns  IN MI_CACHE.CACHE_NS%TYPE,
      p_cache_key IN MI_CACHE.CACHE_KEY%TYPE
   ) RETURN CLOB;

   /* При записи задаётся либо скаляр, либо JSON. */
   PROCEDURE put_Value (
      p_cache_ns   IN MI_CACHE.CACHE_NS%TYPE,
      p_cache_key  IN MI_CACHE.CACHE_KEY%TYPE,
      p_cache_val  IN MI_CACHE.CACHE_VAL%TYPE DEFAULT NULL,
      p_cache_json IN MI_CACHE.CACHE_JSON%TYPE DEFAULT NULL
   );

   PROCEDURE put_Global_Value (
      p_cache_ns   IN MI_CACHE.CACHE_NS%TYPE,
      p_cache_key  IN MI_CACHE.CACHE_KEY%TYPE,
      p_cache_val  IN MI_CACHE.CACHE_VAL%TYPE DEFAULT NULL,
      p_cache_json IN MI_CACHE.CACHE_JSON%TYPE DEFAULT NULL
   );

   PROCEDURE invalidate_Key (
      p_cache_ns  IN MI_CACHE.CACHE_NS%TYPE,
      p_cache_key IN MI_CACHE.CACHE_KEY%TYPE
   );

   PROCEDURE invalidate_Global_Key (
      p_cache_ns  IN MI_CACHE.CACHE_NS%TYPE,
      p_cache_key IN MI_CACHE.CACHE_KEY%TYPE
   );

   PROCEDURE invalidate_Namespace (p_cache_ns IN MI_CACHE.CACHE_NS%TYPE);

   PROCEDURE invalidate_Global_Namespace (p_cache_ns IN MI_CACHE.CACHE_NS%TYPE);

   /* Удаляет старые записи указанного пространства имён по всем сессиям. */
   PROCEDURE purge_Expired (
      p_cache_ns      IN MI_CACHE.CACHE_NS%TYPE,
      p_loaded_before IN MI_CACHE.DT_LOADED%TYPE,
      p_deleted_count OUT PLS_INTEGER
   );
END MI_Cache_Api;
/
CREATE OR REPLACE PACKAGE BODY MI_Cache_Api
IS
   cGlobal_Session CONSTANT MI_CACHE.SESSION_ID%TYPE := '*';
   g_log CONSTANT MI_Logger_T := MI_Logger_T(p_logger_name => 'mi.cache', p_package_name => $$PLSQL_UNIT);

   e_check_constraint EXCEPTION;
   PRAGMA EXCEPTION_INIT(e_check_constraint, -2290);
   e_invalid_lob EXCEPTION;
   PRAGMA EXCEPTION_INIT(e_invalid_lob, -22275);
   e_missing_lob EXCEPTION;
   PRAGMA EXCEPTION_INIT(e_missing_lob, -22922);
   e_lob_transaction EXCEPTION;
   PRAGMA EXCEPTION_INIT(e_lob_transaction, -22990);

   PROCEDURE warn_Input (
      p_action    IN VARCHAR2,
      p_reason    IN VARCHAR2,
      p_cache_ns  IN MI_CACHE.CACHE_NS%TYPE,
      p_cache_key IN MI_CACHE.CACHE_KEY%TYPE DEFAULT NULL
   )
   IS
   BEGIN
      g_log.warn(
         p_action_code  => p_action,
         p_message_text => p_reason || ', ns=' || NVL(SUBSTR(p_cache_ns, 1, 100), '<NULL>')
                                          || ', key=' || NVL(SUBSTR(p_cache_key, 1, 100), '<NULL>')
      );
   END warn_Input;

   FUNCTION valid_Namespace (
      p_action   IN VARCHAR2,
      p_cache_ns IN MI_CACHE.CACHE_NS%TYPE
   ) RETURN BOOLEAN
   IS
   BEGIN
      IF TRIM(p_cache_ns) IS NULL OR LENGTHB(p_cache_ns) > 100 THEN
         warn_Input(p_action, 'Пространство имён должно занимать от 1 до 100 байт', p_cache_ns);
         RETURN FALSE;
      END IF;
      RETURN TRUE;
   END valid_Namespace;

   FUNCTION valid_Key (
      p_action    IN VARCHAR2,
      p_cache_ns  IN MI_CACHE.CACHE_NS%TYPE,
      p_cache_key IN MI_CACHE.CACHE_KEY%TYPE
   ) RETURN BOOLEAN
   IS
   BEGIN
      IF NOT valid_Namespace(p_action, p_cache_ns) THEN
         RETURN FALSE;
      END IF;
      IF TRIM(p_cache_key) IS NULL OR LENGTHB(p_cache_key) > 100 THEN
         warn_Input(p_action, 'Ключ должен занимать от 1 до 100 байт', p_cache_ns, p_cache_key);
         RETURN FALSE;
      END IF;
      RETURN TRUE;
   END valid_Key;

   FUNCTION read_Value (
      p_session_id IN MI_CACHE.SESSION_ID%TYPE,
      p_cache_ns   IN MI_CACHE.CACHE_NS%TYPE,
      p_cache_key  IN MI_CACHE.CACHE_KEY%TYPE
   ) RETURN VARCHAR2
   IS
      PRAGMA AUTONOMOUS_TRANSACTION;
      l_value MI_CACHE.CACHE_VAL%TYPE;
   BEGIN
      IF NOT valid_Key('get_value', p_cache_ns, p_cache_key) THEN
         ROLLBACK;
         RETURN NULL;
      END IF;

      SELECT CACHE_VAL
        INTO l_value
        FROM MI_CACHE
       WHERE SESSION_ID = p_session_id
         AND CACHE_NS = p_cache_ns
         AND CACHE_KEY = p_cache_key;
      ROLLBACK;
      RETURN l_value;
   EXCEPTION
      WHEN NO_DATA_FOUND THEN
         ROLLBACK;
         RETURN NULL;
      WHEN OTHERS THEN
         ROLLBACK;
         RAISE;
   END read_Value;

   FUNCTION read_Json (
      p_session_id IN MI_CACHE.SESSION_ID%TYPE,
      p_cache_ns   IN MI_CACHE.CACHE_NS%TYPE,
      p_cache_key  IN MI_CACHE.CACHE_KEY%TYPE
   ) RETURN CLOB
   IS
      PRAGMA AUTONOMOUS_TRANSACTION;
      l_source CLOB;
      l_copy   CLOB;
   BEGIN
      IF NOT valid_Key('get_json', p_cache_ns, p_cache_key) THEN
         ROLLBACK;
         RETURN NULL;
      END IF;

      BEGIN
         SELECT CACHE_JSON
           INTO l_source
           FROM MI_CACHE
          WHERE SESSION_ID = p_session_id
            AND CACHE_NS = p_cache_ns
            AND CACHE_KEY = p_cache_key;
      EXCEPTION
         WHEN NO_DATA_FOUND THEN
            ROLLBACK;
            RETURN NULL;
      END;

      IF l_source IS NOT NULL THEN
         DBMS_LOB.createTemporary(l_copy, TRUE, DBMS_LOB.SESSION);
         DBMS_LOB.copy(l_copy, l_source, DBMS_LOB.getLength(l_source));
      END IF;
      ROLLBACK;
      RETURN l_copy;
   EXCEPTION
      WHEN OTHERS THEN
         ROLLBACK;
         IF DBMS_LOB.isTemporary(l_copy) = 1 THEN
            DBMS_LOB.freeTemporary(l_copy);
         END IF;
         RAISE;
   END read_Json;

   PROCEDURE store_Entry (
      p_session_id IN MI_CACHE.SESSION_ID%TYPE,
      p_cache_ns   IN MI_CACHE.CACHE_NS%TYPE,
      p_cache_key  IN MI_CACHE.CACHE_KEY%TYPE,
      p_cache_val  IN MI_CACHE.CACHE_VAL%TYPE,
      p_cache_json IN MI_CACHE.CACHE_JSON%TYPE
   )
   IS
      PRAGMA AUTONOMOUS_TRANSACTION;
   BEGIN
      IF NOT valid_Key('put', p_cache_ns, p_cache_key) THEN
         ROLLBACK;
         RETURN;
      END IF;
      IF (p_cache_val IS NULL AND p_cache_json IS NULL) OR
         (p_cache_val IS NOT NULL AND p_cache_json IS NOT NULL)
      THEN
         warn_Input('put', 'Задайте ровно одно значение, скаляр или JSON', p_cache_ns, p_cache_key);
         ROLLBACK;
         RETURN;
      END IF;
      IF LENGTHB(p_cache_val) > 4000 THEN
         warn_Input('put', 'Скалярное значение превышает 4000 байт', p_cache_ns, p_cache_key);
         ROLLBACK;
         RETURN;
      END IF;
      IF p_cache_json IS NOT NULL AND DBMS_LOB.getLength(p_cache_json) = 0 THEN
         warn_Input('put', 'Передан пустой JSON', p_cache_ns, p_cache_key);
         ROLLBACK;
         RETURN;
      END IF;

      FOR l_attempt IN 1 .. 3 LOOP
         BEGIN
            MERGE INTO MI_CACHE dst
            USING (
               SELECT p_session_id AS SESSION_ID, p_cache_ns AS CACHE_NS, p_cache_key AS CACHE_KEY
                 FROM DUAL
            ) src
               ON (dst.SESSION_ID = src.SESSION_ID
                   AND dst.CACHE_NS = src.CACHE_NS
                   AND dst.CACHE_KEY = src.CACHE_KEY)
            WHEN MATCHED THEN UPDATE
               SET dst.CACHE_VAL  = p_cache_val,
                   dst.CACHE_JSON = p_cache_json,
                   dst.DT_LOADED  = SYSDATE
            WHEN NOT MATCHED THEN INSERT (SESSION_ID, CACHE_NS, CACHE_KEY, CACHE_VAL, CACHE_JSON)
               VALUES (src.SESSION_ID, src.CACHE_NS, src.CACHE_KEY, p_cache_val, p_cache_json);
            EXIT;
         EXCEPTION
            WHEN DUP_VAL_ON_INDEX THEN
               -- При конкурентной первой вставке повторный MERGE видит уже созданный ключ.
               IF l_attempt = 3 THEN
                  RAISE;
               END IF;
               ROLLBACK;
         END;
      END LOOP;
      COMMIT;
   EXCEPTION
      WHEN e_check_constraint OR e_invalid_lob OR e_missing_lob OR e_lob_transaction THEN
         ROLLBACK;
         warn_Input('put', 'Некорректный JSON или CLOB, ' || SQLERRM, p_cache_ns, p_cache_key);
         ROLLBACK;
      WHEN OTHERS THEN
         ROLLBACK;
         RAISE;
   END store_Entry;

   PROCEDURE delete_Key (
      p_session_id IN MI_CACHE.SESSION_ID%TYPE,
      p_cache_ns   IN MI_CACHE.CACHE_NS%TYPE,
      p_cache_key  IN MI_CACHE.CACHE_KEY%TYPE
   )
   IS
      PRAGMA AUTONOMOUS_TRANSACTION;
   BEGIN
      IF NOT valid_Key('invalidate_key', p_cache_ns, p_cache_key) THEN
         ROLLBACK;
         RETURN;
      END IF;
      DELETE FROM MI_CACHE
       WHERE SESSION_ID = p_session_id
         AND CACHE_NS = p_cache_ns
         AND CACHE_KEY = p_cache_key;
      COMMIT;
   EXCEPTION
      WHEN OTHERS THEN
         ROLLBACK;
         RAISE;
   END delete_Key;

   PROCEDURE delete_Namespace (
      p_session_id IN MI_CACHE.SESSION_ID%TYPE,
      p_cache_ns   IN MI_CACHE.CACHE_NS%TYPE
   )
   IS
      PRAGMA AUTONOMOUS_TRANSACTION;
   BEGIN
      IF NOT valid_Namespace('invalidate_namespace', p_cache_ns) THEN
         ROLLBACK;
         RETURN;
      END IF;
      DELETE FROM MI_CACHE
       WHERE SESSION_ID = p_session_id
         AND CACHE_NS = p_cache_ns;
      COMMIT;
   EXCEPTION
      WHEN OTHERS THEN
         ROLLBACK;
         RAISE;
   END delete_Namespace;

   FUNCTION get_Value (
      p_cache_ns  IN MI_CACHE.CACHE_NS%TYPE,
      p_cache_key IN MI_CACHE.CACHE_KEY%TYPE
   ) RETURN VARCHAR2
   IS
   BEGIN
      RETURN read_Value(DBMS_SESSION.unique_Session_Id, p_cache_ns, p_cache_key);
   END get_Value;

   FUNCTION get_Global_Value (
      p_cache_ns  IN MI_CACHE.CACHE_NS%TYPE,
      p_cache_key IN MI_CACHE.CACHE_KEY%TYPE
   ) RETURN VARCHAR2
   IS
   BEGIN
      RETURN read_Value(cGlobal_Session, p_cache_ns, p_cache_key);
   END get_Global_Value;

   FUNCTION get_Json (
      p_cache_ns  IN MI_CACHE.CACHE_NS%TYPE,
      p_cache_key IN MI_CACHE.CACHE_KEY%TYPE
   ) RETURN CLOB
   IS
   BEGIN
      RETURN read_Json(DBMS_SESSION.unique_Session_Id, p_cache_ns, p_cache_key);
   END get_Json;

   FUNCTION get_Global_Json (
      p_cache_ns  IN MI_CACHE.CACHE_NS%TYPE,
      p_cache_key IN MI_CACHE.CACHE_KEY%TYPE
   ) RETURN CLOB
   IS
   BEGIN
      RETURN read_Json(cGlobal_Session, p_cache_ns, p_cache_key);
   END get_Global_Json;

   PROCEDURE put_Value (
      p_cache_ns   IN MI_CACHE.CACHE_NS%TYPE,
      p_cache_key  IN MI_CACHE.CACHE_KEY%TYPE,
      p_cache_val  IN MI_CACHE.CACHE_VAL%TYPE,
      p_cache_json IN MI_CACHE.CACHE_JSON%TYPE
   )
   IS
   BEGIN
      store_Entry(DBMS_SESSION.unique_Session_Id, p_cache_ns, p_cache_key, p_cache_val, p_cache_json);
   END put_Value;

   PROCEDURE put_Global_Value (
      p_cache_ns   IN MI_CACHE.CACHE_NS%TYPE,
      p_cache_key  IN MI_CACHE.CACHE_KEY%TYPE,
      p_cache_val  IN MI_CACHE.CACHE_VAL%TYPE,
      p_cache_json IN MI_CACHE.CACHE_JSON%TYPE
   )
   IS
   BEGIN
      store_Entry(cGlobal_Session, p_cache_ns, p_cache_key, p_cache_val, p_cache_json);
   END put_Global_Value;

   PROCEDURE invalidate_Key (
      p_cache_ns  IN MI_CACHE.CACHE_NS%TYPE,
      p_cache_key IN MI_CACHE.CACHE_KEY%TYPE
   )
   IS
   BEGIN
      delete_Key(DBMS_SESSION.unique_Session_Id, p_cache_ns, p_cache_key);
   END invalidate_Key;

   PROCEDURE invalidate_Global_Key (
      p_cache_ns  IN MI_CACHE.CACHE_NS%TYPE,
      p_cache_key IN MI_CACHE.CACHE_KEY%TYPE
   )
   IS
   BEGIN
      delete_Key(cGlobal_Session, p_cache_ns, p_cache_key);
   END invalidate_Global_Key;

   PROCEDURE invalidate_Namespace (p_cache_ns IN MI_CACHE.CACHE_NS%TYPE)
   IS
   BEGIN
      delete_Namespace(DBMS_SESSION.unique_Session_Id, p_cache_ns);
   END invalidate_Namespace;

   PROCEDURE invalidate_Global_Namespace (p_cache_ns IN MI_CACHE.CACHE_NS%TYPE)
   IS
   BEGIN
      delete_Namespace(cGlobal_Session, p_cache_ns);
   END invalidate_Global_Namespace;

   PROCEDURE purge_Expired (
      p_cache_ns      IN MI_CACHE.CACHE_NS%TYPE,
      p_loaded_before IN MI_CACHE.DT_LOADED%TYPE,
      p_deleted_count OUT PLS_INTEGER
   )
   IS
      PRAGMA AUTONOMOUS_TRANSACTION;
   BEGIN
      p_deleted_count := 0;
      IF NOT valid_Namespace('purge_expired', p_cache_ns) THEN
         ROLLBACK;
         RETURN;
      END IF;
      IF p_loaded_before IS NULL THEN
         warn_Input('purge_expired', 'Дата очистки должна быть задана', p_cache_ns);
         ROLLBACK;
         RETURN;
      END IF;
      DELETE FROM MI_CACHE
       WHERE CACHE_NS = p_cache_ns
         AND DT_LOADED < p_loaded_before;
      p_deleted_count := SQL%ROWCOUNT;
      COMMIT;
   EXCEPTION
      WHEN OTHERS THEN
         ROLLBACK;
         RAISE;
   END purge_Expired;
END MI_Cache_Api;
/
