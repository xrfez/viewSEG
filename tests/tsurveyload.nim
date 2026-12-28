## Without extension precedence, Files, a direct open (`ckOpen`) and `ckLoadSurvey` missed
## a P1 behind 4 KiB of headers.
## Without the shared SPS filter a truncated point reached the layer as a missing position.
## An unread original can leave a manually loaded legacy layer visible. With the
## surviving layer's check left out, the message omitted its path and said nothing
## from the original was shown, although the layer was still on the map.
##
## Survey files and positions through the application state: SPS and P1
## files are told apart by their first bytes (also when the first 4 KiB
## hold header records only, as the land survey files do) and listed as
## what they are; `ckLoadSurvey` loads them on a job with progress into the
## survey, with what is wrong in them said in the log. File > Open offers
## survey files to Import survey. A startup or agent browse loads them onto
## the map. Stepping through the list passes survey files by.
## An open file's positions are read on a job and leave with the file.
## Hostile survey files (cut short, a huge line, binary junk, a junk tail,
## empty, a named pipe, a binary card among cards) are refused or read as
## far as they go, and nothing raises or hangs; a file of several chunks
## loads whole; a cancel stops a load; the files are never changed; a P1
## file's text line names ("CLT4960") are the import's numbers on the map
## (the trailing digits, a line name mapped), also for a file the import
## finds loaded with other options.
## With the private land survey present, its S, R and X files load, and its
## record's traces find their receivers there by station.
##
## Seen to fail: with `surveyKind` judging only data records (no word from
## a name), `kindsOfHeads` found the headers-only file unknown; with the open
## job opening every file as seismic (`openWork` for `openFileWork`),
## `openAndBrowseSurveyFiles` found no layer for the direct open; with the
## junk check never stopping a read, `hostileFiles` found no word of where
## the junk tail's read stopped; with a chunk cut where the buffer ends
## instead of after its last line end, `bigFileInChunks` lost the records
## across the cuts; with `closeSession` keeping the traces layer,
## `positionsOfOpenFiles` found it after the close, and with the hint said for
## every file, it found it for the second file of a folder; with binary
## cards blanked as one line (the whole chunk), `fixedCardsWithABinaryCard`
## found no receiver; with a P1 line name read as a number only
## (`parseFloat`, as before), `textLineNames` found @[nan, nan, nan], not 4960.
##
## Placing into the map's system (`placedSurveys`, with the coordinate library): a SEG P1
## file of latitude and longitude loaded with a system set is placed within 1 mm of what
## `core/coords` gives for the same angles (two points of known grid values among them);
## a file with no datum is refused in words that say to choose its system; with no system
## set, or the same one, the points stay as the file gives them and the layer says so; the
## system chosen for the file wins over its header's, and taking that choice back after
## the file is loaded is refused, the placing left as it is; points with no angles or with
## impossible ones are counted and left off the map, none at (0, 0).
## Not seen to fail is the build with no library (`-d:noCoords`): it only has to compile.
##
## Seen to fail (placing): with the header's datum put before the user's choice, "choice
## wins" found the header's system; with the target left out of the file's place, "placed"
## found the points as the file gives them; with the refusal taken out, "no datum" found a
## layer.
##
## Treating an X prefix as proof of no points left a later receiver in degrees on the map,
## in matched traces and in reread geometry. It also bypassed missing-datum refusals and
## reused a layer drawn before the target was set. Telling the parsers to end with `withLock`
## in the chunked read's `finally` let a refusal from a later chunk free the parsers while
## their threads still ran (a crash in `parse`; ASan: a heap-use-after-free).
##
## With the old import summary, the failed read said nothing was shown while
## the manually loaded layer stayed visible.
## The old name lists miss .r01, .o and .o01. Treating all relation letters alike
## or using only the name puts receiver-domain records under the SPS X label.
##
## Runs alone: it measures the time the land survey takes to load, and
## bounds the frame that takes in an opened file (20 ms).

import std/[algorithm, assertions, math, monotimes, options, os, sequtils, strutils, tables, times]
import parseSEG
import viewSEG/core/[agentlevels, coords, coordreport, crsdef, filejobs, inbox, jobs, surveycrs,
  surveyjobs]
from viewSEG/core/app/surveyrequest import initSurveyFileSpec, initSurveyRequest
from viewSEG/core/flows/survey import startJoin
import viewSEG/core/state {.all.}
from viewSEG/core/reads/panels import surveyLengthUnit
import viewSEG/view/filetable
import privatefiles
import utils/[fixtures, owntime, waiting]
when not defined(windows):
  from std/posix import nil

func has(log: MessageLog; part: string; severity = sevInfo): bool =
  for e in log:
    if part in e.text and e.severity == severity: return true
  false

func said(log: MessageLog; part: string): bool =
  for e in log:
    if part in e.text: return true
  false

proc lastLines(log: MessageLog): string =
  for e in log: result.add $e.severity & ": " & e.text & "\n"

type Snapshot = tuple[bytes: string; time: Time]

proc snapshot(path: string): Snapshot = (readFile(path), getLastModificationTime(path))

proc shownPath(st: AppState): string =
  let i = st.shownFile(st.findPanel(MainPanel))
  if i >= 0: st.sessions[i].path else: ""

template fileLayer(st: AppState; path: string): SurveyLayer =
  st.survey.layers[st.survey.findFile(path)]

proc idle(st: var AppState): bool =
  st.settle(st.jobs.active.len == 0)

proc load(st: var AppState; paths: varargs[string]) =
  st.apply Command(kind: ckLoadSurvey, paths: @paths)

func bytesOf(s: string): seq[byte] =
  result = newSeq[byte](s.len)
  for i, c in s: result[i] = byte(c)

