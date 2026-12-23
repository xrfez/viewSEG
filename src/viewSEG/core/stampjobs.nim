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
from ./sigtypes import SignatureFacts
from ./vendormaps import currentVendors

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
    var file = openSeismic(path, keys = true, opts = OpenOptions(vendors: vendors),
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
  result = StampRecord(size: size, offset: offset, encoding: header.encoding,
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
  let r = ctx.prepare(f, path, opened.size, t)
  fs.mappedRead(path, headers = true)
  f.checkSource(path, opened, r)
  if not ctx.commit():
    raise newException(JobCancelledError, "cancelled")
  r.save(path, recordPath)
  # A slow sync leaves time for a replacement or edit after the first check.
  f.checkSource(path, opened, r)
  f.writeHeader(path, r.offset, r.updated, attempted)

proc undo(ctx: JobContext; f: File; path, recordPath: string; attempted: var bool) =
  let r = loadRecord(path, recordPath)
  let opened = fs.getFileInfo(f, path)
  let conflict = "A newer stamp or another program changed the header."
  if opened.size != r.size:
    raise newException(ValueError, conflict)
  let header = readHeader(f, path, r.offset)
  for i, c in header:
    if c != r.original[i] and c != r.updated[i]:
      raise newException(ValueError, conflict)
  if header == r.original:
    ctx.setDetail("nothing to do")
  else:
    if not ctx.commit():
      raise newException(JobCancelledError, "cancelled")
    f.writeHeader(path, r.offset, r.original, attempted)

proc change(ctx: JobContext; path, recordPath: string; openInProject: bool; t: OutputText;
    restoring: static[bool]) =
  var attempted = false
  try:
    if openInProject:
      raise newException(ValueError, "Please close it first because it is open in this project.")
    if recordPath.len == 0:
      raise newException(ValueError, "The undo record needs a path.")
    fs.refuseDbFile(recordPath)
    let f = fs.openForUpdate(path)
    try:
      when restoring:
        undo(ctx, f, path, recordPath, attempted)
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
  ## Submit with `stampSpec(path)` after confirmation. Supply a new undo record path
  ## for each file. Only tokens the file's own headers answer can be filled.
  ## A failed write names the synced record to use with `undoWork`.
  result = proc (ctx: JobContext) {.gcsafe.} =
    {.cast(gcsafe).}:
      change(ctx, path, recordPath, openInProject, t, false)

proc undoSpec*(path: string): JobSpec =
  ## Reserves the same closed file exclusively for a confirmed undo.
  result = stampSpec(path)
  result.title = "Undo stamp " & extractFilename(path)

proc undoWork*(path, recordPath: string; openInProject: bool): JobWork {.jobMaker.} =
  ## Submit with `undoSpec(path)`. Restores a complete or partial stamp when every
  ## header byte still matches one of the saved images and the size is unchanged.
  ## An already original header succeeds with "nothing to do" in the progress phase.
  result = proc (ctx: JobContext) {.gcsafe.} =
    change(ctx, path, recordPath, openInProject, OutputText(), true)
