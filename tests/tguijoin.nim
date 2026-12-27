## Without the previous-reading label, the overlap showed the last good count as current.
## With no Back button a typed range could not be reset. With no disabled state, Back stayed
## active when only Read as and the revision were set. Showing Back for SEG P1 offered a
## reset for its fixed columns.
## Queuing invalid ranges blanked the old lines and left the offending boxes unmarked.
## Hiding Columns before the first read left nothing to correct. Using the old map
## hid the rejected relation fields. Giving the whole pane to the boxes clipped its problem.
## Leaving out the border style hid the error outlines even with the boxes marked.
## Without line picking, clicking an unread line did not show its field values.
## Rebuilding options in Read as lost the pinned revision and typed range.
## Closing with a background read left it running and kept completed row summaries.
## The added size in raw bytes differed from the file list.
## The "Import survey" window in the running frontend, headless, driven by
## SDL events as the user's mouse and keyboard send them, on a SEG-D record
## whose headers name stations but give (0, 0) coordinates, with the
## survey's S, R and X files loaded:
##
## - Project > Survey > Import survey... opens the window, titled "Import survey"
##   (and so named under Window); the loaded survey files are listed,
##   ticked; Tab moves between its controls;
## - Import matches them to the file's traces: the window says what it did
##   in plain words, the file's keys hold the survey's coordinates, the plot
##   shows the record again and the status bar draws a value from the survey
##   (the offset) in the accent colour; the map shows the survey's receivers
##   in Preplot and no receiver positions in Recorded; what the user reads of it (the
##   window's title, the job's title, the messages, the words) says import
##   and matched, never join;
## - the survey files, loaded before, are on the map once, not twice;
## - "Select unmatched traces" selects the traces the survey has no
##   receiver for;
## - an option set in the window is remembered (the settings);
## - survey files not loaded before, added with "Add files..." (the dialog
##   answered by the test), are put on the map by Import: the S file's
##   sources and the R file's receivers beside the record's own points (its
##   headers' coordinates are (0, 0): none), the map showing the whole
##   survey;
## - with no seismic file open, Import puts the survey on the map, and says
##   that no trace was matched.
## - overwrite previews the replacement, leaves the held survey on refusal,
##   and returns to merge when the window reopens.
##
## Seen to fail: with `marked` not marking the focused control, "Tab moves
## between the controls" found no focused control; with the status bar's
## joined colour left out, "the offset is drawn as joined" found no pixel in
## the accent colour; with the window titled "Join geometry" as before, "the
## window is titled  Join geometry###join"; with the log's old words ("Joined
## to"), "the log does not say the survey was imported"; with the import's
## files not loaded onto the map (`loadSurvey` left out of `startJoin`), "the
## S file is not on the map"; with Import disabled while no file is open (as
## before), "Import, no file open did not happen"; with the line controls
## drawn whatever the header, "line options start open".
## Keeping every X ticked left Add, Open, drops, a Files row, a rows-from-the-map X and
## Read as relation without a replacement line.
## Without inclusion boxes for added files the previous X could not be ticked again.
## Drawing the line when nothing was unticked showed one before any X was added.
## Sending unticked rows to Import loaded the displaced X files.
## Guessing X from unread names dropped either X or O from Import. Counting a known O
## as X at preflight refused the import even with both correctly ticked.
## Showing only basenames made the footer name the same file twice on reopen.
## Ignoring a Read as edit made the map X and the new X compete after reopening.
## The old survey and SPS filters hide .o, .o01, .x01 and .r01 in Add files.
## Without the overwrite checkbox, the project import offers no overwrite.
## Without its notice, the choice gives no preview. Without sending overwrite, the
## unselected S and X stay. Without resetting on open, the notice remains on reopening.
## With the box drawn when no project is open, "overwrite is offered with no project".
## With the empty survey still counted as a replacement, the preview still said
## "Replaces the whole survey (R 0 stations, S 0 stations, X 0 records, O 0 records)". With the relations clause on
## that empty sentence, the preview said "then holds". Without the Import tooltip
## naming the replacement, the hover found no "replace the project's whole survey".
## With `inProject` removed from `sendsOverwrite`, "overwrite was sent with no project".
## Without the Add refusal, "Add accepted a CSV survey".
## Without the text extensions, "Add files hid .txt or .tsv survey files".
## Without the survey handover each frame, "Open showed the survey row did not happen".
##
## Without the closed flag, hiding bad.s left its lines visible.
## Wrapped details were 45 px high at a 420 px window width. An inert added name
## left its lines hidden. The old loaded name unticked the file and cleared its warning.
## Using the previous frame's path left the arrow on bad.s when reopening on good.s.
## Counting the generated O
## layer as a choice put the preview past the last row with every file unticked.
## Ignoring the selected file left good.s shown after clicking the arrow for bad.s.
## Ignoring the ticks chose held.r again on reopening.
## Replacing the fallback on every ticked row skipped the first added file.
## Repeated menu clicks selected the first file when the window reopened.
## Omitting row details hid added file sizes and loaded counts. Summarizing every
## row duplicated the selection. Ignoring an unchanged reading repeated the job.
## Without extension precedence, long.p190 appeared unknown in the row and preview.
## Without the shared survey filters, the Open or Add dialog hid .s01, .sp1 or .p190.
## With .sps in the extension table, west.sps (X records), job_R.sps (R) and mixed.sps rows
## said SPS S; without .sps added to the filters by hand, the dialogs hid it.
## Starting a preview before the header read used the SPS reader for a .dat P1.
## Without disabling Use n, the old proposal stayed active after changing Read as.
## Sending an empty edit every frame undid Use 2. Without the reading controls
## the selected row could not take the proposal.
## Rounding each cell up to a pixel put the last band 29 px past the text at 19 px.
## Swapping thickness and flags aborted in ImDrawList::AddRect on the first tab.
## Counting bytes put the tab box one cell too far right after a degree sign.
## Forcing c.first to 1 tripped the check before the glyph lookup.
## Leaving the band's origin fractional also missed the first rendered cell.
## - the selected file's preview (`previewDrawn`): each line marked as the reader's verdict
##   says (passed over: dimmed; warned: `?`; unread: `!`, the failing fields underlined), the
##   reader's counts and proposed header rows, P1 shown as P1 under .dat and .txt names,
##   and why a missing file has no preview.
## Blanking either gutter sign broke the check for that sign.
## Preview guards, each removed alone: with no line dimmed, "the header row is not
## dimmed"; with a P1's lines dimmed as passed over, "a P1 line carries an SPS verdict";
## with the settings or the counts drawn for a P1, "the P1 under a .dat name drew an SPS
## reading"; without the warned mark, "a warned station is not marked warned"; with only
## unread lines underlined, "the warned field is not underlined"; without the unread mark,
## "the bad line lacks its ! mark"; without the failure text, "a file that is gone says why
## did not happen"; without the request on a new selection, "the first file is previewed ...
## did not happen".
## why". Drawing the previous preview on a request frame shows the previous file's lines.
## Omitting refresh of the selected row leaves its previous failure after restoring the file.
## The old count omitted how many lines read and the first unread line and field.
## The title unread for its coordinates was named by its warned line name.
## `followsReader` holds every line in view to the reader's verdict and the sentences to
## the reader's counts: the window has no rule of its own to drift from them.
## The old read-as and revision labels claim detection for a held file with saved choices.
## Omitting the footer check hid the unknown kind, invalid draft and empty preview.
## Ignoring the refusal let a click send an unknown file. Skipping a loaded row
## let its invalid draft through. Unticking it must clear the refusal.
## Stopping at an unknown file hid the next file's empty preview.
## The late station still has to reach the map after the preview warns.
## Clicking as the retry warning appeared missed the button during footer layout.
## With the old blank selectors the added rows have no visible selection controls.
## With index-based IDs, removing the preceding file changes the surviving selector's ID.
## Without the row's focus mark, the Tab check stalled on the new control.
## Without a spanning selectable, a click on Kind left the previous file shown.
## Without fitting on open, Import survey reopened outside the smaller main window.
## Clicking View without opening Grids failed with "open Import survey from View did not happen".
## Fitting every frame or when only bringing the dialog forward moved it back after a drag.
## Letting the fit take priority over Reset kept the saved position.
## Reading a missing live window or saved placement crashed on first use.
## Ignoring the saved viewport origin lost the desktop position. Treating a missing
## saved size as the kept size lost the initial size.
## With the fixed-height box, making the window taller showed no more lines.
## Leaving the ruler in the scrolling content moved it outside the box.
## Without the Columns pane Easting has no From box and P1 lacks its fixed-column note.
## Enabling live changes published a number before Enter. Hiding the boxes after a
## rejected range prevented correction. Without committing the edit, the band and file
## summary still use the specification. Taking the whole width missed the scrollbar.
## Unconditionally returning the pane result discarded edits to Header rows.
## Without the field chips and band tips, the colour checks and both Easting
## hovers failed. Appending empty problems added a blank line to the tip.
## Looking up a field outside the bands indexed the labels at -1.
## Treating every band as a point lost the relation label. Picking without
## a click changed the displayed line on hover. Ignoring band edges named Line.
## Comparing the stored choices directly kept Back enabled after retyping
## the specification's Easting range.
## The old first size and partial row height failed the preview layout checks.
## Without the minimum row count, a short window tried to draw a negative number of rows.
## Drawing a held reading for any NoJob showed held.s's columns and sentence under
## late.s, and accepting a box stored that reading on late.s.
## A window just wide enough without its vertical scrollbar lost the last column when
## the scrollbar's width was omitted. A single row never needs that scrollbar.
##
## Without name selection or click edits, Easting stayed at 47 on line 17. Ignoring Escape
## or a second name click left it selected. Gutter and past-end clicks changed its range
## without the bounds. Ignoring the field kind accessed a point on a relation. Without
## either option check an empty selection or absent click was unpacked.
## Suppressing held tips lost the last readable Easting range. Ignoring horizontal scroll
## or choosing labels by record letter lost the wide relation's Source line tip.
## The bare Escape check cleared Easting with focus outside Columns.
## Claiming Escape without an active field reserved the shortcut in Columns.
## Without the file-change reset, Easting stayed selected in the receiver file.
## Ignoring the sideways scroll for clicks kept Source line's From away from column 104.
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.
## `VIEWSEG_SCREENSHOTS=<dir>` saves join-*.png and the import mode screenshots there.
## With the example files present it also saves the land record joined with its S, R and X files
## (`join-land-1.png`: the record beside its map, a trace hovered;
## `join-land-2.png`: the window with what the join did).

import support/viewmenu
import std/[assertions, importutils, math, monotimes, options, os, sequtils, strutils]
from std/times import inMilliseconds
import imguin/cimgui
import parseSEG
import viewSEG/core/[filekinds, geometry, state]
from viewSEG/core/screens import inside
from viewSEG/core/app/surveypreview import PreviewSummary
from viewSEG/core/app/surveyrequest import initSpsChoices, pointColumns, relationColumns, revision
import viewSEG/core/store/db
import viewSEG/ui/imgui/[app, fonts, marks, messages, surveypreviewdraw]
from viewSEG/ui/imgui/style import u32
from viewSEG/ui/imgui/columnstable import ColumnsWidth
from viewSEG/ui/imgui/joindialog import sendsOverwrite
from viewSEG/ui/imgui/shell {.all.} import joinFilters, seismicFilters
from viewSEG/view/filetable import sizeText
from viewSEG/view/fieldtable import previewCount
import viewSEG/view/theme
import privatefiles
import utils/menunav
import utils/[faultyfs, fixtures, records, waiting, tilefixtures]

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool
    minFrames = 3

template panel(f: FrameInfo): untyped = f.core.panels[f.core.findPanel(MainPanel)]

func centre(r: Rect): Vec2 = vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc click(f: FrameInfo; at: Vec2) =
  f.moveMouse(at)
  f.pressMouse(at, true)
  f.pressMouse(at, false)

proc focused(f: FrameInfo): string =
  ## The window's control that has the keyboard focus; "" for none.
  for n in ["join.file", "join.file units", "join.select survey.s", "join.select survey.r",
      "join.select survey.x", "join.row survey.s", "join.row survey.r", "join.row survey.x",
      "join.survey survey.s", "join.survey survey.r",
      "join.survey survey.x", "join.add", "join.survey units", "join.unit options",
      "join.line options",
      "join.trailing digits", "join.line names", "join.components", "join.coordinates",
      "join.overwrite", "join.run", "join.close"]:
    if f.markOf("join.focused " & n).size.x > 0: return n
  ""

proc drive(steps: seq[Step]; paths: seq[string]; dir: string; size = (1400, 1000);
    dialogs: DialogHook = nil; persist = false) =
  var at = 0
  var started = false
  var wait = 0 # frames since the step began, at `since`
  var since = getMonoTime()
  var failed = ""
  proc onFrame(f: FrameInfo) =
    if f.index == 0: f.moveMouse(vec2(4, 4))
    if at >= steps.len or failed.len > 0:
      f.stop()
      return
    if not started:
      steps[at].act(f)
      started = true
      wait = 0
      since = getMonoTime()
    else:
      inc wait
      if wait >= steps[at].minFrames and steps[at].done(f):
        inc at
        started = false
      elif overdue(wait, 600, since):
        failed = steps[at].name & " did not happen"
        f.stop()
  let code = run(RunOptions(openPaths: paths, windowSize: size,
    theme: forceDark, userThemeDir: some(dir / "no-user-themes"),
    indexCacheDir: some(dir / "cache"), dialogs: dialogs, onFrame: onFrame,
    persist: persist, configDir: some(dir / "config")))
  doAssert code == 0, "run() exit code " & $code
  doAssert failed.len == 0, failed
  doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name

let shots = getEnv("VIEWSEG_SCREENSHOTS")

proc shot(f: FrameInfo; name: string) =
  if shots.len > 0:
    createDir(shots)
    discard f.savePng(shots / name)

proc inPlot(f: FrameInfo; position: int): Vec2 =
  let r = f.markOf("plot.data")
  let v = f.tracePanel.drawnView
  vec2(round(r.pos.x + float32((float64(position) - v.traces.lo) / v.traces.width) *
    r.size.x), round(r.pos.y + r.size.y / 2))

proc accentPixels(f: FrameInfo; mark: string): int =
  ## The pixels of `mark`'s rectangle in the theme's accent colour.
  let r = f.markOf(mark)
  let a = f.theme.roles[rlAccent]
  for y in int(r.pos.y) ..< int(r.pos.y + r.size.y):
    for x in int(r.pos.x) ..< int(r.pos.x + r.size.x):
      let c = f.readPixel(x, y)
      if abs(int(c.r) - int(a.r)) + abs(int(c.g) - int(a.g)) + abs(int(c.b) - int(a.b)) < 40:
        inc result

