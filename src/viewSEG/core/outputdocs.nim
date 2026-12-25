## The Output window's labels and help, shared by its drawing and the named
## `outputOptions` state read. The read describes choices held by the application.

import std/[options, os, strutils]
import agentlevel, command, optiondocs, outputbinary, outputjobs, outputnames, outputrevision,
  outputtext, references, state, windowbook
from panels import SortKey, keyName

type
  OutputOption* = enum ## In the order of the controls in the source and destination panes.
    ooSource = "source"
    ooChangeSource = "source.change"
    ooAll = "selection.all"
    ooNone = "selection.none"
    ooShown = "selection.shown"
    ooFilter = "filter"
    ooFolder = "selection.folder"
    ooFile = "selection.file"
    ooDestination = "destination"
    ooChangeDestination = "destination.change"
    ooNames = "names"
    ooNamesEdit = "names.edit"
    ooPatternName = "pattern.name"
    ooPatternSeparator = "pattern.separator"
    ooSeparatorDot = "pattern.separator.dot"
    ooSeparatorUnderscore = "pattern.separator.underscore"
    ooSeparatorHyphen = "pattern.separator.hyphen"
    ooPatternPart = "pattern.part"
    ooPatternWidth = "pattern.width"
    ooPatternText = "pattern.text"
    ooPatternVendor = "pattern.vendor"
    ooPatternUp = "pattern.up"
    ooPatternDown = "pattern.down"
    ooPatternRemove = "pattern.remove"
    ooPatternAdd = "pattern.add"
    ooPatternSave = "pattern.save"
    ooPatternDelete = "pattern.delete"
    ooFormat = "format"
    ooSegy = "format.segy"
    ooSegd = "format.segd"
    ooRevision = "revision"
    ooText = "text"
    ooTextEdit = "text.edit"
    ooBinary = "binary"
    ooBinaryEdit = "binary.edit"
    ooReversals = "reversals"
    ooDropKilled = "drop-killed"
    ooOwnFilters = "own-filters"
    ooProcessing = "processing"
    ooShifts = "shifts"
    ooSort = "sort"
    ooKeepOwn = "keep-own"
    ooCorrelated = "correlated"
    ooMirror = "keep-folders"
    ooRun = "run"
    ooStop = "stop"
    ooResultFile = "results.file"
    ooResultOutcome = "results.outcome"
    ooResultWritten = "results.written"
    ooResultDropped = "results.dropped"
    ooResultNotes = "results.notes"
    ooCopy = "results.copy"
    ooExportLog = "results.export"
    ooOpen = "results.open"

  ChosenSweep* = object
    ## The held reference for writing correlated data, or why it cannot be used.
    name*: string             ## The reference's name.
    path*: string             ## The stored sweep's path, when there is one.
    why*: string              ## The reason no reference can be used, or an empty string.
    pilot*: Option[PilotRule] ## The trace rule for a record's own pilot.
    samples*: int             ## The stored sweep's sample count.
    intervalUs*: float64      ## Its sample interval, in microseconds.

