## The project document (`project.nif`) and the note of who has a project
## open (`owner.nif`), as NIF text a person can read:
##
## ```
## (.nif27)
## (.vendor "viewSEG")
## (project
##  (version 1)
##  (name "Land 2026")
##  (created "2026-11-15T21:40:00Z")
##  (data (folder (path "../field/day1") (absolute "/mnt/field/day1")))
##  (survey
##   (file (kind sps) (role column) (copy "survey/files/land.sps")
##    (path "../survey/land.sps") (absolute "/mnt/survey/land.sps")
##    (size 4812733) (modified 1763200961 120000000) (quick "9a0c51f3e2d4b6a7"))
##   (join (trailingDigits false) (multiComponent false) (coordinates fill) ...)
##   (units (survey usFeet) (file usFeet) (surveyFromHeaders false) (fileFromHeaders true))
##   (notes "H20 Description of grid units: US survey feet")
##   (imported "2026-11-15T21:42:10Z")
##   (store (format 1) (bytes 31457280) (hash "51f3...") (sources 1200) (receivers 3954)
##    (relations 1200) (receiverRelations 0)))
##  (processing (dc none) (band bandPass) (f1 4.0) ...)
##  (displayPresets (preset "Section" (mode density) ...))
##  (outputPatterns (pattern "Line" (separator "_") (part "srcLine" (pad 5))
##   (part "text" (text "abc"))))
##  (outputPattern "Line"))
## ```
##
## A partly replaced SPS copy has an `(onlyKinds "RX")` field naming its accepted kinds.
## Without that field, all records in the copy are accepted.
##
## The project's coordinate reference system is `(crs (code "EPSG:2278") (name "NAD83 /
## Texas South Central (ftUS)") (unit usFeet) (epsg "v13.102") (wkt "PROJCRS[...]"))`, beside
## `survey`; one with no code is `(crs (wkt "...") (name "...") (custom true))`. Strings may
## hold anything. `unit` is a word, `epsg` the dataset version
## the code was looked up in. The systems of the survey files are one node after it:
## `(surveycrs (of "survey/files/a.sps" (size 10) (quick "...") (full "...") (crs (code
## "EPSG:4267") (from user))))`. An `of` names a copy as stored and
## gives its identity (`size`, `quick`, and `full` when known); it belongs to the copy with
## that name and that identity, so another file under the same name does not inherit it.
## `from` is one of `header`, `user` or `assumed`; `said` is what the header said (written
## when there is any). The program stores a system the user chose (`from user`) and does not
## store what the headers say; a copy with none has no system. An `of` that matches no copy
## is said, naming the file, and left out. A `crs` with neither code nor wkt, a string child that is
## not a string, `custom` that is not true or false, or a file's with no `from` or an unknown
## one is said and left out, the rest read. A child this version does not know, of `crs`,
## `of` or `surveycrs`, is kept and written back. A `crs` or `surveycrs` given twice, or an
## `of` for a copy that has one, is said and skipped: the first counts. A WKT over
## `MaxWktBytes` is said and its `crs` left out; a file's `crs` repeats the WKT only when it has
## no code. A document the reader would refuse (over `MaxNifBytes`, `MaxNifNodes` or
## `MaxNifDepth`) is refused by `projectDocumentProblem`, so the program does not save what it
## could not open. Both nodes sit at the top of the document, so an older program keeps them
## as children it does not know (`ProjectDoc.later`) and writes them back. Absent means none.
##
## The pictures under the map are `(underlays (underlay (name "ortho") (file (path
## "maps/ortho.tif") (absolute "/data/job/maps/ortho.tif")) (size 1) (modified 0 0) (quick
## "...") (shown true) (opacity 0.8) (crs (code "EPSG:32614") (from user))))`, the top one
## first, after `surveycrs`: a link to the file (`core/underlays`), its identity, and a system
## only when the user chose it. A picture with no file, a second of one file, one past
## `MaxUnderlays`, or a `crs` not `from user` is said and left out; an unknown child is
## kept and written back. Absent means none.
##
## Reading is forgiving and says what it did: what is missing keeps its
## default, what cannot be used is said with its line, and what this
## version does not know is kept (`ProjectDoc.later`) and written back as it
## was. A document of a later version than `ProjectVersion` reads as far as
## it can; the program then opens the project read-only.
##
## A shot log imported into the project is
## `(shotLogs (log (name ...) (file ...) (map (delimiter comma) (header true)
## (clock UTC) (unit metres) (role "FFID") ... (colname "") ...) (layout (sort "Y" desc)
## (col "Y" 9.5 hidden) ...)))`. `file` is a plain
## file name; the text is the copy under `shotlogs/`, not a node here. Absent
## means none. `(decimalComma true)` is written when a comma is the decimal
## point; absent reads as false. `layout` is how the grid shows the log: its sort, and
## its columns by name in the order shown, with their widths and whether hidden (absent:
## file order). A `colname` per column (written when a user
## defined column has a name) is that name, in column order. A project saved
## with the earlier role words (for example "UTC seconds" or "gun array") is
## read as the same columns under the present ones. A field this version does
## not know is kept and written back.
## A role that is not one, a map with more than `MaxShotLogColumns` columns,
## or a file that is not a plain name is said and left out.
##
## The column map used last is `(lastShotMap (map ...) (headerName "...") ...)`.
## `map` is written and read as a stored log's map. One `headerName` sits beside
## it per column. Absent means none. A field this version does not know is kept
## and written back. A role that is not one, more columns or header names than
## a stored map keeps, or a header name that cannot be used is said and the
## node is left out.
##
## An output file's name is `(outputPatterns (pattern "Line" (separator "_")
## (part "srcLine" (pad 5)) (part "text" (text "abc"))))` and
## `(outputPattern "Line")`, the label in use. A separator is written only
## when it is not a dot; a width only when it is not 0; text only for a text
## part. A part's kind is a fixed word (`PartKindWords`), not `$kind`, so a
## rename does not change a file. Absent means today's naming. At most
## `MaxOutputPatterns` patterns, `MaxPatternParts` parts each; a label is at
## most `MaxPatternName` characters and a text part at most `MaxPatternText`
## bytes. An unknown part word, a label given twice (without regard to case),
## or a pattern `patternProblem` refuses is said and left out, naming the
## pattern when it has a label. A child of a pattern, or of a part, that this
## version does not know is kept and written back. An extra child of a width,
## a text, a separator or the chosen label is not written back, and does not
## drop the value that is there. A chosen label that names no pattern, or one
## that is too long, reads as none, and is said.
##
## A SEG-Y text header template is `(outputTexts (text "Survey" (encoding "ascii")
## (line "C 1 {stem}") (line "")))` and `(outputText "Survey")`, the name in
## use; absent means the writer's own text. `(encoding "ebcdic")`, the
## default, is not written. A `(line "...")` is one card, cards 1 to 38 in
## order, a blank one an empty string; tokens in braces stay as typed
## (`core/outputtext`). At most `MaxOutputTexts` templates. An encoding that
## is not `ebcdic` or `ascii`, a name given twice (without regard to case), or
## a template `textProblem` refuses is said and left out. A child this
## version does not know is kept and written back; so is one of
## `(outputTexts)`. A chosen name that names no template reads as none, and
## is said.
##
## A SEG-Y binary file header set is `(outputBinaries (binary "Survey" (field
## "jobId" "7") (field "sweepLength" "10000")))` and `(outputBinary "Survey")`,
## the name in use; absent means no binary header value is set. A `(field
## "name" "value")` is one field of the library's binary header, its value
## a number as typed (`core/outputbinary`). At most `MaxOutputBinaries` sets.
## A set given twice (without regard to case) or one `binaryProblem` refuses
## is said and left out, the rest kept. A child this version does not know is
## kept and written back; so is one of `(outputBinaries)`. A chosen name that
## names no set reads as none, and is said.
##
## The auxiliary traces marked for correlation in every file of the project are
## `(auxMarks (aux 1 (ms 500.0)) (aux 3 (ms 0.0)))`: the position counts from 1 among a
## record's auxiliary traces, `ms` is the shift applied before correlating, positive
## later. A position given twice (the first counts), one outside what a mark may name, or a
## shift that is not a finite number a mark may hold is said and left out. A child this
## version does not know is kept and written back. Absent means no position is marked.
##
## A station moved during a deployment is
## `(stationMoves (move (line ...) (point ...) (index ...) (x ...) (y ...)))`.
## `fromTime` (the same absolute time as `TraceKeys.time`) and `elev` are
## written when given; a move with no `fromTime` holds for every trace of
## the station. Absent means no moves. The position is not written into the
## seismic file or the survey file.
##
## The edits that hold for one receiver from a record on are
## `(traceRules (rule (line ...) (point ...) (index ...) (component 2) (kind killed) (on true)
## (fromTime ...)))`; `(always true)` stands in place of `(fromTime)` for a rule that holds in
## all records. `(kind filter)` adds `(place after)` and a `(processing ...)` tree. Absent
## means none; an older program keeps the node as a child it does not know. A rule with no
## usable station, component, kind or time, one with both a time and `always`, and any past
## `MaxTraceRules`, is said and left out; a move is kept whatever their number, up to the
## document's own bounds (`MaxNifBytes`, `MaxNifNodes`).
##
## The sensors are `(sensors (sensor (component 2) (value 80.0) (unit vPerMPerS)))`: one
## per component, the sensitivity as typed and the unit it was typed in (`vPerMPerS`,
## `vPerInPerS`, `vPerMPerS2`, `vPerG`, `vPerBar`, `vPerPa`, `microVPerPa`), never
## converted. A row with no usable component, value or unit, a second row of one
## component, or one past `MaxSensors` is said and left out. A child this version does
## not know is kept and written back. Absent means no sensors.
##
## The job's QC limits are `(qcLimits (amplitude (clipRun 3) (clipTolerance 0.0)
## (spikeFactor 10.0) (spikeHalfWindowMs 20.0) (dcRatio 0.2) (outlierZ 3.5))
## (noise (area auto) (timeMs 100.0) (radius 500.0) (steps 8) (allLines false)
## (templateOnly true)) (positionTolerance 5.0))`. A field is written only when
## it was accepted. Absent amplitude fields are the library's; an absent noise
## or position field is today's settings, not a copy. A refused value is said
## once and left out: it does not count as set, and it is not written back as a
## number. A child this version does not know is kept and written back inside
## the part it was read in. Absent means none, so a project made earlier is
## written back without the node.

import std/[algorithm, math, options, sequtils, strutils, times, unicode]
import parseSEG
import analysis, breakmodel, crsdef, edits, identity, join, nif, outputbinary, outputnames,
    outputtext, processing, project, settings,
  qclimits, sensors, settingsnif, shotlog, stationindex, stationmoves, survey, tracerules,
      underlays,
  vendormaps, vibprofile

const
  KindNames: array[JoinFileKind, string] = ["sps", "p1", "csv"]
  RoleNames: array[CsvRole, string] = ["column", "sources", "receivers"]
  DelimNames: array[Delimiter, string] = ["comma", "tab", "semicolon", "spaces"]
  ClockNames: array[TimeClock, string] = ["UTC", "GPS"]
  LengthNames: array[shotlog.LengthUnit, string] = ["metres", "feet"]
  SplitNames: array[TimeSplit, string] = ["none", "found", "old"]
  MaxPatternText = 120 ## a text part, in bytes
  MaxVendorName = 200  ## a vendor field part's name, in bytes
  PartLaterTag = " "
    ## Marks unknown children of a part, kept in that pattern's later list
    ## and written back inside the part. Not a tag a document can hold.
  # A part kind's word in a file. Not `$kind`: renaming the enum must not
  # change a project.
  PartKindWords: array[NamePartKind, string] = [
    "stem", "text", "record", "srcLine", "srcPoint", "srcIndex", "rcvLine",
    "rcvPoint", "rcvIndex", "time", "systemSerial", "controller", "vibrator",
    "fileNumber", "sigLine", "sigStation", "shotId", "sweepId",
    "sensorSerial", "vendor"]

proc timeText(t: Time): string = t.utc.format("yyyy-MM-dd'T'HH:mm:ss'Z'")

proc parseTimeText(s: string; t: var Time): bool =
  try:
    t = parse(s, "yyyy-MM-dd'T'HH:mm:ss'Z'", utc()).toTime
    true
  except TimeParseError, ValueError:
    false

proc value(w: var NifWriter; tag: string; s: string) =
  w.open tag
  w.add s
  w.close

proc value(w: var NifWriter; tag: string; i: int64) =
  w.open tag
  w.add i
  w.close

proc value(w: var NifWriter; tag: string; b: bool) =
  w.open tag
  w.add b
  w.close

proc value(w: var NifWriter; tag: string; x: float64) =
  w.open tag
  w.add x
  w.close

proc finite(x: float64): bool {.inline.} =
  x == x and x != Inf and x != -Inf

proc writeMove(w: var NifWriter; m: StationMove) =
  w.open "move"
  w.value("line", m.station.line)
  w.value("point", m.station.point)
  w.value("index", int64(m.station.index))
  if m.fromTime.isSome: w.value("fromTime", m.fromTime.get)
  w.value("x", m.x)
  w.value("y", m.y)
  if m.elev.isSome: w.value("elev", m.elev.get)
  if m.note.len > 0: w.value("note", m.note)
  w.close

