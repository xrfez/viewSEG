## Lists and reads tape sections on a worker, using parseSEG for tape access and recognition.

import std/[options, os, sets, syncio]
import parseSEG
from parseSEG/segy/reader import TapeLabelSize
import ./[filesystem, jobs, partfile, tapenames]

type
  TapeLayout* = enum
    ## How adjacent selected SEG-D sections become disk files.
    tlAutomatic  ## One per section, except FIXREC data is joined behind its label.
    tlPerSection ## One per section.
    tlJoined     ## Join consecutive SEG-D sections. Every SEG-Y header starts a file.

  TapeReadOptions* = object
    ## Selects sections by inclusive range or by their numbers.
    first*: Positive = 1
    last*: Natural              ## Zero reads to the standard's end.
    sections*: seq[int]         ## Positive section numbers. When supplied, replaces the range.
    layout*: TapeLayout
    availableBytes*: int64 = -1 ## Destination free bytes when known, or negative if unknown.

  TapeSection* = object
    ## A numbered section and what its opening blocks identify.
    number*: int
    content*: SectionContent
    records*, bytes*: int64 ## Tape blocks and their payload bytes, excluding marks.
    largestBlock*: int      ## Payload bytes.
    segyFiles*: int         ## SEG-Y file starts seen in this section.
    issue*: string          ## Read error, if some of the section could not be read.

  TapeFile* = object
    ## A file placed in the destination folder.
    name*: string                    ## File name relative to that folder.
    firstSection*, lastSection*: int ## Inclusive section numbers.
    bytes*: int64
    incomplete*: bool

  TapeEnd* = enum
    ## Where the operation stopped.
    teSelection, teBlank, teEmpty, teCancelled, teFailed

  TapeResult* = object
    ## Sections read, files placed and the reason the operation stopped.
    sections*: seq[TapeSection]
    files*: seq[TapeFile]
    endedBy*: TapeEnd
    sentence*: string
    contentsName*: string ## Name of the CSV in the destination, when it was placed.

  TapeOpener* = proc (path: string): TapeDevice {.nimcall, gcsafe.}
    ## Opens a read-only device the job owns and closes.

  TapeProgress* = proc (section: int; done, total: int64): bool {.closure, gcsafe.}
    ## Called before each tape block. False stops the read.
    ## Done is payload bytes read, total is image size in bytes or -1 when unknown.

  TapePart = object
    file: File
    path: string
    placed: TapeFile

  TapeRead = object
    device: TapeDevice
    folder: string
    madeFolder: bool
    progress: TapeProgress
    done, total: int64
    buffer: seq[byte]
    part: TapePart
    opts: TapeReadOptions
    fixedLabel: seq[byte]
    fixed: bool
    row: TapeSection
    reading: TapeResult

proc close(part: var TapePart) =
  if part.file != nil:
    let file = part.file
    part.file = nil
    fs.closeChecked(file, part.path)

proc abandon(part: var TapePart; notes: var string) =
  if part.path.len > 0:
    try:
      part.close()
    except IOError as e:
      notes.add " " & e.msg & "."
    if not dropOurs(part.path):
      notes.add " The part file " & part.path & " could not be removed."
    part = TapePart()

proc start(read: var TapeRead; name: string) =
  if not read.madeFolder:
    if not fs.makeOwnerFolder(read.folder):
      raise newException(IOError, "The destination " & read.folder & " already exists")
    read.madeFolder = true
  let dest = read.folder / name
  read.part.placed = TapeFile(name: name, firstSection: read.row.number,
    lastSection: read.row.number)
  read.part.path = claimPart(dest)
  if read.part.path.len == 0 or not fs.open(read.part.file, read.part.path, fmWrite):
    raise newException(IOError, "Could not open a part file for " & dest)

proc finish(read: var TapeRead; incomplete = false): TapeFile =
  read.part.close()
  let base = if incomplete: incompleteName(read.part.placed.name) else: read.part.placed.name
  var ordinal = 1
  while true:
    let name = numberedName(base, ordinal)
    if fs.moveNoReplace(read.part.path, read.folder / name):
      result = read.part.placed
      result.name = name
      result.incomplete = incomplete
      read.part = TapePart()
      break
    inc ordinal

