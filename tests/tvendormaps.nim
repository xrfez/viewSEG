## Vendor header maps (`core/vendormaps`, docs/user/vendor-maps.md), without a
## window, on a SEG-Y file written by the fixtures and maps made here:
##
## - the folders are loaded in order of preference: of two maps of one name the
##   project's is kept (the program's is said to be left out), the others of
##   every folder load, and a broken map is one problem naming its file and
##   parseSEG's reason without stopping the rest;
## - what a map decodes of a file's binary header reaches the Headers window's
##   reader (`ckInspect` with the record headers on screen): the fields by
##   name with their values, and the map that decoded them; a file no map
##   applies to shows none;
## - the program loads them off the UI thread when the folders are given, says
##   one line how many from where, one line per map that failed, and the
##   absence of any map once and as information; opening a project (its own
##   `vendormaps` folder first) and Reload vendor maps load again, and the file
##   already open shows the new decode;
## - a project made by New project holds a `vendormaps` folder with its note and
##   the guide, which a second open does not replace; an older project gets
##   them when opened writable, one another program holds is not opened and left alone; the folder
##   beside the program is made when its folder is writable and a read-only
##   one is no failure.
##
## Seen to fail: with the earlier folder's map of a name no longer winning (the
## `seen` check in `loadVendorFolders` removed), "the program's map was taken
## over the project's"; with `reloadVendorMaps` not called after a project
## opens, "the project's map was not loaded"; with `vendorGen` left out of the
## request in `followInspect`, "the open file did not show the new decode";
## with `prepareVendorFolder` run for a project that is refused, "a project that
## was not opened was given a folder"; with `makeProject` not writing the notes, "no
## note in a new project"; with the shipped map's record serial read as 8 bits instead of 12, "12-bit record
## serial"; with its phase error unsigned, "negative 24-bit phase error"; with extension 3 shown for every
## version, "version 2 with two blocks has no extension 3".
## With the layout reminder nested under a nonempty map load, it vanished after
## the last map was removed. Suggesting reopen for every session also covered
## gathers, which cannot use that command.
## Comparing only map names, paths and target summaries missed a field offset
## edited in place while a SEG-Y file was open.
## Said after a changed load, the summary came again on the next quiet reload; the mixed
## wording lost its branch unseen; a blank-and-comment save read as a changed map.
## Suppressing a repeated message signature hid a second edit on a quiet reload.
## Hashing condition line numbers or including source paths in map equality made a comment
## above a conditional field and a file rename report changes on quiet reloads.
## Gating content changes on an open file hid the summary after closing the last file.
## Comparing fingerprints sorted, so load order was ignored, a quiet reload after renaming
## a.nif to z.nif said nothing and a loud one omitted the layout reminder; copying b.nif
## into an earlier folder lost only the reminder in both modes.
## Without the shipped SEG-Y Rev 0 map, "the shipped map did not decode the sensor".
## Without the SEG-D Rev 3 map's deadTraceEdit clause, "recorder edit code 3 stayed live".
import std/[assertions, os, sequtils, strutils]
import parseSEG
from parseSEG/model/traceindex import traceEntry
import viewSEG/core/[receivergather, state, vendormaps]
import viewSEG/remote/tools
import utils/[fixtures, waiting]

const
  Intervals = 17   ## byte of the binary header holding the sample interval (1-based)
  SampleCount = 21 ## and the samples per trace

proc map(name, interval: string; match = "(format segy)"; extra = "";
    intervalOffset = Intervals): string =
  ## A map of the SEG-Y binary header with the field of the sample interval
  ## named `interval`, applying to the files `match` says.
  "(.nif27)\n(vendormap \"" & name & "\" (version 1) (match " & match & ")\n" &
    "  (doc \"a map for the test\")\n" &
    "  (target (kind binaryHeaderBytes) (name binaryInfo)\n    (field " & interval & " (at " &
    $intervalOffset & ") (enc u16) (unit \"us\"))\n    (field samples (at " & $SampleCount &
    ") (enc u16))" & extra & "))\n"

proc put(dir, name, text: string) =
  createDir(dir)
  writeFile(dir / name, text)

proc said(st: AppState; words: string): bool =
  for e in st.log:
    if words in e.text: return true

proc lines(st: AppState): seq[string] =
  for e in st.log:
    if e.source == "vendor maps": result.add e.text

proc fieldOf(b: VendorBlockFact; name: string): string =
  for f in b.fields:
    if f.name == name: return f.value

proc shows(st: AppState; field: string): bool =
  ## The Headers window's reader answered with `field` decoded, for this load of the maps.
  let v = st.inspection.answer.vendor
  v.blocks.len == 1 and v.gen == st.vendorGen and v.blocks[0].fieldOf(field).len > 0

