## What each control of the Headers window says about itself: one table that both the
## window's labels and tooltips and the agent's `headersOptions` read, so the two cannot
## differ. A row's value is what the application holds: the saved tab, ticks and table
## columns, and the file shown. What only the window itself keeps (the Find texts, the
## graphed column, the sets' page, the field filter) is the user's: such a row gives no
## value and says so.

import std/[strutils, sequtils]
import optiondocs, command, session, settings, state, tracetable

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
  HeadersOption* = enum ## Controls of the Headers window in draw order.
    hoTab = "tab"
    hoReopen = "summary.reopen"
    hoPair = "summary.pair"
    hoFind = "find"
    hoFindClear = "find.clear"
    hoSetsPrevious = "sets.previous"
    hoSetsNext = "sets.next"
    hoFollow = "follow-pointer"
    hoTraceTab = "trace-tab"
    hoAsDisplayed = "as-displayed"
    hoColumns = "columns"
    hoScope = "table-scope"
    hoScopeRecord = "table-scope.record"
    hoScopeFile = "table-scope.file"
    hoFields = "table-fields"
    hoFieldFilter = "table-fields.filter"
    hoFieldDefaults = "table-fields.defaults"
    hoGraph = "table.graph"
    hoFindField = "table.find.field"
    hoFindValue = "table.find.value"
    hoFindValueClear = "table.find.clear"

const
  OverviewOptions = [hoTab, hoTraceTab, hoFollow, hoAsDisplayed, hoColumns, hoFields, hoScope]
    ## The rows the overview's `headers.options` gives, in the order it always gave them
  UserChoice = "This is the user's choice in the window; it is not kept and no command " &
    "sets it."
  HeadersChange = "command \"" & $ckHeadersOptions & "\": headersOptions (tab, traceTab," &
    " followPointer, asDisplayed, columns, tableFields, tableScope; omitted fields stay)." &
    " Requires keep."
  DefaultsChange = "command \"" & $ckHeadersOptions & "\": headersOptions.tableFields set to " &
    "the default fields (the value). Requires keep."
  ReopenChange = "command \"" & $ckReopen & "\": reopenPath (the file in the value) and " &
    "openChoice. Requires change."
  PairChange = "command \"" & $ckReopen & "\": reopenPath (the partner named in the " &
    "value). Requires change."
  NoGatherReopenWhy = "This view is a gather made in memory from other files: it has no " &
    "file of its own to reopen."
  NoSignatureWhy = "The file shown is not a .dat or .vib signature file."

func headersLabel*(o: HeadersOption): string =
  ## The control's label as the window draws it.
  case o
  of hoTab: "Tab"
  of hoReopen: "Reopen with options..."
  of hoPair: "Open the .vib / .dat of this sweep"
  of hoFind: "Find a field or a value"
  of hoFindClear: "x"
  of hoSetsPrevious: "Previous"
  of hoSetsNext: "Next"
  of hoFollow: "Follow the pointer"
  of hoTraceTab: "Trace tab"
  of hoAsDisplayed: "As displayed"
  of hoColumns: "Columns of the header tables"
  of hoScope: "Trace table rows"
  of hoScopeRecord: "The record shown"
  of hoScopeFile: "The whole file"
  of hoFields: "Columns..."
  of hoFieldFilter: "Filter fields"
  of hoFieldDefaults: "Defaults"
  of hoGraph: "Graph"
  of hoFindField: "Find field"
  of hoFindValue: "Find value"
  of hoFindValueClear: "Clear"

func findValueText*(): string =
  ## The hint of the trace table's Find value box, before a value is typed.
  "a value, or " & FindRangeExample

func headersTip*(o: HeadersOption): string =
  ## The control's tooltip as the window draws it, and what it does to the agent.
  case o
  of hoTab:
    "The tab the Headers window shows: " & $htSummary & ", " & $htFile & ", " & $htTrace &
      " or " & $htTable & "."
  of hoReopen: ReopenTip
  of hoPair:
    "Open the other file of this sweep, a .dat for a .vib and a .vib for a .dat." & PairTipTail
  of hoFind:
    "Show only the fields whose description, name or value holds this text"
  of hoFindClear: "Every field again"
  of hoSetsPrevious: "The channel sets before these"
  of hoSetsNext: "The channel sets after these"
  of hoFollow:
    "With no trace selected, show the trace under the pointer in the plot (or the traces " &
      "of the receiver under it on the map). Off: only the traces selected."
  of hoTraceTab: "Whether the Trace tab shows the header fields or the samples."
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

func pairLabel*(other: string): string =
  ## The sweep button's label for a signature file whose partner is the `other` kind
  ## (".vib" or ".dat").
  "Open the " & other & " of this sweep"

func shownOf(st: AppState): int =
  ## The session of the file the Seismic window shows; -1 for none.
  let panel = st.findPanel(MainPanel)
  if panel >= 0: st.shownFile(panel) else: -1

func valueOf(o: HeadersOption; st: AppState; shown: int): string =
  let view = st.settings.headers
  template onOff(b: bool): string = (if b: "on" else: "off")
  case o
  of hoTab: $view.tab
  of hoReopen: (if shown >= 0: st.sessions[shown].path else: "")
  of hoPair: (if shown >= 0 and st.sessions[shown].isSignature:
    st.pairText(st.sessions[shown].path) else: "")
  of hoFollow: onOff(view.followPointer)
  of hoTraceTab: $view.traceTab
  of hoAsDisplayed: onOff(view.asDisplayed)
  of hoColumns: toSeq(view.columns).mapIt($it).join(", ")
  of hoScope: $view.tableScope
  of hoScopeRecord: onOff(view.tableScope == tsRecord)
  of hoScopeFile: onOff(view.tableScope == tsFile)
  of hoFields: view.tableFields.join(", ")
  of hoFieldDefaults: @DefaultTableFields.join(", ")
  else: ""

func whyNot(o: HeadersOption; st: AppState; shown: int): string =
  ## "" when the control can be used now.
  case o
  of hoTab, hoFollow, hoTraceTab, hoAsDisplayed, hoColumns, hoScope: ""
  of hoReopen:
    if shown < 0: NoFileShown
    elif st.sessions[shown].gathered: NoGatherReopenWhy
    else: ""
  of hoPair:
    if shown < 0: NoFileShown
    elif not st.sessions[shown].isSignature: NoSignatureWhy
    else: ""
  else: (if shown < 0: NoFileShown else: "")

func headersDoc(o: HeadersOption; st: AppState): OptionDoc =
  let shown = st.shownOf
  let why = o.whyNot(st, shown)
  var explain = o.headersTip
  if o == hoPair and shown >= 0 and st.sessions[shown].isSignature:
    explain = st.pairText(st.sessions[shown].path) & PairTipTail
  result = OptionDoc(id: "headers." & $o, label: o.headersLabel, explain: explain,
    value: o.valueOf(st, shown), available: why.len == 0, whyNot: why)
  case o
  of hoTab, hoFollow, hoTraceTab, hoAsDisplayed, hoColumns, hoScope, hoScopeRecord,
      hoScopeFile, hoFields:
    result.change = HeadersChange
  of hoFieldDefaults: result.change = DefaultsChange
  of hoReopen: result.change = ReopenChange
  of hoPair: result.change = PairChange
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
