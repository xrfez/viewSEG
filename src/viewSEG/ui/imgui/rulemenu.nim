## The plot menu's rows for a trace edit that may also be kept as a project rule: Reverse
## polarity, Kill, Exclude from plot filters and the trace's own filter. Each is one row that
## does the per-file edit on a click (as a plain item does) and opens a submenu with "All
## records", which keeps the edit as a rule for this receiver's component in every file of the
## project (ticked when it does; a click makes it, or ends it), "From this record on", which
## keeps it for every file recorded from this record on, and "Remove this rule" when a rule
## starts at this record. On a trace whose time is its own start (a continuous record) the
## words say "trace" for "record". A click sends `ckTraceRule`; the per-file edit is the caller's.

import std/options
import imguin/cimgui
from explainmenu import TipWidth
import parseSEG
import ../../core/[processing, state, tracerules]
from ../../core/recordtime import shotTime
import marks, menurows

proc tip(text: string) =
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint or
      ImGui_HoveredFlags_AllowWhenDisabled.cint) and igBeginItemTooltip():
    igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
    igTextUnformatted(text.cstring, nil)
    igPopTextWrapPos()
    igEndTooltip()

func ruleWhat(kind: RuleKind): string =
  case kind
  of rkReversed: "reverse the trace's polarity"
  of rkKilled: "kill the trace"
  of rkExcluded: "leave the trace out of the plot's filters"
  of rkFilter: "give the trace its present own filter"

func ruleRefusal*(keys: Option[TraceKeys]; busy: bool): string =
  ## Why no rule can be kept from the trace whose keys were copied when the menu opened;
  ## "" when one can.
  if busy: "The file is busy: try again in a moment."
  elif keys.isNone: "This trace's header values are not available yet."
  elif not keys.get.isSeismic: "Only a seismic trace can have a rule."
  elif keys.get.rcvLine != keys.get.rcvLine or keys.get.rcvPoint != keys.get.rcvPoint:
    "This trace has no receiver station, so no rule can be kept for it."
  else: ""

func startRefusal*(keys: Option[TraceKeys]): string =
  ## Why no rule can start at the trace whose keys were copied ("From this record on" or
  ## "From this trace on"); ""
  ## when one can. A rule for all records needs no time.
  if keys.isSome and keys.get.shotTime != keys.get.shotTime:
    "This trace has no time, so no rule can start from it; \"All records\" needs none."
  else: ""

func ownOnTrace*(st: AppState; under: int): Option[OwnFilter] =
  ## The own filter of the file's trace `under` (survey-wide), none when it has none.
  let i = if under >= 0: st.findTrace(under) else: -1
  if i >= 0:
    let own = st.ownAt(st.sessions[i].path, under - st.sessions[i].base)
    if own.has: result = some(own.filter)

func stationOf(keys: TraceKeys): StationKey =
  stationKey(keys.rcvLine, keys.rcvPoint, keys.rcvIndex)

func ruleCommand(keys: TraceKeys; kind: RuleKind; on: bool; at: float64;
    own: Option[OwnFilter]; always = false): Command =
  result = Command(kind: ckTraceRule, ruleLine: keys.rcvLine, rulePoint: keys.rcvPoint,
    ruleIndex: int(keys.rcvIndex), ruleComponent: int(keys.component), ruleKind: kind,
    ruleOn: on, ruleAlways: always, ruleFrom: if always: 0.0 else: at)
  if kind == rkFilter and own.isSome:
    result.ruleProcessing = own.get.spec
    result.rulePlace = own.get.place

