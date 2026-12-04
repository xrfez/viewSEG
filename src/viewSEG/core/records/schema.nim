## The schema of the records database (`records/records.vsdb`): what viewSEG
## remembers about files, by their content rather than by where they sit, and the
## job tables, written again from the shot log and the survey. One schema serves
## a project's database and the program's own (no project); the `meta` table says
## which kind a file is.
##
## All tables are STRICT. Times are INTEGER Unix nanoseconds; the hashes are uint64
## stored by their bit pattern in an INTEGER (`cast[int64]`). A content's and an edit set's
## id is never given again (AUTOINCREMENT): a program still bound to a content another one
## removed finds it gone, never another file's. A shipped step is never
## edited: a later step adds to it, and new columns are nullable.

const
  RecordsAppId* = 0x56534547'i32 ## "VSEG", the application id of the database files
  RecordsFolder* = "records"     ## the folder that holds the database and its side files
  RecordsFile* = "records.vsdb"  ## the database's name inside `RecordsFolder`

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
"""]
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
