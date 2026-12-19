## Reduce shot and sliced receiver observations against timed shots and survey calls.
## Each measured unit's SNR is summed and counted once.
##
## Seen to fail when a shot was keyed by its log row instead of its time (D386).
## Seen to fail when a gather or trace matched to the later of two rows with one time joined
## the first row's shot (shotKey took any row), and when the receiver calls took that row.
## Seen to fail when a duplicate stopped replacing an unusable observation, and when
## the validity, call membership, presence and measurement gates were bypassed.
## Seen to fail when the SEG-D group index was replaced by its reporting family.
## Seen to fail when a sliced trace could use a timed match with different or missing keys.
## Seen to fail with the workspace in SQLite's own temporary storage (`openTemporary`, TEMP
## tables: no file in the scratch folder), and without its configured cache size.
## The spill file's size is read through a handle (`getFileInfo`): Windows' directory entry
## (`getFileSize`) keeps a file's old size while another handle writes it.
## Seen to fail when an all-NaN first copy kept its place over a finite RMS copy.
## Seen to fail when the component plan omitted codes outside the named groups.
## Seen to fail when two reshoots at one point could establish a source component.
## Repeating an unlisted receiver with another component initially diagnosed it twice.
## Seen to fail when the components seen at each source were kept in a table in memory (200 000
## sources over receiver gathers grew the peak memory by 138 MB, one table of their components
## alone by 67 MB; in the workspace, 38 MB: the rows kept in memory).
## Seen to fail with a node's value counted in its vertical's group,
## "a node in a group: vertical 1". Omitting the finite check or taking the value of
## a killed, dead or undecoded copy gave "a skipped copy was counted".
## Keeping the first copy's value over a better copy's gave "the winning copy's value".
## Keeping the failed copy's SNR group gave "receiver 3 vertical: 0.0 dB over 0".
## Omitting the absolute dB tally lost the negative node's exposure.

import std/[assertions, importutils, options, os, sets, strutils, tables]
import parseSEG
from parseSEG/model/traceindex import mindex
import processSEG/qc/record
import processSEG/qc/amplitude
import viewSEG/core/[components, jobs, qualityreport, relationcheck, shotfollow, shotfollowtarget,
  shotlog]
import viewSEG/core/records/jobcountrows
import viewSEG/core/store/db
import utils/fixtures

const
  First = 1_000_000'i64
  Again = 2_000_000'i64
  Void = 3_000_000'i64
  Extra = 4_000_000'i64
  Unplaced = 5_000_000'i64

func query(time: int64; point: float64): ShotQuery =
  queryOfKeys(some(time), true, point, 5, point, 1)

