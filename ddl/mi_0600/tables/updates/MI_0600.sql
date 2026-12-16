-- ѕрименить один раз к существующей MI_0600 с колонкой TAKEN_AT.
ALTER TABLE MI_0600 ADD (PROCESSED_AT TIMESTAMP(6) WITH LOCAL TIME ZONE);
COMMENT ON COLUMN MI_0600.TAKEN_AT IS
   'ƒата и врем€ вз€ти€ вход€щего ZIP-архива в обработку исполнительным модулем.';
COMMENT ON COLUMN MI_0600.PROCESSED_AT IS
   'ƒата и врем€ успешного завершени€ обработки вход€щего ZIP-архива исполнительным модулем.';
