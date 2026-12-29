## The trace panel's menus and what they open: the right-click menu on a trace
## (its edits, its own filter and time shift, the new plot, the compare slots, the
## reference store, its station), the menu on an edit mark, the display header's
## menu, the filter and time-shift popovers, the store, auxiliary-mark and
## station-move dialogs, and the keys that do what the trace menu does. The state
## between frames is `TraceMenusUi`; the panel opens a menu with `openOn` or
## `openMarkMenu` and draws every popup with `drawPopups`.

import std/[algorithm, math, options, os, strutils]
import imguin/cimgui
from parseSEG import TraceKeys, kind
import ../../core/[editmarks, receivergather, seismicdocs, state, tracerules]
import ../../view/[editwait, maplayers, theme]
from ../../core/app/pickstate import firstMark
from ../../core/records/pickstore import psUser
import tracestrip
import auxmarkmenu, stationmovemenu, explainmenu, fittext, icons, marks, paneloutput, rulemenu,
  plotfilters, plotgear, plotviews, references, shortcutkeys, style

const
  menuId = "##plotmenu"
  headerMenuId = "##headermenu"
  markMenuId = "##editmark"

type
  MarkChoice = object
    ## One line of the edits-mark menu, snapshotted when it opened.
    text: string
    item: MarkItem
    traces: seq[int] ## survey-wide ids

  TraceMenusUi* = object
    ## What the trace panel's menus and the popups they open keep between frames: what
    ## each menu acts on (said when it opened), the filter and time-shift popovers' drafts,
    ## and the store, auxiliary-mark and station-move dialogs.
    menuTarget: string ## what the plot's menu acts on, said when it opened
    menuUnder: int = -1 ## the trace under the pointer when it opened (survey-wide); -1 for none
    menuStations: Command = Command(kind: ckSelectPoints)
      ## what its "Select its receiver on the map" sends, found when it opened
    menuPick: Pick ## what lay under the pointer when it opened, held while it is open
    menuMouse: ImVec2_c ## where the pointer was then
    ownOpen, shiftOpen: bool ## Whether the popovers were open after drawing.
    ownAsk: bool ## the menu asked for the filter popover: open it next frame
    ownTraces: seq[int] ## survey-wide ids the popover sets a filter on
    ownDraft: OwnFilter ## the filter the popover is editing
    ownMixed: bool ## the selection holds different filters: the draft starts empty
    ownPos: ImVec2_c ## where the popover opens
    shiftAsk: bool ## the menu asked for the time-shift popover: open it next frame
    shiftTraces: seq[int] ## survey-wide ids the popover shifts
    shiftText: array[32, char] ## the milliseconds being typed
    shiftMixed: bool ## the selection holds different shifts: the field starts empty
    shiftPos: ImVec2_c ## where the popover opens
    markAsk: bool ## open the mark menu this frame
    markTitle: string
    markTraces: seq[int] ## traces at the clicked mark, in survey-wide ids
    markChoices: seq[MarkChoice]
    markMouse: ImVec2_c ## where it opened, for the filter popover
    store: StoreDialog ## Store as reference, opened from the plot's menu
    aux: AuxMarkUi ## the auxiliary trace's mark and shift, from the plot's menu
    station: StationMoveUi ## the station move's dialog, from the plot's menu
    menuKeys: Option[TraceKeys]
      ## a copy of the keys of the trace under the menu, taken when it opened (the index is
      ## written by jobs, and `keysHeld` copies it while none has the file)
    menuBusy: bool ## a job had the file to itself when the menu opened
    menuAux: int ## the auxiliary position of the trace under the menu; 0 for none

proc traceOptionInputs*(mu: TraceMenusUi; inputs: var SeismicInputs) =
  ## Include drafts in the named read while the trace edit popovers are open.
  if mu.ownOpen: inputs.ownFilter = some(mu.ownDraft)
  if mu.shiftOpen: inputs.timeShift = some(($cast[cstring](addr mu.shiftText[0])).strip)

func menuTarget*(mu: TraceMenusUi): lent string {.inline.} = mu.menuTarget
  ## What the plot's menu said it acts on when it last opened: "Trace 12",
  ## "3 selected traces", "No trace here".

func heldPick*(mu: TraceMenusUi): Pick {.inline.} = mu.menuPick
  ## What lay under the pointer when the plot's menu opened.

func heldMouse*(mu: TraceMenusUi): ImVec2_c {.inline.} = mu.menuMouse
  ## Where the pointer was when the plot's menu opened.

func markAsked*(mu: TraceMenusUi): bool {.inline.} = mu.markAsk
  ## The edit-mark menu is to open this frame (`openMarkMenu` found something to offer).

