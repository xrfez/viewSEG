## The Output window: the seismic files of one folder, including a vibrator
## signature file, ticked in a tree, written as SEG-Y or SEG-D. Wide enough,
## the source is the left pane and the write is
## the right; a narrow main window stacks them. Listing the folder and checking
## the destination run on background jobs. The write is the batch writer
## (`outputBatchWork`). A file already open is written as it stands, with its
## live edits.
##
## Ticks are not saved. All and None cover every listed file, including ones
## the name filter hides. A folder tick counts every file under it. A `.vib`
## is named from the Files list's `.dat` when that list has one.

import std/[algorithm, options, os, strutils, tables, times]
from std/unicode import cmpRunesIgnoreCase
from parseSEG import SeismicFile, TextEncoding, teEbcdic, teAscii
import sdl3_nim
import imguin/cimgui
import ../../core/[edits, filejobs, filekinds, filesystem, geometry, jobs, outputbatch,
  namepreviewjobs, outputbinary, outputjobs, outputtext, panels, processing, references,
  settings, state, vendormaps, windowbook]
import ../../view/[filetable, outputbinaryedit, outputlog, outputtextedit, outputtextimport,
  outputwords, theme]
import chosensweep, fittext, focus, fonts, icons, marks, overflow, style
from windows import awOutput, beginClosable

type
  ListedFile = object
    source: string
    relative: string
    size: int64
    kind: FileKind

  # Each note is filled on the job thread through its address: the window pins it
  # (`holdRef`) until that job's work is back, and the work holds no `ref` of it. A note
  # holds no `ref`, so it is `{.acyclic.}`: ORC never walks one while a job writes it.

  ListNoteObj {.acyclic.} = object of RootObj
    files: seq[ListedFile]
    capped: bool
    gen: int
  ListNote = ref ListNoteObj

  RefuseNoteObj {.acyclic.} = object of RootObj
    sentence: string
    gen: int
  RefuseNote = ref RefuseNoteObj

  ValuesNoteObj {.acyclic.} = object of RootObj
    ## What the job that reads the shown file's values for the preview left.
    ok: bool
    values: TextValues
    why: string
    gen: int
  ValuesNote = ref ValuesNoteObj

  ImportNoteObj {.acyclic.} = object of RootObj
    ## What the job that reads a header file for the text editor left.
    bytes: string ## at most `ImportLimit` + 1 bytes from the start
    size: int64
    why: string
    gen: int
  ImportNote = ref ImportNoteObj

  ShownNoteObj {.acyclic.} = object of RootObj
    ## What the job that reads the shown file's binary header values left.
    ok: bool
    values: seq[string]
    gen: int
  ShownNote = ref ShownNoteObj

  Node = ref object
    name: string
    rel: string
    files: seq[int]
    kids: seq[Node]

  OutputUi* = object
    source, dest: string
    book: OutputWindow                         ## the window book's write choices, taken each frame (`consider`)
    segyRevision, segdRevision: OutputRevision ## each format's remembered choice
    revisionKnown: bool                        ## the two were taken from the settings
    processingOn: bool ## off at the start of a session: the plot's filters are never written unasked
    filterBuf: array[FilterBytes + 1, char]    ## the input's text and its ending NUL
    filterBook: string                         ## the book's filter text as last put into `filterBuf`
    ticks: Table[string, bool]
    listed: seq[ListedFile]
    tree: Node
    listGen, seenList: int
    listJob: JobId = NoJob
    listNote: ListNote
    listing: bool
    haveList: bool
    listFailed: string
    capped: bool
    refuseJob: JobId = NoJob
    refuseNote: RefuseNote
    refuseGen, seenRefuse: int
    refusal: string
    checking: bool
    runJob: JobId = NoJob
    sink: BatchSink
    running: bool
    haveResult: bool
    stopped: bool
    result: BatchResult
    status: string
    wantList, wantRefuse: bool
    askSource, askDest: bool
    editing: bool
    draft: OutputPattern
    labelBuf: array[257, char]
    widthBuf: array[16, array[8, char]]
    textBuf: array[16, array[96, char]]
    textOpen: bool                             ## the text header template editor is shown
    textEdit: TextEdit
    linesBuf: array[TextCapacity, char]
    textNameBuf: array[257, char]
    textCursor: cint = -1                      ## the lines box's cursor when it was last active
    textArm: bool                              ## the editor was just opened: take it to the front
    textKey: string
    valuesJob: JobId = NoJob
    valuesNote: ValuesNote
    valuesGen: int
    record: RunRecord                          ## what the last run was asked
    exportJob: JobId = NoJob
    exportPath: string
    exportAdded: bool                          ## ".txt" was added to the name the dialog gave
    wantExport: bool
    askLog: bool                               ## the Export log... dialog is wanted
    importJob: JobId = NoJob
    importNote: ImportNote
    importGen: int
    importJobGen: int                          ## the generation the running import was started in
    importPath: string                         ## the file the editor takes its lines from
    wantImport: bool
    askText: bool                              ## the Import... dialog is wanted
    askTextGen: int                            ## `importGen` when that dialog was asked for
    importSay: string                          ## what the last import did, or why not
    importUndo: string                         ## the lines before the last import
    haveUndo: bool
    textFile: string                           ## the file the preview values are read from
    textFilled: bool                           ## `textValues` are that file's, not sample values
    textValues: TextValues
    textWhy: string                            ## why the preview shows sample values
    vendor: VendorPreviewState                 ## the example's vendor values and the job reading them
    binOpen: bool                              ## the binary header set editor is shown
    binEdit: BinaryEdit
    binNameBuf: array[257, char]
    binFilterBuf: array[65, char]
    binValueBufs: array[BinaryFields.len, array[ValueCapacity, char]]
    binArm: bool                               ## the editor was just opened: take it to the front
    binKey: string
    binJob: JobId = NoJob
    binNote: ShownNote
    binGen: int
    binFile: string                            ## the file the shown values are read from
    binFilled: bool                            ## `binValues` are that file's
    binValues: seq[string]
    binWhy: string                             ## why the column is empty
    focus: FocusClicks
    kindOpen: bool
    kindRow, kindTries: int
    kindAnchor: ImVec2_c
    kindWidth: float32

  OutputOutput* = object
    commands*: seq[Command]
    askSource*, askDest*, askText*, askLog*: bool
    askAt*: string

proc open*(ui: var OutputUi; folder: string) =
  ## File > Output...: the source becomes `folder` and the list starts again.
  ui.source = folder
  ui.wantList = true
  ui.wantRefuse = true

proc setSource*(ui: var OutputUi; folder: string) =
  ## The source dialog's answer.
  ui.source = folder
  ui.wantList = true
  ui.refusal = ""
  ui.wantRefuse = true

proc setDest*(ui: var OutputUi; folder: string) =
  ## The destination dialog's answer.
  ui.dest = folder
  ui.refusal = ""
  ui.wantRefuse = true

proc setTextFile*(ui: var OutputUi; path: string) =
  ## The text header editor's Import... dialog's answer.
  ## Dropped when the editor was closed or loaded with another template since
  ## the dialog was asked for.
  if ui.askTextGen != ui.importGen: return
  ui.importPath = path
  ui.wantImport = true

proc setLogFile*(ui: var OutputUi; path: string) =
  ## The Export log... dialog's answer.
  ui.exportAdded = path.splitFile.ext.len == 0
  ui.exportPath = if ui.exportAdded: path & ".txt" else: path
  ui.wantExport = true

func slash(path: string): string =
  result = newStringOfCap(path.len)
  for c in path:
    if c == '\\' or c == '/': result.add '/'
    else: result.add c

func nativeRel(rel: string): string =
  if DirSep == '/': rel else: rel.replace('/', DirSep)

func leaf(rel: string): string =
  var cut = -1
  for i, c in rel:
    if c == '/' or c == '\\': cut = i
  if cut < 0: rel else: rel.substr(cut + 1)

func sameString(a, b: string): bool =
  when defined(windows): cmpIgnoreCase(a, b) == 0
  else: a == b

func underRoot(path, root: string): string =
  ## The path of `path` below `root`, with `/`, or "" when it is not under it.
  ## Strings only.
  if root.len == 0: return
  let norm = path.normalizedPath
  let base = root.normalizedPath
  let prefix = if base.endsWith(DirSep): base else: base & DirSep
  if sameString(norm, base): return
  when defined(windows):
    if not norm.toLowerAscii.startsWith(prefix.toLowerAscii): return
  else:
    if not norm.startsWith(prefix): return
  slash(norm.substr(prefix.len))

proc buildTree(files: seq[ListedFile]): Node =
  result = Node()
  for i, f in files:
    var node = result
    let parts = f.relative.split({'/', '\\'})
    var rel = ""
    for p, part in parts:
      if part.len == 0: continue
      if p == parts.high:
        node.files.add i
      else:
        if rel.len > 0: rel.add '/'
        rel.add part
        var found: Node = nil
        for k in node.kids:
          if k.name == part: found = k
        if found == nil:
          found = Node(name: part, rel: rel)
          node.kids.add found
        node = found

proc shownPath(st: AppState): string =
  let i = st.shownFile(st.findPanel(MainPanel))
  if i >= 0: result = $(st.sessions[i].path)

proc retickShown(ui: var OutputUi; st: AppState) =
  ui.ticks = initTable[string, bool]()
  let shown = shownPath(st)
  if shown.len == 0: return
  let want = shown.normalizedPath
  for f in ui.listed:
    if sameString(f.source.normalizedPath, want):
      ui.ticks[f.relative] = true

proc tickedCount(ui: OutputUi): int =
  for f in ui.listed:
    if ui.ticks.getOrDefault(f.relative, false): inc result

proc setAll(ui: var OutputUi; on: bool) =
  for f in ui.listed:
    ui.ticks[f.relative] = on

proc setUnder(ui: var OutputUi; n: Node; on: bool) =
  if n == nil: return
  for i in n.files:
    ui.ticks[ui.listed[i].relative] = on
  for k in n.kids: ui.setUnder(k, on)

proc folderCounts(ui: OutputUi; n: Node): tuple[on, total: int] =
  ## How many files under `n` are ticked, and how many there are.
  var on, total = 0
  proc walk(node: Node) =
    if node == nil: return
    for i in node.files:
      inc total
      if ui.ticks.getOrDefault(ui.listed[i].relative, false): inc on
    for k in node.kids: walk(k)
  walk(n)
  (on, total)

proc folderState(ui: OutputUi; n: Node): int =
  ## 0 none ticked, 1 mixed, 2 every file under `n` ticked.
  let counted = ui.folderCounts(n)
  if counted.on == 0: 0 elif counted.on == counted.total: 2 else: 1

proc tickedBytes(ui: OutputUi): int64 =
  for f in ui.listed:
    if ui.ticks.getOrDefault(f.relative, false): result += f.size

func filterOf(ui: OutputUi): string =
  $cast[cstring](unsafeAddr ui.filterBuf[0])

func nameMatches(rel, filt: string): bool =
  filt.len == 0 or leaf(rel).toLowerAscii.contains(filt.toLowerAscii)

proc visible(ui: OutputUi; n: Node; filt: string): bool =
  if n == nil: return false
  if filt.len == 0: return true
  for i in n.files:
    if nameMatches(ui.listed[i].relative, filt): return true
  for k in n.kids:
    if ui.visible(k, filt): return true

proc listWork(folder: string; note: ptr ListNoteObj; gen: int): JobWork {.jobMaker.} =
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.checkCancelled()
    ctx.setPhase Listing
    var capped = false
    var paths: seq[string] = @[]
    try:
      paths = listedNames(@[folder], true, capped,
        proc (found: int): bool {.gcsafe, raises: [].} = ctx.progress(int64(found), 0))
    except OSError:
      raise newException(ValueError, CannotList)
    var files: seq[ListedFile] = @[]
    for path in paths:
      ctx.checkCancelled()
      var opened = false
      let kind = sniff(path, opened)
      if not isOutputFile(kind): continue
      var size: int64 = 0
      try: size = fs.getFileSize(path)
      except OSError: size = 0
      let rel = underRoot(path, folder)
      if rel.len == 0: continue
      files.add ListedFile(source: path.normalizedPath, relative: rel, size: size,
        kind: kind)
    files.sort(proc (a, b: ListedFile): int = cmp(a.relative, b.relative))
    note.files = files
    note.capped = capped
    note.gen = gen

proc refuseWork(source, dest: string; note: ptr RefuseNoteObj; gen: int): JobWork
    {.jobMaker.} =
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.setPhase Checking
    note.sentence = refuseOutputRoot(source, dest)
    note.gen = gen

proc bufText(buf: openArray[char]): string =
  if buf.len == 0 or buf[0] == '\0': return ""
  $cast[cstring](unsafeAddr buf[0])

