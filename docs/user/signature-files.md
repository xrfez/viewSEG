# Vibrator signature files (`.dat` and `.vib`)

viewSEG opens one signature file of a vibrator controller, of either kind, like any other file:
File > Open, a click in the Files list, a drop, the command line or a recent file. The kind is
told from the file's first bytes, not its extension. Nothing is written: the file is decoded in
memory and shown in the Seismic window with Aux on.

## A `.dat`

Four traces, one record (the file number), 1 ms between samples (assumed: the file does not state
its interval):

1. the reference;
2. the reaction-mass force channel;
3. the baseplate force channel;
4. the controller's ground force, the plain sum of 2 and 3.

The samples are raw counts, exactly as recorded: no sign is changed. A recording that was
stopped opens with the samples it holds and a warning in Messages ("the recording stopped after
2.538 s of 12.000 s ... Shown as recorded"); it has no QC record.

## A `.vib`

One record (the file counter in its name), 0.5 ms between samples (assumed).
With usable baseplate and reaction-mass weights, the record has thirteen traces.

| # | Trace |
|---:|---|
| 1 | reference |
| 2, 3 | reaction-mass and baseplate acceleration, set B |
| 4 | ground force from set B, computed |
| 5, 6 | reaction-mass and baseplate acceleration, set A |
| 7 | ground force from set A, computed |
| 8-11 | torque-motor current, valve displacement, mass displacement, drive output (probable) |
| 12, 13 | the two per-cycle values |

Set B is the set the `.dat` file records, so traces 1 to 4 are the same roles as a `.dat`'s. Set A
is the set the controller's QC report follows (probable). A ground force here is computed: the
baseplate weight times the baseplate acceleration plus the reaction-mass weight times the
reaction-mass acceleration, with the weights in the file's header (pound-counts). It is an
estimate. A weight of exactly 1,000,000 lb is still used.

When the header's baseplate or reaction-mass weight is unusable (non-finite, zero, negative, or
above 1,000,000 lb), the file still opens. The Seismic window shows the eleven recorded
traces in the same order, omitting both computed ground forces. The opening message and
the force note name the unavailable weight.

Time zero is the trigger the program finds in the reference (a linear-sweep fit, to a few
thousandths of a frame). With no fit (a pulse, a sweep that is not linear) time zero is the first
frame, and Properties says so. The clock time is the second the recording began; the trigger
time to the nanosecond is in the `.dat` of the same sweep.

## A folder of sweeps

The Files window lists signature files with the SEG-Y and SEG-D ones, and reads each file's header
(never a sample) for these columns, which are there while the folder holds a signature file:

| Column | Says |
|---|---|
| Trigger (UTC) | a `.dat`'s trigger, `2001-02-03 04:05:06.789` (the nanoseconds are in the tooltip); a `.vib` with its `.dat` found, the `.dat`'s; a `.vib` alone, `began 04:05:06` in the muted colour (a `.vib` states only the second its recording began) |
| Controller | the serial, four digits: from the file (a `.dat`), or from the `.dat` of the sweep (a `.vib` file does not hold it: empty for a `.vib` with no `.dat` found) |
| Vibrator | the vibrator ID of the QC record (from the `.dat`) |
| Line, Station, Shot, Sweep id | a `.dat`'s, empty where the file gives 0 |
| Length | the samples at the interval in force |
| State | `stopped 2.5 s` (a `.dat` that stopped; the tooltip says how many blocks it holds of those its header announces), `pulse`, `cut short` (a `.vib` that ends inside a frame), or the reason a file cannot be shown |
| Pair | `.vib` on a `.dat` row, `.dat` on a `.vib` row |
| Force avg %, THD max %, Limits | the controller's QC numbers; the tripped limit letters are in the warning colour. Their meanings are probable only (T torque motor, M mass displacement, V valve displacement, F force: deduced from the controller's channels, not confirmed; R is not known) |

