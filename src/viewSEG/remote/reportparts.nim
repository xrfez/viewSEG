## `state`'s result of the three folder reports for an agent: the parts `missing`, `quality`
## (beside each window's options) and `vibratorQc`. Each says where the report's latest run
## is (`core/reportrun`: running, done, cancelled or failed, with its job, folder and why) and
## gives the result table the window shows, a row per station or file, paged as the other
## table parts are (`offset`, `limit`, `total`; rows only when the part is named). The rows are
## in the order the window holds them; the columns are the window's, as keys (`columns`), with
## numbers as numbers and `null` for a value the window leaves empty. Nothing here changes the
## state or reads a file.

import std/[json, math, os]
import ../core/[jobs, missingjobs, qualityjobs, qualityreport, state, vibfolderconf,
  vibfolderjobs, vibfolderqc]
from ../core/missingreport import ssReceivers
from ../core/reportside import notCheckedNote, stackedNote, unreadNote
from ../core/sigtypes import timeText
from ../core/vibdocs import folderSentence
from ../core/vibjudge import nil
import agenttables

const
  MissingColumns* = ["line", "point", "missing"]
    ## the Missing traces table's columns: the station, and the records that lack it
  QualityFindings = [qfHeaderDead, qfAllZero, qfConstant, qfClipped, qfSpiky, qfDcOffset,
    qfNonFinite]
  QualityKeys = ["headerDead", "allZero", "constant", "clipped", "spiky", "dcOffset", "nonFinite"]
  VibratorColumns* = ["file", "controller", "vibrator", "timeUtc", "ffid", "sourceLine",
    "sourcePoint", "kind", "pair", "verdict", "sentence", "measures", "phaseToRecorded",
    "recordedToPlan", "polarity", "warnings", "problem"]
    ## the Vibrator QC table's columns; `measures` holds one per QC limit, under
    ## its column's head (`measureName`)

func num(x: float64): JsonNode =
  if x.classify in {fcNan, fcInf, fcNegInf}: newJNull() else: %x

func runJson(run: FolderRun): JsonNode =
  ## Where the run is, with its job, folder and why.
  result = %*{"state": $run.stage, "folder": run.folder, "subfolders": run.subfolders,
    "job": (if run.job == NoJob: newJNull() else: %int(run.job))}
  if run.listJob != NoJob: result["listJob"] = %int(run.listJob)
  if run.why.len > 0: result["why"] = %run.why

proc failed(j: JsonNode; why: string) =
  j["state"] = %"failed"
  j["why"] = %why

func noRows(j: JsonNode; why: string) =
  j["rows"] = newJArray()
  j["note"] = %why

proc missingRun*(run: FolderRun; page: Page): JsonNode =
  ## The Missing traces folder run: its state and, when done, the stations of the side the
  ## window shows (receivers of shot gathers, else sources of receiver gathers).
  result = runJson(run)
  if run.stage != rsDone: return
  let sink = QualitySink(run.sink)
  if sink == nil or not sink.result.ok or not sink.result.missing.ok:
    result.failed(if sink == nil: "the scan gave no result"
      elif sink.result.reason.len > 0: sink.result.reason
      else: sink.result.missing.reason)
    return
  let r = addr sink.result.missing
  if r.taken.len > 0 and r.mixed.len == 0: result["taken"] = %r.taken
  let stacked = stackedNote(r.notChecked)
  if stacked.len > 0: result["notChecked"] = %stacked
  if r.mixed.len > 0: result.noRows(r.mixed)
  elif r.shot.stats.records == 0 and r.receiver.stats.records == 0:
    result.noRows("no record was checked")
  else:
    let side = if r.shot.stats.records > 0: addr r.shot else: addr r.receiver
    let s = side.stats
    result["side"] = %(if s.side == ssReceivers: "receivers" else: "sources")
    result["summary"] = %*{"files": s.files, "records": s.records, "derived": s.derived,
      "inTemplate": s.inTemplate, "found": s.found, "missing": s.missing,
      "percentMissing": num(s.percentMissing)}
    result["columns"] = %MissingColumns
    var rows = newJArray()
    for i in pageOf(side.rows.len, page):
      let row = side.rows[i]
      rows.add %*[num(row.line), num(row.point), row.missing]
    result["rows"] = rows
    for k, v in paging(side.rows.len, page, rows.len): result[k] = v

func snrCount(tested, count: int): JsonNode =
  if tested == 0: newJNull() else: %count

