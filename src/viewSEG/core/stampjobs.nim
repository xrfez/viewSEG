## Replaces the first 38 text cards of one closed SEG-Y on a background worker.

from std/os import extractFilename
from std/strscans import scanf
from std/strutils import find, toUpperAscii, strip
from std/times import getTime, toUnix, `==`
import parseSEG
from parseSEG/io/memsource import openMemorySource
import ./[filesystem, jobs, outputtext, stampundo]
from ./cutfile import firstLine
from ./edits import FileEdits
from ./outputnames import NamePartKind, npSensorSerial
from ./outputnamevalues import textValuesOf
from ./seismicopen import openSeismicFile
from ./sigtypes import SignatureFacts
from ./vendormaps import currentVendors

const MixedHeader* = "holds part of this stamp's header and part of the one before it " &
  "(an interrupted write or a newer stamp)"
  ## In `JobInfo.error` when `undoWork` left such a header alone because `mixed` was false.

proc stampSpec*(path: string): JobSpec =
  ## Reserves the whole file for the user-ordered write by `stampWork`.
  JobSpec(title: "Stamp " & extractFilename(path), lane: jlBackground, exclusive: @[path],
    userWrite: true)

func tellsOfWriting(kind: TextTokenKind): bool =
  ## Whether a token of `kind` names the source, the edits or the moment of
  ## writing: values the file's own binary and trace headers do not hold.
  case kind
  of ttStem, ttFile, ttDate, ttClock, ttEdits, ttReference, ttVersion: true
  of ttPart, ttVendor: false

func writingToken(t: OutputText): string =
  ## The first token of `t` that tells how a file was written, without its
  ## braces; "" when there is none. {source} counts, though Output has no such
  ## token. A line that is not well formed is left to `renderProblem`.
  result = ""
  for line in t.lines:
    var i = line.find('{')
    while i >= 0:
      if i + 1 < line.len and line[i + 1] == '{':
        i = line.find('{', i + 2)
      else:
        let close = line.find('}', i + 1)
        if close < 0:
          i = -1
        else:
          let word = line.substr(i + 1, close - 1)
          if word == "source": return word
          for info in TextTokens:
            if info.word == word and info.kind.tellsOfWriting: return word
          i = line.find('{', close + 1)

func raw(header: SegyTextHeader): string =
  result = newString(TextHeaderSize)
  copyMem(addr result[0], addr header.data[0], TextHeaderSize)

proc replacement(header: SegyTextHeader; t: OutputText; values: TextValues): string =
  var bound = t
  bound.encoding = header.encoding
  if bound.lines.len > MaxTextLines:
    raise newException(ValueError, "A template can hold at most 38 lines.")
  let problem = bound.renderProblem(values)
  if problem.len > 0:
    var line, column: int
    let ofCharacter = problem.scanf("Line $i column $i ", line, column)
    raise newException(ValueError,
      (if ofCharacter: ($header.encoding).toUpperAscii & " header: " else: "") & problem)
  var cards = bound.cardsOf(values)
  cards.setLen(MaxTextLines)
  var updated = header
  for i, line in cards:
    updated.setCard(i + 1, line)
  if updated.data == header.data:
    raise newException(ValueError, "This file already holds this header.")
  for fault in checkTextHeader(cards, SegyRevision(), header.encoding):
    if fault.kind == thfReadBack:
      raise newException(ValueError, fault.message)
  result = updated.raw