proc joinWindow() =
  withFixtures fx:
    let path = fx.stationsSegd()
    let sps = fx.surveySps()
    var steps: seq[Step]
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc noop(f: FrameInfo) = discard
    step("loaded", noop, proc (f: FrameInfo): bool =
      f.core.survey.layers.len == 4 and f.panel.laidOut and
        f.core.tiles(f.core.findPanel(MainPanel)).len > 0)
    var importFrames = 0
    step("Project > Survey > Import survey...", proc (f: FrameInfo) =
      f.click(f.markOf("menu.Project").centre), proc (f: FrameInfo): bool =
      discard f.chooseProjectItem("Survey", "Import survey...", importFrames)
      f.joinWindow.shown and f.markOf("join").size.x > 0)
    step("the window says import", noop, proc (f: FrameInfo): bool =
      doAssert f.windowName("join").endsWith("  Import survey###join"),
        "the window is titled " & f.windowName("join")
      true)
    step("the loaded survey files are listed", noop, proc (f: FrameInfo): bool =
      result = f.markOf("join.run").size.x > 0
      if result:
        for n in ["survey.s", "survey.r", "survey.x"]:
          doAssert f.markOf("join.survey " & n).size.x > 0, "no " & n
          let details = f.markNames("join.details " & n & " ")
          doAssert details.len == 1 and "loaded" in details[0], "loaded count"
        doAssert f.markOf("join.components").size.x == 0, "line options start open"
        doAssert f.markOf("join.unit options").pos.y > f.markOf("join.file").pos.y
        doAssert f.markOf("join.line options").pos.y > f.markOf("join.unit options").pos.y
        f.shot("join-window.png"))
    var seen: seq[string]
    step("focus Import survey", proc (f: FrameInfo) =
      igSetWindowFocus_Str("###join"), proc (f: FrameInfo): bool = true)
    step("Tab moves between the controls", proc (f: FrameInfo) =
      f.pressKey(skTab, true)
      f.pressKey(skTab, false), proc (f: FrameInfo): bool =
      let now = f.focused
      if now.len > 0 and now notin seen: seen.add now
      if seen.len < 4:
        f.pressKey(skTab, true)
        f.pressKey(skTab, false)
      seen.len >= 4)
    step("the options are in view", proc (f: FrameInfo) = discard,
      proc (f: FrameInfo): bool =
      # the preview is above them: scroll the window down until they show
      let (w, o) = (f.markOf("join"), f.markOf("join.line options"))
      result = o.size.x > 0 and o.pos.y + o.size.y < w.pos.y + w.size.y - 40
      if not result: f.scrollWheel(f.markOf("join.add").centre, -3))
    step("the options open", proc (f: FrameInfo) = f.click(f.markOf("join.line options").centre),
      proc (f: FrameInfo): bool = f.markOf("join.components").size.x > 0)
    step("the box is in view", proc (f: FrameInfo) = discard, proc (f: FrameInfo): bool =
      let (w, o) = (f.markOf("join"), f.markOf("join.components"))
      result = o.size.x > 0 and o.pos.y + o.size.y < w.pos.y + w.size.y - 40
      if not result: f.scrollWheel(f.markOf("join.add").centre, -3))
    step("an option is remembered", proc (f: FrameInfo) =
      f.click(f.markOf("join.components").centre), proc (f: FrameInfo): bool =
      f.core.settings.join.multiComponent)
    step("collapse line names and channels", proc (f: FrameInfo) =
      f.click(f.markOf("join.line options").centre), proc (f: FrameInfo): bool =
      f.markOf("join.components").size.x == 0 and f.core.settings.join.multiComponent)
    step("Join", proc (f: FrameInfo) = f.click(f.markOf("join.run").centre),
      proc (f: FrameInfo): bool =
      result = f.core.joinReport.serial > 0 and f.core.joinUnderWay.job == NoJob and
        f.markOf("join.report").size.x > 0 and f.markOf("join.unmatched").size.x > 0
      if result:
        doAssert f.core.joinReport.outcome == joJoined, $f.core.joinReport.words
        doAssert f.core.joins[0].options.multiComponent, "collapsed channel choice lost"
        doAssert f.markOf("join.last").pos.y > f.markOf("join.line options").pos.y
        doAssert f.markOf("join.unmatched").pos.y > f.markOf("join.last").pos.y
        doAssert "12 of 24 seismic traces matched the survey" in f.core.joinReport.words[1]
        doAssert f.core.survey.layers.len == 4, "a survey file is on the map twice: " &
          $f.core.survey.layers.len
        for w in f.core.joinReport.words:
          doAssert "join" notin w.toLowerAscii, "the words say join: " & w
        var started, ended = false
        for e in f.core.log:
          if e.text.startsWith("Importing the survey (") and "for stations" in e.text:
            started = true
          if e.text.startsWith("Survey imported for stations"):
            ended = true
            doAssert "join" notin e.text.toLowerAscii, e.text
        doAssert started and ended, "the log does not say the survey was imported"
        var titled = false
        for j in f.core.jobs.list:
          if j.spec.title.startsWith("Import the survey for "): titled = true
          doAssert "join" notin j.spec.title.toLowerAscii, "a job is titled " & j.spec.title
        doAssert titled, "no job is titled Import the survey for ...")
    step("the window shows what the join did", noop, proc (f: FrameInfo): bool =
      let (w, r) = (f.markOf("join"), f.markOf("join.unmatched"))
      result = r.pos.y > w.pos.y and r.pos.y + r.size.y < w.pos.y + w.size.y
      if result: f.shot("join-done.png"))
    step("Select unmatched traces", proc (f: FrameInfo) =
      f.click(f.markOf("join.unmatched").centre), proc (f: FrameInfo): bool =
      result = f.core.selection.selected.len == SegdChannels
      if result:
        for t in SegdChannels + 1 .. 2 * SegdChannels:
          doAssert f.core.sessions[0].base + t in f.core.selection.selected)
    step("Close", proc (f: FrameInfo) = f.click(f.markOf("join.close").centre),
      proc (f: FrameInfo): bool = not f.joinWindow.shown and f.markOf("join").size.x == 0)
    step("the plot shows the joined record", proc (f: FrameInfo) =
      f.moveMouse(f.inPlot(f.panel.shown.find(3))), proc (f: FrameInfo): bool =
      let k = f.core.findPanel(MainPanel)
      result = f.core.tiles(k).len > 0 and f.core.tiles(k).lastTile.joined.len > 0 and
        f.pick.found and f.pick.trace == 3 and jgReceiverXy in f.pick.joined)
    step("the offset is drawn as joined", noop, proc (f: FrameInfo): bool =
      result = f.accentPixels("status." & $rfOffset) > 5
      if result:
        doAssert f.accentPixels("status." & $rfChannel) == 0, "the channel is not joined"
        f.shot("join-hover.png"))
    step("the map shows the survey receivers", noop, proc (f: FrameInfo): bool =
      let own = f.core.survey.findTraces(f.core.sessions[0].id)
      let preplot = f.core.survey.findFile(sps.r)
      result = own >= 0 and preplot >= 0
      if result:
        doAssert f.core.survey.layers[own].points[prReceiver].len == 0
        doAssert f.core.survey.layers[preplot].points[prReceiver].len == Channels)
    drive(steps, @[path, sps.s, sps.r, sps.x], fx.dir)
    echo "tguijoin: the window, ", steps.len, " steps; Tab went through ", seen.join(", ")

proc onTheMap(f: FrameInfo; sps: SpsPaths) =
  ## The S file's sources and the R file's receivers are on the map, which
  ## shows the whole survey.
  let (s, r) = (f.core.survey.findFile(sps.s), f.core.survey.findFile(sps.r))
  doAssert s >= 0, "the S file is not on the map"
  doAssert f.core.survey.layers[s].points[prSource].len == Shots and r >= 0 and
    f.core.survey.layers[r].points[prReceiver].len == Channels
  doAssert f.core.map.view.showsAll(f.core.map.limits), "the map does not show the survey"

proc openImport(firstShown = ""): Step =
  var importFrames = 0
  var clicked = false
  result = Step(name: "Project > Survey > Import survey...", act: proc (f: FrameInfo) =
    f.click(f.markOf("menu.Project").centre), done: proc (f: FrameInfo): bool =
    if not clicked:
      clicked = f.chooseProjectItem("Survey", "Import survey...", importFrames)
    result = f.markOf("join.add").size.x > 0
    if result and firstShown.len > 0:
      doAssert f.markNames("join.selected ") == @["join.selected " & firstShown] and
        f.markNames("join.selector " & firstShown & " v ").len == 1,
        "reopened arrow and outline disagree on " & firstShown)

proc fitImportWindow() =
  withFixtures fx:
    var grip: Vec2
    var firstSize: Vec2
    proc fitted(f: FrameInfo; message: string): bool =
      let place = f.windowPlace("join")
      doAssert not place.apart, message
      doAssert place.rect.inside(f.mainWindowRect), "Import survey extends past the main window"
      result = place.shown

    let steps = @[openImport(),
      Step(name: "first open fits", act: proc (f: FrameInfo) = discard,
        done: proc (f: FrameInfo): bool =
      result = f.fitted("first open is outside the main window")
      firstSize = f.windowPlace("join").rect.size),
      Step(name: "Close Import survey", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.close").centre),
      done: proc (f: FrameInfo): bool = not f.windowPlace("join").shown),
      Step(name: "shrink the main window", act: proc (f: FrameInfo) = f.resizeWindow(900, 600),
        done: proc (f: FrameInfo): bool = f.mainWindowRect.size == vec2(900, 600)),
      Step(name: "open View", act: proc (f: FrameInfo) = f.click(f.markOf("menu.View").centre),
        done: proc (f: FrameInfo): bool = f.markOf("menu-submenu.Grids").size.x > 0),
      Step(name: "View > Grids", act: proc (f: FrameInfo) = discard,
        done: viewReady("Grids", "menu.window.join")),
      Step(name: "open Imported Survey", act: proc (f: FrameInfo) =
      f.click(f.markOf("menu.window.join").centre),
        done: proc (f: FrameInfo): bool = f.markOf("menu.window.join").size.x == 0 and
          f.markOf("join.add").size.x > 0),
      Step(name: "reopen fits", act: proc (f: FrameInfo) = discard,
        done: proc (f: FrameInfo): bool = f.fitted("reopen is outside the main window")),
      Step(name: "grab the Import survey title bar", act: proc (f: FrameInfo) =
      let win = f.markOf("join")
      grip = vec2(win.pos.x + 200, win.pos.y + f.markOf("join.close").size.y / 2)
      f.moveMouse(grip)
      f.pressMouse(grip, true), done: proc (f: FrameInfo): bool = true),
      Step(name: "drag Import survey out", act: proc (f: FrameInfo) =
      grip.x += 300
      f.moveMouse(grip), done: proc (f: FrameInfo): bool = true),
      Step(name: "a dragged window stays out", minFrames: 12, act: proc (f: FrameInfo) =
      f.pressMouse(grip, false), done: proc (f: FrameInfo): bool =
      doAssert f.windowPlace("join").apart, "dragged Import survey returned to the main window"
      true), openImport(),
      Step(name: "bringing forward keeps the dragged placement",
        act: proc (f: FrameInfo) = discard, done: proc (f: FrameInfo): bool =
        doAssert f.windowPlace("join").apart, "bringing forward moved Import survey back inside"
        true)]
    drive(steps, @[], fx.dir)

    let layoutSteps = @[Step(name: "load an oversized saved placement",
      act: proc (f: FrameInfo) =
      f.arrangeWindows("[Window][join]\nViewportPos=1500,100\nViewportId=0x12345678\n" &
        "Size=420,650\nCollapsed=0\n"),
      done: proc (f: FrameInfo): bool = true), openImport(),
      Step(name: "saved placement fits", act: proc (f: FrameInfo) = discard,
        done: proc (f: FrameInfo): bool =
      result = f.fitted("saved placement is outside the main window")
      let place = f.windowPlace("join").rect
      let main = f.mainWindowRect
      doAssert place.size.x == 420 and place.pos.x + place.size.x == main.pos.x + main.size.x,
        "fitting the loaded layout lost its width or desktop position")]
    drive(layoutSteps, @[], fx.dir, size = (900, 600))

    let layoutWithoutSize = Step(name: "load a position without a saved size",
      act: proc (f: FrameInfo) =
      f.arrangeWindows("[Window][join]\nPos=200,100\nCollapsed=0\n"),
      done: proc (f: FrameInfo): bool = true)
    drive(@[layoutWithoutSize, openImport(),
      Step(name: "use the initial size at the saved position",
        act: proc (f: FrameInfo) = discard, done: proc (f: FrameInfo): bool =
      let place = f.windowPlace("join").rect
      let main = f.mainWindowRect
      doAssert place.size == firstSize, "the layout without a size lost the initial size"
      doAssert place.pos == vec2(main.pos.x + 200, main.pos.y + 100),
        "the layout lost its position relative to the main window"
      true)], @[], fx.dir)

    drive(@[layoutWithoutSize,
      Step(name: "open the Window menu", act: proc (f: FrameInfo) =
      f.click(f.markOf("menu.Window").centre),
      done: proc (f: FrameInfo): bool = f.markOf("menu.Reset the windows").size.x > 0),
      Step(name: "reset the windows", act: proc (f: FrameInfo) =
      f.click(f.markOf("menu.Reset the windows").centre),
      done: proc (f: FrameInfo): bool = f.markOf("menu.Reset the windows").size.x == 0),
      openImport(),
      Step(name: "reset uses the initial placement", act: proc (f: FrameInfo) = discard,
        done: proc (f: FrameInfo): bool =
      let x = f.windowPlace("join").rect.pos.x - f.mainWindowRect.pos.x
      doAssert x > 0 and x < 40, "reset kept the saved Import survey position"
      true)], @[], fx.dir)

proc importSteps(steps: var seq[Step]; name: string; done: proc (f: FrameInfo): bool) =
  ## Project > Survey > Import survey..., Add files... (the test's dialog answers),
  ## then Import, until `done`.
  var frames = 0
  steps.add openImport()
  steps.add Step(name: "Add files...", act: proc (f: FrameInfo) =
    f.click(f.markOf("join.add").centre), done: proc (f: FrameInfo): bool =
    inc frames
    frames > 8)
  steps.add Step(name: name, act: proc (f: FrameInfo) = f.click(f.markOf("join.run").centre),
    done: done)

proc importAdded() =
  ## Survey files not loaded before, added in the window and imported.
  withFixtures fx:
    let path = fx.stationsSegd()
    let sps = fx.surveySps()
    var steps: seq[Step]
    let answer = proc (kind: DialogKind; location: string): seq[string] =
      if kind == dkJoinFiles: @[sps.s, sps.r, sps.x] else: @[]
    steps.add Step(name: "the record, no survey file", act: proc (f: FrameInfo) = discard,
      done: proc (f: FrameInfo): bool =
      f.panel.laidOut and f.core.survey.findTraces(f.core.sessions[0].id) >= 0 and
        f.core.survey.layers.len == 1)
    importSteps(steps, "Import", proc (f: FrameInfo): bool =
      result = f.core.joinReport.serial > 0 and not f.core.importing and
        f.markOf("join.report").size.x > 0
      if result:
        doAssert f.core.joinReport.outcome == joJoined, $f.core.joinReport.words
        f.onTheMap(sps)
        doAssert f.core.survey.findTraces(f.core.sessions[0].id) >= 0, "the record's points"
        doAssert f.core.joinReport.words[0].startsWith("On the map: " & $Shots &
          " source points and " & $Channels & " receiver points"), f.core.joinReport.words[0])
    drive(steps, @[path], fx.dir, dialogs = answer)
    echo "tguijoin: added and imported, ", steps.len, " steps"

proc importNoFile() =
  ## No seismic file open: the survey is put on the map only.
  withFixtures fx:
    let sps = fx.surveySps()
    var steps: seq[Step]
    let answer = proc (kind: DialogKind; location: string): seq[string] =
      if kind == dkJoinFiles: @[sps.s, sps.r] else: @[]
    importSteps(steps, "Import, no file open", proc (f: FrameInfo): bool =
      result = f.core.joinReport.serial > 0 and not f.core.importing and
        f.markOf("join.report").size.x > 0
      if result:
        doAssert f.markOf("join.none").size.x > 0 and f.markOf("join.file").size.x == 0
        doAssert f.core.joinReport.outcome == joMapOnly, $f.core.joinReport.outcome
        f.onTheMap(sps)
        doAssert "No seismic file is open, so no trace was matched" in
          f.core.joinReport.words.join(" "), $f.core.joinReport.words)
    drive(steps, @[], fx.dir, dialogs = answer)
    echo "tguijoin: no file open, ", steps.len, " steps"