const
  AsSourceFile* = "As the source file"
    ## The file-name combo's source-name choice.
  TextDefaultName* = "viewSEG default"
    ## The generated provenance header.
  BinaryAsSource* = "From the source, or the standard's defaults"
    ## The binary header combo's default choice.
  ExampleLabel* = "Example:"
    ## The inline pattern preview's label.
  ColFile* = "File"
    ## The results table and log column heading.
  ColOutcome* = "Outcome"
    ## The results table and log column heading.
  ColWritten* = "Written"
    ## The results table and log column heading.
  ColDropped* = "Dropped"
    ## The results table and log column heading.
  ColNotes* = "Notes"
    ## The results table and log column heading.
  RevisionMixedNote* = "A mix of standards: each file of the standard written keeps its " &
    "own revision, the others are written as Rev 2.1 (SEG-Y) or Rev 3.0 (SEG-D)."
    ## The note below the revision combo when standards are mixed.
  RevisionSegdTip = "Same as the source: a SEG-D file keeps its own revision, which " &
    "is the only choice for it; a SEG-Y or SEG-2 file is written as Rev 3.0. Rev 3.1 " &
    "is offered when no ticked file is SEG-D."
  CorrelatedPilotTip = "Correlate each trace with a trace of each record, " &
    "taken from the record being written. A record without that trace fails. " &
    "Samples are written as 32-bit float."
  CorrelatedNeedRef* = "Choose a reference sweep in the project to write correlated data."
    ## Why Correlated is unavailable when the project has no chosen sweep.
  CorrelatedNeedArchive = "The reference archive is still being read."
  TickNone = "Tick at least one file."
  NeedDest = "Choose a destination folder."
  TextNeedProject = "Open or make a writable project to keep text header templates."
  BinaryNeedProject = "Open or make a writable project to keep binary header sets."

  BinShownTip* = "The value in the binary header of the file the Seismic window shows."
    ## Help for the shown binary header value.
  PatternHeading* = "File name pattern" ## Heading of the inline pattern editor.
  UserChoice = "This is the user's choice in the Output window."
  SegyOnly = "This control is shown for SEG-Y output."
  WindowChange = "command \"" & $ckWindows & "\": window \"output\", windowPatch.output."
  PatternChange = "command \"" & $ckNamePattern & "\": patternAction \"choose\", " &
    "namePattern.name (empty for the source file name)."
  TextChange = "command \"" & $ckOutputText & "\": textAction \"choose\", " &
    "textTemplate.name (empty for the viewSEG default)."
  BinaryChange = "command \"" & $ckOutputBinary & "\": binaryAction \"choose\", " &
    "binarySet.name (empty for the source or the standard's defaults)."

  Words: array[OutputOption, OptionDoc] = [
    ooSource: OptionDoc(label: "Source",
      explain: "The listed folder or the file shown when the Output window opened."),
    ooChangeSource: OptionDoc(label: "Change source...",
      explain: "Choose a folder to use as the source."),
    ooAll: OptionDoc(label: "All",
      explain: "Tick every listed file, including files hidden by the filter."),
    ooNone: OptionDoc(label: "None",
      explain: "Untick every listed file, including files hidden by the filter."),
    ooShown: OptionDoc(label: "Only the shown file",
      explain: "Tick the file the Seismic window shows, and no other."),
    ooFilter: OptionDoc(label: "Filter by file name",
      explain: "Show only the files whose names hold this text. A folder stays when a " &
    "file under it matches. All and None still cover every listed file."),
    ooFolder: OptionDoc(label: "Folder name",
      explain: "Expand or collapse a folder. Its tick covers every file under it."),
    ooFile: OptionDoc(label: "File name",
      explain: "Tick a listed file to include it in the write."),
    ooDestination: OptionDoc(label: "Destination",
      explain: "The folder the window writes to."),
    ooChangeDestination: OptionDoc(label: "Change destination...",
      explain: "Choose another destination folder."),
    ooNames: OptionDoc(label: "File names",
      explain: "Choose the file name pattern or keep the source name."),
    ooNamesEdit: OptionDoc(label: "Edit...",
      explain: "Show or hide the file name pattern editor."),
    ooPatternName: OptionDoc(label: "Name of this pattern",
      explain: "Name the draft pattern."),
    ooPatternSeparator: OptionDoc(label: "Separator",
      explain: "Choose the character between the parts of the file name."),
    ooSeparatorDot: OptionDoc(label: "\"" & $nsDot & "\" dot",
      explain: "Put a dot between the parts of the file name."),
    ooSeparatorUnderscore: OptionDoc(label: "\"" & $nsUnderscore & "\" underscore",
      explain: "Put an underscore between the parts of the file name."),
    ooSeparatorHyphen: OptionDoc(label: "\"" & $nsHyphen & "\" hyphen",
      explain: "Put a hyphen between the parts of the file name."),
    ooPatternPart: OptionDoc(label: "Part name",
      explain: "Choose what this part puts in the file name."),
    ooPatternWidth: OptionDoc(label: "Least digits",
      explain: "Shorter numbers get leading zeros. Longer numbers are never cut."),
    ooPatternText: OptionDoc(label: "Text",
      explain: "Literal text in the file name."),
    ooPatternVendor: OptionDoc(label: "Vendor field",
      explain: "The name of a vendor field, as the display lines list it (a bare name, " &
    "or block.name when two fields share it). Its value over the file's traces is written; " &
    "a file where the traces differ, or lack it, is not written."),
    ooPatternUp: OptionDoc(label: "Up",
      explain: "Move this part before the previous one."),
    ooPatternDown: OptionDoc(label: "Down",
      explain: "Move this part after the next one."),
    ooPatternRemove: OptionDoc(label: "Remove",
      explain: "Remove this part from the draft."),
    ooPatternAdd: OptionDoc(label: "Add part",
      explain: "Add a part to the draft pattern."),
    ooPatternSave: OptionDoc(label: "Save",
      explain: "Save the draft pattern to the project."),
    ooPatternDelete: OptionDoc(label: "Delete",
      explain: "Delete the named pattern from the project."),
    ooFormat: OptionDoc(label: "Format",
      explain: "Choose the standard to write."),
    ooSegy: OptionDoc(label: $ofSegy,
      explain: "Write SEG-Y."),
    ooSegd: OptionDoc(label: $ofSegd,
      explain: "Write SEG-D."),
    ooRevision: OptionDoc(label: "Revision",
      explain: "Same as the source: a SEG-Y file keeps its own revision and headers; " &
    "a SEG-D or SEG-2 file is written as Rev 2.1. A revision named here rewrites the " &
    "headers as that revision; the notes list what it could not keep."),
    ooText: OptionDoc(label: "Text header",
      explain: "The SEG-Y text header of each file written: a template of the project, " &
    "filled in for that file. The default names the source, edits, reference and version."),
    ooTextEdit: OptionDoc(label: "Edit...",
      explain: "Make or change a text header template of the project."),
    ooBinary: OptionDoc(label: "Binary header",
      explain: "Values for fields of the SEG-Y binary file header of each file written: " &
    "a set of the project. None: a copy of a SEG-Y file keeps its own binary header and a " &
    "new file gets the standard's defaults."),
    ooBinaryEdit: OptionDoc(label: "Edit...",
      explain: "Make or change a binary header set of the project."),
    ooReversals: OptionDoc(label: "Polarity reversals",
      explain: "Apply polarity reversals while writing."),
    ooDropKilled: OptionDoc(label: "Drop killed traces",
      explain: "Leave out killed traces."),
    ooOwnFilters: OptionDoc(label: "Own filters",
      explain: "Apply the traces' own filters while writing."),
    ooProcessing: OptionDoc(label: "Processing",
      explain: "The Seismic window's filters. Display-only gain is not written."),
    ooShifts: OptionDoc(label: "Time shifts",
      explain: "Apply time shifts while writing."),
    ooSort: OptionDoc(label: "Sort",
      explain: "Write traces in the plot's sort. A SEG-D file is sorted within each record."),
    ooKeepOwn: OptionDoc(label: "Keep the file's own positions",
      explain: "Off: a survey join or a station move is written into the headers, " &
    "including when they are built from the trace keys. On: the file's own positions " &
    "are written from its header keys. The notes say what was stored."),
    ooCorrelated: OptionDoc(label: "Correlated",
      explain: "Correlate each trace with the project's reference while writing. " &
    "Samples are written as 32-bit float."),
    ooMirror: OptionDoc(label: "Keep the sub folders",
      explain: "On: a file in a sub folder is written in that sub folder. Off: every " &
    "file is written in the destination folder."),
    ooRun: OptionDoc(label: "Run",
      explain: "Write every ticked seismic file. A file already open is written as it " &
    "stands, including edits not yet saved."),
    ooStop: OptionDoc(label: "Stop",
      explain: "Stop the write started by the window."),
    ooResultFile: OptionDoc(label: ColFile,
      explain: "The source file. Hover a shortened name to see the whole path."),
    ooResultOutcome: OptionDoc(label: ColOutcome,
      explain: "What happened to the file. Hover to see a shortened or failed outcome in full."),
    ooResultWritten: OptionDoc(label: ColWritten,
      explain: "How many traces were written."),
    ooResultDropped: OptionDoc(label: ColDropped,
      explain: "How many traces were dropped."),
    ooResultNotes: OptionDoc(label: ColNotes,
      explain: "The file's notes. Hover the cell to read them in full."),
    ooCopy: OptionDoc(label: "Copy results",
      explain: "Copy the results table to the clipboard."),
    ooExportLog: OptionDoc(label: "Export log...",
      explain: "Save the run's log as a text file: when it ran, the options, the totals, " &
    "and every file's row with all its notes. Available once a run has ended."),
    ooOpen: OptionDoc(label: "Open destination",
      explain: "Open the destination folder.")]

  SeparatorOptions: array[NameSeparator, OutputOption] = [
    nsDot: ooSeparatorDot, nsUnderscore: ooSeparatorUnderscore, nsHyphen: ooSeparatorHyphen]