when HaveCoords:
  type Angles = tuple[lon, lat: float]

  proc writeAngles(path: string; header: seq[string]; points: openArray[Angles]) =
    ## A SEG P1 file of latitude and longitude only (no grid coordinates), line "1".
    var lf = PLogicalFile(format: pfP1, header: header)
    for i, a in points:
      var r = initP1Record()
      (r.lineName, r.pointName, r.point) = ("1", $(i + 1), float(i + 1))
      (r.longitude, r.latitude) = a
      lf.records.add r
    let log = writeP1(P1File(files: @[lf]), path)
    doAssert log.len == 0, $log

  func datumLine(datum: string): string =
    alignLeft("H1500", 32) & datum

  proc onWorker(body: proc () {.nimcall.}) =
    var th: Thread[proc () {.nimcall.}]
    createThread(th, proc (b: proc () {.nimcall.}) {.thread.} =
      {.cast(gcsafe).}:
        b(), body)
    joinThread(th)

  proc setSystem(st: var AppState; code: string) =
    st.apply Command(kind: ckProjectCrs, crsCode: code)
    doAssert st.settle(st.mapCrs.isSome and st.mapCrs.get.code == code), st.log.lastLines

  proc xys(l: SurveyLayer): seq[(float, float)] =
    ## The points of the layer's sources, by x.
    for i in 0 ..< l.points[prSource].index.len:
      result.add (l.points[prSource].index.x(i), l.points[prSource].index.y(i))
    result.sort

  var Expected: seq[(float, float)] ## what the worker computed independently

  const
    Origin: Angles = (-99.0, 27.0 + 50.0 / 60.0) ## Texas South Central (NAD27)'s origin
    Other: Angles = (-96.0, 28.5)

  proc placedSurveys() =
    withFixtures fx:
      let nad27 = fx.dir / "nad27.p1"
      writeAngles(nad27, @["H SEG P1 test", datumLine("NAD27")],
        [Origin, Other, (NaN, NaN), (-98.0, 95.0)])
      let bare = fx.dir / "bare.p1"
      writeAngles(bare, @["H SEG P1 test"], [Origin])
      let nad83 = fx.dir / "nad83.p1"
      writeAngles(nad83, @["H SEG P1 test", datumLine("NAD83")], [Origin, Other])

      block placed:
        var st = initAppState()
        st.setSystem "EPSG:32040"
        st.load nad27
        doAssert st.settle(st.survey.findFile(nad27) >= 0 and st.idle()), st.log.lastLines
        let l = st.fileLayer(nad27)
        # values computed independently through core/coords, from the angles as read
        onWorker proc () {.nimcall.} =
          var p = newPlacer(CrsDef(code: "EPSG:4267"), CrsDef(code: "EPSG:32040"))
          var xs = @[Origin.lon, Other.lon]
          var ys = @[Origin.lat, Other.lat]
          p.place(xs, ys, proc (i: int): string = $i)
          discard p.finish()
          {.cast(gcsafe).}:
            Expected = @[(xs[0], ys[0]), (xs[1], ys[1])]
        var expected = Expected
        expected.sort
        let got = l.xys
        doAssert got.len == 2, $got
        for i in 0 ..< 2:
          doAssert abs(got[i][0] - expected[i][0]) < 1e-3 and
            abs(got[i][1] - expected[i][1]) < 1e-3, $got & " against " & $expected
        # and the known values: the origin is the false easting and northing (US feet), and
        # a second point is as the projection's published grid has it
        doAssert abs(got[0][0] - 2_000_000.0) < 0.01 and abs(got[0][1]) < 0.01, $got
        doAssert abs(got[1][0] - 2_963_503.91) < 0.05 and abs(got[1][1] - 254_759.80) < 0.05, $got
        # a latitude of 95 degrees cannot be placed: counted, said by station, left off the
        # map, not at (0, 0); a record with no angles is counted too
        doAssert l.counts[prSource].given == 3 and l.counts[prSource].placed == 2 and
          l.counts[prSource].missing == 1 and l.counts[prSource].zero == 0,
          $l.counts[prSource]
        doAssert l.placed.points == 3 and l.placed.withoutCoordinates == 1 and
          l.placed.failed == 1, $l.placed
        doAssert l.placed.sourceFromHeader and l.placed.source.id == "EPSG:4267" and
          l.placed.target.id == "EPSG:32040", $l.placed
        doAssert st.log.has("coordinates transformed from") and st.log.said("EPSG:4267") and
          st.log.said("EPSG:32040"), st.log.lastLines
        doAssert st.log.said("left off the map"), st.log.lastLines
        st.shutdown()

      block noDatum:
        var st = initAppState()
        st.setSystem "EPSG:32040"
        st.load bare
        doAssert st.settle(st.idle()), st.log.lastLines
        doAssert st.survey.findFile(bare) < 0, "a layer was made for a file with no datum"
        doAssert st.log.said("headers name no datum") and
          st.log.said("use Choose system... in the Files window"), st.log.lastLines
        # with no system to place into, the same file loads and is drawn in degrees
        var plain = initAppState()
        plain.load bare
        doAssert plain.settle(plain.survey.findFile(bare) >= 0 and plain.idle()),
          plain.log.lastLines
        doAssert plain.fileLayer(bare).placed.noTarget
        doAssert plain.fileLayer(bare).xys == @[(Origin.lon, Origin.lat)]
        plain.shutdown()
        # the choice of the file's system is what lets it load
        st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: bare, code: "EPSG:4267",
          byHand: true))
        var chosen = CrsDef()
        doAssert st.settle(st.crsChoices.chosenFor(bare, chosen)), st.log.lastLines
        st.load bare
        doAssert st.settle(st.survey.findFile(bare) >= 0 and st.idle()), st.log.lastLines
        doAssert st.fileLayer(bare).placed.source.id == "EPSG:4267" and
          not st.fileLayer(bare).placed.sourceFromHeader
        st.shutdown()

      block throughOpen:
        # ckOpen places a survey file as loading it does, and refuses a no-datum file alike
        var st = initAppState()
        st.setSystem "EPSG:32040"
        st.apply Command(kind: ckOpen, paths: @[nad27])
        doAssert st.settle(st.survey.findFile(nad27) >= 0 and st.idle()), st.log.lastLines
        let got = st.fileLayer(nad27).xys
        doAssert got.len == 2, $got
        doAssert abs(got[0][0] - 2_000_000.0) < 0.01 and abs(got[0][1]) < 0.01, $got
        doAssert abs(got[1][0] - 2_963_503.91) < 0.05 and abs(got[1][1] - 254_759.80) < 0.05,
          $got
        doAssert st.fileLayer(nad27).placed.target.id == "EPSG:32040"
        doAssert not st.log.said("has no coordinate system") and
          not st.log.said("no coordinate system"), st.log.lastLines
        st.apply Command(kind: ckOpen, paths: @[bare])
        doAssert st.settle(st.idle()), st.log.lastLines
        doAssert st.survey.findFile(bare) < 0
        doAssert st.log.said(
          "headers name no datum: use Choose system... in the Files window"), st.log.lastLines
        st.shutdown()

      block staleChoice:
        # a file that is LISTED is "loaded already" when it was placed as it would be now.
        # taking the choice back after the file is loaded is refused, so a later show stays
        let dir = fx.dir / "listed"
        createDir(dir)
        let listed = dir / "nad83.p1"
        writeAngles(listed, @["H SEG P1 test", datumLine("NAD83")], [Origin])
        var st = initAppState()
        st.setSystem "EPSG:32040"
        st.apply Command(kind: ckBrowse, paths: @[dir])
        doAssert st.settle(not st.fileList.scanning and st.fileList.entries.len == 1)
        st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: listed,
          code: "EPSG:4267", byHand: true))
        var chosen = CrsDef()
        doAssert st.settle(st.crsChoices.chosenFor(listed, chosen)), st.log.lastLines
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: listed, origin: coAgent)
        doAssert st.settle(st.survey.findFile(listed) >= 0 and st.idle()), st.log.lastLines
        doAssert st.fileLayer(listed).placed.source.id == "EPSG:4267"
        st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: listed, byHand: false))
        doAssert st.settle(st.log.said(
          "cannot be changed while the survey is loaded")), st.log.lastLines
        doAssert st.crsChoices.chosenFor(listed, chosen) and chosen.code == "EPSG:4267"
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: listed, origin: coAgent)
        doAssert st.settle(st.idle()), st.log.lastLines
        doAssert st.fileLayer(listed).placed.source.id == "EPSG:4267" and
          not st.fileLayer(listed).placed.sourceFromHeader
        doAssert st.log.said("nad83.p1 is loaded already"), st.log.lastLines
        st.shutdown()

      block showUnlisted:
        # a file shown by an absolute path that the file list does not hold is placed too
        var st = initAppState()
        st.setSystem "EPSG:32040"
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: nad27, origin: coAgent)
        doAssert st.settle(st.survey.findFile(nad27) >= 0 and st.idle()), st.log.lastLines
        let got = st.fileLayer(nad27).xys
        doAssert st.fileLayer(nad27).placed.target.id == "EPSG:32040" and got.len == 2 and
          abs(got[0][0] - 2_000_000.0) < 0.01, $got
        st.shutdown()

      block noProjectSystem:
        var st = initAppState()
        st.load nad27
        doAssert st.settle(st.survey.findFile(nad27) >= 0 and st.idle()), st.log.lastLines
        let l = st.fileLayer(nad27)
        doAssert l.placed.noTarget and not l.placed.sameSystem, $l.placed
        let got = l.xys
        # as the file gives them, in degrees (the impossible latitude too: nothing judges it)
        doAssert got.len == 3 and abs(got[0][0] - Origin.lon) < 1e-6 and
          abs(got[0][1] - Origin.lat) < 1e-6, $got
        doAssert abs(got[2][0] - Other.lon) < 1e-6 and abs(got[2][1] - Other.lat) < 1e-6, $got
        st.shutdown()

      block sameSystem:
        var st = initAppState()
        st.setSystem "EPSG:4267"
        st.load nad27
        doAssert st.settle(st.survey.findFile(nad27) >= 0 and st.idle()), st.log.lastLines
        let l = st.fileLayer(nad27)
        doAssert l.placed.sameSystem and not l.placed.noTarget, $l.placed
        let got = l.xys
        doAssert got.len == 3 and abs(got[0][0] - Origin.lon) < 1e-6 and
          abs(got[0][1] - Origin.lat) < 1e-6, $got
        doAssert st.log.said("no transform"), st.log.lastLines
        st.shutdown()

      block choiceWins:
        var st = initAppState()
        st.setSystem "EPSG:32040"
        st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: nad83, code: "EPSG:4267",
          byHand: true))
        var chosen = CrsDef()
        doAssert st.settle(st.crsChoices.chosenFor(nad83, chosen)), st.log.lastLines
        st.load nad83
        doAssert st.settle(st.survey.findFile(nad83) >= 0 and st.idle()), st.log.lastLines
        let l = st.fileLayer(nad83)
        doAssert l.placed.source.id == "EPSG:4267" and not l.placed.sourceFromHeader, $l.placed
        let got = l.xys
        doAssert abs(got[0][0] - 2_000_000.0) < 0.01 and abs(got[0][1]) < 0.01, $got
        # taken back after the file is loaded: refused. An unlisted file loads again, still
        # from the choice, not the header.
        st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: nad83, byHand: false))
        doAssert st.settle(st.log.said(
          "cannot be changed while the survey is loaded")), st.log.lastLines
        doAssert st.crsChoices.chosenFor(nad83, chosen) and chosen.code == "EPSG:4267"
        st.load nad83
        doAssert st.settle(st.fileLayer(nad83).placed.source.id == "EPSG:4267" and
          not st.fileLayer(nad83).placed.sourceFromHeader and st.idle()), st.log.lastLines
        let again = st.fileLayer(nad83).xys
        doAssert abs(again[0][0] - 2_000_000.0) < 0.01 and abs(again[0][1]) < 0.01, $again
        st.shutdown()

