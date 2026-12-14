-- $Id: {1.1.0} {14.12.2026} Sulimoff$
-- Oracle 12.1. Metadata for a bounded poll ordered by READY_AT, ITM_ID.

CREATE OR REPLACE VIEW V_MI_0600_INCOMING_READY AS
SELECT i.ITM_ID,
       i.REQ_ID,
       r.INF_ID,
       i.CZIP_NAME,
       i.IZIP_SIZE,
       i.IZIP_FILES_COUNT,
       i.READY_AT
  FROM MI_0600 i
  JOIN MI_REQ r ON r.REQ_ID = i.REQ_ID
 WHERE r.INF_ID IN (602, 604, 612)
   AND i.READY_AT IS NOT NULL
   AND i.TAKEN_AT IS NULL
   AND i.BZIP_DATA IS NOT NULL
  WITH READ ONLY;
