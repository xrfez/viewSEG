## The schema of the records database (`records/records.vsdb`): what viewSEG
## remembers about files, by their content rather than by where they sit, and the
## job tables: the project's one shot table keyed by shot time, the receiver
## stations, the survey, stored job counts and first-break marks. One schema serves
## a project's database and the program's own (no project); the `meta` table says
## which kind a file is.
##
## All tables are STRICT. Times are INTEGER Unix nanoseconds (a shot's `time_utc_us` is
## microseconds); the hashes are uint64
## stored by their bit pattern in an INTEGER (`cast[int64]`). A content's and an edit set's
## id is never given again (AUTOINCREMENT): a program still bound to a content another one
## removed finds it gone, never another file's. A shipped step is never
## edited: a later step adds to it (new columns are nullable), or makes a table again
## when an older database is set aside rather than migrated.

const
  RecordsAppId* = 0x56534547'i32 ## "VSEG", the application id of the database files
  RecordsFolder* = "records"     ## the folder that holds the database and its side files
  RecordsFile* = "records.vsdb"  ## the database's name inside `RecordsFolder`

const AddPickMark* = """
CREATE TABLE IF NOT EXISTS pick_mark(
  content_id INTEGER NOT NULL REFERENCES content(id) ON DELETE CASCADE,
  trace INTEGER NOT NULL,
  source TEXT NOT NULL,
  pick_ms REAL,
  verdict TEXT NOT NULL,
  reason TEXT NOT NULL,
  snr REAL,
  residual_ms REAL,
  polarity INTEGER NOT NULL,
  algorithm_ms REAL,
  model_ms REAL,
  basis INTEGER NOT NULL,
  made_at INTEGER NOT NULL,
  PRIMARY KEY(content_id, trace, source)
) STRICT, WITHOUT ROWID;
"""
  ## `pick_mark`, the last table of step 5. A writable open adds it in place when
  ## it is the only missing table and all required columns are present. No version change,
  ## nothing set aside (`storethread`).

