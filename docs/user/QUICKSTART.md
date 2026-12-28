# viewSEG quick start

viewSEG is a viewer for SEG-Y and SEG-D seismic data with quality-control tools. It needs
no installation and no internet connection.

**Status:** early development. The window, the File menu, the file list, the folders
below, and one record on screen as wiggles or greyscale density, with zoom, pan, gain,
sorting, trace highlighting, killing and reversing traces, and a cursor readout, work.

## Start it

1. Unpack the archive anywhere you can write to: your home folder, a project drive or a USB
   stick.
2. Run the program in the unpacked folder:
   - Windows: `viewSEG.exe`;
   - Linux: `./viewSEG`.

It needs a 64-bit PC with AVX2 (Intel from 2013, AMD from 2017) and OpenGL 3.3.

If it cannot start, for example because the graphics driver has no OpenGL 3.3, a message
box says what failed, and the same text is saved as `startup-failure.log` in the logs
folder (`viewSEG --paths` shows where it is).

An error you have not seen is shown in the status bar: the error icon, the newest one's
text and, when there are more, how many (**+2**). It happens when **Messages** is closed, is
a tab behind another, hides errors, or is scrolled away from the error. Hover the line for the whole
text. Click it to bring **Messages** forward at that error. The line goes once the error
has been in sight or you click it, never by itself. Warnings and information do not show
there.

