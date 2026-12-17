ALTER TABLE MI_0600 ADD (PROCESSED_AT TIMESTAMP(6) WITH LOCAL TIME ZONE)
;
DROP INDEX I_MI_0600__INCOMING
;
ALTER TABLE MI_0600 DROP COLUMN READY_AT
;
COMMENT ON COLUMN MI_0600.TAKEN_AT IS 'Дата и время взятия входящего ZIP-архива в обработку исполнительным модулем.'
;
COMMENT ON COLUMN MI_0600.PROCESSED_AT IS 'Дата и время успешного завершения обработки входящего ZIP-архива исполнительным модулем.'
;
comment on table MI_0600 is 'MI-edo. Элементы запросов ЭДО с ФНС, включая ZIP-архивы и документы 606-608. 1.3.0 {Id}'
;