func outputLabel*(option: OutputOption): string {.inline.} =
  ## The words the control draws as its label, or the role of a dynamic label.
  Words[option].label

func separatorLabel*(sep: NameSeparator): string {.inline.} =
  ## The pattern editor's label for the separator character.
  SeparatorOptions[sep].outputLabel

func separatorTip*(sep: NameSeparator): string {.inline.} =
  ## The pattern editor's help for the separator character.
  Words[SeparatorOptions[sep]].explain

func outputTip*(option: OutputOption): string {.inline.} =
  ## The control's ordinary help. A disabled control may show its reason instead.
  Words[option].explain

func revisionTip*(format: OutputFormat): string =
  ## The revision combo's help for the chosen output format.
  if format == ofSegy: ooRevision.outputTip else: RevisionSegdTip

func outputFormat*(kind: OutputKind): OutputFormat =
  ## The writer format corresponding to the window book's saved choice.
  if kind == okSegy: ofSegy else: ofSegd

func textWhy*(st: AppState): string =
  ## The text header controls' reason when the project is missing.
  if not st.inProject: TextNeedProject else: ""

func binaryWhy*(st: AppState): string =
  ## The binary header controls' reason when the project is missing.
  if not st.inProject: BinaryNeedProject else: ""

func chosenTextOf*(st: AppState): Option[OutputText] =
  ## The chosen template the Output controls use, when the project holds one.
  if st.inProject: chosenText(st.outputTextsInEffect, st.outputTextInEffect)
  else: none(OutputText)

