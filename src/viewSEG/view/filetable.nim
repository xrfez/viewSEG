## The file list as a table: the rows the filter lets through, in the order
## the user sorted the table by (name in natural order, type, size or date,
## either way), each cell as text; and stepping from the chosen file to the
## next or previous seismic file's row, as the arrow keys do. Toolkit-neutral: a frontend
## draws the rows it has room for. The rows follow the list's changes
## (`FileList.changes`): a scan's batch, or a file that appears, grows or
## goes while the folder is watched, is merged into the rows there are.

import std/[algorithm, math, options, os, strutils, tables, times, unicode]
import ../core/[filefilters, filelist, recordingkind, sigtypes, treatas]
import ./recordingwords

when defined(windows):
  type
    SystemTime {.importc: "SYSTEMTIME", header: "<windows.h>", bycopy.} = object
      wYear, wMonth, wDayOfWeek, wDay, wHour, wMinute, wSecond, wMilliseconds: uint16
    WindowsZone {.importc: "DYNAMIC_TIME_ZONE_INFORMATION", header: "<windows.h>", bycopy.} =
      object
        Bias: int32
        StandardName: array[32, uint16]
        StandardDate: SystemTime
        StandardBias: int32
        DaylightName: array[32, uint16]
        DaylightDate: SystemTime
        DaylightBias: int32
        TimeZoneKeyName: array[128, uint16]
        DynamicDaylightTimeDisabled: uint8

  proc getDynamicTimeZoneInformation(zone: var WindowsZone): uint32 {.
      importc: "GetDynamicTimeZoneInformation", header: "<windows.h>", stdcall.}
  proc refreshCrtZone() {.importc: "_tzset", header: "<time.h>", cdecl.}

export SweepFilter, SweepFacts, sweepFacts

type
  LocalZone = object
    env: string
    when defined(windows):
      rules: WindowsZone
    else:
      hasEnv: bool
      id: tuple[device: DeviceId, file: FileId]
      written, changed: Time

  RowTextKey = object
    modified: Time
    bytes: int64
    kindState: KindState
    recording, forced: Option[RecordingKind]

  FileRowText* = object
    ## The Files row's size, Kind and Modified cells, and its full date for the tooltip.
    size*, kind*, date*, fullDate*: string
    key: RowTextKey

  FileColumn* = enum
    fcName = "Name"
    fcType = "Type"
    fcSize = "Size"
    fcModified = "Modified"
    fcFolder = "Folder"         ## the subfolders below the folder listed; shown when they are included
    fcTrigger = "Trigger (UTC)" ## signature files: the trigger, or the second a `.vib` began
    fcController = "Controller"
    fcVibrator = "Vibrator"
    fcLine = "Line"
    fcStation = "Station"
    fcShot = "Shot"
    fcSweepId = "Sweep id"
    fcLength = "Length"
    fcState = "State"
    fcPair = "Pair"
    fcForce = "Force avg %"
    fcThd = "THD max %"
    fcLimits = "Limits"
    fcKind = "Kind"
      ## shot, continuous or time-sliced receiver gather; shown after Type (ImGui matches a
      ## saved column by the hash of its label, not by its number: the place here is free)
    fcOrder = "Order"
      ## how the traces are written: by station or time, grouped by flag or component

  SweepCell* = object
    ## One cell of a signature column.
    text*: string
    tip*: string
    muted*, warn*: bool


  FileOrder* = object
    ## How the table is sorted.
    column*: FileColumn
    descending*: bool

  FileTable* = object
    ## The rows shown: indices into the list's entries.
    rows*: seq[int]
    gen: uint64       ## the listing, filter and order the rows were made for
    entriesRev: int
    filter: string
    words: seq[string]
    order: FileOrder
    sweep: SweepFilter
    pairsRev: int
    made: bool
    rowsRev: int      ## bumped whenever `rows` change
    touched: seq[int] ## `follow`'s own buffer
    chosen: tuple[path: string; row, rowsRev: int]
      ## the row last found for a path
    rebuilt: int      ## how often the rows were made from scratch
    texts: Table[string, FileRowText]
    textGen: uint64
    textRev: int
    zone: LocalZone
    day: tuple[year, ordinal: int]
    textBuilds: int

const SweepColumns* = {fcTrigger .. fcLimits}
  ## the columns of a signature file's facts, offered when the list holds one