when HaveCoords:
  proc writeSpsFile(path: string; headers: openArray[(string, string, string)];
      points: openArray[(float, float)]) =
    ## An SPS receiver file: `headers` are (code, description, data), the points line 1.
    var f = SpsFile()
    for (code, description, data) in headers:
      f.headers.add SpsHeader(code: code, description: description, data: data)
    for k, (x, y) in points:
      f.points.add SpsPoint(kind: pkReceiver, line: 1, point: 101 + float(k), index: 1,
        code: "G1", easting: x, northing: y, elevation: 0, dayOfYear: -1, hour: -1,
        minute: -1, second: -1)
    let log = writeSps(f, path)
    doAssert log.len == 0, $log

  proc receivers(l: SurveyLayer): seq[(float, float)] =
    for i in 0 ..< l.points[prReceiver].index.len:
      result.add (l.points[prReceiver].index.x(i), l.points[prReceiver].index.y(i))
    result.sort

  proc threadCount(): int =
    ## The threads of this process; 0 where /proc lists none (not Linux).
    result = 0
    for _ in walkDir("/proc/self/task"): inc result

  proc chooseDegrees(st: var AppState; path: string) =
    st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: path, code: "EPSG:4326",
      byHand: true))
    var chosen = CrsDef()
    doAssert st.settle(st.crsChoices.chosenFor(path, chosen)), st.log.lastLines

  proc match(st: var AppState; paths: openArray[string]; carried = false) =
    let cmd = Command(kind: ckJoin, joinFile: st.sessions[0].id,
      joinFiles: paths.mapIt(JoinFile(path: it, kind: jkSps)),
      joinUnits: JoinUnits(survey: suMetres))
    let before = st.joinReport.serial
    if carried: st.startJoin(0, cmd, carried = true)
    else: st.apply(cmd)
    doAssert st.settle(st.joinReport.serial > before and not st.importing and
      st.jobs.active.len == 0), st.log.lastLines

  proc checkGeometry(path: string) =
    let box = initInbox()
    let poster = box.poster
    let jobs = initJobs()
    defer: jobs.stop()
    let id = jobs.submit(JobSpec(title: "Reread mixed survey"),
      proc (ctx: JobContext) {.gcsafe.} =
      {.cast(gcsafe).}:
        let request = initSurveyRequest(@[initSurveyFileSpec(path)])
        var place = FilePlace(target: some(CrsDef(code: "EPSG:32614")))
        let refused = readGeometry(request, [place], ctx, poster)
        place.source = some(SourceCrs(def: CrsDef(code: "EPSG:4326"), origin: coUser))
        let placed = readGeometry(request, [place], ctx, poster)
        doAssert refused.receiverCount == 0 and refused.relationCount == 0,
          "geometry kept records from a refused file"
        doAssert placed.receiverCount == 1 and placed.relationCount == Shots
        for xy in placed.table.receivers.values:
          doAssert abs(xy.x - 500_000) < 1, "geometry left the receiver in degrees")
    doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled})
    doAssert jobs.info(id).get.state == jsDone, jobs.info(id).get.error
    var mail: seq[Msg] = @[]
    box.drainInto(mail)
    doAssert mail.anyIt(it.kind == mkLog and "headers name no datum" in it.entry.text)

  proc lateReceiver() =
    withFixtures fx:
      let files = fx.surveySpsIn("angles", "degrees", "")
      let path = fx.dir / "late.x"
      let prefix = readFile(files.x)
      var point = readSps(files.r).points[0]
      (point.easting, point.northing) = (-99.0, 27.5)
      let row = encodeSps(point, sps21) & "\n"
      writeFile(path, prefix & repeat(' ', SurveyChunk - prefix.len - 1) & "\n" & row)
      doAssert sniff(path) == fkSpsRelation
      let record = fx.stationsSegd()
      let other = fx.dir / "other.r"
      writeSpsFile(other, [("00", "SPS format version num.", "SPS 2.1;"),
        ("20", "Description of grid units", "degrees;")], [(-99.0, 27.5)])
      block map:
        var st = initAppState()
        defer: st.shutdown()
        st.setSystem("EPSG:32614")
        st.load(path)
        doAssert st.idle()
        doAssert st.survey.findFile(path) < 0 and st.waitingForCrs == @[path],
          "map accepted a receiver without a datum"
      block refusedWithParsers:
        # The receiver's chunk refused while later chunks are with other parsers.
        let spread = fx.dir / "spread.x"
        let blank = repeat(' ', SurveyChunk - 1) & "\n"
        writeFile(spread, readFile(path) & blank & blank & blank)
        var st = initAppState()
        defer: st.shutdown()
        st.setSystem("EPSG:32614")
        st.load(files.x)
        doAssert st.idle() and st.survey.findFile(files.x) >= 0, st.log.lastLines
        let threads = threadCount()
        st.load(spread)
        doAssert st.idle() and st.waitingForCrs == @[spread], st.log.lastLines
        doAssert threadCount() == threads, "a refused read left its parsers running"
      block mapPlaced:
        var st = initAppState()
        defer: st.shutdown()
        st.setSystem("EPSG:32614")
        st.chooseDegrees(path)
        st.load(path)
        doAssert st.idle() and st.survey.findFile(path) >= 0, st.log.lastLines
        doAssert abs(st.fileLayer(path).receivers[0][0] - 500_000) < 1, "map left degrees"
        doAssert st.fileLayer(path).placed.source.id == "EPSG:4326"
      block direct:
        var st = initAppState()
        defer: st.shutdown()
        st.setSystem("EPSG:32614")
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: record)
        doAssert st.idle() and st.sessions.len == 1
        st.match([path])
        doAssert st.joinReport.outcome == joFailed and st.waitingForCrs == @[path],
          "join accepted a receiver without a datum"
      block directLater:
        var st = initAppState()
        defer: st.shutdown()
        st.setSystem("EPSG:32614")
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: record)
        doAssert st.idle() and st.sessions.len == 1
        st.match([other, path])
        doAssert st.waitingForCrs.sorted == @[path, other].sorted and
          st.log.said("other.r and late.x"), "join omitted a later datum refusal"
      block matched:
        var st = initAppState()
        defer: st.shutdown()
        st.setSystem("EPSG:32614")
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: record)
        doAssert st.idle() and st.sessions.len == 1
        st.chooseDegrees(path)
        st.match([path])
        doAssert st.survey.findFile(path) >= 0, st.log.lastLines
        doAssert abs(st.sessions[0].file.index.keys[1].rcvX - 500_000) < 1, "join left degrees"
        doAssert abs(st.fileLayer(path).receivers[0][0] - 500_000) < 1, "join layer left degrees"
      for chosen in [false, true]:
        var st = initAppState()
        defer: st.shutdown()
        st.apply Command(kind: ckBrowse, paths: @[fx.dir])
        doAssert st.settle(not st.fileList.scanning and st.jobs.active.len == 0)
        if chosen: st.chooseDegrees(path)
        st.load(path)
        doAssert st.idle() and st.survey.findFile(path) >= 0
        doAssert st.fileLayer(path).receivers[0][0] == -99
        st.setSystem("EPSG:32614")
        st.load(path)
        doAssert st.idle()
        if chosen:
          doAssert abs(st.fileLayer(path).receivers[0][0] - 500_000) < 1, "reused degrees"
        else:
          doAssert st.log.said("already on the map"), "reuse bypassed the missing datum"
      block relations:
        var st = initAppState()
        defer: st.shutdown()
        st.setSystem("EPSG:32614")
        st.apply Command(kind: ckBrowse, paths: @[fx.dir])
        doAssert st.settle(not st.fileList.scanning and st.jobs.active.len == 0)
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: record)
        doAssert st.idle() and st.sessions.len == 1
        st.match([other, files.x])
        doAssert st.waitingForCrs == @[other], "pure relations joined the datum request"
        st.match([files.x])
        doAssert st.survey.findFile(files.x) >= 0, "pure relations required a datum"
        let id = st.fileLayer(files.x).id
        st.match([files.x], carried = true)
        doAssert st.joinReport.outcome != joFailed and st.fileLayer(files.x).id == id,
          "pure relations required a datum"
      checkGeometry(path)

  proc placedUnits() =
    withFixtures fx:
      # the points of a feet file placed into metres are in metres: the map's unit is metres
      let feet = fx.dir / "feet.r"
      writeSpsFile(feet, [("00", "SPS format version num.", "SPS 2.1;"),
        ("20", "Description of grid units", "US survey feet;"),
        ("201", "Factor to metres", "0.3048006096;")],
        [(1_968_500.0, 13_123_333.333), (1_969_500.0, 13_123_333.333)])
      var st = initAppState()
      st.setSystem "EPSG:32614"
      st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: feet, code: "EPSG:2278",
        byHand: true))
      var chosen = CrsDef()
      doAssert st.settle(st.crsChoices.chosenFor(feet, chosen)), st.log.lastLines
      st.load feet
      doAssert st.settle(st.survey.findFile(feet) >= 0 and st.idle()), st.log.lastLines
      let got = st.fileLayer(feet).receivers
      doAssert got.len == 2 and abs(got[0][0] - 500_000.0) < 10 and
        abs(got[1][0] - got[0][0] - 304.6) < 0.3, $got
      doAssert st.fileLayer(feet).layerUnit == suMetres
      doAssert st.surveyLengthUnit == suMetres, $st.surveyLengthUnit
      doAssert st.unitSources[^1] == ("feet.r", suMetres), $st.unitSources
      doAssert st.unitsDisagree == "", st.unitsDisagree
      doAssert not st.log.said("disagree") and not st.log.said("headers say"),
        st.log.lastLines
      st.shutdown()
      # a file of degrees placed into a projected system is in metres too
      let deg = fx.dir / "deg.r"
      writeSpsFile(deg, [("00", "SPS format version num.", "SPS 2.1;"),
        ("12", "Geodetic datum spheroid", "WGS 84;"),
        ("20", "Description of grid units", "degrees;")],
        [(-99.0, 27.5), (-98.99, 27.5)])
      var sd = initAppState()
      sd.setSystem "EPSG:32614"
      sd.load deg
      doAssert sd.settle(sd.survey.findFile(deg) >= 0 and sd.idle()), sd.log.lastLines
      let gd = sd.fileLayer(deg).receivers
      doAssert gd.len == 2 and abs(gd[0][0] - 500_000.0) < 1.0, $gd
      doAssert sd.fileLayer(deg).layerUnit == suMetres and sd.surveyLengthUnit == suMetres
      doAssert sd.unitsDisagree == "", sd.unitsDisagree
      # and so is one of arc seconds, in the same places
      let sec = fx.dir / "sec.r"
      writeSpsFile(sec, [("00", "SPS format version num.", "SPS 2.1;"),
        ("12", "Geodetic datum spheroid", "WGS 84;"),
        ("20", "Description of grid units", "seconds of arc;")],
        [(-356_400.0, 99_000.0), (-356_364.0, 99_000.0)])
      sd.load sec
      doAssert sd.settle(sd.survey.findFile(sec) >= 0 and sd.idle()), sd.log.lastLines
      let gs = sd.fileLayer(sec).receivers
      doAssert gs.len == 2 and gs[0] == gd[0] and abs(gs[1][0] - gs[0][0] - 987.7) < 0.1 and
        sd.fileLayer(sec).layerUnit == suMetres, $gs & " after " & $gd
      sd.shutdown()

  proc namedDatum() =
    withFixtures fx:
      proc spsNamed(name, datum: string): string =
        result = fx.dir / name
        writeSpsFile(result, [("00", "SPS format version num.", "SPS 2.1;"),
          ("12", "Geodetic datum spheroid", datum & ";"),
          ("20", "Description of grid units", "metres;")],
          [(500_000.0, 3_000_000.0), (500_100.0, 3_000_000.0)])
      # NAD27 named, the project in WGS 84 / UTM 14N: said as a warning, nothing converted
      let nad27 = spsNamed("nad27.r", "NAD27")
      var st = initAppState()
      st.setSystem "EPSG:32614"
      st.load nad27
      doAssert st.settle(st.survey.findFile(nad27) >= 0 and st.idle()), st.log.lastLines
      doAssert st.fileLayer(nad27).receivers == @[(500_000.0, 3_000_000.0),
        (500_100.0, 3_000_000.0)]
      var warned = false
      for e in st.log:
        if e.severity == sevWarning and "nad27.r's headers name NAD27" in e.text and
            "WGS 84 / UTM zone 14N" in e.text and "not converted" in e.text and
            "choose" notin e.text: warned = true
      doAssert warned, st.log.lastLines
      doAssert not st.log.said("name no coordinate system"), st.log.lastLines
      st.shutdown()
      # a spelling with the year in full is the same datum: said, not warned
      let long = spsNamed("long.r", "WGS 1984")
      var wgs = initAppState()
      wgs.setSystem "EPSG:32614"
      wgs.load long
      doAssert wgs.settle(wgs.survey.findFile(long) >= 0 and wgs.idle()), wgs.log.lastLines
      doAssert wgs.log.said("headers name WGS 1984, the datum of")
      for e in wgs.log:
        doAssert e.severity != sevWarning or "not converted" notin e.text, wgs.log.lastLines
      # and a file of angles whose header says it is not refused for naming no datum
      let angles = fx.dir / "wgs1984.p1"
      writeAngles(angles, @["H SEG P1 test", datumLine("WGS 1984")], [Origin])
      wgs.load angles
      doAssert wgs.settle(wgs.survey.findFile(angles) >= 0 and wgs.idle()), wgs.log.lastLines
      doAssert wgs.fileLayer(angles).placed.source.id == "EPSG:4326"
      wgs.shutdown()
      # the same datum as the project's: no warning
      let nad83 = spsNamed("nad83.r", "NAD83")
      var same = initAppState()
      same.setSystem "EPSG:26914"
      same.load nad83
      doAssert same.settle(same.survey.findFile(nad83) >= 0 and same.idle()),
        same.log.lastLines
      doAssert same.fileLayer(nad83).placed.datumSame, $same.fileLayer(nad83).placed
      doAssert same.log.said("headers name NAD83, the datum of")
      for e in same.log:
        doAssert e.severity != sevWarning or "not converted" notin e.text, same.log.lastLines
      same.shutdown()