const Migrations* = @[
  """
CREATE TABLE meta(key TEXT PRIMARY KEY, int INTEGER, text TEXT) STRICT, WITHOUT ROWID;
INSERT INTO meta(key, int) VALUES('changeSeq', 0);

CREATE TABLE content(
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  size INTEGER NOT NULL,
  quick INTEGER NOT NULL,
  full INTEGER,
  traces INTEGER,
  first_seen INTEGER NOT NULL,
  last_seen INTEGER NOT NULL,
  last_opened INTEGER,
  changed_seq INTEGER NOT NULL
) STRICT;
CREATE INDEX content_quick ON content(size, quick);
CREATE UNIQUE INDEX content_full ON content(size, quick, full) WHERE full IS NOT NULL;
CREATE INDEX content_seen ON content(last_seen);
CREATE INDEX content_changed ON content(changed_seq);

CREATE TABLE sighting(
  path TEXT NOT NULL,
  content_id INTEGER NOT NULL REFERENCES content(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  modified INTEGER NOT NULL,
  seen_at INTEGER NOT NULL,
  PRIMARY KEY(path, content_id)) STRICT, WITHOUT ROWID;
CREATE INDEX sighting_content ON sighting(content_id, modified);

CREATE TABLE edits(
  content_id INTEGER PRIMARY KEY REFERENCES content(id) ON DELETE CASCADE,
  revision INTEGER NOT NULL,
  changed_at INTEGER NOT NULL,
  killed INTEGER NOT NULL, reversed INTEGER NOT NULL, excluded INTEGER NOT NULL,
  filtered INTEGER NOT NULL, shifted INTEGER NOT NULL, aux INTEGER NOT NULL,
  all_reversed INTEGER NOT NULL,
  lists TEXT NOT NULL,
  extra TEXT) STRICT;

CREATE TABLE treat(
  content_id INTEGER PRIMARY KEY REFERENCES content(id) ON DELETE CASCADE,
  kind TEXT, grouping TEXT, sub TEXT,
  kind_at INTEGER NOT NULL DEFAULT 0, grouping_at INTEGER NOT NULL DEFAULT 0,
  sub_at INTEGER NOT NULL DEFAULT 0,
  changed_at INTEGER NOT NULL) STRICT;

CREATE TABLE apart(
  id INTEGER PRIMARY KEY AUTOINCREMENT, path TEXT NOT NULL, name TEXT NOT NULL,
  size INTEGER NOT NULL, quick INTEGER, modified INTEGER NOT NULL,
  made_at INTEGER NOT NULL, why TEXT NOT NULL,
  lists TEXT NOT NULL) STRICT;
CREATE INDEX apart_path ON apart(path);

CREATE TABLE migrated(doc TEXT PRIMARY KEY, size INTEGER NOT NULL, modified INTEGER NOT NULL,
  taken_at INTEGER NOT NULL, outcome TEXT NOT NULL) STRICT, WITHOUT ROWID;

CREATE TABLE import_run(id INTEGER PRIMARY KEY, at INTEGER NOT NULL, source TEXT NOT NULL,
  added INTEGER, replaced INTEGER, kept INTEGER, apart INTEGER) STRICT;
CREATE TABLE import_case(run_id INTEGER NOT NULL REFERENCES import_run(id) ON DELETE CASCADE,
  n INTEGER NOT NULL, name TEXT, path TEXT, outcome TEXT NOT NULL,
  ours_at INTEGER, theirs_at INTEGER, ours_words TEXT, theirs_words TEXT,
  PRIMARY KEY(run_id, n)) STRICT, WITHOUT ROWID;
""",
  """
CREATE TABLE job_source(
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  log_key TEXT NOT NULL,
  row_n INTEGER NOT NULL,
  source_line REAL, shot_point REAL,
  point_index INTEGER,
  time_utc_us INTEGER,
  valid INTEGER NOT NULL CHECK(valid IN (0, 1)),
  status_text TEXT NOT NULL,
  status_known INTEGER NOT NULL CHECK(status_known IN (0, 1)),
  sequence INTEGER, file_number INTEGER,
  sail_line REAL, source_depth REAL, water_depth REAL,
  x REAL, y REAL, z REAL, uphole REAL,
  source_type TEXT NOT NULL, source_id TEXT NOT NULL,
  template_receivers INTEGER,
  loaded_receivers INTEGER,
  content_id INTEGER REFERENCES content(id) ON DELETE SET NULL,
  fault_header_dead INTEGER, fault_all_zero INTEGER, fault_constant INTEGER,
  fault_clipped INTEGER, fault_spiky INTEGER, fault_dc_offset INTEGER,
  fault_non_finite INTEGER,
  error_template REAL, error_loaded REAL,
  error_header_dead REAL, error_all_zero REAL, error_constant REAL,
  error_clipped REAL, error_spiky REAL, error_dc_offset REAL,
  error_non_finite REAL,
  UNIQUE(log_key, row_n)
) STRICT;
CREATE INDEX job_source_station ON job_source(source_line, shot_point);

CREATE TABLE job_source_text(
  source_id INTEGER NOT NULL REFERENCES job_source(id) ON DELETE CASCADE,
  n INTEGER NOT NULL,
  name TEXT NOT NULL,
  value TEXT NOT NULL,
  PRIMARY KEY(source_id, n)
) STRICT, WITHOUT ROWID;

CREATE TABLE job_receiver(
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  line REAL NOT NULL, point REAL NOT NULL,
  template_sources INTEGER,
  loaded_sources INTEGER,
  comp_hydrophone INTEGER, comp_vertical INTEGER, comp_inline INTEGER,
  comp_crossline INTEGER,
  fault_header_dead INTEGER, fault_all_zero INTEGER, fault_constant INTEGER,
  fault_clipped INTEGER, fault_spiky INTEGER, fault_dc_offset INTEGER,
  fault_non_finite INTEGER,
  error_template REAL, error_loaded REAL,
  error_header_dead REAL, error_all_zero REAL, error_constant REAL,
  error_clipped REAL, error_spiky REAL, error_dc_offset REAL,
  error_non_finite REAL,
  error_hydrophone REAL, error_vertical REAL, error_inline REAL, error_crossline REAL,
  content_id INTEGER REFERENCES content(id) ON DELETE SET NULL,
  UNIQUE(line, point)
) STRICT;
""",
  """
CREATE TABLE preplot_receiver(
  line REAL NOT NULL, point REAL NOT NULL,
  easting REAL, northing REAL, elevation REAL,
  PRIMARY KEY(line, point)
) STRICT, WITHOUT ROWID;
CREATE TABLE preplot_source(
  line REAL NOT NULL, point REAL NOT NULL,
  easting REAL, northing REAL, elevation REAL,
  PRIMARY KEY(line, point)
) STRICT, WITHOUT ROWID;
""",
  """
DROP TABLE job_source_text;
DROP TABLE job_source;

CREATE TABLE job_source(
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  time_utc_us INTEGER NOT NULL UNIQUE,
  source_line REAL, shot_point REAL,
  point_index INTEGER,
  valid INTEGER NOT NULL CHECK(valid IN (0, 1)),
  status_text TEXT NOT NULL,
  status_known INTEGER NOT NULL CHECK(status_known IN (0, 1)),
  sequence INTEGER, file_number INTEGER,
  sail_line REAL, source_depth REAL, water_depth REAL,
  x REAL, y REAL, z REAL, uphole REAL,
  source_type TEXT NOT NULL, source_id TEXT NOT NULL,
  template_receivers INTEGER,
  expected_receivers INTEGER,
  loaded_receivers INTEGER,
  traces INTEGER, unusable INTEGER, non_killed INTEGER,
  comp_hydrophone INTEGER, comp_vertical INTEGER, comp_inline INTEGER,
  comp_crossline INTEGER,
  fault_header_dead INTEGER, fault_all_zero INTEGER, fault_constant INTEGER,
  fault_clipped INTEGER, fault_spiky INTEGER, fault_dc_offset INTEGER,
  fault_non_finite INTEGER,
  rms_sum REAL, rms_count INTEGER,
  content_id INTEGER REFERENCES content(id) ON DELETE SET NULL,
  owned INTEGER NOT NULL DEFAULT 0 CHECK(owned IN (0, 1)),
  mixed_append INTEGER NOT NULL DEFAULT 0 CHECK(mixed_append IN (0, 1)),
  contribution_rev INTEGER, reset_rev INTEGER,
  error_template REAL, error_expected REAL, error_loaded REAL,
  error_traces REAL, error_unusable REAL, error_non_killed REAL,
  error_hydrophone REAL, error_vertical REAL, error_inline REAL, error_crossline REAL,
  error_header_dead REAL, error_all_zero REAL, error_constant REAL,
  error_clipped REAL, error_spiky REAL, error_dc_offset REAL,
  error_non_finite REAL,
  error_rms_sum REAL, error_rms_count REAL
) STRICT;
CREATE INDEX job_source_station ON job_source(source_line, shot_point);

CREATE TABLE shot_column(
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  role TEXT, name TEXT,
  CHECK((role IS NULL) <> (name IS NULL))
) STRICT;
CREATE UNIQUE INDEX shot_column_role ON shot_column(role) WHERE role IS NOT NULL;
CREATE UNIQUE INDEX shot_column_name ON shot_column(name) WHERE name IS NOT NULL;

CREATE TABLE job_source_text(
  source_id INTEGER NOT NULL REFERENCES job_source(id) ON DELETE CASCADE,
  column_id INTEGER NOT NULL REFERENCES shot_column(id) ON DELETE CASCADE,
  value TEXT NOT NULL,
  sort_class INTEGER,
  sort_num REAL,
  sort_exact TEXT,
  PRIMARY KEY(source_id, column_id)
) STRICT, WITHOUT ROWID;
CREATE INDEX job_source_text_column ON job_source_text(column_id);

ALTER TABLE job_receiver ADD COLUMN expected_sources INTEGER;
ALTER TABLE job_receiver ADD COLUMN traces INTEGER;
ALTER TABLE job_receiver ADD COLUMN unusable INTEGER;
ALTER TABLE job_receiver ADD COLUMN rms_sum REAL;
ALTER TABLE job_receiver ADD COLUMN rms_count INTEGER;
ALTER TABLE job_receiver ADD COLUMN owned INTEGER NOT NULL DEFAULT 0 CHECK(owned IN (0, 1));
ALTER TABLE job_receiver ADD COLUMN mixed_append INTEGER NOT NULL DEFAULT 0
  CHECK(mixed_append IN (0, 1));
ALTER TABLE job_receiver ADD COLUMN contribution_rev INTEGER;
ALTER TABLE job_receiver ADD COLUMN reset_rev INTEGER;
ALTER TABLE job_receiver ADD COLUMN error_expected REAL;
ALTER TABLE job_receiver ADD COLUMN error_traces REAL;
ALTER TABLE job_receiver ADD COLUMN error_unusable REAL;
ALTER TABLE job_receiver ADD COLUMN error_rms_sum REAL;
ALTER TABLE job_receiver ADD COLUMN error_rms_count REAL;
ALTER TABLE job_receiver ADD COLUMN non_killed INTEGER;
ALTER TABLE job_receiver ADD COLUMN error_non_killed REAL;

CREATE TABLE job_source_part(
  source_id INTEGER NOT NULL REFERENCES job_source(id) ON DELETE CASCADE,
  component INTEGER NOT NULL CHECK(component BETWEEN 0 AND 3),
  traces INTEGER, unusable INTEGER,
  fault_header_dead INTEGER, fault_all_zero INTEGER, fault_constant INTEGER,
  fault_clipped INTEGER, fault_spiky INTEGER, fault_dc_offset INTEGER,
  fault_non_finite INTEGER,
  rms_sum REAL, rms_count INTEGER,
  error_traces REAL, error_unusable REAL,
  error_header_dead REAL, error_all_zero REAL, error_constant REAL,
  error_clipped REAL, error_spiky REAL, error_dc_offset REAL,
  error_non_finite REAL,
  error_rms_sum REAL, error_rms_count REAL,
  PRIMARY KEY(source_id, component)
) STRICT, WITHOUT ROWID;

CREATE TABLE job_receiver_part(
  receiver_id INTEGER NOT NULL REFERENCES job_receiver(id) ON DELETE CASCADE,
  component INTEGER NOT NULL CHECK(component BETWEEN 0 AND 3),
  traces INTEGER, unusable INTEGER,
  fault_header_dead INTEGER, fault_all_zero INTEGER, fault_constant INTEGER,
  fault_clipped INTEGER, fault_spiky INTEGER, fault_dc_offset INTEGER,
  fault_non_finite INTEGER,
  rms_sum REAL, rms_count INTEGER,
  error_traces REAL, error_unusable REAL,
  error_header_dead REAL, error_all_zero REAL, error_constant REAL,
  error_clipped REAL, error_spiky REAL, error_dc_offset REAL,
  error_non_finite REAL,
  error_rms_sum REAL, error_rms_count REAL,
  PRIMARY KEY(receiver_id, component)
) STRICT, WITHOUT ROWID;

CREATE TABLE job_grid(
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  projection TEXT NOT NULL,
  x0 REAL NOT NULL, y0 REAL NOT NULL,
  azimuth_deg REAL NOT NULL,
  bin_along REAL NOT NULL CHECK(bin_along > 0),
  bin_across REAL NOT NULL CHECK(bin_across > 0),
  first_inline REAL NOT NULL, first_crossline REAL NOT NULL,
  inlines INTEGER NOT NULL CHECK(inlines >= 0),
  crosslines INTEGER NOT NULL CHECK(crosslines >= 0),
  made_at INTEGER NOT NULL
) STRICT;

CREATE TABLE job_bin(
  grid_id INTEGER NOT NULL REFERENCES job_grid(id) ON DELETE CASCADE,
  inline INTEGER NOT NULL, crossline INTEGER NOT NULL,
  fold INTEGER NOT NULL DEFAULT 0,
  error_fold REAL NOT NULL DEFAULT 0,
  balance REAL NOT NULL DEFAULT 0,
  PRIMARY KEY(grid_id, inline, crossline)
) STRICT, WITHOUT ROWID;

CREATE TABLE job_meta(
  id INTEGER PRIMARY KEY CHECK(id = 1),
  gather_kind TEXT CHECK(gather_kind IN ('shot', 'receiver')),
  counts_started INTEGER NOT NULL DEFAULT 0 CHECK(counts_started IN (0, 1)),
  count_revision INTEGER NOT NULL DEFAULT 0,
  shot_revision INTEGER NOT NULL DEFAULT 0,
  x_identity TEXT, o_identity TEXT,
  selection_token INTEGER, selection_file INTEGER,
  selection_files INTEGER NOT NULL DEFAULT 0,
  selection_complete INTEGER NOT NULL DEFAULT 0 CHECK(selection_complete IN (0, 1)),
  grid_id INTEGER REFERENCES job_grid(id) ON DELETE SET NULL,
  shown_grid_id INTEGER REFERENCES job_grid(id) ON DELETE SET NULL,
  generation INTEGER NOT NULL DEFAULT 0
) STRICT;
INSERT INTO job_meta(id) VALUES(1);

CREATE TABLE job_owner_file(
  side INTEGER NOT NULL CHECK(side IN (0, 1)),
  owner_id INTEGER NOT NULL,
  content_id INTEGER NOT NULL REFERENCES content(id) ON DELETE CASCADE,
  contribution_rev INTEGER,
  PRIMARY KEY(side, owner_id, content_id)
) STRICT, WITHOUT ROWID;
CREATE INDEX job_owner_file_content ON job_owner_file(content_id);

CREATE TABLE job_reached(
  token INTEGER NOT NULL,
  side INTEGER NOT NULL CHECK(side IN (0, 1)),
  owner_id INTEGER NOT NULL,
  PRIMARY KEY(token, side, owner_id)
) STRICT, WITHOUT ROWID;

CREATE TABLE job_applied(
  token INTEGER NOT NULL,
  ordinal INTEGER NOT NULL,
  content_id INTEGER NOT NULL,
  revision INTEGER NOT NULL,
  PRIMARY KEY(token, ordinal)
) STRICT, WITHOUT ROWID;
CREATE INDEX job_applied_content ON job_applied(content_id);

CREATE TRIGGER job_source_files AFTER DELETE ON job_source BEGIN
  DELETE FROM job_owner_file WHERE side = 0 AND owner_id = OLD.id;
END;
CREATE TRIGGER job_receiver_files AFTER DELETE ON job_receiver BEGIN
  DELETE FROM job_owner_file WHERE side = 1 AND owner_id = OLD.id;
END;

CREATE TABLE station_move(
  n INTEGER PRIMARY KEY,
  line REAL NOT NULL,
  point REAL NOT NULL,
  idx INTEGER NOT NULL,
  has_from INTEGER NOT NULL CHECK(has_from IN (0, 1)),
  from_s REAL,
  x REAL NOT NULL,
  y REAL NOT NULL,
  has_elev INTEGER NOT NULL CHECK(has_elev IN (0, 1)),
  elev REAL,
  note TEXT NOT NULL
) STRICT;

CREATE TABLE trace_rule(
  n INTEGER PRIMARY KEY,
  line REAL NOT NULL,
  point REAL NOT NULL,
  idx INTEGER NOT NULL,
  component INTEGER NOT NULL,
  kind INTEGER NOT NULL,
  on_rule INTEGER NOT NULL CHECK(on_rule IN (0, 1)),
  always INTEGER NOT NULL CHECK(always IN (0, 1)),
  from_s REAL NOT NULL,
  place INTEGER NOT NULL,
  dc INTEGER NOT NULL,
  band INTEGER NOT NULL,
  f1 REAL NOT NULL,
  f2 REAL NOT NULL,
  f3 REAL NOT NULL,
  f4 REAL NOT NULL,
  raw INTEGER NOT NULL CHECK(raw IN (0, 1)),
  aux INTEGER NOT NULL CHECK(aux IN (0, 1))
) STRICT;

CREATE TABLE trace_rule_notch(
  rule_n INTEGER NOT NULL REFERENCES trace_rule(n) ON DELETE CASCADE,
  n INTEGER NOT NULL,
  hz REAL NOT NULL,
  width_hz REAL NOT NULL,
  harmonics INTEGER NOT NULL,
  on_notch INTEGER NOT NULL CHECK(on_notch IN (0, 1)),
  PRIMARY KEY(rule_n, n)
) STRICT, WITHOUT ROWID;
""",
  """
CREATE TABLE survey_file(
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  state INTEGER NOT NULL,
  kind TEXT NOT NULL,
  contents TEXT NOT NULL,
  made_from TEXT,
  name TEXT NOT NULL,
  path TEXT NOT NULL,
  size INTEGER,
  modified INTEGER,
  quick INTEGER,
  full INTEGER,
  imported_at INTEGER NOT NULL,
  revision TEXT,
  domain INTEGER,
  choices TEXT NOT NULL,
  crs TEXT,
  head TEXT
) STRICT;

CREATE TABLE survey_header(
  file INTEGER NOT NULL REFERENCES survey_file(id) ON DELETE CASCADE,
  n INTEGER NOT NULL,
  code TEXT,
  description TEXT,
  data TEXT NOT NULL,
  PRIMARY KEY(file, n)
) STRICT, WITHOUT ROWID;

CREATE TABLE survey_part(
  file INTEGER NOT NULL REFERENCES survey_file(id) ON DELETE CASCADE,
  n INTEGER NOT NULL,
  kind TEXT,
  records INTEGER,
  hash INTEGER NOT NULL,
  data BLOB NOT NULL,
  PRIMARY KEY(file, n)
) STRICT, WITHOUT ROWID;

DROP TABLE preplot_receiver;
DROP TABLE preplot_source;

CREATE TABLE preplot_receiver(
  line_key TEXT, point_key TEXT, idx INTEGER, code TEXT,
  n INTEGER, line_name TEXT, point_name TEXT,
  line REAL, point REAL, easting REAL, northing REAL, elevation REAL,
  file INTEGER NOT NULL REFERENCES survey_file(id),
  PRIMARY KEY(line_key, point_key, idx, code)
) STRICT, WITHOUT ROWID;

CREATE TABLE preplot_source(
  line_key TEXT, point_key TEXT, idx INTEGER, code TEXT,
  n INTEGER, line_name TEXT, point_name TEXT,
  line REAL, point REAL, easting REAL, northing REAL, elevation REAL,
  file INTEGER NOT NULL REFERENCES survey_file(id),
  PRIMARY KEY(line_key, point_key, idx, code)
) STRICT, WITHOUT ROWID;

CREATE INDEX preplot_receiver_file ON preplot_receiver(file, n);
CREATE INDEX preplot_source_file ON preplot_source(file, n);

ALTER TABLE job_source ADD COLUMN snr_sum REAL;
ALTER TABLE job_source ADD COLUMN snr_count INTEGER;
ALTER TABLE job_source ADD COLUMN error_snr_sum REAL;
ALTER TABLE job_source ADD COLUMN error_snr_count REAL;
ALTER TABLE job_source ADD COLUMN snr_abs_sum REAL;

ALTER TABLE job_receiver ADD COLUMN snr_sum REAL;
ALTER TABLE job_receiver ADD COLUMN snr_count INTEGER;
ALTER TABLE job_receiver ADD COLUMN error_snr_sum REAL;
ALTER TABLE job_receiver ADD COLUMN error_snr_count REAL;
ALTER TABLE job_receiver ADD COLUMN snr_abs_sum REAL;

ALTER TABLE job_source_part ADD COLUMN snr_sum REAL;
ALTER TABLE job_source_part ADD COLUMN snr_count INTEGER;
ALTER TABLE job_source_part ADD COLUMN error_snr_sum REAL;
ALTER TABLE job_source_part ADD COLUMN error_snr_count REAL;
ALTER TABLE job_source_part ADD COLUMN snr_abs_sum REAL;

ALTER TABLE job_receiver_part ADD COLUMN snr_sum REAL;
ALTER TABLE job_receiver_part ADD COLUMN snr_count INTEGER;
ALTER TABLE job_receiver_part ADD COLUMN error_snr_sum REAL;
ALTER TABLE job_receiver_part ADD COLUMN error_snr_count REAL;
ALTER TABLE job_receiver_part ADD COLUMN snr_abs_sum REAL;

ALTER TABLE survey_file ADD COLUMN told_kind TEXT;

""" & AddPickMark]
  ## The steps in order. Step 1 is what is remembered about files: `content` (one
  ## row per distinct file content, with `(size, quick)` and a unique `full` once
  ## hashed), `sighting` (where and as what a content was seen, with the file's
  ## modification time there), `edits` and `treat` (what the user did, with
  ## `edits.revision` for compare-and-set), `apart` (edits tied to no confirmed
  ## content, only offered), and the bookkeeping of the migration from the old
  ## documents and of imports. `meta` starts with `changeSeq` 0. Step 2 adds the
  ## job tables: `job_source` (one row per shot-log row), `job_source_text` (the
  ## log's other columns) and `job_receiver` (one row per receiver station). They
  ## are written again from the shot log and the survey. Step 3 adds the placed
  ## R and S station tables, keyed by line and point.
  ##
  ## Step 4 makes the project's one shot table and every column of the stored job
  ## counts. `job_source` is made again keyed by `time_utc_us`, the shot's time in
  ## signed UTC microseconds since 1970 (`id` stays the key child rows point at).
  ## `shot_column` names each column a shot-log file brought: a system column by
  ## its mapped `role`, a user defined one by its resolved unique `name`.
  ## `job_source_text` holds a shot's cells by `(source_id, column_id)` and goes
  ## with the shot. `sort_class` (0 empty, 1 a number, 2 text; NULL when no key was
  ## stored), `sort_num` and `sort_exact` are how the import or edit that wrote the
  ## cell read it for sorting; the stored text is not rewritten. The result columns
  ## of `job_source` and `job_receiver` (the latter keeps step 2's and gains the
  ## rest): planned (`template_*`), counted
  ## expectation (`expected_*`), loaded, traces, unusable, the aggregate seen
  ## non-killed count (`non_killed`, including unclassified traces) and seen
  ## non-killed traces per component group (`comp_*`), the seven fault counts, RMS
  ## as `rms_sum` and `rms_count`, each with its `error_*` in its own units; the
  ## owned content (`content_id`, and `owned`, which does not depend on a count
  ## being zero),
  ## `mixed_append`, and the revisions `contribution_rev` and `reset_rev`.
  ## `job_source_part` and `job_receiver_part` hold the same figures per component
  ## group (0 hydrophone, 1 vertical, 2 inline, 3 crossline). A NULL count is
  ## unmeasured, a 0 is measured. `job_owner_file` is the files an owner row was
  ## counted from (`side` 0 is a shot, 1 a receiver; `owner_id` is that row), so
  ## one owner lists every content and a content lists every owner; deleting an
  ## owner row (the shot table cleared, a survey replaced) deletes its links
  ## (`job_source_files`, `job_receiver_files`). `job_reached` is a selection's
  ## first reach of a row, kept only while that selection runs (dropped when it
  ## ends or another starts), and `job_applied` the file each selection step
  ## committed. `job_grid` is a fold grid's definition and
  ## `job_bin` its totals per occupied bin, with the error and the signed balance
  ## an inverse change carries. `job_meta` is one row: the gather kind, whether
  ## counts have started, the count and shot-table revisions, the generation Clear
  ## advances (a writer that read an older one is rejected), the accepted X and
  ## O identities, the last committed selection token and file ordinal, the number
  ## of files in the selection and whether it completed (`selection_files` is its
  ## total, `selection_complete` 1 once every file of it is committed; a rebuild cut
  ## off part way is 0), the grid counted on and the grid shown. `station_move` is
  ## one corrected receiver position, `trace_rule` one trace rule and
  ## `trace_rule_notch` a notch of a filter rule (`liststore`).
  ##
  ## Step 5 adds survey file provenance, headers and packed parts. The preplot
  ## tables become held points keyed by canonical line and point, index and code.
  ## Each row refers to the survey file that supplied it. Step 5 adds the signed
  ## SNR sum in dB, measured-unit count and their errors to both job tables and
  ## both component tables, with the sum of absolute dB for charging the sum's
  ## error. Untouched fields are NULL. A counted row with no measured units has
  ## zero sums and count. `survey_file.told_kind` is the kind a survey file was told before
  ## its records were read (`filekinds.FileKind`): by its name, its content, or for a file
  ## neither tells, the read-as it was imported with. Step 5 also adds
  ## `pick_mark`, one judgement or override per content, zero-based trace and
  ## source (user or agent), removed with the content. A database from before
  ## the current step or missing a required table, column, index or trigger is
  ## set aside whole on its first writable open (`storethread`), except a step-5
  ## one missing only `pick_mark`. A writable open adds it with `AddPickMark`. A read-only open
  ## uses the database without it (`withoutPickMark`).

