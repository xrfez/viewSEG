## GUI dismissal through the title bar, Escape and an SDL viewport close request.
## With About's nil open flag restored, its desktop close request leaves it open.
## Without Seismic's redock on desktop close, it stays outside the main dock.
## Redocking with a popup open loses Store as reference. Without focus on return,
## Seismic stays behind Missing traces. Reopening either shot-log dialog over the
## quit question leaves both hidden.
## Without beginModal's deferral of a close request, a dialog in the same viewport closes too.
## Without the dismissed answer, records.find leaves its database unopened and leave.ask
## opens again.

import std/[assertions, monotimes, options, os, sequtils, strutils]
import imguin/[cimgui, impl_sdl3]
import sdl3_nim
import viewSEG/core/[edits, geometry, state]
from viewSEG/core/app/dbfind import asking
from viewSEG/core/app/jobcountcommit import ClearPhase
from viewSEG/core/analysis import avEnvelope
from viewSEG/core/project import documentOf
from viewSEG/core/projectnif import projectDocument
from viewSEG/core/references import indexPath, referencesFolder
import viewSEG/core/records/[queries, schema, travelnames]
import viewSEG/core/store/db
import viewSEG/ui/imgui/[app, placement]
import utils/[fixtures, jobseed, steps]
from utils/records import recordsReady
from utils/waiting import overdue

type
  CloseWith = enum
    Desktop, TitleBar, Escape, Button

  Seed = enum
    Empty, Record, Project, Survey, ShotLog, ShotMap, Compare, Spectrum, Analysis
    MovedDatabase, FolderDatabase, OtherDatabase, ReplaceShots, Reference
    BusyProject, FileMemory, DamagedReferences, Trace, SurveyCrs

  Dialog = object
    id, cancel, name: string
    steps: seq[string]
    seed: Seed
    insideOnly: string

const CloseMain = "the desktop closes the main window" ## a step of a `Dialog`

const dialogs = [
  Dialog(id: "about", cancel: "about.close", steps: @["menu.Help", "menu.About viewSEG"]),
  Dialog(id: "cmp.gather", cancel: "cmp.gather.cancel",
    steps: @["menu.Process", "menu.CMP gather..."],
    insideOnly: "CMP gather is fixed to the center of the main viewport"),
  Dialog(id: "savelayout", name: "Save layout##savelayout", cancel: "save layout.cancel",
    seed: Project, steps: @["menu.Window", "menu.Save layout as..."]),
  Dialog(id: "reopen", cancel: "reopen.cancel", seed: Record,
    steps: @["menu.File", "menu.Reopen with options..."]),
  Dialog(id: "survey.clear", cancel: "survey.clear.cancel", seed: Survey,
    steps: @["menu.Project", "~menu.Survey", "menu.Clear survey"]),
  Dialog(id: "shotlog.clear", cancel: "shotlog.clear.cancel", seed: ShotLog,
    steps: @["menu.Project", "~menu.Shot log", "menu.Clear shot log..."]),
  Dialog(id: "shotlog.import", cancel: "shotlog.cancel", seed: ShotMap),
  Dialog(id: "jobcounts.clear", cancel: "jobcounts.clear.cancel", seed: Project,
    steps: @["menu.Project", "menu.Clear job counts..."]),
  Dialog(id: "generate-reference", cancel: "generate.cancel", seed: Project,
    steps: @["menu.Project", "menu.Generate a reference..."]),
  Dialog(id: "crs.chooser", cancel: "crs.cancel", seed: Project,
    steps: @["menu.Project", "menu.Project settings...", "project.crs", "project.crs.change"]),
  Dialog(id: "crs.surveyfiles", cancel: "crs.cancel", seed: SurveyCrs,
    steps: @["files.crs.choose"]),
  Dialog(id: "records.find", cancel: "records.find.new", seed: MovedDatabase),
  Dialog(id: "records.import", cancel: "records.import.cancel", seed: FolderDatabase,
    steps: @["menu.Project", "~menu-submenu.Database", "menu.project.database.import"]),
  Dialog(id: "leave.ask", cancel: "leave.ask.stay", seed: BusyProject,
    steps: @["menu.File", "menu.Quit"]),
  Dialog(id: "shotlog.question", cancel: "shotlog.question.cancel", seed: ReplaceShots),
  Dialog(id: "stamove", cancel: "stamove.cancel", seed: Survey,
    steps: @["!plot.data", "~plot.menu.stamove", "plot.menu.stamove.dialog"]),
  Dialog(id: "memory.confirm", cancel: "memory.confirm.cancel", seed: FileMemory,
    steps: @["menu.Edit", "menu.File memory...", "memory.gone"]),
  Dialog(id: "memory.compact.confirm", cancel: "memory.compact.cancel", seed: FileMemory,
    steps: @["menu.Edit", "menu.File memory...", "memory.compact"]),
  Dialog(id: "projectdbs.confirm", cancel: "projectdbs.confirm.cancel", seed: OtherDatabase,
    steps: @["menu.Project", "~menu-submenu.Database", "menu.Project databases...",
      "projectdbs.row.", "projectdbs.delete"]),
  Dialog(id: "store-reference", cancel: "store.cancel", seed: Trace,
    steps: @["!plot.data", "plot.menu.store"]),
  Dialog(id: "refs.confirm", cancel: "references.confirm.cancel", seed: Reference,
    steps: @["menu.View", "~menu-submenu.Grids", "menu.Reference archive...",
      "references.row.0", "references.selected"]),
  Dialog(id: "reference-index-overwrite", cancel: "references.overwrite.cancel",
    seed: DamagedReferences),
  Dialog(id: "missing.addjob.ask", cancel: "missing.addjob.cancel", seed: Survey,
    steps: @["menu.View", "~menu-submenu.Grids", "menu.window.missing", "missing.addjob"]),
  Dialog(id: "quality.addjob.ask", cancel: "quality.addjob.cancel", seed: Survey,
    steps: @["menu.View", "~menu-submenu.Grids", "menu.window.quality", "quality.addjob"])
]

