# viewSEG on Windows

What makes viewSEG look and behave like a Windows program, what was checked,
what is proposed, and what to check on a Windows machine. The build:
`nim winRelease` cross-compiles `bin/viewSEG.exe` with zig from Linux
(README.md, "Packaging"); `nim -d:packageTargets=windows package` puts it in
`dist/` with its `assets/`. How the parts fit: docs/architecture.md,
"Windows: what makes the window look native".

## What is done

Import survey fits inside the main window each time it opens and can be dragged outside afterward.

On Linux with X11 or Xwayland, a detached panel opens as a borderless utility window,
so tiling desktops can let it float at its own size. Drag it by its viewSEG title bar.

A double click on viewSEG's own title bar rolls a window up only inside the main window;
a detached one keeps its size.

On Linux, detached windows stay separate when the main window covers them, even
those pushed out when you shrank it and those the desktop's own move puts over it.
On Windows and macOS, a detached window returns inside when the main window fully covers it.
Click **Put back into the main window**, the arrow beside the X in viewSEG's own
title or tab bar, to dock a detached window and bring it forward. If the main
window is hidden in the tray, minimised, or behind other windows, that click
shows it and brings it to the front, the same way the tray's Show does. The
button stands left of the X. On a bar too short for both, the button is not
drawn; the X, the menu and dragging stay. The button
returns every window in a detached group to its own dock. When there is no
previous dock or it is gone, panels return to their default area and other
windows join the Seismic tabs. The previous dock and floating size are remembered
until you load or reset the layout or quit. You can also drag a window by its viewSEG title bar
or use Window > Bring all windows onto this screen. Window > Reset the windows restores
the default docking layout (Ctrl+Shift+R does the same). Both commands first fit
the main window wholly onto its screen, using the primary screen if its title bar is
out of reach. They then fit open floating windows into the main window's work area,
below the menu bar, as soon as the desktop reports its new place and size. After
a few frames without that report they use the place the main window has then, so a
move that comes later can still leave a window outside.
This includes movable dialogs such as About. FFT windows can shrink below their
usual minimum size to fit a short or narrow main window. A window that cannot be made as small
as the work area, such as Generate a reference in a low main window, stands with its
top left corner inside the work area, its title bar in reach. It may still be a window
of its own. Reset leaves closed floating windows where they were. The Reference archive
opens where you left it, fitted into the work area each time you open it; one that is open
already stays where it is, also outside the main window, when References in a correlation
window brings it forward. Import survey, File memory and Project databases open at their
first place again after a Reset. Dear ImGui places menus and tooltips independently.
Bring all windows onto this screen names what it brought in the Messages window,
the main window too if it had to move. Loading a layout while the windows wait for
the main window ends the wait, and the layout's places stand.
Saved layouts record the UI scale of each floating window: that of the main window for
those inside it, that of its own screen for one outside. If you open a project or load a
named layout where a window's screen has a different scale, the window keeps its size in
UI points. Those inside the main window also keep their position in UI points, and are
moved, and made smaller when needed, to lie within it. At startup the fit uses the main
window's initial size. When the main window opens maximized, that size is the restored
one, not the maximized size. A floating window can open outside it if the desktop gives
the main window less room. Outside windows start from their saved desktop position.
Under Xwayland, viewSEG gives the desktop up to a tenth of a second to report its scales
before opening. Where a screen's scale is not known when the layout is read,
the windows there keep their saved pixels, also when the scale comes later.
Docked panels keep their saved sizes in pixels. Floating dock groups keep their saved
positions and sizes in pixels as well. Built-in layouts and older files
without a saved scale use their coordinates as written. A window that comes up anew
(at startup, from a loaded layout or when opened again) where the main window fully
covers it may open inside it.

On Linux with X11 or Xwayland, a desktop may open an outside window on the screen in use
and not on the screen you left it on. At a start viewSEG moves such a window back to its
saved place once, about 0.15 seconds after it is shown: you see it on the wrong screen for
that moment, then it jumps. A window that came up on its own screen stays where the desktop
put it. Nothing is moved after you pressed a mouse button or loaded a layout in that time,
and a window the desktop moves away again afterwards is left there.
Hyprland's own maximize button may put a window that was dragged to another screen back
on the first one.

