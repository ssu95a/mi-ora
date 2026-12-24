CREATE OR REPLACE PACKAGE MI_License_Api
IS

   /* 
      MI-edo. Служба ведения и проверки лицензии 
      
      Работа строится вокруг таблицы MI_LIC
   */
   VERSION CONSTANT VARCHAR2(100) := '$Id: {1.2.0} {24.12.2026} Sulimoff$';

   /* Версия */
   FUNCTION get_Version
      RETURN VARCHAR2;


   /* Проверка лицензии */
   FUNCTION check_License( p_lic_Id IN INTEGER )
      RETURN BOOLEAN;


   /* Проверка лицензии. 
      SQL версия. 
      Если лицензия нет, то уточняем причину.
   */
   PROCEDURE check_Lic( p_lic_Id IN INTEGER, p_res_Code OUT VARCHAR2, p_res_Info OUT VARCHAR2 );
   
 
   /* Получение общего списка лицензий */
   FUNCTION get_Licenses( p_lic_Kind IN CHAR )
      RETURN SYS.ODCINUMBERLIST;

      
   /* Получение доступного списка лицензий */
   FUNCTION get_Available_Licenses( p_lic_Kind IN CHAR )
      RETURN SYS.ODCINUMBERLIST;

END MI_License_Api;
/
CREATE OR REPLACE PACKAGE BODY MI_License_Api
IS
   /* */
   FUNCTION get_Version
      RETURN VARCHAR2
   IS
   BEGIN
      RETURN VERSION;
   END get_Version;


   /* Проверка лицензии */
   FUNCTION check_License( p_lic_Id IN INTEGER )
      RETURN BOOLEAN
   IS
   BEGIN
      RETURN QTRN.Get_Bank_Name(issc => p_lic_Id) IS NOT NULL;
   END check_License;


   /* Проверка лицензии. 
      SQL версия. 
      Если лицензия нет, то уточняем причину
   */
   PROCEDURE check_Lic( p_lic_Id IN INTEGER, p_res_Code OUT VARCHAR2, p_res_Info OUT VARCHAR2 )
   IS
   BEGIN
      
      p_res_Code := CASE WHEN QTRN.Get_Bank_Name(issc => p_lic_Id) IS NULL THEN 0 ELSE 1 END;
      
      IF p_res_Code = 0 THEN
      
         DECLARE
            l_name ssc.csscname%TYPE;
         BEGIN
               
            SELECT ssc.csscname 
              INTO l_name
              FROM ssc 
             WHERE ssc.issccode = p_lic_Id;
             
            p_res_Info := 'Отсутсвует лицензия на модуль ' || p_lic_Id || ' - "' || l_name ||'"'; 
         
         EXCEPTION      
            WHEN no_data_found THEN
                 p_res_Info := 'Отсутсвует запись с кодом' || p_lic_Id || ', в общем реестре лицензий ЦАБС XXI век.'; 
         END;
         
      END IF;
      
   END check_Lic;


   /* Получение общего списка лицензий */
   FUNCTION get_Licenses( p_lic_Kind IN CHAR )
      RETURN SYS.ODCINUMBERLIST
   IS
      l_ret_List SYS.ODCINUMBERLIST;
   BEGIN
   
      SELECT lic_Id
        BULK COLLECT INTO l_ret_List
        FROM mi_lic
       WHERE 
             lic_kind = p_lic_Kind
       ORDER 
             BY lic_Id;

      RETURN l_ret_List;

   END get_Licenses;

      
   /* Получение доступного списка лицензий */
   FUNCTION get_Available_Licenses( p_lic_Kind IN CHAR )
      RETURN SYS.ODCINUMBERLIST
   IS
      l_ret_List SYS.ODCINUMBERLIST;
   BEGIN
   
      SELECT lic_Id
        BULK COLLECT INTO l_ret_List
        FROM mi_lic
       WHERE 
             lic_kind = p_lic_Kind AND QTRN.Get_Bank_Name(issc => lic_Id) IS NOT NULL
       ORDER BY 
             lic_Id;

      RETURN l_ret_List;

   END get_Available_Licenses;


END MI_License_Api;
/
