## Trace-quality table: one row per station (line and point), counting every
## trace of it in every file of the scan, the totals, sorted and written as CSV.
##
## A scan hands in one `TraceNote` per seismic trace (`addTrace`). This
## module does not read files, start jobs or keep state of its own: the
## notes live in a `QualityBuild` the caller owns. An auxiliary trace is
## not a note. A killed trace counts as killed, not as bad, and its
## findings are ignored. Header-dead is its own finding (`findingsOf`);
## it is not also all-zero. Weak and noisy are not findings: the scan
## judges them a field record at a time (the map's test) and hands in what it
## found per trace (`noisyTested`, `weakTested`, `noisy`, `weak`); they are
## counted apart from `bad`. Each has its own tested count: a trace inside the
## exclusion area is tested for weak but not for noisy. A count is shown only
## where some trace was tested for it. Low SNR counts measured traces below the minimum
## separately from all three checks, including each component sharing a node value.
##
## A station is the line and point the caller gives a note (the receiver of a
## shot gather's traces, the source of a receiver gather's: the caller's rule).
## Its components, its indices and its files are not rows of their own: every
## trace of the station counts in its one row, and the row names the components
## it has. Components are never compared across stations: each row counts only
## its own traces. Line and point are rounded to 1/100, and a non-finite line or
## point is the one unknown station: a row of its own, not counted as a station in the
## totals (its traces are in the trace totals). Components are judged file by file: in a
## file, a station that has a trace there lacks the components that file has at other
## stations and it does not (`lacking`, over every file; `lackFiles`, the files it lacked
## one in), so a file of one component, or of another component set, flags nobody in the
## others. A component counts for a file only when at least two of its stations, and at
## least half of them, have it.
## Unread files are not a total here.

import std/[algorithm, hashes, math, options, sets, strutils, tables]
import processSEG/qc/amplitude
import noisearea
from missingreport import StationSide, ssReceivers, ssSources
from records import stationNumber

type
  Finding* = enum
    ## A trace-quality finding. Weak and noisy are not among them.
    qfHeaderDead = "header-dead" ## `TraceKeys.status == tsDead`.
    qfAllZero = "all-zero"       ## `afDead`: every finite sample is 0.
    qfConstant = "constant"      ## `afConstant`.
    qfClipped = "clipped"        ## `afClipped`.
    qfSpiky = "spiky"            ## `afSpiky`.
    qfDcOffset = "dc offset"     ## `afDcOffset`.
    qfNonFinite = "non-finite"   ## `afNonFinite`.

  TraceNote* = object
    ## One seismic trace. `file` is the path the caller named.
    file*: string
    line*, point*: float64    ## The station; NaN when the headers name none.
    component*: uint8
    killed*: bool             ## A per-file edit killed it: counted as killed, not bad.
    findings*: set[Finding]
    noisyTested*: bool        ## The noisy test ran on its record and judged this trace.
    weakTested*: bool         ## The weak test did: as noisy, and inside the exclusion area too.
    snrTested*, lowSnr*: bool ## A measured SNR with a limit, and whether it fell below it.
    noisy*, weak*: bool       ## Only meaningful when `noisyTested`, `weakTested`.

  StationRow* = object
    ## One station, over every file of the scan.
    line*, point*: float64
    components*: set[uint8]   ## the components that have a trace here
    lackFiles*: int           ## files in which it lacked a component
    lacking*: set[uint8]      ## components it lacked in some file; {} when it lacked none
    seen*, killed*, bad*: int ## `seen` includes killed. `bad` does not.
    counts*: array[Finding, int]
    noisyTested*, noisy*: int ## `noisy` of `noisyTested` traces; nothing shown when it is 0.
    weakTested*, weak*: int   ## The same for weak.
    snrTested*, lowSnr*: int  ## Measured traces tested and those below the applied minimum.

  TemplateUnknown* = enum
    ## Why a record's template is not known, so that the record was measured whole.
    tuNoStation = "no station of its own"
      ## the headers name no station of the record: a shot's source, a receiver gather's
      ## receiver
    tuNoSources = "no source stations" ## a receiver gather whose traces name no source station
    tuNoRecord = "no relation record"
      ## no X record at the shot's source, no O record at the receiver (or none told apart),
      ## or no relation file of the record's side
    tuByChannel = "matched by channel" ## the shot's traces match its X record by channel alone

  Totals* = object
    ## Scan totals over the notes. Unread files are not counted.
    files*, traces*, killed*, bad*, stations*: int
    outside*: int ## seismic traces left out as outside the record's template (not in `traces`)
    noStation*: int
      ## seismic traces left out of a record whose template is known because no station holds
      ## them: neither the headers nor the survey joined place them (not in `traces`)
    unknown*: array[TemplateUnknown, int]
      ## records measured whole with a relation file loaded: their template is not known (of
      ## receiver gathers: the gathers, each counted once for each reason, `gatherWhole`)
    badStations*: int ## stations with at least one bad trace
    lacking*: int ## stations that lacked a component in some file
    components*: int ## most components one file has
    counts*: array[Finding, int]
    noisyTested*, noisy*, weakTested*, weak*: int ## As in `StationRow`.
    snrTested*, lowSnr*: int ## Sums over all rows, including traces with no station.
    outlierZ*: float64 ## the noisy limit the scan applied
    area*: NoiseSettings ## the exclusion area the scan was asked for

  QualityReport* = object
    ## Station rows and totals for one side of a scan.
    stations*: seq[StationRow]
    totals*: Totals
    problemRows*: int           ## Rows with a finding, including the unknown row if it qualifies.
    unmeasuredStations*: int    ## Named stations whose traces were all killed.
    snrUnmeasuredStations*: int ## Named stations without any tested SNR.

  StationSortColumn* = enum
    ## A column of `StationRow`.
    ssLine, ssPoint, ssLacking, ssLackFiles, ssSeen, ssKilled, ssBad,
    ssHeaderDead, ssAllZero, ssConstant, ssClipped, ssSpiky, ssDcOffset,
    ssNonFinite, ssNoisyTested, ssNoisy, ssWeakTested, ssWeak, ssSnrTested, ssLowSnr

  SortSpec*[C] = seq[tuple[column: C, descending: bool]]
    ## Sort keys, first one most significant. A tie keeps the rows' order.

