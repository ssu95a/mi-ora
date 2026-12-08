CREATE OR REPLACE PACKAGE MI_Logger
AS
  
   VERSION CONSTANT VARCHAR2(100) := '$Id: {1.3.2} {09.12.2026} Sulimoff$';

   -- Уровни логирования.
   --
   -- LEVEL_ALL / LEVEL_OFF используются как значения порога.
   -- В log() допустимыми уровнями события являются TRACE .. FATAL.
   SUBTYPE Level_t IS PLS_INTEGER RANGE 0 .. 7;

   LEVEL_ALL   CONSTANT Level_t := 0;
   LEVEL_TRACE CONSTANT Level_t := 1;
   LEVEL_DEBUG CONSTANT Level_t := 2;
   LEVEL_INFO  CONSTANT Level_t := 3;
   LEVEL_WARN  CONSTANT Level_t := 4;
   LEVEL_ERROR CONSTANT Level_t := 5;
   LEVEL_FATAL CONSTANT Level_t := 6;
   LEVEL_OFF   CONSTANT Level_t := 7;

   /* */
   FUNCTION get_Version
      RETURN VARCHAR2;

   /* разрешить */
   PROCEDURE enable_Log;

   /* запретить */
   PROCEDURE disable_Log;


   /*
      Минимальный уровень записи.
      trc < dbg < inf < wrn < err
      По умолчанию: dbg.
   */
   PROCEDURE set_Min_Level (
      p_level IN Level_t
   );

   /* */
   FUNCTION is_Enabled (
      p_level IN Level_t
   )
      RETURN BOOLEAN;

   /*
      Универсальная точка записи.

      Все context-id являются диагностическими correlation keys.
      MI_LOG намеренно не содержит FK.

      Событие также зеркалируется в DBMS_OUTPUT. Выводом управляет клиент
      стандартно: SET SERVEROUTPUT ON/OFF или DBMS_OUTPUT.ENABLE/DISABLE.
   */
   PROCEDURE log (
      p_logger_name    IN VARCHAR2,
      p_message_text   IN VARCHAR2,

      p_level          IN Level_t  DEFAULT LEVEL_DEBUG,

      p_wsp_id         IN NUMBER   DEFAULT NULL,
      p_inf_id         IN NUMBER   DEFAULT NULL,

      p_req_id         IN NUMBER   DEFAULT NULL,
      p_itm_id         IN NUMBER   DEFAULT NULL,
      p_rsp_id         IN NUMBER   DEFAULT NULL,

      p_correlation_id IN VARCHAR2 DEFAULT NULL,

      p_person_id      IN NUMBER   DEFAULT NULL,
      p_icusnum        IN NUMBER   DEFAULT NULL,

      p_action_code    IN VARCHAR2 DEFAULT NULL,
      p_details_text   IN CLOB     DEFAULT NULL
   );


   PROCEDURE trace (
      p_logger_name    IN VARCHAR2,
      p_message_text   IN VARCHAR2,

      p_wsp_id         IN NUMBER   DEFAULT NULL,
      p_inf_id         IN NUMBER   DEFAULT NULL,
      p_req_id         IN NUMBER   DEFAULT NULL,
      p_itm_id         IN NUMBER   DEFAULT NULL,
      p_rsp_id         IN NUMBER   DEFAULT NULL,
      p_correlation_id IN VARCHAR2 DEFAULT NULL,
      p_person_id      IN NUMBER   DEFAULT NULL,
      p_icusnum        IN NUMBER   DEFAULT NULL,

      p_action_code    IN VARCHAR2 DEFAULT NULL,
      p_details_text   IN CLOB     DEFAULT NULL
   );


   PROCEDURE debug (
      p_logger_name    IN VARCHAR2,
      p_message_text   IN VARCHAR2,

      p_wsp_id         IN NUMBER   DEFAULT NULL,
      p_inf_id         IN NUMBER   DEFAULT NULL,
      p_req_id         IN NUMBER   DEFAULT NULL,
      p_itm_id         IN NUMBER   DEFAULT NULL,
      p_rsp_id         IN NUMBER   DEFAULT NULL,
      p_correlation_id IN VARCHAR2 DEFAULT NULL,
      p_person_id      IN NUMBER   DEFAULT NULL,
      p_icusnum        IN NUMBER   DEFAULT NULL,

      p_action_code    IN VARCHAR2 DEFAULT NULL,
      p_details_text   IN CLOB     DEFAULT NULL
   );


   PROCEDURE info (
      p_logger_name    IN VARCHAR2,
      p_message_text   IN VARCHAR2,

      p_wsp_id         IN NUMBER   DEFAULT NULL,
      p_inf_id         IN NUMBER   DEFAULT NULL,
      p_req_id         IN NUMBER   DEFAULT NULL,
      p_itm_id         IN NUMBER   DEFAULT NULL,
      p_rsp_id         IN NUMBER   DEFAULT NULL,
      p_correlation_id IN VARCHAR2 DEFAULT NULL,
      p_person_id      IN NUMBER   DEFAULT NULL,
      p_icusnum        IN NUMBER   DEFAULT NULL,

      p_action_code    IN VARCHAR2 DEFAULT NULL,
      p_details_text   IN CLOB     DEFAULT NULL
   );


   PROCEDURE warn (
      p_logger_name    IN VARCHAR2,
      p_message_text   IN VARCHAR2,

      p_wsp_id         IN NUMBER   DEFAULT NULL,
      p_inf_id         IN NUMBER   DEFAULT NULL,
      p_req_id         IN NUMBER   DEFAULT NULL,
      p_itm_id         IN NUMBER   DEFAULT NULL,
      p_rsp_id         IN NUMBER   DEFAULT NULL,
      p_correlation_id IN VARCHAR2 DEFAULT NULL,
      p_person_id      IN NUMBER   DEFAULT NULL,
      p_icusnum        IN NUMBER   DEFAULT NULL,

      p_action_code    IN VARCHAR2 DEFAULT NULL,
      p_details_text   IN CLOB     DEFAULT NULL
   );


   PROCEDURE error (
      p_logger_name    IN VARCHAR2,
      p_message_text   IN VARCHAR2,

      p_wsp_id         IN NUMBER   DEFAULT NULL,
      p_inf_id         IN NUMBER   DEFAULT NULL,
      p_req_id         IN NUMBER   DEFAULT NULL,
      p_itm_id         IN NUMBER   DEFAULT NULL,
      p_rsp_id         IN NUMBER   DEFAULT NULL,
      p_correlation_id IN VARCHAR2 DEFAULT NULL,
      p_person_id      IN NUMBER   DEFAULT NULL,
      p_icusnum        IN NUMBER   DEFAULT NULL,

      p_action_code    IN VARCHAR2 DEFAULT NULL,
      p_details_text   IN CLOB     DEFAULT NULL
   );


   PROCEDURE fatal (
      p_logger_name    IN VARCHAR2,
      p_message_text   IN VARCHAR2,

      p_wsp_id         IN NUMBER   DEFAULT NULL,
      p_inf_id         IN NUMBER   DEFAULT NULL,
      p_req_id         IN NUMBER   DEFAULT NULL,
      p_itm_id         IN NUMBER   DEFAULT NULL,
      p_rsp_id         IN NUMBER   DEFAULT NULL,
      p_correlation_id IN VARCHAR2 DEFAULT NULL,
      p_person_id      IN NUMBER   DEFAULT NULL,
      p_icusnum        IN NUMBER   DEFAULT NULL,

      p_action_code    IN VARCHAR2 DEFAULT NULL,
      p_details_text   IN CLOB     DEFAULT NULL
   );


   -- Синтаксический сахар.
   --
   -- Эти процедуры не имеют собственной логики записи и являются только
   -- тонкими wrappers над trace/debug/info.
   
   PROCEDURE enter_f (
      p_logger_name    IN VARCHAR2,
      p_function_name  IN VARCHAR2,
      p_message_text   IN VARCHAR2 DEFAULT NULL,
      p_parameters     IN CLOB     DEFAULT NULL,

      p_wsp_id         IN NUMBER   DEFAULT NULL,
      p_inf_id         IN NUMBER   DEFAULT NULL,
      p_req_id         IN NUMBER   DEFAULT NULL,
      p_itm_id         IN NUMBER   DEFAULT NULL,
      p_rsp_id         IN NUMBER   DEFAULT NULL,
      p_correlation_id IN VARCHAR2 DEFAULT NULL,
      p_person_id      IN NUMBER   DEFAULT NULL,
      p_icusnum        IN NUMBER   DEFAULT NULL
   );


   PROCEDURE exit_f (
      p_logger_name    IN VARCHAR2,
      p_function_name  IN VARCHAR2,
      p_message_text   IN VARCHAR2 DEFAULT NULL,
      p_details_text   IN CLOB     DEFAULT NULL,

      p_wsp_id         IN NUMBER   DEFAULT NULL,
      p_inf_id         IN NUMBER   DEFAULT NULL,
      p_req_id         IN NUMBER   DEFAULT NULL,
      p_itm_id         IN NUMBER   DEFAULT NULL,
      p_rsp_id         IN NUMBER   DEFAULT NULL,
      p_correlation_id IN VARCHAR2 DEFAULT NULL,
      p_person_id      IN NUMBER   DEFAULT NULL,
      p_icusnum        IN NUMBER   DEFAULT NULL
   );


   PROCEDURE variable_Value (
      p_logger_name    IN VARCHAR2,
      p_variable_name  IN VARCHAR2,
      p_value_text     IN VARCHAR2,

      p_wsp_id         IN NUMBER   DEFAULT NULL,
      p_inf_id         IN NUMBER   DEFAULT NULL,
      p_req_id         IN NUMBER   DEFAULT NULL,
      p_itm_id         IN NUMBER   DEFAULT NULL,
      p_rsp_id         IN NUMBER   DEFAULT NULL,
      p_correlation_id IN VARCHAR2 DEFAULT NULL,
      p_person_id      IN NUMBER   DEFAULT NULL,
      p_icusnum        IN NUMBER   DEFAULT NULL,

      p_details_text   IN CLOB     DEFAULT NULL
   );


   PROCEDURE label (
      p_logger_name    IN VARCHAR2,
      p_message_text   IN VARCHAR2,

      p_wsp_id         IN NUMBER   DEFAULT NULL,
      p_inf_id         IN NUMBER   DEFAULT NULL,
      p_req_id         IN NUMBER   DEFAULT NULL,
      p_itm_id         IN NUMBER   DEFAULT NULL,
      p_rsp_id         IN NUMBER   DEFAULT NULL,
      p_correlation_id IN VARCHAR2 DEFAULT NULL,
      p_person_id      IN NUMBER   DEFAULT NULL,
      p_icusnum        IN NUMBER   DEFAULT NULL,

      p_details_text   IN CLOB     DEFAULT NULL
   );


   PROCEDURE call_Stack (
      p_logger_name    IN VARCHAR2,
      p_message_text   IN VARCHAR2 DEFAULT NULL,

      p_wsp_id         IN NUMBER   DEFAULT NULL,
      p_inf_id         IN NUMBER   DEFAULT NULL,
      p_req_id         IN NUMBER   DEFAULT NULL,
      p_itm_id         IN NUMBER   DEFAULT NULL,
      p_rsp_id         IN NUMBER   DEFAULT NULL,
      p_correlation_id IN VARCHAR2 DEFAULT NULL,
      p_person_id      IN NUMBER   DEFAULT NULL,
      p_icusnum        IN NUMBER   DEFAULT NULL
   );


   PROCEDURE put_Version (
      p_logger_name   IN VARCHAR2,
      p_object_name   IN VARCHAR2,
      p_version_text  IN VARCHAR2,

      p_wsp_id        IN NUMBER   DEFAULT NULL,
      p_inf_id        IN NUMBER   DEFAULT NULL
   );

