## Undo and redo from any window, the Edit menu, and the File memory
## window, in the running frontend (headless, SDL events), with the
## settings and what is remembered kept in a folder of the test's (what is
## remembered is the default project's, open at the start):
##
## - `K` kills a trace; a click in the Messages window takes the focus from
##   the plot; Ctrl+Z there undoes the kill, Ctrl+Shift+Z makes it again,
##   Ctrl+Z and Ctrl+Y the same; Edit > Undo and Edit > Redo do it with the
##   mouse;
## - the kill is written to the records database a moment later; Edit > File
##   memory... lists it beside two entries put there before (one not opened
##   for years, one whose file is gone), each named by its key, above them where they are
##   kept (the default project's working database, its file on this computer), and below them
##   what the records database holds (three files with edits kept, its size);
##   "Remove those
##   not opened for 90 days" asks first, naming the entry, then removes it
##   from the database, and Messages says so; "Remove the gone" the same; the
##   file shown, selected and removed, is shown as the file has it, and its
##   entry goes; the list asked for again while a confirmation is open (an
##   entry more, first, written to the database meanwhile) changes nothing
##   of what the confirmation takes away;
## - at the start the file shown is still being identified (the job hook holds it) and File
##   memory opens by itself on the removal plan: Remove old records is dimmed and its tooltip
##   says why; once the check ends, File memory is on that plan, which holds the entry not
##   opened for years (the age limit, 365 days), Messages says so, and nothing goes;
##   Edit > File memory... closes it;
## - Refresh, then Remove old records lists the plan (an entry that keeps nothing, which the
##   list does not show) and asks first; confirming removes it. The file keeps its size and
##   reuses the space, and Messages says so;
## - the age limit typed in the window (30 days) is the setting, saved at the end;
## - the data file is never changed.
##
## With memoryOptions reading the last draw, it exposed the window's days.
## Omitting the days row failed "File memory rows are out of order".
## Seen to fail: with the Edit menu's shortcuts left out (Ctrl+Z only in
## the focused plot, as before), "Ctrl+Z in Messages did not happen"; with
## the removals not asking first (`ckForgetFiles` at the button), "Remove
## those not opened for 90 days did not happen" (no confirmation came);
## with the confirmation keeping row numbers (the window before), "Remove
## those not opened for 90 days: remove did not happen" (it removed the
## gone file's entry, the row that had moved under it); with the window not
## asking what the database holds (`ckLookDatabase` left out), "what the
## database holds shown did not happen"; with Remove old records sending the command at
## once (no confirmation), "Remove old records did not happen" (no confirmation came); with
## the window not opening on an offer, "File memory opens by itself on the plan did not
## happen"; with Remove old records left enabled while a file is still being identified,
## "Remove old records dimmed while identifying did not happen"; with the
## project's branch of `aboutWords`
## left out (the database named only), "where it is kept said" failed on the words.
##
## With `VIEWSEG_SCREENSHOTS=<dir>`, the Edit menu, the window and a
## confirmation are saved there as PNG files.
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import std/[assertions, json, math, monotimes, options, os, sequtils, strutils, times]
import viewSEG/core/[edits, geometry, state]
import viewSEG/core/store/db
import viewSEG/core/records/schema
import viewSEG/remote/tools
import viewSEG/ui/imgui/app
import viewSEG/view/memorylist
import utils/[defaultproj, fixtures, records, steps, waiting]

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool

func centre(r: Rect): Vec2 = vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc seed(db: string; size: int64; quick: uint64; name, path: string; seen: Time;
    edits: EditLists): ContentId =
  ## A content of `size` bytes seen at `path` at `seen`, with `edits`, written to the records
  ## database `db` (made when there is none).
  createDir(db.parentDir)
  var conn = open(db, RecordsAppId, Migrations, dmReadWrite)
  try:
    conn.writing ch:
      result = conn.upsertContent(ch, size, quick, none(uint64), 0, nsOf(seen))
      doAssert conn.upsertSighting(ch, result, path, name, nsOf(seen), nsOf(seen))
      doAssert conn.writeEdits(ch, result, 0, edits.toEditsRow(nsOf(seen))).outcome == ewWritten
  finally:
    conn.close()

