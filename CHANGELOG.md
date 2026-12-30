# Release notes

## Unreleased

The Seismic plot keeps its zoom when the text size changes, within the plot's zoom limits.

Vibrator windows show the force at the new scale after **Reset settings** and after settings are
imported. If a job holds the file, the window warns that the numbers use the previous scale and
updates them when the file is free, even if the same file is reopened meanwhile.

A first-break pick with a detectable earlier onset takes the one of its two times that the
record's line supports, and the trace readout gives the other. Where no line settles it, the
pick keeps its time, appears faint with **Show weak picks**, and the readout gives the onset
time. Picks, and the "off the model" and "off its neighbours" counts, can differ from an
older version for the same files. A verdict kept on an older version's pick reads as made
with other pick settings.

A saved project or named layout adapts each floating window to the current scale of its
screen when it is opened, where the desktop has told that scale by then, and keeps the
windows inside the main window within it. Docked panel sizes stay in pixels.

**Slice by shot log** can start a record before or after the shot. A SEG-D slice of a SEG-D
recording then gets new Rev 3 headers, as copied ones cannot state such a start.

With **Pick** on (`B`) in the Seismic window, a click on a trace makes or moves your own
first-break pick, and Delete removes it. The project keeps your picks, and they stay
beside the program's when the file is opened again.

Many selected traces close together stay readable: their marks get narrower instead of
covering each other. One trace selected alone is marked as before.

## 0.7.0

A detached window no longer rolls up on a double click of viewSEG's own title bar. It came
back at its smallest height.

When a file shown in a window changes on disk while another one you chose is opening there, the
one you chose is shown; the changed file comes back, at its record, if the other cannot be
opened or you choose it again.

The Headers window retries a read blocked by a busy file as soon as the file is free.

When the vendor maps in force change, Messages names the open SEG-D files that can be read
with the new maps using **File > Reopen with options...**. Stepping to a file prepared under
earlier maps reads it again.

Output and Slice keep source and receiver line and point names, including fractional points
and point indices, in SEG-Y Rev 2 files written from trace keys. Receiver and CMP gathers
keep each trace's stations in their in-memory SEG-Y headers.

**Target force (%)** and **100 % force =** in the Vibrator window are greyed until a trace of
the sweep is selected, and an agent that gives either is told the same; before, a value given
without a trace was lost on a `.dat` or `.vib`. The limits can be typed at once.

The first open of each file can take longer once after this update, while its index is rebuilt.

Switching a component off and on again brings back the first-break fit of the components
shown. Before, the model line, the gain around the first break, the flags and the checks
could keep the fit of another component.

When the trace filter or a hidden killed trace takes the record's first trace out of the plot
and the next one starts at another time, the first-break bars, the stored marks and the window of
**Normalized**, **Each trace, around the first break** now stay on their samples. An agent
reads the corrected times in `alignMs`, `drawnPickMs` and `drawnModelMs`, and its strip
picture is cut at them.

The Vibrator window, Vibrator QC, its CSV and an agent's report name what each force is a
percent of: "Average force (% of target)" and "Peak force (% of 100 %)". The numbers judged are
the same. The CSV's columns keep their order, but these two heads were "Average force (%)" and
"Peak force (%)": a script that finds them by name needs the new names. So does one that reads
an agent's `qcLimits`, `plan.limits` or Vibrator QC `measures`, which now use the names of the
window's table. The limits table shows the average force judged first, then the force in its
unit and in % of the 100 % force. Vibrator QC says how many files had no 100 % force, and where
to reverse an opposite ground force that fails a phase limit.

Distortion counts the harmonics up to 200 Hz, or up to the sweep's top where that is
higher; before, only up to the top. A sweep that ends below 200 Hz (8-110 Hz, say) shows a
higher distortion than before, and its verdict may change.

At a large interface size the Spectrum panel and the FFT windows keep their plots tall
enough to read, and scroll when there is no room. In **Headers > Summary** a long label no
longer squeezes its value: it is cut, and shown whole when you point at it.

The Spectrogram opens on one trace when nothing is selected and no trace is under the pointer.
It uses the first shown trace that is neither killed nor marked dead, or the first shown trace
if all are killed or dead. Selecting several traces shows their power average.
With nothing selected, the Envelope follows the same trace as the Spectrogram.