If viewSEG closes unexpectedly on Windows, check **Messages** when you reopen it.
If the runtime saved an error, the warning shows the line naming it and the path to the
[crash file](../windows.md#crash-files) in the logs folder, and to the
[crash dump](../windows.md#crash-dumps) when a fault left one.

If viewSEG closes unexpectedly on Linux, it keeps no crash file and says nothing at the
next start. An error it reports itself goes to the terminal it was started from, if any. When
the system ended it (a fault, such as `Segmentation fault (core dumped)` in the terminal), the
system's crash record holds what happened, where the system keeps one (systemd-coredump):
`coredumpctl list viewSEG` lists those closes, the newest last, and `coredumpctl info viewSEG`
shows the newest, with the stack of every thread (`coredumpctl info <PID>` for another).

Starting viewSEG while a copy that uses the same data folder is already running says that
viewSEG is already running, and ends. That folder is where viewSEG keeps your settings and
what it remembers (`viewSEG --paths` names it as config). A copy with another data folder,
such as one unpacked on a USB stick that can be written to, still starts. `--version`,
`--paths`, `--help` and a call to a running copy still work while one is open.

### Display scale

The status bar shows the scale of the main window. Under Xwayland, viewSEG follows
the desktop scale for each screen, including fractional settings. A scale change
settles briefly before text and detached panels resize. An explicit
`SDL_VIDEO_X11_SCALING_FACTOR` takes priority. If the compositor's scale is
unavailable, viewSEG uses SDL's scale or keeps the last scale it saw for that screen.

**Window > Size** sets how large text, icons and bars are. **Automatic**, the default,
takes the desktop's size for each screen and says beside it the size of the main window's
screen. **100 %** to **200 %** hold that size on every screen, whatever the desktop says,
at once; windows keep their places and sizes, and only what is in them changes. The choice
is kept on this computer with the theme, not in a project. A first window, one with no
saved place, is sized for the chosen size. Physical plot scales (in millimetres) do not
change with it. When the menus no longer fit across the window, **»** at the end of the bar
holds the rest.

### No graphics card, or an old driver (Windows)

A message that viewSEG needs OpenGL 3.3 means that Windows offered viewSEG no OpenGL, or one
that is too old for it. Update the graphics driver first. On a computer without a graphics card,
or with one whose driver cannot be updated, Mesa's software OpenGL makes viewSEG start: it draws
on the processor, so it is slower.

Mesa is another project's work, not part of viewSEG and not in its archive. Our automatic tests
use it.

1. Download the MinGW build, `mesa3d-<version>-release-mingw.7z`, from the releases of the
   project [mesa-dist-win](https://github.com/pal1000/mesa-dist-win/releases) on GitHub. The
   MSVC build holds no OpenGL.
2. Unpack it, and from its `x64` folder copy these files beside `viewSEG.exe`: `opengl32.dll`,
   `libgallium_wgl.dll`, and `libdlclose-skip.dll` and `dxil.dll` where the download has them.
3. Start viewSEG. If it still does not start, set the environment variable `GALLIUM_DRIVER` to
   `llvmpipe` (Mesa's processor renderer, which the tests name) and try again.

To go back to the computer's own OpenGL, delete the copied files.

## Tooltips

Hover over a control to see its help when available. Long tooltip text wraps at a shared
width of 32 times the current font size.

## Open data

**File** menu, or the shortcuts:

| Action | Shortcut |
|---|---|
| Open file... | Ctrl+O |
| Open files... | Ctrl+Shift+O |
| Open folder... | Ctrl+Alt+O |
| Close the file shown | Ctrl+W |
| Quit | Ctrl+Q |

The whole list, including the plot, the map and the tables, is **Help > Keyboard
shortcuts** (F1), and in [Keyboard shortcuts](keyboard-shortcuts.md).

**Right-click any plot and choose Explain.** A popover (Esc closes it) says what
that plot shows, what it is computed from (your filters, the reference, the units), how to
read it and what can mislead. The words for each plot are in
[What each plot tells you](plots.md).

**Project**, between File and Edit, holds this job's folder. **New project...** makes an
empty project, **Open project...** and **Recent projects** open an existing one, and
**Project settings...** opens its window (ticked while it is open). **Close project** returns to the
default project and leaves it open if it is already active.
Open and Recent projects check the destination before restarting. If the check fails,
the reason appears in the status line and the current project stays open.
Click the x at the end of that warning to close it; it returns if a project is refused again,
and Messages keeps the sentence.
New project locks the destination and checks that it is empty before writing the project.
The new project starts with the current window arrangement, when available, and default
window settings such as sort orders and Output choices.
If creation fails, viewSEG removes the files and empty folders it just made while keeping
any lock it acquired. The error names any files or folders that could not be removed.

| At startup, in order | Project opened |
|---|---|
| A project is named with `--project=<folder>` | The named project. Use `--project` alone to select the default. |
| A project folder or its `project.nif` is passed on the command line or dropped at startup | That project. |
| Reopen last project is enabled and there is a saved project | The last project. |
| Otherwise | The default project. |

If the requested project cannot open at startup, viewSEG shows the reason and opens **default**.
It creates the default project in your settings folder if needed. Data files passed or
dropped at startup are listed in the project that opens, and viewSEG shows the first file.
Anything you do while that project is still opening waits and is carried out in it once
it is open. Stopping that open still runs. An agent command sent then is told the project
is opening and is not carried out.
If the default cannot open either, viewSEG shows the reasons in a message box and quits
before showing the main window.

The toolbar under the menu bar groups the file buttons (Open file, Open folder,
Reopen with options and Close file), Undo and Redo, and the plots of the selected
traces. The plot buttons work whenever a file is open. With no trace selected, the
plot tells you which trace to click. Rest the pointer on a button for its name
and shortcut, where available. **Compare two traces** follows Node orientation.
It opens or closes the Compare window, even with no file open, and lights up while it is open.

Next come the windows from **View > Windows** and **View > Grids**. Seismic is
always shown, so it has no button. A soft fill and a thin outline on a button match a tick
in View, even when another tab covers the window. Its icon and count keep their usual colours.
Click to bring a hidden or covered window forward,
or to hide a window in sight. **Jobs** counts running and queued jobs. On a narrow
screen, click **»** for the remaining windows.

The right end of the toolbar shows the open project's icon and name. A long name is
shortened in the middle, and at a narrow window the name gives way and the icon stays.
Click it for the same items as the Project menu. A soft fill and a thin outline mark
the button while its menu is open. Rest the pointer on it for the project's folder
and, in one line, how many survey files and data folders it holds. The theme is changed from **Window > Theme** and **Window > Light / dark**, not from the
toolbar. **Project > Generate a reference...** makes and stores a sweep.
**View > Grids > Reference archive** keeps the project's references for the plots that need
one ([References](references.md)).

Files and folders can also be dragged from a file manager and dropped on the window.

A SEG-Y file whose binary header and first trace header both say 0 samples gives no trace
length, so a read of the rest finds its bytes cut into garbage traces. viewSEG refuses it when
what follows is not made of trace headers either, with one line in the Messages ("Cannot open
...: the binary header and the first trace header both say 0 samples per trace and what follows
is not made of trace headers, so the file looks damaged or is not SEG-Y"); it is not shown, and
nothing from it reaches the map or the Records table. A binary header of 0 with valid trace
headers (a variable-length file, one whose first trace is empty) and a headers-only file open
as usual.

**Survey files** (SPS source, receiver and relation files, `.s` `.r` `.x` or `.sps` `.rps`
`.xps`, and SEG P1 files) open in **Import survey** when you choose them with
**File > Open**, **Open recent** or the Seismic panel's recent files, or drop them
on the window. If you choose several, they appear together in the order you chose them.
Check their lines there and press **Import**. A mixed selection still shows a seismic
file. Survey files named on the command line load directly onto the map.
viewSEG tells file kinds by extension or content. See
[Survey file types](../project.md#survey-file-types).
For a direct load, Messages says what each held ("Loaded land.r (SPS R):
96 receiver points.") and what was left out: unread points and X/O records missing
required fields, records at (0, 0), stations given twice (the last one is kept), damaged lines by
number. A file that is not a
survey file, or a damaged one, is refused or read as far as it goes, and the program goes
on. Each open seismic file's source and receiver positions are read into the survey too,
and everything in the survey is drawn on the **Map** (below).

Only one file of each kind is loaded at a time: one with receiver points (R), one with
source points (S, or a P1 file), one with X records and one with O records. A file loaded
takes the place of the loaded file that holds the same kind of record, and Messages says so
("It replaces land.x: one X file is loaded at a time."); a file that holds several kinds
(R and S points) is replaced whole. Files of different kinds, also dropped or chosen
together, are all loaded; of two of one kind in one action, the later in the list stays.
Loading the same file again replaces it as before. When that leaves a kind with no file (an
R and S file, then an S file), Messages warns that no R file is loaded now. An import that
replaces a file the project holds skips that warning because the missing kind may
still be in the database. A project import merges stations from the selected files.
Once the file kinds are known, Import survey ticks the replacement X and unticks the loaded X.
Wait for the import to finish before loading another survey file. Even a file with a
different label can replace the layers being imported. If an earlier Open identifies a
survey file during the import, Messages tells you when to try again.

**File > Open recent** lists the files and the folders opened last (the start screen
shows the newest ones); the file dialogs start in the folder of the last file opened. Every file and
folder dialog (the Missing traces folder, the Output folders, the exports, the survey files and so
on) opens where that same dialog was last used, also after a restart, and falls back to the
nearest folder that still exists. If checking that folder takes longer than a second, the dialog
opens at the system default.

## Step through a folder

The folder listed last is remembered: in the project when one is open (it is listed again
when the project opens, in place of its data folder, if it is still there), else in your
settings (listed again when viewSEG starts), and File > Open file, Open files and Open
folder start in it. Removing a data folder forgets that memory when the folder listed last
was under it, so the next open lists the project's first data folder; when it was under a
later data folder, that folder is still listed.

The folders inside the folder listed are rows of the list too, above the files, with a folder
icon, in the order of their names (hidden ones, whose names start with a dot, are left out).
Double-click one, or press Enter on it, to list it; the up button goes back. They are not
files: the counts under the list, sorting, filters, stepping file to file, actual fold and the
folder reports take the files only. A list of files chosen one by one has no folder rows.

The **star** left of the Open folder button makes the folder listed a data folder of the
project (as **Add a data folder...** in the Project window does). It is filled when the folder already
is one: a click on the filled star removes it from the project's data folders again (nothing
on disk is touched). In the **Data folders** part of the Project window each folder's row, a
missing folder's too, starts with its buttons: **Remove**, then **List** (or **Locate...**
when the folder is missing), then the folder's path, which may run past the window's edge.
Remove asks nothing, as adding the folder again is one click. The star is grey, with the reason in its tip, when the folder
cannot be added: the project's folder, or one inside or holding it, or a list of chosen files.

A folder with no seismic files but with subfolders (a data folder with one folder a day, say)
lists the folders only, and the Files panel says so under the list: "No seismic files here; 2
subfolders". Tick **Include
subfolders** under the filter to list the seismic files of every folder below the one chosen
too (not hidden folders; a folder that is a link is not entered, so a loop of links ends).
A Folder column then shows the path below the chosen folder (click its header to sort by it;
the filter matches it as it matches the name), and the listing runs in the background with the
count of files looked at so far and a Cancel button. A tree of more than 20 000 files is cut
there and the list says so. Follow the latest file works across the subfolders, and a
new file in a subfolder is listed. The switch is off by default and is kept in the project when
one is open, else in your settings. Or open one of the folder rows.

A vibrator controller's `.dat` and `.vib` signature files are listed with the seismic files, with
columns for the sweep (trigger, controller, vibrator and more), drop-downs for one controller or
vibrator, and a **Signature files** tick beside Include subfolders. Page Down in the Seismic
window steps from one sweep to the next, and **Open the .vib of this sweep** (and the `.dat`)
shows the other file of a sweep in the same window: see `signature-files.md`. A controller or
vibrator choice kept in the layout stays in its drop-down, with All, even when the folder has
no signature file; the program does not clear it.

The **Files** window, at the left, lists the seismic files (SEG-Y, SEG-D, SEG-2) and the
survey files (SPS S, R and X, P1) of a folder with their type, size and date; other files
are counted at the bottom, not listed.
Opening a folder lists it and shows its first file; opening a file shows it and lists its
folder beside it. Listing reads only the first few kilobytes of each file, in the
background, so a folder of thousands of files lists without opening any of them.
When a listed survey file changes size or modification time, **Type** updates in the same row.
If the file cannot be opened, the row keeps its last type while the watch retries.
The spinner clears as soon as the size and modification time stop changing.
If the new contents are unrecognisable, the row says **unknown** until the file changes again
or is removed. Its tooltip explains that the file is neither a seismic nor a survey file.
Clicking the **unknown** row does nothing. If the file is loaded in the survey, **Messages**
reports each type change once. The survey keeps the data you loaded.

The **Kind** column, after Type, says what each seismic file is as a recording: **Shot**,
**Continuous** or **Sliced**; the row's tooltip has the full words (shot gather, continuous
receiver gather, time-sliced receiver gather: the words the slice uses, see
`slice-by-shot-log.md`). It is worked out in the background, a file at a time, after the
listing, and never holds up opening or showing a file. A file up to 256 MB is read through its
trace headers only, never a sample, and the answer is the one the file gets when you open it. A
larger file is not opened for it, since a receiver that first appears late in the file can
change the kind and its start alone cannot tell: the cell shows **?** and the tooltip says "Open
the file to see its kind". A multiplexed SEG-D file is not opened for it either, since opening
it makes a demultiplexed copy of the whole file: its cell shows **?** too, and the tooltip says
it is multiplexed. Once you open the file the row takes its kind, worked out from the file's own
headers: the file as it was listed, before a survey join or station moves change its positions
(a joined file keeps the kind the list read). A file whose kind is not worked out yet, a file
that is not seismic and one without a live trace have an empty cell. Click the header to sort by
it. The **Order** column, after Kind, says how the traces of the file are written, told from
the same trace headers in the same read: **Station** or **Time** for a file of one component (also when the components are not
coded and so cannot be told apart: the tooltip then says the grouping cannot be told);
for several components, **Flag · station** or **Flag · time** (the components of a station or a
time together) and **Component · station** or **Component · time** (all of one component, then
the next); the tooltip says it in a sentence. An order holds only when every trace follows the
one before it of its component (a tie is fine), and components are never compared with each other; when no order
holds, the key never changes or the file has one trace, the cell shows **?**. A file that has
both orders (stations and times rising together) shows Station for a shot gather and Time for
a receiver gather. A shot gather is usually sorted by station only inside each record (the
station restarts at every record, so over the whole file only the time rises): when every
record is in order, with its components grouped alike in each, the cell says Station or
Flag · station and the tooltip says "Inside each record, traces are sorted by station."; a
record out of order, or stations that fall inside a record, leave it at Time. A trace placed by
its channel alone has no station order.

Right-click a seismic file's row to tell viewSEG what to treat it as. **Treat as** offers
Automatic, Shot gather, Continuous receiver gather and Time-sliced receiver gather; **Trace
order** offers Automatic, the grouping (None, By flag, By component) and the sort (By station,
By time). A tick shows what you forced. A forced value shows in its cell with a **\*** after the
word, and the tooltip says "Set by you" and what the file says on its own. It is remembered for
the file, by its content, so it follows the file when it is renamed or moved, and every part of
viewSEG that asks what the file is (the Files columns, the Headers summary, the slice by shot
log) goes by it. A file whose traces of a component all carry the same start time and that
you set to continuous is sliced taking each receiver's traces to follow one another end to end
from the time of its first trace; the slice says so, and a vendor header map that names each
trace's start time gives the real times. When the first trace has no start time at all, the
slice is refused and says to load such a map. The order you force is only shown for now. A choice an agent makes through the
command interface is remembered like yours when agent control is at keep or write, and is for the
session only at change. If several remembered documents could be the file's,
the choice is kept for the session and Messages says to open the file once first; until then the
list shows what the file says on its own, never a choice that may be another file's (the same
for a file touched or copied since the choice: its choice shows once it is opened). Two viewSEGs
with the file open keep each other's choice of the other parts: a choice sets only the part you
picked. The columns after Name are as wide as their words and Name takes the rest; when the panel is
too narrow for 16 characters of a name beside them, the list scrolls sideways. A folder listed
again in the same session takes the kinds already read and reads only the files that changed. A
file that changes on disk is read again once it is steady, and every kind is read again when the
vendor header maps change, since a start time may come from a vendor block.

- **Click a seismic file** to show it in the Seismic window, in place of the one shown. The display
  (mode, gain, filters, sort order, display header) and the scales stay as they were, so records
  compare one after the other.
- **Click a survey file** or press **Enter** or **Space** on its row to preview it in
  **Import survey**. Click another survey file to add it to the same window. Check the
  files and press **Import** when ready. A pin marks a loaded file: clicking it reads the
  file again if it changed on disk. The Seismic window stays as it is.
- **With the Files window focused** (click in it), **Up / Down** step to the next or
  previous seismic file and show it (survey files are passed by); **Page Up / Page Down**
  skip ten, **Home / End** go to the first and last. They do so wherever the focus is in
  the window, but in the filter box, which keeps its keys.
- **Tab / Shift+Tab** move between the window's controls, as in any window: the folder's
  drop-down, the star, which makes the folder a data folder of the project or takes it out,
  **Open folder...**,
  **List the folder again**, **List the folder above this one**, the filter, **Follow the latest
  file**, **Include subfolders**, then **Signature files** and the Controller and Vibrator
  drop-downs when they are there, the list (one stop, at the file shown, or at the first folder
  when no file is shown) and any **Cancel** or **Retry** button under it. A dimmed button is
  passed by. **Space** or **Enter** acts on the control reached.
- **Filter by name:** type in the box over the table to show files whose names or folders
  contain every word. Unicode spaces, including pasted nonbreaking spaces, separate words.
  A filter that contains only whitespace leaves all names visible.
- **Sort** by any column: click its header (click again to reverse).
- The drop-down at the top lists the **folders opened before**; the buttons beside it open
  another folder, list this one again and list the folder above it (grey at the top of a
  drive, and when the list holds files chosen one by one).

A file stepped away from is closed, so stepping through hundreds of files keeps one open.
Coming back to it is quick: its index is kept in the index cache (`viewSEG --paths`
shows where), so it is not read through again. The folder listed last is listed again at
the next start.

### Files that arrive while you look

The folder listed is looked at again about once a second, so files a crew or a copy
writes into it while you work appear in the list by themselves (no refresh needed):

- A file that **appeared** after the folder was listed is marked with a **dot** until you
  show it.
- A file whose size or time **changed** at the last look is marked with a **spinner** and
  its name is dimmed: it is being written. It stays listed. Click a seismic file to see
  what is there so far.
- A file that has stopped changing but **ends before its last trace** is marked with a
  warning sign: it is still being written (the writer paused), or it was cut short.
- The line under the table counts the new files and those being written.

By default the Seismic window **stays on the file you chose**. Turn on **Follow the latest file** (the
button beside the filter box, or **File > Follow the latest file**; it is remembered) to
show each new file as soon as it is completely written: its size has stopped changing
and it holds every trace it announces. A file still being written is never shown early;
each new file is shown once, so stepping back to an older one is not undone, and the
next new file is shown again.

**When the file shown changes on disk** (an acquisition system writes it again, or a newer
copy is put over it), viewSEG shows it again, as it is now, once it stops changing,
keeping the display, the record and the scales; kills and polarity reversals made on the
old file are set aside (Messages says so; Edit > Undo, Ctrl+Z, brings them back; they
stay remembered for the file as it was).
A file that is **removed, renamed or on a drive that goes away** stays shown as it was read.
When it is back, it is read again, even if its size and date are what they were.
viewSEG looks about once a second: a file replaced by another of the same size and date
between two looks is not noticed.
If the file was **cut short**, viewSEG stops reading it at once and says so in Messages.
When the file stops changing, the Seismic window shows it again at the same record
(or the last one left), unless you leave the project. A file you chose meanwhile comes
first: the changed file waits while that one is opened, gives way when it is shown, and
comes back only if it cannot be opened or you cancel its open.
If it cannot be opened then (it is still empty, say), Messages says so once, and viewSEG
tries again each time the file has changed. Cancelling that open in Jobs ends this.
The Aux window follows the Seismic window, even if you close and reopen Aux or use
Retry in Seismic.
On Linux and macOS one case remains: a file cut short by another program *while viewSEG is
reading it* (in the fraction of a second a pan, zoom or new record takes) stops viewSEG
with "Bus error". Do not copy over or truncate a file viewSEG is reading; copy the new file
in under a new name, or rename it into place.

Looking costs little: a folder of 5 000 files is looked at in about 15 ms, on a thread of
its own; a slow network folder is looked at less often (ten times as long as a look
takes), and a folder that cannot be read for a while (a share that went away) is said
once in Messages and keeps its list.

### Files on a network drive

Listing a folder, opening a file, reading its traces and saving the settings all happen
in the background, so the window stays responsive however slow the drive is.

- **File and folder pickers.** The window pauses for up to one second while viewSEG
  checks where to start. If the drive takes longer, the picker opens at the location
  you explicitly chose or at the system default. Each click starts a fresh check.

- **A drive that stops answering.** After 3 seconds without an answer viewSEG says so where
  you wait: in the Seismic window ("Reading shot12.sgd: not answering for 12 s"; the plot
  keeps what it showed), above the plot for a file being opened, and under the list in the
  Files window for a folder being listed or looked at. Each comes with **Cancel** (stop
  waiting: the picture stays as it is) and **Retry** (try the drive again). The status bar's
  job says it too. Meanwhile you can show other files, from other folders or drives.
  The **Headers** window says it above its tabs ("Reading shot12.sgd for the Headers
  window: not answering for 5 s") and keeps what it showed; pointing at a trace of another
  file reads that one meanwhile.
- **A drive that goes away** while a file is shown. For reads that can be retried,
  the plot keeps the picture and Messages says once that the drive is not answering.
  Once the drive is back, **Retry**, or moving the plot, reads the file again if it was
  opened by reads.
  On Linux and macOS, Retry reopens a file opened through memory after a failed read. With
  **Automatic**, files on network shares are opened by reads on all platforms. Windows checks
  whether the drive or its media can be unplugged before opening a file through memory.
  See [Windows file mapping](../windows.md#windows-file-mapping).
  The Headers window identifies any trace or record it
  could not read. If the file opens without its own headers, the Summary says why.
  Output of that file stops, says that it
  cannot be read now because its drive went away or fails, and removes the part it
  had written.
- **A file cut short while it is open** (another program truncates it, or writes it
  again): viewSEG goes on. The traces before the cut are drawn as they were; those past
  it are drawn blank, and Messages says once, in words, that the file was cut short and
  that opening it again shows what it holds now. Output of that file stops and removes
  the part it had written. A receiver gather and first breaks name the file and show or
  pick nothing from it. The Headers window, an FFT window and the
  other windows that read the file say the same for what they could not read, and the
  folder's watch opens the file again once it stops changing.
- **Quitting** never waits for a drive: the window closes within about a second, whatever
  is stuck. A read the drive still holds is left to end on its own.
- **A slow drive.** viewSEG times its reads; when they are slow it reads further ahead
  (three views on each side instead of one and a half) in larger reads, so panning finds
  its data on hand more often. **File > Prepare the next file** (on by default) opens the
  next file of the list in the background while you look at one: its index, and the
  samples of its first view, so the next step does not wait for the drive to be walked.
  Files larger than 2 GiB are not prepared.
- **The index cache** stays on your own disk (in the cache folder, `viewSEG --paths`),
  never beside the files, so a second visit to a file reads its index locally.
- On Windows, choosing **Through memory (fastest)** for a disk that can be unplugged
  can cause viewSEG to close without a message if the disk goes away and a read needs it. On Linux
  and macOS, a guard catches a failed read through memory so only that read fails. A hung
  read, as on a share that stops answering, holds only the thread that made it.
- **Replacing an open file on Windows.** Wait for Messages to say "Closed <file>"
  after closing it. If you open it again before then, viewSEG keeps it open and
  skips the message. A file being opened or held by
  **File > Prepare the next file** counts as open, so "Closed" waits and may go unsaid.
  To allow an overwrite while the file is open, choose **By reads (network or USB drive;
  the file can be replaced)** in **Reopen with options...**.
  [Windows file-sharing limits](../limits.md#common-mistakes)

## Step through the records of a file

A file often holds several records (shots, receiver gathers, CDPs). The Seismic window shows
one at a time; the **Records** window, under the file list, lists them all, one row each,
with what tells them apart (a shot's FFID and source station, a receiver gather's
receiver, a CDP), and its key information: its seismic **Traces**, its auxiliary traces
(**Aux**, when the file has any), the traces the file marks **Dead**, and the traces
**Missing** from its patch. Missing counts against what the file itself declares for the
record (a SEG-D record's seismic channel sets, a SEG-Y file's traces per ensemble) and,
once the survey's relation file (SPS X) is loaded, or imported for the file
(Project > Survey > Import survey, below), against the stations its relation record plans: a shot's X record,
found by its source station, and a receiver gather's O records (made from the X records
when none are loaded), found by its receiver station, all of a receiver's together; a
time-sliced receiver gather of one shot is a receiver's too. A record number (the FFID, or
the number in an X or O record) never finds a relation record: a record whose headers name
no station, or whose source has two equally fitting X records, has an empty cell. The
cell's tooltip says which, and how many of the record's traces are at stations the plan
does not list. A record with traces missing is drawn
in the warning colour, and the footer counts them; where nothing says how many traces a
record should hold, the cell is empty, as it is for every record of a file whose traces
are all auxiliary (there are no seismic traces to miss).

A stacked SEG-Y file (sorting code 4) has one record for each section: a run of one inline or
of one crossline, and the whole file when it gives no line numbers. Properties calls it a
**stacked section**, and its traces are labelled by inline and crossline (else by CDP). Records
and Properties give it no source or receiver. It is not checked against a relation file unless you
set its kind, is not listed among the shots, and **Let viewSEG choose** gives it no gain.

The record shown is highlighted. Click a column's
header to sort by it (again for the other way; **#** is the file's order): sorted by
Missing, the short records come first.

- **Click a record** to show it. With the Records window focused, **Up / Down** step to
  the next or previous one in the order shown, **Page Up / Page Down** by a page,
  **Home / End** to the first and last. A file of a hundred thousand records scrolls as
  lightly as one of ten. Tab steps no record (the list is the window's one control).
- **In the Seismic window:** **Page Down / Page Up** show the next or previous record,
  **Home / End** the first and last; the arrows in the strip do the same, and the number
  between them ("2 / 120") opens **Go to record** (also **Ctrl+G**): type a place in the
  file or a field record number (FFID) and press Enter.

The next record is shown at the same scales (the same traces and times in view, or the
whole record if the whole one was in view before), with the same gain and trace order,
so records compare one after the other.

## Missing traces

**View > Grids > Missing traces** lists the stations the survey's relation records call
for that a file does not hold. It needs relation records (X records) imported; without
them the window says so in one sentence and shows no table. A shot gather is checked
against the X record of its shot (the receiver stations expected). A receiver gather is
checked against the O record of its receiver (the source stations expected); when no O
records are loaded they are worked out from the X records. When several X records share
the shot's source station, the record (file) number does not choose between them: the
shot is checked against each and takes the one whose receivers it holds the most of, and
of those the one it lacks the fewest of. X records that call for the same receivers (a
reshoot of the same patch) count as one. When two X records with different receivers fit
the shot equally on both counts, it is listed under **Unmatched**, as only the record
number could tell them apart.

The File tab checks the file shown only while it is in sight (not behind another tab, nor while the Folder tab is on), says nothing in Messages and raises no pop-up when it finishes, and does not check a vibrator signature file (`.dat`, `.vib`); the Folder tab's **Run** still announces its end.

Which of the two a file is comes from the Files window: the kind of recording shown for
the file there, the one told from the file or the one you set (right-click the file). A
shot gather is checked against its X record, and the rows are the receivers missing, with
how many shots lack each. A receiver gather (a receiver's record sliced by shot, say) is
checked against its O record, and the rows are the shots (source stations) missing, with
how many receivers lack each; the column headers and the first line of the CSV say which
(**Receiver line**, **Receiver point** or **Source line**, **Source point**). The O
records are the loaded O file's when there is one, else those worked out from the X
records. A file whose kind cannot be told, because it holds one receiver and one source
(it may be one slice of a receiver or a shot that one receiver recorded), is not checked
until you set its kind in the Files window; the File tab says so. A continuous receiver
recording is not checked either. A change of a kind in the Files window drops the answer
on screen and computes it again.

On the Folder tab, many files of one receiver and one source (one slice for each file, say)
need not be set one by one. When every file whose kind is told is on one side, the files
that cannot be told are taken as that side too, and the window says so ("12 files of one
receiver and one source are taken as receiver gathers, like the others in the folder.").
When the told files are of both sides it is a mix, and when none is told they stay not
checked. **Files whose kind cannot be told are:** (not checked, shot gathers, receiver
gathers; remembered) overrides this for the folder; a kind you set for a file always wins.

A folder (or a file list) that holds both shot gathers and receiver gathers is not
calculated: the window says how many files are of each kind (and how many could not be
told) and that the kind can be set in the Files window, and shows no figures. Files that
are neither (a continuous recording, a vibrator signature file) do not make a folder mixed;
they are listed under **Not checked** or **Skipped**.

A receiver is checked once, over all its traces: in a file, however many records (one
for each shot slice) its traces are cut into, and on the Folder tab across every file of
the folder, so a folder of one file for each slice, of one file for each receiver, or a
mix of the two, gives the same answer. For receivers the window counts receivers, not
records, and **Missing** for a source is the number of receivers that lack it. A receiver
with two O records is checked against the sources of both at once: the record number
does not choose between them. A station is its line and point. Traces of one receiver
point with index 0, 1 or 2 are one receiver, and a shot's source at index 2 is the source
the survey has at index 1; the index makes two receivers (or two sources) only where the
survey has the point at two indices; there a header index that is neither leaves the record
unmatched, and the reason says so. A station a relation record calls for at two indices
counts once, and is there when the data holds a trace at its point, whatever the trace's
index; two traces of one component at one point are that station recorded twice, whatever
their indices. The Records window, the map's filters and template box count the same way.
While the O records are being worked out from the X records the map's filters say so; if
that is cancelled or fails, the cells say why, and **Retry** (or opening a file) works them
out again.
A record is never matched to the survey by its record (file) number alone: one whose trace
headers hold no source station (no receiver station, for a receiver gather) is not checked
and is listed under **Unmatched**.
A continuous receiver recording is not checked, and the window says so. A stacked file with no
kind set is not checked either: it is neither a shot nor a receiver gather, so it does not make a
folder mixed. The window says how many stacked files were left out.
If you set the kind of such a file in the Files window, it is checked with the files of that kind,
but its records stay the sections its headers give. Do not trust its figures until the sorting
code in its binary header is corrected. Trace quality does the same.

A station is one line and point, however many components it has: a station with three
or four components is one station, and it is present when any of its traces is in the
record.

The **Missing traces** window stays closed until you ask for it. It opens as a tab beside
the **Seismic** window; its close button (or its entry in **View > Grids**) hides it, and opening it again
keeps the place you last gave it. It has three tabs.

- **File** checks the file shown in the Seismic window, as soon as the window is drawn,
  and again when another file is shown. Above the table are the figures, one to a line:
  which stations are expected and by which records ("Receiver stations expected by the X
  records"), how many are in the template, how many are found in the file, how many are
  missing, and the percent of the template missing. A file with several records also has
  a line that counts per record (each station once for each record that calls for it:
  expected, present, missing, percent). The table has the columns **Receiver line**,
  **Receiver point** and **Missing** (for a receiver gather **Source line**, **Source
  point** and **Missing**): how many records of the file call for that station and do not
  have it. The
  file is read from disk, so killed traces and other edits of the session count as
  present; the tab says so when the file has killed traces. A file that holds one slice of
  one receiver, set as a receiver gather in the Files window, is checked as that receiver,
  so the receiver's other shots show as missing; the Folder tab checks the receiver as a
  whole.
- **Folder** checks the files of a folder you choose, and does nothing until you press
  **Run**. **Folder...** opens the folder dialog and the chosen path is shown and kept for
  next time. **Include subfolders** is off until you tick it; changing the folder or the
  tick drops the answer on screen. The figures are the same, added over the files, and
  **Missing** goes up by one for every shot record (for receivers, every receiver) that
  lacks the station.
- **Database** shows the whole job, from the counts stored in the project's database,
  whatever file is shown. Until **Add job counts** on the File or Folder tab has written
  a file, it says **No job counts yet.**, as it does after they are cleared. With counts stored, choose
  **Receivers** or **Shots**; the rows listed are those with something missing, or every
  row with **All rows**. The line above the table is always of all rows: expected, loaded,
  missing and the percent missing, for shots over the valid shots only. A dash is a figure
  not measured, and a figure after ± is its stored error. 200 rows show at a time
  (**Previous**, **Next**); counts that change take the list back to its first page.
  **Export CSV...** on this tab writes every row of the list as chosen, not only the page
  shown. It does not write over a file open in viewSEG or one of the project's own files
  (listed below, with the File and Folder tabs' export). If the counts change while it
  writes, nothing is written and it says to export again.

The File and Folder tabs and Trace quality's measure a selection once: when both windows
look at the same file or folder with the same choices, one scan serves both. That scan is
only what the tabs show. **Add job counts**, on those File and Folder tabs, counts the
selected files as they are when it is pressed, one file at a time, and each file has its
own result. It asks first, **Add the job counts of this selection?**: **Yes** adds,
**Cancel** or Escape adds nothing. The question names the switch of each side as the add
will use it: one chosen in the Project window's **Job counts** section by its word, one left
alone by what the files' gathers give it ("Receivers: append with shot gathers, overwrite
with receiver gathers."). Each file is read once: every file is counted (its counts wait in a scratch
database in the program's cache folder) before the first is written, so a selection that mixes shot and
receiver files writes nothing. The Database tab has no such button.

While a check runs, a progress bar and **Stop** show; the Jobs window lists it too.
**Skipped** lists files that were not seismic or could not be read, **Unmatched**
records that have no relation record to be checked against, and (Folder tab) **Not
checked** the continuous recordings and the files whose kind is not told. A box narrows the rows by line or point. Click a
column header to sort by it (again for the other way; Shift-click adds a column).
**Export CSV...** writes the rows of the table on screen (`receiverLine,receiverPoint,missing`, or `sourceLine,sourcePoint,missing` for receiver gathers): with
words in the filter box, only the rows they let through. It does not write over a file the scan read or one open in viewSEG, nor over one of the project's own files: the records database and its copy in the project folder, a shot-log file or a survey file the project imported, the project document. The window says the CSV was not written, and the file is left as it was. **statistics in a second file**
also writes the figures of the whole result beside it, with `-statistics` before the
extension and the filter text in its last column.

**Export PDF...** on the File and Folder tabs writes the same rows in their displayed
order, with the figures above the table. The report prints the filter text when it
hides rows. Choose **Letter** or **A4** beside the button. Letter is the default,
and the choice is remembered. The same files are protected as for the CSV.
The export appears in **Jobs**, where you can cancel it. A failed or cancelled PDF
export leaves the destination as it was. The window takes one export at a time.

## Trace quality

In **Seismic**, open **Filters > Flags of this record...** to choose the Map's record
filters. Completed findings mark their traces in a row beneath the display header. The row
stays in place as you scroll through the file. Point near a mark for its reasons or click
to select the trace. See [Trace quality marks](../plot-window.md#trace-quality-marks).

**View > Grids > Trace quality** measures the traces of the file shown, or of the files of a
folder you choose. The item is always active, and opening the window computes nothing on
a folder: the **File** tab measures the file shown in the main window (it follows the
file, and measures it again after a kill or an undo), and the **Folder** tab does nothing
until you press **Run**. A third tab, **Database**, is described below.

The **Trace quality** window stays closed until you ask for it. It opens as a tab beside
the **Seismic** window, and that tab is the one in front. The close button on its tab (or
its entry in **View > Grids**) hides it. A Folder run goes on while it is hidden and its answer is kept; the File tab starts nothing while hidden and lets a scan already running go on; when the window is back it measures the file then shown, and the same file is not started again. A vibrator signature file is not measured here; the entry brings it back where
you last left it.

**Folder** takes the folder from **Folder...** (remembered, with the **Include
subfolders** box, which is off until you tick it). Only the files of the folder itself are
measured unless the box is ticked. Before the first scan, the tab says **Press Run to measure
this folder.** The tab hides the answer after a change to the folder, subfolder choice,
station moves (including when lowering agent access drops temporary moves), or another scan input.
**Run** measures again.
A run is a background job with its progress bar and **Stop**.
When a run finishes successfully, the Folder counts and the finished Jobs row appear with
the completion line in Messages and a short notice in the lower-right corner.
When Missing traces is running the same scan, **Stop** ends it for both.

With shots in the shot table, the File and Folder tabs also say how many of the traces measured
match the shot log and the survey (the **job subtotal**). The figures cover the entire scan.

**Database** shows the whole job from the counts stored in the project's database (until
**Add job counts** on the File or Folder tab has written a file, the tab says **No
job counts yet.**). Choose
**Receivers** or **Shots**, and **All** traces or one component (**Hydrophone**,
**Vertical**, **Inline**, **Crossline**). The columns are the traces, the unusable ones,
each fault, the RMS sum and count, the mean RMS (blank when nothing was counted) and its
error, then the SNR sum, the measured units, the mean SNR in dB (not measured
when nothing was counted) and its error; a dash is not measured and a figure
after ± is its stored error. The rows are in
station order, or with the most faults or the most unusable first, 200 to a page.
**Export CSV...** on this tab writes every row of the list for the component chosen. It
does not write over a file open in viewSEG or one of the project's own files (the same
files as for the table's export, below).

The stored counts follow the shot log. When an import, a status edit in the shot table, or
its undo or redo makes a counted shot void (or an import removes it), its share comes off
the receivers it called and off the fold (never below zero), and it goes back on when the
shot is valid again;
what cannot be told exactly (a shot seen at only some of its receivers) stays in the counts
and shows in the ± error instead, so voiding a shot and restoring it gives the same counts.
The shot's own row keeps its figures; the summaries count valid shots only. Clear shot log
empties the receivers' counts and the fold, and drops the files a row lists, so the same
file added again counts. Replacing the X or O records changes no count: the errors grow
by a call the old records no longer make and by a call the new ones gained, each charging
the fold's error, once per set of records (the same records again, or older ones, add
nothing). See
[Projects](../project.md) for the rules.

Under the tab's own controls come the figures, one per line: the stations measured, the
traces (read, killed, measured), the bad traces and the stations with one, each finding
(**Dead**, **All zero**, **Constant**, **Clipped**, **Spiky**, **DC offset**, **Not
finite**), the noisy and the weak among the traces tested for them, each with its percent,
and, when a file has more than one component, how many stations lack a component (in at least one file). The
stations are the receiver stations of a shot gather's traces, the source stations of a
receiver gather's, by the kind of recording the Files window shows for the file, the one
told from it or the one you set (the rule the Missing traces window uses). A file of one
receiver and one source cannot be told: it is not measured until you set its kind there,
and the window says so. A folder that holds
both shot gathers and receiver gathers is not measured: the window says how many files
are of each kind and that the kind can be set in the Files window. A change of a kind
there drops the answer on screen. A continuous receiver recording is measured, at its
receiver stations. The Folder tab takes files whose kind cannot be told for the side of the
files that are told when these are all of one, and has the same choice **Files whose kind
cannot be told are:** as Missing traces. A killed trace is counted as killed, not as bad, and it
is not measured.

Traces that name no line or no point are one row, **unknown**, which is not counted as a station in the figures (its traces are in the trace figures). The table has one row per station (line and point), whatever its components and files: a
station's traces in every file measured count in its one row, so on the Folder tab the
counts add up across the files. **Traces** counts the traces of the station (killed ones
included), **Killed** and **Bad** the killed and the bad ones, then the count of each
finding. **Lacks component** and **Files lacking** (shown when a file has more than one
component) are judged file by file: in a file, a station that has a trace there lacks the
components that file has at other stations and it has none of. The first column lists the
components lacked in any file, the second counts the files in which the station lacked one
(it adds up across the files of a folder). A file of one component flags nobody. A component counts for a file only when at least two of its stations, and at least half of them, have it: one hydrophone on one node does not make every other station lack it. The counts **Noisy** and
**Weak**, are the traces the map's noisy and weak filters show for each field record,
found the same way (the exclusion area applies, the project's own or that of Program settings, and a
record's first breaks are found for it, so a scan takes longer). They are not counted as
bad. Each comes after the traces tested for it, **Tested (noisy)** and **Tested (weak)**: a
trace inside the exclusion area is tested for weak but not for noisy, as on the map.
Killed, dead and auxiliary traces, a record that could not be read and one the test cannot
judge are tested for neither. A Noisy or Weak cell is empty where no trace was tested for
it. The summary beside **Noisy** gives the scan's loudness limit and counts every seismic trace
once, except those that could not be read: how many were tested and are noisy, then those left
out near the source, outside the template, at no station, killed, and the rest as **not judged**.
For receiver gathers it says near the receiver. The brackets hold the area you set, in the
project's QC limits when the project keeps its own, else in Program settings; a radius is in the
unit of the offsets it is compared with.

**Not judged** holds:

- traces without usable samples: dead in the header, all zero, constant, or without one finite
  sample;
- the traces of an unrotated node with fewer than two usable geophone traces;
- in a record of several components, unrotated traces, or traces of an unknown sensor, that
  carry neither a station number nor coordinates to tell their node;
- the traces of a record the test could not judge.

An unrotated node is judged as one unit, on the mean energy of its geophone traces: when the
node is noisy, each of its usable geophone traces counts as noisy. A hydrophone is judged apart.

If the summary is shortened, hover over the **Noisy** count or **How the noisy count was made**
for the full explanation.
The scan judges the samples as recorded, with your kills and noise settings, but
without the per-trace filters, reversals or shifts the map applies to the record shown.

**Tested (SNR)** counts traces tested at each station. **Low SNR** counts the ones below
the minimum. Click either heading to sort. In ascending order blank cells come first. Set
**Minimum SNR (dB)** in **Project > Project settings... > QC limits** to test each measured
trace. A value strictly below the minimum counts as low. Each trace of a node shares
the node's measurement and counts separately. The noise exclusion area has no effect
on this test. Low SNR adds nothing to **Bad**. Both counts are blank without a minimum
or when no SNR was measured. A zero in **Low SNR** means every tested trace passed.
The figures above the table give both counts across all stations and the minimum used.
With no minimum, the report says "Low SNR not checked. Set Minimum SNR (dB) in Project > Project settings... > QC limits."
With a minimum and no measurements it says "SNR not measured". Changing the minimum
refreshes **File**. In **Folder**, "Minimum SNR changed. Run again." appears while the current
minimum differs from the scan's. Setting it back shows the same report again when the folder
and the other scan inputs still match.

With a relation file loaded and **Only inside the template** ticked in Project > Program settings
(the default), a record is measured only at the stations its template lists (a shot's X
record, a receiver gather's O records, found by the station, as the map's template check
finds them). For a shot with several candidate X records, the check chooses the template with
the most recorded stations, then the fewest missing stations. Equally good different templates
leave the shot unmatched. When X runs at that source overlap, each run keeps its
receivers (a channel both runs list is each run's). Trace Quality and the record's
noise check use those same calls.
With no O file loaded, the O records are derived from the X file, as the map
derives them. The job subtotal and **Add job counts** also use those derived records
for receiver gathers, even with **Only inside the template** unticked.
A trace at a station the template does not list is not measured, is in no
row and in no figure, and is counted apart on a line **Left out as outside the template**
(and in a column of the statistics file). Before that, the survey files loaded on the map,
the join options and the station moves are joined to each file in memory, as for the
recorded fold (the file is never written), so a record whose headers name no station finds
its template by the survey's. In a record whose template is known, a trace that neither its
headers nor the survey place at a station cannot be in the template either: it is left out
too, and counted on a line of its own, for example "3 traces at no station (not placed by
the headers or the survey): left out" (and in a column of the statistics file). A record whose template still cannot be found (no station of
its own, no relation record at it, traces matched by channel, or no relation file of its
side) is measured whole, and a line says how many and why, for example "2 records were
measured whole: their template is not known (1 with no source station: load the relation
file or a survey that places the source, 1 whose X record is not found)"; on the receiver side a receiver gather counts once, however many records and
files it has: "1 receiver gather was measured whole: its template is not known (1 whose O
records are not found)". The statistics file has a column for each reason. Unticked, or with no
relation file, every trace is measured. Every column header has a tooltip that says what it
counts.
Nothing is looked up by a record number, and the table has no column for one.

The File and Folder tables open on **With a problem**. A row qualifies if it has a bad trace
(dead, all zero, constant, clipped, spiky, DC offset or not finite), a missing component, a
noisy or weak trace, or a trace below the scan's minimum SNR. A killed trace alone does not
qualify. Click **All** to see every row. Both buttons count rows before applying the text
filter, including the **unknown** row when present. The choice stays while the window is open.
When no row has a problem, a line gives the number of named stations measured and counts
stations with only killed traces as not measured. When the scan measured no station, the
line says no station was measured; when its traces name no station at all, the line counts
those traces instead, the killed ones as not measured. When the scan used an SNR limit, the
line also gives the number of named stations without an SNR measurement, if any.

A box beside the buttons narrows the chosen list by line, point or component. Each tab keeps its
own text. Click a column header to sort by it and click it again to reverse the order.
Shift-click adds a column. The sort's place is a small number after the header name. When a file
or a trace could not be read, **Unread** shows how many and opens a list with each reason.

**Export CSV...** writes every station row that matches the text filter, in the table's sort
order. Its comments name the side (receiver or source) and the filter used. The window refuses
to replace a file the scan read, a file open in viewSEG, or a project file. This includes the
records database and its copy, imported shot-log and survey files, and the project document.
**statistics in a second file** also writes the figures beside the one you save, with
`-statistics` before the extension.

Both CSVs include the SNR columns. Their comments give the minimum in dB when you
started the scan and the result for the whole side. Both also give the summary's noisy
explanation for the whole side, including traces left out of testing.

## Vibrator QC of a folder

**View > Grids > Vibrator QC** judges the vibrator signature files you choose, with
the project's vibrator QC configuration. The item is always active; nothing is listed or run
until you choose a folder or files and press **Run**. The files are judged several at a time
(up to eight, fewer on a machine with fewer cores), so the progress counts the files done and
names the one just finished; the table is the same, in the same order, as one file at a time.

The **Vibrator QC** window stays closed until you ask for it. It opens as a tab beside
the **Seismic** window, and that tab is the one in front. The close button on its tab (or
its entry in **View > Grids**) hides it; the entry brings it back where you last left it.

The window asks for no setting. A line at the top shows the configuration in force, as
text: the reference measured against (the project's chosen reference, else the one stored with
the profile, else each file's recorded reference), the file it was configured from, the
statistics window, the harmonics, the accelerometer set, the force scale, the 100 % force and
drive level, the top frequency and the limits, and the job's weights when set. You set all of
this in a Vibrator signature window (**View > Analysis > Vibrator signature**, on a signature file):
it is kept in the project as you set it, with no button. If a project or its QC profile
is missing, the window names what to set and **Run** stays inactive. To start a profile, open any
sweep there (a `.dat`, a `.vib` or a converted SEG-Y file), choose **Limits...** and change
Average phase or another of the first six limits. The **Sentence** column sorts by the full
sentence shown, including setup directions and problems.
You can set limits before selecting a trace. The first profile takes the window's harmonics.
The job's three weights (hold-down, baseplate, reaction mass) are in that
window's settings wheel. When anything a run shown was judged with changes afterwards (a setting
in a Vibrator window, the polarity or the ground force chosen for a file layout, a top frequency
typed in any Vibrator window, a file reopened with other options), the window says "The settings
changed since this run."

The reference line says which is in force: a stored sweep ("Project's reference: <name> (a stored
sweep)"), or each file's own recorded reference, which is what you get when you choose a
reference that is a trace of the record ("<name> is a trace of the record") or none at all.
When the chosen stored reference, or its file, is not in the archive, or the references are still being
read, the window says so and **Run** waits; to measure against each file's recorded reference,
choose a reference that is a trace of the record (**View > Grids > Reference archive**).

The line also says which ground force the run judges: **in the record** (the default) or **made
from mass and baseplate**, set in the Vibrator window's Ground force switch
(docs/user/signature-files.md, "Which ground force the window uses"). The profile keeps
the masses and the 100 % force that choice needs. Made from mass and baseplate judges a `.dat` on
the plain sum of its channels, a `.vib` on its header's weights and the external converter's
SEG-Y files (exactly four traces coded 21, 19, 18, 20, shown as **converted SEG-Y**) on the
profile's masses, typed as the converter's reaction-mass and baseplate weights; the run applies
them to the trace that is that channel (code 19 is the reaction mass's: the Vibrator window opens
on such a file with the reaction mass on the code-19 trace, so no swap is needed). A file that cannot follow
the choice (no weights in the profile) is judged on the record and says so in its warnings. A file
whose layout has a choice of its own (made in a Vibrator window on a file of that layout) is judged
on that one, as its window is; a file of a layout with no choice of its own is judged on the
recorded ground force, as its window is. A converter sweep with no GF role uses the made
force when M and B have both masses. Its force limits use the made force's own 100 % value.
A `.vib` opened without ground force has no such
trace. Its row names the unavailable weight and gives no verdict on either set.

The **Files** tab picks what to run. **Folder...** opens the system's folder dialog;
**Include subfolders** (off at first) also takes the folders under it. **Files...** opens the
system's file dialog for single signature files. What was chosen is shown, and the signature
files found are listed, each ticked, with how many are ticked ("3 of 3"). **All** ticks every
file; **None** clears the ticks. Untick a file to leave it out. The choice is kept while the
program runs.

The **Results** tab is one row per file that was run. The columns are File (the name; the
full path is in its tooltip), Electronics number, Vibrator number, Time (UTC) (the sweep's trigger
time), FFID, Source line and Source point from the shot log, then Kind, Pair, the verdict, the
sentence, the measures, the polarity, the warnings and any problem. A `.vib` takes its `.dat`'s
electronics number, vibrator number and time. FFID and the source line and point come from the
shot table, matched with the sweep as the Shot log window matches a signature; a sweep the
table does not have stays empty, and with no shots in the table the window says so above it. The File
column fits the names shown. The sentence column takes the width left in the window; a cell
that is still cut off shows its full text when the pointer rests on it. Click a row to read its
sentence, warnings and problem on the lines under the table. A file that could not be judged
puts its reason in the sentence column. A box above the table narrows the rows. Click a column
header to sort by it (again for the other way); Warnings, FFID and the source columns do not
sort. The totals count the whole run, not only the rows the filter leaves in sight.
The configuration text above the results is the one the run used; when the settings differ
now, a line says so. A chosen file that cannot be read, or is no signature file, is listed with
that problem; a chosen folder that does not exist says that it could not be listed. A
project that cannot be written is not opened, so its QC settings are not changed.

Every file gives its own 100 % force where it can: a `.dat` from its target force (needs the
counts-per-pound scale and the drive level), a `.vib` from its header's hold-down weight (needs
the accelerometer constant). A hold-down the window cannot show as a number gives none, and the
note says unavailable. When a missing setting prevents judging a file, its sentence says where
to set it and on which kind of file. The project has one 100 % force: for a folder of `.dat` and
`.vib` files, set the force scale of each kind first, then the 100 % force. If the other limits pass, its Verdict reads
"pass (force not judged)", the totals say "N with force not judged", and a line above the
table says how many files had no 100 % force, and for how many of them the project's is in
another unit.

When the ground force is opposite to the reference and the file fails a phase limit, its
sentence names where you can reverse it: in **Vibrator signature**, select a trace of the sweep,
then **Roles...** (**Roles** on a converter's SEG-Y), GF, reversed.
The verdict judges the ground force as recorded, or reversed when you chose so.

Each row is judged as a Vibrator window on that file judges it, against the plan or against
the recorded reference (see the Vibrator window above). Against the project's reference, the
**Recorded reference to the plan (°)** column gives the recorded reference's average phase to it
with its mark, and **Phase to the recorded reference (°)** the ground force's average phase to
the recorded reference, beside the measures against the plan; a file whose recorded reference is
not the plan
fails, and the sentence says why first. A file judged on part of the reference sweep reads
"pass (N % recorded)" and the totals say "N passes on part of the reference sweep"; one whose
traces hold less than half of it is not judged, and counted so. A file
judged against its own recorded reference says so in its sentence, its Recorded reference to the
plan column reads "own record", and the totals count those files apart: "N judged against their
own recorded reference, not the project's reference".

**Run** lists nothing new: it judges the ticked files. Listing and judging are background jobs
with progress; while it runs, the button is **Cancel**. When it finishes, the **Results** tab is
the one in front. **Copy** puts the whole table on the clipboard. **Export CSV...** writes the
whole table, with the same columns, not only the rows the filter leaves in sight. Double-click
a row to open that file.

## Output

**File > Output...** converts the listed folder's seismic files, including those in
subfolders, to SEG-Y or SEG-D. When Files lists no folder, Output opens with the seismic
file shown as its only source and ticks it for you. If that file closes, Output shows that
the source is closed. Open Output again to take the currently shown file or listed folder.
For a receiver or CMP gather or a correlated view, show a file on disk or list a folder
before opening Output.

The **Output** window stays closed until you ask for it. It opens as a tab beside the
**Seismic** window, and that tab is the one in front. Closing it and opening it again keeps
the place you last gave it. When the main window is wide, the source is the left pane and
the write is the right, sharing the height; drag the splitter between them. Below about
900 px of the main window's width the panes stack, the source above the write.

The left pane is the source. **Change source...** picks a source folder. **All**, **None**
and **Only the shown file** set the ticks. The filter box narrows the tree by file name.
The tree lists the source files, including vibrator signature files. A folder shows
how many of its files are ticked. The line under the tree shows the total and its size.
Tick the files to write.
**All** and **None** cover every listed file, including ones the name filter hides.
**Only the shown file** ticks the file the Seismic window shows, and no other. A folder's
box is mixed when only some of the files under it are ticked; a click then ticks them
all. Ticks are not kept.

The right pane is the destination and the write. **Change destination...** picks the
folder to write into. **Format** is SEG-Y or SEG-D. **Revision** under it is **Same as
the source** or one revision of the format. Same as the source: a SEG-Y file keeps its own
revision and headers, a SEG-D file keeps its own revision, and a file of another standard is
written as SEG-Y Rev 2.1 or SEG-D Rev 3.0. SEG-Y offers Rev 0, 1, 2.0 and 2.1 for every
source: the headers are rewritten as that revision, and the notes list what it could not
keep (extended text, trailers, a time that was rounded, and so on). SEG-D offers Rev 3.0
and 3.1 only when no ticked file is SEG-D, as a SEG-D file keeps its own revision; a
folder that mixes standards offers the choices that hold for all of them, and a line says
what each file gets. The choice is remembered for each format; one the ticked files cannot take is shown as Same as the source for that write, and is not forgotten. The boxes under it, in two columns,
are on: polarity reversals, dropping killed traces, each trace's own filter, time shifts,
and the plot's sort. If a Start time sort cannot read a trace header, Output gives the
read error for that file and removes its partial file. A batch goes on to the next file.

When Output builds SEG-Y Rev 2.0 or 2.1 from trace keys, source and receiver lines,
points (including fractions) and point indices go in a station trace header. The reopened
file can use these names to join to the survey. A SEG-Y source with the station header
keeps it; one without it does not gain one, and the write notes say which names of a joined
survey were not written. Rev 0 and 1 leave out the station header and the write notes say when it was
needed. The standard source point still has the precision the chosen revision allows.

**Processing**, the Seismic window's filters, is off every time you
start the program, so a band-pass on the plot is never written unasked. Tick it and a line
under the boxes says what will be written (for example "The written traces will be
filtered: band-pass 5-10-40-60 Hz."), or that no filter is on; each
file's notes say the same. **Keep the file's own positions**
is off: a survey join or a station move in an open file is written into the headers on
every path, including when headers are built from the trace keys. The notes say how many
traces changed, or that the positions were written where the format has a place for them,
or that they could not be written. Tick it to write the file's original header positions.
The write, its file name pattern and its text template read those positions from the open
input, even if its path has since been renamed, replaced or removed. The batch applies the
project's survey join and station moves to the file it opens, including when **Keep the file's
own positions** is on. The notes say which positions were used. A file the survey does not
cover is written with its own positions. The [default SEG-Y text header](text-header.md) adds
`POSITIONS: from the project's survey` when at least one joined or moved position reaches a
trace header.

In SEG-Y, the [binary header](binary-header.md) states metres or feet without converting
any numbers. If the recording and the survey positions written into it use different units,
the file states no unit and the notes name both. Check the recording's unit in **Import
survey** or tick **Keep the file's own positions**. A measurement system you enter in a
binary header set takes precedence.

The project's trace rules (a receiver's component killed, reversed, filtered or excluded
from a record on or in all records) are written as the plot shows them, matched on the stations the survey
join gives even when the file's own positions are written. While rules the boxes write are
kept, a line under the boxes says how many of each kind there are (for example "Project
rules apply to the files written: 1 kill and 2 reversal
rules; the summary counts the traces they change."); each file's notes count the traces
killed, reversed, filtered or left out of the plot's filters by a project rule.
Display-only gain is not written.
A SEG-D file is sorted within each record. A file already open is written as it stands,
including edits not yet saved. A signature file written as SEG-D, with no option that
changes traces, is not started when those bytes need more than the folder has free: Messages
names that folder and says how much it needs and how much is free, and no part file is
created. An output that rewrites traces has no size computed before it starts, so it is not
refused for free space.
A signature file that is not open is decoded and
written the same way; one that cannot be decoded is a failed row, and the rest
are still written. Two signature files whose names differ only by `.dat` and
`.vib` keep that extension in the output name, so they are not written as one
file. An open vibrator signature file written as SEG-D, with none of those boxes
on, keeps its own header block and channel types; a survey join's positions are
not in those bytes, and the notes say so. With one of those boxes on, the notes
say that header block is not carried, and the position tick is the same as for
any other file. **Keep the sub folders** is on:
a file in a sub folder is written in that sub folder.

**Run** writes every ticked file. It stays inactive, and says why, when nothing is
ticked or no destination is chosen, and when the destination is the source folder,
inside it, or holding it. While the write runs, the button is **Stop** and the line beside it says
which file is being written. **Stop** finishes the file in progress and skips the
rest; the line then says **Stopped.** The line above the table is the total (written,
failed, skipped). The table is one row per file: the relative path, the outcome (and
the reason when it failed), how many traces were written and dropped, and the notes.
Hover a column header for its explanation.
Columns can be resized. **Copy results** puts that table on the clipboard. **Export log...**
(dim until a run has finished or was stopped) asks where to save a text file, by default
`viewSEG-output-<date>-<time>.txt` in the destination folder, and writes it in the
background, so a slow disk does not stop the window; if it cannot be written, Messages
says why. The file holds when the run was, the source and destination, the options in
force (format, revision, every tick, the reference of a correlated run, the sort, the file
names, the header templates), the totals, and for every file, in file order, where it was
written, the result, its size, the traces written and dropped, and all its notes, not only
what the table has room for. A stopped run lists the files it skipped. **Open
destination** opens the folder.

**File names** (above **Format**) names each file from its own values instead of its
source name: see [Output file names](output-file-names.md). **Text header** (SEG-Y only)
uses the viewSEG provenance header or a project template: see [Text header](text-header.md).
**Binary header** (SEG-Y only) sets fields from a project set: see [Binary header](binary-header.md).
**Correlated** writes the
files correlated with the project's reference: see [Correlate](correlate.md).

## Jobs

Anything that takes a while (opening a large file, listing a folder) runs while you go
on working. The status bar shows the running job, its progress and the time left.
**Cancel** appears when the job can be stopped. Click the job field to bring **Jobs**
forward. The toolbar's Jobs button and **View > Windows > Jobs** also hide the window
when it is in sight. The window lists every job.

- **Running:** a progress bar for each, with **Cancel** when available.
  Cancel is unavailable during protected project import steps.
- **Waiting:** in the order they will run, in two lanes: *foreground* for what you are
  waiting on (opening a file) and *background* for long work, so a long job never holds up
  an open. The arrows move a job up or down its lane. The bin appears on waiting project
  opens and grid counts. It cancels the job and takes it off the list.
- **Finished:** how each ended (done, failed and why, cancelled) and how long it took;
  the row shows the first line of the reason. Hover over the job title for the full reason.
  *Clear the list* empties it (Messages keeps the record).

The Jobs window shows ordered survey steps without individual move or cancel controls.
A second import, update, clear or direct load onto the map is refused while survey
work runs. You can open survey files to preview them in Import survey. Closing,
quitting, and switching projects wait for the running work to finish.

**Closing, switching or quitting while viewSEG is still writing for you** asks once, naming
the work: **Stop it and go on**, or **Stay**. This covers **Project > Close project**,
**Open project...**, a recent or dropped project and **New project**, and every way to quit
(**Quit**, Ctrl+Q, closing the window, the tray's **Quit**, Ctrl+C in the console). The work
asked about is what you ordered that writes, running or waiting: Output of a file or a
batch, slices of a file or a folder, exports of SPS, saving a
shot log, importing a shot log (while its merge writes), database **Backup** and
**Import**, storing or generating a reference, and survey import, **Update** and
**Clear**. **Stay** (or Escape)
changes nothing. **Stop it and go on** stops the work, except that a survey step being
written is finished first. viewSEG's own reading and checking never asks. A second Ctrl+C
quits at once. A quit from outside (a logout or shutdown, a SIGTERM) never asks, as nobody
may be there to answer: it stops the work and saves, as quitting did before.

When a background job you started ends, a short notice usually appears in the bottom-right
corner for a few seconds. Click it for the Jobs window. When a project job reports its own
error, Jobs and Messages show the reason without a pop-up. This includes database **Backup**
failures, database **Import** read failures and survey **Update** failures.
Other work the program starts by itself (the check of a file's records against the survey
as the file opens, the preparation of the next file) gives no notice and no "is done" line
when it goes well. Failures still appear in a notice and in Messages. A file whose traces
are all auxiliary is not matched to the survey or checked against it, and its headers'
units do not count in the units judgement.

## Look at a record

An opened file shows its first record in the **Seismic** window (a window is named for
what it shows): traces across, time down, as
black wiggles with their positive lobes filled, on white paper, with automatic gain (AGC
on shot, receiver and CMP records). Wiggles stay wiggles at every zoom: zooming out stops
where the traces are one pixel apart, so every trace in view is drawn. A shot of more
traces than the plot is wide (a few thousand, say) opens at that limit from its first
trace, with a scroll bar under the plot for the rest. To see a whole large record at
once, choose the density display (Greyscale density, in the strip), which zooms out until
the record fills the plot. Where the traces are only a few pixels apart, the wiggle line
is drawn thinner than a pixel (light grey), so the fills show the record as a
variable-area section rather than a band of lines. In wiggles the plot reaches a little past the first and the
last trace, as far as their swing goes (the trace overlap), so their whole wave shows; a
record of a single trace shows whole. The rows of labels over the traces are the display header (receiver line and
point by default): right-click them, or their names at the left, to choose its fields
(automatic, or the ones you tick); the gear button has the same choice. Two rows are never
on until you tick them: **channel set** (SEG-D: the trace's channel set and its type, "2 · seismic",
to tell the traces of a record of auxiliary signals apart) and **trace ID code** (SEG-Y: the
code in words). A channel type the standard does not list keeps its number: "4 · type 213 (not
in the standard)".

Under the fields, **Vendor fields** lists the fields of the vendor header maps that the
shown file has (see `vendor-maps.md`; Tools > Reload vendor maps loads the maps again). Tick a
numeric field to show it as a row of the display header, over the traces, untick it to take
it off: a trace that has no value for it shows a blank, never 0, and a record-level field shows
its record's value on each of its traces. Fields that hold text are listed but cannot be ticked
(a row shows numbers), and so is a field of a repeat; the tooltips say why. A field is named by
its own name, or `block.name` when two blocks have a field of that name, or when its name is also
a built-in row's. A field you have ticked that the shown file does not have stays listed with
"(not in this file)", so you can untick it. A list of more than 25 fields has a filter box. The
header has at most 32 rows: at the most, the fields not ticked are dimmed. The fields are listed
in the background: the submenu says "Reading…" until they are known, and "No vendor fields"
when no map applies to the file.

| To | Mouse | Keys |
|---|---|---|
| Zoom in or out about the pointer | wheel | `+` / `-` |
| Zoom up and down only (time; the traces when time runs across) | Ctrl + wheel | Ctrl + Up / Down |
| Zoom across only (the traces; time when it runs across) | Shift + wheel, or the sideways wheel | Ctrl + Right / Left |
| Pan | drag with the middle button, or the left button with **Pick** off | arrows, the way they point (a tenth of the view; with Shift, a whole view) |
| Pan with a scroll bar | drag its thumb; click the bar for a whole view; or the wheel over it | |
| Zoom to a box | drag with the right button | |
| Fit the whole record (in wiggles: as far as one pixel a trace, from the first) | the fit button | Ctrl+0 |
| Go back to the view before | the back button | Backspace |
| Step the selection to the next or previous trace | | Alt+Right / Alt+Left (Alt+Down / Alt+Up when time runs across) |
| Select a trace | click it with **Pick** off | |
| Enter or leave [hand picking](../plot-window.md#pick-first-breaks-by-hand) | **Pick** beside the first-break overlay | `B` |
| Keep or move your first-break pick | with **Pick** on, click a trace at its arrival | |
| Remove your picks | right-click and choose **Remove my pick** | Delete with **Pick** on |
| Add a trace to the selection, or take it out | Ctrl + click | |
| Select every trace from the one clicked last to this one | Shift + click | |
| Cancel a drag, else leave hand picking, else clear the selection and the traces the windows stay on | | Esc |
| Kill or restore the trace under the pointer (the selection, if it is in it) | right-click: Kill / Restore | `K` |
| Reverse its polarity, or put it back | right-click: Reverse polarity | `R` |
| Its amplitude spectrum (the selection's, averaged, if it is in it) in a window of its own | right-click: New plot > FFT | `F` |
| Copy the trace under the pointer into a compare slot (one trace, even if several are selected) | right-click: Compare > Set as A / Set as B | |
| Undo the last kill, restore or polarity change | Edit > Undo (or right-click: Undo) | Ctrl+Z when focus is on file edits |
| Redo what was undone | Edit > Redo (or right-click: Redo) | Ctrl+Shift+Z or Ctrl+Y when focus is on file edits |
| Bypass the plot's filters and a restored low end, or put them back | the strip's Raw toggle | `P` |

**The low frequencies a geophone lost** below its natural frequency can be restored in the
plot: type the natural frequency and damping in Project > Project settings... > Sensors, open
**Filters** and tick **Restore low frequencies**. Raw (`P`) compares with and without; the
details are in [the plot window](../plot-window.md#filters).

Click the Seismic window to use its plot shortcuts. Undo and redo act on the file
shown, except when Trace rules, an editable Shot log or a text field has focus. The first
click that brings a window forward gives it focus. Click again to select a trace or show
another file or record.

A new size of the Seismic window (its edge, the windows beside it, the main window) keeps
the scales and the top-left corner: what no longer fits is reached with the scroll bars,
and a larger window shows more. A window larger than the whole record at that scale
shows it larger, filling the plot; a few traces keep their scale and stay in the middle, at
most 80 pixels wide in a fitted view when all are shown.

**Display.** The display buttons in the strip choose how traces are drawn:
density, wiggles, or wiggles over density. Density is drawn only in the two modes that
name it. Changing from density to wiggles while more traces are in view than the plot
has pixels narrows the view to one pixel a trace, keeping its left edge. In the two wiggle
modes, the two after them fill the wiggles' positive
lobes (right of the trace; above it when time runs across) and negative lobes (left of
it; below it): either, both or none. In density those two are not drawn. **Overlap**, in
the gear's Traces tab, sets how far the strongest amplitudes swing a trace, in trace
spacings (1 reaches the next trace; anything stronger is clipped there): type a value, or
step it with - and +. It is greyed in density. The gear also holds the
**colours**: a swatch for each of the plot's six colours (background,
wiggle line, positive fill, negative fill, the trace under the pointer, selected traces),
always shown. Click one to pick a colour, or type it as `#rrggbb` and press Enter: the
plot becomes "My own" colours. **Paper** (black on white; negative fills red) and
**Follow the theme** put ready-made colours back; **My own** brings yours back. They are
remembered when you quit. Under them, **Density colour map** shows each map as its colour
bar: **Grey** (positive black), **Red-white-blue** (negative red, zero white, positive
blue), **Viridis** (dark purple to yellow) and **Red-black** (negative red, zero white,
positive black); click one and the density is drawn in it at once.

**Display presets.** The gear's Look tab keeps whole displays under names, under its own
**Display presets** heading below the Plot checkboxes: type a name and click **Save** to
keep the display shown (mode, fills, overlap, colours, colour map, gain and its settings,
clip); click a preset's name to draw the plot that way again (it stays turned as it is).
**Rename** and **Delete** act on the preset you clicked last. The presets are remembered
when you quit.

**Auxiliary traces.** When the record holds auxiliary traces (a time break, an aux reference, an
uphole), two toggles in the strip choose what the plot shows: **Seismic** (on at first)
and **Aux**. With both on, the auxiliary traces stand in the file's order among the
seismic ones and the window is called **Seismic + Aux**; with Seismic off it shows the
auxiliary traces alone (**Aux**). One of them always stays on. The choice is remembered,
as the gain and the sort are: the next file, a new plot and the next time you start
viewSEG show the same traces, when the file has them. A file with no auxiliary traces
shows its seismic traces and leaves that choice as it was. The gain, the sorts, the
edits, the display header and the status bar work on them too.

**The Aux window.** To see the auxiliary traces beside the seismic ones, open **View >
Windows > Aux** (ticked while it is open; it is closed at first). It docks to the right of
the Seismic window, taking 30 % of its width, and shows the auxiliary traces of the record
the Seismic window shows, as wiggles
with a gain of their own, and follows it: the next record, another file, "Follow the latest
file" and a reload. A record with no auxiliary trace says so in one line ("This record has
no auxiliary traces."). When every auxiliary trace is killed and killed traces are hidden,
it says "Every auxiliary trace of this record is killed and hidden." Its strip has the
zoom and fit buttons (the view is its own: the time range is not tied to the Seismic
window's), the **positive** and **negative fill** buttons, and the gain: **None**, **Fixed**
or **Normalized** (Normalized for each trace at first: an aux reference and a monitor channel can
differ by orders of magnitude) and the gain amount. It starts with a red wiggle line and
positive fill and a black negative fill; the Seismic window stays black on white, and a
choice you already saved is kept. The gear holds the **Look** (colours,
the cursor time line, time across) and **Traces** (trace overlap, killed traces, the display
header's rows) tabs. It has no record buttons, filters, sort, template or first-break
buttons and no Seismic / Aux toggles: those belong to the Seismic window, which keeps its
own Seismic and Aux toggles. Its right-click menu is the Seismic window's without the Map and
Whole record groups and without the plot's filters: reverse polarity, kill or restore, New
plot (FFT, ...), Compare, Store as reference, Undo, Redo and Explain. A click on a trace
there selects it as in the Seismic window: the plots, the Spectrum, the Vibrator window, the
status bar and the Headers window follow that selection. A kill or reversal made there is the
file's edit, so the Seismic window shows it too (with Aux on). The window's display, gain and
header, whether it is open and where it is docked are remembered when you quit.

**Filters.** The **Filters** button in the strip (a funnel, after the gain; lit while
filters are applied; its tooltip and the top of its drop-down say which) sets what the
traces go through before the gain, and the plot follows each number
you set:

- **DC removal**: none, the mean, or the mean and a linear trend of each trace.
- **Pass band**: none, **Low-cut**, **High-cut** or **Band-pass**, each by its corners in
  Hz: the low-cut ramp from f1 (nothing below) to f2 (everything above), the high-cut ramp
  from f3 to f4 (nothing above). A band-pass of 8-14-60-80 Hz, say, takes the slow ground
  roll out of a shot record. Type each corner in Hz into its box and press Enter, Tab or click away: it
  is taken exactly as typed. A number that cannot be there (a corner past its neighbour or
  past the file's Nyquist frequency) is refused, with a line in the drop-down saying where
  it may be. A corner past Nyquist set for another file is cut there, and the drop-down
  says so.
- **Notches**: **+ 50 Hz** or **+ 60 Hz** adds a notch at the power line's frequency and
  its next two harmonics (x3); **+ Notch** one of your own. Each has its frequency, its
  width (the notch is gone half the width away) and how many harmonics it takes, and can
  be turned off or removed.
- **Filter the Aux traces too**: off, these filters pass the auxiliary traces by; on,
  they go through the same filters (a notch on an aux reference shows where it passes that
  frequency).
- **No filters** takes them all away and unticks Restore low frequencies.

The **Raw** toggle beside the drop-down (or `P`) takes these filters and a restored low
end off the plot, under the same gain, so you can compare; press it again to put them
back. A filter set on one trace (right-click: Filter this trace...) is not one of them: it
runs whatever Raw and the Aux box say ([the plot window](../plot-window.md#filters) has the
rest). The filters stay on for the next record and file, and a new plot starts with the
ones you set last. Changing a corner never reads the file again: viewSEG filters the samples it
already holds, and only the traces and times you are looking at (and a little around
them), so it is as quick on a huge file as on a small one.

The **Correlate** button on the control strip (or `C`; also under Whole record in the plot's
menu) shows the record correlated with the reference chosen in References, in place
of the raw samples, for every window of that file. It is lit while on. With no
reference chosen it stays dim, and its tooltip says to choose one. The plot's time
axis ends at the listen time (the record length minus the sweep). Turning it off
shows the raw record again at once. A change of the reference, or of the file on
disk, runs the correlation again and keeps the picture until the new one is ready. A
changed file that cannot be correlated is shown raw, and Messages says why.
The next file in the folder is correlated too when it has a reference. First-break
picks made on the raw record are kept but not drawn, and the status line says so
once. The window title says "correlating" while the job runs and "correlated" when
the result is shown. A file whose correlated copy would be too large to hold is
correlated on demand; see [Correlate](correlate.md).

**The plot's menu** (right-click the plot) holds what acts on the data, and nothing about
how it looks. Its first line names what it acts on: the trace under the pointer, or the
selection when that trace is selected. Then:

- **Reverse polarity** (`R`): the trace's samples turned 180 degrees out of phase, before
  its own filter, the strip's filters and the gain, so the picture, the gain, the status
  bar's amplitude and every graph of that trace (a spectrum, a spectrogram,
  an envelope, a correlation, a vibrator signature, an f-k, the map's amplitude flags)
  see the reversed data. There is no box that leaves it out. A window that names a
  trace's own filter names the reversal the same way ("Trace 12: reversed"; of several,
  "N traces are reversed").
  Ticked while the trace under the pointer is reversed; choose it again to put it
  back. An open window that is not frozen asks again when a trace it shows is reversed,
  put back or undone. A cross-correlation's reference is the one chosen in References
  and is not reversed with the file.
- **Kill** (`K`): the trace is drawn blank (the plot's background, in every display mode)
  and left out of whatever the gain computes over the record (Float, Normalized for the
  whole record, the automatic level), so a noisy trace stops setting the brightness. Over
  a killed trace the item reads **Restore**. To have killed traces left out of the plot
  altogether (the traces beside them close up), tick **Hide killed traces** in the gear
  popover.
- **Filter this trace...** (or **Filter N selected traces...** when the trace under the
  pointer is in a selection): the same frequency filters as the strip's Filters drop-down,
  in the same order and words, for those traces only. **Apply** sets them as one step.
  They run **after the plot's filters** (the usual choice) or **instead of the plot's
   filters**. If the file or a project rule excludes the trace from the plot's filters,
   its own filter runs instead. An excluded trace with no filter of its own says
   "No filter: the plot's filters are not applied". The status bar and the Headers
   table tooltip say "instead of the plot's filters" even when you chose "After".
  **Apply** with nothing set and "After" takes the trace's filter away (no
  mark; if there was none, nothing is stored). "Instead" with nothing set is kept: the
  trace is shown without the plot's filters, and the mark says "No filter: the plot's
  filters are not applied". **Clear** empties the controls and puts the choice back to
  "After". **Cancel**, Escape, and a click outside close the popover without applying.
  **Remove the trace's filter** (or **Remove the filters of N traces**) is in
  the same menu, and only when one of the traces has a filter. Gain, AGC, sort and the
  display are still the plot's, not a trace's. A killed trace keeps its filter; the kill
  wins on screen (the trace stays blank).
- **Time shift...** (or **Time shift of N selected traces...** when several seismic traces
  are selected): one field, in milliseconds, positive later. It is offered on a seismic
  trace only, not on an auxiliary trace and not in the Aux window; a selection is cut
  down to its seismic traces. Under the field, the value that will be stored after
  snapping to a whole sample ("applies +8 ms: 4 samples"). **+500 ms** and **0** fill
  the field; they do not apply. **Apply** (or Enter) stores it as one step. A value
  past the limit is refused in the same words as the command, and Apply stays disabled.
  **Clear** takes the shift away and closes. **Cancel**, Escape, and a click outside
  close it without applying. **Remove the time shift** is in the same menu when one of
  the traces is shifted. A shift of 0, or one that snaps to no sample, takes it away.
- **New plot > FFT** (`F`): the trace's amplitude spectrum (of the selection: their
  average) from 0 Hz to Nyquist, the trace with its own filter and, when the strip has a
  filter on, through that filter too, in a window of its own (see "Spectra" below).
  Killed traces are left out.
- **Reverse polarity of all traces** (below).
- **Undo** takes back the last file edit (a kill, restore, polarity change, trace filter,
  time shift or clearing), and **Redo** makes it again. A new file edit drops what was
  undone. The **Edit** menu, toolbar and plot menu use file history, including after a
  rule edit made in the plot menu. **Clear all edits for this file** shows the traces as
  the file has them (Undo brings the edits back).

Edited traces are marked in a row of the display header, **edits**, that is there only
while the record has an edit: a red **K** over a killed trace, an **R** in the accent
colour over a reversed one, an **E** over a trace excluded from the plot's filters (right-click
the trace, **Exclude from plot filters**, or press `E`: the Filters menu's filters, the Aux
traces too option included, never touch it; its own filter still runs), the filter icon in that same accent colour over a trace
that has its own filter (red, with the **K**, when the trace is also killed), and a
clock over a trace that is shifted in time. Hovering a
mark highlights it. The tooltip names the edit ("Killed", "Polarity reversed", the
filter in words, "Band-pass 10-60 Hz, after the plot's filters", or "shifted +8 ms") and ends with
"Right-click to remove". A right-click on the mark opens a small menu for that trace:
**Remove kill**, **Remove reversal**, **Remove the trace's filter**, **Edit the
trace's filter...** when it has a filter, **Remove the time shift**, and **Edit the
time shift...** when it is shifted. Each removal is one step (Edit > Undo brings
the mark back at once). When the trace has more than one edit, **Remove all edits of
this trace** takes them all away as that one step. If the trace is selected and other
selected traces have the same edit, the menu also offers **Remove kill from N selected
traces** (and the same for a reversal, a filter or a time shift). Zoomed out, where the marks are thin
bars or share a pixel, a right-click on the row picks the nearest edited trace within a
few pixels; when several traces share the pixel the menu says **N traces here** and the
removals apply to all of them as one step. A right-click elsewhere is unchanged: the
plot's menu on the traces, the header's menu on its other rows.
The Headers window's trace table shows the same letters beside the trace number, and the
filter's words and the shift in its tooltip. A filter or a shift changed for this run only, different from the one remembered with
the file, has a star, as a kill an agent made does. The status bar says
"killed", "polarity reversed", the filter's words or "shifted +8 ms" for the trace under the pointer, and
Messages lists each change. Edits are lists kept beside the file, never
written into it: they hold through another record, a sort, a gain change, stepping to
another file and back, and the next run (see "What viewSEG remembers"). An edit shows at
once: viewSEG makes the picture again from the samples it already
holds, without reading the file.

**Polarity.** Right-click the plot and choose **Reverse polarity of all traces** to see
every trace 180 degrees out of phase; the item is ticked while it is on, and choosing it
again goes back. It reverses the data itself, before the gain, so the status bar's
amplitude is the reversed one too, and every graph of the file follows it (a spectrum, a
spectrogram, an envelope, a correlation, a vibrator signature, an f-k). A trace reversed
on its own as well is as recorded, and a graph does not call it reversed. A trace the
project reverses from a record on (a project rule) combines with it in the same way, and the
plot and the status bar say that a project rule reversed it. It is a file
edit, remembered and undoable: every record of the file is reversed, it comes back with
the file, and another file is shown as you left it.

**Highlight.** The trace under the pointer gets an orange line and a light orange tint
behind it (under density, its column is tinted), and the status bar reads it out. Click a trace to select
it; Ctrl + click adds another or takes one out; Shift + click selects every trace from
the one clicked last to this one, in the order shown; Esc clears the selection. Selected
traces have a marker above them and a tinted column in the theme's accent colour (another of
its colours where the accent is too close to the traces); the trace itself keeps its ink, and only
its line, where it is a line and not a dense band, takes the colour. Nothing is read again for any of this.

**The windows stay on the traces selected last.** A selection belongs to its record, and
`K`, `R`, `E` and the trace menu act on it there alone. When you show another record or
file, the Spectrogram, envelope, cross-correlation and FFT windows and the Spectrum panel
stay on the same traces: the same receiver station where the record has stations, else the
same channel; an auxiliary trace its auxiliary channel; in a receiver gather the same shot
and component.
The windows search the whole record, so you can select a trace in Aux and follow it in a
window opened from Seismic. An outlined marker identifies each visible match. A window
says which trace a record lacks
("station 1 112 is not in this record") and comes back to it in a record that has it. A new
click selects anew, and
Esc clears them, also when nothing is selected in the record shown. The details are in
[the plot window's page](../plot-window.md#the-traces-selected-last).

**Gain.** The drop-down in the strip shows the gain, and its settings are in the same
list. The first row is a checkbox, **Let viewSEG choose**, ticked at first: AGC or no
gain, by the kind of record (its tip names the kinds). Beside it, dim text says what that picks for
the record shown (**now: AGC 500 ms**, or **now: none, stacked data**). Untick the box
to pick the type yourself; ticking it again hands the choice back. Under a line, the six
types are radios, the one in use selected (the one viewSEG picked, while the box is
ticked; clicking a radio unticks the box and sets that type): **None** (no gain: one
scale for the record, and no gain amount: the amount's buttons and box are
greyed and read 0.0 dB; what you set is kept for the other types), **Fixed** (one scale for every record, so records
compare), **Normalized** (every trace, or the record, to the same level), **Exponential**
(a gain that changes with time: dB per second, or a power of time, more gain later for a
positive number and less for a negative one, until the time
in its "until" box, 2 000 ms at first, and held after it, so the deep part of the record
is not blown out; it applies to seismic traces only: an aux reference or other auxiliary trace
gets none of it), **Float** (the scale follows what is in view) and **AGC**. Under
**Normalized**, **Each trace, around the first break** takes each trace's level over a
window around the time the first-break model expects its first arrival (20 ms before to
40 ms after, in two boxes) instead of over the whole trace, so a weak first arrival
stays visible when stronger energy follows later on the trace. It uses the model, not the
picks, so a trace with no pick is scaled like its neighbours, and it needs no overlay
on: choosing it makes the record's first breaks as the overlay does. The window follows the
model's expected time (the model bar): if the model sits on a later arrival, this shows that
arrival, not the first break. A trace with no expected time of its
own takes the time between its nearest modelled neighbours, within 5 traces on each side;
one with none near is scaled on the whole trace, and the list says how many of the record's traces
that is. With no model for the record at all the display is **Each trace**, and the bar says
so in words. The bar
says **Gain: AGC 500 ms** when you chose it, and **Gain: auto (AGC 500 ms)** or
**Gain: auto (none)** when viewSEG chose. At the bottom of the list, **Full scale at the
... th percentile** sets which amplitude is drawn at full scale (the colour map's ends:
black and white in grey; a wiggle's full swing): 99 % of |x| at first; 98 clips harder
(more of the record at full scale), 100 is the peak. Beside it stands the amplitude
that gives now. It never reads the file again. Beside the drop-down, or under it when the
strip is too narrow, the gain amount in dB works with every type, from -300 to +300 dB: the
box shows the unit
("+0.0 dB"; typing a bare number still works). Type a value, click - or
+, or press `]` and `[` (keypad `*` and `/`), 3 dB a step or 12 dB with Shift; the
buttons and keys repeat while held, and the picture brightens or darkens at once. A trace the file
marks dead is never drawn, whatever the gain: it is a flat line of zeros in the wiggles and blank in density, it does
not count in the brightness, and the status bar says "dead" over it. A trace that is not
seismic data says what it is there too, by its SEG-Y trace identification code in words
("vibrator baseplate (19)"), in the list of its file's revision. A code that revision leaves to
the user is shown as it is, "code 29 (optional use)" (from 9 in Rev 0, from 23 in Rev 1, 256 to
16383 in Rev 2), and one it does not list as "code 50 (not in the standard)" (42 to 255 in
Rev 2): neither is guessed at. The Headers window's Trace tab shows the number first
("19 (vibrator baseplate)"), and **trace ID code** (and, for SEG-D, **channel set**) is a field you can add to the status bar
(right-click it).

Fit centres a record with only a few traces at up to 80 pixels per trace. A scroll bar
shows how much of the record is in view and where. Panning and scrolling stop at the
record bounds, including the edge traces' swing in wiggle modes. The time axis shows
the times. Its unit is in the ms/in box (the gear's Scales tab) and in the status bar.
Resizing keeps the scale when there is room and keeps the top-left corner for a view
narrower than the record bounds. [Plot controls](../plot-window.md)

**Components.** In a SEG-Y file a trace's identification code is a component only when the
file's revision makes it a sensor component: 11 to 17 (multicomponent and rotated sensors) in
every revision, and 27 to 41 (electric and magnetic field, rotational sensors) in rev 2 and
later. A vibrator's codes (18 to 21) and the codes a rev 0 or 1 file leaves to a
manufacturer (28, 29, 33 and so on) give no button and no colour; the sort By Component, the
record checks and the trace table use the same rule. A record whose traces carry more than one component draws each trace
once, side by side as usual. The buttons tell the components apart by the value in the
headers (a SEG-D group index when that is set, otherwise the sensor type; a SEG-Y
identification code). The letter and the colour come from what the trace says it is.
A hydrophone is H, blue; a vertical, inline or crossline geophone is Z, X or Y, green,
yellow and teal. An accelerometer of those three directions uses the same letters and
colours, and the tooltip says accelerometer. A SEG-Y identification code 11..17 is
named the same way. When several components share one sensor, or none is named, the
buttons show the component number (1, 2, 3) and take those colours in order, green
first; any further one stays in the normal ink. The tooltip says what is known. In
density the colour map is unchanged and a thin band of the component's colour sits
along the top of each trace. All are on at first. Turning one off drops its traces
and lays the rest out again; the last one on stays on. While one is off, the
window's title says how many traces are hidden. The choice holds for the other
records of the file: what is switched off, so a component that first appears later
is shown. If every component of a record was switched off, they are all shown again
and a message says so. It starts again on another file. A record with one component is
unchanged: no buttons, the normal ink. The four colours are in the gear, on the Look
tab, under **Component colours**, with Reset.

**Sort.** The **Sort** drop-down in the strip puts the traces in another order. It says
what is in use ("Sort: Line/Station", "Sort: file order", "Sort: custom"). The list is
**File order**, then each preset. A preset is a grouping, mainly for a record of several
components, and inside it a sub-sort: **Line/Station** (receiver line, then station) and
**Time** (the traces' start times) have no grouping; **By Flag** keeps each station's
components together, the stations by line and then station (**By Flag, Line/Station**), or
a station's segments in time, each segment's components together (**By Flag, Time**); **By
Component** puts all the vertical traces first, then the inline, the crossline and the
hydrophone ones, then any other component by its number, each group by line and station
(**By Component, Line/Station**) or by time (**By Component, Time**). The start time is the
time of the trace's first sample; where the recorder keeps each trace's own start time in its
trace header, and a vendor map names it, that time is used. A trace whose time is not known
comes last. If a header needed for the sort cannot be read, the plot keeps its previous
order and Messages gives the reason once. Pick the sort again to retry. A preset
the file has none of the keys of is greyed, unless it is the order in use; picking the
one already in use does nothing. For an order of your own, click **Custom...**: pick
the header fields to sort by (among them Start time), the first first, each ascending or descending, and click
Sort. A numeric field of a vendor header map can be a key too: **Add a key**, or a key's own
drop-down, has a **Vendor fields** submenu with the fields the shown file has (one a map defines
but this file lacks reads "not in this file" and sorts as unknown). Traces with no value for a
key, or no such field, come last in either direction, in the file's order among themselves; a
field of a record is the same on every trace of the record. The vendor fields are read from the
file once, on the sort's own thread (the drop-down then says "custom"; *File order* goes back). Sorting never changes the file, and the display header and
the status bar follow the order shown.

**Time across.** A checkbox under **Plot** in the gear's Look tab
turns the plot: time runs from left to right, with its values along the bottom, the
traces are stacked from the top down (the first at the top), and a positive amplitude
swings up, as signals are drawn; click it again for time downwards. The plot shows the
same traces and times after the turn and reads nothing again; everything follows it:
the display header stands in columns left of the plot, time's scroll bar is under the
plot and the traces' at its right, the scale boxes measure along the new directions, the
mouse and the keys act the way you see (the arrows pan the way they point, Ctrl + wheel
zooms up and down), and the strip's mode and fill symbols turn too. Each plot window
keeps its own orientation, and viewSEG remembers it for the next plot.

**Cursor time line.** A checkbox under **Plot** in the gear's Look tab turns
on a thin line from the pointer across to the time axis (down to it when time runs
across), with the pointer's time written at the axis, so a time can be read off against the tick values, and the display
header's values of the trace under the pointer, each in a box over its row (also where
the rows are thinned because the traces are close). It follows the pointer and goes when
the pointer leaves the plot; viewSEG remembers whether it is on.

**Scales.** The two boxes at the top of the gear's Scales tab state the zoom as traces per
inch and ms per inch. Type a value and press Enter to set it; zooming any other way updates
them. Below them, the gear switches to per cm, or time as inches per second, and calibrates the
screen: the scales assume 96 pixels per inch times the display scale until you enter the
monitor's diagonal or make a bar on the screen as long as a ruler held to it says.

**Readout.** The status bar along the bottom reads out what lies under the pointer: the
time, the trace and channel, receiver and source line and point, FFID, offset, the
amplitude as displayed, and the record's UTC time; and, whatever the fields, "dead" for
a trace the file marks dead, "killed" or "polarity reversed" for an edited trace. The
**raw amplitude** (the sample as the file has it, before polarity, edits and gain) is
one of the fields you can add; it is off until you do. Right-click the status bar to choose the fields
and their order.

**Only the traces in the template.** When the project has a relation file (it says which
receivers each shot should have recorded), a table-grid button in the display group of the
Seismic window's strip, or **View > Template only**, leaves out the seismic
traces the record's template does not list: the plot shows, say, the 1100 planned traces
of the 3950 recorded, and the traces beside them close up. The window's title says
"template only: 1100 of 3950". When you step to another record, the plot waits a moment
("template only: checking") and then shows the planned traces at once, without first drawing
every trace. Auxiliary traces follow the Seismic / Aux toggles as
before; killed traces follow Hide killed traces. The button is greyed without a relation
file; on a record the relation file does not list, every trace is shown and the title says
so, the button staying on. It is remembered with the other plot choices, as Seismic / Aux
is, and is off at first.

**First-break overlay.** The last button of the display group on the Seismic window's strip,
or **View > First-break overlay** (ticked while on), draws over each trace two thin bars:
one where a refraction model fitted to the record's picks expects the first break (the cool
colour) and one where the first break was picked (the warm colour). A line joins them for a
trace that is flagged. A trace is **off the model** when its pick is farther from the model
than the record's own scatter allows (three times the scatter of the picks that lie near the
model, and never less than 12 ms), and **off its neighbours** when it differs by more than that
from the traces beside it on its receiver line (this finds one wrong station, even where the
real first breaks bend away from a straight model, and a block of wrong stations flags only
itself). A trace where the picker found no break (a faint pick) is **no break found**, and one
beyond the offsets where breaks are seen at all (where fewer than a fifth of the traces have a
break near the model) is never judged. Both are weak picks, counted apart and never flagged.
A weak pick shows faintly beside a hand pick or when you tick **Show weak picks** in the
overlay settings (the wheel at the key's end). The overlay settings also choose what the
picking reads: **Pick on Smoothed** (the default: a
60 Hz zero-phase high cut of each trace, so slowly building breaks are picked nearer their
start; the plot's samples are not changed) or **As recorded**. A trace whose break was found 100 to 400 ms from the model (a station placed a
few hundred metres wrong) is **far off the model** and flagged; a pick farther off, or before
any break can arrive, is noise. The record's words add when the picks lean to one side of the
source, or are all early or late by the same amount: the source may be placed or named wrongly.
When a model you gave does not match the record at all (too slow, too fast, too late), the
words say so and give the record's own fit instead, and say nothing of the source. The model
uses the distance between two positions supplied by the survey in a length unit. Otherwise it
uses the file's own offset. A trace whose join calculated the offset in angles gets no pick.
Without usable offsets only the remaining picks are drawn and the key at the plot's corner says so. Point at the key ("model", "pick") and it says what the model is: a
straight-line refraction fit to this record's own picks against offset, with no velocity
typed in, the fitted velocity (or two, with the offset where they change) in the offsets'
unit per second, the intercept in ms, how many picks it was fitted to (picks far from the
line are left out, so noise at long offsets does not set it), where the offsets came from (the
survey or the file's headers), and the counts: traces compared, no break found, off the model,
off its neighbours, with the limits in ms. The key itself stays short: "model", "pick", a small "given" when the model is the one
you gave and, in the warning colour, how many traces are flagged ("358 off"). Click the key's "pick" or "model" to hide or show that kind of bar (a hidden one is dimmed and
struck through in the key). Click the rest of the key, or the small wheel at its end, to **give
a model instead**: a velocity, an intercept (ms, 0 by default) and, behind **Two layers**, a
second velocity beyond a crossover offset, held for every record. The same popover
chooses the two bars' colours (**Reset colours** puts the theme's back) and their **Size**
(Small, Medium, Large; Medium, the default, makes each bar about 80 % of a trace's width,
at least 7 pixels, and 3 pixels thick). When the file names no length unit the velocity
takes the project's survey's (the tooltip says so; only the label). A model fitted to each record follows its picks and so hides a
source named or placed wrongly; a given one does not, so use it to check geometry: the bars sit
on the picks where source and stations are right, and the key's tooltip says how far the record
is off ("median pick less model -40 ms, 45 flagged (45 of 47 compared off the model, 0 off
their neighbours, 0 far off)"). A typed number counts when you press Enter or leave the box;
Escape puts the old one back. The picks are then made again for that model in the background
("picking again for this model..." in the key); if that is stopped, the key says whose picks
are drawn. **Use this record's fit** copies the fit of a good record into the boxes to hold for
the others. The model
is kept in the project when one is open, else in the settings. A killed trace has no bars. With the pointer on a trace the status bar adds
the model's time, the pick's and their difference. It is off until you turn it on, and
works in the background, so stepping through records is not held up. Its flags can also be
shown on the map: the filters **first break off the model** (the far off ones with them, as
the overlay draws both alike) and **first break off its neighbours** (Map > Layers, below).

## Station moves

A receiver station that was moved during the deployment (a node picked up and put down
somewhere else) has one row in the survey file, and its traces' headers may still give the
old place. A **station move** says where the station really sits, for every trace of it or
from a time on.

- **Make one.** Right-click a trace in the Seismic window; under **Map**:
  - *Move this station* is one row that is also a submenu: a click on its name opens the
    dialog of *To a position you type...* (below); its arrow (or hovering it) opens the
    choices. The row carries a tick while the station has a move, and the choice that made
    it is ticked inside.
  - *To the position in this trace's headers* is offered when the position
    the trace's own header gives differs from
    the position in force, by any distance; the item ends with the distance, for example
    "41.8 m from the survey's position". The read uses the open file's headers, including
    the held copy of a multiplexed SEG-D file, and needs no index cache. Renaming, replacing
    or removing the original path after opening leaves the held headers available. Reopen the
    file to use a new vendor map layout for these positions. The item is dim when the two
    positions agree, the header gives no position, or the header cannot be read. Its tooltip
    says why.
    It is dim, with the reason in its tooltip, when the file's positions are in another unit
    than the survey's (type the position instead). An elevation of exactly 0 in the header
    counts as not given. It holds for every trace of the station: a move of the station from
    a time on, if there is one, keeps the traces from that time on.
  - *To a position you type...* opens a small dialog with the station, X, Y and an optional
    elevation (filled in with the position in force, in the survey's units), a tick
    **From this trace's time on** (off: every trace of the station; on: from this trace's
    shot time, shown in UTC), and a note.
  - In a continuous record whose traces have their own start times, a trace's time is that
    start: the status bar says **start** instead of **shot**, the tick reads **From this
    trace on**, and the trace edits' **From this record on** reads **From this trace on**.
- **See them.** **View > Grids > Trace rules** lists every move in its own table, **Station
  moves**, under the trace rules: the receiver station, from when, the position and the
  note. A line above it counts them; with none it says so.
- **Trace rules in bulk.** In the same window, tick rules and press **Remove selected**,
  **Set on** or **Set off**; **Undo rules** and **Redo rules** name the next rule change and
  take it back or do it again, also after every rule was removed. While Trace rules has
  focus, **Ctrl+Z** undoes a rule change and **Ctrl+Shift+Z** or **Ctrl+Y** redoes it.
  The keys work with no file open and do nothing when their direction has no rule step.
- **Remove one.** Press **Remove** beside it in the Trace rules window, or right-click a trace of
  the station and open the arrow of *Move this station* and choose *Remove the move of this station*. The survey's (or the header's)
  position holds again.

Station moves and trace rules are kept in the project's records database. A project whose
document lacks an id field gets its own database when it opens. Messages counts the station
moves and trace rules that the database did not take from an older project file.
If the project's id field is present but cannot be read, its station moves and trace rules are
kept for this session only, and Messages says the project's id cannot be read.
Changing or removing one does not replace the other moves the database keeps. Just after a
project opens, a move or a rule is refused until its moves and rules are read. Messages says
"the project is still opening". Once the lists are read, you can move a station while the survey check is in progress.
If the check finds no usable survey, the open files apply the move to their header positions as
soon as it finishes. When the database cannot take a change (a full disk, a locked or
unavailable database), Messages says "The station moves were not kept: " and why (or the trace rules, or both), and
the window of that list says so, also when the list is empty: the change holds for this
run, and the next change tries again. With no project open, it holds for this
run only, and the Messages say so; a project made next keeps the moves made before it. Once the
survey check is complete, open files take a move at once, and what follows it is
the map, the template box, the missing-trace checks and the Output window's positions (unless
"Keep the file's own positions" is ticked). A move wins over a survey's position. It never
changes a survey file or a recording; there is no Undo for it, **Remove** is the way back.

## Sensors and physical units

Many recorders write counts, not ground motion. With a **sensor table** the status bar's
raw amplitude (the sample as the file has it) can be read in volts, or in the unit of the
sensor: m/s for a geophone, m/s² for an accelerometer, Pa for a hydrophone.

- **Type the sensors.** **Project > Project settings...**, under **Sensors** (a section that opens and closes; click its header): one row for each
  component in the open files (H, Z, X, Y, or the component's number), and one for **Traces
  that name no component** (a SEG-Y trace with identification code 1, say). Type the sensitivity
  from the data sheet and choose its unit: V/(m/s) or V/(in/s) for a geophone, V/(m/s²) or V/g
  for an accelerometer, V/bar, V/Pa or µV/Pa for a hydrophone. The figure is kept exactly as
  typed, in the unit it was typed in, whatever the Units setting says. If you change the unit
  before typing a sensitivity, the combo marks it `(draft)` until you keep the sensitivity.
  An empty box takes its figure
  away, and **Remove** takes the row away. With no project open the table holds for this run only; a project made next keeps it.
- **Natural frequency and damping.** A geophone's row (a velocity unit) also takes **Natural
  frequency (Hz)**, above 0 and at most 1000, and **Damping**, a fraction of critical as wired,
  with the shunt: above 0 and at most 2, so a sheet's 70 % is 0.70. Both are optional, with or
  without a sensitivity; one without the other is kept and said to be incomplete. They are
  kept with the project. The readout does not use them; the plot does when an agent turns on
  restoring the low frequencies a geophone lost.
- **Type the sensitivity as wired.** A data sheet's figure is usually the open-circuit
  sensitivity, and a damping shunt lowers it: use the figure for your shunt.
- **Only the flat band is converted.** Below the sensor's natural frequency the true motion is
  larger than the converted value shows: the response is not corrected. Physical units divide
  volts by the one sensitivity number, which is right in the sensor's flat band, above its
  natural frequency. Every value in physical units is marked "(flat band)", for example
  "1.23 µm/s (flat band)".
- **Choose what is read.** Right-click the status bar, or use **Raw amplitude in** under
  Sensors: *Counts* (as before), *Volts*, or *Physical units*. Volts and physical units add the
  **raw** field to the status bar; the field after the plot's gain ("amp") is not converted.
  The unit follows the Units setting (m/s or in/s, with a prefix such as µm/s), not the unit the
  sensitivity was typed in.
- **Where the volts come from.** From the file itself: a SEG-D channel set's descale
  multiplier, a SEG-Y trace's weighting factor, a SEG-2 file's DESCALING_FACTOR. When the file
  gives none, the status bar says "volts unknown for this file" and its tooltip names the
  header. When the file's descale is there but unusable, the text says why: it is zero, below
  zero, infinite, or gives a factor out of range. When no sensor sensitivity is typed for the
  trace's component it says "no sensor for component Z". A descale of exactly 1 V per count
  is converted as stated, and the tooltip says it is as stated by the file and often a
  filler, not a calibration. A number is never guessed. Auxiliary traces are given in volts only. A dead or
  auxiliary trace the file gives no descale for reads "<n> counts" (as recorded).
- **Whose sensitivity.** The sensor you typed is used. When none is typed for a component but
  the file's own headers give a sensitivity, the number is converted with that one and the
  readout ends with "(flat band, file)"; the tooltip says so, and that none is typed. When both
  exist, the typed sensor wins and the readout is not marked "file"; when they differ the
  tooltip gives both figures. (When the file says its samples are already physical, its own
  descale is used and the readout says "file".)
- **Messages.** When a file is shown or the sensors change while *Physical units* is chosen,
  one line says how many of the traces shown convert with the typed sensor, how many with the
  file's own sensitivity, how many lack a descale in the file and how many lack a sensor.

The plot, the spectra and the exports are not converted: they keep the recorded values.

**QC limits.** With a project open, **Project > Project settings...** has a collapsed **QC limits**
section with the amplitude, noisy-trace and position limits in effect and **Minimum SNR (dB)**.
The section names the noise fields the project overrides. Other noise fields follow the
program's settings. Type a number and press Enter to keep it in the project. The minimum
SNR starts blank. **Clear** removes the value.
When a limit in effect changes while Trace quality is open, the **File** tab rescans the file
shown and the **Folder** tab clears its result. Press **Run** to scan the folder again.
Previously exported reports keep their original results. The section says so: "Changing a
limit leaves stored job counts and earlier reports as they were."

**Job counts.** The same window has a collapsed **Job counts** section: whether counts are
stored, and whether they are of **Shot gathers** or **Receiver gathers** (the first add sets
that). Choosing the other kind asks first: mixing the two is not supported, and the change
clears every job count. **Receivers** and **Sources** are each **append** or **overwrite**
for the adds to come. Left alone, shot gathers append to receivers and overwrite sources,
receiver gathers the reverse. Before the first add, when no kind is set yet, each side also
offers **by the files** and starts there: that add's files set the kind and, with it, a side
left by the files, and the section says what each kind of files gives it. Append on the
rows the gathers own is for data that does not overlap. Overwrite on the other side resets
each row the files reach and builds it from that add's files only; before the first add
these two notes name the gathers they would hold for. A choice lasts until the project is
left or a change of kind has taken effect (a change that was cancelled or failed keeps the
kind and the choice), and the add's question names both sides.
**Clear job counts...**, there, in the Project menu and under the toolbar's project button,
asks first, naming the project. It zeros every stored count, error and fold; the survey, the
shot log and the preplots stay. It is dimmed with no project and
while counts are being written, as is the change of kind.

## The map

Only seismic traces are placed on the map. A file whose coordinates are on its auxiliary
traces only (a vibrator's reference and force traces, say) is not "without coordinates":
Messages says that only auxiliary traces carry them and that they are not placed. A line
about traces left off the map is said once for a folder, so files of one kind do not repeat it.

The **Map** window (right of the plot at a first start; View > Windows > Map brings it
forward) draws the survey: each survey file's **sources** (the theme's red) and
**receivers** (its blue, or its green where the blue is the selection's colour, as in
Everforest; another of its colours where those would be hard to tell apart) as dots, the open file's own
source and receiver positions (from its trace headers) as rings round them, so where the
headers and the SPS agree each dot sits in its ring. North is up, one foot (or metre) is
as long across as down, and nothing is fetched from the internet: there is no basemap.
Dots get smaller as you zoom out, so lines of stations stay lines; a million points draw
at once (the map draws a point per pixel or two of what is there, and every point once you
zoom in).

The gestures are the plot's:

| Input | Action |
|---|---|
| Wheel, or `+` / `-` | Zoom about the pointer (the map never zooms out past the whole survey) |
| Left or middle drag | Pan |
| Right drag | Zoom to the box |
| Arrows (Shift: a whole view) | Pan |
| Ctrl+0, or the fit button | The whole survey |
| Backspace, Alt+Left, or the back button | The view before |
| Point at a dot | What it is: source or receiver, line and point, coordinates and elevation, its file, the traces of the open file recorded there and their records, and for a source, the field records the relation (X) file gives it; **its traces light up in the plot** |
| Click a source | Show its record in the plot; a ringed source (its record is in a file of the folder listed) shows that file |
| Click a source of a receiver gather | Select its traces and show the record that holds the first of them (the record on show stays when it holds one) |
| Click a shot of a shot log | Choose every row of the log taken there (a shot taken twice has two) in the Shot log window, and select the traces of the file shown that belong to those shots; see [Import a shot log](#import-a-shot-log) |
| Click a receiver (Ctrl+click: any dot) | Select it and its traces (Ctrl: add it, or take it out) |
| Shift+click a dot | Select the stations of its line from the dot you clicked last to this one |
| Shift+drag | Select every dot in the box, and their traces (Ctrl+Shift+drag adds) |
| Ruler, then left drag | Measure, as Ctrl+drag does. The button stays on until clicked again; clicking it while it is on takes the line away. A click without a drag still selects |
| Ctrl+drag | Measure, and turns Ruler on (the button lights): the distance and the grid bearing, until Esc or until the button is clicked off |
| Right-click a dot | Show its record (a source), select it, add it to the selection or take it out, hide its layer |
| Esc | The drag going on, else the ruler, else the selection |

The **status bar** shows the pointer's coordinates in the survey's unit, named exactly:
`m` (metres), `ft` (international feet) or `ftUS` (US survey feet), as the SPS header says
it (H20, and H201's factor: `feet` with 0.3048006096 m a unit is US survey feet), else as
the seismic file's headers say, else as you confirmed it when importing the survey; where
nothing says,
"units" (never a guess). A **scale bar** and a north arrow stand in the map's corners; the
axes show no values. **Ruler** in the strip (after zoom, before the gear) turns measuring
on: drag on the map for the distance and the grid bearing, in the unit the gear's Lengths
shows (m, ft, ftUS; the survey's own number, with no unit, when nothing says what it is).
The button lights in the same colour as the other on toggles, and stays lit until you
click it again. Clicking it while it is on takes the line and its reading away, and the
next line starts fresh. Ctrl+drag measures too, and turns Ruler on, so the button lights
whichever way the line was started. Esc takes the line away and leaves the button on.
The gear's **Lengths** shows the scale bar's and the ruler's lengths
in another unit instead, converted exactly (1 ft = 0.3048 m, 1 ftUS = 1200/3937 m).

**Layers** in the map's strip lists the layers in two groups, each with its own tick:

- **Preplot**: the survey files (SPS, SEG P1), what the survey planned: each file's
  sources and receivers (dots);
- **Recorded** shows rings at the source and receiver positions in each open seismic
  file's trace headers. A join or station move leaves them in place. Missing header
  positions and in-memory gathers add no rings. For such a gather, or for a file whose
  positions were not taken, the filter **without a position** says "not checked" and why.

Each layer's row has a size control at its right end (**x1** is the automatic size, which
follows the spacing of the points and the zoom): drag it, or double-click it to type a number
from 0.25 to 8, and right-click it for the automatic size again. In a project the
size and the layer's tick are kept with the project; with none open, and for a file outside the
project's folder, they last the session. A selected or hovered point is never drawn smaller than the
items it marks.

**Mark size**, above the filters' ticks, sets the size of all the marks of what the filters
find, together, in the same way: from **x0.25** to **x3**, right-click for **x1**. A larger
mark is also found by the pointer over its whole size, and a click on a mark selects its
station if that station is shown (a point near the pointer comes first). In a project the
size is kept with the project; with none open it lasts the session.

**Colour by**, at the top of the Layers list, colours each survey station from the project's
stored figures. **Off** leaves the theme's colours. **Faults** colours the stations by the
stored fault count and **Mean RMS** by the summed RMS divided by the number of samples.
**Receivers** or **Sources**, and **All traces** or one component (Hydrophone, Vertical,
Inline, Crossline), choose which figure. Faults and Mean RMS run from zero to the highest
value, with a no-data swatch. Point at a station to see a description such as "faults 8
(error 0.5)", "mean RMS 2.5 (1 sample)" or "no stored count".

**Mean SNR** divides the pooled sum in dB by the number of measured units at each station.
Rows with zero measured units contribute nothing. The legend runs from blue at the lowest
measured station mean to yellow at the highest, with labels rounded to one decimal place.
Values that round to zero are labelled `0`. Colour bars make room for their end labels,
and the missing swatch has its own row below the labels.
A single measured value uses the midpoint.
Unmeasured stations use the "not measured" swatch. With no measurements the legend shows
only that swatch. Point at a measured station to see its mean and count, for example
"Mean SNR -4 dB (3 measured units)" or "Mean SNR -2 dB (1 measured unit)".

Another connection's commit recolours the stations, and so does this program's own write
to the project's job tables (a shot log
stored, the shot table cleared, the survey's rows filled); the colours drawn stay until the
new figures are read. Hiding a layer or the Preplot hides its coloured stations, and a
survey loaded later is coloured as it comes. The frame that draws them does not read the
store. Colour by is remembered with the map's other choices in your settings: after a
restart it comes back with the same figure, side and component.

When the shot table has shots with positions, the map shows them as one layer under
**Shot log** (on when the table has rows): its shots, as diamonds, on their own tick. See [Import a shot log](#import-a-shot-log).

Under the Preplot, **Template box** (off until you tick it) draws the box round the spread
planned for the record on show (dark, with its X record and how many receivers it plans)
and for the source under the pointer (orange): the receivers the relation (X) file plans
for that shot. For a file of receiver gathers it is the shots the O records plan for the
receiver. With no relation file loaded, give the template there (lines × stations, or a
distance box along and across the receiver lines). The spreads are generated using the
same SPS reading choices as the survey on the map, and the box says **Generated**.

In **Layers**, point at a control for help. The tip wraps and can stay visible while
you press. If it opens in its own window at the edge of the map, viewSEG ignores
keyboard focus on that window so the control still gets your click.

Under the Preplot, **Pre-plot fold** (off until you tick it; dim, with the reason, when the
survey has no relation (X) records or no stations with coordinates) draws a heat map of the
fold the survey planned: for each bin of a grid laid on the midpoints of the source and receiver
pairs the X records list, how many pairs fall in it, from none (left clear) to the highest
fold in the Viridis colours, under the points, with a legend in the bottom-right corner. The
grid follows the receiver lines; its bin is half the receiver interval along them by half the
source interval across them, unless you type a size under **Bin along the receiver lines** or
**Bin across them** (in the survey's unit). Changing either size counts the fold again.
The map's fold follows the sizes at once. Job counts go on with the grid their stored
fold was counted on.
Each project remembers its own sizes. Clearing a box returns that direction to the
natural bin size, which is also the default for a new project.
It is counted in the background ("computing" beside the tick) and kept for a bin size you
used before, until the survey files change. Under the tick: how many pairs fell in how many
bins, the highest fold, the pairs outside the grid (a station far from the rest) and those
without coordinates. Point at a bin and the description adds "fold 12 (inline 3, crossline
41)". Zoomed far out, a block of bins is drawn as one, in the highest fold of the block.
A size that would make too many bins is refused with a sentence, not counted.

Two more ticks sit under it, on the same grid (the same bins, whatever the bin sizes). **Actual
fold** counts the traces recorded in the seismic files the Files window lists (SEG-Y, SEG-D and
SEG-2; the subfolders' files too when **Include subfolders** is on): each live trace is counted
once, in the bin of the midpoint of its source and receiver, a killed trace (yours or a trace
rule's) too: the fold is what was recorded, and the line under the ticks says how many of the
traces counted are killed. The survey the grid is laid from
(the survey files on the map, in a project or not) is joined to each file's trace headers in
memory first, with the join options (the project's, else those set last) and the station moves
(as Output does for a file it opens itself; no file is changed), so a file with station
numbers and no positions of its own takes them from the survey. When the project's stored
survey is another than the one on the map, the map's is used and the line under the ticks
says so. Left out, and counted in the line under the ticks: traces
that are not live (dead or auxiliary), traces with no coordinates and no midpoint, and traces
outside the grid. A file that gives no source or receiver positions, and
that the survey does not place, is named in that line; when no file gives any, the layer says
so and draws nothing (a recording of receivers alone, as a continuous one is, has no source
positions and so no fold, and the layer says that), and when every trace falls outside the
grid it says the files' coordinates may be in another unit or frame than the survey; a file
that cannot be read is skipped with its reason. A file listed twice (a link to a file of a
subfolder) is counted once and the line says so; copies of one recording in the folder (a
converted copy beside its original) are different files and are counted twice. Each file is
read with the default options: one opened with **Reopen with options** is counted as the
defaults read it. A file changed is counted again even within the same second (its time is
compared as finely as the file system gives it). The legend is
titled "Actual fold" (0 to the highest fold, Viridis), and the description of a bin adds
"recorded 10 (planned 12) at inline 3, crossline 41". **Fold difference** draws the pre-plot
fold less the recorded fold in each bin: red where it is short of the plan, blue where more
was recorded than planned, a light grey where the two agree (so the bins as planned show on the
white map), the largest difference at either end of the legend "Fold difference (planned -
recorded)", labelled "short" and "more"; a bin with no plan and no trace is clear. Zoomed far
out, a block of bins shows its largest difference, the shortfall where a block holds a
shortfall and an excess of one size. The fold bar makes room for all its labels. In a
narrow window the legend stands above the scale bar, and its title wraps to fit the plot.
Its description says "2 short of the plan" or "2 more than planned". Only one of the three fold
layers is drawn at a time: ticking one unticks the others. Both are dim, with the reason, when
the survey cannot give a pre-plot fold or no seismic file is listed ("No seismic files are
listed in the Files window."), and while the folder is still being listed. They are counted in
the background, several files at a time, and counted again when a file is added to the folder
or changed, a trace is killed or restored, a station move changes, or a survey is loaded. A
count after a file was added or changed, or a trace killed, reads only those files (what the
others came to is kept, within the memory the fold maps may take); while it runs, the map
counted last stays, with "updating..." beside the tick, in the legend and in the line under the
ticks, so a folder still being recorded keeps its map. It goes at once for another survey,
other bin sizes or another folder.

**Stored fold**, above those ticks, draws the project's stored fold instead of counting the
files. It uses the grid the project shows, or the grid the counts were made on when none is
shown, and the folder, the bin size and the azimuth do not change these bins. The project
keeps the recorded fold only. With no fold layer ticked it draws the recorded fold
(**Actual fold**: "recorded 1 at inline 11, crossline 21"). **Pre-plot fold** is the
survey's own pre-plot fold, as without Stored fold. **Fold difference** is that pre-plot
fold less the stored fold, bin by bin ("3 short of the plan"), so it needs the survey's
relation (X) records, and the pre-plot fold must be laid on the stored grid: with another
bin size or another survey the difference is not drawn, its tick is dim, and the line under
the ticks says why ("No stored fold difference: the stored fold's grid is not the grid of
the pre-plot fold (another survey, or other bin sizes)."). The legend and the description
are the layer's, and a bin whose stored error is not zero adds it: "recorded 1 at inline 11,
crossline 21 (error 1.5)". A count past 32 bits is divided by one scale for the whole grid;
such a grid gets no difference, since the pre-plot fold is not divided. A grid of more than
four million bins is refused. It is read in the background and drawn from that copy; a frame
does not read the store. The map of it is made in the background too ("Draw the stored fold
on the map" in the Jobs window). It is read again when another connection commits, or this
program writes the project's job tables; the map drawn stays until the new one is made, and
the line under the ticks adds "Reading it again...". Like Colour by, the Stored fold tick is
remembered in your settings and comes back after a restart.

Under the bin sizes, **Offsets** and **Azimuth sectors** restrict the fold layers to one class
of offsets or one sector of bearings. Type the edges of the offset classes in the survey's
length unit ("0, 1000, 2000, 4000": three classes, at most 16; a class holds its first edge up
to but not including the next, so an offset equal to the last edge is in no class), then pick
the class to draw under **Draw** ("All", "0–1000", ...). Or type a number of azimuth sectors (2
to 36; the bearing is from the source to the receiver, in degrees clockwise from north, and
the first sector starts at north) and pick one ("45–90°"). Only one restriction applies at a
time: picking an offset class sets the azimuth to All, and the reverse. Edges that do not
ascend, are negative or are not numbers, and a sector count outside 2 to 36, are refused with a
sentence under the box, and the last good value stays. The legend and the description of a
bin name the restriction ("Actual fold, offsets 1000–2000 ft": "recorded 3 in offsets
1000–2000 ft, 12 in all"); the totals line says how many of the binned traces fell in no class
(an offset outside every class, or an unknown one) or in no sector (no coordinates to give a
bearing). The pre-plot counts the class from the source and receiver positions of the relation
records; a recorded trace is put in its class by the distance between its source and receiver
positions, or by the header's offset when it has no positions. The recorded fold keeps every
class and every sector of each file (both, when both are typed), so picking another class or
sector, or All, does not read the files again; typing other edges or another number of
sectors does. Many sectors on a fine grid need much memory and are refused beyond a budget.
The edges are kept exactly as typed.

Under the Recorded, **Shots in the folder** rings the survey's sources whose record is in a
file of the folder listed in Files (read in the background, while a survey file with
sources is loaded): point at one and its description names the file; click it and the plot
shows that file at that record. The list says how many of the survey's sources have a file;
a folder listed again is not read again (what was found is kept with the index cache).

Under **Filters: the record shown**, tick what to mark on the map in the record shown, each
in its own colour, with its count beside it: traces **dead** in the headers, **not
decodable**, **killed**; **noisy**, **louder than its neighbours**, weak and **not judged
for noise** (below), **clipped**, spiky, constant, DC offset, all zero, not a number
(processSEG's amplitude checks, default thresholds); stations **missing from
the template** (planned in the X file, no trace in the record), traces **not in the
template**, stations **recorded twice**; auxiliary traces, traces **without a position**,
**reversed** ones; the shots whose X record stands out from its template (**spread not
the template**); and **header position disagrees with the survey**: the file's own header
receiver position (read from the file, not what an import or a station move made of it)
against its position in force, the station's in the survey it was joined to or the station
move that applies; any format. Beside it, the tolerance: "more than [ 5 ] m from the survey",
in the survey's unit (5 m by default, 16 ft when the survey is in feet; 0.1 to 1000; empty the
box for the default), kept with the settings; a number typed is kept as typed, so a survey in
another unit loaded later reads it in that unit. A marked trace is the one to move the station
for: "To the position in this trace's headers" (under Move this station), after which it is no longer
marked and the list says "1 station moved to agree with the headers". A source that is off
marks its source point on the map, not the receivers' traces, and the list names it ("The
source 1/1001 is 25 m from the survey."). When most of the record's stations sit the same
distance and bearing from the survey, they are marked and the list says so, with the stations
off by more than that counted apart ("26 stations sit about 50 m east of the survey (the same
shift for all of them: check the survey file or the coordinate frame); 4 more are further
off."). It says "not checked" and why, never a count of 0, when it could not compare: when no
record is shown, with no survey joined, where coordinates are angles (degrees, arc seconds),
with no station or header position to compare, on a signature file,
on a receiver or CMP gather ("a gather held in memory has no recorded positions": its traces
carry the positions in force, not what the headers of their files recorded),
or where the header positions are the survey's times 3.2808 or
0.3048 (feet against metres: most stations so, or every station of a small record). A file
not joined to the project's survey is compared with it by the stations its headers name, and
the list says so. The positions compared are those of the map's **Recorded** layer, taken when
the file was opened and kept while it is open. The check can use them without an index cache and
after the original path is renamed, replaced or removed. They use the vendor map layout selected
when the file was opened. Reopen the file to use a new layout. With **Correlate** on, the raw
file's answer is shown: its header positions against the survey it is joined to. When reading the
positions was cancelled or failed, the list says that they were not taken and that a survey join,
or opening the file again, takes them. A trace
whose station the survey does not have is not judged. The list says how many ("12 traces'
stations are not in the survey: not judged") and leaves them unmarked.

**Low SNR** marks and counts traces in the record shown whose measured signal-to-noise
ratio is below **Minimum SNR (dB)** under **Project > Project settings... > QC limits**. The filter
is available once you set a minimum. A trace without an SNR measurement keeps its reason
in the first-break readout and stays unmarked by this filter. If no trace was measured,
the filter says **not checked**. If you clear the minimum while the filter is ticked,
you can still untick it in the Map.

The first-break overlay's flags are filters too: **first break off the model** (the pick is
farther from the record's model than the record's own scatter allows, or the break was found
far off it) and **first break off its neighbours** (the pick differs from those of the traces
beside it on its receiver line). They are the overlay's own result for the record shown, as
its Seismic window shows it or would with the overlay on (its pick choice, its given model),
so the map and the plot mark the same traces; ticked with the overlay off, the picks are made
all the same ("computing..." beside the tick, never a 0, while they are) and the overlay
stays off. Where the overlay has no model (no offsets, no coordinates, too few picks) they
say "not checked" with its reason; the traces with no break found and those beyond the
offsets where breaks are seen are not judged, and a line under the list says how many. A
station marked by a first-break filter and by "header position disagrees with the survey"
is the clear case for "Move this station". Hover a filter for what it counts; **Select** selects its traces in the
plot; point at a ringed receiver and its description says which filters mark it.

**Noisy traces and the area left out.** With a relation file, **noisy** and **weak** are
judged only inside the record's template, the stations the relation records plan for it:
the traces outside it are counted as "N outside the template" among those not judged, are
never flagged, and do not count in what the others are judged against. Without a relation
file for the record every trace is judged. A tick in Project > Program settings, "Only inside the
template, when a relation file gives one" (on by default), turns this off. The traces
nearest the source are loud, and are not
noisy, so the test leaves an **exclusion area** out of its judgement and judges the rest.
With one of the noise filters ticked, the Layers list says under "Filters" which rule set
the area ("Area set by the first-break model", "Area set by a radius from the offsets or
coordinates in the trace headers", "Area set by 8 stations either side of the source on
each line", or "No area: every trace judged (no offsets, coordinates or station numbers)")
and how many traces were **not judged**: inside the area, with the sensor or station
unknown (a trace that was not judged is never shown as good), or of a node with a
component missing. **Louder than its neighbours** is its own finding, a station far above
those either side of it on its line; **noisy** and **weak** are judged against the traces
outside the area. In a **receiver gather** the area holds the shots too close to the
receiver. The Seismic window draws a quiet grey band behind the traces not judged while
one of these filters is ticked. **Project > Program settings...** chooses how the area is set:
**Automatic** (the first-break model, else a radius from the offsets or the headers'
coordinates, else a number of stations, else every trace judged), **A fixed time** (on the
first-break model: the window says when the record has none), **A radius** (in the
offsets' unit) or **A number of stations** (8 by default; each receiver line is counted on
its own, so the count never runs onto another line), with a tick for counting on every
line and not only the lines the shot reaches. A number you type acts as you type it. Whatever
you choose, the components of unrotated nodes are never compared across nodes: the
hydrophone is judged on its own, and a node on the energy of all its motion traces.

![Land sample, field record 3: the template box of X record 3 (96 receivers planned), filters on](../images/land-map.png)

Untick a group to hide all of it (its layers keep their own ticks, greyed out, for when it
comes back), or a layer to hide that layer alone; the highlight (the record on show, the
selection, and the source and receiver of the trace under the pointer in the plot) has its
own tick, and a hidden layer's points are not highlighted either. The groups you hide are
remembered. The gear chooses where the description of the dot under the pointer goes: in
a box beside the pointer (the default), or in a strip along the map's bottom.

### Underlays

An **underlay** is a GeoTIFF file (an aerial picture or a scanned map) drawn under the
survey. Open the map's gear menu and choose **Add underlay...**, or drop a `.tif` file on
the map. Up to eight go under one map. The file is read where it lies, in pieces for the zoom,
and never changed. The Layers list has a group **Underlays**: each row has a tick that shows
or hides the picture, an opacity slider (to fade it), up and down buttons for the order, and
a menu **...** with **Choose system...**, **As the file says**, **Find...** (for a file that
moved) and **Remove from the map**. A line under the name says what is wrong, for example
that the file is not found or that its tags name no coordinate system.

In a writable project the underlays are kept with the project, with their
order, tick, opacity and chosen system, and the Project window lists them. Without a project
they last the session. Which files work, how a picture is placed and what an agent may do
with them: [the map](../plot-window.md#underlays).

### The project's coordinate system

The **Project** window has a **Coordinate system** section: a header that opens and closes, as **Sensors**, **Survey**, **Underlays**, **QC limits** and **Job counts** do (closed until you click it). **Choose...** (**Change...** once
one is set) opens a list of coordinate systems you can search by name or code; pick one and
press OK. **Clear** takes it away. Survey files and underlays given in another system are
transformed into it, and with none set their coordinates are drawn as the files give them.
The list also shows, under **From the files' headers**, the system each survey file's headers
name, with a **Use** button.

The system is locked while a survey is imported. **Change...** and **Clear** say "remove the
survey files to change it" (Project > Survey > Clear survey does that). When the survey's transformation
reports missing datum grids, use **Datum grids...** to see their names and download addresses.
After installing a grid, re-import the survey with the seismic file open to refresh the list.
The grid view stays open until you close it, even if the survey is cleared.

**Project > Close project** reopens the default project. To open another project, viewSEG
must be able to write to its folder and take its lock. If either check fails, the current
project stays open and viewSEG shows the reason.

When a seismic file's headers state a coordinate system and none of those is the project's,
Messages warns about it once for that file: its coordinates are used as they are, not transformed.
More: [Coordinate systems](coordinates.md) and
[Projects](../project.md#the-projects-coordinate-system).

### The plot and the map, linked

Move the pointer over a trace in the plot: its **source and receiver light up on the map**
(orange, the plot's hover colour). Move it over a receiver on the map: **its trace lights
up in the plot**, in the same colour; over a source, its whole record does. The record on
show is always marked on the map: its receivers in a darker shade (the spread it was
recorded on), its source larger and outlined. With the pointer on a trace, `M` selects its
receiver on the map and zooms the map to it, a few station spacings round it (the plot's
right-click menu has it too). Try it on the land sample:

```
bin/viewSEG samples/land/shots.sgy samples/land/land.?
```

Record 1 of 6 opens (FFID 1, source 2001:101, 96 traces). The map draws two receiver
lines and the six sources, and the scale bar reads ftUS. Field record 3 has one dead
trace; its template box, once ticked, reads "X record 3: 96 receivers planned".

The positions come from the trace headers' coordinates, or from the survey files by the
stations the headers name (line and point); a trace whose headers give only its record
and channel finds its stations through the relation (X) file. When nothing lights up, the
**status bar says why**: a trace with no place on the map (an auxiliary trace, a station
no survey file has), a receiver no trace of the open files was recorded at, or a source
whose traces are all in other records. Once the survey is **imported** for the seismic
file (below), a survey file's dot also lights up the traces whose headers name no station.

The **Plot and map** layout (Window > Plot and map) puts the plot and the map side by side,
as large as each other.

### Import a survey

Field records often carry stations, or only record and channel numbers, and no
coordinates. Choose **Project > Survey > Import survey** or open or drop survey files,
then press **Import**. The survey files go on the map and their stations are matched to an open
seismic file's traces, so that each trace has its source's and receiver's coordinates
(and its stations, offset and midpoint): **in memory only, the file itself is never
changed**. The **Import survey** window goes in the order of the work:

- **Survey files**: those loaded, ticked (untick one to leave it out); **Add files...**
  adds SPS files (S, R, X, O) and SEG P1 files. The window checks file types again when
  you reopen it or add a file again, and when a file listed in the Files window stops
  changing. A changed type leaves the survey on the map as it was until you import again.
  If you choose a CSV file through
  **All files**, the window refuses it. The survey units under **Coordinates and units**
  come from the files' headers. The first 64 KiB are read on a background
  job when a file is chosen. SPS gives the unit in H20 and H201 (`feet` with
  0.3048006096 m a unit is US survey feet, 0.3048 international feet). SEG P1 gives
  it in H2000. "The SPS headers say ..." is written under the box. Files that say
  different units are named in a warning, and the first is taken. For an SPS file already
  kept in the project, Import uses its saved reading choices when no new choices are given.
  Update merges the changed original with its latest saved choices. Stations the original
  no longer names stay in the survey and are counted in Messages. A file with no saved
  reading choices uses the SPS specification.
  Select an SPS row with **>**. Enter **Header rows** or click **Use n** to accept
  the proposed count. If the records lack a letter in column 1, set **Read as** to
  **Receivers**, **Sources** or **Relation**. This skips exactly the count you entered.
  Check the refreshed lines before clicking **Import**.
  With selected columns or a forced record kind, the file needs at least one line with the
  required values. Every SPS station needs line and point identifiers, easting and northing.
  A relation needs its field record, source line and point, first and last channel,
  receiver line, and first and last receiver. A relation can use text line or point
  names in SPS 1.0. Every SPS import counts records missing these values as unread and
  skips them, so a held station keeps its position. If no line fits the selected columns or forced kind,
  Messages names the missing values and says to set the columns in Import survey; the
  project survey stays as it was. With default columns, Merge and Overwrite also stop
  if an X or O file has only incomplete records. Messages lists the required fields.
  If a text name alone rules out a record, it explains that only SPS 1.0 accepts
  text names for relations.
  Once their kinds are known, the [file rows](../project.md#survey-file-rows) keep the last X
  relation file you add or tick. If two X files still reach Import, the import refuses them and
  leaves the map and project as they were.
  X records (field records,
  the source domain: shot gathers) and O records (receiver gathers, the receiver domain)
  can be imported together: the Project window and Messages count them apart ("96 sources,
  384 receivers, 96 X records, 96 O records"), and the layer's summary says "X records for
  ... field records" and "O records for ... receiver gathers". A file's X records are
  receiver-domain when it was named `.ops` as imported; the project keeps that choice, so
  reopening restores the same relation domain. A project import adds or updates the
  receiver and source stations named in the selected files. Stations they omit stay.
  A refused import leaves the previous survey in place.

  **O records from X.** An X record lists the receivers that recorded a shot.
  An O record lists the sources recorded at a receiver station. Receiver gathers
  use this second view. When you import an X file without an O file, viewSEG derives
  the O records from X and stores both in the project's records database. The generated
  entry has the X file's name with an `.ops` extension. It appears as "O, made from
  the X file" without a checkbox. No file is written beside the original or in the
  project folder.

  Importing a new X file or updating it from the original replaces the previous
  relations. Choose your own O file with X to use its records. Reopening restores
  the records from the database. For an import kept only for this session, receiver
  gathers and receiver-side reports can use X directly when there is no O file.
- **Match to** shows the seismic file in the plot. You can choose another open file.
  With no seismic file open, it reads **(none: the survey is put on the map only)**.
- **Options** has two sections that start closed. Import uses your choices even
  after you close either section.

Open **Coordinates and units** to check the survey and seismic file units and the
coordinate reference system the seismic file gives, if any (SEG-Y Rev 2 stanza,
SEG-D Rev 3 location data). Under **Coordinates the headers give**, keep the
coordinates and fill gaps (the default), or replace them with the survey's.
If every header coordinate is (0, 0), they all count as missing. The window remembers
this choice. Unit conflicts, survey files that disagree, warnings from a file's own headers
and unreadable headers appear in the footer directly above **Import**. The footer stays
visible as the file list and preview scroll, even with **Coordinates and units** closed.
It shows up to four warnings for unreadable headers.

You enter a unit **once at most**. The survey's box starts at what its headers say; the
seismic file's at what its own headers say, but where they say nothing, or only "feet"
(a SEG-Y file's measurement system cannot tell international from US survey feet), it
takes the survey's unit, and a dim line says so ("The headers say feet; taken as US
survey feet, as the survey says"); a CRS in the file that names its unit (US survey foot)
settles it too. Only units that cannot both be right (metres against feet) are a warning.
You need not wait for the reading: a unit you did not choose is taken from the headers
as the import reads the files. **Confirm, or correct** when the headers are wrong: a unit you choose is kept for the
session, for those survey files (or that seismic file), and no later reading replaces it;
it is shown as "(yours)", a survey of other files shows what its own headers say, and
**As the headers say**, the first entry of the dropdown, takes your choice back. Choosing
another file in the seismic file's box shows that file's unit. Nothing is converted; the units label the map's scale bar and the
status bar's coordinates.

Open **Line names and channels** to **Use the trailing digits of line names**
(for example, `CLT4960` becomes line 4960 in SPS 1.0 and P1), enter **line names
as numbers** (`name = number`, one per line), or choose **several channels per
station** when an X record's channel increment covers each station's components.
Here you can also choose how Records matches traces to relation records (automatic
by default). The window remembers these options. Line-mapping problems also appear directly
above **Import** and stay visible when **Line names and channels** is closed.

The **Overwrite the whole survey** box is a project import. It is shown only while a
project is open, and it is off each time the window opens. With the box off, Import
merges receiver and source
stations and replaces any relation domain the import supplies. No source is removed.
Each SEG P1 shot that names a line or point merges like an SPS source. A blank reshoot
uses index 1. A file with only angles uses longitude and latitude. In a file with grid
positions, a shot missing either grid coordinate counts but stays off the map.
Turn the box on to replace the entire project survey. For each selected kind in a file,
Merge must be able to keep at least one record. The import must retain at least one station.
Leave the box off to replace relations alone. Before you press **Import**,
the window names what it will replace: the receiver and source stations the project holds,
on the map or not, and its X and O records. If the project holds no survey yet, it says so.
If a finished overwrite read neither X nor O records, it says the project now holds no
relations. An import refused or failed before it is stored leaves the held survey as it was
and does not say the survey was replaced. If the survey is stored but the map cannot be
made again, Messages says so and the previous map stays until you reopen the project.

Press **Import**. The SPS and P1 files not on the map yet are loaded onto it, and the
survey files are read and matched to the traces while the plot goes on; only then, for
the moment the keys change, the plot lets go of the file (it keeps its picture), and it
shows the record again with the survey's values. Import reads each survey file again, even
when it is on the map and the folder list has yet to show a change. The map shows the
records the project holds after the import. If the project import cannot read a
selected file, Messages names it and says why, and the project keeps its previous
survey. Check Messages or the import report after the map reloads. Points you selected
on a layer that leaves the map are no longer selected.
A map that showed all it had shows the whole survey then. A map you zoomed in stays
where it is. Wait for the protected steps of a project import to finish.
When **Cancel** appears beside the Import survey progress, it stops the import and leaves
the file and the map as they were. With no seismic file open, Import puts the survey on the map only
(open a file and import again to match its traces).
The **Last import** section shows the report. Messages keeps a copy.

- how many **source and receiver points** are on the map, from which files;
- how many seismic traces **matched** the survey (their source and receiver stations are
  in it) and how they were matched. A separate sentence counts the traces matched by
  record number and channel through the relation file;
- how many did **not**, and **why**: the headers' lines are not the survey's (a numbering
  a hundred times larger, say), line names that are text (turn on the trailing digits),
  record numbers that are not in the relation file;
- what became of the coordinates the headers gave (kept, and how far they are from the
  survey's; or replaced);
- what the survey files' headers say of the datum, the projection and the units.

With a seismic file open, the **Last import** report ends
with a table of stations whose transformation used a ballpark operation or failed. Each row
gives the line and point, what happened, and the original X and Y in the survey file's units.
For SEG P1 angular coordinates, the row identifies grads or degrees, minutes and seconds (DMS).
Scroll within the table to see more rows or to read across a wide row. A map-only import
summarizes coordinate warnings with up to ten stations per kind and a count of any remaining
stations. Short summaries identify stations by line and point, including numeric SPS stations.

Under **Last import**, **Select unmatched traces** selects traces that lack a survey source or
receiver in the plot and on the map. If the current record has none, the plot shows
a record with unmatched traces.
Values from the survey are drawn in the accent colour in the display header over the
plot, in the box of header values at the cursor, and in the status bar (the offset, the
stations, the coordinates); their tooltip says they came from the survey. The map shows
the file's own sources and receivers at the survey's places, and the Records window
checks each record against the survey's relation records. A file closed and opened again
is read as it is on disk: import the survey again (the window keeps your files and
options).

**Survey files that give latitude and longitude and name no datum** are not placed into the
project's coordinate system on a guess. A direct load is refused ("... its headers name no datum:
use Choose system... in the Files window."). The Files window shows
one line naming the waiting files of that load (at most 3, then a count), with
**Choose system...**. Press it, pick the geographic system they are in and press **OK** to
choose it for the waiting files and request a load onto the map. At most 32 files keep a choice,
including files already loaded. **Messages** names the oldest choices dropped to make room.
A waiting file whose choice is dropped stays waiting. With 33 waiting files and no
other file with a choice, this happens to the first waiting file.
If survey work is running, the choice is recorded and the load is refused. Open
**Choose system...** and press **OK** again when the work ends. viewSEG does not check that
the files are in the chosen system. **Cancel** changes nothing: they
stay refused and the line stays. Files whose headers name their system load as before. A wrong
choice is undone by **Project > Survey > Clear survey**, which also forgets the choice: load the files
again and the line returns. The button's chooser lists geographic systems only. A projected
system chosen for such a file another way (an agent's `choose crs`) is not kept: the load is
refused, and loading the file again shows the line. A file
whose headers state a projected system, and whose coordinates are latitude and longitude, stays
refused, and that refusal does not offer a choice. With a seismic file open, Import survey
refuses every such file in one sentence and names them on the line. The refusal and the
button's tooltip say to import the survey again to match the loaded survey to
the open file's traces. A file already on the map (loaded while the project had no system) is
refused until the survey is cleared (**Project > Survey > Clear survey**), by a load as by Import
survey, and is not named on the line.

**Clear survey** takes the imported survey away again, when you want none (**Project >
Survey > Clear survey**, the **Clear survey** button of the Import survey window, and in the Project
window beside the project's survey). The traces show their own file's coordinates again (the
open files joined with the survey are read again: their selection and windows stay), the map
loses the survey's points, and the project clears the survey from its records database and
document. Any `survey/` folder from an earlier version stays on disk.
While an import is running (of the survey, or **Project > Database > Import**), Clear survey is refused with "Survey work is running: try again when it ends". Ask again after the import finishes.
Clear survey asks first, and says the survey files on disk are not touched; the
seismic files are never changed. There is no undo: to have the survey again, import it again.
The item is disabled, with the tooltip "No survey is imported", when there is nothing to clear.

```
bin/viewSEG samples/land/shots.sgy samples/land/land.?
```

then Project > Survey > Import survey, Import (or open only the record, and choose the three
files with Add files...): 6 source points and 96 receiver points are on the map, and all
576 seismic traces match by the stations in their headers. The coordinates the headers
give are kept: they are the survey's. Messages quotes the SPS headers: NAD83, Texas
South Central, US survey feet, factor 0.3048006096. The file itself is never changed.

### Import a shot log

**Project > Shot log > Import shot log...** reads a table of shots (CSV, or a text file with commas, tabs,
semicolons or spaces). The Shot log window opens once a file is chosen, docked as a tab
beside Jobs and Messages under the plot (drag it elsewhere, or close it with its close
button). **View > Grids > Shot log** brings it back. With no project open, the window says the log
is for this run only. In a project whose database cannot be opened, the log
fills a shot table for this run only (shown, put on the map and exported as SPS like the
project's, but not edited, and gone when the project closes), and Messages and the window's
top line say it is not kept. With a project open, the window names the project.

In a project the log goes into the project's shot table, in the database only, matched by
each shot's time: a time already there takes the file's values, a new time is added. There
is no copy of the file in the project and no list of loaded logs: the table is the one shot
log, and reopening the project reads it again. A user can no longer switch or remove logs by
name, keep the file's original row order, re-map a stored
log offline, or restore a cell to the archived file's value. Importing again overwrites
edits in the columns the file supplies; a column it does not supply keeps its value. Before anything is written,
the column map is shown, on the file just read: the delimiter, lines to skip, whether the
first row is a header, whether a time written as a calendar date is UTC or GPS, the time
pattern, values that mean missing, and one row per column (its header, the first three values,
and what that column means). **Apply** accepts that map and the import goes on; **Cancel**
discards the file and writes nothing.
A remembered map that matches the file and already has **GPSTB** or **Time (UTC)** skips that
dialog, and Messages says "Columns set as in the last shot log." A log whose accepted map has
neither is not imported, and Messages says why. When the table
holds shots the file does not have, the program asks first: **Remove** takes them out with
their results, **Keep** leaves them, **Cancel** imports nothing. A running log that only grows
goes in without a question. While that merge is writing, closing, opening or starting a
project, or quitting, asks once, naming the import of the log. Looking at the table before
anything is written does not ask. Messages then says how many shots are new, how many the table
holds, how many were removed, how many rows were skipped because their time could not be
read, and the first time the file holds twice (the first row is kept; change the time in the
file and import it again).

The top line names the shot table and gives how many rows and columns it has and how many
problems the grid lists. A file is read with another column map by importing it again and setting the
map in that dialog: the shot log window has no **Columns...** of its own, because the
program keeps no copy of the file to read again.

What a column can mean is a short list: **Ignore**, **Time (UTC)**, **GPSTB**, **SEQ**,
**FFID**, **Status**, **SailLine**, **SourceLine**, **SourcePoint**, **Index**, **Depth**,
**Water Depth**, **X**, **Y**, **Z**, **SourceType**, **SourceID**, **Uphole** and **User
defined**. The names from Time (UTC) to Uphole are the system's columns: the program
refers to them by name (the clock, the follow, the map, the SPS export and the slice by
shot log), and each can be chosen for one column only. GPSTB is the GPS
time break in microseconds since the GPS epoch; Uphole is the uphole time in milliseconds.
A column marked **Ignore** never enters the table: it is not shown, not exported, and no
problem is counted for it. Every other column is **User defined**: it keeps its text, shows
in the grid under a name of its own, and the name starts as the header's. A user defined
name cannot be one of the system's names, whatever its capitals, spaces or punctuation
("source line", "Water_Depth"), nor Ignore, nor another column's name; the dialog says why
under the name, and **Apply** stays off until it is fixed. A header that uses a system name
for a column left user defined gets " (file)" after it.

Each shot has one instant, and slicing and matching use it. When **GPSTB** is chosen the
instant is read from it alone: a row whose GPSTB is empty, a missing value or does not read
has no time, Problems says "GPSTB missing" on that row, and the row is not sliced or matched
by time; Time (UTC) is never used for it instead, so two clocks are never mixed in one log.
Without GPSTB the instant is read from **Time (UTC)**. If both are chosen and a row's two
differ by more than a millisecond, Problems says so, naming both values and that GPSTB is
used. **Time (UTC)** is chosen for at most one column, like every other system column, and the
dialog refuses a second. Its cell is read by one pattern for the whole column: a text such as
`2024-03-01 00:00:00.5` or `2024-061 00:00:00Z`, or seconds or microseconds since 1970. The
program decides the pattern from the cells it samples (the first 64 rows) and shows it ("Time
(UTC) is read as yyyy-mo-dd hh:mi:ss"); type another when it is wrong. In a pattern `yyyy`
(four digits) or `yy` (two: 50 to 99 is 19xx) is the year, `ddd` the day of the year, `mo` the
month, `dd` the day of the month, `hh` the hour, `mi` the minute, `ss` the second, `f` the
digits of the fraction of the second (read to the microsecond, half up, after a dot or a
comma), `u` whole microseconds, and any other character must be there as written:
`yyyy-mo-dd hh:mi:ss.ffffff`, `dd/mo/yyyy hh:mi:ss`. A `Z` at the end is accepted. `mm` is not a field,
because it could be the month or the minute: write `mo` or `mi`. The whole pattern can also be
`epoch seconds` or `epoch microseconds`. A field takes at most its width in digits, so a long
run of digits does not match rather than read as something else.
The **Presets** list beside the pattern box fills it with **Unix microseconds**
(`epoch microseconds`), **Unix seconds** (`epoch seconds`) or one of three calendar forms; the
box stays free text. Choosing Time (UTC) for a column of 15 or 16 digit numbers (10 digits for
seconds) fills the box with `epoch microseconds` (`epoch seconds`) at once, so the answer to
"GPS or Unix: choose GPSTB, or Time (UTC)" is two clicks; the numbers may as well be GPS
times, which is why nothing is read until Time (UTC) is chosen and **Apply** pressed.

The program proposes a pattern only when it is sure. It does so for a four-digit year first,
followed by a month and a day (`-`, `/` or `.` between them) or by a day of year, then an
hour, a minute and a second, in the same form on every sampled row; a fraction of the second
on some rows and not on others is read where it is there (`.ffffff`), and a `Z` at the end is
accepted. For a year and a day of year it does so when some day is above 12 or every day has
three digits. The form is decided from the shapes of the rows: a row of that form whose value
is not a date or a time (30 February, hour 25) is a problem on that row, and the other rows
are read. 24:00:00 is read as 00:00:00 of the next day. A month above 12 on any sampled row
may be a day, so then nothing is proposed. It does not guess a day or a month first
(`dd/mo/yy`, `mo/dd/yy`, `yy/mo/dd`), a four-digit year in the third place (`dd/mo/yyyy`
against `mo/dd/yyyy`), a time with a zone offset (`+01`, `-0500`), a column whose rows are in
different forms, or GPS seconds. The dialog then says "The time's form could not be decided:
type the pattern, for example dd/mo/yyyy hh:mi:ss", and until a pattern is typed no time is
read from that column (one problem at the top of Problems says so, not one per row). A column
of whole microseconds may be GPS microseconds or microseconds since 1970, and the number alone
cannot tell which: it is GPSTB only when its header says GPS (GPSTB, GPS time, TB, Time
break), and Time (UTC) read as `epoch microseconds` only when its header says UTC, Unix, epoch
or posix. Under any other header, or none, nothing is read from it until you choose: the
dialog and one problem at the top say "Time holds microsecond times, GPS or Unix: choose GPSTB,
or Time (UTC) and type epoch microseconds." Choosing Time (UTC) for a column of plain numbers
does not decide it either: until `epoch seconds` or `epoch microseconds` is typed, the dialog
says so and nothing is read. Plain seconds are read as `epoch seconds` only under a header that says UTC,
Unix, epoch or posix too; under a header such as Time they may be GPS seconds, which are not
read, and the dialog says "Time holds seconds, GPS or Unix: choose Time (UTC) and type epoch
seconds if they are Unix seconds; GPS seconds are not read." A time that does not read says so
in Problems with the row, the time and the pattern: "time '2024 361 23:59:xx' does not match
yyyy ddd hh:mi:ss".

When GPSTB is chosen, a time column whose form could not be decided is left user defined, and
the dialog says so ("Shot time is user defined: its time's form could not be decided, and
GPSTB is the time"); nothing is said at the top of Problems, because every row has its time
from GPSTB. Choose Time (UTC) for it and type the pattern to have it checked against GPSTB.

A log whose time is spread over several columns (a year, a day of year, an hour, a minute
and a second in columns of their own) has no Time (UTC) column: those columns are user
defined, named from the header. The dialog says "This log's time is spread over several
columns. Choose GPSTB, or add one Time (UTC) column to the file." When GPSTB is chosen its
rows have their instants from it. Without GPSTB or a Time (UTC) column the rows have no time
and Problems says the same at the top.

A header cut at spaces has more names than the rows have columns when a name holds a
space ("Sail line", "Day of year"): the delimiter is taken from the rows, and the names are
fitted to the columns so that each column keeps its own name in the grid and in the map's
popup. A name that cannot be fitted is "Column N", never a piece of another name. When the
rows have more columns than the header has names (a delimiter after the last value, say) the
names fit the leading columns and the rest are "Column N".

A project saved with the earlier column meanings (UTC seconds, year, day of year, gun array
and the others) opens as the same columns under the present names. Of the older time columns,
the first of UTC microseconds, else of UTC seconds, else of date-time text becomes the one
Time (UTC) column, with the pattern that reads it the same way (an older `mm` or `m` is
written `mo` or `mi`, and a single `h`, `d` or `s` is written `hh`, `dd` or `ss`; a single
letter directly before another field, as in `yyyymmddhmmss`, took exactly one digit, which no
pattern says now, so the dialog asks for the pattern again); the year, day of year, month, day
of month, hour, minute, second and microsecond columns become user defined columns named by
their old word, and are not read. If the log's time was only in those columns, the project
opens and its rows have no time until GPSTB or one Time (UTC) column is chosen; Problems says
so once at the top. Gun array, volume, pressure, heading, speed and text become user defined
columns.

The project remembers the column map of the last shot log imported, and does
not forget it when that log is removed. The next import, if no map is given, reads the file
with that delimiter, those lines skipped and that header setting, and uses those column
meanings when the file has the same number of columns and, if it has a header, the same
header names (a space at either end, or a capital letter, does not count as a difference).
When that remembered map already has GPSTB or Time (UTC), the import does not stop to show
the map again. A remembered map with neither still opens the dialog, so the time can be chosen.
A header name longer than 120 characters is not remembered and is not matched.
Messages then says "Columns set as in the last shot log." When the columns do not match,
or a header name is longer than that, the meanings are guessed, as they are when nothing
is remembered, and Messages says nothing extra. A project that cannot be written is not
opened, so it does not write a new map.
With no project open, nothing is remembered.

**Shots on the map.** When the project holds a shot table with positions, the Map shows
that table's shots as one layer, "Shots of Shot table", as diamonds, under **Layers >
Shot log**; with no project the table for this run is shown the same way, and **Clear shot
log** takes the layer off. Rows with no
X, or at (0, 0), are left off. Hover a shot to see its line, point and the row's
identifying columns. Edit an X or Y cell and the shot moves.

**Choosing shots on the map.** A click on a shot chooses the rows of the shot table (or, when
it has none, of the log) taken there:
all of them, because a shot can be taken twice (the shots with the same source line and
shot point, or, when the log has none, at the same place). The Shot log window marks them,
and the map draws their points as it draws any selected point. When the file the Seismic
window shows is a receiver gather whose traces can be told to shots (a time-sliced file,
as **Slice by shot log** makes), every trace of those shots is selected, as the follow of
the grid matches a trace to a row (by time, then by numbers), and the Seismic window shows the
record that holds the first one; a record on show that holds one stays. Which trace
belongs to which shot is worked out once for the file shown and the log, on a job (the keys of
every trace are read once): the first click chooses the rows at once and the traces when the
job answers, and every click after is a look-up. Ctrl+click adds a shot's rows to the choice or
takes them out, and Shift+click chooses the rows of every shot from the last one clicked, as for
any point on the map. When no trace can
be matched, the rows are still chosen and Messages says why once (a continuous receiver
gather is not made of shots: slice it by the shot log first; no file is shown; the file was
opened without trace keys; no trace of the file belongs to those shots). Hover a shot taken
more than once and the text says "Taken 2 times" and gives their times. A click on a row of
the grid chooses that row and selects its point on the map (its traces are not selected).
**Only selected**, beside **Problems only**, lists only the chosen rows ("2 of 120 rows";
"No rows are selected." when none is); it works with **Filter** and **Problems only**, and
neither changes what is chosen. **Follow the pointer** is the Headers window's option, the
same setting: with it on, the grid scrolls to the chosen rows when the choice changes, and,
with no row chosen, marks and scrolls to the rows of the shot under the pointer on the map,
as the Headers window's Trace tab shows what is under the pointer when none is selected (the
trace under the pointer in the plot is **Follow the plot**'s); with it off the grid never scrolls by itself, and marks
only the chosen rows.

The grid has one row per shot. When the project holds a shot table, the grid, Follow the plot
and a click on a row read that table (shots in time order). The first
column is the time in UTC, to the microsecond,
worked out from the time columns. A narrow column marks a row that has a problem; the
tooltip says what is wrong. The other columns are the table's own, with the header name
and, under it, what the column means. A click selects a row. Ctrl+C copies the row. A
right-click copies one cell. **Allow editing**, beside **Problems only**, starts unticked
and is unticked again when another log is imported or the log is cleared: until it is ticked,
a double-click or F2 opens no text box, the undo and redo buttons are not shown, and Ctrl+Z still undoes an edit of the file the Seismic window shows. A
double-click on a cell, or F2 on the selected cell, turns that one cell into a text box.
Enter keeps the text. Escape leaves the cell as it was.
Tab keeps the text and moves to the next cell. An edit goes to the shot whose cell was
opened: when shots come into the table or leave it meanwhile, the text box moves with its
shot, or closes when that shot is gone. The time column and the status column are
not edited: the time is the shot's key, so the table keeps the GPSTB or Time (UTC) column
the import read as the time column, not as a column of its own. A double-click or F2 there
opens no text box; to correct a time, correct it in the log file and import it again. A cell
shows its text as it was written ("1000.0" stays "1000.0", no decimals are rounded away).
The table keeps no copy of the file (only the table is kept), so an edited cell is not
compared with the file's text: the next import of the file writes the file's text over it.
The table lists its own named columns first and the mapped ones (SourceLine, SourcePoint, X,
...) after them; drag a header to change the order. Two
buttons in the top line, and Ctrl+Z, Ctrl+Shift+Z and Ctrl+Y while the window has
focus and **Allow editing** is on, undo and redo cell edits (up to 1000). An edit is written to the shot table in the project's database. A cell cannot hold a line break: the text box stays open and the reason is shown under it. **Filter** keeps rows whose time or cells hold the text typed.
**Problems only** keeps rows that have a problem. The **Problems** list names each
problem by its row of the table; a click shows that row's shot in the grid. A row the last
import left out because an earlier row of its file has the same time is listed there too,
by its row in the file and the row it repeats ("row 5 of the file: time ... as row 3, not
in the shot table"), and has no row to show; it stays listed until the next import or
**Clear shot log**. The top line counts the rows the grid has, and those rows left out among
the problems. Rows whose time cannot be read are counted in Messages.

**Sort and arrange the columns.** A click on a column's header sorts the rows by it, a second
click turns the order round, and Shift-click adds a further key: the header shows an arrow
for the direction and, with more than one key, the key's place (1, 2 ...). Time (UTC) and
GPSTB sort by instant; in any other column each cell that reads as a number (`12`, `-3.5`,
`1e3`, `inf`, `-inf`) sorts by its value (`inf` above every finite number, `-inf` below), and the cells that do not (`n/a`, dates) follow the numbers as
text without regard to case, so one cell of text no longer turns the column into text; rows
that tie keep the grid's own order (time order for the shot table); an empty cell (or `nan`) comes last whichever way the key goes. A cell of the shot table keeps the number reading of the import that wrote it, so a comma decimal stays a number after a later import that uses a point, and a missing-value mark of that import still sorts as empty. The sort only changes the
order shown: a row keeps its own place in the log, so a selection, an edit, a Problems entry,
**Only selected**, **Filter**, **Follow the plot**, the map's selection and Tab to the next cell
all go by the row, not by its place in the list. A sort of a long log is read a few thousand
rows a frame and made once ("Sorting..." shows meanwhile), not again until the sort, the
log or an edit changes. Drag a header onto another to move the column there. A right-click on
a header opens a menu: **Hide this column**, **Clear sort** (the file's order again),
**Reset columns** (every column shown, in the file's order, at its first width) and a list
that shows or hides each column. A column mapped to Ignore is not in the grid or in this
list. A column the layout does not know is shown at the end.

**The layout is kept with the project.** A project opened again shows its shot table: the
same grid, over the table's own columns
(every column the imports brought, named as the Columns dialog names them: `SourcePoint`,
`X`, a user defined column by its name), with the same sort, header menu, column drag and
widths, **Filter**, **Problems only**, **Only selected**, **Allow editing**, the follow lines
and a click choosing the shot on the map. The order, the hidden columns, the widths and the
sort are kept in the project by those names: they come back when the project is opened
again, also on another computer or with other settings. An import leaves the layout as it
is. With no project, the shot table and its layout are for this run only; the settings keep
no layout.

**Follow the plot**, beside **Allow editing**, starts unticked and is remembered.
While it is ticked, the grid shows the row of the trace under the pointer, of a
selected vibrator signature, or of the selected file, matched by time. One row
is scrolled into view, centred when it was not already shown, and highlighted
as a clicked row is. A line at the right of that row names it. Several rows at
that time, or none, leave the grid where it is and the line says so. A row
hidden by **Filter** or **Problems only** stays hidden; the line says it is
hidden by the filter. A click in the grid still selects that row until what is
followed changes. The tick does not turn on editing.

**Export SPS...** writes the shot table as an SPS file of source points, with the cell edits
made here (a project opened again shows it too; with no project, the table for this run). It
is dim, with a tooltip saying why, while a log is read or when no shot of the table has a
shot point. It opens a panel: the revision (2.1 or 1.0), the line to use
where a row has none (empty for none), the point index to use where a row has none, a point
code of up to two characters, and **Write the time** (day of year and time of day, in UTC;
SPS has no year, and the fraction of a second is dropped). **Choose file...** asks for the
file (first offered beside the shot-log file read last, or in the project's folder); the file chosen stays
chosen while the table changes. **Export** stays dim until one is chosen, and an existing
file or folder is never replaced: choose a new name. The file is written on a job, which also
refuses a name taken since it was chosen, and the panel says so. Messages and the panel say how many rows
were written, and which were left out and why (the first few are named, the rest counted):
a value that does not fit its columns, such as a missing easting, is not rounded or guessed.

The window stays open if the log is read again, if a project is opened or closed, or if
the log is cleared. `samples/land/shotlog.csv` is a small table of this kind.

**Project > Shot log > Clear shot log...** empties the project's shot table. With a session-only
table (a project whose database cannot be opened) it clears this run's table
and the project's stored shot log is not changed. The Shot log window empties and the map loses
the shots; an emptied project table brings none back when the project is opened.
The log files on disk are never opened for writing or removed. The item is dim, with a
tooltip saying why, while the table has no shots. A project that
cannot be written is not opened, so its table is not changed. Edits to cells are not
kept, and there is no undo.

### Slice by shot log

A node records for days without stopping. **File > Slice by shot log...** slices the recording
the Seismic window shows at the times of the shot table: one record per shot, holding the
recording's components, written to a new file. The item is dim, with a tooltip saying what is
missing, until the shot table has shots; no file need be shown, since the window has a **Choose file...**
button for the recording to slice, and says so until one is shown.

The window takes its shots from the project's shot table (its **Shot log:** line reads "Shot
table", or "none" while the table has no shots). It asks for the record
start and length in milliseconds. A start of 0 is at the shot, and a negative start includes
time before it. The length must be a whole number of samples. The window also asks how a start
between two samples is dealt
with (**Nearest sample**, **Linear**, **Cubic**, **Sinc**: Sinc is the most exact and the
slowest), the format (SEG-D or SEG-Y), a folder and a file name (the recording's name with
`_slice`). Under them it sums up what will be written: the shots whose record starts inside the
recording, how many rows of the log have no time and are left out, how many timed shots start
outside the file and are left out, the components and about how much disk those shots will take.
**Slice** stays dim while that count is being made, and when no shot starts inside. A slice is
not started only when even the smallest size it may take needs more than the folder has free:
nothing is written, and Messages names that folder and says how much it needs and how much
is free. A SEG-D slice that keeps the recording's headers is known to within 5% either way,
and is not started only when even the low end of that range exceeds what is free. It starts a job in the
Jobs window ("n of m shots"; Cancel stops it and removes the partial file), and Messages
reports what it found: gaps in the recording, overlaps between its segments that differ, and
how the records are numbered (by the log's file numbers when they rise in time order, else 1
to the number of shots). When it ends the window offers **Open the sliced file**. The recording
is never changed, and a file that exists is never overwritten.
The details (each field, the size estimate, gaps and overlaps, the part file) are in
[Slice by shot log](slice-by-shot-log.md).

## CMP gather by fold-map bin

With a project and survey open and the seismic files listed in Files, choose
**Process > CMP gather...**. Enter the **Inline** and **Crossline** as numbered on the
fold map. The dialog shows the range when the grid is known. You can gather before
drawing the fold map. The gather job checks the bin and gives the valid range in
Messages if the bin is outside it.

Choose **All components**, **Hydrophone**, **Vertical**, **Inline** or **Crossline**
and click **Gather** or press Enter. The Seismic window shows the traces whose midpoint
falls in the bin, sorted by the distance between source and receiver in the project's
length unit. A geographic survey needs a project coordinate system in length units
before it can be gathered.

If the survey is loading or a gather is already running, the dialog gives the reason
and Gather is dimmed. **Cancel** or Escape closes it. The bin numbers are kept while
viewSEG runs.

## Receiver gather across files

A receiver's records are spread over many shot files. **Show this receiver across the listed
files** collects that receiver's trace from every seismic file the Files window lists and
shows them together, one trace per shot, in the Seismic window. Right-click a trace and pick
it under **Map** (it asks for that trace's receiver and component), or right-click a receiver
on the map (every component at that station). It is dim, with a tooltip saying why, when the
trace has no receiver station or the window already shows a gather.

Traces of different sensors are never gathered as one component. Where the headers name the
kind of sensor (a SEG-D sensor type, a SEG-Y trace identification code: hydrophone,
vertical, inline or crossline), the kind decides, in SEG-Y, SEG-D or both, whatever the
component numbers; Messages says how many traces were taken by their kind under another
number. Where they do not, a trace is taken only when it has the same component number in the
same format (a SEG-D group index or a survey's ordinal means nothing in another format). In
SEG-D the number is a group index in Rev 3 and a sensor type before, so it is matched only
when neither trace names its sensor, and Messages says how many traces were taken by number.
A file left out for this is named with the components it does have.

The gather is made in memory by a job in the Jobs window (Cancel stops it, and so does closing
or switching the project) and is temporary: no seismic file is written. One gather, a receiver's
or a CMP's, is collected at a time: another asked meanwhile is refused in Messages. The Seismic
window's title says "edits go to its files", the Headers window's Trace table gains a **Source
file** column (the full path in its tooltip), and the status bar names the file of the trace
under the pointer. Traces come in order of the shots' times.

**What a gather shows of the files' edits.** Each trace is shown with its file's edits: a
trace killed in its file, or by a project rule, stays in the gather, marked **K** and not
drawn, as in the file; a reversed trace is drawn reversed (a file's **Reverse polarity of all
traces** reverses its traces here), an excluded one is left out of the plot's filters, and a
trace's own filter and time shift are its file's. The edits of a file open in this session are
shown as they are now, and follow it when you change them there. The edits kept for this
session only, of a file closed since, are shown when the file still holds the content they
were made on, and not when it has changed on disk since then. The edits remembered with a
file not opened in this session are shown too: while the gather is made, each file's first
and last bytes are read and what is remembered of all of them is looked up at once. Messages
says how many traces are killed and how many files' remembered edits are shown, and names the
files whose edits are **not** shown: one that changed on disk since its edits were kept, one
remembered under its size and ends but not yet known to be the same content (open it to have
it checked), and one whose first and last bytes could not be read. When what is remembered
cannot be looked up, the gather is still made, with no remembered edit, and Messages says why.

**Edits made on a gather are made in the source files.** Reverse polarity (R), Kill (K),
Exclude from plot filters (E), a trace's own filter and its time shift, given to one trace or
to a selection that spans many files, are given to each trace in the file it came from, and
show at once in the gather and in that file when you open it alone. **Reverse polarity of all
traces** on a gather reverses every gathered trace in its own file (each is shown reversed,
whatever its file's own reverse-all); **Clear all edits** takes the edits of the gathered
traces off in their files, and nothing else of those files (a file's reverse-all stays). The
edit is one step in each file's history and one step of the gather: **Edit > Undo** on the
gather takes it back in every file, and Redo makes it again; Undo or Redo on the gather is
refused, naming the file, when that file has a newer step of its own (undo it there first).
Undo in a file opened alone takes back its part only. The edit is made at once. It is saved
in the background. A file changed on disk since the gather read it will not take it: the edit
is kept for the content the gather read, and shows when that file is next opened, in this
session or a later one, only if its content still matches; gathered again, the file shows the
edits kept for the content read then. A file open in a panel takes the edit there too, so a
later edit of that file keeps it. The edit controls are off, saying why on hover, while a file of the gather
open in this session is being checked or its edits are being written, and while an edit made
on a gather is being written. An edit is refused too, naming the file, for a file whose edits
are being written, for a file whose remembered edits are not shown because it is not yet known
to be the same content (open it to have it checked: the check of every byte starts when you
open it, never for each file of a gather) or because it changed on disk since its edits were
kept. When a file not open was rewritten and read again by a newer gather, or opened, while an
older gather is still open on another panel, an edit on the older gather that touches that file
is refused, naming it: "*file* has changed on disk since this gather read it: gather again";
nothing is changed in any file, and the newer gather edits it as usual. What every file keeps
is written to the records database in one go, all or nothing (a file with nothing remembered yet is added in
the same write): when another viewSEG changed one of the files' edits first, nothing is
written, the edit is taken back in every file, and Messages names that file; the gather then
shows that file's edits as they are kept now. A file whose edits are for this session only
keeps its part of that step; if the write is refused, that file's step is taken back too.
When the records database cannot be opened, the edit is kept for this session only, as an edit
made in a file. An agent's edit on a gather, as on a file, is written to the records database at
agent level keep or write; at change it is for this session only. Auxiliary marks and
**Treat as** are not made on a gather: show the file itself for those.

**Move this station** works on a gather as on a file ([Station moves](#station-moves)), and the
open gather shows the move at once: its traces' receiver positions change without
gathering again, and so does a move made on a file while the gather is open. An offset worked
out from the coordinates is brought into the gather's unit; one already converted, with no
source placed, stays as it is. A move has no undo: remove it, or move the station again. *To the position in this trace's headers* is dim on a
gather and says it is not offered there (show the file itself for it), and the fields of the
traces' headers in the Headers window stay as they were written when the gather was made.

**First breaks of a gather.** The first-break overlay works on a gather: one receiver's traces
are picked and judged as one record, as a shot record's are, because by reciprocity the first
arrival moves out with the source-receiver offset the same way. The picker, the fitted model
(fitted to this receiver's gather) and the rule are the shot record's; where a shot record's
neighbours are the receivers along its line, a gather's are the adjacent shots along each
source line (a trace with no source station is beside the traces on its side of the receiver,
by offset), whatever order the gather is shown in. When the survey sets both positions in a
length unit, the offset is the distance between them. Otherwise the gather uses the file's own
offset. With latitude and longitude, **Fill** keeps a supplied header offset. If the join
calculates an offset in angles, as **Replace** does, that trace gets no pick and Messages says
why. The gather converts lengths to the survey's length unit or, if it has none, the unit
named by the most traces. The gather keeps the survey unit even after the joined file closes.
A file that names none is taken
as it is only when no other unit is named among the traces, otherwise no pick is made for its
traces and Messages says so (units are never mixed; US survey feet are written in the gather's
header as feet). A trace of another
sample interval was left out when the gather was made (Messages names it); a killed trace
stays in the gather, killed, and gets no pick, as in a shot record. The rule's statements are about the receiver: the picks lean toward a displaced
receiver, and a constant shift is the receiver's own static or an error common to all shots.
Each trace is from another
shot: shot statics (each shot's time zero, hole depth and uphole) are not removed, so a
receiver whose shots differ in those shows it in the picks. The picks are made when the overlay
is on, on a job (the Jobs window; Cancel stops it), and belong to the gather shown: a gather made
again is picked again. The map's first-break filters are not made for a gather, and say so. An
agent's `picks` and `geometry` tables name, for every trace, the shot file it was read from and
its trace there, its source station and its shot time, so "this receiver is bad on shots A, B,
C" can be read from them.

Each file is read with its default reading, as the Files window opens it, and the files are
not changed. Messages says what the gather came to and what it left out, naming the files:
a file with no trace at the station, a file that cannot be read, a trace of another sample
interval, a trace that starts a part of a sample away or whose samples fall outside the first
trace's time window, and killed traces. A trace that starts a whole number of samples away is
shifted onto the first trace's time axis, and a shorter or longer one is padded with zeros or
cut to its length, and Messages says how many. A file listed twice is read once. The gather
stops at 20 000 traces or 512 MiB of samples and says so; a survey still loading on the
map or being imported into the project must finish first. Otherwise the gather uses the headers and the
survey files on the map.

## Spectra

**FFT** (right-click a trace > New plot > FFT, or `F` over it) opens its amplitude
spectrum in a window named for what it shows ("FFT: trace 12 · FFID 1 · shots.sgy");
over a selected trace, the selection's, averaged ("FFT 2: 12 traces ..."). The recorded trace
sits above the amplitude curve. When the FFT uses part of the trace, two lines mark its sample span.
Open as many
as you like and dock them anywhere. Unless **Freeze** is on, a window follows the Seismic
plot: it shows the traces it was opened on until the plot changes, then the selection in
the record on show, else the traces selected last where the record has them, else the
traces in view, and a new record or
file. Freeze keeps those traces and that file; the title names them ("Frozen · trace 12 ·
FFID 1 · shots.sgy"). Unfreezing follows at once.
Each kind of graph window remembers the options you set in it, and a new window of that kind
opens with them, also after a restart: an FFT window's scale, log frequency, curves and time, a spectrogram's frame, overlap, floor and colour map, a cross-correlation's lags; a vibrator signature's masses, harmonics
and limits; an f-k's floor, colour map and Raw; an envelope's phase. Windows already open keep their own. What is
not an option is not remembered: the traces, the vibrator's roles, the f-k's time box,
Freeze, the zoom. **Reset options** (on the window's control line) puts the built-in options
back, and they become the remembered ones. The node orientation plot has no options.
The Envelope shows instantaneous frequency and the envelope. Choose a usable reference
to see the phase against it with the selected Phase display.
A cross-correlation and an envelope take the reference chosen in References; when the record
has a trace with the vibrator reference code (21) among its first 64 traces, **Use this record's aux reference** (on a signature file or a converter's SEG-Y, **Use this
record's recorded reference**) in the
window uses it instead (nothing is stored), and the same button goes back. It is never chosen
for you. The vibrator signature's Ref list has the same entry.
A vibrator signature's roles (Ref, GF, M, B) are taken from the traces' SEG-Y trace
identification codes when they are the vibrator's (21 reference, 20 estimated ground
force, 18 reaction mass, 19 baseplate), whatever order the traces are in; the window's note
says "roles taken from the trace identification codes". Without those codes the roles are
the window's order. A role you change stays as you set it for that file; on another file
with the codes they are taken from the codes again, and the Messages say so.
The codes are not always right (two converters put the mass and the baseplate the other
way round): a line above the roles table says who is who, **Swap mass and baseplate** fixes it
in one click, and **Roles from the codes** goes back. Your choice is remembered for files of
the same layout (the same trace count and code sequence), and changing one layout does not
replace the others saved in the project. The next file of that kind needs no click. Every trace of such a
record can be picked for a role; a code outside the standard is shown as "code 30 (not in the
standard)", nothing more.
Two curves: **raw**, the trace with its own filter (without the strip's filters), and
**processed**, through the strip's filters only (a band-pass shows as the processed
curve falling away outside its corners, a notch as a dip at its frequency). A trace's
own filter is always in the raw curve: there is no box that leaves it out. The window
names it where it names the trace ("Trace 12: own filter, band-pass 10-60 Hz"; of
several, "N traces have their own filter"). A reversed trace is multiplied by -1 first,
the same way, and named in that same line ("Trace 12: reversed"; of several, "N traces
are reversed"). A time shift is named in that same line ("Trace 12: shifted +8 ms";
of several, "N traces are shifted"). Reverse-all is that same sign flip, said once ("All traces are
reversed"). The live panel asks again when a trace it shows is reversed, or reverse-all
is set, put back or undone, as it does for that trace's filter. Where that filter runs instead of the
strip's, the processed curve equals the raw one, and the line says "this trace uses
its own filter instead of the plot's". **Response** is the strip's filters' response,
and only when the strip has a filter on. The live panel asks again when a trace it
shows gains, changes or loses its filter. **Processed** and **Response** are drawn
unticked, and will not toggle, while no filter is on in the strip; an own filter
alone does not unlock them. Your choice is kept and shows again as soon as a strip
filter is. In dB both
are on one scale (0 dB at the larger peak, whose amplitude the window's line of words
gives, so that two windows compare); **Linear** shows the amplitude itself (a sine of
amplitude A reads A). **Log frequency** spreads the low frequencies out. **Visible time**
takes the spectrum over the time the plot shows, instead of the whole trace (frozen,
over the time it was frozen on). The **Freeze** pin sits at the right of the first row in both windows. Its tooltip is "Freeze:
keep these traces while the plot moves on". Point at the plot: the line under it reads
the frequency and each curve's level. The wheel zooms, a drag pans, a double click shows
it all again. Change an option that changes the curve (dB or linear, a
window length ...) and both axes fit the new curve, even over a zoom; step to another
trace and an axis you have not zoomed fits it, one you have zoomed stays. (The live Spectrum
panel keeps your view when its data changes.) The window's line of words says how many traces were averaged and what
was left out (killed, dead, unreadable).

**View > Windows > Spectrum** is the same, docked and live (a tab beside the map at first): the
spectrum of the selection in the record on show, or of the traces in view when nothing
is selected, over the time it shows, updated as you pan, zoom, select, change record or
file, or move a filter's slider. With nothing selected in the record on show it stays on
the traces selected last where the record has them, and says which one the record lacks.
The line is three groups: the scale (**dB**, **Linear**, **Log
frequency**), the curves (**Raw**, **Processed**, **Response**) and **Visible
time**; groups wrap whole. The **Freeze** pin, at the right of the first row, keeps the
traces and the file it shows; the line under the controls names them. Unfreezing follows
at once. It costs nothing while it is hidden
or behind another tab. A spectrum window, this panel or an FFT window, too low for its
words and plots scrolls; the plots are not squeezed to fit.

## Filling in the Vibrator window

View > Analysis > Vibrator signature judges one vibrator unit (its reference, ground
force, reaction mass and baseplate traces) and says at the top whether the sweep passed.
It is meant to answer one question: did the vibrator do what it should, when it should,
all the way through the sweep. So it shows the ground force judged, the six limits of the
verdict, and where the sweep failed them; the rest is one click away (**Details**).

What you see, top down:

1. **The verdict line.** PASS, FAIL or NOT JUDGED, with a tick or a cross. A FAIL names the
   worst failing value and when it happened ("FAIL: peak force 157 % > 120 % of 100 % at
   9.5 s").
2. **Ground force judged** (in the settings wheel, under Ground force; only when the unit has
   both ground forces and the two masses are typed). The recorded GF is the weighted sum of mass and baseplate acceleration the
   recorder wrote with its own masses; **GF from M and B** is the same sum formed here with
   the masses you typed. Whatever you pick is *the* ground force of the window: every plot,
   the verdict and the limits table use it, and the plots call it "GF" (the verdict line
   and this box say which one it is; with Details on the two are told apart).
   When judging the recorded GF and the two do not agree (the circular mean phase difference
   over points judged in both tracks exceeds 10 degrees in a shared window, or the level ratio
   varies by more than 3 dB along the sweep), a line under the verdict says "the recorded
   GF does not match M and B with the typed masses": check the masses, or judge GF from M
   and B. The choice is remembered with the roles for that file layout. Each of the two has
   its own "100 % force =" value (counts for GF as recorded, kg x counts for GF from M
   and B). The peak force of GF from M and B can read lower than the vibrator's own peak
   force figure (about 5 % lower at the median on the files reviewed), so a peak near the
   limit may pass here and be flagged there; the numbers are not adjusted.
3. **A strip of icon buttons** under the verdict (each has a tooltip): **Roles**, **Limits...**,
   **Details**, the **settings wheel** and **Freeze**.
   - **Roles** opens the roles: the trace for each role, GF's, M's and B's polarity (the one
     place to reverse a polarity; Automatic, in the M row, decides M and B together), and the
     project reference. The roles come from the traces' vibrator codes; **Swap mass and
     baseplate**, under the table, puts the two right when a converter swapped them: each
     trace keeps its polarity. On a `.dat` or `.vib` only GF's polarity can be chosen. When the
     ground force is opposite to the reference the polarity
     line under the verdict ends with **Roles...**, which opens it at the GF row.
   - The **settings wheel** opens a popover with headed groups, only those that apply to
     the file: **Ground force** (which is judged, harmonics, phase, top frequency),
     **Masses** (not for a signature file, which says why), **Force** (100 % force, target,
     the force scale of a signature file), **Accelerometer set** and **Weights from the
     header** (a `.vib`) and **Reset options**. A finding a group holds (the weights differ
     across the folder, a typed 100 % force not applied, a top frequency warning, the
     controller's QC following set A while B is judged) is also told in words under the
     verdict, and the wheel carries a warning sign. In the wheel:
   - **Masses: reaction, baseplate** (kg or lb). Optional: with both, the ground force is
     also made from M and B. Take them from the vibrator's data sheet; leave them empty
     otherwise.
   - **Harmonics to** (2 to 16), drawn with Details. **Phase** defaults to Followed,
     which tracks phase through full turns. Absolute shows the size within 180° and
     Signed centres the curve around its circular mean. The limits use phase sizes.
   - **Top frequency (Hz).** The sweep's top frequency. Distortion counts harmonics up to
     the 16th and up to 200 Hz, or the Top frequency where that is higher. THD is 0 where the
     2nd harmonic exceeds that limit. A harmonic above 80 % of Nyquist is never measured. Where
     the 2nd harmonic is within the limit but above 80 % of Nyquist, the curve has a gap and
     the average is of the rest.
     The sweep's top is read from the project
     reference with nothing typed ("(from the reference)" beside it): a generated reference
     gives its exact top frequency. For a recorded one it is read from the reference's own
     samples: the sweep's frequency law is fitted to its frequency track near the top (a line
     or a parabola, straight or in log f, so a boost in dB per octave is followed) and taken to
     where the sweep ends, found from the fall of its end taper whatever that taper's shape; a
     ring-down or leakage after the taper (told from it by its gentle slope) does not lengthen
     the sweep. It is rounded to a whole hertz when it is within 0.5 % of one (a "6-220 Hz"
     sweep reads 220). When the reading is not sure (noise hides the end of the sweep or its
     taper, or its taper is long and the sweep fast, so the value could be off by more than
     about 0.6 %) the box's line says "uncertain" with how far it could be off, in hertz
     either way: check it, or type the value; a reading that cannot be right (above Nyquist,
     below the largest frequency the reference shows, or uncertain by more than 5 %) is left
     out, the line says so and the box uses the median of the estimates that fit, as it does
     when the reading is uncertain by more than 3 %. Type a value to
     override it; that is kept with the
     reference in the project (for a recorded reference, per file layout). A line warns
     when it does not fit the largest frequency the reference shows in its flat part.
   - **Target force (%).** The drive level the sweep was set to, as a percent of 100 %
     force (60 for a sweep run at 60 % drive). Select a trace of the sweep to enable it and
     the **100 % force =** box.
     Average force is judged as a percent of the target, and peak force as a percent of
     the 100 % force itself. A SEG-Y window starts at 100 for a full-scale sweep. Type 100
     before using **Set from this sweep** on a full-scale sweep. On a `.dat` or `.vib` the box
     is empty until you type it, and the project keeps
     it for the next sweep and the next window.
   - **100 % force =** (the file's unit, counts or N), with **Set from this sweep**. The
     full-scale force: the file cannot tell it (the recorded force is in counts and carries
     no sensor sensitivities). Take it from the vibrator's own QC, or press **Set from this
     sweep** on a sweep where the vibrator held its target force: the box becomes this
     sweep's average force divided by the target's share. The button waits until you have typed
     the target; a target changed afterwards leaves the 100 % force as it was set, and a
     line under the box says to press the button again for the new target.
     It is kept like a typed value,
     per signal judged, and it is **one for the project**: it applies to every vibrator, in
     every window and in the folder QC, whichever vibrator's sweep it was set on (the note
     beside the box says which). A project with different vibrators needs it set again, or
     another project. Left empty, the two force rows of the table say so and the other
     four limits still give the verdict.
4. **The limits table.** One row per limit, named with what it is a percent of (**Average force
   (% of target)**, **Peak force (% of 100 %)**, as in the Vibrator QC table): what was
   measured (the average force also in its unit and in % of the 100 % force), the limit, ✓ (met), ✗ (failed) or – (not
   judged, and the last column says which box to fill), and where the worst window is.
   **Limits...** opens the six limits (average phase at most 5°, peak phase at most 10°, average
   distortion 30 %, peak distortion 60 %, average force at least 90 % of the target, peak
   force at most 120 % of 100 %), each editable (empty turns that limit off), and the
   **QC window**: the sweep is cut into pieces of that length (500 ms, as controllers use);
   each limit is checked on the average inside a piece. Average = mean of all pieces; peak =
   the worst piece. These six are the only limits; the sweep's tapers are left out and shown
   dimmed on the plots.
5. **Four plots against sweep time.** Phase to Ref, Force (in % of the 100 %
   force when it is set, else as recorded; its fundamental and its peak), Frequency (the
   reference and the ground force) and Distortion (THD). A stretch drawn in the error
   colour is a piece of the sweep past a peak limit: that is where the vibrator did not do
   what it should. There are no limit lines and no window means on the plots. The four
   plots share their time axis, so what happens at one time is one column down.
6. **Against the plan, or against its own recorded reference.** With the project's reference
   chosen (the plan: what the vibrator should sweep), the recorded reference (what the
   vibrator was told to sweep) is judged against it too, with the same two phase limits. A
   recorded reference that is not the planned sweep fails the file, first in the verdict: "the
   recorded reference is not the project's reference sweep (average phase N°)", with how the
   two sweeps differ ("the project's reference sweeps 8-80 Hz in 12.0 s; the recorded
   reference sweeps 8-80 Hz in 10.0 s"). The phase plot then has two lines, the ground force
   **against the recorded reference** and **against the project's reference** (the one
   judged), and the frequency plot three: the **recorded reference**, the **project's
   reference** and the ground force. When the
   traces end before the reference sweep does, the verdict says what was not judged and a
   pass reads "pass on the part recorded (N % of the reference sweep)", or under half of it
   "not judged: only N % of the reference sweep is in this file's traces"; a reference that is
   longer only by listen time after its sweep is no difference. With no project's
   reference (none chosen, the project's reference switched off, or a reference that is a trace
   of the record), the verdict says "judged against the recorded reference: this shows the
   vibrator followed the recorded reference, not that the recorded reference is the planned
   sweep".

**Details** (off at first, kept) adds the other ground force, M and B, the recorded reference
and the harmonics to the plots, the force of each ground force on its own axis, and the table
of every signal's numbers.

The window keeps its size and place when you step to the next record: only its numbers
change, and every plot fits its axes to the new record unless you zoomed that axis by
hand (double click shows it all again), so records can be flipped through.

## Compare two traces

The toolbar's **Compare two traces** button and **View > Analysis > Compare two traces**
open a window with two slots, A and B. Each holds one trace.
Right-click the trace (seismic or auxiliary) and choose Compare, then Set as A or
Set as B. With several traces selected, the entries still copy the trace under
the pointer. A stored reference goes into a slot from Compare as A or Compare as B on
its row in the reference archive. The two traces may come from different files or from
the same file. Filling the second slot opens the window.

A slot keeps its own copy: the file name, the trace number, the record, channel and
line and point where the headers name them, the sample interval, the start time and
the time window. It does not follow the plot, a selection, a file change or a file
close. It is replaced only when you set that slot again. The copy is what the plot
shows of that trace: reversed when the trace is effectively reversed (reversed on its
own, or every trace of the file is, but not both), then its time shift (positive later,
a seismic trace only), then its own filter. The chip names
each, and a shift is named under the chips ("A, shifted +8 ms"). A reference from the archive stays as stored, with neither. The slots are for
this run only: they are not saved in the settings or in a project.

A window that is open when you quit opens again with its project, at its saved place and
size, with the same alignment, Difference, time window and phase picture. Both slots are
then empty, and the note above the controls tells you how to fill them. A window closed
at the quit stays closed.

The top of the window names the two traces, each in its own colour, "A: file, trace N,
from-to s" and the same for B, with Swap, Clear A, Clear B and Clear both. A is the
theme's accent, B its second series colour, and every curve of that slot uses that
colour. The file list shows a small A or B on a file that fed a slot. The Seismic
plot's edits row marks the trace with A or B beside the K, R and filter marks, only
while that file and that trace are on show.

The panels are stacked, so the signal and the phase can be read together:

- Signal: both on one time axis. Difference (B − A) is off until you ask for it.
- Amplitude spectrum: both curves, in dB.
- Phase: B minus A against frequency, unwrapped by default; the other pictures are
  magnitude, signed and delay removed. Below an amplitude floor it is left out.
- Cross-correlation of A with B: the curve, and a line with the peak value, its time
  shift in ms, and the polarity (same or reversed).

Alignment is off until you ask, and B's chip names what is on: shift B by the
correlation peak, or by a typed number of milliseconds; match amplitudes (RMS over the
window); flip B's polarity. From and To are one time window for both; Whole puts it
back to the span of the two traces. Empty the From or the To box to unset that bound
alone: the window then starts, or ends, with the span, and the other box keeps its
time. With both slots empty, From and To show the typed times and leave any unset
bound blank.

Nothing is resampled. A shift is a whole number of samples, either way: the samples
move, the gap is filled with zeros, and what moves off the end is left out. A typed
time snaps to the nearest sample; the box and B's chip show the time that was applied,
not a fraction of a sample. When the two traces are not on the same sample grid (a
different sample interval, or start times a fraction of a sample apart), the signal,
the spectra and the phase are still drawn, on the common time and up to the lower
Nyquist. The difference and the cross-correlation are left out, and the window says why.

Double-click an axis to fit it. The view stays where you left it until the pair changes.

## Headers

The **Headers** window (View > Windows > Headers) shows what the file in the Seismic window
holds, read-only, in four tabs:

- **Summary:** what the file is, in plain words: its standard and revision, byte order,
  textual header's character set, sample format, how many traces and records, the field
  record numbers, samples per trace, sample interval and record length, the coordinate
  units and reference (as Project > Survey > Import survey shows them; after an import, the units
  you confirmed there, and the import: its files, how many traces matched, what it did);
  **How it was opened**: the standard read as (detected, or as you chose, with what
  detection says), whether its index came from the cache, from a sample of 64 headers (a
  fixed-length SEG-Y file) or from every header, whether it is read through memory or by
  reads, and the options it was reopened with. **Automatic** opens files on shares by reads.
  Windows checks whether the drive or its media can be unplugged before opening a file
  through memory.
  The Summary also shows a **Precision** line when its samples hold more digits than
  viewSEG shows, then the record shown (what tells it apart: FFID,
  source, receiver) with its counts (traces, seismic, auxiliary, dead, missing: the
  Records window's), and for SEG-D that record's channel sets. A unit you chose by hand
  in Project > Survey > Import survey is said as such. A label too long for a narrow window
  is cut; point at it to read it whole.
- **File headers:** a tab per header block, as the format has them. SEG-Y: **Text** (the
  textual header's 40 lines of 80 characters), **Binary** (the binary header's fields) and
  **Extended** (the extended textual headers, when the file has them), and a tape label or
  data trailer when it has one. SEG-D, of the record shown: **General** (its general
  headers, typed blocks included), **Channel sets** (one column per channel set, so they
  compare at a glance; 64 side by side, with Previous and Next for a record with more), and **Extended**, **External**, a skew or a trailer when the record
  has them, shown as their bytes (offset, hexadecimal, text). SEG-2: **File**. A SEG-Y
  file's extended textual headers also have **Stanzas** (each stanza by its name: its
  text, or a binary one's bytes) and **User data** (each attachment's label, format,
  description, creator and bytes) when they hold any.
- **Trace:** the selected traces (in the plot, or a receiver's on the map), or, with none
  selected and **Follow the pointer** on (the default), the trace under the pointer in the
  plot (or the traces of the receiver under it on the map); the trace pointed at last
  stays while you move to the Headers window. A line at the top says which traces these
  are. **Header** lists every header field of each trace (extensions included): its
  description, a value column per trace (at most 32 side by side) and its bytes, and the
  fields whose values differ between them in the warning colour. After a survey import
  (Project > Survey > Import survey), the table starts with **From the survey**: the stations,
  coordinates, offset and midpoint the survey gave, in the accent colour for each trace it
  gave them to ("from the survey, not the trace header" when pointed at); the
  header's own fields follow, as the file holds them. When the survey changed nothing in a
  trace (its headers already name stations the survey has, with the same values), one dim
  line takes the place of those rows: "From the survey: source 519 / 136 and receiver
  100 / 316 are in the project's survey; the headers already agree", or that they are
  not both in it, or that an auxiliary trace is left alone. **Data** lists the
  samples: index, time in ms and a column per trace, as the file holds them, or **As
  displayed** (after kills, polarity reversals, the trace's own filter and the gain's
  processing: what the status bar's amplitude reads); the row at the time under the pointer in the plot is marked and
  kept in view. A line says so when the file gives no sample interval (the times then
  count samples, 1 ms each) or a trace has no samples. **Edits** lists each stored
  edit, its source and when it applies. It shows the file's edits, project rules, receiver
  moves, cached pick marks and auxiliary correlation marks. The trace's own filter shows
  where it runs relative to the plot's filters while the file is open and the rules can be read.
  The plot and the picks table show when a pick mark is stale. If the overlay is off or the file
  or its database is unavailable, a line explains why pick marks cannot be listed. Rules,
  station moves and auxiliary marks are listed once exclusive work on that file
  finishes, and a line names that work until then. Right-click an edit mark and choose
  **All edits of this trace** to open the tab for that trace. If several traces share the mark, the
  menu offers **All edits of these traces**, and the tab shows the first 32.
- **Trace table:** a row per trace of the record shown, or of **The whole file**, with
  the header fields you choose as columns (**Columns...**: the keys the plot and the map
  use, layout-aware inline and crossline and the values a survey import gave included,
  then every field of the traces, with a filter to find one). Click a column's header to
  sort by it, again for the other way; **Find** keeps the rows whose chosen column holds
  a value (`1001`) or a value in a range (`1001..1010`). An offset, a distance,
  an elevation or a depth shows as the status bar writes it, with two decimals at most; a
  coordinate, whatever its unit, and an angle show seven at most. **Copy** gives the whole
  number, sort and graph use it, and **Find** finds it as it is copied or as it is shown.
  **Graph** draws a column along
  the rows above the table, the rows in view shaded. The rows are linked with the plot
  and the map: point at a row and its trace lights up in both, click to select it
  (Ctrl+click adds or takes away, Shift+click selects a range), double-click to show its
  record; selected rows are marked, and so is the row of the trace under the plot's
  pointer. Three columns are worked out from the positions: **Distance, source to
  receiver**, **Offset error** (the offset's size less that distance; empty where the units
  differ or a position is not known; both empty where the coordinates are angles) and
  **Position error** (the file's own header receiver position's distance from its position
  in force, in the survey's unit, as the map's "header position disagrees with the survey"
  found it: only for the record it checked, while that filter is on; empty elsewhere). Right-click a row to copy it or every row read. Only the rows on screen are
  read; a column you sort, find or graph by is read whole once, in the background (a
  million traces scroll at frame rate).

**Summary**, **File headers**, and **Trace > Header** show standard header codes with their
meaning for the file or record's revision, for example `5 (4-byte IEEE float)`. A code the
revision does not list shows `7 (not in the standard)`, one it leaves to the user
`optional use`. A zero the revision
defines as unknown shows `0 (unknown)`, one it does not list `0 (not set)`. A sample format
viewSEG reads although the file's revision does not list it shows both the format and its
revision restriction, as in `5 (4-byte IEEE float, not in Rev 0)`. Point at a clipped value
to read it in full. Copy includes the full value. The **Trace table** keeps the codes
as numbers, to find, sort and graph them. Select a row and open
**Trace > Header** to read the meaning of that trace's header codes.
For SEG-D, **Summary** shows Rev 1.0 when General Header 2 stores revision bytes
`00 00` or `00 01`.

When a trace's start time is unknown, **Trace > Header** and **Trace > Data** label
its column **unknown (drawn from 0)**. The label stays with copied columns and tables,
including traces in receiver gathers and correlated records. **Messages** gives the
affected trace count when the file opens. The output log counts the affected
traces, for every kind of output: "3 traces have an unknown start time (drawn from 0)."

Above each header table, **Find** keeps the fields whose description, name or value holds
what you type (**Clear** brings them all back). Click a value to see its field's bytes
below the table: its block in hexadecimal and as text with the field's bytes
highlighted, and those bytes read every way a header could hold them (whole numbers
big- and little-endian, signed and not, IEEE and IBM floats, BCD, text), so a value read
in the wrong byte order or format shows what it would be; click it again to hide them. A
SEG-D field that takes only some nibbles of its bytes (the day of the year starts at the
low nibble of a byte) lights those nibbles, not the bytes, and is read as those nibbles.

The header tables list each field's **Description** (cut to fit a narrow window: point at it
to read it whole), its values (a new table's value column is no wider than the room beside the
description, so a long value is cut too; drag the column's edge to widen it. The width then
stays, also in a narrower window: if short values are out of sight there, drag the edge
back; double-clicking it fits the column to its longest value) and its **Bytes** (in its block, from 1, as the standards
number them); right-click a table's header row to show its **Name** (as
parseSEG and header patches name it, `trace.sourceX`) or its file **Offset**, or to hide
one. Right-click a value to copy it, its column or the whole table (Ctrl+C copies the value
with the keyboard's focus on it; a copy of the Data tab takes 200 000 samples at most: of a
longer table its first rows, as the menu item says); right-click a Summary line to copy it or the whole
summary. The tab shown, the toggles and the columns are remembered. Headers and samples
are read in the background, only for the tab on screen, so the window never holds up the
rest; the file is never written (changing header values will be a separate, explicit
action).

### Reopen with options

When a file shown in Seismic is read wrongly, choose **File > Reopen with options...**
or use the button at the top of the Headers Summary. Messages reports a file that failed
to open. The dialog opens the displayed file again with other options: its **Standard**
(Detect, SEG-Y, SEG-D, SEG-2), **Check every trace header** (slower, and reports headers
that disagree with the binary header), and how the file is read. Under **Reading**, choose **Automatic** for everyday use,
**Through memory (fastest)** for a local disk that stays connected, or **By reads (network
or USB drive; the file can be replaced)**. Automatic uses reads on network shares and FUSE
mounts such as sshfs. On Windows it also uses reads for drives that can be unplugged or
whose type is unknown.

**Two's-complement mantissas** appears for SEG-D formats 0015 and 8015 and SEG-2 format 3.
**Folder of a demultiplexed copy** appears for multiplexed SEG-D. The rows follow the
selected standard. When you choose another standard than the one the file was read as, its
format is not known yet, so the dialog shows both for SEG-D and the mantissas for SEG-2: a
file detected wrongly needs one reopen. Hidden choices are not applied, and are kept for
later use.
Point at each option for what it does. **Reopen** reads the file again
in the Seismic window at the same record, with the Aux window following it. Each panel
that showed the file keeps its own component filter. A panel opening it for the first
time starts with all components on.
The selection and the trace positions in the FFT and analysis windows carry over only
when viewSEG can confirm the same traces. When a replacement file opens, a following
window chooses traces in the record now shown and names them. If the reopen interrupts
an analysis, a following window uses the settings you entered when it recalculates. A
frozen window keeps its picture, name and the settings used for that picture. Kills and
polarity reversals stay. The survey is matched again when
the trace count is the same. Messages reports the match and any dropped selection or
survey join. When a correlated copy replaces the one shown, the panel keeps its component
filter and the selection moves if the raw traces are the same. The file is opened first
and replaces the one shown only when it has traces: if
the options read it as nothing (a SEG-Y file named SEG-D), the file stays as it was, one
message says why, and the options are not kept. The options hold for that file until
viewSEG quits. **Defaults** resets the options shown. A file opened with options says so:
its Seismic window's title and a line above the plot ("Opened as SEG-D · every header
checked"; hover it for the full words), and its tooltip in the Files list. Its shots on
the map are read with the same options. The file is only read, never changed.

If viewSEG is still closing the previous copy, the Seismic window waits quietly and
shows the new copy when the close finishes. An unfrozen plot window keeps what it
showed while it waits, then reads the new copy. If an output or slice job needs the file to
itself, Messages says the file is busy. Show it again after the job finishes.

**Help > About viewSEG** gives viewSEG's version and those of parseSEG, processSEG, Dear
ImGui, SDL, the OpenGL driver and the compiler, with **Copy** for a bug report.

## Messages

The **Messages** window lists what viewSEG has to say, newest last: files opened, problems
found in them (with the record, trace or header field and the byte offset; hover a line
for all of it), jobs that failed. Its strip:

- **The three counts** (information, warnings, errors) are toggles: click one to hide or
  show those lines.
- **Auto-scroll:** on, the list follows new messages; off, it stays where you scrolled.
- **Copy** puts the lines shown on the clipboard (right-click a line to copy only it).
- **Clear** empties the window; the session's log file keeps everything, and so does the
  project's `Logs` folder: each start of viewSEG writes every message, as it comes, to a new
  plain-text file there, `messages-<start time in UTC>.txt` (see [Projects](../project.md)).
- **Export messages...** writes every message to a text file of your choice (never over a seismic
  file viewSEG has open or lists: it refuses, and says so), as Tools > Export messages...
  does.

Click a message that names a trace (a damaged trace, say) to see that trace: its record is
shown in the Seismic window with the trace selected, and its file is opened again if you have
stepped away from it.

## Themes

Window > Theme lists every theme that comes with viewSEG (Omarchy's, but two whose
licences do not allow it to be shipped, and Everforest Light), dark ones first, each with a swatch of its background, text and accent colours.
Rest the pointer on one and the whole program is drawn in it; move to another to compare;
close the menu (Esc, or a click elsewhere) to go back, or click one to keep it. **Follow
system** (the default) uses Everforest Dark or Everforest Light as your desktop is dark or
light; Window > Light / dark switches between those two. Your own themes go in the `themes`
folder of the settings folder: `assets/themes/README.md` says how, and how viewSEG keeps
every theme readable. The seismic colour maps do not change with the theme.
**Window > Draw less often when idle** is on by default. When nothing changes for about half
a second, the windows are drawn a few times a second instead of every refresh. A key, the
pointer, a wheel, a window being moved or uncovered, a change of system theme, a job,
a message, a remote command or an open menu brings the full rate back at once.
A tray click or a file dialog's answer also wakes the windows.
The quiet half second starts again after the change appears. Off draws every refresh.

## What viewSEG remembers

Your [project](../project.md) keeps its display presets, plot filters and first-break
model. Your personal settings include the overlay's visibility, colours, marker size
and picking basis. viewSEG saves them in `settings.nif` in the settings folder
(`config/` next to the program, or the folder `viewSEG --paths` names).
This file also keeps the theme, whether the windows draw less often when idle, where
the window was and its size, the recent files and folders, **Units** (metric or imperial,
below), how the plot looks (display
mode, fills, overlap, colours, the gain type and amount and every setting of every gain
type, also the ones not in use: the AGC window, Fixed's amplitude, Normalized's choices,
Exponential's rate, power and cutoff; the sort order and the display header: a new plot
starts as you left the last one; polarity is not kept), the cursor
time line, scale units and screen calibrations, the status bar's fields, the sort presets
and your own sort keys, the Messages window's toggles, and the Headers window's tabs,
toggles and columns, and the options of each kind of graph window (above). It is saved a
second after a change and when you quit.

**Project > Program settings...** also sets **Threads for folder reports**: how many files Missing
traces, Trace quality and the Vibrator QC of a folder read at once ("Automatic" follows the
cores; 1 reads one file at a time). More is faster and uses more memory; the result is the
same whatever the number, and a report already running keeps the number it started with.

**Project > Program settings...** chooses **Units**: **Metric** (the default: kilograms, newtons) or
**Imperial** (pounds, pounds-force). It changes masses and forces in the Vibrator window and
nothing about distances, offsets or velocities, which always follow the file's or the
survey's own units (so it does not change the first-break overlay's velocity). A plot's mass
boxes, force-limit boxes, force labels, the vibrator table's force
columns, and the words under a vibrator signature follow it. A mass box has **kg** / **lb** beside it, and a force-limit box
has the unit of the force axis (pounds-force, newtons, or counts): that number converts
in place, so the mass or the limit does not change. What is saved, and what a command
sends, stays in kilograms, metres and newtons. An f-k's apparent velocity follows the
file's own units
when the file names them (metres: m/s, feet: ft/s); the readout's tooltip says so. When
the file names no length the velocity stays in traces/s, and the tooltip says the Units
setting does not apply: there is no length to convert. The map's ruler, scale bar and
grid are separate: they follow the survey's coordinate units
(the map's gear can show them in metres, feet or US survey feet). An older settings file
that does not name Units loads as Metric.

**Layouts.** The windows open as the open project's `layout.nif` says (the default
project's, when that is what is open), the hidden ones hidden. With no layout there,
they dock as at a first start. Each project automatically keeps its own arrangement.
The main window's place is a user setting. On Linux with X11 or Xwayland, panels dragged
out of the main window float as utility windows with a viewSEG title bar. On Windows,
detached panels also have a system frame. See [window frames](../windows.md).
On Linux, detached windows stay separate when the main window covers them, even
those pushed out when you shrank it.
On Windows and macOS, a detached window returns inside when the main window fully covers it.
Drag a window back by its viewSEG title bar and drop it loose or on a dock target.
A dialog's title-bar X, desktop close request or Escape (when its input does not use it)
acts like Cancel or Close. If you quit while work is still writing, the quit question
takes priority. Choose **Stay** or press Escape to return to the shot-log map with your
edits intact or to the unanswered shot-log question.
Closing the detached Seismic plot from the desktop brings it to the front of the main
dock when no dialog, menu or list is open. Otherwise, dismiss the popup and close
Seismic again.
Use the **Window** menu to arrange panels.

| Window menu | What it does |
|---|---|
| **Reset the windows** (Ctrl+Shift+R) | Restores the default docking layout, moves the main window wholly onto its screen and brings open floating windows back as described below. Aux, Missing traces, Trace quality, Vibrator QC and Output stay closed until asked. |
| **Bring all windows onto this screen** | Moves the main window wholly onto its screen and fits every open floating window (plots, FFT, the reference archive, About, the dialogs) into the work area below the menu bar, even from a screen that is gone. A window that cannot be made small enough stands with its top left corner inside the work area, its title bar in reach. |
| **Icon in the tray**, **Minimize to the tray** | whether viewSEG's icon is in the system tray, and whether minimizing hides the main window there |
| Wide plot, Side by side, Plot and map | the presets that ship with viewSEG |
| Load, Save layout as..., Import layout..., Export layout... | your own layouts: saved under a name, loaded again, written to a file and read from one |

Named layouts and presets carry the docking, floating windows, sizes and visibility.
Loading or importing one keeps the current project's window settings, including its sorts,
filters, Output ticks, Slice choices and map layer settings. A layout file from an older
version may contain window settings. Load and Import use its arrangement only.

**View > Windows** lists Seismic, Files, Records, Map, Headers, Jobs, Messages, Spectrum
and Aux. **View > Grids** lists Shot log, Imported Survey, Trace rules, Reference archive,
Missing traces, Trace quality and Vibrator QC. A tick means the window is open.
Click a docked window's entry to show it, bring its tab forward or hide it when in sight.
Seismic always stays open. Open Output from **File > Output...**.

**View > Analysis** opens plots and compares two traces. The **View** menu also holds
**Template only** and **First-break overlay**. Change the theme under **Window**.

A layout saved before a window existed (before the map came, say) docks that window beside
its neighbours, and shows it. A window a layout puts off every screen (left on a monitor
that is not plugged in now) is brought onto the main window's screen, and Messages says so;
so is the main window, when its place is off every screen (it opens in the middle of the
primary screen) or larger than any screen (it is made to fit the screen it was on).
When you disconnect a monitor, viewSEG checks again and lists the windows it brought
back in Messages. If a layout is loading, the check waits until it opens or fails.

**When the menus cannot be reached** (the main window somewhere you cannot see it, say),
start viewSEG with `--reset-windows`: the windows are as at a first start (every window
shown and docked) and the main window opens in the middle of the primary screen at its
default size. Starting with this switch also discards the project's saved FFT and analysis windows and
their frozen picks and filters. Messages gives the number discarded. The arrangement is
saved as usual from then on. Ctrl+Shift+R resets the arrangement in a running viewSEG
when the main window has the keyboard. With viewSEG closed, you can also delete
`layout.nif` in the project folder. The default project's file is
`default/layout.nif` in the settings folder.

**Your kills, polarity reversals and per-trace filters are remembered with each file**
by its content. Rename or move a file and open it again to see its edits. Messages
says when it brings them back. The records database keeps the edits and the seismic
file opens read-only. What you undo and redo is for this run
only: the next run starts with the edits as you left them, and nothing to undo. Edits an
AI agent makes through agent control are remembered like yours at agent level keep or write
(Edit > Undo takes them back); at change they are for this session only.

Use **Edit > Export trace edits...** to save the shown file's edits as CSV or NIF.
**Edit > Import trace edits...** applies a list to the shown file in one undo step.
Wait for the file's edits to finish being checked before transferring a list. Messages
reports differences in CSV file names and in the file information stored in a NIF.
When a NIF's content hashes could not be compared, it says only the size was compared.
Open a source file to transfer its edits when working in a receiver gather.
See [Handing a list over](../plot-window.md#handing-a-list-over) for format and comparison details.

**Edit > File memory...** lists what is remembered: each file's name when you last saw
it, when you last opened it, what is kept, its size, the entry's size, and whether the
file is still where it was. Remove the entry you select, those not opened for a number of
days, or those whose file is gone: each asks first, listing what goes, and Messages names
each one. A file with only pick marks is listed too. Removing its entry deletes those
marks. Below the list you can see how many files have edits, choices or pick marks,
the total number of pick marks, the places the files were seen, the edit sets set
apart, the rows of the project's job tables, and its size on disk with the free part
(later writes reuse it), and what removing old records would take (files not seen for the
age limit with what is kept of them, and files that keep nothing; never a file open now).
**Remove old records** lists the entries and asks first. A new pick mark counts as a
sighting, so a file marked after the preview stays when you confirm. The file keeps its size and reuses the space; Messages says how many went,
never that the file was made smaller. It stays dimmed
while a file open now is still being identified. The age limit (365
days to begin with; 0 for none) is set at the window's foot: when the database opens and
files older than it are found, File memory opens on the plan, and nothing goes until you
confirm.

**Project > Program settings...**, **Import settings...**, **Export settings...** and **Reset the
settings** (a group of their own at the foot of the Project menu) work on the program's
settings, the ones in `settings.nif`, not on the project: the project's QC limits and the
other choices it keeps stay with the project. Export writes the program's settings to a file
of your choice (to keep, or to take to another computer), Import takes such a file in (what
it does not hold stays as it is), and Reset puts them back to the defaults (the recent files
and the window's place stay; the settings before are kept in a copy).
**Tools > Leap seconds...** shows the GPS minus UTC table the open files' times are read
with, and adds a leap second (the first of a month, after the last entry). The table is
kept in `leapseconds.nif` beside the settings (see [Leap seconds](leap-seconds.md)).

Every import and export is in the menu of what it is about: **Project** (the survey, the settings),
**Tools** (the messages) and **Window** (the
layout), each in that one place.

`settings.nif` is a text file (NIF) you can read and edit while viewSEG is closed. If it
is damaged, viewSEG says so in the Messages window, moves it aside as
`settings.nif.<date-time>.bak` and starts from the defaults; a setting it cannot use (a
typing mistake, say) keeps its default, with the line it is on, and a copy of the file as
it was is kept the same way. If the file can neither be read nor moved aside, viewSEG
leaves it as it is and saves no settings in that run, saying so.

A release folder may carry site defaults in `config/settings.nif`. At startup, viewSEG
reads those first, then your own settings. A missing setting keeps its site value.
Your saved Files and Map settings override the corresponding site defaults when you turn
an option off or clear a box. The project saves its fold bin sizes.

## Database backup and import

viewSEG keeps a project's records in a database file on your computer, not in the project
folder: edits, kills and marks, Treat as choices, the shot table, job counts, survey
stations, the preplots, station moves and trace rules. To carry them with a project, open the
project and choose **Project > Database > Backup**: a copy is written into the project folder
as `records.vsdb`. On another computer, **Project > Database > Import**, after you confirm,
replaces all of these on that computer with the copy's, including writes still queued and the
undo history; the project folder is not changed. Nothing is imported on its own. While
survey work runs, Import is refused with "Survey work is running: try again when it ends";
while Import runs, importing, updating or clearing the survey and loading survey files directly
onto the map are refused with the same words. You can still preview a single survey file in
Import survey. The Project window shows **Database backup:** with the date of the copy, or `none`, `checking` or `not
answering`. Both items are dimmed with a reason while a backup or
import is running, or no project is open. Import is also dimmed when there is no copy, while
the copy is still being checked, and while the folder does not answer.
**Project > Database > Project databases...** lists this computer's project databases
(not the copy in the project folder). Refresh reads them again. Delete asks first, names
the project and the size, and removes that copy and its side files. The project folder
is not touched. The open project's database cannot be deleted. A folder that does not
answer is shown as not reachable. Details: [Projects](../project.md).

While job counts are being written to the database,
closing the project asks first, and importing the database, importing a shot log, updating the
survey or joining geometry is refused until the writing ends ("Ignored ...: job counts are
being committed"). Clearing the job counts zeros every stored count, error, link and fold in
one step. Survey stations, the shot log and the preplots stay, and a count read before the
clear is not written back: **Add job counts** counts the selected files as they are when
pressed, file by file, against the shot table, and each file has its own result. A file
is refused ("the job counts were cleared since the file was read",
"the shot table changed since the file was read") when either changed before it is written.

## Agent control

An AI assistant can operate the running program while you watch: **Tools > Agent control**
turns it on (it is off at a start unless you start with `--mcp`). **Project > Program settings...** has an **Agent** section where
you set how far it may go: **Look** (read only), **Change** (change what is shown, for the
session), **Keep** (the default: also change what the project and the settings keep, and
keep trace edits and Treat as with the file) or **Write** (also request supported file writes outside the project). Approve these writes in
**Messages**. **Allow for this run** covers the same kind of write into the same folder until the
project changes or the program closes. The status line shows the level while agent control is on. See [Agent control](../agent-control.md).

## The folders next to the program

| Folder | What it holds |
|---|---|
| `config/` | your settings, and your own vendor header maps in `config/vendormaps/` |
| `logs/` | one log file per session, with every message of the Messages window; the newest 20 are kept |
| `vendormaps/` | the vendor header maps that ship with viewSEG |
| `assets/` | themes, fonts, colour maps and layout presets |
| `licences/` | the licences of viewSEG and of the software it includes |
| `docs/` | this guide |

While `config/` exists and can be written to, viewSEG keeps everything inside its own folder
(portable mode). Without it, viewSEG uses your per-user folders; `config/README.md` lists
them.

## Command line

```
viewSEG --version         the version
viewSEG --paths           the folders in use (settings, logs, cache, assets, vendor maps)
viewSEG --coords-check    check the coordinate library: versions, grid folders, one known transform
viewSEG --help            the options, each with what it does
viewSEG --reset-windows   start with the windows as at a first start (see Layouts)
```

On Windows these print only when the output is redirected, for example
`viewSEG.exe --paths > paths.txt`.

## Vendor header maps

Manufacturer-specific header blocks are decoded by vendor header maps (`*.nif` files). Put
your own in `config/vendormaps/`; `vendormaps/README.md` explains what they are.
