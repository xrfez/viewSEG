## The Output window's "Text header" row, headless, in the running frontend. In a project made for
## it, "Edit..." opens the template editor; a name, a line and a token inserted from the list give a
## preview filled in for the shown file; a token that does not exist shows the problem and Save is
## dim; Save keeps the template in the project and chooses it, and a write then holds that template
## as the first card of the file written. Choosing the empty template name
## through the output text command restores the generated header for the next write.
##
## Seen to fail: with `headerText` left out of the run's options the written file
## kept the source's first card ("the first card is ..."). The cursor position of
## a token is tested in toutputtextedit; here the cursor is at the end.
##
## Seen to fail with the catalog limit left out of the save controls:
## "Save closed the full text catalog draft".
## Seen to fail with the editor's count read from the project's stored catalog
## instead of the one in effect: "Save closed the held text catalog draft".
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.
## With the keep-own note hidden, "the live source position has no keep-own note".
## With the old vendor map wording, "Tools > Reload vendor maps names the open SEG-D file did not
## happen".
##
## With VIEWSEG_SCREENSHOTS set, the row and the editor are saved as PNG files there.

import std/[assertions, math, monotimes, options, os, strutils]
import parseSEG
import viewSEG/core/[geometry, outputtext, state, windowbook]
import viewSEG/ui/imgui/app
import utils/[fixtures, waiting]

type
  Step = object
    name: string
    act: proc (f: FrameInfo): bool
    done: proc (f: FrameInfo): bool

func centre(r: Rect): Vec2 =
  vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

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

proc reveal(f: FrameInfo; name: string): bool =
  let r = f.markOf(name)
  if r.size.x <= 0 or f.inRightPane(r): return r.size.x > 0
  let pane = f.markOf("output.pane.right")
  f.scrollWheel(pane.centre, if r.pos.y > pane.pos.y: -2 else: 2)
  false

proc padded(line: string): string = line & repeat(' ', 80 - line.len)

