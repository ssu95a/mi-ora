CREATE OR REPLACE PACKAGE MI_License_Api
IS

   /* 
      MI. Служба ведения и проверки лицензии 
      
      Работа строиться вокруг таблицы MI_LIC
   */
   VERSION CONSTANT VARCHAR2(100) := '$Id: {1.1.0} {14.12.2026} Sulimoff$';

   /* Версия */
   FUNCTION get_Version
      RETURN VARCHAR2;

   /* Проверка лицензии */
   FUNCTION check_License( p_lic_Id IN INTEGER )
      RETURN BOOLEAN;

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