When the main window's display scale changes, floating windows inside it move to fit
its work area. A window shrinks only if it is larger than the available area. Back
at the old scale, each window returns to its previous place and size unless you
moved or resized it. When the main window resizes, the panels docked beside the
plot keep their sizes in pixels.

Under Xwayland, when a screen's scale changes, detached windows and a floating main
window keep their size and place in points relative to that screen. Windows the
desktop has already moved or resized keep the desktop's geometry, as do maximized
and full-screen windows. A resize requested by viewSEG fits the window into its
screen's usable area and waits while the window is hidden or minimized, or while a
mouse button is held. A scale that changes and changes back in that time changes
nothing. Windows that would be brought in
onto the same spot stand a title bar's height apart, each next one further down and
right, as far as there is room; back at the old scale each has its own place again,
also where the desktop rounded what viewSEG asked for to a whole point. A window you
moved or resized in between keeps what you gave it. A window left off every screen is
brought back into reach.

A size picked under Window > Size takes the place of every screen's scale. It does not
follow the desktop, so a change of the desktop's scale resizes none of viewSEG's windows
while one is picked, and picking a size resizes none either: only text, icons, bars and
hit areas change.

When the main window is narrow, open **»** at the end of the menu bar to reach
the menus that do not fit. Each opens with all its usual entries, including
**Window > Size**. On a short screen you can scroll the Window menu to its last
entry.

The main window keeps its saved size in pixels when the desktop reports its first scale,
even if the report arrives late. A main window opened at its default size takes that
first scale.

When the main window enters full screen on Linux with X11 or Xwayland, visible
detached panels on its monitor are brought forward once. Keyboard focus returns
to the main window, and the pointer is put back where it was. While a mouse button
is held, all of this waits until you release it. A button pressed after the panels
came forward leaves the pointer where it is.

### The title bar and the frame (`platform/chrome`, `ui/imgui/frames`)

viewSEG themes native frames through DWM window attributes on each window's `HWND`.

| | Windows 10 1809 to 1909 | Windows 10 20H1 and later | Windows 11 |
|---|---|---|---|
| Dark or light title bar, as the theme's `mode` | attribute 19 | attribute 20 | attribute 20 |
| Title bar colour: the theme's `bar` (the menu bar's colour, so the two read as one band) | | | `DWMWA_CAPTION_COLOR` |
| Title colour: the theme's `text`; `text_dim` while another window is active | | | `DWMWA_TEXT_COLOR` |
| Border colour: the theme's `border`; halfway to `bar` while inactive | | | `DWMWA_BORDER_COLOR` |
| Corners | | | round |

- The version comes from `RtlGetVersion`. When it cannot be read, every
  attribute is tried and Windows refuses the ones it does not know, which
  does no harm. Windows 10 1803 and older get nothing; nothing here can fail
  on any Windows 10.
- The frame follows the **theme**, not Windows' own light/dark setting: a light
  theme on a dark Windows has a light title bar. With Window > Theme > Follow
  system the two agree.
- **The first frame** shows the chosen theme. The main window starts hidden
  while viewSEG applies the theme and opens the startup project.
- **Every window** gets its look before it is shown. The main window and detached
  panels get themed Windows frames. Menus, tooltips and popups that spill into
  their own windows stay frameless with square corners. On displays without a
  window manager, even a non-focusable tip can receive keyboard focus. viewSEG
  ignores that focus change so releasing the mouse still activates the control
  you pressed. Detached panels still follow the desktop's focus.
- **Again when the theme changes** (also while Window > Theme previews one).
  A shown window is told to redraw its frame at once (`SWP_FRAMECHANGED`):
  Windows 10 repaints a changed title bar only then.
- **Kept through Windows' own changes.** On `WM_SETTINGCHANGE`
  "ImmersiveColorSet", which Windows sends for a light/dark switch and also
  for an accent colour or other personalisation change, SDL sets the
  *system's* dark mode on every window again, and tells viewSEG only when
  the light/dark setting itself changed. Each window is therefore subclassed
  (`SetWindowSubclass`) and gets the theme's look back right after SDL has
  handled that message.