proc oneRelation() =
  withFixtures fx:
    let sps = fx.surveySps()
    let a = fx.dir / "a.x"
    let b = fx.dir / "line.x01"
    let c = fx.dir / "late.sps"
    let d = fx.dir / "open.xps"
    let revision = fx.dir / "revision" / "a.x"
    createDir(revision.parentDir)
    for path in [a, b, c, d, revision]:
      copyFile(sps.x, path)
    let answer = proc (kind: DialogKind; location: string): seq[string] =
      if kind == dkJoinFiles: @[a, sps.r, b] else: @[]
    var steps = @[openImport()]
    steps.add Step(name: "no line before an X is displaced", minFrames: 3,
      act: proc (f: FrameInfo) = discard, done: proc (f: FrameInfo): bool =
      doAssert f.markNames("join.relation").len == 0, "a replacement line at the start"
      result = true)
    proc change(name, kept, left: string; action: proc (f: FrameInfo)) =
      steps.add Step(name: name, minFrames: 5, act: action, done: proc (f: FrameInfo): bool =
        let line = f.markOf("join.relation Kept " & kept & " ticked. Unticked " & left & ".")
        let button = f.markOf("join.run")
        result = line.size.y > 0 and line.pos.y >= f.markOf("join").pos.y and
          line.pos.y + line.size.y <= button.pos.y)
    change("Add keeps the last X", "line.x01", "a.x", proc (f: FrameInfo) =
      f.click(f.markOf("join.add").centre))
    change("tick the first X again", "a.x", "line.x01", proc (f: FrameInfo) =
      f.click(f.markOf("join.tick a.x").centre))
    change("drop on the window", "late.sps", "a.x", proc (f: FrameInfo) =
      f.dropPaths([c], f.markOf("join").centre))
    change("Open", "open.xps", "late.sps", proc (f: FrameInfo) =
      f.apply Command(kind: ckShowFile, panel: MainPanel, path: d, listFolder: true))
    change("drop on the program", "a.x", "line.x01, open.xps", proc (f: FrameInfo) =
      f.dropPaths([b, a]))
    var wait = 0
    var at: Vec2
    steps.add Step(name: "a survey file chosen in Files", act: proc (f: FrameInfo) =
      discard, done: proc (f: FrameInfo): bool =
      inc wait
      if wait == 2: # the window starts over Files: drag it by its title
        let pos = f.markOf("join").pos
        at = vec2(pos.x + 120, pos.y + 10)
        f.moveMouse(at)
      if wait == 4: f.pressMouse(at, true)
      if wait == 6: f.moveMouse(vec2(at.x + 380, at.y))
      if wait == 8: f.pressMouse(vec2(at.x + 380, at.y), false)
      if wait in [12, 18]: f.click(f.markOf("files.row line.x01").centre)
      result = f.markOf("join.relation Kept line.x01 ticked. Unticked a.x.").size.y > 0)
    change("back to the first X", "a.x", "line.x01", proc (f: FrameInfo) =
      f.click(f.markOf("join.tick a.x").centre))
    var back = 0
    steps.add Step(name: "drag the window back", act: proc (f: FrameInfo) =
      discard, done: proc (f: FrameInfo): bool =
      inc back
      if back == 2:
        let pos = f.markOf("join").pos
        at = vec2(pos.x + 120, pos.y + 10)
        f.moveMouse(at)
      if back == 4: f.pressMouse(at, true)
      if back == 6: f.moveMouse(vec2(at.x - 615, at.y))
      if back == 8: f.pressMouse(vec2(at.x - 615, at.y), false)
      back > 12)
    steps.add Step(name: "import only the chosen X and receivers", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.run").centre), done: proc (f: FrameInfo): bool =
      result = f.core.joinReport.serial > 0 and not f.core.importing
      if result:
        doAssert f.core.survey.findFile(a) >= 0 and f.core.survey.findFile(sps.r) >= 0
        for path in [b, c, d]:
          doAssert f.core.survey.findFile(path) < 0, "imported an unticked file")
    steps.add Step(name: "close after importing the first X", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.close").centre), done: proc (f: FrameInfo): bool =
      f.markOf("join.add").size.x == 0)
    steps.add openImport()
    let originalLabel = fx.dir.extractFilename / "a.x"
    let revisionLabel = "revision" / "a.x"
    change("a revision displaces the X on the map", revisionLabel, originalLabel,
      proc (f: FrameInfo) = f.dropPaths([revision], f.markOf("join").centre))
    steps.add Step(name: "open Read as on the revision", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.read as").centre), done: proc (f: FrameInfo): bool =
      f.markOf("join.read receivers").size.x > 0)
    steps.add Step(name: "read the revision as receivers", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.read receivers").centre), done: proc (f: FrameInfo): bool =
      result = f.markOf("join.read as receivers").size.x > 0
      if result:
        doAssert f.markNames("join.relation").len == 0, "Read as left an old X notice")
    steps.add Step(name: "re-tick the X on the map", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.survey a.x").centre), done: proc (f: FrameInfo): bool =
      doAssert f.markNames("join.relation").len == 0, "forced receivers competed with map X"
      result = true)
    steps.add Step(name: "open Read as again", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.read as").centre), done: proc (f: FrameInfo): bool =
      f.markOf("join.read letter").size.x > 0)
    change("return to the record letter and displace the map X", revisionLabel, originalLabel,
      proc (f: FrameInfo) = f.click(f.markOf("join.read letter").centre))
    steps.add Step(name: "import the revision", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.run").centre), done: proc (f: FrameInfo): bool =
      result = f.core.survey.findFile(revision) >= 0 and not f.core.importing
      if result:
        doAssert f.core.joinReport.outcome == joMapOnly, $f.core.joinReport.words
        doAssert f.core.survey.findFile(a) < 0 and f.core.survey.findFile(sps.r) >= 0)
    drive(steps, @[], fx.dir, dialogs = answer)

proc receiverRelationsWithX(oFirst: bool) =
  withFixtures fx:
    let sps = fx.surveySps()
    let offset = fx.dir / "offset.x"
    copyFile(fx.mapOps(), offset)
    var calls = 0
    let answer = proc (kind: DialogKind; location: string): seq[string] =
      result = @[]
      if kind == dkJoinFiles:
        inc calls
        if calls == 1:
          result = if oFirst: @[offset, sps.x] else: @[sps.x, offset]
        else:
          result = @[sps.r]
    let steps = @[openImport(),
      Step(name: "add an X and an O with an X name", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.add").centre), done: proc (f: FrameInfo): bool =
      result = f.markOf("join.kind offset.x SPS O").size.x > 0 and
        f.markOf("join.kind survey.x SPS X").size.x > 0
      if result:
        doAssert f.markNames("join.relation").len == 0, "O and X displaced one another"),
      Step(name: "close before adding a receiver file", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.close").centre), done: proc (f: FrameInfo): bool =
      f.markOf("join.add").size.x == 0), openImport(),
      Step(name: "add the receivers", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.add").centre), done: proc (f: FrameInfo): bool =
      f.markOf("join.kind survey.r SPS R").size.x > 0),
      Step(name: "import O, X and R together", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.run").centre), done: proc (f: FrameInfo): bool =
      doAssert f.core.log.allIt("Name one relation file" notin it.text),
        "preflight counted offset.x as X"
      result = f.core.joinReport.serial > 0 and not f.core.importing
      if result:
        doAssert f.core.joinReport.outcome == joMapOnly, $f.core.joinReport.words
        for path in [sps.x, offset, sps.r]:
          doAssert f.core.survey.findFile(path) >= 0, path.extractFilename & " was not imported"
        let layer = f.core.survey.findFile(offset)
        doAssert f.core.survey.layers[layer].kind == fkSpsReceiverRelation,
          "offset.x was not imported as O")]
    drive(steps, @[], fx.dir, dialogs = answer)

proc checkFooter(f: FrameInfo; sentence: string) =
  let warning = f.markOf("join.gate " & sentence)
  let window = f.markOf("join")
  let button = f.markOf("join.run")
  doAssert warning.size.y > 0 and warning.pos.y >= window.pos.y and
    warning.pos.y + warning.size.y <= button.pos.y and
    button.pos.y + button.size.y <= window.pos.y + window.size.y,
    "missing footer warning for " & sentence & " Got " & $f.markNames("join.gate ")

proc overwriteSurvey() =
  withFixtures fx:
    let sps = fx.surveySps()
    let validReceivers = readFile(sps.r)
    let choices = some(initSpsChoices(readAs = sraReceivers))
    var serial = 0
    var steps: seq[Step] = @[]
    proc ready(f: FrameInfo): bool =
      f.core.inProject and f.core.recordsReady and f.core.jobs.active.len == 0
    proc finished(f: FrameInfo): bool =
      result = ready(f) and not f.core.importing and f.core.joinReport.serial > serial
      if result: serial = f.core.joinReport.serial
    proc clickMark(name: string): proc (f: FrameInfo) =
      result = proc (f: FrameInfo) = f.click(f.markOf(name).centre)
    proc mergeShown(f: FrameInfo): bool =
      doAssert f.markOf("join.overwrite").size.x > 0, "the project import offers no overwrite"
      doAssert f.markOf("join.replacement").size.x == 0, "opening selected overwrite"
      result = true
    steps.add Step(name: "open the default project", act: proc (f: FrameInfo) = discard,
      done: ready)
    steps.add Step(name: "seed the held survey", act: proc (f: FrameInfo) =
      f.apply(Command(kind: ckJoin, joinFiles: @[JoinFile(path: sps.s),
        JoinFile(path: sps.r, choices: choices), JoinFile(path: sps.x)],
        joinUnits: JoinUnits(survey: suMetres))), done: finished)
    steps.add openImport()
    steps.add Step(name: "leave sources out", act: clickMark("join.survey " &
      sps.s.extractFilename), done: mergeShown)
    steps.add Step(name: "leave relations out", act: clickMark("join.survey " &
      sps.x.extractFilename), done: proc (f: FrameInfo): bool =
      if f.mergeShown() and shots.len > 0:
        createDir(shots)
        doAssert f.savePng(shots / "import-survey-merge.png")
      result = true)
    steps.add Step(name: "leave every file out", act: clickMark("join.survey " &
      sps.r.extractFilename), done: proc (f: FrameInfo): bool =
      doAssert f.markNames("join.selected ").len == 0, "preview without a ticked file"
      result = true)
    steps.add Step(name: "include receivers again", act: clickMark("join.survey " &
      sps.r.extractFilename), done: proc (f: FrameInfo): bool =
      f.markOf("join.selected " & sps.r.extractFilename).size.x > 0)
    steps.add Step(name: "merge with the box off", act: clickMark("join.run"),
      done: proc (f: FrameInfo): bool =
      result = f.finished()
      if result:
        doAssert f.core.joinReport.outcome == joMapOnly
        doAssert f.core.project.doc.store.sources == Shots and
          f.core.project.doc.store.relations > 0, "merge cleared unselected survey records"
        doAssert f.core.log.allIt("Replaces the whole survey" notin it.text),
          "merge sent an overwrite")
    steps.add Step(name: "preview the overwrite", act: clickMark("join.overwrite"),
      done: proc (f: FrameInfo): bool =
      doAssert f.markOf("join.replacement").size.x > 0, "overwrite gave no preview"
      if shots.len > 0:
        doAssert f.savePng(shots / "import-survey-overwrite.png")
      result = true)
    steps.add Step(name: "refuse an overwrite whose kept layout no longer fits",
      act: proc (f: FrameInfo) =
      writeFile(sps.r, "R\n")
      f.click(f.markOf("join.run").centre), done: proc (f: FrameInfo): bool =
      result = f.finished()
      if result:
        doAssert f.core.joinReport.outcome == joFailed and
          "nothing imported" in f.core.joinReport.words.join(" ")
        doAssert f.core.project.doc.store.receivers == Channels and
          f.core.project.doc.store.sources == Shots and
          f.core.project.doc.store.relations > 0, "refusing the overwrite changed the survey"
        doAssert f.core.log.allIt("Replaces the whole survey" notin it.text and
          "replaced" notin it.text), "a refused overwrite said the survey was replaced")
    const noData = "survey.r has no data line in its first 200 lines."
    steps.add Step(name: "preview the refused file with its saved reading",
      act: proc (f: FrameInfo) = discard, done: proc (f: FrameInfo): bool =
      f.markNames("join.gate " & noData).len == 1)
    steps.add Step(name: "overwrite with the box on", act: proc (f: FrameInfo) =
      f.checkFooter(noData)
      writeFile(sps.r, validReceivers)
      f.click(f.markOf("join.run").centre), done: proc (f: FrameInfo): bool =
      result = f.finished()
      if result:
        doAssert f.core.joinReport.outcome == joMapOnly
        doAssert f.core.project.doc.store.receivers == Channels and
          f.core.project.doc.store.sources == 0 and
          f.core.project.doc.store.relations == 0,
          "overwrite kept the unselected survey records"
        doAssert f.core.log.anyIt("the project now holds no relations" in it.text))
    steps.add Step(name: "the restored file clears the preview warning",
      act: proc (f: FrameInfo) = discard, done: proc (f: FrameInfo): bool =
      f.markNames("join.gate ").len == 0 and f.core.latestSurveyPreviewReceived)
    steps.add Step(name: "close Import survey", act: clickMark("join.close"),
      done: proc (f: FrameInfo): bool = f.markOf("join.run").size.x == 0)
    steps.add openImport()
    steps.add Step(name: "reopened in merge mode", act: proc (f: FrameInfo) = discard,
      done: mergeShown)
    drive(steps, @[], fx.dir, persist = true)

proc importPointCodes() =
  ## The import window used to drop the distinct codes of one receiver station.
  withFixtures fx:
    var first = initSpsPoint()
    (first.kind, first.line, first.point, first.index) = (pkReceiver, 1001.0, 101.0, 1)
    (first.easting, first.northing, first.code) = (500_000.0, 2_000_000.0, "G1")
    var second = first
    second.code = "G2"
    second.easting += 25
    let path = fx.dir / "codes.r"
    let project = fx.dir / "Codes"
    let headers = @[SpsHeader(code: "00", data: "SPS 2.1;")]
    doAssert writeSps(SpsFile(headers: headers, points: @[first, second]), path).len == 0
    var steps: seq[Step] = @[]
    proc make(f: FrameInfo) = f.apply Command(kind: ckNewProject, projectPath: project)
    proc ready(f: FrameInfo): bool =
      f.core.inProject and f.core.recordsReady and f.core.jobs.active.len == 0
    steps.add Step(name: "open the default project", act: proc (f: FrameInfo) = discard, done: ready)
    proc made(f: FrameInfo): bool = ready(f) and f.core.project.dir == project
    steps.add Step(name: "make the project", act: make, done: made)
    importSteps(steps, "Import two receiver codes", proc (f: FrameInfo): bool =
      result = f.core.joinReport.serial > 0 and not f.core.importing
      if result:
        doAssert f.core.joinReport.outcome == joMapOnly, f.core.joinReport.words.join(" ")
        var count = -1'i64
        readDb(f.core.recordsFile, proc (db: Database) =
          let q = db.prepare("SELECT count(*) FROM preplot_receiver WHERE " &
            "(code='G1' AND easting=500000) OR (code='G2' AND easting=500025)")
          doAssert q.step()
          count = q.columnInt(0))
        doAssert count == 2, "the import window lost the separate receiver codes"
        doAssert f.core.survey.layers.anyIt("G1" in it.pointCodes and "G2" in it.pointCodes)
        doAssert f.core.joinReport.words.allIt("conflicting positions" notin it))
    proc closeProject(f: FrameInfo) = f.apply Command(kind: ckCloseProject)
    proc closed(f: FrameInfo): bool = ready(f) and f.core.project.dir != project
    steps.add Step(name: "close the project", act: closeProject, done: closed)
    proc reopen(f: FrameInfo) = f.apply Command(kind: ckOpenProject, projectPath: project)
    proc reopened(f: FrameInfo): bool =
      result = made(f) and f.core.project.survey == srLoaded
      if result:
        doAssert f.core.survey.layers.anyIt("G1" in it.pointCodes and "G2" in it.pointCodes)
    steps.add Step(name: "reopen the two receiver codes", act: reopen, done: reopened)
    let answer = proc (kind: DialogKind; location: string): seq[string] =
      if kind == dkJoinFiles: @[path] else: @[]
    drive(steps, @[], fx.dir, dialogs = answer, persist = true)

# ------------------------------------------------- land survey: shots --
# With `VIEWSEG_SCREENSHOTS=<dir>` and the private files present (local
# only): the land record in the "Plot and map" layout, its S, R and X
# files imported (put on the map, the headers' coordinates replaced by the
# survey's), a trace hovered: its source and receiver lit on the map.

proc landSurvey(dir: string) =
  let survey = privateFiles("landSps", "landRps", "landXps")
  let record = privateFile("landSegd")
  let preset = currentSourcePath().parentDir.parentDir / "assets" / "layouts" / "Plot and map.nif"
  var stage = 0
  var wait = 0
  var since = getMonoTime() # when the stage began
  var saved = 0
  var loads = 0
  proc onFrame(f: FrameInfo) =
    inc wait
    template next(n: int) = (stage, wait, since) = (n, 0, getMonoTime())
    let k = f.core.findPanel(MainPanel)
    case stage
    of 0:
      if f.index == 2:
        loads = f.core.layoutLoads
        f.apply Command(kind: ckLoadLayout, docPath: preset)
      if f.core.survey.layers.len >= 1 and f.core.panels[k].laidOut and
          f.core.tiles(k).len > 0 and f.core.layoutLoads > loads and wait > 30:
        var files: seq[JoinFile]
        for p in survey: files.add JoinFile(path: p, kind: jkSps)
        f.apply Command(kind: ckJoin, joinFile: f.core.sessions[0].id, joinFiles: files,
          joinOptions: JoinOptions(coordinates: hcReplace), joinUnits: JoinUnits(
          survey: suUsFeet, file: suUsFeet))
        next 1
    of 1:
      if f.core.joinReport.serial > 0 and not f.core.importing and
          f.core.tiles(k).len > 0 and f.core.tiles(k).lastTile.joined.len > 0 and wait > 20:
        echo "tguijoin: land survey: ", f.core.joinReport.words.join(" ")
        let plot = f.markOf("plot.data")
        f.moveMouse(vec2(round(plot.pos.x + plot.size.x * 0.62), round(plot.pos.y +
          plot.size.y * 0.4)))
        next 2
    of 2:
      if wait == 30:
        if f.core.selection.hoverAt.len > 0 and f.savePng(dir / "join-land-1.png"):
          inc saved
        f.moveMouse(vec2(4, 4))
        next 3
    of 3:
      if wait == 2:
        # The window, with what the join did.
        let m = f.markOf("menu.Project")
        f.moveMouse(m.centre)
        f.pressMouse(m.centre, true)
        f.pressMouse(m.centre, false)
      if wait == 8: discard f.hoverMenu("Survey")
      if wait == 20:
        let item = f.markOf("menu.Import survey...")
        if item.size.x > 0:
          f.moveMouse(item.centre)
          f.pressMouse(item.centre, true)
          f.pressMouse(item.centre, false)
      if wait == 30: f.moveMouse(f.markOf("statusbar").centre) # no tooltip over the window
      if wait == 40:
        if f.markOf("join.report").size.x > 0 and f.savePng(dir / "join-land-2.png"):
          inc saved
        f.stop()
    else: discard
    if overdue(f.index, 9000, since): f.stop()
  let tmp = getTempDir() / ("viewseg-joinshots-" & $getCurrentProcessId())
  let code = run(RunOptions(openPaths: @[record], windowSize: (1600, 1000),
    theme: forceDark, indexCacheDir: some(tmp),
    userThemeDir: some(tmp / "no-user-themes"), onFrame: onFrame))
  removeDir(tmp)
  doAssert code == 0 and saved == 2, "no screenshots of the land survey (stage " & $stage &
    ", saved " & $saved & ")"
  echo "tguijoin: saved ", dir / "join-land-1.png", " and -2.png"

