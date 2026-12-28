## File > Output... in the running frontend, headless: the item needs a listed
## folder or an open file. The window is a tab beside the Seismic window; a subfolder
## tick, None and All change the ticks; a destination inside the source is
## refused; a run writes the ticked files, the open file with a live kill
## dropped; Stop leaves the file in progress unfinished and skips the rest.
##
## Seen to fail: File column showing only the leaf, "the File column does not
## show sub/c.sgy: @[output.cell.file a.sgy, output.cell.file b.sgy,
## output.cell.file c.sgy]". Panes forced to stack: "panes are not side by
## side: @[] @[output.stacked]". Panes forced to stay beside: "panes did not
## stack in a narrow window". State line missing while writing: "no writing
## line: @[]". Folder count missing: "no folder count: @[]". Tally missing:
## "no tally: @[]". Run with no sentence: "Run says nothing: @[]".
##
## With the folder-only menu check, "Output is disabled for one open file with no listed folder".
## The shown file as the source, each guard removed alone: no "nothing shown" reason,
## "Output is enabled. Expected Open a file or a folder first."; no derived-session
## reason, "Output is enabled. Expected Show a file on disk or open a folder first.";
## no closed-file check or line, "Output did not say the pinned source was closed";
## Run's reason without it, "Run does not explain that the source file closed"; the
## shown file taken before the listed folder, "Output did not use the listed folder
## when the shown file was outside it". With the shown source cut to the row like a
## folder's path, "Output does not name the shown source".
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.
##
## A second run builds a three-part file-name pattern in the editor, saves it,
## chooses it from the drop-down, writes one sample file under that name, then
## with "As the source file" writes the source's name, and deletes the pattern.
## Seen to fail: with the source line placeholder 11, "the preview is not
## 00012.1034p5.file.sgd". With the chosen pattern left off the batch, the
## write step said the file was still vib_uncorrelated.sgd, not
## 02001.103.vib_uncorrelated.sgd. With the tally suffix removed, "the tally
## does not name the pattern". With the old two-row editor, "output.pattern.separator
## is not in view".
##
## A third run generates a sweep in the open project's archive, chooses it and ticks
## Correlated:
## the tick is drawn disabled while none is chosen, enabled once one is, and a
## run with it on writes a file of the listen length with the summary naming
## the reference. Seen to fail: with the tick left disabled for a chosen
## reference, "the tick is not enabled"; with the batch not given the
## correlation, the file held 64 samples, not 48; with the summary words left
## off, "the summary does not name the reference".
## With the project seed skipped, "the reference is stored in the project did not happen".
##
## The same run stores a pilot rule (an auxiliary trace read from the record)
## in the open project's archive and checks the same output. Seen to fail:
## with the pilot treated as a missing file, "the tick is not enabled".
## Without the import units in Output, Copy omitted the mixed-unit sentence.

import std/[assertions, json, math, monotimes, options, os, strutils]
import parseSEG
import viewSEG/core/[edits, geometry, jobs, outputnamevalues, outputrevision, references, settings,
  sigtypes, state]
import parseSEG/model/traceindex
import viewSEG/remote/tools
from imguin/cimgui import igGetClipboardText
import viewSEG/ui/imgui/app
from viewSEG/ui/imgui/windows import askClose
import utils/[fixtures, waiting]

type
  Step = object
    name: string
    act: proc (f: FrameInfo): bool
    done: proc (f: FrameInfo): bool

var holdFile2: Gate
var releaseFile2: Gate
var sawFile2: Gate

proc phaseHook(id: JobId; phase: string; back: bool) {.gcsafe, raises: [].} =
  if back: return
  if phase.len >= 6 and phase.startsWith("file 2") and holdFile2.isOpen:
    sawFile2.open()
    while holdFile2.isOpen and not releaseFile2.isOpen:
      sleep(10)

func centre(r: Rect): Vec2 =
  vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc outputOptions(f: FrameInfo): JsonNode =
  const request = """{"parts":["outputOptions"]}"""
  let response = parseJson(f.core.stateReport(f.frontend, request))
  doAssert not response["isError"].getBool, "the Output read was refused"
  let body = parseJson(response["content"][0]["text"].getStr)
  result = body["outputOptions"]["options"]

proc click(f: FrameInfo; at: Vec2) =
  f.moveMouse(at)
  f.pressMouse(at, true)
  f.pressMouse(at, false)

proc clickWhen(f: FrameInfo; name: string): bool =
  let r = f.markOf(name)
  if r.size.x <= 0: return false
  f.click(r.centre)
  true

proc inRightPane(f: FrameInfo; r: Rect): bool =
  let pane = f.markOf("output.pane.right")
  r.size.x > 0 and pane.size.y > 0 and r.pos.y >= pane.pos.y + 2 and
    r.pos.y + r.size.y <= pane.pos.y + pane.size.y - 2

proc fullyIn(f: FrameInfo; r: Rect): bool =
  ## The mark is drawn and inside the write pane, both ways.
  let pane = f.markOf("output.pane.right")
  r.size.x > 0 and pane.size.x > 0 and
    r.pos.x >= pane.pos.x + 1 and r.pos.x + r.size.x <= pane.pos.x + pane.size.x - 1 and
    r.pos.y >= pane.pos.y + 1 and r.pos.y + r.size.y <= pane.pos.y + pane.size.y - 1

proc reveal(f: FrameInfo; name: string): bool =
  ## Scrolls the write pane until `name` is inside it. True once it is.
  let r = f.markOf(name)
  if r.size.x <= 0 or f.inRightPane(r): return r.size.x > 0
  let pane = f.markOf("output.pane.right")
  f.scrollWheel(pane.centre, if r.pos.y > pane.pos.y: -2 else: 2)
  false

proc rowOf(f: FrameInfo; rel: string): tuple[ok: bool; outcome: string; written, dropped: int] =
  let prefix = "output.row " & rel & " "
  for name in f.markNames("output.row "):
    if not name.startsWith(prefix): continue
    let rest = name[prefix.len .. ^1].split(' ')
    if rest.len >= 3:
      return (true, rest[0], parseInt(rest[1]), parseInt(rest[2]))

proc refused(f: FrameInfo): bool =
  for name in f.markNames("output.refusal "):
    if "inside" in name: return f.markOf("output.run.disabled").size.x > 0

proc beside(f: FrameInfo): bool =
  let l = f.markOf("output.pane.left")
  let r = f.markOf("output.pane.right")
  f.markOf("output.beside").size.x > 0 and l.size.x > 0 and r.size.x > 0 and
    abs(l.pos.y - r.pos.y) <= 4 and abs(l.size.y - r.size.y) <= 4 and
    l.pos.x + l.size.x <= r.pos.x + 8

proc hasPrefix(f: FrameInfo; prefix: string): bool =
  for name in f.markNames(prefix):
    if name.startsWith(prefix): return true

proc tallyHas(f: FrameInfo; text: string): bool =
  for name in f.markNames("output.tally "):
    if text in name: return true

