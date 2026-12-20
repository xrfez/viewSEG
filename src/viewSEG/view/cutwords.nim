## Words for Project > Slice by shot log (internal names keep "cut"). The sentences a finished slice logs
## live in `core/cutgatherjobs`; the refusals in `core/state`. The sentences
## that refuse a file that is not a continuous recording are `cutRefusal` in
## `core/cutgather` (the slice job says them too), exported here.

import std/[math, strutils]
import ../core/[cutgather, writeest]
from ../core/slicedocs import NoCarry, ChooseFileTip, OpenCut, ChooseFolderTip, alignTip, orderTip,
  OptCorrelated, CorrelatedTip, CorrelatedPilotWhy, UseTextTip, UseBinaryTip, OrderOneComponent,
  OrderKeepsHeaders
export NoCarry, ChooseFileTip, OpenCut, ChooseFolderTip, alignTip, orderTip,
  OptCorrelated, CorrelatedTip, CorrelatedPilotWhy, UseTextTip, UseBinaryTip, OrderOneComponent,
  OrderKeepsHeaders
export cutRefusal, standardExt, defaultName
import processSEG/continuous/slice

const
  CutWindowTitle* = "Slice by shot log###cutgather"
  CutMenuTip* = "Slice the recording the Seismic window shows into one record per shot of a " &
    "loaded shot log, and write them to a new file"
  Intro* = "Slices a continuous recording at the times of a shot log: one record per shot, " &
    "holding the recording's components, written to a new file. The recording is not changed."
  AlignNearest* = "Nearest sample"
  AlignLinear* = "Linear"
  AlignCubic* = "Cubic"
  AlignSinc* = "Sinc"
  FormatSegd* = "SEG-D Rev 3"
  FormatSegdKeep* = "SEG-D (the source's revision)"
  FormatSegy* = "SEG-Y"
  NeedSource* = "No recording is shown: choose the file to slice. It opens in the Seismic " &
    "window."
  NeedFolder* = "Choose the folder the file is written to."
  NeedName* = "Give the file a name."
  DestChecking* = "Checking the destination..."
  DestExists* = "A file or folder of this name is already in the folder: choose another " &
    "name or folder."
  NameHasFolder* = "The name is a file name: choose the folder with the button."
  HeadersNotRead* = "The recording's headers are still being read."
  RecordingBeingRead* = "The recording is being read to see whether the slice can use it."
  CountingShots* = "Counting the shots whose record starts inside the recording..."
  NeedSourceFolder* = "Choose the folder whose recordings are sliced."
  FolderBeingRead* = "Reading the folder..."

func alignWords*(a: SliceAlign): string =
  ## The drop-down's words for an alignment.
  case a
  of saNearest: AlignNearest
  of saLinear: AlignLinear
  of saCubic: AlignCubic
  of saSinc: AlignSinc

func orderWords*(o: CutOrder): string =
  ## The drop-down's words for the order of a record's traces.
  case o
  of coAsSource: "As in the recording"
  of coByFlag: "By flag (a station's components together)"
  of coByComponent: "By component (each component's stations together)"

const
  CorrelatedNoCarry* = "The recording's own SEG-D headers are not carried: correlated " &
    "records are not the length of the recording's, so the headers are built from the options."
func standardWords*(s: CutStandard; sourceSegd = false): string =
  ## The words for a file format. A SEG-D source cut into SEG-D keeps its own
  ## revision (the headers are its own); any other source gives Rev 3.
  if s == csSegy: FormatSegy
  elif sourceSegd: FormatSegdKeep
  else: FormatSegd

func sizeWords*(bytes: int64): string =
  ## Decimal units, one place.
  writeest.sizeWords(bytes)

func plural(n: int; one, many: string): string =
  $n & " " & (if n == 1: one else: many)

func summaryWords*(shots: CutShots; components, samples: int; opts: CutOptions;
    carryHeaderBytes: int64 = 0; outside = 0): string =
  ## "N shots (M rows have no time and are left out) (K shots start outside the file and are
  ## left out), C components, about X GB to write." `shots` are the ones a slice would write;
  ## `outside` is how many timed shots start outside the file and are left out.
  var anyStation, anySourceXY = false
  for s in shots.shots:
    if not (s.srcLine.isNaN or s.srcPoint.isNaN): anyStation = true
    if not (s.srcX.isNaN or s.srcY.isNaN): anySourceXY = true
  let bytes =
    if opts.standard == csSegdRev3 and carryHeaderBytes > 0:
      # headers carried from the source: its own bytes, then float32 samples
      int64(shots.shots.len) * (carryHeaderBytes + int64(components) * int64(samples) * 4)
    else:
      estimateBytes(opts, shots.shots.len, components, samples, anyStation, anySourceXY, false)
  result = plural(shots.shots.len, "shot", "shots")
  if shots.dropped > 0:
    result.add " (" & plural(shots.dropped, "row has", "rows have") &
      " no time and " & (if shots.dropped == 1: "is" else: "are") & " left out)"
  if outside > 0:
    result.add " (" & plural(outside, "shot starts", "shots start") &
      " outside the file and " & (if outside == 1: "is" else: "are") & " left out)"
  result.add ", " & plural(components, "component", "components") & ", about " &
    sizeWords(bytes) & " to write."

func noShotInsideWords*(): string =
  ## The sentence when no timed shot's record starts inside the recording.
  if NoShotHeld.len == 0: return ""
  NoShotHeld[0].toUpperAscii & NoShotHeld[1 .. ^1] & "."

func numberingWords*(shots: CutShots): string =
  ## What the records are numbered by, when it is not the log's file numbers.
  if shots.shots.len > 0 and not recordNumbers(shots).fromFileNumber:
    "Records are numbered 1 to " & $shots.shots.len &
      ": the log's file numbers do not rise in time order."
  else: ""
