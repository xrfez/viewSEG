## The words and figures of the Database tab of Missing traces and Trace quality: the stored
## job counts as text.

import std/[math, options, strutils, times]
import ../core/records/jobcountread
import ../core/reportdocs

const
  NoJobCounts* = QualityNoJobCounts
  ReadingCounts* = "Reading the job counts..."
  NoRecordsDb* = QualityNoDatabase
  NoCountRows* = "No rows."
  NoMissingRows* = "No stations with traces missing."
  ReceiverSide* = QualityReceivers
  ShotSide* = QualityShots
  AllRowsBox* = moDbAllRows.missingLabel
  AllRowsTip* = moDbAllRows.missingTip
  SortLabel* = qoDbSort.qualityLabel
  SortNames* = QualityDbSorts
  ComponentLabel* = qoDbComponent.qualityLabel
  ComponentNames* = QualityComponents
  PreviousPage* = qoDbPrevious.qualityLabel
  NextPage* = qoDbNext.qualityLabel
  CountsExportTip* = qoDbExport.qualityTip
  CountColumnTip* = "A dash is not measured. A figure after \xC2\xB1 is its stored error."
  FaultNames*: array[CountFault, string] = ["Header dead", "All zero", "Constant", "Clipped",
    "Spiky", "DC offset", "Non-finite"]

func number(x: float64): string =
  if x == round(x) and abs(x) < 1e15: $int64(x) else: formatFloat(x, ffDecimal, 1)

func countCell*(value: Option[int64]; error = none(float64)): string =
  ## A stored count, with its error when it has one; a dash when unmeasured.
  if value.isNone: return "-"
  result = $value.get
  if error.isSome and error.get != 0: result.add " \xC2\xB1" & number(error.get)

func snrSumCell*(r: CountRow): string =
  ## The stored SNR sum in dB, with its error when nonzero; a dash when the sum is absent.
  if r.snrSum.isNone:
    result = "-"
  else:
    result = number(r.snrSum.get)
  let error = r.errorSnrSum.get(0)
  if error != 0:
    result.add " \xC2\xB1" & number(error)

func missingCell*(r: CountRow): string =
  ## The missing count with the error of its two operands; a dash when there is none.
  let error = r.errorExpected.get(0) + r.errorLoaded.get(0)
  countCell(r.missing, if error != 0: some(error) else: none(float64))

func meanCell*(r: CountRow): string =
  ## The mean RMS; blank at a zero count or when unmeasured.
  let mean = rmsMean(r)
  if mean.isNaN: "" else: formatFloat(mean, ffDefault, 5)

func meanErrorCell*(r: CountRow): string =
  ## The error of the mean RMS, from the errors of its sum and its count; blank for none.
  let mean = rmsMean(r)
  let error = r.errorRmsSum.get(0) + abs(mean) * r.errorRmsCount.get(0)
  if mean.isNaN or error == 0: ""
  else: formatFloat(error / float64(r.rmsCount.get), ffDefault, 3)

func meanSnrCell*(r: CountRow): string =
  ## The mean SNR (dB); "not measured" when unmeasured or counted zero times.
  let mean = snrMean(r)
  if mean.isNaN: "not measured" else: formatFloat(mean, ffDefault, 5)

func meanSnrErrorCell*(r: CountRow): string =
  ## The SNR mean error in dB, calculated as (sum error + |mean| × count error) / count.
  ## Blank when the mean is unavailable or the error is zero.
  let mean = snrMean(r)
  let error = r.errorSnrSum.get(0) + abs(mean) * r.errorSnrCount.get(0)
  if mean.isNaN or error == 0: ""
  else: formatFloat(error / float64(r.snrCount.get), ffDefault, 3)

func stationCell*(x: float64): string =
  ## A line or point number; a dash for a shot whose station is not known.
  if x.isNaN: "-" else: number(x)

proc timeCell*(us: int64): string =
  ## A shot's time, UTC.
  fromUnix(us div 1_000_000).utc.format("yyyy-MM-dd HH:mm:ss")

func missingTotalsLine*(side: CountSide; s: CountSummary): string =
  ## The job's figures of one side: missing of the called traces of valid shots.
  let percent = missingPercent(s)
  result = (if side == cnReceivers: "Receiver stations: " else: "Valid shots: ") & $s.rows &
    "   Expected: " & $s.expected & "   Loaded: " & $s.loaded & "   Missing: " & $s.missing
  if not percent.isNaN: result.add " (" & formatFloat(percent, ffDecimal, 2) & "%)"

func qualityTotalsLine*(side: CountSide; s: CountSummary): string =
  ## The job's quality figures of one side.
  var faults = 0'i64
  for n in s.faults: faults += n
  let mean = rmsMean(s.rmsSum, s.rmsCount)
  let snr = snrMean(s.snrSum, s.snrCount)
  result = (if side == cnReceivers: "Receiver stations: " else: "Valid shots: ") & $s.rows &
    "   Traces: " & $s.traces & "   Unusable: " & $s.unusable & "   Faults: " & $faults
  if not mean.isNaN: result.add "   Mean RMS: " & formatFloat(mean, ffDefault, 5)
  result.add "   Mean SNR: " & (if snr.isNaN: "not measured" else: formatFloat(snr, ffDefault, 5))

func pageLine*(page, perPage, rows: int): string =
  ## Which rows are on screen.
  let first = page * perPage + 1
  "Rows " & $first & "-" & $(first + rows - 1)