const kindRank = block:
  ## Each kind's place when the types are sorted by the names shown.
  var names: seq[(string, FileKind)]
  for k in FileKind: names.add ($k, k)
  names.sort()
  var rank: array[FileKind, int]
  for i, (_, k) in names: rank[k] = i
  rank

func kindRankOf(e: FileEntry): int =
  ## Each kind's place when the kinds are sorted by the words shown: a file with none first,
  ## then those not known ("?").
  let k = e.recordingOf
  if k.isNone: (if e.kindState in {ksNotKnown, ksMultiplexed}: 1 else: 0)
  else:
    case k.get
    of rkReceiverContinuous: 2
    of rkShotGather: 3
    of rkReceiverSliced: 4

func orderRankOf(e: FileEntry): int =
  ## The place of a row's order when sorted by the words shown: a file with none first, then
  ## "?", then the order's grouping and sub-sort.
  let o = e.traceOrderOf
  if o.isNone: (if e.kindState in {ksNotKnown, ksMultiplexed}: 1 else: 0)
  elif not o.get.isKnown: 1
  else: 2 + 3 * ord(o.get.grouping) + ord(o.get.subSort)

func controllerKey(list: FileList; e: FileEntry): int64 =
  ## The controller a row is sorted by, as `sweepFacts` shows it: a paired `.vib`'s is its
  ## `.dat`'s.
  result = e.sweep.controller
  if e.kind == fkVib:
    let at = list.find(list.pairs.getOrDefault(e.path))
    if at >= 0: result = list.entries[at].sweep.controller

func cmpEntries(list: FileList; a, b: FileEntry; column: FileColumn): int =
  ## By `column` alone: 0 when equal there.
  case column
  of fcName: 0
  of fcType: cmp(kindRank[a.kind], kindRank[b.kind])
  of fcKind: cmp(kindRankOf(a), kindRankOf(b))
  of fcOrder: cmp(orderRankOf(a), orderRankOf(b))
  of fcSize: cmp(a.size, b.size)
  of fcModified: cmp(a.modified, b.modified)
  of fcFolder: naturalCmp(a.folder, b.folder)
  of fcTrigger: cmp(sweepKey(a), sweepKey(b))
  of fcController: cmp(controllerKey(list, a), controllerKey(list, b))
  of fcVibrator: cmp(a.sweep.vibrator, b.sweep.vibrator)
  of fcLine: cmp(a.sweep.line, b.sweep.line)
  of fcStation: cmp(a.sweep.station, b.sweep.station)
  of fcShot: cmp(a.sweep.shotId, b.sweep.shotId)
  of fcSweepId: cmp(a.sweep.sweepId, b.sweep.sweepId)
  of fcLength: cmp(float64(a.sweep.samples) * a.sweep.intervalUs,
    float64(b.sweep.samples) * b.sweep.intervalUs)
  of fcState: cmp(ord(not a.sweep.complete), ord(not b.sweep.complete))
  of fcPair: 0
  of fcForce: cmp(a.sweep.qc.forceAvgPct, b.sweep.qc.forceAvgPct)
  of fcThd: cmp(a.sweep.qc.thdMaxPct, b.sweep.qc.thdMaxPct)
  of fcLimits: cmp(card(a.sweep.qc.limits), card(b.sweep.qc.limits))

func cmpRows(list: FileList; order: FileOrder; a, b: int): int {.inline.} =
  ## The order of entries `a` and `b` in the table. The entries are in
  ## natural order of their names, so an entry's index breaks a tie by name.
  result = cmpEntries(list, list.entries[a], list.entries[b], order.column)
  if result == 0: result = cmp(a, b)
  if order.descending: result = -result

proc rebuild(t: var FileTable; list: FileList) =
  ## Every row again: the entries the filter lets through, sorted.
  t.rows.setLen 0
  for i, e in list.entries:
    if list.fileRowMatches(e, t.words, t.sweep): t.rows.add i
  if t.order.column != fcName or t.order.descending:
    # By address: a closure that named `list` would hold a copy of every entry.
    let entries = addr list
    let order = t.order
    t.rows.sort(proc (a, b: int): int = cmpRows(entries[], order, a, b))

proc dropRow(t: var FileTable; i: int) =
  ## Takes the row of entry `i` out, if there is one.
  let r = t.rows.find(i)
  if r >= 0: t.rows.delete(r)

