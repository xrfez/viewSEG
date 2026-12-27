## What is remembered about a file in the records database (`rememberFilesIn`), through
## `core/state`, run after run (each run an `AppState` of its own, shut down as at a quit):
##
## - a trace killed, one reversed, the polarity of all traces reversed, a trace's own filter and
##   a time shift by the user, and one killed by an agent; the file is renamed; the next run
##   opens it under its new name: the user's edits are back at once and drawn, the agent's is
##   not, the history is empty (it is the session's); the filter and shift taken off are
##   written so;
## - a copy with one byte changed in the middle of a trace (its size and first and last 64 KiB
##   those of the file, a time of its own) is checked by the hash of every byte, its edits
##   refused meanwhile, and is another file: new, said ("holds other content"), nothing brought
##   back, its own edit kept apart from the file's;
## - edits taken off to nothing leave nothing remembered; Ctrl+Z writes them again;
## - a file's list exported as CSV (trace, record, channel, edit) and as NIF, never over the data
##   file, and each imported again as one step; a table without a trace column refused;
## - a file whose drive does not answer when its stamp is read: the plot opens and draws, edits
##   are refused with words until the stamp comes, then the remembered edits come and an edit
##   is taken;
## - a copy with a time of its own is confirmed by its hash, which holds no background job (a
##   lane of its own), and gets the file's edits;
## - a file rewritten in the middle while its hash runs is not confirmed;
## - an export leaves out an agent's kill (for the session only), and says so;
## - File memory lists past an entry whose drive does not answer, which is "not answering" and
##   never gone;
## - one file opened under three paths (itself, a symbolic link, a copy that kept its time) has
##   one set of edits and one content, the kills made under each kept, back under any path in
##   the next run;
## - what is remembered forgotten from File memory: the file shows none of it and the database
##   holds none of it; forgotten, then the same trace killed again: the new kill is kept;
## - the data file's bytes and modification time are as they were through all of it.
##
## Seen to fail (with the earlier store of a document per file): with the kept lists written
## from what is shown, "the agent's kill was remembered"; with the hash on the background lane,
## "a background job waits behind a file's hash"; with the files looked at in the listing's
## job, "the listing waits for a drive that does not answer"; with the edits shown exported,
## "the export holds the agent's kill"; with the edits kept by path (`keyOf` the path itself),
## "the link does not share the edits".
## With the CSV reader ignoring the file column, "the other CSV file was not named in a warning".
## Without `exportEdits` checking whether edits wait, "the export did not say why it must wait".
## With NIF export as the fallback, a .txt export could not be imported. Without comparing
## sizes for a session-only file, the NIF carrying a different size gave no warning.
## With no note when hashes could not be compared, a NIF imported with no records database
## did not say only the size was compared.
## Without the missing remembered-entry check, importing into a project with an open file
## raised IndexDefect. Without the size-only note on the no-change message, a repeated NIF
## import omitted the comparison notice. With the no-change sentence already ending in a
## full stop, a repeated import said "already..". With a wrong name for the first
## no-database import, the size-only sentence was "3 edits imported from other.nif (only
## its size was compared).".

import std/[atomics, options, os, sequtils, strutils, times]
import viewSEG/core/[edits, jobs, processing, state]
import viewSEG/core/store/db
import viewSEG/core/records/schema
import utils/[faultyfs, fixtures, records, steps, waiting, tilefixtures]

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

proc answered(st: AppState): bool =
  let p = st.panel(MainPanel)
  p.laidOut and not p.pending.isEmpty and st.tiles(0).len > 0 and
    st.tiles(0).lastTile.request == p.pending

proc showFile(st: var AppState; path: string) =
  ## Shows `path` in the main panel and waits until it is drawn (what is remembered of it may
  ## still be undecided).
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.sessions.len >= 1 and st.sessions[^1].path == path and
    st.panel(MainPanel).laidOut), "not shown: " & path
  st.apply Command(kind: ckView, panel: MainPanel,
    view: fitAll(st.panel(MainPanel).layout, 640, 480))
  doAssert st.settle(st.answered), "not drawn: " & path

proc openFile(st: var AppState; path: string) =
  ## `showFile`, then waits until what is remembered of `path` is decided.
  st.showFile(path)
  doAssert st.settle(st.decided(path) and not st.remembering(path).looking),
    "not decided: " & path & " (" & $st.recordState(path) & ")"

