SET SERVEROUTPUT ON SIZE UNLIMITED
WHENEVER SQLERROR EXIT SQL.SQLCODE ROLLBACK
-- Run in a dedicated test session. The last block resets the schedule cache.

DECLARE
   l_ns           MI_CACHE.CACHE_NS%TYPE := 'MI_CACHE_SMOKE.' || RAWTOHEX(SYS_GUID());
   l_other_ns     MI_CACHE.CACHE_NS%TYPE := l_ns || '.OTHER';
   l_session_id   MI_CACHE.SESSION_ID%TYPE := DBMS_SESSION.unique_Session_Id;
   l_json         CLOB;
   l_deleted      PLS_INTEGER;

   PROCEDURE assert_True(p_ok IN BOOLEAN, p_info IN VARCHAR2)
   IS
   BEGIN
      IF p_ok IS NULL OR NOT p_ok THEN
         RAISE_APPLICATION_ERROR(-20990, 'MI_CACHE smoke: ' || p_info);
      END IF;
   END assert_True;

   PROCEDURE clean_Up
   IS
   BEGIN
      IF DBMS_LOB.isTemporary(l_json) = 1 THEN
         DBMS_LOB.freeTemporary(l_json);
      END IF;
      MI_Cache_Api.invalidate_Global_Namespace(l_ns);
      MI_Cache_Api.invalidate_Namespace(l_ns);
      MI_Cache_Api.invalidate_Global_Namespace(l_other_ns);
   END clean_Up;

   PROCEDURE create_Old_Row
   IS
      PRAGMA AUTONOMOUS_TRANSACTION;
   BEGIN
      INSERT INTO MI_CACHE (SESSION_ID, CACHE_NS, CACHE_KEY, CACHE_VAL, DT_LOADED)
      VALUES (l_session_id, l_ns, 'old', 'old', SYSDATE - 1);
      COMMIT;
   EXCEPTION
      WHEN OTHERS THEN
         ROLLBACK;
         RAISE;
   END create_Old_Row;
BEGIN
   SAVEPOINT before_cache_smoke;
   INSERT INTO MI_CACHE (CACHE_NS, CACHE_KEY, CACHE_VAL)
   VALUES (l_ns, 'caller', 'uncommitted');

   MI_Cache_Api.put_Global_Value(l_ns, 'value', 'shared');
   assert_True(MI_Cache_Api.get_Global_Value(l_ns, 'caller') IS NULL,
               'autonomous read saw the caller''s uncommitted insert');
   assert_True(MI_Cache_Api.get_Global_Value(l_ns, 'value') = 'shared', 'shared cache miss');
   ROLLBACK TO before_cache_smoke;
   assert_True(MI_Cache_Api.get_Global_Value(l_ns, 'value') = 'shared', 'caller rollback removed the cached value');

   MI_Cache_Api.put_Value(l_ns, 'value', 'session');
   MI_Cache_Api.put_Global_Value(l_other_ns, 'value', 'other namespace');
   assert_True(MI_Cache_Api.get_Value(l_ns, 'value') = 'session', 'session cache miss');
   assert_True(MI_Cache_Api.get_Global_Value(l_other_ns, 'value') = 'other namespace', 'namespace collision');
   assert_True(MI_Cache_Api.get_Value(l_other_ns, 'value') IS NULL, 'session read found a global entry');

   MI_Cache_Api.put_Global_Value(l_ns, 'value');
   MI_Cache_Api.put_Global_Value(l_ns, 'value', 'scalar', TO_CLOB('{"use":1}'));
   MI_Cache_Api.put_Global_Value(l_ns, 'value', RPAD('x', 4000, 'x') || 'x');
   MI_Cache_Api.put_Global_Value(l_ns, 'value', p_cache_json => TO_CLOB('{broken'));
   MI_Cache_Api.put_Global_Value(l_ns, RPAD('x', 101, 'x'), 'invalid key');
   assert_True(MI_Cache_Api.get_Global_Value(l_ns, NULL) IS NULL, 'invalid key returned a value');
   assert_True(MI_Cache_Api.get_Global_Value(l_ns, 'value') = 'shared', 'invalid input changed the entry');

   MI_Cache_Api.put_Global_Value(l_ns, 'value', p_cache_json => TO_CLOB('{"use":1}'));
   assert_True(MI_Cache_Api.get_Global_Value(l_ns, 'value') IS NULL, 'writing JSON left the scalar value');
   l_json := MI_Cache_Api.get_Global_Json(l_ns, 'value');
   MI_Cache_Api.invalidate_Global_Key(l_ns, 'value');
   assert_True(DBMS_LOB.substr(l_json, 30) = '{"use":1}', 'returned JSON did not survive invalidation');
   DBMS_LOB.freeTemporary(l_json);
   ROLLBACK TO before_cache_smoke;
   l_json := MI_Cache_Api.get_Global_Json(l_ns, 'value');
   assert_True(l_json IS NULL, 'caller rollback restored invalidated JSON');
   assert_True(MI_Cache_Api.get_Value(l_ns, 'value') = 'session', 'shared invalidation removed session value');

   create_Old_Row;
   assert_True(MI_Cache_Api.get_Value(l_ns, 'old') = 'old', 'read filtered an old entry');
   MI_Cache_Api.purge_Expired(l_ns, SYSDATE - 0.5, l_deleted);
   assert_True(l_deleted = 1, 'purge did not remove the old session entry');
   assert_True(MI_Cache_Api.get_Value(l_ns, 'old') IS NULL, 'old entry still exists after purge');
   assert_True(MI_Cache_Api.get_Global_Value(l_other_ns, 'value') = 'other namespace', 'purge affected another namespace');

   clean_Up;
   DBMS_OUTPUT.put_line('MI_Cache_Api smoke PASSED');