const windowsWithX = [
  Dialog(id: "files"), Dialog(id: "records"), Dialog(id: "map"),
  Dialog(id: "headers"), Dialog(id: "Messages"),
  Dialog(id: "jobs", steps: @["menu.View", "~menu-submenu.Windows", "menu.window.jobs"]),
  Dialog(id: "spectrum", steps: @["menu.View", "~menu-submenu.Windows", "menu.window.spectrum"]),
  Dialog(id: "aux", seed: Record,
    steps: @["menu.View", "~menu-submenu.Windows", "menu.window.aux"]),
  Dialog(id: "shotlog", steps: @["menu.View", "~menu-submenu.Grids", "menu.window.shotlog"]),
  Dialog(id: "rules", steps: @["menu.View", "~menu-submenu.Grids", "menu.window.rules"]),
  Dialog(id: "quality", steps: @["menu.View", "~menu-submenu.Grids", "menu.window.quality"]),
  Dialog(id: "missing", steps: @["menu.View", "~menu-submenu.Grids", "menu.window.missing"]),
  Dialog(id: "vibfolder", steps: @["menu.View", "~menu-submenu.Grids", "menu.window.vibfolder"]),
  Dialog(id: "output", seed: Record, steps: @["menu.File", "menu.Output..."]),
  Dialog(id: "output.text", seed: Record,
    steps: @["menu.File", "menu.Output...", "output.text.edit"]),
  Dialog(id: "output.binary", seed: Record,
    steps: @["menu.File", "menu.Output...", "output.binary.edit"]),
  Dialog(id: "shortcuts", steps: @["menu.Help", "menu.Keyboard shortcuts"]),
  Dialog(id: "leap", steps: @["menu.Tools", "menu.Leap seconds..."]),
  Dialog(id: "settings", steps: @["menu.Project", "menu.Program settings..."]),
  Dialog(id: "project", steps: @["menu.Project", "menu.Project settings..."]),
  Dialog(id: "newproject", steps: @["menu.Project", "menu.New project..."]),
  Dialog(id: "projectdbs", steps: @["menu.Project", "~menu.Database", "menu.Project databases..."]),
  Dialog(id: "memory", steps: @["menu.Edit", "menu.File memory..."]),
  Dialog(id: "join", steps: @["menu.View", "~menu-submenu.Grids", "menu.window.join"]),
  Dialog(id: "refs", steps: @["menu.View", "~menu-submenu.Grids", "menu.Reference archive..."]),
  Dialog(id: "compare", seed: Compare),
  Dialog(id: "fft-1", seed: Spectrum),
  Dialog(id: "newplot-1", seed: Analysis),
  Dialog(id: "cutgather", seed: ShotLog,
    steps: @["menu.File", "menu.Slice by shot log..."]),
  Dialog(id: "refview-1", seed: Reference)
]