Trigger, Controller and Vibrator are shown; the others are in the column chooser (right-click a
header). A folder of signature files alone starts sorted by Trigger, so a sweep's `.vib` (which
began 0.2 to 1.5 s before its trigger) lies just before its `.dat`. The Controller and Vibrator
drop-downs above the table show one controller's or one vibrator's sweeps; they combine with the
name filter. A choice kept in the layout stays in its drop-down, showing the number and All,
even when the folder has no signature file or Signature files is off; the program does not
clear it. When a name filter, a controller or a vibrator hides rows, the status line names
each one ("12 seismic files, 0 shown: name "shot-a", controller 4711, vibrator 3"). **Signature
files** (a tick beside Include subfolders, on by default, kept in the settings) turns the
signature rows away: they are left out of the table, the arrow keys and
Follow the latest, and the status line counts them ("11 signature files not listed (Signature
files is off)"); the folder is not scanned again. An explicit open always works.

Stepping goes file to file in the table's order and filters: the arrow keys in Files, and Page
Down and Page Up in the Seismic window, which show a sweep's record and so step to the next or
previous file at the end. "Prepare the next file" decodes the next sweep in the background.

**Follow the latest** treats a newest sweep by its trigger, not the file's modification time. A
file still being written is not shown yet. A `.dat` that stopped never completes: it is shown,
flagged, once a newer `.dat` of the same controller is listed, or after it has stayed as it is for
15 s. A click in Files always shows a file at once.

## The other file of a sweep

A `.dat` and the `.vib` of the same sweep are paired by time: the `.dat`'s trigger lies 0.2 to 1.5 s
after the second the `.vib` began; when several `.dat` files fit, the one of the controller whose
serial is the number of the folder two levels above the `.vib` (`<serial>/<date>/`). That number
is used for this choice only: it is never shown as the `.vib`'s controller. File names are never
used. One `.dat` pairs with at most one
`.vib`. A listing pairs what it holds (Include subfolders from the controller's folder lists both
kinds of `<serial>/<date>/`). The Seismic window's menu, File and the Summary's Pair line offer
**Open the .vib of this sweep** (on a `.dat`) and **Open the .dat of this sweep** (on a `.vib`),
which show the partner in the same window; the partner's own offer leads back. With the partner
not listed, a background search looks in the file's folder and the controller's folder and its
subfolders (at most 5000 files); when it finds none, Messages says where it looked.

A `.vib` opened with its `.dat` known takes the `.dat`'s trigger time as its clock time (when a
trigger is found in its reference), and its controller and vibrator ID; Properties says so. A
`.vib` with no `.dat` has no controller: Properties says "not in the file", and an output name
that asks for the controller is refused.

## Reopen with options

File > Reopen with options offers a signature file its own options: the **sample interval**
(1000 us for a `.dat`, 500 us for a `.vib`, assumed), for a `.dat` "this unit's force channels are
wired the other way round" (the second and third channels change places; the trace codes stay 21,
18, 19, 20, so the roles follow the data), and for a `.vib` "t = 0 at the first frame" (for when
the estimated trigger is wrong). **Use these for every .dat file of this listing** applies them
to every file of that kind shown from the list, for this run only. The SEG-Y and SEG-D options
are not shown, and an agent's reopen with them is refused.

The initial interval text keeps fractional microseconds and omits a trailing `.0` for a whole
interval.

## Writing one out

**File > Output...** writes an open signature file like any other open file. As SEG-Y, the file
on disk matches the image in memory, including the file's own header block. As SEG-D, with none
of the boxes that change samples or which traces are written turned on, that header block and
the channel types are kept too. With one of those boxes on (a polarity reversal, a dropped
trace, a filter, processing, a time shift, or a sort), the header block is not carried, and the
result says so: "The signature file's own header block is not carried when traces are changed."
When a survey join has filled positions into the open file's keys, the notes also say those
positions are not written: "Survey positions joined to this file are not written: the file's own
header block is kept."

## What it says

The Headers window's Summary has a "Signature file" section (and, for a `.dat`, the controller's
QC); its File headers tab starts with the file's own fields and bytes (".dat file" or ".vib file"),
then the SEG-Y it is decoded into, labelled "(in memory)". A `.vib` of another kind, an empty file
and a file that breaks its format are refused in words.

## The Vibrator window on a signature file