const
  OldP1Kind = "kind IN ('p1','p1angles')"
  OldP1Only* =      ## SQL predicate on `survey_file` for originals held only as obsolete parts.
    "EXISTS (SELECT 1 FROM survey_part WHERE file=survey_file.id AND " & OldP1Kind & ")\n" &
    """
AND NOT EXISTS (SELECT 1 FROM preplot_source WHERE file=survey_file.id)
AND NOT EXISTS (SELECT 1 FROM preplot_receiver WHERE file=survey_file.id)
AND NOT EXISTS (SELECT 1 FROM survey_part WHERE file=survey_file.id AND (""" &
    OldP1Kind & ") IS NOT TRUE)"
  DropOldP1Parts* = ## On each writable open of the project database, retire files held only
                    ## as obsolete P1 parts, with their headers, then remove obsolete parts
                    ## from the surviving files. Run in one transaction. The document keeps
                    ## retired originals for Import again.
    "DELETE FROM survey_file WHERE " & OldP1Only & ";\n" &
    "DELETE FROM survey_part WHERE " & OldP1Kind & ";"

func withoutPickMark*(gaps: openArray[string]): seq[string] =
  ## `gaps` (from `schemaGaps`) less a missing `pick_mark`, which a build of step 5 from
  ## before the table did not make and a writable open adds (`AddPickMark`). A read-only
  ## open or a copy's check uses such a database: it holds no marks.
  result = @[]
  for gap in gaps:
    if gap != "pick_mark":
      result.add gap