Opening the same file again, by **Reopen with options** or because it changed on disk,
restores the component filter in each panel that showed it. Selections and plot positions
carry over only when viewSEG can confirm the same traces. When a replacement opens, a
following window chooses its traces and name again, and a frozen window keeps its picture
and name. A correlated copy stays on screen while the
raw file is reopened. When the new copy is ready, the panel keeps its filter and the
selection moves if both copies came from the same raw traces.

Limits and the QC window set on a converter's SEG-Y sweep are now kept for the project, and
folder QC judges with them, even in a folder of SEG-Y sweeps alone. **Reset options** on a
sweep gives the project the built-in ones. Other open windows keep their own, and
**Limits...** names the project's values that differ from a window's, with **Use this window's**
to copy the window's values to the project. A window on Ref and GF alone, or with no trace yet,
counts too.

Vibrator QC names the setup it needs and where to set it. File results give the same
directions in the window, CSV and agent output when a missing setting prevents a check. A
limit can be set on any sweep; a direction for the 100 % force names the kind of file to open.
A chosen reference whose file is gone is said before a run, and the filter searches the
directions too.

Phase in Vibrator, Envelope and Cross-correlation defaults to **Followed**. It tracks the
difference through full turns and resumes from the last drawn value after a gap. Gaps
at least a pixel wide stay open when curves are reduced to fit the screen. Older settings
and layouts stored the same Absolute value for the default and for an explicit choice.
Both open as Followed. Older Signed choices and newly saved choices are kept.
The Envelope shows phase only against a usable reference. Otherwise it shows amplitude
and instantaneous frequency and asks you to choose a reference.

In a continuous record whose traces have their own start times, the status bar now says
"start" instead of "shot", and the menus say "From this trace on".

First-break picks with a detectable earlier onset keep their time. They appear faint with
**Show weak picks**, and the trace readout gives the onset time. The "off the model" and
"off its neighbours" counts can differ from an older version for the same files.

**Window > Size** makes text, icons and bars larger or smaller: Automatic (the desktop's
size for each screen, as before) or 100 % to 200 % on every screen, at once and without a
restart. Windows keep their places and sizes. The Window menu keeps the choice on this
computer. Agents can set it for the session with `size`. In a narrow window, **»**
at the end of the menu bar opens the menus that do not fit.

Trace quality explains how a trace is called noisy and accounts for traces left out of
the test in the File and Folder summaries and both CSVs.

The File and Folder tabs of Trace quality open on stations with problems. The buttons show
the problem and total counts, and **All** brings back the complete list in one click. A clean
result says how many stations were measured. The station CSV header records the text filter.

The windows that follow the plot stay on the traces selected last when you show another
record or file: the Spectrogram, envelope, cross-correlation and FFT windows and the
Spectrum panel take the same receiver station, or the same channel where a record has no
stations, and say which trace a record lacks. The plot marks those traces with an outlined
marker. The selection itself stays in its record, and `K`, `R`, `E` and the trace menu act
as before. Esc clears them, also when nothing is selected in the record shown.
A window's title and lines name the picture it shows until the next one has come.

If a Start time sort cannot read a trace header, the plot keeps its previous order and
Messages gives the read error. The sort can be tried again. Output reports the error
for that file and removes the partial file. Traces without a start time still sort last.

The Spectrum window shows the amplitude alone, which takes the whole height: the Phase tick,
the choice of its picture and the phase curve are gone, also from the agent's options. Phase
is still shown where it is measured against something: Compare two traces, the envelope and
the vibrator windows. Settings and projects saved before open as before.

A fullscreen start keeps the main window's saved windowed size and position until you
leave fullscreen. If the desktop does not grant fullscreen, the window is ordinary after
it has been shown for two seconds without a break, and a move is saved again; a quit
before that keeps the saved place.

Seismic gives flagged traces their own row below the display header, with triangles in the
Map's colours and full-height bars for dense views. Point near a mark to read its findings
or click to select its trace. **Flags of this record...** in the Seismic Filters popover
opens the shared record filters. A selected trace's marker stands above the row.

While a sort is on its way Seismic still shows the old order, so it draws no flag marks,
first-break bars or noise area until the picture in the new order comes. An agent's strip
picture of the first breaks is refused until then. Shift + click then selects the trace
clicked alone, and Alt + arrow does nothing.

Detached dockable windows have a **Put back into the main window** button beside
the X. It returns a single window or the whole detached group to its previous
docks, with a default place for windows that have no previous dock available.
If the main window is hidden or minimised, the click shows it and brings it
to the front. The button stays left of the X, and is left off a bar too short
for both.