const
  DefaultStationSort*: SortSpec[StationSortColumn] = @[
    (column: ssLine, descending: false), (column: ssPoint, descending: false)]

func findingsOf*(flags: set[AmplitudeFlag]; headerDead: bool): set[Finding] =
  ## The findings of one trace. Header-dead is only that finding: amplitude
  ## flags, including all-zero, are not added. `afWeak` and `afNoisy` are
  ## dropped. Any other flag maps to its finding.
  if headerDead: return {qfHeaderDead}
  if afDead in flags: result.incl qfAllZero
  if afConstant in flags: result.incl qfConstant
  if afClipped in flags: result.incl qfClipped
  if afSpiky in flags: result.incl qfSpiky
  if afDcOffset in flags: result.incl qfDcOffset
  if afNonFinite in flags: result.incl qfNonFinite

func isUnknown*(r: StationRow): bool =
  ## The row of the traces that name no station.
  r.line != r.line

func csvField(s: string): string =
  ## `s` quoted per RFC 4180 when it holds a comma, a quote or a line break.
  var quote = false
  for c in s:
    if c in {',', '"', '\n', '\r'}:
      quote = true
      break
  if not quote: return s
  result = "\""
  for c in s:
    if c == '"': result.add '"'
    result.add c
  result.add '"'

const
  NoisyTestedCsv = "tested (noisy)" ## CSV column: the traces the noisy test judged.
  WeakTestedCsv = "tested (weak)"   ## CSV column: the traces the weak test judged.

func noiseCell*(tested, n: int): string =
  ## A count of `tested` traces, or "" when no trace was tested for it.
  if tested > 0: $n else: ""

func componentList*(components: set[uint8]): string =
  ## The component numbers in order, separated by a comma and a space; "" for none.
  for c in components:
    if result.len > 0: result.add ", "
    result.add $c

func csvLine(fields: varargs[string]): string =
  for i, f in fields:
    if i > 0: result.add ','
    result.add csvField(f)
  result.add '\n'