proc writeRule(w: var NifWriter; t: TraceRule) =
  w.open "rule"
  w.value("line", t.station.line)
  w.value("point", t.station.point)
  w.value("index", int64(t.station.index))
  w.value("component", int64(t.component))
  w.open "kind"
  w.ident $t.kind
  w.close
  w.value("on", t.on)
  if t.always: w.value("always", true)
  else: w.value("fromTime", t.fromTime)
  if t.kind == rkFilter:
    w.open "place"
    w.ident $t.filter.place
    w.close
    w.writeProcessing t.filter.spec
  w.close

proc writeSensors(w: var NifWriter; d: ProjectDoc) =
  w.open "sensors"
  for r in d.sensors:
    w.open "sensor"
    w.value("component", int64(r.component))
    w.value("value", r.value)
    w.open "unit"
    w.ident UnitWords[r.unit]
    w.close
    for n in r.later: w.add n
    w.close
  for n in d.sensorsLater: w.add n
  w.close

proc choice(w: var NifWriter; tag, name: string) =
  w.open tag
  w.ident name
  w.close

proc place(w: var NifWriter; p: ProjectPath) =
  if p.path.len > 0: w.value("path", p.path)
  if p.absolute.len > 0: w.value("absolute", p.absolute)

proc modified(w: var NifWriter; t: Time; tag = "modified") =
  w.open tag
  w.add t.toUnix
  w.add int64(t.nanosecond)
  w.close

const CrsOriginNames: array[CrsOrigin, string] = ["header", "user", "assumed"]

proc hasCrs(def: CrsDef): bool = def.code.len > 0 or def.wkt.len > 0

proc writeCrsChildren(w: var NifWriter; def: CrsDef; perFile: bool) =
  ## A file's system carries its definition only when it has no code: a code identifies it.
  if def.code.len > 0: w.value("code", def.code)
  if def.wkt.len > 0 and def.code.len == 0: w.value("wkt", def.wkt)
  if def.name.len > 0: w.value("name", def.name)
  if def.unit.len > 0:
    if isNifIdent(def.unit): w.choice("unit", def.unit)
    else: w.value("unit", def.unit)
  if def.epsgVersion.len > 0: w.value("epsg", def.epsgVersion)
  if def.wkt.len > 0 and def.code.len > 0 and not perFile: w.value("wkt", def.wkt)
  if def.custom: w.value("custom", true)

proc writeCrs(w: var NifWriter; def: CrsDef; later: openArray[NifNode]) =
  ## `(crs ...)` of the project; nothing for a system with neither code nor wkt (it could
  ## not be read back).
  if def.hasCrs:
    w.open "crs"
    w.writeCrsChildren(def, false)
    for n in later: w.add n
    w.close

proc writeSourceCrs(w: var NifWriter; c: SourceCrs; later: openArray[NifNode]) =
  if c.def.hasCrs:
    w.open "crs"
    w.writeCrsChildren(c.def, true)
    w.choice("from", CrsOriginNames[c.origin])
    if c.said.len > 0: w.value("said", c.said)
    for n in later: w.add n
    w.close

proc writeUnderlays(w: var NifWriter; d: ProjectDoc) =
  ## `(underlays (underlay ...) ...)`, the top picture first. The system of a picture is
  ## written only when the user chose it.
  w.open "underlays"
  for e in d.underlays:
    w.open "underlay"
    if e.name.len > 0: w.value("name", e.name)
    w.open "file"
    w.place ProjectPath(path: e.path, absolute: e.absolute)
    w.close
    if e.identified:
      w.value("size", e.size)
      w.modified e.modified
      w.value("quick", hex(e.quick))
    w.value("shown", e.shown)
    w.value("opacity", clampOpacity(e.opacity))
    if e.byAgent: w.value("agent", true)
    if e.crs.isSome and e.crs.get.origin == coUser: w.writeSourceCrs(e.crs.get, e.crsLater)
    for n in e.later: w.add n
    w.close
  for n in d.underlaysLater: w.add n
  w.close

proc writeSurveyCrs(w: var NifWriter; d: ProjectDoc) =
  ## `(surveycrs (of ...) ...)`: the survey files' systems, each with its copy's identity.
  var any = d.surveyCrsLater.len > 0
  for f in d.survey:
    if f.crs.isSome and f.crs.get.def.hasCrs: any = true
  if any:
    w.open "surveycrs"
    for f in d.survey:
      if f.crs.isSome and f.crs.get.def.hasCrs:
        w.open "of"
        w.add f.copy
        w.value("size", f.size)
        w.value("quick", hex(f.quick))
        if f.full != 0: w.value("full", hex(f.full))
        w.writeSourceCrs(f.crs.get, f.crsLater)
        for n in f.crsOfLater: w.add n
        w.close
    for n in d.surveyCrsLater: w.add n
    w.close

proc writeLimit(w: var NifWriter; tag: string; x: float64) =
  if finite(x): w.value(tag, x)

proc writeQcLimits(w: var NifWriter; d: JobLimits) =
  ## The job's QC limits. A field not accepted is left out. A child this version
  ## does not know is written back inside the part it was read in.
  w.open "qcLimits"
  if d.hasAmplitude or d.amplitudeLater.len > 0:
    let a = d.amplitude.keptAmplitude
    w.open "amplitude"
    if AmpKept.ClipRun in d.amplitudeSet: w.value("clipRun", int64(a.clipRun))
    if AmpKept.ClipTolerance in d.amplitudeSet: w.value("clipTolerance", a.clipTolerance)
    if AmpKept.SpikeFactor in d.amplitudeSet: w.value("spikeFactor", a.spikeFactor)
    if AmpKept.SpikeHalfWindow in d.amplitudeSet:
      w.value("spikeHalfWindowMs", a.spikeHalfWindowMs)
    if AmpKept.DcRatio in d.amplitudeSet: w.value("dcRatio", a.dcRatio)
    if AmpKept.OutlierZ in d.amplitudeSet: w.value("outlierZ", a.outlierZ)
    for n in d.amplitudeLater: w.add n
    w.close
  if d.hasNoise or d.noiseLater.len > 0:
    w.open "noise"
    if NoiseKept.Area in d.noiseSet: w.choice("area", NoiseChoiceNames[d.noise.choice])
    if NoiseKept.Time in d.noiseSet: w.value("timeMs", d.noise.edgeMs)
    if NoiseKept.Radius in d.noiseSet: w.value("radius", d.noise.radius)
    if NoiseKept.Steps in d.noiseSet: w.value("steps", int64(d.noise.steps))
    if NoiseKept.AllLines in d.noiseSet: w.value("allLines", d.noise.allLines)
    if NoiseKept.TemplateOnly in d.noiseSet: w.value("templateOnly", d.noise.templateOnly)
    for n in d.noiseLater: w.add n
    w.close
  if d.hasPositionTolerance: w.value("positionTolerance", d.positionTolerance)
  for n in d.later: w.add n
  w.close

proc writeVibProfile(w: var NifWriter; p: VibQcProfile) =
  ## The job's vibrator QC profile. A limit or a typed value that is not set
  ## is left out; a field this version does not know is written back.
  w.open "vibProfile"
  if finite(p.qcWindowMs): w.value("qcWindowMs", p.qcWindowMs)
  w.value("harmonics", int64(p.harmonics))
  w.choice("accelSet", $p.accelSet)
  w.open "limits"
  w.writeLimit("avgPhaseDeg", p.limits.avgPhaseDeg)
  w.writeLimit("peakPhaseDeg", p.limits.peakPhaseDeg)
  w.writeLimit("avgDistortionPct", p.limits.avgDistortionPct)
  w.writeLimit("peakDistortionPct", p.limits.peakDistortionPct)
  w.writeLimit("avgForcePct", p.limits.avgForcePct)
  w.writeLimit("peakForcePct", p.limits.peakForcePct)
  w.writeLimit("sweepMatchPct", p.limits.sweepMatchPct)
  w.writeLimit("sweepDelaySamples", p.limits.sweepDelaySamples)
  w.close
  if finite(p.forceScale.datCountsPerLbf) or finite(p.forceScale.vibAccMvPerCount):
    w.open "forceScale"
    if finite(p.forceScale.datCountsPerLbf):
      w.value("datCountsPerLbf", p.forceScale.datCountsPerLbf)
    if finite(p.forceScale.vibAccMvPerCount):
      w.value("vibAccMvPerCount", p.forceScale.vibAccMvPerCount)
    w.close
  # the project's one 100 % force (what an older document kept per vibrator and that differs
  # stays as it was read, with the one beside it, until a value is set)
  let one = if finite(p.forceHundredPct) or not finite(p.olderSingle.pct): p.hundredOf
    else: p.olderSingle
  if finite(one.pct): w.value("forceHundredPct", one.pct)
  if one.unit.len > 0: w.value("forceHundredUnit", one.unit)
  if one.setKnown: w.choice("forceHundredSet", $one.accelSet)
  if one.how == hhSweep: w.choice("hundredHow", "sweep")
  if finite(one.atPct): w.value("hundredAtPct", one.atPct)
  if finite(one.pct): # (typed or set from a sweep: where it was given)
    if one.file.len > 0: w.value("hundredFile", one.file)
    if one.vibrator > 0: w.value("hundredVibrator", int64(one.vibrator))
  for e in p.olderHundreds:
    # (a tag of its own: a reader that took one unit for every vibrator's value keeps these
    # as fields it does not know, and judges no vibrator on another's unit)
    w.open "vibratorHundred"
    w.value("vibrator", int64(e.vibrator))
    w.value("pct", e.pct)
    if e.unit.len > 0: w.value("unit", e.unit)
    if e.setKnown: w.choice("set", $e.accelSet)
    if e.how == hhSweep: w.choice("how", "sweep")
    if finite(e.atPct): w.value("atPct", e.atPct)
    if e.file.len > 0: w.value("file", e.file)
    w.close
  if p.judge == joWeighted: w.choice("judge", "made")
  if finite(p.madeReactionKg): w.value("madeReactionKg", p.madeReactionKg)
  if finite(p.madeBaseplateKg): w.value("madeBaseplateKg", p.madeBaseplateKg)
  if finite(p.forceHundredWeighted): w.value("forceHundredWeighted", p.forceHundredWeighted)
  if finite(p.targetPct): w.value("targetPct", p.targetPct)
  if p.referenceId.len > 0: w.value("referenceId", p.referenceId)
  if finite(p.topHz): w.value("topHz", p.topHz)
  if p.fromFile.len > 0: w.value("fromFile", p.fromFile)
  for n in p.later: w.add n
  w.close

proc writeShotMap(w: var NifWriter; s: StoredShotLog) =
  ## How to read the log. `decimalComma` is written only when true; absent
  ## reads as false. A field this version does not know is written back.
  w.open "map"
  w.choice("delimiter", $s.map.delimiter)
  if s.map.skipLines != 0: w.value("skipLines", int64(s.map.skipLines))
  w.value("header", s.map.hasHeader)
  if s.map.decimalComma: w.value("decimalComma", true)
  w.choice("clock", $s.map.clock)
  w.choice("unit", $s.map.lengthUnit)
  if s.map.dateTimePattern.len > 0: w.value("pattern", s.map.dateTimePattern)
  if s.map.timeSplit != tsNone: w.choice("timeSplit", SplitNames[s.map.timeSplit])
  for t in s.map.sentinels: w.value("sentinel", t)
  for role in s.map.roles: w.value("role", $role)
  var named = false
  for name in s.map.names:
    if name.len > 0: named = true
  if named:
    for col in 0 ..< s.map.roles.len:
      w.value("colname", if col < s.map.names.len: s.map.names[col] else: "")
  for n in s.mapLater: w.add n
  w.close

proc writeLastShotMap(w: var NifWriter; remembered: LastShotMap) =
  ## The column map used last, written as a stored log's map, with one header
  ## name beside it per column. A field this version does not know is written
  ## back.
  w.open "lastShotMap"
  var stored = StoredShotLog(map: remembered.map, mapLater: remembered.mapLater)
  w.writeShotMap stored
  for name in remembered.headers: w.value("headerName", name)
  for n in remembered.later: w.add n
  w.close

proc writeShotLog(w: var NifWriter; s: StoredShotLog) =
  ## One stored shot log: its name, the copy's file name, and its map.
  w.open "log"
  w.value("name", s.name)
  w.value("file", s.file)
  w.writeShotMap s
  w.writeLayout s.layout
  for n in s.later: w.add n
  w.close

proc writeVibWeights(w: var NifWriter; m: VibJobWeights) =
  ## The job's vibrator weights, in kilograms. One not set is left out; a field
  ## this version does not know is written back. Not a file header's weights.
  w.open "vibWeights"
  if finite(m.holdDownKg): w.value("holdDownKg", m.holdDownKg)
  if finite(m.baseplateMassKg): w.value("baseplateMassKg", m.baseplateMassKg)
  if finite(m.reactionMassKg): w.value("reactionMassKg", m.reactionMassKg)
  for n in m.later: w.add n
  w.close

proc writeNamePart(w: var NifWriter; part: NamePart; index: int; later: openArray[NifNode]) =
  w.open "part"
  w.add PartKindWords[part.kind]
  if part.pad != 0: w.value("pad", int64(part.pad))
  if part.kind in {npText, npVendor}: w.value("text", part.text)
  for n in later:
    if n.kind == nkTree and n.tag == PartLaterTag and n.kids.len >= 1 and
        n.kids[0].kind == nkInt and n.kids[0].intVal == int64(index):
      for j in 1 ..< n.kids.len: w.add n.kids[j]
  w.close

