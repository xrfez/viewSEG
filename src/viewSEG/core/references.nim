## A reference archive: named traces kept so a plot that needs a pilot can
## use one the file does not hold, or another than the file's.
##
## One archive is a folder of one-trace SEG-Y files (IEEE float, the sample
## interval in the trace header, the name in the textual header) and an
## index document, `index.nif`, in the format of the program's other
## documents. The folder is the project's `references` when a project is
## open, and the program's own (beside the file memory) otherwise. This
## module holds the document and the files. It reads and writes them, so
## a caller on the UI thread does not call the procs that do: a job does
## (`core/referencejobs`). What a dialog shows of an open file's index
## (`indexedSpan`) is already in memory.

import std/[math, os, strutils, times]
import parseSEG
import processSEG/vibroseis/taper
import processSEG/core/types
import cutfile, filesystem, reffilter, threads
import references/[indexdoc, preview, refmodel, refwords, waveforms]
export reffilter
export refmodel.ReferencesFolder, refmodel.ReferenceIndexName, refmodel.ReferenceVersion,
  refmodel.MaxReferenceName, refmodel.PerUserLockName
export refmodel.ReferenceLaw, refmodel.ReferenceOrigin, refmodel.ReferenceEntry,
  refmodel.ReferenceIndex, refmodel.StoredReference, refmodel.GeneratedReference,
  refmodel.PilotRule, refmodel.RefAct, refmodel.IndexRepair, refmodel.BrokenIndexError,
  refmodel.RefView, refmodel.PilotPreview, refmodel.ReferenceNews, refmodel.findId,
  refmodel.findName
export refwords.lawTitle, refwords.plainFieldFormat, refwords.plainFieldText,
  refwords.msWords, refwords.traceLengthMs, refwords.lengthWords, refwords.lengthTip,
  refwords.rangeWords, refwords.ProjectRefWords, refwords.intervalRefusal,
  refwords.NoFilePilot, refwords.NoReferenceChosen, refwords.NoneChoiceLabel,
  refwords.NoneChoiceTip, refwords.referenceGone, refwords.lengthRule,
  refwords.defaultGenerateName, refwords.pilotWords, refwords.defaultPilotName,
  refwords.pilotProblem, refwords.pilotRuleOf, refwords.isPilot, refwords.recordSentence,
  refwords.pickPilotTrace, refwords.generatedTopHz, refwords.frequencyText,
  refwords.sourceText, refwords.lengthText, refwords.lengthSaid, refwords.intervalText
export waveforms.generateSettingsKey, waveforms.sweepTooLong, waveforms.previewGenerate,
  waveforms.timeStart, waveforms.storedSpan, waveforms.indexedSpan, waveforms.cutRange,
  waveforms.clampedTo, waveforms.cutSamples, waveforms.pilotStartIndex, waveforms.placedPilot,
  waveforms.sweepStoreToMs, waveforms.turnedOver, waveforms.cutPilot,
  waveforms.taperShapeTitle, waveforms.taperParamLabel, waveforms.taperDefaultParam,
  waveforms.generateProblem, waveforms.generateSamples
export preview.amplitudeOf, preview.columnEnvelope, preview.SignalBand, preview.signalBand,
  preview.spectrumAxis, preview.spectrumFitKey, preview.previewSpectrum,
  preview.buildGeneratePreview

export taper


func referencesFolder*(home: string): string {.inline.} =
  ## The archive folder of a config folder or a project folder.
  home / ReferencesFolder

func indexPath*(folder: string): string {.inline.} =
  ## The index document of an archive folder.
  folder / ReferenceIndexName

func segyPath*(folder, file: string): string {.inline.} =
  folder / file

func windowsDeviceName(file: string): bool =
  ## Whether `file` (with or without an extension) is a name Windows keeps for
  ## a device: `CON`, `NUL`, `COM1`, `LPT3` ...; opening one reaches the
  ## device, not a file.
  let stem = file.split('.', 1)[0].strip(leading = false).toUpperAscii
  stem in ["CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$"] or
    (stem.len == 4 and stem[0 .. 2] in ["COM", "LPT"] and stem[3] in {'1' .. '9'})