func chosenBinaryOf*(st: AppState): Option[OutputBinary] =
  ## The chosen set the Output controls use, when the project holds one.
  if st.inProject: chosenBinary(st.outputBinariesInEffect, st.outputBinaryInEffect)
  else: none(OutputBinary)

func outputPatternName*(st: AppState): string =
  ## The chosen pattern's name, or an empty string for source file names.
  if st.inProject: st.outputPatternInEffect else: ""

func sortWords*(keys: seq[SortKey]): string =
  ## The plot order as the Sort tooltip and output log show it.
  var parts: seq[string] = @[]
  for key in keys:
    let suffix = if key.descending: " descending" else: ""
    parts.add key.keyName & suffix
  result = parts.join(", ")

func outputSortKeys*(st: AppState): string =
  ## The first layer's sort keys in the Seismic panel, when it has a layer.
  let panel = st.findPanel(MainPanel)
  if panel >= 0 and st.panels[panel].layers.len > 0:
    result = sortWords(st.panels[panel].layers[0].order)

func sortTip*(keys: string): string =
  ## The Sort tooltip, including the plot's keys when there are any.
  result = ooSort.outputTip
  if keys.len > 0: result.add " Now: " & keys & "."

func runWhy*(ticked: int; dest: string): string =
  ## The Run tooltip's reasons when the window has no ticks or destination.
  let none = ticked <= 0
  let noDest = dest.len == 0
  if none and noDest: result = TickNone & " " & NeedDest
  elif none: result = TickNone
  elif noDest: result = NeedDest

func correlatedTip*(sweep: ChosenSweep): string =
  ## The Correlated tooltip's help for an archive sweep or a record's pilot.
  if sweep.pilot.isSome: CorrelatedPilotTip else: ooCorrelated.outputTip

