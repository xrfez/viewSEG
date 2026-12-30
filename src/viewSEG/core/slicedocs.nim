## Slice by shot log controls in draw order. The window book and settings hold
## accepted choices. Destination checks and folder runs belong to the dialog.

import std/[math, options]
from parseSEG import skSegd
import processSEG/continuous/slice
import agentlevel, command, cutcorrelate, cutgather, optiondocs, outputdocs, panels, state,
  windowbook

type SliceOption* = enum
  ## One row per control, including the two optional SEG-Y header choices.
  slFile = "slice.file"
  slSource = "slice.source"
  slLength = "slice.length"
  slStart = "slice.start"
  slAlign = "slice.align"
  slFormat = "slice.format"
  slOrder = "slice.order"
  slText = "slice.text"
  slBinary = "slice.binary"
  slCorrelated = "slice.correlated"
  slDestination = "slice.destination"
  slName = "slice.name"
  slRun = "slice.run"
  slClose = "slice.close"
  slOpen = "slice.open"
  slFolder = "slice.folder"

const
  NoCarry = "This recording's headers cannot be copied. It has more than one record, " &
    "uses Rev 3 extended recording mode or relative time, or has traces that state their " &
    "own shot's time. The slice gets new SEG-D Rev 3 headers."
  StartNoCarry* = "The copied headers cannot state a start other than the shot, so the " &
    "headers are written anew."
    ## Explains why a SEG-D slice of a SEG-D recording that starts off the shot is Rev 3.
  ChooseFileTip = "Open the recording to slice; it is shown in the Seismic window"
  OpenCut = "Open the sliced file"
  ChooseFolderTip = "Choose a folder: every recording in it is sliced in one run, each to a " &
    "file of its own in the destination folder"

func alignTip*(a: SliceAlign): string =
  ## One plain sentence for each alignment.
  case a
  of saNearest: "Each record starts at the sample nearest the requested start."
  of saLinear: "The sub-sample part of the start is shifted out by linear interpolation."
  of saCubic: "The sub-sample part of the start is shifted out by cubic interpolation."
  of saSinc: "Sinc is the most exact and the slowest."

func orderTip*(o: CutOrder): string =
  ## One plain sentence for each order.
  case o
  of coAsSource:
    "The traces of a record keep the recording's order: by station, then channel."
  of coByFlag:
    "All the components of one station together (vertical, inline, crossline, hydrophone), " &
      "then the next station."
  of coByComponent:
    "All the vertical traces, then all the inline, the crossline and the hydrophone, each " &
      "in station order."

const
  CorrelatedLabel = "Correlated with the project's reference"
  CorrelatedTip = "Correlate each record with the project's stored sweep as it is cut and " &
    "write the listen time only: the samples are those of slicing without this, then " &
    "writing the sliced file from Output with Correlated, in one step and one file."
  CorrelatedPilotWhy* = "A recording has no trace for each shot: choose the project's reference " &
    "in References."
    ## Explains why a pilot trace cannot serve as the sweep for a slice.
  UseTextTip = "The SEG-Y text header is the project's template, filled in for this file; " &
    "the note that the file was sliced by this program follows its last line, in the cards " &
    "it leaves free. Clear the box for the header a slice writes without one."
  UseBinaryTip = "The fields of the project's set are written into the SEG-Y binary file " &
    "header; the rest of it is the slice's own. Clear the box to write none of them."
  OrderOneComponent* = "The recording's headers code fewer than two components, so there " &
    "is nothing to group."
    ## Explains why the trace order menu disables grouping for a single component.
  OrderKeepsHeaders = "A SEG-D slice that keeps the recording's headers cannot reorder " &
    "its traces: it is written in the recording's order."

func alignOf*(k: SliceAlignKind): SliceAlign =
  ## Converts the saved alignment to the sampling method.
  case k
  of sakNearest: saNearest
  of sakLinear: saLinear
  of sakCubic: saCubic
  of sakSinc: saSinc

func orderOf*(k: SliceOrderKind): CutOrder =
  ## Converts the saved grouping to the requested trace order.
  case k
  of sokSource: coAsSource
  of sokStation: coByFlag
  of sokComponent: coByComponent

func sweepProblem*(st: AppState; recordMs, dtMs: float64; startMs = 0.0): string =
  ## Returns the reason a slice cannot be correlated. It must start at the shot
  ## (`startMs` = 0). With a NaN interval, each job checks its recording's sample count.
  let sweep = st.chosenSweep
  if startMs != 0: result = CorrelatedStartWhy
  elif sweep.pilot.isSome: result = CorrelatedPilotWhy
  elif sweep.why.len > 0: result = sweep.why
  elif not dtMs.isNaN and usableRecordMs(recordMs):
    result = correlationWhy(sweep.samples, sweep.intervalUs, recordMs, dtMs)
  else: result = ""