proc setBuf(buf: var openArray[char]; text: string) =
  let n = min(text.len, buf.high)
  if n > 0: copyMem(addr buf[0], unsafeAddr text[0], n)
  for i in n ..< buf.len: buf[i] = '\0'

proc importWork(path: string; note: ptr ImportNoteObj; gen: int): JobWork {.jobMaker.} =
  ## Reads the start of the file, at most `ImportLimit` + 1 bytes. The file is only
  ## opened to be read.
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.checkCancelled()
    ctx.setPhase ImportReading
    note.why = ""
    try:
      if not fs.isRegularFile(path):
        note.why = ImportNotFile
        note.gen = gen
        return
      note.size = fs.getFileSize(path)
      let want = int(min(note.size, int64(ImportLimit + 1)))
      var bytes = newString(want)
      var f: syncio.File
      if not fs.open(f, path, fmRead): raise newException(IOError, ImportUnreadable)
      try:
        let got = if want > 0: fs.readBuffer(f, path, addr bytes[0], want) else: 0
        bytes.setLen got
      finally:
        close(f)
      note.bytes = bytes
    except IOError, OSError:
      note.why = ImportUnreadable
    note.gen = gen

proc exportWork(path: string; added: bool; taken: seq[string]; rec: RunRecord;
    res: BatchResult): JobWork {.jobMaker.} =
  ## Writes the run's log. The sizes of the files written are asked here, off the
  ## UI thread. Not over a file in `taken` (the run's own, or open ones), and not
  ## over a file that exists when ".txt" was added to the name the person gave.
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.checkCancelled()
    ctx.setPhase ExportPhase
    if normalizedPath(path) in taken: raise newException(IOError, ExportIsData)
    if added and fs.fileExists(path): raise newException(IOError, ExportExists)
    var sizes: seq[int64] = @[]
    for item in res.items:
      var n = -1'i64
      if item.outcome == boWritten and item.destination.len > 0:
        try: n = fs.getFileSize(item.destination)
        except OSError: n = -1
      sizes.add n
    fs.writeTextAtomic(path, logText(rec, res, sizes))

proc cancelJob(st: AppState; id: var JobId) =
  if id != NoJob:
    discard st.jobs.cancel(id)
    id = NoJob

proc startList(ui: var OutputUi; st: AppState) =
  cancelJob(st, ui.listJob)
  ui.haveList = false
  ui.listing = false
  ui.listFailed = ""
  ui.capped = false
  ui.listed.setLen 0
  ui.tree = nil
  ui.ticks = initTable[string, bool]()
  if ui.source.len == 0: return
  inc ui.listGen
  ui.listNote = ListNote(gen: -1)
  ui.listing = true
  ui.status = Listing
  let folder = ui.source
  let gen = ui.listGen
  ui.listJob = st.jobs.submit(JobSpec(title: ListTitle, lane: jlBackground, reads: @[folder]),
    listWork(folder, addr ui.listNote[], gen))
  st.holdRef(ui.listJob, ui.listNote)

proc startRefuse(ui: var OutputUi; st: AppState) =
  cancelJob(st, ui.refuseJob)
  ui.checking = false
  if ui.dest.len == 0 or ui.source.len == 0:
    ui.refusal = ""
    return
  inc ui.refuseGen
  ui.refuseNote = RefuseNote(gen: -1)
  ui.checking = true
  let source = ui.source
  let dest = ui.dest
  let gen = ui.refuseGen
  ui.refuseJob = st.jobs.submit(JobSpec(title: CheckTitle, lane: jlBackground),
    refuseWork(source, dest, addr ui.refuseNote[], gen))
  st.holdRef(ui.refuseJob, ui.refuseNote)

proc startExport(ui: var OutputUi; st: AppState) =
  ## A failure is a job that failed, which Messages says with its reason.
  cancelJob(st, ui.exportJob)
  if not ui.haveResult: return
  var taken: seq[string] = @[]
  for item in ui.result.items:
    taken.add normalizedPath(ui.record.source / item.relative)
    if item.destination.len > 0: taken.add normalizedPath(item.destination)
  for s in st.sessions: taken.add normalizedPath($s.path)
  ui.exportJob = st.jobs.submit(JobSpec(title: ExportTitle, lane: jlBackground),
    exportWork(ui.exportPath, ui.exportAdded, taken, ui.record, ui.result))

proc startImport(ui: var OutputUi; st: AppState) =
  cancelJob(st, ui.importJob)
  inc ui.importGen
  ui.importNote = ImportNote(gen: -1)
  ui.importSay = ImportReading
  let path = ui.importPath
  ui.importJobGen = ui.importGen
  ui.importJob = st.jobs.submit(JobSpec(title: ImportTitle, lane: jlBackground,
    reads: @[path]), importWork(path, addr ui.importNote[], ui.importGen))
  st.holdRef(ui.importJob, ui.importNote)

proc applyImport(ui: var OutputUi) =
  ## The file's bytes are in: the lines replace the editor's text, which
  ## stays as it was, to be put back, when the file gives none.
  if not ui.textOpen: return
  let note = ui.importNote
  let got = if note.why.len > 0: TextImport(why: note.why)
            else: importHeader(note.bytes, note.size)
  if got.ok:
    ui.importUndo = ui.textEdit.text
    ui.haveUndo = true
    ui.textEdit.text = got.text
    setBuf(ui.linesBuf, got.text)
    ui.textCursor = -1
    ui.importSay = got.note
  else:
    ui.importSay = got.why

proc applyList(ui: var OutputUi; st: AppState) =
  ui.listed = ui.listNote.files
  ui.capped = ui.listNote.capped
  ui.tree = buildTree(ui.listed)
  ui.haveList = true
  ui.listFailed = ""
  ui.retickShown(st)
  ui.status = if ui.listed.len == 0: NoSeismic else: Ready

proc poll(ui: var OutputUi; st: AppState) =
  if ui.listJob != NoJob:
    let info = st.jobs.info(ui.listJob)
    if info.isNone:
      ui.listJob = NoJob
      ui.listing = false
    elif info.get.state in {jsQueued, jsRunning}:
      ui.listing = true
      let phase = info.get.progress.phase
      ui.status = if phase.len > 0: phase else: Listing
    else:
      if info.get.state == jsDone and ui.listNote != nil and ui.listNote.gen == ui.listGen:
        ui.applyList(st)
      elif info.get.state == jsFailed:
        ui.listFailed = if info.get.error.len > 0: info.get.error else: CannotList
        ui.status = ui.listFailed
        ui.haveList = false
      elif info.get.state == jsCancelled:
        ui.status = Stopped
      ui.listJob = NoJob
      ui.listing = false
  if ui.refuseJob != NoJob:
    let info = st.jobs.info(ui.refuseJob)
    if info.isNone:
      ui.refuseJob = NoJob
      ui.checking = false
    elif info.get.state in {jsQueued, jsRunning}:
      ui.checking = true
    else:
      if info.get.state == jsDone and ui.refuseNote != nil and
          ui.refuseNote.gen == ui.refuseGen:
        ui.refusal = ui.refuseNote.sentence
      ui.refuseJob = NoJob
      ui.checking = false
  if ui.importJob != NoJob:
    let info = st.jobs.info(ui.importJob)
    if info.isNone:
      ui.importJob = NoJob
    elif info.get.state notin {jsQueued, jsRunning}:
      # an answer for an editor that was closed, or loaded with another template, is dropped
      if ui.importJobGen == ui.importGen:
        if info.get.state == jsDone and ui.importNote != nil and
            ui.importNote.gen == ui.importGen:
          ui.applyImport()
        elif info.get.state == jsFailed:
          ui.importSay = if info.get.error.len > 0: info.get.error else: ImportUnreadable
        elif info.get.state == jsCancelled: ui.importSay = ImportCancelled
      ui.importJob = NoJob
  if ui.runJob != NoJob:
    let info = st.jobs.info(ui.runJob)
    if info.isNone:
      ui.runJob = NoJob
      ui.running = false
    elif info.get.state in {jsQueued, jsRunning}:
      ui.running = true
      let phase = info.get.progress.phase
      ui.status = if phase.len > 0: phase else: Writing
    else:
      ui.running = false
      ui.stopped = info.get.state == jsCancelled
      if ui.sink != nil and (info.get.state in {jsDone, jsCancelled, jsFailed}):
        ui.result = ui.sink.result
        ui.haveResult = true
      if info.get.state == jsFailed and not ui.haveResult:
        ui.status = if info.get.error.len > 0: info.get.error else: WriteFailed
      elif ui.stopped: ui.status = Stopped
      elif ui.haveResult: ui.status = ""
      ui.runJob = NoJob

func format(ui: OutputUi): OutputFormat =
  if ui.book.format == okSegy: ofSegy else: ofSegd

proc post(outp: var OutputOutput; patch: OutputPatch) =
  ## A write choice of the user's goes to the window book; until it lands the window
  ## shows the book's value.
  outp.commands.add Command(kind: ckWindows, window: widOutput,
    windowPatch: WindowPatch(output: patch))

proc takeBook(ui: var OutputUi; st: AppState) =
  ## Takes the window book's write choices for this frame. The filter's text goes into the
  ## input's buffer when the book's changed (a project opened or closed, an agent's command)
  ## and the buffer does not hold it already, as after the user's own edit.
  ui.book = st.windows.output
  if ui.book.filter != ui.filterBook:
    ui.filterBook = ui.book.filter
    if ui.filterOf != ui.book.filter:
      zeroMem(addr ui.filterBuf[0], ui.filterBuf.len)
      # the buffer was zeroed: the NUL after the text is already there
      let n = min(ui.book.filter.len, FilterBytes)
      if n > 0: copyMem(addr ui.filterBuf[0], addr ui.book.filter[0], n)

proc consider(ui: var OutputUi; st: AppState) =
  ui.takeBook(st)
  ui.poll(st)
  if ui.source.len == 0 and st.fileList.folder.len > 0:
    ui.source = $(st.fileList.folder)
    ui.wantList = true
  if ui.wantList:
    ui.wantList = false
    ui.startList(st)
  if ui.wantRefuse:
    ui.wantRefuse = false
    ui.startRefuse(st)
  if ui.wantImport:
    ui.wantImport = false
    ui.startImport(st)
  if ui.wantExport:
    ui.wantExport = false
    ui.startExport(st)

proc canRun(ui: OutputUi): bool =
  ui.source.len > 0 and ui.dest.len > 0 and ui.refusal.len == 0 and not ui.checking and
    not ui.listing and ui.haveList and ui.tickedCount > 0 and not ui.running

proc sortWords(keys: seq[SortKey]): string =
  var parts: seq[string] = @[]
  for k in keys:
    var one = k.keyName
    if k.descending: one.add " descending"
    parts.add one
  parts.join(", ")

proc liveFiles(st: AppState; items: seq[BatchItem]): seq[OpenFile] =
  for i in 0 ..< st.sessions.len:
    let fp = st.sessions[i].filePtr
    if fp == nil: continue
    let sessionPath = $(st.sessions[i].path)
    let want = sessionPath.normalizedPath
    for item in items:
      if sameString(item.source.normalizedPath, want):
        var copied: FileEdits = st.editsAt(sessionPath)
        result.add (path: item.source, file: fp, edits: copied,
          signature: st.sessions[i].signature)
        break

proc projectJoin(st: AppState): BatchProject =
  ## The project's survey join and station moves, for the files the batch
  ## opens itself (an open file holds them in its keys already).
  if not st.inProject: return
  result.moves = st.stationMoves
  result.survey = st.projectSurvey
  if not result.survey.isNil:
    result.options = st.project.doc.options
    result.tableOnly = st.projectTableOnly
  result.loading = st.projectSurveyLoading

proc chosenPattern(st: AppState): OutputPattern =
  ## The saved pattern whose label matches the project's choice, spaces
  ## stripped and case ignored. Empty when nothing is chosen or the label
  ## names nothing: the batch then keeps today's names.
  result = OutputPattern()
  if not st.inProject: return
  let want = strip(st.outputPatternInEffect)
  if want.len == 0: return
  for p in st.outputPatternsInEffect:
    if cmpRunesIgnoreCase(p.name, want) == 0: return p

func chosenLabel(st: AppState): string =
  ## The chosen pattern's own label, or "" when no pattern is in use.
  let p = chosenPattern(st)
  if p.parts.len > 0: p.name else: ""

proc sourceKinds(ui: OutputUi): set[FileKind] =
  ## The standards of the ticked files; of every listed file when none is ticked.
  for f in ui.listed:
    if ui.ticks.getOrDefault(f.relative, false): result.incl f.kind
  if result == {}:
    for f in ui.listed: result.incl f.kind