proc writeOutputPattern(w: var NifWriter; p: OutputPattern; later: openArray[NifNode]) =
  w.open "pattern"
  w.add p.name
  if p.separator != nsDot: w.value("separator", $p.separator)
  for i, part in p.parts: w.writeNamePart(part, i, later)
  for n in later:
    if n.kind != nkTree or n.tag != PartLaterTag: w.add n
  w.close

proc writeOutputPatterns(w: var NifWriter; d: ProjectDoc) =
  ## Name patterns in an `(outputPatterns ...)` tree. A separator is written
  ## only when it is not a dot, a width only when it is not 0, and text only
  ## for a text part. A child of a pattern, or of a part, that this version
  ## does not know is written back.
  w.open "outputPatterns"
  var none: seq[NifNode] = @[]
  for i, p in d.outputPatterns:
    if i < d.outputPatternLater.len: w.writeOutputPattern(p, d.outputPatternLater[i])
    else: w.writeOutputPattern(p, none)
  for n in d.outputPatternsLater: w.add n
  w.close

proc writeOutputText(w: var NifWriter; t: OutputText; later: openArray[NifNode]) =
  w.open "text"
  w.add t.name
  if t.encoding != teEbcdic: w.value("encoding", $t.encoding)
  for line in t.lines: w.value("line", line)
  for n in later: w.add n
  w.close

proc writeOutputBinary(w: var NifWriter; b: OutputBinary; later: openArray[NifNode]) =
  w.open "binary"
  w.add b.name
  for e in b.entries:
    w.open "field"
    w.add e.field
    w.add e.value
    w.close
  for n in later: w.add n
  w.close

proc writeOutputBinaries(w: var NifWriter; d: ProjectDoc) =
  ## Binary header sets in an `(outputBinaries ...)` tree. A child this
  ## version does not know is written back.
  w.open "outputBinaries"
  var none: seq[NifNode] = @[]
  for i, b in d.outputBinaries:
    if i < d.outputBinaryLater.len: w.writeOutputBinary(b, d.outputBinaryLater[i])
    else: w.writeOutputBinary(b, none)
  for n in d.outputBinariesLater: w.add n
  w.close

proc writeOutputTexts(w: var NifWriter; d: ProjectDoc) =
  ## Text header templates in an `(outputTexts ...)` tree; an encoding only
  ## when it is not EBCDIC. A child this version does not know is written back.
  w.open "outputTexts"
  var none: seq[NifNode] = @[]
  for i, t in d.outputTexts:
    if i < d.outputTextLater.len: w.writeOutputText(t, d.outputTextLater[i])
    else: w.writeOutputText(t, none)
  for n in d.outputTextsLater: w.add n
  w.close

proc writeAuxMarks(w: var NifWriter; d: ProjectDoc) =
  w.open "auxMarks"
  for e in d.auxMarks:
    w.open "aux"
    w.add int64(e.position)
    w.value("ms", e.ms)
    w.close
  for n in d.auxMarksLater: w.add n
  w.close

func limitWords(limit: NifLimit; bytes: int): string =
  ## The sentence for a document over `limit` of the reader's: "" for none.
  result = ""
  case limit
  of nlNone: discard
  of nlBytes:
    result = "The project file would be larger than " & $(MaxNifBytes shr 20) &
      " MB and could not be opened again: it is not saved (it is " & $bytes & " bytes). " &
      "Remove some station moves or trace rules."
  of nlNodes:
    result = "The project has grown too large to save: it would hold more than " &
      $MaxNifNodes & " items and could not be opened again. Remove some station moves " &
      "or trace rules."
  of nlDepth:
    result = "The project document is nested deeper than " & $MaxNifDepth &
      " levels and could not be opened again, so it is not saved."

proc projectDocumentProblem*(text: string): string =
  ## Why the document `text` must not be saved: "" when it can be. The test is the reader's
  ## own walk (`nifProblem`), whatever wrote the text; `projectDocumentChecked` gives the same
  ## answer for a document it writes, from the writer's counts.
  result = ""
  if text.len > MaxNifBytes: result = limitWords(nlBytes, text.len)
  else:
    let (why, nodes) = nifProblem(text, "the project")
    if why.len > 0:
      if nodes > MaxNifNodes: result = limitWords(nlNodes, text.len)
      else:
        result = "The project document could not be opened again, so it is not saved (" &
          why & ")."

proc writeProject(d: ProjectDoc; moves: StationMoves; rules: TraceRules): NifWriter =
  ## The writer holding the project document of `d`, its station moves and trace rules being
  ## `moves` and `rules`.
  var w = initNifWriter(breakDepth = 2)
  w.open "project"
  w.value("version", int64(ProjectVersion))
  if d.id.len > 0: w.value("id", d.id)
  w.value("name", d.name)
  if d.created != Time(): w.value("created", timeText(d.created))
  w.open "data"
  for f in d.data:
    w.open "folder"
    w.place f
    w.close
  w.close
  if d.hasSurvey or d.hasImport:
    w.open "survey"
    for f in d.survey:
      w.open "file"
      w.choice("kind", KindNames[f.kind])
      if f.kind == jkCsv: w.choice("role", RoleNames[f.role])
      var kinds = ""
      for kind in f.onlyKinds: kinds.add $kind
      if kinds.len > 0: w.value("onlyKinds", kinds)
      w.value("copy", f.copy)
      w.place f.original
      w.value("size", f.size)
      w.modified f.modified
      w.value("quick", hex(f.quick))
      if f.full != 0: w.value("full", hex(f.full))
      if f.changedModified != Time(): w.modified(f.changedModified, "changedModified")
      w.close
    w.writeJoinOptions(d.options)
    w.open "units"
    w.choice("survey", SurveyUnitWords[d.units.survey])
    w.choice("file", SurveyUnitWords[d.units.file])
    w.value("surveyFromHeaders", d.units.surveyFromHeaders)
    w.value("fileFromHeaders", d.units.fileFromHeaders)
    w.close
    if d.notes.len > 0:
      w.open "notes"
      for n in d.notes: w.add n
      w.close
    if d.imported != Time(): w.value("imported", timeText(d.imported))
    if d.hasStore:
      w.open "store"
      w.value("format", int64(d.store.format))
      w.value("bytes", d.store.bytes)
      w.value("hash", hex(d.store.hash))
      w.value("sources", int64(d.store.sources))
      w.value("receivers", int64(d.store.receivers))
      w.value("relations", int64(d.store.relations))
      w.value("receiverRelations", int64(d.store.receiverRelations))
      w.close
    w.close
  if d.crs.isSome: w.writeCrs(d.crs.get, d.crsLater)
  w.writeSurveyCrs d
  if d.underlays.len > 0 or d.underlaysLater.len > 0: w.writeUnderlays d
  if d.hasImport:
    w.open "importing"
    for f in d.importing:
      w.open "file"
      w.choice("kind", KindNames[f.kind])
      if f.kind == jkCsv: w.choice("role", RoleNames[f.role])
      w.place f.original
      if f.known:
        w.value("size", f.size)
        w.modified f.modified
        w.value("quick", hex(f.quick))
      w.close
    w.close
  w.value("referenceId", d.referenceId)
  for c in d.vibRoles: w.value("vibRole", c)
  for c in d.vibTops: w.value("vibTop", c)
  if d.hasVibProfile: w.writeVibProfile(d.vibProfile)
  if d.vibJobWeights.weightsSet: w.writeVibWeights(d.vibJobWeights)
  if d.qcLimits.stored: w.writeQcLimits(d.qcLimits)
  if moves.len > 0:
    w.open "stationMoves"
    for m in moves: w.writeMove m
    w.close
  if rules.len > 0:
    w.open "traceRules"
    for t in rules: w.writeRule t
    w.close
  if d.sensors.len > 0 or d.sensorsLater.len > 0: w.writeSensors d
  if d.lastFolder.len > 0: w.value("lastFolder", d.lastFolder)
  if d.includeSubfolders: w.value("includeSubfolders", true)
  case d.vendorChoice.mode
  of vmAutomatic: discard
  of vmNamed: w.value("vendorMap", d.vendorChoice.name)
  of vmNone: w.value("vendorMap", "") # (a named map is never empty)
  if d.hasProcessing: w.writeProcessing(d.processing)
  if d.hasPresets: w.writeDisplayPresets(d.displayPresets)
  if d.hasOutputPatterns: w.writeOutputPatterns(d)
  if d.outputPattern.len > 0: w.value("outputPattern", d.outputPattern)
  if d.hasOutputTexts: w.writeOutputTexts(d)
  if d.outputText.len > 0: w.value("outputText", d.outputText)
  if d.hasOutputBinaries: w.writeOutputBinaries(d)
  if d.outputBinary.len > 0: w.value("outputBinary", d.outputBinary)
  if d.auxMarks.len > 0 or d.auxMarksLater.len > 0: w.writeAuxMarks(d)
  if d.hasBreakModel: w.writeBreakModel(d.breakModel)
  if d.shotLogs.len > 0 or d.shotLogsLater.len > 0:
    w.open "shotLogs"
    for s in d.shotLogs: w.writeShotLog s
    for n in d.shotLogsLater: w.add n
    w.close
  if d.lastShotMap.isSome: w.writeLastShotMap(d.lastShotMap.get)
  for n in d.later: w.add n
  w.close
  w

proc projectDocument*(d: ProjectDoc): string =
  ## `d` as the project document (the module's documentation).
  writeProject(d, d.stationMoves, d.traceRules).finish

proc projectDocumentChecked*(d: ProjectDoc): tuple[text, problem: string] =
  ## `d` as the project document, and why it must not be saved ("" when it can be): the
  ## writer's own counts (`exceeded`) say whether the reader would refuse it, with no second
  ## walk over the text.
  let w = writeProject(d, d.stationMoves, d.traceRules)
  (w.finish, limitWords(w.exceeded, w.bytes))

proc fitsDocument*(d: ProjectDoc; moves: StationMoves; rules: TraceRules): bool =
  ## What the save would answer, exactly: whether the project document of `d`, with `moves`
  ## and `rules` for its station moves and trace rules, can be saved. It writes the document
  ## (the work the save does) and asks the writer's counts.
  writeProject(d, moves, rules).exceeded == nlNone

proc breaksDocument*(d: ProjectDoc; moves: StationMoves; rules: TraceRules): bool =
  ## Whether putting `moves` and `rules` into `d` is to be refused at the click: the document
  ## with them cannot be saved and the add is what makes it so, or the document did not save
  ## already and this makes it larger (in bytes or in nodes). An add or a replacement that
  ## leaves a document that does not save the same size or smaller is taken, so the user can
  ## work back to a document that saves; removals are never asked.
  let with = writeProject(d, moves, rules)
  if with.exceeded == nlNone: return false
  let now = writeProject(d, d.stationMoves, d.traceRules)
  if now.exceeded == nlNone: return true
  with.bytes > now.bytes or with.nodes > now.nodes

# ----------------------------------------------------------------- reading --

type Reading = object
  name: string
  problems: seq[string]
  said: int              ## every problem so far, the worded ones and the rest: `problems` stops wording
  crsNodes: seq[NifNode] ## the `(surveycrs)` nodes, taken up once the survey is read

proc problem(r: var Reading; n: NifNode; text: string) =
  inc r.said
  if r.problems.len < WordedProblems: r.problems.add r.name & " line " & $n.line & ": " & text
  else: r.problems.add ""

proc text(r: var Reading; n: NifNode; x: var string) =
  if n.kids.len == 1 and n.kids[0].kind == nkString: x = n.kids[0].text
  else: r.problem(n, "(" & n.tag & ") needs a string")

proc integer(r: var Reading; n: NifNode; x: var int64) =
  if n.kids.len == 1 and n.kids[0].kind == nkInt: x = n.kids[0].intVal
  else: r.problem(n, "(" & n.tag & ") needs a whole number")

proc count(r: var Reading; n: NifNode; x: var int) =
  var v = 0'i64
  r.integer(n, v)
  if v >= 0 and v <= high(int32): x = int(v)
  else: r.problem(n, "(" & n.tag & ") needs a count")

proc flag(r: var Reading; n: NifNode; x: var bool) =
  if n.kids.len == 1 and n.kids[0].kind == nkIdent and n.kids[0].text in ["true", "false"]:
    x = n.kids[0].text == "true"
  else: r.problem(n, "(" & n.tag & ") needs true or false")

proc choice[T: enum](r: var Reading; n: NifNode; names: array[T, string]; x: var T) =
  if n.kids.len == 1 and n.kids[0].kind == nkIdent:
    for v, name in names:
      if name == n.kids[0].text:
        x = v
        return
  r.problem(n, "(" & n.tag & ") needs one of " & names.join(", "))

proc time(r: var Reading; n: NifNode; x: var Time) =
  var s = ""
  r.text(n, s)
  if s.len > 0 and not parseTimeText(s, x): r.problem(n, "(" & n.tag & ") is not a time")

proc hash(r: var Reading; n: NifNode; x: var uint64) =
  var s = ""
  r.text(n, s)
  if s.len != 16 or not s.allCharsInSet(HexDigits):
    r.problem(n, "(" & n.tag & ") needs 16 hexadecimal digits")
  else: x = fromHex[uint64](s)

