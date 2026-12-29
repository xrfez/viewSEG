# Projects

A project is the home of one job's work. The local records database keeps the survey
across restarts and file changes. The project folder keeps the plot's filters, display
presets, first-break model and window arrangement. To take the survey to
another computer, bring a database backup or import the originals again there.

A project is always open. When no other project is open, viewSEG opens the default
project (see “Opening, making and closing a project” below). If that fails, viewSEG
explains why and exits. What is
remembered about each file (its kills, reversals and the like, keyed by the file's content)
lives in a records database under the configuration folder, never in the project folder.
With no project, that is `<config>/records/records.vsdb`. A writable project with an id
uses its own, `<config>/records/projects/<id>-<folder hash>/records.vsdb`: the project's
working database, on this computer. viewSEG reads `project.nif` while holding the project
lock. If the file lacks an id field (as in 0.5.1 and earlier), viewSEG saves a new id before
looking up the project's database. The database starts empty. A malformed id field stays
as it was on disk at open, and Messages gives the reading problem. Projects that pass only
the inspection before restart receive their id when they open. If the project cannot be
written or the save would put the document over its limits, Messages gives the reason and
viewSEG refuses the open and releases any lock it took. Every open of the project (from the
window, by an agent, at a start, the default project) records in it the project's name, its
folder and the time of the open. Edit > File memory... names it and its path, lists the
files it remembers, says what it holds (its files, edits, pick marks, job rows, size on disk and the
free part later writes reuse) and what removing old records would take (the files not seen
for the age limit, a setting of 365 days to begin with, and those that keep nothing).
A file with only first-break judgements or overrides shows its pick count. Forgetting
the file removes those marks. A mark counts as a sighting at the time it was made.
An agent's verdict on a first-break pick, or its own pick, is kept here with its reason
and the program's own numbers at the time (the pick it judged, the model's time, the
residual and what the picks were made with). A first verdict makes an open file's content
if the project database has none for it yet. If the project's id cannot be read, the
user's database is active and cannot keep these marks. A second verdict on the trace
replaces the first ([agent-control](agent-control.md), `pick verdict`).
When you confirm Remove old records, viewSEG checks the plan again and spares a file
marked since the preview. The database keeps its size and reuses the space. It stays off while a file open now is still being identified
(docs/plot-window.md). A project's records start empty. Records made with the project open in an earlier version are in the
program's own database and are not shown in the project; they are shown with no project
open. Edits made with no project are not brought into a new project. A database written by
an older version, the project's or the user's, is renamed beside that file (under the
configuration folder, not in the project folder) and a new empty one starts; a newer one is
left unopened. A project folder renamed or moved on this computer has no database under its
new key: when this computer holds the database of the same project id whose recorded folder
is gone, the open asks one question, "This project's database was kept for <old folder>,
which is gone. Use it here?" (of several such databases that could be used here, the one
opened last, and the question says how many; one the move would refuse is neither offered
nor counted). **Use it here** renames that database's folder to the new key and brings back
its survey and records. **Use this folder's database** tries to open the project's own database,
including one that arrived while the question waited, or creates an empty one if none is there.
The dialog's title-bar X, Esc and a desktop close choose **Use this folder's database** too.
The kept database stays where it is and may be offered again at the next open. If the project's
own database cannot be opened, Messages gives the reason and edits are kept for this run only.
If the destination folder already exists, viewSEG asks only when it contains an empty
working database and nothing else except its optional WAL and SHM files. An archive such
as `records-old-schema-1.vsdb`, a subfolder or any other entry prevents the question.
While the question waits, the project is open but its records database stays closed.
No job waits for the answer. The project refuses station move and trace
rule edits while it waits for its database. Leaving the project drops the question. Before a take,
viewSEG checks the offered database again and confirms that its recorded folder is still
gone. It also checks the destination again. If the take is refused, Messages gives the
reason and the project opens its own database as usual. If both the move and the attempt
to put the empty database back fail, Messages gives both reasons and the path to the
database set aside. If the destination folder exists and an earlier move left a folder
ending in `.before-take` beside it, viewSEG asks only when that folder holds an empty
working database and nothing else except its WAL and SHM, and **Use it here** clears it
before setting the destination aside. If that folder fails this check again at the move, the
move stops and Messages names the folder (a database there that cannot be read is said to be
unreadable). The kept database must be in a plain directory containing only plain files
with one name. A source directory that becomes a link while the question waits blocks the move.
If checking a source entry fails with an I/O error at confirmation, Messages gives the entry's
path and the operating system's reason. Without a destination folder the move is a plain
rename and leaves a `.before-take` folder alone. A database whose folder is still there (a copy of
the project), or one whose folder does not answer, is not
offered; a project just given an id asks nothing. An agent sees the question in the `project`
part (`recordsQuestion`) and cannot answer it: taking a database is the user's click only.
A project whose folder cannot be written is refused before it opens, so its
database is not used. A file this process already holds is not judged again. A header that
cannot be read is not called older; the open says why the file could not be used. A file
with the program's id and no schema yet (version 0, no table ever made: another open is
making it, or one stopped before its schema was written) is new, not older: it is opened
and given the schema, not set aside. Two opens of a new records database at the same
moment do not refuse each other: the version and the table count are read together, so
a creation in flight is taken whole or not at all, and the one that does not see it yet
waits and then opens it. With no
project, the user's database is set aside the same way when it is older.
Opening, closing, quitting and jobs do
not write a records file in the project folder. Project > Database > Backup, when the user
asks, writes a copy there as `records.vsdb`. A cancel before that copy is in place leaves
the earlier one. Nothing else writes that copy. Project > Database > Import, when the user
confirms, replaces this computer's records database with that copy. It overwrites: the
copy's edits, kills and marks, Treat as choices, shot table, job counts, survey stations,
the preplots, station moves and trace rules replace this computer's, including queued
writes and undo, and they are not replayed. Open files show the copy's records without a
restart. A joined file is read again with its own coordinates and matched to the imported
survey. If the database holds no survey, station moves apply directly to the file's
positions. Nothing is imported on open, close, quit or a timer. Import is off while that
copy is still being checked, or while the folder does not answer; the check is not on the window's thread. A close that
does not answer is given up, so the database stays open (or is opened again if the close
finishes later). If that late close ends while another Import runs, that Import does not
replace the database and says so, and the database is opened again when it ends.
Import never writes the project folder. While survey work runs (an import,
Update or Clear survey, a survey file opening, or the survey's database writes), Import is
refused with “Survey work is running: try again when it ends”, so it never replaces the
database under that work. While the database Import runs, survey import, Update, Clear and
direct loads onto the map are refused with the same sentence. You can still open survey files
to preview them in Import survey and press its Import button after the database Import ends.
The Project window shows one quiet line, `Database backup:` and the date and time of that
copy (its last change) or `none`; it follows a Backup and an Import without reopening.
Project > Database > Project databases... lists every project database on this computer,
one per project and folder: the name, the folder, when it was last opened, the size of
the database and its side files, and a state (this project, folder present, folder gone,
not reachable, or unnamed). Refresh reads them again. Delete asks first, naming the
project and the size, then removes that computer's copy and its side files. The project
folder is not touched. The open project's database cannot be deleted. A folder that does
not answer is "not reachable". A database made before names were stored is unnamed, or
takes the name of a recent project whose folder matches. The records database used with
no project is not listed and cannot be deleted here.
The [`projectDatabases` state part](agent-control.md#what-the-parts-hold) reads the window's
last list for this session.

On first use, the Project window aims to show the section headers through **QC limits**.
It uses at most 85% of the main window's work area height. Scroll to reach any sections
below the window's bottom edge. The window keeps the size you give it.

The choices made with the user are listed under [Decisions](#decisions) at the end.

## What a project is on disk

A project has a named folder and a local records database. Use Project > Database >
Backup to include the database when taking the project to another computer.

```
Land 2026/                  the project folder: this is what is opened
  project.nif               the project document (NIF text)
  layout.nif                the windows' arrangement, open FFT and analysis windows, and job settings (Files: sort, filter, controller, vibrator; Records: sort; Trace rules: sort; Output: format, name filter and write ticks; Slice: start, alignment, format, trace order, header choices and file name; Map: a layer's size scale and show tick, named by the file the project holds or `shot table`, and the one size of the filters' marks; the last three in a project only)
  references/               the project's reference traces and their archive index
  grids/                    the project's coordinate transformation grid files
  vendormaps/               the project's vendor header maps (*.nif), with a note and the guide to writing one
  Logs/                     one plain-text file of the messages per start of the program (below)
  owner.nif                 who has the project open (a note; the lock is below)
  .lock                     the lock between programs, held while the project is open
  records.vsdb              a copy of the records database, written only by Project > Database > Backup
```

Older projects may also have `cache/`, `files/`, `survey/` (with `files/`, `survey.bin` and
`made/`) or `shotlogs/`; a new project makes none of them.
These folders stay in place when the project is opened. Opening a project leaves the files
inside its old `survey/` folder untouched.

- **Logs/ holds the messages of each start of the program in the project**, one new file
  per start (a project change, a new start of the program, makes one too):
  `messages-<start time>.txt`, the start time in UTC (`messages-2026-12-09T05-01-22Z.txt`;
  a second start in the same second writes `...Z-2.txt`). Each message is a line as the
  session log has it (time, severity, who said it, the text, then the file and the place
  in it), in order, those said before the project was open first. The file is only appended
  to, never rewritten, by the disk thread, at most once a second (only when there are new lines) and the rest at the
  quit; a message the log dropped for its limit before it was handed over is counted in a
  line of its own ("(3 messages were dropped before they could be written)"). The files of
  earlier starts are left alone: viewSEG neither reads nor removes them. When the file
  cannot be written, Messages says so once ("Could not write this run's messages to
  <path>: <why>. The Messages window still has every message.") and nothing more is tried
  for it until the next start (`core/app/messagefile`).
- **A folder that holds a `project.nif` is a project.** Open it with Project > Open project...,
  Project > Recent projects, the command line (`viewSEG <project folder>`,
  `viewSEG <project folder>/project.nif`, or `--project=<folder>`), or a drop on the window.
  Files lists the contents of project folders too, including folders listed at startup or
  chosen from Recent folders. To switch projects from a folder listed in Files, open the
  project explicitly. (Double-clicking a project in the
  desktop's file manager needs a file association, which needs an extension of its own,
  such as `.viewseg`, and there is none.)
- **`project.nif`** describes the project. It has its name, data folders, survey import
  options and units, fold bin sizes, and the
  project's filters, display presets, first-break model, output name patterns, text header templates and binary header sets (`core/projectnif`). The sensors typed for the amplitude readout in physical units are a `sensors` entry: one `sensor` for each component (0: traces that name no component), with the sensitivity as typed and the unit it was typed in (`vPerMPerS`, `vPerInPerS`, `vPerMPerS2`, `vPerG`, `vPerBar`, `vPerPa`, `microVPerPa`), never converted, and a geophone's `naturalHz` and `damping`, each of the three optional; a row with no usable component or none of the three, a value that is not a finite figure within 1e-12 and 1e12 volts per unit in SI, a value without a unit of that list or a second row of one component is said and left out, and a natural frequency or damping that cannot be kept is left out of its row and said. Station moves and trace rules are not in this file: the project's records database keeps them (below). An older file's `stationMoves` or `traceRules` node is discarded on open and is not written back, so those lists are not carried over; the open says how many in Messages ("2 station moves and 1 trace rule in this project's file were not carried over"), at each open until a save has left them out of the file. A station
  moved during a deployment is a new receiver position from a time on,
  not written into the seismic file or the survey file. While a file is open that
  position replaces the header's and the survey's for a trace whose record's time zero is at
  or after `fromTime`, and the offset and midpoint are computed again. Removing the move puts
  the header or survey position back. They are applied even when the project's survey
  cannot be restored. A move matches a trace as the join matches a station: the
  same index, else index 0 for any index, else a trace with index 0 takes index 1.
  File > Output writes that position, and a
  survey join's, into the output headers on every path, unless **Keep the file's
  own positions** is ticked: then the file's own header positions are written.
  The result counts only traces whose positions were stored. A file the batch
  opens itself takes the project's survey join and station moves, worked out for
  its own traces, as an open file does, and the result says so; one the survey does
  not cover is written with its own positions, and the result says that.
- **Fold bin sizes** in the Map's Layers popover are saved in `project.nif` as
  `foldAlong` and `foldAcross`, in the survey's units. Opening a project brings back
  its sizes and counts the fold on that grid. A new project starts with its natural bin
  sizes. Clearing either box also selects the natural size for that direction.
  The map's fold follows the sizes at once. Job counts go on with the grid their stored
  fold was counted on.
  Old bin sizes in `settings.nif` are skipped silently. Layer switches, offset classes
  and azimuth sectors are still program settings.
- What is remembered about the data files of a writable project with an id is that
  project's database under the configuration folder
  (`<config>/records/projects/<id>-<folder hash>/records.vsdb`), created empty if it is
 not there, not in the project folder. This file also holds the job tables, and the project's station moves and trace rules (`station_move`, `trace_rule`, `trace_rule_notch`). Those lists are read when the project opens; until that read has come, an edit of them (a window's or an agent's) is refused with "the project is still opening", because the write it makes would replace what the database holds. The lists are replaced in one write when they change, including a New-project carry. The check for held survey files starts after the list read. A station move made during that check joins the existing list. When there is no usable survey, the move applies to the trace header position as soon as the check finishes. A write that fails (a full disk, a locked or unavailable database) is said in Messages, "The station moves were not kept: <why>" (or the trace rules, or both), once until a write is kept; the change stays in effect for the run, and the Trace rules window says, above the list the write left owed (the rules or the station moves), that it was not kept, also when that list is empty. A project keeps at most 10,000 of each, and 1,000 rules with a filter; one past that is refused at once. They are not written into `project.nif`, and an older document's nodes for them are not migrated. A project has one
shot table, `job_source`, one row per shot keyed by the shot's time (UTC microseconds since
1970), with the shot's cells by column (`job_source_text`, the columns named in
`shot_column`) and its stored job counts. A cell's text is kept as the file wrote it; beside
that text the sort stores how the import that wrote the cell read it as a number, so a later
import's decimal point does not re-read it. `job_meta.generation` starts at 0 and advances
by one when the job counts are cleared, in the same transaction that zeros every receiver
and source count, RMS sum and count, field error, fold bin, owned link and reached state,
and sets the counts unstarted. A commit read at an older generation is rejected and writes
nothing. A clear can also set the project to count shot files or receiver files; a failure
in that change rolls the clear back whole. Survey stations, the shot table and the preplots
stay. The preplot tables, `preplot_receiver` and `preplot_source`, hold SPS point records
and every SEG P1 shot that names a line or point.
Every SPS import counts a point as unread and skips it if the line, point, easting
or northing is missing. Zero coordinates count as values, and text names count
for both identifiers. Import survey merges receiver and source stations independently.
A station is identified by its line, point and index. Numeric spellings such as `1001`
and `1001.0` identify the same line. Named lines use their trimmed text. An incoming
station supplies its whole set of codes. For a code repeated at the same station in one
file, the first record is held.
The import reports disagreements in easting, northing or elevation. Each point links to
the `survey_file` row for its original. Its name, format and recorded contents give the
[layer's label](#survey-file-types) even when the original is gone.

A SEG P1 file updates the same source rows as an SPS S file.
A P1 record's reshoot code is its index (`A` is 2, `B` is 3 and so on). A blank code is
index 1, as for an SPS station that gives no index, so one shot from a P1 and an S file
is one source row, which the later import updates.
The first record for a repeated source in one P1 file supplies its position.
If the file gives any grid pairs, the rows use easting and northing. A shot missing
either coordinate still counts as a station but has no position on the map. In a file
with angles alone, the rows hold longitude and latitude. The map places them using
the geographic coordinate system for that file. The original's packed details retain
reshoot codes, angles, depths, shot times and any lone grid ordinate. These details
supply no additional stations.

A header-only receiver file keeps its own provenance on Merge. Unless you choose **Overwrite the
whole survey**, an import never removes a source. Stations omitted by a later file or
by Update stay in the survey.
Choose one X relation file per import. With the usual SPS reading choices, Import
counts names ending in `.x`, `.x01` or `.xps` as X files even when the preview
says **unknown**. When the window identifies one of those files as O, Import leaves
it out of the X count. If two files supply X records when read, Import refuses the whole
selection, even if a line name has no mapping. The previous map layers and trace
keys stay in place. This also applies to a map-only import and a direct match.
A direct match stops at the first chunk that supplies X records from a second
file, before building that file's layer. Even a file that could not be read earlier
in the same selection keeps its previous layer.
A direct match reads all selected point files in order. Outside the project survey,
the map keeps the later layer when two files contain the same kind of points.

An X file replaces the X template as a whole. Its generated O
follows it, and the import may supply a receiver-domain O file alongside it.
X-letter records in files with O names are receiver-domain. O-letter
records are receiver-domain under any name. An X-named file whose prefix contains
O relations shows **SPS O** if those are its only relations and **SPS** if it
contains both X and O. The import places records according to their contents.

Project imports merge by default. **Overwrite the whole survey** is offered only while a
project is open, and is off each time Import survey opens.
Turn it on to replace all held points, relations and generated O in one transaction.
Overwrite needs at least one retained station across the import. Each file must
supply at least one record for each selected kind (R, S, X or O) it contains. An empty
file, headers alone or a SEG P1 file with no named shot cannot replace the survey.
A valid X record cannot make up for an unreadable set of receivers.
Overwrite uses the same record selection as Merge. A file with X or O records
that are all unread for that kind cannot overwrite the survey, even alongside valid
stations. A refusal discards the staged files and reports the unread count for the
failed read, including any SEG P1 records that name no shot. To replace relations
alone and keep the stations, leave Overwrite off.

Before you press Import the window names what the records database holds, counted with
its list of held files: receiver and source stations (placed or not) and X and O
records. A project that holds no survey file says it holds no survey yet.
An overwrite through `join geometry` reports the same counts before the import takes effect.
After an overwrite, the import reports that the project now holds no relations if it read
neither X nor O records. A refused import leaves the held survey and does not say it was
replaced. If no line fits a forced relation layout, the refusal names the
field record, source, channel range and receiver range.

Opening a project rebuilds its map and match geometry from the database. If a held
SEG P1 file cannot be placed in the project's coordinate system, the other layers
still appear and Messages explains which file was left out and why. Reopening and
importing a held file use its saved coordinate-system choice. When the local database lacks
a survey file listed in `project.nif`, the Project window lists its original as “not imported on
this computer”. Those entries contribute no layers or counts. The old loose survey files,
generated O files and binary survey stay on disk. Opening the project reads survey records from
the database alone.

An older `project.nif` may list CSV station tables in the survey or in an interrupted
import. Messages names those CSV files in one warning on open. The next save omits them.
The original files stay on disk. The project keeps its listed SPS and SEG P1 survey
entries, its records database and the rest of its survey section, including join
options, confirmed units, header notes and imported time, even when only CSV entries were
listed. A fresh SPS or SEG P1 import uses the options and units chosen in the Import survey
dialog. CSV stations were held only for the import session. Import the survey as SPS or SEG
P1 to load those stations again.

Older projects stored SEG P1 shots in packed file records. On writable open, the
database removes those obsolete parts in one transaction. Files that still supply
source rows or other survey records keep them. For originals held only as obsolete
parts, choose **Import again** to read them into source rows. If cleanup fails, the
database opens with the rest of the survey available, Messages gives the reason, and
the originals are still offered for import. A read-only open leaves the database as it is.

When the database holds no survey but the project lists originals, or when listed SEG P1
files are missing from the database, the Project window opens once with a notice showing the
missing file count and the import date in UTC when known. **Import again** merges the missing
originals with their saved SPS reading choices, coordinate systems, options and units. Each
original supplies the kinds of record it still gave. For example, a combined file whose
relations a later file replaced supplies its points alone. A project given an id at open
starts with an empty database of its own. If its document lists no originals, use
**Import survey**. Import again requires a writable records database. It tries each recorded
project-relative path first, then the last absolute path. If any cannot be opened, the window
lists them and nothing is imported.
Restore access and click **Import again** to retry. Generated O records are rebuilt from X
and do not count as originals. You can also bring the survey with **Database > Import**.

**Import survey.** Choose the survey files, then check **Match to**. It shows the
seismic file in the plot or another open file you choose. With no seismic file open
it reads **(none: the survey is put on the map only)**. Under **Options**, expand
**Coordinates and units** or **Line names and channels** to check the settings.
Both start closed. **Import** uses the settings even when the sections are closed.
Unit, header and line-mapping warnings stay in the footer directly above **Import** as the
rest of the window scrolls. Each warning names the section to check. The footer shows up to
four warnings for unreadable headers.
**Last import** shows the report for the selected file or map-only import and offers
**Select unmatched traces** when a match leaves traces without stations.

<a id="survey-file-rows"></a>

**File rows.** In **Files**, click a survey file that is not on the map or press **Enter**
or **Space** on its row to open **Import survey** with that file included and its lines
shown. A file already on the map (pinned) or being loaded is read again instead when it
changed on disk, and the window is left as it is.
Choosing files with **File > Open** or dropping them opens **Import survey** with the
survey files in the order you chose them. The window shows the first survey file's lines.
It can open while **Files** is still listing a folder. Listing another folder leaves
your survey selection in place. **Refresh** lists the chosen files again without
adding them to **Import survey**. Pending opens follow you when you create your first
project. Switching projects discards them.
If the selection includes seismic files, Files lists them and shows a seismic file as
usual. Choosing a folder lists its files. **Open recent** and the Seismic panel's recent
files also open **Import survey** on a survey file, even if it is already on the map.
An open window comes forward and keeps your column edits and **Overwrite the whole
survey** setting. Choosing a file again ticks its existing row. Only **Import** loads
the ticked files.

**One X file at a time.** Adding or ticking a known X relation file unticks the previous X.
The window waits for the first lines to identify a file before applying this rule.
If you choose several together, the last X in your selection stays ticked. For
separate offers, the last X file to arrive in the window wins. The footer names the
file kept and the files unticked until you change the rows again. It includes folders
when files share a name. Tick an earlier row to switch back with its columns and
reading choices intact. Other files, including receiver-domain O files, keep their
ticks. The same rule applies when **Read as** changes a known file to X.

The table keeps each file on one line. Hover over a row to read
its full path and details when cells are clipped. A loaded file shows the points
and relations kept from its last read. An added file shows its size once available.
Each ticked file keeps its row summary even when the preview is hidden. For SPS files, a revision
the reading specifies shows **(saved)** (a saved choice, or the preview revision a column
edit kept); otherwise **(says H00)** when the header states the revision, else **(detected)**
from the records. **specification** in the **Columns** cell means all fields
use that revision's ranges. **CHANGED (n)** counts the fields whose ranges
differ, including omitted fields. The unread count covers only the previewed lines.
SEG P1 has no SPS columns or unread marks. Closing Import survey cancels background
reads for row summaries and clears those summaries.

If a filename specifies one SPS kind and the preview reads another record letter,
the row says **Records differ** and its tooltip gives the counts by letter. For example, a file
named `job.r` with S records keeps its **SPS R** label. The warning leaves
**Read as** and Import unchanged.

**The preview.** Project > Survey > Import survey initially shows the first lines of the
first ticked file. Click a file row, including its name or `>`, to show its lines.
Click the separate checkbox to include or exclude a loaded file. Click the highlighted
row's `v` to hide its lines. The lines stay hidden across window opens until you show
a file's lines or restart viewSEG. Hiding the lines keeps your import choices.
While the selected file is being read, the window says so. A read failure or cancellation
appears in the preview and stays there if you clear finished jobs.
Import survey checks file stamps when it opens, you add files, you start an import, and
again when the import's report arrives. With seismic open the import's layers come first, so
a row may show its old units until the match publishes its report. The check reuses a
successful read while the file's size and modification time match. When the file watch
reports a change, the window refreshes its header units, its row summary if ticked and its lines if shown.
Headers that could not be read are retried after a change or when you open Import survey
again. A rewrite that keeps the file's size and modification time is not noticed until you
reopen the project: Add can miss it too. Changing the file's modification time and adding
the file again reads its header.
The preview uses the spare window height for whole lines. The column ruler stays at the
top as you scroll down and moves with the monospaced lines when you scroll sideways past
column 80.
Each coloured band spans the columns the SPS reader uses for that field, including
any spaces in the field. Column 1 starts after the line number. A tab occupies one
marked column.
<a id="survey-file-types"></a>

The file row and preview heading show the same kind that Files, Open and Import use.
A survey prefix must contain text with survey evidence. These extensions then identify
the file, ignoring case. Both Open and Add files offer them in their survey filters,
with `.sps`.

| Survey kind | Extensions |
| --- | --- |
| SPS S | `.s`, `.s01` |
| SPS R | `.r`, `.r01`, `.rps` |
| SPS X | `.x`, `.x01`, `.xps` |
| SPS O | `.o`, `.o01`, `.ops` |
| SEG P1 | `.p1`, `.sp1`, `.p190` |

Header cards are enough evidence for these extensions, even when the first record
comes after 4 KiB. For a name with no specific kind, including `.dat`, `.ukooa`, `.sps`,
`.src`, `.sou`, `.shot` or `.shp`, the check uses the records in the first 4 KiB. It skips a final line
that reaches the prefix limit before its line ending. An H00 declaration identifies
generic SPS when the complete lines hold only headers and comments.
The row shows **unknown** when the check finds no kind, even if the longer preview
reaches data. Import survey can read that file using chosen SPS columns or a forced
record kind (**Read as**), whether it puts the survey on the map or matches traces,
inside a project or not. Only a project saves **Read as** and the SPS columns with the
file for later imports.

On the map and when the project reopens, a recognised filename still gives the label,
even with a different **Read as** choice. An X name with O relations shows **SPS O**
when it has only that relation domain, or **SPS** when it also has X relations.
If the filename gives no kind, the label follows the records kept from the whole file. For example,
a `.sps` file read as sources shows **SPS S** even if Files saw only headers or receiver
records in the first 4 KiB. Mixed SPS records show **SPS**. SEG P1 retains its format.

A SEG P1 file shows its lines as they are, with no bands and no marks.
Any other file shows its lines as the SPS reader takes them, with the choices Import reads
it with. Each field of a point or relation line has a band behind the columns the reader
uses. Its colour matches the chip beside the field in **Columns**. The eight colours repeat
from the ninth field. Hover over a band to see the field name and range (for example,
`Easting, columns 47-55`) and any problem with that field on that line. A line the reader passes over (an H record, a
comment, a blank line) is dimmed. A data line with a field warning is marked `?`, a line
that does not read is marked `!`, and the failing fields of both are underlined. Below the
preview, a sentence tells you how many record lines (the lines marked `!` and the data
lines) read with these columns, "of the first" lines previewed or "of all" when the
preview holds the whole file. When the preview holds one record line and it reads, the
sentence calls it the only record line for a whole file or the first for a partial preview.
The count is labelled **Previous reading** while the preview holds earlier lines.
Lines marked `?` count as read. Dimmed lines are excluded.
If any lines are marked `!`, the sentence gives their count, the number of the first
unread line and the first field that keeps it from reading, such as a missing easting or
a blank required relation field; a field that only warns is not named. An unknown record
type or binary line has no field to name. A preview without a data line says, as the
warning above **Import** does, that the file has no data line.

**Import** is dimmed if a ticked file has invalid column ranges or its kind is
still unknown after your choices, but a warning above **Import** about no data
in the first 200 lines lets you proceed because later lines may hold records.

**Columns** sits to the left of the lines. For SPS the title names the line whose field
values and reader diagnostics appear in **Value**. It starts at the first data line.
Click a record line, including one marked `!`, to outline it and see its values.
The choice stays through edits while that line remains a record in the preview.
Otherwise, the pane returns to the first data line. When there is no shown line, the
file's kind supplies the fields. R and S use point fields, and X and O use relation
fields. The first invalid map supplies the fields until corrected, even when the
retained lines use a different record type. An asterisk marks a required field. Type the first
and last column numbers in **From** and **To**, counting from 1 and including both
ends. Press Enter or Tab, or click elsewhere, to apply a changed value. Clear either box
to omit a field.

To set **From** with the mouse, click a field name in **Columns**. The name stays
highlighted. Click a column on a record line to show that line and set **From** for
the highlighted field. **To** stays in place. For an omitted field, both ends start
at the clicked column. Click the name again or press Escape while **Columns** has focus
to clear the highlight. Showing a different file also clears it. With no field selected,
clicking a record only shows its values.

The same checks apply to clicks and typed ranges. If the reader rejects a range or
needs an omitted field, the last lines and bands stay visible under that file's name
only. Another selected file, including one whose
kind is still being read, never shows those lines, boxes or the sentence. A file still being
identified says it is being read. The window waits for usable
ranges before reading the preview or summary again. The affected boxes get an error outline.
The first problem appears below **Columns** and in the file's row. Only the first
blocking file in row order gets a refusal above the dimmed **Import** button.

The first edit starts from the preview revision's
specification unless the file already has chosen ranges, and keeps that revision, so a
file with no H00 is not read again as another revision. Changing **Read as** afterwards
keeps the typed ranges and that revision. **Back to the specification** below
**Columns** restores that revision's standard ranges and clears the fixed **Header rows**
count. It keeps **Read as** and overrides any custom ranges and header count saved with
the file in the project. The file row then shows **specification** in **Columns**. Back is
dimmed when the file uses standard ranges and has no fixed header count, even if you
typed the standard ranges yourself or saved them with the file.
SEG P1 uses fixed columns.

For an SPS file, **Header rows** starts at the project's saved count or zero.
**Use n** copies the reader's proposal into the box. The proposal counts the lines
above the first station with coordinates or the first relation with its required values.
The window reports how many of those lines are not H records.

**Read as** normally follows the letter in column 1. For a file without record letters,
choose **Receivers**, **Sources** or **Relation**. Exactly the first **Header rows**
lines are then skipped. A station starting with H below them is data too.
While the preview rereads an edit, the previous lines and row summary stay visible. **Use n**
is dimmed until the preview matches the current reading choices. Import uses the
settings on each included row, even if another row is selected. The project keeps
them with the imported file. Removing a row, clearing the survey or changing projects
discards temporary edits. The original file stays untouched.
Import survey accepts SPS and SEG P1 files. Adding a CSV shows a refusal.

Import survey can open and preview a file during survey work or with a read-only
database. The **Import** button checks the columns and that no import is running. It
does not check for a read-only database.
Import survey, Import again, Update survey, Clear survey and direct loads onto the map
share one active operation. While an operation or Project > Database > Import runs, a
second operation is refused with “Survey work is running: try again when it ends”. While a
newly opened project checks what survey its database holds, the refusal says
“The project's survey is being checked: try again in a moment”. For files named together
by an agent or at the start, Messages gives the refusal captured when the request was made.
The load can also be refused if survey work starts while the file is being identified. Close
project, quit and project switching wait for active survey work.
A file labelled **SPS S** can hold both receivers and relations.
A map-only load or a session-only join leaves the project
tables as they were.
The same refresh runs with no seismic file open. A map-only import summarizes
coordinate warnings with station names and a count of any remaining stations.
X and O relation geometry stays in memory. When sources share an X record number,
a shot's template is resolved at its own source line, point and applicable index.
When a recording omits the index, templates compete on present and missing station counts.
Trace Quality and the record's template-only noise check use the winning X channel assignments.
Importing a shot log into a writable
project with an id merges the log into the shot table by time through the store thread.
The merge first reads what it would change and which stored times the file lacks, and writes
nothing; it then commits, in one transaction, with the answer Keep (those times stay) or
Remove (they go with their cells and stored counts). The answer holds only for that file and
for the table as it was read: when the table has lost or gained missing times since, nothing
is written and the question is asked again. A time already in the table keeps its shot and
its stored counts; the columns the file supplies are written (an empty cell clears) and the
columns it omits keep their values. A new time is added with no counts. Of two rows with one
time the first is kept and the other reported; a row whose time cannot be read is skipped
and counted. The merge says how many shots are new, removed and in the table, and which
times became valid, void, new or removed.

A shot's status follows the log into the stored job counts (D308). The receiver counts and
the fold count valid shots only: when an import, a status edit in the grid, or its undo or
redo turns a counted shot void, or an import removes it, its share comes off the receivers it
called and off its template's bins in the same write; turned valid again, it goes back on.
The bins are those the survey places the shot's station and index in, as when it was
counted (a reshoot listed under index 2 has its own). A bin never goes below zero: what a
void could not take is remembered, and the restore gives back only what was taken. A
shot present at all of its calls, or at none, moves exactly; so does the fold of a shot that
supplied its whole template, and a killed shot moves no fold. Otherwise the counts stay and
the part that cannot be told goes to the errors beside them (D323), so a void and then a
restore give the same counts. The shot's own row keeps its figures; Missing and Quality count
valid shots when they are read. A void shot's file, first added or replaced, updates
the shot's own figures and leaves receiver counts, RMS and fold unchanged.
A shot never counted moves nothing, and a receiver never
counted (its count empty after a survey fill) takes nothing of a void or a restore. A new
shot at a removed shot's time starts with no counts. Clear shot log keeps the receiver
plans and clears the counts, fold and file history. After reimporting the log, you can
append a single receiver file, remove it and add it again with the same figures as the
first add, even if you had appended several files before clearing.
Project > Shot log > Import shot log stages the file and shows its column map before any plan or write
(`core/app/shotimport.nim`). Apply accepts the map and the plan is asked; Cancel discards
the staged file and writes nothing. A remembered map that matches the file and already has
GPSTB or Time (UTC) skips the dialog. The agent's `import shot log` normally proceeds with the
map given, the project's last map when it fits, or a guess in that order. It can also stage the
file for review with `logShowMap`. A map with neither GPSTB nor
Time (UTC) is refused with one sentence and nothing is written, for the agent at once and
for the menu only after the map is accepted. Its plan is then asked on a
job. When the table holds times the file lacks, the window asks "N shots of the shot table
are not in <log>: remove them with their results, or keep them?" with Remove, Keep and
Cancel, and Messages says the import waits; the database is not held while it waits. While
the merge is writing, Close, Open, New and a quit ask once, naming the import of the log.
The plan writes nothing, so it is not asked about. An
import an agent started is answered there too, unless the agent gave its own answer with the
import (`logAnswer`: remove or keep): that answer is taken when the question would be asked,
and Messages says "N shots of the shot table are not in <log>: removed with their results, as
the import asked." (or "kept"). An open question (`answer shot import`) is never an agent's.
Cancel writes nothing. A file that only adds times is merged at once. Messages
then gives the new, total and removed shots, the rows skipped for an unreadable time, and
the first time the file holds twice with its kept and left-out rows. One import is in hand
at a time; a later one waits for it. Closing or switching the project, Clear shot log and
Database > Import drop an import still waiting. With no project open, or where the project
keeps no table (its database cannot be opened: it is locked or damaged),
the import is not refused: it fills a shot table for this run only, made in memory
from the file (its first row of each time, in time order), which the grid, the map and Export
SPS read as they read the project's; nothing is written, a cell edit, undo and redo are
refused ("The cell was not changed: this shot table is for this run only (the project cannot
keep it), and it is not edited."), the next such import replaces it, and it is gone when the
project closes or another opens. Clear shot log on that table clears this run's table; the
project's stored shot log is not changed. A log whose map has no GPSTB and no Time (UTC) is refused as
for the merge. Messages says, as a warning, "The shot log is shown for this run only and not
kept: the project's database is not open.", or with no project "The shot log is shown for this
run only and not kept: no project is open.", and the Shot log window's top line ends "for this
run only, not kept". A time its file holds twice is said as for the merge.
An import made while the project's database is still opening waits and is written to it once
the open finishes; when that open then fails, the import is refused with the reason ("shotlog
was not imported: open ...") and nothing is loaded. The table for this run applies when the
database is already known not to open.
If the project's records database cannot be opened, the project has no survey and
**Import survey** fails with "The survey import failed: <reason>" in Messages.
The shot log lives in the project's database only: the shot table. No copy is kept under
`shotlogs/`, the document does not name a log, and there is no list of loaded logs beside
the table. A user can no longer switch or remove logs by name, keep the file's original row
order, re-map a stored log offline, or restore a cell to the archived file's value. Importing
again overwrites edits in the columns the file supplies; a column the file omits keeps its
value. Clear shot log empties the project's table. With a session-only table (the project's
database is not open) it clears this run's table and the project's stored shot log is not
changed. When a survey is loaded, a committed import sets the
template totals of the shots again. The Shot log window's grid, its sort and layout, Follow
the plot, the map's shot layer and its tooltip, the row choice, slicing, Export SPS and the
job counts read that one table (one immutable view per revision); a cell edit, undo and redo
write it through the store, and a shot's time is not edited. The grid's problems are the last
import's: what its reader found, on the table's row of that time, and the rows it left out for
a repeated time; they stay until the next import or Clear shot log, and a reopened project
has none. The import job reads and stages the file and builds nothing else.
Export SPS writes the shot table (with its cell edits); an empty table is refused with the
reason.
Import survey and Update survey write `job_receiver` and set `template_receivers` and
`template_sources` from the retained geometry in one request. `template_receivers` is the receivers of a source station in the X records:
NULL when the survey has no X records, 0 when it has X records and the station is
absent. `template_sources` counts the distinct source line and point pairs in
the union of all O ranges for a receiver's line and point, across receiver indices.
The count is NULL when there are no O records and 0 when O records are loaded
and the station is absent. Replacing O sets the count to zero for any existing receiver it
omits, even with the same X and no R file. A fill counts a generated O file only
after the project accepts it. A later fill of the same survey with no O retains the
stored counts for surviving receivers. A new survey with no O records clears the
old counts even if it omits R.
Clear survey deletes both preplots, their survey file rows and those receiver rows in one
transaction. Shot-log rows stay and their
template totals become NULL. A shot-log
import committed while a survey is loaded sets `template_receivers` again after its merge;
a cell edit does not. When there is no
project, or the project closes before that request is sent, nothing
is written there. One written by an older version of the program is renamed beside it as
`records-old-schema-<version>.vsdb` (a free name such as
`records-old-schema-<version>-2.vsdb` when that exists; its `-wal`, `-shm` and `-journal`
go with it) and a new empty database starts. The log says once that it was an older
version, where the old file is, and that records are read again as files are opened. A
database whose version number is current but that lacks a table, column, index or trigger
of that version (an earlier build of the same version made it) counts as older: it is renamed
the same way, the log naming what it lacks, and a folder copy of one is not imported. The
one exception is the first-break marks table: a database that lacks only it gains it when
opened writable, in place, and keeps everything else; opened read-only, or as a folder copy,
it is used without it and shows no marks. A
database from a newer version is not renamed and not opened. A file this process already
holds is not judged again. A header that cannot be read is not called older; the
open says why the file could not be used. A rename that cannot be made leaves the old file
and says why it is not used.
With no project, it is the user's database
(`<config>/records/records.vsdb`), renamed aside beside itself the same way when it is older.
A project made by an earlier version may have a `files/` folder, which is neither read nor removed. Opening,
closing, quitting and jobs do not write a records file in the project folder. Project >
Database > Backup, when the user asks, writes a copy there as `records.vsdb`. A cancel
before that copy is in place leaves the earlier one. Nothing else writes that copy.
- **`survey/`** may contain legacy copies and a binary survey from an older version.
  Import, Update, reopen and Clear survey leave that folder untouched. Report exports
  and the Output log also protect the entire legacy `survey/files/` folder. The project's
  records database holds the parsed survey, headers, reading choices and hashes of
  the originals. It also holds the O records generated from X.
  SPS and SEG P1 files the document names that the records database lacks (an older version's, or
  ones imported on another computer) stay in the document after the held ones.
  They are listed as “not imported on this computer”. Opening the project leaves
  these originals unread, and the next save keeps their original paths and import identity. These entries do not count as a survey, lock the project's coordinate system
  or delay station moves. Importing one again lists it once, as held. Clear survey
  removes the entries when it clears a held survey.
- **`shotlogs/`** is where an earlier version kept copies of imported shot logs. This
  version neither reads nor writes it. The shot log lives in the project's database only.
  A `(shotLogs ...)` node an earlier document wrote is not read; it is kept and written
  back as a field this version does not know. The document also keeps
  the column map used last (`lastShotMap`: a `map` written and read as a stored log's
  map, and `headerName` entries beside it, one per column). An import with no map
  given uses it when the column count is the same and, when there is a header, the
  header names are the same after trimming and ignoring capitals. A header name
  longer than a shot log's name is not remembered and does not match; the meanings
  are guessed. Removing a log does
  not remove the node. A document without the node has none. A role that is not one,
  more columns or header names than a stored map keeps, or a header name longer than
  a shot log's name, is said and the node is left out. A field inside it that this
  version does not know is kept and written back. The document keeps how the shot
  table's grid is laid out (`(shotTable (layout (sort "X" desc) (col "SourcePoint" 12.5)
  (col "SEQ" 0 hidden) ...))`: the sort keys, then the columns in the order shown with
  their width and whether hidden), by the table's column names (a system column's role,
  a user defined column's name), so it holds for every log imported into the table; a
  log imported again takes it over its own columns. Absent is the default layout; a
  second `layout` is said and the first counts; a field inside it that this version does
  not know is kept and written back. A layout set by an agent below keep lasts the run.
- **Use** in References saves your selection in the project. Renaming a reference
  preserves its id. Deleting one clears its id from the selection, even when an agent
  requested the deletion. The project remembers vibrator roles and polarity for each
  file layout. Changing a role or polarity in the window saves the roles and polarity
  shown for that layout, even after an agent changed them. A third letter records a
  different baseplate polarity (`a.a.r` reverses B alone). With two letters B shares
  M's choice. If M was automatic, B returns to as recorded when you leave Automatic. **Roles from the codes**
  removes that layout's saved choice. Other layouts keep their own choices.
  An agent's temporary choices expire when the level drops below change or the project
  closes. A new project starts with no reference selected and no saved roles. Folder QC
  uses the current reference, falling back to the profile's when none is selected.
- The project document also holds the job's vibrator QC profile (`vibProfile`), when one
  was taken from a Vibrator window: the six pass or fail limits, the same-sweep and delay
  limits, the statistics window, the harmonics,
   the accelerometer set, the force scale, the project's one 100 % force
   (`forceHundredPct`, used for every vibrator, with `forceHundredUnit`, the accelerometer set
   (`forceHundredSet`) that a pound-counts force was given on, and how and where it was given:
   `hundredHow`, `hundredAtPct`, `hundredFile`, `hundredVibrator`).
   The project keeps a separate value and source for the made ground force
   (`forceHundredWeighted` and `madeHundredOrigin`). Changes apply immediately to all
   Vibrator windows on converter SEG-Y files, including frozen windows, and to the next
   folder QC run. A document of a version that kept one per vibrator
   (`vibratorHundred`; `hundredFor` of a version that kept one unit for every vibrator is read
   with no known unit, to be set again) reads as the one value when only one was kept or all
   agree; values that differ give no 100 % force, are said once in Messages and stay in the
   document, as read, until one is set from a sweep, which writes the one-value form only,
   the target force typed (the drive level), the reference's archive id, the top typed for that
  reference and the name of the file the Vibrator window was showing (`fromFile`, a
  label only). A limit or QC window edited in a `.dat`, `.vib` or converter SEG-Y window
  creates or updates the profile, and folder QC judges with it. Other open Vibrator windows
  keep their own limits. **Limits...** lists the differing project values and offers
  **Use this window's** to copy the window's values to the project. **Reset options**
  restores the built-in limits and QC window in the profile while the sweep file is open.
  Pending profile change messages are cleared when the project is closed or switched.
  A document without it has no profile, so a project made earlier opens unchanged.
  Fields unknown to this version are kept and written back. The job's vibrator weights
   (`vibWeights`) are stored once, in kilograms: the hold-down, the baseplate mass and
   the reaction mass. A weight not set is left out; a document without the tree has
   none. They are the job's, not a file header's. The job's QC limits (`qcLimits`) are
    stored once: the amplitude limits, the noise exclusion, the header-position
    tolerance and the optional minimum SNR (`minSnrDb`, in dB). A field left unset is
    omitted. For amplitude, noise and position, a reader then uses today's value (the
    library's amplitude limits, or the settings' noise exclusion and position tolerance).
    A refused value is said once and left out: it is not written back as a number. A child
    this version does not know is kept and written back inside the part it was read in.
    A document without the tree has none, so a project made earlier opens unchanged.
   Storing them does not redo counts already stored.
- The project document also holds which vendor map decodes the project's files (`vendorMap`:
  a map's name, empty for none; absent for Automatic): Project > Vendor map
  (docs/user/vendor-maps.md). A document without it reads as Automatic, so projects made earlier
  open unchanged, and a program that does not know it keeps it as it is.
- **`vendormaps/`** holds vendor header maps for this job, preferred to the user's and the
  program's (docs/user/vendor-maps.md). It is made with the project, and added when a project
  without it is opened writable.
- **Data folders are never written to**: not the project, not a cache, not a lock. A
  project is refused a place inside one of its own data folders.

### The project document

```
(.nif27)
(.vendor "viewSEG")
(project
 (version 1)
 (name "Land 2026")
 (created "2026-11-15T21:40:00Z")
 (data (folder (path "../field/day1") (absolute "/mnt/field/day1")))
 (survey
  (file (kind sps)
   (path "../samples/land/land.s") (absolute "/data/samples/land/land.s")
   (size 776) (modified 1763200961 120000000) (quick "9a0c51f3e2d4b6a7"))
  (join (trailingDigits false) (multiComponent false) (coordinates fill)
   (traceMatch auto) (lineNames (line "CLT4960" 4960)))
  (units (survey usFeet) (file usFeet) (surveyFromHeaders false) (fileFromHeaders true))
  (notes "H20 Description of grid units: US survey feet")
  (imported "2026-11-15T21:42:10Z"))
 (crs (code "EPSG:2278") (name "NAD83 / Texas South Central (ftUS)") (unit usFeet)
  (epsg "v13.102") (wkt "PROJCRS[...]"))
  (surveycrs (of (path "../samples/land/land.s") (absolute "/data/samples/land/land.s")
   (size 776) (quick "9a0c51f3e2d4b6a7")
   (crs (code "EPSG:4267") (from user))))
 (processing (dc none) (band bandPass) (f1 4.0) (f2 8.0) (f3 60.0) (f4 80.0) (aux false))
 (displayPresets (preset "Section" (mode density) ...))
 (outputPatterns (pattern "Line" (separator "_") (part "srcLine" (pad 5))
  (part "text" (text "abc"))))
  (outputPattern "Line")
  (qcLimits
   (amplitude (clipRun 64) (clipTolerance 0.01) (spikeFactor 8.0)
    (spikeHalfWindowMs 8.0) (dcRatio 0.1) (outlierZ 6.0))
   (noise (area auto) (timeMs 200.0) (radius 0.02) (steps 0) (allLines false)
    (templateOnly false))
   (positionTolerance 0.0)))
 ```

  The document identifies survey entries by original paths and import identity. For a
  repeated original the coordinate system's `of` also records its position among entries
  with those paths (`occurrence`, counting from one). Older
  documents may also contain copy names, which are dropped the next time the document is
  saved. Reopening restores the survey held in the database. An older project's
  interrupted import is skipped and the next save drops its `importing` section.
  Files named only there no longer block exports.

  In `survey`, an SPS `file` can describe how to read its records.
  With no extra fields, the reader detects the revision, uses its standard columns and
  reads the record letter in column one. The project writes only choices that differ
  from those defaults. For example, `(readAs receivers) (headerLines 14)` treats the
  first 14 lines as a header and every data row below them as a receiver. The other
  forced kinds are `sources` and `relation`. A fixed revision is `(revision "1.0")` or
  `(revision "2.1")`.

  A `points` or `relations` tree gives every field of that record type exactly once.
  Each pair of numbers gives the first and last column, counting from one and including
  both ends. An empty field such as `(time)` means that the file omits it. For example,

  ```
  (points (line 2 17) (point 18 25) (index 26 26) (code 27 28)
   (staticCorrection 29 32) (pointDepth 33 36) (seismicDatum 37 40)
   (upholeTime 41 42) (waterDepth 43 45) (easting 46 54) (northing 55 65)
   (elevation 66 71) (dayOfYear 72 74) (time))
  ```

  If the choices in an entry are invalid, the project reports the problem once,
  keeps the entry and falls back to the specification for that file. SEG P1 files
  use their own reader and keep no SPS choices.

  Import survey and `join geometry` use the SPS choices held for each original
  when the request supplies no choices. The latest reading supplies each original's saved choices.
  With chosen columns or a forced kind, at least one record in the file must fit the layout.
  Choosing just a revision or a header-line count leaves the file-wide fit check off.
  Each incomplete record still counts as unread. If no line fits chosen columns or a
  forced kind, Messages names the file once, says which values the line needs and
  that its columns are set in Import survey. The entire import leaves the held
  survey as it was. With default columns, if every record in an X or O file is
  incomplete, Merge and Overwrite also refuse the import. Messages lists the
  required fields. If a record would qualify except for a text line or point
  name, Messages explains that only SPS 1.0 accepts those names.
  Opening the project restores the survey from its records database on a job ("Load the
  project's survey"). It first asks the database whether it holds a survey file: when it
  holds none, no job starts and nothing is said, and the map stays empty. Until it answers,
  survey requests receive the message that the project's survey is being checked.
  A project change and quit can proceed while the check runs.

  `crs` is the project's coordinate reference system: its code, a snapshot of its definition
  (`wkt`, on one line), and for people its `name`, `unit` and the EPSG dataset version (`epsg`)
  the code was looked up in. A system with no code is `(crs (wkt "...") (name "...") (custom
  true))`. The systems of the survey files are one node, `surveycrs`, beside it. An `of`
  for each original gives its recorded paths, its identity (`size`, `quick`, and `full`
  when known), and its `crs` with `from`, which is `header` (the file says it), `user`
  (chosen by the user) or `assumed` (taken to be the project's), and `said`, what the
  header said. The records database holds the imported headers and the source system used.
  Reopening a held survey reads those from the database, so the original can be missing.
  If no listed original matches an `of` entry's paths and identity, Messages reports the
  entry and it is left out.
  Both nodes are at the top of the document, so an older program keeps them and writes them
  back. A `crs` with neither code nor wkt, a value of the wrong kind, or a file's with no or
  an unknown `from` is reported and left out. A child this version does not know is kept and
  written back. A `crs` or `surveycrs` given twice, or an `of` for an original that has one, is
  said and skipped: the first counts. A WKT over 64 KiB is said and its `crs` left out, and a
  file's `crs` carries its WKT only when it has no code. The program does not save a project
  document the reader would refuse: larger than 4 MB, of more than 1,000,000 nodes or nested
  deeper than 32 levels. It says so instead and keeps the project marked as not saved.
   Station moves and trace rules do not count toward that: a project with an id keeps them in the records database,
   not the document. A
  document of 1,000,000 nodes takes 100 to 140 ms and 100 to 200 MB to read, which is the most a
  project, a layout or a settings file costs; the file memory's lists are bound by their
  own 64 MB limit, so the node limit is what binds there.
  Absent means none, and a document with none is written as before.

  The underlays under the map are one node, `underlays`, after `surveycrs`, the top underlay first:
  `(underlays (underlay (name "ortho") (file (path "maps/ortho.tif") (absolute
  "/data/job/maps/ortho.tif")) (size 123456789) (modified 1763200961 0) (quick
  "9a0c51f3e2d4b6a7") (shown true) (opacity 0.8) (agent true) (crs (code "EPSG:32614") (from user))))`. An
  underlay is linked, never copied: `path` is relative to the project folder where it can be
  (it may start with `../`), and `absolute` is where it was last found. A writable project keeps
  the list: every change (add, remove, order, shown, opacity, a chosen system or as the file
  says, and Find, which writes the new path) is written with the project as other project
  changes are. Opening a project loads them (the open job, off the UI thread; identity by size,
  time and quick hash). A file whose identity differs is shown as it is now, and the identity is updated.
  `(agent true)` is written only when an agent added it, so a later open still says so. What the
  user sees of underlays, and what an agent may change, is in the map window's guide
  ([Underlays](plot-window.md#underlays)). `size`, `modified` and `quick` are its
  identity when it was added, so a change is noticed. `opacity` runs from 0 to 1 (a value
  outside is held to it). `crs` is written only when the user chose the system; the file's own
  is read again at every open, and a `crs` that is not `from user` is said and left out. At
  most 8 underlays are kept: the rest, an underlay with no file, one that is the same as an
  earlier one (the same `path`, or the same `absolute`), a name over 256 bytes, a path over
  4096 bytes, a `crs` with no usable code or definition, and a value of the wrong kind are said
  and left out. A child this version does not know, of `underlays`, of an `underlay` or of its
  `crs`, is kept and written back. Absent means no underlays.

  `relations` counts the survey's X records and `receiverRelations` its O records, in a
  document an earlier build wrote (where `relations` alone counted both). This build writes
  no counts and shows none it read: each time the project opens, the records database counts
  its held survey again with its list of held files, and the Project window and the agent
  state show those counts.

- **Output names.** Beside the display presets, the document can say how a file written
  from the project is named: `(outputPatterns (pattern "Line" (separator "_") (part "srcLine"
  (pad 5)) (part "text" (text "abc"))))` and `(outputPattern "Line")`, the label in use. The
  separator is `_`, `-` or a dot; a dot is not written. A width is written only when it is not
  0, and text only for a text part. A part's kind is a fixed word (`stem`, `text`, `record`,
  `srcLine`, `srcPoint`, `srcIndex`, `rcvLine`, `rcvPoint`, `rcvIndex`, `time`, `systemSerial`,
  `controller`, `vibrator`, `fileNumber`, `sigLine`, `sigStation`, `shotId`, `sweepId`), not the
  program's own name for it, so a rename does not change a file. Absent, the project uses
  today's naming, and a document without the nodes reads with no problem. At most 32 patterns
  are kept, 16 parts each; a label is at most 64 characters and a text part at most 120 bytes.
  An unknown part word, a label given twice (without regard to case), or a pattern that cannot
  be used is said, naming the pattern when it has a label, and left out; the rest of the document
  still reads. A chosen label that names no pattern, or one that is too long, reads as none, and
  is said. An unknown child of a pattern, and of a part, is kept
  and written back. An extra child of a width, a text, a separator or the chosen label is not
  written back.
- **Text header templates.** Beside the name patterns, the document can keep named templates
  for the SEG-Y text header of a file written from the project: `(outputTexts (text "Survey"
  (encoding "ascii") (line "C 1 {stem}") (line "")))` and `(outputText "Survey")`, the name in
  use. A `(line "...")` is one card, cards 1 to 38 in order, a blank one an empty string
  (cards 39 and 40 are always written by the program and are not part of a template); a line is
  at most 80 characters of Latin-1 text. `(encoding "ebcdic")` is the default and is not
  written; the other is `"ascii"`. A word in braces is filled in from each file when it is
  written (`{stem}`, `{file}`, `{date}`, `{clock}`, `{record}`, `{srcLine}`, `{time}` and the
  other parts a name pattern has; `{record:5}` pads a number; `{{` and `}}` are braces). At most
  32 templates are kept. The one in use is the text header of each SEG-Y file Output writes,
  filled in for that file (a copy of a SEG-Y file keeps the source's character set); a file the
  template cannot be filled in for uses the viewSEG default text header, and the result says why.
  With no chosen template, Output uses the [viewSEG default text header](user/text-header.md).
  A document without the nodes reads with no problem. An encoding that is not one of the two, an unknown word in
  braces, more than 38 lines, a line past 80 characters, a character the character set cannot
  hold, a name given twice (without regard to case) or a template that cannot be used is said
  and left out; the rest of the document still reads. A chosen name that names no template
  reads as none, and is said. An unknown child of a template, and of `(outputTexts)`, is kept
  and written back.
- **Binary header sets.** Beside the text templates, the document can keep named sets of values
  for the SEG-Y binary file header (bytes 3201 to 3600) of a file written from the project:
  `(outputBinaries (binary "Survey" (field "jobId" "7") (field "sweepLength" "10000")))` and
  `(outputBinary "Survey")`, the name in use. A `(field "name" "value")` names one field of the
  binary header as the library does (`jobId`, `lineNumber`, `sweepFreqStart`, `ensembleFold`,
  `extSampleIntervalOrig`, ...) and gives a number: a whole number the field's width holds, or
  any number for the one float field. The fields that size the file or name its revision
  (samples per trace, format code, number of traces, ...) and the sample interval are the
  writer's own and cannot be set. At most 32 sets are kept. The one in use is written into the
  binary header of each SEG-Y file Output writes, and nothing else of the file changes; a Rev 2
  field is left out of a Rev 0 or Rev 1 file, and a 16-bit field whose extended Rev 2 twin is
  also set is left out of a Rev 2 file, each with a line in the result; a set the writer refuses
  for a file is not used for it, and the result says why. SEG-D files are not touched.
  Absent, no value is set, and a document without the nodes reads with no problem. An unknown
  field, a field given twice, a value that is not a number the field holds, a name given twice
  (without regard to case) or a set that cannot be used is said and left out; the rest of the
  document still reads. A chosen name that names no set reads as none, and is said. An unknown
  child of a set, and of `(outputBinaries)`, is kept and written back.
- **Versioned.** `version` is the document's format. A reader skips what it does not
  know and writes it back as it was, so a later version can add fields beside these. A
  document of a newer version than the program knows is not opened, and the
  program says why.
- **Relative paths, with the absolute one beside.** Every path is kept twice: relative to
  the project folder (`path`) and as it was when last found (`absolute`). It is looked for
  relative first, then absolute, then as a folder of the same name beside the project
  folder: a project copied together with its data finds them where they now are, and a
  project copied alone still finds data that did not move. The relative lookup reads either
  separator before trying the absolute path or the name beside the project. Where no
  relative path exists (another drive on Windows), only the absolute one is kept.
- **One identity on either system.** A data folder's row is the same row whether a path
  is written with `\` or `/` and whatever system wrote it ("C:\Survey\Day1" read on Linux
  is "C:/Survey/Day1": the drive letter stays text). The star in the file list, Remove,
  Locate..., the add refusal, New project and "inside the project" compare paths this way.
  On Windows, comparisons ignore ASCII case. The name in the title or Project window keeps its
  original case and uses the last part after either separator. Looking for a data folder
  preserves its stored spelling. Locate... takes the first row that answers to the folder
  it was asked for.
- **Re-pointing what is missing.** A data folder found at none of its places is shown as
  missing in the Project window, with **Locate...**. When one is located, other missing
  folders under its old parent are looked for under its new parent. Locate reads the old
  parent from the stored path using either separator, including paths on a network share.
  Locating a folder stored directly under the POSIX root, such as `/data`, moves only that row.
  A data file's edits are kept by its identity, so they follow the file when the folder
  is re-pointed.
- **Robust to a crash mid-write.** The document, the project's layout and the file
  documents are written by the disk thread (`core/diskio`) as the settings are: a second
  after a change and at the quit, to a temporary file that is flushed and then renamed
  over it. The records database publishes the held survey in a single transaction.
- **A document that cannot be read** is never moved aside or written over: the project is
  not opened, and the log says why.

### The held survey

The background job checks the format of the selected survey files before reading
any records. A file that fails the check stops a project import. A join for the
current session leaves that file out and reads the rest. A request that names a CSV
is refused before any file is read. The project then reads each original in order and
holds its path, identity and hash, headers, and the choices for reading and placing
its records. It saves the format (SPS or SEG P1); the label is derived from the name
and the records as the survey kind table above says, and reopen uses the actual stored
records for the map and match.

Every SPS import, direct match and map load skips an X or O record and counts it
as unread if it lacks a field record number, first or last channel number, source
line or point, receiver line, or first or last receiver point. Text line and point
names count for relations only in SPS 1.0. The same rule applies with standard,
chosen and saved columns.

SPS points and named SEG P1 shots retain their original station fields, coordinates and
order within the supplying file. SPS points also retain their codes.
X and O relations and SEG P1 shotpoint details are stored in packed parts, each with
a hash that is checked when read.

A single database transaction merges the points, replaces the relation parts,
publishes the new files and updates the derived receiver and template rows. File
provenance leaves the held set when its last record is replaced. The map and open
file matches use geometry rebuilt from the committed records. The import then
reports how many points were added, updated or kept, unread and repeated records,
and the files that left the survey. A read refusal leaves the previous held survey
in place. Jobs and Messages show the reason. If the survey is saved and the map
rebuild fails, Messages explains that the previous map stays visible until the
project is reopened; the project takes the import's options, units and list of files
then, so the reopen builds the map as imported.

Each file's stored coordinates are placed in the project's coordinate system when
its layer and match geometry are built. Placement uses the system chosen for that
original or the system in its held headers. A latitude and longitude file with no
datum needs a source system when a project system is set. With no project system,
its map positions are drawn in degrees. A held file that cannot be placed when the project
is reopened (a system set since, another computer) is refused alone: Messages names it once,
the restore job fails with that reason, and the other files' layers come back.

The survey placement API supports a measuring grid for geographic coordinate systems. The
first survey on the grid sets its centre from the extents of the placed positions. The grid is
a transverse Mercator in metres on the project's ellipsoid, with scale one at its meridian.
The caller keeps its definition and passes it back for each later survey. The coordinate report
counts positions more than 180 km east or west of the meridian in one warning per file.
A position at or beyond a pole, or past 360 degrees of longitude, is left off the map and
counted in a warning; it does not count for the centre. A file with no usable position sets no
grid. Until a grid exists the report keeps the geographic system's unit. On the grid it
reports metres.

The measuring grid takes degrees only, and no unit is converted to reach it. Degrees are what
a transform into the project's system gives, what a SEG P1 file's latitudes and longitudes are
once read (written as degrees, minutes and seconds or as grads), and an SPS file's own numbers
when its headers (H20) say degrees or name no unit. A grid placement refuses the rest before
it places anything: a project system whose angles are not degrees ("... cannot be placed in
..., which gives latitude and longitude in grad: the measuring grid takes degrees only."), and
a file read as it stands in a geographic system whose headers name another unit, such as
metres, arc seconds or grads ("...'s headers give its coordinates in "seconds of arc" (H20):
the measuring grid takes degrees only."). Placement without a grid reads no unit of angle but
degrees from a file's headers and scales nothing.

**When an original changes.** After open, a separate background job checks each
original against its latest import. The Project window offers **Update from the
original** for a changed file. Update merges its stations using its saved reading choices.
Stations omitted by the new version stay in the survey, and Messages counts them (only when some are omitted) once
the map shows the updated survey. An original can be moved or deleted and its held
records still supply the map and matches.

## What identifies a file

A project never goes by a file's name. Files are often output, found wrong, and output
again under the same name; what was done to the first output must not land on the
second.

- **A data file is known by its content.** Its size and a hash of its first and last
  64 KiB are read with its modification time when it opens (a few milliseconds). Its kills
  and reversals are kept under its content in the records database, so a file renamed or
  moved keeps them, and another file under the same name does not get them. The path is
  kept only as where the file was seen. Filters, display presets and the first-break
  model apply across the project.
- **Shown at once when the stamp proves it, else checked first.** When the size, the ends
  and the modification time are those of a file remembered, its edits are shown at once.
  When only the size and the ends are (a file copied or touched since), the file is hashed
  whole first: meanwhile the plot's title says "(edits being checked)", nothing remembered
  is shown and the edit controls (kill, reverse, undo, redo, clear, own filter, time shift,
  aux marks, import, Treat as) are off, with the reason on hover, so no edit is ever made on a
  base that is not yet known (a command that still arrives is refused with words). Then the edits come (the content is the one remembered), or none do (another
  content: Messages says so). A rewrite that keeps the size, both 64 KiB ends and sets the
  modification time back is the one case this does not see.
- **A file rewritten while open loses the earlier content's edits.** Opened again after
  another program wrote it, a file shows none of the edits made on its earlier content, and
  Messages says so; they stay remembered for that content.
- **An earlier output is said, kept and listed.** When a file has changed content or
  the saved edits cannot be confirmed as its own, the Project window lists the earlier
  output under the shown file and Messages warns once per output. The row, the warning
  and the agent's `earlierOutputs` give the pick mark count beside the edits. For unconfirmed
  edits, the Project row lists them separately ("2 killed. 2 pick marks kept."), and a
  confirmed row words its pick marks the same way. A fresh lookup on reopen refreshes the list
  and counts in the Project window and `earlierOutputs` (an ordinary reopen of a file unchanged since it
  was opened in this run does not look it up again, so its earlier outputs are looked up again on
  reopening a changed file or on the file's first open in a new run; importing or switching the
  records database refreshes the earlier outputs of the open files). Outputs removed from the records
  database drop from both lists. **Apply them to this file**
  copies only the edits in one step that Edit > Undo takes back. Its tooltip says that any
  pick marks stay with the old content. Apply requires the same number of traces in both files.
  When Apply is unavailable, its tooltip explains why. **Forget them** removes the
  earlier output's edits and any pick marks. Its tooltip gives the count when there are
  pick marks.
  Once applied, the earlier output is neither said nor listed again: its edits are the file's own.
- **Survey originals too.** An original is "changed" only when its content is: its
  size or the hash of its first and last 64 KiB differ, or, when those agree but its
  time moved, the hash of every byte differs from the hash held at import. A file touched
  or copied with identical content is still as imported.

## What a project holds

| | v1 | Later |
|---|---|---|
| Data folders (relative, re-pointable) | yes | a folder followed as files arrive |
| The survey: held points, relations, file provenance, options and units | yes | several surveys (preplot and as shot) |
| Original survey files checked for changes and offered for Update | yes | |
| Every file opened is matched to the project's survey, no window, no survey file read | yes | |
| Kills, reversals, "reverse all" (the store's home) | yes | |
| The plot's filters | yes | named filter presets |
| Display presets | yes | |
| First-break model | yes | |
| Fold bin sizes | yes | |
| Selected reference | yes | |
| Vibrator roles and polarity per file layout | yes | |
| Output name patterns | yes | |
| Text header templates | yes | |
| The project's coordinate system, and a survey file's system when the user chose it | yes | |
| Underlays (GeoTIFF pictures under the map: path, order, opacity, a chosen system) | yes | |
| Trace rules and station moves (the records database); sensors, the vibrator profile (the document) | yes | |
| The shot table, in the project's database, and the project's vendor header maps (`vendormaps/`) | yes | |
| Binary header sets | yes | |
| The windows' arrangement, and their job settings (the Files window's sort order, filter text, and controller and vibrator choices, the Records and Trace rules windows' sort orders, the Output window's write choices, the Slice dialog's choices, and a map layer's size scale and show tick) | yes | |
| Flags, notes (per project, per file, per trace) | | yes |
| First-break picks, QC and scan results, the folder scan's statistics | | yes |
| The positions of every data file, for a map of the whole project; stepping across folders | | yes |
| A data folder listed offers the project it belongs to; Save project as (a copy elsewhere) | | yes |
| Notes and filters of one file (beside its kills) | | yes |

**Every file opened in a project is matched to its survey.** The import is the one step
the user takes; after it, each seismic file opened is matched to the project's survey with
the project's options and units, as the Import survey window would do it, without the
window and without reading a survey file (`projectjobs.planWork`, then the import's own
join step). The log says "Matched ... to the project's survey". A file opened before the
survey is ready is matched once it is.

**Clear survey** (Project > Survey > Clear survey, the Import survey window, this window's Survey part) removes the
project's survey entries from the document and clears the held records from the database
on a background job. Survey originals and any legacy `survey/` folder stay on disk.
A project must be writable to keep a survey. Clear is available once the current survey
operation finishes. Closing the project after Clear waits for the table clear.

**Many files, one survey.** A project's data folders hold its seismic data. The map uses
the project's held survey for its survey layers.

### Trace rules

The Trace rules window lists the project's rules by receiver, component, edit and start time.
Click a column header to sort by it, or click it again to reverse the order.

viewSEG keeps the last 32 undo steps in memory across trace rules, station moves and plot
roles. A changed rule edit is one step, including an edit
made through the agent's `trace rule` command. The Trace rules window command treats
removing a selection or setting it on or off as one step. Each rule step keeps a short
description of what changed and who did it. Group descriptions give the number of rules
that changed. Undo rules and Redo rules move the newest rule step in their direction,
name that step, and leave station moves and plot roles
in place. Messages names it too, after the sentence that says where the step was put back.
Rule steps restore the rules in effect and the rules kept by the project as they
were at that step. Session-only rules stay session-only after undo or redo. The file's
trace-edit history is separate. Leaving, opening or making a project clears the history,
including when the same project is reopened. Dropping the agent level below change clears
every step, including the user's own rule, move and role steps. Closing the Trace rules
window or reopening a seismic file preserves it. Importing a replacement records database
clears the rule history and discards session-only rules. A failed open or a failed import
that leaves the rules unchanged preserves history. Rule edits and history traversal are
unavailable while the lists are being read at project open or while a database import is
running. A storage failure leaves the edit in effect and undoable, with the list marked as
unkept even when it is empty.

The toolkit-free table model in `view/ruleslist` keeps selections by canonical `RuleKey` and
returns the selected keys in display order. It keeps those keys through sorting and clears them
when the caller supplies a different rules revision with `syncRevision`.

### The project's coordinate system

The **Project** window has a **Coordinate system** section (it is also there with no project
open, for the run only). It opens and closes like **Sensors**, **Survey**, **Underlays**, **QC limits**
and **Job counts**, and is closed until its header is clicked. Choosing the system, what is
transformed into it and what is not: [Coordinate systems](user/coordinates.md). The grid folders
in detail:

Startup lists the settings grid path first among the program-wide paths, followed by
`grids` beside the executable and one directory above it. The open project's `grids`
takes precedence over them. The list includes paths that may not exist yet.
Each path appears once. When a folder serves more than one role, the first role
determines its place and label.
When the executable is at the root of a Windows network share, the program searches
the share's own `grids` folder and stops there.
On POSIX, a top-level program folder such as `/opt` also searches `/grids`.
The vendor-map loader also checks its search folders in the background, independently of
opening the startup project.
Survey imports, including those started through agent control, project reopen and underlay
placement search that same list for datum grids in their background jobs. A datum grid
added to one of those folders is available to the next transform.
Each time the chooser opens, it shows **counting...** while a background job checks
which folders exist and counts their grid files. A missing folder shows zero files.
Each row shows its count when available.
Each program folder is shown by its full path so you can see where its count comes from.
**Open project grids folder** creates the folder if needed in a background job, opens it
in the file manager and refreshes the counts. The folder opens even if you close the chooser while
it is being created, as long as you stay in the same project. The chooser shows the
system's reason when a folder cannot be read completely or created. A permission
error while resolving a link appears on the folder's row. If creation is refused
after the chooser closes, the reason appears in **Messages** for the current project.
If a job stops, the chooser shows why and leaves out counts that have yet to arrive.
The chooser lists the missing grids reported by the project's kept survey files. Importing,
updating from the originals or reopening the project refreshes the list. The project publishes
the new list after the survey import succeeds. If the import fails, the list still describes the
previously kept survey. An import that keeps an omitted file also keeps its grid report.
Re-importing with a seismic file open uses that join's reports for the
files the project keeps, including when the join can use a grid you just installed. A later
map-only import of the same loaded files uses the newest report for each file. Each grid appears
once, with its download address when available.
**Datum grids...** opens this part of the chooser while the project's coordinate system
is locked. Clearing the survey clears its grid list. The chooser stays on the grid view
until you close it.

While the project has a survey imported, the system is locked. **Change...** and **Clear** say
"The project's coordinate system cannot be changed while the project has a survey: remove the
survey files to change it." A seismic file whose
headers state systems and none of them is the project's is warned about once in Messages, and its
coordinates are used as they are. The commands an agent gives for the same are under
[Agent control](#agent-control).

### The project's QC limits

The **Project** window has a collapsed **QC limits** section (only with a project open). It
shows the amplitude limits (clip run, clip tolerance,
spike factor, spike half-window, DC ratio, outlier z-score), the noisy-trace area (automatic,
a fixed time, a radius or a number of stations, with its two checkboxes), the header
position tolerance and **Minimum SNR (dB)**.
Typing a number and pressing Enter keeps it in the project. The amplitude and position groups
each show their source. An amplitude edit keeps the whole amplitude group. For the noisy-trace
area, the project keeps each field you edit, and the other fields continue to follow the
program's settings. Project, Settings and the map's noise tooltip name the noise fields the
project keeps. Counts and reports made with the project open use the effective values.
A value outside its range is refused, and the section says why under
the boxes. **Minimum SNR (dB)** starts blank and accepts any finite dB value, including zero
or a negative value. **Clear** removes it from the project.
**Use the program's**, beside a group this project keeps, gives that group back: its fields
leave the project, as if they had never been set, and every count and report made from now
on uses the program's value, including a later change of it. A group that is already the
program's shows no such button.

When a limit in effect changes while Trace quality is open, the File tab rescans the file shown.
The Folder tab clears its result. Press **Run** to scan the folder again. Previously exported
reports keep their original results. The section says "Changing a limit leaves stored job
counts and earlier reports as they were."

The Map's **Low SNR** filter marks and counts traces in the record shown whose measured
SNR is below the project's minimum. Traces without a measurement keep their reason in the
first-break readout. If no trace was measured, the filter says **not checked** and its
tooltip explains why. Clearing the minimum leaves an enabled filter visible so you can
untick it. Changing the minimum updates the Map filter.

[Trace quality](user/QUICKSTART.md#trace-quality) uses the minimum in effect when the scan
starts. While the current minimum differs, a matching folder report displays
"Minimum SNR changed. Run again." and hides its rows and totals. Setting the minimum
back shows the same report when the other scan inputs match. Both CSVs state the minimum
the scan used and the counts of traces tested and below it. Changing or clearing the minimum
leaves stored job counts alone.

### Records database upgrade

The job tables now keep SNR totals and the sum of absolute dB. A schema 5 database
that lacks any of these columns is incompatible. On the first writable open,
viewSEG sets the entire old database aside beside the working file and starts empty.
Messages gives the old file's location. Nothing carries over, including the survey,
shot log, job counts and fold, edits and kills, Treat as choices, station moves, trace rules
and first-break picks.
Reimport the survey and shot log, then recount the files. The user's own records
database (no project open) holds no project data, so its message names only
edits and kills, Treat as choices and first-break picks. The upgrade checks the
whole schema and preserves the set-aside database's tables and data. A read-only open
leaves the incompatible database untouched and unavailable. Import leaves an incompatible backup
untouched.

### The project's job counts

Each counted shot and receiver keeps the signed sum of measured SNR values in dB,
the number of measured units and the error of each figure, overall and by component.
A node contributes once to the overall figures only. A count of zero means no unit
was measured. A measured zero dB contributes one to the count.
The Trace quality Database tab, its CSV and the agent's job counts show each row's
SNR sum, measured units and mean SNR (dB). The CSV and the agent's job counts include
the sum and count errors. The tab calculates the mean error from those five figures
as `(sum error + |mean| × count error) / count`. Each row keeps its stored sum, count
and errors. The tab shows a nonzero sum error beside the sum, even when the mean
says “not measured”. With no positive SNR count, the CSV leaves the mean blank
and the agent's page uses null.
Summaries and source station groups pool SNR sums and counts only from rows
with a positive SNR count, using valid shots on the source side. Source station
groups pool errors from those same rows. The pooled mean is the summed dB
divided by the summed count.
A switch, status change or template edit that leaves attribution uncertain charges
the SNR sum's error from the sum of absolute dB per opportunity. Opposite signs
both contribute to the charge. If voiding a shot, replacing a file or removing one
takes more absolute dB than a row holds, the absolute sum stops at zero. The
shortfall adds to the SNR sum's error. The SNR sum itself stays signed.
A one-call shot's SNR follows its RMS when you void or restore it. Adding or
replacing a void shot's file updates the shot row and leaves its receivers alone.
Clearing the shot table drops the receivers' totals and errors so a new add starts fresh.

The **Project** window's collapsed **Job counts** section (only with a project open) says
whether counts are stored and of which gathers, and has the receiver and source switches of
the adds to come (for the session only). Before the first add no kind is set: a side not
chosen is shown as left to that add's files (**by the files**), which set the kind and that
side's default. A change of kind that took effect gives the switches back to the new
gathers' defaults; one cancelled or failed keeps both. A change of the gather kind and **Clear job counts...**
(also in the Project menu and under the toolbar's project button) are asked first, naming the
project; each is one transaction (`ckClearJobCounts`).

## What stays per user

A main window that is fullscreen at Project > Open, New or Close opens fullscreen again on
the same screen (the primary screen when that one is gone). A fullscreen start keeps the
saved windowed size and place until you leave fullscreen. If the desktop does not grant
fullscreen, the window is ordinary after it has been shown for two seconds without a break,
and its place is saved again. A quit before that, while fullscreen was not granted, keeps
the saved place.
After a quit, the program starts as an ordinary window at the saved size and place.

The settings stay the user's, whichever project is open: the theme, whether the windows
draw less often when idle, the main window's
place, the plot's display, header and sort defaults,
scales and calibrations, the status bar, the sort presets, the Headers and spectrum
windows' toggles, the map's own options, the tray, the import's options as set last. So do
the recent files and folders, the named layouts, and the program's own store. The windows'
arrangement is not among them: it is the open project's alone (below), with no copy per user;
with no project open it is not saved, and a `layout.nif` an older version left in the settings
folder is neither read, written nor deleted. New in the
settings: `recentProjects` (newest first), `lastProject` (the project open at the quit)
and `reopenProject` (on: the program starts with that project). A settings file from
before has none of these and takes their defaults, without a message.

Display presets, plot filters and the first-break model are kept in `project.nif`.
A project without these entries starts with no presets, filters off and a model
fitted to each record. Changing the model in the Seismic window saves it.
An agent's model lasts only for the session.
A plot filter edit saves only the changed group. Raw affects the current layer.
The spectrum's Aux button and agent filter commands last for the session.

**Older settings files.** In site and user `settings.nif` files, viewSEG silently skips
display presets, plot filters, the Seismic and Aux first-break models, the selected
reference (`referenceId`) and vibrator roles (`vibRoles`).
It drops those entries the next time it saves the file. Nothing is copied into a
project. Import settings, Export settings, Reset and the backup made by Reset
leave these choices with the project.

The project keeps its open FFT and analysis windows in `layout.nif`, and the Compare
window while it is open. They return with their display choices and their
[saved arrangement adjusted for the current UI scale](windows.md); Compare's slots are
empty. Each Vibrator window keeps its force and drive values, who owns them, and where the
force was set. The layout is saved about a second after changes settle and at quit. If a file
closes while a frozen window is waiting for new results, the layout keeps the traces and
settings of the picture still on show. Starting with `--reset-windows` discards the saved plot
windows, including their frozen picks and filters. Messages gives the number discarded.
Named layouts and exported layouts carry the window arrangement. The project alone keeps
which plot windows are open. See [New plot](plot-window.md#new-plot) and
[FFT windows](plot-window.md#spectra).

The windows' arrangement and job settings (the Files window's sort order, filter text, and controller and
vibrator choices, the Records and Trace rules windows' sort orders, the Output window's write choices, the Slice dialog's choices, a map layer's size scale and show tick, and the one size of the filters' marks) are saved in the project's `layout.nif`. The Output window's choices are the project's alone: its format (SEG-Y or SEG-D), the name filter of its file list and the ticks (reversals, killed traces, own filters, shifts, correlated records, sort, own positions, keep folders) come back when the project is opened again and another project shows its own; with no project open they last the session and are not written. The Processing tick is never kept: it is off at the start of every session. The Slice dialog's choices are the project's alone in the same way: the start relative to the shot in milliseconds, the alignment, the format (SEG-D or SEG-Y), the trace order, whether the project's text header template and binary header set are used, and the file name when the user typed one come back when the project is opened again and another project shows its own; with no project open they last the session and are not written. The record length (in the settings), the correlated tick, the folders, the shot log and every result are not part of it. The source, the destination, the files ticked and the revisions are not part of it (the revisions are in the settings). A map layer's size scale and show tick are the project's alone in the same way, named by the file as the project holds it (a survey file's project-relative path; the shot table's layer is named `shot table`, so its size and tick come back with the project like any other), its role and its kind (the one size of the filters' marks is kept the same way, with the kind `marks` and no file): they come back when the project is opened again and another project shows its own; with no project open they last the session and are not written. A window setting for the map is taken onto the loaded layers and onto what the session remembers of a layer that is not loaded, so what is drawn agrees with the book, and a layer returned to untouched is drawn at scale 1 and shown, also when it is loaded again. A file the project does not hold is not written, and a size or tick set on it lasts the session, as does the highlight's tick. An entry whose layer is not loaded is kept. The group ticks, the pan and zoom, the filters, the ruler and the underlay rows are not part of it. Closing the project opens the default project: its presets, filters, first-break model, windows and window settings come back (default docking when that project has no layout).

## Opening, making and closing a project

**Project > New project...** opens its window: a name, the place the project's folder is made
in (`~/viewSEG projects`, on Windows `Documents\viewSEG projects`, by default; Choose...),
the data folders (the folder Files lists, by default; Add a data folder...), and *Take my
display presets*. With the box ticked, the new project keeps the presets in effect
when it is created, including temporary changes. With the box clear, the new project
starts without display presets. New always copies the plot filters in effect, including
temporary filter edits. New always starts with a fitted first-break model.
Raw starts off on a fresh layer. Creation runs as a job. When a project is already open,
viewSEG starts again in the new project as for Open project below. The new project starts
with no files open or survey loaded. With no project open, the new project opens in place.
A data folder selected twice is kept once, with its first spelling. After clicking
**Make the project**, the fields and that button are disabled until the job answers. The window closes on success. If
creation is refused, the reason appears in the window and in Messages. The draft stays
ready to edit and try again. The title-bar X, Esc and Cancel close the window while
creation continues. If it is then refused, Messages keeps the reason.
The window's labels and tooltips come from the same table as the agent's
`projectOptions` rows `project.new.name`, `.place`, `.remove`, `.adddata`, `.presets`,
`.make` and `.cancel`. The rows are always listed with empty values. Remove and Cancel
apply to the user's draft in the window. The other rows give the full `new project` command.
New writes the current docking, floating windows, sizes and visibility to the new project's
`layout.nif` when an arrangement is available. The new project starts with an empty window
book. Automatic creation of the default project starts with unfiltered plots and skips
the layout file.
New checks the folder first (it must be empty apart from the lock and file manager files,
and hold no project), then takes the destination lock, checks again, and writes the project files.
If creation fails, viewSEG removes the files and empty folders it just made. A folder that
was already there and its contents are preserved.
It holds the lock through cleanup. On Windows the exclusive handle prevents safe removal of
the lock file during cleanup, so the file stays and can be reused on retry. The error names
any new files or folders that viewSEG could not remove.

**Changing an open project starts viewSEG again.** **Project > Open project...** (a folder
dialog), **Project > Recent projects**, a drop of a project folder, **Project > New project**
and **Project > Close project** do what quitting does: survey work finishes, other running jobs are asked to stop, and
the settings, window layout, project and edits are written within the quit's usual time
limits for those writes. Then the window closes, and viewSEG starts again in the project chosen (Close:
in the default project) and opens its window there. Nothing of the project left stays
behind: the program is a new one. What the program was started with for that run goes on:
agent control, when it is on at the change, is on again at the same socket and level
(docs/agent-control.md); the files named on the command line and `--reset-windows` do not.
Opening the project open already, and Close in the default project, change nothing.
While work the user ordered that writes is running or waiting, each of these changes, and
every quit the user asks for, first asks once, naming the work: stop it and go on, or stay
(a quit from outside, such as a SIGTERM at a logout, does not ask: it stops the work and
saves). Staying changes
nothing; for New, no folder is made. A job says that it is such work (`JobSpec.userWrite`,
read by `core/app/lifecycle`, passed on by `core/app/leaveask`); the program's own
reading and scanning does not. An agent's
`open project`, `new project` and `close project` are not asked about: they are refused,
naming the work, until it has ended or been stopped; `new project` is refused before the
user is asked to approve it. The agent's Close project row gives the command's refusal
reason while that work is running or waiting. The window's Close button still asks.
A quit wins over a change: if you close the window or quit just as viewSEG is ready to
start again (for New, as the project is finished), it quits and stays closed. A project
already made stays on disk.
Open, Recent projects, a dropped project folder or `project.nif`, and an agent's Open
check the destination on a background job before asking for a restart. The current
project stays open while viewSEG checks the document, version and folder writability.
The check briefly takes and releases the destination lock, creating the lock file if
needed. Dropping a single `project.nif` checks its project even if the document's file
details cannot be read. If the check fails, the status line, Messages and Jobs give the reason,
and you stay in the current project. A refused project drop leaves the Files listing
in place. If a newer Files listing starts before the drop is classified, the new
listing takes precedence and the drop is ignored. A dropped survey file still opens in
Import survey. If an agent's Open request times out or you turn off agent control while it
is checking, viewSEG cancels the check, keeps the current project open and allows another
Open. After a successful check, the new copy checks the destination again and takes its lock.
If the new copy cannot start, the message box and the session log name the program and show
the first line of the system's reason. Start viewSEG again after resolving the error.

Opening a project reads its document, takes its lock, checks its data folders and survey
originals, lists the folder remembered under a found data folder using either separator, or
the first available data folder, restores the survey from its records database, and
loads the saved window arrangement. Disk reads run on jobs. Changes are saved as they happen.

**The default project.** The folder `default` lives in the settings folder (beside the program
in a portable copy, else the user's own: on Linux `~/.config/viewSEG/default`, on Windows
`%APPDATA%\viewSEG\default`). It has its own `project.nif`, records database and lock.

| Startup request, in order | Project viewSEG opens |
|---|---|
| `--project=<folder>`, including a restart's destination | The named project. `--project` by itself selects the default. |
| A project folder or its `project.nif` among the arguments or dropped paths | That project directly. |
| Reopen last project enabled, with a saved project | The last project. |
| Otherwise | The default project. |

viewSEG creates the default if it is missing, including when it is named explicitly. The same
cleanup and reporting apply if creating the default fails. If the first project cannot open,
viewSEG opens the default and keeps the reason above the status readouts. Jobs shows the
startup Open as failed with that reason. The status tooltip and Messages give the full project
path. The x at the
end of that line closes it until a project is refused again; Messages keeps the reason.
An unreadable
`project.nif` or a permission error reaching a folder passed at startup triggers that
fallback even when Reopen last project is enabled. The project folder itself must allow new
files even when its lock file is writable. If the default also fails, a message box wraps the
reasons for both failed attempts to fit the display. The startup failure log keeps the full paths.
viewSEG quits before showing the main window.

Files supplied on the command line or dropped at startup wait for the project that opens.
So does what is asked, in the window or by an agent, while that project is being opened: a
seismic, survey or shot log file to open or list, and every underlay action (an underlay
added then is kept in that project).
Startup arguments and startup drops open once the database question, if asked, is answered
and the database check and any survey restore attempt finish. Survey files supplied at
startup load onto the map. A drop on the window while the project is opening goes to
Import survey after the opening attempt finishes.
The default project never joins Recent projects and reopening the last project skips it.
**Close project** in the default project changes nothing and says in Messages that it stays open.

**The window says which project is open:** the title (`viewSEG - Land 2026`), the right end
of the toolbar (the project's icon and its name, or "No project"; a long name is shortened
in the middle; a click opens the Project menu's items; the tooltip is the folder and, in one
line, how many survey files and data folders the project holds) and the **Project window**
(Project > Project settings...): its name and
place, its data folders (a row each: its buttons first, Remove, then List for a folder found
or Locate... for a missing one, then its path and whether it was found, so that a long path
runs on to the right and never pushes a button out of the window; Remove takes the folder
off the project's list at once, nothing on disk is
touched, and Add a data folder... or the star puts it back; the folder is found by where it
is, or by the path the project stores for it exactly as written, so a folder named by another
system or by hand can be removed as well), Add a data folder... (the star in the Files window adds the folder listed the same way, and
a click on the filled star removes it; either removal forgets the folder listed last when it
was under the one removed, and keeps it under a later data folder; `AppState.addFolderRefusal` says why an add would be
refused), the survey (what the records database holds, as "R 26 stations, S 5 stations, X 3 records,
O 24 records": stations placed on the map or not; on the map, loading, being imported;
each file as imported, changed, or its original not found; how long it took to make from
the project), Update from the original when an original changed, and Close project.
The survey buttons give the command's reason when survey work already runs. When the
changed originals name two relation files, only Update from the original dims, with the
sentence that names them; Clear survey stays. Update from the original and Import again
also wait for a job-count commit and need the project's records database.
In **Sensors**, picking a different unit before typing a sensitivity shows the unit with
`(draft)` in the combo until the sensitivity is kept.
Each row has boxes for the sensitivity and, for a geophone (a velocity unit), its
**Natural frequency (Hz)** (above 0, at most 1000) and **Damping** (a fraction of critical as
wired, above 0, at most 2: 70 % is 0.70). Each is optional: an empty box takes its figure
away, one of natural frequency and damping without the other is kept and said to be
incomplete, and a row with none of the three goes. The last row, **Traces that name no
component**, is for traces such as a SEG-Y's with trace identification code 1. The readout in
physical units uses the sensitivity alone; the natural frequency and damping are used when the
plot restores the low frequencies a geophone lost ([plot-window.md](plot-window.md), Filters).

## Two programs, one project

The first program to open a project holds its lock (`.lock`, through `fs.lockFile`, for as
long as it has the project open; the system lets it go when the program ends however it
ends) and writes `owner.nif` beside it (the computer, the user, the process, since when).
A second program that opens the project finds the lock taken and does not open it: the log
and the status line name who has it open, and say that it was not opened. Nothing of that
project is held. Two programs never write the project at once, so the project needs no merging.
The system lets the lock go when the program ends, a crash included, so a crash leaves no lock
to override. On a shared folder the server keeps the lock of a computer that crashed or lost
the connection until its own time-out (seconds to minutes), then lets it go. Only a program
that hangs but still runs keeps the lock, and the sentence names its computer and process
(from `owner.nif`). There is no Open anyway.

## Threads and files

Reading the document, taking the lock, reading the project's layout and looking at the
data folders are a job on the interactive lane (`openProjectWork`, a few stats and one
small read). The survey originals are never looked at on the open path: once the project
is open they are looked at in a job of their own on a lane of its own (`originalsWork`,
with progress and a cancel), so an original on a share that does not answer, or one
touched and large, holds up nothing: not the open, and not the hash of any data file
("edits being checked"). An original found changed by a read of every byte is not read
again until its time moves: the time it was found changed at is kept in `project.nif`. When the time moves but the full hash matches the hash held at import,
the new time is recorded in `project.nif`. Import and restore run on the background
lane. They share the project's records database queue. The disk thread writes the project
document and its layout, and appends this run's messages to its file in Logs/. A project on a drive that does not answer
holds only its own jobs.

The modules: `core/project` (the types and rules: parts, paths, re-pointing),
`core/projectnif` (the document and owner note), `core/projectjobs/surveyimport` and
`core/projectjobs/surveyrestore` (the held survey),
`core/projectjobs` (the jobs above), `ui/imgui/projectwindow` (the Project and New
project windows). `core/state` holds the project open (`AppState.project`), its commands,
and the hooks: the store's home, the layout's file, the home of presets, filters and the first-break model, and
each opened file queued to be matched (`followProject`).

## Agent control

- **`state` part `project`:** `open`; the project's path and name, its data folders (each `found`, `missing`, `looking` or `notAnswering`, and where it was
  found), its survey (held files with their originals' state: `asCopied`, `changed`,
  `notFound`; the state: `none`, `loading`, `loaded`, `keeping`, `failed`; the options and
  units; sources, receivers, relations (X records) and receiverRelations (O records), as the
  records database holds them, stations placed on the map or not; `restoreMs`, `updateOffered`, and `missingGrids` with each grid's `name` and download `url`),
  the number of display presets it stores. The panels report the filters and first-break
  model in effect.
- **Commands:** `new project` (`projectPath`: the folder to make; `projectName`,
  `dataFolders`, `useSurvey` (accepted for compatibility; the survey starts empty after the
  restart with either value), `bringMemory` (accepted, and brings nothing, true or false: a
  project's records start empty; records made with the project open in an earlier version are
  in the program's own database and are not shown in the project, they are shown with no
  project open; edits made with no project are not brought into a new project),
  `takePresets`), `open project` (`projectPath`:
  the folder or its project.nif), `close project`. `wait` covers the project's jobs.
- **The project's coordinate system** (`project crs`, a code such as `EPSG:2278`, or "" to take
  it away) is looked up by the library on a job and written into the project's document. It
  is a projected system or a two-dimensional latitude/longitude one, of the Earth: a vertical,
  geocentric, compound, three-dimensional or engineering system, or one of an authority other
  than EPSG, ESRI and OGC, is refused with words. With no project open the choice is for
  this run only and is dropped when a project opens. Only the
  latest ask is taken in: an answer that comes after a clear, or after the project closed, is
  dropped. Setting the system the project has already changes nothing. While the project has a
  survey imported its system is locked, set or taken away alike, and the Project window shows
  the buttons dimmed: "The project's coordinate system cannot be changed while the project has
  a survey: remove the survey files to change it." Clear the survey to change it; an
  underlay is placed again when the system changes with no survey imported.
  A seismic file whose headers state a coordinate system (a code), none of which is the
  project's, is warned about once per file and run in Messages: its coordinates are used as
  they are, not transformed.
- **What an agent's commands keep:** as for everything else, an agent's changes are for
  the session unless the level admits a keep. It may open and close
  projects. At keep and write its trace edits are remembered with the file, as the user's are;
  at change they are not. At keep, survey imports can also be stored in the project. `project folder` and `project crs` are offered at keep and change only
  the project document, and its shot table may be cleared, imported into
  or edited at keep. `update survey` merges changed originals and `import survey again`
  merges missing originals when the survey or listed SEG P1 files are absent. Both require keep.

## Decisions

Each choice the draft left open, with the user's answer (2026-11-15).

1. **The project is its folder**, and its document is `project.nif` inside it (the user:
   "is .nif not the way to go on this? .viewseg will work if not."). A unique extension
   is needed only for a file association, later.
2. **A project is one folder** holding everything. Confirmed.
3. **New projects go under `~/viewSEG projects/`** by default. Confirmed.
4. **A project is never put inside one of its data folders.** Confirmed.
5. **Opening or closing a project closes its files and unloads its survey.** **New project**
   starts with no open files or loaded survey.
6. **Startup follows the project order** under
   [Opening, making and closing a project](#opening-making-and-closing-a-project).
7. **Every file opened in a project is matched to its survey**, without the window.
   Confirmed.
8. **A survey original that changed is said and offered (Update from the original),
   never taken unasked.** Its held records remain available if the original is gone.
9. **The survey records live in the project's database.**
10. **One survey per project** in v1. Confirmed.
11. **Edits on a file outside the project's data folders go into the project too.**
    Confirmed.
12. **The project has its own display presets.** Confirmed.
13. **A second program does not open a project it cannot write.** Confirmed.
14. **An agent's survey imports and trace edits are not written into a project.**
    Confirmed.
15. **v1 holds** the defaults of the draft and, added by the user, **the plot's filters
    and the windows' arrangement**, and the windows' job settings (so far the Files
    window's sort order, filter text, and controller and vibrator choices, the Records and Trace rules windows' sort orders, the Output window's write choices, the Slice dialog's choices, and a map layer's size scale and show tick): a project
    restores its own windows and those settings; closing the project opens the default project, whose layout returns (default docking when that project has none).
16. **A file is known by its content, never its name** (the user: "It is common for
    files to be output then an issue discovered and re-output. we wouldnt want to save
    anything for files like that. the discriminator for a file needs to be more than just
    its name."): [What identifies a file](#what-identifies-a-file).
