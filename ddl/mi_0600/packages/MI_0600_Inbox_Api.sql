CREATE OR REPLACE PACKAGE MI_0600_Inbox_Api
AUTHID DEFINER
IS
   VERSION CONSTANT VARCHAR2(100) := '$Id: {1.0.0} {05.12.2026} $';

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
   PROCEDURE take_Archive (
      p_itm_id    IN  MI_0600.ITM_ID%TYPE,
      p_bzip_data OUT MI_0600.BZIP_DATA%TYPE,
      p_ret_code  OUT NUMBER
   )
   IS
      l_itm_id MI_0600.ITM_ID%TYPE;
   BEGIN
      p_bzip_data := NULL;
      p_ret_code  := MI_0600_Api.RET_NO_DATA;

      BEGIN
         SELECT i.ITM_ID
           INTO l_itm_id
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
            RETURN;
      END;

      UPDATE MI_0600
         SET TAKEN_AT = SYSTIMESTAMP
       WHERE ITM_ID = l_itm_id
         AND READY_AT IS NOT NULL
         AND TAKEN_AT IS NULL
         AND BZIP_DATA IS NOT NULL
       RETURNING BZIP_DATA INTO p_bzip_data;

      IF SQL%ROWCOUNT = 1 THEN
         p_ret_code := MI_0600_Api.RET_OK;
      ELSE
         p_bzip_data := NULL;
      END IF;
   END take_Archive;
END MI_0600_Inbox_Api;
/