proc follow(t: var FileTable; list: FileList; changes: openArray[EntryChange]) =
  ## Brings the rows up to the list after `changes`, which came after the
  ## rows were last made: the rows of the entries the changes left alone
  ## keep their order (only their indices move), and the entries added or
  ## changed are sorted alone and merged in. A row moves only when its entry
  ## changed in what the table sorts by.
  let moves = t.order.column in {fcType, fcKind, fcOrder, fcSize, fcModified, fcFolder}
  t.touched.setLen 0
  for c in changes:
    case c.kind
    of ecAppended:
      for i in c.at ..< c.at + c.count: t.touched.add i
    of ecInserted:
      for r in t.rows.mitems:
        if r >= c.at: inc r
      for x in t.touched.mitems:
        if x >= c.at: inc x
      t.touched.add c.at
    of ecRemoved:
      t.dropRow(c.at)
      for r in t.rows.mitems:
        if r > c.at: dec r
      var k = 0
      while k < t.touched.len:
        if t.touched[k] == c.at: t.touched.delete(k)
        else:
          if t.touched[k] > c.at: dec t.touched[k]
          inc k
    of ecChanged:
      if moves and c.at notin t.touched:
        t.dropRow(c.at)
        t.touched.add c.at
  # The indices are now the list's: the new rows, sorted, merged in.
  var added = newSeqOfCap[int](t.touched.len)
  for i in t.touched:
    if i notin added and list.fileRowMatches(list.entries[i], t.words, t.sweep): added.add i
  if added.len == 0: return
  let entries = addr list
  let order = t.order
  added.sort(proc (a, b: int): int = cmpRows(entries[], order, a, b))
  if t.rows.len == 0 or cmpRows(list, order, t.rows[^1], added[0]) < 0:
    t.rows.add added # the usual case: a scan's batch, by name
    return
  # Merged from the back, in place.
  var (r, a) = (t.rows.high, added.high)
  t.rows.setLen t.rows.len + added.len
  var w = t.rows.high
  while a >= 0:
    if r >= 0 and cmpRows(list, order, t.rows[r], added[a]) > 0:
      t.rows[w] = t.rows[r]
      dec r
    else:
      t.rows[w] = added[a]
      dec a
    dec w

proc update*(t: var FileTable; list: FileList; filter: string; order: FileOrder;
    sweep = SweepFilter()) =
  ## Makes the rows again when the listing, the filter or the order changed
  ## since the last call; follows the entries' changes in the rows it has
  ## (`FileList.changes`) when only they did; otherwise does nothing, so it
  ## can run every frame. Making the rows allocates nothing per file, and a
  ## scan's batch or a file that appears costs a pass over the rows, not a
  ## sort of them. Unicode whitespace separates the name filter's words.
  # the pairs give a `.vib` the controller it is filtered and sorted by
  let wholly = t.sweep != sweep or
    ((sweep.controller >= 0 or order.column == fcController) and t.pairsRev != list.pairsRev)
  if t.made and t.gen == list.gen and t.filter == filter and t.order == order and not wholly:
    if t.entriesRev == list.entriesRev: return
    let missed = list.entriesRev - t.entriesRev
    if missed > 0 and missed <= list.changes.len:
      t.follow(list, list.changes.toOpenArray(list.changes.len - missed, list.changes.high))
      t.entriesRev = list.entriesRev
      inc t.rowsRev
      return
  t.gen = list.gen
  t.entriesRev = list.entriesRev
  if t.filter != filter or not t.made:
    t.filter = filter
    t.words = nameFilterWords(filter)
  t.order = order
  t.sweep = sweep
  t.pairsRev = list.pairsRev
  t.made = true
  t.rebuild(list)
  inc t.rebuilt
  inc t.rowsRev

func rebuilds*(t: FileTable): int {.inline.} =
  ## How often `update` made the rows from scratch (a sort of them all),
  ## rather than following the list's changes (for tests).
  t.rebuilt

func rowOf*(t: FileTable; list: FileList; path: string): int =
  ## The row showing `path`; -1 when it is not shown.
  for r, i in t.rows:
    if list.entries[i].path == path: return r
  -1