proc base(st: AppState): int = st.sessions[^1].base

proc edit(st: var AppState; edit: TraceEdit; trace: int; on = true; by = coWindow) =
  st.apply Command(kind: ckEdit, panel: MainPanel, edit: edit, edited: @[st.base + trace],
    on: on, origin: by)

proc said(st: AppState; words: string; severity = sevInfo): int =
  for e in st.log:
    if words in e.text and e.severity == severity: inc result

proc lastWarning(st: AppState): string =
  for e in st.log:
    if e.severity == sevWarning: result = e.text

proc lastError(st: AppState): string =
  for e in st.log:
    if e.severity == sevError: result = e.text

proc lastEdits(st: AppState): string =
  ## The no-change import's info sentence, naming the list and the open file.
  for e in st.log:
    if e.source == "edits" and e.severity == sevInfo: result = e.text

proc quiet(st: AppState): bool =
  ## Nothing said of the identity's and the hash's jobs ending.
  for e in st.log:
    if e.source == "jobs": return false
  true

proc written(st: var AppState): bool =
  ## Every edit handed to the store thread and answered, and no hash under way.
  st.settle(st.allWritten and st.jobs.active.len == 0)

proc keyOf(st: AppState; path: string): string =
  ## The key of what is remembered of the open file at `path` (File memory's `doc`).
  recordKey(ContentId(st.remembering(path).content))

proc listed(st: var AppState): seq[FileRecord] =
  ## What File memory lists, once its listing and its look at the files ended.
  st.apply Command(kind: ckFileMemory)
  doAssert st.settle(st.memoryList.listed and not st.memoryList.listing and
    st.memoryList.records.allIt(not it.looking))
  st.memoryList.records

proc seed(config: string; files: openArray[tuple[name, path: string; size: int64]]) =
  ## Contents remembered with a kill each, last seen at `path`, written into the records
  ## database by a connection of the test's own (no run has it open).
  createDir(config / RecordsFolder)
  var d = open(recordsFileIn(config), RecordsAppId, Migrations)
  try:
    let now = nsOf(getTime())
    d.writing ch:
      for f in files:
        let id = d.upsertContent(ch, f.size, uint64(f.size), none(uint64), 0, now)
        doAssert d.upsertSighting(ch, id, f.path, f.name, now, now)
        var l = EditLists()
        l.lists[teKilled] = @[0]
        discard d.writeEdits(ch, id, 0, toEditsRow(l, now))
  finally:
    d.close()