const
  # Dialogs open while the desktop closes Seismic. The last one takes the place of another.
  overSeismic = [
    Dialog(id: "about", cancel: "about.close", steps: @["menu.View", "~menu-submenu.Grids",
      "menu.window.missing", "menu.Help", "menu.About viewSEG"]),
    Dialog(id: "store-reference", cancel: "store.cancel", seed: Trace,
      steps: @["!plot.data", "plot.menu.store"]),
    Dialog(id: "cmp.gather", cancel: "cmp.gather.cancel",
      steps: @["menu.Process", "menu.CMP gather..."]),
    Dialog(id: "records.find", cancel: "records.find.new", seed: MovedDatabase),
    Dialog(id: "leave.ask", cancel: "leave.ask.stay", seed: BusyProject,
      steps: @["menu.File", "menu.Quit"]),
    Dialog(id: "leave.ask", cancel: "leave.ask.stay", seed: BusyProject,
      steps: @["menu.Help", "menu.About viewSEG", CloseMain])
  ]
  ProjectId = "0123456789abcdef0123456789abcdef"
  ProjectSeeds = {Project, Survey, ShotLog, ShotMap, ReplaceShots,
    MovedDatabase, FolderDatabase, OtherDatabase, Reference, BusyProject, FileMemory,
    DamagedReferences, SurveyCrs}
  Sweep = GeneratedReference(name: "Test sweep", law: rlLinear, f1Hz: 8, f2Hz: 40,
    durationMs: 200, dtMs: 2, amplitude: 1)
  DamagedIndex = "damaged index for the dismissal test"

proc plantDatabase(path, folder: string) =
  createDir(path.parentDir)
  var conn = open(path, RecordsAppId, Migrations, dmReadWrite)
  defer: conn.close()
  conn.stampOpened(OpenStamp(folder: folder, name: "Dialog checks", at: 100_000_000))

proc plantMemory(db, folder: string) =
  const seen = 1_577_836_800_000_000_000'i64
  var conn = open(db, RecordsAppId, Migrations, dmReadWrite)
  defer: conn.close()
  conn.writing ch:
    let edited = conn.upsertContent(ch, 5000, 1, none(uint64), 0, seen)
    let bare = conn.upsertContent(ch, 5000, 2, none(uint64), 0, seen)
    doAssert conn.upsertSighting(ch, edited, folder / "old.sgy", "old.sgy", seen, seen)
    doAssert conn.upsertSighting(ch, bare, folder / "bare.sgy", "bare.sgy", seen, seen)
    var saved: EditLists
    saved.lists[teKilled] = @[1, 2]
    doAssert conn.writeEdits(ch, edited, 0, saved.toEditsRow(seen)).outcome == ewWritten

proc click(f: FrameInfo; at: Vec2; button = 1) =
  f.moveMouse(at)
  f.pressMouse(at, true, button)
  f.pressMouse(at, false, button)

proc clickMark(f: FrameInfo; mark: string): bool =
  let hovering = mark.startsWith("~")
  let right = mark.startsWith("!")
  if f.markOf(mark & ".off").size.x > 0 or f.markOf(mark & ".disabled").size.x > 0:
    return false
  let r = f.markOf(if hovering or right: mark[1..^1] else: mark)
  result = r.size.x > 0
  if result:
    let at = vec2(r.pos.x + r.size.x / 2, r.pos.y + r.size.y / 2)
    if hovering: f.moveMouse(at)
    else: f.click(at, if right: 3 else: 1)

proc escape(f: FrameInfo) =
  f.pressKey(skEscape, true)
  f.pressKey(skEscape, false)

proc desktopClose(w: ptr ImGuiWindow) =
  let vp = w.Viewport.internal_ImGuiViewport
  doAssert vp.ID != igGetMainViewport().ID, $w.Name & " is inside the main window"
  let id = SDL_WindowID(cast[uint](vp.PlatformHandle))
  doAssert SDL_GetWindowFromID(id) != nil, $w.Name & " has no desktop window"
  var event: SDL_Event
  event.window = struct_SDL_WindowEvent(type_field: SDL_EVENT_WINDOW_CLOSE_REQUESTED,
    windowID: id)
  doAssert SDL_PushEvent(addr event), "could not send the desktop close request"

proc titleCloseAt(f: FrameInfo; w: ptr ImGuiWindow): Vec2 =
  doAssert w.HasCloseButton, $w.Name & " has no title-bar X"
  if w.DockIsActive:
    let at = f.tabCloseAt(($w.Name).split("###")[^1])
    doAssert at.x > 0, $w.Name & " has no dock tab X"
    return at
  let origin = igGetMainViewport().Pos
  let scale = igGetIO_Nil().DisplayFramebufferScale
  let pad = igGetStyle().FramePadding
  let font = w.TitleBarHeight - 2 * pad.y
  vec2((w.Pos.x + w.Size.x - pad.x - font / 2 - origin.x) * scale.x,
    (w.Pos.y + w.TitleBarHeight / 2 - origin.y) * scale.y)