proc qualityRun*(st: AppState; page: Page): JsonNode =
  ## The Trace quality folder run: its state and, when done, the stations of the side with
  ## more traces (named by `side`), plus the notes the window shows for a mix, for files
  ## taken or left out, and for files that could not be read. The summary gives the applied
  ## minimum SNR in dB. Both SNR counts are null wherever no trace was tested.
  ## Rows and totals require the folder inputs and minimum to match the scan.
  let run = st.folderRun(frQuality)
  result = runJson(run)
  if run.stage != rsDone: return
  let sink = QualitySink(run.sink)
  if sink == nil or not sink.result.ok:
    result.failed(if sink == nil: "the scan gave no result" else: sink.result.reason)
    return
  let answered = addr sink.result
  # The Folder tab also matches the submitted selection, kinds, QC settings and survey.
  # Both readers then compare the minimum by value so setting it back serves the same scan.
  let note = if not st.qualityFolderMatches(run): InputsChanged
    elif st.qualitySnrChanged(sink.result): SnrChanged
    else: answered.mixed
  if note.len > 0:
    result.noRows(note)
    return
  if answered.taken.len > 0: result["taken"] = %answered.taken
  let leftOut = notCheckedNote(answered.notChecked)
  if leftOut.len > 0: result["notChecked"] = %leftOut
  let unread = unreadNote(answered.unread)
  if unread.len > 0:
    result["unread"] = %unread
    var files = newJArray()
    for row in answered.unread:
      files.add %*{"path": row.path, "why": row.why}
    result["unreadFiles"] = files
  let receivers = mainSide(answered.receivers.totals, answered.sources.totals) == ssReceivers
  let report = if receivers: addr answered.receivers else: addr answered.sources
  let t = report.totals
  result["side"] = %(if receivers: "receivers" else: "sources")
  result["summary"] = %*{"files": t.files, "traces": t.traces, "killed": t.killed, "bad": t.bad,
    "stations": t.stations, "badStations": t.badStations, "lacking": t.lacking,
    "minSnrDb": answered.minSnrDb, "snrNote": t.snrNote(answered.minSnrDb),
    "noisyNote": t.noisyNote(if receivers: ssReceivers else: ssSources),
    "snrTested": snrCount(t.snrTested, t.snrTested), "lowSnr": snrCount(t.snrTested, t.lowSnr)}
  var columns = @["line", "point"]
  let lacking = t.components > 1 # the window shows these two only then
  if lacking: columns.add ["lacking", "lackFiles"]
  columns.add ["seen", "killed", "bad"]
  columns.add QualityKeys
  columns.add ["noisyTested", "noisy", "weakTested", "weak", "snrTested", "lowSnr"]
  result["columns"] = %columns
  var rows = newJArray()
  for i in pageOf(report.stations.len, page):
    let r = report.stations[i]
    var row = %*[num(r.line), num(r.point)]
    if lacking:
      row.add %componentList(r.lacking)
      row.add %r.lackFiles
    for n in [r.seen, r.killed, r.bad]: row.add %n
    for f in QualityFindings: row.add %r.counts[f]
    row.add %r.noisyTested
    row.add(if r.noisyTested > 0: %r.noisy else: newJNull())
    row.add %r.weakTested
    row.add(if r.weakTested > 0: %r.weak else: newJNull())
    row.add snrCount(r.snrTested, r.snrTested)
    row.add snrCount(r.snrTested, r.lowSnr)
    rows.add row
  result["rows"] = rows
  for k, v in paging(report.stations.len, page, rows.len): result[k] = v

func measureJson(ms: seq[FolderMeasure]; limit: vibjudge.QcLimit): JsonNode =
  for m in ms:
    if m.limit == limit:
      return %*{"measured": num(m.measured), "bound": num(m.bound), "status": $m.status}
  newJNull()

proc vibratorRun*(st: AppState; run: FolderRun; page: Page): JsonNode =
  ## The Vibrator QC run: its state, the files listed and, when done, a row per file with its
  ## verdict, sentence and measures, matched with the shot table as the window does.
  result = runJson(run)
  let listed = FolderListSink(run.listSink)
  if listed != nil and run.stage != rsListing: result["listed"] = %listed.files.len
  if run.stage notin {rsDone, rsCancelled}: return
  let sink = FolderQcSink(run.sink)
  if sink == nil:
    if run.stage == rsDone: result.failed("the run gave no result")
    return
  let table = sink.result
  let t = table.totals
  result["summary"] = %*{"files": t.files, "passed": t.passed, "failed": t.failed,
    "notJudged": t.notJudged, "problems": t.problems, "skipped": t.skipped,
    "forceNotJudged": t.forceNotJudged}
  if table.problems.len > 0: result["problems"] = %table.problems
  result["columns"] = %VibratorColumns
  var shown: seq[FolderRow] = @[]
  for i in pageOf(table.rows.len, page): shown.add table.rows[i]
  shown.withShots(st)
  var rows = newJArray()
  for r in shown:
    var measures = newJObject()
    for l in vibjudge.QcLimit: measures[vibjudge.measureName(l)] = measureJson(r.measures, l)
    var warnings = r.warnings
    warnings.add r.extraWarnings
    warnings.add r.weightWords
    rows.add %*[r.path.extractFilename, r.controller, r.vibrator,
      (if r.triggerNs == 0: "" else: timeText(r.triggerNs, 3)), r.shot.ffid, r.shot.line,
      r.shot.point, $r.kind, r.pair.extractFilename,
      (if r.outcome == foJudged: $r.verdict else: $r.outcome), folderSentence(r), measures,
      measureJson(r.fileMeasures, vibjudge.qlAvgPhase),
      measureJson(r.plan, vibjudge.qlAvgPhase), r.polarity,
      warnings, r.problem]
  result["rows"] = rows
  for k, v in paging(table.rows.len, page, rows.len): result[k] = v
