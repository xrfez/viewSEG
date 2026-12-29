## A project's vendor map rule (docs/user/vendor-maps.md), in `core`, on a SEG-Y
## file and maps made here:
##
## - Automatic is the default; a named map is kept in the project's document and
##   read back by a new run; a project document without the rule reads as
##   Automatic;
## - two maps equally specific for a file: Automatic uses the first, the one named
##   decodes when chosen; None decodes nothing, and the rule is said in the answer;
## - a named map that does not match the file decodes nothing, and Messages says
##   once, for that file, that it does not apply (a second look says nothing more);
## - a named map that is not loaded: one warning naming it, nothing decoded, and the
##   choice is kept in the project; outside a project the command is refused.
##
## Seen to fail: with a load that says what the last did not kept quiet, "maps loaded said
## twice"; with the rule not published (`publishVendors` without the choice),
## "the chosen map did not decode"; with `sayMismatch` not remembering files, "said
## twice"; with the choice not written to the document, "the choice was not kept".
##
## Vendor change notices were checked with the guards removed one at a time. An
## unconditional publication change reported an identical reload or an equivalent rule.
## Without the fingerprint fallback or effective map filter, direct publication or the
## ten-file choice notice failed. Dropping the file filters named SEG-Y, a correlated
## view or a gather. Dropping either name check gave ambiguous paths, and dropping the
## empty-list check reported a change with no files open. Clearing selection on a
## change failed the check of the existing plot, selection, sessions and trace times.
## Ignoring the open job's start or finished record missed the late file, and naming
## every file at a late open or dropping its change check reported extra files.
## Always advancing the change number reread a current preparation. Dropping the
## prepared read's change comparison reused it after a change and back.
import std/[assertions, os, sequtils, strutils, times]
import parseSEG
import viewSEG/core/[jobs, projectnif, state, vendormaps]
from viewSEG/core/filesystem import foHeaders, foList
from viewSEG/core/receivergather import sfSegd
from viewSEG/core/viewport import fitAll
import utils/[faultyfs, fixtures, waiting]

proc map(name, field: string; match = "(format segy)"): string =
  "(.nif27)\n(vendormap \"" & name & "\" (version 1) (match " & match & ")\n" &
    "  (target (kind binaryHeaderBytes) (name binaryInfo)\n" &
    "    (field " & field & " (at 21) (enc u16))))\n"

proc said(st: AppState; words: string): int =
  for e in st.log:
    if e.source == "vendor maps" and words in e.text: inc result

proc fieldNames(st: AppState): seq[string] =
  let v = st.inspection.answer.vendor
  if v.blocks.len == 1:
    for f in v.blocks[0].fields: result.add f.name

proc looking(st: var AppState; path: string; rule: string) =
  ## The File headers part on screen for `path`, answered under the rule `rule` says.
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.sessions.len >= 1 and st.sessions[^1].path == path and
    st.panel(MainPanel).laidOut)
  st.apply Command(kind: ckInspect, inspect: {ipRecord})
  doAssert st.settle(st.inspection.answer.vendor.path == path and
    st.inspection.answer.vendor.gen == st.vendorGen and
    st.inspection.answer.vendor.rule == rule), "no answer under the rule"

proc changes(st: AppState): seq[string] =
  result = @[]
  for e in st.log:
    if e.source == "vendor maps" and e.text.startsWith("The vendor maps changed."):
      result.add e.text

proc notice(names: string): string =
  "The vendor maps changed. Opened before that: " & names &
    ". File > Reopen with options... reads each with the new maps."

proc reload(st: var AppState) =
  let gen = st.vendorGen
  st.apply Command(kind: ckReloadVendors)
  doAssert st.settle(st.vendorGen > gen), "vendor maps did not reload"

proc show(st: var AppState; path: string) =
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.shownFile(st.findPanel(MainPanel)) >= 0 and
    st.sessions[st.shownFile(st.findPanel(MainPanel))].path == path and
    st.panel(MainPanel).laidOut)