func sliceDocs*(st: AppState): array[SliceOption, OptionDoc] =
  ## Returns the accepted choices and command availability, independent of
  ## unsubmitted edits, the folder check and the window's shot count.
  ## Header choices explain when a project must be opened first.
  const
    Window = "command \"" & $ckWindows & "\": window \"slice\", windowPatch.slice."
    Picker = "Only the user chooses a file or folder in this dialog."
    Tick = ["off", "on"]
  func row(option: SliceOption; label, explain: string; value = ""; change = "";
      refused = ""; why = ""; unit = ""): OptionDoc =
    OptionDoc(id: $option, label: label, explain: explain, value: value, change: change,
      refused: refused, available: why.len == 0, whyNot: why, unit: unit)
  let book = st.windows.slice
  let settings = st.settings.cutGather
  let shown = st.shownFile(st.findPanel(MainPanel))
  let facts = st.recordingFacts
  let dt = if facts.ready: facts.dtMs else: NaN
  let why = st.sweepProblem(settings.recordMs, dt, book.startMs)
  let segd = shown >= 0 and st.sessions[shown].facts.summary.standard == skSegd
  let uncarried = segd and facts.ready and facts.carryHeaderBytes == 0
  let carried = segd and not uncarried and not (settings.correlated and why.len == 0) and
    book.format == sfkSegd and book.startMs == 0
  let order = if facts.ready and facts.componentCodes >= 2: orderOf(book.order) else: coAsSource
  result[slFile] = row(slFile, if shown >= 0: "Choose another file..." else: "Choose file...",
    ChooseFileTip, refused = Picker)
  result[slSource] = row(slSource, "Choose folder...", ChooseFolderTip, refused = Picker)
  result[slLength] = row(slLength, "Record length (ms)",
    "The length of each record in milliseconds, before correlation.",
    $settings.recordMs, refused = writeRefused(ckSettings), unit = "ms")
  result[slStart] = row(slStart, "Start (ms from the shot; negative is before)",
    "Start each record this many milliseconds from its shot. Use 0 for the shot time, " &
      "a negative value for time before it, or a positive value for time after it.",
    $book.startMs, Window & "startMs (milliseconds from the shot).", unit = "ms")
  result[slAlign] = row(slAlign, "Alignment", alignTip(alignOf(book.align)), $book.align,
    Window & "align (nearest, linear, cubic or sinc).")
  result[slFormat] = row(slFormat, "Format",
    if uncarried and book.format == sfkSegd: NoCarry
    elif segd and book.format == sfkSegd and book.startMs != 0: StartNoCarry
    else: "Write the sliced recording as SEG-D or SEG-Y.",
    $book.format, Window & "format (segd or segy).")
  result[slOrder] = row(slOrder, "Trace order",
    if order != coAsSource and carried: OrderKeepsHeaders else: orderTip(order),
    $book.order, Window & "order (source, station or component).")
  func header(option: SliceOption; label, name, tip, field, projectWhy: string;
      use: bool): OptionDoc =
    let reason = if projectWhy.len > 0: projectWhy
      elif name.len == 0: "Choose a " & label & " in the project."
      elif book.format != sfkSegy: "Choose SEG-Y to use the project's headers."
      else: ""
    let title = "Use the project's " & label
    result = row(option, if name.len > 0: title & " '" & name & "'" else: title,
      tip, Tick[ord(use)], Window & field & " (true or false).", why = reason)
  let text = st.chosenTextOf
  let binary = st.chosenBinaryOf
  result[slText] = header(slText, "text header template", if text.isSome: text.get.name else: "",
    UseTextTip, "useText", st.textWhy, book.useText)
  result[slBinary] = header(slBinary, "binary header set",
    if binary.isSome: binary.get.name else: "", UseBinaryTip, "useBinary", st.binaryWhy,
    book.useBinary)
  result[slCorrelated] = row(slCorrelated, CorrelatedLabel, CorrelatedTip,
    Tick[ord(settings.correlated)], refused = writeRefused(ckSettings),
    why = if settings.correlated: "" else: why)
  result[slDestination] = row(slDestination, "Change folder...",
    "Choose the folder for the sliced files.", refused = Picker)
  result[slName] = row(slName, "File name",
    "Give the sliced file a name without a folder. The project remembers the name you type.",
    book.name, Window & "name (a file name without a folder).")
  result[slRun] = row(slRun, "Slice",
    "Slice the recording and write the file; the Jobs window shows its progress",
    change = "command \"" & $ckCutGather & "\" with cutOptions (recordMs and startMs in " &
      "milliseconds) and cutDest for the shown recording. Requires write and approval " &
      "in Messages.", why = st.cutProblem)
  result[slClose] = row(slClose, "Close", "Close the Slice by shot log window.",
    refused = "Only the user can close this dialog.")
  result[slOpen] = row(slOpen, OpenCut, "Show the sliced file in the Seismic window.",
    st.cutWritten, "command \"" & $ckShowFile & "\" with path from this row, panel " &
      $int(MainPanel) & " and listFolder true.",
    why = if st.cutWritten.len == 0: "There is no sliced file to open." else: "")
  result[slFolder] = row(slFolder, "Slice the folder",
    "Slice every recording of the folder and write a file for each in the folder " &
      "above; nothing is replaced",
    refused = "Only the user can start a folder run in the dialog.", why = st.cutMenuProblem)
