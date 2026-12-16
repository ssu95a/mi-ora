create table MI_LIC
(
  lic_id        NUMBER not null,
  lic_kind      CHAR(1) not null,
  au_session_id NUMBER default SYS_CONTEXT('USERENV','SESSIONID') not null,
  created_at    DATE default SYSDATE not null
)
tablespace USERS
/
comment on table MI_LIC is 'MI-edo. список используемых лицензий. {Id}'
/
comment on column MI_LIC.lic_id is 'ID лицензии /scc/'
/
comment on column MI_LIC.lic_kind is 'Вид лицензии'
/
comment on column MI_LIC.au_session_id is 'Аудит по заведению'
/
comment on column MI_LIC.created_at is 'Когда была заведена'
/
create unique index P_MI_LIC on MI_LIC (LIC_ID)
/
alter table MI_LIC add constraint PK_MI_LIC primary key (LIC_ID) USING INDEX P_MI_LIC 
/
alter table MI_LIC add constraint FK_MI_LIC foreign key (LIC_ID) references SSC (ISSCCODE) ON DELETE CASCADE
/