proc mapLoadWords() =
  # a map load never speaks of an import
  var r = CoordReport(failure: "the library failed", source: CrsLabel(id: "EPSG:4267"),
    target: CrsLabel(id: "EPSG:2278"))
  for (_, text) in coordWords(r, "a.sps", mapLoad = true):
    doAssert "import" notin text.toLowerAscii and "not loaded" in text, text
  doAssert "not imported" in coordWords(r, "a.sps")[0][1]
  r = CoordReport(points: 30, failed: 30, operations: @["an operation"],
    source: CrsLabel(id: "EPSG:4267"), target: CrsLabel(id: "EPSG:2278"),
    better: @[BetterWay(grids: @[MissingGrid(name: "g.tif", url: "https://example.org/g.tif")])],
    betterLeftOut: 2)
  for i in 1 .. 30: r.failedStations.add "L/" & $i
  let words = coordWords(r, "a.sps", mapLoad = true)
  doAssert words.len >= 3
  for (_, text) in words:
    doAssert "import" notin text.toLowerAscii, text
  doAssert "the Messages list names them" in words[^1][1] or
    "the Messages list names them" in words[^2][1], $words

proc checkLegacyLayer(fx: Fixtures) =
  let survey = fx.surveySps()
  let job = fx.dir / "Loose survey"
  var st = initAppState()
  st.rememberFilesIn(fx.dir / "config-loose-survey")
  defer: st.shutdown()
  st.apply Command(kind: ckNewProject, projectPath: job)
  doAssert st.settle(st.inProject and not st.surveyBusy and st.jobs.active.len == 0)
  let legacy = job / "survey" / "files" / survey.r.extractFilename
  createDir(legacy.parentDir)
  copyFile(survey.r, legacy)
  st.apply Command(kind: ckLoadSurvey, paths: @[legacy])
  doAssert st.settle(st.survey.findFile(legacy) >= 0 and not st.surveyBusy)
  let before = st.log.toSeq.len
  let missing = fx.dir / "absent" / survey.r.extractFilename
  st.useLiveAgentLevel(alChange)
  st.apply Command(kind: ckJoin, origin: coAgent, joinFile: NoSession,
    joinFiles: @[JoinFile(path: missing, kind: jkSps)])
  doAssert st.settle(not st.surveyBusy and st.jobs.active.len == 0)
  doAssert st.survey.findFile(legacy) >= 0, "the old map layer went away"
  let words = st.log.toSeq[before..^1].mapIt(it.text).join("\n")
  doAssert "The map still shows " & legacy in words and "Nothing from" notin words,
    "the unread original's summary omitted the visible legacy layer: " & words