func cmpNum(a, b: float64): int =
  ## Numeric order; NaN sorts after every number.
  let an = a != a
  let bn = b != b
  if an and bn: 0
  elif an: 1
  elif bn: -1
  else: cmp(a, b)

func kindColumn(column: StationSortColumn): Finding =
  case column
  of ssHeaderDead: qfHeaderDead
  of ssAllZero: qfAllZero
  of ssConstant: qfConstant
  of ssClipped: qfClipped
  of ssSpiky: qfSpiky
  of ssDcOffset: qfDcOffset
  of ssNonFinite: qfNonFinite
  else: qfHeaderDead

func known(tested, n: int): int =
  ## The count to sort by: rows with nothing tested come before every count.
  if tested > 0: n else: -1

func cmpStation(a, b: StationRow; column: StationSortColumn): int =
  case column
  of ssLine: cmpNum(a.line, b.line)
  of ssPoint: cmpNum(a.point, b.point)
  of ssLacking: cmp(a.lacking.card, b.lacking.card)
  of ssLackFiles: cmp(a.lackFiles, b.lackFiles)
  of ssSeen: cmp(a.seen, b.seen)
  of ssKilled: cmp(a.killed, b.killed)
  of ssBad: cmp(a.bad, b.bad)
  of ssNoisyTested: cmp(a.noisyTested, b.noisyTested)
  of ssNoisy: cmp(known(a.noisyTested, a.noisy), known(b.noisyTested, b.noisy))
  of ssSnrTested: cmp(a.snrTested, b.snrTested)
  of ssLowSnr: cmp(known(a.snrTested, a.lowSnr), known(b.snrTested, b.lowSnr))
  of ssWeakTested: cmp(a.weakTested, b.weakTested)
  of ssWeak: cmp(known(a.weakTested, a.weak), known(b.weakTested, b.weak))
  of ssHeaderDead, ssAllZero, ssConstant, ssClipped, ssSpiky, ssDcOffset, ssNonFinite:
    cmp(a.counts[kindColumn(column)], b.counts[kindColumn(column)])

proc reorder[T](rows: seq[T]; order: openArray[int]): seq[T] =
  result.setLen(rows.len)
  for i, src in order:
    result[i] = rows[src]

proc sortStations*(rows: var seq[StationRow]; by: SortSpec[StationSortColumn]) =
  ## Sorts `rows` by `by`. A tie, including a tie on every column, keeps the
  ## rows in the order they had. A NaN line or point sorts after every number.
  if rows.len < 2 or by.len == 0: return
  let view = rows
  var order = newSeq[int](view.len)
  for i in 0 ..< order.len: order[i] = i
  order.sort proc (a, b: int): int =
    for spec in by:
      let c = cmpStation(view[a], view[b], spec.column)
      if c != 0: return if spec.descending: -c else: c
    cmp(a, b)
  rows = reorder(view, order)

func holds(text, word: string): bool =
  if word.len == 0: return true
  if text.len < word.len: return false
  for i in 0 .. text.len - word.len:
    var j = 0
    while j < word.len and text[i + j].toLowerAscii == word[j]: inc j
    if j == word.len: return true
  false

func matchesAll(text, filter: string): bool =
  for word in filter.toLowerAscii.splitWhitespace:
    if not text.holds(word): return false
  true

func lineText*(r: StationRow): string =
  ## The line as shown: "unknown" for the traces that name no station.
  if r.isUnknown: "unknown" else: stationNumber(r.line)

func pointText*(r: StationRow): string =
  ## The point as shown: empty for the traces that name no station.
  if r.isUnknown: "" else: stationNumber(r.point)

func stationText(r: StationRow): string =
  lineText(r) & " " & pointText(r) & " " & componentList(r.lacking)

func stationHasProblem*(r: StationRow): bool {.inline.} =
  ## Whether the row records a bad trace, a missing component, or a noisy, weak or low-SNR trace.
  r.bad > 0 or r.lackFiles > 0 or r.noisy > 0 or r.weak > 0 or r.lowSnr > 0

func filterStations*(rows: openArray[StationRow]; filter: string; problemsOnly = false): seq[int] =
  ## Indices of the rows whose line, point or lacking components hold every word of
  ## `filter`, in any case. Empty or whitespace-only text matches every row. With
  ## `problemsOnly`, only rows with a finding are searched.
  result = @[]
  for i, r in rows:
    if not problemsOnly or r.stationHasProblem:
      if matchesAll(stationText(r), filter): result.add i