proc seedBare(db: string; size: int64; quick: uint64; path: string; seen: Time): ContentId =
  ## A content that keeps nothing, seen at `path` at `seen` (File memory does not list it).
  var conn = open(db, RecordsAppId, Migrations, dmReadWrite)
  try:
    conn.writing ch:
      result = conn.upsertContent(ch, size, quick, none(uint64), 0, nsOf(seen))
      doAssert conn.upsertSighting(ch, result, path, path.extractFilename, nsOf(seen),
        nsOf(seen))
  finally:
    conn.close()

proc main*() =

  withFixtures fx:
    let path = fx.surveySegy()
    let before = (readFile(path), getLastModificationTime(path))
    let config = fx.dir / "config"
    # what is remembered is the open project's: the default one's, made first to be seeded
    discard makeDefaultProject(config)
    let db = defaultRecordsIn(config)
    # two entries from before: one not opened for years (its file in place),
    # one whose file is gone
    let oldFile = fx.dir / "old.sgy"
    writeFile(oldFile, newString(5000))
    var oldEdits, goneEdits: EditLists
    oldEdits.lists[teKilled] = @[1, 2]
    goneEdits.allReversed = true
    let oldKey = recordKey(seed(db, 5000, 1, "old.sgy", oldFile,
      initTime(1_577_836_800, 0), oldEdits))
    let goneKey = recordKey(seed(db, 7000, 2, "gone.sgy", fx.dir / "gone.sgy",
      getTime() - initDuration(days = 2), goneEdits))
    # one that keeps nothing: only the removal of old records removes it
    let bare = seedBare(db, 3000, 4, fx.dir / "bare.sgy", getTime() - initDuration(days = 3))

    var steps: seq[Step]
    var at = 0
    var started = false
    var wait = 0 # frames since the step began, at `since`
    var since = getMonoTime()
    var failed = ""
    const killed = 5
    let shots = getEnv("VIEWSEG_SCREENSHOTS")

    template panel(f: FrameInfo): untyped = f.core.panels[f.core.findPanel(MainPanel)]

    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)

    proc noop(f: FrameInfo) = discard

    proc click(f: FrameInfo; q: Vec2; button = 1) =
      f.pressMouse(q, true, button)
      f.pressMouse(q, false, button)

    proc chord(f: FrameInfo; key: SimKey; mods: set[SimMod] = {}) =
      const modKeys: array[SimMod, SimKey] = [skCtrl, skShift, skAlt]
      for m in mods: f.pressKey(modKeys[m], true, mods)
      f.pressKey(key, true, mods)
      f.pressKey(key, false, mods)
      for m in mods: f.pressKey(modKeys[m], false)

    proc isKilled(f: FrameInfo): bool =
      f.core.sessions.len > 0 and
        teKilled in f.core.traceEdits(f.core.sessions[0].base + killed)

    proc pointAt(f: FrameInfo; position: int): Vec2 =
      let v = f.panel.view.screenAt(f.markOf("plot.data"), DataPoint(x: float64(position),
        tMs: 702))
      vec2(round(v.x), round(v.y))

    proc clickOn(name, mark: string; done: proc (f: FrameInfo): bool) =
      ## The pointer over `mark`, then a click on it.
      step(name & ": point", proc (f: FrameInfo) = f.moveMouse(f.markOf(mark).centre),
        proc (f: FrameInfo): bool = wait > 2 and f.markOf(mark).size.x > 0)
      step(name, proc (f: FrameInfo) = f.click(f.markOf(mark).centre), done)

    proc keyed(name: string; key: SimKey; mods: set[SimMod]; want: bool) =
      step(name, proc (f: FrameInfo) = f.chord(key, mods), proc (f: FrameInfo): bool =
        f.isKilled == want)

    proc menu(name, top, item: string; done: proc (f: FrameInfo): bool) =
      clickOn(name & ": " & top, "menu." & top, proc (f: FrameInfo): bool =
        f.markOf("menu." & item).size.x > 0)
      clickOn(name, "menu." & item, done)

    # an entry the database gets while a confirmation is open (another file's edits written,
    # then the list asked for again, as an agent's "list file memory" does): the newest, so the
    # rows move under the confirmation
    let newerFile = fx.dir / "newer.sgy"
    writeFile(newerFile, newString(9000))
    var newerKey = ""

    proc stored(key: string): bool =
      ## Whether the database holds the content named by `key`.
      var rows: seq[ContentRow] = @[]
      readDb(db, proc (d: Database) = rows = d.listContents(1_000_000))
      rows.anyIt(recordKey(it.id) == key)

    proc removal(name, button: string; goes: proc (): string; relist = false) =
      ## A click in the window (it acts only once focused), the button, the
      ## confirmation naming what goes, then Remove; with `relist`, the list
      ## asked for again with an entry more while the confirmation is open.
      clickOn(name & ": the window", "memory.about", proc (f: FrameInfo): bool = wait > 3)
      clickOn(name, button, proc (f: FrameInfo): bool =
        result = f.markOf("memory.confirm").size.x > 0 and wait > 4
        if result and shots.len > 0 and goes() == oldKey:
          doAssert f.savePng(shots / "file-memory-confirm.png"))
      step(name & ": asks first", noop, proc (f: FrameInfo): bool =
        result = wait > 3
        if result:
          doAssert f.core.memoryList.records.len > 0 and stored(goes()),
            "the removal did not ask first")
      if relist:
        step(name & ": listed again meanwhile", proc (f: FrameInfo) =
          var newer: EditLists
          newer.lists[teKilled] = @[4]
          newerKey = recordKey(seed(db, 9000, 3, "newer.sgy", newerFile,
            getTime() + initDuration(hours = 1), newer))
          f.apply(Command(kind: ckFileMemory, origin: coAgent)), proc (f: FrameInfo): bool =
          f.core.memoryList.listed and not f.core.memoryList.listing and
            f.core.memoryList.records.anyIt(it.doc == newerKey))
      clickOn(name & ": remove", "memory.confirm.remove", proc (f: FrameInfo): bool =
        f.markOf("memory.confirm").size.x == 0 and
          f.core.memoryList.records.allIt(it.doc != goes()))
      step(name & ": removed from the database", noop, proc (f: FrameInfo): bool =
        result = f.core.allWritten and not stored(goes())
        if result and relist:
          doAssert stored(goneKey) and stored(newerKey),
            "the confirmation removed another entry than the one it named")

    const phase = "reading its first and last bytes"
    var editClicked = false
    var itemClicked = false
    step("the file is still being identified", noop, proc (f: FrameInfo): bool =
      f.core.sessions.len == 1 and f.core.recordState(path) == rsReading and
        inStep(phase).len == 1)
    step("Remove old records dimmed while identifying", noop, proc (f: FrameInfo): bool =
      if f.core.recordState(path) != rsReading or inStep(phase).len == 0: return false
      if f.markOf("memory").size.x == 0:
        if f.markOf("menu.File memory...").size.x > 0 and not itemClicked:
          f.click(f.markOf("menu.File memory...").centre)
          itemClicked = true
        elif f.markOf("menu.Edit").size.x > 0 and not editClicked:
          f.click(f.markOf("menu.Edit").centre)
          editClicked = true
        return false
      result = f.markOf("memory.compact.disabled").size.x > 0 and
        f.markNames("memory.compact tip").anyIt(IdentifyingWhy in it)
      if result: releaseStep(phase))
    step("shown", noop, proc (f: FrameInfo): bool =
      f.panel.laidOut and f.core.sessions.len == 1 and f.core.decided(path))
    step("File memory opens by itself on the plan", noop, proc (f: FrameInfo): bool =
      result = f.markOf("memory").size.x > 0 and f.core.recordsPage.offers == 1 and
        f.core.recordsPage.plan.anyIt(recordKey(it.id) == oldKey) and
        f.messages.anyIt("1 file was not seen since" in it.text)
      if result: doAssert stored(oldKey), "the plan shown by itself removed something")
    menu("Edit > File memory... closes it", "Edit", "File memory...", proc (f: FrameInfo):
      bool = f.markOf("memory").size.x == 0)
    var q: Vec2
    step("the plot takes the keys", proc (f: FrameInfo) =
      q = f.pointAt(killed)
      f.moveMouse(q), proc (f: FrameInfo): bool = wait > 3 and f.pick.found)
    step("a click in the plot", proc (f: FrameInfo) = f.click(q), proc (f: FrameInfo): bool =
      wait > 3)
    step("Esc", proc (f: FrameInfo) = f.chord(skEscape), proc (f: FrameInfo): bool =
      wait > 3 and f.core.selection.selected.len == 0)
    step("over the trace", proc (f: FrameInfo) = f.moveMouse(q), proc (f: FrameInfo): bool =
      wait > 3 and f.pick.found)
    keyed("K kills it", skK, {}, true)
    clickOn("a click in Messages", "messages", proc (f: FrameInfo): bool = wait > 4)
    keyed("Ctrl+Z in Messages", skZ, {smCtrl}, false)
    keyed("Ctrl+Shift+Z in Messages", skZ, {smCtrl, smShift}, true)
    keyed("Ctrl+Z again", skZ, {smCtrl}, false)
    keyed("Ctrl+Y", skY, {smCtrl}, true)
    clickOn("the Edit menu", "menu.Edit", proc (f: FrameInfo): bool =
      result = f.markOf("menu.Undo").size.x > 0 and wait > 4
      if result and shots.len > 0: doAssert f.savePng(shots / "edit-menu.png"))
    step("closed", proc (f: FrameInfo) = f.chord(skEscape), proc (f: FrameInfo): bool =
      f.markOf("menu.Undo").size.x == 0)
    menu("Edit > Undo", "Edit", "Undo", proc (f: FrameInfo): bool = not f.isKilled)
    menu("Edit > Redo", "Edit", "Redo", proc (f: FrameInfo): bool = f.isKilled)
    step("written to the database", noop, proc (f: FrameInfo): bool =
      f.core.allWritten and f.core.remembering(path).content > 0 and
        editsIn(db, path).lists[teKilled].len == 1)
    menu("Edit > File memory...", "Edit", "File memory...", proc (f: FrameInfo): bool =
      f.markOf("memory").size.x > 0 and f.core.memoryList.listed and
        not f.core.memoryList.listing)
    step("three files listed", noop, proc (f: FrameInfo): bool =
      result = wait > 3 and f.markOf("memory.row.2").size.x > 0
      if result:
        doAssert f.core.memoryList.records.len == 3, $f.core.memoryList.records.len
        doAssert f.core.memoryList.records[0].path == path, "the newest opened is not first"
        if shots.len > 0: doAssert f.savePng(shots / "file-memory.png"))
    step("where it is kept said", noop, proc (f: FrameInfo): bool =
      let words = aboutWords(f.core.recordsFile, f.core.project.doc.name)
      doAssert f.core.recordsFile == db and "working database of the project " &
        f.core.project.doc.name & ", kept on this computer at " & db in words, words
      f.markOf("memory.about").size.x > 0)
    step("what the database holds shown", noop, proc (f: FrameInfo): bool =
      let page = f.core.recordsPage
      page.counted and f.markOf("memory.counts").size.x > 0 and
        page.dbCounts.withEdits == 3 and page.dbCounts.bytes > 0)
    removal("Remove those not opened for 90 days", "memory.old", (proc (): string = oldKey),
      relist = true)
    removal("Remove the gone", "memory.gone", (proc (): string = goneKey))
    clickOn("the newer, selected", "memory.row.0", proc (f: FrameInfo): bool = wait > 3)
    removal("Remove the newer, selected", "memory.remove", (proc (): string = newerKey))
    clickOn("the file shown, selected", "memory.row.0", proc (f: FrameInfo): bool = wait > 3)
    var shownDoc = ""
    step("its entry", noop, proc (f: FrameInfo): bool =
      shownDoc = recordKey(ContentId(f.core.remembering(path).content))
      f.core.remembering(path).content > 0)
    clickOn("Remove: the window", "memory.about", proc (f: FrameInfo): bool = wait > 3)
    clickOn("Remove", "memory.remove", proc (f: FrameInfo): bool =
      f.markOf("memory.confirm").size.x > 0)
    clickOn("Remove: confirmed", "memory.confirm.remove", proc (f: FrameInfo): bool =
      not f.isKilled and f.core.remembering(path).content == 0)
    step("its entry removed", noop, proc (f: FrameInfo): bool =
      f.core.allWritten and not stored(shownDoc))
    step("Messages says so", noop, proc (f: FrameInfo): bool =
      var said: seq[string]
      for m in f.messages:
        if "Forgot " in m.text: said.add m.text
      doAssert said.len == 4, $said
      doAssert "old.sgy (2 killed" in said[0] and "gone.sgy (all reversed" in said[1] and
        "newer.sgy (1 killed" in said[2], $said
      true)
    clickOn("Refresh", "memory.refresh", proc (f: FrameInfo): bool =
      let page = f.core.recordsPage
      wait > 3 and not page.looking and page.planned and page.plan.len == 1 and
        page.plan[0].id == bare and f.markOf("memory.plan").size.x > 0)
    clickOn("Remove old records", "memory.compact", proc (f: FrameInfo): bool =
      result = f.markOf("memory.compact.confirm").size.x > 0 and wait > 4
      if result and shots.len > 0: doAssert f.savePng(shots / "file-memory-compact.png"))
    step("Remove old records asks first", noop, proc (f: FrameInfo): bool =
      result = wait > 3
      if result: doAssert stored(recordKey(bare)), "the compaction did not ask first")
    clickOn("Remove old records: confirmed", "memory.compact.go", proc (f: FrameInfo): bool =
      f.markOf("memory.compact.confirm").size.x == 0 and f.core.recordsPage.compactions == 1 and
        not f.core.recordsPage.compacting)
    step("removed", noop, proc (f: FrameInfo): bool =
      result = not stored(recordKey(bare)) and f.core.recordsPage.plan.len == 0
      if result:
        doAssert f.messages.anyIt("Removed old records: 1 file forgotten" in it.text))
    proc ageField(f: FrameInfo): Vec2 =
      ## Inside the age limit's text, left of its - and + buttons.
      let r = f.markOf("memory.age")
      vec2(round(r.pos.x + 12), round(r.pos.y + r.size.y / 2))
    step("the age limit: point", proc (f: FrameInfo) = f.moveMouse(f.ageField),
      proc (f: FrameInfo): bool = wait > 2 and f.markOf("memory.age").size.x > 0)
    step("the age limit", proc (f: FrameInfo) = f.click(f.ageField), proc (f: FrameInfo):
      bool = wait > 3)
    step("its 365 taken away", proc (f: FrameInfo) =
      f.chord(skEnd)
      for _ in 1 .. 3: f.chord(skBackspace), proc (f: FrameInfo): bool = wait > 4)
    step("30 days typed", proc (f: FrameInfo) = f.typeText("30"), proc (f: FrameInfo): bool =
      f.core.settings.recordsAgeDays == 30)
    step("Enter", proc (f: FrameInfo) = f.chord(skEnter), proc (f: FrameInfo): bool =
      wait > 3 and not f.core.recordsPage.looking and f.core.recordsPage.planned)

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

    installSteps()
    holdStep(phase)
    let code = run(RunOptions(persist: true, configDir: some(config),
      logDir: some(fx.dir / "logs"), openPaths: @[path], windowSize: (1600, 1000),
      theme: forceDark, userThemeDir: some(fx.dir / "no-user-themes"),
      indexCacheDir: some(fx.dir / "cache"), onFrame: onFrame))
    releaseStep(phase)
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name
    doAssert (readFile(path), getLastModificationTime(path)) == before, "the file changed"
    doAssert "(recordsAgeDays 30)" in readFile(config / "settings.nif"),
      "the age limit typed was not saved"
    echo "tguimemory: ", steps.len, " steps"

    steps.setLen(0)
    at = 0
    started = false
    menu("File memory without a project", "Edit", "File memory...", proc (f: FrameInfo): bool =
      f.markOf("memory.refresh").size.x > 0 and f.core.memoryList.listed)
    step("File memory controls without a project", noop, proc (f: FrameInfo): bool =
      doAssert not f.core.inProject
      let reply = parseJson(f.core.stateReport(f.frontend, """{"parts":["memoryOptions"]}"""))
      let rows = parseJson(reply["content"][0]["text"].getStr)["memoryOptions"]["options"]
      const ids = ["memory.remove", "memory.gone", "memory.refresh", "memory.compact",
        "memory.old", "memory.days", "memory.age", "memory.confirm.remove",
        "memory.confirm.cancel", "memory.compact.go", "memory.compact.cancel"]
      doAssert rows.elems.mapIt(it["id"].getStr) == @ids, "File memory rows are out of order"
      for row in rows:
        let id = row["id"].getStr
        let enabled = id in ["memory.remove", "memory.refresh", "memory.old", "memory.days",
          "memory.age"]
        doAssert row["available"].getBool == enabled, id
        if id == "memory.days":
          doAssert row["value"].getStr == "", "memoryOptions exposed the window's days"
      true)
    clickOn("try refreshing without a database", "memory.refresh", proc (f: FrameInfo): bool =
      wait > 3 and f.core.memoryList.problems.anyIt("nothing is remembered" in it))
    doAssert run(RunOptions(windowSize: (1600, 1000), theme: forceDark,
      userThemeDir: some(fx.dir / "no-user-themes"), indexCacheDir: some(fx.dir / "cache"),
      onFrame: onFrame)) == 0
    doAssert failed.len == 0 and at == steps.len, failed

when isMainModule:
  main()