proc plotMenuOpen*(): bool {.inline.} =
  ## The plot's right-click menu is open.
  igIsPopupOpen_Str(menuId, 0)

proc openHeaderMenu*() {.inline.} =
  ## Opens the display header's menu.
  igOpenPopup_Str(headerMenuId, 0)


func targetOf(under: int; pick: Pick; sel: Selection): string =
  ## What the plot's menu acts on, in words: the selection when the trace
  ## under the pointer (`under`, survey-wide) is in it, else that trace.
  if under < 0: "No trace here"
  elif under in sel.selected:
    let n = sel.selectedCount
    if n == 1: "1 selected trace" else: $n & " selected traces"
  else: "Trace " & $(pick.trace + 1)


proc fillShift(buf: var array[32, char]; text: string) =
  ## Copies `text` into `buf`, the rest zero, so the popover's field shows it.
  zeroMem(addr buf[0], buf.len)
  if text.len > 0: copyMem(addr buf[0], text.cstring, min(text.len, buf.len - 1))


func startingShift(st: AppState; ids: openArray[int]): tuple[text: string; mixed: bool] =
  ## The shift the popover starts from: the one every trace of `ids` has,
  ## or empty when they differ (`mixed`). None is "0".
  var seen = false
  var ms = 0.0
  for id in ids:
    let cur = st.shownShift(id)
    if not seen:
      ms = cur
      seen = true
    elif cur != ms:
      return ("", true)
  (shiftField(ms), false)


proc askShift(mu: var TraceMenusUi; st: AppState; ids: openArray[int]; pos: ImVec2_c) =
  ## Opens the time-shift popover next frame on `ids`, from their current shift.
  let start = st.startingShift(ids)
  fillShift(mu.shiftText, start.text)
  mu.shiftMixed = start.mixed
  mu.shiftTraces = @ids
  mu.shiftPos = pos
  mu.shiftAsk = true


func startingFilter(st: AppState; ids: openArray[int]): tuple[filter: OwnFilter; mixed: bool] =
  ## The filter the popover starts from: the one every trace of `ids` has,
  ## or empty when they differ (`mixed`) or none has one.
  var seen = false
  for id in ids:
    let i = st.findTrace(id)
    let cur = if i < 0: OwnFilter()
              else:
                let (has, f) = st.ownAt(st.sessions[i].path, id - st.sessions[i].base)
                if has: f else: OwnFilter()
    if not seen:
      result.filter = cur
      seen = true
    elif cur != result.filter:
      return (OwnFilter(), true)


proc editsWait(st: AppState; k: int): string =
  ## Why the edits of the file panel `k` shows cannot be changed yet (`editsWaitTip`); "" when
  ## they can, or no file is shown.
  let i = st.shownFile(k)
  if i >= 0: st.editsWaitTip(st.sessions[i].path) else: ""


func editCommand(st: AppState; p: Panel; under: int; edit: TraceEdit): Command =
  ## Edit `edit` of what a trace operation acts on with the pointer over
  ## trace `under` (survey-wide; the selection when `under` is in it): given
  ## when `under` lacks it, taken away when `under` has it.
  Command(kind: ckEdit, panel: p.id, edit: edit, edited: st.selection.targets(under),
    on: edit notin st.traceFileEdits(under))


func fftCommand(st: AppState; p: Panel; under: int): Command =
  ## An FFT window of what a trace operation acts on with the pointer over
  ## trace `under`: the selection when `under` is in it, else `under`.
  Command(kind: ckSpectrum, spectrumOf: p.id, spectrumTraces: st.selection.targets(under),
    spectrumShow: st.settings.spectrum.window)


proc menuHeading(marks: var Marks; text, mark: string) =
  ## A group's heading in the right-click menu: its name in muted text on a
  ## separator line, not clickable.
  let a = igGetCursorScreenPos()
  igSeparatorText(text.cstring)
  let b = igGetCursorScreenPos()
  let right = igGetWindowPos().x + igGetWindowWidth()
  marks.markRect(mark, a, ImVec2_c(x: right - igGetStyle().WindowPadding.x, y: max(b.y, a.y + 1)))


func gatherRefusal(st: AppState; under: int; keys: Option[TraceKeys]): string =
  ## Why the receiver gather cannot be asked for from trace `under`; "" when it can.
  let i = if under >= 0: st.findTrace(under) else: -1
  if i < 0: "There is no trace here."
  elif st.sessions[i].gathered: "The window already shows a receiver gather."
  elif keys.isNone: "This trace's header values are not available yet."
  elif keys.get.rcvLine.isNaN or keys.get.rcvPoint.isNaN:
    "This trace has no receiver station (its line or point is not known)."
  else: ""