type
  StKey = object
    known: bool ## false: the one unknown station (a trace with no line or no point)
    lineH, pointH: int64

  StAcc = object
    components: set[uint8]
    lacking: set[uint8]   ## components it lacked in some file
    lackFiles: int        ## files in which it lacked one
    fileComps: set[uint8] ## its components in the file `stamp`
    stamp: int            ## the serial of the file `fileComps` is for
    seen, killed, bad: int
    counts: array[Finding, int]
    noisyTested, noisy, weakTested, weak, snrTested, lowSnr: int

  QualityBuild* = object
    ## Notes gathered for `qualityReport`. Fields are private: add with
    ## `addTrace`. A file's notes are added together: the next file's first note closes
    ## the file (`closeFile`), working out which stations lacked a component in it.
    ## What is kept for a station does not grow with the number of files.
    files: int
    outside: int ## traces left out (`leaveOut`)
    noStation: int ## traces left out at no station (`leaveOut`)
    unknown: array[TemplateUnknown, int]
      ## records measured whole (`measuredWhole`), receiver gathers (`gatherWhole`)
    wholeGathers: HashSet[tuple[why: TemplateUnknown; station: StKey; file: string]]
      ## the receiver gathers counted in `unknown`: by station, or by file for none
    most: int ## the most components one file had
    serial: int ## the serial of the open file
    current: string ## the open file
    open: bool
    stOrder: seq[StKey]
    stations: Table[StKey, StAcc]
    inFile: seq[StKey] ## the known stations of the open file

const
  MinComponentStations = 2 ## a component counts for a file when at least this many stations

func hash(k: StKey): Hash =
  var h = hash(k.known)
  h = h !& hash(k.lineH)
  h = h !& hash(k.pointH)
  !$h

func `==`(a, b: StKey): bool =
  a.known == b.known and a.lineH == b.lineH and a.pointH == b.pointH

func hundredths(x: float64): tuple[known: bool; n: int64] =
  if x != x or x == Inf or x == -Inf: return (false, 0)
  let h = round(x * 100.0)
  if h != h or abs(h) > 9.0e18: return (false, 0)
  (true, int64(h))

func stKey(line, point: float64): StKey =
  ## A trace with no line, or no point, is the one unknown station.
  let ln = hundredths(line)
  let pt = hundredths(point)
  if ln.known and pt.known: StKey(known: true, lineH: ln.n, pointH: pt.n) else: StKey()

func lineOf(k: StKey): float64 =
  if k.known: float64(k.lineH) / 100.0 else: NaN

func pointOf(k: StKey): float64 =
  if k.known: float64(k.pointH) / 100.0 else: NaN

proc bump(acc: var StAcc; note: TraceNote; serial: int) =
  acc.components.incl note.component
  if acc.stamp != serial:
    acc.stamp = serial
    acc.fileComps = {}
  acc.fileComps.incl note.component
  inc acc.seen
  if note.killed:
    inc acc.killed
  else:
    if note.findings != {}:
      inc acc.bad
      for f in note.findings: inc acc.counts[f]
    acc.snrTested += int(note.snrTested)
    acc.lowSnr += int(note.snrTested and note.lowSnr)
    if note.noisyTested:
      inc acc.noisyTested
      if note.noisy: inc acc.noisy
    if note.weakTested:
      inc acc.weakTested
      if note.weak: inc acc.weak

proc closeFile(b: var QualityBuild) =
  ## Ends the open file: a component counts for it when at least `MinComponentStations`
  ## of its stations, and at least half of them, have it (one hydrophone on one node is not
  ## a component of the file); a station with a trace in the file lacks those it has none of.
  if b.inFile.len > 0:
    var seenAt: array[256, int]
    for key in b.inFile:
      for c in b.stations[key].fileComps: inc seenAt[int(c)]
    var counted: set[uint8] = {}
    for c in 0 .. 255:
      if seenAt[c] >= MinComponentStations and seenAt[c] * 2 >= b.inFile.len:
        counted.incl uint8(c)
    b.most = max(b.most, counted.card)
    if counted.card > 0:
      for key in b.inFile:
        b.stations.withValue(key, acc):
          let gap = counted - acc[].fileComps
          if gap.card > 0:
            acc[].lacking = acc[].lacking + gap
            inc acc[].lackFiles
    b.inFile.setLen 0
  b.open = false

