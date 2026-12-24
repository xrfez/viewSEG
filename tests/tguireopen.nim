## Drawing either format-specific row unconditionally fails the SEG-Y check.
## Suppressing the folder on multiplexed SEG-D fails the SEG-D check.
## "Reopen with options" and Help > About in the running frontend, headless,
## with real clicks and keys.
##
## A SEG-Y file shown: File > Reopen with options... opens the dialog; a
## click names SEG-Y, another ticks "Check every trace header", Reopen opens
## the file again with them (the dialog closes, the file is shown again at
## the record it showed), and the Headers window's Summary says how it was
## opened. Its "Reopen with options..." button opens the dialog again, with
## the options the file has now; Defaults then Reopen opens it as at first.
## Escape closes the dialog and opens nothing. Help > About viewSEG lists
## viewSEG's, parseSEG's and processSEG's versions and shows the copyright line and
## the author's e-mail (`authorship`); Close closes it. The
## file is never changed.
##
## The Seismic window says how the file was opened ("plot.opened as") while the options
## are not the defaults.
##
## Seen to fail: with the dialog's Reopen giving no command (`result.add`
## taken out of `drawReopen`), "Reopen did not happen"; with File >
## Reopen with options... not acted on (`maReopen` doing nothing in
## `onActions`), "File > Reopen with options... did not happen". With the
## copyright line not drawn, "Help > About viewSEG did not happen".
## With the old Mapped tip restored, "the Mapped tip must name the Windows risk".
##
## Reopen options, seen to fail when the named read bypassed the frontend
## ("the named read missed the unapplied checkbox") or read the closed dialog's old edits
## ("the closed dialog is still reporting its unapplied edits").
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.
## `VIEWSEG_SCREENSHOTS=<dir>` saves reopen-*.png and about.png there.

import std/[assertions, json, math, monotimes, options, os, sequtils, strutils, times]
from parseSEG/seg2/headers import initSeg2File, Seg2Trace
from parseSEG/seg2/writer import openSeg2Writer, writeTrace, close
from parseSEG/segd/headers import SegdGeneralHeader1, SegdChannelSetDescriptor
from parseSEG/segd/blocks import encoded
import viewSEG/core/[geometry, properties, reopendocs, state]
from viewSEG/remote/tools import stateReport
import viewSEG/ui/imgui/app
import viewSEG/ui/imgui/reopendialog
import utils/[fixtures, sigfiles, waiting]

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool

func centre(r: Rect): Vec2 = vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc writeMux(path: string) =
  # Rev 0, four channels, eight 2 ms scans with 20-bit samples.
  let gh = SegdGeneralHeader1(fileNumber: 12, formatCode: 15, year: 85, julianDay: 123,
    baseScanInterval16: 32, unused20: [0'u8, 0, 0x18], recordType: 8, recordLength: 1,
    scanTypesPerRecord: 1, channelSetsPerScanType: 1, skewBlocks: 1)
  let cs = SegdChannelSetDescriptor(scanTypeNumber: 1, channelSetNumber: 1,
    endTime: 8, channelCount: 4, channelType: 1, gainControl: 3)
  var bytes = @(gh.encoded)
  bytes.add cs.encoded
  bytes.setLen(bytes.len + 32)
  for scan in 0..<8:
    bytes.add [0xFF'u8, 0xFF, 0xFF, 1, 0, byte(scan * 2), 0, 0]
    bytes.add [0'u8, 0, 0x10, 0, 0x20, 0, 0x30, 0, 0x40, 0]
  var data = newString(bytes.len)
  for i, b in bytes: data[i] = char(b)
  writeFile(path, data)

proc writeSeg2(path: string; format: uint8) =
  var header = initSeg2File()
  header.traceCount = 1
  var writer = openSeg2Writer(path, header)
  writer.writeTrace(Seg2Trace(formatCode: format), [0.0, 0.125, -0.25, 0.5])
  writer.close()

proc main*() =
  block mappedTip:
    doAssert "on Windows viewSEG can close without a message" in
      reopenWords(roMapped).explain, "the Mapped tip must name the Windows risk"

  withFixtures fx:
    let path = fx.surveySegy()
    let name = path.extractFilename
    let dat = datFile(fx.dir, "sweep.dat")
    let vib = vibFile(fx.dir, "sweep.vib")
    let mux = fx.dir / "multiplexed.sgd"
    writeMux(mux)
    let demux = fx.twoSetSegd()
    let seg2Packed = fx.dir / "packed.seg2"
    let seg2Float = fx.dir / "float.seg2"
    writeSeg2(seg2Packed, 3)
    writeSeg2(seg2Float, 4)
    var rowFailures: seq[string]
    let before = (readFile(path), getLastModificationTime(path))
    var steps: seq[Step]
    var at = 0
    var started = false
    var wait = 0
    var since = getMonoTime()
    var failed = ""
    let shots = getEnv("VIEWSEG_SCREENSHOTS")
    if shots.len > 0: createDir(shots)

    template panel(f: FrameInfo): untyped = f.core.panels[f.core.findPanel(MainPanel)]

    proc shown(f: FrameInfo): Session =
      let i = f.core.shownFile(f.core.findPanel(MainPanel))
      if i >= 0: f.core.sessions[i] else: nil

    proc opens(f: FrameInfo): int =
      for j in f.core.jobs.list:
        if j.spec.title == "Open " & name: inc result

    proc shoot(f: FrameInfo; file: string) =
      if shots.len > 0: doAssert f.savePng(shots / file), "cannot save " & file

    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)

    proc noop(f: FrameInfo) = discard

    proc click(f: FrameInfo; q: Vec2) =
      f.pressMouse(q, true, 1)
      f.pressMouse(q, false, 1)

    proc clickOn(name, mark: string; done: proc (f: FrameInfo): bool) =
      step(name & ": point", proc (f: FrameInfo) = f.moveMouse(f.markOf(mark).centre),
        proc (f: FrameInfo): bool = wait > 2 and f.markOf(mark).size.x > 0)
      step(name, proc (f: FrameInfo) = f.click(f.markOf(mark).centre), done)

    proc menu(name, top, item: string; done: proc (f: FrameInfo): bool) =
      clickOn(name & ": " & top, "menu." & top, proc (f: FrameInfo): bool =
        f.markOf("menu." & item).size.x > 0)
      clickOn(name, "menu." & item, done)

    proc dialogOpen(f: FrameInfo): bool = f.markOf("reopen").size.x > 0 and wait > 3

    proc options(f: FrameInfo): JsonNode =
      let report = f.core.stateReport(f.frontend, """{"parts":["reopenOptions"]}""")
      let body = parseJson(parseJson(report)["content"][0]["text"].getStr)
      body["reopenOptions"]["options"]

    proc option(f: FrameInfo; key: string): JsonNode =
      for row in f.options:
        if row["id"].getStr == "reopen." & key: return row
      doAssert false, "missing Reopen option " & key

    var opensBefore = 0
    step("shown", noop, proc (f: FrameInfo): bool =
      f.panel.laidOut and f.shown != nil and f.markOf("headers").size.x > 0)
    step("record 2", proc (f: FrameInfo) =
      f.apply(Command(kind: ckGather, panel: MainPanel, gather: 1)), proc (f: FrameInfo): bool =
      f.panel.laidOut and f.panel.layers[0].source.gather == 1)
    menu("File > Reopen with options...", "File", "Reopen with options...", dialogOpen)
    clickOn("SEG-Y named", "reopen.standard SEG-Y", proc (f: FrameInfo): bool = wait > 3)
    clickOn("every header checked", "reopen.verify", proc (f: FrameInfo): bool =
      result = wait > 3
      if result:
        opensBefore = f.opens
        let verify = f.option("verify")
        doAssert verify["value"] == %"on" and verify["label"] == %"Check every trace header",
          "the named read missed the unapplied checkbox"
        doAssert verify["explain"] == %reopenWords(roVerify).explain
        let ids = f.options.elems.mapIt(it["id"].getStr)
        for key in ["twos", "demux"]:
          if f.markOf("reopen." & key).size.x > 0 or "reopen." & key in ids:
            rowFailures.add("SEG-Y has the " & key & " row"))
    step("capture SEG-Y Reopen", proc (f: FrameInfo) = f.moveMouse(vec2(2, 2)),
      proc (f: FrameInfo): bool =
      result = wait > 3
      if result: f.shoot("reopen-dialog.png"))
    clickOn("Reopen", "reopen.reopen", proc (f: FrameInfo): bool =
      f.markOf("reopen").size.x == 0 and f.shown != nil and
        f.shown.facts.opened.choice.verifyAll and f.shown.facts.opened.choice.standard == scSegy)
    step("shown again at record 2", noop, proc (f: FrameInfo): bool =
      result = f.panel.laidOut and f.panel.layers[0].source.gather == 1
      if result:
        doAssert f.opens == opensBefore + 1, "not opened again by the open job: " & $f.opens
        doAssert not f.reopenDialog.shown
        doAssert f.markOf("plot.opened as").size.x > 0, "the plot says nothing of the options")
    clickOn("the Summary tab", "headers.tab summary", proc (f: FrameInfo): bool =
      wait > 3 and f.markOf("headers.summary Read as").size.x > 0 and
        f.markOf("headers.summary Options").size.x > 0)
    step("the Summary says how", noop, proc (f: FrameInfo): bool =
      result = wait > 2
      if result:
        let lines = summaryLines(f.shown, 1)
        var options = ""
        for l in lines:
          if l.label == "Options": options = l.value
        doAssert options == "read as SEG-Y, not detected; every trace header checked", options
        f.shoot("reopen-summary.png"))
    clickOn("the Summary's button", "headers.summary reopen", dialogOpen)
    clickOn("Defaults", "reopen.defaults", proc (f: FrameInfo): bool = wait > 3)
    clickOn("Reopen with the defaults", "reopen.reopen", proc (f: FrameInfo): bool =
      f.markOf("reopen").size.x == 0 and f.shown != nil and
        f.shown.facts.opened.choice.isDefault and f.panel.laidOut and
        f.markOf("plot.opened as").size.x == 0)
    menu("the dialog again", "File", "Reopen with options...", proc (f: FrameInfo): bool =
      result = dialogOpen(f)
      if result: opensBefore = f.opens)
    step("Escape", proc (f: FrameInfo) =
      f.pressKey(skEscape, true)
      f.pressKey(skEscape, false), proc (f: FrameInfo): bool =
      result = wait > 5 and f.markOf("reopen").size.x == 0
      if result: doAssert f.opens == opensBefore, "Escape opened the file again")
    step("show multiplexed SEG-D", proc (f: FrameInfo) =
      f.apply(Command(kind: ckShowFile, panel: MainPanel, path: mux)),
      proc (f: FrameInfo): bool = f.shown != nil and f.shown.path == mux and
        f.shown.facts.opened.demuxed)
    menu("Reopen multiplexed SEG-D", "File", "Reopen with options...", dialogOpen)
    step("multiplexed SEG-D options", noop, proc (f: FrameInfo): bool =
      let ids = f.options.elems.mapIt(it["id"].getStr)
      for key in ["twos", "demux"]:
        if f.markOf("reopen." & key).size.x <= 0 or "reopen." & key notin ids:
          rowFailures.add("Multiplexed SEG-D is missing the " & key & " row")
      f.shoot("reopen-segd.png")
      true)
    clickOn("tick SEG-D mantissas", "reopen.twos", proc (f: FrameInfo): bool =
      wait > 3 and f.option("twos")["value"] == %"on")
    clickOn("focus SEG-D folder", "reopen.demux", proc (f: FrameInfo): bool = wait > 3)
    step("type SEG-D folder", proc (f: FrameInfo) = f.typeText(fx.dir), proc (f: FrameInfo): bool =
      wait > 3 and f.option("demux")["value"] == %fx.dir)
    clickOn("choose another standard", "reopen.standard SEG-Y", proc (f: FrameInfo): bool =
      result = wait > 3
      if result:
        let ids = f.options.elems.mapIt(it["id"].getStr)
        for key in ["twos", "demux"]:
          doAssert f.markOf("reopen." & key).size.x == 0 and "reopen." & key notin ids,
            "changing the standard kept the " & key & " row")
    clickOn("reset the visible options", "reopen.defaults", proc (f: FrameInfo): bool =
      result = wait > 3
      if result:
        doAssert f.option("twos")["value"] == %"on", "Defaults lost hidden mantissas"
        doAssert f.option("demux")["value"] == %fx.dir, "Defaults lost the hidden folder")
    clickOn("use the retained SEG-D options", "reopen.reopen", proc (f: FrameInfo): bool =
      wait > 3 and f.shown != nil and f.shown.facts.opened.choice.twosComplement and
        f.shown.facts.opened.choice.demuxDir == fx.dir)
    menu("Reopen SEG-D again", "File", "Reopen with options...", dialogOpen)
    clickOn("reset the visible SEG-D options", "reopen.defaults", proc (f: FrameInfo): bool =
      result = wait > 3
      if result:
        doAssert f.option("twos")["value"] == %"off", "Defaults kept visible mantissas"
        doAssert f.option("demux")["value"] == %"", "Defaults kept the visible folder")
    clickOn("Cancel defaults check", "reopen.cancel", proc (f: FrameInfo): bool =
      f.markOf("reopen").size.x == 0)
    proc checkFormat(file: string; showsTwos: bool) =
      step("show " & file.extractFilename, proc (f: FrameInfo) =
        f.apply(Command(kind: ckShowFile, panel: MainPanel, path: file)),
        proc (f: FrameInfo): bool = f.shown != nil and f.shown.path == file)
      menu("Reopen " & file.extractFilename, "File", "Reopen with options...", dialogOpen)
      step("check the format controls", noop, proc (f: FrameInfo): bool =
        let ids = f.options.elems.mapIt(it["id"].getStr)
        doAssert ("reopen.twos" in ids) == showsTwos and
          (f.markOf("reopen.twos").size.x > 0) == showsTwos,
          file.extractFilename & ": wrong mantissa visibility"
        doAssert "reopen.demux" notin ids and f.markOf("reopen.demux").size.x == 0,
          file.extractFilename & ": unexpected folder"
        true)
      clickOn("Cancel format check", "reopen.cancel", proc (f: FrameInfo): bool =
        f.markOf("reopen").size.x == 0)

    checkFormat(demux, false)
    checkFormat(seg2Packed, true)
    checkFormat(seg2Float, false)

    proc checkSignature(path: string; kind: SignatureKind; key, mark: string) =
      step("show " & key, proc (f: FrameInfo) =
        f.apply(Command(kind: ckShowFile, panel: MainPanel, path: path)),
        proc (f: FrameInfo): bool = f.shown != nil and f.shown.signature.kind == kind)
      menu("Reopen " & key, "File", "Reopen with options...", dialogOpen)
      step("signature options", noop, proc (f: FrameInfo): bool =
        let ids = f.options.elems.mapIt(it["id"].getStr)
        let expected = ["interval", key, "all", "reopen", "defaults", "cancel"]
        doAssert ids == expected.mapIt("reopen." & it), $ids
        doAssert f.option("interval")["value"] == %reopenIntervalText(defaultIntervalUs(kind))
        doAssert f.markOf(mark).size.x > 0, "the signature checkbox was not drawn"
        true)
      clickOn("focus interval " & key, "reopen.interval",
        proc (f: FrameInfo): bool = wait > 3)
      step("type interval " & key, proc (f: FrameInfo) =
        f.pressKey(skEnd, true)
        f.pressKey(skEnd, false)
        f.typeText(".5"), proc (f: FrameInfo): bool =
        result = wait > 3
        if result:
          let expected = reopenIntervalText(defaultIntervalUs(kind)) & ".5"
          doAssert f.option("interval")["value"] == %expected,
            "the named read missed the interval being typed")
      clickOn("toggle " & key, mark, proc (f: FrameInfo): bool =
        wait > 3 and f.option(key)["value"] == %"on")
      clickOn("all " & key, "reopen.all", proc (f: FrameInfo): bool =
        wait > 3 and f.option("all")["value"] == %"on")
      clickOn("cancel " & key, "reopen.cancel", proc (f: FrameInfo): bool =
        result = f.markOf("reopen").size.x == 0
        if result:
          doAssert f.option(key)["value"] == %"off" and f.option("all")["value"] == %"off",
            "the closed dialog is still reporting its unapplied edits"
          doAssert f.option("interval")["value"] ==
            %reopenIntervalText(defaultIntervalUs(kind)), "closing kept the typed interval")

    checkSignature(dat, sgDat, "swap", "reopen.swap")
    menu("Decode the signature", "File", "Reopen with options...", dialogOpen)
    clickOn("change signature force wiring", "reopen.swap", proc (f: FrameInfo): bool =
      wait > 3 and f.option("swap")["value"] == %"on")
    clickOn("decode the signature again", "reopen.reopen", proc (f: FrameInfo): bool =
      wait > 3 and f.markOf("reopen").size.x == 0 and f.shown != nil and
        f.shown.signature.choice.swapForces)
    checkSignature(vib, sgVib, "first-frame", "reopen.firstframe")
    menu("Help > About viewSEG", "Help", "About viewSEG", proc (f: FrameInfo): bool =
      result = wait > 3 and f.markOf("about").size.x > 0 and
        f.markOf("about parseSEG").size.x > 0 and f.markOf("about processSEG").size.x > 0 and
        f.markOf("about viewSEG").size.x > 0 and f.markOf("about.copyright").size.x > 0 and
        f.markOf("about.email").size.x > 0 and
        f.markOf("about.repository").size.x > 0 and f.markOf("about.licence").size.x > 0
      if result: f.shoot("about.png"))
    clickOn("Close", "about.close", proc (f: FrameInfo): bool =
      wait > 3 and f.markOf("about").size.x == 0)

    proc onFrame(f: FrameInfo) =
      if at >= steps.len or failed.len > 0:
        f.stop()
        return
      if not started:
        steps[at].act(f)
        started = true
        (wait, since) = (0, getMonoTime())
      else:
        inc wait
        if wait >= 2 and steps[at].done(f):
          inc at
          started = false
        elif overdue(wait, 400, since):
          failed = steps[at].name & " did not happen"
          f.stop()

    let code = run(RunOptions(persist: false, logDir: some(fx.dir / "logs"), openPaths: @[path],
      windowSize: (1600, 1000), theme: forceDark, userThemeDir: some(fx.dir / "no-user-themes"),
      indexCacheDir: some(fx.dir / "cache"), onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    doAssert rowFailures.len == 0, rowFailures.join("\n")
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name
    doAssert (readFile(path), getLastModificationTime(path)) == before, "the file changed"
    echo "tguireopen: ", steps.len, " steps"

when isMainModule:
  main()
