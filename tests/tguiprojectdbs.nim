## Project > Database > Project databases..., headless, driven by real clicks: the window
## lists this computer's project databases, newest last-opened first, a click on Size sorts
## by size, Delete is off for the open project's database, Cancel keeps a database, and
## Delete removes the one confirmed and leaves the project folder.
##
## A project folder moved on this computer, opened: the question of the database kept for its
## old folder, which is gone, shows in the middle of the window; Use it here renames that
## database to the folder's key and opens it. With `VIEWSEG_SCREENSHOTS` set, a picture of the
## question is saved there (`records-find.png`). Leaving the project closes the question.
## Seen to fail: with the dialog left out of the frame, "Project databases stopped at the
## moved project's question".
##
## Seen to fail: with the menu item left out, "Project databases did not open". With the
## open project's Delete left enabled, "the open project's Delete was on". With Cancel
## deleting, "Cancel removed the database". With the confirm button sending no deletion,
## "Delete did not remove the database".
##
## Needs a display: run under
## `env -u WAYLAND_DISPLAY xvfb-run -a -s "-screen 0 1920x1080x24"`.

import std/[monotimes, options, os, strutils]
import viewSEG/core/[geometry, project, projectnif, state]
import viewSEG/core/app/[dbfind, projectdbs]
import viewSEG/core/records/[projectdbfiles, queries, schema, travelnames]
import viewSEG/core/store/db
import viewSEG/ui/imgui/app
import utils/[fixtures, records, waiting]

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool

func centre(r: Rect): Vec2 = vec2(r.pos.x + r.size.x / 2, r.pos.y + r.size.y / 2)

proc click(f: FrameInfo; at: Vec2) =
  f.moveMouse(at)
  f.pressMouse(at, true)
  f.pressMouse(at, false)

proc hasMark(f: FrameInfo; name: string): bool =
  f.markOf(name).size.x > 0

proc above(f: FrameInfo; a, b: string): bool =
  let (ra, rb) = (f.markOf("projectdbs.row." & a), f.markOf("projectdbs.row." & b))
  ra.size.y > 0 and rb.size.y > 0 and ra.pos.y < rb.pos.y

proc plant(config, id, folder, name: string; at: int64): string =
  ## A closed project database under `config`, stamped, and its key.
  result = projectKey(id, canonicalFolder(folder))
  let path = localDir(config, result) / WorkingName
  createDir(path.parentDir)
  var c = open(path, RecordsAppId, Migrations, dmReadWrite)
  try:
    c.stampOpened(OpenStamp(folder: folder, name: name, at: at))
  finally:
    c.close()