proc main*() =
  withFixtures fx:
    let sgy = fx.oneTraceSegy()
    let maps = fx.dir / "maps"
    createDir(maps)
    writeFile(maps / "a.nif", map("map-a", "fromA"))
    writeFile(maps / "b.nif", map("map-b", "fromB"))
    writeFile(maps / "c.nif", map("map-c", "fromC", "(format segd) (manufacturer 99)"))
    let folders = @[VendorFolder(dir: maps, origin: voUser)]
    let loaded = loadVendorFolders(folders)
    doAssert publishVendors(loaded.registry), "publishing a registry directly lost its change"
    doAssert not publishVendors(loaded.registry, maps = loaded.maps), "same registry changed"
    let job = fx.dir / "job"
    let config = fx.dir / "config"
    block automaticAndNamed:
      var st = initAppState()
      st.rememberFilesIn(config)
      st.setVendorFolders(folders)
      doAssert st.settle(st.vendorGen == 1)
      st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[])
      doAssert st.settle(st.inProject and st.projectOpening.len == 0)
      doAssert st.vendorChoice.mode == vmAutomatic
      st.looking(sgy, "")
      doAssert st.fieldNames == @["fromA"], $st.fieldNames # equally specific: the first
      st.apply Command(kind: ckVendorMap, vendorMap: "map-b")
      st.looking(sgy, "The project's vendor map rule: only the map map-b is used.")
      doAssert st.fieldNames == @["fromB"], "the chosen map did not decode: " & $st.fieldNames
      doAssert st.project.doc.vendorChoice == VendorChoice(mode: vmNamed, name: "map-b"),
        "the choice was not kept"
      st.flushFiles()
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject and st.vendorChoice.mode == vmAutomatic)
      st.shutdown()
      let text = readFile(job / "project.nif")
      doAssert "map-b" in text, text
      var problems: seq[string]
      doAssert readProject(text, "project.nif", problems).vendorChoice ==
        VendorChoice(mode: vmNamed, name: "map-b")
      doAssert readProject(text.replace("(vendorMap \"map-b\")", ""), "project.nif",
        problems).vendorChoice.mode == vmAutomatic, "an old project is not Automatic"

    block reloadedWithTheProject:
      var st = initAppState()
      st.rememberFilesIn(config)
      st.setVendorFolders(folders)
      doAssert st.settle(st.vendorGen == 1) # (the start's own load, then the project's)
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject and st.projectOpening.len == 0 and
        st.vendorChoice == VendorChoice(mode: vmNamed, name: "map-b")),
        "the choice was not read back"
      # the start and the project's open found the same maps: one line, not two
      doAssert st.settle(st.vendorGen >= 2), "the project's load did not come"
      doAssert st.said("vendor header maps loaded") == 1, "maps loaded said twice"
      st.looking(sgy, "The project's vendor map rule: only the map map-b is used.")
      doAssert st.fieldNames == @["fromB"]
      # None
      st.apply Command(kind: ckVendorMap, vendorMap: "none")
      st.looking(sgy, "The project's vendor map rule: none; no vendor block is decoded.")
      doAssert st.fieldNames.len == 0 and st.inspection.answer.vendor.blocks.len == 0
      # a map that does not match the file: nothing, and said once for the file
      st.apply Command(kind: ckVendorMap, vendorMap: "map-c")
      st.looking(sgy, "The project's vendor map rule: only the map map-c is used.")
      doAssert st.inspection.answer.vendor.blocks.len == 0 and st.inspection.answer.vendor.mismatch
      doAssert st.settle(st.said("does not apply to one-trace.sgy") == 1),
        "not said once: " & $st.said("does not apply")
      let seen = st.inspection.answer.gen
      st.apply Command(kind: ckInspect, inspect: {})
      st.apply Command(kind: ckInspect, inspect: {ipRecord})
      doAssert st.settle(st.inspection.answer.gen > seen and
        st.inspection.answer.vendor.mismatch), "no second answer"
      doAssert st.said("does not apply to one-trace.sgy") == 1, "said twice"
      let loads = st.vendorGen
      st.apply Command(kind: ckReloadVendors) # a new load: the files are looked at again
      doAssert st.settle(st.vendorGen > loads)
      st.looking(sgy, "The project's vendor map rule: only the map map-c is used.")
      doAssert st.settle(st.said("does not apply to one-trace.sgy") == 2),
        "not said again for the new load"
      # a map that is not loaded: one warning naming it, nothing decoded, the choice kept
      st.apply Command(kind: ckVendorMap, vendorMap: "map-gone")
      st.looking(sgy, "The project's vendor map rule: only the map map-gone is used.")
      doAssert st.inspection.answer.vendor.blocks.len == 0
      doAssert st.said("map-gone is not among") == 1, $st.said("map-gone is not among")
      doAssert st.project.doc.vendorChoice == VendorChoice(mode: vmNamed, name: "map-gone")
      st.apply Command(kind: ckVendorMap, vendorMap: "automatic")
      st.looking(sgy, "")
      doAssert st.fieldNames == @["fromA"]
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject)
      # outside a project: refused
      let before = st.vendorChoice
      st.apply Command(kind: ckVendorMap, vendorMap: "map-b")
      doAssert st.vendorChoice == before
      st.shutdown()

    block namesOnEffectiveChanges:
      var st = initAppState(watchEvery = initDuration(hours = 1))
      defer: st.shutdown()
      st.setVendorFolders(folders)
      doAssert st.settle(st.vendorGen == 1)
      let gen = st.vendorGen
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject and st.vendorGen > gen)
      st.apply Command(kind: ckVendorMap, vendorMap: "none")
      doAssert st.changes.len == 0, "a change with no open file was reported"
      st.show(sgy)
      st.apply Command(kind: ckVendorMap, vendorMap: "automatic")
      doAssert st.changes.len == 0, "SEG-Y was named"
      let shot = fx.mapShotSegd(0, 0, name = "shots.sgd")
      st.show(shot)
      doAssert st.changes.len == 0, "a fresh open was reported"
      st.apply Command(kind: ckSelect, traces: @[st.sessions[^1].base + 1], mode: smReplace)
      let ids = st.sessions.mapIt(it.id)
      let selected = st.selection.selected
      let view = st.panel(MainPanel).view
      let key = st.sessions[^1].file.traceKeys(1)
      st.reload()
      doAssert st.changes.len == 0, "an unchanged reload was reported"
      writeFile(maps / "a.nif", map("map-a", "editedA"))
      st.reload()
      doAssert st.changes == @[notice("shots.sgd")], "edited map did not name the shot"
      doAssert st.sessions.mapIt(it.id) == ids and st.selection.selected == selected and
        st.panel(MainPanel).view == view and st.sessions[^1].file.traceKeys(1).time == key.time and
        st.sessions[^1].file.traceKeys(1).t0Ms == key.t0Ms,
        "a map change altered the session, selection, plot or trace time"

      var names = @["shots.sgd"]
      for (folder, name) in [("east", "raw.sgd"), ("west", "raw.sgd"),
          ("a", "a.sgd"), ("b", "b.sgd"), ("c", "c.sgd"), ("d", "d.sgd"),
          ("e", "e.sgd"), ("f", "f.sgd"), ("g", "g.sgd")]:
        createDir(fx.dir / folder)
        let path = fx.dir / folder / name
        copyFile(shot, path)
        st.apply Command(kind: ckOpen, paths: @[path])
        doAssert st.settle(st.sessions.anyIt(it.path == path))
        names.add(if name == "raw.sgd": folder / name else: name)
      let all = notice(names.join(", "))
      st.apply Command(kind: ckVendorMap, vendorMap: "map-a")
      doAssert st.changes[^1] == all, "choosing a map did not name all ten files"
      writeFile(maps / "b.nif", map("map-b", "editedB"))
      st.reload()
      doAssert st.changes.len == 2, "a change to a map out of force was reported"
      st.apply Command(kind: ckVendorMap, vendorMap: "none")
      st.apply Command(kind: ckVendorMap, vendorMap: "map-a")
      st.apply Command(kind: ckVendorMap, vendorMap: "none")
      doAssert st.changes[2..^1] == @[all, all, all], "a repeat choice was missed"
      st.apply Command(kind: ckVendorMap, vendorMap: "map-gone")
      doAssert st.changes.len == 5, "an equivalent empty rule was reported"
      st.apply Command(kind: ckVendorMap, vendorMap: "map-a")
      removeFile(maps / "a.nif")
      st.reload()
      doAssert st.changes.len == 7 and st.changes[^1] == all, "removed map was missed"
      let nested = fx.dir / "nested" / "east"
      createDir(nested)
      let third = nested / "raw.sgd"
      copyFile(shot, third)
      st.apply Command(kind: ckOpen, paths: @[third])
      doAssert st.settle(st.sessions.anyIt(it.path == third))
      st.apply Command(kind: ckVendorMap, vendorMap: "map-b")
      names[1] = fx.dir / names[1]
      names.add third
      doAssert st.changes[^1] == notice(names.join(", ")),
        "files with equal parent folder names were ambiguous"
      st.flushFiles()

    block projectMapsAndLateOpen:
      let path = fx.dir / "east" / "raw.sgd"
      let late = fx.dir / "west" / "raw.sgd"
      let project = fx.dir / "project-maps"
      block makeProject:
        var st = initAppState()
        defer: st.shutdown()
        st.apply Command(kind: ckNewProject, projectPath: project, dataFolders: @[])
        doAssert st.settle(st.inProject and st.projectOpening.len == 0)
      let projectMaps = project / VendorFolderName
      createDir(projectMaps)
      writeFile(projectMaps / "project.nif", map("project-map", "projectField"))
      install()
      defer: releaseAll()
      var st = initAppState(watchEvery = initDuration(hours = 1), jobHistory = 0)
      defer: st.shutdown()
      st.setVendorFolders(folders)
      doAssert st.settle(st.vendorGen == 1)
      block delayedProjectMaps:
        fault(projectMaps, fkHang, {foList})
        defer: release(projectMaps)
        st.apply Command(kind: ckOpenProject, projectPath: project)
        doAssert st.settle(st.inProject and hung() > 0), "the project map load was not held"
        st.show(path)
      doAssert st.settle(st.inProject and st.vendorGen > 1 and st.jobs.active.len == 0 and
        st.vendorLoad.maps.anyIt(it.name == "project-map")), "the project's own map was not loaded"
      doAssert st.changes == @[notice("raw.sgd")],
        "project maps did not name the open shot: " & $st.changes

      fault(late, fkHang, {foHeaders})
      block heldOpen:
        defer: release(late)
        st.apply Command(kind: ckOpen, paths: @[late])
        doAssert waitUntil(hung() > 0), "the late open was not held"
        st.apply Command(kind: ckVendorMap, vendorMap: "none")
        doAssert st.changes == @[notice("raw.sgd"), notice("raw.sgd")],
          "a file still opening was named or the choice was missed"
      doAssert waitUntil(st.jobs.active.allIt(it.spec.title != "Open raw.sgd"))
      doAssert st.settle(st.sessions.anyIt(it.path == late) and st.jobs.active.len == 0)
      doAssert st.changes == @[notice("raw.sgd"), notice("raw.sgd"), notice("west" / "raw.sgd")],
        "a late open was not named once with its folder"

    block derivedViews:
      let folder = fx.dir / "gathers"
      createDir(folder)
      let path = folder / "shot.sgd"
      copyFile(fx.mapShotSegd(0, 0, name = "shots.sgd"), path)
      var st = initAppState(watchEvery = initDuration(hours = 1))
      defer: st.shutdown()
      st.rememberFilesIn(config)
      st.setVendorFolders(folders)
      doAssert st.settle(st.vendorGen == 1)
      st.show(path)
      doAssert st.settle(st.referencesLoaded)
      st.apply Command(kind: ckStoreReference, refStore: StoredReference(name: "sweep",
        trace: st.sessions[0].base, fromMs: 0, toMs: 32))
      doAssert st.settle(st.references.entries.len == 1), "the sweep was not stored"
      st.apply Command(kind: ckSelectReference, refId: st.references.entries[0].id)
      st.setCorrelateLimit(0)
      st.apply Command(kind: ckCorrelate, panel: MainPanel, correlate: true)
      doAssert st.settle(st.sessions.anyIt(it.isCorrelatedView) and st.panel(MainPanel).laidOut),
        "the correlated view was not shown"
      writeFile(maps / "c.nif", map("map-c", "editedC"))
      st.reload()
      doAssert st.changes == @[notice("shot.sgd")], "the correlated view was named"
      st.apply Command(kind: ckCorrelate, panel: MainPanel, correlate: false)
      st.apply Command(kind: ckBrowse, paths: @[folder])
      doAssert st.settle(st.fileList.folder == folder and not st.fileList.scanning)
      st.apply Command(kind: ckReceiverGather, gatherLine: 100.0, gatherPoint: 101.0,
        gatherComponent: -1, gatherFamily: sfSegd)
      doAssert st.settle(st.sessions.anyIt(it.gathered)), "the receiver gather was not shown"
      let names = st.sessions.filterIt(it.openKind == okFile and it.file.kind == skSegd)
        .mapIt(it.name)
      writeFile(maps / "c.nif", map("map-c", "editedAgainC"))
      st.reload()
      doAssert st.changes == @[notice("shot.sgd")] &
        (if names.len == 0: @[] else: @[notice(names.join(", "))]), "the gather was named"

    block preparedBeforeAChange:
      let folder = fx.dir / "next"
      createDir(folder)
      let a = folder / "a.sgd"
      let b = folder / "b.sgd"
      let shot = fx.mapShotSegd(0, 0, name = "shots.sgd")
      copyFile(shot, a)
      copyFile(shot, b)
      var st = initAppState(watchEvery = initDuration(hours = 1))
      defer: st.shutdown()
      st.setVendorFolders(folders)
      doAssert st.settle(st.vendorGen == 1)
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject and st.vendorGen > 1)
      st.apply Command(kind: ckBrowse, paths: @[folder])
      doAssert st.settle(st.fileList.folder == folder and not st.fileList.scanning)
      for changed in [false, true]:
        st.show(a)
        st.apply Command(kind: ckView, panel: MainPanel,
          view: fitAll(st.panel(MainPanel).layout, 800, 600))
        doAssert st.settle(st.tiles(st.findPanel(MainPanel)).len > 0)
        st.apply Command(kind: ckPrepare, panel: MainPanel, path: b)
        doAssert st.settle(st.hasPrepared(b)), "the next file was not prepared"
        if changed:
          st.apply Command(kind: ckVendorMap, vendorMap: "none")
          st.apply Command(kind: ckVendorMap, vendorMap: "map-b")
        else:
          st.reload()
        let opens = st.jobs.list.countIt(it.spec.title == "Open b.sgd")
        st.show(b)
        doAssert st.jobs.list.countIt(it.spec.title == "Open b.sgd") == opens + ord(changed),
          (if changed: "stale prepared file was used" else: "unchanged prepared file was read again")

when isMainModule:
  main()
