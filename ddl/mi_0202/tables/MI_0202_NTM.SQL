create table MI_0202_NTM
(
  type_cd     CHAR(1) not null,
  inum        NUMBER(2) not null,
  event_name  VARCHAR2(250) not null,
  ntf_cd      CHAR(2) not null,
  text        VARCHAR2(2000) not null,
  text_ext    VARCHAR2(2000) not null,
  note        VARCHAR2(2000),
  period_info VARCHAR2(2000) not null
)
tablespace USERS
;
comment on table MI_0202_NTM is 'MI-edo. Гис-антифрод. Шаблоны уведомлений. 1.0.0, {$Id$}'
;
comment on column MI_0202_NTM.type_cd is 'Тип события:  A-по счету, D-по договору, R-с ЕПГУ и Реестром'
;
comment on column MI_0202_NTM.inum is 'Номер из справочника'
;
comment on column MI_0202_NTM.event_name is 'Событие'
;
comment on column MI_0202_NTM.ntf_cd is 'Способ отправки'
;
comment on column MI_0202_NTM.text is 'Текст шаблона уведомления краткий '
;
comment on column MI_0202_NTM.text_ext is 'Текст шаблона уведомления расширенный '
;
comment on column MI_0202_NTM.note is 'Примечание'
;
comment on column MI_0202_NTM.period_info is 'Срок отправки, инф'
;
create unique index P_MI_0202_NTM on MI_0202_NTM (TYPE_CD, INUM) tablespace INDEXES
;
alter table MI_0202_NTM add constraint PK_MI_0202_NTM primary key (TYPE_CD, INUM) USING INDEX P_MI_0202_NTM
;
alter table MI_0202_NTM add constraint CK_MI_0202_NTM___INUM check (inum > 0)
;
alter table MI_0202_NTM add constraint CK_MI_0202_NTM___NTF_CD check (ntf_cd IN ('EE','DD','SS','ED','DE'))
;
alter table MI_0202_NTM add constraint CK_MI_0202_NTM___TYPE_CD check (type_cd IN ( 'A', 'D', 'R' ))
;