func at(point: float64; index = 0'i16): StationKey =
  stationKey(20, point, index)

func trace(receiver: float64; sensor = 2'u8; code = 0'u8): JobTraceObservation =
  JobTraceObservation(keys: TraceKeys(srcLine: 5, srcPoint: 1, rcvLine: 20, rcvPoint: receiver,
    status: tsLive,
    sensorType: sensor, component: (if code == 0: sensor else: code)))

proc ownedOf(rows: JobCountRows): seq[int64] =
  ## The shots of the log that the rows mark as the selection's own gathers.
  for shot in [First, Again, Void, Extra, Unplaced]:
    if shot in rows.sources and rows.sources[shot].owned: result.add shot

proc issues(rows: JobCountRows; kind: JobCountIssue): int64 =
  for key, count in rows.issues:
    if key[0] == kind: inc result, count

proc main*() =
  let fixtures = newFixtures()
  defer: fixtures.remove()
  let scratch = fixtures.dir / "cache"
  createDir(scratch)

  proc workspaceFiles(): seq[string] =
    for path in walkFiles(scratch / "jobcount.*"): result.add path

  block scratchWorkspace:
    block:
      var b = initJobCountBuild("spill.sgy", scratch)
      privateAccess(JobCountBuild)
      let cache = b.workspace.prepare("PRAGMA cache_size")
      doAssert cache.step() and cache.columnInt(0) == -2048, "workspace cache must target 2 MiB"
      # A small cache makes the pages spill: they must reach a file in the scratch
      # folder, not memory or a folder SQLite picks itself.
      b.workspace.exec("""
        PRAGMA cache_size = 4;
        CREATE TABLE payload (id INTEGER PRIMARY KEY, data BLOB);
        WITH RECURSIVE keys(id) AS (VALUES(1) UNION ALL SELECT id+1 FROM keys WHERE id<600)
        INSERT INTO payload SELECT id, zeroblob(4096) FROM keys;
        """)
      let payload = b.workspace.prepare("SELECT count(*), sum(length(data)) FROM payload")
      doAssert payload.step() and payload.columnInt(0) == 600 and
        payload.columnInt(1) == 2_457_600, "workspace preserves data past its cache target"
      let files = workspaceFiles()
      doAssert files.len == 1 and getFileInfo(files[0]).size > 64 * 1024,
        "the workspace must spill to a file in the scratch folder: " & $files
    doAssert workspaceFiles().len == 0, "the workspace file must go with the build"
    doAssertRaises(StoreError):
      discard initJobCountBuild("spill.sgy", scratch / "missing")

  let log = ShotView(rows: @[
    Shot(timeUtcUs: some(First), sourceLine: 5, shotPoint: 1, fileNumber: some(1'i64)),
    Shot(timeUtcUs: some(Again), sourceLine: 5, shotPoint: 1, fileNumber: some(1'i64)),
    Shot(timeUtcUs: some(Void), sourceLine: 5, shotPoint: 2, status: "void"),
    Shot(timeUtcUs: some(Extra), sourceLine: 5, shotPoint: 9),
    Shot(timeUtcUs: some(Unplaced), sourceLine: NaN, shotPoint: NaN),
    Shot(sourceLine: 5, shotPoint: 3, fileNumber: some(3'i64))])
  let plan = initJobCountPlan(log, [at(1, 1), at(1, 2), at(2), at(3), at(4), at(9), at(Inf)], true)
  let shot = query(First, 1)
  let calls = JobShotCalls(record: 7,
    receivers: [(20.0, 1.0), (20.0, 2.0), (20.0, 3.0), (20.0, 5.0)].toHashSet)

  block shotGathers:
    var b = initJobCountBuild("shots.sgy", scratch)
    var failed = trace(1)
    failed.decodeFailed = true
    failed.flags = {afDead}
    failed.rms = some(50.0)
    var useful = trace(1)
    useful.rms = some(3.0)
    useful.flags = {afClipped, afSpiky}
    useful.weak = true
    useful.weakTested = true
    var later = useful
    later.rms = some(9.0)
    var killed = trace(2)
    killed.killed = true
    killed.flags = {afConstant}
    killed.rms = some(12.0)
    var aux = trace(3)
    aux.keys.status = tsAuxiliary
    b.addShotGather(plan, shot, calls, [failed, failed, killed, aux, trace(9), trace(NaN), trace(5)])
    b.addShotGather(plan, shot, calls, [useful, later, failed])
    var zero = trace(1, 3, 3)
    zero.flags = {afDead, afConstant}
    zero.noisyTested = true
    zero.noisy = true
    b.addShotGather(plan, shot, calls, [zero])
    let r = b.finishJobCountRows(plan)
    doAssert workspaceFiles().len == 0, "finishing a build removes its workspace file"
    doAssert First in r.sources and 0'i64 notin r.sources, "a shot is keyed by its time, not its row"
    doAssert r.path == "shots.sgy" and r.ownedOf == @[First]
    let s = r.sources[First]
    doAssert s.expected == 4 and s.loaded == 2, "shot presence includes kills and excludes extras"
    doAssert r.issues(jciUnlisted) == 1, "extra receivers are diagnosed"
    doAssert r.issues(jciUnplaced) == 2, "missing receiver keys and roster rows are diagnosed"
    doAssert r.issues(jciDuplicate) == 4, "all repeated physical keys are diagnosed"
    doAssert r.receivers[at(3)].loaded == 0, "auxiliary trace cannot fill the called receiver"
    doAssert at(5) notin r.receivers, "receiver outside the roster has no R row"
    doAssert s.all.traces == 3 and s.all.nonKilled == 2, "kills and copies have distinct trace rules"
    doAssert s.all.unusable == 1 and s.all.faults[qfAllZero] == 1
    doAssert s.all.faults[qfConstant] == 1, "killed flags are excluded from faults"
    doAssert s.all.faults[qfClipped] == 1 and s.all.faults[qfSpiky] == 1
    doAssert s.all.rmsCount == 2 and s.all.rmsSum == 3.0, "usable copy wins and ties keep file order"
    doAssert s.components[ComponentKind.ckVertical].rmsSum == 3.0
    doAssert s.components[ckInline].rmsCount == 1 and s.components[ckInline].rmsSum == 0.0
    doAssert s.all.noisyTested == 1 and s.all.noisy == 1
    doAssert s.all.weakTested == 1 and s.all.weak == 1

  block receiverParts:
    var o = SurveyGeometry()
    for (record, index, first, last) in [(7, 1, 1.0, 2.0), (8, 2, 1.0, 3.0)]:
      o.addSps(SpsFile(relations: @[SpsRelation(recordType: 'O', fieldRecord: record,
        recordIncrement: 1, srcLine: 20, srcPoint: 1, srcIndex: index, fromChannel: 1,
        toChannel: int(last - first) + 1, channelIncrement: 1, rcvLine: 5,
        fromReceiver: first, toReceiver: last, rcvIndex: index)]))
    var a = trace(1)
    a.shot = shot
    a.rms = some(2.0)
    var nanCopy = a
    nanCopy.rms = none(float64)
    nanCopy.flags = {afNonFinite}
    var again = a
    again.shot = query(Again, 1)
    var voided = trace(1, 4)
    voided.keys.srcPoint = 2
    voided.shot = query(Void, 2)
    voided.keys.status = tsDead
    voided.decodeFailed = true
    voided.rms = some(80.0)
    var extra = a
    extra.keys.srcPoint = 9
    extra.shot = query(Extra, 9)
    var unplaced = a
    unplaced.shot = query(Unplaced, 4)
    var untimed = a
    untimed.shot = queryOfKeys(none(int64), false, 3, NaN, NaN, 0)
    var unknown = trace(1, 0, 30)
    unknown.shot = again.shot
    var other = unknown
    other.keys.component = 31
    var aux = a
    aux.keys.status = tsAuxiliary
    var b = initJobCountBuild("receiver.sgy", scratch)
    b.addReceiverGather(plan, o, at(1, 1), [nanCopy, a, aux, voided, extra, untimed, unplaced])
    b.addReceiverGather(plan, o, at(1, 2), [a, again, unknown, other])
    b.addReceiverGather(plan, o, at(4), [extra])
    b.addReceiverGather(plan, o, at(Inf), [extra])
    let r = b.finishJobCountRows(plan)
    doAssert r.ownedReceivers == [at(1)].toHashSet, "only placed receivers with O are owners"
    doAssert r.ownedOf.len == 0 and not r.receivers[at(1)].owned,
      "a receiver gather owns no shot, and an R row is never owned"
    doAssert r.receivers[at(1)].expected == 2 and r.receivers[at(1)].loaded == 2,
      "overlapping O covers both timed valid reshoots once"
    doAssert r.receivers[at(1)].all.traces == 4, "unknown codes stay distinct and void traces stay off R"
    doAssert r.sources.len == 3 and r.sources[First].loaded == 1 and r.sources[Again].loaded == 1,
      "only timed called shots are reached"
    doAssert r.sources[Void].expected == 1 and r.sources[Void].loaded == 1, "void shots keep S presence"
    doAssert r.sources[Void].all.faults[qfHeaderDead] == 1 and r.sources[Void].all.unusable == 1
    doAssert r.sources[Void].all.missingComponents == 0,
      "sliced reshoots at one station cannot establish a missing component"
    doAssert r.sources[Void].all.rmsCount == 0, "header-dead decode failure has no RMS weight"
    doAssert r.sources[First].all.rmsCount == 1 and r.sources[First].all.rmsSum == 2.0,
      "a sliced copy with finite samples supplies RMS after an all-NaN copy"
    doAssert r.issues(jciDuplicate) == 2, "receiver parts deduplicate and auxiliaries are excluded"
    doAssert r.issues(jciUnmatched) == 2 and r.issues(jciUnlisted) == 1,
      "missing O, untimed traces and sources outside O are diagnosed"
    doAssert r.issues(jciUnplaced) == 2, "unplaced source and receiver are diagnosed"

    block inconsistentSlice:
      var wrong = a
      wrong.keys.srcPoint = 2
      var outside = a
      outside.keys.srcPoint = 9
      b = initJobCountBuild("different-shot.sgy", scratch)
      b.addReceiverGather(plan, o, at(1), [wrong, outside])
      let mismatched = b.finishJobCountRows(plan)
      doAssert mismatched.receivers[at(1)].loaded == 0,
        "a sliced trace must name the source station of its timed shot"
      doAssert mismatched.issues(jciUnmatched) == 2
      var missingKeys = a
      missingKeys.keys.srcLine = NaN
      missingKeys.keys.srcPoint = NaN
      b = initJobCountBuild("missing-source.sgy", scratch)
      b.addReceiverGather(plan, o, at(1), [missingKeys])
      let unkeyed = b.finishJobCountRows(plan)
      doAssert unkeyed.receivers[at(1)].loaded == 0
      doAssert unkeyed.issues(jciUnplaced) == 1, "a sliced trace needs a placed source station"

  block repeatedShotTime:
    # A void row at 5/1 and a valid row at 5/2 share one time: the first is the shot,
    # and the second's gathers and traces are diagnosed instead of joining its rows.
    const Shared = 6_000_000'i64
    let repeatedLog = ShotView(rows: @[
      Shot(timeUtcUs: some(Shared), sourceLine: 5, shotPoint: 1, status: "void",
        fileNumber: some(1'i64)),
      Shot(timeUtcUs: some(Shared), sourceLine: 5, shotPoint: 2, fileNumber: some(2'i64))])
    let twice = initJobCountPlan(repeatedLog, [at(1)], true)
    var second = trace(1)
    second.keys.srcPoint = 2
    second.shot = query(Shared, 2)
    var b = initJobCountBuild("repeated-shot.sgy", scratch)
    b.addShotGather(twice, second.shot, calls, [second])
    var r = b.finishJobCountRows(twice)
    doAssert r.sources.len == 0 and r.ownedOf.len == 0,
      "a gather of the later row must not join the first row's shot"
    doAssert r.issues.getOrDefault((jciUnmatched, "shot time is repeated in the log")) == 1,
      "a gather of the later row is diagnosed: " & $r.issues
    var first = trace(1)
    first.shot = query(Shared, 1)
    b = initJobCountBuild("first-shot.sgy", scratch)
    b.addShotGather(twice, first.shot, calls, [first])
    r = b.finishJobCountRows(twice)
    doAssert r.sources[Shared].expected == 4 and r.sources[Shared].loaded == 1,
      "the first row of a repeated time is the shot"
    var o = SurveyGeometry()
    o.addSps(SpsFile(relations: @[SpsRelation(recordType: 'O', fieldRecord: 7,
      recordIncrement: 1, srcLine: 20, srcPoint: 1, srcIndex: 1, fromChannel: 1,
      toChannel: 1, channelIncrement: 1, rcvLine: 5, fromReceiver: 2, toReceiver: 2,
      rcvIndex: 1)]))
    b = initJobCountBuild("repeated-receiver.sgy", scratch)
    b.addReceiverGather(twice, o, at(1), [second])
    r = b.finishJobCountRows(twice)
    doAssert Shared notin r.sources, "the later row of a repeated time is called for nothing"
    doAssert r.receivers[at(1)].expected == 0 and r.receivers[at(1)].loaded == 0
    doAssert r.issues.getOrDefault((jciUnmatched, "shot time is repeated in the log")) == 1,
      "a sliced trace of the later row is diagnosed: " & $r.issues

  block segDGroupIdentity:
    var b = initJobCountBuild("groups.sgd", scratch)
    let firstGroup = trace(1, 2, 1)
    let secondGroup = trace(1, 2, 2)
    let thirdGroup = trace(1, 2, 3)
    b.addShotGather(plan, shot, calls, [firstGroup, secondGroup])
    b.addShotGather(plan, shot, calls, [secondGroup, thirdGroup])
    let r = b.finishJobCountRows(plan)
    doAssert r.sources[First].all.traces == 3, "SEG-D groups with the same sensor family are distinct"
    doAssert r.receivers[at(1)].components[ComponentKind.ckVertical].traces == 3
    doAssert r.sources[First].loaded == 1 and r.issues(jciDuplicate) == 1

  block segYComponentAliases:
    var b = initJobCountBuild("aliases.sgy", scratch)
    var firstCode = trace(1, 0, 12)
    firstCode.keys.traceCode = 12
    var secondCode = trace(1, 0, 15)
    secondCode.keys.traceCode = 15
    b.addShotGather(plan, shot, calls, [firstCode, secondCode])
    let r = b.finishJobCountRows(plan)
    doAssert r.sources[First].components[ComponentKind.ckVertical].traces == 1
    doAssert r.issues(jciDuplicate) == 1

  block traceClockAndXSelection:
    var key = trace(1).keys
    key.record = 7
    key.channel = 1
    key.srcLine = 5
    key.srcPoint = 1
    key.srcIndex = 1
    key.rcvIndex = 1
    key.time = 2.25
    key.t0Ms = 250.0
    key.noteRecordedTime(toFirstSample, 2_250_000)
    var recording = SeismicFile()
    recording.mindex.detected = true
    recording.mindex.kind = skSegd
    recording.mindex.entries = @[TraceEntry()]
    recording.mindex.keys = @[key]
    var x = SurveyGeometry()
    x.addSps(SpsFile(relations: @[SpsRelation(recordType: 'X', fieldRecord: 7,
      recordIncrement: 1, srcLine: 5, srcPoint: 1, srcIndex: 1, fromChannel: 1,
      toChannel: 1, channelIncrement: 1, rcvLine: 20, fromReceiver: 1,
      toReceiver: 1, rcvIndex: 1)]))
    let selected = x.jobShotCalls(rowsOf([key], [0]), JobContext())
    var b = initJobCountBuild("timed.sgd", scratch)
    b.addShotGather(plan, queryOfTrace(recording, 0, key), selected,
      [JobTraceObservation(keys: key)])
    let r = b.finishJobCountRows(plan)
    doAssert r.ownedOf == @[Again] and r.receivers[at(1)].loaded == 1,
      "trace time zero selects the reshoot and X supplies its station calls"

  block unmatchedAndMeasuredZero:
    var b = initJobCountBuild("unmatched.sgy", scratch)
    b.addShotGather(plan, queryOfKeys(none(int64), false, 3, NaN, NaN, 0), calls, [trace(1)])
    b.addShotGather(plan, shot, JobShotCalls(why: "matched by channel", channelOnly: true),
      [trace(1)])
    let empty = b.finishJobCountRows(plan)
    doAssert empty.sources.len == 0 and empty.receivers.len == 0 and
      empty.issues(jciUnmatched) == 2, "untimed or unmatched X cannot supply job rows"
    b = initJobCountBuild("empty.sgy", scratch)
    b.addShotGather(plan, shot, calls, [trace(9)])
    let zero = b.finishJobCountRows(plan)
    doAssert zero.sources[First].owned and zero.sources[First].loaded == 0
    doAssert zero.receivers[at(2)].expected == 1 and zero.receivers[at(2)].loaded == 0

  block voidShotGather:
    var b = initJobCountBuild("void.sgy", scratch)
    b.addShotGather(plan, query(Void, 2), calls, [trace(1)])
    let r = b.finishJobCountRows(plan)
    doAssert r.ownedOf == @[Void] and r.sources[Void].all.nonKilled == 1
    doAssert r.receivers.len == 0, "void X contributes to the shot and neither R field"

  block amplitudesWithoutWeight:
    var b = initJobCountBuild("decode.sgy", scratch)
    var failed = trace(1)
    failed.decodeFailed = true
    failed.rms = some(4.0)
    failed.weakTested = true
    var nonFinite = trace(2)
    nonFinite.rms = some(Inf)
    nonFinite.flags = {afNonFinite}
    nonFinite.noisy = true
    nonFinite.weak = true
    var dead = trace(3)
    dead.keys.status = tsDead
    dead.rms = some(8.0)
    b.addShotGather(plan, shot, calls, [failed, nonFinite, dead])
    let source = b.finishJobCountRows(plan).sources[First]
    doAssert source.loaded == 3 and source.all.unusable == 2
    doAssert source.all.rmsCount == 0, "failed decodes and non-finite measurements carry no weight"
    doAssert source.all.weakTested == 0, "failed decodes cannot be tested for weak"
    doAssert source.all.noisy == 0 and source.all.weak == 0, "judgments need tested denominators"
    doAssert source.all.faults[qfNonFinite] == 1

  block finiteDuplicate:
    var b = initJobCountBuild("finite-copy.sgy", scratch)
    var nonFinite = trace(1)
    nonFinite.flags = {afNonFinite}
    nonFinite.rms = some(NaN)
    var finite = trace(1)
    finite.flags = {afNonFinite, afClipped}
    finite.rms = some(5.0)
    b.addShotGather(plan, shot, calls, [nonFinite])
    b.addShotGather(plan, shot, calls, [finite, nonFinite])
    let r = b.finishJobCountRows(plan)
    let source = r.sources[First].all
    doAssert source.traces == 1 and r.issues(jciDuplicate) == 2
    doAssert source.rmsCount == 1 and source.rmsSum == 5.0,
      "a copy with finite samples supplies RMS even when the first copy is all NaN"
    doAssert source.faults[qfNonFinite] == 1 and source.faults[qfClipped] == 1

  block unmeasuredUsableDuplicate:
    var b = initJobCountBuild("live-copy.sgy", scratch)
    var killed = trace(1)
    killed.killed = true
    var live = trace(1)
    live.flags = {afConstant}
    b.addShotGather(plan, shot, calls, [killed, live])
    let source = b.finishJobCountRows(plan).sources[First].all
    doAssert source.faults[qfConstant] == 1,
      "a usable copy keeps its findings even without an RMS measurement"

  block missingNamedComponent:
    var b = initJobCountBuild("components.sgy", scratch)
    b.addShotGather(plan, shot, calls, [trace(1), trace(1, 3), trace(2), trace(3)])
    let r = b.finishJobCountRows(plan)
    doAssert r.receivers[at(2)].all.missingComponents == 0, "one station cannot set a component plan"
    b = initJobCountBuild("components.sgy", scratch)
    b.addShotGather(plan, shot, calls, [trace(1), trace(1, 3), trace(2), trace(2, 3), trace(3)])
    let missing = b.finishJobCountRows(plan)
    doAssert missing.receivers[at(3)].components[ckInline].missingComponents == 1
    doAssert missing.receivers[at(1)].all.missingComponents == 0
    doAssert missing.receivers[at(3)].all.missingComponents == 1
    doAssert missing.sources[First].all.missingComponents == 0
    let wider = JobShotCalls(record: 8, receivers: [(20.0, 1.0), (20.0, 2.0), (20.0, 3.0),
      (20.0, 4.0), (20.0, 9.0)].toHashSet)
    b = initJobCountBuild("components.sgy", scratch)
    b.addShotGather(plan, shot, wider, [trace(1), trace(1, 3), trace(2), trace(2, 3), trace(3)])
    let gap = b.finishJobCountRows(plan)
    let absent = gap.receivers[at(4)]
    doAssert gap.receivers[at(3)].all.missingComponents == 1,
      "absent stations do not dilute the component population"
    doAssert absent.loaded == 0 and absent.all.missingComponents == 0,
      "an absent station is missing in presence rather than in component quality"
    b = initJobCountBuild("components.sgy", scratch)
    b.addShotGather(plan, shot, wider, [trace(1), trace(1, 3), trace(2), trace(2, 3),
      trace(3), trace(4), trace(9)])
    doAssert b.finishJobCountRows(plan).receivers[at(3)].all.missingComponents == 0,
      "a component must occur at half of the seen stations"

  block missingOtherComponent:
    var b = initJobCountBuild("other-components.sgy", scratch)
    var vertical = trace(1, 0, 12)
    vertical.keys.traceCode = 12
    var electric = trace(1, 0, 30)
    electric.keys.traceCode = 30
    var magnetic = trace(1, 0, 31)
    magnetic.keys.traceCode = 31
    b.addShotGather(plan, shot, calls, [vertical, electric, magnetic])
    vertical.keys.rcvPoint = 2
    electric.keys.rcvPoint = 2
    b.addShotGather(plan, shot, calls, [vertical, electric])
    vertical.keys.rcvPoint = 3
    b.addShotGather(plan, shot, calls, [vertical])
    let r = b.finishJobCountRows(plan)
    doAssert r.receivers[at(1)].all.traces == 3, "unclassified SEG-Y codes stay distinct"
    doAssert r.receivers[at(2)].all.missingComponents == 0,
      "one station cannot establish an unclassified component"
    doAssert r.receivers[at(3)].all.missingComponents == 1,
      "an established SEG-Y code outside the named groups counts as missing"
    for group in ckHydrophone .. ckCrossline:
      doAssert r.receivers[at(3)].components[group].missingComponents == 0

  block sourceComponentStations:
    var b = initJobCountBuild("reshoots.sgy", scratch)
    let inline = trace(1, 3)
    let vertical = trace(1)
    b.addShotGather(plan, shot, calls, [vertical, inline])
    b.addShotGather(plan, query(Again, 1), calls, [inline])
    b.addShotGather(plan, query(Void, 2), calls, [vertical])
    let oneStation = b.finishJobCountRows(plan)
    doAssert oneStation.sources[Void].all.missingComponents == 0,
      "reshoots at one source cannot establish a missing component"

    b = initJobCountBuild("reshoots.sgy", scratch)
    b.addShotGather(plan, shot, calls, [vertical, inline])
    b.addShotGather(plan, query(Again, 1), calls, [vertical])
    b.addShotGather(plan, query(Void, 2), calls, [inline])
    let twoStations = b.finishJobCountRows(plan)
    doAssert twoStations.sources[Again].components[ckInline].missingComponents == 1,
      "two distinct source stations establish a component and each shot is judged"

    const Unlocated = 6_000_000'i64
    let majorityLog = ShotView(rows: @[
      Shot(timeUtcUs: some(First), sourceLine: 5, shotPoint: 1),
      Shot(timeUtcUs: some(Again), sourceLine: 5, shotPoint: 1),
      Shot(timeUtcUs: some(Void), sourceLine: 5, shotPoint: 2),
      Shot(timeUtcUs: some(Extra), sourceLine: 5, shotPoint: 9),
      Shot(timeUtcUs: some(Unplaced), sourceLine: 6, shotPoint: 1),
      Shot(timeUtcUs: some(Unlocated), sourceLine: NaN, shotPoint: NaN)])
    let majorityPlan = initJobCountPlan(majorityLog, [at(1)], false)
    b = initJobCountBuild("reshoots.sgy", scratch)
    for (time, point) in [(First, 1.0), (Again, 1.0), (Void, 2.0), (Extra, 9.0)]:
      b.addShotGather(majorityPlan, query(time, point), calls, [vertical])
    b.addShotGather(majorityPlan, queryOfKeys(some(Unplaced), true, 1, 6, 1, 1), calls, [vertical])
    b.addShotGather(majorityPlan, queryOfKeys(some(Unlocated), true, 1, NaN, NaN, 0), calls,
      [vertical])
    b.addShotGather(majorityPlan, shot, calls, [inline])
    b.addShotGather(majorityPlan, query(Void, 2), calls, [inline])
    let half = b.finishJobCountRows(majorityPlan)
    doAssert half.sources[Unplaced].all.missingComponents == 1,
      "component frequency is judged against the distinct placed source stations"

  block unusableTies:
    var b = initJobCountBuild("unusable.sgy", scratch)
    var zero = trace(1)
    zero.flags = {afDead}
    var failed = trace(1)
    failed.decodeFailed = true
    b.addShotGather(plan, shot, calls, [zero, failed])
    let tied = b.finishJobCountRows(plan).sources[First]
    doAssert tied.all.unusable == 1 and tied.all.rmsCount == 1,
      "two unusable copies keep the first copy's zero RMS"

  block duplicateUnlistedStation:
    var b = initJobCountBuild("unlisted.sgy", scratch)
    b.addShotGather(plan, shot, calls, [trace(9)])
    b.addShotGather(plan, shot, calls, [trace(9, 3)])
    let r = b.finishJobCountRows(plan)
    doAssert r.issues(jciUnlisted) == 1, "multiple components are one unlisted station"

  block componentMinimum:
    var b = initJobCountBuild("single-inline.sgy", scratch)
    b.addShotGather(plan, shot, calls, [trace(1), trace(1, 3), trace(2)])
    let r = b.finishJobCountRows(plan)
    doAssert r.receivers[at(2)].all.missingComponents == 0,
      "one of two stations cannot establish the inline component"

  block nonKilledCopy:
    var b = initJobCountBuild("dead-copy.sgy", scratch)
    var killed = trace(1)
    killed.killed = true
    var dead = trace(1)
    dead.keys.status = tsDead
    b.addShotGather(plan, shot, calls, [killed, dead])
    let r = b.finishJobCountRows(plan).sources[First]
    doAssert r.all.traces == 1 and r.all.nonKilled == 1,
      "a non-killed observation establishes the fold numerator even in an unusable tie"
    doAssert r.all.faults[qfHeaderDead] == 0, "quality keeps the first equally unusable copy"

  block rows_past_the_bound_spill:
    # Seen to fail when every source was kept in the table (memorySources == n) or the
    # spilled key could not be read back.
    let dir = getTempDir() / "viewSEG-jobrows-spill"
    createDir(dir)
    const n = 16_384 + 2
    var b = initJobCountBuild("spill.sgy", dir)
    for i in 0 ..< n:
      b.addCalledPair(int64(i), stationKey(1, 1, 0))
    let r = b.finishJobCountRows(initJobCountPlan(ShotView(), [], false))
    doAssert r.sources.len == n and r.memorySources == 16_384,
      "rows past the bound spill as they arrive: " & $r.sources.len & " held " & $r.memorySources
    doAssert r.sources[0].expected == 1 and r.sources[int64(n - 1)].expected == 1
    let copy = r
    doAssert copy.sources[int64(n - 1)].expected == 1, "a copied result shares the spill file"
    doAssert r.receivers.len == 0

  block a_receiver_gather_selection_holds_no_table_per_source:
    when defined(linux):
      proc peakKb(): int =
        for line in lines("/proc/self/status"):
          if line.startsWith("VmHWM:"): return parseInt(line.splitWhitespace()[1])
      # 20 receivers, each hearing 10 000 shots of its own source line: 200 000 sources
      const receivers = 20
      const perReceiver = 10_000
      var log = ShotView()
      var relations: seq[SpsRelation] = @[]
      var roster: seq[StationKey] = @[]
      for r in 1 .. receivers:
        relations.add SpsRelation(recordType: 'O', fieldRecord: r, recordIncrement: 1,
          srcLine: 20, srcPoint: float64(r), srcIndex: 1, fromChannel: 1,
          toChannel: perReceiver, channelIncrement: 1, rcvLine: float64(100 + r),
          fromReceiver: 1, toReceiver: float64(perReceiver), rcvIndex: 1)
        roster.add at(float64(r))
        for p in 1 .. perReceiver:
          log.rows.add Shot(timeUtcUs: some(int64(r * 1_000_000 + p) * 1000),
            sourceLine: float64(100 + r), shotPoint: float64(p))
      var o = SurveyGeometry()
      o.addSps(SpsFile(relations: relations))
      let many = initJobCountPlan(log, roster, false)
      writeFile("/proc/self/clear_refs", "5") # the peak from here on
      let before = peakKb()
      var b = initJobCountBuild("selection", scratch)
      for r in 1 .. receivers:
        var traces = newSeqOfCap[JobTraceObservation](perReceiver)
        for p in 1 .. perReceiver:
          var t = trace(float64(r))
          (t.keys.srcLine, t.keys.srcPoint) = (float64(100 + r), float64(p))
          t.shot = queryOfKeys(some(int64(r * 1_000_000 + p) * 1000), true, NaN,
            float64(100 + r), float64(p), 1)
          t.rms = some(1.0)
          traces.add t
        b.addReceiverGather(many, o, at(float64(r), 1), traces)
      let r = b.finishJobCountRows(many)
      let grown = peakKb() - before
      doAssert r.sources.len == receivers * perReceiver and r.memorySources == 16_384
      doAssert r.sources[int64(1_000_005) * 1000].loaded == 1
      # AddressSanitizer's bookkeeping per allocation is in the peak: no bound on it there
      when not defined(addressSanitizer):
        doAssert grown < 50_000,
          "200 000 sources must not be held in memory: the peak grew by " & $grown & " kB"

  block snrOncePerUnit:
    # A named node by its vertical, in All alone; an unnamed node's three components (they
    # share one physical component, whichever ordinal is first) once; a hydrophone and a
    # rotated axis in All and their own group. Each station's own, though their values agree.
    func named(receiver: float64; code: uint8; db = none(float64)): JobTraceObservation =
      result = trace(receiver, 0, code)
      result.keys.traceCode = int16(code)
      (result.snrDb, result.snrNode) = (db, db.isSome)
    func unnamed(receiver: float64; ordinal: uint8; db: float64): JobTraceObservation =
      result = trace(receiver, 0, ordinal)
      result.keys.traceCode = 1
      (result.snrDb, result.snrNode) = (some(db), true)
    func own(receiver: float64; sensor: uint8; db: float64): JobTraceObservation =
      result = trace(receiver, sensor)
      result.snrDb = some(db)
    var b = initJobCountBuild("snr.sgy", scratch)
    b.addShotGather(plan, shot, calls, [named(1, 13), named(1, 12, some(-10.0)), named(1, 14),
      unnamed(2, 3, 4.0), unnamed(2, 1, 4.0), unnamed(2, 2, 4.0), own(3, 1, 4.0)])
    b.addShotGather(plan, query(Again, 1), calls, [own(1, 2, 8.0)])
    let r = b.finishJobCountRows(plan)
    let s = r.sources[First]
    doAssert s.all.snrCount == 3 and s.all.snrSum == -2.0,
      "each unit once: " & $s.all.snrSum & " over " & $s.all.snrCount
    doAssert s.all.snrAbsSum == 18.0, "the absolute dB tally lost the negative node"
    for kind in ckHydrophone .. ckCrossline:
      let want = if kind == ckHydrophone: (4.0, 1'i64) else: (0.0, 0'i64)
      doAssert (s.components[kind].snrSum, s.components[kind].snrCount) == want,
        "a node in a group: " & $kind & " " & $s.components[kind].snrCount
    for (point, db) in [(1.0, -10.0), (2.0, 4.0), (3.0, 4.0)]:
      let all = r.receivers[at(point)].all
      doAssert all.snrCount == (if point == 1: 2 else: 1) and
        all.snrSum == (if point == 1: db + 8 else: db),
        "receiver " & $point & ": " & $all.snrSum & " over " & $all.snrCount
      doAssert all.snrAbsSum == (if point == 1: abs(db) + 8 else: abs(db)),
        "a receiver lost its absolute dB tally"
    let rotated = r.sources[Again]
    let axis = rotated.components[ComponentKind.ckVertical]
    doAssert rotated.all.snrCount == 1 and axis.snrCount == 1 and axis.snrSum == 8.0,
      "a rotated axis is its own group's"
    doAssert axis.snrAbsSum == 8.0, "a component lost its absolute dB tally"

  block snrUnmeasuredAddsNothing:
    # -80 and 0 dB and an unmeasured shot at one receiver: -80 over two, in both tallies.
    # Killed, dead, failed and non-finite copies add nothing; a better copy's value replaces.
    var b = initJobCountBuild("snrsum.sgy", scratch)
    var low = trace(1)
    low.snrDb = some(-80.0)
    var zero = trace(1)
    zero.snrDb = some(0.0)
    var unmeasured = trace(1)
    unmeasured.rms = some(1.0)
    var skipped: seq[JobTraceObservation] = @[]
    for i in 0 .. 4:
      var t = trace(2, 2, uint8(10 + i))
      t.snrDb = some(if i == 3: NaN elif i == 4: -Inf else: 5.0)
      case i
      of 0: t.killed = true
      of 1: t.keys.status = tsDead
      of 2: t.decodeFailed = true
      else: discard
      skipped.add t
    var failedCopy = trace(3)
    failedCopy.decodeFailed = true
    failedCopy.snrDb = some(1.0)
    var better = trace(3)
    better.snrDb = some(7.0)
    b.addShotGather(plan, shot, calls, @[low] & skipped & @[failedCopy, better])
    b.addShotGather(plan, query(Again, 1), calls, [zero])
    b.addShotGather(plan, query(Extra, 9), JobShotCalls(record: 8,
      receivers: [(20.0, 1.0)].toHashSet), [unmeasured])
    let f = b.finishJobFileRows(plan, shotGathers = true)
    let one = f.rows.receivers[at(1)].all
    doAssert one.snrSum == -80.0 and one.snrCount == 2,
      "-80, 0 and unmeasured: " & $one.snrSum & " over " & $one.snrCount
    doAssert f.rows.receivers[at(2)].all.snrCount == 0, "a skipped copy was counted"
    let replaced = f.rows.receivers[at(3)]
    doAssert replaced.all.snrSum == 7.0, "the winning copy's value"
    let vertical = replaced.components[ComponentKind.ckVertical]
    doAssert vertical.snrSum == 7.0 and vertical.snrCount == 1,
      "receiver 3 vertical: " & $vertical.snrSum & " dB over " & $vertical.snrCount
    var calledSum = 0.0
    var calledCount = 0'i64
    for call in f.calls:
      if call.receiver == at(1):
        calledSum += call.counts.all.snrSum
        calledCount += call.counts.all.snrCount
    doAssert (calledSum, calledCount) == (-80.0, 2'i64),
      "the calls' tally: " & $calledSum & " over " & $calledCount
    doAssert f.rows.sources[Extra].all.snrCount == 0 and f.rows.sources[Again].all.snrCount == 1

  block overflowingRms:
    var b = initJobCountBuild("rms.sgy", scratch)
    var a = trace(1)
    a.rms = some(1.0e308)
    var second = a
    second.keys.rcvPoint = 2
    b.addShotGather(plan, shot, calls, [a, second])
    doAssertRaises ValueError:
      discard b.finishJobCountRows(plan)

when isMainModule:
  main()