func revisionFor(ui: OutputUi; choices: openArray[OutputRevision]): OutputRevision =
  ## The remembered choice of the current format when the ticked files allow
  ## it; otherwise "same as the source", for this write only.
  result = if ui.format == ofSegy: ui.segyRevision else: ui.segdRevision
  if result notin choices: result = orSame

proc submitRun(ui: var OutputUi; st: AppState) =
  var items: seq[BatchItem] = @[]
  for f in ui.listed:
    if ui.ticks.getOrDefault(f.relative, false):
      items.add BatchItem(source: f.source, relative: nativeRel(f.relative),
        pair: st.fileList.controllerPairOf(f.source))
  if items.len == 0: return
  var opts = OutputOptions(format: ui.format, revision: ui.revisionFor(
      revisionChoices(ui.format, ui.sourceKinds)), applyReversals: ui.book.reversals,
    applyShifts: ui.book.shifts, dropKilled: ui.book.dropKilled,
        applyOwnFilters: ui.book.ownFilters,
    applyProcessing: ui.processingOn, writeSessionPositions: not ui.book.keepOwn,
    rules: st.traceRules)
  if st.inProject and ui.format == ofSegy:
    opts.headerText = chosenText(st.outputTextsInEffect, st.outputTextInEffect)
    opts.headerBinary = chosenBinary(st.outputBinariesInEffect, st.outputBinaryInEffect)
  let pk = st.findPanel(MainPanel)
  if pk >= 0 and st.panels[pk].layers.len > 0:
    if ui.processingOn: opts.processing = st.panels[pk].layers[0].processing
    if ui.book.sortOn: opts.sortKeys = st.panels[pk].layers[0].order
  var ask = BatchAsk(root: ui.source, items: items, destRoot: ui.dest, options: opts,
    mirrorFolders: ui.book.mirror, pattern: chosenPattern(st), project: projectJoin(st))
  let sweep = chosenSweep(st)
  if ui.book.correlate and sweep.why.len == 0:
    ask.correlate = BatchCorrelate(on: true, name: sweep.name, path: sweep.path,
      pilot: sweep.pilot, projectMarks: projectAuxMarks(st))
  ui.record = RunRecord(startedAt: nowText(now()), source: ui.source, dest: ui.dest,
    format: ui.format, revision: opts.revision, reversals: ui.book.reversals,
    dropKilled: ui.book.dropKilled, ownFilters: ui.book.ownFilters, processing: ui.processingOn,
    shifts: ui.book.shifts, sortOn: ui.book.sortOn, keepOwnPositions: ui.book.keepOwn,
    correlated: ask.correlate.on, mirror: ui.book.mirror, reference: ask.correlate.name,
    pattern: chosenLabel(st))
  if ui.processingOn: ui.record.processingSentence = processingSentence(opts.processing)
  if ui.book.sortOn: ui.record.sort = sortWords(opts.sortKeys)
  if opts.headerText.isSome: ui.record.textName = opts.headerText.get.name
  if opts.headerBinary.isSome: ui.record.binaryName = opts.headerBinary.get.name
  ui.sink = BatchSink()
  ui.haveResult = false
  ui.stopped = false
  ui.running = true
  ui.status = Writing
  let opened = liveFiles(st, items)
  ui.runJob = st.jobs.submit(outputBatchSpec(ask),
    outputBatchWork(ask, st.recordsAccess, opened, addr ui.sink[]))
  st.holdRef(ui.runJob, ui.sink)
  if not ask.project.survey.isNil: st.holdSurvey(ui.runJob) # the job joins from it until it ends

proc tip(text: string) =
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint or
      ImGui_HoveredFlags_AllowWhenDisabled.cint) and igBeginItemTooltip():
    igTextUnformatted(text.cstring, nil)
    igEndTooltip()

proc triCheck(label: string; state: int): bool =
  ## True when the box was clicked. `state` is 0, 1 (mixed) or 2.
  let mixed = state == 1
  if mixed: igPushItemFlag(ImGui_ItemFlags_MixedValue.cint, true)
  var on = state == 2
  result = igCheckbox(label.cstring, addr on)
  if mixed: igPopItemFlag()

proc fileUrl*(path: string): string =
  ## The `file://` address of `path`, for the system to open.
  result = "file://"
  let body = if path.startsWith("/"): path else: "/" & path
  for c in body:
    if c.isAlphaNumeric or c in {'/', '-', '_', '.', '~'}: result.add c
    else:
      result.add '%'
      result.add toHex(ord(c), 2)

proc drawFile(ui: var OutputUi; i: int; marks: var Marks) =
  let f = ui.listed[i]
  let rel = f.relative
  igPushID_Str(rel.cstring)
  var on = ui.ticks.getOrDefault(rel, false)
  if igCheckbox("##tick".cstring, addr on): ui.ticks[rel] = on
  marks.mark("output.file " & rel & " " & (if ui.ticks.getOrDefault(rel, false): "on" else: "off"))
  igSameLine(0, -1)
  igTextUnformatted((leaf(rel) & "  " & sizeText(f.size)).cstring, nil)
  igPopID()

proc drawNode(ui: var OutputUi; n: Node; filt: string; marks: var Marks) =
  if n == nil or not ui.visible(n, filt): return
  let state = ui.folderState(n)
  let word = if state == 0: "off" elif state == 1: "mixed" else: "on"
  igPushID_Str(n.rel.cstring)
  if triCheck("##tick", state):
    ui.setUnder(n, state != 2)
  marks.mark("output.folder " & n.rel & " " & word)
  let counted = ui.folderCounts(n)
  marks.mark("output.foldercount " & n.rel & " " & $counted.on & " " & $counted.total)
  igSameLine(0, -1)
  let flags = ImGui_TreeNodeFlags_DefaultOpen.cint or ImGui_TreeNodeFlags_OpenOnArrow.cint or
    ImGui_TreeNodeFlags_SpanAvailWidth.cint
  let label = folderCount(n.name, counted.on, counted.total)
  let open = igTreeNodeEx_Str(label.cstring, flags)
  igPopID()
  if open:
    for k in n.kids: ui.drawNode(k, filt, marks)
    for i in n.files:
      if nameMatches(ui.listed[i].relative, filt): ui.drawFile(i, marks)
    igTreePop()

proc drawTree(ui: var OutputUi; marks: var Marks) =
  let filt = ui.filterOf
  if ui.tree == nil: return
  for k in ui.tree.kids: ui.drawNode(k, filt, marks)
  for i in ui.tree.files:
    if nameMatches(ui.listed[i].relative, filt): ui.drawFile(i, marks)

func outcomeText(r: BatchItemResult): string =
  result = $r.outcome
  if r.outcome == boFailed and r.why.len > 0:
    result.add ": "
    result.add r.why

func joinedNotes(lines: openArray[string]): string =
  if lines.len == 0: return
  result = lines[0]
  for i in 1 ..< lines.len:
    result.add "; "
    result.add lines[i]

proc copyText(ui: OutputUi): string =
  var lines: seq[string] = @[]
  for r in ui.result.items:
    lines.add slash(r.relative) & "\t" & outcomeText(r) & "\t" & $r.writtenTraces & "\t" &
      $r.droppedTraces & "\t" & joinedNotes(r.lines)
  resultsText(lines, ui.result.written, ui.result.failed, ui.result.skipped,
    ui.result.correlatedWith)

proc rightText(text: string) =
  let w = igCalcTextSize(text.cstring, nil, false, -1).x
  let avail = igGetContentRegionAvail().x
  if avail > w: igSetCursorPosX(igGetCursorPosX() + avail - w)
  igTextUnformatted(text.cstring, nil)

proc hoverFull(text: string) =
  if text.len == 0: return
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint) and igBeginItemTooltip():
    igPushTextWrapPos(igGetFontSize() * 36)
    igTextUnformatted(text.cstring, nil)
    igPopTextWrapPos()
    igEndTooltip()

