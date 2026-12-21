## What each control of the Headers window says about itself: one table that both the
## window's labels and tooltips and the agent's `headersOptions` read, so the two cannot
## differ. A row's value is what the application holds: the saved tab, ticks and table
## columns, the file shown and the held trace-table request. Unsubmitted choices in the
## window belong to the user.

import std/[strutils, sequtils]
from parseSEG import channelSetCount, index
from app/agentoptions import headersOptionsOf
import command, optiondocs, session, settings, state, tracetable

const
  FindRangeExample* = "10..20"
    ## The range example, in the trace table's Find hint and in its tooltip
  NoFileShown* = "No file is shown."
    ## What the window draws in place of the tabs that need a file, and why such a row is
    ## not available
  PairTipTail* =
    "\nShown in the same window; the other file's own button leads back."
    ## What the Summary's sweep button's tooltip adds to the partner's line
  ReopenTip* = "Open the file the plot window shows again, with other options: its " &
    "standard when it is read as the wrong one, every trace header checked, " &
    "two's-complement mantissas, mapped or not. Its kills and polarity reversals stay"
    ## The Summary's Reopen with options... button and the File menu's item

type
  HeadersOption* = enum                       ## Controls of the Headers window in draw order.
    hoTab = "tab"                             ## The main tab shown.
    hoReopen = "summary.reopen"               ## Reopen the shown file with other options.
    hoPair = "summary.pair"                   ## Open the signature file's sweep partner.
    hoCopySummary = "summary.copy"            ## Copy every line of the Summary.
    hoFileBlock = "file.block"                ## Choose a block in File headers.
    hoStanza = "file.stanzas"                 ## Choose the stanza to show.
    hoUserData = "file.user-data"             ## Choose the attachment to show.
    hoCopyText = "copy.text"                  ## Copy the displayed text block.
    hoFind = "find"                           ## Filter fields by description, name or value.
    hoFindClear = "find.clear"                ## Empty the header-field filter.
    hoCopyValue = "copy.value"                ## Copy one summary, header or sample value.
    hoCopyColumn = "copy.column"              ## Copy the chosen header or sample column.
    hoCopyTable = "copy.table"                ## Copy the displayed header or sample table.
    hoSetsPrevious = "sets.previous"          ## Show the previous channel-set page.
    hoSetsNext = "sets.next"                  ## Show the next channel-set page.
    hoFollow = "follow-pointer"               ## Use the pointer trace when no trace is selected.
    hoTraceTab = "trace-tab"                  ## Choose Header, Data or Edits for the selected traces.
    hoEdits = "trace.edits"                   ## List the edits on the trace.
    hoVendor = "trace.vendor"                 ## Expand or fold the trace's decoded vendor blocks.
    hoAsDisplayed = "as-displayed"            ## Show samples with the plot's edits and processing.
    hoColumns = "columns"                     ## Choose description, name, byte and offset columns.
    hoScope = "table-scope"                   ## Choose the record or the whole file.
    hoScopeRecord = "table-scope.record"      ## Ask for the shown record's traces.
    hoScopeFile = "table-scope.file"          ## Ask for every trace of the file.
    hoFields = "table-fields"                 ## Choose the trace table's header fields.
    hoFieldFilter = "table-fields.filter"     ## Filter the field chooser.
    hoFieldDefaults = "table-fields.defaults" ## Restore the default trace-table fields.
    hoGraph = "table.graph"                   ## Choose the field to graph above the rows.
    hoFindField = "table.find.field"          ## Choose the trace table's search field.
    hoFindValue = "table.find.value"          ## Enter a value or range for the search.
    hoFindValueClear = "table.find.clear"     ## Empty the window's Find value.
    hoSort = "table.sort"                     ## Click a trace-table field header to sort.
    hoCopyRow = "table.copy.row"              ## Copy the chosen trace row.
    hoCopyRows = "table.copy.rows"            ## Copy the trace rows the reader returned.

const
  OverviewOptions = [hoTab, hoTraceTab, hoFollow, hoAsDisplayed, hoColumns, hoFields, hoScope]
    ## The rows the overview's `headers.options` gives, in the order it always gave them
  UserChoice = "This is the user's choice in the window; it is not kept and no command " &
    "sets it."
  HeadersChange = "command \"" & $ckHeadersOptions & "\": headersOptions (tab, traceTab," &
    " followPointer, asDisplayed, columns, tableFields, tableScope; omitted fields stay)." &
    " Requires keep."
  ColumnsChange = HeadersChange & " Read the whole columns array at headersOptions.columns."
  FieldsChange = HeadersChange & " Read the whole tableFields array at headersOptions.tableFields."
  DefaultsChange = "command \"" & $ckHeadersOptions & "\": set headersOptions.tableFields " &
    "to the array at headersOptions.defaultTableFields. Requires keep."
  ReopenChange = "command \"" & $ckReopen & "\": reopenPath (the file in the value) and " &
    "openChoice. Requires change."
  PairChange = "command \"" & $ckOpenPair & "\" on the main panel (" &
    $MainPanel & "). Omit path to use the signature file shown. Requires change."
  ReaderChange = "command \"" & $ckInspect & "\" with inspect including \"trace table\". " &
    "Read the whole table request at headers.table.asked. " &
    "Unsubmitted choices in the window belong to the user."
  CopyRefusal = "Only the user can copy to the clipboard from this window."
  NoSetsPaging = "The record shown has no channel sets to page through."
  FindLabel* = "Find" ## The trace table's label before the field and value boxes.
  NoSignatureWhy = "The file shown is not a .dat or .vib signature file."

