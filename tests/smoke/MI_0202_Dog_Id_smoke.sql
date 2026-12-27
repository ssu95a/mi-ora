-- SQL*Plus: @tests/smoke/MI_0202_Dog_Id_smoke.sql <itm_id> <iqdgident>
-- Передайте ITM_ID успешного вклада и IQDGIDENT созданного договора.
SET DEFINE ON
SET SERVEROUTPUT ON SIZE UNLIMITED
WHENEVER SQLERROR EXIT SQL.SQLCODE ROLLBACK

DECLARE
   c_itm_id       CONSTANT MI_0202.ITM_ID%TYPE    := &1;
   c_dog_id       CONSTANT QDG_MF.IQDGIDENT%TYPE  := &2;
   c_missing_dog  CONSTANT QDG_MF.IQDGIDENT%TYPE  := -1;
   l_req_id                MI_0202.REQ_ID%TYPE;
   l_fixture_id            MI_0202.ITM_ID%TYPE;
   l_other_fixture_id      MI_0202.ITM_ID%TYPE;
   l_count                 PLS_INTEGER;

   PROCEDURE assert_True(p_check IN BOOLEAN, p_info IN VARCHAR2)
   IS
   BEGIN
      IF p_check IS NULL OR NOT p_check THEN
         RAISE_APPLICATION_ERROR(-20990, 'MI_0202 DOG_ID smoke: ' || p_info);
      END IF;
   END assert_True;
BEGIN
   SAVEPOINT mi_0202_dog_id_smoke;

   SELECT MAX(i.REQ_ID)
     INTO l_req_id
     FROM MI_0202 i
     JOIN QDG_MF q ON q.IQDGIDENT = i.DOG_ID
    WHERE i.ITM_ID = c_itm_id
      AND q.IQDGIDENT = c_dog_id;
   assert_True(l_req_id IS NOT NULL, 'item does not reference the expected deposit contract');

   INSERT INTO MI_0202 (EXTERNAL_UUID, REQ_ID, KIND)
   VALUES (MI_Utils.uuid_V7, l_req_id, 'Appeal')
   RETURNING ITM_ID INTO l_fixture_id;

   INSERT INTO MI_0202 (EXTERNAL_UUID, REQ_ID, KIND)
   VALUES (MI_Utils.uuid_V7, l_req_id, 'Appeal')
   RETURNING ITM_ID INTO l_other_fixture_id;

   SELECT COUNT(*) INTO l_count
     FROM MI_0202
    WHERE ITM_ID IN (l_fixture_id, l_other_fixture_id)
      AND DOG_ID IS NULL
      AND CONTRACT_PDF IS NULL
      AND PDF_CREATED_AT IS NULL;
   assert_True(l_count = 2, 'two items must allow NULL contract and PDF fields');

   BEGIN
      UPDATE MI_0202 SET DOG_ID = c_dog_id WHERE ITM_ID = l_fixture_id;
      assert_True(FALSE, 'duplicate DOG_ID accepted');
   EXCEPTION
      WHEN DUP_VAL_ON_INDEX THEN
         assert_True(INSTR(SQLERRM, 'UK_MI_0202__DOG_ID') > 0, 'unexpected unique key: ' || SQLERRM);
   END;

   SELECT COUNT(*) INTO l_count FROM QDG_MF WHERE IQDGIDENT = c_missing_dog;
   assert_True(l_count = 0, 'the reserved missing IQDGIDENT already exists');

   BEGIN
      UPDATE MI_0202 SET DOG_ID = c_missing_dog WHERE ITM_ID = l_fixture_id;
      assert_True(FALSE, 'orphan DOG_ID accepted');
   EXCEPTION
      WHEN OTHERS THEN
         IF SQLCODE <> -2291 OR INSTR(SQLERRM, 'FK_MI_0202__DOG_ID') = 0 THEN
            RAISE;
         END IF;
   END;

   ROLLBACK TO mi_0202_dog_id_smoke;
   DBMS_OUTPUT.put_line('MI_0202 DOG_ID smoke PASSED');
EXCEPTION
   WHEN OTHERS THEN
      ROLLBACK TO mi_0202_dog_id_smoke;
      RAISE;
END;
/