proc drawFileCell(rel: string; marks: var Marks) =
  let shown = shortenPath(rel, max(0'f32, igGetContentRegionAvail().x))
  igTextUnformatted(shown.cstring, nil)
  if shown != rel: hoverFull(rel)
  marks.mark("output.cell.file " & shown)

proc drawExportButton(ui: var OutputUi; marks: var Marks; outp: var OutputOutput) =
  igBeginDisabled(not ui.haveResult)
  if igButton(ExportLogButton.cstring, ImVec2_c(x: 0, y: 0)):
    ui.askLog = true
    outp.askAt = (if ui.dest.len > 0: ui.dest / logName(now()) else: logName(now()))
  igEndDisabled()
  marks.mark(if ui.haveResult: "output.exportLog" else: "output.exportLog.dim")
  tip(ExportLogTip)

proc drawResults(ui: var OutputUi; marks: var Marks; outp: var OutputOutput) =
  if not ui.haveResult:
    ui.drawExportButton(marks, outp)
    return
  let summary = summaryLine(ui.result.written, ui.result.failed, ui.result.skipped,
    ui.result.correlatedWith)
  igTextUnformatted(summary.cstring, nil)
  if ui.result.correlatedWith.len > 0:
    marks.mark("output.correlatedWith " & ui.result.correlatedWith)
  marks.mark("output.summary " & $ui.result.written & " " & $ui.result.failed & " " &
    $ui.result.skipped)
  if ui.result.reason.len > 0:
    igPushTextWrapPos(0)
    igTextUnformatted(ui.result.reason.cstring, nil)
    igPopTextWrapPos()
  if ui.result.items.len > 0:
    let flags = ImGui_TableFlags_RowBg.cint or ImGui_TableFlags_Borders.cint or
      ImGui_TableFlags_Resizable.cint or ImGui_TableFlags_SizingStretchProp.cint or
      ImGui_TableFlags_ScrollY.cint
    let footer = igGetFrameHeightWithSpacing()
    let room = igGetContentRegionAvail().y
    let minH = igGetTextLineHeightWithSpacing() * 5
    let tableH = if room > footer + minH: room - footer else: minH
    if igBeginTable("##results", 5, flags, ImVec2_c(x: 0, y: tableH), 0):
      let pad = igGetStyle().CellPadding.x * 2 + 16
      let numW = max(textWidth(ColWritten), textWidth(ColDropped)) + pad
      igTableSetupColumn(ColFile.cstring, ImGui_TableColumnFlags_WidthStretch.cint, 3,
        ImGuiID(0))
      igTableSetupColumn(ColOutcome.cstring, ImGui_TableColumnFlags_WidthStretch.cint,
        1.6, ImGuiID(1))
      igTableSetupColumn(ColWritten.cstring, ImGui_TableColumnFlags_WidthFixed.cint,
        numW, ImGuiID(2))
      igTableSetupColumn(ColDropped.cstring, ImGui_TableColumnFlags_WidthFixed.cint,
        numW, ImGuiID(3))
      igTableSetupColumn(ColNotes.cstring, ImGui_TableColumnFlags_WidthStretch.cint, 2,
        ImGuiID(4))
      igTableSetupScrollFreeze(0, 1)
      igTableHeadersRow()
      for r in ui.result.items:
        let rel = slash(r.relative)
        igTableNextRow(0, 0)
        discard igTableNextColumn()
        drawFileCell(rel, marks)
        marks.mark("output.row " & rel & " " & $r.outcome & " " & $r.writtenTraces & " " &
          $r.droppedTraces)
        discard igTableNextColumn()
        let outcome = outcomeText(r)
        let outcomeShown = shortenEnd(outcome, max(0'f32, igGetContentRegionAvail().x))
        igTextUnformatted(outcomeShown.cstring, nil)
        if outcomeShown != outcome or r.why.len > 0: hoverFull(outcome)
        discard igTableNextColumn()
        rightText($r.writtenTraces)
        discard igTableNextColumn()
        rightText($r.droppedTraces)
        discard igTableNextColumn()
        let notes = joinedNotes(r.lines)
        let notesShown = shortenEnd(notes, max(0'f32, igGetContentRegionAvail().x))
        igTextUnformatted(notesShown.cstring, nil)
        hoverFull(notes)
      igEndTable()
  if igButton(CopyButton.cstring, ImVec2_c(x: 0, y: 0)):
    igSetClipboardText(ui.copyText.cstring)
  marks.mark("output.copy")
  tip(CopyTip)
  igSameLine(0, -1)
  ui.drawExportButton(marks, outp)
  igSameLine(0, -1)
  igBeginDisabled(ui.dest.len == 0)
  if igButton(OpenButton.cstring, ImVec2_c(x: 0, y: 0)):
    discard SDL_OpenURL(fileUrl(ui.dest).cstring)
  igEndDisabled()
  marks.mark("output.open")
  tip(OpenTip)

proc buttonWidth(label: string): float32 =
  textWidth(label) + igGetStyle().FramePadding.x * 2 + 8

proc sameLineIfFits(right, need: float32) =
  if igGetItemRectMax().x + igGetStyle().ItemSpacing.x + need <= right + 1:
    igSameLine(0, -1)

proc lineRight(): float32 =
  igGetCursorScreenPos().x + igGetContentRegionAvail().x

proc flagMark(marks: var Marks; name: string) =
  let p = igGetCursorScreenPos()
  marks.markRect(name, p, ImVec2_c(x: p.x + 1, y: p.y + 1))

proc pathLine(label, path, button, textMark, extra, buttonMark: string;
    marks: var Marks): bool =
  ## "Label: path" with `button` at the row's end. The path keeps its last
  ## name and is cut from the left when the row is short.
  let gap = igGetStyle().ItemSpacing.x
  let btn = buttonWidth(button)
  let prefix = label & ": "
  let room = igGetContentRegionAvail().x
  let beside = room >= textWidth(prefix) + igGetFontSize() * 4 + gap + btn
  let textRoom = if beside: room - gap - btn - textWidth(prefix)
                 else: room - textWidth(prefix)
  let body = if path.len == 0: "—" else: shortenPath(path, max(0'f32, textRoom))
  igTextUnformatted((prefix & body).cstring, nil)
  if path.len > 0: tip(path)
  marks.mark(textMark)
  if extra.len > 0: marks.mark(extra)
  if beside: igSameLine(0, -1)
  result = igButton(button.cstring, ImVec2_c(x: 0, y: 0))
  marks.mark(buttonMark)

proc drawLeft(ui: var OutputUi; st: AppState; marks: var Marks; outp: var OutputOutput) =
  if pathLine(SourceLabel, ui.source, ChangeSource, "output.source", "",
      "output.changeSource", marks):
    ui.askSource = true
    outp.askAt = ui.source
  let right = lineRight()
  if igButton(AllButton.cstring, ImVec2_c(x: 0, y: 0)): ui.setAll(true)
  marks.mark("output.all")
  sameLineIfFits(right, buttonWidth(NoneButton))
  if igButton(NoneButton.cstring, ImVec2_c(x: 0, y: 0)): ui.setAll(false)
  marks.mark("output.none")
  sameLineIfFits(right, buttonWidth(ShownButton))
  if igButton(ShownButton.cstring, ImVec2_c(x: 0, y: 0)): ui.retickShown(st)
  marks.mark("output.shown")
  tip(BinShownTip)
  igSetNextItemWidth(-1)
  if igInputTextWithHint("##filter", (IconFilter & "  " & FilterHint).cstring,
      cast[cstring](addr ui.filterBuf[0]), csize_t(ui.filterBuf.len), 0, nil, nil):
    # the user's edit, and only that, goes to the book; the tree follows the buffer
    let typed = ui.filterOf
    if typed != ui.book.filter: post(outp, OutputPatch(filter: some(typed)))
  marks.mark("output.filter")
  tip(FilterTip)
  let lineH = igGetTextLineHeightWithSpacing()
  var foot = lineH
  if ui.capped: foot += lineH
  let treeH = max(lineH * 3, igGetContentRegionAvail().y - foot)
  if igBeginChild_Str("##tree", ImVec2_c(x: 0, y: treeH), 0, 0):
    ui.drawTree(marks)
  igEndChild()
  if ui.capped:
    igPushTextWrapPos(0)
    igTextUnformatted(CappedNote.cstring, nil)
    igPopTextWrapPos()
  let tally = tickedLine(ui.tickedCount, sizeText(ui.tickedBytes), chosenLabel(st))
  igTextUnformatted(tally.cstring, nil)
  marks.mark("output.tally " & tally)

proc optBox(label: cstring; on: var bool; help: string): bool =
  ## Draws the tick; true when the user changed it.
  discard igTableNextColumn()
  result = igCheckbox(label, addr on)
  if help.len > 0: tip(help)

proc drawOptions(ui: var OutputUi; st: AppState; t: Theme; marks: var Marks;
    outp: var OutputOutput) =
  var keys = ""
  let pk = st.findPanel(MainPanel)
  if pk >= 0 and st.panels[pk].layers.len > 0:
    keys = sortWords(st.panels[pk].layers[0].order)
  let flags = ImGui_TableFlags_SizingStretchSame.cint
  if not igBeginTable("##apply", 2, flags, ImVec2_c(x: 0, y: 0), 0): return
  igTableSetupColumn("##l", ImGui_TableColumnFlags_WidthStretch.cint, 1, ImGuiID(0))
  igTableSetupColumn("##r", ImGui_TableColumnFlags_WidthStretch.cint, 1, ImGuiID(1))
  template tickBox(label: string; field, help: untyped) =
    var on = ui.book.field
    if optBox(label.cstring, on, help): post(outp, OutputPatch(field: some(on)))
  igTableNextRow(0, 0)
  tickBox(OptReversals, reversals, "")
  tickBox(OptKilled, dropKilled, "")
  igTableNextRow(0, 0)
  tickBox(OptFilters, ownFilters, "")
  discard optBox(OptProcessing.cstring, ui.processingOn, ProcessingTip)
  marks.markRect("output.processing.tick", igGetItemRectMin(), igGetItemRectMax())
  marks.mark("output.processing " & (if ui.processingOn: "on" else: "off"))
  igTableNextRow(0, 0)
  tickBox(OptShifts, shifts, "")
  tickBox(OptSort, sortOn, sortTip(keys))
  igTableNextRow(0, 0)
  tickBox(KeepOwnPositions, keepOwn, KeepOwnTip)
  let sweep = chosenSweep(st)
  discard igTableNextColumn()
  igBeginDisabled(sweep.why.len > 0)
  var corr = ui.book.correlate and sweep.why.len == 0
  if igCheckbox(OptCorrelated.cstring, addr corr):
    post(outp, OutputPatch(correlate: some(corr)))
  igEndDisabled()
  tip(if sweep.why.len > 0: sweep.why
      elif sweep.pilot.isSome: CorrelatedPilotTip
      else: CorrelatedTip)
  marks.mark(if sweep.why.len > 0: "output.correlate.disabled" else: "output.correlate")
  if corr: flagMark(marks, "output.correlate.on")
  igEndTable()
  var plot = Processing()
  if ui.processingOn and pk >= 0 and st.panels[pk].layers.len > 0:
    plot = st.panels[pk].layers[0].processing
  if ui.processingOn:
    let said = processingSentence(plot)
    igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlWarning]))
    igPushTextWrapPos(0)
    igTextUnformatted(said.cstring, nil)
    igPopTextWrapPos()
    igPopStyleColor(1)
    marks.mark("output.processing.says " & said)
  let ruled = rulesSentence(st.traceRules, ui.book.dropKilled, ui.book.reversals,
    ui.book.ownFilters, exclusionsWritten(ui.processingOn, plot))
  if ruled.len > 0:
    igPushTextWrapPos(0)
    igTextUnformatted(ruled.cstring, nil)
    igPopTextWrapPos()
    marks.mark("output.rules.says " & ruled)

proc activityLine(ui: OutputUi; phase: string): string =
  ## The progress line: the current state, never the results summary.
  if ui.listing: return Listing
  if ui.running:
    if phase.len > 0: return "Writing " & phase
    return Writing
  if ui.stopped: return Stopped
  if ui.checking: return Checking
  if ui.listFailed.len > 0 and not ui.haveList: return ui.listFailed
  if not ui.haveResult and ui.status.len > 0 and ui.status != Ready and
      ui.status != Listing: return ui.status
  ""

proc drawRun(ui: var OutputUi; st: AppState; phase: string; marks: var Marks;
    outp: var OutputOutput) =
  let right = lineRight()
  if ui.running:
    if igButton(StopButton.cstring, ImVec2_c(x: 0, y: 0)) and ui.runJob != NoJob:
      outp.commands.add Command(kind: ckCancelJob, job: ui.runJob)
      marks.mark("output.cancelAsked")
    marks.mark("output.stop")
  else:
    igBeginDisabled(not ui.canRun)
    if igButton(RunButton.cstring, ImVec2_c(x: 0, y: 0)): ui.submitRun(st)
    igEndDisabled()
    if ui.canRun: marks.mark("output.run")
    else: marks.mark("output.run.disabled")
    let why = runWhy(ui.tickedCount, ui.dest)
    if why.len > 0:
      tip(why)
      marks.mark("output.run.why " & why)
    else:
      tip(RunTip)
  let line = ui.activityLine(phase)
  if line.len > 0:
    sameLineIfFits(right, textWidth(line) + 4)
    igTextUnformatted(line.cstring, nil)
    marks.mark("output.state " & line)

func takesWidth(kind: NamePartKind): bool =
  kind notin {npStem, npText, npTime, npSensorSerial, npVendor}

proc padOf(buf: openArray[char]): int =
  let text = bufText(buf).strip
  if text.len == 0: return 0
  try: parseInt(text)
  except ValueError: -1

proc closeKind(ui: var OutputUi)

proc loadEditor(ui: var OutputUi) =
  ui.closeKind()
  ui.draft = OutputPattern(separator: nsDot, parts: @[NamePart(kind: npStem)])
  setBuf(ui.labelBuf, "")
  for i in 0 ..< ui.widthBuf.len:
    setBuf(ui.widthBuf[i], "0")
    setBuf(ui.textBuf[i], "")

proc swapPart(ui: var OutputUi; a, b: int) =
  swap(ui.draft.parts[a], ui.draft.parts[b])
  swap(ui.widthBuf[a], ui.widthBuf[b])
  swap(ui.textBuf[a], ui.textBuf[b])
  ui.closeKind()

proc dropPart(ui: var OutputUi; i: int) =
  ui.closeKind()
  ui.draft.parts.delete(i)
  for j in i ..< ui.widthBuf.high:
    ui.widthBuf[j] = ui.widthBuf[j + 1]
    ui.textBuf[j] = ui.textBuf[j + 1]
  setBuf(ui.widthBuf[^1], "0")
  setBuf(ui.textBuf[^1], "")

func nameExt(format: OutputFormat): string =
  if format == ofSegy: ".sgy" else: ".sgd"

func previewValues(): NameValues =
  ## Placeholders that show a pattern's shape. Not read from a file.
  result[npStem] = NameValue(state: nvText, text: "file")
  result[npSrcLine] = NameValue(state: nvNumber, number: 12)
  result[npRcvLine] = NameValue(state: nvNumber, number: 12)
  result[npSigLine] = NameValue(state: nvNumber, number: 12)
  result[npSrcPoint] = NameValue(state: nvNumber, number: 1034.5)
  result[npRcvPoint] = NameValue(state: nvNumber, number: 1034.5)
  result[npSigStation] = NameValue(state: nvNumber, number: 1034.5)
  result[npRecord] = NameValue(state: nvNumber, number: 7)
  result[npFileNumber] = NameValue(state: nvInt, intValue: 7)
  result[npShotId] = NameValue(state: nvInt, intValue: 7)
  result[npSrcIndex] = NameValue(state: nvInt, intValue: 1)
  result[npRcvIndex] = NameValue(state: nvInt, intValue: 1)
  result[npSystemSerial] = NameValue(state: nvInt, intValue: 4521)
  result[npController] = NameValue(state: nvInt, intValue: 1)
  result[npVibrator] = NameValue(state: nvInt, intValue: 1)
  result[npSweepId] = NameValue(state: nvInt, intValue: 1)
  result[npSensorSerial] = NameValue(state: nvText, text: "S1042")
  result[npTime] = NameValue(state: nvTimeUs, timeUs: 1_718_454_645_000_000'i64,
    wholeSeconds: true)

proc editorWhy(ui: OutputUi; st: AppState): string =
  if not st.inProject: return NeedProjectPatterns
  if st.project.readOnly: return ReadOnlyPatterns
  patternProblem(ui.draft)

proc closeKind(ui: var OutputUi) =
  ui.kindOpen = false
  ui.kindTries = 0

proc kindBox(word: string; width: float32; open: bool): bool =
  ## A combo frame. The list itself is not opened here: a table cell would clip it.
  let style = igGetStyle()
  let pos = igGetCursorScreenPos()
  let h = igGetFrameHeight()
  result = igInvisibleButton("##kind", ImVec2_c(x: width, y: h), 0)
  let hot = open or igIsItemHovered(0)
  let frame = igGetColorU32_Col((if hot: ImGui_Col_FrameBgHovered else: ImGui_Col_FrameBg).cint, 1)
  let btn = igGetColorU32_Col((if hot: ImGui_Col_ButtonHovered else: ImGui_Col_Button).cint, 1)
  let ink = igGetColorU32_Col(ImGui_Col_Text.cint, 1)
  let dl = igGetWindowDrawList()
  let split = pos.x + max(0'f32, width - h)
  let far = ImVec2_c(x: pos.x + width, y: pos.y + h)
  ImDrawList_AddRectFilled(dl, pos, ImVec2_c(x: split, y: far.y), frame, style.FrameRounding,
    ImDrawFlags_RoundCornersLeft.cint)
  ImDrawList_AddRectFilled(dl, ImVec2_c(x: split, y: pos.y), far, btn, style.FrameRounding,
    ImDrawFlags_RoundCornersRight.cint)
  if style.FrameBorderSize > 0:
    ImDrawList_AddRect(dl, pos, far, igGetColorU32_Col(ImGui_Col_Border.cint, 1),
      style.FrameRounding, style.FrameBorderSize, 0)
  igRenderArrow(dl, ImVec2_c(x: split + style.FramePadding.y, y: pos.y + style.FramePadding.y),
    ink, ImGui_Dir_Down, 1)
  let pad = style.FramePadding
  igRenderTextClipped(ImVec2_c(x: pos.x + pad.x, y: pos.y + pad.y), ImVec2_c(x: split, y: far.y),
    word.cstring, nil, nil, ImVec2_c(x: 0, y: 0), nil)

proc placeKindList(ui: OutputUi) =
  ## Explicit size so the first frame is already hittable, on the main window.
  let vp = igGetMainViewport()
  let style = igGetStyle()
  let n = float32(ord(NamePartKind.high) + 1)
  let h = n * igGetFrameHeight() + style.WindowPadding.y * 2
  var widest = textWidth("Receiver index")
  for k in NamePartKind: widest = max(widest, textWidth(partLabel(k)))
  let w = max(ui.kindWidth, widest + style.WindowPadding.x * 2)
  let x = max(vp.WorkPos.x, min(ui.kindAnchor.x, vp.WorkPos.x + vp.WorkSize.x - w))
  let y = max(vp.WorkPos.y, min(ui.kindAnchor.y, vp.WorkPos.y + vp.WorkSize.y - h))
  igSetNextWindowPos(ImVec2_c(x: x, y: y), ImGui_Cond_Always.cint, ImVec2_c(x: 0, y: 0))
  igSetNextWindowSize(ImVec2_c(x: w, y: h), ImGui_Cond_Always.cint)
  igSetNextWindowViewport(vp.ID)

proc drawKindList(ui: var OutputUi; marks: var Marks) =
  ## The kind list, after the parts table so a cell clip cannot hide it.
  const id = "##output.kindlist"
  if not ui.kindOpen: return
  if ui.kindRow < 0 or ui.kindRow >= ui.draft.parts.len:
    ui.closeKind()
    return
  if not igIsPopupOpen_Str(id, 0):
    if ui.kindTries <= 0:
      ui.closeKind()
      return
    igOpenPopup_Str(id, 0)
  ui.placeKindList()
  if not igBeginPopup(id, 0):
    if ui.kindTries > 0: dec ui.kindTries
    else: ui.closeKind()
    return
  ui.kindTries = 0
  let kind = ui.draft.parts[ui.kindRow].kind
  let pop = igGetCurrentWindow()
  for k in NamePartKind:
    let word = partWord(k)
    if igSelectable_Bool((partLabel(k) & "##k").cstring, k == kind, 0, ImVec2_c(x: 0, y: 0)):
      ui.draft.parts[ui.kindRow].kind = k
      ui.closeKind()
      igCloseCurrentPopup()
    marks.mark("output.part " & $ui.kindRow & ".item " & word)
    if partNote(k).len > 0:
      marks.mark("output.part " & $ui.kindRow & ".note " & word & " " & partNote(k))
  igEndPopup()
  # A popup that hangs out of its pane is marked hidden every other frame, so a
  # click on a visible row misses. Leave it hittable for the next frame.
  if pop != nil:
    pop.Hidden = false
    pop.HiddenFramesCanSkipItems = 0
    pop.HiddenFramesCannotSkipItems = 0
    pop.HiddenFramesForRenderOnly = 0

proc beginParts(marks: var Marks): bool =
  ## Fixed columns so every part's kind, value and buttons share a row.
  let flags = ImGui_TableFlags_SizingFixedFit.cint or ImGui_TableFlags_NoHostExtendX.cint or
    ImGui_TableFlags_PadOuterX.cint
  if not igBeginTable("##parts", 5, flags, ImVec2_c(x: 0, y: 0), 0): return false
  igTableSetupColumn("##kind", ImGui_TableColumnFlags_WidthFixed.cint, 0, ImGuiID(0))
  igTableSetupColumn(LeastDigits.cstring, ImGui_TableColumnFlags_WidthFixed.cint, 0, ImGuiID(0))
  igTableSetupColumn("##up", ImGui_TableColumnFlags_WidthFixed.cint, 0, ImGuiID(0))
  igTableSetupColumn("##down", ImGui_TableColumnFlags_WidthFixed.cint, 0, ImGuiID(0))
  igTableSetupColumn("##remove", ImGui_TableColumnFlags_WidthFixed.cint, 0, ImGuiID(0))
  igTableNextRow(ImGui_TableRowFlags_Headers.cint, 0)
  if igTableSetColumnIndex(1):
    igTableHeader(LeastDigits.cstring)
    marks.mark("output.pattern.leastdigits")
  true

proc partButton(label: cstring): bool =
  ## A small button whose top lines up with the kind box. ImGui's own small
  ## button sits on the text baseline, a few pixels below that row.
  let style = igGetStyle()
  let pad = style.FramePadding.y
  style.FramePadding.y = 0
  result = igButtonEx(label, ImVec2_c(x: 0, y: 0), 0)
  style.FramePadding.y = pad

proc drawPartRow(ui: var OutputUi; i: int; marks: var Marks): int =
  ## 1 up, 2 down, 3 remove, else 0. One table row: kind, value, buttons.
  igPushID_Int(cint(i))
  igTableNextRow(0, 0)
  discard igTableNextColumn()
  let kind = ui.draft.parts[i].kind
  let width = textWidth("Receiver index") + igGetFrameHeight()
  let open = ui.kindOpen and ui.kindRow == i
  if kindBox(partWord(kind), width, open):
    if open: ui.closeKind()
    else:
      ui.kindOpen = true
      ui.kindRow = i
      ui.kindTries = 2
  if ui.kindOpen and ui.kindRow == i:
    ui.kindAnchor = ImVec2_c(x: igGetItemRectMin().x, y: igGetItemRectMax().y)
    ui.kindWidth = width
  marks.mark("output.part " & $i & ".kind")
  discard igTableNextColumn()
  if takesWidth(kind):
    if bufText(ui.widthBuf[i]).len == 0: setBuf(ui.widthBuf[i], "0")
    igSetNextItemWidth(igGetFontSize() * 3)
    discard igInputText("##width", cast[cstring](addr ui.widthBuf[i][0]),
      csize_t(ui.widthBuf[i].len), 0, nil, nil)
    marks.mark("output.part " & $i & ".width")
    marks.mark("output.part " & $i & ".width " & bufText(ui.widthBuf[i]))
    tip(WidthTip)
    ui.draft.parts[i].pad = padOf(ui.widthBuf[i])
  elif kind in {npText, npVendor}:
    igSetNextItemWidth(igGetFontSize() * 8)
    discard igInputText("##text", cast[cstring](addr ui.textBuf[i][0]),
      csize_t(ui.textBuf[i].len), 0, nil, nil)
    marks.mark("output.part " & $i & (if kind == npVendor: ".vendor" else: ".text"))
    if kind == npVendor: tip(VendorPartTip)
    ui.draft.parts[i].text = bufText(ui.textBuf[i])
  discard igTableNextColumn()
  igBeginDisabled(i == 0)
  if partButton(UpPart.cstring): result = 1
  igEndDisabled()
  marks.mark("output.part " & $i & ".up")
  discard igTableNextColumn()
  igBeginDisabled(i == ui.draft.parts.high)
  if partButton(DownPart.cstring): result = 2
  igEndDisabled()
  marks.mark("output.part " & $i & ".down")
  discard igTableNextColumn()
  if partButton(RemovePart.cstring): result = 3
  marks.mark("output.part " & $i & ".remove")
  igPopID()

proc vendorPreview(ui: var OutputUi; st: AppState): bool =
  ## Whether `ui.vendor.values` are the example's vendor values read from the shown file, as
  ## the output run reads them. They come from a job (never read here); the decision is
  ## `vendorPreviewStep`.
  let fields = vendorFieldsOf(ui.draft)
  let i = st.shownFile(st.findPanel(MainPanel))
  var key = ""
  if fields.len > 0 and i >= 0 and st.sessions[i].filePtr != nil:
    let path = $(st.sessions[i].path)
    key = vendorPreviewKey(path, int(st.sessions[i].id), ui.book.dropKilled,
      st.editsAt(path).revision + (st.rulesRevision shl 32), fields, vendorStamp())
  case ui.vendor.vendorPreviewStep(st.jobs, key)
  of vsUse: return true
  of vsSample: return false
  of vsSubmit:
    let path = $(st.sessions[i].path)
    let job = st.jobs.submit(vendorPreviewSpec(extractFilename(path), path),
      vendorPreviewWork(st.sessions[i].filePtr, st.sessions[i].signature, st.editsAt(path),
      ui.book.dropKilled, fields, currentVendors(), key, addr ui.vendor.sink[],
      st.traceRules))
    st.holdRef(job, ui.vendor.sink)
    ui.vendor.started job
    return false

proc drawEditor(ui: var OutputUi; st: AppState; marks: var Marks; outp: var OutputOutput) =
  igSeparator()
  igTextUnformatted("File name pattern", nil)
  marks.mark("output.editor")
  let hintW = textWidth(PatternNameHint) + igGetStyle().FramePadding.x * 2 + 8
  igSetNextItemWidth(min(max(igGetFontSize() * 12, hintW), igGetContentRegionAvail().x))
  discard igInputTextWithHint("##label", PatternNameHint.cstring,
    cast[cstring](addr ui.labelBuf[0]), csize_t(ui.labelBuf.len), 0, nil, nil)
  ui.draft.name = bufText(ui.labelBuf)
  marks.mark("output.pattern.label")
  marks.mark("output.pattern.hint")
  if ui.draft.name.len > 0: marks.mark("output.pattern.label " & ui.draft.name)
  igTextUnformatted(SeparatorLabel.cstring, nil)
  marks.mark("output.pattern.separator")
  for sep in NameSeparator:
    igSameLine(0, -1)
    let choice = separatorChoice($sep)
    let on = ui.draft.separator == sep
    if igRadioButton_Bool(choice.cstring, on): ui.draft.separator = sep
    let mark = "output.pattern.sep " & $sep
    marks.mark(mark)
    if on: marks.mark(mark & ".on")
    marks.mark("output.pattern.sepchoice " & choice)
  igNewLine()
  var act = 0
  var at = 0
  if beginParts(marks):
    for i in 0 ..< ui.draft.parts.len:
      let one = ui.drawPartRow(i, marks)
      if one != 0:
        act = one
        at = i
    igEndTable()
  if act == 1 and at > 0: ui.swapPart(at, at - 1)
  elif act == 2 and at < ui.draft.parts.high: ui.swapPart(at, at + 1)
  elif act == 3: ui.dropPart(at)
  ui.drawKindList(marks)
  var sample: seq[VendorFieldValue] = @[]
  if ui.vendorPreview(st):
    sample = ui.vendor.values
  else:
    for name in vendorFieldsOf(ui.draft):
      sample.add VendorFieldValue(name: name, value: NameValue(state: nvInt, intValue: 42))
  let shown = render(ui.draft, previewValues(), nameExt(ui.format), sample)
  igTextUnformatted(ExampleLabel.cstring, nil)
  marks.mark("output.pattern.example")
  igSameLine(0, -1)
  if shown.problem.len > 0:
    igTextUnformatted(shown.problem.cstring, nil)
    marks.mark("output.preview.problem " & shown.problem)
  else:
    igTextUnformatted(shown.name.cstring, nil)
    marks.mark("output.pattern.preview " & shown.name)
  igBeginDisabled(ui.draft.parts.len >= MaxPatternParts)
  if igButton(AddPart.cstring, ImVec2_c(x: 0, y: 0)):
    ui.draft.parts.add NamePart(kind: npStem)
    let i = ui.draft.parts.high
    setBuf(ui.widthBuf[i], "0")
    setBuf(ui.textBuf[i], "")
  igEndDisabled()
  marks.mark("output.pattern.add")
  let why = ui.editorWhy(st)
  igBeginDisabled(why.len > 0)
  if igButton(SavePattern.cstring, ImVec2_c(x: 0, y: 0)):
    outp.commands.add Command(kind: ckNamePattern, patternAction: npaSave,
      namePattern: ui.draft)
  igEndDisabled()
  marks.mark("output.pattern.save")
  if why.len > 0:
    tip(why)
    marks.mark("output.pattern.save.dim " & why)
  igSameLine(0, -1)
  if igButton(DeletePattern.cstring, ImVec2_c(x: 0, y: 0)):
    outp.commands.add Command(kind: ckNamePattern, patternAction: npaDelete,
      namePattern: OutputPattern(name: ui.draft.name))
  marks.mark("output.pattern.delete")
  if why.len > 0:
    igPushTextWrapPos(0)
    igTextUnformatted(why.cstring, nil)
    igPopTextWrapPos()
    marks.mark("output.pattern.problem " & why)

proc drawNames(ui: var OutputUi; st: AppState; marks: var Marks; outp: var OutputOutput) =
  igSeparator()
  igTextUnformatted(FileNamesLabel.cstring, nil)
  let chosen = if st.inProject: st.outputPatternInEffect else: ""
  let shown = if chosen.len == 0: AsSourceFile else: chosen
  igSetNextItemWidth(-1)
  let open = igBeginCombo("##output.names", shown.cstring, 0)
  if not open:
    marks.mark("output.names")
    marks.mark("output.names " & shown)
  else:
    marks.mark("output.names.open")
    if st.inProject:
      for p in st.outputPatternsInEffect:
        if igSelectable_Bool((p.name & "##pat").cstring, p.name == chosen, 0,
            ImVec2_c(x: 0, y: 0)):
          outp.commands.add Command(kind: ckNamePattern, patternAction: npaChoose,
            namePattern: OutputPattern(name: p.name))
        marks.mark("output.names.item " & p.name)
    if igSelectable_Bool((AsSourceFile & "##src").cstring, chosen.len == 0, 0,
        ImVec2_c(x: 0, y: 0)):
      outp.commands.add Command(kind: ckNamePattern, patternAction: npaChoose,
        namePattern: OutputPattern())
    marks.mark("output.names.item " & AsSourceFile)
    igEndCombo()
  if igButton(EditNames.cstring, ImVec2_c(x: 0, y: 0)):
    if not ui.editing: ui.loadEditor()
    ui.editing = not ui.editing
    if not ui.editing: ui.closeKind()
  marks.mark("output.names.edit")
  if ui.editing: ui.drawEditor(st, marks, outp)
  elif ui.kindOpen: ui.closeKind()

proc drawRevision(ui: var OutputUi; st: AppState; marks: var Marks;
    outp: var OutputOutput) =
  if not ui.revisionKnown:
    ui.segyRevision = st.settings.output.segyRevision
    ui.segdRevision = st.settings.output.segdRevision
    ui.revisionKnown = true
  let kinds = ui.sourceKinds
  let choices = revisionChoices(ui.format, kinds)
  let shown = ui.revisionFor(choices)
  igTextUnformatted(RevisionLabel.cstring, nil)
  igSameLine(0, -1)
  igSetNextItemWidth(igGetFontSize() * 12)
  var picked = shown
  if igBeginCombo("##output.revision", shown.revisionLabel.cstring, 0):
    for v in choices:
      if igSelectable_Bool(v.revisionLabel.cstring, v == shown, 0, ImVec2_c(x: 0, y: 0)):
        picked = v
      marks.mark("output.revision.entry " & v.revisionLabel)
    igEndCombo()
  marks.mark("output.revision")
  marks.mark("output.revision " & shown.revisionLabel)
  tip(if ui.format == ofSegy: RevisionSegyTip else: RevisionSegdTip)
  if picked != shown:
    # only a pick is remembered, for the format it was made in
    var s = st.settings
    if ui.format == ofSegy:
      ui.segyRevision = picked
      s.output.segyRevision = picked
    else:
      ui.segdRevision = picked
      s.output.segdRevision = picked
    outp.commands.add Command(kind: ckSettings, settings: s)
  if kinds.len > 1:
    igPushTextWrapPos(0)
    igTextUnformatted(RevisionMixedNote.cstring, nil)
    igPopTextWrapPos()
    marks.mark("output.revision.mixed")

func textWhy(st: AppState): string =
  ## Why templates cannot be kept now; "" when they can.
  if not st.inProject: TextNeedProject
  elif st.project.readOnly: TextReadOnly
  else: ""

proc chosenTextOf(st: AppState): Option[OutputText] =
  if st.inProject: chosenText(st.outputTextsInEffect, st.outputTextInEffect)
  else: none(OutputText)

proc closeText(ui: var OutputUi) =
  ## The editor is closed: an import still running no longer has anywhere to land.
  ui.textOpen = false
  inc ui.importGen

proc loadText(ui: var OutputUi; e: TextEdit) =
  ui.textEdit = e
  setBuf(ui.linesBuf, e.text)
  setBuf(ui.textNameBuf, e.name)
  ui.textCursor = -1
  ui.textOpen = true
  inc ui.importGen
  ui.textArm = true
  ui.textKey = ""
  ui.textFile = ""
  ui.textFilled = false
  ui.importSay = ""
  ui.haveUndo = false

proc drawTextRow(ui: var OutputUi; st: AppState; marks: var Marks; outp: var OutputOutput) =
  ## The SEG-Y text header: the project's template in use, and the button
  ## that opens the editor.
  let why = textWhy(st)
  let chosen = chosenTextOf(st)
  let shown = if chosen.isSome: chosen.get.name else: TextAsSource
  igTextUnformatted(TextRowLabel.cstring, nil)
  igSameLine(0, -1)
  igBeginDisabled(why.len > 0)
  let style = igGetStyle()
  let room = igGetContentRegionAvail().x - textWidth(TextEditButton) -
    style.FramePadding.x * 2 - style.ItemSpacing.x
  igSetNextItemWidth(max(igGetFontSize() * 8, min(room, textWidth(TextAsSource) +
    style.FramePadding.x * 2 + igGetFrameHeight())))
  let open = igBeginCombo("##output.text", shown.cstring, 0)
  if not open:
    marks.mark("output.text")
    marks.mark("output.text " & shown)
  else:
    marks.mark("output.text.open")
    if st.inProject:
      for tp in st.outputTextsInEffect:
        if igSelectable_Bool((tp.name & "##txt").cstring, chosen.isSome and
            tp.name == chosen.get.name, 0, ImVec2_c(x: 0, y: 0)):
          outp.commands.add Command(kind: ckOutputText, textAction: otaChoose,
            textTemplate: OutputText(name: tp.name))
        marks.mark("output.text.item " & tp.name)
    if igSelectable_Bool((TextAsSource & "##src").cstring, chosen.isNone, 0,
        ImVec2_c(x: 0, y: 0)):
      outp.commands.add Command(kind: ckOutputText, textAction: otaChoose,
        textTemplate: OutputText())
    marks.mark("output.text.item " & TextAsSource)
    igEndCombo()
  igEndDisabled()
  tip(if why.len > 0: why else: TextRowTip)
  igSameLine(0, -1)
  igBeginDisabled(why.len > 0)
  if igButton((TextEditButton & "##text").cstring, ImVec2_c(x: 0, y: 0)):
    if ui.textOpen: ui.closeText()
    elif chosen.isSome: ui.loadText(initTextEdit(chosen.get))
    else: ui.loadText(initTextEdit())
  igEndDisabled()
  marks.mark("output.text.edit")
  tip(if why.len > 0: why else: TextEditTip)
  if why.len > 0: marks.mark("output.text.dim " & why)

proc valuesWork(fp: ptr SeismicFile; path: string; facts: SignatureFacts; edits: FileEdits;
    e: TextEdit; note: ptr ValuesNoteObj; gen: int): JobWork {.jobMaker.} =
  ## Reads the shown file's keys on a job, never on the UI thread.
  result = proc (ctx: JobContext) {.gcsafe.} =
    {.cast(gcsafe).}:
      let got = valuesOfFile(fp[], path, facts, edits, e)
      note.ok = got.ok
      note.values = got.values
      note.why = got.why
      note.gen = gen

proc refreshPreview(ui: var OutputUi; st: AppState) =
  ## The values the preview is filled in from: sample values until a job has
  ## read the shown file's keys (already in memory), then that file's. Asked
  ## again when another file is shown or the template asks for more.
  if ui.valuesJob != NoJob:
    let info = st.jobs.info(ui.valuesJob)
    if info.isSome and info.get.state in {jsQueued, jsRunning}: return
    if info.isSome and info.get.state == jsDone and ui.valuesNote.gen == ui.valuesGen:
      ui.textFilled = ui.valuesNote.ok
      if ui.textFilled: ui.textValues = ui.valuesNote.values
      ui.textWhy = ui.valuesNote.why
    ui.valuesJob = NoJob
  let i = st.shownFile(st.findPanel(MainPanel))
  let path = if i >= 0: $(st.sessions[i].path) else: ""
  let key = path & (if npSensorSerial in ui.textEdit.wantedParts: "\0sensor" else: "") &
    "\0" & ui.textEdit.toTemplate.vendorFieldsOf.join("\0")
  if key == ui.textKey: return
  ui.textKey = key
  ui.textFile = path
  ui.textFilled = false
  ui.textWhy = PreviewSample
  if i < 0: return
  let fp = st.sessions[i].filePtr
  if fp == nil: return
  inc ui.valuesGen
  ui.valuesNote = ValuesNote(gen: -1)
  ui.textWhy = PreviewReading
  ui.valuesJob = st.jobs.submit(JobSpec(title: PreviewTitle, lane: jlBackground,
    reads: @[path]), valuesWork(fp, path, st.sessions[i].signature, st.editsAt(path),
    ui.textEdit, addr ui.valuesNote[], ui.valuesGen))
  st.holdRef(ui.valuesJob, ui.valuesNote)

proc watchCursor(data: ptr ImGuiInputTextCallbackData): cint {.cdecl, raises: [].} =
  ## Keeps where the cursor of the lines box is, for the token that is put in.
  if data != nil and data.UserData != nil:
    cast[ptr cint](data.UserData)[] = data.CursorPos
  0

proc wrappedIn(text: string; colour: Rgba) =
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(colour))
  igPushTextWrapPos(0)
  igTextUnformatted(text.cstring, nil)
  igPopTextWrapPos()
  igPopStyleColor(1)

proc drawTextEditor(ui: var OutputUi; st: AppState; fonts: Fonts; t: Theme;
    marks: var Marks; outp: var OutputOutput) =
  ## A window of its own: name, character set, the lines, tokens, a preview
  ## for the file shown, problems, and Save, Save as new, Delete and Cancel.
  ## A change is a `ckOutputText` command.
  if not ui.textOpen: return
  let vp = igGetMainViewport()
  igSetNextWindowPos(ImVec2_c(x: vp.WorkPos.x + igGetFontSize() * 6,
    y: vp.WorkPos.y + igGetFontSize() * 3), ImGui_Cond_FirstUseEver.cint, ImVec2_c(x: 0, y: 0))
  igSetNextWindowSize(ImVec2_c(x: igGetFontSize() * 48, y: igGetFontSize() * 44),
    ImGui_Cond_FirstUseEver.cint)
  if ui.textArm:
    igSetNextWindowFocus()
    ui.textArm = false
  var open = true
  var save, saveNew, drop, cancel = false
  if igBegin(TextWindowTitle.cstring, addr open, ImGui_WindowFlags_NoDocking.cint):
    marks.markWindow("output.text.window")
    let focused = igIsWindowFocused(ImGui_FocusedFlags_RootAndChildWindows.cint)
    igSetNextItemWidth(min(max(igGetFontSize() * 14, textWidth(TextNameHint) +
      igGetStyle().FramePadding.x * 2 + 8), igGetContentRegionAvail().x))
    discard igInputTextWithHint("##text.name", TextNameHint.cstring,
      cast[cstring](addr ui.textNameBuf[0]), csize_t(ui.textNameBuf.len), 0, nil, nil)
    ui.textEdit.name = bufText(ui.textNameBuf)
    marks.mark("output.text.name")
    if ui.textEdit.name.len > 0: marks.mark("output.text.name " & ui.textEdit.name)
    tip(TextNameTip)
    igTextUnformatted(CharsetLabel.cstring, nil)
    for enc in [teEbcdic, teAscii]:
      igSameLine(0, -1)
      let word = charsetWord(enc)
      if igRadioButton_Bool(word.cstring, ui.textEdit.encoding == enc):
        ui.textEdit.encoding = enc
      marks.mark("output.text.charset " & word)
      if ui.textEdit.encoding == enc: marks.mark("output.text.charset " & word & ".on")
      tip(CharsetTip)
    fonts.withFont(frMono, 0):
      let wide = igCalcTextSize(repeat('0', MaxTextLine).cstring, nil, false, -1).x
      let pad = igGetStyle().FramePadding.x
      igSetCursorPosX(igGetCursorPosX() + pad)
      igTextUnformatted(columnRuler().cstring, nil)
      marks.mark("output.text.ruler")
      igSetNextItemWidth(wide + pad * 2 + igGetStyle().ScrollbarSize)
      let h = igGetTextLineHeight() * 14 + igGetStyle().FramePadding.y * 2
      let flags = ImGui_InputTextFlags_CallbackAlways.cint
      discard igInputTextMultiline("##text.lines", cast[cstring](addr ui.linesBuf[0]),
        csize_t(ui.linesBuf.len), ImVec2_c(x: wide + pad * 2 + igGetStyle().ScrollbarSize,
        y: h), flags, watchCursor, addr ui.textCursor)
      marks.mark("output.text.lines")
    ui.textEdit.text = bufText(ui.linesBuf)
    tip(LinesTip)
    igTextUnformatted(ui.textEdit.lengthNote.cstring, nil)
    marks.mark("output.text.count " & ui.textEdit.lengthNote)
    igSetNextItemWidth(igGetFontSize() * 14)
    if igBeginCombo("##text.token", InsertToken.cstring, 0):
      for info in TextTokens:
        let label = tokenLabel(info) & "  " & info.about
        if igSelectable_Bool((label & "##tok").cstring, false, 0, ImVec2_c(x: 0, y: 0)):
          let at = ui.textEdit.insertToken(info.word, int(ui.textCursor))
          ui.textCursor = cint(at)
          setBuf(ui.linesBuf, ui.textEdit.text)
        marks.mark("output.text.token " & info.word)
      igEndCombo()
    marks.mark("output.text.insert")
    tip(InsertTip)
    igSameLine(0, -1)
    if igButton((ImportButton & "##text").cstring, ImVec2_c(x: 0, y: 0)):
      ui.askText = true
      ui.askTextGen = ui.importGen
      outp.askAt = ui.source
    marks.mark("output.text.import")
    tip(ImportTip)
    if ui.haveUndo:
      igSameLine(0, -1)
      if igButton((UndoImportButton & "##text").cstring, ImVec2_c(x: 0, y: 0)):
        ui.textEdit.text = ui.importUndo
        setBuf(ui.linesBuf, ui.importUndo)
        ui.textCursor = -1
        ui.haveUndo = false
        ui.importSay = ""
      marks.mark("output.text.import.undo")
      tip(UndoImportTip)
    if ui.importSay.len > 0:
      wrappedIn(ui.importSay, t.roles[rlInfo])
      marks.mark("output.text.import.note " & ui.importSay)
    ui.refreshPreview(st)
    let values = if ui.textFilled: ui.textValues else: sampleValues(nowUs())
    let shown = previewOf(ui.textEdit, values, not ui.textFilled)
    igSeparator()
    igTextUnformatted(PreviewLabel.cstring, nil)
    igSameLine(0, -1)
    let sourceName = if ui.textFilled: extractFilename(ui.textFile) else: ui.textWhy
    igTextUnformatted(("for " & sourceName).cstring, nil)
    marks.mark("output.text.previewfor " & sourceName)
    if igBeginChild_Str("##text.preview", ImVec2_c(x: 0, y: igGetTextLineHeight() * 8 +
        igGetStyle().WindowPadding.y * 2), ImGui_ChildFlags_Borders.cint, 0):
      fonts.withFont(frMono, 0):
        for i, line in shown.lines:
          igTextUnformatted((if line.len == 0: " " else: line).cstring, nil)
          marks.mark("output.text.preview " & $i & " " & line)
    igEndChild()
    let problem = ui.textEdit.problem
    if problem.len > 0:
      wrappedIn(problem, t.roles[rlWarning])
      marks.mark("output.text.problem " & problem)
    elif shown.problem.len > 0:
      wrappedIn(shown.problem, t.roles[rlWarning])
      marks.mark("output.text.problem " & shown.problem)
    let why = textWhy(st)
    let names = block:
      var n: seq[string] = @[]
      if st.inProject:
        for tp in st.outputTextsInEffect: n.add tp.name
      n
    let taken = matchingName(names, ui.textEdit.name)
    let saveWhy = if why.len > 0: why else: problem
    igBeginDisabled(saveWhy.len > 0)
    if igButton((SaveButton & "##text").cstring, ImVec2_c(x: 0, y: 0)): save = true
    igEndDisabled()
    marks.mark("output.text.save")
    tip(if saveWhy.len > 0: saveWhy else: SaveTip)
    if saveWhy.len > 0: marks.mark("output.text.save.dim " & saveWhy)
    igSameLine(0, -1)
    let newWhy = if saveWhy.len > 0: saveWhy elif taken: NameTaken else: ""
    igBeginDisabled(newWhy.len > 0)
    if igButton((SaveNewButton & "##text").cstring, ImVec2_c(x: 0, y: 0)): saveNew = true
    igEndDisabled()
    marks.mark("output.text.savenew")
    tip(if newWhy.len > 0: newWhy else: SaveNewTip)
    igSameLine(0, -1)
    let dropWhy = if why.len > 0: why elif not taken: NothingToDelete else: ""
    igBeginDisabled(dropWhy.len > 0)
    if igButton((DeleteButton & "##text").cstring, ImVec2_c(x: 0, y: 0)): drop = true
    igEndDisabled()
    marks.mark("output.text.delete")
    tip(if dropWhy.len > 0: dropWhy else: DeleteTip)
    igSameLine(0, -1)
    if igButton((CancelButton & "##text").cstring, ImVec2_c(x: 0, y: 0)): cancel = true
    marks.mark("output.text.cancel")
    tip(CancelTip)
    if focused:
      if igIsKeyPressed_Bool(ImGui_Key_Escape, false): cancel = true
      elif igIsKeyPressed_Bool(ImGui_Key_Enter, false) and igGetIO_Nil().KeyCtrl and
          saveWhy.len == 0:
        save = true
  igEnd()
  let tpl = ui.textEdit.toTemplate
  if save or saveNew:
    outp.commands.add Command(kind: ckOutputText, textAction: otaSave, textTemplate: tpl)
    outp.commands.add Command(kind: ckOutputText, textAction: otaChoose,
      textTemplate: OutputText(name: tpl.name))
    ui.closeText()
  elif drop:
    outp.commands.add Command(kind: ckOutputText, textAction: otaDelete,
      textTemplate: OutputText(name: tpl.name))
    ui.closeText()
  elif cancel or not open:
    ui.closeText()

func binaryWhy(st: AppState): string =
  ## Why binary header sets cannot be kept now; "" when they can.
  if not st.inProject: BinaryNeedProject
  elif st.project.readOnly: BinaryReadOnly
  else: ""

proc chosenBinaryOf(st: AppState): Option[OutputBinary] =
  if st.inProject: chosenBinary(st.outputBinariesInEffect, st.outputBinaryInEffect)
  else: none(OutputBinary)

proc loadBinary(ui: var OutputUi; e: BinaryEdit) =
  ui.binEdit = e
  setBuf(ui.binNameBuf, e.name)
  setBuf(ui.binFilterBuf, e.filter)
  for i in 0 ..< BinaryFields.len: setBuf(ui.binValueBufs[i], e.values[i])
  ui.binOpen = true
  ui.binArm = true
  ui.binKey = ""
  ui.binFile = ""
  ui.binFilled = false

proc drawBinaryRow(ui: var OutputUi; st: AppState; marks: var Marks; outp: var OutputOutput) =
  ## The SEG-Y binary header: the project's set in use, and the button that
  ## opens the editor.
  let why = binaryWhy(st)
  let chosen = chosenBinaryOf(st)
  let shown = if chosen.isSome: chosen.get.name else: BinaryAsSource
  igTextUnformatted(BinaryRowLabel.cstring, nil)
  igSameLine(0, -1)
  igBeginDisabled(why.len > 0)
  let style = igGetStyle()
  let room = igGetContentRegionAvail().x - textWidth(BinaryEditButton) -
    style.FramePadding.x * 2 - style.ItemSpacing.x
  igSetNextItemWidth(max(igGetFontSize() * 8, min(room, textWidth(BinaryAsSource) +
    style.FramePadding.x * 2 + igGetFrameHeight())))
  let open = igBeginCombo("##output.binary", shown.cstring, 0)
  if not open:
    marks.mark("output.binary")
    marks.mark("output.binary " & shown)
  else:
    marks.mark("output.binary.open")
    if st.inProject:
      for b in st.outputBinariesInEffect:
        if igSelectable_Bool((b.name & "##bin").cstring, chosen.isSome and
            b.name == chosen.get.name, 0, ImVec2_c(x: 0, y: 0)):
          outp.commands.add Command(kind: ckOutputBinary, binaryAction: obaChoose,
            binarySet: OutputBinary(name: b.name))
        marks.mark("output.binary.item " & b.name)
    if igSelectable_Bool((BinaryAsSource & "##src").cstring, chosen.isNone, 0,
        ImVec2_c(x: 0, y: 0)):
      outp.commands.add Command(kind: ckOutputBinary, binaryAction: obaChoose,
        binarySet: OutputBinary())
    marks.mark("output.binary.item " & BinaryAsSource)
    igEndCombo()
  igEndDisabled()
  tip(if why.len > 0: why else: BinaryRowTip)
  igSameLine(0, -1)
  igBeginDisabled(why.len > 0)
  if igButton((BinaryEditButton & "##binary").cstring, ImVec2_c(x: 0, y: 0)):
    if ui.binOpen: ui.binOpen = false
    elif chosen.isSome: ui.loadBinary(initBinaryEdit(chosen.get))
    else: ui.loadBinary(initBinaryEdit())
  igEndDisabled()
  marks.mark("output.binary.edit")
  tip(if why.len > 0: why else: BinaryEditTip)
  if why.len > 0: marks.mark("output.binary.dim " & why)

proc shownWork(fp: ptr SeismicFile; note: ptr ShownNoteObj; gen: int): JobWork {.jobMaker.} =
  ## Reads the shown file's binary header values on a job, never on the UI thread.
  result = proc (ctx: JobContext) {.gcsafe.} =
    {.cast(gcsafe).}:
      let got = shownValues(fp[])
      note.ok = got.ok
      note.values = got.values
      note.gen = gen

proc refreshShown(ui: var OutputUi; st: AppState) =
  ## The values of the file the Seismic window shows, for the editor's
  ## "In the shown file" column: asked again when another file is shown.
  if ui.binJob != NoJob:
    let info = st.jobs.info(ui.binJob)
    if info.isSome and info.get.state in {jsQueued, jsRunning}: return
    if info.isSome and info.get.state == jsDone and ui.binNote.gen == ui.binGen:
      ui.binFilled = ui.binNote.ok
      ui.binValues = ui.binNote.values
      ui.binWhy = if ui.binNote.ok: "" else: BinShownNone
    ui.binJob = NoJob
  let i = st.shownFile(st.findPanel(MainPanel))
  let path = if i >= 0: $(st.sessions[i].path) else: ""
  if path == ui.binKey: return
  ui.binKey = path
  ui.binFile = path
  ui.binFilled = false
  ui.binValues = @[]
  ui.binWhy = BinShownNone
  if i < 0: return
  let fp = st.sessions[i].filePtr
  if fp == nil: return
  inc ui.binGen
  ui.binNote = ShownNote(gen: -1)
  ui.binWhy = BinShownReading
  ui.binJob = st.jobs.submit(JobSpec(title: "Read the shown file's binary header",
    lane: jlBackground, reads: @[path]), shownWork(fp, addr ui.binNote[], ui.binGen))
  st.holdRef(ui.binJob, ui.binNote)

proc drawBinaryEditor(ui: var OutputUi; st: AppState; t: Theme; marks: var Marks;
    outp: var OutputOutput) =
  ## A window of its own: name, a table of every field that can be set with
  ## a value box, the shown file's value and a note, a filter, and Save, Save
  ## as new, Delete and Cancel. A change is a `ckOutputBinary` command.
  if not ui.binOpen: return
  let vp = igGetMainViewport()
  igSetNextWindowPos(ImVec2_c(x: vp.WorkPos.x + igGetFontSize() * 6,
    y: vp.WorkPos.y + igGetFontSize() * 2), ImGui_Cond_FirstUseEver.cint, ImVec2_c(x: 0, y: 0))
  igSetNextWindowSize(ImVec2_c(x: igGetFontSize() * 62, y: igGetFontSize() * 40),
    ImGui_Cond_FirstUseEver.cint)
  if ui.binArm:
    igSetNextWindowFocus()
    ui.binArm = false
  var open = true
  var save, saveNew, drop, cancel = false
  if igBegin(BinaryWindowTitle.cstring, addr open, ImGui_WindowFlags_NoDocking.cint):
    marks.markWindow("output.binary.window")
    let focused = igIsWindowFocused(ImGui_FocusedFlags_RootAndChildWindows.cint)
    igSetNextItemWidth(min(max(igGetFontSize() * 14, textWidth(BinaryNameHint) +
      igGetStyle().FramePadding.x * 2 + 8), igGetContentRegionAvail().x))
    discard igInputTextWithHint("##binary.name", BinaryNameHint.cstring,
      cast[cstring](addr ui.binNameBuf[0]), csize_t(ui.binNameBuf.len), 0, nil, nil)
    ui.binEdit.name = bufText(ui.binNameBuf)
    marks.mark("output.binary.name")
    if ui.binEdit.name.len > 0: marks.mark("output.binary.name " & ui.binEdit.name)
    tip(BinaryNameTip)
    ui.refreshShown(st)
    igSetNextItemWidth(igGetFontSize() * 12)
    discard igInputTextWithHint("##binary.filter", BinaryFilterHint.cstring,
      cast[cstring](addr ui.binFilterBuf[0]), csize_t(ui.binFilterBuf.len), 0, nil, nil)
    ui.binEdit.filter = bufText(ui.binFilterBuf)
    marks.mark("output.binary.filter")
    tip(BinaryFilterTip)
    igSameLine(0, -1)
    discard igCheckbox((BinaryOnlySetLabel & "##binary").cstring, addr ui.binEdit.onlySet)
    marks.mark("output.binary.onlyset")
    if ui.binEdit.onlySet: marks.mark("output.binary.onlyset.on")
    tip(BinaryOnlySetTip)
    let problem = ui.binEdit.problem
    let footer = igGetFrameHeightWithSpacing() * 2 + igGetTextLineHeightWithSpacing() * 2 +
      igGetStyle().ItemSpacing.y * 2
    let tableH = max(igGetTextLineHeightWithSpacing() * 6, igGetContentRegionAvail().y - footer)
    let flags = ImGui_TableFlags_RowBg.cint or ImGui_TableFlags_Borders.cint or
      ImGui_TableFlags_Resizable.cint or ImGui_TableFlags_SizingStretchProp.cint or
      ImGui_TableFlags_ScrollY.cint
    if igBeginTable("##binary.table", 5, flags, ImVec2_c(x: 0, y: tableH), 0):
      let pad = igGetStyle().CellPadding.x * 2 + 8
      igTableSetupColumn(BinColField.cstring, ImGui_TableColumnFlags_WidthStretch.cint, 2.4,
        ImGuiID(0))
      igTableSetupColumn(BinColBytes.cstring, ImGui_TableColumnFlags_WidthFixed.cint,
        textWidth("0000-0000") + pad, ImGuiID(1))
      igTableSetupColumn(BinColValue.cstring, ImGui_TableColumnFlags_WidthFixed.cint,
        igGetFontSize() * 9, ImGuiID(2))
      igTableSetupColumn(BinColShown.cstring, ImGui_TableColumnFlags_WidthStretch.cint, 1.4,
        ImGuiID(3))
      igTableSetupColumn(BinColNote.cstring, ImGui_TableColumnFlags_WidthStretch.cint, 3.2,
        ImGuiID(4))
      igTableSetupScrollFreeze(0, 1)
      igTableHeadersRow()
      for i, f in BinaryFields:
        if ui.binEdit.isShown(i):
          igTableNextRow(0, 0)
          discard igTableNextColumn()
          igTextUnformatted(f.label.cstring, nil)
          marks.mark("output.binary.field " & f.name)
          discard igTableNextColumn()
          igTextUnformatted(bytesLabel(f).cstring, nil)
          discard igTableNextColumn()
          igSetNextItemWidth(-1)
          discard igInputText(("##binary.v" & $i).cstring,
            cast[cstring](addr ui.binValueBufs[i][0]), csize_t(ui.binValueBufs[i].len), 0, nil,
            nil)
          ui.binEdit.values[i] = bufText(ui.binValueBufs[i])
          marks.mark("output.binary.value " & f.name)
          tip(BinaryValueTip)
          discard igTableNextColumn()
          if ui.binFilled and i < ui.binValues.len and ui.binValues[i].len > 0:
            igTextDisabled("%s", ui.binValues[i].cstring)
            marks.mark("output.binary.shown " & f.name & " " & ui.binValues[i])
          discard igTableNextColumn()
          let note = ui.binEdit.fieldNote(i)
          if note.text.len > 0:
            if note.warn:
              igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlWarning]))
              igTextUnformatted(note.text.cstring, nil)
              igPopStyleColor(1)
              marks.mark("output.binary.note " & f.name & " " & note.text)
            else:
              igTextDisabled("%s", note.text.cstring)
      igEndTable()
    marks.mark("output.binary.table")
    if ui.binEdit.shownCount == 0: igTextDisabled("%s", BinNoFieldsShown.cstring)
    igTextUnformatted(ui.binEdit.setNote.cstring, nil)
    marks.mark("output.binary.count " & ui.binEdit.setNote)
    igSameLine(0, -1)
    let shownFor = if ui.binFilled: "In the shown file: " & extractFilename(ui.binFile)
                   else: ui.binWhy
    igTextDisabled("%s", ("  " & shownFor).cstring)
    marks.mark("output.binary.shownfor " & shownFor)
    if problem.len > 0:
      wrappedIn(problem, t.roles[rlWarning])
      marks.mark("output.binary.problem " & problem)
    let why = binaryWhy(st)
    let names = block:
      var n: seq[string] = @[]
      if st.inProject:
        for b in st.outputBinariesInEffect: n.add b.name
      n
    let taken = matchingSet(names, ui.binEdit.name)
    let saveWhy = if why.len > 0: why else: problem
    igBeginDisabled(saveWhy.len > 0)
    if igButton((SaveButton & "##binary").cstring, ImVec2_c(x: 0, y: 0)): save = true
    igEndDisabled()
    marks.mark("output.binary.save")
    tip(if saveWhy.len > 0: saveWhy else: BinSaveTip)
    if saveWhy.len > 0: marks.mark("output.binary.save.dim " & saveWhy)
    igSameLine(0, -1)
    let newWhy = if saveWhy.len > 0: saveWhy elif taken: BinNameTaken else: ""
    igBeginDisabled(newWhy.len > 0)
    if igButton((SaveNewButton & "##binary").cstring, ImVec2_c(x: 0, y: 0)): saveNew = true
    igEndDisabled()
    marks.mark("output.binary.savenew")
    tip(if newWhy.len > 0: newWhy else: BinSaveNewTip)
    igSameLine(0, -1)
    let dropWhy = if why.len > 0: why elif not taken: BinNothingToDelete else: ""
    igBeginDisabled(dropWhy.len > 0)
    if igButton((DeleteButton & "##binary").cstring, ImVec2_c(x: 0, y: 0)): drop = true
    igEndDisabled()
    marks.mark("output.binary.delete")
    tip(if dropWhy.len > 0: dropWhy else: BinDeleteTip)
    igSameLine(0, -1)
    if igButton((CancelButton & "##binary").cstring, ImVec2_c(x: 0, y: 0)): cancel = true
    marks.mark("output.binary.cancel")
    tip(BinCancelTip)
    if focused:
      if igIsKeyPressed_Bool(ImGui_Key_Escape, false): cancel = true
      elif igIsKeyPressed_Bool(ImGui_Key_Enter, false) and igGetIO_Nil().KeyCtrl and
          saveWhy.len == 0:
        save = true
  igEnd()
  let made = ui.binEdit.toSet
  if save or saveNew:
    outp.commands.add Command(kind: ckOutputBinary, binaryAction: obaSave, binarySet: made)
    outp.commands.add Command(kind: ckOutputBinary, binaryAction: obaChoose,
      binarySet: OutputBinary(name: made.name))
    ui.binOpen = false
  elif drop:
    outp.commands.add Command(kind: ckOutputBinary, binaryAction: obaDelete,
      binarySet: OutputBinary(name: made.name))
    ui.binOpen = false
  elif cancel or not open:
    ui.binOpen = false

proc drawRight(ui: var OutputUi; st: AppState; t: Theme; phase: string; marks: var Marks;
    outp: var OutputOutput) =
  let extra = if ui.dest.len > 0: "output.destination " & ui.dest else: ""
  if pathLine(DestLabel, ui.dest, ChangeDest, "output.dest", extra, "output.changeDest",
      marks):
    ui.askDest = true
    outp.askAt = if ui.dest.len > 0: ui.dest else: ui.source
  if ui.refusal.len > 0:
    igPushTextWrapPos(0)
    igTextUnformatted(ui.refusal.cstring, nil)
    igPopTextWrapPos()
    marks.mark("output.refusal " & ui.refusal)
  ui.drawNames(st, marks, outp)
  let right = lineRight()
  igTextUnformatted(FormatLabel.cstring, nil)
  sameLineIfFits(right, buttonWidth($ofSegy))
  if igRadioButton_Bool(($ofSegy).cstring, ui.format == ofSegy):
    post(outp, OutputPatch(format: some(okSegy)))
  marks.mark("output.format " & $ofSegy)
  if ui.format == ofSegy: marks.mark("output.format " & $ofSegy & ".on")
  sameLineIfFits(right, buttonWidth($ofSegd))
  if igRadioButton_Bool(($ofSegd).cstring, ui.format == ofSegd):
    post(outp, OutputPatch(format: some(okSegd)))
  marks.mark("output.format " & $ofSegd)
  if ui.format == ofSegd: marks.mark("output.format " & $ofSegd & ".on")
  ui.drawRevision(st, marks, outp)
  if ui.format == ofSegy:
    ui.drawTextRow(st, marks, outp)
    ui.drawBinaryRow(st, marks, outp)
  ui.drawOptions(st, t, marks, outp)
  var mirror = ui.book.mirror
  if igCheckbox(KeepFolders.cstring, addr mirror):
    post(outp, OutputPatch(mirror: some(mirror)))
  marks.mark("output.mirror")
  tip(MirrorTip)
  ui.drawRun(st, phase, marks, outp)
  ui.drawResults(marks, outp)

proc drawOutput*(ui: var OutputUi; title: string; st: AppState; fonts: Fonts; t: Theme;
    marks: var Marks): OutputOutput =
  ## The window titled `title`. A list or a destination check asked for since
  ## the last draw starts here. Wide: two panes sharing the height, a
  ## draggable split. Narrow: the source above the write.
  ui.consider(st)
  if beginClosable(awOutput, title.cstring):
    ui.focus.watch()
    marks.markWindow("output")
    if ui.listing: flagMark(marks, "output.listing")
    if ui.haveList and not ui.listing: flagMark(marks, "output.ready")
    var phase = ""
    if ui.running:
      let info = st.jobs.info(ui.runJob)
      if info.isSome: phase = info.get.progress.phase
      if phase.len > 0: flagMark(marks, "output.progress " & phase)
    let wide = igGetMainViewport().Size.x >= 900
    let avail = igGetContentRegionAvail()
    if wide:
      let leftW = max(igGetFontSize() * 14, avail.x * 0.45)
      let split = ImGui_ChildFlags_Borders.cint or ImGui_ChildFlags_ResizeX.cint
      if igBeginChild_Str("##out.left", ImVec2_c(x: leftW, y: 0), split, 0):
        marks.markWindow("output.pane.left")
        ui.drawLeft(st, marks, result)
      igEndChild()
      igSameLine(0, -1)
      if igBeginChild_Str("##out.right", ImVec2_c(x: 0, y: 0),
          ImGui_ChildFlags_Borders.cint, 0):
        marks.markWindow("output.pane.right")
        ui.drawRight(st, t, phase, marks, result)
      igEndChild()
      flagMark(marks, "output.beside")
    else:
      let leftH = max(igGetFontSize() * 10, avail.y * 0.45)
      let split = ImGui_ChildFlags_Borders.cint or ImGui_ChildFlags_ResizeY.cint
      if igBeginChild_Str("##out.left.stack", ImVec2_c(x: 0, y: leftH), split, 0):
        marks.markWindow("output.pane.left")
        ui.drawLeft(st, marks, result)
      igEndChild()
      if igBeginChild_Str("##out.right.stack", ImVec2_c(x: 0, y: 0),
          ImGui_ChildFlags_Borders.cint, 0):
        marks.markWindow("output.pane.right")
        ui.drawRight(st, t, phase, marks, result)
      igEndChild()
      flagMark(marks, "output.stacked")
    marks.markOverflow("output")
  ui.focus.settle()
  igEnd()
  ui.drawTextEditor(st, fonts, t, marks, result)
  ui.drawBinaryEditor(st, t, marks, result)
  result.askSource = ui.askSource
  result.askDest = ui.askDest
  result.askText = ui.askText
  ui.askText = false
  result.askLog = ui.askLog
  ui.askLog = false
  if ui.askSource: ui.askSource = false
  if ui.askDest: ui.askDest = false
