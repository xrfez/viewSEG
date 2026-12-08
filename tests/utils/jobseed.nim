## Stored job counts written straight into a records database, for the report windows' tests
## (no command of the program writes them).

import viewSEG/core/records/schema
import viewSEG/core/store/db

const ShotTime = 1_700_000_000_000_000'i64

proc write(path: string; statements: openArray[string]) =
  var d = db.open(path, RecordsAppId, Migrations)
  for s in statements: d.exec s
  d.close()

proc seedJobCounts*(path: string) =
  ## Four receivers (missing 3, 0, 3 and unmeasured; the first with a vertical part) and four
  ## shots (valid missing 5, invalid missing 20, valid missing 0, valid unmeasured).
  write(path, [
    "INSERT INTO job_receiver(id, line, point, expected_sources, loaded_sources, traces, " &
      "unusable, fault_spiky, error_loaded) VALUES(1, 10, 1, 10, 7, 7, 1, 1, 0.5), " &
      "(2, 10, 2, 10, 10, 10, 0, 0, NULL), (3, 10, 3, 10, 7, 7, 0, 0, NULL), " &
      "(4, 10, 4, NULL, NULL, NULL, NULL, NULL, NULL)",
    "INSERT INTO job_receiver_part(receiver_id, component, traces, unusable, fault_spiky, " &
      "rms_sum, rms_count, error_rms_sum) VALUES(1, 1, 4, 0, 2, 8.0, 4, 1.0)",
    "INSERT INTO job_source(id, time_utc_us, source_line, shot_point, valid, status_text, " &
      "status_known, source_type, source_id, expected_receivers, loaded_receivers) VALUES" &
      "(1, " & $ShotTime & ", 5, 1, 1, 'ok', 1, '', '', 20, 15), " &
      "(2, " & $(ShotTime + 1_000_000) & ", 5, 2, 0, 'void', 1, '', '', 20, 0), " &
      "(3, " & $(ShotTime + 2_000_000) & ", 5, 3, 1, 'ok', 1, '', '', 20, 20), " &
      "(4, " & $(ShotTime + 3_000_000) & ", NULL, NULL, 1, '', 0, '', '', NULL, NULL)",
    "UPDATE job_meta SET counts_started = 1, count_revision = count_revision + 1"])

proc seedManyReceivers*(path: string; count: int) =
  ## `count` more receivers on line 20.
  write(path, [
    "WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < " & $count &
      ") INSERT INTO job_receiver(id, line, point, traces) SELECT 100 + i, 20, i, 1 FROM n",
    "UPDATE job_meta SET count_revision = count_revision + 1"])

proc reviseJobCounts*(path: string) =
  ## The tables move to a new revision.
  write(path, ["UPDATE job_meta SET count_revision = count_revision + 1"])

proc clearJobCounts*(path: string) =
  ## As cleared: no counts started, a new revision.
  write(path, ["DELETE FROM job_receiver", "DELETE FROM job_source",
    "UPDATE job_meta SET counts_started = 0, count_revision = count_revision + 1"])