proc main*() =
  withFixtures fx:
    let config = fx.dir / "config"
    createDir(config)
    createDir(fx.dir / "cache")
    createDir(fx.dir / "logs")
    let tOlder = 1_700_000_000_000_000_000'i64
    let older = plant(config, 'a'.repeat(32), fx.dir / "Old folder", "Older", tOlder)
    let newer = plant(config, 'b'.repeat(32), fx.dir / "New folder", "Newer",
      tOlder + 86_400_000_000_000'i64)
    writeFile(localDir(config, older) / (WorkingName & "-wal"), "x".repeat(2_000_000))
    let olderDb = localDir(config, older) / WorkingName
    # a project moved on this computer: its database is kept for the folder it left
    let movedId = 'c'.repeat(32)
    let moved = fx.dir / "Moved"
    createDir(moved)
    writeFile(documentOf(moved), projectDocument(ProjectDoc(id: movedId, name: "Moved")))
    let kept = plant(config, movedId, fx.dir / "Was here", "Moved", tOlder)
    let takenDb = localDir(config, projectKey(movedId, canonicalFolder(moved))) / WorkingName
    let opts = RunOptions(windowSize: (1600, 1000), theme: forceDark, persist: true,
      configDir: some(config), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]))
    var steps: seq[Step]
    var wait = 0
    var since = getMonoTime()
    var openKey = ""
    var projectDir = ""
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    step("in the main window", proc (f: FrameInfo) = f.keepInMainWindow(),
      proc (f: FrameInfo): bool = true)
    step("a project", proc (f: FrameInfo) = discard,
      proc (f: FrameInfo): bool =
      if f.core.inProject and f.core.recordsReady:
        projectDir = f.core.project.dir
        true
      else: false)
    proc openWindow(f: FrameInfo): bool =
      if f.hasMark("projectdbs"): return true
      if f.hasMark("menu.Project databases..."):
        if wait mod 6 == 0: f.click(f.markOf("menu.Project databases...").centre)
      elif f.hasMark("menu.Database"):
        f.moveMouse(f.markOf("menu.Database").centre)
      elif wait mod 8 == 0:
        f.click(f.markOf("menu.Project").centre)
      false
    step("Project databases", proc (f: FrameInfo) = discard, openWindow)
    proc listed(f: FrameInfo): bool =
      let page = f.core.projectDbs
      if not page.listed or page.listing: return false
      for d in page.dbs:
        if d.place == dpThis: openKey = d.key
      openKey.len > 0 and f.above(newer, older)
    step("listed, newest first", proc (f: FrameInfo) = discard, listed)
    var sortAt = vec2(0, 0)
    step("sort by size", proc (f: FrameInfo) = discard,
      proc (f: FrameInfo): bool =
      if wait == 3:
        sortAt = f.markOf("projectdbs.header Size").centre
        f.moveMouse(sortAt)
      elif wait == 5: f.pressMouse(sortAt, true)
      elif wait == 7: f.pressMouse(sortAt, false)
      wait > 12 and f.above(older, newer))
    step("focus", proc (f: FrameInfo) = f.click(f.markOf("projectdbs.about").centre),
      proc (f: FrameInfo): bool = wait > 2)
    var rowAt = vec2(0, 0)
    proc clickRow(f: FrameInfo; key: string; start: int) =
      if wait == start:
        let r = f.markOf("projectdbs.row." & key)
        rowAt = vec2(r.pos.x + 12, r.pos.y + r.size.y / 2)
        f.moveMouse(rowAt)
      elif wait == start + 2: f.pressMouse(rowAt, true)
      elif wait == start + 4: f.pressMouse(rowAt, false)
    step("the open project", proc (f: FrameInfo) = discard,
      proc (f: FrameInfo): bool =
      f.clickRow(openKey, 3)
      wait > 10 and f.hasMark("projectdbs.selected " & openKey) and
        f.hasMark("projectdbs.delete.disabled"))
    step("an old database", proc (f: FrameInfo) = discard,
      proc (f: FrameInfo): bool =
      f.clickRow(older, 3)
      wait > 10 and f.hasMark("projectdbs.selected " & older) and
        not f.hasMark("projectdbs.delete.disabled"))
    proc askShows(f: FrameInfo): bool =
      if not f.hasMark("projectdbs.confirm"): return false
      for n in f.markNames("projectdbs.ask "):
        if "Older" in n and "byte" in n: return true
      false
    step("the question", proc (f: FrameInfo) = f.click(f.markOf("projectdbs.delete").centre),
      askShows)
    step("Cancel", proc (f: FrameInfo) =
      f.click(f.markOf("projectdbs.confirm.cancel").centre),
      proc (f: FrameInfo): bool =
        not f.hasMark("projectdbs.confirm") and fileExists(olderDb))
    step("the question again", proc (f: FrameInfo) =
      f.click(f.markOf("projectdbs.delete").centre), askShows)
    proc gone(f: FrameInfo): bool =
      if fileExists(olderDb) or f.core.projectDbs.removing: return false
      for e in f.core.log:
        if "Deleted the project database" in e.text and "Older" in e.text: return true
      false
    step("Delete", proc (f: FrameInfo) =
      f.click(f.markOf("projectdbs.confirm.delete").centre), gone)
    step("the moved project's question", proc (f: FrameInfo) =
      f.apply(Command(kind: ckOpenProject, projectPath: moved)),
      proc (f: FrameInfo): bool =
        f.core.dbFind.asking and f.hasMark("records.find.use") and
          f.core.project.dir == moved)
    step("left: the question goes", proc (f: FrameInfo) =
      f.apply(Command(kind: ckCloseProject)),
      proc (f: FrameInfo): bool =
        f.core.project.dir != moved and f.core.projectOpening.len == 0 and
          not f.core.dbFind.asking and not f.hasMark("records.find"))
    step("asked again", proc (f: FrameInfo) =
      f.apply(Command(kind: ckOpenProject, projectPath: moved)),
      proc (f: FrameInfo): bool =
        f.core.dbFind.asking and f.hasMark("records.find.use") and
          f.core.project.dir == moved)
    proc picture(f: FrameInfo) =
      let shots = getEnv("VIEWSEG_SCREENSHOTS")
      if shots.len > 0:
        createDir(shots)
        doAssert f.savePng(shots / "records-find.png"), "cannot save the screenshot"
    step("its picture", picture, proc (f: FrameInfo): bool = true)
    step("Use it here", proc (f: FrameInfo) = f.click(f.markOf("records.find.use").centre),
      proc (f: FrameInfo): bool =
      not f.core.dbFind.asking and not f.core.dbFind.taking and f.core.recordsReady and
        f.core.recordsFile == takenDb)
    var at = 0
    var started = false
    var failed = ""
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
        if wait >= 3 and steps[at].done(f):
          inc at
          started = false
        elif overdue(wait, 500, since):
          failed = steps[at].name
          f.stop()
    var o = opts
    o.onFrame = onFrame
    let code = run(o)
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, "Project databases stopped at " & failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name
    doAssert not fileExists(olderDb), "Delete did not remove the database"
    doAssert fileExists(localDir(config, newer) / WorkingName), "another database was removed"
    doAssert dirExists(projectDir), "the project folder was removed"
    doAssert fileExists(takenDb) and not dirExists(localDir(config, kept)),
      "the kept database was not taken"

when isMainModule:
  main()