Under Xwayland, viewSEG follows the desktop's display scale for each screen,
including fractional scales and changes while the program is open. A desktop that
answers slowly at the start is followed as soon as it answers.
Floating windows keep their size and placement in points across a live scale
change. Windows already resized or repositioned by the desktop keep that geometry.
Windows with a saved place open at their saved size however late the desktop tells its
scale, and windows that do not fit after a change no longer cover each other exactly.
Windows floating inside the main window fit into its work area at the new scale and
return to their previous place and size when you switch back, unless you moved or
resized them.

Two multiplexed SEG-D files can open at once. Each gets its own temporary copy.

Headers shows the sensor serial, gain, tilt, GPS lock and first sample time for matching
little-endian SEG-Y Rev 0 files. The file list and a slice by shot log take each trace's start
from that time: such a file whose traces follow one another at a station is now a Continuous
receiver gather and can be sliced, where one header time for all its traces made it a
Time-sliced receiver gather. When a shipped SEG-D vendor map lists a recorder's edit
code as dead, those traces count as dead in Records, Trace quality, the map, slices and
Output. Add files to the job again to refresh earlier job counts.

A SEG-D slice whose source uses Rev 3 relative time writes headers from the slice's keys
when the recording supplies a usable clock. The result explains why it rebuilt the headers.

Import survey says how many traces it matched only by record number and channel. Check those
traces' stations: a wrong relation file can give every trace another station.

The Reference archive opens where you left it, fitted into the main window each time you
open it: a first open after a start no longer reaches past the window's right or bottom edge.

An error is now seen also when Messages is closed or out of sight: the status bar shows the
newest one, with a count of the others, until you have seen it. Click the line to open
Messages at it.

An entry that opens a submenu no longer shows its tooltip over that submenu, in the menu bar,
in the plot's menus and in the sort popover; a greyed entry and one without a submenu keep theirs.

Output and Slice now label SEG-Y coordinates in metres or feet without converting them.
When recording and survey positions use different units, the file leaves the unit
unstated and the result names both. An explicit binary header value still wins.

Projects reopen their FFT windows at their saved positions and sizes, with their display
choices. A frozen FFT fills when you open its file again.

Projects reopen their FFT, spectrogram, envelope, cross-correlation, vibrator signature,
f-k and node orientation windows at their saved positions and sizes, with their options,
a correlation's or an envelope's own reference and a vibrator signature's accelerometer set.
A frozen window fills when you open its file again. Each SEG-Y window keeps its own
100 % force and drive level, including an unset force. Closing a signature file and
changing a plot option no longer copies the sweep's force and drive into your settings,
and a force typed into a signature file's window that shows no trace yet stays out of them.
Starting with `--reset-windows` discards the saved windows and gives the count in Messages.

Projects also reopen the Compare window if it was open, with its display options. Its two
slots are empty. A shift you typed stays when both slots are cleared, instead of turning
into 0 ms. A From or To box that you empty is unset again and the other keeps its time;
before, the number came back and only Whole, which unsets both, removed it.

In a vibrator signature window the target force now stands before the 100 % force, and **Set
from this sweep** waits until a target is typed: with an empty box it took 100 % and failed
good sweeps. The recorded and made ground forces keep their own calibration sources.
On a converter's SEG-Y, Vibrator windows and folder QC now share the project's 100 % force
for ground force made from M and B. Previously, folder QC could fail a sweep that passed in
every window because each window kept its own copy.
A target changed afterwards moves no 100 % force: a line under the box says to press **Set
from this sweep** again for it. When a full-scale force
is set and the target is empty, folder QC says it uses a 100 % target. The target typed on a
`.dat` or `.vib` is kept in the project for the next sweep and window. On those files M's
and B's polarity are greyed, with the way to reverse the ground force: the GF row.

In a SEG-Y vibrator record the mass and the baseplate each have a polarity in Roles, for
one accelerometer wired the other way round. Automatic stays in the M row and decides the
two together. **Swap mass and baseplate** has a line of its own under the table and moves
each trace with its polarity. Saved layout choices still apply to both. In an older
window with no saved layout choice, or a command that sets only the mass to reversed,
only the mass is reversed.

The **Compare two traces** toolbar button opens or closes the Compare window and lights up
while it is open. It follows Node orientation and shares its icon with the menu and window.