proc prepare(ctx: JobContext; f: File; path: string; size: int64; t: OutputText): StampRecord =
  var header: SegyTextHeader
  var offset: int
  var values = TextValues()
  if t.usesParts({low(NamePartKind)..high(NamePartKind)}):
    fs.mappedRead(path)
    let vendors = currentVendors()
    var file = openSeismicFile(path, keys = true, opts = OpenOptions(vendors: vendors),
      progress = proc (done, total: int64): bool = ctx.progress(done, total))
    try:
      if file.kind != skSegy:
        raise newException(ValueError, "This is not a SEG-Y file.")
      header = file.index.segy.text
      offset = file.index.segy.tapeLabel.len
      let wanted = if t.usesParts({npSensorSerial}): {npSensorSerial} else: {}
      values = textValuesOf(file, path, SignatureFacts(), FileEdits(), false,
        getTime().toUnix * 1_000_000, wanted = wanted, vendors = vendors,
        vendorFields = t.vendorFieldsOf)
    finally:
      file.close()
  else:
    # Even an index without keys walks variable-length traces. Give the streaming
    # reader just enough bytes to distinguish a label from an unlabelled header.
    var head = newSeq[byte](TapeLabelSize + TextHeaderSize + BinaryHeaderSize)
    head.setLen(fs.readBuffer(f, path, addr head[0], head.len))
    if detectKind(head) != skSegy:
      raise newException(ValueError, "This is not a SEG-Y file.")
    let reader = openSegy(openMemorySource(head, path), headersOnly = true)
    header = reader.file.text
    offset = reader.file.tapeLabel.len
  result = StampRecord(path: path, size: size, offset: offset, encoding: header.encoding,
    original: header.raw, updated: replacement(header, t, values))

proc readHeader(f: File; path: string; offset: int64): string =
  fs.seek(f, offset)
  result = newString(TextHeaderSize)
  if fs.readBuffer(f, path, addr result[0], result.len) != result.len:
    raise newException(IOError, "cannot read the whole text header")

proc checkSource(f: File; path: string; opened: FileInfo; r: StampRecord) =
  let now = fs.getFileInfo(path)
  if now.id != opened.id or now.size != opened.size or now.lastWriteTime != opened.lastWriteTime or
      readHeader(f, path, r.offset) != r.original:
    raise newException(ValueError, "The file changed while the stamp was being prepared.")

proc writeHeader(f: File; path: string; offset: int64; bytes: string; attempted: var bool) =
  fs.seek(f, offset)
  attempted = true
  fs.writeAll(f, path, bytes)
  fs.syncChecked(f, path)

proc stamp(ctx: JobContext; f: File; path, recordPath: string; t: OutputText;
    attempted: var bool) =
  let word = t.writingToken
  if word.len > 0:
    raise newException(ValueError, "{" & word & "} tells how the file was written, which a " &
      "stamp cannot know: take it out of the template.")
  let opened = fs.getFileInfo(f, path)
  var r = ctx.prepare(f, path, opened.size, t)
  fs.mappedRead(path, headers = true)
  f.checkSource(path, opened, r)
  # Taken between the two checks, so that a change made meanwhile is seen by the second.
  r.mark = f.fileMark(path, r.size, r.offset)
  if not ctx.commit():
    raise newException(JobCancelledError, "cancelled")
  r.save(recordPath)
  try:
    # A slow sync leaves time for a replacement or edit after the first check.
    f.checkSource(path, opened, r)
    f.writeHeader(path, r.offset, r.updated, attempted)
  finally:
    # A record of a stamp that wrote nothing would list a file never stamped.
    if not attempted:
      discard fs.tryRemoveFile(recordPath)

proc undo(ctx: JobContext; f: File; path, recordPath: string; r: StampRecord; mixed: bool;
    attempted: var bool) =
  let opened = fs.getFileInfo(f, path)
  if opened.size != r.size or f.fileMark(path, r.size, r.offset) != r.mark:
    raise newException(ValueError, "This is not the file of undo record " & recordPath &
      ", or another program changed it outside the text header.")
  let header = readHeader(f, path, r.offset)
  if header == r.original:
    ctx.setDetail("nothing to do")
  else:
    if header != r.updated:
      for i, c in header:
        if c != r.original[i] and c != r.updated[i]:
          raise newException(ValueError, "A newer stamp or another program changed the header " &
            "since undo record " & recordPath & " was saved.")
      # A torn write and a newer stamp can leave the same bytes. Only the user can tell.
      if not mixed:
        raise newException(ValueError, "Undo record " & recordPath &
          " was not used because the file " & MixedHeader & ".")
    if not ctx.commit():
      raise newException(JobCancelledError, "cancelled")
    f.writeHeader(path, r.offset, r.original, attempted)