Under the verdict one strip of buttons (Roles, Limits..., Details, the settings
wheel and Freeze) holds the controls; the wheel's popover has headed groups, only those that apply to the
file (a signature file asks for no masses: its channels are forces already, or the file's own
weights are used; see "Which ground force the window uses" below). A finding a group holds is also told in words under the verdict, and the wheel
carries a warning sign.

- **The project's vibrator QC configuration.** With a project open, what you set in this
  window is kept in the project as the vibrator QC profile, as you set it, with no button:
  the limits, the statistics window, the harmonics, the accelerometer set, a typed 100 % force
  and drive level, the top frequency typed for the reference, and the name of the file you were
  looking at. The force scale comes from Settings. If the scale changes while a job holds the
  signature file, the window says “These numbers use the previous force scale.” It updates the
  numbers when the file is free. This also applies to frozen Vibrator windows with the file
  still open, and when the same file is reopened before the new numbers arrive.
  The reference is the project's chosen one. The profile keeps the settings you change in each
  window, so a second window cannot wipe what the first one set. A window opened on a file starts
  from the profile, and Messages says once what changed. Nothing read from the file is copied. The
  folder QC judges each file as a window opened on that file would: with the profile, the
  ground force polarity chosen for the file's layout, the top frequency typed for its layout
  (against the recorded reference) or the one the project keeps for the stored reference now
  (typed in any Vibrator window on it, a SEG-Y one's too) and the options the file opens with (Reopen with options,
  for one file or for every file of its kind in the listing).
- **Limits on a sweep.** With a project open, changing or clearing a QC limit, or changing the
  QC window, in a `.dat`, `.vib` or converter SEG-Y window updates the project's profile,
  creating it when needed. **Reset options** there gives the project all the built-in limits
  and the built-in QC window, also when the window had them already. Other open Vibrator windows
  keep their own limits. **Limits...** lists differing project values below the boxes, such as
  "The project judges with Peak phase ≤ 31°." Choose **Use this window's** to copy every limit
  and the QC window to the project. This works when a sweep window shows Ref and GF alone or
  is still awaiting a trace. Once the sweep file closes, **Limits...** says the limits belong
  to the window.
  **View > Grids > Vibrator QC**
  uses the profile's limits, statistics window and harmonics for both SEG-Y-only and mixed
  folders. A new converter SEG-Y window opens with your remembered settings. Its folder
  row says "Judged with the project's QC profile limits; a window on this file opens with its
  own remembered limits" if those settings differ from the profile's. With no project open, a
  limit you edit is remembered in your settings. An agent's plot edit is temporary.
  In a project with no profile yet, Vibrator QC says what to do: open any sweep in
  **View > Analysis > Vibrator signature**, choose **Limits...** and change Average phase or
  another of the first six limits.
- **Job weights.** The wheel's *Job weights (vibrator QC)* group holds the hold-down, baseplate
  and reaction-mass weights of the job. The boxes show kg or lb according to the Units setting.
  The project stores the weights in kilograms. The boxes are inactive without a project.
  Folder QC compares these weights with each `.vib` header's weights and never applies them.
  If you enter a job hold-down weight and the header's weight is unusable (NaN, infinite, or
  above 1,000,000 lb in magnitude), QC reports `hold-down weight unavailable (job: <weight>)`.
  The finding quotes the job weight as shown in the box when QC runs. A paired `.dat` also
  shows the weight findings of its judged `.vib`.
- **Which sweep this is.** A line at the top of the window gives the trigger time in UTC to
  the millisecond, the controller and the vibrator, and, only when the file gives them, the
  line and station and the shot and sweep ids (a point is never derived from the GPS position).
  A `.vib` with its `.dat` takes the `.dat`'s trigger; a `.vib` alone says "began HH:MM:SS UTC".
  The window's title carries the time of day. A click on the line (or its copy icon) copies it as
  one line of text with the file name, a tripped limit and the verdict.
- **Limits the controller tripped.** The controller's table shows the tripped letters with
  probable meanings (T torque motor, M mass displacement, V valve displacement, F force), which
  are deduced from the controller's channels and not confirmed; R's meaning is not known. A
  tripped letter is a finding: "The controller tripped: M (mass displacement, probable)" stays
  under the verdict.

