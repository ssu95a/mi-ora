SET SERVEROUTPUT ON SIZE UNLIMITED
WHENEVER SQLERROR EXIT SQL.SQLCODE ROLLBACK

DECLARE
   l_name DCL.T_Name;
   l_log  MI_Logger_T := MI_Logger_T('mi.transaction.smoke', 'MI_TRANSACTION_SMOKE');

   PROCEDURE assert_True(p_condition IN BOOLEAN, p_info IN VARCHAR2)
   IS
   BEGIN
      IF p_condition IS NULL OR NOT p_condition THEN
         RAISE_APPLICATION_ERROR(-20990, 'MI_Transaction smoke: ' || p_info);
      END IF;
   END assert_True;
BEGIN
   SAVEPOINT mi_transaction_smoke;

   MI_Transaction.create_Savepoint(l_name);
   assert_True(l_name IS NOT NULL, 'savepoint name is missing');
   MI_Transaction.rollback_Savepoint(l_name, l_log);
   assert_True(l_name IS NULL, 'rollback must consume the savepoint name');
   MI_Transaction.rollback_Savepoint(l_name, l_log);

   MI_Transaction.create_Savepoint(l_name);
   ROLLBACK TO mi_transaction_smoke;

   BEGIN
      MI_Transaction.rollback_Savepoint(l_name, l_log);
      assert_True(FALSE, 'rollback to an invalidated savepoint must raise');
   EXCEPTION
      WHEN MI_Transaction.savepoint_Failed_Exc THEN
         assert_True(l_name IS NULL, 'failed rollback must consume the savepoint name');
         assert_True(INSTR(SQLERRM, 'MI_TRANSACTION_ROLLBACK_FAILED') > 0, 'missing failure diagnostic');
   END;

   DBMS_OUTPUT.put_line('MI_Transaction smoke passed');
END;
/