func singleFileName*(file: string): bool =
  ## A single file name inside the archive folder: no separator, no "..",
  ## not absolute. A name such as `../outside.sgy` is not one. A colon is
  ## refused as well (on Windows `C:x` is a path on a drive's current folder
  ## and `a:b` a stream of a file), and so is a device name or a trailing dot
  ## or space (Windows drops them): the program writes `<id>.sgy` only.
  if file.len == 0 or file == "." or file == "..": return false
  if isAbsolute(file): return false
  for c in file:
    if c in {'/', '\\', ':', '\0'}: return false
  if file[^1] in {'.', ' '} or file.windowsDeviceName: return false
  ".." notin file

func archiveLockPath*(folder: string): string =
  ## The lock the other per-user documents of this archive's home use.
  folder.parentDir / PerUserLockName

proc nameProblem*(index: ReferenceIndex; name: string): string =
  ## Why `name` cannot be a new reference's; "" when it can.
  let n = name.strip
  if n.len == 0: "a reference needs a name"
  elif n.len > MaxReferenceName: "a reference's name is at most " & $MaxReferenceName &
    " bytes"
  elif index.findName(n) >= 0: "a reference named \"" & n & "\" is already in the archive"
  else: ""

# ----------------------------------------------------------------- document --

proc nowText(): string =
  now().utc.format("yyyy-MM-dd'T'HH:mm:ss'Z'")

proc newId(index: ReferenceIndex; folder = ""): string =
  ## A new entry id. With `folder`, an id whose SEG-Y file is already there is passed
  ## over too (a new index beside the files of the one it replaced).
  let base = "r" & $getTime().toUnix
  var n = index.entries.len + 1
  result = base & "-" & $n
  while index.findId(result) >= 0 or
      (folder.len > 0 and fs.fileExists(folder / result & ".sgy")):
    inc n
    result = base & "-" & $n

proc markMissing(folder: string; index: var ReferenceIndex) =
  for e in index.entries.mitems:
    if e.isPilot:
      e.missing = false # a rule: it has no file
    elif not singleFileName(e.file):
      e.blocked = true
      e.missing = true
      index.problems.add "an entry's file \"" & e.file &
        "\" is not a file name in the archive: it was left"
    else:
      e.missing = not fs.fileExists(folder / e.file)

proc noteOrphans(folder: string; index: var ReferenceIndex) =
  ## SEG-Y files in the folder with no index entry, left where they are.
  if not fs.dirExists(folder): return
  var known: seq[string] = @[]
  for e in index.entries:
    if singleFileName(e.file): known.add e.file
  var n = 0
  try:
    for kind, path in fs.walkDir(folder):
      if kind == pcFile and path.extractFilename.endsWith(".sgy") and
          path.extractFilename notin known:
        inc n
  except OSError:
    return
  if n > 0:
    index.problems.add ($n & (if n == 1: " reference file is" else: " reference files are") &
      " not in the index")

proc indexText(path: string): string =
  ## The text of the index file at `path`. Raises `IOError` naming the file
  ## when it is there but cannot be read (permissions, a failing drive).
  try:
    result = fs.readFile(path)
  except IOError as e:
    raise newException(IOError, path & " cannot be read: " & e.msg)

proc readIndex(folder: string): ReferenceIndex =
  ## `loadIndex`, but an index file that cannot be read raises `IOError`.
  ## A newer version is returned as `readIndexDoc` left it: no missing-file
  ## or orphan note is added.
  let path = indexPath(folder)
  if not fs.fileExists(path): return ReferenceIndex(version: ReferenceVersion)
  result = readIndexDoc(indexText(path), path)
  if result.newer: return
  markMissing(folder, result)
  noteOrphans(folder, result)

proc loadIndex*(folder: string): ReferenceIndex {.gcsafe.} =
  ## The archive in `folder`. A missing folder is an empty archive. A
  ## document that is not one is `damaged` (the file is left as it was) and
  ## its problem is said; an entry that cannot be used is left out and said.
  ## A SEG-Y file that is not there marks its entry `missing`. An index file
  ## that cannot be read is an empty archive whose problem says why. A newer
  ## version is refused whole (`newer`, no entries): its problem says why, and
  ## SEG-Y files beside it are not reported as missing from the index.
  assertWorkerThread()
  try:
    result = readIndex(folder)
  except IOError as e:
    result = ReferenceIndex(problems: @[e.msg])