proc overwriteWhereItActs() =
  ## The overwrite box is a project import of SPS or SEG P1. With no project it is
  ## absent. An empty project says it holds no survey yet.
  ## Import's tooltip names the replacement only when the box will be sent.
  withFixtures fx:
    let sps = fx.surveySps()
    let csv = fx.dir / "stations.csv"
    writeFile(csv, "line,point,x,y,kind\n1,1,100,200,R\n")
    var want: seq[string] = @[]
    let answer = proc (kind: DialogKind; location: string): seq[string] =
      if kind == dkJoinFiles: want else: @[]
    var steps: seq[Step] = @[]
    proc clickMark(name: string): proc (f: FrameInfo) =
      result = proc (f: FrameInfo) = f.click(f.markOf(name).centre)
    proc ready(f: FrameInfo): bool =
      f.core.inProject and f.core.recordsReady and f.core.jobs.active.len == 0
    steps.add openImport()
    proc clearHover(f: FrameInfo) =
      let bar = f.markOf("statusbar")
      f.moveMouse(if bar.size.x > 0: bar.centre else: vec2(4, 4))
    steps.add Step(name: "no project hides the overwrite box", act: clearHover,
      done: proc (f: FrameInfo): bool =
      doAssert not f.core.inProject, "a project opened with none asked"
      doAssert f.markOf("join.add").size.x > 0, "Import survey did not open"
      doAssert f.markOf("join.components").size.x == 0, "line options start open"
      doAssert f.markOf("join.none").size.x > 0, "missing map-only target"
      doAssert f.markOf("join.overwrite").size.x == 0,
        "overwrite is offered with no project"
      f.shot("import-survey-no-project.png")
      result = true)
    drive(steps, @[], fx.dir, dialogs = answer)
    steps = @[]
    steps.add Step(name: "open the default project", act: proc (f: FrameInfo) = discard,
      done: ready)
    steps.add openImport()
    steps.add Step(name: "an empty project offers overwrite",
      act: clickMark("join.overwrite"),
      done: proc (f: FrameInfo): bool =
      doAssert f.markOf("join.overwrite").size.x > 0, "a project import offers no overwrite"
      let prefix = "join.replacement:"
      var text = ""
      for n in f.markNames(prefix): text = n[prefix.len .. ^1]
      result = text.len > 0
      if result:
        doAssert "The project holds no survey yet." in text, text
        doAssert "Replaces the whole survey" notin text, text
        doAssert "then holds" notin text, text)
    want = @[sps.r]
    steps.add Step(name: "add a receiver file",
      act: proc (f: FrameInfo) = f.click(f.markOf("join.add").centre),
      done: proc (f: FrameInfo): bool =
      f.markOf("join.added " & sps.r.extractFilename).size.x > 0)
    steps.add Step(name: "Import's tooltip names the overwrite",
      act: proc (f: FrameInfo) = f.moveMouse(f.markOf("join.run").centre),
      done: proc (f: FrameInfo): bool =
      let prefix = "join.run.tip:"
      for n in f.markNames(prefix):
        doAssert "replace the project's whole survey" in n, n
        return true
      result = false)
    steps.add Step(name: "Add refuses a CSV survey",
      act: proc (f: FrameInfo) =
      want = @[csv]
      f.click(f.markOf("join.add").centre),
      done: proc (f: FrameInfo): bool =
      doAssert f.markOf("join.added " & csv.extractFilename).size.x == 0,
        "Add accepted a CSV survey"
      const notice = "A survey must use SPS or SEG P1 files, so CSV tables cannot be read as a survey."
      result = f.markNames("join.add refusal:") == @["join.add refusal:" & notice]
      if result:
        doAssert f.core.surveyHead(csv) < 0, "Add looked up CSV units"
        doAssert f.markOf("join.replacement").size.x > 0,
          "the refused CSV changed the overwrite selection")
    createDir(fx.dir / "held")
    drive(steps, @[], fx.dir / "held", dialogs = answer, persist = true)

proc overwriteIsSentOnlyInAProject() =
  ## The box's tick is sent only while a project is open; the
  ## window cannot show no project after the tick (a closed project opens the default one).
  doAssert sendsOverwrite(true, true), "a ticked box in a project was not sent"
  doAssert not sendsOverwrite(true, false), "overwrite was sent with no project"
  doAssert not sendsOverwrite(false, true), "an unticked box was sent"

proc kindAtImport(name, text, label: string; expected: FileKind; match = false) =
  withFixtures fx:
    let path = fx.dir / name
    writeFile(path, text)
    let answer = proc (kind: DialogKind; location: string): seq[string] =
      if kind == dkJoinFiles: @[path] else: @[]
    var steps: seq[Step]
    steps.add Step(name: "ready to import", act: proc (f: FrameInfo) = discard,
      done: proc (f: FrameInfo): bool = not match or f.panel.laidOut)
    steps.add openImport()
    steps.add Step(name: "preview " & name, act: proc (f: FrameInfo) =
      f.click(f.markOf("join.add").centre), done: proc (f: FrameInfo): bool =
      result = f.markOf("join.preview.head").size.x > 0
      if result:
        doAssert f.markOf("join.kind " & name & " " & label).size.x > 0, name & " row " & label
        let details = f.markNames("join.details " & name & " ")
        doAssert details.len == 1 and sizeText(text.len) in details[0], "added file size"
        doAssert ("columns: specification" in details[0]) == (expected != fkP1),
          "only SPS readings have columns"
        doAssert f.markOf("join.preview.kind:" & label).size.x > 0, name & " preview " & label
        if expected != fkUnknown and name != "late.s":
          doAssert f.markNames("join.gate ").len == 0, "unexpected warning for " & name
        if expected == fkP1:
          doAssert f.core.latestSurveyPreview.get.lines[0].kind == slOther,
            "P1 preview read as SPS")
    if name == "late.s":
      steps.add Step(name: "check the measured footer", act: proc (f: FrameInfo) = discard,
        done: proc (f: FrameInfo): bool =
        f.checkFooter("late.s has no data line in its first 200 lines.")
        result = true)
    steps.add Step(name: "import " & name, act: proc (f: FrameInfo) =
      f.click(f.markOf("join.run").centre), done: proc (f: FrameInfo): bool =
      if expected == fkUnknown:
        f.checkFooter(name & " is not an SPS or SEG P1 file.")
        doAssert f.core.joinReport.serial == 0 and not f.core.importing, "unknown file sent"
        result = true
      else:
        result = f.core.joinReport.serial > 0 and not f.core.importing
        if result:
          let layer = f.core.survey.findFile(path)
          doAssert layer >= 0 and f.core.survey.layers[layer].kind == expected,
            name & " imported as a different kind: " & f.core.joinReport.words.join(" "))
    let paths = if match: @[fx.stationsSegd()] else: @[]
    drive(steps, paths, fx.dir, dialogs = answer)

proc importKinds() =
  let samples = currentSourcePath().parentDir.parentDir / "samples" / "land"
  let p1 = readFile(samples / "land.p1")
  let headers = repeat("H" & repeat(' ', 79) & "\n", 60)
  let long = headers & p1
  let last = p1.splitLines[2]
  kindAtImport("exact.dat", "H" & repeat(' ', 4094 - last.len) & "\n" & last, "unknown", fkUnknown)
  kindAtImport("long.dat", long, "unknown", fkUnknown)
  kindAtImport("long.p190", long, "SEG P1", fkP1, match = true)
  kindAtImport("long.ukooa", long, "unknown", fkUnknown)
  kindAtImport("land.dat", p1, "SEG P1", fkP1, match = true)
  kindAtImport("late.s", repeat("H title\n", 200) & readFile(samples / "land.s"),
    "SPS S", fkSpsSource)
  kindAtImport("land.s", readFile(samples / "land.s"), "SPS S", fkSpsSource)
  kindAtImport("land.r", readFile(samples / "land.r"), "SPS R", fkSpsReceiver)
  let relations = readFile(samples / "land.x")
  kindAtImport("land.x", relations, "SPS X", fkSpsRelation)
  kindAtImport("line.x01", headers & relations, "SPS X", fkSpsRelation)
  kindAtImport("land.o01", relations, "SPS O", fkSpsReceiverRelation)
  kindAtImport("west.sps", relations, "SPS X", fkSpsRelation)
  kindAtImport("job_R.sps", readFile(samples / "land.r"), "SPS R", fkSpsReceiver)
  let points = readFile(samples / "land.r").splitLines.filterIt(not it.startsWith('H'))
  kindAtImport("mixed.sps", relations & points.join("\n"), "SPS", fkSps)