proc renderedName(path: string): string =
  ## The leaf the editor's three-part pattern writes for `path` as SEG-D.
  var seismic = openSeismic(path, keys = true)
  let values = nameValuesOf(seismic, path, SignatureFacts(), FileEdits(), true)
  seismic.close()
  let pattern = OutputPattern(name: "Line", separator: nsDot, parts: @[
    NamePart(kind: npSrcLine, pad: 5),
    NamePart(kind: npSrcPoint),
    NamePart(kind: npStem)])
  let named = render(pattern, values, ".sgd")
  doAssert named.problem.len == 0, named.problem
  doAssert named.name != "vib_uncorrelated.sgd", named.name
  named.name

proc stacked(f: FrameInfo): bool =
  let l = f.markOf("output.pane.left")
  let r = f.markOf("output.pane.right")
  f.markOf("output.stacked").size.x > 0 and l.size.y > 0 and r.size.y > 0 and
    l.pos.y + l.size.y <= r.pos.y + 8 and abs(l.pos.x - r.pos.x) <= 4

proc comboAct(f: FrameInfo; combo, entry: string; arm, cool: var int): bool =
  ## Opens the drop-down `combo` and, when `entry` is not empty, clicks that
  ## entry once the list has had two frames to take its place.
  if entry.len > 0 and f.markOf(entry).size.x > 0:
    inc arm
    if arm < 2: return false
    return clickWhen(f, entry)
  arm = 0
  if f.markNames(combo & ".entry ").len > 0: return entry.len == 0
  if not reveal(f, combo): return false
  inc cool
  if cool == 1 or cool mod 12 == 0:
    discard clickWhen(f, combo)
  false

proc namePatterns()
proc correlatedRun(pilot: bool)

proc outputDisabledFor(f: FrameInfo; why: string): bool =
  let item = f.markOf("menu.Output...")
  if item.size.x > 0:
    doAssert f.markOf("menu.Output.disabled").size.x > 0, "Output is enabled. Expected " & why
    f.moveMouse(item.centre)
    result = f.markNames("menu.Output....tip:") == @["menu.Output....tip:" & why]

proc shownFileRun() =
  withFixtures fx:
    let source = fx.dir / ".input"
    let dest = fx.dir / "written"
    let folder = fx.dir / "listed"
    let name = "shown.sgy"
    let path = source / name
    let other = fx.dir / "other.sgy"
    let gatherSource = fx.twoSetSegd()
    createDir(source)
    createDir(folder)
    let survey = fx.surveySps()
    copyFile(fx.surveyShotSegy("shot.sgy", movedReceiver = 0), path)
    copyFile(path, other)
    copyFile(path, folder / "listed.sgy")
    let permissions = getFilePermissions(path)
    setFilePermissions(path, {fpUserRead})
    defer: setFilePermissions(path, permissions)
    let repo = currentSourcePath().parentDir.parentDir
    let shot = repo / ".scratch" / "output-shown.png"
    var location: string
    let dialog = proc (kind: DialogKind; start: string): seq[string] =
      location = start
      @[dest]
    var stage = 0
    var since = getMonoTime()
    var frames = 0
    var original: SessionId
    var joining = false
    var copied = false
    proc onFrame(f: FrameInfo) =
      let shown = f.core.shownFile(f.core.findPanel(MainPanel))
      var advance = false
      case stage
      of 0:
        f.keepInMainWindow()
        f.apply(Command(kind: ckShowFile, panel: MainPanel, path: path))
        advance = true
      of 1:
        if shown >= 0:
          doAssert f.core.fileList.folder.len == 0, "opening the source listed a folder"
          original = f.core.sessions[shown].id
          if not joining:
            joining = true
            f.apply Command(kind: ckJoin, joinFile: original,
              joinFiles: @[JoinFile(path: survey.s, kind: jkSps), JoinFile(path: survey.r,
                kind: jkSps), JoinFile(path: survey.x, kind: jkSps)],
              joinOptions: JoinOptions(coordinates: hcReplace),
              joinUnits: JoinUnits(survey: suUsFeet, fileFromHeaders: true))
          elif not f.core.importing:
            doAssert f.core.joinReport.outcome == joJoined, $f.core.joinReport.words
            advance = clickWhen(f, "menu.File")
      of 2:
        if f.markOf("menu.Output...").size.x > 0:
          doAssert f.markOf("menu.Output.disabled").size.x == 0,
            "Output is disabled for one open file with no listed folder"
          advance = clickWhen(f, "menu.Output...")
      of 3:
        # One file needs no listing: ready on the first frame, before the window docks.
        if frames > 20 and f.markOf("output.ready").size.x > 0:
          doAssert f.markOf("output.source.drawn " & name & " (the file shown)").size.x > 0,
            "Output does not name the shown source"
          doAssert f.markNames("output.file ") == @["output.file " & name & " on"],
            "Output must tick only the shown file"
          doAssert f.savePng(shot), "the shown source screenshot was not written"
          advance = clickWhen(f, "output.changeDest")
      of 4:
        if f.markOf("output.run").size.x > 0:
          doAssert location == source, "Destination did not start in the source's parent"
          advance = clickWhen(f, "output.run")
      of 5:
        if f.markOf("output.summary 1 0 0").size.x > 0:
          doAssert fileExists(dest / name), "the shown file was not written"
          if not copied:
            if frames > 12 and f.reveal("output.copy"):
              copied = clickWhen(f, "output.copy")
              frames = 0
          elif frames > 8:
            let words = $igGetClipboardText()
            doAssert "two units" in words and "US survey feet" in words,
              "missing unit note " & words
            f.apply(Command(kind: ckOpen, paths: @[other]))
            advance = true
      of 6:
        if shown >= 0:
          if f.core.sessions[shown].path == other:
            doAssert f.markNames("output.file ") == @["output.file " & name & " on"],
              "Output switched to the newly shown file"
            f.apply(Command(kind: ckBrowse, paths: @[folder], showFirst: false))
            advance = true
      of 7:
        if f.core.fileList.folder == folder and not f.core.fileList.scanning:
          doAssert f.markNames("output.file ") == @["output.file " & name & " on"],
            "Output switched to the newly listed folder"
          f.apply(Command(kind: ckClose, file: original))
          advance = true
      of 8:
        if f.core.findSession(original) < 0:
          doAssert f.markOf("output.source.missing").size.x > 0,
            "Output did not say the pinned source was closed"
          doAssert f.markOf("output.run.disabled").size.x > 0 and
            f.markNames("output.file ").len == 0, "Output kept a closed source writable"
          doAssert f.markOf("output.run.why The source file is closed.").size.x > 0,
            "Run does not explain that the source file closed"
          advance = clickWhen(f, "menu.File")
      of 9:
        advance = clickWhen(f, "menu.Output...")
      of 10:
        if f.markOf("output.ready").size.x > 0:
          doAssert f.markNames("output.file ") == @["output.file listed.sgy off"],
            "Output did not use the listed folder when the shown file was outside it"
          f.apply(Command(kind: ckBrowse, paths: @[gatherSource, other]))
          advance = true
      of 11:
        if not f.core.fileList.scanning and f.core.fileList.folder.len == 0:
          f.apply(Command(kind: ckReceiverGather, gatherLine: 100, gatherPoint: 105,
            gatherComponent: -1))
          advance = true
      of 12:
        if shown >= 0:
          if f.core.sessions[shown].gathered:
            advance = clickWhen(f, "menu.File")
      of 13:
        if outputDisabledFor(f, "Show a file on disk or open a folder first."):
          f.stop()
          advance = true
      else:
        doAssert false, "unexpected Output step"
      if advance:
        inc stage
        since = getMonoTime()
        frames = 0
      else:
        inc frames
        doAssert not overdue(frames, 800, since), "shown-file Output stalled at step " & $stage
    let code = run(RunOptions(windowSize: (1920, 1080), theme: forceDark,
      configDir: some(fx.dir / "config"), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"), assetDirs: some(@[repo / "assets"]),
      dialogs: dialog, onFrame: onFrame))
    doAssert code == 0 and stage == 14, "shown-file Output did not finish"