func findValueText*(): string =
  ## The hint of the trace table's Find value box, before a value is typed.
  "a value, or " & FindRangeExample

func headersLabel*(o: HeadersOption): string =
  ## The control's label as the window draws it.
  case o
  of hoTab: "Tab"
  of hoReopen: "Reopen with options..."
  of hoPair: "Open the .vib / .dat of this sweep"
  of hoCopySummary: "Copy the summary"
  of hoFileBlock: $htFile
  of hoStanza: "Stanzas"
  of hoUserData: "User data"
  of hoCopyText: "Copy the text"
  of hoFind: "Find a field or a value"
  of hoFindClear: "x"
  of hoCopyValue: "Copy"
  of hoCopyColumn: "Copy the column of"
  of hoCopyTable: "Copy the table"
  of hoSetsPrevious: "Previous"
  of hoSetsNext: "Next"
  of hoFollow: "Follow the pointer"
  of hoTraceTab: "Trace tab"
  of hoEdits: $ttEdits
  of hoVendor: "Vendor"
  of hoAsDisplayed: "As displayed"
  of hoColumns: "Columns of the header tables"
  of hoScope: "Rows"
  of hoScopeRecord: "The record shown"
  of hoScopeFile: "The whole file"
  of hoFields: "Columns..."
  of hoFieldFilter: "Filter fields"
  of hoFieldDefaults: "Defaults"
  of hoGraph: "Graph"
  of hoFindField: FindLabel
  of hoFindValue: findValueText()
  of hoFindValueClear: "Clear"
  of hoSort: "Sort"
  of hoCopyRow: "Copy the row"
  of hoCopyRows: "Copy the rows read"

func headersTip*(o: HeadersOption): string =
  ## The control's tooltip as the window draws it, and what it does to the agent.
  case o
  of hoTab:
    "The tab the Headers window shows: " & $htSummary & ", " & $htFile & ", " & $htTrace &
      " or " & $htTable & "."
  of hoReopen: ReopenTip
  of hoPair:
    "Open the other file of this sweep, a .dat for a .vib and a .vib for a .dat." & PairTipTail
  of hoCopySummary: "Copy every line of the Summary."
  of hoFileBlock: "Choose a block tab to show its fields, text or bytes."
  of hoStanza: "Choose a stanza to show its text or bytes."
  of hoUserData: "Choose a User data attachment to show its description and bytes."
  of hoCopyText: "Copy the text of the displayed block."
  of hoFind:
    "Show only the fields whose description, name or value holds this text"
  of hoFindClear: "Every field again"
  of hoCopyValue: "Copy the value clicked in the Summary, a header table or the samples."
  of hoCopyColumn: "Copy the chosen column from a header or sample table."
  of hoCopyTable: "Copy the header or sample table."
  of hoSetsPrevious: "The channel sets before these"
  of hoSetsNext: "The channel sets after these"
  of hoFollow:
    "With no trace selected, show the trace under the pointer in the plot (or the traces " &
      "of the receiver under it on the map). Off: only the traces selected."
  of hoTraceTab:
    $ttHeader & " shows the trace header fields. " & $ttData & " shows the samples. " &
      $ttEdits & " lists the edits."
  of hoEdits:
    "See each edit on the trace, its source, when it applies and where to remove it."
  of hoVendor: "Expand or fold the trace's decoded vendor headers."
  of hoAsDisplayed:
    "The samples after the edits (kills, polarity reversals), the polarity of the plot " &
      "and its gain's processing, as the status bar's amplitude reads them; off, as the " &
      "file holds them."
  of hoColumns:
    "The columns the header tables show. " & $hcDescription & " is always one."
  of hoScope: "A row per trace of the record shown, or of the whole file."
  of hoScopeRecord: "Show one row per trace of the record shown"
  of hoScopeFile: "Show one row per trace of the whole file"
  of hoFields: "Choose the header fields shown as columns"
  of hoFieldFilter: "Show only the fields whose name or description holds this text"
  of hoFieldDefaults: "The columns a trace table shows at first"
  of hoGraph: "A column drawn along the rows above the table, in the order shown"
  of hoFindField: "The column Find looks in: one of the columns shown."
  of hoFindValue:
    "Keep the rows whose field holds this value, or a value in this range (" &
      FindRangeExample & "); empty: every row"
  of hoFindValueClear: "Empty the Find value: every row again."
  of hoSort: "Click to sort by it"
  of hoCopyRow: "Copy the selected trace row."
  of hoCopyRows: "Copy the trace rows currently held by the reader."