proc change(ctx: JobContext; path, recordPath: string; openInProject: bool; t: OutputText;
    saved: StampRecord; mixed: bool; restoring: static[bool]) =
  var attempted = false
  try:
    if openInProject:
      raise newException(ValueError, "Please close it first because it is open in this project.")
    if recordPath.len == 0:
      raise newException(ValueError, "The undo record needs a path.")
    fs.refuseDbFile(recordPath)
    let f =
      try: fs.openForUpdate(path)
      except IOError:
        when restoring:
          if not fs.fileExists(path):
            raise newException(ValueError,
              "No file was found here for undo record " & recordPath & ".")
        raise
    try:
      when restoring:
        undo(ctx, f, path, recordPath, saved, mixed, attempted)
      else:
        stamp(ctx, f, path, recordPath, t, attempted)
    finally:
      fs.closeChecked(f, path)
  except JobCancelledError, SegCancelledError:
    raise newException(JobCancelledError, "cancelled")
  except ValueError as e:
    raise newException(ValueError, path & ": " & firstLine(e.msg).strip(chars = {'.'}) & ".")
  except CatchableError as e:
    let why = " (" & firstLine(e.msg) & ")."
    raise newException(IOError,
      if attempted: path & "'s text header may be partly changed, and undo record " & recordPath &
        " restores it" & why
      else: path & " was left unchanged" & why)

proc stampWork*(path: string; t: OutputText; recordPath: string;
    openInProject: bool): JobWork {.jobMaker.} =
  ## Submit with `stampSpec(path)` after confirmation. `path` must be absolute, since the
  ## undo record keeps it as the place to look first. Supply a new undo record path for
  ## each file. Only tokens the file's own headers answer can be filled.
  ## A stamp that fails before writing removes the record it made. A failed write keeps
  ## the synced record and names it for `undoWork`.
  result = proc (ctx: JobContext) {.gcsafe.} =
    {.cast(gcsafe).}:
      change(ctx, path, recordPath, openInProject, t, StampRecord(), false, false)

proc undoSpec*(path: string): JobSpec =
  ## Reserves the closed file that `undoWork` will write exclusively for a confirmed undo:
  ## its `at`, or else the path its record holds (`loadRecord`).
  result = stampSpec(path)
  result.title = "Undo stamp " & extractFilename(path)

proc undoWork*(recordPath: string; openInProject: bool; at = "";
    mixed = false): JobWork {.jobMaker.} =
  ## Submit with `undoSpec`. Restores the text header of the record's file, looked for at
  ## `at` when given and otherwise where it was stamped. A file is the record's when its
  ## size and `fileMark` are the recorded ones, so a moved or copied file can be restored.
  ## Restores the header the stamp wrote, and reports "nothing to do" in the progress
  ## phase when the original is in place. When each byte is the original's or the stamp's
  ## at its position, the job fails with `MixedHeader` in its error unless `mixed` is true:
  ## pass that only after the user confirmed it for this file, since the header may be a
  ## newer stamp's. Any other header is refused. The record itself is never changed.
  result = proc (ctx: JobContext) {.gcsafe.} =
    if recordPath.len == 0:
      raise newException(ValueError, "The undo record needs a path.")
    let saved =
      try: loadRecord(recordPath)
      except ValueError as e: raise newException(ValueError, e.msg & ".")
      except CatchableError as e: raise newException(IOError, firstLine(e.msg) & ".")
    change(ctx, if at.len > 0: at else: saved.path, recordPath, openInProject, OutputText(),
      saved, mixed, true)