proc previewDrawn() =
  ## The selected file's preview under the file rows: bands for a point line, a header
  ## row dimmed, an unread line marked and its field underlined, no bands for a P1 file,
  ## and why a file that cannot be read has none.
  privateAccess(FrameInfo)
  withFixtures fx:
    let samples = currentSourcePath().parentDir.parentDir / "samples" / "land"
    let good = fx.dir / "good.s"
    let bad = fx.dir / "bad.s"
    let gone = fx.dir / "gone.s"
    writeFile(good, readFile(samples / "land.s"))
    var rows = readFile(samples / "land.s").splitLines
    rows[7][46 ..< 55] = "4X1234.5 " # line 8: its easting does not read
    writeFile(bad, rows.join("\n"))
    writeFile(gone, "H00 SPS format version num.     SPS 2.1;\n")
    let p1 = fx.dir / "land.dat"
    let p1Text = readFile(samples / "land.p1")
    writeFile(p1, p1Text)
    let p1Txt = fx.dir / "land.txt"
    writeFile(p1Txt, p1Text)
    let titled = fx.dir / "titled.s"
    var warned = rows[6]
    warned[23] = '0' # index: a warning on a positioned station
    writeFile(titled, "Survey title\n" & rows[0] & "\n" & warned & "\n" & rows[7] & "\n")
    let named = fx.dir / "named.x"
    var relation = readSps(samples / "land.x").relations[0]
    (relation.srcLine, relation.srcPoint) = (NaN, NaN)
    (relation.srcLineName, relation.srcPointName) = ("A", "B")
    let validRelation = encodeSps(relation, sps10)
    var missingName = validRelation
    let sourceLine = specRelationColumns(sps10)[rfSrcLine]
    for i in sourceLine.first - 1 ..< sourceLine.last: missingName[i] = ' '
    writeFile(named, "H00 SPS format version num.     SPS 1.0;\n" &
      validRelation & "\n" & missingName & "\n")
    let answer = proc (kind: DialogKind; location: string): seq[string] =
      if kind == dkJoinFiles: @[good, bad, p1, p1Txt, titled, named, gone] else: @[]
    var steps: seq[Step]
    var p1Selector = ""
    proc selector(f: FrameInfo; name: string; label = ">"): string =
      for mark in f.markNames("join.selector " & name & " " & label & " "):
        return mark
    proc has(f: FrameInfo; name: string): bool = f.markOf(name).size.x > 0
    proc previewJob(f: FrameInfo; name: string): JobId =
      result = NoJob
      for job in f.core.jobs.list:
        if job.spec.title == "Preview " & name: result = job.id
    proc followsReader(f: FrameInfo; count: string) =
      # Every previewed line in view carries the mark of the reader's verdict and no
      # other, and the counts under the box are the reader's.
      let p = f.core.latestSurveyPreview.get
      for line in p.lines:
        let n = $line.number
        if f.has("join.preview.line " & n):
          doAssert f.has("join.preview.dim " & n) == (line.verdict == lvNone),
            "line " & n & " is not dimmed as the reader's verdict says: " & $line.verdict
          doAssert f.has("join.preview.gutter ? " & n) == (line.verdict == lvWarned),
            "line " & n & " is not marked warned as the reader's verdict says: " & $line.verdict
          doAssert f.has("join.preview.gutter ! " & n) == (line.verdict == lvUnread),
            "line " & n & " is not marked unread as the reader's verdict says: " & $line.verdict
      doAssert f.has("join.preview.count:" & count),
        "wrong preview count " & $f.markNames("join.preview.count:")
      doAssert f.has("join.preview.proposed:Use " & $p.headerLines),
        "the proposed header rows are not said as the reader gives them"
    steps.add openImport()
    steps.add Step(name: "leave room for seven files and their lines", act: proc (f: FrameInfo) =
      let width = f.markOf("join").size.x
      let vp = igGetMainViewport()
      let pos = ImVec2_c(x: vp.WorkPos.x + 20, y: vp.WorkPos.y + 20)
      igSetWindowPos_Str("###join", pos, 0)
      igSetWindowSize_Str("###join", ImVec2_c(x: width, y: 920), 0),
      done: proc (f: FrameInfo): bool = f.markOf("join").size.y == 920)
    steps.add Step(name: "Add files...", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.add").centre), done: proc (f: FrameInfo): bool =
      result = f.has("join.select gone.s")
      if result:
        doAssert f.has("join.selected good.s"), "first added file was not selected")
    steps.add Step(name: "the first file is previewed with bands, its header row dimmed",
      act: proc (f: FrameInfo) = discard, done: proc (f: FrameInfo): bool =
      result = f.has("join.preview.line 7")
      if result:
        doAssert f.has("join.preview.band 7 easting"), "no band behind the easting"
        doAssert f.has("join.preview.band 7 line"), "no band behind the line"
        doAssert f.has("join.preview.dim 1"), "the header row is not dimmed"
        doAssert not f.has("join.preview.dim 7"), "a point line is dimmed"
        doAssert not f.has("join.preview.gutter ! 7") and not f.has("join.preview.gutter ! 8")
        doAssert f.has("join.preview.ruler") and f.has("join.preview.kind:SPS S")
        f.followsReader("All 6 record lines read with these columns.")
        for name in ["good.s", "bad.s", "land.dat", "land.txt", "titled.s", "named.x", "gone.s"]:
          let label = if name == "good.s": "v" else: ">"
          doAssert f.selector(name, label).len > 0, "wrong selector for " & name
        doAssert f.has("join.selected good.s"), "the first ticked row is not highlighted"
        p1Selector = f.selector("land.dat")
        let r = f.markOf("join.preview.band 7 easting")
        doAssert r.size.x > 0 and f.markOf("join.preview.band 7 line").pos.x < r.pos.x
        f.shot("preview-sps21.png"))
    steps.add Step(name: "unselected row reports its unread line", act: proc (
        f: FrameInfo) = discard,
      done: proc (f: FrameInfo): bool =
      let details = f.markNames("join.details bad.s ")
      result = details.len == 1 and "unread in preview: 1" in details[0]
      doAssert f.has("join.selected good.s"), "background preview took selection"
      let jobs = f.core.jobs.list
      doAssert jobs.allIt(it.spec.title != "Summarize good.s"), "duplicate selection"
      doAssert jobs.countIt(it.spec.title == "Summarize bad.s") <= 1, "repeated summary")
    proc summariesReady(f: FrameInfo): bool =
      f.core.jobs.active.len == 0
    proc checkUnselected(f: FrameInfo): bool =
      f.checkFooter("gone.s has no data line in its first 200 lines.")
      result = true
    steps.add Step(name: "finish the summaries", act: proc (f: FrameInfo) = discard,
      done: summariesReady)
    steps.add Step(name: "an unselected file has no data", act: proc (f: FrameInfo) = discard,
      done: checkUnselected)
    var wide = 0'f32
    steps.add Step(name: "the file table stays one line per row at 420 pixels",
      act: proc (f: FrameInfo) =
      wide = f.markOf("join").size.x
      igSetWindowSize_Str("###join", ImVec2_c(x: 420, y: 920), 0),
      done: proc (f: FrameInfo): bool =
      result = f.markOf("join").size.x == 420
      if result:
        let height = f.markOf(f.markNames("join.details bad.s ")[0]).size.y
        let line = igGetTextLineHeight()
        doAssert height == line, "420 px file row text height " & $height & " vs " & $line
        let delta = f.markOf("join.name bad.s").pos.y - f.markOf("join.name good.s").pos.y
        let pitch = line + 2 * igGetStyle().CellPadding.y
        doAssert delta == pitch, "420 px file row height " & $delta & " vs " & $pitch
        echo "tguijoin: 420 px file row text height ", height, ", row pitch ", delta)
    steps.add Step(name: "restore width for the preview", act: proc (f: FrameInfo) =
      igSetWindowSize_Str("###join", ImVec2_c(x: wide, y: 920), 0),
      done: proc (f: FrameInfo): bool = f.markOf("join").size.x == wide)
    var requestedBad = false
    steps.add Step(name: "a file with a bad line", minFrames: 1, act: proc (f: FrameInfo) =
      f.click(f.markOf("join.select bad.s").centre), done: proc (f: FrameInfo): bool =
      if not requestedBad and f.previewJob("bad.s") != NoJob:
        doAssert f.has("join.preview.reading") and not f.has("join.preview.line 7"),
          "the request frame shows the previous file's lines"
        doAssert f.has("join.selected bad.s") and not f.has("join.selected good.s") and
            f.markOf("join.selected bad.s").size.x > 0,
          "the row asking for the preview is not highlighted"
        requestedBad = true
      result = requestedBad and f.has("join.preview.line 8")
      if result:
        doAssert f.has("join.preview.gutter ! 8"), "the bad line lacks its ! mark"
        doAssert f.has("join.preview.under 8 easting"), "the failing field is not underlined"
        doAssert not f.has("join.preview.under 8 line"), "a field that reads is underlined"
        doAssert not f.has("join.preview.gutter ! 7"), "a line that reads is marked"
        f.followsReader("5 of all 6 record lines read with these columns;" &
          " 1 does not (first: line 8, Easting)."))
    var beforeHide = NoJob
    proc hidden(f: FrameInfo): bool =
      doAssert not f.has("join.preview.box"), "hidden lines still drawn"
      doAssert f.core.latestSurveyPreviewJob == beforeHide, "hidden preview started a job"
      doAssert f.markNames("join.selected ").len == 0, "hidden preview selected a row"
      let details = f.markNames("join.details bad.s ")
      result = details.len == 1 and "unread in preview: 1" in details[0]
    steps.add Step(name: "hide the bad file's lines", act: proc (f: FrameInfo) =
      doAssert f.selector("bad.s", "v").len > 0, "no toggle on the shown row"
      beforeHide = f.core.latestSurveyPreviewJob
      f.click(f.markOf("join.select bad.s").centre), done: hidden)
    steps.add Step(name: "close with lines hidden", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.close").centre), done: proc (f: FrameInfo): bool =
      not f.joinWindow.shown)
    steps.add openImport()
    steps.add Step(name: "reopening keeps lines hidden", act: proc (f: FrameInfo) = discard,
      done: hidden)
    steps.add Step(name: "an added file name shows its lines",
      act: proc (f: FrameInfo) =
      let name = f.markOf("join.added good.s")
      doAssert name.size.x > 0, "missing added name"
      f.click(name.centre), done: proc (f: FrameInfo): bool =
      doAssert f.has("join.selected good.s"), "added name did not select good.s"
      result = f.has("join.preview.line 7"))
    steps.add Step(name: "show the bad file with its arrow", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.select bad.s").centre), done: proc (f: FrameInfo): bool =
      f.has("join.preview.under 8 easting"))
    steps.add Step(name: "close while showing bad.s", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.close").centre), done: proc (f: FrameInfo): bool =
      not f.joinWindow.shown)
    steps.add openImport("good.s")
    steps.add Step(name: "show bad.s again", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.select bad.s").centre), done: proc (f: FrameInfo): bool =
      f.has("join.preview.under 8 easting"))
    steps.add Step(name: "show the bad line", act: proc (f: FrameInfo) = discard,
      done: proc (f: FrameInfo): bool =
      let underline = f.markOf("join.preview.under 8 easting")
      let box = f.markOf("join.preview.box")
      doAssert underline.pos.y + underline.size.y < box.pos.y + box.size.y,
        "the bad easting is below the preview"
      f.shot("preview-bad-line.png")
      result = true)
    steps.add Step(name: "a P1 named .dat previews as P1", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.select land.dat").centre), done: proc (f: FrameInfo): bool =
      result = f.has("join.preview.line 3")
      if result:
        doAssert f.has("join.preview.kind:SEG P1"), "the preview does not say SEG P1"
        doAssert f.core.latestSurveyPreview.get.lines[2].text == p1Text.splitLines[2],
          "the P1 line is not shown as it is in the file"
        doAssert f.markNames("join.preview.band ").len == 0 and
            not f.has("join.read as") and
            f.markNames("join.preview.count:").len == 0,
          "the P1 under a .dat name drew an SPS reading"
        doAssert f.markNames("join.preview.gutter ! ").len == 0 and
            f.markNames("join.preview.dim ").len == 0, "a P1 line carries an SPS verdict"
        doAssert f.has("join.columns:SEG P1 is read in the format's fixed columns; " &
          "they cannot be changed here."), "missing fixed columns note"
        doAssert f.markNames("join.column ").len == 0, "P1 showed column boxes"
        doAssert f.markNames("join.columns.back.").len == 0, "SEG P1 showed Back"
        f.shot("preview-p1-dat.png"))
    steps.add Step(name: "click the Kind cell to show a P1 file named .txt",
      act: proc (f: FrameInfo) =
      f.click(f.markOf("join.kind land.txt SEG P1").centre),
      done: proc (f: FrameInfo): bool =
      doAssert f.has("join.selected land.txt"), "Kind cell did not select land.txt"
      result = f.has("join.preview.line 3")
      if result:
        doAssert f.has("join.kind land.txt SEG P1"), "Add did not identify the P1 named .txt"
        doAssert f.has("join.preview.kind:SEG P1"), "the .txt P1 did not get a P1 preview")
    steps.add Step(name: "a title and a warned station", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.select titled.s").centre), done: proc (f: FrameInfo): bool =
      result = f.has("join.preview.line 4") and not f.has("join.preview.line 5")
      if result:
        # Read as Import reads it, with no header rows: the title is a station that does
        # not read, whatever header the reader proposes.
        doAssert f.has("join.preview.gutter ! 1"), "the unread title is not marked"
        doAssert f.has("join.preview.dim 2"), "the H record is not dimmed"
        doAssert f.has("join.preview.gutter ? 3"), "a warned station is not marked warned"
        doAssert f.has("join.preview.under 3 index"), "the warned field is not underlined"
        doAssert not f.has("join.preview.gutter ! 3"), "a warned station is marked unread"
        doAssert f.has("join.preview.gutter ! 4"), "a point without coordinates reads"
        doAssert f.has("join.header 0") and f.has("join.read as letter") and
          "SPS 2.1 (says H00)" in f.markNames("join.details titled.s ")[0],
          "the settings are not the ones the lines were read with"
        doAssert f.has("join.preview.proposed:Use 2"),
          "the proposed header rows are not said"
        doAssert f.has("join.preview.header note:1 line above the data is not a header record."),
          "the non-header line above the data was not counted"
        f.followsReader("1 of all 3 record lines read with these columns;" &
          " 2 do not (first: line 1, Easting).")
        doAssert f.has("join.header") and f.has("join.read as"), "missing reading controls"
        f.shot("preview-title.png"))
    var clicked = getMonoTime()
    steps.add Step(name: "accept the proposed header", minFrames: 1, act: proc (f: FrameInfo) =
      clicked = getMonoTime()
      f.click(f.markOf("join.preview.proposed:Use 2").centre), done: proc (f: FrameInfo): bool =
      doAssert f.has("join.preview.line 3"), "edit blanked lines"
      result = f.has("join.header 2") and f.has("join.preview.dim 1")
      if result:
        echo "tguijoin: Use 2 click to drawn lines, ms ", (getMonoTime() - clicked).inMilliseconds)
    steps.add Step(name: "open Read as", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.read as").centre), done: proc (f: FrameInfo): bool =
      f.has("join.read receivers"))
    var sawOldLines = false
    steps.add Step(name: "force receivers", minFrames: 1, act: proc (f: FrameInfo) =
      f.click(f.markOf("join.read receivers").centre), done: proc (f: FrameInfo): bool =
      result = false
      if f.has("join.read as receivers"):
        doAssert f.has("join.header 2"), "Read as discarded the header"
        doAssert f.has("join.preview.proposed:Use 2"), "missing proposal during edit"
        result = f.core.latestSurveyPreview.get.lines[2].recordType == 'R'
        if result:
          doAssert sawOldLines, "missed the reread"
          doAssert f.markNames("join.gate titled.s").len == 0, "forced SPS kind refused"
          doAssert f.has("join.proposal.disabled false"), "new proposal stayed disabled"
        else:
          sawOldLines = true
          doAssert f.has("join.proposal.disabled true"), "old proposal still enabled")
    steps.add Step(name: "edit Header rows", act: proc (f: FrameInfo) =
      let r = f.markOf("join.header")
      f.click(vec2(r.pos.x + 10, r.centre.y)), done: proc (f: FrameInfo): bool = f.typing)
    steps.add Step(name: "type a new count", act: proc (f: FrameInfo) =
      f.pressKey(skCtrl, true, {smCtrl})
      f.typeText("a")
      f.pressKey(skCtrl, false)
      f.typeText("1"), done: proc (f: FrameInfo): bool =
      result = f.has("join.header 1") and not f.has("join.preview.dim 2")
      if result:
        doAssert f.has("join.read as receivers"), "header edit lost Read as")
    steps.add Step(name: "remove the edited row", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.leave titled.s").centre), done: proc (f: FrameInfo): bool =
      result = not f.has("join.select titled.s")
      if result:
        doAssert f.core.importRow(JoinFile(path: titled)).choices.isNone, "removed row kept draft")
    var columns = specPointColumns(sps21)
    columns[pfEasting] = Columns()
    let invalid = initSpsChoices(pointColumns = some(columns))
    steps.add Step(name: "an unselected draft lacks easting", act: proc (f: FrameInfo) =
      f.apply(Command(kind: ckSurveyDraft, draftFile: JoinFile(path: gone, choices: some(
          invalid)))),
      done: proc (f: FrameInfo): bool =
      f.checkFooter("gone.s: Easting has no columns.")
      doAssert "Easting has no columns" in f.markNames("join.details gone.s ")[0],
        "the unselected row omitted its column problem"
      doAssert f.markNames("join.gate ").len == 1, "duplicate warning"
      result = true)
    steps.add Step(name: "Import stays off", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.run").centre), done: proc (f: FrameInfo): bool =
      doAssert not f.core.importing and f.core.joinReport.serial == 0, "blocked import started"
      result = true)
    steps.add Step(name: "restore the draft", act: proc (f: FrameInfo) =
      f.apply(Command(kind: ckSurveyDraft, draftFile: JoinFile(path: gone))),
      done: summariesReady)
    steps.add Step(name: "the preview warning returns", act: proc (f: FrameInfo) = discard,
      done: checkUnselected)
    steps.add Step(name: "SPS 1.0 relation fields", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.select named.x").centre), done: proc (f: FrameInfo): bool =
      result = f.has("join.preview.line 3") and not f.has("join.preview.line 4")
      if result:
        doAssert not f.has("join.preview.gutter ! 2"), "the relation with names is marked unread"
        doAssert f.has("join.preview.gutter ! 3"), "the relation with a missing name reads"
        f.followsReader("1 of all 2 record lines read with these columns;" &
          " 1 does not (first: line 3, Source line)."))
    steps.add Step(name: "hover a relation band", act: proc (f: FrameInfo) =
      f.moveMouse(f.markOf("join.preview.band 2 srcLine").centre),
      done: proc (f: FrameInfo): bool =
      doAssert f.markNames("join.preview.tip ") == @["join.preview.tip Source line, columns 14-29"],
        "the relation band did not name Source line"
      result = true)
    steps.add Step(name: "select Source line", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.column name srcLine").centre), done: proc (f: FrameInfo): bool =
      f.has("join.column selected srcLine"))
    steps.add Step(name: "set the relation start", act: proc (f: FrameInfo) =
      let band = f.markOf("join.preview.band 2 srcLine")
      f.click(vec2(band.pos.x + band.size.x * 1.5 / 16, band.centre.y)),
      done: proc (f: FrameInfo): bool =
      doAssert f.markOf("join.column box srcLine From 15").size.x > 0,
        "relation click missed Source line"
      result = f.core.latestSurveyPreviewReceived)
    steps.add Step(name: "a file that is gone says why", act: proc (f: FrameInfo) =
      removeFile(gone)
      f.click(f.markOf("join.select gone.s").centre), done: proc (f: FrameInfo): bool =
      result = f.has("join.preview.failed")
      if result: doAssert not f.has("join.preview.line 1"))
    var failedJob = NoJob
    steps.add Step(name: "hide the failed preview", act: proc (f: FrameInfo) =
      failedJob = f.previewJob("gone.s")
      f.click(f.markOf("join.select gone.s").centre), done: proc (f: FrameInfo): bool =
      f.selector("gone.s", ">").len > 0)
    steps.add Step(name: "reselecting a restored file submits a fresh preview",
      act: proc (f: FrameInfo) =
      writeFile(gone, readFile(good))
      f.click(f.markOf("join.select gone.s").centre), done: proc (f: FrameInfo): bool =
      doAssert f.previewJob("gone.s") != failedJob, "reselecting did not reread the file"
      if not f.has("join.preview.reading"):
        doAssert not f.has("join.preview.failed"), "the restored file still shows its error"
        result = f.has("join.preview.line 7"))
    var otherJob = NoJob
    steps.add Step(name: "leave the selected row's result alone", act: proc (f: FrameInfo) =
      otherJob = f.ui.core.requestSurveyPreview(bad, fkSpsSource), done: proc (f: FrameInfo): bool =
      result = f.core.jobs.info(otherJob).get.state == jsDone and
        f.core.latestSurveyPreview.isSome
      if result:
        doAssert f.has("join.preview.reading") and not f.has("join.preview.line 7"),
          "the selected row shows another request's result")
    proc hasSummary(f: FrameInfo): bool =
      f.core.jobs.list.anyIt(it.spec.title.startsWith("Summarize ") and
        f.core.previewSummary(it.id) != PreviewSummary())
    proc closed(f: FrameInfo): bool =
      result = not f.joinWindow.shown
      if result:
        doAssert not f.hasSummary(), "closed window kept summaries"
    var running = NoJob
    steps.add Step(name: "hold a background read", act: proc (f: FrameInfo) =
      faultyfs.install()
      fault(gone, fkHang, {foRead})
      f.click(f.markOf("join.select good.s").centre), done: proc (f: FrameInfo): bool =
      for job in f.core.jobs.list:
        if job.spec.title == "Summarize gone.s" and job.state == jsRunning:
          running = job.id
      result = running != NoJob and hung() > 0 and f.hasSummary())
    steps.add Step(name: "close the preview", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.close").centre), done: proc (f: FrameInfo): bool =
      result = not f.joinWindow.shown
      if result:
        let cancelled = f.core.jobs.info(running).get.cancelRequested
        faultyfs.release(gone)
        setFsHook(nil)
        setIoHook(nil)
        doAssert cancelled, "Close left a summary running"
        doAssert f.closed())
    steps.add openImport()
    steps.add Step(name: "wait for background readings", act: proc (f: FrameInfo) = discard,
      done: hasSummary)
    steps.add Step(name: "close from the title bar", act: proc (f: FrameInfo) =
      let win = f.markOf("join")
      let inset = f.markOf("join.close").size.y / 2
      f.click(vec2(win.pos.x + win.size.x - inset, win.pos.y + inset)), done: closed)
    steps.add openImport()
    steps.add Step(name: "read rows again", act: proc (f: FrameInfo) = discard, done: hasSummary)
    steps.add Step(name: "View > Grids", act: proc (f: FrameInfo) = discard,
      done: viewReady("Grids", "menu.window.join"))
    steps.add Step(name: "hide Imported Survey", act: proc (f: FrameInfo) =
      f.click(f.markOf("menu.window.join").centre), done: closed)
    steps.add openImport()
    steps.add Step(name: "opening again previews the first file", act: proc (f: FrameInfo) =
      discard, done: proc (f: FrameInfo): bool =
      f.has("join.preview.line 7") and not f.has("join.preview.gutter ! 8"))
    steps.add Step(name: "the selector ID survives removing a preceding row",
      act: proc (f: FrameInfo) = f.click(f.markOf("join.leave bad.s").centre),
      done: proc (f: FrameInfo): bool =
      result = not f.has("join.select bad.s")
      if result:
        doAssert f.selector("land.dat") == p1Selector, "removing a row changed the selector ID")
    drive(steps, @[], fx.dir, dialogs = answer)
    echo "tguijoin: preview drawn, ", steps.len, " steps"

