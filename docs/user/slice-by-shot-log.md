# Slice by shot log

A node records without stopping, for days, in segments. **File > Slice by shot log...** slices
that recording at the times of a shot log: one record per shot, written to a new file, as
SEG-D or SEG-Y. The recording is never changed.

## What it needs

- A recording shown in the **Seismic** window: a seismic file of nodes, with a trace for each
  segment of each component. Not a correlated view (show the file itself) and not a vibrator
  signature file.
- Shots in the shot table: **Project > Shot log > Import shot log...** fills it (see the shot log section
  of the [quick start](QUICKSTART.md)). The table holds only rows with a time.

Until the shot table has shots the menu item is dim, and its tooltip says so. The window opens with no
file shown: it says to choose one, and **Choose file...** opens the recording in the Seismic
window; **Slice** stays dim until a recording is shown. Only one slice runs at a time.

## What the slice accepts

Only a continuous receiver gather. viewSEG asks two questions of the file, comparing only
components of the same type and never re-sorting anything:

1. **Is it a shot gather?** The receiver line and point change from trace to trace. One
   segment per receiver is never proof of continuity, so when every receiver has exactly one
   trace and the file has more than one live trace: if all the traces carry one receiver
   point and start together (the components of one station), the file is one segment of one
   station and is continuous when each component type appears once; when two traces of one
   component share the start time it is not continuous, because the start times could not be
   read; otherwise (the
    points differ) it is a shot gather ("This file is a
   shot gather (the receiver changes from trace to trace), not a continuous receiver
   gather."). A file with exactly one live trace is a receiver gather of one segment and is
   continuous. Anything else is a shot gather when, in the order of the file, the receiver
   point changes between most consecutive segments of one component, even when every start
   is a whole number of steps after the one before. Only a file whose receiver does not
   change is a receiver gather.
2. **Is the receiver gather continuous?** Each trace starts a whole number of steps after the
   one before it, with no variance. One receiver is one component at one point: its line and
   station. A file that gives neither uses coordinates that are exactly equal as one point,
   and a file that gives no coordinates uses the channel number. Nothing within a distance is
   taken as the same point. The traces are taken in time order and those sharing one start
   time count as one segment (they are its components). The channel number also tells
   receivers apart where two traces of one component at one point start together (uncoded
   components of one station). A receiver whose channel number changes from record to record,
   or rises from trace to trace, is still one when the file gives a line and station, or the
   same coordinates.
   The step is the commonest difference between consecutive start times from 0.9 to 1 times
   the trace length; when none lies there, the commonest difference divided by a whole number
   from 2 to 8 that lies there (every other trace was not recorded); when still none, the step
   is the trace length.
   Every start must then be the previous start plus k steps, k a whole number, to within one
   sample, and every trace must cover the step: not shorter than it, and at most a tenth of
   its length longer (a little repeated data at the ends, so traces may overlap where one
    ends and the next begins). A gap of more than one step is still on the step. Continuous
    also needs at least one trace that starts exactly one step after the one before it:
    touching, or overlapping a little when the step is shorter than the trace. One such pair
    is enough, wherever in the file it sits. If every gap is two or more steps, it is a
    time-sliced receiver gather, however regular the gaps: "No trace follows the one before
    it: every gap is two or more trace lengths, so this is a time-sliced receiver gather."
    If every rule holds, it is a continuous receiver gather.
    If not, it is a **time-sliced receiver gather**, and the sentence says why: the first
    trace that breaks the rule, with the numbers measured for it (how long after the one
    before it it starts and the trace length, or how long it is and how long the others are),
    or no trace follows the one before it, or every trace of a component carries the same
    start time, so the start times could not be read (a recorder that keeps each trace's start
    time in its own trace header extension needs a vendor header map that names that field).

The receiver change is asked in the order of the file, before a file is called continuous. When
the receiver point changes between most consecutive segments of one component, the file is a
shot gather: the receivers repeat from record to record. Consecutive traces of one point that
share a start time are one segment, whatever their component codes (the channels of one station
are never compared with each other). A receiver point is its line and station, else coordinates
that are exactly equal, else its channel number: a file with neither of the first two whose
single receiver changes its channel number from trace to trace reads as a shot gather. A shot
gather whose starts leave the step also says the first trace off it, as measured: "This file is
a shot gather (the receiver changes from trace to trace), not a continuous receiver gather.
Trace 11 starts 2.666 s after the one before it; the traces are 2 s long, so it is not a whole
number of trace lengths later."

The kind is asked of any file you open, so the window measures the step from the first 8 distinct
start times of each receiver. Continuous needs a trace that starts one step after the one before
it, and that is a property of the file: the window and the slice use the same rule for it. The window
may answer continuous as soon as it sees such a trace. When those starts hold no one-step follow,
it scans on until one is found or the starts end. The slice places every segment and checks every
start: a trace off the step anywhere later in the file refuses the slice, and a file of nothing
but wide gaps is refused the same way, with the sentence above.

If the recorder was off for a while, the next trace starts after more than one step (k greater
than 1): the box pads with zeros, so a long silence is still a whole number of steps. When some
trace follows the one before it by one step, the file stays continuous,
the missing times are written as zeros, and the window and Messages say
"The recorder did not record for 67 segments (in 1 place); those times are written as zeros."

Where two segments of one receiver cover the same time, the later one, by start time, supplies
the overlapped samples, and the earlier one supplies the time up to the later one's start. Each
sample is written once. See **Segments that overlap**.

When the start times are read from the trace headers, the traces of one component type at a
station that share a start time are its channels, told apart by their order. If one channel
misses a segment the later channel would take its place, so the slice is refused: "The channels
of one component type at a station cannot be told apart and one of them misses a segment, so
the records cannot be assembled safely."

Each record holds the receivers in the order the file shows them: stations by their first
trace, and within a station its components by theirs. Nothing is sorted by station number or
component code.

The window reads the file and refuses the other kinds in a sentence above the buttons (the
tooltip of the dim **Slice** says the same). The command, the job and a slice of a folder refuse
them the same way, in those words, before any file is written.

## The window

The **Slice by shot log** window floats; close it with **Close** or its own close button. Closing
cancels a count of the shots that is still being made. A count that has already finished is kept
and shown again, even when the Jobs list no longer has it. A later opening keeps what you typed.
From the top:

- **Source:** the recording that is sliced, the file the Seismic window shows.
- **Shot log:** the shot table, the one shot log there is ("Shot table"; "none" while it has
  no shots).
- **Record length (ms):** how long each record is. It starts at 10000. It must be a whole
  number of samples; the window says when it is not, and what the interval is.
- **Start (ms from the shot; negative is before):** 0 starts at the shot, a negative value
  includes time before it, and a positive value starts after it. The project remembers the
  start for both file and folder slices. The alignment handles starts between samples.
  For SEG-Y, the trace header must hold the start exactly. In either direction from the
  shot, the step is 0.001 ms through 32.767 ms, 0.01 ms through 327.67 ms, 0.1 ms through
  3276.7 ms, 1 ms through 32767 ms and 10 ms through 327670 ms. Farther out, the step
  increases again. If the start does not fit, the window gives the nearest value the header
  can hold. Enter that value or choose SEG-D to keep the start you typed.
  A record can end before the shot if its length is shorter than the pre-shot interval.
  The end of the window must be under 2147 s from the shot. With a start other than 0, a
  SEG-D recording's headers are not kept in a SEG-D slice (see
  [What the file holds](#what-the-file-holds)); the window says so.
- **Alignment:** what is done when a record starts between two samples of the recording.
  **Nearest sample** starts at the nearest one and interpolates nothing. **Linear**, **Cubic**
  and **Sinc** shift the part of the start between two samples out by that interpolation; Sinc is the
  most exact and the slowest. Hover an entry for the same in a sentence.
- **Format:** **SEG-D** or **SEG-Y**. SEG-D reads "SEG-D (the source's revision)" when the
  recording is SEG-D, its headers can be copied, the start is 0 and correlation is off.
  Otherwise it reads "SEG-D Rev 3".
- **Trace order:** the order of the traces in each record. **As in the recording** keeps the
  recording's order (by station, then channel). **By flag** puts all the components of one
  station together, the stations in order; **By component** puts all the vertical traces
  first, then the inline, the crossline and the hydrophone, each in station order. Within a
  component kind, a component with a lower code comes first. The two grouped choices are dim
  (the tooltip says why) when the recording's headers code fewer than two components. When the
  headers code none, the traces stay in the recording's order and Messages says the components
  are not coded.
- **Correlated with the project's reference:** a tick; see [Correlated](#correlated) below.
- **Folder:** where the file goes, chosen with **Change folder...**. It is "not chosen" until
  you choose one.
- **File name:** a name without a folder. It starts as the recording's name, then `_slice`, then
  the extension of the format (`.sgd` or `.sgy`), and follows the format until you type
  another. When a file of that name is already in the folder, the window says so and **Slice**
  stays dim; nothing is overwritten.

Under the fields, one line sums up what will be written once the options are right: the
number of shots whose record starts inside the recording (the ones the slice writes), how many
shots start outside the file and are left out, the number of components, and about how much
disk those shots will take ("5 shots (3 shots start outside the file and are left out), 3
components, about 1.2 MB to write."). The size is an estimate, in decimal units,
for the shots that will be written. For SEG-D headers built from trace keys, the estimate
uses the channel-set delay for the shared trace start and counts no separate Timestamp for
those traces. The count is made in the background when the shot log,
the start, the record length or the alignment changes, and when the recording's headers are read
again; the window does not recompute it every frame. A second line says how the records will
be numbered when it is not by the log's file numbers.

**Slice** starts the job. It is dim, and its tooltip says why, while the folder or the name is
missing, the options are wrong, the headers of the recording are still being read, the count
is being made, or no shot's record starts inside the recording.
The Jobs window shows the job ("n of m shots"); Cancel stops it and removes what was written.
While it runs, the window says so. When it ends, the window gives the outcome, and
**Open the sliced file** shows the new file in the Seismic window and lists its folder.

## A whole folder

**Choose folder...**, beside **Choose file...**, slices every recording of a folder in one
run. It needs shots in the shot table and a destination **Folder** (the one the single slice uses; as
there, it cannot be the folder of a recording or of an open file). The folder's files are
listed by name, not those of its subfolders, and each is checked in the background before you
slice: the window says how many of its files can be sliced and how many shots they hold ("2
recordings of 5 files can be sliced (14 shots)"), and names the files that cannot, with the
reason: not a SEG-Y, SEG-D or SEG-2 file, a vibrator signature file, not a continuous receiver
gather (the sentence of the single slice), no shot whose record starts inside the recording, or a slice that would not be written (below). The check is made again when the
log, the start, the record length, the alignment, the format or the destination changes.

**Slice the folder** starts one job (the Jobs window shows it and can cancel it). Each
recording is sliced as a single file is, with the same options, and writes a file of its own
into the destination, named like the single slice's default: the recording's name, `_slice`
and the format's extension. A folder usually holds one recording for each node, all of the
same time, so **every file takes every shot it holds**: a file takes a shot when the start of
the shot's record lies inside the time the file covers. The start is placed as a single slice
places it (with **Nearest sample**, a start half a sample before the first sample is the first
sample, and a start in the last half sample of a file is the first sample of the next one), and
a record that runs past the end of the file is written zero-padded, with the
missing samples counted as gaps, as in a single slice. Day files of one node, one after the
other, each take the shots that start in them. A shot that no file takes (it starts before every
recording or after them all) is counted once and the first few are named, "3 shots are in no file
of the folder", not once for each file. The grouped trace orders are not offered for a folder
(they depend on one recording's headers), and a recording that is open in the Seismic window is
sliced from disk like any other. A kind you set for a file in Files (right-click, treat as) is
used for it, as in a single slice: a recording you said is continuous is sliced, one you said is
not is refused with the sentence that says you set it.

Nothing is replaced. A file whose slice would have the name of another file's slice (say
`a.sgy` and `a.segy`, both `a_slice.sgd`; names that differ only in case count as one) is not
written, and so is one whose slice already exists in the destination. The window and the outcome
name such a file with its reason and the number of shots that were therefore not sliced. A
destination inside the folder being sliced, or inside the folder of an open file, is refused
once for the whole folder. A file that fails while it is sliced, or cannot be read, does not stop
the others: the outcome lists it with the reason, and what the others wrote stays. Cancelling
removes the part file of the one being written; files already finished stay. The recordings are
never changed.

What the check found about each file is kept while the file's size and time and the kind you set
for it stay as they are, so changing the start, record length, alignment, format or
destination does not read the files again. The check waits until you leave either time
box. The facts also change with the vendor header maps in force, so loading a map checks the
files again. A file replaced by another of the same size and time is not read again until you
choose the folder again.

## What the file holds

- **One record per shot whose start lies inside the recording**, in the time order of the
  shots, however the log is ordered. Shots with the same time are all kept, and Messages
  counts them. A shot whose record starts outside the recording is not written. The window's
  summary counts only the shots that will be written, and says how many timed shots start
  outside and are left out.
- **The components as channels.** Each record holds one trace per component of the
  recording, numbered 1 to the number of components, and the shot's own values (its line,
  point, position and file number, where the log has them) in the headers.
- **Trace order and numbers.** The traces of a record are in the order **Trace order** says,
  and are numbered 1 to the number of components in the order written. A SEG-D slice that
  keeps the recording's headers (see below) cannot reorder its traces, because the headers it
  copies are the recording's, in the recording's order: it is written in that order whatever
  the choice, and Messages says so.
- **Record numbers.** The shots' file numbers, when they are whole numbers that rise strictly
  in time order. Otherwise the records are numbered 1 to the number of shots, and Messages and
  the window say so.
- **SEG-Y** Rev 2.1 stores the shot's and receiver's station names and indices in a trace
  header extension when they are known. A point index outside 0 to 255 is written as 0,
  and Messages counts the shots that were written that way.
- **The samples** are written as 32-bit floats.
- **Filters, gain and sensor, and a note about the slice.** An output whose headers are built from
  the options (SEG-Y, or SEG-D from a SEG-Y recording, from one the writer cannot copy or with
  a start other than 0) takes from the recording's own headers what the output has a field
  for, for each trace from the segment
  that holds its first sample, so a recording whose gain or filters change between segments
  gives each shot its own: the low-cut, alias (high-cut), notch and high-cut filters with their
  slopes, the gain type and the instrument and initial gain, and the sensor type (hydrophone,
  vertical, in-line, cross-line) as the trace identification code. A SEG-D recording gives
  its channel set's filters, its gain control method (fixed, binary or floating gain have a
  SEG-Y gain type; individual or ganged AGC and programmed gain have none) and the sensor
  type of its trace header; a SEG-Y recording gives its own fields. A value the recording does
  not state stays 0. Fractional values are rounded to the whole Hz or dB the field holds, and
  Messages says so. What has no field is named once ("Not written in the output: second and
  third notch filters (no field for them in SEG-Y revision 2.1)"). A SEG-D output built from
  the options writes none of the channel set's filter and gain settings, because it builds its
  headers from the trace keys, which do not carry them; Messages says so, and for a SEG-D
  recording whose own headers could not be carried it gives that reason first. A filter whose
  slope is 0 is out, and is not written; one whose slope the recording leaves unset (a SEG-D
  Rev 0 to 2 channel set whose slope digits are all F or not decimal) keeps its stated frequency, the slope stays 0,
  and Messages says once that the slope is not stated. The receiver's position is written as
  before, from the recording or the survey. SEG-Y's textual header gets two lines after the
  writer's own, "SLICED BY viewSEG <version> FROM <recording file name>" and "SHOT LOG <log file
  name>, <n> SHOTS, RECORDS START AT THE SHOT TIME" (with a start other than 0 it reads "FIRST
  SAMPLE <n> MS BEFORE THE SHOT TIME", or AFTER); a SEG-D output built from the options holds
  them in its external header. They name files, never folders; a name too long for a line goes
  on in the next one, and a character of a name that the text header's character set cannot hold
  is written as "?" and counted in Messages. A SEG-D output that carries the recording's own
  headers is not changed by this.
- **Coordinate units in SEG-Y.** The [measurement system](binary-header.md#measurement-system)
  follows the recording's unit, or the survey's when the recording gives none. This also
  applies when the shot log supplies X/Y. If those positions or the survey receivers use
  a different unit from the recording, the code is 0 and the result names both units for
  that file. If the recording's unit is the wrong one, set it in **Import survey**. A
  measurement system in the selected binary header set wins. No numbers change.
- **The project's text header and binary header.** For a SEG-Y output, when the project has
  chosen a text header template and a binary header set (the Output window's), the window
  offers two boxes, "Use the project's text header template '...'" and "Use the project's
  binary header set '...'", both ticked. Clear one to write the header a slice writes without
  it. The template is filled in for the sliced file: `{stem}` and `{file}` are the new file's
  name, `{record}` the record numbers of the shots (the one number, or lowest-highest), `{srcLine}`
  and `{srcPoint}` the shots' source line and point, `{rcvLine}` and `{rcvPoint}` the receivers'
  line and point (each one value, or lowest-highest), `{time}` the shot time when there is one
  shot, `{reference}` the name of the stored sweep of a correlated slice (none otherwise), `{edits}`
  (always none: a slice applies no trace edits), and `{date}` and `{clock}` the time of writing. A token with no value (the shot log has
  no source line, the file has no index or serial) means the template is not used for the file:
  the header is the one a slice writes without a template, and Messages says why and names
  that header. The two
  lines about the slice are still written, on the cards after the template's last non-empty
  line; when they do not both fit in the cards the template leaves free (it may use 38), they are
  left out and Messages says so: no line of the template is ever overwritten. The set's fields
  are written into the binary file header and nothing else of it changes; a field the SEG-Y
  revision (2.1) cannot hold is left out with a note, and a template or set the library refuses
  to write is dropped with its reason, the file being written without it. A SEG-D output uses
  neither, and the boxes are not shown for it.
- **What the output keeps of a SEG-D recording's headers.** When the recording is SEG-D, the
  format is SEG-D, the headers can be copied, the start is 0 and correlation is off,
  the file is written in the recording's own revision (Rev
  2.1, say, not Rev 3) and its headers are the recording's: the general and extended headers,
  the channel sets with their filter and gain fields, and each trace's header blocks, a
  manufacturer's own among
  them, taken from the segment that holds the first sample of the shot's window (the first
  segment the window reads, when it starts in a gap or before the recording). What changes is
  what belongs to the slice: the file number (the log's, else 1 to the number of shots), the
  record time, the trace number (one per component, the same in every record: the trace number,
  not the trace's place in the record, tells the components apart, as a component whose segment
  is missing comes from a later segment and so later in its record), the time of the first
  sample in a Rev 3 trace's timestamp block (with the first timing word and the sample skew,
  which readers add to it, set to 0), the start time and the trigger time in a vendor
  block, when a vendor header map names them (`firstSampleTime` and `triggerTime`, in "us GPS"
  or "us UTC"), and the source line and point where the revision has a place for them (Rev 2:
  the source header; its coordinates have none). Messages says what was rewritten, in how many
  traces, and what has no place. The trigger time becomes the time of the slice's first sample,
  like the start time: if the recording's trigger was some time before or after its first
  sample, that gap is not kept. A trigger field the map gives no unit is set only when, in the
  recording, it held the same value as the start time in the same form; otherwise it keeps the
  recording's value, and Messages counts those traces. A record begins at the shot. Its
  time is the first sample's less the start time of its channel set (0 in most recordings), so
  a reader that adds the set's start finds the first sample there, and a Rev 3 trace's time
  stamp holds its first sample's time. When the channel sets of a record start at different
  times, the record's time goes by the earliest, and Messages says so. A Rev 2 record holds
  whole seconds only, so its reader shows the second its time falls in, and the vendor start
  time carries the exact instant. A trace no segment reaches is written as zeros and marked
  dead. Survey positions and moved receivers are not written: the headers are the recording's.
  The samples are written as 32-bit floats whatever the recording's sample format, and Messages
  names a format that is not 32-bit float. A recording the writer cannot copy (several records,
  multiplexed data, Rev 3 extended recording mode, Rev 3 relative time, or Rev 3 traces that
  state their own shot's time) and any SEG-Y recording or SEG-Y output build their headers
  from the options and the log instead, as Rev 3 for SEG-D. For a SEG-D recording, the Format
  entry reads "SEG-D Rev 3" and the result gives the reason, including when slicing a folder.
  A Rev 3 trace states its own shot when it has a Timestamp
  and an Additional Source Info block and its channel set starts at 0: the slice cannot give
  such a trace its shot's time without rewriting what the recorder said of the source. The
  Format entry goes by the first trace of each channel set, the slice by every trace it reads.
  For a Rev 3 record that uses relative time, the slice builds absolute-time headers from the
  shot log when it can place the samples on that clock, for example using vendor start times.
  A shot the writer refuses is left out and named in Messages; the others are written.
- **A start other than 0 and a SEG-D recording's headers.** The copied headers cannot state a
  start other than the shot: the shot would be drawn off 0 ms. So a SEG-D slice of a SEG-D
  recording with such a start builds its headers from the options and the log, as Rev 3, and the
  shot is at 0 ms. The recording's extended header, its channel sets' filter and gain
  fields and the manufacturer's header blocks are then not in the file. The window says so
  under **Format** for a file and above **Slice the folder** for SEG-D recordings in a folder.
  If the recording itself prevents copying, Messages gives that reason first.

When a vendor header map names each trace's start time (see `vendormaps/README.md`), the slice
reads the segments' start times from the trace headers and says so in Messages. A trace
without the field is left out and counted; a recording that crosses a leap second shows a
one-second overlap between the segments either side, because each segment's GPS time is
converted to UTC at its own instant. When no vendor map supplies start times for the
recording, a SEG-D Rev 3 Timestamp can give the first sample's time directly. Slicing can
place a trace at that time even when its delay from the source event is unknown. The window
reads the file the same way, in a job, before it sums up. While it does, it says the recording
is being read and **Slice** is dim.

## Where the recording does not fit the shots

Messages reports what the slice found, after the file is written.

- **A record that starts outside the recording.** A start the alignment places on the first
  sample is written. A start before that, or one the alignment places on the sample after the
  last (with **Nearest sample**, a start in the last half sample), is not written. Messages
  counts those shots and names the first few ("2 shots
  are not written (its record does not start inside a recording): file 11, file 13."). A window
  that starts inside and runs past the end is still written, zero-padded, with the missing
  samples counted as gaps. When no shot starts inside, the slice writes no file and ends with
  "the start of no shot's record is inside this recording."
- **Segments that overlap.** Where two segments of one component cover the same time, the
  data are written once. The later segment, by start time, supplies the overlapped samples;
  the earlier one supplies the time up to the later one's start. The same file always slices
  the same way. The samples are not blended. When both are read, their
  overlapping samples are compared; Messages says how many overlaps it compared, how many
  match and how many differ, and names the segments of those that differ ("source traces 3
  and 4"). A difference means the two segments disagree about the same moment, which points to a
  timing fault in the recording, not to a duplicate. Overlaps no record needed are counted too, and overlaps that
  could not be read are said to be not compared.
- **Segments off the sample grid.** A segment that starts a fraction of a sample off the
  grid of the one before it is named, with the fraction.
- **Gaps.** Time no segment covers is written as zeros, and Messages gives how many output
  samples fall in gaps.
- **Samples that cannot be read** are written as zeros too, and Messages counts them and
  the shots they are in. A file that is cut short, or a drive that fails, stops the slice
  instead.

## Correlated

A vibrator recording is usually correlated after it is cut: first this slice, then
**File > Output...** with **Correlated** on the sliced file (see
[Correlate](correlate.md#write-the-correlated-data-the-correlated-tick)). The tick **Correlated
with the project's reference** does both in one step and writes one file: each shot's record is
correlated with the sweep before it is written, and the file holds the listen time only.

The tick is usable when the project's chosen reference (**Project > References**) is a **stored
sweep**. It is dim, and its tooltip says why, when

- no reference is chosen, or the reference file is missing or cannot be read;
- the project's reference is a **trace of each record**: a recording has no trace for each shot, so choose the project's reference;
- the start is other than 0 ms;
- the record length is not longer than the sweep (the record must be the sweep plus the listen
  time you want; the tooltip gives both lengths);
- the sweep is sampled at another interval than the recording (the tooltip gives both).

A tick that stays on while one of these causes holds is not honoured silently: **Slice** and
**Slice the folder** are dim with the sentence, nothing is written, and the tick can be cleared to
slice without correlating. The window start of a correlated slice is zero: the record begins at
the shot.

Ticked, the window says the listen time that will be written (the record length less the
sweep's) and the sweep's name; the size estimate follows. The tick is remembered, and applies to
a slice of one file and to a slice of a folder (a recording a folder run cannot correlate, for
one of the reasons above, is refused with that sentence and the others go on).

What is written is what the two steps write: the same 32-bit float samples bit for bit, the same
sample count and interval, delay and times, record numbers and source fields, and in SEG-Y the
trace header's correlated flag set to yes, as the Output window writes them. Gaps in the
recording and the zero padding of a window past its end are correlated as they are (zeros) and
counted as before. A dead trace is written as zeros. Slicing writes only the recording's
components, so the Output window's auxiliary trace marks for correlation do not apply.

The default SEG-Y text header of a one-step correlated slice names the recording and shot log
and gives the sweep name and listen length in samples. With two steps, Output's own provenance
cards come first. They name the sliced file as the source and give the trace edits, the reference
used and the viewSEG version. The slice's original text cards follow as space permits.
When the slice stores a joined or moved receiver position in a trace header, the default header
also has the card `POSITIONS: from the project's survey` after those provenance cards; a slice
that keeps the recording's own positions has none. See [the text header](text-header.md).

In SEG-D, the one-step external header carries one line more than the two-step header, naming
the sweep and the listen length. With the tick on, a **SEG-D recording's headers are built from
the options** because the output records have a different length. Messages says so.

## The file, and what is never replaced

A slice is not started only when even the smallest size it may take needs more than the
folder has free. A size worked out from the options is that size. A SEG-D slice that keeps
the recording's headers is known to within 5% either way, and is not started only when even
the low end of that range exceeds what is free. Nothing is written, not even a part file,
and Messages names the folder: "Not done: it needs <size> and the folder <folder> has
<free> free." A size known only to within 5% says "needs about". The size is the one the
window already shows.

The file is first written next to its destination as `<name>.part-` and twelve letters or
digits. When the slice is whole, it is renamed to the name you gave. A cancelled or failed slice
removes the part file, and says whether that worked. A file that already exists is never
replaced: the slice ends at once with "The destination already exists." If the name is
taken while the slice is running, the output is left under the part file's name and the window
tells you so. The recording, and every other file, is left as it was.