EXCEPTION
   WHEN OTHERS THEN
      ROLLBACK;
      clean_Up;
      RAISE;
END;
/

DECLARE
   cNamespace CONSTANT MI_CACHE.CACHE_NS%TYPE := 'MI_0600.SCHEDULE';
   cDay       CONSTANT DATE := DATE '2036-02-29';
   cDay_Key   CONSTANT MI_CACHE.CACHE_KEY%TYPE := '2036-02-29';
   l_today    DATE := TRUNC(SYSDATE);
   l_use      PLS_INTEGER;
   l_workday  PLS_INTEGER;
   l_beg      VARCHAR2(5);
   l_end      VARCHAR2(5);
   l_json     VARCHAR2(4000);
   l_day      DATE;
   l_code     PLS_INTEGER;
   l_info     VARCHAR2(4000);
   l_count    PLS_INTEGER;
   l_date_format VARCHAR2(100);
   l_calendar    VARCHAR2(100);

   PROCEDURE check_At(p_second IN PLS_INTEGER, p_working IN VARCHAR2)
   IS
      l_working VARCHAR2(5);
      l_date_text VARCHAR2(10);
   BEGIN
      MI_0600_Api.get_Schedule_Config(l_use, l_workday, l_beg, l_end, l_json,
                                    l_day, l_code, l_info, cDay + p_second / 86400);
      SELECT JSON_VALUE(l_json, '$.working' RETURNING VARCHAR2(5) ERROR ON ERROR),
             JSON_VALUE(l_json, '$.resolvedDate' RETURNING VARCHAR2(10) ERROR ON ERROR)
        INTO l_working, l_date_text
        FROM DUAL;
      IF l_code IS NULL OR l_code <> MI_0600_Api.RET_OK OR l_working IS NULL
         OR l_working <> p_working OR l_day IS NULL OR l_day <> cDay
         OR NVL(l_date_text, '-') <> cDay_Key
         OR l_use IS NULL OR l_use <> 1 OR l_workday IS NULL OR l_workday <> 1
      THEN
         RAISE_APPLICATION_ERROR(-20990, 'MI_0600 schedule cache smoke at second ' || p_second || ': ' || l_info);
      END IF;
      IF p_working = 'true' AND (NVL(l_beg, '-') <> '10:00' OR NVL(l_end, '-') <> '18:00') THEN
         RAISE_APPLICATION_ERROR(-20990, 'MI_0600 schedule cache smoke: cached hours differ');
      END IF;
   END check_At;
BEGIN
   SELECT VALUE INTO l_date_format FROM NLS_SESSION_PARAMETERS WHERE PARAMETER = 'NLS_DATE_FORMAT';
   SELECT VALUE INTO l_calendar FROM NLS_SESSION_PARAMETERS WHERE PARAMETER = 'NLS_CALENDAR';
   DBMS_SESSION.set_Nls('NLS_DATE_FORMAT', '''DD.MM.RR''');
   DBMS_SESSION.set_Nls('NLS_CALENDAR', '''Thai Buddha''');
   MI_Cache_Api.put_Global_Value(cNamespace, cDay_Key,
                               p_cache_json => TO_CLOB('{"use":1,"workday":1,"beg":"10:00","end":"18:00"}'));
   check_At(10 * 3600 - 1, 'false');
   check_At(10 * 3600, 'true');
   check_At(22 * 3600, 'false');
   DBMS_SESSION.set_Nls('NLS_DATE_FORMAT', DBMS_ASSERT.enquote_Literal(l_date_format));
   DBMS_SESSION.set_Nls('NLS_CALENDAR', DBMS_ASSERT.enquote_Literal(l_calendar));

   SAVEPOINT before_schedule_cache_smoke;
   MI_0600_Api.reset_Schedule_Cache;
   ROLLBACK TO before_schedule_cache_smoke;
   SELECT COUNT(*) INTO l_count FROM MI_CACHE
    WHERE SESSION_ID = '*' AND CACHE_NS = cNamespace AND CACHE_KEY = cDay_Key;
   IF l_count <> 0 THEN
      RAISE_APPLICATION_ERROR(-20990, 'MI_0600 schedule cache smoke: reset did not persist');
   END IF;

   MI_0600_Api.get_Schedule_Config(l_use, l_workday, l_beg, l_end, l_json,
                                 l_day, l_code, l_info, l_today + 12 / 24);
   SELECT COUNT(*) INTO l_count FROM MI_CACHE
    WHERE SESSION_ID = '*' AND CACHE_NS = cNamespace
      AND CACHE_KEY = TO_CHAR(EXTRACT(YEAR FROM l_today), 'FM0000')
                   || '-' || TO_CHAR(EXTRACT(MONTH FROM l_today), 'FM00')
                   || '-' || TO_CHAR(EXTRACT(DAY FROM l_today), 'FM00')
      AND CACHE_JSON IS JSON;
   IF l_code IS NULL OR l_code <> MI_0600_Api.RET_OK OR l_count <> 1 THEN
      RAISE_APPLICATION_ERROR(-20990, 'MI_0600 schedule cache smoke: load on miss failed: ' || l_info);
   END IF;
   DBMS_OUTPUT.put_line('MI_0600 schedule cache smoke PASSED');
EXCEPTION
   WHEN OTHERS THEN
      ROLLBACK;
      MI_Cache_Api.invalidate_Global_Key(cNamespace, cDay_Key);
      RAISE;
END;
/
