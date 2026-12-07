# viewSEG

**See what the crew recorded, and know whether it is good.**

viewSEG is a fast desktop viewer and quality-control tool for seismic field data. It opens
SEG-Y, SEG-D and SEG-2 files as they come off the recorder, puts them on the survey map,
and answers the questions a field QC asks every day: is every trace there, is it clean, is
it where the survey says it is, and did the vibrator do what it should have done?

![A shot record with the survey on the map](docs/images/hero.png)

## Why use it

- **It is built for the field, not the processing centre.** One small program, no
  licence server, no database server, no installer. Unzip it on a laptop and open a file.
- **It is fast.** Records open as you step through them, including from a folder that is
  still being written or a slow network drive. Large files are read in the background and
  the window never waits for them. Each file or folder picker gets its own check of the
  starting folder and waits up to one second.
- **It checks, and says why.** Every verdict comes with its reason in plain words and the
  limits it was judged against. Nothing is corrected silently: a reversed polarity or a
  moved station is reported as a finding, never hidden.
- **Your data stays yours.** Source files are opened read-only and are never changed.
  Nothing leaves your computer.
- **Free and open.** MIT licence, Linux and Windows.

## What it does

**Look at records.** Wiggle and density plots, gain, band-pass and notch filters,
sorting on any header, auxiliary traces in their own window, trace and binary headers
decoded with the vendor's own field names, and two traces compared sample by sample.
The Seismic plot labels auxiliary traces marked for correlation in the file or project.
The labels follow the raw record's auxiliary positions in the correlated view and
show where each mark was set on hover.

**Put them on the map.** Load the survey (SPS or SEG P1) and the plot and the map are
linked: click a trace to see its station, click a station to see its traces. The map
shows planned and recorded fold, missing shots and receivers, stations that have moved, and
first breaks that disagree with their neighbours. Aerial pictures and scanned maps (GeoTIFF
files) can go under the survey as underlays, up to eight, and the map places surveys and
underlays in the coordinate system you choose. See [the map](docs/plot-window.md#underlays).

![The Trace quality report beside the map, with the recorded fold](docs/images/mapqc.png)

**Judge a whole folder.** Missing traces, trace quality (dead, clipped, spiky, noisy, weak)
and vibrator performance are measured over every file in a folder, with a table you can
sort, a summary you can read at a glance, and a CSV for the daily report.
The Project window keeps individual noisy-trace area overrides. Unedited fields follow
the program's settings.

Background work appears in the Jobs window. The Waiting bin cancels a queued project open or
grid count and takes it off the list. **Clear the list** removes finished entries.
In agent control, `remove job` follows the same limit for queued work. Use `queuedOnly` to keep
the row if the job has already finished.

**Vibrator QC.** Phase, force, frequency and distortion for every sweep, judged against
the sweep the project planned and not only against the reference the vibrator recorded. A
vibrator that sweeps the wrong band, stops early or runs with reversed polarity fails, and
the verdict says which. A measured delay is said only between the same sweep. A start
later or earlier than Delay ≤ (default 0, which accepts none) fails, and the verdict
leads with it. Each plot has a clickable legend in one row across the top. The
fitted axes leave room above the curves and use the remaining height to draw them.
The plots share a sweep-time axis and fit beneath the limits table at the default
window size. A pending profile-change message belongs to the project where the
edits were made and is dropped when that project is closed or another is opened.

![Vibrator QC of one sweep](docs/images/vibrator.png)

**Keep a job in a project.** A project is one folder that holds the survey, imported once,
and the job's filters, display presets, window arrangement and window settings (sort orders,
filters, output and slice choices), so the whole job can be copied or handed over. It also
keeps the underlays, any noise fields you override in the project's QC limits, and the project's
coordinate system. That system is locked while a survey
is imported, and a seismic file whose headers state systems and none of them is the project's is warned
about once.
The Project window opens taller on first use to show more sections through **QC limits**.
On smaller displays, scroll down to reach the remaining sections.
Startup records the coordinate grid search paths. The coordinate-system chooser checks
those paths, counts grid files and creates the project grids folder in background jobs.
The vendor-map loader also checks its search folders in the background, independently of
opening the startup project.
Survey import, project reopen and underlay placement use the same paths to find datum grids.
The program's grid search stops at the root of a Windows network share.
On POSIX, a top-level program folder such as `/opt` also searches `/grids`.
Each row shows its count when available, and program rows show their full paths.
When paths coincide, the chooser lists the folder once in the first position and uses
the first label.
The chooser shows why a folder could not be read completely or created, including
permission errors while resolving links. It also shows why a job stopped.
When the project's kept survey files need datum grids, the Project window's **Datum grids...**
button shows each missing grid once with its download address when available. Re-importing
with a seismic file open refreshes the list after you install a grid. A later map-only
import of the same loaded files uses their refreshed reports. The project publishes the
new list once the survey copy succeeds. The grid view stays open until you click **Close**,
even if the survey is cleared.
If the chooser has closed, the file manager still opens the requested grid folder,
or **Messages** gives the refusal reason, provided the same project is still open.
With a seismic file open, the **Import survey** report lists every station
flagged during coordinate transformation, with its coordinates as read from the survey file,
including the original angular units of SEG P1. A map-only import uses a short coordinate summary.
Short summaries identify stations by line and point, including numeric SPS stations.
At look level, one `state` call with `flaggedStations` returns up to 2,000 of the report's station
rows, even after another seismic file is automatically matched to the project survey. Each row
gives the imported file path, and the reply counts any rows omitted.
The records of each file (kills, reversals) live in a database file on your computer, and
**Project > Database** writes a backup copy into the project folder or brings it back on
another machine. Import survey and Update survey write planned receiver and source
positions independently from the R and S records they accept. An SPS import keeps previously
accepted kinds it does not supply, even when they share a file with a replaced kind.
Reopening restores the map and preserves the database rows. A new database starts with empty
project tables.
A header-only R or S file clears its planned positions. SEG P1 leaves the planned positions in place.
A header-only receiver CSV clears the receiver results.
A receiver's project template counts the distinct source points called by all its O ranges
across receiver indices. Replacing O records sets the count to zero for any receiver they omit.
A new survey without O records clears the old template source counts.
Shot templates match X records by source station, including when sources share a record number.
Trace Quality and the record's template-only noise check use the winning X channel assignments.
SPS and CSV imports keep copies of omitted SPS kinds and CSV roles, including when one SPS file
supplies several kinds. Importing, updating, clearing or opening survey files takes one operation
at a time. One Open can name several survey files. Close project, quitting and switching projects
wait for the operation to finish.
Jobs shows the reason when survey Import, Update, restore, project Open, or database Backup
or Import fails. The row shows the first line, and hovering over the job title shows the
full reason. Messages shows the project's error once. A restore with a placement error
keeps the survey layers that could be placed.
Clear survey empties the receiver results and preplot tables and keeps the shot-log rows. If an
import is running, ask for Clear survey again after it finishes.
Opening a project clears leftover survey copy backups and temporary files from interrupted
writes. Messages reports any removal that fails.
A project is optional. See [projects](docs/project.md).