proc finishData(read: var TapeRead; incomplete = false) =
  if read.part.path.len > 0:
    read.reading.files.add read.finish(incomplete)

proc put(part: var TapePart; data: openArray[byte]) =
  if data.len > 0:
    part.placed.bytes += fs.writeBuffer(part.file, part.path, addr data[0], data.len)

proc checkProgress(read: TapeRead) =
  if read.progress != nil:
    if not read.progress(read.row.number, read.done, read.total):
      raise newException(JobCancelledError, "Tape read stopped")

proc next(read: var TapeRead; size: var int): RecordKind =
  read.checkProgress()
  try:
    result = read.device.readBlock(read.buffer, size)
  except CatchableError as e:
    read.row.issue = "Section " & $read.row.number & ", record " & $(read.row.records + 1) &
      ": " & e.msg
    result = rkEndOfData
  if result == rkData:
    inc read.row.records
    read.row.bytes += size
    read.row.largestBlock = max(read.row.largestBlock, size)
    read.done += size

func joins(read: TapeRead): bool =
  read.opts.layout == tlJoined or (read.opts.layout == tlAutomatic and read.fixed)

proc store(read: var TapeRead; data: openArray[byte]; blockIndex, firstHeader: int64;
    selected: bool) =
  let newSegy = read.row.content.kind == sckSegy and blockIndex > firstHeader and
    startsSegyFile(data)
  if newSegy:
    inc read.row.segyFiles
  if selected and read.folder.len > 0:
    if newSegy:
      read.finishData()
    if read.part.path.len == 0:
      read.start(tapeName(read.row.content, read.row.number, max(1, read.row.segyFiles)))
      if read.row.content.kind == sckSegd and read.joins() and
          read.row.content.labelKind == skUnknown:
        read.part.put(read.fixedLabel)
    read.part.placed.lastSection = read.row.number
    read.part.put(data)

proc readSection(read: var TapeRead; selected: bool): RecordKind =
  var prefix: seq[seq[byte]] = @[]
  var size = 0
  var firstHeader = 0'i64
  while prefix.len < 3:
    result = read.next(size)
    if result != rkData:
      break
    prefix.add read.buffer[0..<size]
    read.row.content = sectionContent(prefix)
    if read.row.content.kind notin {sckUnknown, sckLabel}:
      break
  if prefix.len == 0 and read.row.issue.len == 0:
    read.row.content = sectionContent(prefix)
  if read.row.number == 1:
    let content = read.row.content
    read.fixed = content.labelKind == skSegd and content.structure == "FIXREC"
    if read.fixed:
      let head = prefix[0]
      read.fixedLabel =
        if sectionContent([head]).kind == sckLabel: head
        else: head[0..<TapeLabelSize]
  if read.row.content.kind == sckSegy:
    read.row.segyFiles = 1
    if sectionContent([prefix[0]]).kind == sckLabel:
      firstHeader = 1

  if not (selected and read.joins() and read.row.content.kind == sckSegd and
      read.row.content.labelKind == skUnknown):
    read.finishData()

  for i, data in prefix:
    read.store(data, i, firstHeader, selected)
  while result == rkData:
    result = read.next(size)
    if result == rkData:
      read.store(read.buffer.toOpenArray(0, size - 1), read.row.records - 1, firstHeader, selected)
  if read.row.issue.len > 0:
    read.finishData(incomplete = true)
  elif not (read.joins() and read.row.content.kind == sckSegd):
    read.finishData()

func kindName(kind: SectionKind): string =
  case kind
  of sckEmpty: "empty"
  of sckLabel: "label"
  of sckSegd: "SEG-D"
  of sckSegy: "SEG-Y"
  of sckToc: "table of contents"
  of sckUnknown: "unknown"