proc leaveOut*(b: var QualityBuild; file: string; noStation = false) =
  ## Counts one seismic trace of `file` left out of its record, whose template is known: as
  ## outside the template, or with `noStation` as at no station (the template cannot list
  ## it). It is no note, no station and no finding. The file counts as read.
  if not b.open or file != b.current:
    b.closeFile()
    b.open = true
    b.current = file
    inc b.serial
    inc b.files
  if noStation: inc b.noStation
  else: inc b.outside

proc measuredWhole*(b: var QualityBuild; why: TemplateUnknown) =
  ## Counts one record measured whole because its template is not known (`why`): its traces
  ## are noted as usual.
  inc b.unknown[why]

proc gatherWhole*(b: var QualityBuild; why: TemplateUnknown; file: string;
    line, point: float64) =
  ## Counts the receiver gather of the station `line`/`point` (one the headers do not name:
  ## that of `file`) measured whole because its template is not known (`why`): once, however
  ## many of its records and files are, for each reason they are. Its traces are noted as
  ## usual.
  let station = stKey(line, point)
  if not b.wholeGathers.containsOrIncl((why, station, if station.known: "" else: file)):
    inc b.unknown[why]

proc addTrace*(b: var QualityBuild; note: TraceNote) =
  ## Counts `note`. A killed trace increments `killed` only, whatever
  ## `findings` holds. A trace with several findings increments each of
  ## those counts and `bad` once. The first note of a station opens its row,
  ## including a clean trace and a killed-only station.
  if not b.open or note.file != b.current:
    b.closeFile()
    b.open = true
    b.current = note.file
    inc b.serial
    inc b.files
  let sk = stKey(note.line, note.point)
  b.stations.withValue(sk, acc):
    if sk.known and acc[].stamp != b.serial: b.inFile.add sk
    bump(acc[], note, b.serial)
    return
  b.stOrder.add sk
  var acc = StAcc()
  bump(acc, note, b.serial)
  if sk.known: b.inFile.add sk
  b.stations[sk] = acc

proc addCounts(dst: var StAcc; src: StAcc) =
  dst.components = dst.components + src.components
  dst.lacking = dst.lacking + src.lacking
  dst.lackFiles += src.lackFiles
  dst.seen += src.seen
  dst.killed += src.killed
  dst.bad += src.bad
  for f in Finding: dst.counts[f] += src.counts[f]
  dst.noisyTested += src.noisyTested
  dst.noisy += src.noisy
  dst.snrTested += src.snrTested
  dst.lowSnr += src.lowSnr
  dst.weakTested += src.weakTested
  dst.weak += src.weak

proc absorb*(b: var QualityBuild; part: sink QualityBuild) =
  ## Adds everything `part` counted to `b`, its stations after those `b` has
  ## (a station both have is summed), as if `part`'s notes had been added to `b` one by one.
  ## `part` holds whole files.
  var done = part
  done.closeFile()
  b.closeFile()
  b.files += done.files
  b.outside += done.outside
  b.noStation += done.noStation
  for why in TemplateUnknown: b.unknown[why] += done.unknown[why]
  for g in done.wholeGathers:
    # (a gather the files before counted already is counted once)
    if b.wholeGathers.containsOrIncl(g): dec b.unknown[g.why]
  b.most = max(b.most, done.most)
  for key in done.stOrder:
    let src = done.stations[key]
    if key notin b.stations:
      b.stOrder.add key
      b.stations[key] = StAcc()
    b.stations.withValue(key, dst):
      addCounts(dst[], src)

proc initQualityBuild*(): QualityBuild =
  ## An empty set of notes.
  QualityBuild()