proc writeAtomic(path, text: string) =
  ## `text` written to `path`: a temporary file beside it, flushed, then
  ## renamed over it. A reader sees the old file or the new one.
  fs.writeTextAtomic(path, text)

proc putAsideBack(folder: string): string =
  ## Moves `index.nif.damaged` back to `index.nif`. "" when the index is back.
  ## Otherwise names what is left and where.
  let path = indexPath(folder)
  let aside = path & ".damaged"
  if not fs.fileExists(aside):
    if fs.fileExists(path): return ""
    return aside & " is not there and " & path & " is missing"
  if fs.fileExists(path):
    return aside & " was left beside " & path
  try:
    fs.moveFile(aside, path)
    ""
  except CatchableError as e:
    aside & " was left (" & path & " was not put back: " & e.msg & ")"

proc writeIndex*(folder: string; index: ReferenceIndex) {.gcsafe.} =
  ## Writes `index` atomically. A damaged file already there (read, but not
  ## an index) is moved aside (`index.nif.damaged`, replacing an older one)
  ## once the new index is written beside it, so a write does not destroy it.
  ## A newer version's file is left alone (`ValueError`), and so is one that
  ## cannot be read (`IOError`): nothing is written. When the write fails, the
  ## folder is as it was, the damaged file and an older `index.nif.damaged`
  ## included; only when the new index cannot be renamed into place after the
  ## damaged file was moved aside is the older one gone (the damaged file is
  ## moved back), and if that move back fails too the `IOError` names what is
  ## left and where.
  assertWorkerThread()
  if index.newer:
    raise newException(ValueError, "the reference index was written by a newer viewSEG: " &
      "it is not changed")
  fs.createDir(folder)
  let path = indexPath(folder)
  var damaged = false
  if fs.fileExists(path):
    let prior = readIndexDoc(indexText(path), path)
    if prior.newer:
      raise newException(ValueError, "the reference index was written by a newer viewSEG: " &
        "it is not changed")
    damaged = prior.damaged
  if not damaged:
    writeAtomic(path, indexDocument(index))
    return
  # the new index is on the disk before the damaged one is moved: a full disk
  # fails here, with nothing in the folder changed
  let tmp = fs.writeTextTemporary(path, indexDocument(index))
  try:
    fs.moveFile(path, path & ".damaged")
  except CatchableError as e:
    discard fs.tryRemoveFile(tmp)
    raise newException(IOError, path & " could not be set aside as " &
      ReferenceIndexName & ".damaged: " & e.msg)
  try:
    fs.moveFile(tmp, path)
  except CatchableError as e:
    discard fs.tryRemoveFile(tmp)
    var msg = "cannot write " & path & ": " & e.msg
    let back = putAsideBack(folder)
    if back.len > 0: msg.add "; " & back
    raise newException(IOError, msg)