- **Mica is not used.** viewSEG paints the whole of each window opaque
  (Dear ImGui and OpenGL), so the Mica backdrop could show only in the title
  bar, which the caption colour paints over. A translucent backdrop would
  need every panel drawn with alpha over a transparent OpenGL surface: much
  work for a look that does not suit a data viewer.

### Icons (`platform/chrome.setWindowIcons`)

SDL loads the executable's icon once, at the system's large size (32 pixels
at 100 %), and Windows scales that one image down for the title bar. viewSEG
now gives each framed window both icons at the sizes its screen wants (16 and
32 pixels at 100 %, 24 and 48 at 150 %), taken from the icon file's own images,
and again when the window moves to a screen of another scale. The taskbar,
Alt+Tab and Explorer read the same resource (`res/viewSEG.ico`: 16, 24, 32,
48, 64 and 256 pixels). The tray icon is the icon file's own image at the
notification area's size (16 pixels at 100 %, 24 at 150 %), not SDL's
default of the 32-pixel image scaled down by the shell.

### The tray (`ui/imgui/shell`, Window menu)

- viewSEG's icon is in the notification area, with a menu: **Show viewSEG**,
  **Open file...**, **Quit** (SDL3's tray). Window > **Icon in the tray**
  (on by default) takes it away or puts it back.
- Window > **Minimize to the tray** (off by default): minimizing the main
  window hides it, and the windows dragged out of it, from the taskbar;
  Show viewSEG brings it back as it was (maximized stays maximized).
- **Removing the icon.** File > Quit, the close box and the tray's Quit remove the
  icon before the rest of shutdown. In a console build the first Ctrl+C asks for
  a clean quit and the second ends the program immediately. Both remove the icon.
  On Windows `platform/trayguard` also removes it on an unhandled Nim exception
  on any thread, or on a fatal signal that reaches its handler. A worker's
  access violation can leave the icon behind until the pointer passes over it.
  The [fault line](#a-faults-line-platformfaultline) records the error even in
  that case. Ending the process in Task Manager can also leave the icon behind.
- On Linux the same tray uses AppIndicator (libayatana-appindicator3 through
  GTK), shown by bars with a StatusNotifier host (waybar, KDE, GNOME with
  the AppIndicator extension). SDL makes its tray whether or not anything
  will show it, so viewSEG first asks the session bus (off the UI thread)
  whether the StatusNotifier watcher is there with a host. With none (no
  session bus, or plain GNOME), no tray is made, Messages says once that
  there is no tray icon, Window > Minimize to the tray cannot be ticked, and
  a minimize never hides the window: it is asked again at each minimize, so
  a bar that went away is noticed too.

### Crash files

When Windows starts viewSEG without standard error, as Explorer and its shortcuts
do, viewSEG opens `viewSEG-<start time>-<process id>.crash` beside the matching
session log in `%LOCALAPPDATA%\viewSEG\logs` (the program's own `logs` folder in
portable mode). `viewSEG --paths` shows the folder. A standard error stream given
at start (a console, or one redirected to a file or a pipe) is left alone: the
errors, and a fault's line (below), go there and no crash file is made. A
console build keeps its standard error too.

The file starts empty. viewSEG writes it through a handle of its own, not through
the C runtime's standard error, which cannot be reopened in a process started
without one. The runtime's error writer puts there an unhandled exception or
Defect on any thread; a failure to allocate memory writes `out of memory`.
A fault viewSEG's own filter sees is not also reported by Nim or by Windows:
the process ends itself after its line and the dump step, so the file holds
that line and, when the dump was not written, the line saying so. viewSEG's own
diagnostics, all written on the main thread, are left out while the file is
open. A normal exit removes the file.
At startup viewSEG takes the newest crash file by when it was written, not by the
time in its name and not by a session log. It keeps five, counting files already
renamed `.seen.crash`. Empty files older than the newest crash file are removed with no line.
A [crash dump](#crash-dumps) is kept and removed with its crash file; a dump
whose crash file is gone (a console run, or an empty file said and removed)
counts as one of the five itself. A dump that is empty was never written: it is
removed and counts nowhere. Only files named `viewSEG-...` are touched.

If the newest nonempty file has not been renamed, **Messages** says that an
earlier run ended unexpectedly. The warning quotes the line that names the error,
read from the last 4096 bytes of the file: the runtime writes the frames first and
the error last. It is the line starting `Error:`, else the signal line
(`SIGSEGV: ...`) or `out of memory`. A fault's line (`Fault: ...`, below; looked
for in the file's first 512 bytes too) comes before a runtime line, joined by
` — `, when the runtime also wrote one. A fault that ends the process itself
has only its own line. With neither, it is the last line that is not blank. The warning also gives the path
of the file, and then `Crash dump: <path>` when the run left a dump that holds
data and the crash file does not say the dump is missing. A line starting
`No crash dump:` is quoted instead of naming a dump, and what the run left of
that dump is removed. Open it for the frames. The warning counts as seen when at
least half its row's height is visible inside the list. Hidden, heavily clipped,
and off-screen rows leave the warning unread, as does a closed window. On a normal
exit after the warning was seen, viewSEG renames the file to `.seen.crash`. If the
warning stayed unread, viewSEG keeps the file and shows the warning again on the
next start.

If the newest crash file is empty, Messages says once, as well, that the last run
ended without a message, and the file is then removed. An older nonempty file is
still named in its own line.

#### A fault's line (`platform/faultline`)

When a fault ends the program on Windows, viewSEG first writes one line about
it where Nim's last words go (the crash file, or the standard error given at
start), on the faulting thread. The thread that wrote the line then ends the
process itself, after the dump, with the exception's code (1 for a signal with
no exception). A second fault waits for that dump, then two seconds for the
thread that wrote the line to end the process with its lines written, and ends
it if that thread did not. Nothing is handed on: Nim's stack trace and Windows' own crash report are not
produced. A fault here is a structured
exception nobody handles, on any thread (an invalid memory access, an in-page
error, a stack overflow, an illegal instruction, an arithmetic fault), or an
`abort` or a raised signal, as a C library does. For example:

```
Fault: access violation writing address 0x0000000000000000 (exception 0xC0000005) at 0x00007FF6A1B21234, image base 0x00007FF6A1B20000, worker thread 4321
```

It gives the exception in words with its code (for an invalid access or an
in-page error also whether it read, wrote or executed, and where; for an
in-page error the status too), the address of the faulting instruction, the
address the program was loaded at (the image base), whether the main thread
or a worker faulted, and that thread's id. An in-page error means a file read
through memory could not be read: its drive went away or failed. An abort or a
raised signal names the signal instead and has no address.

A stack overflow on any thread gives Windows' stack overflow code:

```
Fault: stack overflow (exception 0xC00000FD) at 0x00007FF66C46CB36, image base 0x00007FF66C310000, worker thread 6744
```

The Windows builds (`nim winRelease`, and the tests built with MinGW's gcc in
CI) link a 16 MiB stack reserve (`-Wl,--stack,16777216`, config.nims). A
worker thread reserves the same and commits only the 2 MiB Nim asks for, so
its stack keeps a guard page below what is committed, as the main thread's
does, and its overflow is raised there. A stack committed whole (a build linked
with a reserve at most a page past Nim's commit of 2 MiB less a page, such
as MinGW's 2 MiB default)
keeps no guard page: Windows then reports its overflow as an access violation.
An access that faults inside the faulting thread's own stack reserve can only
be that end, so the line still names it, with the code Windows gave:

```
Fault: stack overflow, access violation writing address 0x000000F29AC00980 in the thread's stack reserve (exception 0xC0000005) at 0x00007FF66C46CB36, image base 0x00007FF66C310000, worker thread 6744
```

Every thread keeps 32 KiB at the end of its stack for the handlers of its own
overflow (Windows' `SetThreadStackGuarantee`): the overflow is raised while
that much is left, so Windows has room to copy the registers and the line's
handlers have room to run. Without it they have only what the last frame left,
and a thread whose frames are small can run out before any handler runs. Wine
(8.0) does not keep it: it raises the overflow within two pages of the end,
and an overflow through frames of 4 KiB leaves no line there (the main thread
hangs, a worker ends). The main thread takes it when the line is armed at
start, every later thread through a thread callback that Windows calls on each
new thread before it runs (MinGW-w64's start-up code, which both the release
build and the test builds use). It works through the guard page, so a stack
committed whole gains nothing from it. `tests/tcrashfile.nim` checks that a
worker's stack reaches past Nim's commit and the 32 KiB, and overflows the
stack 20 times on each thread through frames of 16 KiB (wine and Windows) and
of 4 KiB (Windows only), expecting the stack overflow code.

A `SIGSEGV`, `SIGILL` or `SIGFPE` that a C library raises itself (`raise`) on a
worker thread leaves no line: the C runtime keeps those signals' handlers per
thread, a new thread starts with the defaults, and the default ends the program
with exit code 3 before any handler runs. The crash file stays empty, and the
next start says that the last run ended without a message. An `abort` on any
thread has its line (`SIGABRT`'s handler is shared). A fault on the main
thread gives the same line as on a worker, although the C runtime hands it to
Nim as a signal: the program start-up code of some compilers (MinGW-w64's)
calls the signal's handler without the exception, so viewSEG notes in memory
where the main thread's exception lies when Windows first raises it, and the
line uses that note while the exception is still being handled. Nim does not
write its own line after it, and Windows does not show its crash report: the
process has already ended. The fault's line, and the dump's line when the dump
was not written, are all the crash file gets.

Nothing is written while the program runs normally; for the line itself no
thread is made and no library loaded (the dump's thread and `dbghelp.dll` are,
below). The line is formatted in a buffer set aside at start
and written with one call to the handle opened at start, because the program
is broken at that moment (the faulting thread may hold the memory allocator's
or the loader's lock, or have almost no stack left). Only the first fault
writes: a second one, on another thread or inside the first's handling, writes
nothing, waits for the first's dump, then two seconds, and ends the process
too, so nothing is handed on and lines never mix. A fault while the run is
returning normally and the crash file is being closed keeps the file and its
line, and the program
then ends with exit code 1 (see [Crash dumps](#crash-dumps)). A fault after the
file was closed and removed (a job still running as the program ends) leaves
no line. The line does not give the callers or the other threads: the
[crash dump](#crash-dumps) does.
`tests/tcrashfile.nim` checks each kind of ending started three ways: without
standard handles (as from Explorer; the crash file), with standard error a file
(a redirected console) and with standard error a pipe (an agent's `--mcp-call`).
It imitates a start-up handler that calls the signal's handler without the
exception. Under wine every case gives its line. On Windows itself (CI's native
job) a worker's stack overflow and a worker's raised signal end as described
above. The wording for a stack committed whole is checked, under wine and on
Windows, with a write raised by hand into a worker's stack reserve.

At the next start the warning in Messages quotes this line, and Nim's line
after it when there is one.

#### From the address to a place in the program

Windows loads viewSEG at a different address each start, so the faulting
address alone names nothing; the image base in the line undoes that. Subtract
it: `0x00007FF6A1B21234 - 0x00007FF6A1B20000 = 0x1234` is the place in the
program (its relative address). The executable's own preferred base is
`0x140000000` (`objdump -p viewSEG.exe`, `ImageBase`), so in the build's own
terms the place is `0x140000000 + 0x1234 = 0x140001234`. With the program
database of that very build beside the executable:

```
llvm-symbolizer --obj=viewSEG.exe 0x140001234
```

prints the C function and the line of the generated C file. A function is
named after the Nim procedure and its module (`nilStore_u0__tcrashfile` is
`nilStore` in `tcrashfile.nim`). This was checked with llvm-symbolizer 14 on a
cross-built test executable and its program database moved to another folder.
A program database from another build names the wrong functions.

What the Windows builds keep: `nim winRelease` (zig's linker) writes
`bin/viewSEG.pdb` beside `bin/viewSEG.exe`, with the function names and the
generated C's line numbers. `nim package` copies it into the release folder
beside `viewSEG.exe`, so `viewSEG-<version>-windows-x64.zip` holds `viewSEG.pdb`
and CI's Windows package artefact carries it too. `nim package` stops when the
file is missing. Keep the one that came with a release: a program database from
another build names the wrong functions.

#### Crash dumps

A fault that has its line also leaves `viewSEG-<start time>-<process id>.dmp`
beside the crash file: a minidump of the threads, their stacks and the loaded
modules, not of the whole memory; a debugger (WinDbg, Visual Studio) shows where
each thread was. Nothing is written before the fault, and an exception or Defect
that Nim reports, or a failure to allocate memory, leaves no dump: the crash file
already names it.

The program is broken when this runs, so it was all prepared at start: the
dump's path, the dump function of `dbghelp.dll`, and an idle thread that waits
for the fault. The faulting thread writes its line, then only wakes that thread
and waits for it, for at most 10 seconds. The thread that wrote the line then
ends the process itself, after the dump, with the exception's code (1 for a
signal with no exception). A second fault waits for that dump, then two
seconds for the thread that wrote the line to end the process first, and ends
it if that thread did not. Nothing is handed on: Nim's stack trace and Windows' own crash
report are not produced, because the handlers after the line would wait on a
lock a fault may hold. A dump not written says so on the next line of the crash file,
for example

```
No crash dump: not finished within 10 s
```

(or `dbghelp could not write it`, or, at once, `none was readied at start`
when `dbghelp.dll` or the dump's thread could not be had at start). A dump not
finished in time is stuck on a
lock that the fault, or another thread, holds; ending the process after the
dump step, whether or not the dump was written, is what keeps that lock from
leaving the program hanging. The faulting thread
removes nothing, so the `.dmp` of a dump not written stays beside the crash file,
empty or cut short, until the next start: that start removes a `.dmp` that is
empty, and the `.dmp` of the crash file it warns about when that file says
`No crash dump:`, and names neither.

If the fault comes while the program is quitting normally, the quit does not
finish as a clean exit: it waits for that dump (at most 10 seconds) and 2
seconds more, in case the faulting thread ends the process first with the
fault's own code, then ends the program with exit code 1, keeping the crash
file with its line. A clean quit does not wait.
`tests/tcrashfile.nim` checks under wine, and in the Windows job of the CI on
Windows itself, that a worker faulting while it holds the memory allocator's
lock, or while another thread holds it, a worker faulting with that lock
while the program quits, and a worker faulting with the loader lock while
another thread then takes the allocator's lock and waits for the loader's, each
end within 20 seconds with a code that is not 0,
leaving the line and the dump or the line saying it is missing. Under wine the
dump is then missing and the program ends after 10 seconds. A worker faulting
while the loader lock is held ends the same way; under wine the dump is not
finished, and the next start quotes `No crash dump: not finished within 10 s`
instead of naming a dump, and removes the unfinished file. Eight workers
faulting at once with no dump readied (the dump's thread ended before the
fault, not started as `dbghelp.dll` could not be found, or never armed)
leave, in each of 20 runs, the line and
`No crash dump: none was readied at start`.

To report such an end, send the three files of that run from the logs folder:
the `.crash`, the `.dmp` when the warning names one, and the session log `.log` of
the same name (a `.seen.crash` once the warning has been shown). The dump holds
the stacks of the program's own threads, so it can hold bits of paths and data
that were on them; it holds no file contents beyond that. Measured under Wine
8.0 with the test program (a few threads): about 1.3 MB, of which about 1 MB is
the stack of the thread that writes the dump, which Windows' `dbghelp` is told to
leave out; 0.3 MB for an `abort`. A stack overflow's dump holds the overflowed
stack, up to the 16 MB the program reserves for each thread. The program
itself, with its job and reader threads, was not measured; each thread adds its
used stack, usually a few kilobytes.

The separate session log, `viewSEG-<start time>-<process id>.log`, records new
Messages entries throughout the run. The disk thread flushes each batch. A new
failed Dear ImGui check is also appended and flushed at once, without a time, so it
survives a death that follows; a run that goes on then shows the same text again
with its time.
The last lines say what asked viewSEG to quit unless the drive stalled or you
forced it to stop, for example by pressing Ctrl+C again at the prompt.
Startup keeps the newest 20 session logs including the current one. There is no
size limit on an individual session log.

### Windows file mapping

With **Automatic**, viewSEG maps a file only on a fixed drive that reports a known bus
and that neither the disk nor its media can be unplugged. It reads without mapping
on network shares and USB, FireWire, SD and MMC drives. It also reads without mapping
for cloud placeholders or when a drive query fails. If you choose **Through memory (fastest)** and the
drive goes away, viewSEG can still close when a read needs the drive. On the next
start, **Messages** quotes the fault's line if it was saved in a crash file. For a
file opened by reads, **Retry** reads again once the drive is back.

### A removed disk (`platform/errormode`)

At start the program sets `SEM_FAILCRITICALERRORS` for the process (the other
bits of the error mode stay). An open or a direct read that would have shown the
dialog box ("There is no disk in the drive") then fails at once and is reported as
any failed read is. A memory-mapped file whose disk goes away is not covered:
viewSEG can still close there (see **Through memory (fastest)** above).
`tests/terrormode.nim` checks the mode under wine.

### The first window

On a screen too small for the default window (1280 x 800 at the screen's
scale, in 90 % of the work area), the first window opens **maximized**: on a
1080p laptop at 150 % (1280 x 688 usable at that scale) and on a 1366 x 768
screen at 100 %. Restored, it is 90 % of the work area, centred. (Where
windows are sized in points, Wayland and macOS, the display's scale is the
framebuffer's and is not counted twice.) On a 4K
laptop at 150 % it opens at 1920 x 1200 pixels, centred. A window placed
before opens where it was (as before).

## Checked, already right

- **Per-monitor DPI v2**: in the manifest (`PerMonitorV2`, with `true/pm` for
  older Windows 10), and SDL3 declares it too when its hint is unset. Text is
  baked at each monitor's scale (Dear ImGui 1.92, `ui/imgui/dpi`).
- **No console window**: the executable is a GUI program (PE subsystem 2;
  `tests/twinchrome.nim` reads it); `-d:console` makes a console build (3).
- **File dialogs**: SDL 3.4 uses the system's `IFileDialog` (the Explorer
  dialog with the navigation pane, in the system's light or dark mode), and
  `FOS_PICKFOLDERS` for folders; the old common dialog only if that fails.
- **Shortcuts**: the menus show `Ctrl+O`, `Ctrl+Shift+Z` on Windows and Linux
  (Dear ImGui shows `Cmd` on macOS and matches it there).
- **Visual styles** for the tray menu and native dialogs (Common Controls 6
  in the manifest); the tray menu follows Windows' dark mode (SDL).

## Proposed, not done

- **The UI font.** viewSEG draws its interface in JetBrains Mono Nerd Font
  Propo, bundled: the program's own look on every system, with the icons in
  the same font, and the layouts measured with it. Windows' own interface
  font is Segoe UI Variable (11) or Segoe UI (10). A theme can use it now,
  with no code change: `[fonts]` with `ui = "C:/Windows/Fonts/segoeui.ttf"`,
  `heading = "C:/Windows/Fonts/segoeuib.ttf"` and
  `icons = "JetBrainsMonoNerdFontPropo-Regular.ttf"` (the icons merged from
  the bundled font). Segoe UI Variable (`SegUIVar.ttf`) is a variable font,
  which the font loader reads at its default weight only. Proposal: keep the
  bundled font as the default; if Segoe UI looks better to you, a shipped
  "Windows" theme variant (or a font setting) is a small task.
- **Icons at 125 %**: the icon file has no 20 and 40 pixel images, so Windows
  scales the 24 and 48 pixel ones there. Hand-drawn 20 and 40 pixel images
  would be sharper; add them to `res/viewSEG.ico`.
- **Windows' accent colour**: a theme could take Windows' accent colour (the
  colour of focus, links and the current tab) instead of its own: an option
  for the theme files, later.

## What to check on Windows

Use a copy with its `assets/` folder next to it (the package from `dist/`,
or `bin/viewSEG.exe` with `assets/` beside its `bin/` folder). For a first
start, use a fresh portable copy (an empty `config/` folder next to the
executable) or `viewSEG.exe --reset-windows`.

1. **Start**: no console window. The title bar has the theme's colours
   (Everforest Dark: bar `#21272c`, title `#d3c6aa`, border `#475258`) and
   round corners on Windows 11; dark on Windows 10 with a dark theme.
   Messages says "Window frames: Windows 11 (build ...)" or "Windows 10".
   Click another program: viewSEG's title dims and its border fades; click
   back: both return. The tray icon is sharp (not a blurred 32-pixel image).
2. **Window > Theme**: a light theme, then a dark one: the title bar changes at
   once, without clicking elsewhere or resizing (Windows 10 especially).
3. **Windows' light/dark switch** (Settings > Personalization > Colors), with
   the theme on Follow system: viewSEG and its title bar follow; with a fixed
   theme the title bar keeps the theme's mode.
4. **Windows' accent colour** (Settings > Personalization > Colors > Accent
   color), with a light viewSEG theme on a dark Windows: the title bar stays
   light, and its minimize, maximize and close buttons stay dark on light
   (Windows 10: the bar must not turn dark).
5. **A panel dragged out** of the main window (the Map's tab, out past the
   edge): the themed Windows title bar supports minimizing, maximizing and snapping.
   A menu or tooltip past the main window's edge stays frameless.
6. **Icons**: sharp in the title bar, the taskbar and Alt+Tab at 100 %, 125 %
   and 150 %; still sharp after moving the window to a monitor of another
   scale.
7. **Tray**: the icon is in the notification area (perhaps under the `^`
   overflow); a left or right click opens the menu Show viewSEG, Open
   file..., Quit, dark when Windows is dark. Open file... opens the file
   dialog over the window.
8. **Window > Minimize to the tray**: minimize: the window and any dragged-out
   panels leave the taskbar; the tray's Show viewSEG brings them back, still
   maximized if they were.
9. **Quit** from the tray, from File > Quit and by closing the window: the
   icon is gone at once (pass the pointer over where it was).
10. **The first window** on a 1080p laptop at 150 %: maximized; on a 4K laptop
   at 150 %: a large window (1920 x 1200 pixels) in the middle.
11. **File > Open file / Open folder**: the Explorer dialog with the
    navigation pane, in Windows' mode.
12. Anything that still looks like a non-Windows program: say what and where.

## Paths and file names: what the checks do not cover

CI runs the tests that need no display on Windows itself (`nim c -r
tests/tester.nim --no-display`, in two steps: the ordinary tests, then those that
measure times, `--only-timing`). Two rules about names are deliberately small:

- **`samePath`** (`core/state`) decides whether two paths name one file for the
  guard that never lets viewSEG write over an open or listed seismic file. On
  Windows it ignores ASCII case only. It does not cover: case in non-ASCII
  letters (`É` against `é`), the `\\?\` prefix (`\\?\C:\a.sgy` against `C:\a.sgy`),
  8.3 short names (`PROGRA~1`), a mapped drive against the UNC path it points
  to, and junctions, symbolic links and hard links (two names, one file). The
  other path comparisons in `core/state` and the file memory's "last seen at"
  note are exact (case-sensitive) on every system.
- **`singleFileName`** (`core/references`) refuses, for a reference archive
  entry's file, separators, `..`, a colon, a trailing dot or space and the
  device names `CON`, `PRN`, `AUX`, `NUL`, `COM1` to `COM9`, `LPT1` to `LPT9`
  (with any extension). It does not refuse `COM0` and `LPT0`, which newer
  Windows versions also keep. The program writes `<id>.sgy` only, so this guards
  an index edited by hand.
