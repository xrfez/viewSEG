## The survey a job joins to trace keys: the survey files' stations with their coordinates
## and X records, the join options and the station moves, taken from the map once and read
## in place by every job that needs them.
##
## `surveyStations` copies the stations of the survey files on the UI thread and
## `geometryOf` makes them one geometry with the relations: what the recorded fold, a trace
## quality scan, a job-count Add and a shot's status change join (`applySurvey`).
## `surveySignature` names the survey files as loaded, and `foldReason` says why they give no
## fold grid.
##
## A `JoinedSurvey` holds those inputs for the jobs. It is made on the UI thread once for
## each key (`joinedSurveyFor`: asked for again with the same key it is the one made before,
## and nothing is copied) and never changed after. Whoever starts a job keeps the `ref`
## until the job's work is back and gives the job its address. The geometry is made once,
## on the first job's thread that asks for it (`joinedGeometry`, `builtOnce`), and every
## later job of the same survey reads that one.

import std/[atomics, os, strutils, times]
import parseSEG
import jobs, join, stationmoves, survey

const
  Unbuilt = 0
  Building = 1
  Built = 2
  NoRelations* = "The survey has no relation (X) records: the pre-plot fold counts " &
    "the source and receiver pairs they list."
    ## Reason returned by `foldReason` without any X records.
  NoStations* = "The survey files give no source or receiver with coordinates."
    ## Reason returned by `foldReason` when either side lacks station positions.

type
  FoldStations* = object
    stations*: seq[Station]
    xs*, ys*: seq[float64]
    codes*: seq[uint16]
      ## receivers: each record's point code id (`codeNames`), 0 for none; a station given
      ## with several codes has a record for each
    codeNames*: seq[string] ## receivers: code id k names `codeNames[k - 1]`

  OnceGeometry* = object
    ## A geometry made once, by the first thread that asks for it (`builtOnce`), and read in
    ## place by every thread after.
    stage: Atomic[int] ## `Unbuilt`, `Building` or `Built`
    geometry: SurveyGeometry ## written only by the thread that builds it, before `Built`

  JoinedSurveyObj* = object of RootObj
    ## What a job joins to trace keys in memory, as the recorded fold joins it
    ## (`foldactual`): the survey files loaded on the map, the join options and the station
    ## moves. A file is never written. Made on the UI thread once for each `key`
    ## (`joinedSurveyFor`) and kept by the app; the jobs reach it by its address. The relations
    ## and the stations are made into one geometry once, on the first job's thread that needs
    ## it (`joinedGeometry`), and every later job of the same key reads that one.
    key*: string ## names what it holds
    relations: ref SurveyGeometry ## kept for `rel`; touched on the UI thread only
    rel: ptr SurveyGeometry
      ## the first survey file's X records; nil: no survey is joined, only the moves applied
    stations*: array[PointRole, FoldStations] ## the survey files' stations with coordinates
    options*: JoinOptions
    moves*: StationMoves
    joined: OnceGeometry ## `rel` and `stations` as one geometry, once built

  JoinedSurvey* = ref JoinedSurveyObj

var joinBuilds*: Atomic[int]
  ## How many times jobs made a joined survey's geometry: read only by tests.

func surveySignature*(s: Survey): string =
  ## Names the survey files as loaded (the layer's id, which a load makes anew,
  ## its path, size and time, and how many stations and X records it read):
  ## what a fold map depends on, apart from the bin sizes. A file read again
  ## is another survey, whatever its names.
  for i in 0 ..< s.layers.len:
    template l: untyped = s.layers[i]
    if l.origin == loSurveyFile:
      result.add $int(l.id) & "|" & l.path & "|" & $l.size & "|" & $l.modified.toUnix & "|" &
          $l.xRuns & "|" &
        $l.points[prSource].len & "|" & $l.points[prReceiver].len & ";"

func foldReason*(s: Survey): string =
  ## Why the survey cannot give a pre-plot fold; "" when it can.
  var (x, sources, receivers) = (false, false, false)
  for i in 0 ..< s.layers.len:
    template l: untyped = s.layers[i]
    if l.origin == loSurveyFile:
      x = x or l.xRuns > 0
      sources = sources or l.points[prSource].len > 0
      receivers = receivers or l.points[prReceiver].len > 0
  if not x: NoRelations
  elif not (sources and receivers): NoStations
  else: ""

func foldSentence*(msg: string): string =
  ## A message of the library that lays the fold grid or counts over it, as a sentence for
  ## the user.
  var m = msg
  if m.startsWith("surveyGrid: "): m = m["surveyGrid: ".len .. ^1]
  if "maxBins" in m:
    let cut = m.find(", more than maxBins")
    let detail = if cut >= 0: m[0 ..< cut] else: m
    "These bin sizes make too many bins for a map (the limit is " &
      $(1 shl 26) & "): " & detail & ". Give larger bins."
  else:
    m.strip(chars = {' ', '.'}) & "."