proc detach(f: FrameInfo; w: ptr ImGuiWindow) =
  if w.DockIsActive: igDockContextProcessUndockWindow(igGetCurrentContext(), w, true)
  let main = f.mainWindowRect
  igSetWindowPos_WindowPtr(w, ImVec2_c(x: main.pos.x + main.size.x + 24, y: 120),
    ImGui_Cond_Always.cint)

proc checkDialog(dialog: Dialog; how: CloseWith; closeSeismic = false; quitOver = false) =
  ## Try closing detached Seismic twice, with the dialog open and after dismissal,
  ## or ask to quit over a shot-log dialog and answer Stay before dismissing it.
  withFixtures fx:
    let busy = dialog.seed == BusyProject or quitOver
    let label = dialog.id & " via " & $how & (if closeSeismic: " after Seismic" else: "")
    let since = getMonoTime()
    let id = if dialog.name.len > 0: dialog.name else: "###" & dialog.id
    let config = fx.dir / "config"
    var opts = RunOptions(windowSize: (1280, 980), configDir: some(config),
      logDir: some(fx.dir / "logs"), indexCacheDir: some(fx.dir / "cache"),
      userThemeDir: some(fx.dir / "no-user-themes"), persist: true)
    var shots, otherKey, otherDb, replacement, damagedPath, degrees: string
    var survey: seq[JoinFile] = @[]
    if dialog.seed in ProjectSeeds:
      writeFile(documentOf(fx.dir), projectDocument(ProjectDoc(
        id: ProjectId, name: "Dialog checks")))
      if dialog.seed != MovedDatabase: opts.openPaths.add fx.dir
    if dialog.seed in {MovedDatabase, OtherDatabase}:
      let folder = fx.dir / "Previous folder"
      let project = if dialog.seed == MovedDatabase: ProjectId else: 'b'.repeat(32)
      otherKey = projectKey(project, canonicalFolder(folder))
      otherDb = localDir(config, otherKey) / WorkingName
      plantDatabase(otherDb, folder)
    if dialog.seed == FolderDatabase:
      plantDatabase(fx.dir / FolderCopyName, fx.dir)
    if dialog.seed == FileMemory or dialog.seed == BusyProject or dialog.id == "jobcounts.clear":
      let dbPath = localDir(config, projectKey(ProjectId, canonicalFolder(fx.dir))) / WorkingName
      plantDatabase(dbPath, fx.dir)
      if dialog.seed == FileMemory: plantMemory(dbPath, fx.dir)
      else: seedJobCounts(dbPath)
    if dialog.seed == DamagedReferences:
      damagedPath = indexPath(referencesFolder(fx.dir))
      createDir(damagedPath.parentDir)
      writeFile(damagedPath, DamagedIndex)
    if dialog.seed == SurveyCrs:
      degrees = fx.dir / "degrees.r"
      writeFile(degrees, "H00 SPS format version num.     SPS 2.1;\n" &
        "H20 Description of grid units   degrees;\n" &
        alignLeft("R   1001.00    101.00  1G1", 46) & "    -99.0     28.0 820.0\n")
    if dialog.seed in {Record, Spectrum, Analysis, Trace}:
      opts.openPaths.add fx.spectrumSegy()
    if dialog.seed == Survey:
      let sps = fx.surveySps()
      survey = @[JoinFile(path: sps.s, kind: jkSps), JoinFile(path: sps.r, kind: jkSps),
        JoinFile(path: sps.x, kind: jkSps)]
      opts.openPaths.add fx.stationsSegd()
    defer:
      if busy: releaseStep(ClearPhase)
    if dialog.seed in {ShotLog, ShotMap, ReplaceShots}:
      shots = fx.dir / "shots.csv"
      const first = "shot point,X,Y,gpstb,stamp\n1,10,20,1456362000000000,1772326800000000\n"
      writeFile(shots, first & "2,15,25,1456362002000000,1772326802000000\n")
      if dialog.seed == ReplaceShots:
        replacement = fx.dir / "replacement.csv"
        writeFile(replacement, first)
    var phase, at, settled, step = 0
    var checked = false
    var wasEditing = false
    var wasChoosing = false
    var layouts = 0
    var records: seq[SessionId] = @[]
    var jobGeneration = 0'i64
    proc ready(f: FrameInfo): bool =
      case dialog.seed
      of Record, Spectrum, Analysis: f.core.sessions.len > 0
      of Project, OtherDatabase, DamagedReferences: f.core.inProject
      of MovedDatabase: f.core.dbFind.asking
      of FolderDatabase: f.core.inProject and f.core.recordsReady
      of Survey: f.core.joins.len == 1
      of SurveyCrs: f.core.waitingForCrs == @[degrees]
      of ShotLog, ReplaceShots: f.core.shotTableListed
      of ShotMap: f.core.shotImportMapping.open
      of Reference: f.core.referencesLoaded and f.core.references.entries.len == 1
      of FileMemory: f.core.recordsReady
      of BusyProject: inStep(ClearPhase).len == 1
      of Trace: f.markOf("plot.data").size.x > 0
      of Empty, Compare: true

    proc startWrite(f: FrameInfo) =
      holdStep(ClearPhase)
      f.apply(Command(kind: ckClearJobCounts, jobConfirmed: true))

    proc drive(f: FrameInfo) =
      let age = f.index - at
      let w = igFindWindowByName(id.cstring)
      case phase
      of 0:
        if f.index == 1: f.moveMainWindow(50, 30)
        let needsProject = dialog.seed in {Survey, ShotLog, ShotMap, ReplaceShots, Reference,
          DamagedReferences, BusyProject, SurveyCrs}
        if f.index >= 6 and (not needsProject or f.core.inProject and f.core.recordsReady) and
            (dialog.seed != Survey or f.core.sessions.len > 0):
          case dialog.seed
          of Survey:
            let units = JoinUnits(survey: suMetres)
            f.apply(Command(kind: ckJoin, joinFile: f.core.sessions[0].id, joinFiles: survey,
              joinOptions: JoinOptions(coordinates: hcReplace), joinUnits: units))
          of ShotLog, ShotMap, ReplaceShots:
            f.apply(Command(kind: ckImportShotLog, logPath: shots, logShowMap: dialog.seed == ShotMap))
          of MovedDatabase: f.apply(Command(kind: ckOpenProject, projectPath: fx.dir))
          of Reference, DamagedReferences:
            f.apply(Command(kind: ckGenerateReference, refGenerate: Sweep))
          of BusyProject: f.startWrite()
          of SurveyCrs:
            f.apply(Command(kind: ckProjectCrs, crsCode: "EPSG:32040"))
          else: discard
          (phase, at) = (1, f.index)
      of 1:
        if dialog.seed == SurveyCrs and f.core.mapCrs.isSome and
            f.core.waitingForCrs.len == 0 and age mod 60 == 4:
          f.apply(Command(kind: ckLoadSurvey, paths: @[degrees]))
        if age >= 4 and f.ready():
          if dialog.seed == FileMemory and step < 2 and f.markOf("memory").size.x > 0:
            step = 2
            at = f.index
          elif step == dialog.steps.len:
            case dialog.seed
            of Compare: f.apply(Command(kind: ckCompareWindow, compareOpen: true))
            of Spectrum: f.apply(Command(kind: ckSpectrum, spectrumOf: MainPanel))
            of Analysis: f.apply(Command(kind: ckOpenPlot, plotView: avEnvelope))
            of ReplaceShots: f.apply(Command(kind: ckImportShotLog, logPath: replacement))
            of Reference:
              if dialog.id == "refview-1":
                f.apply(Command(kind: ckViewReference, refId: f.core.references.entries[0].id))
            else: discard
            (phase, at) = (2, f.index)
          else:
            let mark = dialog.steps[step]
            if mark == "references.selected":
              if f.markOf(mark).size.x > 0:
                if f.clickMark("references.act.delete"):
                  inc step
                  at = f.index
              elif f.clickMark("references.row.0"):
                at = f.index
            elif mark == "memory.gone" and f.core.memoryList.records.len == 0 or
                mark == "memory.compact" and f.core.recordsPage.plan.len == 0:
              discard
            elif mark == CloseMain:
              if f.windowPlace("about").inSight:
                f.sayClosed()
                inc step
                at = f.index
            elif f.clickMark(if mark == "projectdbs.row.": mark & otherKey else: mark):
              inc step
              at = f.index
      of 2:
        if w != nil:
          if w.Active and not w.Hidden:
            inc settled
            if quitOver:
              if settled == 1: f.startWrite()
              if dialog.seed == ShotMap:
                if settled == 1: doAssert f.clickMark("shotlog.pattern")
                if settled == 4: f.typeText("draft")
        if settled >= 8 and (not quitOver or inStep(ClearPhase).len == 1):
          if closeSeismic: f.detach(igFindWindowByName("###plot"))
          if how == Desktop: f.detach(w)
          elif how == TitleBar and w.Pos.y < 0:
            # An auto-sized popup can start above the test display's top edge.
            igSetWindowPos_WindowPtr(w, ImVec2_c(x: w.Pos.x, y: f.mainWindowRect.pos.y + 40),
              ImGui_Cond_Always.cint)
          if quitOver:
            f.sayClosed()
            (phase, at) = (6, f.index)
          else:
            (phase, at) = ((if closeSeismic: 5 else: 3), f.index)
      of 6: # Stay restores the draft or question while the write is still held
        if age in 3..7:
          doAssert f.windowPlace("leave.ask").inSight, "quit hidden over " & dialog.id
          doAssert not f.windowPlace(dialog.id).inSight, dialog.id & " covered quit"
        if age == 7:
          if how == Escape: f.escape()
          else: doAssert f.clickMark("leave.ask.stay")
        if age == 14:
          doAssert not f.windowPlace("leave.ask").shown, label & " did not answer Stay"
          doAssert f.windowPlace(dialog.id).inSight, label & " did not return after Stay"
          doAssert inStep(ClearPhase).len == 1, label & " interrupted the pending write"
          if dialog.seed == ShotMap:
            doAssert f.markOf("shotlog.patterntext draft").size.x > 0, "lost the draft pattern"
          # The core refuses map cancellation during a job-count write.
          releaseStep(ClearPhase)
        if age >= 14 and not f.core.jobCounts.writing:
          (phase, at) = (3, f.index)
      of 5: # the desktop closes Seismic, then the dialog's own dismissal follows
        if age == 2 and dialog.id == "cmp.gather":
          doAssert f.clickMark("cmp.gather.component")
        if age >= 7:
          doAssert f.windowPlace(dialog.id).inSight, label & " closed with Seismic"
          doAssert f.windowPlace("plot").apart, "Seismic docked under " & dialog.id
          if dialog.id == "cmp.gather":
            doAssert f.markNames("cmp.gather.component.").len > 0, "list absent at " & $age
        if age == 7: desktopClose(igFindWindowByName("###plot"))
        if age == 14:
          if dialog.id == "cmp.gather": f.escape()
          (phase, at) = (3, f.index)
      of 7: # a fresh desktop close after the dialog was answered
        if age == 7:
          let place = f.windowPlace("plot")
          doAssert place.inSight and place.docked and not place.apart,
            label & ": Seismic did not return in front"
          checked = true
          f.stop()
      of 3:
        if how == Escape:
          if dialog.id == "cmp.gather" and age == 2:
            doAssert f.clickMark("cmp.gather.component"), label & " has no component list"
          if dialog.id == "savelayout":
            if age == 1:
              doAssert f.clickMark("save layout.name"), label & " has no name field"
            if age == 4: f.typeText("Temporary layout")
        if how == TitleBar and age == 3 and w != nil and w.Active:
          f.moveMouse(f.titleCloseAt(w))
        if age == 7:
          doAssert w != nil and w.Active, label & " was never visible"
          layouts = f.core.layouts.len
          records = f.core.sessions.mapIt(it.id)
          jobGeneration = f.core.jobCounts.commitRun.generation
          case how
          of Desktop: desktopClose(w)
          of TitleBar: f.click(f.titleCloseAt(w))
          of Escape:
            wasEditing = igGetIO_Nil().WantTextInput
            wasChoosing = f.markNames("cmp.gather.component.").len > 0
            if dialog.id == "savelayout": doAssert wasEditing, label & " never edited the name"
            if dialog.id == "cmp.gather": doAssert wasChoosing, label & " never opened the list"
            f.escape()
          of Button:
            doAssert f.clickMark(dialog.cancel), label & " has no Cancel or Close button"
          (phase, at) = (4, f.index)
      else:
        if age == 6:
          if wasEditing or wasChoosing:
            doAssert w.Active, label & " closed before its input was dismissed"
            if wasChoosing:
              doAssert f.markNames("cmp.gather.component.").len == 0, label & " left its list open"
            wasChoosing = false
            wasEditing = false
            f.escape()
            at = f.index
          else:
            doAssert not w.Active, label & " is still open"
            doAssert f.core.layouts.len == layouts and f.core.sessions.mapIt(it.id) == records,
              label & " changed layouts or open records"
            if dialog.id == "jobcounts.clear" or dialog.id.endsWith(".addjob.ask"):
              doAssert not f.core.jobCounts.writing and
                f.core.jobCounts.commitRun.generation == jobGeneration,
                label & " started a job-count write"
            if dialog.seed in {Survey, SurveyCrs, ShotLog, ReplaceShots, Reference}:
              doAssert f.ready(), label & " cleared the loaded data"
            if dialog.seed == ShotMap:
              doAssert not f.core.shotImportMapping.open and not f.core.shotTableListed,
                label & " did not discard the draft shot-log map"
            if dialog.seed == ReplaceShots:
              doAssert f.core.shotImportQuestion.asked == 0, label & " left the import pending"
            if dialog.seed == MovedDatabase:
              doAssert not f.core.dbFind.asking and fileExists(otherDb),
                label & " did not leave the database in its original folder"
            if dialog.seed == OtherDatabase:
              doAssert fileExists(otherDb), label & " deleted the selected database"
            if dialog.seed == FileMemory:
              doAssert f.core.memoryList.records.len > 0 and f.core.recordsPage.compactions == 0,
                label & " removed remembered files"
            if dialog.seed == BusyProject:
              doAssert f.ready(), label & " interrupted the pending write"
              releaseStep(ClearPhase)
            if dialog.seed == DamagedReferences:
              doAssert readFile(damagedPath) == DamagedIndex and
                not fileExists(damagedPath & ".damaged"), label & " replaced the index"
            if closeSeismic:
              doAssert f.windowPlace("plot").apart, label & " deferred the desktop close"
              if dialog.id == "about":
                let tab = f.windowPlace("missing")
                doAssert tab.inSight and tab.docked, "Missing traces was not in front"
              desktopClose(igFindWindowByName("###plot"))
              (phase, at) = (7, f.index)
            else:
              checked = true
              f.stop()
      if overdue(f.index, 380, since):
        doAssert false, label & " did not reach dismissal, step " & $phase & "/" & $step
    var failure: ref AssertionDefect = nil
    opts.onFrame = proc (f: FrameInfo) =
      try:
        drive(f)
      except AssertionDefect as e:
        failure = e
        if busy: releaseStep(ClearPhase)
        f.stop()
    let status = run(opts)
    if failure != nil: raise failure
    doAssert status == 0 and checked, label & " was not checked"