proc main*() =
  shownFileRun()
  var wait = 0
  var since = getMonoTime()
  holdFile2.close()
  releaseFile2.close()
  sawFile2.close()
  setJobHook(phaseHook)
  try:
    withFixtures fx:
      let folder = fx.dir / "src"
      let sample = currentSourcePath().parentDir.parentDir / "samples" / "land" / "shots.sgy"
      doAssert fileExists(sample), "missing " & sample
      createDir(folder / "sub")
      copyFile(sample, folder / "a.sgy")
      copyFile(sample, folder / "b.sgy")
      copyFile(sample, folder / "sub" / "c.sgy")
      let written = fx.dir / "written"
      let stopped = fx.dir / "stopped"
      let shots = currentSourcePath().parentDir.parentDir / ".scratch" / "shots"
      createDir(shots)
      createDir(fx.dir / "cache")
      createDir(fx.dir / "config")
      createDir(fx.dir / "logs")

      var answer: seq[string] = @[]
      let hook = proc (kind: DialogKind; location: string): seq[string] = answer

      var steps: seq[Step]
      proc step(name: string; act: proc (f: FrameInfo): bool; done: proc (f: FrameInfo): bool) =
        steps.add Step(name: name, act: act, done: done)
      proc noop(f: FrameInfo): bool = true

      step("the window is up", noop, proc (f: FrameInfo): bool =
        result = wait > 4
        if result:
          doAssert awOutput in f.hiddenWindows, $f.hiddenWindows
          doAssert f.outputOptions.len > 0, "no Output choices before the window was opened")
      proc inactive(f: FrameInfo): bool = clickWhen(f, "menu.File")
      proc inactiveDone(f: FrameInfo): bool =
        outputDisabledFor(f, "Open a file or a folder first.")
      step("File > Output... is inactive without a file or folder", inactive, inactiveDone)

      proc browse(f: FrameInfo): bool =
        f.pressKey(skEscape, true)
        f.pressKey(skEscape, false)
        f.apply Command(kind: ckBrowse, paths: @[folder], showFirst: false)
        true
      proc listed(f: FrameInfo): bool =
        not f.core.fileList.scanning and f.core.fileList.folder.len > 0
      step("the folder is listed", browse, listed)

      proc showA(f: FrameInfo): bool =
        f.apply Command(kind: ckShowFile, panel: MainPanel, path: folder / "a.sgy")
        true
      proc shown(f: FrameInfo): bool =
        let i = f.core.shownFile(f.core.findPanel(MainPanel))
        i >= 0 and f.core.sessions[i].path.endsWith("a.sgy")
      step("a.sgy is shown", showA, shown)

      proc kill(f: FrameInfo): bool =
        let i = f.core.shownFile(f.core.findPanel(MainPanel))
        if i < 0: return false
        # the program refuses edits while it identifies the file (its first and last bytes,
        # what is remembered of it), which takes from a few to some hundred milliseconds
        if f.core.checkingWords($(f.core.sessions[i].path)).len > 0: return false
        f.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled,
          edited: @[f.core.sessions[i].base], on: true)
        true
      proc killed(f: FrameInfo): bool =
        let i = f.core.shownFile(f.core.findPanel(MainPanel))
        if i < 0: return false
        let path = $(f.core.sessions[i].path)
        0 in f.core.editsAt(path).shown.lists[teKilled]
      step("trace 0 of a.sgy is killed", kill, killed)

      var opened = false
      proc openOutput(f: FrameInfo): bool =
        if opened: return true
        let it = f.markOf("menu.Output...")
        if it.size.x == 0 or f.markOf("menu.Output.disabled").size.x > 0:
          discard clickWhen(f, "menu.File")
          return false
        f.click(it.centre)
        opened = true
        true
      proc outputReady(f: FrameInfo): bool =
        if f.markOf("output.ready").size.x > 0 and
            f.markOf("output.file a.sgy on").size.x > 0 and not beside(f):
          doAssert false, "panes are not side by side: " & $f.markNames("output.beside") &
            " " & $f.markNames("output.stacked")
        if f.markOf("output.folder sub off").size.x > 0 and
            f.markOf("output.foldercount sub 0 1").size.x == 0:
          doAssert false, "no folder count: " & $f.markNames("output.foldercount")
        if f.markOf("output.file a.sgy on").size.x > 0 and not hasPrefix(f, "output.tally "):
          doAssert false, "no tally: " & $f.markNames("output.tally")
        if f.markOf("output.file a.sgy on").size.x > 0 and
            f.markOf("output.run.disabled").size.x > 0 and
            not hasPrefix(f, "output.run.why "):
          doAssert false, "Run says nothing: " & $f.markNames("output.run.why")
        result = f.markOf("output.ready").size.x > 0 and
          f.markOf("output.file a.sgy on").size.x > 0 and
          f.markOf("output.file sub/c.sgy off").size.x > 0 and
          f.markOf("output.folder sub off").size.x > 0 and beside(f) and
          f.markOf("output.foldercount sub 0 1").size.x > 0 and
          hasPrefix(f, "output.tally 1 file ticked, ") and
          f.markOf("output.run.why Choose a destination folder.").size.x > 0
        if result:
          let (o, p) = (f.windowPlace("output"), f.windowPlace("plot"))
          doAssert o.inSight and o.docked and not o.apart, "not in the centre dock: " & $o
          doAssert abs(o.rect.pos.x - p.rect.pos.x) <= 2 and abs(o.rect.pos.y - p.rect.pos.y) <=
              2 and
            abs(o.rect.size.x - p.rect.size.x) <= 2 and abs(o.rect.size.y - p.rect.size.y) <= 2,
            "not a tab beside the Seismic window: " & $o.rect & " plot " & $p.rect
      step("File > Output...", openOutput, outputReady)

      proc tickSub(f: FrameInfo): bool = clickWhen(f, "output.folder sub off")
      proc subOn(f: FrameInfo): bool =
        f.markOf("output.folder sub on").size.x > 0 and
          f.markOf("output.file sub/c.sgy on").size.x > 0 and
          f.markOf("output.foldercount sub 1 1").size.x > 0
      step("a folder tick selects its file", tickSub, subOn)

      proc none(f: FrameInfo): bool = clickWhen(f, "output.none")
      proc allOff(f: FrameInfo): bool =
        f.markOf("output.file a.sgy off").size.x > 0 and
          f.markOf("output.file b.sgy off").size.x > 0 and
          f.markOf("output.file sub/c.sgy off").size.x > 0 and
          hasPrefix(f, "output.tally 0 files ticked, ") and
          f.markOf("output.run.why Tick at least one file. Choose a destination folder.").size.x > 0
      step("None clears every file", none, allOff)

      proc all(f: FrameInfo): bool = clickWhen(f, "output.all")
      proc allOn(f: FrameInfo): bool =
        result = f.markOf("output.file a.sgy on").size.x > 0 and
          f.markOf("output.file b.sgy on").size.x > 0 and
          f.markOf("output.file sub/c.sgy on").size.x > 0 and
          f.markOf("output.foldercount sub 1 1").size.x > 0 and
          hasPrefix(f, "output.tally 3 files ticked, ")
        if result:
          f.keepInMainWindow()
          doAssert f.savePng(shots / "output-before-run.png"), "before-run shot was not written"
      step("All ticks every file", all, allOn)

      var revArm = 0
      var revCool = 0
      proc lists(f: FrameInfo; want: openArray[string]): bool =
        ## The open Revision drop-down holds exactly the entries `want`.
        let got = f.markNames("output.revision.entry ")
        if got.len == 0: return false
        var wanted: seq[string] = @[]
        for w in want: wanted.add "output.revision.entry " & w
        doAssert got == wanted, "the Revision choices are " & $got & ", not " & $wanted
        true

      proc openSegyRevisions(f: FrameInfo): bool = comboAct(f, "output.revision", "", revArm, revCool)
      proc segyRevisions(f: FrameInfo): bool =
        result = lists(f, ["Same as the source", "Rev 0", "Rev 1", "Rev 2.0", "Rev 2.1"])
        if result:
          doAssert f.markOf("output.revision Same as the source").size.x > 0
          f.keepInMainWindow()
          doAssert f.savePng(shots / "output-revision.png"), "the revision shot was not written"
      step("the SEG-Y Revision choices are listed", openSegyRevisions, segyRevisions)

      proc pickZero(f: FrameInfo): bool =
        comboAct(f, "output.revision", "output.revision.entry Rev 0", revArm, revCool)
      proc zeroPicked(f: FrameInfo): bool =
        f.markOf("output.revision Rev 0").size.x > 0 and
          f.core.settings.output.segyRevision == orSegy0
      step("Rev 0 is chosen and remembered for SEG-Y", pickZero, zeroPicked)

      proc toSegd(f: FrameInfo): bool =
        if f.markOf("output.format SEG-D.on").size.x == 0:
          discard clickWhen(f, "output.format SEG-D")
          return false
        comboAct(f, "output.revision", "", revArm, revCool)
      proc segdListed(f: FrameInfo): bool =
        if f.markOf("output.format SEG-D.on").size.x == 0: return false
        # a SEG-Y choice does not carry over to SEG-D
        doAssert f.markOf("output.revision Rev 0").size.x == 0,
          "Rev 0 stayed chosen for a SEG-D output"
        lists(f, ["Same as the source", "Rev 3.0", "Rev 3.1"])
      step("the SEG-D Revision choices are listed", toSegd, segdListed)

      proc toSegy(f: FrameInfo): bool =
        if f.markNames("output.revision.entry ").len > 0:
          f.pressKey(skEscape, true)
          f.pressKey(skEscape, false)
        clickWhen(f, "output.format SEG-Y")
      proc segyAgain(f: FrameInfo): bool =
        f.markOf("output.format SEG-Y.on").size.x > 0 and
          f.markOf("output.revision Rev 0").size.x > 0 and
          f.core.settings.output.segyRevision == orSegy0 and
          f.core.settings.output.segdRevision == orSame
      step("SEG-Y shows its remembered Rev 0 again", toSegy, segyAgain)

      proc badDest(f: FrameInfo): bool =
        answer = @[folder / "inside"]
        clickWhen(f, "output.changeDest")
      step("a destination inside the source is refused", badDest, refused)

      proc goodDest(f: FrameInfo): bool =
        answer = @[written]
        clickWhen(f, "output.changeDest")
      proc canRun(f: FrameInfo): bool =
        f.markOf("output.run").size.x > 0 and f.markOf("output.run.disabled").size.x == 0 and
          f.markOf("output.run.why Choose a destination folder.").size.x == 0
      step("a destination outside the source can run", goodDest, canRun)

      proc run(f: FrameInfo): bool = clickWhen(f, "output.run")
      proc wrote(f: FrameInfo): bool =
        let a = rowOf(f, "a.sgy")
        let b = rowOf(f, "b.sgy")
        let c = rowOf(f, "sub/c.sgy")
        if a.ok and c.ok and f.markOf("output.cell.file sub/c.sgy").size.x == 0:
          doAssert false, "the File column does not show sub/c.sgy: " &
            $f.markNames("output.cell.file")
        result = a.ok and b.ok and c.ok and a.outcome == "written" and b.outcome == "written" and
          c.outcome == "written" and a.dropped >= 1 and
          fileExists(written / "a.sgy") and fileExists(written / "b.sgy") and
          fileExists(written / "sub" / "c.sgy") and
          f.markOf("output.cell.file sub/c.sgy").size.x > 0 and
          f.markOf("output.summary 3 0 0").size.x > 0 and
          not hasPrefix(f, "output.state ")
        if result:
          for name in ["a.sgy", "b.sgy"]:
            var back = openSeismic(written / name, keys = false)
            doAssert $back.summary.revision == "0.0",
              name & " was written as Rev " & $back.summary.revision & ", not Rev 0"
            back.close()
          doAssert f.savePng(shots / "output-after-run.png"), "after-run shot was not written"
      step("Run writes the three files", run, wrote)

      proc narrow(f: FrameInfo): bool =
        f.resizeWindow(800, 1080)
        true
      proc stackedDone(f: FrameInfo): bool =
        if f.mainWindowRect().size.x < 900 and f.markOf("output.beside").size.x > 0:
          doAssert false, "panes did not stack in a narrow window"
        stacked(f)
      step("a narrow window stacks the panes", narrow, stackedDone)

      proc wide(f: FrameInfo): bool =
        f.resizeWindow(1920, 1080)
        true
      step("a wide window puts the panes side by side", wide, beside)

      proc armStop(f: FrameInfo): bool =
        holdFile2.open()
        releaseFile2.close()
        sawFile2.close()
        answer = @[stopped]
        clickWhen(f, "output.changeDest")
      proc armed(f: FrameInfo): bool =
        f.markOf("output.destination " & stopped).size.x > 0 and
          f.markOf("output.run").size.x > 0
      step("the stop run has its own destination", armStop, armed)

      var stopping = false
      var asked = false
      var released = false
      var writingWait = 0
      var beforeWrite: JsonNode = nil
      proc startStop(f: FrameInfo): bool =
        beforeWrite = f.outputOptions
        result = clickWhen(f, "output.run")
      proc stoppedRun(f: FrameInfo): bool =
        if not stopping and sawFile2.isOpen and f.markOf("output.stop").size.x > 0:
          doAssert f.outputOptions == beforeWrite, "the Output read took a running window's draft"
          if hasPrefix(f, "output.state Writing file 2") and clickWhen(f, "output.stop"):
            stopping = true
          else:
            inc writingWait
            if writingWait > 40:
              doAssert false, "no writing line: " & $f.markNames("output.state")
        if stopping and not asked and f.markOf("output.cancelAsked").size.x > 0:
          asked = true
        elif asked and not released:
          releaseFile2.open()
          released = true
        let a = rowOf(f, "a.sgy")
        let b = rowOf(f, "b.sgy")
        let c = rowOf(f, "sub/c.sgy")
        released and a.ok and a.outcome == "written" and
          fileExists(stopped / "a.sgy") and b.ok and b.outcome == "skipped" and
          c.ok and c.outcome == "skipped" and not fileExists(stopped / "b.sgy") and
          not fileExists(stopped / "sub" / "c.sgy") and
          f.markOf("output.state Stopped.").size.x > 0
      step("Stop skips the files not started", startStop, stoppedRun)
      step("closing Output keeps the read", proc (f: FrameInfo): bool =
        askClose(awOutput)
        true, proc (f: FrameInfo): bool =
        result = awOutput in f.hiddenWindows
        if result: doAssert f.outputOptions == beforeWrite, "the Output read needed an open window")

      var at = 0
      var started = false
      var failed = ""
      proc onFrame(f: FrameInfo) =
        if f.index == 0: f.moveMouse(vec2(4, 4))
        if at >= steps.len or failed.len > 0:
          f.stop()
          return
        if not started:
          if steps[at].act(f):
            started = true
            wait = 0
            since = getMonoTime()
          elif overdue(wait, 800, since):
            failed = steps[at].name & " did not happen"
            f.stop()
          else:
            inc wait
        else:
          inc wait
          if wait >= 3 and steps[at].done(f):
            inc at
            started = false
            wait = 0
            since = getMonoTime()
          elif overdue(wait, 800, since):
            failed = steps[at].name & " did not happen"
            f.stop()
      let code = run(RunOptions(windowSize: (1920, 1080), theme: forceDark, persist: true,
        configDir: some(fx.dir / "config"), logDir: some(fx.dir / "logs"),
        indexCacheDir: some(fx.dir / "cache"),
        userThemeDir: some(fx.dir / "no-user-themes"),
        assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]),
        dialogs: hook, onFrame: onFrame))
      doAssert code == 0, "run() exit code " & $code
      doAssert failed.len == 0, failed
      doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name
      echo "tguioutput: ", steps.len, " steps"
  finally:
    releaseFile2.open()
    holdFile2.close()
    sleep(50)
    setJobHook(nil)
  namePatterns()
  correlatedRun(false)
  correlatedRun(true)