END MI_Logger;
/
CREATE OR REPLACE PACKAGE BODY MI_Logger
AS

   cVersion CONSTANT VARCHAR2(100) := 'MI_Logger 1.3.2';

   g_log_enabled BOOLEAN     := TRUE;
   
   g_min_level   Level_t := LEVEL_TRACE;


/* */
FUNCTION get_Version
   RETURN VARCHAR2
IS
BEGIN
   RETURN cVersion;
END get_Version;


FUNCTION level_Code (
   p_level IN Level_t
)
   RETURN VARCHAR2
IS
BEGIN
   RETURN CASE p_level
             WHEN LEVEL_TRACE THEN 'trc'
             WHEN LEVEL_DEBUG THEN 'dbg'
             WHEN LEVEL_INFO  THEN 'inf'
             WHEN LEVEL_WARN  THEN 'wrn'
             WHEN LEVEL_ERROR THEN 'err'

             /*
                MI_LOG v1 физически хранит только trc/dbg/inf/wrn/err.
                Пока FATAL сохраняем как err, чтобы не требовать изменения DDL
                и не терять запись из-за CHECK constraint.
             */
             WHEN LEVEL_FATAL THEN 'err'

             ELSE NULL
          END;
END level_Code;


FUNCTION output_Level_Code (
   p_level IN Level_t
)
   RETURN VARCHAR2