func receiverGatherCommand(st: AppState; under: int; keys: Option[TraceKeys]): Command =
  ## `ckReceiverGather` for the receiver station and component of trace `under`.
  result = Command(kind: ckReceiverGather)
  let i = if under >= 0: st.findTrace(under) else: -1
  if keys.isSome and i >= 0:
    let sensor = sensorOf(st.sessions[i].file.kind, keys.get)
    result.gatherLine = keys.get.rcvLine
    result.gatherPoint = keys.get.rcvPoint
    result.gatherComponent = sensor.component
    result.gatherKind = sensor.kind
    result.gatherFamily = sensor.family


func removeHandPicks*(st: AppState; k, under: int): Command =
  ## Removes the user's picks on the trace `under` the pointer or, when it is selected, on
  ## the selected traces of the record shown. Holds no trace when `under` is not in that record.
  template p: untyped = st.panels[k]
  result = Command(kind: ckHandPick, pickPanel: p.id)
  let i = st.shownFile(k)
  if i >= 0:
    let base = st.sessions[i].base
    let gather = p.layers[0].source.gather
    if gather in 0 ..< st.sessions[i].gathers.len:
      let traces = st.sessions[i].gathers[gather].traces
      if under - base in traces:
        if under in st.selection.selected:
          for trace in base + traces.a .. base + traces.b:
            if trace in st.selection.selected: result.handPicks.add HandPick(trace: trace)
        else: result.handPicks.add HandPick(trace: under)

proc anyHandPick(st: AppState; k: int; picks: openArray[HandPick]): bool =
  ## Whether a trace of `picks`, in the record panel `k` shows, has a hand pick in the marks
  ## read for the overlay (none with the overlay off).
  result = false
  let rows {.cursor.} = st.shownPickRows(k)
  for pick in picks:
    let trace = pick.trace - st.sessions[st.shownFile(k)].base
    let at = rows.firstMark(trace) # the user's mark is a trace's first
    if at < rows.len:
      if rows[at].trace == trace and rows[at].source == psUser: return true