proc saveContents(read: var TapeRead) =
  read.start("tape-contents.csv")
  template line(text: string) =
    fs.writeAll(read.part.file, read.part.path, text & "\n")
  line("section,name,kind,bytes,records,largest block,first shot,SEG-Y files")
  var file = 0
  for row in read.reading.sections:
    while file < read.reading.files.len:
      if read.reading.files[file].lastSection >= row.number:
        break
      inc file
    var names = ""
    var i = file
    while i < read.reading.files.len:
      let placed = read.reading.files[i]
      if placed.firstSection > row.number:
        break
      if names.len > 0:
        names.add " "
      names.add placed.name
      inc i
    let shot = if row.content.firstShot.isSome: $row.content.firstShot.get else: ""
    line($row.number & "," & names & "," & kindName(row.content.kind) & "," &
      $row.bytes & "," & $row.records & "," & $row.largestBlock & "," & shot & "," & $row.segyFiles)
  read.reading.contentsName = read.finish().name

func quantity(count: int; noun: string): string =
  result = $count & " " & noun
  if count != 1:
    result.add 's'

proc walk(read: var TapeRead; notes: var string) =
  let ticks = read.opts.sections.toHashSet()
  let first = if ticks.len > 0: min(read.opts.sections) else: int(read.opts.first)
  let last = if ticks.len > 0: max(read.opts.sections) else: read.opts.last
  if first < 1:
    raise newException(ValueError, "Section numbers start at one")
  if last != 0 and last < first:
    raise newException(ValueError, "The last section is before the first section")
  var number = 1
  var skipped = 0
  while true:
    read.row = TapeSection(number: number)
    let selected = number >= first and (ticks.len == 0 or number in ticks)
    let ending = read.readSection(selected)
    if read.row.issue.len > 0:
      notes.add " " & read.row.issue & "."
      try:
        read.checkProgress()
        read.device.spaceFiles(1)
      except JobCancelledError:
        raise
      except CatchableError as e:
        read.reading.endedBy = teFailed
        notes.add " Could not reach the next section (" & e.msg & ")."
    elif ending == rkEndOfData:
      read.reading.endedBy = teBlank
      let lastFound = if read.row.records > 0: number else: number - 1
      if read.row.records > 0:
        notes.add " Section " & $number & " ends without a tape mark."
      notes.add " The tape ends at blank tape after section " & $lastFound & "."
      if first > lastFound or last > lastFound:
        notes.add " Requested sections after " & $lastFound & " are not there."
    elif number >= first and read.row.content.kind == sckEmpty:
      read.reading.endedBy = teEmpty
      notes.add (if number == 1: " The first section is empty."
        else: " The data ends after section " & $(number - 1) & " by the standard (two marks).")
      var size = 0
      read.checkProgress()
      try:
        case read.device.readBlock(read.buffer, size)
        of rkData: notes.add " More is recorded after it."
        of rkTapeMark: notes.add " Another tape mark follows."
        of rkEndOfData: notes.add " Nothing follows."
      except CatchableError as e:
        notes.add " Could not read after the empty section (" & e.msg & ")."
      if last > number:
        notes.add " Requested sections after " & $number & " were left out."

    if (selected or read.reading.endedBy == teEmpty) and
        (ending == rkTapeMark or read.row.records > 0 or read.row.issue.len > 0):
      read.reading.sections.add read.row
      if read.row.segyFiles > 1:
        notes.add " Section " & $number & " held " & $read.row.segyFiles & " SEG-Y files."
    elif ending == rkTapeMark or read.row.records > 0:
      inc skipped
    if read.reading.endedBy != teSelection or number == last:
      break
    inc number
  if skipped > 0:
    notes.add " Skipped " & quantity(skipped, "unselected section") & "."
  if read.reading.endedBy == teSelection:
    notes.add " Finished at section " & $number & " as requested."

