-- Oracle 12.1. Initial DDL for MI_0202.
--
-- Социальные счета. Договор социального вклада/счёта.
--
-- Prerequisites:
--    MI_REQ(REQ_ID);
--    MI_PERSON(PERSON_ID);
--    CUS(ICUSNUM);
--    QDG_MF(IQDGIDENT);
--    global sequence S_MI_ITM;
--    tablespaces USERS and INDEXES.
--
-- This is a creation/model-import script, not a repeatable migration.

-- SQL*Plus подставляет тип идентификатора договора из словаря целевой схемы.
SET DEFINE ON
COLUMN MI_0202_DOG_ID_TYPE NEW_VALUE MI_0202_DOG_ID_TYPE NOPRINT
SELECT NVL(MAX(
          CASE
             WHEN DATA_PRECISION IS NULL AND DATA_SCALE IS NULL THEN 'NUMBER'
             ELSE 'NUMBER(' || NVL(TO_CHAR(DATA_PRECISION, 'TM9'), '*')
                  || ',' || TO_CHAR(NVL(DATA_SCALE, 0), 'TM9') || ')'
          END
       ), 'QDG_MF_IQDGIDENT_TYPE_REQUIRED') AS MI_0202_DOG_ID_TYPE
  FROM ALL_TAB_COLUMNS
 WHERE OWNER = SYS_CONTEXT('USERENV', 'CURRENT_SCHEMA')
   AND TABLE_NAME = 'QDG_MF'
   AND COLUMN_NAME = 'IQDGIDENT'
   AND DATA_TYPE = 'NUMBER';

CREATE TABLE MI_0202
(
   ITM_ID            INTEGER
                        DEFAULT ON NULL S_MI_ITM.NEXTVAL NOT NULL,

   EXTERNAL_UUID     CHAR(36)       NOT NULL,
   REQ_ID            INTEGER        NOT NULL,
   PERSON_ID         INTEGER,
   ICUSNUM           NUMBER(12),

   KIND              VARCHAR2(50)   NOT NULL,
   ORDER_ID          NUMBER(38),
   ORDER_TIMESTAMP   TIMESTAMP WITH LOCAL TIME ZONE,

   SUBSERVICE_CODE   VARCHAR2(100),
   SUBSERVICE_TITLE  VARCHAR2(500),
   SUBSERVICE_DATA   CLOB,
   AGREEMENT_TYPE    VARCHAR2(50),

   DOCUMENTS         CLOB,
   PAYLOAD           CLOB,

   CREATED_AT        TIMESTAMP WITH LOCAL TIME ZONE
                        DEFAULT CURRENT_TIMESTAMP NOT NULL,

   /* Common item outcome contract used by MI_Item_Result_Api. */
   IRES_CODE         NUMBER(3) DEFAULT 0,
   TRES_TIME         TIMESTAMP WITH LOCAL TIME ZONE,
   CRES_INFO         CLOB,
   MESSAGE_UUID      CHAR(36),
   ERROR_CODE        VARCHAR2(100),

   DOG_ID            &MI_0202_DOG_ID_TYPE
      CONSTRAINT UK_MI_0202__DOG_ID UNIQUE USING INDEX TABLESPACE INDEXES
      CONSTRAINT FK_MI_0202__DOG_ID REFERENCES QDG_MF (IQDGIDENT),
   CONTRACT_PDF      BLOB,
   PDF_CREATED_AT    TIMESTAMP WITH TIME ZONE,

   CONSTRAINT CK_MI_0202__EXTERNAL_UUID
      CHECK (
         REGEXP_LIKE(
            EXTERNAL_UUID,
            '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
            'c'
         )
      ),

   CONSTRAINT CK_MI_0202__MESSAGE_UUID
      CHECK (
         MESSAGE_UUID IS NULL
         OR REGEXP_LIKE(
               MESSAGE_UUID,
               '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
               'c'
            )
      ),

   CONSTRAINT CK_MI_0202__SUBSERVICE_JSON
      CHECK (SUBSERVICE_DATA IS JSON STRICT),

   CONSTRAINT CK_MI_0202__DOCUMENTS_JSON
      CHECK (DOCUMENTS IS JSON STRICT),

   CONSTRAINT CK_MI_0202__PAYLOAD_JSON
      CHECK (PAYLOAD IS JSON STRICT)
)
TABLESPACE USERS;
UNDEFINE MI_0202_DOG_ID_TYPE
COLUMN MI_0202_DOG_ID_TYPE CLEAR


-------------------------------------------------------------------------------
-- Primary and unique keys
-------------------------------------------------------------------------------
CREATE UNIQUE INDEX P_MI_0202
   ON MI_0202 (ITM_ID)
   TABLESPACE INDEXES
   REVERSE;

ALTER TABLE MI_0202
   ADD CONSTRAINT PK_MI_0202
   PRIMARY KEY (ITM_ID)
   USING INDEX P_MI_0202;


CREATE UNIQUE INDEX U_MI_0202__EXTERNAL_UUID
   ON MI_0202 (EXTERNAL_UUID)
   TABLESPACE INDEXES;

