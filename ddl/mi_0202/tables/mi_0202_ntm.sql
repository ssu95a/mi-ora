CREATE TABLE MI_0202_NTM
(
   TYPE_CD      CHAR(1)        NOT NULL,
   INUM         NUMBER(2)      NOT NULL,
   EVENT_NAME   VARCHAR2(250)  NOT NULL,
   NTF_CD       CHAR(2)        NOT NULL,
   TEXT         VARCHAR2(2000) NOT NULL,
   TEXT_EXT     VARCHAR2(2000) NOT NULL,
   NOTE         VARCHAR2(2000),
   PERIOD_INFO  VARCHAR2(2000) NOT NULL,
   CONSTRAINT CK_MI_0202_NTM__INUM
      CHECK ( INUM > 0 ),
   CONSTRAINT CK_MI_0202_NTM__NTF_CD
      CHECK ( NTF_CD IN ('EE', 'DD', 'SS', 'ED', 'DE') ),
   CONSTRAINT CK_MI_0202_NTM__TYPE_CD
      CHECK ( TYPE_CD IN ('A', 'D', 'R') )
)
TABLESPACE USERS
/
-- PK
CREATE UNIQUE INDEX PK_MI_0202_NTM ON MI_0202_NTM (TYPE_CD, INUM) TABLESPACE INDEXES
/
ALTER TABLE MI_0202_NTM ADD CONSTRAINT PK_MI_0202_NTM PRIMARY KEY (TYPE_CD, INUM) USING INDEX PK_MI_0202_NTM
/
-- Comments
COMMENT ON TABLE MI_0202_NTM IS 'MI-edo. Социальные счета и вклады. Шаблоны уведомлений 1.0.1 {$Id$}'
/
COMMENT ON COLUMN MI_0202_NTM.TYPE_CD IS 'Тип события: A - по счету, D - по договору вклада, R - с ЕПГУ и Реестром'
/
COMMENT ON COLUMN MI_0202_NTM.INUM IS 'Номер события из справочника'
/
COMMENT ON COLUMN MI_0202_NTM.EVENT_NAME IS 'Наименование события'
/
COMMENT ON COLUMN MI_0202_NTM.NTF_CD IS 'Способ отправки: EE - ЕПГУ, DD - по договору, SS - СМЭВ, ED/DE - по договору и ЕПГУ'
/
COMMENT ON COLUMN MI_0202_NTM.TEXT IS 'Текст шаблона уведомления краткий'
/
COMMENT ON COLUMN MI_0202_NTM.TEXT_EXT IS 'Текст шаблона уведомления расширенный'
/
COMMENT ON COLUMN MI_0202_NTM.NOTE IS 'Примечание'
/
COMMENT ON COLUMN MI_0202_NTM.PERIOD_INFO IS 'Срок отправки, справочно'
/
