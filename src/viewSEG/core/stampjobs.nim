## Replaces the first 38 text cards of one closed SEG-Y on a background worker.

from std/os import extractFilename
from std/strscans import scanf
from std/strutils import find, toUpperAscii, strip
from std/times import getTime, toUnix
import parseSEG
import ./[filesystem, jobs, outputtext]
from ./cutfile import firstLine
from ./edits import FileEdits
from ./outputnames import npSensorSerial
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

proc replacement(file: SeismicFile; t: OutputText; vendors: VendorRegistry): seq[string] =
  let header = file.index.segy.text
  var bound = t
  bound.encoding = header.encoding
  if bound.lines.len > MaxTextLines:
    raise newException(ValueError, "A template can hold at most 38 lines.")
  let wanted = if bound.usesParts({npSensorSerial}): {npSensorSerial} else: {}
  let values = textValuesOf(file, file.path, SignatureFacts(), FileEdits(), false,
    getTime().toUnix * 1_000_000, wanted = wanted, vendors = vendors,
    vendorFields = bound.vendorFieldsOf)
  let problem = bound.renderProblem(values)
  if problem.len > 0:
    var line, column: int
    let ofCharacter = problem.scanf("Line $i column $i ", line, column)
    raise newException(ValueError,
      (if ofCharacter: ($header.encoding).toUpperAscii & " header: " else: "") & problem)
  result = bound.cardsOf(values)
  result.setLen(MaxTextLines)
  var updated = header
  for i, line in result:
    updated.setCard(i + 1, line)
  if updated.data == header.data:
    raise newException(ValueError, "This file already holds this header.")
  for n in MaxTextLines + 1 .. 40:
    let card = header.card(n)
    # The editor takes all 40 cards and refuses these characters in any of them.
    if card.find({'\0' .. '\31'}) >= 0:
      raise newException(ValueError, "Card " & $n & " of this file holds a control character, " &
        "and a stamp keeps that card as it is.")
    result.add card
  for fault in checkTextHeader(result, SegyRevision(), header.encoding):
    if fault.kind == thfReadBack:
      raise newException(ValueError, fault.message)

proc present(path: string): bool =
  ## Whether anything is at `path`: a file, a folder, or a link that leads nowhere.
  try:
    discard fs.getFileInfo(path, followSymlink = false)
    result = true
  except OSError:
    result = false

proc replaceCards(file: sink SeismicFile; cards: seq[string]; journalPath: string;
    wrote: var bool) =
  ## Writes `cards` through an editor that is gone, its journal closed, when this returns
  ## or raises. `wrote` says whether a write to the file was tried, whatever came of it.
  var editor = openEditor(file, journalPath)
  try:
    if not editor.replaceTextHeader(cards):
      raise newException(IOError, editor.log[0].msg)
    if editor.edits == 0: # another program put the same header there since it was read
      raise newException(ValueError, "This file already holds this header.")
  finally:
    wrote = editor.edits > 0
    editor.close()

proc stamp(ctx: JobContext; path: string; t: OutputText; journalPath: string;
    openInProject: bool; wrote: var bool) =
  if openInProject:
    raise newException(ValueError, "Please close it first because it is open in this project.")
  if journalPath.len == 0:
    raise newException(ValueError, "The undo journal needs a path.")
  for name in [path, journalPath]:
    fs.refuseDbFile(name)
  if present(journalPath):
    raise newException(ValueError, "The undo journal already exists.")
  let word = t.writingToken
  if word.len > 0:
    raise newException(ValueError, "{" & word & "} tells how the file was written, which a " &
      "stamp cannot know: take it out of the template.")
  fs.mappedRead(path)
  let vendors = currentVendors()
  let file = openSeismic(path, keys = true, opts = OpenOptions(vendors: vendors),
    progress = proc (done, total: int64): bool = ctx.progress(done, total))
  if file.kind != skSegy:
    raise newException(ValueError, "This is not a SEG-Y file.")
  let cards = replacement(file, t, vendors)
  # Reopening for write keeps the index. The editor reads the old bytes again
  # to journal just the span that changes.
  fs.mappedRead(path, headers = true)
  if not ctx.commit():
    raise newException(JobCancelledError, "cancelled")
  # The editor adds to a journal it finds. Creating it here refuses one made since the
  # first look, also by another stamp, and makes it this job's to remove.
  var created = false
  try:
    created = fs.createExclusive(journalPath)
  except OSError as e:
    raise newException(IOError, "the undo journal " & journalPath & " cannot be created: " & e.msg)
  if not created:
    raise newException(ValueError, "The undo journal already exists.")
  try:
    replaceCards(file, cards, journalPath, wrote)
  finally:
    if not wrote: discard fs.tryRemoveFile(journalPath)

proc stampWork*(path: string; t: OutputText; journalPath: string;
    openInProject: bool): JobWork {.jobMaker.} =
  ## Submit with `stampSpec(path)` after confirmation. Nothing may exist at
  ## `journalPath` yet, so each file needs its own. A template may hold only the
  ## tokens the file's own binary and trace headers answer. A refusal fails the job
  ## with one sentence in `JobInfo.error` and leaves the file as it was and no
  ## journal. An error once the write was tried keeps the journal and says so.
  ## parseSEG's `rollbackJournal` undoes the edit.
  result = proc (ctx: JobContext) {.gcsafe.} =
    var wrote = false
    try:
      # The worker owns the index, editor and journal for their whole lifetime.
      {.cast(gcsafe).}:
        stamp(ctx, path, t, journalPath, openInProject, wrote)
    except JobCancelledError, SegCancelledError:
      raise newException(JobCancelledError, "cancelled")
    except ValueError as e:
      raise newException(ValueError, path & ": " & e.msg.strip(chars = {'.'}) & ".")
    except CatchableError as e:
      let why = " (" & firstLine(e.msg) & ")."
      raise newException(IOError,
        if wrote: path & "'s text header may be partly changed; the undo journal " & journalPath &
          " undoes it" & why
        else: path & " could not be opened for writing or stamped" & why)