proc chosenRow*(t: var FileTable; list: FileList; path: string): int =
  ## `rowOf` for the frame: the row found last, while the rows and the path
  ## are the same (a folder of 100 000 files would compare as many paths
  ## each frame).
  if t.chosen.rowsRev != t.rowsRev or t.chosen.path != path:
    t.chosen = (path, t.rowOf(list, path), t.rowsRev)
  t.chosen.row

func stepped*(t: FileTable; list: FileList; current: string; delta: int): string =
  ## The seismic file `delta` seismic files' rows after `current` (before
  ## it, for a negative `delta`), stopping at the first and last; survey
  ## files are passed by (they are loaded into the survey, not shown). The
  ## first seismic row (the last, stepping back) when `current` is not
  ## shown; "" when no seismic file is.
  let r = t.rowOf(list, current)
  let dir = if delta >= 0: 1 else: -1
  template seismic(row: int): bool = list.entries[t.rows[row]].kind.isSeismic
  if r < 0:
    var i = if dir > 0: 0 else: t.rows.high
    while i in 0 .. t.rows.high:
      if seismic(i): return list.entries[t.rows[i]].path
      i += dir
    return ""
  var (at, left, i) = (r, abs(delta), r + dir)
  while left > 0 and i in 0 .. t.rows.high:
    if seismic(i):
      at = i
      dec left
    i += dir
  list.entries[t.rows[at]].path

func limitsText(q: SweepQc): string =
  for l in q.limits: result.add $l

func lengthText(i: SweepInfo): string =
  if i.samples > 0 and i.intervalUs > 0: secondsWords(float64(i.samples) * i.intervalUs / 1e6)
  else: ""

func sweepCell*(list: FileList; e: FileEntry; column: FileColumn; timeOnly = false): SweepCell =
  ## What `column`, one of `SweepColumns`, shows of signature file `e` (empty cells for any
  ## other file, and for what a kind does not give). Reads nothing but the list.
  if e.kind notin SignatureFileKinds: return
  let w = sweepFacts(list, e)
  let i = w.info
  let own = e.sweep
  if own.problem.len > 0:
    if column == fcState:
      result = SweepCell(text: own.problem, warn: true,
        tip: e.name & " holds no readable sweep: " & own.problem & ". It is listed, and a " &
          "click says why it cannot be shown.")
    return
  case column
  of fcTrigger:
    if e.kind == fkDat:
      result = SweepCell(text: timeText(own.triggerNs, 3), tip: timeText(own.triggerNs, 9) &
        " UTC")
      if timeOnly: result.text = result.text[11 .. ^1]
    elif w.triggerFromPair:
      result = SweepCell(text: timeText(w.triggerNs, 3), tip: timeText(w.triggerNs, 9) &
        " UTC, from the .dat of this sweep")
      if timeOnly: result.text = result.text[11 .. ^1]
    else:
      result = SweepCell(text: "began " & timeText(own.triggerNs, 0)[11 .. ^1], muted: true,
        tip: "a .vib file states only the second its recording began; the trigger is 0.2 to " &
          "1.5 s after it")
  of fcController:
    if w.controllerFrom != sfNone:
      result.text = intToStr(int(i.controller), 4)
      result.tip = case w.controllerFrom
        of sfFile: "from the file"
        of sfPair: "from the .dat of this sweep"
        of sfNone: ""
  of fcVibrator:
    if i.vibrator > 0: result.text = $i.vibrator
  of fcLine:
    if e.kind == fkDat and own.line > 0: result.text = $own.line
  of fcStation:
    if e.kind == fkDat and own.station > 0: result.text = $own.station
  of fcShot:
    if e.kind == fkDat and own.shotId > 0: result.text = $own.shotId
  of fcSweepId:
    if e.kind == fkDat and own.sweepId > 0: result.text = $own.sweepId
  of fcLength:
    result.text = lengthText(own)
    if e.kind == fkVib: result.tip = "the frames of the file at the interval in force, the " &
      "pre-trigger included"
  of fcState:
    if e.kind == fkDat and not own.complete:
      let at = float64(own.samples) * own.intervalUs / 1e6
      let full = float64(own.declared) * own.intervalUs / 1e6
      result = SweepCell(text: "stopped " & formatFloat(at, ffDecimal, 1) & " s", warn: true,
        tip: "the recording stopped after " & secondsWords(at) & " of " & secondsWords(full) &
          ": the file holds " & $own.blocks & " of the " & $own.blocksDeclared &
          " blocks its header announces")
    elif e.kind == fkDat and own.sweepNumber == 16:
      result.text = "pulse"
    elif e.kind == fkVib and not own.complete:
      result = SweepCell(text: "cut short", warn: true,
        tip: "the file ends inside a frame: a copy cut short, or a file still being written")
  of fcPair:
    if w.pair.len > 0:
      result = SweepCell(text: (if e.kind == fkDat: ".vib" else: ".dat"),
        tip: "the " & (if e.kind == fkDat: ".vib" else: ".dat") & " of this sweep: " &
          w.pair.extractFilename)
    elif e.path in list.pairNotes:
      result.tip = list.pairNotes[e.path]
  of fcForce:
    if i.qc.valid and i.qc.forceAvgPct >= 0: result.text = $i.qc.forceAvgPct
  of fcThd:
    if i.qc.valid and i.qc.thdMaxPct >= 0: result.text = $i.qc.thdMaxPct
  of fcLimits:
    if i.qc.valid:
      result.text = limitsText(i.qc)
      result.warn = i.qc.limits.card > 0
      result.tip = "the limits the controller's report prints as tripped (T M V F R). " &
        LimitsProbable
  else: discard