IS
BEGIN
   RETURN CASE p_level
             WHEN LEVEL_TRACE THEN 'trc'
             WHEN LEVEL_DEBUG THEN 'dbg'
             WHEN LEVEL_INFO  THEN 'inf'
             WHEN LEVEL_WARN  THEN 'wrn'
             WHEN LEVEL_ERROR THEN 'err'
             WHEN LEVEL_FATAL THEN 'ftl'
             ELSE '-'
          END;
END output_Level_Code;


   ---------------------------------------------------------------------------
   PROCEDURE append_Output_Context (
      p_context_text IN OUT NOCOPY VARCHAR2,
      p_name         IN            VARCHAR2,
      p_value        IN            VARCHAR2
   )
   IS
   BEGIN
      IF p_value IS NULL THEN
         RETURN;
      END IF;

      IF p_context_text IS NOT NULL THEN
         p_context_text := p_context_text || ', ';
      END IF;

      p_context_text := p_context_text || p_name || '=' || p_value;
   END append_Output_Context;


   ---------------------------------------------------------------------------
   PROCEDURE put_Dbms_Output_Clob (
      p_text IN CLOB
   )
   IS
      cChunk_Size       CONSTANT PLS_INTEGER := 4000;
      cMax_Output_Size  CONSTANT PLS_INTEGER := 12000;

      l_length        INTEGER;
      l_output_length PLS_INTEGER;
      l_offset        PLS_INTEGER := 1;
      l_chunk         VARCHAR2(4000);
   BEGIN
      IF p_text IS NULL THEN
         RETURN;
      END IF;

      l_length := DBMS_LOB.getlength(p_text);

      IF l_length = 0 THEN
         RETURN;
      END IF;

      /*
         DBMS_OUTPUT is a diagnostic preview, while MI_LOG keeps the complete
         CLOB. The cap also prevents an unbounded CLOB scan when server output
         is disabled and PUT_LINE silently discards data.
      */
      l_output_length := LEAST(l_length, cMax_Output_Size);

      DBMS_OUTPUT.put_line('  details:');

      WHILE l_offset <= l_output_length LOOP
         l_chunk :=
            DBMS_LOB.substr(
               p_text,
               LEAST(cChunk_Size, l_output_length - l_offset + 1),
               l_offset
            );

         EXIT WHEN l_chunk IS NULL;

         DBMS_OUTPUT.put_line('  ' || l_chunk);
         l_offset := l_offset + LENGTH(l_chunk);
      END LOOP;

      IF l_length > cMax_Output_Size THEN
         DBMS_OUTPUT.put_line(
            '  <details truncated; complete value is stored in MI_LOG>'
         );
      END IF;

   EXCEPTION
      WHEN OTHERS THEN
         NULL;
   END put_Dbms_Output_Clob;


   ---------------------------------------------------------------------------
   PROCEDURE write_Dbms_Output (
      p_level          IN Level_t,
      p_logger_name    IN VARCHAR2,
      p_action_code    IN VARCHAR2,
      p_message_text   IN VARCHAR2,
      p_details_text   IN CLOB,

      p_wsp_id         IN NUMBER,
      p_inf_id         IN NUMBER,
      p_req_id         IN NUMBER,
      p_itm_id         IN NUMBER,
      p_rsp_id         IN NUMBER,
      p_correlation_id IN VARCHAR2,
      p_person_id      IN NUMBER,
      p_icusnum        IN NUMBER
   )
   IS
      l_header  VARCHAR2(4000);
      l_context VARCHAR2(4000);
   BEGIN
      l_header :=
            '['
         || output_Level_Code(p_level)
         || '] ['
         || SUBSTR(NVL(p_logger_name, '-'), 1, 64)
         || ']';

      IF p_action_code IS NOT NULL THEN
         l_header :=
              l_header
           || ' ['
           || SUBSTR(p_action_code, 1, 64)
           || ']';
      END IF;

      l_header :=
           l_header
        || ' '
        || SUBSTR(NVL(p_message_text, '<empty>'), 1, 2000);

      DBMS_OUTPUT.put_line(l_header);

      append_Output_Context(l_context, 'wsp_id',         TO_CHAR(p_wsp_id));
      append_Output_Context(l_context, 'inf_id',         TO_CHAR(p_inf_id));
      append_Output_Context(l_context, 'req_id',         TO_CHAR(p_req_id));
      append_Output_Context(l_context, 'itm_id',         TO_CHAR(p_itm_id));
      append_Output_Context(l_context, 'rsp_id',         TO_CHAR(p_rsp_id));
      append_Output_Context(l_context, 'correlation_id', p_correlation_id);
      append_Output_Context(l_context, 'person_id',      TO_CHAR(p_person_id));
      append_Output_Context(l_context, 'icusnum',        TO_CHAR(p_icusnum));

      IF l_context IS NOT NULL THEN
         DBMS_OUTPUT.put_line('  context: ' || l_context);
      END IF;

      put_Dbms_Output_Clob(p_details_text);

   EXCEPTION
      WHEN OTHERS THEN
         /*
            DBMS_OUTPUT is only a diagnostic mirror and must never affect
            either persistence or the caller's business flow.
         */
         NULL;
   END write_Dbms_Output;


   ---------------------------------------------------------------------------
   PROCEDURE enable_Log
   IS
   BEGIN
      g_log_enabled := TRUE;
   END enable_Log;


   ---------------------------------------------------------------------------
   PROCEDURE disable_Log
   IS
   BEGIN
      g_log_enabled := FALSE;
   END disable_Log;


   ---------------------------------------------------------------------------
   PROCEDURE set_Min_Level (
      p_level IN Level_t
   )
   IS
   BEGIN
      IF p_level IS NULL THEN
         RAISE_APPLICATION_ERROR(
            -20000,
            'MI_Logger: log level must not be NULL'
         );
      END IF;

      g_min_level := p_level;
   END set_Min_Level;


   ---------------------------------------------------------------------------
   FUNCTION is_Enabled (
      p_level IN Level_t
   )
      RETURN BOOLEAN
   IS
   BEGIN
      IF NOT g_log_enabled THEN
         RETURN FALSE;
      END IF;

      IF p_level IS NULL
         OR p_level <= LEVEL_ALL
         OR p_level >= LEVEL_OFF
      THEN
         RETURN FALSE;
      END IF;

      IF g_min_level = LEVEL_OFF THEN
         RETURN FALSE;
      END IF;

      RETURN p_level >= g_min_level;
   END is_Enabled;


   /*
      Единственная зависимость MI_Logger от корпоративного системного аудита.

      Если Oracle API системного аудита называется иначе,
      меняется только эта функция.
   */
   FUNCTION current_Au_Session_Id
      RETURN NUMBER
   IS
   BEGIN
      RETURN Auditing.V_ID_Session;

   EXCEPTION
      WHEN OTHERS THEN
         RETURN NULL;
   END current_Au_Session_Id;


   /*
      IMPORTANT:

      Выполняется В ОСНОВНОЙ транзакции, до AUTONOMOUS_TRANSACTION.

      Поэтому видит в том числе MI_REQ, созданный текущей транзакцией
      и ещё не закоммиченный.

      Явно переданные значения имеют приоритет.
   */
   PROCEDURE resolve_Context (
      
      p_wsp_id         IN  NUMBER,
      p_inf_id         IN  NUMBER,
      p_req_id         IN  NUMBER,
      
      p_correlation_id IN  VARCHAR2,

      p_wsp_od         OUT NUMBER,
      p_inf_od         OUT NUMBER,
      p_correlation_od OUT VARCHAR2
   )
   IS
      l_inf_id         NUMBER;
      l_wsp_id         NUMBER;
      l_correlation_id VARCHAR2(36);
   BEGIN

      p_wsp_od         := p_wsp_id;
      p_inf_od         := p_inf_id;
      p_correlation_od := SUBSTR(MI_Utils.normalyze_Uuid(p_correlation_id), 1, 36);


      /*
         REQ_ID является наиболее информативным ключом.
         Из него можем получить INF/WSP/CORRELATION.
      */
      IF p_req_id IS NOT NULL
         AND (
               p_inf_od         IS NULL
            OR p_wsp_od         IS NULL
            OR p_correlation_od IS NULL
         )
      THEN
         BEGIN

            SELECT r.inf_id,
                   i.wsp_id,
                   r.correlation_id
              INTO l_inf_id,
                   l_wsp_id,
                   l_correlation_id
              FROM MI_REQ r
              LEFT JOIN MI_INF i
                ON i.inf_id = r.inf_id
             WHERE r.req_id = p_req_id;

            IF p_inf_od IS NULL THEN
               p_inf_od := l_inf_id;
            END IF;

            IF p_wsp_od IS NULL THEN
               p_wsp_od := l_wsp_id;
            END IF;

            IF p_correlation_od IS NULL THEN
               p_correlation_od := l_correlation_id;
            END IF;

         EXCEPTION
            WHEN NO_DATA_FOUND THEN
               NULL;

            WHEN OTHERS THEN
               NULL;
         END;
      END IF;


      /*
         REQ_ID мог отсутствовать, но INF_ID известен.
      */
      IF p_wsp_od IS NULL
         AND p_inf_od IS NOT NULL
      THEN
         BEGIN

            SELECT i.wsp_id
              INTO p_wsp_od
              FROM MI_INF i
             WHERE i.inf_id = p_inf_od;

         EXCEPTION
            WHEN NO_DATA_FOUND THEN
               NULL;

            WHEN OTHERS THEN
               NULL;
         END;
      END IF;

   END resolve_Context;


   /*
      Единственная процедура, создающая автономную транзакцию.

      Никаких SELECT из MI_REQ / MI_INF здесь нет.

      MI_LOG не имеет FK, поэтому autonomous insert не зависит от
      commit state бизнес-транзакции.
   */
   PROCEDURE insert_Row_AT (
      p_au_session_id   IN NUMBER,

      p_level            IN Level_t,
      p_logger_name     IN VARCHAR2,
      p_action_code     IN VARCHAR2,
      p_message_text    IN VARCHAR2,
      p_details_text    IN CLOB,

      p_wsp_id          IN NUMBER,
      p_inf_id          IN NUMBER,

      p_req_id          IN NUMBER,
      p_itm_id          IN NUMBER,
      p_rsp_id          IN NUMBER,

      p_correlation_id  IN VARCHAR2,

      p_person_id       IN NUMBER,
      p_icusnum         IN NUMBER
   )
   IS
      PRAGMA AUTONOMOUS_TRANSACTION;

      l_level_code VARCHAR2(3);
   BEGIN
      l_level_code := level_Code(p_level);

      IF l_level_code IS NULL THEN
         RETURN;
      END IF;

      INSERT INTO MI_LOG (
         au_session_id,

         level_code,
         logger_name,
         action_code,
         message_text,
         details_text,

         wsp_id,
         inf_id,

         req_id,
         itm_id,
         rsp_id,

         correlation_id,

         person_id,
         icusnum
      )
      VALUES (
         p_au_session_id,

         l_level_code,
         SUBSTR(NVL(p_logger_name, '-'),       1, 64),
         SUBSTR(p_action_code,                  1, 64),
         SUBSTR(NVL(p_message_text, '<empty>'),1, 2000),
         p_details_text,

         p_wsp_id,
         p_inf_id,

         p_req_id,
         p_itm_id,
         p_rsp_id,

         p_correlation_id,

         p_person_id,
         p_icusnum
      );

      COMMIT;

   EXCEPTION
      WHEN OTHERS THEN
         ROLLBACK;

         /*
            Никогда не вызываем MI_Logger отсюда:
            иначе получим рекурсивное логирование ошибки logger.
         */
         NULL;

   END insert_Row_AT;


   /* */
   PROCEDURE log (
      p_logger_name    IN VARCHAR2,
      p_message_text   IN VARCHAR2,

      p_level          IN Level_t  DEFAULT LEVEL_DEBUG,

      p_wsp_id         IN NUMBER   DEFAULT NULL,
      p_inf_id         IN NUMBER   DEFAULT NULL,

      p_req_id         IN NUMBER   DEFAULT NULL,
      p_itm_id         IN NUMBER   DEFAULT NULL,
      p_rsp_id         IN NUMBER   DEFAULT NULL,

      p_correlation_id IN VARCHAR2 DEFAULT NULL,

      p_person_id      IN NUMBER   DEFAULT NULL,
      p_icusnum        IN NUMBER   DEFAULT NULL,

      p_action_code    IN VARCHAR2 DEFAULT NULL,
      p_details_text   IN CLOB     DEFAULT NULL
   )
   IS
      l_au_session_id  NUMBER;

      l_wsp_id         NUMBER;
      l_inf_id         NUMBER;
      l_correlation_id VARCHAR2(36);
      l_details_text   CLOB;
      l_subprogram     UTL_CALL_STACK.UNIT_QUALIFIED_NAME;
      l_location       VARCHAR2(4000);
      l_backtrace      VARCHAR2(4000);
      l_reported_layer VARCHAR2(11);
      l_layer          VARCHAR2(3);
      l_log_context    VARCHAR2(32767);
   BEGIN

      IF NOT is_Enabled(p_level) THEN
         RETURN;
      END IF;

      /*
         Важно: всё разрешение контекста выполняется ДО AT.
      */
      resolve_Context(
         p_wsp_id         => p_wsp_id,
         p_inf_id         => p_inf_id,
         p_req_id         => p_req_id,
         p_correlation_id => p_correlation_id,

         p_wsp_od         => l_wsp_id,
         p_inf_od         => l_inf_id,
         p_correlation_od => l_correlation_id
      );

      l_details_text := p_details_text;
      IF p_level >= LEVEL_WARN THEN
         BEGIN
            FOR l_depth IN 2 .. UTL_CALL_STACK.dynamic_depth LOOP
               l_subprogram := UTL_CALL_STACK.subprogram(l_depth);
               IF UPPER(l_subprogram(1)) NOT IN ('MI_LOGGER', 'MI_LOGGER_T') THEN
                  l_location := UTL_CALL_STACK.owner(l_depth) || '.'
                     || UTL_CALL_STACK.concatenate_subprogram(l_subprogram)
                     || ':' || TO_CHAR(UTL_CALL_STACK.unit_line(l_depth));
                  EXIT;
               END IF;
            END LOOP;

            l_log_context := 'log_location=' || NVL(l_location, p_logger_name)
                               || '; operation=' || p_action_code
                               || CASE
                                     WHEN p_rsp_id IS NOT NULL THEN '; entity_type=MI_RESPONSE; entity_id=' || TO_CHAR(p_rsp_id)
                                     WHEN p_itm_id IS NOT NULL THEN '; entity_type=MI_ITEM; entity_id=' || TO_CHAR(p_itm_id)
                                     WHEN p_req_id IS NOT NULL THEN '; entity_type=MI_REQUEST; entity_id=' || TO_CHAR(p_req_id)
                                     WHEN l_inf_id IS NOT NULL THEN '; entity_type=MI_INF; entity_id=' || TO_CHAR(l_inf_id)
                                  END;

            -- Вызывающий код может передать слой первым полем диагностики.
            IF p_details_text IS NOT NULL THEN
               l_reported_layer := DBMS_LOB.SUBSTR(p_details_text, 11, 1);
            END IF;

            IF l_reported_layer IN ('layer=XXI; ', 'layer=XXL; ') THEN
               l_details_text := p_details_text || CHR(10) || l_log_context;
            ELSE
               l_layer := 'XXL';
               IF REGEXP_LIKE(
                     CASE WHEN UTL_CALL_STACK.backtrace_depth > 0
                          THEN UTL_CALL_STACK.backtrace_unit(1)
                          ELSE l_location
                     END,
                     '^(XXI\.)?RD_PKG([.:]|$)',
                     'i'
                  )
               THEN
                  l_layer := 'XXI';
               END IF;

               l_details_text := TO_CLOB('layer=' || l_layer || '; ' || l_log_context);
               IF p_details_text IS NOT NULL THEN
                  l_details_text := l_details_text || CHR(10) || p_details_text;
               END IF;
            END IF;

            l_backtrace := DBMS_UTILITY.format_error_backtrace;
            IF l_backtrace IS NOT NULL THEN
               l_details_text := l_details_text || CHR(10) || 'ERROR STACK:' || CHR(10)
                                || DBMS_UTILITY.format_error_stack || CHR(10) || 'BACKTRACE:' || CHR(10)
                                || l_backtrace;
            END IF;
         EXCEPTION
            WHEN OTHERS THEN
               l_details_text := p_details_text;
         END;
      END IF;


      /*
         DBMS_OUTPUT является диагностическим зеркалом той же записи.
         Если output в клиенте не включён, DBMS_OUTPUT.PUT_LINE является
         no-op. Ошибки/переполнение output buffer изолированы внутри helper.

         Вывод выполняется до проверки AU_SESSION_ID, поэтому диагностика
         остаётся доступной и при проблеме системного audit context.
      */
      write_Dbms_Output(
         p_level          => p_level,
         p_logger_name    => p_logger_name,
         p_action_code    => p_action_code,
         p_message_text   => p_message_text,
         p_details_text   => l_details_text,

         p_wsp_id         => l_wsp_id,
         p_inf_id         => l_inf_id,
         p_req_id         => p_req_id,
         p_itm_id         => p_itm_id,
         p_rsp_id         => p_rsp_id,
         p_correlation_id => l_correlation_id,
         p_person_id      => p_person_id,
         p_icusnum        => p_icusnum
      );


      /*
         Получаем audit session тоже до автономной записи.
      */
      l_au_session_id := current_Au_Session_Id;


      /*
         AU_SESSION_ID является обязательным корпоративным contract.
         Фальшивый -1 не подставляем.
      */
      IF l_au_session_id IS NULL THEN
         RETURN;
      END IF;

      insert_Row_AT(
         p_au_session_id  => l_au_session_id,

         p_level          => p_level,
         p_logger_name    => p_logger_name,
         p_action_code    => p_action_code,
         p_message_text   => p_message_text,
         p_details_text   => l_details_text,

         p_wsp_id         => l_wsp_id,
         p_inf_id         => l_inf_id,

         p_req_id         => p_req_id,
         p_itm_id         => p_itm_id,
         p_rsp_id         => p_rsp_id,

         p_correlation_id => l_correlation_id,

         p_person_id      => p_person_id,
         p_icusnum        => p_icusnum
      );

   EXCEPTION
      WHEN OTHERS THEN
         /*
            Публичный logger никогда не ломает business flow.
         */
         NULL;

   END log;


   PROCEDURE trace (
      p_logger_name    IN VARCHAR2,
      p_message_text   IN VARCHAR2,
      p_wsp_id         IN NUMBER   DEFAULT NULL,
      p_inf_id         IN NUMBER   DEFAULT NULL,
      p_req_id         IN NUMBER   DEFAULT NULL,
      p_itm_id         IN NUMBER   DEFAULT NULL,
      p_rsp_id         IN NUMBER   DEFAULT NULL,
      p_correlation_id IN VARCHAR2 DEFAULT NULL,
      p_person_id      IN NUMBER   DEFAULT NULL,
      p_icusnum        IN NUMBER   DEFAULT NULL,
      p_action_code    IN VARCHAR2 DEFAULT NULL,
      p_details_text   IN CLOB     DEFAULT NULL
   )
   IS
   BEGIN
      log(
         p_logger_name, p_message_text, LEVEL_TRACE,
         p_wsp_id, p_inf_id,
         p_req_id, p_itm_id, p_rsp_id,
         p_correlation_id,
         p_person_id, p_icusnum,
         p_action_code, p_details_text
      );
   END trace;


   PROCEDURE debug (
      p_logger_name    IN VARCHAR2,
      p_message_text   IN VARCHAR2,
      p_wsp_id         IN NUMBER   DEFAULT NULL,
      p_inf_id         IN NUMBER   DEFAULT NULL,
      p_req_id         IN NUMBER   DEFAULT NULL,
      p_itm_id         IN NUMBER   DEFAULT NULL,
      p_rsp_id         IN NUMBER   DEFAULT NULL,
      p_correlation_id IN VARCHAR2 DEFAULT NULL,
      p_person_id      IN NUMBER   DEFAULT NULL,
      p_icusnum        IN NUMBER   DEFAULT NULL,
      p_action_code    IN VARCHAR2 DEFAULT NULL,
      p_details_text   IN CLOB     DEFAULT NULL
   )
   IS
   BEGIN
      log(
         p_logger_name, p_message_text, LEVEL_DEBUG,
         p_wsp_id, p_inf_id,
         p_req_id, p_itm_id, p_rsp_id,
         p_correlation_id,
         p_person_id, p_icusnum,
         p_action_code, p_details_text
      );
   END debug;


   PROCEDURE info (
      p_logger_name    IN VARCHAR2,
      p_message_text   IN VARCHAR2,
      p_wsp_id         IN NUMBER   DEFAULT NULL,
      p_inf_id         IN NUMBER   DEFAULT NULL,
      p_req_id         IN NUMBER   DEFAULT NULL,
      p_itm_id         IN NUMBER   DEFAULT NULL,
      p_rsp_id         IN NUMBER   DEFAULT NULL,
      p_correlation_id IN VARCHAR2 DEFAULT NULL,
      p_person_id      IN NUMBER   DEFAULT NULL,
      p_icusnum        IN NUMBER   DEFAULT NULL,
      p_action_code    IN VARCHAR2 DEFAULT NULL,
      p_details_text   IN CLOB     DEFAULT NULL
   )
   IS
   BEGIN
      log(
         p_logger_name, p_message_text, LEVEL_INFO,
         p_wsp_id, p_inf_id,
         p_req_id, p_itm_id, p_rsp_id,
         p_correlation_id,
         p_person_id, p_icusnum,
         p_action_code, p_details_text
      );
   END info;


   PROCEDURE warn (
      p_logger_name    IN VARCHAR2,
      p_message_text   IN VARCHAR2,
      p_wsp_id         IN NUMBER   DEFAULT NULL,
      p_inf_id         IN NUMBER   DEFAULT NULL,
      p_req_id         IN NUMBER   DEFAULT NULL,
      p_itm_id         IN NUMBER   DEFAULT NULL,
      p_rsp_id         IN NUMBER   DEFAULT NULL,
      p_correlation_id IN VARCHAR2 DEFAULT NULL,
      p_person_id      IN NUMBER   DEFAULT NULL,
      p_icusnum        IN NUMBER   DEFAULT NULL,
      p_action_code    IN VARCHAR2 DEFAULT NULL,
      p_details_text   IN CLOB     DEFAULT NULL
   )
   IS
   BEGIN
      log(
         p_logger_name, p_message_text, LEVEL_WARN,
         p_wsp_id, p_inf_id,
         p_req_id, p_itm_id, p_rsp_id,
         p_correlation_id,
         p_person_id, p_icusnum,
         p_action_code, p_details_text
      );
   END warn;


   PROCEDURE error (
      p_logger_name    IN VARCHAR2,
      p_message_text   IN VARCHAR2,
      p_wsp_id         IN NUMBER   DEFAULT NULL,
      p_inf_id         IN NUMBER   DEFAULT NULL,
      p_req_id         IN NUMBER   DEFAULT NULL,
      p_itm_id         IN NUMBER   DEFAULT NULL,
      p_rsp_id         IN NUMBER   DEFAULT NULL,
      p_correlation_id IN VARCHAR2 DEFAULT NULL,
      p_person_id      IN NUMBER   DEFAULT NULL,
      p_icusnum        IN NUMBER   DEFAULT NULL,
      p_action_code    IN VARCHAR2 DEFAULT NULL,
      p_details_text   IN CLOB     DEFAULT NULL
   )
   IS
   BEGIN
      log(
         p_logger_name, p_message_text, LEVEL_ERROR,
         p_wsp_id, p_inf_id,
         p_req_id, p_itm_id, p_rsp_id,
         p_correlation_id,
         p_person_id, p_icusnum,
         p_action_code, p_details_text
      );
   END error;


   PROCEDURE fatal (
      p_logger_name    IN VARCHAR2,
      p_message_text   IN VARCHAR2,
      p_wsp_id         IN NUMBER   DEFAULT NULL,
      p_inf_id         IN NUMBER   DEFAULT NULL,
      p_req_id         IN NUMBER   DEFAULT NULL,
      p_itm_id         IN NUMBER   DEFAULT NULL,
      p_rsp_id         IN NUMBER   DEFAULT NULL,
      p_correlation_id IN VARCHAR2 DEFAULT NULL,
      p_person_id      IN NUMBER   DEFAULT NULL,
      p_icusnum        IN NUMBER   DEFAULT NULL,
      p_action_code    IN VARCHAR2 DEFAULT NULL,
      p_details_text   IN CLOB     DEFAULT NULL
   )
   IS
   BEGIN
      log(
         p_logger_name, p_message_text, LEVEL_FATAL,
         p_wsp_id, p_inf_id,
         p_req_id, p_itm_id, p_rsp_id,
         p_correlation_id,
         p_person_id, p_icusnum,
         p_action_code, p_details_text
      );
   END fatal;


   ----------------------------------------------------------------------------
   PROCEDURE enter_f (
      p_logger_name    IN VARCHAR2,
      p_function_name  IN VARCHAR2,
      p_message_text   IN VARCHAR2 DEFAULT NULL,
      p_parameters     IN CLOB     DEFAULT NULL,

      p_wsp_id         IN NUMBER   DEFAULT NULL,
      p_inf_id         IN NUMBER   DEFAULT NULL,
      p_req_id         IN NUMBER   DEFAULT NULL,
      p_itm_id         IN NUMBER   DEFAULT NULL,
      p_rsp_id         IN NUMBER   DEFAULT NULL,
      p_correlation_id IN VARCHAR2 DEFAULT NULL,
      p_person_id      IN NUMBER   DEFAULT NULL,
      p_icusnum        IN NUMBER   DEFAULT NULL
   )
   IS
      l_message VARCHAR2(32767);
   BEGIN
      l_message := NVL(p_function_name, '-');

      IF p_message_text IS NOT NULL THEN
         l_message :=
            l_message
            || ': '
            || p_message_text;
      END IF;

      trace(
         p_logger_name    => p_logger_name,
         p_message_text   => l_message,

         p_wsp_id         => p_wsp_id,
         p_inf_id         => p_inf_id,
         p_req_id         => p_req_id,
         p_itm_id         => p_itm_id,
         p_rsp_id         => p_rsp_id,
         p_correlation_id => p_correlation_id,
         p_person_id      => p_person_id,
         p_icusnum        => p_icusnum,

         p_action_code    => 'enter_f',
         p_details_text   => p_parameters
      );
   END enter_f;


   ----------------------------------------------------------------------------
   PROCEDURE exit_f (
      p_logger_name    IN VARCHAR2,
      p_function_name  IN VARCHAR2,
      p_message_text   IN VARCHAR2 DEFAULT NULL,
      p_details_text   IN CLOB     DEFAULT NULL,

      p_wsp_id         IN NUMBER   DEFAULT NULL,
      p_inf_id         IN NUMBER   DEFAULT NULL,
      p_req_id         IN NUMBER   DEFAULT NULL,
      p_itm_id         IN NUMBER   DEFAULT NULL,
      p_rsp_id         IN NUMBER   DEFAULT NULL,
      p_correlation_id IN VARCHAR2 DEFAULT NULL,
      p_person_id      IN NUMBER   DEFAULT NULL,
      p_icusnum        IN NUMBER   DEFAULT NULL
   )
   IS
      l_message VARCHAR2(32767);
   BEGIN
      l_message := NVL(p_function_name, '-');

      IF p_message_text IS NOT NULL THEN
         l_message :=
            l_message
            || ': '
            || p_message_text;
      END IF;

      trace(
         p_logger_name    => p_logger_name,
         p_message_text   => l_message,

         p_wsp_id         => p_wsp_id,
         p_inf_id         => p_inf_id,
         p_req_id         => p_req_id,
         p_itm_id         => p_itm_id,
         p_rsp_id         => p_rsp_id,
         p_correlation_id => p_correlation_id,
         p_person_id      => p_person_id,
         p_icusnum        => p_icusnum,

         p_action_code    => 'exit_f',
         p_details_text   => p_details_text
      );
   END exit_f;


   ----------------------------------------------------------------------------
   PROCEDURE variable_Value (
      p_logger_name    IN VARCHAR2,
      p_variable_name  IN VARCHAR2,
      p_value_text     IN VARCHAR2,

      p_wsp_id         IN NUMBER   DEFAULT NULL,
      p_inf_id         IN NUMBER   DEFAULT NULL,
      p_req_id         IN NUMBER   DEFAULT NULL,
      p_itm_id         IN NUMBER   DEFAULT NULL,
      p_rsp_id         IN NUMBER   DEFAULT NULL,
      p_correlation_id IN VARCHAR2 DEFAULT NULL,
      p_person_id      IN NUMBER   DEFAULT NULL,
      p_icusnum        IN NUMBER   DEFAULT NULL,

      p_details_text   IN CLOB     DEFAULT NULL
   )
   IS
   BEGIN
      trace(
         p_logger_name    => p_logger_name,
         p_message_text   =>
              NVL(p_variable_name, '-')
           || ' = '
           || NVL(p_value_text, '<NULL>'),

         p_wsp_id         => p_wsp_id,
         p_inf_id         => p_inf_id,
         p_req_id         => p_req_id,
         p_itm_id         => p_itm_id,
         p_rsp_id         => p_rsp_id,
         p_correlation_id => p_correlation_id,
         p_person_id      => p_person_id,
         p_icusnum        => p_icusnum,

         p_action_code    => 'val',
         p_details_text   => p_details_text
      );
   END variable_Value;


   ----------------------------------------------------------------------------
   PROCEDURE label (
      p_logger_name    IN VARCHAR2,
      p_message_text   IN VARCHAR2,

      p_wsp_id         IN NUMBER   DEFAULT NULL,
      p_inf_id         IN NUMBER   DEFAULT NULL,
      p_req_id         IN NUMBER   DEFAULT NULL,
      p_itm_id         IN NUMBER   DEFAULT NULL,
      p_rsp_id         IN NUMBER   DEFAULT NULL,
      p_correlation_id IN VARCHAR2 DEFAULT NULL,
      p_person_id      IN NUMBER   DEFAULT NULL,
      p_icusnum        IN NUMBER   DEFAULT NULL,

      p_details_text   IN CLOB     DEFAULT NULL
   )
   IS
   BEGIN
      debug(
         p_logger_name    => p_logger_name,
         p_message_text   => p_message_text,

         p_wsp_id         => p_wsp_id,
         p_inf_id         => p_inf_id,
         p_req_id         => p_req_id,
         p_itm_id         => p_itm_id,
         p_rsp_id         => p_rsp_id,
         p_correlation_id => p_correlation_id,
         p_person_id      => p_person_id,
         p_icusnum        => p_icusnum,

         p_action_code    => 'label',
         p_details_text   => p_details_text
      );
   END label;


   ----------------------------------------------------------------------------
   PROCEDURE call_Stack (
      p_logger_name    IN VARCHAR2,
      p_message_text   IN VARCHAR2 DEFAULT NULL,

      p_wsp_id         IN NUMBER   DEFAULT NULL,
      p_inf_id         IN NUMBER   DEFAULT NULL,
      p_req_id         IN NUMBER   DEFAULT NULL,
      p_itm_id         IN NUMBER   DEFAULT NULL,
      p_rsp_id         IN NUMBER   DEFAULT NULL,
      p_correlation_id IN VARCHAR2 DEFAULT NULL,
      p_person_id      IN NUMBER   DEFAULT NULL,
      p_icusnum        IN NUMBER   DEFAULT NULL
   )
   IS
   BEGIN
      debug(
         p_logger_name    => p_logger_name,
         p_message_text   => NVL(p_message_text, 'call stack'),

         p_wsp_id         => p_wsp_id,
         p_inf_id         => p_inf_id,
         p_req_id         => p_req_id,
         p_itm_id         => p_itm_id,
         p_rsp_id         => p_rsp_id,
         p_correlation_id => p_correlation_id,
         p_person_id      => p_person_id,
         p_icusnum        => p_icusnum,

         p_action_code    => 'call_stack',
         p_details_text   => DBMS_UTILITY.format_call_stack
      );
   END call_Stack;


   ----------------------------------------------------------------------------
   PROCEDURE put_Version (
      p_logger_name   IN VARCHAR2,
      p_object_name   IN VARCHAR2,
      p_version_text  IN VARCHAR2,

      p_wsp_id        IN NUMBER   DEFAULT NULL,
      p_inf_id        IN NUMBER   DEFAULT NULL
   )
   IS
   BEGIN
      info(
         p_logger_name  => p_logger_name,
         p_message_text =>
              NVL(p_object_name, '-')
           || ': '
           || NVL(p_version_text, '<NULL>'),

         p_wsp_id       => p_wsp_id,
         p_inf_id       => p_inf_id,

         p_action_code  => 'version'
      );
   END put_Version;

END MI_Logger;
/