proc drawTraceMenu(mu: var TraceMenusUi; st: AppState; k: int; marks: var Marks;
    res: var PanelOutput; strip: var TraceStripUi) =
  ## The plot's right-click menu: functions on the data only. Its first
  ## line says what the trace operations act on, then the two hand-pick rows (the tool, and
  ## "Remove my pick") where the plot has first breaks, then three or four short
  ## groups: that trace's edits; Analyse (New plot, with the FFT first,
  ## Compare, Store as reference); Find (its own filter, its station on the
  ## map); Whole record (every trace, clearing the edits); last, Undo and Redo.
  template p: untyped = st.panels[k]
  if not igBeginPopup(menuId, 0): return
  marks.markWindow("plot.menu")
  igTextDisabled("%s", mu.menuTarget.cstring)
  marks.mark("plot.menu.target")
  igSeparator()
  let under = mu.menuUnder
  let caps = p.caps
  if caps.breaks:
    let why = st.handPickWhy(k)
    if igMenuItem_Bool("Pick first breaks by hand", "B", strip.picking, why.len == 0):
      strip.togglePicking(p, res.commands)
    marks.mark("plot.menu.hand pick")
    if why.len > 0: tipAlways(why)
    let removal = st.removeHandPicks(k, under)
    let n = removal.handPicks.len
    let label = if n > 1: "Remove my picks (" & $n & " traces)" else: "Remove my pick"
    let removable = st.anyHandPick(k, removal.handPicks)
    if igMenuItem_Bool(label.cstring, nil, false, removable and why.len == 0):
      res.commands.add removal
    marks.mark("plot.menu.remove hand pick")
    if why.len > 0: tipAlways(why)
    elif not removable: tipAlways("No pick of yours is shown here.")
  # The file's own edits: what a click gives or takes away. A project rule's edit is not
  # undone from the row; its submenu does that.
  let has = st.traceFileEdits(under)
  let keys = mu.menuKeys
  let busy = mu.menuBusy
  let wait = st.editsWait(k) # the file's edits wait for its check: the edit rows are off
  let editable = wait.len == 0
  if st.ruleRow(under, keys, busy, rkReversed, "Reverse polarity", "R", "plot.menu.reverse",
      (if editable: "Reverse this trace's polarity (R). A tick means it is reversed; a click " &
        "puts it back." else: wait),
      teReversed in has, under >= 0 and editable, none(OwnFilter), marks, res.commands):
    res.commands.add editCommand(st, p, under, teReversed)
  let killWord = if teKilled in has: "Restore" else: "Kill"
  let killTip = if teKilled in has: "Restore this killed trace (K)"
                else: "Kill this trace: leave it out of the plot and the processing (K)"
  if st.ruleRow(under, keys, busy, rkKilled, killWord, "K", "plot.menu.kill",
      (if editable: killTip else: wait), false, under >= 0 and editable, none(OwnFilter), marks,
      res.commands):
    res.commands.add editCommand(st, p, under, teKilled)
  let targets = if under >= 0: st.selection.targets(under) else: @[]
  if caps.menuFilters:
    # Ticked while the trace under the pointer is excluded from the plot's filters.
    if st.ruleRow(under, keys, busy, rkExcluded, "Exclude from plot filters", "E",
        "plot.menu.exclude", (if editable: "Never filter this trace with the plot's filters " &
        "(E), the Aux traces too option included. A tick means it is excluded; a click puts " &
        "it back. A filter of its own (Filter this trace...) still runs." else: wait),
        teExcluded in has, under >= 0 and editable, none(OwnFilter), marks, res.commands):
      res.commands.add editCommand(st, p, under, teExcluded)
  let filterMany = targets.len > 1
  let filterItem = if filterMany: "Filter " & $targets.len & " selected traces..."
                   else: "Filter this trace..."
  if caps.menuFilters:
    if st.ruleRow(under, keys, busy, rkFilter, IconFilter & "  " & filterItem, "",
        "plot.menu.filter", (if editable: "Give this trace its own frequency filter, after " &
        "the plot's filters or instead of them" else: wait), false, under >= 0 and editable,
        st.ownOnTrace(under), marks, res.commands):
      mu.ownAsk = true
      mu.ownTraces = targets
      mu.ownPos = igGetIO_Nil().MousePos
      let start = st.startingFilter(targets)
      mu.ownDraft = start.filter
      mu.ownMixed = start.mixed
    marks.mark("plot.menu.filter.item " & filterItem)
  let seismic = if under >= 0: st.seismicIds(targets) else: @[]
  let onSeismic = under >= 0 and under in seismic
  if caps.menuFilters and onSeismic:
    let shiftMany = seismic.len > 1
    let shiftItem = if shiftMany: "Time shift of " & $seismic.len & " selected traces..."
                    else: "Time shift..."
    if igMenuItem_Bool((IconShift & "  " & shiftItem).cstring, nil, false, editable):
      mu.askShift(st, seismic, igGetIO_Nil().MousePos)
    marks.mark("plot.menu.shift")
    marks.mark("plot.menu.shift.item " & shiftItem)
    tipAlways(if editable: "Move these traces in time, in milliseconds, positive later. " &
      "Snapped to a whole sample." else: wait)
    var anyShift = false
    for id in seismic:
      if st.shownShift(id) != 0.0: anyShift = true
    if anyShift:
      let removeItem = if shiftMany: "Remove the time shifts of " & $seismic.len & " traces"
                       else: "Remove the time shift"
      if igMenuItem_Bool((IconShift & "  " & removeItem).cstring, nil, false, editable):
        res.commands.add Command(kind: ckTimeShift, panel: p.id, edited: seismic, on: false)
      marks.mark("plot.menu.removeshift")
      marks.mark("plot.menu.removeshift.item " & removeItem)
      tipAlways(if editable: seismicWords(soShiftClear).explain else: wait)
  var anyFilter = false
  for id in targets:
    let file = st.findTrace(id)
    if file >= 0 and st.ownAt(st.sessions[file].path, id - st.sessions[file].base).has:
      anyFilter = true
  if anyFilter and caps.menuFilters:
    let removeItem = if filterMany: "Remove the filters of " & $targets.len & " traces"
                     else: "Remove the trace's filter"
    if igMenuItem_Bool((IconFilter & "  " & removeItem).cstring, nil, false, editable):
      res.commands.add Command(kind: ckOwnFilter, panel: p.id, edited: targets, on: false)
    marks.mark("plot.menu.removefilter")
    marks.mark("plot.menu.removefilter.item " & removeItem)
    tipAlways(if editable: "Take this trace's own filter away (the plot's filters stay)"
      else: wait)
  menuHeading(marks, "Analyse", "plot.menu.heading.analyse")
  let newPlot = igBeginMenu((IconPulse & "  New plot").cstring, under >= 0)
  marks.mark("plot.menu.newplot")
  if tipDrawn("Open a plot of the selected traces", submenuOpen = newPlot):
    marks.mark("plot.menu.newplot tip")
  if newPlot:
    for e in PlotEntries:
      if igMenuItem_Bool((e.icon & "  " & e.name).cstring,
          (if e.fft: e.shortcut.cstring else: nil), false, true):
        res.commands.add(if e.fft: fftCommand(st, p, under)
          else: Command(kind: ckOpenPlot, plotOf: p.id, plotView: e.view,
            plotTraces: st.selection.targets(under)))
      tip(e.sentence)
      marks.mark(if e.fft: "plot.menu.newplot.fft" else: "plot.menu.newplot." & $e.view)
    igEndMenu()
  let compare = igBeginMenu((IconPulse & "  Compare").cstring, under >= 0)
  marks.mark("plot.menu.compare")
  if tipDrawn("Copy this trace into one of the two compare slots", submenuOpen = compare):
    marks.mark("plot.menu.compare tip")
  if compare:
    # The trace under the pointer, not the selection: a comparison is one trace a slot.
    if igMenuItem_Bool("Set as A", nil, false, under >= 0):
      res.commands.add Command(kind: ckSetCompare, compareSlot: cwA, compareTrace: under)
    marks.mark("plot.menu.compareA")
    tip("Copy this trace into compare slot A. The copy stays when the plot moves on.")
    if igMenuItem_Bool("Set as B", nil, false, under >= 0):
      res.commands.add Command(kind: ckSetCompare, compareSlot: cwB, compareTrace: under)
    marks.mark("plot.menu.compareB")
    tip("Copy this trace into compare slot B. Filling the second slot opens the compare window.")
    igEndMenu()
  if igMenuItem_Bool((IconReference & "  Store as reference...").cstring, nil, false, under >= 0):
    let i = st.findTrace(under)
    if i >= 0:
      let s = st.sessions[i]
      let local = under - s.base
      let span = indexedSpan(s.filePtr, local)
      let dt = if span.intervalUs > 0: span.intervalUs / 1000
               elif p.laidOut and not p.layout.noInterval: p.layout.dtMs else: 2.0
      let lastMs = if span.samples > 1: float64(span.samples - 1) * dt else: 0.0
      let sweep = span.sweepMs > 0
      let toMs = if sweep: sweepStoreToMs(span.sweepMs, dt) elif lastMs > 0: lastMs else: -1.0
      let g = s.gatherOf(local)
      let rec = if g >= 0 and g < s.records.len and abs(s.records[g].record) < 1e15:
                  $int(s.records[g].record) else: $(max(g, 0) + 1)
      let stem = s.name.splitFile.name
      mu.store.openStore(under, stem & " rec " & rec & " tr " & $(local + 1), 0, toMs,
        int(span.samples), dt, sweep)
  marks.mark("plot.menu.store")
  tip("Keep this trace as a reference: as recorded, reversed when the trace is reversed; " &
    "never the plot's filters, reverse-all or gain, and no filter")
  if mu.menuAux > 0:
    mu.aux.drawAuxGroup(st, under, mu.menuAux, mu.menuMouse, marks, res.commands)
  if caps.menuMap:
    menuHeading(marks, "Map", "plot.menu.heading.find")
    # Its station on the map: the receiver (in a receiver gather, the source).
    let role = $st.stationRole(k)
    let many = under >= 0 and under in st.selection.selected and st.selection.selectedCount > 1
    let station = if many: "Select their " & role & "s on the map"
                  else: "Select its " & role & " on the map"
    if igMenuItem_Bool(station.cstring, "M", false, mu.menuStations.points.len > 0):
      res.commands.add mu.menuStations
    marks.mark("plot.menu.station")
    tip("Select this trace's station on the map (M)")
    let gatherAsk = receiverGatherCommand(st, under, mu.menuKeys)
    let gatherLabel = "Show this receiver across the listed files"
    let gatherWhy = gatherRefusal(st, under, mu.menuKeys)
    if igMenuItem_Bool(gatherLabel.cstring, nil, false, gatherWhy.len == 0):
      res.commands.add gatherAsk
    marks.mark("plot.menu.gather")
    tipAlways(if gatherWhy.len == 0:
        "Collects this receiver's trace from every seismic file the Files window lists " &
          "into a temporary, read-only view."
      else: gatherWhy)
    if under >= 0: mu.station.drawStationMoveGroup(st, under, mu.menuKeys, mu.menuBusy, marks,
      res.commands)
  template e: untyped = st.editsOf(k) # not copied
  if caps.menuWholeRecord:
    menuHeading(marks, "Whole record", "plot.menu.heading.record")
    let canCorrelate = st.chosenReference.len > 0
    if igMenuItem_Bool((IconCorrelation & "  Correlate").cstring, "C", st.correlateOn,
        canCorrelate):
      res.commands.add Command(kind: ckCorrelate, panel: p.id,
        correlate: not st.correlateOn)
    marks.mark("plot.menu.correlate")
    let hint = st.auxHint(k)
    if canCorrelate: tip(CorrelateWords &
      (if hint.len > 0: "\n" & hint else: ""))
    else: tipAlways(NoReferenceChosen)
    # An operation on the samples (processSEG's polarityOp), not a colour.
    let reversed = p.layers[0].reversed
    if igMenuItem_Bool("Reverse polarity of all traces", nil, reversed, editable):
      res.commands.add Command(kind: ckReverseAll, panel: p.id, reverse: not reversed)
    marks.mark("plot.menu.reverse all")
    tipAlways(if editable: "Reverse the polarity of every trace in the plot" else: wait)
    if igMenuItem_Bool((IconClearAll & "  Clear all edits for this file").cstring, nil, false,
        not e.isEmpty and editable):
      res.commands.add Command(kind: ckClearEdits, panel: p.id)
    marks.mark("plot.menu.clear")
    tipAlways(if not editable: wait else:
      "Kills, polarity reversals, a trace's own filter and its time shift are remembered " &
      "beside the file, never written into it;\nclearing them shows the traces as the file " &
      "has them (Ctrl+Z brings them back).")
  igSeparator()
  # What it was, cut to a steady width; the whole text is in the tooltip.
  let wide = igGetFontSize() * 14
  let undo = if e.canUndo: shortenEnd("Undo " & e.undoText, wide) else: "Undo"
  if igMenuItem_Bool((IconUndo & "  " & undo).cstring, "Ctrl+Z", false,
      e.canUndo and editable):
    res.commands.add Command(kind: ckUndoEdit, panel: p.id)
  marks.mark("plot.menu.undo")
  tipAlways(if not editable: wait else: (if e.canUndo: "Undo " & e.undoText & "\n" else: "") &
    "Take back the last edit of this file (Ctrl+Z)")
  let redo = if e.canRedo: shortenEnd("Redo " & e.redoText, wide) else: "Redo"
  if igMenuItem_Bool((IconRedo & "  " & redo).cstring, "Ctrl+Shift+Z", false,
      e.canRedo and editable):
    res.commands.add Command(kind: ckRedoEdit, panel: p.id)
  marks.mark("plot.menu.redo")
  tipAlways(if not editable: wait else: (if e.canRedo: "Redo " & e.redoText & "\n" else: "") &
    "Make the last undone edit again (Ctrl+Shift+Z)")
  explainEntry("plot.explain", marks)
  igEndPopup()


