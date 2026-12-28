## Words for the Trace quality window and View > Grids. Drawing lives in
## the frontend; this module holds the sentences.

import std/[options, strutils]
import ../core/missingreport except NoRows, countsLine, statisticLines
import ../core/[qualityreport, reportdocs]
from ../core/reportside import unreadNote, notCheckedNote
export reportdocs.ReceiversOption, reportdocs.SourcesOption, reportdocs.UntoldLabel,
  reportdocs.UntoldTip, reportdocs.UntoldNames, stationNoun, unreadNote, notCheckedNote

export reportdocs.headerTip

const
  QualityTip* = "Traces that are dead, all zero, constant, clipped, spiky, offset or not " &
    "finite, and stations that lack a component: the open file, or the files of a folder " &
    "you choose. A killed trace is counted as killed, not as bad."
  NeedFile* = NeedFileWhy
  NeedFolder* = "Choose a folder, then press Run."
  Ready* = "Ready."
  Scanning* = "Scanning."
  Stopped* = "The scan was stopped."
  ScanFailed* = "The scan failed."
  CappedNote* = "The list stopped at the file limit; later files were not scanned."
  StopButton* = QualityStopLabel
  ExportButton* = rwQuality.optionLabel(roExport)
  RunButton* = rwQuality.optionLabel(roRun)
  FolderButton* = rwQuality.optionLabel(roFolder)
  FileTab* = rwQuality.optionLabel(roTabFile)
  FolderTab* = rwQuality.optionLabel(roTabFolder)
  SubfoldersBox* = rwQuality.optionLabel(roSubfolders)
  SubfoldersTip* = rwQuality.optionTip(roSubfolders)
  QualityFileTabTip* = rwQuality.optionTip(roTabFile)
  QualityFolderTabTip* = rwQuality.optionTip(roTabFolder)
  QualityFolderTip* = rwQuality.optionTip(roFolder)
  QualityRunTip* = rwQuality.optionTip(roRun)
  QualitySideTip* = rwQuality.optionTip(roSide)
  QualityExportTip* = rwQuality.optionTip(roExport)
  NoFolderChosen* = "No folder chosen."
  UnreadFiles* = qoUnread.qualityLabel
  WithStats* = rwQuality.optionLabel(roStats)
  StatsTip* = rwQuality.optionTip(roStats)
  SuggestedName* = "trace-quality.csv"
  Written* = "Wrote the CSV."
  ExportFailed* = "The CSV could not be written."
  NoRows* = "Nothing to show."
  ExportIsData* = "The CSV was not written: that file is one the scan read, or one that is " &
    "open in viewSEG."
  SignatureNote* = QualitySignatureWhy
  NoStations* = "No station was measured."
  NoneUnread* = "No file was unread."
  ColLine* = QualityColLine
  ColPoint* = QualityColPoint
  ColLacking* = QualityColLacking
  ColLackFiles* = QualityColLackFiles
  ColSeen* = QualityColSeen
  ColKilled* = QualityColKilled
  ColBad* = QualityColBad
  ColHeaderDead* = QualityColHeaderDead
  ColAllZero* = QualityColAllZero
  ColConstant* = QualityColConstant
  ColClipped* = QualityColClipped
  ColSpiky* = QualityColSpiky
  ColDcOffset* = QualityColDcOffset
  ColNonFinite* = QualityColNonFinite
  ColNoisyTested* = QualityColNoisyTested
  ColNoisy* = QualityColNoisy
  ColWeakTested* = QualityColWeakTested
  ColWeak* = QualityColWeak
  ColSnrTested* = QualityColSnrTested ## Heading for the measured traces tested.
  ColLowSnr* = QualityColLowSnr       ## Heading for traces below the minimum.
  LineTip* = QualityLineTip
  PointTip* = QualityPointTip
  LackingTip* = QualityLackingTip
  LackFilesTip* = QualityLackFilesTip
  SeenTip* = QualitySeenTip
  DeadTip* = QualityDeadTip
  ZeroTip* = QualityZeroTip
  ConstantTip* = QualityConstantTip
  ClippedTip* = QualityClippedTip
  SpikyTip* = QualitySpikyTip
  DcTip* = QualityDcTip
  NonFiniteTip* = QualityNonFiniteTip
  NoisyTestedTip* = QualityNoisyTestedTip
  NoisyTip* = QualityNoisyTip
  WeakTestedTip* = QualityWeakTestedTip
  WeakTip* = QualityWeakTip
  KilledTip* = QualityKilledTip
  BadTip* = QualityBadTip
  FiguresTip* = "Each station (line and point) counts once, over all its components and " &
    "files. A trace with several findings is one bad trace."
  FilterStations* = rwQuality.optionLabel(roFilter)
  FilterStationsTip* = rwQuality.optionTip(roFilter)
  WithProblem* = "With a problem"     ## Default station list.
  AllStations* = "All"                ## Complete station list.

func plural(n: int; one, many: string): string =
  $n & " " & (if n == 1: one else: many)

func noProblemsLine*(report: QualityReport; minSnrDb: Option[float64]): string =
  ## Counts named stations with and without measurements, including SNR when a limit was used.
  ## When the scan's traces name no station at all, it counts those traces instead, the
  ## killed ones as not measured.
  let nameless = report.totals.stations == 0
  let unmeasured = if nameless: report.totals.killed else: report.unmeasuredStations
  if nameless:
    result = plural(report.totals.traces, "trace names", "traces name") &
      " no station, none with a problem"
  else:
    result = plural(report.totals.stations - unmeasured, "station", "stations") &
      " measured, none with a problem"
  if unmeasured > 0: result.add ", " & $unmeasured & " not measured"
  if minSnrDb.isSome and report.snrUnmeasuredStations > 0:
    let stations = plural(report.snrUnmeasuredStations, "station", "stations")
    result.add " (SNR not measured at " & stations & ")"