proc previewHeldChoices() =
  withFixtures fx:
    let path = fx.dir / "held.r"
    let source = fx.surveySps().s
    var station = initSpsPoint(pkReceiver)
    (station.line, station.point, station.index, station.easting, station.northing) =
      (1.0, 2.0, 1, 300000.0, 5000000.0)
    let hdr = SpsHeader(code: "00", description: "SPS format version num.", data: "SPS 2.1;")
    doAssert writeSps(SpsFile(headers: @[hdr], points: @[station]), path).len == 0
    var rows = readFile(path).splitLines
    rows.insert(rows[1], 2) # A positioned row falls inside the saved header.
    rows[2][0] = 'H' # The forced reader also takes a receiver starting with H.
    writeFile(path, rows.join("\n"))
    let choices = some(initSpsChoices(revision = sps21, headerLines = 2, readAs = sraReceivers))
    var steps: seq[Step]
    steps.add Step(name: "open the default project", act: proc (f: FrameInfo) = discard,
      done: proc (f: FrameInfo): bool = f.core.inProject and f.core.recordsReady)
    steps.add Step(name: "hold the original with saved choices", act: proc (f: FrameInfo) =
      f.apply(Command(kind: ckJoin, joinFiles: @[JoinFile(path: path, choices: choices),
        JoinFile(path: source)],
        joinUnits: JoinUnits(survey: suMetres))), done: proc (f: FrameInfo): bool =
      f.core.joinReport.outcome == joMapOnly and f.core.survey.layers.len > 0)
    steps.add openImport()
    steps.add Step(name: "saved choices label the held preview", act: proc (f: FrameInfo) = discard,
      done: proc (f: FrameInfo): bool =
      result = f.markOf("join.preview.line 3").size.x > 0
      if result:
        doAssert "SPS 2.1 (saved)" in f.markNames("join.details held.r ")[0]
        doAssert f.markOf("join.selected held.r").size.x > 0,
          "the held file's selector is not highlighted"
        doAssert f.markOf("join.preview.dim 2").size.x > 0, "the saved header count was ignored"
        doAssert f.markOf("join.preview.band 3 easting").size.x > 0, "forced receiver lost its band"
        doAssert f.markOf("join.preview.dim 3").size.x == 0, "forced receiver dimmed as a header"
        doAssert f.markOf("join.header 2").size.x > 0 and
          f.markOf("join.read as receivers").size.x > 0, "the saved settings look detected")
    let draft = initSpsChoices(headerLines = 2, readAs = sraReceivers)
    steps.add Step(name: "change the saved reading", act: proc (f: FrameInfo) =
      f.apply(Command(kind: ckSurveyDraft, draftFile: JoinFile(path: path, choices: some(draft)))),
      done: proc (f: FrameInfo): bool =
      f.core.importRow(JoinFile(path: path)).choices == some(draft))
    steps.add Step(name: "hide the first ticked file", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.select held.r").centre), done: proc (f: FrameInfo): bool =
      doAssert f.markNames("join.selected ").len == 0, "first ticked file reopened"
      result = f.markNames("join.selector held.r > ").len == 1)
    var initialSerial = 0
    steps.add Step(name: "import with lines hidden", act: proc (f: FrameInfo) =
      initialSerial = f.core.joinReport.serial
      f.click(f.markOf("join.run").centre), done: proc (f: FrameInfo): bool =
      doAssert f.markNames("join.selected ").len == 0, "Import opened the preview"
      result = f.core.joinReport.serial > initialSerial and not f.core.importing
      if result:
        let layer = f.core.survey.findFile(path)
        doAssert layer >= 0 and f.core.survey.layers[layer].spsChoices == draft,
          "hidden file lost its choices")
    steps.add Step(name: "the loaded file name opens its valid preview", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.name held.r").centre), done: proc (f: FrameInfo): bool =
      f.markOf("join.preview.line 3").size.x > 0)
    var columns = specPointColumns(sps21)
    columns[pfNorthing] = Columns()
    let bad = some(initSpsChoices(pointColumns = some(columns)))
    steps.add Step(name: "invalid columns on the loaded row", act: proc (f: FrameInfo) =
      f.apply(Command(kind: ckSurveyDraft, draftFile: JoinFile(path: path, choices: bad))),
      done: proc (f: FrameInfo): bool =
      f.checkFooter("held.r: Northing has no columns.")
      result = true)
    steps.add Step(name: "hide the loaded file's lines", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.select held.r").centre),
      done: proc (f: FrameInfo): bool = f.markNames("join.selected ").len == 0)
    steps.add Step(name: "a loaded file name shows its lines and leaves it ticked",
      act: proc (f: FrameInfo) =
      f.click(f.markOf("join.name held.r").centre),
      done: proc (f: FrameInfo): bool =
      f.checkFooter("held.r: Northing has no columns.")
      result = f.markOf("join.selected held.r").size.x > 0)
    steps.add Step(name: "the tick box unticks the loaded row", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.survey held.r").centre),
      done: proc (f: FrameInfo): bool =
      doAssert f.markNames("join.gate ").len == 0, "unticked draft checked"
      doAssert f.markOf("join.selected held.r").size.x > 0, "tick box changed the preview"
      result = true)
    steps.add Step(name: "close with held.r unticked", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.close").centre), done: proc (f: FrameInfo): bool =
      not f.joinWindow.shown)
    steps.add openImport(source.extractFilename)
    steps.add Step(name: "replace the survey with the ticked sources", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.overwrite").centre), done: proc (f: FrameInfo): bool =
      f.markOf("join.replacement").size.x > 0)
    steps.add Step(name: "import without held.r", act: proc (f: FrameInfo) =
      initialSerial = f.core.joinReport.serial
      f.click(f.markOf("join.run").centre), done: proc (f: FrameInfo): bool =
      result = f.core.joinReport.serial > initialSerial and not f.core.importing
      if result:
        doAssert f.core.joinReport.outcome == joMapOnly and
          f.core.project.doc.store.sources == Shots and f.core.project.doc.store.receivers == 0,
          "Import kept held.r")
    drive(steps, @[], fx.dir, persist = true)

proc previewChildren(win: ptr ImGuiWindow): tuple[columns, lines: ptr ImGuiWindow] =
  let children = win.DC.ChildWindows
  doAssert children.Size == 2, "expected Columns and lines"
  let windows = cast[ptr UncheckedArray[ptr ImGuiWindow]](children.Data)
  result = (windows[0], windows[1])