ALTER TABLE MI_0202
   ADD CONSTRAINT UK_MI_0202__EXTERNAL_UUID
   UNIQUE (EXTERNAL_UUID)
   USING INDEX U_MI_0202__EXTERNAL_UUID;


-------------------------------------------------------------------------------
-- Operational and foreign-key access paths
-------------------------------------------------------------------------------
CREATE INDEX F_MI_0202__REQ_ID
   ON MI_0202 (REQ_ID)
   TABLESPACE INDEXES;

/* Oracle B-tree indexes do not store all-NULL keys; no partial index needed. */
CREATE INDEX F_MI_0202__PERSON_ID
   ON MI_0202 (PERSON_ID)
   TABLESPACE INDEXES;

CREATE INDEX F_MI_0202__ICUSNUM
   ON MI_0202 (ICUSNUM)
   TABLESPACE INDEXES;

CREATE INDEX I_MI_0202__KIND
   ON MI_0202 (KIND)
   TABLESPACE INDEXES;

CREATE INDEX I_MI_0202__ORDER_ID
   ON MI_0202 (ORDER_ID)
   TABLESPACE INDEXES;

CREATE INDEX I_MI_0202__MESSAGE_UUID
   ON MI_0202 (MESSAGE_UUID)
   TABLESPACE INDEXES;


-------------------------------------------------------------------------------
-- Referential integrity
-------------------------------------------------------------------------------
ALTER TABLE MI_0202
   ADD CONSTRAINT FK_MI_0202__MI_REQ
   FOREIGN KEY (REQ_ID)
   REFERENCES MI_REQ (REQ_ID)
   ON DELETE CASCADE;

ALTER TABLE MI_0202
   ADD CONSTRAINT FK_MI_0202__MI_PERSON
   FOREIGN KEY (PERSON_ID)
   REFERENCES MI_PERSON (PERSON_ID);

ALTER TABLE MI_0202
   ADD CONSTRAINT FK_MI_0202__CUS
   FOREIGN KEY (ICUSNUM)
   REFERENCES CUS (ICUSNUM);


-------------------------------------------------------------------------------
-- Comments
-------------------------------------------------------------------------------
COMMENT ON TABLE MI_0202 IS
   'MI-edo. Социальные счета. Договор социального вклада/счёта (вид сведений 0202) {$Id$}';

COMMENT ON COLUMN MI_0202.ITM_ID IS
   'ID элемента запроса из общей последовательности S_MI_ITM';
COMMENT ON COLUMN MI_0202.EXTERNAL_UUID IS
   'Внешний UUID элемента';
COMMENT ON COLUMN MI_0202.REQ_ID IS
   'ID запроса /MI_REQ/';
COMMENT ON COLUMN MI_0202.PERSON_ID IS
   'ID физлица /MI_PERSON/';
COMMENT ON COLUMN MI_0202.ICUSNUM IS
   'ID клиента XXI; заполняется ФПЗ при проверке';
COMMENT ON COLUMN MI_0202.KIND IS
   'Подвид документа: Appeal / CancelRequest / Message / signRequest / signResponse';
COMMENT ON COLUMN MI_0202.ORDER_ID IS
   'Идентификатор заявления на ЕПГУ (orderId)';
COMMENT ON COLUMN MI_0202.ORDER_TIMESTAMP IS
   'Дата и время формирования заявления (orderTimestamp)';
COMMENT ON COLUMN MI_0202.SUBSERVICE_CODE IS
   'Код услуги (subservice.code)';
COMMENT ON COLUMN MI_0202.SUBSERVICE_TITLE IS
   'Наименование услуги (subservice.title)';
COMMENT ON COLUMN MI_0202.SUBSERVICE_DATA IS
   'Свободные атрибуты услуги (subservice.anyData, variantData), JSON';
COMMENT ON COLUMN MI_0202.AGREEMENT_TYPE IS
   'Тип продукта: Счёт / Вклад';
COMMENT ON COLUMN MI_0202.DOCUMENTS IS
   'Документы с метаданными вложений, JSON array';
COMMENT ON COLUMN MI_0202.PAYLOAD IS
   'Исходный JSON от Java без преобразования';
COMMENT ON COLUMN MI_0202.CREATED_AT IS
   'Дата и время создания элемента';
COMMENT ON COLUMN MI_0202.IRES_CODE IS
   'Код результата: 0 - черновик';
COMMENT ON COLUMN MI_0202.TRES_TIME IS
   'Время получения результата';
COMMENT ON COLUMN MI_0202.CRES_INFO IS
   'Информация о результате';
COMMENT ON COLUMN MI_0202.MESSAGE_UUID IS
   'UUID сообщения, обработавшего элемент';
COMMENT ON COLUMN MI_0202.ERROR_CODE IS
   'Код ошибки при обработке';
COMMENT ON COLUMN MI_0202.DOG_ID IS
   'Идентификатор договора социального вклада /QDG_MF.IQDGIDENT/';
COMMENT ON COLUMN MI_0202.CONTRACT_PDF IS
   'Готовый PDF договора социального вклада';
COMMENT ON COLUMN MI_0202.PDF_CREATED_AT IS
   'Дата и время сохранения PDF договора';