func pairLabel*(kind: SignatureKind): string =
  ## The sweep button's label for the partner of the shown signature kind.
  let other = if kind == sgDat: ".vib" else: ".dat"
  result = "Open the " & other & " of this sweep"

func shownOf(st: AppState): int =
  ## The session of the file the Seismic window shows; -1 for none.
  let panel = st.findPanel(MainPanel)
  if panel >= 0: st.shownFile(panel) else: -1

func valueOf(o: HeadersOption; st: AppState; shown: int): string =
  let view = st.settings.headers
  template table: untyped = st.inspection.table
  template onOff(b: bool): string = (if b: "on" else: "off")
  result = case o
  of hoTab: $view.tab
  of hoReopen: (if shown >= 0: st.sessions[shown].path else: "")
  of hoFollow: onOff(view.followPointer)
  of hoTraceTab: $view.traceTab
  of hoAsDisplayed: onOff(view.asDisplayed)
  of hoColumns: toSeq(view.headersOptionsOf.columns).mapIt($it).join(", ")
  of hoScope: $view.tableScope
  of hoScopeRecord: onOff(view.tableScope == tsRecord)
  of hoScopeFile: onOff(view.tableScope == tsFile)
  of hoFields: view.tableFields.join(", ")
  of hoFieldDefaults: @DefaultTableFields.join(", ")
  of hoGraph: table.graph
  of hoFindField: table.findField
  of hoFindValue: table.findValue
  of hoSort:
    if table.sortBy.len == 0: "file order"
    else: table.sortBy & (if table.descending: " (descending)" else: " (ascending)")
  else: ""

func hasSetsPaging(st: AppState; shown: int): bool =
  let ses = st.sessions[shown]
  let panel = st.findPanel(MainPanel)
  let gather = st.panels[panel].layers[0].source.gather
  var sets = 0
  if gather in 0..<ses.gathers.len:
    let record = ses.file.segdRecordOf(ses.gathers[gather].traces.a)
    if record >= 0:
      for scan in ses.file.index.segdRecords[record].scanTypes:
        sets += scan.channelSetCount
  result = sets > MaxSideBySide

func whyNot(o: HeadersOption; st: AppState; shown: int): string =
  ## "" when the control can be used now.
  case o
  of hoTab, hoFollow, hoTraceTab, hoEdits, hoAsDisplayed, hoColumns, hoScope: ""
  of hoReopen:
    if shown < 0: NoFileShown
    elif st.sessions[shown].gathered: GatherNoReopen
    else: ""
  of hoPair:
    if shown < 0: NoFileShown
    elif not st.sessions[shown].isSignature: NoSignatureWhy
    else: ""
  of hoSetsPrevious, hoSetsNext:
    if shown < 0: NoFileShown
    elif not st.hasSetsPaging(shown): NoSetsPaging
    else: ""
  else: (if shown < 0: NoFileShown else: "")

func headersDoc(o: HeadersOption; st: AppState): OptionDoc =
  let shown = st.shownOf
  let why = o.whyNot(st, shown)
  result = OptionDoc(id: "headers." & $o, label: o.headersLabel, explain: o.headersTip,
    value: o.valueOf(st, shown), available: why.len == 0, whyNot: why)
  case o
  of hoTab, hoFollow, hoTraceTab, hoAsDisplayed, hoScope, hoScopeRecord, hoScopeFile:
    result.change = HeadersChange
  of hoColumns: result.change = ColumnsChange
  of hoFields: result.change = FieldsChange
  of hoFieldDefaults: result.change = DefaultsChange
  of hoEdits:
    result.change = HeadersChange & " Set tab to Trace and traceTab to Edits. " &
      "Read the lines at headers.trace.edits."
  of hoReopen: result.change = ReopenChange
  of hoPair:
    result.change = PairChange
    if result.available:
      let ses = st.sessions[shown]
      result.label = pairLabel(ses.signature.kind)
      result.value = st.pairText(ses.path)
      result.explain = result.value & PairTipTail
  of hoGraph, hoFindField, hoFindValue, hoSort:
    if ipTable notin st.inspection.parts: result.value = ""
    let fields = case o
      of hoGraph: "table.graph"
      of hoFindField: "table.findField"
      of hoFindValue: "table.findValue"
      else: "table.sortBy and table.descending"
    result.change = "Set " & fields & " in the " & ReaderChange
  of hoCopySummary, hoCopyText, hoCopyValue, hoCopyColumn, hoCopyTable, hoCopyRow, hoCopyRows:
    result.refused = CopyRefusal
  of hoSetsPrevious:
    result.refused = UserChoice & " Previous is unavailable on the first page."
  of hoSetsNext:
    result.refused = UserChoice & " Next is unavailable on the last page."
  else: result.refused = UserChoice

func headersDocs*(st: AppState; overview = false): seq[OptionDoc] =
  ## The Headers window's controls in draw order, or the seven saved options of the
  ## overview.
  if overview:
    for o in OverviewOptions:
      result.add o.headersDoc(st)
  else:
    for o in HeadersOption:
      result.add o.headersDoc(st)