proc tableOf(b: QualityBuild): QualityReport =
  ## `qualityReport` of a build whose last file is closed.
  var traces, killed, bad, noisyTested, noisy, weakTested, weak, badStations = 0
  var snrTested, lowSnr = 0
  var counts: array[Finding, int]
  var lacking, stations = 0
  for key in b.stOrder:
    let acc = b.stations[key]
    let row = StationRow(line: lineOf(key), point: pointOf(key),
      components: acc.components, lacking: acc.lacking, lackFiles: acc.lackFiles,
      seen: acc.seen, killed: acc.killed, bad: acc.bad, counts: acc.counts,
      noisyTested: acc.noisyTested, noisy: acc.noisy, weakTested: acc.weakTested,
      weak: acc.weak, snrTested: acc.snrTested, lowSnr: acc.lowSnr)
    result.stations.add row
    inc result.problemRows, int(row.stationHasProblem)
    traces += acc.seen
    killed += acc.killed
    bad += acc.bad
    if key.known:
      inc stations
      inc result.unmeasuredStations, int(acc.seen == acc.killed)
      inc result.snrUnmeasuredStations, int(acc.snrTested == 0)
      if acc.bad > 0: inc badStations
      if acc.lackFiles > 0: inc lacking
    noisyTested += acc.noisyTested
    noisy += acc.noisy
    weakTested += acc.weakTested
    weak += acc.weak
    snrTested += acc.snrTested
    lowSnr += acc.lowSnr
    for f in Finding: counts[f] += acc.counts[f]
  result.totals = Totals(files: b.files, outside: b.outside, noStation: b.noStation,
    unknown: b.unknown, traces: traces, killed: killed, bad: bad, stations: stations,
    badStations: badStations, lacking: lacking,
    components: b.most, counts: counts, noisyTested: noisyTested, noisy: noisy,
    weakTested: weakTested, weak: weak, snrTested: snrTested, lowSnr: lowSnr)
  sortStations(result.stations, DefaultStationSort)

proc qualityReport*(b: QualityBuild): QualityReport =
  ## The table of `b`, in the default sort. A row is emitted for every station
  ## that was seen, and one for the traces that name none (`isUnknown`), which is not
  ## counted as a station in the totals. In each file a station lacks the components the
  ## file has at other stations and the station has no trace of there.
  if b.open:
    var done = b
    done.closeFile()
    tableOf(done)
  else: tableOf(b)

const SnrChanged* = "Minimum SNR changed. Run again." ## A folder report used another limit.
const InputsChanged* = "Folder scan inputs changed. Press Run."
  ## A folder report used other files or settings: the window and the agent both say it.

func minimumText*(minSnrDb: Option[float64]): string =
  ## The applied dB value without units, blank when no minimum was set.
  result = minSnrDb.map(proc (v: float64): string = $v).get("")
  result.trimZeros()

func snrNote*(t: Totals; minSnrDb: Option[float64]): string =
  ## The whole side's Low SNR result, or why it has no counts.
  if minSnrDb.isNone:
    result = "Low SNR not checked. Set Minimum SNR (dB) " &
      "in Project > Project settings... > QC limits."
  elif t.snrTested == 0:
    result = "SNR not measured"
  else:
    result = "Low SNR " & $t.lowSnr & " of " & $t.snrTested & " tested (below " &
      minimumText(minSnrDb) & " dB)"

func mainSide*(receivers, sources: Totals): StationSide =
  ## The side a finished scan shows first and the agent's parts give: the one with more
  ## seismic traces, measured or left out, the receivers on a tie. A side whose traces were
  ## all left out still has a note to show.
  func seen(t: Totals): int = t.traces + t.outside + t.noStation
  if receivers.seen >= sources.seen: ssReceivers else: ssSources

const AreaHome = "Project or Program settings"
  ## Where the area is set, both under the Project menu: a project that keeps its own area
  ## (QC limits) overrides the program's, and the note cannot tell which the scan was given.
  ## Short, so that a note of one reason stays within three lines of the window.