func stationCommand(st: AppState; k, under: int): Command =
  ## `M` over trace `under` (survey-wide): its station selected on the map
  ## (with the station's traces), or those of the selection that holds it;
  ## the receiver, or in a receiver gather the source.
  Command(kind: ckSelectPoints, points: st.stationsOf(st.selection.targets(under),
    st.stationRole(k)), pointMode: smReplace, zoomMap: true)


proc editKeys*(st: AppState; k, under: int; res: var PanelOutput) =
  ## The trace operations' keys when a trace is under the pointer (`under >= 0`;
  ## focus is not needed: a menu click can leave it elsewhere):
  ## `R` reverses the polarity of the trace under the pointer (or of the
  ## selection that holds it) or puts it back, `K` kills or restores it,
  ## `E` excludes it from the plot's filters or puts it back,
  ## `M` selects its station on the map, `F` opens its FFT window. Undo and
  ## redo are the Edit menu's, from any window.
  if igGetIO_Nil().WantTextInput: return
  template p: untyped = st.panels[k]
  let over = under >= 0
  let editable = st.editsWait(k).len == 0 # the keys do nothing while the file's edits wait
  if over:
    if plotPressed("plot.reverse", over) and editable:
      res.commands.add editCommand(st, p, under, teReversed)
    if plotPressed("plot.kill", over) and editable:
      res.commands.add editCommand(st, p, under, teKilled)
    if p.caps.menuFilters and plotPressed("plot.exclude", over) and editable:
      res.commands.add editCommand(st, p, under, teExcluded)
    if p.caps.menuMap and plotPressed("plot.station", over):
      let c = stationCommand(st, k, under)
      if c.points.len > 0: res.commands.add c
    if plotPressed("plot.fft", over):
      res.commands.add fftCommand(st, p, under)