proc place(r: var Reading; n: NifNode; p: var ProjectPath): bool =
  ## Takes `(path ...)` and `(absolute ...)` of `n` into `p`; false for
  ## another node.
  result = true
  if n.isTree("path"): r.text(n, p.path)
  elif n.isTree("absolute"): r.text(n, p.absolute)
  else: result = false

proc folders(r: var Reading; n: NifNode; d: var ProjectDoc) =
  for c in n.kids:
    if c.isTree("folder"):
      var p = ProjectPath()
      for k in c.kids:
        if k.kind != nkTree or not r.place(k, p): discard # a later version's
      if p.path.len == 0 and p.absolute.len == 0: r.problem(c, "(folder) names no folder")
      elif d.data.len < MaxProjectData: d.data.add p
    else: r.problem(c, "(data) holds folders: (folder (path ...) (absolute ...))")

type CrsRead = object
  def: CrsDef
  origin: CrsOrigin
  said: string
  sawFrom: bool
  later: seq[NifNode]

proc crsWord(r: var Reading; n: NifNode; x: var string): bool =
  ## `(tag "text")`, or for a word `(tag word)`: `x`; false and said otherwise.
  result = n.kids.len == 1 and n.kids[0].kind in {nkString, nkIdent}
  if result: x = n.kids[0].text
  else: r.problem(n, "(" & n.tag & ") needs a string")

proc readCrs(r: var Reading; n: NifNode; perFile: bool; read: var CrsRead;
    owner = "survey file"): bool =
  ## The children of the `(crs ...)` node `n` into `read`; false, and said, when it cannot
  ## be used: it is then left out.
  result = true
  read = CrsRead(later: @[])
  for k in n.kids:
    if k.kind != nkTree:
      r.problem(k, "(crs) holds trees")
      result = false
    else:
      var ok = true
      case k.tag
      of "code": ok = r.crsWord(k, read.def.code)
      of "wkt":
        ok = r.crsWord(k, read.def.wkt)
        if ok and wktProblem(read.def.wkt).len > 0:
          r.problem(k, "(wkt) is not kept: " & wktProblem(read.def.wkt))
          read.def.wkt = ""
          ok = false
      of "name": ok = r.crsWord(k, read.def.name)
      of "unit": ok = r.crsWord(k, read.def.unit)
      of "epsg": ok = r.crsWord(k, read.def.epsgVersion)
      of "custom":
        let before = r.said
        r.flag(k, read.def.custom)
        ok = r.said == before
      of "from":
        if perFile:
          ok = false
          if k.kids.len == 1 and k.kids[0].kind == nkIdent:
            for v, word in CrsOriginNames:
              if word == k.kids[0].text:
                read.origin = v
                read.sawFrom = true
                ok = true
          if not ok:
            r.problem(k, "(from) needs one of " & CrsOriginNames.join(", "))
        else: read.later.add k
      of "said":
        if perFile: ok = r.crsWord(k, read.said)
        else: read.later.add k
      else: read.later.add k
      if not ok: result = false
  if result and not read.def.hasCrs:
    r.problem(n, "(crs) has neither a code nor a wkt")
    result = false
  if result and perFile and not read.sawFrom:
    r.problem(n, "(crs) of a " & owner &
      " needs (from header), (from user) or (from assumed)")
    result = false
  if not result: r.problem(n, "this (crs) is left out")

proc surveyCrsOf(r: var Reading; n: NifNode; d: var ProjectDoc) =
  ## One `(of "copy" (size ..) (quick ..) [(full ..)] (crs ..))`: the system of the copy of
  ## that name with that identity; said and left out when there is none, or it cannot be used.
  var copy = ""
  var size = -1'i64
  var quick, full = 0'u64
  var sawQuick = false
  var crs: Option[SourceCrs] = none(SourceCrs)
  var crsLater: seq[NifNode] = @[]
  var later: seq[NifNode] = @[]
  var ok = n.kids.len > 0 and n.kids[0].kind == nkString
  var damaged = false ## a field of the identity said so itself
  if ok: copy = n.kids[0].text
  else: r.problem(n, "(of) needs the name of a copy")
  for i, k in n.kids:
    if i > 0:
      if k.kind != nkTree:
        r.problem(k, "(of) holds trees")
        ok = false
      else:
        case k.tag
        of "size", "quick", "full":
          let before = r.said
          if k.tag == "size": r.integer(k, size)
          elif k.tag == "quick":
            r.hash(k, quick)
            sawQuick = true
          else: r.hash(k, full)
          if r.said != before: damaged = true
        of "crs":
          var read: CrsRead
          if r.readCrs(k, true, read):
            crs = some(SourceCrs(def: read.def, origin: read.origin, said: read.said))
            crsLater = read.later
          else: ok = false
        else: later.add k
  if damaged: ok = false
  elif ok and (size < 0 or not sawQuick or crs.isNone):
    r.problem(n, "(of \"" & copy & "\") needs (size), (quick) and (crs); it is left out")
    ok = false
  if ok:
    ok = false
    for f in d.survey.mitems:
      if f.copy == copy and f.size == size and f.quick == quick and
          (f.full == 0 or full == 0 or f.full == full):
        ok = true
        if f.crs.isSome:
          r.problem(n, "(of \"" & copy & "\") is given twice; the first counts.")
        else:
          f.crs = crs
          f.crsLater = crsLater
          f.crsOfLater = later
        break
    if not ok:
      r.problem(n, copy & " is no longer the file its coordinate system was stated for; " &
        "the system is left out")

proc surveyCrs(r: var Reading; n: NifNode; d: var ProjectDoc) =
  for c in n.kids:
    if c.isTree("of"): r.surveyCrsOf(c, d)
    else: d.surveyCrsLater.add c

proc isSurveyCopy(copy: string): bool =
  ## `copy` is `survey/files/<name>` with `<name>` a plain file name: not
  ## empty, not `.` or `..`, and without a separator or a drive colon.
  const Prefix = SurveyCopies & "/"
  if not copy.startsWith(Prefix): return false
  let name = copy[Prefix.len .. ^1]
  name.len > 0 and name notin [".", ".."] and name.find({'/', '\\', ':'}) < 0

proc surveyFile(r: var Reading; n: NifNode; d: var ProjectDoc) =
  var f = SurveyCopy()
  for k in n.kids:
    if k.kind != nkTree: r.problem(k, "(file) holds trees")
    elif r.place(k, f.original): discard
    else:
      case k.tag
      of "kind": r.choice(k, KindNames, f.kind)
      of "role": r.choice(k, RoleNames, f.role)
      of "onlyKinds":
        var kinds = ""
        r.text(k, kinds)
        for kind in SurveyContent:
          if ($kind)[0] in kinds: f.onlyKinds.incl kind
      of "copy": r.text(k, f.copy)
      of "size": r.integer(k, f.size)
      of "modified":
        if k.kids.len == 2 and k.kids[0].kind == nkInt and k.kids[1].kind == nkInt and
            k.kids[1].intVal in 0 ..< 1_000_000_000:
          f.modified = initTime(k.kids[0].intVal, int(k.kids[1].intVal))
        else: r.problem(k, "(modified) needs seconds and nanoseconds")
      of "quick": r.hash(k, f.quick)
      of "full": r.hash(k, f.full)
      of "changedModified":
        if k.kids.len == 2 and k.kids[0].kind == nkInt and k.kids[1].kind == nkInt and
            k.kids[1].intVal in 0 ..< 1_000_000_000:
          f.changedModified = initTime(k.kids[0].intVal, int(k.kids[1].intVal))
      else: discard
  if f.copy.len == 0: r.problem(n, "a survey file names no copy; it is left out")
  elif not f.copy.isSurveyCopy:
    r.problem(n, "a survey file's copy is not a file in survey/files; it is left out")
  else: d.survey.add f

proc importFiles(r: var Reading; n: NifNode; d: var ProjectDoc) =
  for c in n.kids:
    if c.isTree("file"):
      var f = ImportFile()
      for k in c.kids:
        if k.kind != nkTree: r.problem(k, "(file) holds trees")
        elif r.place(k, f.original): discard
        elif k.tag == "kind": r.choice(k, KindNames, f.kind)
        elif k.tag == "role": r.choice(k, RoleNames, f.role)
        elif k.tag == "size": r.integer(k, f.size)
        elif k.tag == "modified":
          if k.kids.len == 2 and k.kids[0].kind == nkInt and k.kids[1].kind == nkInt and
              k.kids[1].intVal in 0 ..< 1_000_000_000:
            f.modified = initTime(k.kids[0].intVal, int(k.kids[1].intVal))
          else: r.problem(k, "(modified) needs seconds and nanoseconds")
        elif k.tag == "quick":
          r.hash(k, f.quick)
          f.known = true
      if f.original.path.len == 0 and f.original.absolute.len == 0:
        r.problem(c, "an imported file names no original; it is left out")
      elif d.importing.len < 4096: d.importing.add f
    else: r.problem(c, "(importing) holds files")

proc units(r: var Reading; n: NifNode; u: var JoinUnits) =
  for k in n.kids:
    if k.isTree("survey"): r.choice(k, SurveyUnitWords, u.survey)
    elif k.isTree("file"): r.choice(k, SurveyUnitWords, u.file)
    elif k.isTree("surveyFromHeaders"): r.flag(k, u.surveyFromHeaders)
    elif k.isTree("fileFromHeaders"): r.flag(k, u.fileFromHeaders)

func finiteValue(x: float64): bool {.inline.} =
  x == x and x != Inf and x != -Inf

proc finiteNumber(n: NifNode; x: var float64): bool =
  ## Whether `n` is `(tag v)` with `v` a finite number.
  if n.kids.len != 1: return false
  case n.kids[0].kind
  of nkFloat: x = n.kids[0].floatVal
  of nkInt: x = float64(n.kids[0].intVal)
  else: return false
  finiteValue(x)

const TimeBounds = " (UTC seconds from 1970, no further from it than " &
  $int64(MaxKeptTime) & ")"

proc readMove(r: var Reading; n: NifNode; moves: var StationMoves) =
  ## One `(move ...)`. A move without a line, a point, an x or a y, or with a
  ## `fromTime` or an index that is not usable, or whose line or point
  ## `stationKey` cannot store, is left out. An elevation that is not a
  ## number is said and left out; the move is kept. A field this version
  ## does not know is skipped.
  var
    line, point, x, y: float64
    index: int16
    fromTime, elev: Option[float64]
    note = ""
    hasLine, hasPoint, hasX, hasY, badFrom, badIndex, badElev: bool
  for k in n.kids:
    if k.kind != nkTree: r.problem(k, "(move) holds trees")
    else:
      case k.tag
      of "line":
        if finiteNumber(k, line): hasLine = true
        else: r.problem(k, "(line) needs a number")
      of "point":
        if finiteNumber(k, point): hasPoint = true
        else: r.problem(k, "(point) needs a number")
      of "index":
        if k.kids.len == 1 and k.kids[0].kind == nkInt and
            k.kids[0].intVal >= low(int16).int64 and k.kids[0].intVal <= high(int16).int64:
          index = int16(k.kids[0].intVal)
        else:
          badIndex = true
          r.problem(k, "(index) needs a whole number from " & $low(int16) & " to " &
            $high(int16))
      of "fromTime":
        var t = 0.0
        if finiteNumber(k, t) and keptTime(t): fromTime = some(t)
        else:
          badFrom = true
          r.problem(k, "(fromTime) needs a time" & TimeBounds)
      of "x":
        if finiteNumber(k, x): hasX = true
        else: r.problem(k, "(x) needs a number")
      of "y":
        if finiteNumber(k, y): hasY = true
        else: r.problem(k, "(y) needs a number")
      of "elev":
        var z = 0.0
        if finiteNumber(k, z): elev = some(z)
        else:
          badElev = true
          r.problem(k, "(elev) needs a number; the move is kept without an elevation")
      of "note": r.text(k, note)
      else: discard
  if badFrom or badIndex or not hasLine or not hasPoint or not hasX or not hasY:
    r.problem(n, "a station move is left out")
  else:
    if badElev: elev = none(float64)
    let key = stationKey(line, point, index)
    if not finiteValue(key.line) or not finiteValue(key.point):
      r.problem(n, "a station's line or point cannot be stored; the move is left out")
    else:
      moves.add StationMove(station: StationKey(line: line, point: point, index: index),
        fromTime: fromTime, x: x, y: y, elev: elev, note: cleanNote(note)), high(int)

proc readMoves(r: var Reading; n: NifNode; moves: var StationMoves) =
  for c in n.kids:
    if c.isTree("move"): r.readMove(c, moves)
    else: r.problem(c, "(stationMoves) holds moves")

proc wordOf[T: enum](word: string; x: var T): bool =
  ## Puts the value of `T` spelled `word` into `x`; false when none is.
  for v in T:
    if $v == word:
      x = v
      return true