func noisyNote*(t: Totals; side: StationSide): string =
  ## What makes a trace noisy at the scan's limit, how many seismic traces were tested and
  ## are noisy, and the others in the classes the scan itself counted, each trace in one:
  ## inside the exclusion area (tested for weak only), outside the template, at no station,
  ## killed. What is left is "not judged", so the counts add up to the total whatever the
  ## test did. A trace whose samples could not be read is in no count. It ends with where
  ## the area is set. "" for no traces.
  let all = t.traces + t.outside + t.noStation
  if all > 0:
    # `ssSources` is the report of receiver gathers: their near traces are near the receiver
    let near = if side == ssSources: "receiver" else: "source"
    # weak is tested wherever noisy is, and inside the exclusion area too
    let inArea = t.weakTested - t.noisyTested
    let other = t.traces - t.killed - t.weakTested
    let nearWords = $inArea & " near the " & near & " (" & askedAreaWords(t.area) & ")"
    var reasons: seq[string] = @[]
    if t.outside > 0: reasons.add $t.outside & " outside the template"
    if t.noStation > 0: reasons.add $t.noStation & " at no station"
    if t.killed > 0: reasons.add $t.killed & " killed"
    if other > 0: reasons.add $other & " not judged"
    let leftWords = if reasons.len == 0: nearWords & " left out"
      else: $(all - t.noisyTested) & " left out: " & nearWords & ", " & reasons.join(", ")
    result = "Noisy: louder than its record and sensor type, over " & zText(t.outlierZ) &
      " times the usual spread. " & $t.noisy & " noisy of " & $t.noisyTested &
      " tested, of " & $all & "; " & leftWords & ". Area: " & AreaHome & "."

proc stationsCsv*(rows: openArray[StationRow]): string =
  ## A header and one line per station. Fields are quoted per RFC 4180.
  ## Both SNR counts are blank where no trace was tested.
  result = csvLine("line", "point", "lacking components", "files lacking", "seen", "killed", "bad",
    $qfHeaderDead, $qfAllZero, $qfConstant, $qfClipped, $qfSpiky, $qfDcOffset,
    $qfNonFinite, NoisyTestedCsv, "noisy", WeakTestedCsv, "weak", "tested (SNR)", "low SNR")
  for r in rows:
    result.add csvLine(lineText(r), pointText(r),
      componentList(r.lacking), $r.lackFiles, $r.seen, $r.killed, $r.bad, $r.counts[qfHeaderDead],
      $r.counts[qfAllZero], $r.counts[qfConstant], $r.counts[qfClipped],
      $r.counts[qfSpiky], $r.counts[qfDcOffset], $r.counts[qfNonFinite], $r.noisyTested,
      noiseCell(r.noisyTested, r.noisy), $r.weakTested, noiseCell(r.weakTested, r.weak),
      noiseCell(r.snrTested, r.snrTested), noiseCell(r.snrTested, r.lowSnr))

proc totalsCsv*(t: Totals; side = ssReceivers; minSnrDb = none(float64)): string =
  ## One header and one totals line. The records measured whole are receiver gathers for
  ## `ssSources` (the receiver gathers' report). Includes the applied minimum in dB and
  ## leaves untested SNR counts blank.
  let whole = if side == ssSources: "receiver gathers measured whole: "
              else: "records measured whole: "
  result = csvLine("files", "traces", "killed", "bad", "stations", "stations with a bad trace",
    "stations lacking a component", $qfHeaderDead, $qfAllZero, $qfConstant, $qfClipped,
    $qfSpiky, $qfDcOffset, $qfNonFinite, NoisyTestedCsv, "noisy", WeakTestedCsv, "weak",
    "outside the template", "at no station", whole & $tuNoStation, whole & $tuNoSources,
    whole & $tuNoRecord, whole & $tuByChannel,
    "tested (SNR)", "low SNR", "minimum SNR (dB)")
  result.add csvLine($t.files, $t.traces, $t.killed, $t.bad, $t.stations, $t.badStations,
    $t.lacking, $t.counts[qfHeaderDead], $t.counts[qfAllZero], $t.counts[qfConstant],
    $t.counts[qfClipped], $t.counts[qfSpiky], $t.counts[qfDcOffset],
    $t.counts[qfNonFinite], $t.noisyTested, noiseCell(t.noisyTested, t.noisy),
    $t.weakTested, noiseCell(t.weakTested, t.weak), $t.outside, $t.noStation,
    $t.unknown[tuNoStation],
    $t.unknown[tuNoSources], $t.unknown[tuNoRecord], $t.unknown[tuByChannel],
    noiseCell(t.snrTested, t.snrTested), noiseCell(t.snrTested, t.lowSnr), minimumText(minSnrDb))