proc openMarkMenu*(mu: var TraceMenusUi; st: AppState; k, base: int; hit: MarkHit;
    mouse: ImVec2_c) =
  ## Snapshots the menu for `hit` (file indices) of the file panel `k`
  ## shows, whose first survey-wide id is `base`. Nothing opens when there
  ## are neither edits to remove nor rule marks to explain; a rule-only hit
  ## opens an explanation and the Edits action. The selection is met with the file's
  ## edit lists, not walked trace by trace.
  var rows: seq[TraceEditView]
  var selected: seq[int]
  let i = st.findTrace(base)
  if i < 0: return
  let path = st.sessions[i].path
  let span = 0 ..< st.sessions[i].len
  var wanted = hit.traces
  for edit in TraceEdit:
    for t in st.editsOf(k).listIn(edit, span):
      if base + t in st.selection.selected:
        selected.add t
        wanted.add t
  for f in st.editsOf(k).filtersIn(span):
    if base + f.trace in st.selection.selected:
      selected.add f.trace
      wanted.add f.trace
  for s in st.editsOf(k).shiftsIn(span):
    if base + s.trace in st.selection.selected:
      selected.add s.trace
      wanted.add s.trace
  wanted.sort()
  var n = 0
  for t in wanted:
    if n == 0 or wanted[n - 1] != t:
      wanted[n] = t
      inc n
  wanted.setLen n
  selected.sort()
  n = 0
  for t in selected:
    if n == 0 or selected[n - 1] != t:
      selected[n] = t
      inc n
  selected.setLen n
  for t in wanted:
    let (has, _) = st.ownAt(path, t)
    # the file's own edits only: a project rule's is ended from the trace's menu, so no
    # removal is offered for it here
    rows.add TraceEditView(trace: t, edits: st.traceFileEdits(base + t), hasFilter: has,
      hasShift: st.editsOf(k).hasShift(t))
  let entries = markEntries(hit, rows, selected)
  var ruleLines: seq[string]
  let ruled = st.cachedEffective(k)
  for t in hit.traces:
    let m = ruled.markAt(t)
    if m.isSome:
      for line in m.get.markWords(utcWords):
        if line notin ruleLines and ruleLines.len < 4: ruleLines.add line
  if entries.len == 0 and ruleLines.len == 0: return
  mu.markAsk = true
  mu.markMouse = mouse
  mu.markTitle = markTitle(hit)
  mu.markTraces.setLen 0
  for trace in hit.traces:
    mu.markTraces.add base + trace
  mu.markChoices.setLen 0
  for e in entries:
    var ids = newSeq[int](e.traces.len)
    for k, t in e.traces: ids[k] = base + t
    mu.markChoices.add MarkChoice(text: entryText(e, hit.shared), item: e.item, traces: ids)
  for line in ruleLines: # a note, not an action: no traces, so the row is greyed out
    mu.markChoices.add MarkChoice(text: line.capitalizeAscii,
      item: miRemoveAll, traces: @[])