func emptyRowsLine*(report: QualityReport; showAll: bool; minSnrDb: Option[float64]): string =
  ## What the table says when the chosen list has no row. A scan that measured no station
  ## is not a clean file: that line comes before "none with a problem".
  if report.stations.len == 0: NoStations
  elif not showAll and report.problemRows == 0: noProblemsLine(report, minSnrDb)
  else: NoRows

func percentOf(n, whole: int): string =
  ## `n` of `whole` as a percentage, 0 for an empty whole.
  percentText(if whole <= 0: 0.0 else: 100.0 * float64(n) / float64(whole))

func countsLine*(t: Totals; folder: bool): string =
  ## What was read: files (for a folder) and traces.
  let traces = plural(t.traces, "trace", "traces")
  if folder: plural(t.files, "file", "files") & ", " & traces else: traces

func unknownWords(why: TemplateUnknown; side: StationSide): string =
  ## Why records of `side` were measured whole, after their count.
  let shots = side == ssReceivers
  case why
  of tuNoStation:
    if shots: "with no source station: load the relation file or a survey that places the source"
    else: "with no receiver station"
  of tuNoSources: "whose traces name no source station"
  of tuNoRecord: (if shots: "whose X record is not found" else: "whose O records are not found")
  of tuByChannel: "matched to their X record by channel, not by station"

func noStationLine*(t: Totals): string =
  ## How many traces of records whose template is known were left out because no station
  ## holds them; "" for none.
  if t.noStation == 0: ""
  else: plural(t.noStation, "trace", "traces") &
    " at no station (not placed by the headers or the survey): left out"

func wholeLine*(t: Totals; side: StationSide): string =
  ## How many records (of `ssSources`: receiver gathers) were measured whole although a
  ## relation file is loaded, because their template is not known, and why; "" for none.
  var whole = 0
  var why: seq[string] = @[]
  for w in TemplateUnknown:
    if t.unknown[w] > 0:
      whole += t.unknown[w]
      why.add $t.unknown[w] & " " & unknownWords(w, side)
  let (one, many) = if side == ssSources: ("receiver gather", "receiver gathers")
                    else: ("record", "records")
  if whole == 0: ""
  elif whole == 1: "1 " & one & " was measured whole: its template is not known (" & why[0] &
    ")"
  else: $whole & " " & many & " were measured whole: their template is not known (" &
    why.join(", ") & ")"

func statisticLines*(t: Totals; side: StationSide; folder: bool;
    minSnrDb = none(float64)): seq[string] =
  ## One line for each figure, worded for what is counted, in the words of the column
  ## headers. Counts are traces except the stations. Killed is not bad. Noisy and weak
  ## counts appear when some trace was tested for them. The noisy explanation also accounts
  ## for untested traces. The component line appears when the data has more than one
  ## component. Traces left out at no station and records measured whole have lines when
  ## there are some (`noStationLine`, `wholeLine`). Includes
  ## the SNR result against the scan minimum, or why it was unavailable.
  let noun = side.stationNoun
  let where = if folder: "the files" else: "the file"
  let measured = t.traces - t.killed
  result.add noun & " stations in " & where & ": " & $t.stations
  result.add "Traces: " & $t.traces & ", " & $t.killed & " killed, " & $measured & " measured"
  result.add "Bad traces: " & $t.bad & " (" & percentOf(t.bad, measured) & "% of the measured)"
  result.add noun & " stations with a bad trace: " & $t.badStations & " of " & $t.stations &
    " (" & percentOf(t.badStations, t.stations) & "%)"
  result.add "Dead: " & $t.counts[qfHeaderDead] & ", all zero: " & $t.counts[qfAllZero] &
    ", constant: " & $t.counts[qfConstant] & ", clipped: " & $t.counts[qfClipped] &
    ", spiky: " & $t.counts[qfSpiky] & ", DC offset: " & $t.counts[qfDcOffset] &
    ", not finite: " & $t.counts[qfNonFinite]
  if t.outside > 0:
    result.add "Left out as outside the template: " & plural(t.outside, "trace", "traces") &
      " (not counted above)"
  let unplaced = noStationLine(t)
  if unplaced.len > 0: result.add unplaced
  let whole = wholeLine(t, side)
  if whole.len > 0: result.add whole
  if t.noisyTested > 0:
    result.add "Noisy: " & $t.noisy & " of " & $t.noisyTested & " tested (" &
      percentOf(t.noisy, t.noisyTested) & "%)"
  let note = t.noisyNote(side)
  if note.len > 0: result.add note
  if t.weakTested > 0:
    result.add "Weak: " & $t.weak & " of " & $t.weakTested & " tested (" &
      percentOf(t.weak, t.weakTested) & "%)"
  result.add t.snrNote(minSnrDb)
  if t.snrTested == 0 and minSnrDb.isSome:
    result.add "Minimum SNR " & minimumText(minSnrDb) & " dB"
  if t.components > 1:
    result.add $t.lacking & " " & noun.toLowerAscii & " " &
      (if t.lacking == 1: "station lacks" else: "stations lack") & " a component" &
      (if folder: " in at least one file" else: "") & " (of " &
      $t.components & " components)"

func countLabel*(what: string; n: int): string =
  ## A button label with its count.
  what & " (" & $n & ")"

func jobSubtotalLine*(eligible: int64; measured: int; why: string): string =
  ## Under a File or Folder tab's figures: how much of what was measured the job would
  ## count (traces matched to the shot log and the survey), or why there is no such figure.
  if why.len > 0: "No job subtotal: " & why
  else: "Job subtotal: " & $eligible & " of the " & $measured & " traces measured match " &
    "the shot log and survey."