proc readRule(r: var Reading; n: NifNode; rules: var TraceRules) =
  ## One `(rule ...)`. A rule without a usable line, point, component, kind or time is said
  ## and left out; so is one the list has no room for.
  var
    rule = TraceRule(on: true, filter: OwnFilter())
    kind = ""
    place = ""
    index: int16
    hasLine, hasPoint, hasComponent, hasFrom, bad: bool
    spec = Processing()
    hasSpec = false
  for k in n.kids:
    if k.kind != nkTree: r.problem(k, "(rule) holds trees")
    else:
      case k.tag
      of "line":
        if finiteNumber(k, rule.station.line): hasLine = true
        else: r.problem(k, "(line) needs a number")
      of "point":
        if finiteNumber(k, rule.station.point): hasPoint = true
        else: r.problem(k, "(point) needs a number")
      of "index":
        if k.kids.len == 1 and k.kids[0].kind == nkInt and
            k.kids[0].intVal >= low(int16).int64 and k.kids[0].intVal <= high(int16).int64:
          index = int16(k.kids[0].intVal)
        else:
          bad = true
          r.problem(k, "(index) needs a whole number from " & $low(int16) & " to " &
            $high(int16))
      of "component":
        if k.kids.len == 1 and k.kids[0].kind == nkInt and k.kids[0].intVal in 0 .. 255:
          rule.component = int(k.kids[0].intVal)
          hasComponent = true
        else: r.problem(k, "(component) needs a whole number from 0 to 255")
      of "kind":
        if k.kids.len == 1 and k.kids[0].kind == nkIdent: kind = k.kids[0].text
        else: r.problem(k, "(kind) needs a word")
      of "place":
        if k.kids.len == 1 and k.kids[0].kind == nkIdent: place = k.kids[0].text
        else: r.problem(k, "(place) needs a word")
      of "on": r.flag(k, rule.on)
      of "always": r.flag(k, rule.always)
      of "fromTime":
        if finiteNumber(k, rule.fromTime) and keptTime(rule.fromTime): hasFrom = true
        else: r.problem(k, "(fromTime) needs a time" & TimeBounds)
      of "processing":
        spec = readProcessing(k, "project", Processing(), r.problems)
        hasSpec = true
      else: discard
  if rule.always and hasFrom:
    r.problem(n, "a trace rule is left out: it gives both a start time and all records")
    return
  if bad or not hasLine or not hasPoint or not hasComponent or not (hasFrom or rule.always) or
      not wordOf(kind, rule.kind):
    r.problem(n, "a trace rule is left out")
    return
  rule.station.index = index
  if rule.kind == rkFilter:
    rule.filter.spec = spec
    if place.len > 0 and not wordOf(place, rule.filter.place):
      r.problem(n, "\"" & place & "\" is not after or instead; after is used")
  if not rules.put(rule, MaxTraceRules, MaxTraceRules):
    r.problem(n, "a trace rule is left out: it cannot be kept")

proc readRules(r: var Reading; n: NifNode; rules: var TraceRules) =
  for c in n.kids:
    if c.isTree("rule"): r.readRule(c, rules)
    else: r.problem(c, "(traceRules) holds rules")

proc readUnderlay(r: var Reading; n: NifNode; d: var ProjectDoc) =
  ## One `(underlay ...)`: left out, and said, when it names no file or is the same picture
  ## as an earlier one; a child this version does not know is kept.
  var
    e = initUnderlayEntry("", "")
    p = ProjectPath()
    sawFile, sawCrs, sawSize, sawModified, sawQuick: bool
    size = 0'i64
    modified = Time()
    quick = 0'u64
  for k in n.kids:
    if k.kind != nkTree: r.problem(k, "(underlay) holds trees")
    else:
      case k.tag
      of "name": r.text(k, e.name)
      of "file":
        if sawFile: r.problem(k, "(file) is given twice; the first counts.")
        else:
          sawFile = true
          for f in k.kids:
            if f.kind != nkTree or not r.place(f, p): discard
      of "size":
        var v = 0'i64
        let before = r.said
        r.integer(k, v)
        if r.said > before: discard
        elif v < 0: r.problem(k, "(size) needs a count")
        else:
          size = v
          sawSize = true
      of "modified":
        if k.kids.len == 2 and k.kids[0].kind == nkInt and k.kids[1].kind == nkInt and
            k.kids[1].intVal in 0 ..< 1_000_000_000:
          modified = initTime(k.kids[0].intVal, int(k.kids[1].intVal))
          sawModified = true
        else: r.problem(k, "(modified) needs seconds and nanoseconds")
      of "quick":
        var v = 0'u64
        let before = r.said
        r.hash(k, v)
        if r.said == before:
          quick = v
          sawQuick = true
      of "shown": r.flag(k, e.shown)
      of "agent": r.flag(k, e.byAgent)
      of "opacity":
        var x = 0.0
        if finiteNumber(k, x): e.opacity = clampOpacity(x)
        else: r.problem(k, "(opacity) needs a number from 0 to 1")
      of "crs":
        var read: CrsRead
        if r.readCrs(k, true, read, "picture"):
          if read.origin != coUser:
            r.problem(k, "only a system the user chose is kept; this (crs) is left out")
          elif systemProblem(read.def).len > 0:
            r.problem(k, systemProblem(read.def) & "; this (crs) is left out")
          elif sawCrs: r.problem(k, "(crs) is given twice; the first counts.")
          else:
            sawCrs = true
            e.crs = some(SourceCrs(def: read.def, origin: coUser, said: read.said))
            e.crsLater = read.later
      else: e.later.add k
  e.path = p.path
  e.absolute = p.absolute
  if sawSize and sawModified and sawQuick:
    e.identified = true
    e.size = size
    e.modified = modified
    e.quick = quick
  elif sawSize or sawModified or sawQuick:
    r.problem(n, "a picture's identity needs (size), (modified) and (quick); it is left out")
  let bad = e.entryProblem
  if bad.len > 0: r.problem(n, bad & "; this picture is left out")
  elif d.underlays.findPicture(e) >= 0:
    r.problem(n, "a picture under the map is named twice; the first counts.")
  elif d.underlays.len >= MaxUnderlays:
    r.problem(n, "too many pictures under the map; this one is left out")
  else: d.underlays.add e

proc readUnderlays(r: var Reading; n: NifNode; d: var ProjectDoc) =
  for c in n.kids:
    if c.isTree("underlay"): r.readUnderlay(c, d)
    elif c.kind == nkTree: d.underlaysLater.add c
    else: r.problem(c, "(underlays) holds pictures")

proc readSensor(r: var Reading; n: NifNode; d: var ProjectDoc) =
  ## One `(sensor ...)`: left out, and said, when its component, value or unit is not
  ## usable, when the component has a row already or the table is full.
  var
    row = SensorRow()
    component = 0'i64
    hasComponent, hasValue, hasUnit: bool
  for k in n.kids:
    if k.kind != nkTree: r.problem(k, "(sensor) holds trees")
    else:
      case k.tag
      of "component":
        if k.kids.len == 1 and k.kids[0].kind == nkInt and k.kids[0].intVal in 1'i64 .. 255:
          component = k.kids[0].intVal
          hasComponent = true
        else: r.problem(k, "(component) needs a whole number from 1 to 255")
      of "value":
        if finiteNumber(k, row.value): hasValue = true
        else: r.problem(k, "(value) needs a number")
      of "unit":
        if k.kids.len == 1 and k.kids[0].kind == nkIdent:
          for u in SensitivityUnit:
            if UnitWords[u].len > 0 and UnitWords[u] == k.kids[0].text:
              row.unit = u
              hasUnit = true
        if not hasUnit: r.problem(k, "(unit) needs one of " & OfferedUnits.mapIt(
          UnitWords[it]).join(", "))
      else: row.later.add k
  row.component = uint8(component)
  if not (hasComponent and hasValue and hasUnit):
    r.problem(n, "a sensor is left out")
  elif not row.sensorOk:
    r.problem(n, "a sensitivity out of range is left out")
  elif d.sensors.find(row.component) >= 0:
    r.problem(n, "a second sensor of one component is left out")
  elif not d.sensors.put(row):
    r.problem(n, "too many sensors; this one is left out")

proc readSensors(r: var Reading; n: NifNode; d: var ProjectDoc) =
  for c in n.kids:
    if c.isTree("sensor"): r.readSensor(c, d)
    elif c.kind == nkTree: d.sensorsLater.add c
    else: r.problem(c, "(sensors) holds sensors")

proc store(r: var Reading; n: NifNode; s: var StoreInfo) =
  for k in n.kids:
    if k.kind == nkTree:
      case k.tag
      of "format": r.count(k, s.format)
      of "bytes": r.integer(k, s.bytes)
      of "hash": r.hash(k, s.hash)
      of "sources": r.count(k, s.sources)
      of "receivers": r.count(k, s.receivers)
      of "relations": r.count(k, s.relations)
      of "receiverRelations":
        r.count(k, s.receiverRelations)
        s.splitKnown = true
      else: discard

proc survey(r: var Reading; n: NifNode; d: var ProjectDoc) =
  for c in n.kids:
    if c.kind != nkTree: r.problem(c, "(survey) holds trees")
    else:
      case c.tag
      of "file": r.surveyFile(c, d)
      of "join": d.options = readJoinOptions(c, r.name, d.options, r.problems)
      of "units": r.units(c, d.units)
      of "notes":
        for v in c.kids:
          if v.kind == nkString: d.notes.add v.text
      of "imported": r.time(c, d.imported)
      of "store": r.store(c, d.store)
      else: discard

proc number(r: var Reading; n: NifNode; range: SettingRange; x: var float64) =
  ## `(tag v)`: `x` = v when it is a number `range` allows.
  if n.kids.len == 1 and n.kids[0].kind in {nkFloat, nkInt}:
    let v = if n.kids[0].kind == nkFloat: n.kids[0].floatVal
            else: float64(n.kids[0].intVal)
    if range.allows(v): x = v
    else: r.problem(n, "(" & n.tag & ") needs a number " & range.words)
  else: r.problem(n, "(" & n.tag & ") needs a number")

proc whole(r: var Reading; n: NifNode; lo, hi: int; x: var int) =
  if n.kids.len == 1 and n.kids[0].kind == nkInt and n.kids[0].intVal >= lo and
      n.kids[0].intVal <= hi:
    x = int(n.kids[0].intVal)
  else:
    r.problem(n, "(" & n.tag & ") needs a whole number from " & $lo & " to " & $hi)

proc accel(r: var Reading; n: NifNode; x: var AccelSet): bool =
  ## Sets `x` when `n` names A or B. A bad value is a problem and `x` is left.
  if n.kids.len == 1 and n.kids[0].kind == nkIdent:
    for v in AccelSet:
      if $v == n.kids[0].text:
        x = v
        return true
  r.problem(n, "(" & n.tag & ") needs A or B")

proc limits(r: var Reading; n: NifNode; p: var VibQcProfile) =
  ## A limit written is on; one left out is off. `sweepMatchPct` and `sweepDelaySamples` left
  ## out stay at their defaults, so an older document keeps those checks. A field not known
  ## is kept.
  p.limits = QcLimits(avgPhaseDeg: NaN, peakPhaseDeg: NaN, avgDistortionPct: NaN,
    peakDistortionPct: NaN, avgForcePct: NaN, peakForcePct: NaN)
  for l in n.kids:
    if l.kind != nkTree: r.problem(l, "(limits) holds trees")
    else:
      case l.tag
      of "avgPhaseDeg": r.number(l, NumberRange, p.limits.avgPhaseDeg)
      of "peakPhaseDeg": r.number(l, NumberRange, p.limits.peakPhaseDeg)
      of "avgDistortionPct": r.number(l, NumberRange, p.limits.avgDistortionPct)
      of "peakDistortionPct": r.number(l, NumberRange, p.limits.peakDistortionPct)
      of "avgForcePct": r.number(l, NumberRange, p.limits.avgForcePct)
      of "peakForcePct": r.number(l, NumberRange, p.limits.peakForcePct)
      of "sweepMatchPct": r.number(l, SweepMatchRange, p.limits.sweepMatchPct)
      of "sweepDelaySamples": r.number(l, SweepDelayRange, p.limits.sweepDelaySamples)
      else: p.later.add l

proc forceScale(r: var Reading; n: NifNode; p: var VibQcProfile) =
  for k in n.kids:
    if k.kind != nkTree: r.problem(k, "(forceScale) holds trees")
    else:
      case k.tag
      of "datCountsPerLbf": r.number(k, ForceScaleRange, p.forceScale.datCountsPerLbf)
      of "vibAccMvPerCount": r.number(k, ForceScaleRange, p.forceScale.vibAccMvPerCount)
      else: p.later.add k

proc hundredUnit(r: var Reading; n: NifNode; unit: var string) =
  ## `(tag "N")`: `unit` when it is one of `HundredUnits`; another is a problem and `unit` stays.
  var said = ""
  r.text(n, said)
  if said in HundredUnits: unit = said
  else: r.problem(n, "(" & n.tag & ") needs one of counts, pound-counts and N")

proc addHundred(r: var Reading; n: NifNode; into: var seq[VibHundred]; e: VibHundred) =
  ## `e` added to `into`: one value per vibrator, the last, as a later write would leave it; a
  ## vibrator given again is a problem.
  if into.anyIt(it.vibrator == e.vibrator):
    r.problem(n, "(" & n.tag & ") of vibrator " & $e.vibrator &
      " is given more than once: the last is kept")
    into.keepItIf(it.vibrator != e.vibrator)
  into.add e