proc drawMarkMenu(mu: var TraceMenusUi; st: AppState; k: int; marks: var Marks;
    res: var PanelOutput) =
  ## The menu a right click on an edit mark opened: that trace's edits, or
  ## the traces that shared its pixel.
  if not igBeginPopup(markMenuId, 0): return
  marks.markWindow("plot.editmenu")
  if mu.markTitle.len > 0:
    igTextDisabled("%s", mu.markTitle.cstring)
    marks.mark("plot.editmenu.title")
  template p: untyped = st.panels[k]
  let wait = st.editsWait(k)
  for choice in mu.markChoices:
    if igMenuItem_Bool(choice.text.cstring, nil, false, choice.traces.len > 0 and wait.len == 0):
      case choice.item
      of miRemoveKill, miRemoveKillSelected:
        res.commands.add Command(kind: ckEdit, panel: p.id, edit: teKilled,
          edited: choice.traces, on: false)
      of miRemoveReverse, miRemoveReverseSelected:
        res.commands.add Command(kind: ckEdit, panel: p.id, edit: teReversed,
          edited: choice.traces, on: false)
      of miRemoveExclude, miRemoveExcludeSelected:
        res.commands.add Command(kind: ckEdit, panel: p.id, edit: teExcluded,
          edited: choice.traces, on: false)
      of miRemoveFilter, miRemoveFilterSelected:
        res.commands.add Command(kind: ckOwnFilter, panel: p.id, edited: choice.traces,
          on: false)
      of miRemoveAll:
        res.commands.add Command(kind: ckEdit, panel: p.id, edit: teKilled,
          edited: choice.traces, on: false, alsoDrop: {teReversed, teExcluded},
          alsoFilter: true, alsoShift: true)
      of miEditFilter:
        let start = st.startingFilter(choice.traces)
        mu.ownDraft = start.filter
        mu.ownMixed = start.mixed
        mu.ownTraces = choice.traces
        mu.ownPos = mu.markMouse
        mu.ownAsk = true
      of miRemoveShift, miRemoveShiftSelected:
        res.commands.add Command(kind: ckTimeShift, panel: p.id, edited: choice.traces,
          on: false)
      of miEditShift:
        mu.askShift(st, choice.traces, mu.markMouse)
    marks.mark("plot.editmenu.item " & choice.text)
    if wait.len > 0: tipAlways(wait)
  igSeparator()
  let allEdits = if mu.markTraces.len == 1: "All edits of this trace"
                 else: "All edits of these traces"
  if igMenuItem_Bool(allEdits.cstring, nil, false, true):
    res.commands.add Command(kind: ckSelect, traces: mu.markTraces, mode: smReplace)
    var settings = st.settings
    (settings.headers.tab, settings.headers.traceTab) = (htTrace, ttEdits)
    res.commands.add Command(kind: ckSettings, settings: settings)
    res.showTraceEdits = true
  marks.mark("plot.editmenu.item " & allEdits)
  igEndPopup()