SEG-D files listed as **Continuous receiver gather** with multiple segments of a receiver in
one record now show and export each trace's mapped start when available. A missing start
leaves the record's time in place. When a trace's header cannot be read (the file was cut
short, its drive failed), no time is changed and the file's problems say so; a slice stops in
the drive's words, and the file list tells no kind for the file. You can cancel opening while
starts are read. Shot records and time-sliced gathers keep their header times. A SEG-D file
written from such a gather gives a trace without a start of its own the record's time, and the
result says how many there were.

Dated rules and receiver station moves can start partway through a continuous recording.
Recreate earlier dated rules and moves from the intended trace to use its start.

An agent's `wait` no longer says idle before the result of a job that has just ended is
shown: after a shot log import it could answer before the shot table was listed.

New project keeps the draft open while creation runs. If creation is refused, the window
shows the reason and lets you try again with the same fields.

A start that fails for want of OpenGL 3.3, at any step, now begins with what to do: update
the graphics driver, or start viewSEG on the computer itself and not in a remote session. A
crash file is no longer left empty when the program is ended while that message is open.

Dialog title-bar X buttons, Escape and desktop close requests now dismiss dialogs like Cancel
or Close, including in their own desktop windows.
The quit question now appears over a shot-log import. Stay restores the draft map or
the unanswered import question.
Closing a detached Seismic plot from the desktop brings it to the front of the main
dock when no dialog, menu or list is open.

Agent control no longer slows drawing down while no agent is calling. With a 65 MB record a
frame took 10 to 12 ms longer for it.

Large records scroll and zoom smoothly. The plot copied the samples it shows three times in
every frame: with a 65 MB record a frame now takes less than half the time.

The Files window reuses row text between draws and updates its Modified column at
local midnight.

On large records the program draws with less work: the strip above the plot no longer reads
every trace in every frame to say which have their own filter, a reversal or a shift.

FFT windows keep the recorded trace and amplitude plots between frames. The Spectrum
panel keeps its amplitude plot. Their curves take a new theme's colours at once.

Selected toolbar and plot icon buttons keep their usual icon and label colours.
A soft fill and a thin outline show which buttons are on, including Freeze.

A file, record or filter of only a few traces no longer stretches them over the whole plot:
a trace is at most 80 pixels wide when all are shown in a fitted view, and they stand in the
middle. Zooming in goes as far as before, and panning and scrolling stay within the record.

The FFT window shows the recorded trace above the amplitude curve, which fills the rest
of the window. The
Spectrogram is available under New plot.

Detached plots and panels keep drawing when the main window is covered or on another
workspace. While an outside window is shown, drawing follows the fastest display showing
viewSEG, with 60 Hz for a display that reports no usable rate.

Detached windows show plain text in desktop titles. The title bars and tabs drawn by
viewSEG keep their icons.

Detached panels on Linux with X11 or Xwayland float as borderless utility windows.
On Linux, windows stay separate when the main window grows over them, even if
shrinking it pushed them out or the desktop's own move put them over it. A window that
comes up anew where the main window covers it may open inside.
On Windows and macOS, fully covered windows return inside.
Drag them back by their viewSEG title bars or use Reset the windows or Bring all windows onto this screen in the Window menu.
Both commands now bring floating windows and movable dialogs into the main window's work
area after moving it back onto a screen. FFT windows fit even when the main window is shorter
or narrower than their usual minimum size. A window that cannot be made small enough stands
with its top left corner inside the work area, its title bar in reach. You can drag it again
immediately. The Reference archive also fits when reopened. A layout loaded meanwhile keeps
its places, and the message names the main window when it was moved too.
On Linux with X11 or Xwayland, visible detached panels on the same monitor stay in
front when the main window enters full screen and keyboard focus returns to the main window.
The pointer is put back where it was. While a mouse button is held, this waits until it is released.
On Linux with X11 or Xwayland, an outside window that the desktop opens on another screen
than the one you left it on moves back to its saved place once, about 0.15 seconds after a
start shows it. A mouse button pressed or a layout loaded in that time leaves it where the
desktop put it.

"Let viewSEG choose" gives a CMP gather AGC, as other gathers before stack. A stacked file is
left out of Missing traces and Trace quality, which say how many they left out. It was taken for
a shot gather, so one stacked file among receiver gathers left the folder without figures.