The window takes the roles from the trace codes. The reference is 21. A `.dat` and set B of a
`.vib` use 18 for reaction mass, 19 for baseplate and 20 for ground force. Set A uses 258,
257 and 267 respectively. Without the two computed ground forces, trace 4 is set A's
reaction-mass acceleration. Neither set has a ground-force role. The trace pickers are
read-only. You can choose the polarity.

## Which ground force the window uses

In the settings wheel, **Ground force** has two values, for every file that has a ground-force
trace and the traces of the mass and the baseplate (an ordinary SEG-Y, the external converter's
SEG-Y from a signature file, a `.dat`, a `.vib`):

- **In the record**: the trace coded as ground force, as it is. This is what every file does
  until you choose otherwise.
- **Made from mass and baseplate**: the window forms the ground force itself from the two
  traces, `Mr x M + Mb x B`. Its plots, numbers, table, verdict and exports then all use that one;
  the other is still drawn as a second curve under Details. The choice is remembered with the
  roles for the file layout, and in a project it is the vibrator QC profile's, which the folder
  QC follows.

In a project the weights typed for a converter's file (with the choice and the made signal's
100 % force) are **one set for the project**, as a line beside the boxes says: the folder QC uses
them and a new window of a converter's file opens with them. They are not kept per vibrator (use
another project, or change them, for another set). The two weights are one pair: a window that
changes one keeps the other as the project holds it (another window may have changed it) and
then shows the pair kept. Other open windows keep their weights until they edit one.
Setting, typing or clearing the made signal's 100 % force updates every open converter
window immediately, including frozen windows. Each keeps its own target.
The folder QC judges each file on the Ground force choice remembered for its layout, as a window on
it does (a converter's file chosen made and a `.dat` left in the record are each judged so); a
file of a layout with no choice of its own is judged on the recorded ground force, as a window on
it is (`.dat` and `.vib` files included). The made signal's weights and its own 100 % force go
with every file whichever choice was made. When a converter's window makes
the project's first profile, the profile takes that window's limits, statistics window and
harmonics as it shows them. The 100 % force of the recorded ground force and the drive level
stay with the user's settings. Later edits to the limits, QC window, judge, masses or made signal's
100 % force update those fields in the profile. When the profile keeps 100 % forces for more
than one vibrator and the ground force is made, one line in the window, and one above the folder
QC's rows, says that the made signal uses that one set for every vibrator.

What the two traces are decides the weights, so the window treats each kind of file its own way:

| File | What M and B are | "Made from mass and baseplate" |
|---|---|---|
| An ordinary SEG-Y | accelerations of the reaction mass and the baseplate | `Mr x M + Mb x B` with the masses typed in the Masses group (the old behaviour of the window) |
| The external converter's SEG-Y (traces coded 21, 19, 18, 20) | each force channel, mean removed and divided by its own weight, so acceleration-like | the same sum with the two **weights** typed as the masses: they undo the converter's scaling. With the weights typed exactly, the result is the true ground force minus a constant offset (the two channels' means, which the converter removed); a constant factor appears only when the weights are in another unit than the converter's |
| A `.dat` | forces already, weighted by the controller | their plain sum, with no mass applied (typed masses are never used here): the same curve as the file's own ground-force trace |
| A `.vib` | accelerations | the file's own weights from its header times the two accelerations: the same curve as the file's computed ground force |

In a converter file the fourth trace (hold-down weight times the sum of the two channels with
equal weights) is **not** the ground force: it adds two accelerations as if both had the same
weight, and on a poorly coupled sweep it hardly resembles the true one. Choose **Made from mass
and baseplate** and type the file's reaction-mass and baseplate weights to judge the real thing.
The converter codes its two channels the other way round from a `.dat`: the trace coded 19 is the
reaction mass's channel and the one coded 18 the baseplate's. For this layout only, the window opens with
the reaction mass on the trace coded 19 and the baseplate on the one coded 18 (the other way
round from the codes' usual meaning), so no swap is needed; the Masses group says which trace
each mass multiplies (trace number and code), and **Swap mass and baseplate** in Roles still
works and is remembered for the file layout. The role pickers are free for these files. When
the ground force is made and the two weights on the other traces follow the reference clearly
better (a mean phase more than 20° lower), a line says so and nothing is swapped. No such line
does not prove the order is right: when the two channels are nearly in phase with each other,
both orders give much the same phase and the check cannot tell them apart. The folder QC judges a converter's file on the roles the window takes for its layout, a swap
included, and its row carries the same word when the other order fits the reference clearly
better. Its recorded ground force is in the converter's own unit, so it is judged with the 100 %
force and drive level a Vibrator window on a SEG-Y file opens with (the ones last typed on such a
window), never with the signature files' 100 % force: with none typed its force limits are not
judged, and the row says why.

For a `.dat` or a `.vib` with computed ground force, both choices give the same ground force.
If a file has a ground-force trace but lacks the traces or masses needed to make one, the
window explains why it uses the ground force in the record.

**A `.vib` without computed ground force has no fallback.** On either set, the Vibrator
window names the unavailable weight in place of the plots and verdict. Folder QC reports
the same problem for that file and gives no verdict. You can still inspect the recorded
traces in the Seismic window.

Each plot has a legend in one row across the top. Click a legend entry to hide or show its curve.
The fitted y axis leaves room above the highest value so the legend stays clear of the curves.

**Two peaks, and what each says.** The average force is read from the fundamental, in % of the
target, which is judged, and beside it in its unit and in % of the 100 % force ("Average force
(% of target)": "201 % (15970 lbf, 121 % of 100 %)"). The
peak force limit stays on the raw envelope's peak (the fundamental with its harmonics), and the
fundamental's own peak is shown beside it, both in % of the 100 % force and named apart ("peak
force (with harmonics)", "peak fundamental force"); the Force plot's legend says which curve is
which. The fundamental says whether the drive level is at target; a raw peak well above it points
at distortion or decoupling. The fundamental's peak decides nothing.

**Where the 100 % force comes from.** Beside its box a note says whether it was typed, or set
from a sweep (on which file, which vibrator's sweep and at which target force: "set on a.dat
(vibrator 12) at target 60 %"), or taken from the project's QC profile. "Set
from this sweep" waits until a target is typed. Each ground force has its own source. A 100 %
force changes only when you type it or press "Set from this sweep": a target changed or
cleared afterwards leaves both values and their sources. When the target typed now is not the
one a value was set at, a line under the box says so ("The 100 % force was set at target 60 %
and stays as it is. For the 50 % typed now, press Set from this sweep again."): the average
force is then judged against the new target on the old scale, so press the button again when
this sweep was driven at the new target. Folder QC uses a 100 % target when a 100 % force is
available and the target is empty. Set the full-scale force once on a
high-force sweep and every later sweep is read against it, so a low-force sweep simply reads low.
There is **one 100 % force for the project**, kept in its QC profile and used for every vibrator,
in every window and in the folder QC: "Set from this sweep" sets it for all of them, whichever
vibrator's sweep is shown, and every Vibrator window open on a sweep takes it at once (a frozen
one too: freezing keeps the sweep shown, not the project's settings). A project with different vibrators needs it set again for each, or
another project for each; the program does not keep a value per vibrator. The value keeps the
unit (and, for pound-counts, the accelerometer set) it was given in, so one set in counts before
the force scale was given is converted exactly with the scale for the window and the folder QC,
and one set in newtons is not read as counts when the scale is taken away (the force is then not
judged, and says to set it again). A project saved by a version that kept a value per vibrator
reads as one value when it kept one, or when all of its values agree; when they differ the
project has none, Messages and the window say "This project kept different 100 % forces for
vibrators 11 and 12; it now keeps one: set it again from a sweep.", and the force is not judged
until you set it (the old values stay in the project's document until then). With no project
open, the one value is kept for the run only (never saved). If the file carries the controller's own average force
and it differs from the target you typed by more than 10 percentage points when you press Set from
this sweep, the value is set all the same and a line under the box (and Messages) says what a
sweep at the target would then read. The force in pounds (the force scale) is under **Advanced:
force in pounds**, closed at first: only for those who know the electronics' calibration.
The mass and weight boxes show kg or lb, as the Units setting says. The kg | lb toggle follows
the masses on SEG-Y and Job weights on a .dat or .vib.

**The 100 % force.** The force limits are percent of a 100 % force in the unit of the signal
judged: the recorded ground force's in counts (or newtons with your scale), the made one's in
weight times the traces' unit. The box shows and stores the one for the choice made and its unit
is said next to it. Changing the choice never reuses the other value: when the one needed is
not set, the force limits read "not judged" and say which box to fill. A `.dat` and a `.vib`
share one value (same unit, same curve).

- **Against the plan, or against its own recorded reference.** The vibrator window asks whether the vibrator
  did what it should, not only what its recorded reference said. With the project's reference chosen (the plan),
  the file's recorded reference is measured against it after the same alignment and judged with the
  same two phase limits as the ground force. The recorded reference must also be the project's
  reference: cut to the reference's own times (its start through its last sample), the same
  number of samples in that range and the same sample rate. Each count and rate identifies its
  source by file and trace for a stored sweep or by reference name for a generated sweep.
  A generated sweep and a stored file are cut the same way, by their own
  length. A listen time stored with the reference is part of that length, so a recorded reference that ends
  before it fails. They must also be nearly the same signal: amplitudes are matched first, so a
  louder or quieter recorded reference of the same sweep passes, and the RMS of what remains is at most 1 %
  of the signal (Same sweep ≤, in the limits; you can change it; empty keeps the previous
  value, and a value not above zero is refused and the previous value stays). A taper of
  another length, a phase that is not the
  plan's, or an end frequency 1 Hz off is over that, and the limits table shows the measured
  difference against the limit. The explanation and the limits row use the same displayed
  percentages. When rounding would make a difference over the limit read the same as the limit, its
  percentage is shown to four decimals ("1.0000 %" against "1 %"). Before that difference, the recorded reference is lined up
  with the project's reference by the delay the program measures, fractions of a sample
  included. On identical signals that start on time the measurement errs by
  less than 0.00001 samples, and a measured delay below 0.01 samples is said and judged as
  0, so an on-time sweep never fails on measuring noise. A delay of about a hundred samples
  is measured to within 0.02 samples. When the sweeps are the same, the row
  says the measured delay, including 0. When they differ, it does not: a delay between two
  different sweeps is not a start time. A match that is not clear, or a peak at the edge of the search, is not a
  measured delay: the record fails. The same-sweep row fails and the verdict is one
  sentence: the recorded reference does not match the project's reference within the search range
  (2 s, or less when the traces are shorter): the sweep did not start at the planned
  time, or it is not the planned sweep. Nothing else is computed or shown against the
  project's reference: no phase, force or distortion numbers, no "lie past the end", no
  judged window, no stored-reference curves in the tables. The plots still draw the recorded
  signals. The controller's own numbers, the lengths and the sample rate stay.
  Delay ≤, in samples, beside Same sweep ≤, is the largest late or early start that is
  matched, one threshold for every file. 0, the default, accepts none. Empty and a negative
  value are refused and the previous value stays. Within the threshold the two are lined up
  and the verdict says so once ("after lining up by 115 ms"), not on a zero delay. Above the
  threshold, when the sweeps are the same, the row and the record fail, and the verdict
  leads with "the sweep started 115 ms late" or "early" before any other reason; the other
  rows are still judged after lining up and say so. Samples shifted in at an end are left
  out of the comparison, and the
  row says how many, and only when the sweeps are the same. Opposite polarity is named and fails;
  nothing is reversed to make them match, and the delay is not said. Rounding to the file's sample format does not.
  A recorded reference that is not the plan fails the file. When the sweeps differ, the verdict leads
  with "the recorded reference is not the project's reference sweep" and names how the two
  differ (the difference, and each one's frequencies and length). No delay is said: not
  earlier or later, not samples left out, not "the delay is", not "after lining up". The
  record does not fail on the delay, and the verdict does not say "the sweep started"
  early or late. That lead is only when the sweeps are the same and the delay is over the threshold.
  A sweep that differs only a little (an end frequency 2 Hz off) can also give no clear
  match with the project's reference: that record fails with the one no-clear-match
  sentence instead, as a sweep that starts seconds late does.
  The limits table has a failed
  row for it ("recorded reference to the plan: the same
  sweep"). Traces that stop while the sweep still runs pass on the part recorded (below) only
  when the recorded reference itself is the plan. A recorded
  reference that is the plan's sweep with its sign reversed (average phase
  to the plan within the average phase limit of 180°) is said as such, "the recorded reference is
  the project's reference sweep with opposite polarity (average phase N°)", N near 180°:
  a finding, nothing is reversed, the delay is not said, and the file still
  fails. The limits table adds the recorded reference's
  two rows ("recorded reference to the plan") and the ground force's phase to the recorded reference ("not judged": what the vibrator did
  against what it was told). The phase plot draws the ground force against the recorded
  reference and, when the references line up, against the project's reference; the frequency
  plot the recorded reference and the ground force, and the project's reference when they line up. When the file's traces end before the reference
  sweep, the verdict says how much was not judged and a pass reads "pass on the part recorded
  (N % of the reference sweep)", N the share of the sweep judged. Less than half of the sweep
  is no pass: the verdict reads "not judged: only N % of the reference sweep is in this file's
  traces (a pass needs half of it)", the limits measured on that part still listed, and the
  folder QC counts the file as not judged. A reference longer only by listen time after its
  sweep is no difference. Against the recorded reference (no project's reference chosen, the project's reference
  switched off, or a reference that is a trace of each record), every verdict says "judged
  against the recorded reference: this shows the vibrator followed the recorded reference,
  not that the recorded reference is the planned sweep". The folder QC says the same on each row, and counts those files apart.
- **The ground force against the reference.** A line under the verdict says how the ground force
  stands to the reference over the judged part, as recorded: "opposite" with its mean phase in
  degrees, "in phase", "neither in phase nor opposite", or "unclear" when it follows the
  reference weakly (little drive, a pulse). Only finite phase readings count. With fewer than
  eight such readings, or when phases cancel, the line says "unclear" and gives no mean phase.
  Nothing is changed or corrected. When it is opposite the line ends with **Roles...**, which
  opens the roles at the GF row. If you want the analysis to take the ground force the other way
  round, choose **reversed** in the GF polarity (the one
  place to reverse the ground force; M's and B's polarity are greyed on these files): it affects the analysis only (the
  samples and the file stay as recorded), is remembered for
  this file layout in the project, and is said in the
  roles' notes ("GF reversed for the analysis: your choice") and in the polarity line. The
  folder QC judges every file of that layout the same way, and its row's polarity line says so
  too. **as recorded** takes it back. Automatic polarity is not offered for a signature file. For a `.dat`
  that stores the controller's own correlation, the line also says where its peak at lag 0 lies
  and, when the ground force is opposite and that peak is negative, that the controller counts the
  same relation as in phase.
- **Accelerometer set (a `.vib`).** Set B is the default: the set the `.dat` file records. Set A
  (traces 5 to 7) is the set the controller's QC report follows, probably. A writable project
  stores the choice on the vibrator QC profile, and the next `.vib` opens with it: a window
  opened on any `.vib` without settings given (from the menu) holds that set's traces, with the
  roles from their codes. With no project it is not stored.
- **Force units.** The ground force is in counts (a `.dat`) or pound-counts (a `.vib`) until you
  give a scale in the settings wheel (Force): counts per lbf for a `.dat`, the accelerometer constant for
  a `.vib` (with the header's sensitivity of the set judged). The force then reads in newtons
  (pounds-force with the Units setting), for the display and the verdict only; the samples stay as
  recorded. The scale is a local setting and ships with nothing. With a scale, the 100 % force
  is the controller's target force (a `.dat`, once you have typed the drive level in this window)
   or the header's hold-down weight (a `.vib`), unless you typed one. A hold-down the window
   cannot show as a number gives no 100 % force; the note says unavailable.
- **The drive level (Target force %).** Select a trace of the sweep to enable this box and
  the **100 % force =** box. On a
  signature file's window the box is empty until you type the level the sweep was set to or
  the project supplies it. What you type is kept in the
  project's QC profile, for the next sweep in this window and for the next window. With an empty
  box, the limits take 100, and Set from this sweep is not active. The window keeps its drive across a restart, separately from your SEG-Y defaults.
  **Reset options** and clearing the box empty it again.
- **The controller's QC beside this window's.** A table gives the controller's force, THD and
  phase numbers and the limits it tripped next to this window's; a `.vib` shows its `.dat`'s
  (when the pair is known), headed "from the .dat of this sweep". The controller's force numbers are % of the hold-down weight, and this window's are given
  on that base too (% of the 100 % force, whatever the drive level), compared only when the 100 % force
  comes from the file itself; the THD is defined differently
  by the controller (compare its trend, not its value); the phase compares once the polarity is as
  the controller treats it.
- **The header's weights (a `.vib`).** In the settings wheel, under "Weights from the header", the window shows the hold-down, baseplate and
  reaction-mass weights and the two accelerometer sensitivities the header states. The reference
  scaled to a force depends on the hold-down weight, which differs with the vibrator type the
  controller's electronics are set up for. The same values are given per vibrator across the
  listed folder, with a finding in words when one vibrator's sweeps state different weights, or
  when a single vibrator's weights differ from those the others share (the controller may be set
  up for the wrong vibrator type). When the weights are not all alike and no single odd one can
  be named (two vibrators, three all different, two and two), the finding says how many sets of
  weights the vibrators state and lists each with its vibrators, naming none as odd. A difference
  in the accelerometer sensitivities alone is told in the same way, as sensitivities. Sweeps whose
  vibrator is not known are listed and not compared. It is a finding only: nothing is corrected
  or rescaled. While the sweep has a verdict, the settings wheel flags the finding and includes
  it in its tooltip. When the sweep can no longer be judged, the flag disappears and the tooltip no longer lists the finding.
  The settings wheel, fleet lines and Properties show a header weight as “unavailable” if it is
  non-finite or its magnitude exceeds 1,000,000 lb. A weight of exactly 1,000,000 lb is usable.
  The 100 % force taken from the hold-down uses that judge too: an unavailable hold-down gives
  no 100 % force, and the note says unavailable. Folder QC uses the job weight in the job box's
  unit for both unavailable-weight and mismatch findings, so one run uses one unit system.
  Properties and agent reads quote the header weight in lb as recorded, preserving the precision
  of usable weights. The file table, its clipboard and File headers > Vendor show the raw values.
- **The force note.** The ground-force analysis describes the header weights used to compute
  the ground force. The note uses the same weight limit, and the made-force analysis uses
  only usable weights. If the baseplate or reaction-mass weight is non-finite, zero,
  negative, or above 1,000,000 lb, the file opens without the computed ground force. The
  recorded traces are shown. The open's message and the force note each say in one sentence
  which weight is unavailable. A weight of exactly 1,000,000 lb is still used, and the
  ground force is computed.
- **A typed 100 % force** keeps the unit it was typed in (counts, pound-counts or newtons) and
  belongs to its window. It is converted only from the file's own unit (counts for a `.dat`,
  pound-counts for a `.vib`) to newtons when a scale is given. A value in pound-counts belongs to
  the accelerometer set it was typed on. Any other case is not applied, and the window says so
  ("type it again"): another unit, the other set, or a window that followed from a `.vib` to a
  `.dat` or back. The warning names the current axis unit, including N in Metric and lbf in
  Imperial. The file's own 100 % does not take its place until you clear the box. Reset options
  clears it, with its unit.

## Writing a folder

**File > Output...** lists signature files with the other seismic files. A file that is
not already open is decoded and written as SEG-Y or SEG-D, one file at a time, and then
dropped. A paired `.vib` is named from its `.dat`'s controller, the number Files shows
for it, including one already open before that `.dat` was listed. The folder it is in is
not that number. A `.vib` with no `.dat` has no controller, and a name that asks for one
is refused. The source is not changed. A file that cannot be decoded is a failed row with
the opener's sentence; the rest of the folder is still written. The output name replaces
`.dat` or `.vib` with the output extension. When `a.vib` and `a.dat` would otherwise be
written as one file, each keeps its own extension in the name (`a.vib.sgy`, `a.dat.sgy`),
and the results say so.