proc drawChoices(st: AppState; keys: Option[TraceKeys]; busy: bool; kind: RuleKind;
    own: Option[OwnFilter]; held, everywhere, ownStart: bool; name: string; marks: var Marks;
    cmds: var seq[Command]) =
  let why = ruleRefusal(keys, busy)
  let ok = why.len == 0
  let station = if ok: stationOf(keys.get) else: StationKey()
  let rules = st.traceRules
  let base = if ok: rules.alwaysOf(station, int(keys.get.component), kind)
    else: none(TraceRule)
  let allHeld = base.isSome and base.get.on
  let starts = if ok:
      let e = rules.inForce(station, int(keys.get.component), kind, keys.get.shotTime)
      if e.isSome and not e.get.always and e.get.fromTime == keys.get.shotTime: e
      else: none(TraceRule)
    else: none(TraceRule)
  let ownGone = kind == rkFilter and own.isNone
  let comp = if ok: " for component " & $int(keys.get.component) & " of this receiver" else: ""
  # All records: the rule holds in every file of the project, whatever the time
  if igMenuItem_Bool("All records", nil, allHeld, ok and not (ownGone and not allHeld)):
    if allHeld:
      var gone = ruleCommand(keys.get, kind, true, 0.0, none(OwnFilter), always = true)
      gone.ruleForget = true
      cmds.add gone
    else:
      cmds.add ruleCommand(keys.get, kind, true, 0.0, own, always = true)
  marks.mark(name & ".rule.all")
  if allHeld: marks.mark(name & ".rule.all.tick")
  tip(if not ok: why
      elif ownGone and not allHeld: "This trace has no filter of its own to keep as a rule: " &
        "give it one first (Filter this trace...)."
      elif allHeld: "A project rule holds this edit for this receiver's component in every " &
        "file of the project. A click takes it away. Kept in the project."
      else: "Keep a project rule: " & ruleWhat(kind) & comp & ", in all records: it holds " &
        "for this receiver's component in every file of the project, kept in the project; " &
        "no seismic file is changed. A click on the ticked row takes it away.")
  let unit = if ownStart: "trace" else: "record"
  let item = "From this " & unit & " on"
  let dated = held and not everywhere
  let late = startRefusal(keys)
  let needOwn = kind == rkFilter and not held and own.isNone
  let what = if ok and late.len == 0: comp & ", in every file recorded from this " & unit &
      " on (" & utcWords(keys.get.shotTime) & ")"
    else: ""
  if igMenuItem_Bool(item.cstring, nil, dated,
      ok and late.len == 0 and not needOwn):
    cmds.add ruleCommand(keys.get, kind, not held, keys.get.shotTime, own)
  marks.mark(name & ".rule")
  marks.mark(name & ".rule.item:" & item)
  if dated: marks.mark(name & ".rule.tick")
  tip(if not ok: why
      elif late.len > 0: late
      elif needOwn: "This trace has no filter of its own to keep as a rule: give it one " &
        "first (Filter this trace...)."
      elif everywhere: "A project rule holds this edit in all records. A click ends it from " &
        "this " & unit & " on: the traces from here on go back to their own file edits. Kept in " &
        "the project."
      elif held: "A project rule holds this edit here. A click ends it from this " & unit &
        " on: the traces from here on go back to their own file edits. Kept in the project."
      else: "Keep a project rule: " & ruleWhat(kind) & what & ". Kept in the project; no " &
        "seismic file is changed. A click on the ticked row ends it here.")
  if starts.isSome:
    if igMenuItem_Bool("Remove this rule", nil, false, true):
      cmds.add Command(kind: ckTraceRule, ruleLine: keys.get.rcvLine,
        rulePoint: keys.get.rcvPoint, ruleIndex: int(keys.get.rcvIndex),
        ruleComponent: int(keys.get.component), ruleKind: kind, ruleFrom: starts.get.fromTime,
        ruleForget: true)
    marks.mark(name & ".rule.remove")
    tip("Take away the rule that starts at this " & unit & ". The traces from here on follow the " &
      "rule before it, or none.")

proc ruleRow*(st: AppState; under: int; keys: Option[TraceKeys]; busy: bool; kind: RuleKind;
    label, shortcut, name, tipText: string; ticked, enabled: bool; own: Option[OwnFilter];
    marks: var Marks; cmds: var seq[Command]): bool =
  ## The row `label` (named `name` in the marks) for edit `kind` of the trace under the
  ## pointer: true when its label area was clicked, and the caller then does the per-file
  ## edit. Ticked when `ticked` (the file's edit) or a rule holds the edit for this trace;
  ## its tooltip then says which rule. `own`: the trace's own filter (the filter kind).
  let ruled = if keys.isSome and busy.not:
      st.traceRules.markOf(keys.get)
    else: RuleMark()
  let held = kind in ruled.kinds
  let at = if under >= 0: st.findTrace(under) else: -1
  let ownStart = at >= 0 and st.sessions[at].hasOwnStart(under - st.sessions[at].base)
  let row = splitMenu(label, shortcut, ticked or held, enabled)
  marks.markRow(name, row)
  var words = tipText
  if held:
    var only = ruled
    only.kinds = {kind}
    for w in only.markWords(utcWords):
      words.add " This trace is " & w & ": a click here changes only the file's own edit, " &
        "which does not clear it; use the arrow's choices."
  row.splitTip(words)
  if row.open:
    drawChoices(st, keys, busy, kind, own, held, kind in ruled.everywhere, ownStart, name,
      marks, cmds)
  row.endSplitMenu()
  row.clicked