proc previewHeight() =
  withFixtures fx:
    let survey = fx.surveySps()
    let source = readFile(survey.s).splitLines()
    var unread = source[1]
    unread[46 ..< 55] = "4X1234.5 "
    writeFile(survey.s, source[0] & "\n" & repeat(source[1] & "\n", 14) & "S1\n" &
      unread & "\n" & repeat(source[1] & "\n", 85))
    let dialogs = proc (kind: DialogKind; location: string): seq[string] =
      if kind == dkJoinFiles: @[survey.s, survey.r, survey.x] else: @[]
    var first: Rect
    var firstCount = 0
    var firstLine = ""
    var goodCount = ""
    var failures: seq[string] = @[]
    proc checkRows(f: FrameInfo) =
      let box = f.markOf("join.preview.box")
      let win = igFindWindowByName("###join")
      let child = previewChildren(win.DC.ChildWindows.Data[]).lines
      let clipBottom = (child.InnerClipRect.Max.y - igGetMainViewport().Pos.y) *
        igGetIO_Nil().DisplayFramebufferScale.y
      for name in f.markNames("join.preview.line "):
        let row = f.markOf(name)
        if row.pos.y < clipBottom and row.pos.y + row.size.y > clipBottom:
          failures.add "a preview line is cut at the bottom of the box"
          break
      doAssert box.size.y > 0
    let steps = @[openImport(),
      Step(name: "add three survey files", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.add").centre), done: proc (f: FrameInfo): bool =
      f.markNames("join.added ").len == 3),
      Step(name: "preview at the first size", act: proc (f: FrameInfo) = discard,
        done: proc (f: FrameInfo): bool =
      result = f.markOf("join.preview.line 1").size.x > 0
      if result:
        first = f.markOf("join")
        firstCount = f.markNames("join.preview.line ").len
        let font = igGetStyle().FontSizeBase
        let options = f.markOf("join.line options")
        let run = f.markOf("join.run")
        if first.size != vec2(floor(72 * font), floor(50 * font)):
          failures.add "Import survey does not start at 72x50 font-size units"
        if options.size.y <= 0 or options.pos.y + options.size.y > run.pos.y:
          failures.add "Line names and channels is clipped above Import at the first size"
        let label = f.markOf("join.read as label")
        let combo = f.markOf("join.read as")
        if label.size.x == 0 or label.pos.x + label.size.x > combo.pos.x or
            f.markNames("join.preview.settings:").len > 0:
          failures.add "Read as must precede its box and leave the revision in the file row"
        doAssert f.markOf("join.columns.back.disabled true").size.x > 0,
          "Back must be dimmed for specification columns and detected header rows"
        f.checkRows()),
      Step(name: "make Import survey taller", act: proc (f: FrameInfo) =
      igSetWindowSize_Str("###join", ImVec2_c(x: first.size.x, y: first.size.y + 80), 0),
      done: proc (f: FrameInfo): bool =
      result = f.markOf("join").size.y > first.size.y
      if result:
        let lines = f.markNames("join.preview.line ")
        if lines.len <= firstCount:
          failures.add "a taller Import survey window does not draw more lines"
        firstLine = lines[0]
        f.checkRows()),
      Step(name: "show line 15", act: proc (f: FrameInfo) =
        igSetWindowSize_Str("###join", ImVec2_c(x: first.size.x, y: 960), 0),
        done: proc (f: FrameInfo): bool =
        result = f.markOf("join.preview.band 15 easting").size.x > 0
        if result:
          doAssert f.markOf("join.columns.title Columns (line 2)").size.x > 0,
            "Columns did not start at the first data line"),
      Step(name: "hover column 50 of line 15", act: proc (f: FrameInfo) =
        let east = f.markOf("join.preview.band 15 easting")
        f.moveMouse(vec2(east.pos.x + east.size.x * 3.5 / 9, east.centre.y)),
        done: proc (f: FrameInfo): bool =
        doAssert f.markOf("join.columns.title Columns (line 2)").size.x > 0,
          "hover picked a line without a click"
        for field in SpsPointField:
          let colour = $u32(f.theme.series[ord(field) mod 8].withAlpha(80))
          let key = $field & " " & colour
          if f.markOf("join.column chip " & key).size.x <= 0 or
              f.markOf("join.preview.colour 15 " & key).size.x <= 0:
            failures.add "chip and band must share the series colour for " & $field
        if f.markNames("join.preview.tip ") != @["join.preview.tip Easting, columns 47-55"]:
          failures.add "column 50 did not name Easting and its columns"
        result = true),
      Step(name: "hover unread Easting", act: proc (f: FrameInfo) =
        f.moveMouse(f.markOf("join.preview.band 17 easting").centre),
        done: proc (f: FrameInfo): bool =
        let problem = f.core.latestSurveyPreview.get.lines[16][pfEasting].problem
        if f.markNames("join.preview.tip ") !=
            @["join.preview.tip Easting, columns 47-55\n" & problem]:
          failures.add "the band tip lost line 17's Easting problem"
        result = true),
      Step(name: "click unread line 17", act: proc (f: FrameInfo) =
        let line = f.markOf("join.preview.gutter ! 17")
        doAssert line.size.x > 0, "line 17 is not visible as unread"
        f.click(vec2(line.pos.x + 6, line.centre.y)), done: proc (f: FrameInfo): bool =
        doAssert f.markOf("join.columns.title Columns (line 17)").size.x > 0,
          "the Columns title does not name line 17"
        doAssert f.markOf("join.preview.picked 17").size.x > 0, "line 17 is not marked"
        doAssert f.markOf("join.column value easting 4X1234.5").size.x > 0,
          "Easting does not show the unread text from line 17"
        let east = f.core.latestSurveyPreview.get.lines[16][pfEasting]
        doAssert east.problem.len > 0 and
          f.markOf("join.column reason easting " & east.problem).size.x > 0,
          "Easting does not say why its value is unread"
        result = true),
      Step(name: "click a header", act: proc (f: FrameInfo) =
        let line = f.markOf("join.preview.dim 1")
        f.click(vec2(line.pos.x + 6, line.centre.y)), done: proc (f: FrameInfo): bool =
        doAssert f.markOf("join.columns.title Columns (line 17)").size.x > 0,
          "clicking a header replaced the picked record"
        result = true),
      Step(name: "edit Easting From", act: proc (f: FrameInfo) =
        let box = f.markOf("join.column easting From")
        doAssert box.size.x > 0, "missing Easting From"
        doAssert box.pos.x < f.markOf("join.preview.box").pos.x
        f.click(box.centre), done: proc (f: FrameInfo): bool = f.typing),
      Step(name: "type 48", minFrames: 4, act: proc (f: FrameInfo) =
        f.typeText("48"), done: proc (f: FrameInfo): bool =
        doAssert f.core.latestSurveyPreviewOptions.pointColumns.isNone,
          "typing changed columns before leaving"
        result = true),
      Step(name: "accept Easting From", act: proc (f: FrameInfo) =
        f.pressKey(skEnter, true)
        f.pressKey(skEnter, false), done: proc (f: FrameInfo): bool =
        let details = f.markNames("join.details survey.s ")
        result = details.len == 1 and "columns: CHANGED (1)" in details[0] and
          f.core.latestSurveyPreviewReceived
        if result:
          doAssert f.markOf("join.columns.back.disabled false").size.x > 0,
            "Back must be enabled after a range edit"
          let east = f.markOf("join.preview.band 15 easting")
          let north = f.markOf("join.preview.band 15 northing")
          doAssert east.size.x > 0, "line 15 disappeared after editing"
          doAssert abs(east.pos.x - (north.pos.x -
            8 * north.size.x / 10)) < 1, "Easting does not start at column 48"
          doAssert f.markOf("join.columns.title Columns (line 17)").size.x > 0,
            "editing Easting lost the picked line"),
      Step(name: "open Read as after typing a range", act: proc (f: FrameInfo) =
        f.click(f.markOf("join.read as").centre), done: proc (f: FrameInfo): bool =
        f.markOf("join.read receivers").size.x > 0),
      Step(name: "force Receivers after typing a range", act: proc (f: FrameInfo) =
        f.click(f.markOf("join.read receivers").centre), done: proc (f: FrameInfo): bool =
        result = f.markOf("join.read as receivers").size.x > 0 and
            f.core.latestSurveyPreviewReceived
        if result:
          let saved = f.core.importRow(JoinFile(path: survey.s)).choices.get
          doAssert saved.revision == sps21 and
            saved.pointColumns.get[pfEasting] == Columns(first: 48, last: 55),
            "Read as lost the saved revision or changed range"
          doAssert f.core.latestSurveyPreviewOptions.pointColumns == saved.pointColumns
          doAssert "SPS 2.1 (saved)" in f.markNames("join.details survey.s ")[0]
          goodCount = f.core.latestSurveyPreview.get.previewCount
          doAssert f.markOf("join.preview.count:" & goodCount).size.x > 0,
            "the current reading was labelled as previous"),
      Step(name: "edit Easting To", act: proc (f: FrameInfo) =
        f.click(f.markOf("join.column easting To").centre),
        done: proc (f: FrameInfo): bool = f.typing),
      Step(name: "overlap Easting and Northing", act: proc (f: FrameInfo) =
        f.typeText("56"), done: proc (f: FrameInfo): bool = true),
      Step(name: "click away from To", act: proc (f: FrameInfo) =
        f.click(f.markOf("join.preview.box").centre), done: proc (f: FrameInfo): bool =
        const Sentence = "Easting (48-56) and Northing (56-65) overlap"
        result = f.core.latestSurveyPreviewOptions.pointColumns.get[pfEasting].last == 56
        if result:
          doAssert f.markOf("join.columns.problem " & Sentence).size.x > 0,
            "overlap missing under Columns"
          for field in ["easting", "northing"]:
            for side in ["From", "To"]:
              doAssert f.markOf("join.column error " & field & " " & side).size.x > 0,
                field & " " & side & " did not use the error colour"
          doAssert f.markNames("join.column error ").len == 4, "unaffected boxes coloured"
          doAssert f.markOf("join.preview.band 15 easting").size.x > 0,
            "overlap hid the last reading"
          doAssert f.markOf("join.preview.count:Previous reading: " & goodCount).size.x > 0,
            "the held count did not identify the previous reading"
          doAssert f.markOf("join.proposal.disabled true").size.x > 0,
            "overlap enabled the old proposal"
          doAssert Sentence in f.markNames("join.details survey.s ")[0], "row omitted the overlap"
          f.checkFooter("survey.s: " & Sentence & ".")),
      Step(name: "hover the last readable range", act: proc (f: FrameInfo) =
        f.moveMouse(f.markOf("join.preview.band 15 easting").centre),
        done: proc (f: FrameInfo): bool =
        doAssert f.markNames("join.preview.tip ") == @["join.preview.tip Easting, columns 48-55"],
          "held tip lost the last readable Easting range"
        result = true),
      Step(name: "correct Easting To", act: proc (f: FrameInfo) =
        f.click(f.markOf("join.column easting To").centre),
        done: proc (f: FrameInfo): bool = f.typing),
      Step(name: "restore To", act: proc (f: FrameInfo) =
        f.typeText("55"), done: proc (f: FrameInfo): bool = true),
      Step(name: "tab out of To", act: proc (f: FrameInfo) =
        f.pressKey(skTab, true)
        f.pressKey(skTab, false), done: proc (f: FrameInfo): bool =
        f.core.latestSurveyPreviewReceived and f.markNames("join.column error ").len == 0),
      Step(name: "retype the standard Easting start", act: proc (f: FrameInfo) =
        f.click(f.markOf("join.column easting From").centre),
        done: proc (f: FrameInfo): bool = f.typing),
      Step(name: "restore column 47", act: proc (f: FrameInfo) =
        f.typeText("47"), done: proc (f: FrameInfo): bool = true),
      Step(name: "commit the standard start", act: proc (f: FrameInfo) =
        f.pressKey(skEnter, true)
        f.pressKey(skEnter, false), done: proc (f: FrameInfo): bool =
        let opts = f.core.latestSurveyPreviewOptions
        result = f.core.latestSurveyPreviewReceived and
          opts.pointColumns == some(specPointColumns(sps21))
        if result:
          doAssert f.markOf("join.columns.back.disabled true").size.x > 0,
            "Back stayed enabled for an explicit specification map"),
      Step(name: "show line 15 before selecting", act: proc (f: FrameInfo) =
        f.click(f.markOf("join.preview.band 15 easting").centre), done: proc (f: FrameInfo): bool =
        doAssert f.markOf("join.preview.picked 15").size.x > 0 and
          f.core.latestSurveyPreviewOptions.pointColumns == some(specPointColumns(sps21)),
          "click before selection changed a range"
        result = true),
      Step(name: "select Easting", act: proc (f: FrameInfo) =
        let name = f.markOf("join.column name easting")
        doAssert name.size.x > 0, "missing selectable Easting name"
        f.click(name.centre), done: proc (f: FrameInfo): bool =
        doAssert f.markOf("join.column selected easting").size.x > 0, "Easting was not selected"
        result = true),
      Step(name: "pick column 48 on line 17", act: proc (f: FrameInfo) =
        let east = f.markOf("join.preview.band 17 easting")
        f.click(vec2(east.pos.x + east.size.x / 6, east.centre.y)),
        done: proc (f: FrameInfo): bool =
        doAssert f.markOf("join.column box easting From 48").size.x > 0, "From did not read 48"
        doAssert f.markOf("join.column box easting To 55").size.x > 0, "click changed To"
        doAssert f.markOf("join.preview.picked 17").size.x > 0 and
          f.markOf("join.columns.title Columns (line 17)").size.x > 0, "click lost line 17"
        result = f.core.latestSurveyPreviewReceived
        if result:
          let east = f.markOf("join.preview.band 17 easting")
          let north = f.markOf("join.preview.band 17 northing")
          doAssert abs(east.pos.x - (north.pos.x - 0.8 * north.size.x)) < 1,
            "click did not move the band to 48"),
      Step(name: "pick the gutter", act: proc (f: FrameInfo) =
        let line = f.markOf("join.preview.line 17")
        f.click(vec2(line.pos.x + 6, line.centre.y)), done: proc (f: FrameInfo): bool =
        doAssert f.markOf("join.column box easting From 48").size.x > 0, "gutter changed From"
        result = true),
      Step(name: "click beyond a short line", act: proc (f: FrameInfo) =
        let line = f.markOf("join.preview.line 16")
        f.click(vec2(line.pos.x + line.size.x + 20, line.centre.y)),
        done: proc (f: FrameInfo): bool =
        doAssert f.markOf("join.column box easting From 48").size.x > 0, "past end changed From"
        result = true),
      Step(name: "pick column 56 past To", act: proc (f: FrameInfo) =
        let north = f.markOf("join.preview.band 15 northing")
        f.click(vec2(north.pos.x + north.size.x / 20, north.centre.y)),
        done: proc (f: FrameInfo): bool =
        doAssert f.markOf("join.columns.problem Easting: from 56 is after to 55").size.x > 0,
          "invalid click was not explained"
        doAssert f.markOf("join.preview.picked 15").size.x > 0 and
          f.markOf("join.preview.band 15 easting").size.x > 0, "invalid click lost the reading"
        result = true),
      Step(name: "restore From by clicking", act: proc (f: FrameInfo) =
        let east = f.markOf("join.preview.band 15 easting")
        f.click(vec2(east.pos.x - east.size.x / 16, east.centre.y)),
        done: proc (f: FrameInfo): bool =
        f.core.latestSurveyPreviewReceived and
          f.core.latestSurveyPreviewOptions.pointColumns == some(specPointColumns(sps21))),
      Step(name: "focus outside Columns", act: proc (f: FrameInfo) =
        igSetWindowFocus_Str("###join"), done: proc (f: FrameInfo): bool = true),
      Step(name: "Escape outside Columns keeps the target", act: proc (f: FrameInfo) =
        f.pressKey(skEscape, true)
        f.pressKey(skEscape, false), done: proc (f: FrameInfo): bool =
        doAssert f.markOf("join.column selected easting").size.x > 0,
          "Escape outside Columns cleared the selection"
        result = true),
      Step(name: "focus Columns again by selecting Northing", act: proc (f: FrameInfo) =
        f.click(f.markOf("join.column name northing").centre), done: proc (f: FrameInfo): bool =
        doAssert f.markOf("join.column selected northing").size.x > 0,
          "Columns did not select Northing"
        result = true),
      Step(name: "clear with Escape", act: proc (f: FrameInfo) =
        f.pressKey(skEscape, true)
        f.pressKey(skEscape, false), done: proc (f: FrameInfo): bool =
        doAssert f.markNames("join.column selected ").len == 0, "Escape left a selection"
        result = true),
      Step(name: "pick without a field", act: proc (f: FrameInfo) =
        f.click(f.markOf("join.preview.band 17 easting").centre), done: proc (f: FrameInfo): bool =
        doAssert f.markOf("join.preview.picked 17").size.x > 0 and
          f.core.latestSurveyPreviewOptions.pointColumns == some(specPointColumns(sps21)),
          "unselected click must only show the line"
        result = true),
      Step(name: "select again", act: proc (f: FrameInfo) =
        f.click(f.markOf("join.column name easting").centre), done: proc (f: FrameInfo): bool =
        f.markOf("join.column selected easting").size.x > 0),
      Step(name: "toggle off", act: proc (f: FrameInfo) =
        f.click(f.markOf("join.column name easting").centre), done: proc (f: FrameInfo): bool =
        doAssert f.markNames("join.column selected ").len == 0, "second click left a selection"
        result = true),
      Step(name: "select Easting before changing files", act: proc (f: FrameInfo) =
        f.click(f.markOf("join.column name easting").centre),
        done: proc (f: FrameInfo): bool = f.markOf("join.column selected easting").size.x > 0),
      Step(name: "show the receiver file", act: proc (f: FrameInfo) =
        f.click(f.markOf("join.name survey.r").centre), done: proc (f: FrameInfo): bool =
        result = f.markOf("join.selected survey.r").size.x > 0 and
          f.markOf("join.column name easting").size.x > 0
        if result:
          doAssert f.markNames("join.column selected ").len == 0,
            "changing survey files kept the selected field"),
      Step(name: "return to the source file", act: proc (f: FrameInfo) =
        f.click(f.markOf("join.name survey.s").centre), done: proc (f: FrameInfo): bool =
        f.markOf("join.selected survey.s").size.x > 0 and
          f.markOf("join.preview.band 17 easting").size.x > 0),
      Step(name: "point into the lines box", act: proc (f: FrameInfo) =
      f.moveMouse(f.markOf("join.preview.box").centre),
      done: proc (f: FrameInfo): bool = true),
      Step(name: "wheel down in the lines box", act: proc (f: FrameInfo) =
      f.scrollWheel(f.markOf("join.preview.box").centre, -6),
      done: proc (f: FrameInfo): bool =
      let lines = f.markNames("join.preview.line ")
      result = lines.len > 0 and lines[0] != firstLine
      if result:
        let box = f.markOf("join.preview.box")
        let ruler = f.markOf("join.preview.ruler")
        if ruler.size.y <= 0 or ruler.pos.y < box.pos.y or
            ruler.pos.y + ruler.size.y > box.pos.y + box.size.y:
          failures.add "the ruler left the preview box after wheel scrolling"
        f.checkRows()),
      Step(name: "wheel to the last line", act: proc (f: FrameInfo) =
        f.scrollWheel(f.markOf("join.preview.box").centre, -100),
        done: proc (f: FrameInfo): bool =
        result = f.markOf("join.preview.line 102").size.x > 0
        if result: f.checkRows()),
      Step(name: "click the last line after scrolling", act: proc (f: FrameInfo) =
        let line = f.markOf("join.preview.line 102")
        f.click(vec2(line.pos.x + 6, line.centre.y)), done: proc (f: FrameInfo): bool =
        doAssert f.markOf("join.columns.title Columns (line 102)").size.x > 0,
          "clicking a scrolled row chose a different line"
        result = true),
      Step(name: "click the pinned ruler", act: proc (f: FrameInfo) =
        let ruler = f.markOf("join.preview.ruler")
        f.click(vec2(ruler.pos.x + 6, ruler.centre.y)), done: proc (f: FrameInfo): bool =
        doAssert f.markOf("join.columns.title Columns (line 102)").size.x > 0,
          "clicking the ruler changed the picked line"
        result = true),
      Step(name: "make the picked line a header", act: proc (f: FrameInfo) =
        let opts = f.core.latestSurveyPreviewOptions
        let choices = initSpsChoices(opts.revision, opts.pointColumns, opts.relationColumns,
          headerLines = 102, readAs = opts.readAs)
        f.apply(Command(kind: ckSurveyDraft,
          draftFile: JoinFile(path: survey.s, choices: some(choices)))),
        done: proc (f: FrameInfo): bool =
        result = f.core.latestSurveyPreviewReceived and
          f.markOf("join.header 102").size.x > 0
        if result:
          doAssert f.markOf("join.columns.title Columns").size.x > 0,
            "a header stayed picked when no data remained"),
      Step(name: "go back to the specification", act: proc (f: FrameInfo) =
        let back = f.markOf("join.columns.back.disabled false")
        doAssert back.size.x > 0, "Back is missing after changing the reading"
        f.click(back.centre), done: proc (f: FrameInfo): bool =
        let opts = f.core.latestSurveyPreviewOptions
        result = f.core.latestSurveyPreviewReceived and opts.headerLines == 0 and
          opts.pointColumns.isNone
        if result:
          doAssert "columns: specification" in f.markNames("join.details survey.s ")[0],
            "the file row still reports changed columns after Back"
          doAssert f.markOf("join.columns.back.disabled true").size.x > 0,
            "Back stayed enabled after restoring specification columns and detected headers"
          doAssert f.markOf("join.read as receivers").size.x > 0, "Back changed Read as"
          doAssert f.markOf("join.columns.title Columns (line 2)").size.x > 0,
            "the discarded pick reappeared when data returned"),
      Step(name: "edit header rows only", act: proc (f: FrameInfo) =
        let opts = f.core.latestSurveyPreviewOptions
        let choices = initSpsChoices(opts.revision, headerLines = 1, readAs = opts.readAs)
        f.apply(Command(kind: ckSurveyDraft,
          draftFile: JoinFile(path: survey.s, choices: some(choices)))),
        done: proc (f: FrameInfo): bool =
        result = f.core.latestSurveyPreviewReceived and f.markOf("join.header 1").size.x > 0
        if result:
          doAssert f.markOf("join.columns.back.disabled false").size.x > 0,
            "Back must be enabled after a header-only edit"),
      Step(name: "make Import survey shorter than its contents", act: proc (f: FrameInfo) =
        igSetWindowSize_Str("###join", ImVec2_c(x: first.size.x, y: 370), 0),
        done: proc (f: FrameInfo): bool =
        result = f.markOf("join").size.y == 370
        if result and f.markNames("join.preview.line ").len != 1:
          failures.add "a short window does not leave one whole preview row")]
    drive(steps, @[fx.stationsSegd()], fx.dir, size = (1600, 1000), dialogs = dialogs)
    doAssert failures.len == 0, failures.join("\n")