func plural(n: int; one, many: string): string =
  $n & " " & (if n == 1: one else: many)

type
  HidingFilters* = object
    ## Which Files filters are in force and each hide at least one row. Named in this order.
    name*, controller*, vibrator*: bool

const FooterFilterLines* = 4
  ## Lines reserved under the Files table while a filter hides rows. Three filters and
  ## 5-digit numbers fit in 3 lines of the default dock (about 29 characters); a name cut
  ## to 20 characters needs this 4th.

func fileCountWords*(seismic, signatures, surveys: int; listed: bool): string =
  ## What the list holds, under the table: "11 signature files", "3 seismic files, 8 signature
  ## files", with the survey files; with the tick off the signature files are said not to be
  ## listed (short: the line must fit the default Files window).
  var parts: seq[string] = @[]
  if seismic > 0 or (signatures == 0 and surveys == 0): parts.add plural(seismic, "seismic file", "seismic files")
  if signatures > 0:
    parts.add plural(signatures, "signature file", "signature files") &
      (if listed: "" else: " hidden (tick off)")
  if surveys > 0: parts.add plural(surveys, "survey file", "survey files")
  parts.join(", ")

func cutFooterName(name: string): string =
  ## `name` with surrounding space removed, at most 20 characters, ending in "..." when cut.
  const most = 20
  let s = unicode.strip(name)
  if s.runeLen <= most: s
  else: s.runeSubStr(0, most - 3) & "..."

func filtersHiding*(list: FileList; nameFilter: string; sweep: SweepFilter): HidingFilters =
  ## Which filters are in force and each hide at least one row the Signature files tick would
  ## show. Each is judged on its own: another filter hiding the same row does not drop it. A
  ## number below 0 is all. Unicode whitespace separates name words, and a filter with no
  ## words leaves all names visible.
  let words = nameFilterWords(nameFilter)
  let nameOn = words.len > 0
  let ctlOn = sweep.controller >= 0
  let vibOn = sweep.vibrator >= 0
  if not nameOn and not ctlOn and not vibOn: return
  var base = sweep
  base.controller = -1
  base.vibrator = -1
  var onlyCtl = base
  onlyCtl.controller = sweep.controller
  var onlyVib = base
  onlyVib.vibrator = sweep.vibrator
  for e in list.entries:
    if sweepMatches(list, e, base):
      if nameOn and not result.name and not e.matches(words): result.name = true
      if ctlOn and not result.controller and not sweepMatches(list, e, onlyCtl):
        result.controller = true
      if vibOn and not result.vibrator and not sweepMatches(list, e, onlyVib):
        result.vibrator = true
      if (not nameOn or result.name) and (not ctlOn or result.controller) and
          (not vibOn or result.vibrator):
        return