Killed traces that are hidden, and traces left out by "Only traces in the template", stay off
the plot after a survey import, a station move or a leap-second change. They came back until
the record was shown again.

Project settings > Sensors takes a geophone's natural frequency and damping beside the
sensitivity, and has a row for traces that name no component, which the readout in physical
units now uses.

The low frequencies a geophone lost below its natural frequency can be restored in the plot
and in the Headers window's samples, raw or correlated, before the filters. The Filters
drop-down has a group "Geophone" for it, with the lowest frequency, the limit and what each
geophone is raised by; the strip says "Low end from 2 Hz" while it runs, the first-break key
"picked as recorded" and Compare "The low end is not restored here." It was tried on synthetic
traces, not on a field record.

A file on show that is removed and put back with the size and date it had is now read
again, and so is one replaced while it was being opened; before, the old samples stayed on
show. A file left empty or broken for a while comes back to its window, and to the FFT
window that follows it, once it is whole.

A correlated file that another program writes again with a sample interval the reference does
not have is shown raw, and Messages says why; before, the old correlated picture stayed on
show under the new file's name.

The Files window keeps its rows when a drive goes away just while its folder is being
looked at; before, some or all of them left the list, and came back marked as new.

**Process > CMP gather...** collects a fold-map bin from the listed seismic files,
with all components or one sensor kind, and opens the traces in offset order.

Two multiplexed SEG-D files opened at the same moment, as a folder job does, no longer read
each other's samples.

The Headers window's Trace table shows offsets, distances, elevations and depths as the
status bar does, with two decimals at most, and coordinates with seven at most. Copy still
gives the whole number, and Find finds a value as shown or as copied.

The Output menu tip says that it converts to SEG-Y or SEG-D. The Binary header choice
reads "From the source, or the standard's defaults".

File > Output... also works with one file open and no folder listed: it converts or
copies the file shown.

A stacked SEG-Y file (sorting code 4) opens as one record for each inline or crossline
section, called a stacked section, where it opened as one record for each trace.

SEG-D Rev 2.1 files of manufacturer code 50 have a vendor header map of their own, and the
Rev 3.0 map reads more fields.

`contrib/devcontainer` holds a container for building and testing viewSEG, for an
editor with dev container support or for Docker alone. See its
[README](contrib/devcontainer/README.md).

A computer without OpenGL 3.3 is told so at the start, also when the window cannot be
opened for want of it. A driver that reports OpenGL 3.3 and rejects the drawing code now
ends the start with that message instead of crashing. The quick start says how to add a
software OpenGL on Windows.

The Missing traces File and Folder tabs export printable PDFs in Letter or A4.
The PDF includes the displayed rows and the report figures.

Opening an older project restores the survey held in its database. An interrupted
survey import is no longer resumed, and the next save drops its file list.

The job tables now store SNR totals and the sum of absolute dB for SNR errors.
The Trace quality Database tab, its CSV and the agent's job counts show each row's
SNR sum, measured units and mean SNR. The CSV and agent rows include the sum and
count errors. The tab calculates the mean error from those five figures as
`(sum error + |mean| × count error) / count`.
**A writable open sets the entire older records database aside and starts empty**,
even for schema 5 without all the SNR columns.
Messages shows where to find the old file. Nothing carries over, including the survey,
shot log, job counts and fold, edits and kills, Treat as choices, station moves, trace
rules and first-break picks. Reimport the survey and shot log, then recount the files.
Read-only opens and incompatible backups leave the old files untouched.
See [Records database upgrade](docs/project.md#records-database-upgrade).

Correlate makes its copy in memory from a SEG-D Rev 1 or 2 record too: it was refused with
"channel type 0x01 cannot be written". The copy is SEG-D Rev 3.

Correlate works on a SEG-D record with auxiliary traces after a survey import moved its
source, and on a SEG-D file that states no unit for its coordinates. A SEG-D file that Output
builds from the trace keys is written in the first case too. The auxiliary traces take the
source of the record's seismic traces. See [Correlate](docs/user/correlate.md).

## 0.6.3

A record too large for a correlated copy in memory, shown correlated on demand, is drawn
from its correlation. The plot drew the raw record under the correlated one's name. Compare
copied the raw trace from such a plot too, and now copies the correlated one.

First breaks on a record with unreadable traces: the model line no longer takes a good
trace for an unreadable one, and killed and unreadable traces get no model time.