proc checkSeismic() =
  withFixtures fx:
    var checked = false
    var dock: ImGuiID
    proc onFrame(f: FrameInfo) =
      let win = igFindWindowByName("###plot")
      case f.index
      of 1: f.moveMainWindow(60, 60)
      of 8:
        doAssert f.windowPlace("plot").docked, "Seismic did not start in the dock"
        doAssert not win.HasCloseButton, "Seismic shows a title-bar X"
        dock = win.DockId
        f.detach(win)
      of 16: doAssert f.clickMark("menu.Help")
      of 22:
        doAssert f.markOf("menu.About viewSEG").size.x > 0, "Help did not open"
        desktopClose(win)
      of 29:
        doAssert f.windowPlace("plot").apart, "Seismic docked under Help"
        doAssert f.markOf("menu.About viewSEG").size.x > 0, "Help closed with Seismic"
        f.escape()
      of 36:
        doAssert not igIsPopupOpen_Str("", ImGui_PopupFlags_AnyPopup.cint)
        desktopClose(win)
      of 43:
        let place = f.windowPlace("plot")
        doAssert place.inSight and place.docked and not place.apart,
          "desktop close did not return Seismic to the dock"
        doAssert win.DockId == dock, "desktop close returned Seismic to the wrong dock"
        checked = true
        f.stop()
      else: discard
    let opts = RunOptions(windowSize: (1000, 800), configDir: some(fx.dir / "config"),
      logDir: some(fx.dir / "logs"), indexCacheDir: some(fx.dir / "cache"),
      userThemeDir: some(fx.dir / "no-user-themes"), onFrame: onFrame, maxFrames: 45)
    doAssert run(opts) == 0 and checked, "Seismic's desktop close was not checked"