proc writeReferenceFile*(path, name: string; intervalUs: float64; samples: openArray[float32];
    origin: ReferenceOrigin) {.gcsafe.} =
  ## One-trace IEEE-float SEG-Y at `path`: the name in the textual header,
  ## the sample interval in the trace header, a sweep's trace code. The
  ## writer's own close renames its temporary file over `path`.
  assertWorkerThread()
  var lines = @["viewSEG reference: " & name]
  if origin.generated:
    lines.add "generated " & lawTitle(origin.law) & " " & numberText(origin.f1Hz) & "-" &
      numberText(origin.f2Hz) & " Hz, " & numberText(origin.durationMs) & " ms, " &
      numberText(origin.dtMs) & " ms, " & taperShapeTitle(origin.taperShape) &
      " taper, phase " & numberText(origin.phaseDeg) & " deg"
  elif origin.fileName.len > 0:
    lines.add "stored from " & origin.fileName & ", trace " & $origin.trace &
      ", " & numberText(origin.fromMs) & " to " & numberText(origin.toMs) & " ms"
    if intervalUs > 0:
      lines.add "length " & lengthWords(samples.len, intervalUs / 1000)
  var problems: seq[string] = @[]
  fs.refuseDbFile(path)
  {.cast(gcsafe).}:
    var w = openSeismicWriter(path, SegyOutputOptions(text: lines))
    var k = initTraceKeys()
    (k.record, k.channel, k.t0Ms, k.intervalUs) = (1.0, 1.0, 0.0, intervalUs)
    (k.traceCode, k.status) = (6'i16, tsAuxiliary)
    w.writeTrace(k, samples)
    let said = w.close()
    for d in said: problems.add d.msg
  if problems.len > 0:
    raise newException(IOError, problems.join("; "))

proc copyRow[T](samples: T; row: int): seq[float32] =
  result = newSeq[float32](samples.shape[1])
  for i in 0 ..< result.len:
    result[i] = float32(samples[row, i])
    if not (abs(result[i]) < Inf): result[i] = 0

proc readReferenceFile*(path: string): tuple[samples: seq[float32];
    intervalUs: float64] {.gcsafe.} =
  ## The one trace of a reference's SEG-Y, and its sample interval. Raises
  ## `IOError` when the file cannot be read, and `ValueError` when it holds
  ## no trace.
  assertWorkerThread()
  if not fs.fileExists(path):
    raise newException(IOError, "the reference file is missing")
  fs.refuseDbFile(path)
  var rows: seq[float32] = @[]
  var us = 0.0
  {.cast(gcsafe).}:
    var f = openSeismic(path, keys = true)
    if f.len < 1:
      f.close()
      raise newException(ValueError, "the reference file has no trace")
    us = f.sampleIntervalUs(0)
    fs.mappedRead(path)
    rows = copyRow(f.readTraces(0 .. 0), 0)
    f.close()
  clearCycleRoots()
  (rows, us)

proc readRawTrace*(file: ptr SeismicFile; path: string; trace: int): seq[float32] {.gcsafe.} =
  ## Trace `trace` of an open file, decoded, with no filter, gain or
  ## polarity. A sample that is not a number becomes 0, as the plot draws
  ## one. Empty when the trace cannot be decoded. Raises `IOError` in plain
  ## words when parseSEG's guard found the file cut short or a read failed.
  assertWorkerThread()
  if not file[].inMemory: fs.mappedRead(path)
  {.cast(gcsafe).}:
    let why = cutWhy(file[])
    if why.len > 0: raise newException(IOError, why)
    result = copyRow(file[].readTraces(trace .. trace), 0)
  clearCycleRoots()

proc addEntry(index: var ReferenceIndex; name: string; intervalUs: float64;
    samples: openArray[float32]; origin: ReferenceOrigin; folder = ""): ReferenceEntry =
  ## An entry for samples about to be written. Raises `ValueError` for a
  ## name already used or empty. Does not write. With `folder`, its id names
  ## no file already there.
  let problem = index.nameProblem(name)
  if problem.len > 0: raise newException(ValueError, problem)
  let id = newId(index, folder)
  result = ReferenceEntry(id: id, name: name.strip, intervalUs: intervalUs,
    samples: samples.len, origin: origin, date: nowText(), file: id & ".sgy")

proc holdArchive(folder: string): FileLock {.gcsafe.} =
  ## The lock the other per-user documents use, so two writers of this
  ## archive do not drop each other's entry. The index is read again under it.
  let path = archiveLockPath(folder)
  try:
    fs.createDir(path.parentDir)
  except IOError, OSError:
    discard
  fs.lockFile(path, initDuration(seconds = 2))

proc readForChange(folder: string): ReferenceIndex {.gcsafe.} =
  ## The index, read again while the archive lock is held. An index file
  ## that is there but cannot be read raises `IOError` ("... index.nif cannot
  ## be read: <why>"), before anything in the folder is changed.
  readIndex(folder)

proc readForStore(folder: string; repair: IndexRepair; fresh: var bool): ReferenceIndex =
  ## `readForChange` for a store asked with `repair`. An index file that cannot
  ## be read or is damaged raises `BrokenIndexError` with `irAsk`; with
  ## `irOverwrite` it gives a new, empty index and sets `fresh`.
  fresh = false
  var broken = ""
  try:
    result = readForChange(folder)
    if result.damaged and repair != irNone: broken = result.problems[0]
  except IOError as e:
    if repair == irNone: raise
    broken = e.msg
  if broken.len > 0:
    if repair == irAsk: raise newException(BrokenIndexError, broken)
    fresh = true
    result = ReferenceIndex(version: ReferenceVersion)

proc undoStore(folder, written: string; fresh: bool): string =
  ## After the index of a store could not be written: remove the new SEG-Y and,
  ## for a `fresh` index, put the old index back. "" when that is done: the
  ## folder is as it was, except that an older `index.nif.damaged`, replaced
  ## by a fresh index's move aside, is not brought back. Otherwise what is
  ## left and where.
  result = ""
  let sgy = folder / written
  if not fs.tryRemoveFile(sgy):
    result = sgy & " was left"
  if fresh:
    let back = putAsideBack(folder)
    if back.len > 0:
      if result.len > 0: result.add "; "
      result.add back

proc setAside(folder, written: string) =
  ## Moves the index file aside as `index.nif.damaged` (over an older one).
  ## When that fails, the reference file `written` is removed again and
  ## `IOError` says why: the folder is as it was. When that removal fails
  ## too, the message names the SEG-Y left behind and where.
  let path = indexPath(folder)
  try:
    fs.moveFile(path, path & ".damaged")
  except CatchableError as e:
    var msg = path & " could not be set aside as " &
      ReferenceIndexName & ".damaged: " & e.msg
    let sgy = folder / written
    if not fs.tryRemoveFile(sgy):
      msg.add "; " & sgy & " was left"
    raise newException(IOError, msg)

proc storeSamples*(folder, name: string; intervalUs: float64; samples: openArray[float32];
    origin: ReferenceOrigin; repair = irNone): string {.gcsafe.} =
  ## Writes a reference and returns its id. A name already used raises
  ## `ValueError` and writes nothing. The SEG-Y is written first, then the
  ## index, so a failure leaves no index entry for a file that is not there.
  ## The index is read again under the per-user lock, so another writer of
  ## this archive is not dropped. An index file that cannot be read, or is
  ## damaged, is handled as `repair` says (`IndexRepair`): refused, writing
  ## nothing, or, with `irOverwrite`, moved aside and replaced by a new index
  ## holding this reference alone (the files of the old one are left). When
  ## the new index cannot be written, the new SEG-Y is removed and the index
  ## is left as it was (`writeIndex`); after `irOverwrite`'s move aside the
  ## old index is put back (an older `index.nif.damaged`, replaced by that
  ## move aside, is not brought back). If any of those fails too, the
  ## `IOError` names what is left and where.
  assertWorkerThread()
  var lock = holdArchive(folder)
  defer: fs.unlock(lock)
  var fresh = false
  var index = readForStore(folder, repair, fresh)
  if index.newer:
    raise newException(ValueError, index.problems.join("; "))
  # A damaged index is moved aside by the save; what could be read is kept.
  index.damaged = false
  let e = addEntry(index, name, intervalUs, samples, origin, if fresh: folder else: "")
  fs.createDir(folder)
  writeReferenceFile(folder / e.file, e.name, intervalUs, samples, origin)
  index.entries.add e
  if fresh: setAside(folder, e.file)
  try:
    writeIndex(folder, index)
  except CatchableError as err:
    let left = undoStore(folder, e.file, fresh)
    if left.len > 0:
      raise newException(IOError, err.msg & "; " & left)
    raise
  e.id

proc storePilotRule*(folder: string; r: PilotRule): string {.gcsafe.} =
  ## Stores the rule `r` names (no samples, no file) and returns its id. A
  ## name already used, or a rule that names no pilot, raises `ValueError`
  ## and writes nothing; an index file that cannot be read raises `IOError`
  ## and writes nothing. A damaged one is moved aside by the index write, and
  ## left as it was when that write fails (`writeIndex`).
  assertWorkerThread()
  let bad = pilotProblem(r)
  if bad.len > 0: raise newException(ValueError, bad)
  var lock = holdArchive(folder)
  defer: fs.unlock(lock)
  var index = readForChange(folder)
  if index.newer:
    raise newException(ValueError, index.problems.join("; "))
  index.damaged = false
  let name = if not r.name.isEmptyOrWhitespace: r.name.strip else: defaultPilotName(r)
  let problem = index.nameProblem(name)
  if problem.len > 0: raise newException(ValueError, problem)
  let id = newId(index)
  index.entries.add ReferenceEntry(id: id, name: name, date: nowText(),
    origin: ReferenceOrigin(generated: false, pilot: true, pilotAux: r.aux, trace: r.trace,
    fromMs: r.startMs, spanMs: r.spanMs, pilotPhaseDeg: r.phaseDeg, record: NaN,
    toMs: -1)) # a rule has no interval: no last sample
  fs.createDir(folder)
  writeIndex(folder, index)
  id

proc refuseBlocked(e: ReferenceEntry; what: string) =
  if e.blocked:
    raise newException(ValueError, "the reference \"" & e.name &
      "\" names a file outside the archive: it was not " & what)

proc renameIn*(folder, id, name: string) {.gcsafe.} =
  ## Renames the reference `id`. A name already used, or no such reference,
  ## raises `ValueError`. The SEG-Y is written again so its textual header
  ## carries the new name. An entry whose file is not a name in the folder
  ## is left alone. An index file that cannot be read raises `IOError` and
  ## changes nothing.
  assertWorkerThread()
  var lock = holdArchive(folder)
  defer: fs.unlock(lock)
  var index = readForChange(folder)
  if index.damaged or index.newer:
    raise newException(ValueError, index.problems.join("; "))
  let i = index.findId(id)
  if i < 0: raise newException(ValueError, "there is no reference \"" & id & "\"")
  refuseBlocked(index.entries[i], "renamed")
  let problem = index.nameProblem(name)
  if problem.len > 0 and index.findName(name.strip) != i:
    raise newException(ValueError, problem)
  if index.entries[i].isPilot:
    index.entries[i].name = name.strip
    writeIndex(folder, index)
    return
  if index.entries[i].missing:
    raise newException(ValueError, "the reference \"" & index.entries[i].name &
      "\" has no file: it cannot be renamed")
  let path = folder / index.entries[i].file
  let (samples, us) = readReferenceFile(path)
  index.entries[i].name = name.strip
  writeReferenceFile(path, name.strip, us, samples, index.entries[i].origin)
  writeIndex(folder, index)

proc deleteIn*(folder, id: string): string {.gcsafe.} =
  ## Removes the reference `id` and its SEG-Y. Returns its name. No such
  ## reference raises `ValueError`. An entry whose file is not a name in
  ## the folder is left alone, file and all. An index file that cannot be
  ## read raises `IOError` and changes nothing.
  assertWorkerThread()
  var lock = holdArchive(folder)
  defer: fs.unlock(lock)
  var index = readForChange(folder)
  if index.damaged or index.newer:
    raise newException(ValueError, index.problems.join("; "))
  let i = index.findId(id)
  if i < 0: raise newException(ValueError, "there is no reference \"" & id & "\"")
  refuseBlocked(index.entries[i], "deleted")
  result = index.entries[i].name
  if singleFileName(index.entries[i].file):
    discard fs.tryRemoveFile(folder / index.entries[i].file)
  index.entries.delete i
  writeIndex(folder, index)

proc copyInto*(fromFolder, toFolder, id: string): string {.gcsafe.} =
  ## Copies reference `id` from one archive into the other (a new id, the
  ## same name and samples). Returns the new id. A name already in the
  ## destination raises `ValueError` and copies nothing, and so does a
  ## destination index file that cannot be read (`IOError`). A newer source
  ## raises `ValueError` with that index's version problem and copies nothing.
  ## A failed write of the destination's index leaves it as it was, with no
  ## new SEG-Y (`storeSamples`).
  assertWorkerThread()
  let src = loadIndex(fromFolder)
  if src.newer:
    raise newException(ValueError, src.problems.join("; "))
  let i = src.findId(id)
  if i < 0:
    raise newException(ValueError, "there is no reference \"" & id & "\" in the main archive")
  if src.entries[i].isPilot:
    return storePilotRule(toFolder, pilotRuleOf(src.entries[i]))
  if src.entries[i].blocked:
    raise newException(ValueError, "the reference \"" & src.entries[i].name &
      "\" names a file outside the archive: it was not copied")
  if src.entries[i].missing:
    raise newException(ValueError, "the reference \"" & src.entries[i].name &
      "\" has no file: it was not copied")
  if not singleFileName(src.entries[i].file):
    raise newException(ValueError, "the reference \"" & src.entries[i].name &
      "\" names a file outside the archive: it was not copied")
  let (samples, us) = readReferenceFile(fromFolder / src.entries[i].file)
  storeSamples(toFolder, src.entries[i].name, us, samples, src.entries[i].origin)