proc foldStations*(s: Survey): array[PointRole, FoldStations] =
  ## Copies the surveyed station coordinates and receiver codes in map layer order.
  for i in 0 ..< s.layers.len:
    template l: untyped = s.layers[i]
    if l.origin == loSurveyFile:
      template sources: untyped = l.points[prSource]
      for k in 0 ..< sources.len:
        if sources.station[k].known:
          result[prSource].stations.add sources.station[k]
          result[prSource].xs.add sources.index.x(k)
          result[prSource].ys.add sources.index.y(k)
      template receivers: untyped = result[prReceiver]
      var ids = newSeq[uint16](l.pointCodes.len + 1) # the layer's code ids → these
      for i, code in l.pointCodes:
        let at = receivers.codeNames.find(code)
        if at < 0: receivers.codeNames.add code
        ids[i + 1] = uint16(if at < 0: receivers.codeNames.len else: at + 1)
      template p: untyped = l.points[prReceiver]
      for k in 0 ..< p.len:
        let code = if l.receiverCode.len > 0: l.receiverCode[k] else: 0'u16
        if p.station[k].known and code != SeveralCodes:
          receivers.stations.add p.station[k]
          receivers.xs.add p.index.x(k)
          receivers.ys.add p.index.y(k)
          receivers.codes.add ids[code]
      for row in l.codedRows:
        receivers.stations.add row.station
        receivers.xs.add row.x
        receivers.ys.add row.y
        receivers.codes.add ids[row.code]

proc surveyStations*(s: Survey):
    tuple[relations: ref SurveyGeometry; stations: array[PointRole, FoldStations]] =
  ## The survey files' X records (the first file's that has some; nil for none) and their
  ## known stations with coordinates, copied: what a count, or a trace quality scan, joins
  ## to the files' keys (`geometryOf`).
  for i in 0..<s.layers.len:
    template layer: untyped = s.layers[i]
    if layer.origin == loSurveyFile and layer.xRuns > 0:
      result.relations = layer.relations
      break
  result.stations = foldStations(s)

proc geometryOf*(rel: ptr SurveyGeometry; stations: array[PointRole, FoldStations]):
    SurveyGeometry =
  ## The relations and the stations as one geometry: the survey a recorded count, or a trace
  ## quality scan, joins to the files' keys. The receivers go in as SPS records with their
  ## point codes, so the join picks each sensor's record as it does from the files (D89).
  result = rel[]
  for k, st in stations[prSource].stations:
    result.addSource(st.line, st.point, st.index, stations[prSource].xs[k],
      stations[prSource].ys[k])
  template receivers: untyped = stations[prReceiver]
  const Chunk = 4096 # records a call: the join's work, without a copy of them all
  var part = SpsFile(points: newSeqOfCap[SpsPoint](min(receivers.stations.len, Chunk)))
  for k, st in receivers.stations:
    let code = if k < receivers.codes.len: receivers.codes[k] else: 0'u16
    part.points.add SpsPoint(kind: pkReceiver, line: st.line, point: st.point,
      index: st.index.int, code: (if code == 0: "" else: receivers.codeNames[code - 1]),
      easting: receivers.xs[k], northing: receivers.ys[k], elevation: NaN)
    if part.points.len == Chunk or k == receivers.stations.high:
      result.addSps(part)
      part.points.setLen 0

proc builtOnce*[C: JobContext | ItemContext](o: ptr OnceGeometry; ctx: C;
    build: proc (g: var SurveyGeometry) {.gcsafe.}): ptr SurveyGeometry =
  ## The geometry of `o`, made by `build` on the first thread that asks for it; another that
  ## asks meanwhile waits for it, and sees its own cancel while it waits. A build that raises
  ## (a cancel) leaves it unmade, for the next thread that asks.
  while true:
    var stage = o.stage.load
    if stage == Built: return addr o.geometry
    if stage == Unbuilt and o.stage.compareExchange(stage, Building):
      try:
        build(o.geometry)
      except CatchableError:
        o.geometry = SurveyGeometry()
        o.stage.store Unbuilt
        raise
      o.stage.store Built
      return addr o.geometry
    ctx.checkCancelled()
    sleep 1

proc newJoinedSurvey*(relations: ref SurveyGeometry; stations: sink array[PointRole,
    FoldStations]; options = JoinOptions(); moves = StationMoves(); key = ""): JoinedSurvey =
  ## What a job joins (`JoinedSurveyObj`): `relations` (nil: none) and `stations`, the join
  ## `options` and the station `moves`, named `key`. The joined geometry is made later, by the
  ## first job that needs it.
  JoinedSurvey(key: key, relations: relations,
    rel: (if relations.isNil: nil else: addr relations[]), stations: stations,
    options: options, moves: moves)

proc joinedSurveyFor*(kept: RootRef; key: string; s: Survey; options: JoinOptions;
    moves: StationMoves): JoinedSurvey =
  ## `kept` when it is the joined survey named `key`: nothing is copied. Otherwise a new one
  ## of the survey files of `s` (`surveyStations`), `options` and `moves`, named `key`. Call
  ## on the UI thread, which alone changes `s`.
  if kept of JoinedSurvey and JoinedSurvey(kept).key == key: return JoinedSurvey(kept)
  var (relations, stations) = surveyStations(s)
  newJoinedSurvey(relations, move stations, options, moves, key)

proc joinedGeometry*(j: ptr JoinedSurveyObj; ctx: JobContext): ptr SurveyGeometry =
  ## The relations and the stations of `j` as one geometry (nil when `j` has no relations),
  ## made once for every job of `j` (`geometryOf`, as the recorded fold makes it).
  if j.rel == nil: return nil
  builtOnce(addr j.joined, ctx, proc (g: var SurveyGeometry) {.gcsafe.} =
    ctx.setPhase "gathering the survey"
    {.cast(gcsafe).}:
      g = geometryOf(j.rel, j.stations)
      discard joinBuilds.fetchAdd(1))