proc main*() =

  var backgroundRan: Atomic[bool]

  install()
  installSteps()
  withFixtures fx:
    let config = fx.dir / "config"
    let a = fx.surveySegy()
    # a whole second, so that a copy can be given exactly its time (`utimes`)
    setLastModificationTime(a, initTime(getLastModificationTime(a).toUnix - 60, 0))
    let kept = (readFile(a), getLastModificationTime(a))
    block firstRun:
      var st = start(config)
      st.openFile(a)
      doAssert st.recordState(a) == rsNew and st.editsOf(0).isEmpty
      st.edit(teKilled, 3)
      st.edit(teReversed, 5)
      st.apply Command(kind: ckReverseAll, panel: MainPanel, reverse: true)
      st.apply Command(kind: ckOwnFilter, panel: MainPanel, edited: @[st.base + 15], on: true,
        processing: Processing(band: pbLowCut, f1: 8, f2: 16), filterPlace: fpAfter)
      st.apply Command(kind: ckTimeShift, panel: MainPanel, edited: @[st.base + 16], on: true,
        ms: 4.0)
      st.agentLevel = alChange # (from keep up an agent's edit is remembered)
      st.edit(teKilled, 7, by = coAgent)
      doAssert st.panel(MainPanel).layers[0].reversed and st.editsOf(0).has(teKilled, 7)
      doAssert st.written
      doAssert st.recordState(a) == rsConfirmed, $st.recordState(a)
      let l = editsAt(config, a)
      doAssert l.lists[teKilled] == @[3], "the agent's kill was remembered: " & dumpRows(config)
      doAssert l.lists[teReversed] == @[5] and l.allReversed and l.filters.len == 1 and
        l.shiftOf(16) == 4.0, dumpRows(config)
      doAssert rowAt(config, a).get.full.isSome, "the content has no hash of every byte"
      st.shutdown()
    let b = fx.dir / "renamed.sgy"
    moveFile(a, b)
    block renamed:
      var st = start(config)
      st.openFile(b)
      doAssert st.recordState(b) == rsConfirmed, $st.recordState(b)
      doAssert st.editsOf(0).has(teKilled, 3) and st.editsOf(0).has(teReversed, 5),
        "the edits came at once"
      doAssert not st.editsOf(0).has(teKilled, 7), "the agent's kill came back"
      doAssert st.editsOf(0).allReversed and st.panel(MainPanel).layers[0].reversed
      doAssert st.editsOf(0).ownOf(15).filter.spec.f1 == 8 and st.editsOf(0).shiftOf(16) == 4.0,
        "the filter and the shift did not come back"
      doAssert not st.editsOf(0).canUndo, "the history is the session's"
      doAssert st.settle(st.answered)
      template t: untyped = st.tiles(0).lastTile
      doAssert t.isKilled(t.traces.find(3)), "the tile does not draw the kill"
      st.apply Command(kind: ckOwnFilter, panel: MainPanel, edited: @[st.base + 15], on: false)
      st.apply Command(kind: ckTimeShift, panel: MainPanel, edited: @[st.base + 16], on: false)
      doAssert st.written
      let l = editsAt(config, b)
      doAssert l.filters.len == 0 and l.shifts.len == 0 and l.lists[teKilled] == @[3],
        dumpRows(config)
      doAssert sightingsIn(config).anyIt(it.path == b and it.name == "renamed.sgy")
      doAssert countsIn(config).contents == 1, dumpRows(config)
      st.shutdown()
    doAssert (readFile(b), getLastModificationTime(b)) == kept, "the data file changed"
    block changedCopy:
      var bytes = readFile(b)
      let at = bytes.len div 2
      bytes[at] = char(ord(bytes[at]) xor 0x10)
      let c = fx.dir / "changed.sgy"
      writeFile(c, bytes)
      var st = start(config)
      holdStep("reading every byte")
      st.showFile(c)
      doAssert st.settle(st.recordState(c) == rsChecking), $st.recordState(c)
      doAssert st.editsOf(0).isEmpty, "a remembered edit is shown while the copy is checked"
      st.edit(teKilled, 9)
      doAssert not st.editsOf(0).has(teKilled, 9) and st.said("its edits wait", sevWarning) == 1,
        "an edit was taken while the copy was checked"
      releaseStep("reading every byte")
      doAssert st.settle(st.recordState(c) == rsNew and not st.remembering(c).looking),
        $st.recordState(c)
      doAssert st.editsOf(0).isEmpty, "the changed copy shows the edits of the file it was " &
        "copied from"
      doAssert st.said("holds other content", sevWarning) == 1, st.lastWarning
      st.edit(teKilled, 9)
      doAssert st.editsOf(0).has(teKilled, 9), "an edit is refused once the copy is decided"
      doAssert st.written
      doAssert st.quiet, "the jobs of what is remembered were said to end"
      doAssert countsIn(config).contents == 2, dumpRows(config)
      doAssert editsAt(config, c).lists[teKilled] == @[9], dumpRows(config)
      doAssert editsAt(config, b).lists[teKilled] == @[3],
        "the file's edits hold what was made on the changed copy: " & dumpRows(config)
      # the copy's own content: not for the later blocks
      st.apply Command(kind: ckForgetFiles, forget: @[st.keyOf(c)])
      doAssert st.written
      st.shutdown()
      removeFile(c)
      doAssert countsIn(config).contents == 1, dumpRows(config)
    block clearedAndBack:
      var st = start(config)
      st.openFile(b)
      doAssert st.editsOf(0).has(teKilled, 3)
      st.apply Command(kind: ckClearEdits, panel: MainPanel)
      doAssert st.written
      doAssert editsAt(config, b).isEmpty and rowsWithEdits(config).len == 0,
        "edits taken off to nothing are still remembered: " & dumpRows(config)
      st.apply Command(kind: ckUndoEdit, panel: MainPanel)
      doAssert st.written
      doAssert editsAt(config, b).lists[teKilled] == @[3], "the undo did not write them again"
      st.shutdown()
    block exportAndImport:
      var st = start(config)
      st.openFile(b)
      doAssert st.editsOf(0).has(teKilled, 3)
      let csv = fx.dir / "list.csv"
      let nif = fx.dir / "list.NIF"
      let otherExt = fx.dir / "list.txt"
      let sizeOnly = fx.dir / "size-only.nif"
      st.apply Command(kind: ckExportEdits, panel: MainPanel, listPath: csv)
      st.apply Command(kind: ckExportEdits, panel: MainPanel, listPath: nif)
      st.apply Command(kind: ckExportEdits, panel: MainPanel, listPath: otherExt)
      st.apply Command(kind: ckExportEdits, panel: MainPanel, listPath: b)
      doAssert "never writes over" in st.lastWarning, st.lastWarning
      doAssert st.settle(fileExists(csv) and fileExists(nif) and fileExists(otherExt))
      let text = readFile(csv)
      doAssert text.startsWith(CsvHeader & "\nall,,,reversed,renamed.sgy\n" &
        "4,11,4,killed,renamed.sgy\n6,11,6,reversed,renamed.sgy\n"), text
      doAssert "(killed \"4\")" in readFile(nif) and "renamed.sgy" in readFile(nif)
      let other = fx.dir / "other.csv"
      writeFile(other, text.replace(b.extractFilename, a.extractFilename))
      let otherNif = fx.dir / "other.nif"
      var otherDoc = readFile(nif)
      const quick = "(quick \""
      let hashAt = otherDoc.find(quick)
      doAssert hashAt >= 0, "the export did not have a quick hash"
      let firstDigit = hashAt + quick.len
      otherDoc[firstDigit] = if otherDoc[firstDigit] == '0': '1' else: '0'
      writeFile(otherNif, otherDoc)
      let fullNif = readFile(nif)
      writeFile(sizeOnly, fullNif[0..<firstDigit] & repeat('0', 16) &
        fullNif[firstDigit + 16..^1])
      st.apply Command(kind: ckClearEdits, panel: MainPanel)
      for list in [otherExt, csv, nif, other, otherNif, sizeOnly]:
        let nameWarnings = st.said("in its file column", sevWarning)
        let warnings = st.said("file identity differs", sevWarning)
        st.apply Command(kind: ckImportEdits, panel: MainPanel, listPath: list)
        doAssert st.settle(st.editsOf(0).has(teKilled, 3) or "Cannot import" in st.lastError)
        doAssert st.editsOf(0).has(teKilled, 3), "not imported: " & list & " " & st.lastError
        if list == other:
          doAssert st.said("in its file column", sevWarning) == nameWarnings + 1 and
            a.extractFilename in st.lastWarning and b.extractFilename in st.lastWarning,
            "the other CSV file was not named in a warning"
          doAssert st.said("was made on another file", sevWarning) == 0,
            "a CSV name comparison claimed the data differed"
          doAssert st.said("only its size was compared") == 0,
            "a CSV import said a size was compared"
        elif list == otherNif:
          doAssert st.said("file identity differs", sevWarning) == warnings + 1
          doAssert st.said("only its size was compared") == 0,
            "hashes were compared, so the import should not say only the size was"
        elif list == sizeOnly:
          doAssert st.said("file identity differs", sevWarning) == warnings
          doAssert st.said("only its size was compared", sevInfo) == 1,
            "a zero quick hash was treated as compared"
        else:
          doAssert st.said("file identity differs", sevWarning) == warnings,
            "unexpected warning on " & list.extractFilename
          doAssert st.said("only its size was compared") == 0,
            "only the size was claimed compared on " & list.extractFilename
        doAssert st.editsOf(0).has(teReversed, 5) and st.editsOf(0).allReversed and
          st.panel(MainPanel).layers[0].reversed
        doAssert "3 edits imported from " & list.extractFilename in
          describe(st.editsOf(0).nextUndo)
        st.apply Command(kind: ckUndoEdit, panel: MainPanel)
        doAssert st.editsOf(0).isEmpty, "the import is not one step"
      let oversized = fx.dir / "oversized.csv"
      writeFile(oversized, "trace,edit\n9223372036854775808,kill\n4,kill\n")
      st.apply Command(kind: ckImportEdits, panel: MainPanel, listPath: oversized)
      doAssert st.settle(st.editsOf(0).has(teKilled, 3))
      doAssert "line 2" in st.lastWarning and "is not a trace number" in st.lastWarning,
        "the CSV did not explain the skipped trace number"
      st.apply Command(kind: ckUndoEdit, panel: MainPanel)
      writeFile(fx.dir / "bad.csv", "station,edit\n1,kill\n")
      st.apply Command(kind: ckImportEdits, panel: MainPanel, listPath: fx.dir / "bad.csv")
      doAssert st.settle("Cannot import" in st.lastError), st.lastError
      st.apply Command(kind: ckUndoEdit, panel: MainPanel) # the clear: as before
      doAssert st.editsOf(0).has(teKilled, 3)
      doAssert st.written
      doAssert editsAt(config, b).lists[teKilled] == @[3], dumpRows(config)
      st.shutdown()
    block exportAndImportWithoutRecords:
      let locked = fx.dir / "config-locked"
      createDir(locked)
      writeFile(locked / RecordsFolder, "not a folder")
      var st = start(locked)
      doAssert st.settle(st.said("Edits are kept for this session only", sevWarning) == 1)
      st.openFile(b)
      doAssert st.recordState(b) == rsSession
      st.apply Command(kind: ckOwnFilter, panel: MainPanel, edited: @[st.base + 15], on: true,
        processing: Processing(band: pbLowCut, f1: 8, f2: 16), filterPlace: fpAfter)
      st.apply Command(kind: ckTimeShift, panel: MainPanel, edited: @[st.base + 16], on: true,
        ms: 4.0)
      st.apply Command(kind: ckFileAuxMark, auxFile: b, auxPosition: 1, auxMarked: amMarked,
        auxShiftMs: -2.5)
      let expected = st.editsOf(0).shown
      doAssert expected.count == 3, $expected
      let csv = fx.dir / "mixed.csv"
      st.apply Command(kind: ckExportEdits, panel: MainPanel, listPath: csv)
      doAssert st.settle(fileExists(csv))
      st.apply Command(kind: ckClearEdits, panel: MainPanel)
      doAssert st.editsOf(0).isEmpty
      let beforeCsv = st.said("only its size was compared")
      st.apply Command(kind: ckImportEdits, panel: MainPanel, listPath: csv)
      doAssert st.settle(st.editsOf(0).shown == expected), $st.editsOf(0).shown
      doAssert st.said("only its size was compared") == beforeCsv,
        "a CSV import said a size was compared"
      st.apply Command(kind: ckImportEdits, panel: MainPanel, listPath: csv)
      let csvSaid = "Every edit in " & csv.extractFilename & " was on " &
        b.extractFilename & " already."
      doAssert st.settle(csv.extractFilename in st.lastEdits), st.lastEdits
      doAssert st.lastEdits == csvSaid, st.lastEdits
      st.apply Command(kind: ckUndoEdit, panel: MainPanel)
      doAssert st.editsOf(0).isEmpty, "one undo did not remove the mixed CSV edits"
      let nif = fx.dir / "other.nif"
      let beforeNif = st.said("only its size was compared")
      st.apply Command(kind: ckImportEdits, panel: MainPanel, listPath: nif)
      doAssert st.settle(st.editsOf(0).has(teKilled, 3))
      doAssert st.said("file identity differs", sevWarning) == 0
      doAssert st.said("stored file size differs", sevWarning) == 0
      doAssert st.said("only its size was compared", sevInfo) == beforeNif + 1,
        "no records database: the import did not say only the size was compared"
      var sizeSaid = ""
      for e in st.log:
        if e.severity == sevInfo and "only its size was compared" in e.text:
          sizeSaid = e.text
      doAssert "imported from " & nif.extractFilename in sizeSaid, sizeSaid
      st.apply Command(kind: ckImportEdits, panel: MainPanel, listPath: nif)
      let nifSaid = "Every edit in " & nif.extractFilename & " was on " &
        b.extractFilename & " already (only its size was compared)."
      doAssert st.settle(nif.extractFilename in st.lastEdits), st.lastEdits
      doAssert st.lastEdits == nifSaid, st.lastEdits
      st.apply Command(kind: ckUndoEdit, panel: MainPanel)
      let sizeList = fx.dir / "different-size.nif"
      let size = getFileSize(b)
      let exported = readFile(nif)
      let sizeField = "(size " & $size & ")"
      doAssert sizeField in exported
      writeFile(sizeList, exported.replace(sizeField, "(size " & $(size + 1) & ")"))
      let beforeSize = st.said("only its size was compared")
      st.apply Command(kind: ckImportEdits, panel: MainPanel, listPath: sizeList)
      doAssert st.settle(st.editsOf(0).has(teKilled, 3))
      doAssert st.said("stored file size differs", sevWarning) == 1 and
        sizeList.extractFilename in st.lastWarning, "the session-only NIF size mismatch was silent"
      doAssert st.said("only its size was compared", sevInfo) == beforeSize + 1,
        "a size mismatch with no records did not say only the size was compared"
      st.shutdown()
    block projectWithUnrememberedOpenFile:
      var st = initAppState()
      st.showFile(b)
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "project-with-open-file")
      doAssert st.settle(st.inProject and st.projectOpening.len == 0)
      st.apply Command(kind: ckImportEdits, panel: MainPanel, listPath: fx.dir / "list.NIF")
      doAssert st.settle(st.said("only its size was compared") == 1)
      st.shutdown()
    block driveDoesNotAnswer:
      var st = start(config)
      holdStep("reading its first and last bytes")
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: b)
      doAssert waitUntil((discard st.drainInbox();
        inStep("reading its first and last bytes").len == 1))
      doAssert st.settle(st.panel(MainPanel).laidOut)
      st.apply Command(kind: ckView, panel: MainPanel,
        view: fitAll(st.panel(MainPanel).layout, 640, 480))
      fault(b, fkHang, {foOpen, foRead})
      releaseStep("reading its first and last bytes")
      doAssert waitUntil(hung() == 1), "the stamp's read does not hang"
      doAssert st.settle(st.answered and st.tiles(0).len > 0), "the plot waits for the stamp"
      doAssert st.recordState(b) == rsReading and st.editsOf(0).isEmpty, $st.recordState(b)
      doAssert "reading its first and last bytes" in st.checkingWords(b), st.checkingWords(b)
      st.edit(teKilled, 9)
      doAssert not st.editsOf(0).has(teKilled, 9) and st.said("its edits wait", sevWarning) == 1,
        "an edit was taken before the file's stamp was known"
      let blocked = [fx.dir / "blocked.csv", fx.dir / "blocked.nif"]
      for dest in blocked:
        let warnings = st.said("its edits wait", sevWarning)
        st.apply Command(kind: ckExportEdits, panel: MainPanel, listPath: dest)
        doAssert st.said("its edits wait", sevWarning) == warnings + 1 and
          "reading its first and last bytes" in st.lastWarning,
          "the export did not say why it must wait: " & dest.extractFilename
      release(b)
      doAssert st.settle(st.recordState(b) == rsConfirmed and st.editsOf(0).has(teKilled, 3)),
        "the edits did not come once the drive answered: " & $st.recordState(b)
      st.edit(teKilled, 9)
      doAssert st.editsOf(0).has(teKilled, 9), "an edit is refused once the stamp came"
      st.edit(teKilled, 9, on = false)
      doAssert st.written
      for dest in blocked:
        doAssert not fileExists(dest), "an export was queued while edits waited"
      doAssert editsAt(config, b).lists[teKilled] == @[3], dumpRows(config)
      st.shutdown()
    block hashBesideBackground:
      # a copy with a time of its own is checked by the hash of every byte (a large file, or
      # one on a share): it holds no background work, a QC check queued after it runs at once;
      # once it agrees the copy is the file's content and shows its edits
      let c = fx.dir / "copy.sgy"
      writeFile(c, readFile(b))
      var st = start(config)
      holdStep("reading every byte")
      st.showFile(c)
      doAssert waitUntil((discard st.drainInbox(); inStep("reading every byte").len == 1))
      doAssert st.recordState(c) == rsChecking, $st.recordState(c)
      backgroundRan.store(false)
      discard st.jobs.submit(JobSpec(title: "Check the records", lane: jlBackground),
        proc (ctx: JobContext) {.gcsafe.} = backgroundRan.store(true))
      doAssert waitUntil(backgroundRan.load), "a background job waits behind a file's hash"
      releaseStep("reading every byte")
      doAssert st.settle(st.recordState(c) == rsConfirmed and not st.remembering(c).looking)
      doAssert st.editsOf(0).has(teKilled, 3) and st.editsOf(0).allReversed,
        "the copy confirmed by its hash does not show the file's edits"
      doAssert st.written
      doAssert countsIn(config).contents == 1, dumpRows(config)
      st.shutdown()
      removeFile(c)
    block changedWhileHashed:
      # a copy rewritten in place while its hash runs, a byte in the middle (its size and its
      # ends as they were): it is not confirmed as the file's content
      let c = fx.dir / "rewritten.sgy"
      writeFile(c, readFile(b))
      var st = start(config)
      holdStep("reading every byte")
      st.showFile(c)
      doAssert waitUntil((discard st.drainInbox(); inStep("reading every byte").len == 1))
      var f = open(c, fmReadWriteExisting)
      f.setFilePos(getFileSize(c) div 2)
      f.write "x"
      f.close()
      releaseStep("reading every byte")
      doAssert st.settle(st.decided(c) and not st.remembering(c).looking), $st.recordState(c)
      doAssert st.recordState(c) == rsNew and st.editsOf(0).isEmpty,
        "a file changed in the middle while it was hashed was confirmed: " & $st.recordState(c)
      st.shutdown()
      removeFile(c)
    block exportLeavesOutTheAgents:
      # an export is handed on and outlives the session: an agent's kill (shown for the
      # session only) is left out of it, and said
      var st = start(config)
      st.openFile(b)
      doAssert st.editsOf(0).has(teKilled, 3)
      st.agentLevel = alChange
      st.edit(teKilled, 6, by = coAgent)
      let csv = fx.dir / "agent.csv"
      st.apply Command(kind: ckExportEdits, panel: MainPanel, listPath: csv)
      doAssert st.settle(fileExists(csv))
      let text = readFile(csv)
      doAssert "\n4,11,4,killed," in text and "\n7," notin text,
        "the export holds the agent's kill: " & text
      doAssert st.said("leaves out 1 edit shown for this session only") == 1,
        "the edit left out is not said"
      st.apply Command(kind: ckClearEdits, panel: MainPanel) # none for the next blocks
      doAssert st.written
      st.shutdown()
    block listedPastAHungDrive:
      # File memory with an entry on a drive that does not answer: the listing comes at once,
      # the entries elsewhere are looked at, the one held is "not answering" (never gone), and
      # its answer, once the drive gives it, is still taken
      let hungDir = fx.dir / "a-hung-share"
      let placeDir = fx.dir / "place"
      createDir(hungDir)
      createDir(placeDir)
      writeFile(hungDir / "far.sgy", newString(300))
      writeFile(placeDir / "here.sgy", newString(400))
      seed(config, [("far.sgy", hungDir / "far.sgy", 300'i64),
        ("here.sgy", placeDir / "here.sgy", 400'i64), ("gone.sgy", placeDir / "gone.sgy", 500'i64)])
      proc rec(st: AppState; name: string): FileRecord =
        for r in st.memoryList.records:
          if r.name == name: return r
      var st = start(config)
      fault(hungDir, fkHang, {foStat})
      st.apply Command(kind: ckFileMemory)
      doAssert waitUntil((discard st.drainInbox(); st.memoryList.listed and
        not st.memoryList.listing)), "the listing waits for a drive that does not answer"
      doAssert st.rec("far.sgy").name.len > 0 and st.rec("here.sgy").name.len > 0 and
        st.rec("gone.sgy").name.len > 0, $st.memoryList.records.mapIt(it.name)
      doAssert st.settle(st.rec("gone.sgy").gone and not st.rec("here.sgy").looking and
        st.rec("far.sgy").silent), "the entries after the one held were not looked at"
      doAssert not st.rec("here.sgy").gone and not st.rec("far.sgy").gone
      release(hungDir)
      doAssert st.settle(not st.rec("far.sgy").silent and not st.rec("far.sgy").looking),
        "the late answer was not taken"
      doAssert not st.rec("far.sgy").gone
      st.apply Command(kind: ckForgetFiles, forget: @[st.rec("far.sgy").doc,
        st.rec("here.sgy").doc, st.rec("gone.sgy").doc])
      doAssert st.written
      doAssert countsIn(config).contents == 1, dumpRows(config)
      st.shutdown()
    block onePathAndAnother:
      # one file opened under three paths (a symbolic link, a copy that kept its time: each
      # proven the file's content by its stamp): one set of edits, every path's kept, one
      # content, back under any path in the next run
      let l = fx.dir / "link.sgy"
      createSymlink(b, l)
      let c = fx.dir / "same-copy.sgy"
      writeFile(c, readFile(b))
      setLastModificationTime(c, getLastModificationTime(b))
      var st = start(config)
      st.openFile(b)
      doAssert st.recordState(b) == rsConfirmed and st.editsOf(0).isEmpty
      st.edit(teKilled, 4)
      st.openFile(l)
      doAssert st.recordState(l) == rsConfirmed, $st.recordState(l)
      doAssert st.editsOf(0).has(teKilled, 4), "the link does not share the edits"
      st.edit(teKilled, 8)
      st.openFile(b)
      doAssert st.editsOf(0).has(teKilled, 8), "the file does not share its link's edit"
      st.openFile(c)
      doAssert st.recordState(c) == rsConfirmed, $st.recordState(c)
      doAssert st.editsOf(0).has(teKilled, 4) and st.editsOf(0).has(teKilled, 8),
        "the copy does not share the edits"
      st.edit(teKilled, 6)
      st.openFile(b)
      doAssert st.editsOf(0).has(teKilled, 6), "the file does not share its copy's edit"
      doAssert st.written
      let content = st.remembering(b).content
      doAssert content != 0 and st.remembering(l).content == content and
        st.remembering(c).content == content, "the three paths are not one content"
      doAssert countsIn(config).contents == 1, dumpRows(config)
      doAssert editsAt(config, b).lists[teKilled] == @[4, 6, 8], dumpRows(config)
      st.shutdown()
      for path in [l, c]:
        st = start(config)
        st.openFile(path)
        doAssert st.editsOf(0).has(teKilled, 4) and st.editsOf(0).has(teKilled, 6) and
          st.editsOf(0).has(teKilled, 8), "the edits of the three paths did not all come " &
          "back under " & path.extractFilename
        st.shutdown()
      removeFile(l)
      removeFile(c)
    block pruned:
      # what is remembered of the file forgotten from File memory: the file shows none of it,
      # the database holds none of it, the data file still as it was
      var st = start(config)
      st.openFile(b)
      doAssert st.editsOf(0).has(teKilled, 4)
      let key = st.keyOf(b)
      doAssert st.listed.anyIt(it.doc == key), "File memory does not list the file"
      st.apply Command(kind: ckForgetFiles, forget: @[key])
      doAssert st.editsOf(0).isEmpty
      doAssert st.said("Forgot renamed.sgy") == 1, st.lastWarning
      doAssert st.written
      doAssert rowsWithEdits(config).len == 0 and countsIn(config).contents == 0,
        dumpRows(config)
      st.shutdown()
      st = start(config)
      st.openFile(b)
      doAssert st.recordState(b) == rsNew and st.editsOf(0).isEmpty, "the forgotten came back"
      st.shutdown()
    block forgottenThenKilledAgain:
      # what is remembered forgotten (File memory), then the same trace killed again: the new
      # kill is kept and shown
      let config = fx.dir / "config-forget"
      var st = start(config)
      st.openFile(b)
      st.edit(teKilled, 3)
      doAssert st.written
      st.apply Command(kind: ckForgetFiles, forget: @[st.keyOf(b)])
      doAssert st.written
      st.edit(teKilled, 3)
      doAssert st.written
      doAssert st.editsOf(0).has(teKilled, 3), "the kill made after the forgetting is gone"
      doAssert editsAt(config, b).lists[teKilled] == @[3],
        "the kill made after the forgetting is not remembered: " & dumpRows(config)
      st.shutdown()
    doAssert (readFile(b), getLastModificationTime(b)) == kept, "the data file changed"
  echo "tmemory: ok"

when isMainModule:
  main()
