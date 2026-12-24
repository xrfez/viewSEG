# viewSEG

**See what the crew recorded, and know whether it is good.**

viewSEG is a fast desktop viewer and quality-control tool for seismic field data. It opens
SEG-Y, SEG-D and SEG-2 files as they come off the recorder, puts them on the survey map,
and answers the questions a field QC asks every day: is every trace there, is it clean, is
it where the survey says it is, and did the vibrator do what it should have done?

![A shot record with the survey on the map](docs/images/hero.png)

## Why use it

- **It is built for the field, not the processing centre.** One small program, no
  licence server, no database server, no installer. Unpack it on a laptop and open a file.
- **It is fast.** Records open as you step through them, including from a folder that is
  still being written or a slow network drive. Long work runs in the background, listed in
  the [Jobs window](docs/user/QUICKSTART.md#jobs), while you carry on. The
  [toolbar](docs/user/QUICKSTART.md#open-data) shows which windows are open and how
  many jobs are active. The windows
  [draw less often when idle](docs/user/QUICKSTART.md#themes) and return to full speed
  when something changes.
- **It tells you when a file is free to replace.** See
  [Files on a network drive](docs/user/QUICKSTART.md#files-on-a-network-drive).
- **It checks, and says why.** Verdicts come with their reason in plain words and the
  limits they were judged against. Nothing is corrected silently: a reversed polarity or a
  moved station is reported as a finding, never hidden.
- **Your data stays yours.** Source files are never changed, and viewSEG does not reach
  the network.
- **Free and open.** MIT licence, Linux and Windows.

## What it does

**Look at records.** Wiggle and density plots, gain, band-pass and notch filters,
sorting on any header, auxiliary traces in their own window, trace and binary headers
decoded with the vendor's own field names, and
[two traces compared](docs/user/QUICKSTART.md#compare-two-traces). See
[looking at a record](docs/user/QUICKSTART.md#look-at-a-record). Projects remember their plot
filters. A newly created default project starts unfiltered. See
[plot filters](docs/plot-window.md#filters). You can
[reopen a file with different options](docs/user/QUICKSTART.md#reopen-with-options)
and keep the Seismic window on the same record, with the Aux window following it.
[Headers > Trace > Edits](docs/user/QUICKSTART.md#headers) lists a trace's stored edits
and shows where its own filter runs in the plot.
The [Headers window](docs/user/QUICKSTART.md#headers) identifies traces whose unknown start delay
puts them at 0 ms.
Use the [Files window](docs/user/QUICKSTART.md#step-through-a-folder) to filter a folder by name,
check recording kinds and trace orders, and step through the results.

**Put them on the map.** [Import the survey](docs/user/QUICKSTART.md#import-a-survey) (SPS or
SEG P1 files only) to match stations to an open seismic file or put the survey on
[the map](docs/user/QUICKSTART.md#the-map) alone. Open or drop survey files to
[preview them in Import survey](docs/project.md#survey-file-rows) without waiting for
the folder listing. Selecting a survey row in Files can open the preview too.
Refreshing the list leaves the preview alone. Once their kinds are known, the window keeps one X
relation file ticked at a time.
Files, Open and Import use the same [survey file kinds](docs/project.md#survey-file-types).
When the filename gives no kind, the map uses the records loaded from the whole file.
One file per import can supply X records, and an O file can accompany it.
Wait for an import to finish before loading another survey file.
Project imports merge SPS stations and named SEG P1 shots into the
[held survey](docs/project.md#the-held-survey) by default.
Use **Import again** when the project
lists missing SEG P1 files.
Click a trace to see its station or a station to see its traces. The map shows planned and recorded fold, missing shots and
receivers, and stations that are not where the survey says. Its [map legends](docs/user/QUICKSTART.md#the-map)
make room for longer labels. Choose the project's
[coordinate system](docs/user/QUICKSTART.md#the-projects-coordinate-system) to transform survey
files into it, and put GeoTIFF aerial pictures or scanned maps underneath as
[underlays](docs/plot-window.md#underlays).

![The Trace quality report beside the map, with the recorded fold](docs/images/mapqc.png)

**Judge a whole folder.** Reports list [missing traces](docs/user/QUICKSTART.md#missing-traces)
and [trace quality](docs/user/QUICKSTART.md#trace-quality) (dead, clipped, spiky, noisy, weak),
with tables you can sort and CSV files for the daily report. Their counts can be stored in the
project. The map can [colour stations](docs/user/QUICKSTART.md#the-map) by their stored
counts or mean SNR in dB.

**Vibrator QC.** Phase, force, frequency and distortion of each sweep, judged against the
sweep the project planned. A wrong band, a late start or reversed polarity fails,
and the verdict says which. A signal that stops while the sweep still runs is a warning.
The file passes on the part recorded, or is not judged when under half.
See the [Vibrator window controls and sweep-time plots](docs/plot-window.md#new-plot),
[Vibrator QC of a folder](docs/user/QUICKSTART.md#vibrator-qc-of-a-folder), the
[sweep comparison](docs/user/signature-files.md#the-vibrator-window-on-a-signature-file) and the
[vibrator signature files guide](docs/user/signature-files.md) for how header weights affect
ground force, how the window shows force units, which weight findings folder QC reports, and
when QC skips a sweep. The guide also covers
[sample interval options](docs/user/signature-files.md#reopen-with-options).
[Agent control](docs/agent-control.md#running-the-folder-reports) covers Vibrator QC reads and runs.

![Vibrator QC of one sweep](docs/images/vibrator.png)

**Slice continuous recordings.** The project keeps one
[shot table](docs/user/QUICKSTART.md#import-a-shot-log), filled from your shot logs, and
[slices a node recording by it](docs/user/slice-by-shot-log.md) into one record per shot,
as SEG-D or SEG-Y, with a size estimate and optional sweep correlation. Agent control lists the
[Slice by shot log controls](docs/agent-control.md#slice-by-shot-log-controls)
and explains why a choice is unavailable.
The [agent import controls](docs/agent-control.md#what-the-parts-hold) return the complete staged column map.

**Receiver gathers and trace edits.** Gather
[one receiver across the listed files](docs/user/QUICKSTART.md#receiver-gather-across-files);
kill, reverse, filter or shift traces there and the edit goes to the file each came from.
[Project trace rules](docs/project.md#trace-rules) apply a kill, reversal, filter or exclusion
to a receiver's component from a record on, or in all records. Project rule changes have
a history separate from each file's trace edits. Undo and redo shortcuts follow focus in
the Trace rules window.
[Station moves](docs/user/QUICKSTART.md#station-moves) apply to receiver positions from the
trace headers when the project has no usable survey.
The Edit menu [transfers a source file's trace edits](docs/plot-window.md#handing-a-list-over)
as CSV or NIF.

**First breaks.** The [first-break overlay](docs/plot-window.md#first-break-overlay) draws
each picked break against a refraction model. With survey positions in degrees, the overlay
and receiver gathers use the file's own offsets where available. The overlay uses processSEG's
rule to flag traces off the model or off their neighbours on shot records and receiver gathers.
It shows signal-to-noise ratios for traces and complete unrotated nodes, including nodes
with unnamed axes, and measures correlated views too.
The map can flag traces below the [project's minimum SNR](docs/project.md#the-projects-qc-limits).
[Trace quality](docs/user/QUICKSTART.md#trace-quality) shows counts by station and for the whole
scan, with the minimum the scan used, while the scan inputs still match.
With [agent control](docs/agent-control.md), you can keep a verdict or override and
its reason for a specific trace once the file is identified, the project's database is
active and the picks for the current guide are ready.

**Write it out.** [Output](docs/user/QUICKSTART.md#output) writes a folder's files as SEG-Y
or SEG-D with your edits and trace rules applied, and
[correlates vibroseis records](docs/user/correlate.md) when asked. SEG-Y output supports
[text header templates with a preview](docs/user/text-header.md) and
[reusable binary header sets](docs/user/binary-header.md). The default provenance header records when
the trace headers store positions from the project's survey.

**Spectra and analysis.** [Amplitude spectra](docs/user/QUICKSTART.md#spectra) update live, and
the FFT window can show amplitude and phase for one trace. The [plot-window guide](docs/plot-window.md#new-plot)
covers spectrogram, f-k, envelope and cross-correlation, including match verdicts,
warnings and [Explain](docs/user/plots.md).

![Spectrum and spectrogram of a trace carrying 60 Hz noise](docs/images/spectrum.png)

**Keep a job in a project.** A project is always open. Its
[display presets](docs/plot-window.md#display-presets), plot filters,
[first-break model](docs/plot-window.md#first-break-overlay) and
[reference archive](docs/user/references.md#reference-archive) live in the project folder.
Agents can [list and select project references](docs/agent-control.md#reference-archive-controls),
see the same archive read problems as in the References window, and [generate a reference](docs/agent-control.md#generate-a-reference-controls).
[New projects](docs/project.md#opening-making-and-closing-a-project) can copy the display
presets currently in use.
The local [records database](docs/architecture.md#the-programs-own-files) holds the
survey, edits, first-break marks, shot table and job counts,
including [SNR figures for each receiver and shot](docs/project.md#the-projects-job-counts).
[File memory](docs/project.md)
shows how many pick marks each file keeps before you remove records. The
[agent's picks table](docs/agent-control.md#picks-and-geometry-as-numbers) shows the stored
marks on the displayed record, receiver gather or CMP gather.
Reopening restores the survey from that database. After a project folder
moves on the same computer, viewSEG offers to reuse its database only if it can be moved
into place. You confirm the move, and Messages explains any failure.
[Backup](docs/user/QUICKSTART.md#database-backup-and-import) puts a copy in the project
folder for travel. Importing it refreshes the survey and open files. Projects also remember
their fold bin sizes. See [Projects](docs/project.md)
for opening older projects, locating moved data folders across Linux and Windows, merging or
replacing surveys, showing or hiding the [survey preview](docs/project.md#survey-file-rows),
checking record counts in that preview,
choosing how to read SPS files and restoring their standard columns,
updating changed originals, importing a missing survey again (including older SEG P1 files),
how older CSV survey entries and settings are handled, and maintaining the database.
On startup, named files wait for the project's database and survey checks, including any
question about reusing its database.

**Personal settings.** [Files and Map choices](docs/user/QUICKSTART.md#what-viewseg-remembers)
and saved [Seismic display choices](docs/plot-window.md) override site defaults even when
you turn an option off or clear a value. Open **Project > Program settings...** for
program-wide choices.

**Work across screens.** Use [View](docs/user/QUICKSTART.md#what-viewseg-remembers)
to show windows and grids, open analysis plots or compare two traces. Panels dragged out of the main window get system
frames on Windows and X11. When a monitor disconnects, viewSEG brings stranded panels
back to the main window's screen. See [window frames](docs/windows.md).
Use [named layouts](docs/user/QUICKSTART.md#what-viewseg-remembers) to reuse a window
arrangement across projects while keeping each project's window settings.

[Hover help](docs/user/QUICKSTART.md#tooltips) wraps long explanations and paths.

**Agent control.** An AI assistant can operate the program while you watch. It is off by
default, uses a local connection, and you set how far it may go: Look, Change, Keep or
Write, with Keep allowing saved Map and Files window options.
Clients can inspect controls, tooltips and reasons for disabled actions, including the
[Leap seconds controls](docs/agent-control.md#leap-seconds-controls), and reconnect after a restart.
See [agent control](docs/agent-control.md).

## Where it is strong

- **Vibroseis.** Sweep QC against the plan, correlation, and continuous records.
- **Land and node surveys with a relation file.** Templates are respected everywhere, so
  a report counts the traces the survey asked for and names the ones it left out.
- **Mixed and awkward files.** Header maps for several recording systems ship with it,
  and you can [add, edit and reload your own](docs/user/vendor-maps.md) while viewSEG is running.
- **Honest numbers.** Raw amplitudes read in counts, volts or physical units from your
  sensor's data sheet, and a value viewSEG cannot stand behind is marked as unknown.

## Get it

Download the archive for Linux or Windows from the
[releases page](https://github.com/xrfez/viewSEG/releases), unpack it and run `viewSEG`.
It needs a 64-bit PC with AVX2 and OpenGL 3.3 ([without a graphics card](docs/user/QUICKSTART.md#no-graphics-card-or-an-old-driver-windows)). Synthetic sample surveys are in [samples/](samples/), and the
[quick start](docs/user/QUICKSTART.md) walks through them.

When started from Windows Explorer without standard error, viewSEG saves fatal errors in a
[crash file](docs/windows.md#crash-files) beside the session log, and a fault on any thread
also leaves a small [crash dump](docs/windows.md#crash-dumps) when one was written.
Messages shows that path, or the line that the dump is missing, on startup until you
view the warning and exit normally.

For build instructions, test runner options, timeout diagnostics and the start-up smoke check, see
[docs/building.md](docs/building.md).
To build and test in a container, use [contrib/devcontainer](contrib/devcontainer/README.md), in an
editor or with Docker alone, from a Unix shell (on Windows, WSL):
`docker build -t viewseg-dev --build-arg USER_UID=$(id -u) --build-arg USER_GID=$(id -g) contrib/devcontainer`.

## What is coming

viewSEG is released often. Later:

- Brute stack and controls for CMP gathers and binning.
- A velocity model window.
- More printable PDF reports.
- Rotation of node components.
- Reading and writing tape.

## More

- [Quick start and user guide](docs/user/QUICKSTART.md)
- Export the [Missing traces table](docs/user/QUICKSTART.md#missing-traces) as CSV or PDF.
- [Agent control](docs/agent-control.md): let an AI assistant work the running program while
  you watch. Agent control is off by default and local only. It can open a
  [CMP gather by fold-map bin](docs/agent-control.md#cmp-gathers) and report the valid range
  in Messages if the bin lies outside the grid.
  [MCP prompts](docs/agent-control.md#shipped-prompts) offer guides to first-break QC,
  receiver-position QC and map filters that clients can read through the bridge on Linux and
  macOS before the desktop program starts.
- [Architecture](docs/architecture.md), including [core layers](docs/architecture.md#layers),
  [Missing traces PDF export](docs/architecture.md#missing-traces-pdf),
  [how the CMP gather job orders traces on a common time axis](docs/architecture.md#threads),
  the background jobs for stamping SEG-Y text headers, checking undo records and
  undoing stamps newest first,
  [job row reduction](docs/architecture.md#job-row-reduction),
  [checking moved code and its operator imports](docs/architecture.md#checking-code-moves), and
  [building](docs/building.md)
- File reading uses [parseSEG](https://github.com/xrfez/parseSEG). Filters, gains,
  spectra, trace amplitude, vibrator sweep measurements and QC statistics use
  [processSEG](https://github.com/xrfez/processSEG).

## License

MIT