proc vibProfile(r: var Reading; n: NifNode; d: var ProjectDoc) =
  ## One profile. A field this version does not know is kept and written back.
  d.hasVibProfile = true
  var unitless: seq[VibHundred] = @[]
  for c in n.kids:
    if c.kind != nkTree: r.problem(c, "(vibProfile) holds trees")
    else:
      case c.tag
      of "qcWindowMs": r.number(c, WindowMsRange, d.vibProfile.qcWindowMs)
      of "harmonics": r.whole(c, int(HarmonicRange.lo), int(HarmonicRange.hi),
          d.vibProfile.harmonics)
      of "accelSet": discard r.accel(c, d.vibProfile.accelSet)
      of "limits": r.limits(c, d.vibProfile)
      of "forceScale": r.forceScale(c, d.vibProfile)
      of "forceHundredPct": r.number(c, ForceHundredRange, d.vibProfile.forceHundredPct)
      of "forceHundredUnit": r.hundredUnit(c, d.vibProfile.forceHundredUnit)
      of "forceHundredSet":
        if r.accel(c, d.vibProfile.forceHundredSet):
          d.vibProfile.forceHundredSetKnown = true
      of "targetPct": r.number(c, TargetPctRange, d.vibProfile.targetPct)
      of "hundredHow":
        if c.kids.len == 1 and c.kids[0].kind == nkIdent and c.kids[0].text == "sweep":
          d.vibProfile.hundredHow = hhSweep
        else: r.problem(c, "(hundredHow) needs sweep")
      of "hundredAtPct": r.number(c, TargetPctRange, d.vibProfile.hundredAtPct)
      of "hundredFile": r.text(c, d.vibProfile.hundredFile)
      of "hundredVibrator": r.whole(c, 1, 1_000_000, d.vibProfile.hundredVibrator)
      of "vibratorHundred", "hundredFor":
        # `hundredFor` was written with one unit for every vibrator's value: its unit is not
        # known, so it is not applied until it is set again, and it stands over a value of the
        # same vibrator written before it (the older version set it last)
        var e = VibHundred()
        for k in c.kids:
          if k.kind == nkTree:
            case k.tag
            of "vibrator": r.whole(k, 1, 1_000_000, e.vibrator)
            of "pct": r.number(k, ForceHundredRange, e.pct)
            of "unit": r.hundredUnit(k, e.unit)
            of "set": e.setKnown = r.accel(k, e.accelSet)
            of "how": e.how = hhSweep
            of "atPct": r.number(k, TargetPctRange, e.atPct)
            of "file": r.text(k, e.file)
            else: discard
        if c.tag == "hundredFor": (e.unit, e.setKnown) = ("", false)
        if e.vibrator > 0 and not e.pct.isNaN:
          if c.tag == "hundredFor": r.addHundred(c, unitless, e)
          else: r.addHundred(c, d.vibProfile.olderHundreds, e)
      of "judge":
        if c.kids.len == 1 and c.kids[0].kind == nkIdent and c.kids[0].text == "made":
          d.vibProfile.judge = joWeighted
        elif c.kids.len == 1 and c.kids[0].kind == nkIdent and c.kids[0].text == "record":
          d.vibProfile.judge = joRecorded
        else: r.problem(c, "(judge) needs record or made")
      of "madeReactionKg": r.number(c, MassKgRange, d.vibProfile.madeReactionKg)
      of "madeBaseplateKg": r.number(c, MassKgRange, d.vibProfile.madeBaseplateKg)
      of "forceHundredWeighted":
        r.number(c, ForceHundredRange, d.vibProfile.forceHundredWeighted)
      of "referenceId": r.text(c, d.vibProfile.referenceId)
      of "topHz": r.number(c, TopHzRange, d.vibProfile.topHz)
      of "fromFile": r.text(c, d.vibProfile.fromFile)
      else: d.vibProfile.later.add c
  for e in unitless:
    d.vibProfile.olderHundreds.keepItIf(it.vibrator != e.vibrator)
    d.vibProfile.olderHundreds.add e
  d.vibProfile.takeOlder

proc readShotMap(r: var Reading; n: NifNode; s: var StoredShotLog; bad, tooMany: var bool;
    leftOut: string) =
  ## `leftOut` is the clause after a bad role: a stored log is left out, or
  ## the remembered column map is.
  var roles = 0
  var roleWords: seq[string] = @[]
  var roleNodes: seq[NifNode] = @[]
  var colWords: seq[string] = @[]
  for c in n.kids:
    if c.kind != nkTree:
      r.problem(c, "(map) holds trees")
      continue
    case c.tag
    of "delimiter": r.choice(c, DelimNames, s.map.delimiter)
    of "skipLines":
      var v = 0
      r.count(c, v)
      if v > MaxShotLogSkip:
        r.problem(c, "(skipLines) is too large; it is left out")
      else: s.map.skipLines = v
    of "header": r.flag(c, s.map.hasHeader)
    of "decimalComma": r.flag(c, s.map.decimalComma)
    of "clock": r.choice(c, ClockNames, s.map.clock)
    of "unit": r.choice(c, LengthNames, s.map.lengthUnit)
    of "pattern": r.text(c, s.map.dateTimePattern)
    of "timeSplit": r.choice(c, SplitNames, s.map.timeSplit)
    of "sentinel":
      if s.map.sentinels.len >= MaxShotLogSentinels:
        r.problem(c, "a shot log keeps at most " & $MaxShotLogSentinels &
          " sentinels; the rest are left out")
      else:
        var t = ""
        r.text(c, t)
        if t.len > 0: s.map.sentinels.add t
    of "role":
      inc roles
      if roles > MaxShotLogColumns:
        tooMany = true
      elif c.kids.len != 1 or c.kids[0].kind notin {nkString, nkIdent}:
        r.problem(c, "(role) needs a role name; " & leftOut)
        bad = true
      else:
        roleWords.add c.kids[0].text
        roleNodes.add c
    of "colname":
      if colWords.len < MaxShotLogColumns:
        var t = ""
        r.text(c, t)
        colWords.add t
    else: s.mapLater.add c
  if not bad and not tooMany:
    let unknown = applyRoleNames(s.map, roleWords, colWords)
    if unknown.len > 0:
      var at = n
      for k, word in roleWords:
        if word == unknown:
          at = roleNodes[k]
          break
      r.problem(at, "\"" & unknown & "\" is not a column role; " & leftOut)
      bad = true

proc shotLog(r: var Reading; n: NifNode; d: var ProjectDoc) =
  ## One log. A role that is not one, too many columns, or a file that is
  ## not a plain name: said, and the log is left out.
  if d.shotLogs.len >= MaxShotLogs:
    r.problem(n, "a project keeps at most " & $MaxShotLogs & " shot logs; this one is left out")
    return
  var s = StoredShotLog()
  var bad = false
  var tooMany = false
  for k in n.kids:
    if k.kind != nkTree:
      r.problem(k, "(log) holds trees")
      continue
    case k.tag
    of "name": r.text(k, s.name)
    of "file": r.text(k, s.file)
    of "map": r.readShotMap(k, s, bad, tooMany, "the log is left out")
    of "layout": s.layout = readLayout(k)
    else: s.later.add k
  if tooMany:
    r.problem(n, "a shot log keeps at most " & $MaxShotLogColumns &
      " columns; this one is left out")
    return
  if bad: return
  if s.name.len == 0 or s.name.len > MaxShotLogName:
    r.problem(n, "a shot log's name cannot be used; it is left out")
    return
  if not s.file.isShotLogFile:
    r.problem(n, "a shot log's file is not a file in shotlogs; it is left out")
    return
  d.shotLogs.add s

proc lastShotMap(r: var Reading; n: NifNode; d: var ProjectDoc) =
  ## The column map used last. A role that is not one, too many columns, or a
  ## header name that cannot be used: said, and the node is left out.
  var s = StoredShotLog()
  var bad, tooMany, headerBad, sawMap = false
  var headers: seq[string] = @[]
  var later: seq[NifNode] = @[]
  for k in n.kids:
    if k.kind != nkTree:
      r.problem(k, "(lastShotMap) holds trees")
      continue
    case k.tag
    of "map":
      if sawMap: later.add k
      else:
        sawMap = true
        r.readShotMap(k, s, bad, tooMany, "the remembered column map is left out")
    of "headerName":
      if headers.len >= MaxShotLogColumns:
        r.problem(k, "a remembered column map keeps at most " & $MaxShotLogColumns &
          " header names; it is left out")
        headerBad = true
      elif k.kids.len != 1 or k.kids[0].kind != nkString:
        r.problem(k, "(headerName) needs a string; the remembered map is left out")
        headerBad = true
      elif k.kids[0].text.len > MaxShotLogName:
        r.problem(k, "a header name is longer than a shot log's name; " &
          "the remembered map is left out")
        headerBad = true
      else: headers.add k.kids[0].text
    else: later.add k
  if not sawMap:
    r.problem(n, "a remembered column map has no map; it is left out")
    return
  if tooMany:
    r.problem(n, "a remembered column map keeps at most " & $MaxShotLogColumns &
      " columns; it is left out")
    return
  if bad or headerBad: return
  d.lastShotMap = some(LastShotMap(map: s.map, headers: headers,
    mapLater: s.mapLater, later: later))

proc shotLogs(r: var Reading; n: NifNode; d: var ProjectDoc) =
  for c in n.kids:
    if c.isTree("log"): r.shotLog(c, d)
    elif c.kind == nkTree: d.shotLogsLater.add c
    else: r.problem(c, "(shotLogs) holds logs")

proc vibWeights(r: var Reading; n: NifNode; d: var ProjectDoc) =
  ## The job's weights. A field this version does not know is kept and written back.
  for c in n.kids:
    if c.kind != nkTree: r.problem(c, "(vibWeights) holds trees")
    else:
      case c.tag
      of "holdDownKg": r.number(c, MassKgRange, d.vibJobWeights.holdDownKg)
      of "baseplateMassKg": r.number(c, MassKgRange, d.vibJobWeights.baseplateMassKg)
      of "reactionMassKg": r.number(c, MassKgRange, d.vibJobWeights.reactionMassKg)
      else: d.vibJobWeights.later.add c

type PatternRead = object
  ok: bool
  pattern: OutputPattern
  later: seq[NifNode]
  why: string

func partKindOf(word: string): Option[NamePartKind] =
  for kind, name in PartKindWords:
    if name == word: return some(kind)

func separatorOf(word: string): Option[NameSeparator] =
  for sep in NameSeparator:
    if $sep == word: return some(sep)

func sameLabel(a, b: string): bool = cmpRunesIgnoreCase(a, b) == 0

func leftOut(why, label: string): string =
  ## `why`, naming `label` when there is one. `patternProblem` states the rule
  ## for a control character ("holds no"); said here as the label having one.
  var body = why
  if body == "A name pattern's name holds no control characters.":
    body = "the label has a control character"
  if label.len > 0:
    if body.len == 0: body = "a name pattern cannot be used"
    if body.startsWith("A name pattern"): body[0] = 'a'
    body = "the name pattern \"" & label & "\": " & body
  if body.len == 0: "a name pattern cannot be used; it is left out"
  elif body[^1] == '.' and body.len > 1: body[0 .. ^2] & "; it is left out."
  elif body[^1] == '.': "it is left out."
  else: body & "; it is left out"

func chosenTooLong(label: string): string =
  ## `label` is too long to choose. Quotes its first 20 characters.
  let head = if validateUtf8(label) < 0: label.runeSubStr(0, 20)
             else: label[0 ..< min(20, label.len)]
  "the chosen name pattern \"" & head & "\" is too long; today's naming is used"

proc takeSeparator(k: NifNode; read: var PatternRead): bool =
  if k.kids.len >= 1 and k.kids[0].kind in {nkString, nkIdent}:
    let found = separatorOf(k.kids[0].text)
    if found.isSome:
      read.pattern.separator = found.get
      return true
  read.why = "a name pattern's separator is \".\", \"_\" or \"-\""
  false

proc markPartLater(index: int; kids: seq[NifNode]): NifNode =
  ## Unknown children of part `index`, kept in the pattern's later list and
  ## written back inside the part.
  result = NifNode(kind: nkTree, tag: PartLaterTag)
  result.kids = @[NifNode(kind: nkInt, intVal: int64(index))]
  result.kids.add kids

proc takePart(k: NifNode; read: var PatternRead): bool =
  if k.kids.len == 0 or k.kids[0].kind notin {nkString, nkIdent}:
    read.why = "a name part needs a kind"
    return false
  let word = k.kids[0].text
  let found = partKindOf(word)
  if found.isNone:
    if word.len > 64: read.why = "a part kind is not one"
    else: read.why = "\"" & word & "\" is not a name part"
    return false
  var part = NamePart(kind: found.get)
  var partLater: seq[NifNode] = @[]
  for j in 1 ..< k.kids.len:
    let c = k.kids[j]
    if c.isTree("pad"):
      if c.kids.len >= 1 and c.kids[0].kind == nkInt and
          c.kids[0].intVal >= int64(low(int)) and c.kids[0].intVal <= int64(high(int)):
        part.pad = int(c.kids[0].intVal)
      else:
        read.why = "(pad) needs a whole number"
        return false
    elif c.isTree("text"):
      if part.kind notin {npText, npVendor}:
        read.why = "only a text part or a vendor field part has text"
        return false
      if c.kids.len == 0 or c.kids[0].kind != nkString:
        read.why = "(text) needs a string"
        return false
      if c.kids[0].text.len > (if part.kind == npVendor: MaxVendorName else: MaxPatternText):
        read.why = "a name pattern's text is at most " &
          $(if part.kind == npVendor: MaxVendorName else: MaxPatternText) & " bytes"
        return false
      part.text = c.kids[0].text
    else:
      partLater.add c
  if partLater.len > 0: read.later.add markPartLater(read.pattern.parts.len, partLater)
  read.pattern.parts.add part
  true