proc main*() =
  var wait = 0
  var since = getMonoTime()
  withFixtures fx:
    let field = fx.dir / "data"
    let dest = fx.dir / "written"
    let defaultDest = fx.dir / "default"
    var outputFolder = dest
    let job = fx.dir / "job"
    createDir(field)
    createDir(dest)
    createDir(defaultDest)
    createDir(fx.dir / "config")
    createDir(fx.dir / "logs")
    createDir(fx.dir / "cache")
    let sample = currentSourcePath().parentDir.parentDir / "samples" / "land" / "shots.sgy"
    doAssert fileExists(sample), "missing " & sample
    copyFile(sample, field / "shots.sgy")
    let shotsDir = getEnv("VIEWSEG_SCREENSHOTS")
    var answer: seq[string] = @[]
    let hook = proc (kind: DialogKind; location: string): seq[string] = answer
    var steps: seq[Step]
    proc step(name: string; act: proc (f: FrameInfo): bool; done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc noop(f: FrameInfo): bool = true
    proc shot(f: FrameInfo; name: string) =
      if shotsDir.len > 0:
        createDir(shotsDir)
        doAssert f.savePng(shotsDir / name), "cannot save " & name

    # the start's project (the default) is being opened: a project made meanwhile is refused
    step("the default project is open", proc (f: FrameInfo): bool = true,
      proc (f: FrameInfo): bool = f.core.inProject)
    proc makeProject(f: FrameInfo): bool =
      f.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
      true
    proc made(f: FrameInfo): bool =
      f.core.project.dir == job and f.core.projectOpening.len == 0
    step("a project is made", makeProject, made)

    proc browse(f: FrameInfo): bool =
      f.apply Command(kind: ckBrowse, paths: @[field], showFirst: true)
      true
    proc listed(f: FrameInfo): bool =
      not f.core.fileList.scanning and f.core.fileList.folder.len > 0 and
        f.core.shownFile(f.core.findPanel(MainPanel)) >= 0
    step("the folder is listed and a file shown", browse, listed)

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
      f.markOf("output.text.edit").size.x > 0 and f.markNames("output.text.dim").len == 0
    step("Output is open, the row alive", openOutput, outputUp)

    proc rowShot(f: FrameInfo): bool =
      if f.markOf("output.text viewSEG default").size.x == 0:
        return false
      f.shot "output-text-row.png"
      true
    step("the row says no template is used", noop, rowShot)

    proc edit(f: FrameInfo): bool = clickWhen(f, "output.text.edit")
    proc editing(f: FrameInfo): bool =
      f.markOf("output.text.window").size.x > 0 and
        f.markNames("output.text.save.dim An output text needs a name.").len > 0
    step("the editor is open, Save dim for want of a name", edit, editing)

    proc focusName(f: FrameInfo): bool = clickWhen(f, "output.text.name")
    proc typingNow(f: FrameInfo): bool = f.typing
    step("the name box has the keyboard", focusName, typingNow)

    proc typeName(f: FrameInfo): bool =
      f.typeText("Survey")
      true
    proc named(f: FrameInfo): bool = f.markOf("output.text.name Survey").size.x > 0
    step("the name is Survey", typeName, named)

    proc focusLines(f: FrameInfo): bool = clickWhen(f, "output.text.lines")
    step("the lines box has the keyboard", focusLines, typingNow)

    proc typeBad(f: FrameInfo): bool =
      f.typeText("C 1 FROM {nope}")
      true
    proc problem(f: FrameInfo): bool =
      if f.markNames("output.text.problem Line 1 has the token {nope}, which is not one.").len ==
          0: return false
      doAssert f.markNames("output.text.save.dim").len > 0, "Save is not dim for a problem"
      f.shot "editor-problem.png"
      true
    step("a token that is not one is a problem", typeBad, problem)

    proc retype(f: FrameInfo): bool =
      for i in 1 .. len("{nope}"):
        f.pressKey(skBackspace, true)
        f.pressKey(skBackspace, false)
      true
    proc retyped(f: FrameInfo): bool =
      f.markNames("output.text.problem").len == 0 and
        f.markNames("output.text.count 1 of 38 lines, the longest 9 of 80 characters.").len > 0
    step("the bad token is deleted", retype, retyped)

    var armTok = 0
    var coolTok = 0
    proc insertStem(f: FrameInfo): bool =
      ## The list opens on the release of the click; give it two frames.
      if f.markOf("output.text.token stem").size.x > 0:
        inc armTok
        if armTok < 2: return false
        return clickWhen(f, "output.text.token stem")
      armTok = 0
      inc coolTok
      if coolTok == 1 or coolTok mod 12 == 0:
        discard clickWhen(f, "output.text.insert")
      false
    proc inserted(f: FrameInfo): bool =
      if f.markNames("output.text.preview 0 C 1 FROM shots").len == 0: return false
      doAssert f.markNames("output.text.previewfor shots.sgy").len > 0,
        "the preview is not for the shown file: " & $f.markNames("output.text.previewfor")
      f.markNames("output.text.save.dim").len == 0
    step("the stem token is put at the cursor", insertStem, inserted)

    proc previewShot(f: FrameInfo): bool =
      f.shot "editor-preview.png"
      true
    step("the editor is shown with its preview", noop, previewShot)

    proc keepOwn(f: FrameInfo; on: bool): bool =
      f.apply Command(kind: ckWindows, window: widOutput,
        windowPatch: WindowPatch(output: OutputPatch(keepOwn: some(on))))
      true
    proc keepOwnOn(f: FrameInfo): bool = keepOwn(f, true)
    proc keepOwnOff(f: FrameInfo): bool = keepOwn(f, false)
    proc positionsNone(f: FrameInfo): bool =
      # the stem template names no position, so the preview has nothing to say of them
      f.core.windows.output.keepOwn and f.markNames("output.text.positions").len == 0
    proc positionsQuiet(f: FrameInfo): bool =
      not f.core.windows.output.keepOwn and f.markNames("output.text.positions").len == 0
    step("the preview names no position for a template without one", keepOwnOn, positionsNone)

    step("the lines box has the keyboard again", focusLines, typingNow)
    proc endOfLine(f: FrameInfo): bool =
      f.pressKey(skEnd, true)
      f.pressKey(skEnd, false)
      true
    step("the cursor is at the end of the line", endOfLine, typingNow)
    const PositionToken = " {srcPoint}"
    proc typePosition(f: FrameInfo): bool =
      f.typeText(PositionToken)
      true
    proc positionsShown(f: FrameInfo): bool =
      let live = f.markNames("output.text.previewfor shots.sgy").len > 0
      let edited = f.markNames("output.text.count 1 of 38 lines, the longest 26 of 80 characters.")
      if not live or edited.len == 0: return false
      doAssert f.core.windows.output.keepOwn
      doAssert f.markNames("output.text.positions The preview shows session positions.").len == 1,
        "the live source position has no keep-own note"
      result = true
    step("the live source position shows the keep-own note", typePosition, positionsShown)
    step("the same template hides the note with keep-own off", keepOwnOff, positionsQuiet)
    proc erasePosition(f: FrameInfo): bool =
      for i in 1 .. PositionToken.len:
        f.pressKey(skBackspace, true)
        f.pressKey(skBackspace, false)
      true
    proc stemOnly(f: FrameInfo): bool =
      f.markNames("output.text.count 1 of 38 lines, the longest 15 of 80 characters.").len > 0
    step("the source position token is removed", erasePosition, stemOnly)

    proc save(f: FrameInfo): bool = clickWhen(f, "output.text.save")
    proc saved(f: FrameInfo): bool =
      let d = f.core.project.doc
      d.outputTexts.len == 1 and d.outputTexts[0].name == "Survey" and
        d.outputTexts[0].lines == @["C 1 FROM {stem}"] and d.outputText == "Survey" and
        f.markOf("output.text.window").size.x == 0
    step("Survey is saved, chosen and the editor closed", save, saved)

    proc rowChosen(f: FrameInfo): bool = f.markOf("output.text Survey").size.x > 0
    step("the row names Survey", noop, rowChosen)

    # the catalog in effect is an agent's held set on top of the document's one
    # template: the editor's limit must count what is in effect, not the document
    block heldAtLimit:
      proc agentChange(f: FrameInfo): bool =
        f.apply Command(kind: ckAgentLevel, agentLevel: alChange)
        result = true
      step("the agent is at change", agentChange,
        proc (f: FrameInfo): bool = f.core.agentLevel == alChange)
      proc fillHeld(f: FrameInfo): bool =
        for i in 1..<MaxOutputTexts:
          f.apply Command(kind: ckOutputText, origin: coAgent, textAction: otaSave,
            textTemplate: OutputText(name: "Held " & $i, lines: @["C 1 HELD"]))
        result = true
      step("an agent's templates fill the catalog in effect", fillHeld,
        proc (f: FrameInfo): bool =
        f.core.outputTextsInEffect.len == MaxOutputTexts and
          f.core.project.doc.outputTexts.len == 1)
      step("the Survey draft opens", edit, named)
      step("the name box has the keyboard", focusName, typingNow)
      proc renameHeld(f: FrameInfo): bool =
        f.pressKey(skEnd, true)
        f.pressKey(skEnd, false)
        f.typeText("X")
        result = true
      proc surveyX(f: FrameInfo): bool = f.markOf("output.text.name SurveyX").size.x > 0
      step("the draft is named SurveyX", renameHeld, surveyX)

      var before = 0
      proc keepsDraft(f: FrameInfo; action: string): bool =
        doAssert surveyX(f), action & " closed the held text catalog draft"
        doAssert f.core.project.doc.outputTexts.len == 1,
          action & " wrote an agent's template to the document"
        doAssert f.core.outputTextsInEffect.len == MaxOutputTexts
        for entry in f.core.log.since(before):
          doAssert entry.source != "commands", action & " sent a command: " & entry.text
        result = true
      proc clickHeldSave(f: FrameInfo): bool =
        before = f.core.log.nextSerial
        result = clickWhen(f, "output.text.save")
      proc saveDimmed(f: FrameInfo): bool =
        discard keepsDraft(f, "Save")
        f.markOf("output.text.save.dim " & outputTextCap()).size.x > 0
      step("Save is dimmed with the limit at the held limit", clickHeldSave, saveDimmed)
      proc heldShortcut(f: FrameInfo): bool =
        before = f.core.log.nextSerial
        f.pressKey(skCtrl, true, {smCtrl})
        f.pressKey(skEnter, true, {smCtrl})
        f.pressKey(skEnter, false, {smCtrl})
        f.pressKey(skCtrl, false)
        result = true
      step("Ctrl+Enter keeps the held draft open", heldShortcut,
        proc (f: FrameInfo): bool = keepsDraft(f, "Ctrl+Enter"))
      proc clickHeldSaveNew(f: FrameInfo): bool =
        before = f.core.log.nextSerial
        result = clickWhen(f, "output.text.savenew")
      proc saveNewDimmed(f: FrameInfo): bool =
        discard keepsDraft(f, "Save as new")
        f.markOf("output.text.savenew.dim " & outputTextCap()).size.x > 0
      step("Save as new is dimmed with the limit at the held limit", clickHeldSaveNew,
        saveNewDimmed)
      proc cancelHeld(f: FrameInfo): bool = clickWhen(f, "output.text.cancel")
      step("Cancel closes the held draft", cancelHeld,
        proc (f: FrameInfo): bool = f.markOf("output.text.window").size.x == 0)
      proc dropHeld(f: FrameInfo): bool =
        f.apply Command(kind: ckAgentLevel, agentLevel: alLook)
        f.apply Command(kind: ckAgentLevel, agentLevel: alKeep)
        result = true
      step("the agent's templates are dropped below change", dropHeld,
        proc (f: FrameInfo): bool =
        f.core.outputTextsInEffect.len == 1 and f.core.outputTextInEffect == "Survey")

    proc fillCatalog(f: FrameInfo): bool =
      for i in 1..<MaxOutputTexts:
        f.apply Command(kind: ckOutputText, textAction: otaSave,
          textTemplate: OutputText(name: "Kept " & $i, lines: @["C 1 KEPT"]))
      result = true
    step("the catalog reaches its limit", fillCatalog, proc (f: FrameInfo): bool =
      f.core.project.doc.outputTexts.len == MaxOutputTexts)
    step("the kept draft opens", edit, named)
    step("the kept template's lines have the keyboard", focusLines, typingNow)
    step("the draft line is changed", proc (f: FrameInfo): bool =
      discard endOfLine(f)
      f.typeText(" REVISED")
      result = true,
      proc (f: FrameInfo): bool =
        f.markOf("output.text.preview 0 C 1 FROM shots REVISED").size.x > 0)
    step("the kept name has the keyboard", focusName, typingNow)
    proc rename(f: FrameInfo): bool =
      f.pressKey(skEnd, true)
      f.pressKey(skEnd, false)
      f.typeText("X")
      result = true
    proc newName(f: FrameInfo): bool =
      f.markOf("output.text.name SurveyX").size.x > 0
    step("the draft is named SurveyX", rename, newName)

    var beforeSave = 0
    proc draftStays(f: FrameInfo; action: string): bool =
      doAssert newName(f), action & " closed the full text catalog draft"
      doAssert f.core.project.doc.outputTexts.len == MaxOutputTexts
      doAssert f.core.project.doc.outputText == "Survey"
      for entry in f.core.log.since(beforeSave):
        doAssert entry.source != "commands", action & " sent a command: " & entry.text
      result = true
    proc clickSave(f: FrameInfo): bool =
      beforeSave = f.core.log.nextSerial
      result = save(f)
    step("Save keeps the draft open at the limit", clickSave,
      proc (f: FrameInfo): bool = draftStays(f, "Save"))
    proc saveShortcut(f: FrameInfo): bool =
      beforeSave = f.core.log.nextSerial
      f.pressKey(skCtrl, true, {smCtrl})
      f.pressKey(skEnter, true, {smCtrl})
      f.pressKey(skEnter, false, {smCtrl})
      f.pressKey(skCtrl, false)
      result = true
    step("Ctrl+Enter keeps the draft open at the limit", saveShortcut,
      proc (f: FrameInfo): bool = draftStays(f, "Ctrl+Enter"))
    proc clickSaveNew(f: FrameInfo): bool =
      beforeSave = f.core.log.nextSerial
      result = clickWhen(f, "output.text.savenew")
    proc saveNewBlocked(f: FrameInfo): bool =
      discard draftStays(f, "Save as new")
      let limit = outputTextCap()
      doAssert f.markOf("output.text.save.dim " & limit).size.x > 0,
        "Save does not give the catalog limit"
      doAssert f.markOf("output.text.savenew.dim " & limit).size.x > 0,
        "Save as new does not give the catalog limit"
      result = true
    step("Save as new keeps the draft open at the limit", clickSaveNew, saveNewBlocked)

    step("the new name has the keyboard", focusName, typingNow)
    proc restoreName(f: FrameInfo): bool =
      discard endOfLine(f)
      f.pressKey(skBackspace, true)
      f.pressKey(skBackspace, false)
      result = true
    step("the name matches a kept entry", restoreName, named)
    proc replacedAtLimit(f: FrameInfo): bool =
      let d = f.core.project.doc
      d.outputTexts.len == MaxOutputTexts and d.outputTexts[0].name == "Survey" and
        d.outputText == "Survey" and f.markOf("output.text.window").size.x == 0 and
        d.outputTexts[0].lines == @["C 1 FROM {stem} REVISED"]
    step("Save replaces a kept entry at the limit", save, replacedAtLimit)

    proc tickAll(f: FrameInfo): bool =
      if f.markOf("output.file shots.sgy on").size.x > 0: return true
      clickWhen(f, "output.all")
    proc ticked(f: FrameInfo): bool = f.markOf("output.file shots.sgy on").size.x > 0
    step("shots.sgy is ticked", tickAll, ticked)

    proc setDest(f: FrameInfo): bool =
      answer = @[outputFolder]
      if not reveal(f, "output.changeDest"): return false
      clickWhen(f, "output.changeDest")
    proc destReady(f: FrameInfo): bool =
      f.markOf("output.destination " & outputFolder).size.x > 0 and f.markOf("output.run").size.x > 0
    step("the destination is set", setDest, destReady)

    proc run(f: FrameInfo): bool =
      if not reveal(f, "output.run"): return false
      clickWhen(f, "output.run")
    proc wrote(f: FrameInfo): bool =
      if f.markOf("output.summary 0 1 0").size.x > 0:
        doAssert false, "the write failed: " & $f.markNames("output.row")
      fileExists(outputFolder / "shots.sgy") and f.markOf("output.summary 1 0 0").size.x > 0
    step("Run writes the file", run, wrote)

    proc chooseDefault(f: FrameInfo): bool =
      f.apply Command(kind: ckOutputText, textAction: otaChoose, textTemplate: OutputText())
      outputFolder = defaultDest
      result = true
    step("the command selects the default header", chooseDefault, rowShot)
    step("the default run has its own destination", setDest, destReady)
    step("Run writes the default header", run, wrote)

    proc segd(f: FrameInfo): bool =
      if not reveal(f, "output.format SEG-D"): return false
      clickWhen(f, "output.format SEG-D")
    proc segdNoRow(f: FrameInfo): bool =
      f.markOf("output.format SEG-D.on").size.x > 0 and f.markOf("output.text.edit").size.x == 0
    step("the row is gone for SEG-D", segd, segdNoRow)

    let segdPath = fx.mapShotSegd(0, 0, name = "shots.sgd")
    step("the SEG-D file is open", proc (f: FrameInfo): bool =
      f.apply Command(kind: ckShowFile, panel: MainPanel, path: segdPath)
      true, proc (f: FrameInfo): bool =
      let shown = f.core.shownFile(f.core.findPanel(MainPanel))
      result = false
      if shown >= 0: result = f.core.sessions[shown].path == segdPath)

    var beforeReload = 0
    var reloadFrom = 0
    proc reloadMaps(f: FrameInfo): bool =
      beforeReload = f.core.vendorGen
      reloadFrom = f.core.log.nextSerial
      # A map dropped into the project's folder changes the maps on reload.
      createDir(job / "vendormaps")
      writeFile(job / "vendormaps" / "late.nif", "(.nif27)\n(vendormap \"late\" (version 1) " &
        "(match (format segy))\n  (doc \"a map for the test\")\n  (target (kind " &
        "binaryHeaderBytes) (name binaryInfo)\n    (field lateInterval (at 17) (enc u16))))\n")
      clickWhen(f, "menu.Reload vendor maps")
    proc vendorNotice(f: FrameInfo): bool =
      const Notice = "The vendor maps changed. Opened before that: shots.sgd. " &
        "File > Reopen with options... reads each with the new maps."
      result = false
      if f.core.vendorGen > beforeReload:
        for entry in f.core.log.since(reloadFrom):
          if entry.source == "vendor maps" and entry.text == Notice:
            return true
    step("the Tools menu opens", proc (f: FrameInfo): bool = clickWhen(f, "menu.Tools"),
      proc (f: FrameInfo): bool = f.markOf("menu.Reload vendor maps").size.x > 0)
    step("Tools > Reload vendor maps names the open SEG-D file", reloadMaps, vendorNotice)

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
    var back = openSeismic(dest / "shots.sgy", keys = false)
    let cards = back.textHeader.split('\n')
    back.close()
    doAssert cards[0] == padded("C 1 FROM shots REVISED"), "the first card is " & cards[0]
    doAssert "END TEXTUAL HEADER" in cards[39]
    var generated = openSeismic(defaultDest / "shots.sgy", keys = false)
    doAssert generated.textHeader.startsWith("C 1 SOURCE: shots.sgy"), generated.textHeader
    generated.close()
    echo "tguioutputtext: ", steps.len, " steps"

when isMainModule:
  main()