func filtersShownWords*(seismic, signatures, surveys, shown: int; listed: bool;
    nameFilter: string; hiding: HidingFilters; controller: int64; vibrator: int): string =
  ## The footer's sentence when a filter hides rows. It names each one that does, in order.
  ## A name longer than 20 characters is cut to 20, ending in "...". The Signature files tick
  ## keeps the words `fileCountWords` gives it, and they come last, after the filters, so that
  ## a sentence too long for its lines loses them and never a filter. A number below 0 is all
  ## and is not named.
  ##
  ## "12 seismic files, 0 shown: name \"shot-a\", controller 4711, vibrator 3".
  let tickOff = not listed and signatures > 0
  result = fileCountWords(seismic, (if tickOff: 0 else: signatures), surveys, listed) & ", " &
    $shown & " shown"
  var parts: seq[string] = @[]
  if hiding.name: parts.add "name \"" & cutFooterName(nameFilter) & "\""
  if hiding.controller and controller >= 0: parts.add "controller " & $controller
  if hiding.vibrator and vibrator >= 0: parts.add "vibrator " & $vibrator
  if parts.len > 0: result.add ": " & parts.join(", ")
  if tickOff: result.add ", " & plural(signatures, "signature file", "signature files") &
    " hidden (tick off)"

func dayOf*(ns: int64): int64 =
  ## The UTC day (since 1970) of `ns`.
  floorDiv(ns, 86_400_000_000_000'i64)

func singleDay*(list: FileList): bool =
  ## Whether every signature file of the list that has a readable header lies on one UTC day:
  ## the Trigger column then drops the date and keeps the time, which tells the sweeps apart.
  var day = low(int64)
  for e in list.entries:
    if e.kind in SignatureFileKinds and e.sweep.problem.len == 0:
      let d = dayOf(e.sweep.triggerNs)
      if day == low(int64): day = d
      elif d != day: return false
  day != low(int64)

func sizeText*(bytes: int64): string =
  ## "812 B", "4.2 KB", "65.1 MB", "1.27 GB" (powers of 1000, as file
  ## managers mostly show them).
  const units = ["B", "KB", "MB", "GB", "TB", "PB"]
  var x = float64(bytes)
  var u = 0
  while x >= 999.95 and u < units.high:
    x /= 1000
    inc u
  if u == 0: $bytes & " B"
  elif x < 9.995: formatFloat(x, ffDecimal, 2) & " " & units[u]
  else: formatFloat(x, ffDecimal, 1) & " " & units[u]

proc dateText*(t: Time): string =
  ## The local date and time to the minute: "2026-10-20 08:03".
  t.local.format("yyyy-MM-dd HH:mm")

func calendarDay(d: DateTime): tuple[year, ordinal: int] {.inline.} =
  (d.year, d.yearday.int)

proc shortDateText(d: DateTime; day: tuple[year, ordinal: int]): string =
  if d.calendarDay == day: d.format("HH:mm")
  else: d.format("yyyy-MM-dd")

proc shortDateText*(t, now: Time): string =
  ## The time alone for a file of today ("08:03"), the date alone for older
  ## ones ("2026-10-20"), as file managers show them in a narrow column.
  shortDateText(t.local, now.local.calendarDay)

func typeText*(e: FileEntry): string = $e.kind

func kindText*(e: FileEntry): string =
  ## What the Kind column shows: the kind the file is treated as ("Shot"), with `ForcedMark`
  ## after it when the user set it; "?" for a file whose kind is not known until it is opened
  ## (too large, or multiplexed); "" while it is not read and for a file with none.
  let k = e.recordingOf
  if k.isSome: kindShort(k.get) & (if e.treat.kind.isSome: ForcedMark else: "")
  elif e.kindState in {ksNotKnown, ksMultiplexed}: "?"
  else: ""

proc localZone(): LocalZone =
  # Zone rules can differ even when their offset at the current time is the same.
  result.env = getEnv("TZ")
  when defined(windows):
    discard getDynamicTimeZoneInformation(result.rules)
  else:
    result.hasEnv = existsEnv("TZ") # An empty override means UTC on POSIX.
    try:
      let info = getFileInfo("/etc/localtime")
      (result.id, result.written, result.changed) = (info.id, info.lastWriteTime, info.creationTime)
    except OSError:
      # Some systems have no zone file and use UTC or a TZ override.
      discard

proc mayHaveRemoved(list: FileList; since: int): bool =
  let missed = list.entriesRev - since
  result = missed < 0 or missed > list.changes.len
  if not result:
    for i in list.changes.len - missed ..< list.changes.len:
      if list.changes[i].kind == ecRemoved: return true

proc prepareRowText*(t: var FileTable; list: FileList; now = getTime()) =
  ## Snapshots the system calendar once, before drawing the table's rows.
  let zone = localZone()
  let zoneChanged = zone != t.zone
  when defined(windows):
    if zoneChanged: refreshCrtZone()
  let day = now.local.calendarDay
  if t.textGen != list.gen or zoneChanged or t.day != day:
    t.texts.clear()
  elif list.mayHaveRemoved(t.textRev):
    var gone: seq[string] = @[]
    for path in t.texts.keys:
      if list.find(path) < 0: gone.add path
    for path in gone: t.texts.del(path)
  t.textGen = list.gen
  t.textRev = list.entriesRev
  t.zone = zone
  t.day = day

proc rowText*(t: var FileTable; e: FileEntry): lent FileRowText =
  ## Borrows the strings for `e` until the next row lookup or preparation.
  ## Call `prepareRowText` before the first row of a frame.
  let key = RowTextKey(modified: e.modified, bytes: e.size, kindState: e.kindState,
    recording: e.autoRecordingOf, forced: e.treat.kind)
  let text = addr t.texts.mgetOrPut(e.path, FileRowText())
  if text.size.len == 0 or text.key != key:
    let modified = e.modified.local
    text[] = FileRowText(key: key, size: sizeText(e.size), kind: kindText(e),
      date: shortDateText(modified, t.day), fullDate: modified.format("yyyy-MM-dd HH:mm"))
    inc t.textBuilds
  result = text[]

func rowTextBuilds*(t: FileTable): int {.inline.} =
  ## Number of rows formatted since this table was opened, for tests.
  t.textBuilds

func kindPending*(e: FileEntry): bool =
  ## Whether the kind shown is a choice no job uses yet (`FileEntry.treatPending`).
  tpKind in e.treatPending and e.treat.kind.isSome

func orderPending*(e: FileEntry): bool =
  ## Whether a part of the order shown is a choice no job uses yet.
  e.treatPending * {tpGrouping, tpSubSort} != {}

func autoKindWords(e: FileEntry): string =
  ## What the file says of its kind, for the tooltip of one the user set.
  let k = e.autoRecordingOf
  if k.isSome: kindTitle(k.get)
  elif e.kindState == ksUnread: "not read yet"
  else: "not known"

func kindTip*(e: FileEntry): string =
  ## What the tooltip of a row says of its kind: the full words ("Shot gather"), or why it is
  ## not known; for a kind the user set, that and what the file says; "" while it is not read
  ## and for a file with none.
  let k = e.recordingOf
  if e.kindPending:
    kindTitle(k.get) & ". " & PendingWords & " Automatic says: " & autoKindWords(e) & "."
  elif e.treat.kind.isSome: kindTitle(k.get) & ". " & ForcedWords & autoKindWords(e) & "."
  elif k.isSome: kindTitle(k.get)
  elif e.kindState == ksNotKnown: NotKnownWords
  elif e.kindState == ksMultiplexed: MultiplexedWords
  else: ""

func orderText*(e: FileEntry): string =
  ## What the Order column shows: how the traces are written ("Station", "Flag · time"), with
  ## `ForcedMark` after it when the user set a part of it; "?" for a file whose order is not
  ## known (or only once it is opened); "" while it is not read and for a file with none.
  let o = e.traceOrderOf
  if o.isSome: orderShort(o.get) & (if e.treat.orderSet: ForcedMark else: "")
  elif e.kindState in {ksNotKnown, ksMultiplexed}: "?"
  else: ""

func orderTip*(e: FileEntry): string =
  ## What the tooltip of a row says of its order, or why it is not known; for an order the
  ## user set, that and what the file says; "" while it is not read and for a file with none.
  let o = e.traceOrderOf
  if e.treat.orderSet:
    let auto = if e.kindState == ksKnown: orderTitle(e.traceOrder) else: "not known"
    if e.orderPending: orderTitle(o.get) & " " & PendingWords & " Automatic says: " & auto
    else: orderTitle(o.get) & " " & ForcedWords & auto
  elif o.isSome: orderTitle(o.get)
  elif e.kindState == ksNotKnown: NotKnownWords
  elif e.kindState == ksMultiplexed: MultiplexedWords
  else: ""