proc readPattern(n: NifNode): PatternRead =
  ## One `(pattern "label" ...)`. `ok` is false, and `why` says why, when it
  ## cannot be kept. A child this version does not know is in `later`, as are
  ## unknown children of a part, which are written back inside the part.
  result.pattern = OutputPattern(separator: nsDot, parts: @[])
  result.later = @[]
  if n.kids.len == 0 or n.kids[0].kind != nkString:
    result.why = "A name pattern needs a name."
    return
  let raw = n.kids[0].text
  if raw.len > MaxPatternName * 4 + 64:
    result.why = "A name pattern's name is at most " & $MaxPatternName & " characters long."
    return
  let name = strip(raw)
  if name.len == 0:
    result.why = "A name pattern needs a name."
    return
  result.pattern.name = name
  if name.runeLen > MaxPatternName:
    result.why = "A name pattern's name is at most " & $MaxPatternName & " characters long."
    return
  var nparts = 0
  for i in 1 ..< n.kids.len:
    let k = n.kids[i]
    if k.isTree("separator"):
      if not takeSeparator(k, result): return
    elif k.isTree("part"):
      inc nparts
      if nparts > MaxPatternParts:
        result.why = "A name pattern has at most " & $MaxPatternParts & " parts."
        return
      if not takePart(k, result): return
    else:
      result.later.add k
  let why = patternProblem(result.pattern)
  if why.len > 0:
    result.why = why
    return
  result.ok = true

proc labelTaken(patterns: openArray[OutputPattern]; name: string): bool =
  for p in patterns:
    if sameLabel(p.name, name): return true

proc outputPatterns(r: var Reading; n: NifNode; d: var ProjectDoc) =
  ## `(outputPatterns (pattern "label" (part "srcLine") ...) ...)`. A pattern
  ## that is not one, or whose label is taken, is left out and said, as are
  ## those past `MaxOutputPatterns`. A child this version does not know is kept.
  d.hasOutputPatterns = true
  var got: seq[OutputPattern] = @[]
  var later: seq[seq[NifNode]] = @[]
  var rest: seq[NifNode] = @[]
  var over = 0
  for c in n.kids:
    if c.isTree("pattern"):
      if got.len >= MaxOutputPatterns: inc over
      else:
        let read = readPattern(c)
        if not read.ok: r.problem(c, leftOut(read.why, read.pattern.name))
        elif labelTaken(got, read.pattern.name):
          r.problem(c, "the name pattern \"" & read.pattern.name &
            "\" is given twice; the first counts.")
        else:
          got.add read.pattern
          later.add read.later
    elif c.kind == nkTree: rest.add c
    else: r.problem(c, "(outputPatterns) holds patterns")
  if over > 0:
    r.problem(n, "At most " & $MaxOutputPatterns & " name patterns are kept; the " &
      $over & " after the first " & $MaxOutputPatterns & " are left out.")
  d.outputPatterns = got
  d.outputPatternLater = later
  d.outputPatternsLater = rest

type TextRead = object
  ok: bool
  text: OutputText
  later: seq[NifNode]
  why: string

func textLeftOut(why, name: string): string =
  ## `why`, naming the template `name` when there is one, and saying it is left out.
  var body = why
  if name.len > 0:
    body = "the output text \"" & name & "\": " & body
  if body.endsWith('.'): body.setLen(body.len - 1)
  body & "; it is left out."

proc readText(n: NifNode): TextRead =
  ## One `(text "name" (encoding ...) (line "...") ...)`. `ok` is false, and
  ## `why` says why, when it cannot be kept.
  result.later = @[]
  result.text = OutputText(encoding: teEbcdic, lines: @[])
  if n.kids.len == 0 or n.kids[0].kind != nkString:
    result.why = "An output text needs a name."
    return
  let raw = n.kids[0].text
  if raw.len > MaxTextName * 4 + 64:
    result.why = "An output text's name is at most " & $MaxTextName & " characters long."
    return
  result.text.name = strip(raw)
  for i in 1 ..< n.kids.len:
    let k = n.kids[i]
    if k.isTree("encoding"):
      if k.kids.len >= 1 and k.kids[0].kind == nkString and k.kids[0].text == "ascii":
        result.text.encoding = teAscii
      elif k.kids.len >= 1 and k.kids[0].kind == nkString and k.kids[0].text == "ebcdic":
        result.text.encoding = teEbcdic
      else:
        let got = if k.kids.len >= 1 and k.kids[0].kind == nkString: k.kids[0].text else: ""
        result.why = "The encoding \"" & got & "\" of an output text is not \"ebcdic\" or \"ascii\"."
        return
    elif k.isTree("line"):
      if k.kids.len < 1 or k.kids[0].kind != nkString:
        result.why = "A (line) of an output text needs a string."
        return
      if result.text.lines.len >= MaxTextLines:
        result.why = "An output text has at most " & $MaxTextLines & " lines."
        return
      result.text.lines.add k.kids[0].text
    else:
      result.later.add k
  let why = textProblem(result.text)
  if why.len > 0:
    result.why = why
    return
  result.ok = true

proc outputTexts(r: var Reading; n: NifNode; d: var ProjectDoc) =
  ## `(outputTexts (text "name" (line "...") ...) ...)`. A template that is
  ## not one, or whose name is taken, is left out and said, as are those past
  ## `MaxOutputTexts`. A child this version does not know is kept.
  d.hasOutputTexts = true
  var got: seq[OutputText] = @[]
  var later: seq[seq[NifNode]] = @[]
  var rest: seq[NifNode] = @[]
  var over = 0
  for c in n.kids:
    if c.isTree("text"):
      if got.len >= MaxOutputTexts: inc over
      else:
        let read = readText(c)
        if not read.ok: r.problem(c, textLeftOut(read.why, read.text.name))
        elif got.anyIt(sameLabel(it.name, read.text.name)):
          r.problem(c, "the output text \"" & read.text.name &
            "\" is given twice; the first counts.")
        else:
          got.add read.text
          later.add read.later
    elif c.kind == nkTree: rest.add c
    else: r.problem(c, "(outputTexts) holds texts")
  if over > 0:
    r.problem(n, "At most " & $MaxOutputTexts & " output texts are kept; the " &
      $over & " after the first " & $MaxOutputTexts & " are left out.")
  d.outputTexts = got
  d.outputTextLater = later
  d.outputTextsLater = rest

type BinaryRead = object
  ok: bool
  set: OutputBinary
  later: seq[NifNode]
  why: string

func binaryLeftOut(why, name: string): string =
  ## `why`, naming the set `name` when there is one, and saying it is left out.
  var body = why
  if name.len > 0:
    body = "the binary header set \"" & name & "\": " & body
  if body.endsWith('.'): body.setLen(body.len - 1)
  body & "; it is left out."

proc readBinary(n: NifNode): BinaryRead =
  ## One `(binary "name" (field "name" "value") ...)`. `ok` is false, and
  ## `why` says why, when it cannot be kept.
  result.later = @[]
  result.set = OutputBinary(entries: @[])
  if n.kids.len == 0 or n.kids[0].kind != nkString:
    result.why = "A binary header set needs a name."
    return
  let raw = n.kids[0].text
  if raw.len > MaxBinaryName * 4 + 64:
    result.why = "A binary header set's name is at most " & $MaxBinaryName &
      " characters long."
    return
  result.set.name = strip(raw)
  for i in 1 ..< n.kids.len:
    let k = n.kids[i]
    if k.isTree("field"):
      if k.kids.len != 2 or k.kids[0].kind != nkString or k.kids[1].kind != nkString:
        result.why = "A (field) of a binary header set is a name and a value, both strings, and nothing else."
        return
      if result.set.entries.len >= BinaryFields.len:
        result.why = "A binary header set has at most " & $BinaryFields.len & " fields."
        return
      result.set.entries.add BinaryEntry(field: k.kids[0].text, value: k.kids[1].text)
    else:
      result.later.add k
  let why = binaryProblem(result.set)
  if why.len > 0:
    result.why = why
    return
  result.ok = true

proc outputBinaries(r: var Reading; n: NifNode; d: var ProjectDoc) =
  ## `(outputBinaries (binary "name" (field "name" "value") ...) ...)`. A set
  ## that is not one, or whose name is taken, is left out and said, as are
  ## those past `MaxOutputBinaries`. A child this version does not know is kept.
  d.hasOutputBinaries = true
  var got: seq[OutputBinary] = @[]
  var later: seq[seq[NifNode]] = @[]
  var rest: seq[NifNode] = @[]
  var over = 0
  for c in n.kids:
    if c.isTree("binary"):
      if got.len >= MaxOutputBinaries: inc over
      else:
        let read = readBinary(c)
        if not read.ok: r.problem(c, binaryLeftOut(read.why, read.set.name))
        elif got.anyIt(sameLabel(it.name, read.set.name)):
          r.problem(c, "the binary header set \"" & read.set.name &
            "\" is given twice; the first counts.")
        else:
          got.add read.set
          later.add read.later
    elif c.kind == nkTree: rest.add c
    else: r.problem(c, "(outputBinaries) holds sets")
  if over > 0:
    r.problem(n, "At most " & $MaxOutputBinaries & " binary header sets are kept; the " &
      $over & " after the first " & $MaxOutputBinaries & " are left out.")
  d.outputBinaries = got
  d.outputBinaryLater = later
  d.outputBinariesLater = rest

proc auxMarks(r: var Reading; n: NifNode; d: var ProjectDoc) =
  ## `(auxMarks (aux N (ms X)) ...)`. An entry that is not one, whose position is given
  ## twice, or whose shift cannot be kept is left out and said. A child this version does
  ## not know is kept.
  d.auxMarks = @[]
  d.auxMarksLater = @[]
  for c in n.kids:
    if c.isTree("aux"):
      var position = 0
      var ms = NaN
      if c.kids.len >= 1 and c.kids[0].kind == nkInt:
        position = int(clamp(c.kids[0].intVal, 0, high(int32)))
      for k in c.kids:
        if k.isTree("ms") and k.kids.len == 1 and k.kids[0].kind in {nkFloat, nkInt}:
          ms = if k.kids[0].kind == nkFloat: k.kids[0].floatVal
               else: float64(k.kids[0].intVal)
      if not auxPositionStorable(position):
        r.problem(c, "(aux) needs a position from 1 to " & $MaxAuxPosition)
      elif not shiftStorable(ms):
        r.problem(c, "(aux " & $position & ") needs a shift in ms that can be kept")
      elif d.auxMarks.anyIt(it.position == position):
        r.problem(c, "auxiliary trace " & $position & " is marked twice; the first counts.")
      else:
        d.auxMarks.add AuxMarkEntry(position: position, marked: true, ms: ms)
    elif c.kind == nkTree: d.auxMarksLater.add c
    else: r.problem(c, "(auxMarks) holds entries")
  d.auxMarks.sort(proc (a, b: AuxMarkEntry): int = cmp(a.position, b.position))

proc settleBinaryChoice(r: var Reading; d: var ProjectDoc; choice: NifNode; saw: bool) =
  ## A chosen name that names no kept set reads as none, with a sentence.
  if not saw: return
  let label = strip(d.outputBinary)
  d.outputBinary = ""
  if label.len == 0: return
  for b in d.outputBinaries:
    if sameLabel(b.name, label):
      d.outputBinary = b.name
      return
  r.problem(choice, "the binary header set \"" & label &
    "\" is not in this project; no binary header value is set")

proc settleTextChoice(r: var Reading; d: var ProjectDoc; choice: NifNode; saw: bool) =
  ## A chosen name that names no kept template reads as none, with a sentence.
  if not saw: return
  let label = strip(d.outputText)
  d.outputText = ""
  if label.len == 0: return
  for t in d.outputTexts:
    if sameLabel(t.name, label):
      d.outputText = t.name
      return
  r.problem(choice, "the output text \"" & label &
    "\" is not in this project; the writer's own text is used")

proc settleChoice(r: var Reading; d: var ProjectDoc; choice: NifNode; saw: bool) =
  ## A chosen label that names no kept pattern reads as none, with a sentence.
  ## One that is too long is said, quoting its first 20 characters.
  if not saw: return
  let label = strip(d.outputPattern)
  d.outputPattern = ""
  if label.len == 0: return
  if label.runeLen > MaxPatternName:
    r.problem(choice, chosenTooLong(label))
    return
  for p in d.outputPatterns:
    if sameLabel(p.name, label):
      d.outputPattern = p.name
      return
  r.problem(choice, "the name pattern \"" & label &
    "\" is not in this project; today's naming is used")

template keepField(r: var Reading; c: NifNode; seen, field, kept: untyped; on: var bool;
    body: untyped) =
  ## The first time `field` is seen, `body` reads it. A refusal leaves it out.
  ## A second time is said once and ignored: the first counts, refused or not.
  if field in seen:
    r.problem(c, "(" & c.tag & ") is given twice; the first counts")
  else:
    seen.incl field
    let saidBefore = r.said
    body
    if r.said == saidBefore:
      kept.incl field
      on = true