proc namePatterns() =
  ## The editor, on its own project: three parts, a padded preview, save,
  ## choose, then a batch that writes the rendered name and, with "As the
  ## source file", the source name. Then the pattern is deleted.
  setJobHook(nil)
  withFixtures fx:
    let field = fx.dir / "data"
    let job = fx.dir / "job"
    let sample = currentSourcePath().parentDir.parentDir / "samples" / "vib" /
      "vib_uncorrelated.sgd"
    doAssert fileExists(sample), "missing " & sample
    createDir(field)
    copyFile(sample, field / "vib_uncorrelated.sgd")
    writeFile(field / "note.txt", "x")
    let wantName = renderedName(field / "vib_uncorrelated.sgd")
    let namedDest = fx.dir / "named"
    let plainDest = fx.dir / "plain"
    createDir(namedDest)
    createDir(plainDest)
    createDir(fx.dir / "config")
    createDir(fx.dir / "logs")
    createDir(fx.dir / "cache")
    let shot = currentSourcePath().parentDir.parentDir / ".scratch" / "output-names.png"
    createDir(shot.parentDir)
    var answer: seq[string] = @[]
    let hook = proc (kind: DialogKind; location: string): seq[string] = answer
    var steps: seq[Step]
    var wait = 0
    var since = getMonoTime()
    proc step(name: string; act: proc (f: FrameInfo): bool; done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc noop(f: FrameInfo): bool = true

    proc browse(f: FrameInfo): bool =
      f.apply Command(kind: ckBrowse, paths: @[field], showFirst: false)
      true
    proc listed(f: FrameInfo): bool =
      not f.core.fileList.scanning and f.core.fileList.folder.len > 0
    step("the folder is listed", browse, listed)

    var opened = false
    proc openOutput(f: FrameInfo): bool =
      if opened: return true
      let it = f.markOf("menu.Output...")
      if it.size.x == 0 or f.markOf("menu.Output.disabled").size.x > 0:
        discard clickWhen(f, "menu.File")
        return false
      f.click(it.centre)
      opened = true
      true
    proc outputUp(f: FrameInfo): bool =
      f.markOf("output.names.edit").size.x > 0
    step("Output is open", openOutput, outputUp)

    proc makeProject(f: FrameInfo): bool =
      f.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
      true
    proc made(f: FrameInfo): bool =
      f.core.inProject and f.core.projectOpening.len == 0
    # the start's project (the default) is being opened: a project made meanwhile is refused
    step("the default project is open", noop, proc (f: FrameInfo): bool = f.core.inProject)
    step("a project is open", makeProject, made)

    proc edit(f: FrameInfo): bool = clickWhen(f, "output.names.edit")
    var refusedShot = false
    proc editing(f: FrameInfo): bool =
      if f.markOf("output.editor").size.x == 0: return false
      # No label yet: the pattern is refused, so Save is dim and says why.
      doAssert f.markOf("output.pattern.save.dim A name pattern needs a name.").size.x > 0,
        "Save is not dim with the reason: " & $f.markNames("output.pattern.save")
      let dir = getEnv("VIEWSEG_SCREENSHOTS")
      if dir.len > 0 and not refusedShot:
        createDir(dir)
        doAssert f.savePng(dir / "pattern-editor-refused.png"), "cannot save the editor"
      refusedShot = true
      true
    step("the editor is open", edit, editing)

    proc focusLabel(f: FrameInfo): bool = clickWhen(f, "output.pattern.label")
    proc labelReady(f: FrameInfo): bool = f.typing
    step("the label box has the keyboard", focusLabel, labelReady)

    proc typeLabel(f: FrameInfo): bool =
      doAssert f.typing, "the label box does not take the keys"
      f.pressKey(skCtrl, true, {smCtrl})
      f.typeText("a")
      f.pressKey(skCtrl, false)
      f.typeText("Line")
      f.pressKey(skEnter, true)
      f.pressKey(skEnter, false)
      true
    proc labeled(f: FrameInfo): bool =
      if f.markOf("output.pattern.label Line").size.x == 0: return false
      doAssert f.markNames("output.pattern.save.dim").len == 0,
        "Save is dim for a pattern that can be kept: " & $f.markNames("output.pattern.save.dim")
      true
    step("the label is Line", typeLabel, labeled)

    proc openKind(f: FrameInfo): bool =
      if f.markOf("output.part 0.item Source line").size.x > 0: return true
      discard clickWhen(f, "output.part 0.kind")
      false
    proc kindOpen(f: FrameInfo): bool =
      if f.markOf("output.part 0.item Source line").size.x == 0: return false
      # Parts only one sort of file gives are listed, with a note, not hidden.
      doAssert f.markOf("output.part 0.note Controller (signature files)").size.x > 0,
        "Controller has no note: " & $f.markNames("output.part 0.note")
      doAssert f.markOf("output.part 0.note Source line (seismic files)").size.x > 0,
        "Source line has no note"
      doAssert f.markNames("output.part 0.note File name").len == 0 and
        f.markNames("output.part 0.note Time").len == 0, "a shared part has a note"
      true
    step("the first part's kinds are open", openKind, kindOpen)

    proc pickLine(f: FrameInfo): bool = clickWhen(f, "output.part 0.item Source line")
    proc linePicked(f: FrameInfo): bool =
      f.markOf("output.part 0.width").size.x > 0
    step("the first part is a source line", pickLine, linePicked)

    proc focusWidth(f: FrameInfo): bool = clickWhen(f, "output.part 0.width")
    proc widthReady(f: FrameInfo): bool = f.typing
    step("the width box has the keyboard", focusWidth, widthReady)

    proc typeWidth(f: FrameInfo): bool =
      doAssert f.typing, "the width box does not take the keys"
      f.pressKey(skCtrl, true, {smCtrl})
      f.typeText("a")
      f.pressKey(skCtrl, false)
      f.typeText("5")
      f.pressKey(skEnter, true)
      f.pressKey(skEnter, false)
      true
    step("the width is 5", typeWidth, noop)

    proc addSecond(f: FrameInfo): bool =
      if f.markOf("output.part 1.kind").size.x > 0: return true
      discard clickWhen(f, "output.pattern.add")
      false
    proc secondAdded(f: FrameInfo): bool = f.markOf("output.part 1.kind").size.x > 0
    step("a second part is added", addSecond, secondAdded)

    proc openPoint(f: FrameInfo): bool =
      if f.markOf("output.part 1.item Source point").size.x > 0: return true
      discard clickWhen(f, "output.part 1.kind")
      false
    proc pointOpen(f: FrameInfo): bool =
      f.markOf("output.part 1.item Source point").size.x > 0
    step("the second part's kinds are open", openPoint, pointOpen)

    proc pickPoint(f: FrameInfo): bool = clickWhen(f, "output.part 1.item Source point")
    proc pointPicked(f: FrameInfo): bool =
      f.markOf("output.part 1.item Source point").size.x == 0 and
        f.markOf("output.part 1.width").size.x > 0
    step("the second part is a source point", pickPoint, pointPicked)

    proc addThird(f: FrameInfo): bool =
      if f.markOf("output.part 2.kind").size.x > 0: return true
      discard clickWhen(f, "output.pattern.add")
      false
    proc thirdAdded(f: FrameInfo): bool = f.markOf("output.part 2.kind").size.x > 0
    step("a third part is added", addThird, thirdAdded)

    proc segd(f: FrameInfo): bool =
      if not reveal(f, "output.format SEG-D"): return false
      clickWhen(f, "output.format SEG-D")
    proc segdOn(f: FrameInfo): bool = f.markOf("output.format SEG-D.on").size.x > 0
    step("SEG-D is selected", segd, segdOn)

    proc shotPreview(f: FrameInfo): bool =
      ## The editor is open with three parts, and nothing in it needs a scroll.
      let want = "output.pattern.preview 00012.1034p5.file.sgd"
      if f.markOf(want).size.x == 0:
        doAssert false, "the preview is not 00012.1034p5.file.sgd: " &
          $f.markNames("output.pattern.preview") & " " & $f.markNames("output.preview.problem")
      let place = f.mainWindowRect()
      doAssert place.size.x >= 1728 and place.size.y >= 972, "window is " & $place.size
      const names = [
        "output.editor", "output.pattern.label", "output.pattern.separator",
        "output.pattern.sep .", "output.pattern.sep _", "output.pattern.sep -",
        "output.pattern.sepchoice \".\" dot",
        "output.pattern.sepchoice \"_\" underscore",
        "output.pattern.sepchoice \"-\" hyphen",
        "output.part 0.kind", "output.part 1.kind", "output.part 2.kind",
        "output.part 0.width", "output.part 1.width", "output.part 1.width 0",
        "output.part 0.up", "output.part 1.up", "output.part 2.up",
        "output.part 0.down", "output.part 2.down",
        "output.part 0.remove", "output.part 2.remove",
        "output.pattern.leastdigits", "output.pattern.example", "output.pattern.hint",
        "output.pattern.add", "output.pattern.save", "output.pattern.delete",
      ]
      for name in names:
        if not fullyIn(f, f.markOf(name)):
          doAssert false, name & " is not in view: " & $f.markOf(name)
      if not fullyIn(f, f.markOf(want)):
        doAssert false, want & " is not in view"
      let kind = f.markOf("output.part 0.kind")
      let up = f.markOf("output.part 0.up")
      let width = f.markOf("output.part 0.width")
      doAssert abs(kind.pos.y - up.pos.y) <= 4, "part 0 is not one row"
      doAssert abs(kind.pos.y - width.pos.y) <= 4, "the width box is not on the row"
      doAssert abs(up.pos.x - f.markOf("output.part 2.up").pos.x) <= 2,
        "Up buttons do not line up"
      let header = f.markOf("output.pattern.leastdigits")
      doAssert header.pos.y + header.size.y <= width.pos.y + 2,
        "Least digits is not the column header"
      let example = f.markOf("output.pattern.example")
      doAssert f.markOf("output.part 2.kind").pos.y < example.pos.y and
        example.pos.y < f.markOf("output.pattern.add").pos.y,
        "Example is not under the parts"
      doAssert f.savePng(shot), "the name-pattern shot was not written"
      true
    step("the preview is the three-part name", noop, shotPreview)

    proc save(f: FrameInfo): bool =
      if not reveal(f, "output.pattern.save"): return false
      clickWhen(f, "output.pattern.save")
    proc saved(f: FrameInfo): bool =
      for p in f.core.project.doc.outputPatterns:
        if p.name == "Line" and p.parts.len == 3 and p.parts[0].kind == npSrcLine and
            p.parts[0].pad == 5 and p.parts[1].kind == npSrcPoint and
            p.parts[2].kind == npStem:
          return true
    step("Line is saved", save, saved)

    var arm = 0
    var cool = 0
    proc choose(f: FrameInfo): bool =
      ## The drop-down opens on the click's release. Give the list a frame to
      ## take its place, then click the row.
      if f.markOf("output.names.item Line").size.x > 0:
        inc arm
        if arm < 2: return false
        return clickWhen(f, "output.names.item Line")
      arm = 0
      if f.markOf("output.names.open").size.x > 0: return false
      if not reveal(f, "output.names"): return false
      inc cool
      if cool == 1 or cool mod 12 == 0:
        discard clickWhen(f, "output.names")
      false
    proc chosen(f: FrameInfo): bool =
      f.markOf("output.names Line").size.x > 0 and f.core.project.doc.outputPattern == "Line"
    step("Line is chosen", choose, chosen)

    proc tickAll(f: FrameInfo): bool =
      if f.markOf("output.file vib_uncorrelated.sgd on").size.x > 0: return true
      clickWhen(f, "output.all")
    proc namedTally(f: FrameInfo): bool =
      if f.markOf("output.ready").size.x > 0 and
          f.markOf("output.file vib_uncorrelated.sgd off").size.x == 0 and
          f.markOf("output.file vib_uncorrelated.sgd on").size.x == 0:
        doAssert false, "the sample file is not listed: " & $f.markNames("output.file")
      let on = f.markOf("output.file vib_uncorrelated.sgd on").size.x > 0
      if on and not tallyHas(f, "named by Line"):
        doAssert false, "the tally does not name the pattern: " &
          $f.markNames("output.tally")
      on
    step("the tally names the pattern", tickAll, namedTally)

    proc setNamed(f: FrameInfo): bool =
      answer = @[namedDest]
      if not reveal(f, "output.changeDest"): return false
      clickWhen(f, "output.changeDest")
    proc namedReady(f: FrameInfo): bool =
      f.markOf("output.destination " & namedDest).size.x > 0 and
        f.markOf("output.run").size.x > 0
    step("the patterned run has a destination", setNamed, namedReady)

    proc runNamed(f: FrameInfo): bool =
      if not reveal(f, "output.run"): return false
      clickWhen(f, "output.run")
    proc wroteNamed(f: FrameInfo): bool =
      ## The results table sits below the editor, so a clipped row is not the
      ## check. The written leaf is.
      if f.markOf("output.summary 0 1 0").size.x > 0:
        doAssert false, "the patterned write failed: " & $f.markNames("output.row") &
          " " & $f.markNames("output.summary")
      if not fileExists(namedDest / wantName):
        if f.markOf("output.summary 1 0 0").size.x == 0: return false
        var names: seq[string] = @[]
        for kind, path in walkDir(namedDest):
          names.add path.extractFilename
        doAssert false, "wrote " & $names & " not " & wantName
      not fileExists(namedDest / "vib_uncorrelated.sgd")
    step("Run writes the rendered name", runNamed, wroteNamed)

    var armSrc = 0
    var coolSrc = 0
    proc chooseSource(f: FrameInfo): bool =
      if f.markOf("output.names.item As the source file").size.x > 0:
        inc armSrc
        if armSrc < 2: return false
        return clickWhen(f, "output.names.item As the source file")
      armSrc = 0
      if f.markOf("output.names.open").size.x > 0: return false
      if not reveal(f, "output.names"): return false
      inc coolSrc
      if coolSrc == 1 or coolSrc mod 12 == 0:
        discard clickWhen(f, "output.names")
      false
    proc sourceShown(f: FrameInfo): bool =
      f.markOf("output.names As the source file").size.x > 0 and
        f.core.project.doc.outputPattern.len == 0 and not tallyHas(f, "named by")
    step("As the source file is chosen", chooseSource, sourceShown)

    proc setPlain(f: FrameInfo): bool =
      answer = @[plainDest]
      if not reveal(f, "output.changeDest"): return false
      clickWhen(f, "output.changeDest")
    proc plainReady(f: FrameInfo): bool =
      f.markOf("output.destination " & plainDest).size.x > 0 and
        f.markOf("output.run").size.x > 0
    step("the source-name run has a destination", setPlain, plainReady)

    proc runPlain(f: FrameInfo): bool =
      if not reveal(f, "output.run"): return false
      clickWhen(f, "output.run")
    proc wrotePlain(f: FrameInfo): bool =
      if f.markOf("output.summary 0 1 0").size.x > 0:
        doAssert false, "the source-name write failed: " & $f.markNames("output.summary")
      if not fileExists(plainDest / "vib_uncorrelated.sgd"): return false
      not fileExists(plainDest / wantName)
    step("As the source file writes the source name", runPlain, wrotePlain)

    proc remove(f: FrameInfo): bool =
      if not reveal(f, "output.pattern.delete"): return false
      clickWhen(f, "output.pattern.delete")
    proc gone(f: FrameInfo): bool =
      var has = false
      for p in f.core.project.doc.outputPatterns:
        if p.name == "Line": has = true
      not has and f.markOf("output.names As the source file").size.x > 0
    step("Line is deleted", remove, gone)

    var at = 0
    var started = false
    var failed = ""
    proc onFrame(f: FrameInfo) =
      if f.index == 0:
        f.keepInMainWindow()
        f.moveMouse(vec2(4, 4))
      if at >= steps.len or failed.len > 0:
        f.stop()
        return
      if not started:
        if steps[at].act(f):
          started = true
          wait = 0
          since = getMonoTime()
        elif overdue(wait, 800, since):
          failed = steps[at].name & " did not happen"
          f.stop()
        else:
          inc wait
      else:
        inc wait
        if wait >= 3 and steps[at].done(f):
          inc at
          started = false
          wait = 0
          since = getMonoTime()
        elif overdue(wait, 800, since):
          failed = steps[at].name & " did not happen"
          f.stop()
    let code = run(RunOptions(windowSize: (1920, 1080), theme: forceDark, persist: true,
      configDir: some(fx.dir / "config"), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"),
      userThemeDir: some(fx.dir / "no-user-themes"),
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]),
      dialogs: hook, onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name
    doAssert fileExists(shot), "no name-pattern shot"
    echo "tguioutput names: ", steps.len, " steps"

proc writeSweep(path: string; samples: openArray[float32]; us: float64) =
  var w = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1, measurementSystem: 1))
  var k = initTraceKeys()
  k.intervalUs = us
  k.status = tsLive
  k.traceCode = 1
  w.writeTrace(k, @samples)
  doAssert w.close().len == 0, "the sweep did not close"