proc previewCells() =
  let ctx = igCreateContext(nil)
  defer: igDestroyContext(ctx)
  let io = igGetIO_Nil()
  io.IniFilename = nil
  io.DisplaySize = ImVec2_c(x: 1600, y: 900)
  io.BackendFlags = ImGui_BackendFlags_RendererHasTextures.cint
  var faces: Fonts
  var log: Messages
  let assets = currentSourcePath().parentDir.parentDir / "assets" / "fonts"
  faces.load(EverforestDark, [assets], log)
  doAssert faces.files[frMono].len > 0
  igGetStyle().FontSizeBase = DefaultMetrics.fontSize
  for n in [1, 2]:
    igNewFrame()
    faces.push(frMono)
    let cell = ImFont_CalcTextSizeA(igGetFont(), igGetFontSize(), high(float32), 0,
      "0", nil, nil).x
    faces.pop()
    let style = igGetStyle()
    # Eighty columns plus six gutter cells, with padding in both windows and
    # room for half a scrollbar. It fits one row until there is more to scroll.
    let width = floor(ColumnsWidth * igGetFontSize()) + style.ItemSpacing.x +
      ceil(86 * cell + 4 * style.WindowPadding.x + style.ScrollbarSize / 2)
    igSetNextWindowSize(ImVec2_c(x: width, y: 500), 0)
    discard igBegin("Preview scrollbars", nil, ImGui_WindowFlags_NoScrollbar.cint)
    let p = previewSps(repeat("H00 SPS format version num.     SPS 2.1;\n", n), SpsOptions())
    doAssert p.lines.len == n
    var marks: Marks
    var pick: ColumnPick
    discard drawSurveyPreview("survey.r", fkSpsReceiver, some(p), "", "", SpsOptions(),
      true, 1000, faces, EverforestDark, marks, pick)
    let child = previewChildren(igGetCurrentWindow()).lines
    doAssert child.ScrollbarX == (n == 2),
      "the horizontal scrollbar must account for the width taken by vertical scrolling"
    igEnd()
    igRender()
  block wideRelation:
    # The reader limits ranges to 80. Supply wider geometry directly and leave the
    # record letter unset so the hover must use the reader's line kind.
    var line = SpsPreviewLine(number: 1, kind: slRelation, verdict: lvData,
      text: repeat('1', 160), fields: newSeq[SpsPreviewField](ord(high(SpsRelationField)) + 1))
    line.fields[ord(rfSrcLine)] = SpsPreviewField(name: "srcLine",
      columns: Columns(first: 101, last: 108))
    let p = SpsPreview(revision: sps21, lines: @[line])
    var pick: ColumnPick
    var columns = specRelationColumns(sps21)
    columns[rfSrcLine] = Columns(first: 101, last: 108)
    let opts = SpsOptions(revision: sps21, relationColumns: some(columns))
    for frame in 0..11:
      igNewFrame()
      igSetNextWindowSize(ImVec2_c(x: 1000, y: 760), 0)
      discard igBegin("Wide relation", nil, ImGui_WindowFlags_NoScrollbar.cint)
      var marks: Marks
      let edit = drawSurveyPreview("survey.x", fkSpsRelation, some(p), "", "", opts,
        true, 0, faces, EverforestDark, marks, pick)
      let panes = previewChildren(igGetCurrentWindow())
      let band = marks.filterIt(it[0] == "join.preview.band 1 srcLine")[0][1]
      case frame
      of 0:
        igSetScrollX_WindowPtr(panes.lines, 90 * band.size.x / 8)
      of 1:
        doAssert panes.lines.Scroll.x > 80 * band.size.x / 8, "preview did not scroll past 80"
        ImGuiIO_AddMousePosEvent(io, band.centre.x, band.centre.y)
      of 2:
        doAssert marks.anyIt(it[0] == "join.preview.tip Source line, columns 101-108"),
          "scrolled relation tip missed Source line"
        let name = marks.filterIt(it[0] == "join.column name srcLine")[0][1].centre
        ImGuiIO_AddMousePosEvent(io, name.x, name.y)
        ImGuiIO_AddMouseButtonEvent(io, 0, true)
      of 3:
        ImGuiIO_AddMouseButtonEvent(io, 0, false)
      of 4:
        doAssert edit.isNone, "selecting Source line edited the field"
        ImGuiIO_AddMousePosEvent(io, band.pos.x + 3.5 * band.size.x / 8, band.centre.y)
        ImGuiIO_AddMouseButtonEvent(io, 0, true)
      of 5:
        doAssert edit.isSome and edit.get.relationColumns.get[rfSrcLine] ==
          Columns(first: 104, last: 108), "scrolled relation click did not set From to 104"
        ImGuiIO_AddMouseButtonEvent(io, 0, false)
      of 6:
        igFocusWindow(panes.columns, 0)
      of 8:
        doAssert igTestShortcutRouting(ImGui_Key_Escape.cint, panes.columns.NavRootFocusScopeId),
          "Columns did not route Escape with a selection"
        ImGuiIO_AddKeyEvent(io, ImGui_Key_Escape, true)
      of 9:
        doAssert not marks.anyIt(it[0] == "join.column selected srcLine"),
          "Escape left Source line selected"
        ImGuiIO_AddKeyEvent(io, ImGui_Key_Escape, false)
      of 11:
        doAssert not igTestShortcutRouting(
          ImGui_Key_Escape.cint, panes.columns.NavRootFocusScopeId),
          "Columns reserved Escape with no selection"
      else: discard
      igEnd()
      igRender()
  block heldRelation:
    var columns = specRelationColumns(sps21)
    columns[rfSrcLine] = Columns()
    let opts = SpsOptions(revision: sps21, relationColumns: some(columns))
    let p = previewSps("H00 SPS format version num.     SPS 2.1;\n", SpsOptions())
    for preview in [none(SpsPreview), some(p)]:
      igNewFrame()
      igSetNextWindowSize(ImVec2_c(x: 1000, y: 760), 0)
      discard igBegin("Held relation ranges", nil, ImGui_WindowFlags_NoScrollbar.cint)
      var marks: Marks
      var pick: ColumnPick
      const Sentence = "Source line has no columns"
      let lastTextRow = igGetCursorScreenPos().y + igGetContentRegionAvail().y -
        igGetTextLineHeightWithSpacing() - igGetStyle().ItemSpacing.y
      discard drawSurveyPreview("survey.s", fkSpsSource, preview, Sentence, "", opts, false,
        0, faces, EverforestDark, marks, pick)
      doAssert marks.anyIt(it[0] == "join.columns.problem " & Sentence),
        "a held first request must show the column problem"
      doAssert marks.anyIt(it[0] == "join.column error srcLine From") and
        marks.anyIt(it[0] == "join.column error srcLine To"),
        "the table omitted the rejected relation range"
      doAssert marks.anyIt(it[0] == "join.preview.line 1") == preview.isSome,
        "a held request must show only its retained lines"
      let win = igGetCurrentWindow()
      doAssert win.DC.ChildWindows.Size == 1 + ord(preview.isSome),
        "a held first request drew an empty lines box"
      for (name, rect) in marks:
        if name == "join.columns.problem " & Sentence:
          doAssert rect.pos.y + rect.size.y <= lastTextRow + 1,
            "the column problem was clipped below the pane"
      let columns = win.DC.ChildWindows.Data[]
      let vertices = columns.DrawList.VtxBuffer
      let data = cast[ptr UncheckedArray[ImDrawVert]](vertices.Data)
      let error = u32(EverforestDark.roles[rlError])
      var outlined = false
      for i in 0..<vertices.Size:
        if data[i].col == error:
          outlined = true
          break
      doAssert outlined, "the failing boxes did not draw an error outline"
      igEnd()
      igRender()
  withFixtures fx:
    for rev in [sps21, sps10]:
      for (name, kind, letter) in [("test.rps", fkSpsReceiver, 'R'), ("test.s", fkSpsSource, 'S'),
          ("test.sps", fkSpsSource, 'S'), ("test.x", fkSpsRelation, 'X')]:
        # A wide header leaves room to scroll with all 80 data cells still visible.
        let path = fx.dir / name
        let header = "H00 SPS format version num.     SPS " & $rev & ";"
        writeFile(path, header & "°\t" & repeat(' ', 180) &
          "\n" & letter & repeat('1', 79) & "\n")
        for edited in [false, true]:
          var opts = SpsOptions()
          if edited:
            var points = specPointColumns(rev)
            var relations = specRelationColumns(rev)
            points[pfLine] = Columns(first: 3, last: 9)
            relations[rfTape] = Columns(first: 3, last: 6)
            opts.pointColumns = some(points)
            opts.relationColumns = some(relations)
          let p = previewSps(readFile(path), opts)
          doAssert p.revision == rev and p.lines[1].fields.len == 14
          for size in [DefaultMetrics.fontSize, 19'f32]:
            igGetStyle().FontSizeBase = size
            for scroll in [0, 32]:
              igNewFrame()
              igSetNextWindowSize(ImVec2_c(x: 1500, y: 700), 0)
              discard igBegin("Preview", nil, 0)
              var marks: Marks
              var pick: ColumnPick
              discard drawSurveyPreview(name, kind, some(p), "", "", opts, true, 0, faces,
                EverforestDark, marks, pick)
              let child = previewChildren(igGetCurrentWindow()).lines
              doAssert child.ScrollbarX, "a wide preview has no horizontal scrollbar"
              doAssert child.ScrollMax.y == 0, "the horizontal scrollbar cuts a preview row"
              doAssert child.Scroll.x == scroll.float32
              igSetScrollX_WindowPtr(child, float32(32 - scroll))
              faces.push(frMono)
              doAssert igGetFontSize() == size
              let one = ImFontBaked_FindGlyph(igGetFontBaked(), ImWchar(ord('1')))[]
              faces.pop()
              let buf = child.DrawList.VtxBuffer
              let verts = cast[ptr UncheckedArray[ImDrawVert]](buf.Data)
              # Recover cell starts from the top left of each rendered 1. The
              # final 79 are columns 2..80, after the ruler, header and gutter.
              var cells: seq[float32] = @[]
              var tensY = 0'f32
              var units = 0
              var tabLeft = high(float32)
              var tabRight = low(float32)
              var bands: seq[tuple[left, right: float32]] = @[]
              for i in 0..<buf.Size:
                let v = verts[i]
                if v.uv.x == one.U0 and v.uv.y == one.V0:
                  if cells.len == 0: tensY = v.pos.y
                  if units == 0 and v.pos.y > tensY: units = cells.len
                  cells.add v.pos.x - one.X0
                if v.col == u32(EverforestDark.roles[rlWarning]):
                  tabLeft = min(tabLeft, v.pos.x)
                  tabRight = max(tabRight, v.pos.x)
                # The top edge of each translucent field rectangle.
                if v.col shr 24 == 80 and i + 3 < buf.Size and
                    verts[i + 1].pos.x > v.pos.x and verts[i + 1].pos.y == v.pos.y:
                  bands.add (v.pos.x, verts[i + 1].pos.x)
              doAssert bands.len == 14, $bands
              doAssert units > 0 and cells.len >= units + 8 + 79, $cells
              let start = cells.len - 79
              const Tolerance = 0.01'f32 # subpixel accumulation over 80 advances
              doAssert abs(cells[0] - cells[start + 8]) < Tolerance
              for j in 0..7:
                doAssert abs(cells[units + j] + one.AdvanceX - cells[start + 10 * j]) < Tolerance
              # The degree sign takes one cell after the ASCII header. The box
              # straddles the same column as the 1 on the data row below it.
              let tab = cells[start + header.len]
              doAssert tabLeft < tabRight and
                abs((tabLeft + tabRight - one.AdvanceX) / 2 - tab) < 0.1,
                "tab box missed its cell after °"
              for i, field in p.lines[1].fields:
                let c = field.columns
                let label = name & " " & $rev & " " & field.name
                doAssert c.first >= 2, label & " starts before the first rendered 1"
                doAssert abs(bands[i].left - cells[start + c.first - 2]) < Tolerance,
                  label & " left edge missed column " & $c.first
                let right = cells[start + c.last - 2] + one.AdvanceX
                doAssert abs(bands[i].right - right) < Tolerance,
                  label & " right edge missed column " & $c.last
              igEnd()
              igRender()

proc heldForItsFile() =
  ## A held reading is drawn only for the file it was made for. Selecting late.s
  ## before its head returned must not show held.s's columns or sentence, and a
  ## box edit must not be stored on late.s.
  withFixtures fx:
    let source = fx.surveySps().s
    let first = fx.dir / "first.s"
    let held = fx.dir / "held.s"
    let late = fx.dir / "late.s"
    copyFile(source, first)
    copyFile(source, held)
    copyFile(source, late)
    var which = 0
    let answer = proc (kind: DialogKind; location: string): seq[string] =
      if kind == dkJoinFiles:
        inc which
        if which == 1: @[first, held] else: @[late]
      else: @[]
    var columns = specPointColumns(sps21)
    columns[pfNorthing] = Columns()
    let bad = some(initSpsChoices(pointColumns = some(columns)))
    const Sentence = "Northing has no columns"
    var wrongBoxes = false
    var released = false
    var acceptFrames = 0
    proc shown(f: FrameInfo; name: string): bool = f.markOf(name).size.x > 0
    proc unhang() =
      if not released:
        release(late)
        setFsHook(nil)
        setIoHook(nil)
        released = true
    proc unreadPane(f: FrameInfo) =
      doAssert shown(f, "join.preview.reading"), "unread file did not say it is being read"
      doAssert not shown(f, "join.columns.problem " & Sentence),
        "held sentence shown titled as late.s"
      doAssert f.markNames("join.column ").len == 0, "held boxes shown titled as late.s"
      doAssert not shown(f, "join.read as"), "held options shown titled as late.s"
      doAssert f.core.importRow(JoinFile(path: late)).choices.isNone,
        "box edit stored on late.s"
      doAssert f.core.latestSurveyPreviewProblem == Sentence, "held reading was dropped"
      doAssert f.core.latestSurveyPreviewJob == NoJob, "held job was replaced"
    faultyfs.install()
    defer: unhang()
    var steps: seq[Step]
    steps.add openImport()
    steps.add Step(name: "add first.s and held.s", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.add").centre), done: proc (f: FrameInfo): bool =
      f.markNames("join.added ").len == 2)
    steps.add Step(name: "preview first.s", act: proc (f: FrameInfo) =
      igSetWindowSize_Str("###join", ImVec2_c(x: 1100, y: 900), 0),
      done: proc (f: FrameInfo): bool =
      shown(f, "join.kind first.s SPS S") and shown(f, "join.kind held.s SPS S") and
        shown(f, "join.preview.line 1") and shown(f, "join.selected first.s"))
    steps.add Step(name: "reject Northing on held.s", act: proc (f: FrameInfo) =
      f.apply(Command(kind: ckSurveyDraft,
        draftFile: JoinFile(path: held, choices: bad))),
      done: proc (f: FrameInfo): bool =
      f.core.importRow(JoinFile(path: held)).choices == bad)
    steps.add Step(name: "select held.s", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.select held.s").centre), done: proc (f: FrameInfo): bool =
      result = shown(f, "join.columns.problem " & Sentence) and shown(f, "join.selected held.s")
      if result:
        doAssert f.core.latestSurveyPreviewJob == NoJob, "held reading started a job"
        doAssert f.core.latestSurveyPreviewProblem == Sentence, "held sentence missing")
    steps.add Step(name: "add late.s before its head returns", act: proc (f: FrameInfo) =
      fault(late, fkHang, {foRead})
      f.click(f.markOf("join.add").centre), done: proc (f: FrameInfo): bool =
      shown(f, "join.kind late.s reading...") and hung() > 0)
    steps.add Step(name: "select late.s while it is still being read",
      act: proc (f: FrameInfo) =
      f.click(f.markOf("join.select late.s").centre), done: proc (f: FrameInfo): bool =
      result = shown(f, "join.selected late.s") and shown(f, "join.kind late.s reading...") and
        hung() > 0
      if result: wrongBoxes = shown(f, "join.column easting From"))
    steps.add Step(name: "a box on the unread file is the other file's reading",
      act: proc (f: FrameInfo) =
      if wrongBoxes: f.click(f.markOf("join.column easting From").centre),
      done: proc (f: FrameInfo): bool =
      if not wrongBoxes:
        unreadPane(f)
        unhang()
        result = true
      else:
        result = f.typing)
    steps.add Step(name: "type a column on the unread file", act: proc (f: FrameInfo) =
      if wrongBoxes: f.typeText("48"), done: proc (f: FrameInfo): bool = true)
    steps.add Step(name: "accept the box on the unread file", act: proc (f: FrameInfo) =
      if wrongBoxes:
        f.pressKey(skEnter, true)
        f.pressKey(skEnter, false), done: proc (f: FrameInfo): bool =
      if not wrongBoxes:
        result = true
      else:
        inc acceptFrames
        let stored = f.core.importRow(JoinFile(path: late)).choices
        if stored.isSome or acceptFrames >= 8:
          unhang()
          doAssert stored.isNone, "box edit stored on late.s"
          doAssert false, "held boxes shown titled as late.s"
        result = false)
    drive(steps, @[], fx.dir, size = (1600, 1000), dialogs = answer)
    echo "tguijoin: held reading stays with its file, ", steps.len, " steps"

proc main*() =
  receiverRelationsWithX(false)
  receiverRelationsWithX(true)
  oneRelation()
  withFixtures fx:
    let path = fx.surveySps().r
    let show = proc (f: FrameInfo) =
      f.apply Command(kind: ckShowFile, panel: MainPanel, path: path, listFolder: true)
    let shown = proc (f: FrameInfo): bool =
      result = f.joinWindow.shown and f.markOf("join.row " & path.extractFilename).size.x > 0
      if result:
        doAssert f.markOf("join.selected " & path.extractFilename).size.x > 0,
          "the opened survey's lines are hidden"
        doAssert f.core.survey.findFile(path) < 0, "the opened survey is already on the map"
    drive(@[Step(name: "Open showed the survey row", act: show, done: shown)], @[], fx.dir)
  previewHeight()
  fitImportWindow()
  previewCells()
  block addFilesFilter:
    let extensions = ($joinFilters[0].pattern).split(';')
    doAssert "txt" in extensions and "tsv" in extensions,
      "Add files hid .txt or .tsv survey files"
    doAssert "csv" notin extensions, "Add files offered CSV as a survey format"
    for filter in [joinFilters[0], joinFilters[1], seismicFilters[0], seismicFilters[2]]:
      let names = ($filter.pattern).split(';')
      for name in ["o", "o01", "ops", "x", "x01", "xps", "r", "r01", "rps", "s01", "sps"]:
        doAssert name in names, "Open or Add files hid ." & name
    for filter in [joinFilters[0], joinFilters[2], seismicFilters[0], seismicFilters[2]]:
      let names = ($filter.pattern).split(';')
      for name in ["p1", "sp1", "p190"]:
        doAssert name in names, "Open or Add files hid ." & name
    doAssert "sp1" notin ($joinFilters[1].pattern).split(';'), "SPS filter offered SEG P1"
    doAssert "s01" notin ($joinFilters[2].pattern).split(';'), "SEG P1 filter offered SPS"

  importKinds()
  overwriteWhereItActs()
  previewDrawn()
  previewHeldChoices()
  heldForItsFile()
  overwriteIsSentOnlyInAProject()
  overwriteSurvey()
  joinWindow()
  importAdded()
  importNoFile()
  importPointCodes()

  if shots.len > 0 and privateFile("landSegd").len > 0 and
      privateFiles("landSps", "landRps", "landXps").len == 3:
    createDir(shots)
    landSurvey(shots)

when isMainModule:
  main()