proc runTape(image, folder: string; opts: TapeReadOptions; opener: TapeOpener;
    progress: TapeProgress): TapeResult =
  var read = TapeRead(folder: folder, opts: opts, progress: progress, total: -1,
    row: TapeSection(number: 1))
  var notes = ""
  try:
    fs.refuseDbFile(image)
    if opener == nil:
      read.total = fs.getFileSize(image)
      if folder.len > 0 and opts.availableBytes >= 0 and read.total > opts.availableBytes:
        raise newException(IOError, "The tape image is larger than the destination's free space")
      read.device = openImageTape(image)
    else:
      read.device = opener(image)
    try:
      read.device.rewind()
      read.buffer = newSeqUninit[byte](DefaultMaxBlockSize)
      read.walk(notes)
      read.finishData()
    finally:
      read.device.close()
  except JobCancelledError:
    read.reading.endedBy = teCancelled
    notes.add " Stopped at section " & $read.row.number & ". Later sections were left out."
  except CatchableError as e:
    read.reading.endedBy = teFailed
    notes.add " Section " & $read.row.number & ": " & e.msg & "."
  if read.part.path.len > 0:
    notes.add " The unfinished file " & read.part.placed.name & " was left out."
    read.part.abandon(notes)
  if read.madeFolder:
    try:
      read.saveContents()
    except CatchableError as e:
      notes.add " Could not save the contents list (" & e.msg & ")."
      read.part.abandon(notes)
      if read.reading.endedBy != teCancelled:
        read.reading.endedBy = teFailed
  var bytes = 0'i64
  var whole, incomplete = 0
  for file in read.reading.files:
    bytes += file.bytes
    if file.incomplete: inc incomplete
    else: inc whole
  if folder.len == 0:
    read.reading.sentence = "Listed " & quantity(read.reading.sections.len, "section") & "." & notes
  else:
    read.reading.sentence = "Read " & quantity(whole, "whole file") & " and " &
      quantity(incomplete, "incomplete file") & " (" & $bytes & " bytes) into " & folder &
      "." & notes
  result = read.reading

proc listTape*(image: string; opts = TapeReadOptions(); opener: TapeOpener = nil;
    progress: TapeProgress = nil): TapeResult =
  ## Lists the selected sections without writing files. Starts at the beginning of the image
  ## or of the supplied device. An empty section at or after `first` ends the list.
  result = runTape(image, "", opts, opener, progress)

proc readTape*(image, folder: string; opts = TapeReadOptions(); opener: TapeOpener = nil;
    progress: TapeProgress = nil): TapeResult =
  ## Reads selected sections into a new folder. A blank tape creates no folder.
  ## Whole files and readable prefixes of damaged files are kept. Cancellation and write
  ## failures discard the unfinished part. A readable final section can lack its tape mark.
  result = runTape(image, folder, opts, opener, progress)

proc tapeSpec*(image, folder: string): JobSpec =
  ## Reserves the image and, for extraction, the destination while the job runs.
  result = JobSpec(title: "List tape " & extractFilename(image), lane: jlBackground,
    exclusive: @[image])
  if folder.len > 0:
    result.title = "Read tape " & extractFilename(image)
    result.exclusive.add folder
    result.userWrite = true

proc tapeWork*(image, folder: string; opts: TapeReadOptions; into: ptr TapeResult;
    opener: TapeOpener = nil): JobWork {.jobMaker.} =
  ## Runs `tapeSpec`'s work. An empty path (`""`) lists the sections. Keep `into` alive from
  ## submission until the job has ended and `workingOn` is false, then read the result.
  result = proc (ctx: JobContext) {.gcsafe.} =
    var section = 0
    let progress: TapeProgress = proc (number: int; done, total: int64): bool =
      if number != section:
        section = number
        ctx.setPhase("Section " & $number)
      result = ctx.progress(done, total)
    {.cast(gcsafe).}:
      into[] = runTape(image, folder, opts, opener, progress)
    ctx.setDetail(into[].sentence)
    if into[].endedBy == teCancelled:
      raise newException(JobCancelledError, into[].sentence)
    if into[].endedBy == teFailed:
      raise newException(IOError, into[].sentence)
