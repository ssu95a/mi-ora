-- ѕрименить один раз после удалени€ V_MI_0600_INCOMING_READY.
ALTER TABLE MI_0600 ADD (PROCESSED_AT TIMESTAMP(6) WITH LOCAL TIME ZONE);
DROP INDEX I_MI_0600__INCOMING;
ALTER TABLE MI_0600 DROP COLUMN READY_AT;
COMMENT ON COLUMN MI_0600.TAKEN_AT IS
   'ƒата и врем€ вз€ти€ вход€щего ZIP-архива в обработку исполнительным модулем.';
COMMENT ON COLUMN MI_0600.PROCESSED_AT IS
   'ƒата и врем€ успешного завершени€ обработки вход€щего ZIP-архива исполнительным модулем.';