proc main*() =
  withFixtures fx:
    let sgy = fx.oneTraceSegy()
    let project = fx.dir / "p" / "vendormaps"
    let user = fx.dir / "u"
    let program = fx.dir / "program" / "vendormaps"
    let folders = @[VendorFolder(dir: project, origin: voProject),
      VendorFolder(dir: user, origin: voUser), VendorFolder(dir: program, origin: voProgram),
      VendorFolder(dir: fx.dir / "nowhere", origin: voEnvironment)]
    project.put "same.nif", map("same-name", "fromProject")
    program.put "same.nif", map("same-name", "fromProgram")
    program.put "other.nif", map("other", "otherInterval", "(format segd)")
    program.put "broken.nif", "(.nif27)\n(vendormap \"a\" (target (kind block)))\n("
    user.put "notes.txt", "not a map"

    block loadedInOrderOfPreference:
      let load = loadVendorFolders(folders)
      doAssert load.maps.len == 2, $load.maps
      doAssert load.maps[0].name == "same-name" and load.maps[0].origin == voProject, $load.maps
      doAssert load.maps[1].name == "other" and load.maps[1].origin == voProgram
      doAssert load.registry.maps.len == 2 and load.registry.maps[0].source == project / "same.nif",
        "the program's map was taken over the project's"
      doAssert load.shadowed.len == 1 and "same-name" in load.shadowed[0], $load.shadowed
      doAssert load.problems.len == 1 and load.problems[0].file == program / "broken.nif" and
        not load.problems[0].loaded and load.problems[0].text.len > 0, $load.problems
      doAssert load.summaryLine == "2 vendor header maps loaded: 1 from the project, 1 beside " &
        "the program", load.summaryLine
      doAssert [load.folders[0].loaded, load.folders[1].loaded, load.folders[2].loaded] ==
        [1, 0, 1] and load.folders[1].there and not load.folders[3].there
      doAssert "broken.nif was not loaded" in load.problems[0].problemLine
      doAssert "any file" notin load.maps[0].appliesTo and "SEG-Y" in load.maps[0].appliesTo and
        "binaryInfo" in load.maps[0].appliesTo, load.maps[0].appliesTo

    block decodedByName:
      let load = loadVendorFolders(folders)
      var f = openSeismic(sgy)
      let shown = vendorBlocks(f, -1, load.registry, 3)
      f.close()
      doAssert shown.gen == 3 and shown.blocks.len == 1, $shown.blocks.len
      let b = shown.blocks[0]
      doAssert b.name == "binaryInfo" and b.map == "same-name" and
        b.mapFile == project / "same.nif", b.map
      doAssert b.fieldOf("fromProject") == $int(DtMs * 1000) and
        b.fieldOf("samples") == $LongSamples, $b.fields
      doAssert b.fields[0].unit == "us"
      doAssert b.fieldOf("fromProgram").len == 0, "the program's map decoded it"
      var g = openSeismic(sgy)
      doAssert vendorBlocks(g, -1, VendorRegistry(), 0).blocks.len == 0, "no map, no block"
      g.close()

    block theProgramLoadsReloadsAndSays:
      var st = initAppState()
      st.setVendorFolders(folders[1 .. ^1]) # no project: the user's, the program's
      doAssert st.settle(st.vendorGen == 1), "the maps were not loaded"
      doAssert st.vendorLoad.maps.len == 2 and st.vendorLoad.maps[1].name == "same-name"
      doAssert st.vendorLoad.maps[1].origin == voProgram # (the files of a folder by name)
      doAssert not st.lines.anyIt("keep the layout they were opened with" in it),
        "layout reminder appeared with no open files"
      doAssert st.lines.len == 2, $st.lines # the count, the broken map
      doAssert st.lines[0] == "2 vendor header maps loaded: 2 beside the program.", $st.lines
      doAssert "broken.nif was not loaded" in st.lines[1], $st.lines
      doAssert st.log.count(sevWarning) == 1, "only the broken map is a warning"
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: sgy)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      st.apply Command(kind: ckInspect, inspect: {ipRecord})
      doAssert st.settle(st.shows("fromProgram")), "the file's vendor block was not decoded"
      let answer = st.inspection.answer.vendor
      doAssert answer.path == sgy and answer.blocks[0].map == "same-name"
      # a map dropped in while the program runs, read by Reload vendor maps
      program.put "late.nif", map("late", "lateInterval", "(format segy) (rev 0.0 9.9)")
      st.apply Command(kind: ckReloadVendors)
      doAssert st.settle(st.vendorGen == 2 and st.vendorLoad.maps.len == 3),
        "the new map was not picked up"
      doAssert st.lines.anyIt(it.startsWith("3 vendor header maps loaded")), $st.lines
      # the open file keeps the layout it was opened with: said, with how to apply the new one
      doAssert st.lines.anyIt("keep the layout they were opened with" in it), $st.lines
      doAssert st.settle(st.shows("lateInterval")), "the open file did not show the new decode"
      # (the map that says more of the file it is for decodes, whatever its folder's place)
      doAssert st.inspection.answer.vendor.blocks[0].map == "late"
      removeFile(program / "late.nif")
      st.shutdown()

    block reloadLayoutReminder:
      let dir = fx.dir / "reload"
      let mapFile = dir / "last.nif"
      dir.put "last.nif", map("last", "interval")
      var st = initAppState()
      defer: st.shutdown()
      st.agentLevel = alChange
      proc reload(st: var AppState) =
        var applied = false
        let reply = st.runCommand(Frontend(), """{"kind":"reload vendor maps"}""", applied)
        doAssert applied, reply
      st.setVendorFolders(@[VendorFolder(dir: dir, origin: voProgram)])
      doAssert st.settle(st.vendorGen == 1 and st.vendorLoad.maps.len == 1)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: sgy)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)

      const Reminder = "The open files keep the layout they were opened with"
      const Reopen = "File > Reopen with options..."
      writeFile(mapFile, map("last", "interval", intervalOffset = Intervals + 2))
      let beforeEdit = st.lines.len
      st.reload()
      doAssert st.settle(st.vendorGen == 2 and st.vendorLoad.maps.len == 1)
      doAssert st.lines[beforeEdit .. ^1].countIt(Reminder in it and Reopen in it) == 1,
        "editing only a map's field offset lost the layout reminder or reopen suggestion"

      writeFile(mapFile, map("last", "interval", intervalOffset = Intervals))
      let beforeQuietEdit = st.lines.len
      st.setVendorFolders(@[VendorFolder(dir: dir, origin: voProgram)])
      doAssert st.settle(st.vendorGen == 3 and st.vendorLoad.maps.len == 1)
      doAssert st.lines[beforeQuietEdit .. ^1].countIt(Reminder in it and Reopen in it) == 1,
        "a second field offset edit on a quiet reload lost the layout reminder"

      let beforeUnchanged = st.lines.len
      st.setVendorFolders(@[VendorFolder(dir: dir, origin: voProgram)])
      doAssert st.settle(st.vendorGen == 4)
      doAssert not st.lines[beforeUnchanged .. ^1].anyIt(Reminder in it),
        "reloading an unchanged map said the layout reminder"
      doAssert not st.lines[beforeUnchanged .. ^1].anyIt("vendor header map" in it),
        "a quiet reload with the same maps said the summary again after a changed load"

      removeFile(mapFile)
      let beforeRemoval = st.lines.len
      st.reload()
      doAssert st.settle(st.vendorGen == 5 and st.vendorLoad.maps.len == 0)
      let removed = st.lines[beforeRemoval .. ^1]

      st.apply Command(kind: ckClose, file: st.sessions[0].id)
      let shot = fx.mapShotSegd(0, 0)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: shot)
      doAssert st.settle(st.sessions.len == 1 and st.sessions[0].path == shot and
        st.panel(MainPanel).laidOut)
      dir.put "last.nif", map("last", "interval")
      st.apply Command(kind: ckBrowse, paths: @[fx.dir])
      doAssert st.settle(not st.fileList.scanning and st.fileList.folder == fx.dir)
      st.apply Command(kind: ckReceiverGather, gatherLine: MapRcvLines[0], gatherPoint: 101.0,
        gatherComponent: AnyComponent, gatherFamily: sfSegd)
      doAssert st.settle(st.sessions.len == 1 and st.sessions[0].gathered),
        st.log[st.log.len - 1].text
      let beforeGather = st.lines.len
      st.reload()
      doAssert st.settle(st.vendorGen == 6 and st.vendorLoad.maps.len == 1)
      let gathered = st.lines[beforeGather .. ^1]

      var problems: seq[string] = @[]
      if removed.countIt(Reminder in it and Reopen in it) != 1:
        problems.add "removing the last map lost the layout reminder or reopen suggestion"
      if gathered.countIt(Reminder in it) != 1 or gathered.anyIt(Reopen in it):
        problems.add "a gather alone needs one layout reminder and no reopen suggestion"
      doAssert problems.len == 0, problems.join("\n")

      # a quiet reload: no map before, none after, a file open: nothing to say
      removeFile(mapFile)
      st.reload()
      doAssert st.settle(st.vendorGen == 7 and st.vendorLoad.maps.len == 0)
      let quietFrom = st.lines.len
      st.setVendorFolders(@[VendorFolder(dir: dir, origin: voProgram)])
      doAssert st.settle(st.vendorGen == 8)
      doAssert not st.lines[quietFrom .. ^1].anyIt(Reminder in it),
        "a reload that changed no map said the layout reminder"

      # a gather and a SEG-Y file open together: the reopen suggestion names a file from disk
      dir.put "last.nif", map("last", "interval")
      st.reload()
      doAssert st.settle(st.vendorGen == 9 and st.vendorLoad.maps.len == 1)
      let side = st.addPanel()
      st.apply Command(kind: ckShowFile, panel: side, path: sgy)
      doAssert st.settle(st.sessions.len == 2 and st.sessions.anyIt(it.gathered) and
        st.sessions.anyIt(not it.gathered)), "a gather and a file were not open together"
      writeFile(mapFile, map("last", "interval", intervalOffset = Intervals + 2))
      let beforeMixed = st.lines.len
      st.reload()
      doAssert st.settle(st.vendorGen == 10)
      doAssert st.lines[beforeMixed .. ^1].anyIt(Reminder in it and
        "; a file opened from disk can be reopened (File > Reopen with options...)." in it),
        "a gather and a file open together lost the mixed reopen wording"

      # a save that changes only blanks and a comment is no changed map
      writeFile(mapFile, "; a note\n\n" & map("last", "interval", intervalOffset = Intervals + 2) &
        "\n\n")
      let beforeBlank = st.lines.len
      st.reload()
      doAssert st.settle(st.vendorGen == 11)
      doAssert not st.lines[beforeBlank .. ^1].anyIt(Reminder in it),
        "a whitespace and comment only save said the layout reminder"

    block diagnosticChangesAreQuiet:
      const ConditionalMap = """
(.nif27)
(vendormap "conditional" (version 1) (match (format segy))
  (target (kind binaryHeaderBytes) (name binaryInfo)
    (field interval (at 17) (enc u16) (when (byte 1) (is 0)))))
"""
      let dir = fx.dir / "diagnostic"
      let fromFile = dir / "before.nif"
      let toFile = dir / "after.nif"
      let folders = @[VendorFolder(dir: dir, origin: voProgram)]
      dir.put "before.nif", ConditionalMap
      var st = initAppState()
      defer: st.shutdown()
      st.setVendorFolders(folders)
      doAssert st.settle(st.vendorGen == 1 and st.vendorLoad.maps.len == 1)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: sgy)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      let beforeLine = st.vendorLoad.registry.maps[0].targets[0].fields[0].conds[0].line
      let commented = ConditionalMap.replace("    (field", "    ; a note\n    (field")
      writeFile(fromFile, commented)
      let beforeComment = st.lines.len
      st.setVendorFolders(folders)
      doAssert st.settle(st.vendorGen == 2)
      doAssert st.vendorLoad.registry.maps[0].targets[0].fields[0].conds[0].line == beforeLine + 1
      let afterComment = st.lines.len

      moveFile(fromFile, toFile)
      st.setVendorFolders(folders)
      doAssert st.settle(st.vendorGen == 3)
      doAssert st.vendorLoad.maps[0].file == toFile
      doAssert st.vendorLoad.registry.maps[0].source == toFile
      let afterRename = st.lines.len

      let other = fx.dir / "diagnosticCopy"
      other.put "copy.nif", commented
      let copyLoad = loadVendorFolders(@[VendorFolder(dir: other, origin: voUser)])
      var problems: seq[string] = @[]
      if afterComment != beforeComment:
        problems.add "a comment above a conditional field made a quiet reload speak"
      if afterRename != afterComment:
        problems.add "renaming a map file made a quiet reload speak"
      if not sameMaps(st.vendorLoad.maps, copyLoad.maps):
        problems.add "the same map in two folders compared as changed"
      doAssert problems.len == 0, problems.join("\n")

    block quietReloadAfterLastFileClosed:
      const Summary = "1 vendor header map loaded: 1 beside the program."
      let dir = fx.dir / "closed"
      let folders = @[VendorFolder(dir: dir, origin: voProgram)]
      dir.put "last.nif", map("last", "interval")
      var st = initAppState()
      defer: st.shutdown()
      st.setVendorFolders(folders)
      doAssert st.settle(st.vendorGen == 1 and st.vendorLoad.maps.len == 1)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: sgy)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      let beforeLoud = st.lines.len
      st.apply Command(kind: ckReloadVendors)
      doAssert st.settle(st.vendorGen == 2)
      doAssert st.lines[beforeLoud .. ^1] == @[Summary],
        "a loud reload of unchanged maps with a file open said more than the summary"

      st.apply Command(kind: ckClose, file: st.sessions[0].id)
      doAssert st.settle(st.sessions.len == 0)

      dir.put "last.nif", map("last", "interval", intervalOffset = Intervals + 2)
      let beforeEdit = st.lines.len
      st.setVendorFolders(folders)
      doAssert st.settle(st.vendorGen == 3)
      let afterEdit = st.lines
      doAssert afterEdit[beforeEdit .. ^1].countIt(it == Summary) == 1,
        "a quiet reload after closing the last file did not say the changed map summary"
      doAssert afterEdit.len == beforeEdit + 1,
        "a quiet reload after closing the last file said more than the summary"

      st.setVendorFolders(folders)
      doAssert st.settle(st.vendorGen == 4)
      doAssert st.lines == afterEdit, "a second quiet reload repeated the changed map summary"

      st.apply Command(kind: ckReloadVendors)
      doAssert st.settle(st.vendorGen == 5)
      doAssert st.lines[afterEdit.len .. ^1] == @[Summary], "a loud reload lost its summary"

    block mapOrderIsAChange:
      let a = fx.dir / "orderA"
      let b = fx.dir / "orderB"
      a.put "a.nif", map("orderA", "interval")
      b.put "b.nif", map("orderB", "interval")
      let ab = loadVendorFolders(@[VendorFolder(dir: a, origin: voProject),
        VendorFolder(dir: b, origin: voProgram)])
      let ba = loadVendorFolders(@[VendorFolder(dir: b, origin: voProgram),
        VendorFolder(dir: a, origin: voProject)])
      doAssert ab.maps.len == 2 and ba.maps.len == 2
      doAssert not sameMaps(ab.maps, ba.maps), "swapped folders were read as no change"
      doAssert not sameMaps(ab.maps, ab.maps[0 .. 0]), "a missing map was read as no change"
      let segd = fx.dir / "orderSegd"
      segd.put "s.nif", map("orderSegd", "interval", "(format segd)")
      let ay = loadVendorFolders(@[VendorFolder(dir: a, origin: voProject),
        VendorFolder(dir: segd, origin: voProgram)])
      let ya = loadVendorFolders(@[VendorFolder(dir: segd, origin: voProgram),
        VendorFolder(dir: a, origin: voProject)])
      doAssert not sameMaps(ay.maps, ya.maps),
        "swapped folders of maps that cannot tie were read as no change"

    block loadOrderThatDecidesATieIsAChange:
      const
        Reminder = "The open files keep the layout they were opened with"
        Reopen = "File > Reopen with options..."
        Summary = "2 vendor header maps loaded: 2 beside the program."
      proc tieMap(name: string; fieldAt, lineAt: int): string {.nimcall.} =
        """
(.nif27)
(vendormap "$1" (version 1) (match (format segy))
  (doc "a map for the test")
  (target (kind binaryHeaderBytes) (name binaryInfo)
    (field $1Mark (at $2) (enc u16) (unit "us")))
  (layout (entry rec_line (at $3) (type int4))))
""" % [name, $fieldAt, $lineAt]
      proc winner(st: AppState): (string, int) {.nimcall.} =
        let layout = st.vendorLoad.registry.vendorLayout(
          VendorContext(format: skSegy, manufacturer: -1, serial: -1))
        doAssert layout.len == 1 and layout[0].name == "rec_line", "no rec_line layout"
        result = (st.vendorLoad.maps[0].name, layout[0].bytePos)
      proc openTied(st: var AppState; folders: seq[VendorFolder]) =
        st.setVendorFolders(folders)
        doAssert st.settle(st.vendorGen == 1 and st.vendorLoad.maps.len == 2 and
          st.winner == ("one", 197)), "the earlier file did not win the tie"
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: sgy)
        doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
        st.apply Command(kind: ckInspect, inspect: {ipRecord})
        doAssert st.settle(st.shows("oneMark") and
          st.inspection.answer.vendor.blocks[0].map == "one"),
          "map one did not decode the open SEG-Y file"
      proc freshProblems(st: AppState; fromLine: int; loud: bool): seq[string] {.nimcall.} =
        let fresh = st.lines[fromLine .. ^1]
        let which = if loud: "loud" else: "quiet"
        if not fresh.anyIt(it == Summary): result.add which & " reload said no summary"
        if not fresh.anyIt(Reminder in it and Reopen in it):
          result.add which & " reload said no layout reminder"

      block renameQuiet:
        let dir = fx.dir / "tieRenameQuiet"
        dir.put "a.nif", tieMap("one", 17, 197)
        dir.put "b.nif", tieMap("two", 21, 201)
        var st = initAppState()
        defer: st.shutdown()
        let folders = @[VendorFolder(dir: dir, origin: voProgram)]
        st.openTied(folders)
        moveFile(dir / "a.nif", dir / "z.nif")
        let before = st.lines.len
        st.setVendorFolders(folders)
        doAssert st.settle(st.vendorGen == 2 and st.winner == ("two", 201)),
          "renaming a.nif to z.nif did not hand the tie to map two"
        st.apply Command(kind: ckInspect, inspect: {ipRecord})
        doAssert st.settle(st.shows("twoMark")),
          "renaming a.nif to z.nif did not change the open file's decode"
        let problems = st.freshProblems(before, loud = false)
        doAssert problems.len == 0, "rename a.nif to z.nif, quiet: " & problems.join("; ")

      block renameLoud:
        let dir = fx.dir / "tieRenameLoud"
        dir.put "a.nif", tieMap("one", 17, 197)
        dir.put "b.nif", tieMap("two", 21, 201)
        var st = initAppState()
        defer: st.shutdown()
        let folders = @[VendorFolder(dir: dir, origin: voProgram)]
        st.openTied(folders)
        moveFile(dir / "a.nif", dir / "z.nif")
        let before = st.lines.len
        st.apply Command(kind: ckReloadVendors)
        doAssert st.settle(st.vendorGen == 2 and st.winner == ("two", 201)),
          "renaming a.nif to z.nif did not hand the tie to map two"
        let problems = st.freshProblems(before, loud = true)
        doAssert problems.len == 0, "rename a.nif to z.nif, loud: " & problems.join("; ")

      block copyEarlierQuiet:
        let earlier = fx.dir / "tieCopyQuietEarly"
        let later = fx.dir / "tieCopyQuietLate"
        createDir(earlier)
        later.put "a.nif", tieMap("one", 17, 197)
        later.put "b.nif", tieMap("two", 21, 201)
        var st = initAppState()
        defer: st.shutdown()
        let folders = @[VendorFolder(dir: earlier, origin: voProgram),
          VendorFolder(dir: later, origin: voProgram)]
        st.openTied(folders)
        copyFile(later / "b.nif", earlier / "b.nif")
        let before = st.lines.len
        st.setVendorFolders(folders)
        doAssert st.settle(st.vendorGen == 2 and st.winner == ("two", 201) and
          st.vendorLoad.shadowed.len == 1),
          "copying b.nif into an earlier folder did not hand the tie to map two"
        var problems = st.freshProblems(before, loud = false)
        if not st.lines[before .. ^1].anyIt("left out" in it):
          problems.add "quiet reload said no left-out line"
        doAssert problems.len == 0, "copy b.nif into an earlier folder, quiet: " &
          problems.join("; ")

      block copyEarlierLoud:
        let earlier = fx.dir / "tieCopyLoudEarly"
        let later = fx.dir / "tieCopyLoudLate"
        createDir(earlier)
        later.put "a.nif", tieMap("one", 17, 197)
        later.put "b.nif", tieMap("two", 21, 201)
        var st = initAppState()
        defer: st.shutdown()
        let folders = @[VendorFolder(dir: earlier, origin: voProgram),
          VendorFolder(dir: later, origin: voProgram)]
        st.openTied(folders)
        copyFile(later / "b.nif", earlier / "b.nif")
        let before = st.lines.len
        st.apply Command(kind: ckReloadVendors)
        doAssert st.settle(st.vendorGen == 2 and st.winner == ("two", 201) and
          st.vendorLoad.shadowed.len == 1),
          "copying b.nif into an earlier folder did not hand the tie to map two"
        var problems = st.freshProblems(before, loud = true)
        if not st.lines[before .. ^1].anyIt("left out" in it):
          problems.add "loud reload said no left-out line"
        doAssert problems.len == 0, "copy b.nif into an earlier folder, loud: " &
          problems.join("; ")

      block renameKeepsOrder:
        let dir = fx.dir / "tieKeep"
        dir.put "a.nif", tieMap("one", 17, 197)
        dir.put "b.nif", tieMap("two", 21, 201)
        var st = initAppState()
        defer: st.shutdown()
        let folders = @[VendorFolder(dir: dir, origin: voProgram)]
        st.openTied(folders)
        moveFile(dir / "b.nif", dir / "c.nif")
        let before = st.lines.len
        st.setVendorFolders(folders)
        doAssert st.settle(st.vendorGen == 2 and st.winner == ("one", 197)),
          "renaming b.nif to c.nif changed which map wins"
        doAssert st.lines.len == before,
          "renaming b.nif to c.nif, which keeps the load order, made a quiet reload speak"

    block aProjectsMapsComeFirst:
      var st = initAppState()
      st.setVendorFolders(folders[1 .. ^1])
      doAssert st.settle(st.vendorGen == 1)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: sgy)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      st.apply Command(kind: ckInspect, inspect: {ipRecord})
      doAssert st.settle(st.shows("fromProgram"))
      let job = fx.dir / "q"
      let own = job / "vendormaps"
      let made = st.vendorGen
      st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[])
      doAssert st.settle(st.inProject and st.projectOpening.len == 0), "the project was not made"
      doAssert st.settle(st.vendorGen > made), "no load after the project opened"
      # its note and guide came with the folder, and stay as the user left them
      doAssert fileExists(own / VendorReadmeName) and fileExists(own / VendorGuideName),
        "no note in a new project"
      doAssert readFile(own / VendorGuideName) == VendorGuide
      own.put "same.nif", map("same-name", "fromProject")
      st.apply Command(kind: ckReloadVendors)
      doAssert st.settle(st.vendorLoad.maps.len == 2 and st.vendorLoad.maps[0].origin == voProject),
        "the project's map was not loaded"
      doAssert st.vendorLoad.maps[0].file == own / "same.nif"
      doAssert st.settle(st.shows("fromProject")), "the project's map did not decode the file"
      doAssert st.lines.anyIt(it.startsWith("2 vendor header maps loaded: 1 from the project, " &
        "1 beside the program")), $st.lines
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject and st.vendorLoad.maps.len == 2 and
        st.vendorLoad.maps[0].origin != voProject), "closing the project left its maps in force"
      writeFile(own / VendorReadmeName, "mine")
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject and st.projectOpening.len == 0)
      doAssert st.settle(st.vendorLoad.maps[0].origin == voProject),
        "the project's map was not loaded when it opened"
      doAssert readFile(own / VendorReadmeName) == "mine", "a note was written over"
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject)
      st.shutdown()

    block anOlderProjectGetsTheFolderAndOneAnotherProgramHoldsIsNotOpened:
      let job = fx.dir / "older"
      var st = initAppState()
      st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[])
      doAssert st.settle(st.inProject and st.projectOpening.len == 0)
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject)
      removeDir(job / "vendormaps")
      var other = initAppState()
      var second = initAppState()
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject and st.projectOpening.len == 0)
      doAssert fileExists(job / "vendormaps" / VendorReadmeName) and
        fileExists(job / "vendormaps" / VendorGuideName), "an older project was not given them"
      removeDir(job / "vendormaps")
      second.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert second.settle(second.log.anyIt("it was not opened." in it.text)),
        "the second program's open was not refused"
      doAssert not second.inProject and not dirExists(job / "vendormaps"),
        "a project that was not opened was given a folder"
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject)
      second.shutdown()
      other.shutdown()
      st.shutdown()

    block noMapIsSaidOnceAndQuietly:
      var st = initAppState()
      st.setVendorFolders(@[VendorFolder(dir: fx.dir / "empty", origin: voProgram)])
      doAssert st.settle(st.vendorGen == 1)
      st.apply Command(kind: ckReloadVendors)
      doAssert st.settle(st.vendorGen == 2)
      var said = 0
      for e in st.log:
        if e.source == "vendor maps":
          inc said
          doAssert e.severity == sevInfo, e.text
          doAssert "No vendor header maps found" in e.text
      doAssert said == 1, "said " & $said & " times"
      st.shutdown()

    block everyMapOfTheRepositoryLoadsClean:
      # the maps that ship in the release's vendormaps folder: loaded, and nothing found wrong
      let repo = currentSourcePath().parentDir.parentDir / "vendormaps"
      let load = loadVendorFolders([VendorFolder(dir: repo, origin: voProgram)])
      doAssert load.maps.len >= 1, "no map ships"
      doAssert load.problems.len == 0, $load.problems
      for m in load.registry.maps: doAssert m.checkVendorMap.len == 0, m.name
      # the two recorder maps name their unit serial sensorSerial, in a trace-level target
      for name in ["mfr50-rev3", "mfr09-rev2"]:
        var named = false
        for m in load.registry.maps:
          if m.name == name:
            for t in m.targets:
              if t.where == "traceHeader" or t.kind == vtTraceExt:
                for f in t.fields:
                  named = named or f.name == "sensorSerial"
        doAssert named, name & " has no sensorSerial field in a trace-level target"

    block shippedSegyRev0SensorHeaders:
      const Trace = 3600
      var bytes = newString(Trace + 240 + 4)
      let text = "C 1 LINE AND POINT NUMBERS ARE X 100 IN TRACE HEADERS\nC 2 Little Endian"
      for i, c in text: bytes[i] = c
      for (at, value) in [(3216, 0xD0), (3217, 7), (3220, 1), (3224, 5),
          (Trace + 114, 1), (Trace + 116, 0xD0), (Trace + 117, 7),
          (Trace + 120, 24), (Trace + 178, 0x93), (Trace + 179, 0x13),
          (Trace + 196, 0x34), (Trace + 197, 0x12), (Trace + 201, 2),
          (Trace + 212, 100), (Trace + 230, 42)]:
        bytes[at] = char(value)
      let path = fx.dir / "sensor.sgy"
      writeFile(path, bytes)
      let repo = currentSourcePath().parentDir.parentDir / "vendormaps"
      var st = initAppState()
      defer: st.shutdown()
      st.setVendorFolders(@[VendorFolder(dir: repo, origin: voProgram)])
      doAssert st.settle(st.vendorGen == 1)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      st.apply Command(kind: ckSelect, traces: @[st.sessions[0].base], mode: smReplace)
      st.apply Command(kind: ckInspect, inspect: {ipTraceHeaders})
      doAssert st.settle(st.inspection.answer.traces.len == 1 and
        st.inspection.answer.traces[0].rows.len > 0), "the sensor trace's headers were not read"
      let blocks = st.inspection.answer.traces[0].vendor.blocks
      doAssert blocks.len == 1, "the shipped map did not decode the sensor"
      let b = blocks[0]
      doAssert b.map == "mfr50-segy-rev0"
      doAssert b.fieldOf("sensorSerial") == "4660"
      doAssert b.fieldOf("preampGain") == "24"
      doAssert b.fieldOf("gpsTimeLock") == "2"
      doAssert abs(parseFloat(b.fieldOf("sensorTilt")) - 5.7295779513) < 1e-9
      doAssert b.fieldOf("firstSampleTime") == "42"

    block shippedMapsOfCode50ChosenByRevision:
      let repo = currentSourcePath().parentDir.parentDir / "vendormaps"
      let load = loadVendorFolders([VendorFolder(dir: repo, origin: voProgram)])
      for (major, minor, name) in [(2, 1, "mfr50-rev21"), (3, 0, "mfr50-rev3")]:
        let ctx = VendorContext(format: skSegd, manufacturer: 50, serial: -1,
          revision: VendorRevision(major: major, minor: minor))
        var chosen: seq[string]
        for m in load.registry.maps:
          if m.name.startsWith("mfr") and m.applies(ctx): chosen.add m.name
        doAssert chosen == @[name], $(major, minor, chosen)

    block shippedSegdMapCountsDeadTraces:
      let path = fx.vendorTraceSegd(50)
      var file = openSeismic(path)
      let offset = int(file.traceEntry(0).offset)
      file.close()
      var bytes = readFile(path)
      bytes[offset + 11] = char(3) # Trace Header byte 12 is the edit code.
      writeFile(path, bytes)
      let repo = currentSourcePath().parentDir.parentDir / "vendormaps"
      var st = initAppState()
      defer: st.shutdown()
      st.setVendorFolders(@[VendorFolder(dir: repo, origin: voProgram)])
      doAssert st.settle(st.vendorGen == 1)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      let keys = st.sessions[0].file.index.keys
      doAssert keys[0].status == tsDead, "recorder edit code 3 stayed live"
      doAssert keys[1].status == tsLive, "an unedited trace was counted as dead"

    block shippedMapFindsModulesByTheirBytes:
      # the code-9 map in the repository, on generated Rev 2.0 records: modules found by their bytes, not by
      # position (a made-up module first), one field of each kind, and the trace extensions' version gating
      let repo = currentSourcePath().parentDir.parentDir / "vendormaps"
      let load = loadVendorFolders([VendorFolder(dir: repo, origin: voProgram)])
      proc module(head: openArray[int]): seq[byte] =
        result = newSeq[byte](32)
        for i, v in head: result[i] = byte(v)
      proc putBits(b: var seq[byte]; at: int; bits: uint64; n: int) =
        for i in 0 ..< n: b[at + i] = byte((bits shr (8 * (n - 1 - i))) and 0xFF)
      var made = module([9, 0, 0, 9, 1, 1, 0, 1]) # content type 9: not a module of the map
      proc acqModule(version, blocks: int): seq[byte] =
        result = module([9, 0, 0, 1, 1, 1, 0, 1])
        result[12] = 0x12; result[13] = 0x34; result[14] = 0x56; result[15] = 0x78 # shot serial 0x12345678
        result[17] = 0xAB; result[18] = 0xC4 # record serial 0xABC, trigger method 4
        result[19] = 0x21 # sync 2, status 1
        result[20] = 0xFF; result[21] = 0xFF; result[22] = 0xFB # phase error -5
        result[24] = 0x01; result[25] = 0x02 # 258 receiver channels
        result[29] = byte(version); result[30] = 1; result[31] = byte(blocks)
      var where = module([9, 0, 0, 2, 0, 0, 0, 1])
      putBits(where, 8, cast[uint64](1234567.25'f64), 8)
      putBits(where, 24, uint64(cast[uint32](-12.5'f32)), 4)
      let third = module([9, 1, 0, 2, 0, 0, 0, 1]) # sponsorship 256, content type 2: not a Source Location
      var rec = SegdRecord(layout: slRev2)
      rec.revision = SegdRevision(major: 2, minor: 0)
      rec.gh1.manufacturerCode = 9
      rec.extended = made & acqModule(3, 3) & where & third
      var log: DiagLog
      let blocks = load.registry.decodeVendorAreas(rec, log, "generated")
      var found = ""
      var located = false
      for b in blocks:
        if b.name == "acqDetail":
          doAssert b.blockNumber == 2, "the module was not found at its own place"
          doAssert b["shotSerialNumberId"].intVal == 0x12345678, "shot serial"
          doAssert b["recordSerialNumberId"].intVal == 0xABC, "12-bit record serial"
          doAssert b["triggerMethod"].label == "Hi-resolution Time", "trigger label"
          doAssert b["sampleClockSynchronization"].intVal == 2 and
            b["sampleClockSynchronizationStatus"].intVal == 1, "sync nibbles"
          doAssert b["sampleClockPhaseError"].intVal == -5, "negative 24-bit phase error"
          doAssert b["receiverChannelCount"].intVal == 258, "receiver count beyond 255"
          found = b.name
        elif b.name == "sourceLocation":
          doAssert b.blockNumber == 3
          doAssert b["pointEasting"].floatVal == 1234567.25, "easting is a 64-bit float"
          doAssert b["pointElevation"].floatVal == -12.5, "elevation is a 32-bit float"
          located = true
        elif b.name == "extModuleHeader" and b.blockNumber == 4:
          doAssert "moduleContentType" notin b and b["moduleSponsoredContentType"].intVal == 2,
            "a content type of another sponsorship got a label"
      doAssert found == "acqDetail" and located, "a module was not decoded"
      doAssert blocks.len == 6 and log.len == 0, "headers of four modules and the contents of two"
      # the trace extensions follow the Extended Trace Header Version of the Acquisition Detail module
      proc traceBlocks(version, count: int): (bool, bool, bool, bool) =
        rec.extended = made & acqModule(version, count)
        var t = SegdTrace(layout: slRev2, extensions: newSeq[byte](64))
        t.extensions[24] = 0x43 # orientation 3
        t.extensions[34] = 5 # module serial 5
        t.extensions[47] = 1 # first sample time 1
        var l: DiagLog
        var two, three, orient, first = false
        for b in load.registry.decodeVendorAreas(rec, t, l, "generated"):
          if b.name == "geoResTraceExt2":
            two = b.fields.len > 0
            orient = "sensorOrientationDescription" in b
          if b.name == "geoResTraceExt3":
            three = "sensorSerial" in b
            first = "firstSampleTime" in b
        (two, three, orient, first)
      doAssert traceBlocks(3, 3) == (true, true, true, true), "version 3"
      doAssert traceBlocks(2, 3) == (true, true, true, false), "version 2 with three blocks: no first sample time"
      doAssert traceBlocks(2, 2) == (true, false, true, false), "version 2 with two blocks has no extension 3"
      doAssert traceBlocks(0, 2) == (true, false, false, false), "version 0: no orientation, no extension 3"
      doAssert traceBlocks(4, 3) == (false, false, false, false), "an unknown version decodes nothing"
      # without the module the map does not apply: nothing decoded, nothing logged
      rec.extended = made
      doAssert load.registry.decodeVendorAreas(rec, log, "generated").len == 0 and log.len == 0

    block oneNoteNotTwo:
      let beside = fx.dir / "note"
      createDir(beside)
      writeFile(beside / "README.md", "already")
      doAssert prepareVendorDir(beside, VendorNotes)
      doAssert not fileExists(beside / VendorReadmeName), "a README.txt beside a README.md"
      doAssert fileExists(beside / VendorGuideName)

    block aProgramFolderThatCannotBeWrittenIsNoFailure:
      let beside = fx.dir / "bin"
      createDir(beside)
      doAssert prepareVendorDir(beside / "vendormaps", VendorNotes)
      doAssert readFile(beside / "vendormaps" / VendorGuideName) == VendorGuide
      writeFile(beside / "vendormaps" / VendorReadmeName, "kept")
      doAssert prepareVendorDir(beside / "vendormaps", VendorNotes)
      doAssert readFile(beside / "vendormaps" / VendorReadmeName) == "kept",
        "preparing the folder overwrote its existing readme"
      let locked = fx.dir / "locked"
      createDir(locked)
      setFilePermissions(locked, {fpUserRead, fpUserExec})
      try:
        var canWrite = false # a user who may write there anyway (root): nothing to see
        try:
          writeFile(locked / "probe", "")
          removeFile(locked / "probe")
          canWrite = true
        except IOError, OSError: discard
        if not canWrite:
          doAssert not prepareVendorDir(locked / "vendormaps", VendorNotes)
      finally:
        setFilePermissions(locked, {fpUserRead, fpUserWrite, fpUserExec})

when isMainModule:
  main()