proc writeRecord(path: string; n: int; us: float64) =
  var w = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1, measurementSystem: 1))
  for i in 0 .. 3:
    var buf = newSeq[float32](n)
    for j in 0 ..< n: buf[j] = float32(j + i + 1)
    var k = initTraceKeys()
    k.record = 7.0
    k.channel = float64(i + 1)
    k.intervalUs = us
    k.t0Ms = 0.0
    if i == 3: (k.traceCode, k.status) = (5'i16, tsAuxiliary)
    else: (k.traceCode, k.status) = (1'i16, tsLive)
    w.writeTrace(k, buf)
  doAssert w.close().len == 0, "the record did not close"

proc correlatedRun(pilot: bool) =
  ## Record of 64 samples with the auxiliary sweep trace, a 16-sample sweep
  ## in the archive (or, with `pilot`, a rule naming that auxiliary trace):
  ## the written file holds 64 - 16 = 48 samples per trace.
  setJobHook(nil)
  withFixtures fx:
    let data = fx.dir / "data"
    let written = fx.dir / "written"
    createDir(data)
    createDir(fx.dir / "config")
    createDir(fx.dir / "logs")
    createDir(fx.dir / "cache")
    writeRecord(data / "rec.sgy", 64, 2000.0)
    let shot = currentSourcePath().parentDir.parentDir / ".scratch" /
      (if pilot: "output-correlated-pilot.png" else: "output-correlated.png")
    createDir(shot.parentDir)
    var answer: seq[string] = @[]
    let hook = proc (kind: DialogKind; location: string): seq[string] = answer
    var steps: seq[Step]
    var wait = 0
    var since = getMonoTime()
    proc step(name: string; act: proc (f: FrameInfo): bool; done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)

    proc browse(f: FrameInfo): bool =
      if pilot:
        f.apply Command(kind: ckBrowse, paths: @[data], showFirst: false)
      else:
        f.apply Command(kind: ckShowFile, panel: MainPanel, path: data / "rec.sgy")
      true
    proc listed(f: FrameInfo): bool =
      if pilot:
        result = not f.core.fileList.scanning and f.core.fileList.folder.len > 0
      else:
        result = f.core.shownFile(f.core.findPanel(MainPanel)) >= 0 and
          f.core.fileList.folder.len == 0
    step("the source is available", browse, listed)

    var opened = false
    proc openOutput(f: FrameInfo): bool =
      if opened: return true
      let it = f.markOf("menu.Output...")
      if it.size.x == 0 or f.markOf("menu.Output.disabled").size.x > 0:
        discard clickWhen(f, "menu.File")
        return false
      f.click(it.centre)
      opened = true
      true
    proc noRef(f: FrameInfo): bool =
      f.markOf("output.ready").size.x > 0 and f.markOf("output.correlate.disabled").size.x > 0
    step("Correlated is disabled with no reference", openOutput, noRef)

    var refId = ""
    proc store(f: FrameInfo): bool =
      if pilot:
        f.apply Command(kind: ckPilotReference, refFromRecord: PilotRule(name: "test sweep",
          aux: true, trace: 1, startMs: 0.0, spanMs: 32.0))
      else:
        f.apply Command(kind: ckGenerateReference, refGenerate: GeneratedReference(
          name: "test sweep", law: rlLinear, f1Hz: 10, f2Hz: 80, durationMs: 32,
          dtMs: 2, amplitude: 1))
      true
    proc stored(f: FrameInfo): bool =
      for e in f.core.references.entries:
        if e.name == "test sweep": refId = e.id
      refId.len > 0
    step("the reference is stored in the project", store, stored)

    proc choose(f: FrameInfo): bool =
      f.apply Command(kind: ckSelectReference, refId: refId)
      true
    proc enabled(f: FrameInfo): bool =
      f.markOf("output.correlate").size.x > 0 and
        f.markOf("output.correlate.disabled").size.x == 0
    step("Correlated is enabled with a reference", choose, enabled)

    proc tick(f: FrameInfo): bool = clickWhen(f, "output.correlate")
    proc ticked(f: FrameInfo): bool = f.markOf("output.correlate.on").size.x > 0
    step("Correlated is ticked", tick, ticked)

    proc all(f: FrameInfo): bool = clickWhen(f, "output.all")
    proc allOn(f: FrameInfo): bool = f.markOf("output.file rec.sgy on").size.x > 0
    step("the file is ticked", all, allOn)

    proc dest(f: FrameInfo): bool =
      answer = @[written]
      clickWhen(f, "output.changeDest")
    proc canRun(f: FrameInfo): bool =
      f.markOf("output.run").size.x > 0 and f.markOf("output.run.disabled").size.x == 0
    step("a destination is chosen", dest, canRun)

    proc run(f: FrameInfo): bool = clickWhen(f, "output.run")
    proc wrote(f: FrameInfo): bool =
      let r = rowOf(f, "rec.sgy")
      result = r.ok and r.outcome == "written" and fileExists(written / "rec.sgy")
      if result:
        doAssert f.markOf("output.summary 1 0 0").size.x > 0, "no summary mark"
        doAssert f.markOf("output.correlatedWith test sweep").size.x > 0,
          "the summary does not name the reference"
        f.keepInMainWindow()
        doAssert f.savePng(shot), "the shot was not written"
    step("Run writes the correlated file", run, wrote)

    if not pilot:
      proc correlate(f: FrameInfo): bool =
        f.apply(Command(kind: ckCorrelate, panel: MainPanel, correlate: true))
        true
      proc viewShown(f: FrameInfo): bool =
        let shown = f.core.shownFile(f.core.findPanel(MainPanel))
        if shown >= 0:
          result = f.core.sessions[shown].derived
      step("the correlated view is shown", correlate, viewShown)
      step("Output asks for a file on disk when a correlated view is shown",
        proc (f: FrameInfo): bool = clickWhen(f, "menu.File"),
        proc (f: FrameInfo): bool =
        outputDisabledFor(f, "Show a file on disk or open a folder first."))

    var at = 0
    var started = false
    var failed = ""
    proc onFrame(f: FrameInfo) =
      if f.index == 0:
        f.keepInMainWindow()
        f.moveMouse(vec2(4, 4))
      if at >= steps.len or failed.len > 0:
        f.stop()
        return
      if not started:
        if steps[at].act(f):
          started = true
          wait = 0
          since = getMonoTime()
        elif overdue(wait, 800, since):
          failed = steps[at].name & " did not happen"
          f.stop()
        else:
          inc wait
      else:
        inc wait
        if wait >= 3 and steps[at].done(f):
          inc at
          started = false
          wait = 0
          since = getMonoTime()
        elif overdue(wait, 800, since):
          failed = steps[at].name & " did not happen"
          f.stop()
    let code = run(RunOptions(windowSize: (1920, 1080), theme: forceDark, persist: true,
      configDir: some(fx.dir / "config"), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"),
      userThemeDir: some(fx.dir / "no-user-themes"),
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]),
      dialogs: hook, onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name
    var back = openSeismic(written / "rec.sgy", keys = true)
    doAssert back.traceEntry(0).numSamples == 48,
      "the file holds " & $back.traceEntry(0).numSamples & " samples"
    back.close()
    echo "tguioutput correlated", (if pilot: " pilot: " else: ": "), steps.len, " steps"

when isMainModule:
  main()