func chosenSweep*(st: AppState): ChosenSweep =
  ## The project's chosen reference as a sweep the batch can load, or as the pilot
  ## rule each file's records are read with, or why it cannot be used. Reads no file.
  result = ChosenSweep(why: CorrelatedNeedRef)
  if st.chosenReference.len == 0: return
  if not st.referencesLoaded:
    result.why = CorrelatedNeedArchive
    return
  let at = st.references.findId(st.chosenReference)
  if at < 0:
    result.why = referenceGone(st.chosenReference)
    return
  let e = st.references.entries[at]
  if e.missing or e.blocked:
    result.why = referenceGone(e.name)
  elif e.isPilot:
    result = ChosenSweep(name: e.name, pilot: some(e.pilotRuleOf))
  elif e.file.len == 0 or st.referencesHome.len == 0:
    result.why = referenceGone(e.name)
  else:
    result = ChosenSweep(name: e.name, path: st.referencesHome / e.file,
      samples: e.samples, intervalUs: e.intervalUs)

func onOff(on: bool): string =
  if on: "on" else: "off"

func outputDocs*(st: AppState): seq[OptionDoc] =
  ## The Output controls in draw order, with choices held in AppState. The source and
  ## destination pickers, file ticks, draft pattern, processing tick and results are local.
  let book = st.windows.output
  let format = book.format.outputFormat
  let sweep = st.chosenSweep
  let patternWhy = if not st.inProject: NeedProjectPatterns else: ""
  for option in OutputOption:
    var row = Words[option]
    row.id = "output." & $option
    case option
    of ooFilter:
      row.value = book.filter
      row.change = WindowChange & "filter."
    of ooNames:
      let chosen = st.outputPatternName
      row.value = if chosen.len > 0: chosen else: AsSourceFile
      row.change = PatternChange
      row.whyNot = patternWhy
    of ooPatternSave:
      row.refused = UserChoice & " Save acts on the draft pattern."
      row.whyNot = patternWhy
    of ooFormat, ooSegy, ooSegd:
      row.value = case option
        of ooSegy: onOff(format == ofSegy)
        of ooSegd: onOff(format == ofSegd)
        else: $format
      row.change = WindowChange & "format (\"segy\" or \"segd\")."
    of ooRevision:
      let saved = if format == ofSegy: st.settings.output.segyRevision
                  else: st.settings.output.segdRevision
      row.value = saved.revisionLabel
      row.explain = revisionTip(format)
      row.refused = writeRefused(ckSettings) &
        " The field is output.segyRevision/segdRevision."
    of ooText, ooTextEdit:
      row.whyNot = st.textWhy
      if option == ooText:
        let chosen = st.chosenTextOf
        row.value = if chosen.isSome: chosen.get.name else: TextDefaultName
        row.change = TextChange
      else:
        row.refused = UserChoice
    of ooBinary, ooBinaryEdit:
      row.whyNot = st.binaryWhy
      if option == ooBinary:
        let chosen = st.chosenBinaryOf
        row.value = if chosen.isSome: chosen.get.name else: BinaryAsSource
        row.change = BinaryChange
      else:
        row.refused = UserChoice
    of ooReversals:
      row.value = onOff(book.reversals)
      row.change = WindowChange & "reversals."
    of ooDropKilled:
      row.value = onOff(book.dropKilled)
      row.change = WindowChange & "dropKilled."
    of ooOwnFilters:
      row.value = onOff(book.ownFilters)
      row.change = WindowChange & "ownFilters."
    of ooShifts:
      row.value = onOff(book.shifts)
      row.change = WindowChange & "shifts."
    of ooSort:
      row.value = onOff(book.sortOn)
      row.explain = sortTip(st.outputSortKeys)
      row.change = WindowChange & "sortOn."
    of ooKeepOwn:
      row.value = onOff(book.keepOwn)
      row.change = WindowChange & "keepOwn."
    of ooCorrelated:
      row.value = onOff(book.correlate)
      row.whyNot = sweep.why
      row.explain = correlatedTip(sweep)
      row.change = WindowChange & "correlate."
    of ooMirror:
      row.value = onOff(book.mirror)
      row.change = WindowChange & "mirror."
    of ooRun:
      row.refused = UserChoice & " Run uses the window's folders and ticks."
    of ooStop:
      row.refused = UserChoice & " The window tracks its own run; cancel a known job " &
        "with `cancel job` and its ID from `jobs`."
    else:
      row.refused = UserChoice
    if format == ofSegd and option in {ooText, ooTextEdit, ooBinary, ooBinaryEdit}:
      row.whyNot = SegyOnly
    row.available = row.whyNot.len == 0
    result.add row