proc checkNested() =
  doAssert SDL_Init(SDL_INIT_VIDEO), $SDL_GetError()
  defer: SDL_Quit_proc()
  let window = SDL_CreateWindow("Modal stack", 640, 480, 0)
  doAssert window != nil, $SDL_GetError()
  defer: SDL_DestroyWindow(window)
  let ctx = igCreateContext(nil)
  defer: igDestroyContext(ctx)
  let io = igGetIO_Nil()
  io.IniFilename = nil
  io.ConfigFlags = ImGui_ConfigFlags_NavEnableKeyboard.cint or
    ImGui_ConfigFlags_ViewportsEnable.cint
  io.BackendFlags = ImGui_BackendFlags_RendererHasTextures.cint or
    ImGui_BackendFlags_RendererHasViewports.cint
  doAssert ImGui_ImplSDL3_InitForOther(window)
  defer: ImGui_ImplSDL3_Shutdown()

  proc frame(first = false; combo = false; nested = false; outside = false):
      tuple[parent, options, child: bool] =
    var event: SDL_Event
    while SDL_PollEvent(addr event):
      discard ImGui_ImplSDL3_ProcessEvent(addr event)
    ImGui_ImplSDL3_NewFrame()
    igNewFrame()
    doAssert not beginModal("Absent").dismissed, "absent popup reported a dismissal"
    if first: igOpenPopup_Str("Parent", 0)
    if outside and first:
      let main = igGetMainViewport()
      igSetNextWindowPos(ImVec2_c(x: main.Pos.x + main.Size.x + 32, y: main.Pos.y),
        ImGui_Cond_Always.cint, ImVec2_c())
    let parent = beginModal("Parent", ImGui_WindowFlags_AlwaysAutoResize.cint)
    result.parent = parent.shown
    if parent.shown:
      igTextUnformatted("Parent", nil)
      if combo: igOpenPopup_Str("Options", 0)
      if igBeginPopup("Options", 0):
        result.options = true
        igTextUnformatted("One option", nil)
        igEndPopup()
      if nested: igOpenPopup_Str("Child", 0)
      if outside: igSetNextWindowViewport(igGetWindowViewport().ID)
      let child = beginModal("Child", ImGui_WindowFlags_AlwaysAutoResize.cint)
      result.child = child.shown
      if child.shown:
        igTextUnformatted("Child", nil)
        endModal()
      endModal()
    igRender()
    igUpdatePlatformWindows()

  discard frame(first = true)
  discard frame(combo = true)
  ImGuiIO_AddKeyEvent(io, ImGui_Key_Escape, true)
  doAssert frame() == (true, false, false), "Escape did not dismiss only the open list"
  ImGuiIO_AddKeyEvent(io, ImGui_Key_Escape, false)
  discard frame(nested = true)
  doAssert frame().child, "the second dialog did not open"
  ImGuiIO_AddKeyEvent(io, ImGui_Key_Escape, true)
  doAssert frame() == (true, false, false), "Escape did not dismiss only the second dialog"
  ImGuiIO_AddKeyEvent(io, ImGui_Key_Escape, false)
  discard frame()
  ImGuiIO_AddKeyEvent(io, ImGui_Key_Escape, true)
  doAssert not frame().parent, "the next Escape did not dismiss the parent dialog"
  ImGuiIO_AddKeyEvent(io, ImGui_Key_Escape, false)
  discard SDL_SetWindowPosition(window, 50, 50)
  discard frame(first = true, outside = true)
  discard frame(outside = true)
  discard frame(nested = true, outside = true)
  doAssert frame(outside = true).child, "the detached second dialog did not open"
  let parent = igFindWindowByName("Parent")
  let child = igFindWindowByName("Child")
  doAssert child.Viewport == parent.Viewport, "the detached dialogs need to share a viewport"
  desktopClose(child)
  doAssert frame(outside = true) == (true, false, false),
    "desktop close did not dismiss only the second dialog"

proc main*() =
  installSteps()
  var failed: seq[string]
  template check(body: untyped) =
    try: body
    except AssertionDefect as e: failed.add e.msg
  check: checkSeismic()
  check: checkNested()
  for dialog in dialogs:
    if dialog.seed in {ShotMap, ReplaceShots}:
      for how in [Escape, Button]:
        check: checkDialog(dialog, how, quitOver = true)
    for how in CloseWith:
      if how != Desktop or dialog.insideOnly.len == 0:
        check: checkDialog(dialog, how)
  for dialog in overSeismic:
    check: checkDialog(dialog, Button, closeSeismic = true)
    if CloseMain in dialog.steps:
      check: checkDialog(dialog, Escape, closeSeismic = true)
  for window in windowsWithX:
    for how in [TitleBar, Desktop]:
      check: checkDialog(window, how)
  doAssert failed.len == 0, failed.join("\n")

when isMainModule: main()