Start viewSEG with a project folder or its `project.nif` to work directly
in that project. Any data files supplied with it open there too. To switch projects from
a folder listed in Files, open the project explicitly. Open checks the destination in the
background before restarting, including when you drop a `project.nif` whose file details
cannot be read. Starting a new Files listing cancels any pending drop
classification. If the check fails, the current project stays open and the status line
gives the reason. If an agent's Open request times out or you turn off agent control while
it is checking, viewSEG cancels the check, keeps the current project open and allows
another Open. If viewSEG cannot open the requested project at startup or cannot inspect a
folder passed on the command line due to permissions, it opens the default project. The
status line and the failed startup Open in Jobs give the reason. Hover over the status
line's message for the full path, or click the x at its end to close it.
If the default also fails, viewSEG shows both
reasons in a dialog, saves the full paths in the startup log and quits. If viewSEG cannot restart
after a project change, the message box and log show the system's reason.
New project locks the destination and checks that it is empty before writing the project.
If creation fails, viewSEG removes what it just created while keeping any lock it acquired.
The error names any files or folders that could not be removed.

**Spectra and analysis.** Amplitude spectra of any window of traces, live as you move,
plus correlation of uncorrelated vibroseis records, slicing of continuous recordings by
shot log, and a receiver gathered across every file in a folder, with first breaks picked on
it. A continuous recording is one whose receiver does not change from trace to trace,
whose traces start a whole number of steps apart, and of which at least one trace starts one
step after the one before it, wherever in the file that trace sits; traces may overlap at the
ends. A file whose every gap is two or more trace lengths is a time-sliced receiver gather,
and the slice refuses it. The same receiver is its line and station.

![Spectrum and spectrogram of a trace carrying 60 Hz noise](docs/images/spectrum.png)

## Where it is strong

- **Vibroseis.** Sweep QC against the plan, correlation, and continuous records.
- **Land and node surveys with a relation file.** Templates are respected everywhere, so
  a report counts the traces the survey asked for and names the ones it left out.
- **Mixed and awkward files.** Header maps for several recording systems ship with it,
  and you can add your own without rebuilding.
- **Honest numbers.** Raw amplitudes read in counts, volts or physical units from your
  sensor's data sheet, and a value viewSEG cannot stand behind is marked as unknown.

## Get it

Download the archive for Linux or Windows from the
[releases page](https://github.com/xrfez/viewSEG/releases), unzip it and run `viewSEG`.
A second start that uses the same data folder says that viewSEG is already running, and
ends; a copy with another data folder still starts.
Synthetic sample surveys are in [samples/](samples/), and the
[quick start](docs/user/QUICKSTART.md) walks through them.
Import survey fills the project's preplot tables. Update survey refreshes tables for changed files. Shot-log imports fill
the shot table. Opening a project preserves the rows already saved in its database.

To build it yourself, see [docs/building.md](docs/building.md).

## What is coming

viewSEG is released often. Next in line:

- Trace attributes on the map, with histograms.
- Signal-to-noise measurement.
- Rotation of node components.
- Printable QC reports.

## More

- [Quick start and user guide](docs/user/QUICKSTART.md)
- [MCP prompts](docs/agent-control.md#shipped-prompts) offer guides to first-break QC,
  receiver-position QC and map filters that clients can read through the bridge on Linux and
  macOS before the desktop program starts.
- [Agent control](docs/agent-control.md): let an AI assistant operate the running program
  while you watch. Off by default and local only. Choose the control level in **Settings > Agent**.
  When no record is shown, the map and agent reply say the enabled record filters are "not checked".
  The map state shows the global noise values, and the `project` and `survey` state responses
  list missing survey datum grids and their download addresses when available.
  At the keep level an assistant can set the Headers window's saved tabs, ticks and columns,
  the Shot log window's Follow the plot and the four component colours.
  The state tool includes Explain text for the plots drawn in Seismic, Aux, Map, Headers,
  Generate, Reference and Compare.
- [Architecture](docs/architecture.md) and [building](docs/building.md)
- File reading uses [parseSEG](https://github.com/xrfez/parseSEG). Filters, gains,
  spectra and trace amplitude measurements use [processSEG](https://github.com/xrfez/processSEG).

## License

MIT