proc main*() =
  withFixtures surveyFixture:
    checkLegacyLayer(surveyFixture)

  mapLoadWords()
  when HaveCoords:
    lateReceiver()
    placedUnits()
    namedDatum()
    placedSurveys()

  block kindsOfHeads:
    withFixtures fx:
      let sps = fx.surveySps()
      for (path, want) in [(sps.s, fkSpsSource), (sps.r, fkSpsReceiver), (sps.x, fkSpsRelation),
          (fx.surveyP1(), fkP1), (fx.surveySegy(), fkSegy), (fx.twoSetSegd(), fkSegd),
          (fx.hostileSurvey(hsNoLineEnds), fkSpsReceiver),
          (fx.hostileSurvey(hsHeadersOnly), fkSpsReceiver),
          (fx.hostileSurvey(hsBinary), fkUnknown), (fx.hostileSurvey(hsEmpty), fkUnknown)]:
        doAssert sniff(path) == want, path.extractFilename & ": " & $sniff(path)
      # Header records only in the first 4 KiB: the H00 record, and the name.
      var head = ""
      for i in 0 ..< 60:
        head.add alignLeft(if i == 0: "H00 SPS format version num.     SPS 2.1;"
          else: "H" & align($i, 2, '0') & " Some header", 80) & "\r\n"
      let bytes = bytesOf(head[0 ..< SniffBytes])
      for (name, want) in [("a.sps", fkSps), ("a.RPS", fkSpsReceiver),
          ("a.xps", fkSpsRelation), ("a.s01", fkSpsSource), ("a.ops", fkSpsReceiverRelation)]:
        doAssert fileKindOf(bytes, name, whole = false) == want, name
      # Without H00 naming SPS, the name must say SPS.
      let plain = bytesOf(head.replace("H00 SPS format version num.     SPS 2.1;",
        "H00 Format version             2.1;     ")[0 ..< SniffBytes])
      doAssert fileKindOf(plain, "a.txt", false) == fkUnknown
      doAssert fileKindOf(plain, "a.r", false) == fkSpsReceiver
      # Comments first, as a SEG-Y textual header starts: still SPS.
      let commented = "C This survey\nC was shot in 2026\n" & readFile(sps.r)
      doAssert fileKindOf(bytesOf(commented), "c.txt", whole = true) == fkSpsReceiver
      # A text file, and one with a NUL in it.
      doAssert fileKindOf(bytesOf("Notes on line 7\nall fine\n"), "n.txt", true) == fkUnknown
      var nul = readFile(sps.r)
      nul[100] = '\0'
      doAssert fileKindOf(bytesOf(nul), "survey.r", true) == fkUnknown

  block p190Doors:
    withFixtures fx:
      let path = fx.dir / "long.p190"
      let cards = repeat("H" & repeat(' ', 79) & "\n", 60)
      writeFile(path, cards & readFile(fx.surveyP1()))
      var opened = initAppState()
      defer: opened.shutdown()
      opened.apply Command(kind: ckOpen, paths: @[path])
      doAssert opened.idle()
      var listed = initAppState()
      defer: listed.shutdown()
      listed.apply Command(kind: ckBrowse, paths: @[fx.dir])
      doAssert listed.settle(not listed.fileList.scanning and listed.jobs.active.len == 0)
      let entry = listed.fileList.find(path)
      let layer = opened.survey.findFile(path)
      doAssert entry >= 0 and listed.fileList.entries[entry].kind == fkP1 and
        layer >= 0 and opened.survey.layers[layer].kind == fkP1,
        "long.p190 was not P1 in the listing or direct open"
      listed.apply Command(kind: ckLoadSurvey, paths: @[path])
      doAssert listed.settle(listed.survey.findFile(path) >= 0), "load survey missed long.p190"
      doAssert listed.fileLayer(path).kind == fkP1

  block spsByContent:
    # .sps names no kind: Files and File > Open tell it by its records.
    withFixtures fx:
      let sps = fx.surveySps()
      let x = readFile(sps.x)
      let r = readFile(sps.r)
      let mixed = x & r.splitLines.filterIt(not it.startsWith('H')).join("\n")
      var files: seq[(string, FileKind)]
      for (name, text, kind) in [("west.sps", x, fkSpsRelation), ("job_R.sps", r, fkSpsReceiver),
          ("mixed.sps", mixed, fkSps)]:
        let path = fx.dir / name
        writeFile(path, text)
        files.add (path, kind)
      var opened = initAppState()
      defer: opened.shutdown()
      var listed = initAppState()
      defer: listed.shutdown()
      listed.apply Command(kind: ckBrowse, paths: @[fx.dir])
      doAssert listed.settle(not listed.fileList.scanning and listed.jobs.active.len == 0)
      for (path, kind) in files:
        let entry = listed.fileList.find(path)
        # One at a time: mixed.sps replaces the others on the map.
        opened.apply Command(kind: ckOpen, paths: @[path])
        doAssert opened.idle()
        let layer = opened.survey.findFile(path)
        doAssert entry >= 0 and listed.fileList.entries[entry].kind == kind,
          path.extractFilename & " in Files"
        doAssert layer >= 0 and opened.survey.layers[layer].kind == kind,
          path.extractFilename & " from the direct open"

  block listedAsWhatTheyAre:
    withFixtures fx:
      let dir = fx.dir / "line 7"
      createDir(dir)
      let sps = fx.plantedSps()
      for p in [sps.s, sps.r, sps.x, fx.surveyP1(), fx.surveySegy()]:
        copyFile(p, dir / p.extractFilename)
      writeFile(dir / "notes.txt", "nothing to see\n")
      var st = initAppState()
      st.apply Command(kind: ckBrowse, paths: @[dir], showFirst: true)
      doAssert st.settle(not st.fileList.scanning and st.shownPath == dir / "survey-clean.sgy")
      var kinds: seq[string]
      for e in st.fileList.entries: kinds.add e.name & " " & $e.kind
      doAssert kinds == @["planted.r SPS R", "planted.s SPS S", "planted.x SPS X",
        "survey-clean.sgy SEG-Y", "survey.p1 P1"], $kinds
      doAssert st.fileList.others == 1
      # A folder's survey files are listed, not loaded.
      doAssert st.survey.findFile(dir / "planted.r") < 0
      # Stepping passes them by, both ways.
      var t: FileTable
      t.update(st.fileList, "", FileOrder())
      let shown = dir / "survey-clean.sgy"
      doAssert t.stepped(st.fileList, shown, 1) == shown and
        t.stepped(st.fileList, shown, -1) == shown
      doAssert t.stepped(st.fileList, "", 1) == shown and t.stepped(st.fileList, "", -1) == shown
      # A direct load keeps the shown file.
      st.apply Command(kind: ckLoadSurvey, paths: @[dir / "planted.r"])
      doAssert st.settle(st.survey.findFile(dir / "planted.r") >= 0)
      doAssert st.shownPath == shown and st.fileList.chosen == shown
      # Requested again, unchanged: loaded already.
      st.apply Command(kind: ckLoadSurvey, paths: @[dir / "planted.r"])
      doAssert st.log.has("planted.r is loaded already, as it is now.")
      st.shutdown()

  block surveyNamesAndDomains:
    withFixtures fx:
      let sps = fx.plantedSps()
      let headers = "H00 SPS format version num.     SPS V2.1;\n"
      let x = readFile(sps.x)
      let o = x.replace("\nX", "\nO")
      doAssert o != x
      for (name, kind) in [("a.rel", fkUnknown), ("a.rcv", fkUnknown), ("a.rec", fkUnknown),
          ("a.o", fkSpsReceiverRelation), ("a.o01", fkSpsReceiverRelation),
          ("a.OPS", fkSpsReceiverRelation), ("a.x", fkSpsRelation), ("a.x01", fkSpsRelation),
          ("a.xps", fkSpsRelation), ("a.r", fkSpsReceiver), ("a.r01", fkSpsReceiver),
          ("a.rps", fkSpsReceiver), ("a.s01", fkSpsSource)]:
        let path = fx.dir / name
        let domain = if kind == fkSpsReceiverRelation: rdReceiver else: rdSource
        doAssert xRecordDomain(path) == domain, name & " X record domain"
        doAssert namedKind(path) == kind, name & " name kind"
        let headerKind = if kind == fkUnknown: fkSps else: kind
        doAssert surveyKind(headers, path, true) == headerKind, name & " header-only kind"
      doAssert surveyKind(x, "no-ending", true) == fkSpsRelation
      doAssert surveyKind(o, "no-ending", true) == fkSpsReceiverRelation
      doAssert surveyKind(x & o, "mixed.x", true) == fkSps, "mixed relation domains"

  block receiverRelationsListedAndLoaded:
    withFixtures fx:
      let x = readFile(fx.plantedSps().x)
      let dir = fx.dir / "relations"
      createDir(dir)
      let named = dir / "named.o"
      let letter = dir / "letter.x"
      writeFile(named, x)
      writeFile(letter, x.replace("\nX", "\nO"))
      var st = initAppState()
      st.apply Command(kind: ckBrowse, paths: @[dir])
      doAssert st.settle(not st.fileList.scanning)
      for path in [letter, named]:
        let e = st.fileList.find(path)
        doAssert e >= 0 and st.fileList.entries[e].kind == fkSpsReceiverRelation and
          st.fileList.entries[e].typeText == "SPS O",
          path.extractFilename & " file-list label"
        st.load(path)
        doAssert st.settle(st.survey.findFile(path) >= 0)
        let layer = st.fileLayer(path)
        doAssert layer.xRuns == 0 and layer.relationRuns > 0, path.extractFilename & " map domain"
        doAssert $layer.kind == "SPS O", path.extractFilename & " map layer label"
      st.shutdown()

  block loadsWithProgress:
    withFixtures fx:
      let sps = fx.plantedSps()
      let p1 = fx.surveyP1()
      let before = [snapshot(sps.s), snapshot(sps.r), snapshot(sps.x), snapshot(p1)]
      var st = initAppState()
      st.load(sps.s, sps.r, sps.x)
      st.load(sps.r)
      doAssert st.log.has("Survey work is running: try again when it ends", sevWarning)
      doAssert st.surveyLoading(sps.r)
      doAssert st.settle(st.survey.layers.len == 3 and st.jobs.active.len == 0), st.log.lastLines
      for j in st.jobs.list:
        doAssert j.spec.title.startsWith("Load ") and j.state == jsDone, $j
        doAssert j.progress.done == j.progress.total and j.progress.total > 0, $j.progress
      let r = st.fileLayer(sps.r)
      doAssert r.kind == fkSpsReceiver and r.points[prReceiver].len == Channels
      doAssert r.counts[prReceiver].moved == 1 and r.counts[prReceiver].zero == 1
      doAssert r.size == getFileSize(sps.r) and r.modified == getLastModificationTime(sps.r)
      doAssert st.log.has("Loaded planted.r (SPS R): " & $Channels & " receiver points. 1 record " &
        "with the receiver at (0, 0); 2 receiver stations " &
        "given again (1 at other coordinates: the last is kept).", sevWarning), st.log.lastLines
      doAssert st.log.has("Loaded planted.x (SPS X): " & $Shots & " X records for " &
        $Shots & " field records.")
      # parseSEG's own word on the record without coordinates, by line.
      doAssert st.log.said("line "), st.log.lastLines
      doAssert st.fileLayer(sps.x).relationRuns == Shots
      # Not listed: loaded again on request, in place of the layer before.
      st.load(sps.r)
      doAssert st.settle(st.log.has("Loaded planted.r (SPS R) again", sevWarning))
      doAssert st.survey.layers.len == 3
      # A P1 file holds sources, as the S file does: one source file is loaded at a time.
      st.load(p1)
      doAssert st.settle(st.survey.findFile(p1) >= 0 and st.jobs.active.len == 0)
      doAssert st.log.has("Loaded survey.p1 (P1): " & $(P1Shots + 1) & " source points. 1 " &
        "record with the source at (0, 0). It replaces planted.s: one S file is loaded at a " &
        "time.", sevWarning), st.log.lastLines
      doAssert st.survey.findFile(sps.s) < 0 and st.survey.layers.len == 3
      # Taken out again.
      st.apply Command(kind: ckUnloadSurvey, layer: st.fileLayer(p1).id)
      doAssert st.log.has("survey.p1 was taken out of the survey.") and
        st.survey.layers.len == 2
      st.apply Command(kind: ckUnloadSurvey, layer: SurveyLayerId(999))
      doAssert st.log.has("Ignored \"unload survey\": survey layer 999 is not loaded.",
        sevWarning)
      st.shutdown()
      doAssert [snapshot(sps.s), snapshot(sps.r), snapshot(sps.x), snapshot(p1)] == before,
        "loading changed a survey file"

  block aCheckHoldsNoFrame:
    # With a relation file of 200 000 X records loaded, a file opened (as each
    # step through a folder opens one) is checked against it on a job that
    # reads the relations where they are: the frame that takes the file in
    # holds no copy of them. Seen to fail: with `checkWork` given the layer's
    # relations by value (a copy on this thread), "the open's frame took 470
    # ms" (debug). And the layer can be unloaded while a check reads it.
    withFixtures fx:
      let xp = fx.dir / "big.x"
      let header = SpsHeader(code: "00", description: "SPS format version num.",
        data: "SPS 2.1;")
      var x = SpsFile(headers: @[header])
      for i in 0 ..< 200_000:
        x.relations.add SpsRelation(fieldRecord: 1 + i, recordIncrement: 1, instrumentCode: '1',
          srcLine: float(100 + i div 1000), srcPoint: float(1000 + i mod 1000), srcIndex: 1,
          fromChannel: 1, toChannel: 240, channelIncrement: 1, rcvLine: 200, fromReceiver: 1000,
          toReceiver: 1239, rcvIndex: 1)
      doAssert writeSps(x, xp).len == 0
      var st = initAppState()
      st.load(xp)
      doAssert st.settle(st.survey.layers.len == 1 and st.jobs.active.len == 0), st.log.lastLines
      doAssert st.fileLayer(xp).relationRuns == 200_000
      var longest = Duration()
      for name in ["one.sgy", "two.sgy"]:
        copyFile(fx.surveySegy(), fx.dir / name)
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: fx.dir / name)
        doAssert waitUntil((
          let t0 = ownTime()
          discard st.drainInbox()
          longest = max(longest, ownTime() - t0)
          st.sessions.len == 1 and st.sessions[0].name == name and st.jobs.active.len == 0))
      doAssert longest < initDuration(milliseconds = 20), "the open's frame took " &
        $longest.inMilliseconds & " ms"
      # unloaded while a check of the next file is under way: it ends, and says nothing
      copyFile(fx.surveySegy(), fx.dir / "three.sgy")
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: fx.dir / "three.sgy")
      doAssert st.settle(st.sessions.len == 1 and st.sessions[0].name == "three.sgy")
      st.apply Command(kind: ckUnloadSurvey, layer: st.fileLayer(xp).id)
      doAssert st.settle(st.jobs.active.len == 0)
      for e in st.log: doAssert e.severity != sevError, st.log.lastLines
      st.shutdown()

  block openAndBrowseSurveyFiles:
    withFixtures fx:
      let sps = fx.surveySps()
      let segy = fx.surveySegy()
      var st = initAppState()
      # File > Open of a seismic file, then of a survey file: the plot stays.
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: segy, listFolder: true)
      doAssert st.settle(st.shownPath == segy)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: sps.r)
      doAssert st.settle(st.surveyOffers == @[sps.r] and st.idle()), st.log.lastLines
      doAssert st.survey.findFile(sps.r) < 0
      discard st.drainInbox()
      doAssert st.shownPath == segy and st.fileList.chosen == segy and st.sessions.len == 1
      doAssert not st.log.said("not a SEG-Y"), st.log.lastLines
      # Opened (the command line): into the survey too.
      st.apply Command(kind: ckOpen, paths: @[sps.s])
      doAssert st.settle(st.survey.findFile(sps.s) >= 0) and st.sessions.len == 1
      # An agent's mixed selection loads the survey and shows the seismic file.
      var browsed = initAppState()
      browsed.apply Command(kind: ckBrowse, paths: @[sps.x, sps.s, fx.twoSetSegd(), sps.r],
        showFirst: true, origin: coAgent)
      doAssert browsed.settle(browsed.survey.layers.len >= 4 and
        browsed.shownPath == fx.twoSetSegd() and browsed.idle()), browsed.log.lastLines
      for p in [sps.s, sps.r, sps.x]: doAssert browsed.survey.findFile(p) >= 0, p
      # One survey file supplied at startup: loaded once, its folder listed.
      var alone = initAppState()
      alone.apply Command(kind: ckBrowse, paths: @[sps.r], showFirst: true, atStart: true)
      doAssert alone.settle(alone.survey.findFile(sps.r) >= 0 and not alone.fileList.scanning and
        alone.idle()), alone.log.lastLines
      discard alone.drainInbox()
      var loads = 0
      for j in alone.jobs.list:
        if j.spec.title in ["Load survey.r", "Open survey.r"]: inc loads
      doAssert loads == 1, $loads & " loads"
      doAssert alone.fileList.chosen == "" or alone.fileList.chosen.endsWith(".sgy") or
        alone.fileList.chosen.endsWith(".sgd"), alone.fileList.chosen
      for s in [st.addr, browsed.addr, alone.addr]: s[].shutdown()

  block positionsOfOpenFiles:
    withFixtures fx:
      var st = initAppState()
      st.apply Command(kind: ckOpen, paths: @[fx.surveySegy()])
      doAssert st.settle(st.sessions.len == 1 and st.survey.findTraces(st.sessions[0].id) >= 0)
      let s = st.sessions[0]
      let l = st.survey.layers[st.survey.findTraces(s.id)]
      doAssert l.origin == loTraces and l.base == s.base and l.traces == SurveyTraces
      doAssert l.points[prSource].len == Shots and l.points[prReceiver].len == Channels
      doAssert l.kind == fkSegy and l.keysRevision == s.file.keysRevision
      doAssert st.log.count(sevWarning) == 0, st.log.lastLines
      var job: JobInfo
      for j in st.jobs.list:
        if j.spec.title == "Read the positions in survey-clean.sgy": job = j
      doAssert job.state == jsDone and job.progress.phase == "preparing the map" and
        job.progress.done == job.progress.total and job.spec.reads == @[s.path], $job
      st.apply Command(kind: ckClose, file: s.id)
      doAssert st.survey.findTraces(s.id) < 0 and st.survey.layers.len == 0
      # A file with sources at (0, 0) says so, once.
      st.apply Command(kind: ckOpen, paths: @[fx.surveySegy(pdZeroCoordinates)])
      doAssert st.settle(st.sessions.len == 1 and st.survey.layers.len == 1)
      doAssert st.log.has($Channels & " traces without source coordinates"), st.log.lastLines
      # A record without coordinates (stations only) says how to place it.
      st.apply Command(kind: ckOpen, paths: @[fx.demoFile("record.sgd")])
      doAssert st.settle(st.sessions.len == 2 and st.survey.layers.len == 2), st.log.lastLines
      doAssert st.log.said("record.sgd carries no source or receiver coordinates"),
        st.log.lastLines
      # Said once a folder: another such file there says nothing.
      let other = fx.demoFile("record.sgd").parentDir / "record2.sgd"
      copyFile(fx.demoFile("record.sgd"), other)
      st.apply Command(kind: ckOpen, paths: @[other])
      doAssert st.settle(st.sessions.len == 3 and st.survey.layers.len == 3), st.log.lastLines
      doAssert not st.log.said("record2.sgd carries no source"), st.log.lastLines
      st.shutdown()

  block hostileFiles:
    withFixtures fx:
      var st = initAppState()
      var paths: seq[string]
      for h in HostileSurvey: paths.add fx.hostileSurvey(h)
      when not defined(windows):
        let pipe = fx.dir / "hostile" / "pipe.sps"
        doAssert posix.mkfifo(pipe.cstring, 0o600) == 0
        paths.add pipe
      # one at a time: of the files that hold receivers only the last loaded stays
      template layerOf(h: HostileSurvey): untyped =
        st.load(fx.hostileSurvey(h))
        doAssert st.idle(), "a hostile survey file hung its load"
        discard st.drainInbox()
        st.fileLayer(fx.hostileSurvey(h))
      # The last record lost its coordinates and is counted as unread.
      let truncated = layerOf(hsTruncated)
      doAssert truncated.points[prReceiver].len == Channels - 1 and
        truncated.counts[prReceiver].missing == 0
      doAssert st.log.said("truncated.rps has 1 unread line"), st.log.lastLines
      doAssert layerOf(hsHugeLine).points[prReceiver].len == Channels
      doAssert st.log.said("longer than 65536 bytes"), st.log.lastLines
      doAssert layerOf(hsJunkTail).points[prReceiver].len == JunkTailReceivers
      doAssert st.log.has("junk-tail.rps turns into other data (16 MiB with no SPS records), " &
        "so it was read up to byte 1677", sevWarning), st.log.lastLines # (16 MiB, to its last line)
      doAssert st.log.has("lines of junk-tail.rps hold binary data", sevWarning)
      # Binary bytes and no line end: read no further than the junk tail, either.
      # Seen to fail with the junk counted in lines (each chunk one line, but 64
      # records to parseSEG): read to its end, no word of where the read stopped.
      doAssert layerOf(hsBinaryTail).points[prReceiver].len == JunkTailReceivers
      doAssert st.log.said("binary-tail.rps turns into other data (16 MiB with no SPS " &
        "records), so it was read up to byte"), st.log.lastLines
      doAssert layerOf(hsNoLineEnds).points[prReceiver].len == Channels
      doAssert layerOf(hsHeadersOnly).points[prReceiver].len == 0
      var refused = @[fx.hostileSurvey(hsBinary), fx.hostileSurvey(hsEmpty)]
      when not defined(windows): refused.add paths[^1]
      st.load(refused)
      doAssert st.idle(), "a hostile survey file hung its load"
      for h in [hsBinary, hsEmpty]:
        let p = fx.hostileSurvey(h)
        doAssert st.survey.findFile(p) < 0
        doAssert st.log.has("Cannot load " & p & ": it is not an SPS or SEG P1 file.", sevError), p
      when not defined(windows):
        doAssert st.log.has("Cannot load " & paths[^1] & ": it is not a regular file (a named " &
          "pipe, a device).", sevError), st.log.lastLines
      # The log stays readable: a file's problems are capped.
      var hugeLines = 0
      for e in st.log:
        if e.source == "huge-line.rps": inc hugeLines
      doAssert hugeLines <= MaxProblems + 2, $hugeLines # and "N more", and "Loaded"
      st.shutdown()

  block fixedCardsWithABinaryCard:
    # 80-byte cards without line ends: a card of binary data among them is
    # passed by alone.
    withFixtures fx:
      var f = SpsFile(headers: @[SpsHeader(code: "00", description: "SPS format version num.",
        data: "SPS 2.1;")])
      for line in 0 ..< 4:
        for channel in 1 .. Channels:
          f.points.add SpsPoint(kind: pkReceiver, line: RcvLine + float64(line),
            point: FirstRcvPoint + float64(channel - 1), index: 1, code: "G1",
            easting: rcvX(channel), northing: OriginY + 50 * float64(line), elevation: Elevation,
            dayOfYear: -1, hour: -1, minute: -1, second: -1)
      var cards: seq[string]
      for line in spsText(f).text.splitLines:
        if line.len > 0: cards.add alignLeft(line, 80)
      var binary = newString(80)
      for i in 0 ..< 80: binary[i] = char(i * 7 mod 32) # control bytes
      let path = fx.dir / "cards.rps"
      writeFile(path, cards[0 .. 72].join("") & binary & cards[73 .. ^1].join(""))
      var st = initAppState()
      st.load(path)
      doAssert st.settle(st.survey.findFile(path) >= 0), st.log.lastLines
      doAssert st.fileLayer(path).points[prReceiver].len == 4 * Channels
      doAssert st.log.has("1 line of cards.rps holds binary data", sevWarning), st.log.lastLines
      st.shutdown()

  block bigFileInChunks:
    # An R file of several chunks: every record is read across the cuts, and
    # a cancel stops a load between chunks.
    withFixtures fx:
      let path = fx.dir / "big.rps"
      var text = "H00 SPS format version num.     SPS 2.1;\n"
      const n = 160_000 # about 13 MB: 3 to 4 chunks
      for i in 0 ..< n:
        let p = SpsPoint(kind: pkReceiver, line: float64(1 + i div 1000),
          point: float64(1 + i mod 1000), index: 1, code: "G1", easting: 500_000 + float64(i),
          northing: 6_000_000, elevation: 10, staticCorrection: NaN, pointDepth: NaN,
          seismicDatum: NaN, upholeTime: NaN, waterDepth: NaN, dayOfYear: -1, hour: -1,
          minute: -1, second: -1)
        text.add encodeSps(p, sps21) & "\r\n"
      writeFile(path, text)
      doAssert text.len > 3 * SurveyChunk
      var st = initAppState()
      st.load(path)
      doAssert st.settle(st.survey.findFile(path) >= 0), st.log.lastLines
      let l = st.fileLayer(path) # a copy: the layer goes with the unload below
      doAssert l.points[prReceiver].len == n and l.counts[prReceiver].given == n
      doAssert st.log.count(sevWarning) == 0, st.log.lastLines
      let at = l.stationPoint(prReceiver, Station(line: 80, point: 500, index: 1))
      doAssert at >= 0 and l.points[prReceiver].index.x(at) == 500_000 + 79_499
      st.apply Command(kind: ckUnloadSurvey, layer: l.id)
      st.load(path)
      for j in st.jobs.list:
        if j.state in {jsQueued, jsRunning}: st.apply Command(kind: ckCancelJob, job: j.id)
      doAssert st.settle(st.log.has("Loading big.rps was cancelled.") or
        st.survey.findFile(path) >= 0)
      doAssert st.survey.findFile(path) < 0, "the cancel did not stop the load"
      st.shutdown()

  block textLineNames:
    withFixtures fx:
      let path = fx.dir / "text-lines.p1"
      var lf = PLogicalFile(format: pfP1, header: @["H SEG P1 viewSEG test fixture: line CLT4960",
        " PROJECTION UTM 30N, GRID UNITS METRES"])
      for point in 1 .. 3:
        var r = initP1Record()
        (r.lineName, r.pointName, r.point) = ("CLT4960", $point, float64(point))
        (r.latitude, r.longitude) = (55.0 + float64(point) / 1000, -2.0)
        (r.easting, r.northing, r.depthOrElevation) = (p1X(float64(point)), P1Y, 12.0)
        lf.records.add r
      doAssert writeP1(P1File(files: @[lf]), path).len == 0
      func lines(l: SurveyLayer): seq[float64] =
        for s in l.points[prSource].station: result.add s.line
      var st = initAppState()
      st.load(path)
      doAssert st.idle and st.survey.findFile(path) >= 0, st.log.lastLines
      for line in st.fileLayer(path).lines: doAssert line.isNaN, "no rule: no line"
      # The import's trailing digits: loaded again by the import, line 4960.
      var opts = st.settings.join
      opts.trailingDigits = true
      st.apply Command(kind: ckJoin, joinFiles: @[JoinFile(path: path, kind: jkP1)],
        joinOptions: opts)
      doAssert st.idle
      doAssert st.fileLayer(path).lines == @[4960.0, 4960.0, 4960.0], $st.fileLayer(path).lines
      # A line name mapped (the import's options, kept in the settings) wins.
      var s = st.settings
      s.join.lineNames = @[LineName(name: "CLT4960", line: 12)]
      st.apply Command(kind: ckSettings, settings: s)
      st.load(path)
      doAssert st.idle
      doAssert st.fileLayer(path).lines == @[12.0, 12.0, 12.0], $st.fileLayer(path).lines
      st.shutdown()

  block landSurvey:
    # Local only: the private land survey, named in exampleFiles/names.cfg.
    let survey = privateFiles("landSps", "landRps", "landXps")
    if survey.len == 3:
      var st = initAppState()
      let start = epochTime()
      st.load(survey[0], survey[1], survey[2])
      doAssert st.settle(st.survey.layers.len == 3 and st.idle()), st.log.lastLines
      let seconds = epochTime() - start
      let s = st.fileLayer(survey[0])
      let r = st.fileLayer(survey[1])
      let x = st.fileLayer(survey[2])
      # The loaded layer includes the sources beyond the header cards.
      doAssert r.kind == fkSpsReceiver and s.kind == fkSpsSource and x.kind == fkSpsRelation
      doAssert r.points[prReceiver].len > 1000 and s.points[prSource].len > 1000
      doAssert x.relationRuns > 100_000
      doAssert r.gridUnit.measurementSystem == 2, "the land survey is in US survey feet"
      echo "  land survey: ", r.points[prReceiver].len, " receivers, ", s.points[prSource].len,
        " sources, ", x.relationRuns, " relation records of ", x.relationRecords,
        " records; loaded in ", formatFloat(seconds, ffDecimal, 2), " s"
      let record = privateFile("landSegd")
      if record.len > 0:
        st.apply Command(kind: ckOpen, paths: @[record])
        doAssert st.settle(st.sessions.len == 1 and st.survey.layers.len == 4), st.log.lastLines
        let f = st.sessions[0]
        var found = 0
        for t in 0 ..< f.len:
          let k = f.file.traceKeys(t)
          if k.isSeismic:
            for p in st.survey.tracePoints(f.base + t, k):
              if p.layer == r.id and p.role == prReceiver: inc found
        echo "  land survey record: ", found, " of ", f.len, " traces find their receiver"
        doAssert found > f.len div 2
      st.shutdown()

when isMainModule:
  main()