proc readAmplitude(r: var Reading; n: NifNode; d: var JobLimits) =
  ## A field that is accepted is stored. A refused field is said and left out.
  ## A child this version does not know stays inside this part.
  d.amplitude = AmplitudeParams()
  var seen: set[AmpKept]
  for c in n.kids:
    if c.kind != nkTree:
      r.problem(c, "(amplitude) holds trees")
    else:
      case c.tag
      of "clipRun":
        keepField(r, c, seen, AmpKept.ClipRun, d.amplitudeSet, d.hasAmplitude):
          r.whole(c, ClipRunLo, ClipRunHi, d.amplitude.clipRun)
      of "clipTolerance":
        keepField(r, c, seen, AmpKept.ClipTolerance, d.amplitudeSet, d.hasAmplitude):
          r.number(c, ClipToleranceRange, d.amplitude.clipTolerance)
      of "spikeFactor":
        keepField(r, c, seen, AmpKept.SpikeFactor, d.amplitudeSet, d.hasAmplitude):
          r.number(c, PositiveLimitRange, d.amplitude.spikeFactor)
      of "spikeHalfWindowMs":
        keepField(r, c, seen, AmpKept.SpikeHalfWindow, d.amplitudeSet, d.hasAmplitude):
          r.number(c, PositiveLimitRange, d.amplitude.spikeHalfWindowMs)
      of "dcRatio":
        keepField(r, c, seen, AmpKept.DcRatio, d.amplitudeSet, d.hasAmplitude):
          r.number(c, PositiveLimitRange, d.amplitude.dcRatio)
      of "outlierZ":
        keepField(r, c, seen, AmpKept.OutlierZ, d.amplitudeSet, d.hasAmplitude):
          r.number(c, PositiveLimitRange, d.amplitude.outlierZ)
      else: d.amplitudeLater.add c

proc readNoiseLimits(r: var Reading; n: NifNode; d: var JobLimits) =
  ## A field that is accepted is stored. A refused field is said and left out.
  ## A child this version does not know stays inside this part.
  d.noise = NoiseSettings()
  var seen: set[NoiseKept]
  for c in n.kids:
    if c.kind != nkTree:
      r.problem(c, "(noise) holds trees")
    else:
      case c.tag
      of "area":
        keepField(r, c, seen, NoiseKept.Area, d.noiseSet, d.hasNoise):
          r.choice(c, NoiseChoiceNames, d.noise.choice)
      of "timeMs":
        keepField(r, c, seen, NoiseKept.Time, d.noiseSet, d.hasNoise):
          r.number(c, NoiseTimeRange, d.noise.edgeMs)
      of "radius":
        keepField(r, c, seen, NoiseKept.Radius, d.noiseSet, d.hasNoise):
          r.number(c, NoiseRadiusRange, d.noise.radius)
      of "steps":
        keepField(r, c, seen, NoiseKept.Steps, d.noiseSet, d.hasNoise):
          r.whole(c, 0, MaxStations, d.noise.steps)
      of "allLines":
        keepField(r, c, seen, NoiseKept.AllLines, d.noiseSet, d.hasNoise):
          r.flag(c, d.noise.allLines)
      of "templateOnly":
        keepField(r, c, seen, NoiseKept.TemplateOnly, d.noiseSet, d.hasNoise):
          r.flag(c, d.noise.templateOnly)
      else: d.noiseLater.add c

proc readPositionTolerance(r: var Reading; n: NifNode; d: var JobLimits) =
  ## A number in range is stored. Anything else is said once and left absent,
  ## so a reader uses today's setting and a save does not write the number.
  if n.kids.len == 1 and n.kids[0].kind in {nkFloat, nkInt}:
    let v = if n.kids[0].kind == nkFloat: n.kids[0].floatVal
            else: float64(n.kids[0].intVal)
    if positionOk(v):
      d.hasPositionTolerance = true
      d.positionTolerance = v
    else: r.problem(n, "(positionTolerance) needs " & ToleranceWords)
  else: r.problem(n, "(positionTolerance) needs a number")

proc readQcLimits(r: var Reading; n: NifNode; d: var ProjectDoc) =
  ## A field that is accepted is stored. A refused field is said once and left
  ## out. A second copy of a part is said and skipped: the first counts, even
  ## when every field of it was refused. A second `(qcLimits)` is said and skipped.
  var sawAmplitude, sawNoise, sawTolerance = false
  for c in n.kids:
    if c.kind != nkTree: r.problem(c, "(qcLimits) holds trees")
    else:
      case c.tag
      of "amplitude":
        if sawAmplitude: r.problem(c, "(amplitude) is given twice; the first counts")
        else:
          sawAmplitude = true
          r.readAmplitude(c, d.qcLimits)
      of "noise":
        if sawNoise: r.problem(c, "(noise) is given twice; the first counts")
        else:
          sawNoise = true
          r.readNoiseLimits(c, d.qcLimits)
      of "positionTolerance":
        if sawTolerance:
          r.problem(c, "(positionTolerance) is given twice; the first counts")
        else:
          sawTolerance = true
          r.readPositionTolerance(c, d.qcLimits)
      else: d.qcLimits.later.add c

proc readProject*(doc: openArray[NifNode]; name: string; problems: var seq[string]): ProjectDoc =
  ## The project document `doc` (`parseNif`; `name` names it in problems).
  ## Raises `NifError` when it is not a project document.
  var r = Reading(name: name)
  result = ProjectDoc(version: 0)
  var choiceNode = NifNode(kind: nkTree, tag: "outputPattern")
  var sawChoice = false
  var sawId = false
  var sawUnderlays = false
  var textChoiceNode = NifNode(kind: nkTree, tag: "outputText")
  var sawTextChoice = false
  var binaryChoiceNode = NifNode(kind: nkTree, tag: "outputBinary")
  var sawBinaryChoice = false
  var sawQcLimits = false
  var root = -1
  for i, n in doc:
    if n.kind == nkTree and n.tag.startsWith("."): discard
    elif root < 0 and n.isTree("project"): root = i
  if root < 0:
    var e = newException(NifError, name & " holds no (project ...)")
    e.line = (if doc.len > 0: doc[0].line else: 0)
    raise e
  for c in doc[root].kids:
    if c.kind != nkTree: r.problem(c, "(project) holds trees")
    else:
      case c.tag
      of "version":
        var v = 0'i64
        r.integer(c, v)
        result.version = int(clamp(v, 0, high(int32)))
      of "id":
        if sawId: r.problem(c, "(id) is given twice; the first counts.")
        else:
          sawId = true
          if c.kids.len == 1 and c.kids[0].kind == nkString:
            let s = c.kids[0].text
            if s.len == 32 and s.allCharsInSet({'0' .. '9', 'a' .. 'f'}): result.id = s
            else: r.problem(c, "(id) needs 32 lower-case hexadecimal digits")
          else: r.problem(c, "(id) needs a string")
      of "name": r.text(c, result.name)
      of "created": r.time(c, result.created)
      of "data": r.folders(c, result)
      of "survey": r.survey(c, result)
      of "crs":
        if result.crs.isSome: r.problem(c, "(crs) is given twice; the first counts.")
        else:
          var read: CrsRead
          if r.readCrs(c, false, read):
            result.crs = some(read.def)
            result.crsLater = read.later
      of "surveycrs":
        if r.crsNodes.len > 0: r.problem(c, "(surveycrs) is given twice; the first counts.")
        else: r.crsNodes.add c
      of "underlays":
        if sawUnderlays: r.problem(c, "(underlays) is given twice; the first counts.")
        else:
          sawUnderlays = true
          r.readUnderlays(c, result)
      of "importing": r.importFiles(c, result)
      of "processing":
        result.processing = readProcessing(c, name, Processing(), r.problems)
        result.hasProcessing = true
      of "displayPresets":
        result.displayPresets = readDisplayPresets(c, name, r.problems)
        result.hasPresets = true
      of "outputPatterns": r.outputPatterns(c, result)
      of "outputPattern":
        # The string is the choice. An extra child does not clear it, and is
        # not kept. A string past the cap is not copied in.
        if c.kids.len >= 1 and c.kids[0].kind == nkString and
            c.kids[0].text.len <= MaxPatternName * 4 + 64:
          result.outputPattern = c.kids[0].text
          choiceNode = c
          sawChoice = true
        elif c.kids.len >= 1 and c.kids[0].kind == nkString:
          r.problem(c, chosenTooLong(c.kids[0].text))
        else:
          r.problem(c, "(outputPattern) needs a string")
      of "outputTexts": r.outputTexts(c, result)
      of "outputText":
        if c.kids.len >= 1 and c.kids[0].kind == nkString and
            c.kids[0].text.len <= MaxTextName * 4 + 64:
          result.outputText = c.kids[0].text
          textChoiceNode = c
          sawTextChoice = true
        else:
          r.problem(c, "(outputText) needs a name that is not too long")
      of "outputBinaries": r.outputBinaries(c, result)
      of "auxMarks": r.auxMarks(c, result)
      of "outputBinary":
        if c.kids.len >= 1 and c.kids[0].kind == nkString and
            c.kids[0].text.len <= MaxBinaryName * 4 + 64:
          result.outputBinary = c.kids[0].text
          binaryChoiceNode = c
          sawBinaryChoice = true
        else:
          r.problem(c, "(outputBinary) needs a name that is not too long")
      of "breakModel":
        result.breakModel = readBreakModel(c, name, BreakModel(), r.problems)
        result.hasBreakModel = true
      of "referenceId": r.text(c, result.referenceId)
      of "lastFolder": r.text(c, result.lastFolder)
      of "includeSubfolders": r.flag(c, result.includeSubfolders)
      of "vibRole":
        var text = ""
        r.text(c, text)
        if text.len > 0 and result.vibRoles.len < 256: result.vibRoles.add text
      of "vibTop":
        var text = ""
        r.text(c, text)
        if text.len > 0 and result.vibTops.len < 256: result.vibTops.add text
      of "vibProfile": r.vibProfile(c, result)
      of "vibWeights": r.vibWeights(c, result)
      of "qcLimits":
        if sawQcLimits: r.problem(c, "(qcLimits) is given twice; the first counts")
        else:
          sawQcLimits = true
          r.readQcLimits(c, result)
      of "stationMoves": r.readMoves(c, result.stationMoves)
      of "traceRules": r.readRules(c, result.traceRules)
      of "sensors": r.readSensors(c, result)
      of "vendorMap":
        var name = ""
        r.text(c, name)
        result.vendorChoice = if name.len == 0: VendorChoice(mode: vmNone)
                              else: VendorChoice(mode: vmNamed, name: name)
      of "shotLogs": r.shotLogs(c, result)
      of "lastShotMap": r.lastShotMap(c, result)
      else: result.later.add c
  for c in r.crsNodes: r.surveyCrs(c, result)
  r.settleChoice(result, choiceNode, sawChoice)
  r.settleTextChoice(result, textChoiceNode, sawTextChoice)
  r.settleBinaryChoice(result, binaryChoiceNode, sawBinaryChoice)
  if result.version == 0:
    r.problem(doc[root], "(project) gives no (version); read as version " & $ProjectVersion)
    result.version = ProjectVersion
  elif result.version > ProjectVersion:
    r.problem(doc[root], "written by a newer viewSEG (project version " & $result.version &
      "; this one reads " & $ProjectVersion & "): it is opened read-only")
  problems.add r.problems

proc readProject*(text, name: string; problems: var seq[string]): ProjectDoc =
  ## `readProject` of the document in `text`; raises `NifError` when it is
  ## not NIF or not a project document.
  readProject(parseNif(text, name), name, problems)

# ------------------------------------------------------------------- owner --

proc ownerDocument*(o: Owner): string =
  var w = initNifWriter(breakDepth = 1)
  w.open "owner"
  w.value("host", o.host)
  w.value("user", o.user)
  w.value("process", int64(o.pid))
  w.value("since", timeText(o.since))
  w.close
  w.finish

proc readOwner*(text: string): Owner =
  ## What `owner.nif` says; empty fields for what it does not (it is a note).
  result = Owner()
  try:
    for n in parseNif(text, OwnerName, MaxNifBytes, 1000):
      if n.isTree("owner"):
        var r = Reading(name: OwnerName)
        for k in n.kids:
          if k.isTree("host"): r.text(k, result.host)
          elif k.isTree("user"): r.text(k, result.user)
          elif k.isTree("process"):
            var v = 0'i64
            r.integer(k, v)
            result.pid = int(v)
          elif k.isTree("since"): r.time(k, result.since)
  except NifError:
    discard

proc words*(o: Owner): string =
  ## Who it is, in words: "viewSEG on ws12 (alice, process 4711) since 21:40".
  if o.host.len == 0 and o.user.len == 0: return "another viewSEG"
  result = "viewSEG on " & (if o.host.len > 0: o.host else: "another computer")
  var extra: seq[string] = @[]
  if o.user.len > 0: extra.add o.user
  if o.pid > 0: extra.add "process " & $o.pid
  if extra.len > 0: result.add " (" & extra.join(", ") & ")"
  if o.since != Time(): result.add " since " & o.since.utc.format("yyyy-MM-dd HH:mm") & " UTC"