proc drawHeaderMenu(p: Panel; st: AppState; marks: var Marks; res: var PanelOutput) =
  ## The display header's own menu (a right click on its rows or their
  ## names): its fields, automatic or the ones ticked.
  if not igBeginPopup(headerMenuId, 0): return
  marks.markWindow("plot.header menu")
  igSeparatorText("Display header")
  drawHeaderChoice(p, st, marks, "plot.header menu.", res)
  igEndPopup()

proc openOn*(mu: var TraceMenusUi; st: AppState; k, under: int; pick: Pick;
    commands: var seq[Command]) =
  ## Snapshots what the plot's menu acts on when a right click on the plot of the panel `k`
  ## opens it: `under` is the trace under the pointer (survey-wide; -1 for none), `pick` what
  ## lay there. When `under >= 0`, asks the core where the trace's own filter belongs by
  ## adding a command.
  mu.menuTarget = targetOf(under, pick, st.selection)
  mu.menuUnder = under
  mu.menuAux = if under >= 0: st.auxPositionOf(under) else: 0
  mu.menuPick = pick
  mu.menuMouse = igGetIO_Nil().MousePos
  mu.menuStations = if under >= 0: stationCommand(st, k, under)
                    else: Command(kind: ckSelectPoints)
  (mu.menuKeys, mu.menuBusy) = if under >= 0: st.keysHeld(under)
                               else: (none(TraceKeys), false)
  if under >= 0: commands.add Command(kind: ckOwnPosition, ownTrace: under)

proc drawPopups*(mu: var TraceMenusUi; st: AppState; k: int; t: Theme; open: bool;
    marks: var Marks; res: var PanelOutput; strip: var TraceStripUi) =
  ## Draws the menus, popovers and dialogs of the panel `k` for this frame, after the plot.
  ## `open` opens the plot's menu (it was asked for by a right click this frame).
  if open: igOpenPopup_Str(menuId, 0)
  mu.drawTraceMenu(st, k, marks, res, strip)
  if mu.markAsk:
    mu.markAsk = false
    igOpenPopup_Str(markMenuId, 0)
  mu.drawMarkMenu(st, k, marks, res)
  if mu.ownAsk:
    mu.ownAsk = false
    igSetNextWindowPos(mu.ownPos, ImGui_Cond_Appearing.cint, ImVec2_c(x: 0, y: 0))
    openOwnFilter()
  if mu.shiftAsk:
    mu.shiftAsk = false
    igSetNextWindowPos(mu.shiftPos, ImGui_Cond_Appearing.cint, ImVec2_c(x: 0, y: 0))
    openTimeShift()
  if mu.shiftTraces.len > 0:
    var applied = 0.0
    case drawTimeShift(mu.shiftText, mu.shiftMixed, mu.shiftTraces.len,
        st.panels[k].layout.dtMs, marks, applied)
    of scNone: discard
    of scClear:
      res.commands.add Command(kind: ckTimeShift, panel: st.panels[k].id,
        edited: mu.shiftTraces, on: false)
      mu.shiftTraces.setLen 0
    of scApply:
      res.commands.add Command(kind: ckTimeShift, panel: st.panels[k].id,
        edited: mu.shiftTraces, on: true, ms: applied)
      mu.shiftTraces.setLen 0
  if mu.ownTraces.len > 0 and drawOwnFilter(mu.ownDraft, mu.ownMixed, mu.ownTraces.len,
      st.panels[k].layout.dtMs, mu.ownPos, marks):
    # Nothing set and "after" takes the filter away (no mark; no step when
    # there was none). "Instead" with nothing set is kept: the trace is shown
    # without the plot's filters.
    let remove = not mu.ownDraft.spec.hasFilters and mu.ownDraft.place == fpAfter
    if remove:
      res.commands.add Command(kind: ckOwnFilter, panel: st.panels[k].id, edited: mu.ownTraces,
        on: false)
    else:
      res.commands.add Command(kind: ckOwnFilter, panel: st.panels[k].id, edited: mu.ownTraces,
        on: true, processing: mu.ownDraft.spec, filterPlace: mu.ownDraft.place)
  mu.ownOpen = ownFilterOpen()
  mu.shiftOpen = timeShiftOpen()
  for c in mu.store.drawStore(st, t, marks): res.commands.add c
  mu.aux.drawAuxShift(st, marks, res.commands)
  mu.station.drawStationMoveDialog(st, marks, res.commands)
  drawHeaderMenu(st.panels[k], st, marks, res)
