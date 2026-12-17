## Edits and restores the live and kept copies of the project's trace rules.
## Each changed pair yields one step for the shared list history, with a short
## description of what changed and who did it.

import std/[options, sets, strutils]
from parseSEG/model/traceindex import StationKey, stationKey
import ../[command, edits, stationindex, tracerules]

type
  RuleSnapshot = object
    live, kept: TraceRules
    on: bool

  RuleStep* = object ## An edit's before and after rules, including its session overlay.
    before, after: RuleSnapshot
    agentEntry: bool
    said: string

  RuleEdit* = object ## The outcome of a rule edit.
    step: Option[RuleStep]
    problem, words: string

func problem*(edit: RuleEdit): lent string {.inline.} =
  ## Why neither copy could be edited, or empty on success.
  edit.problem

func words*(edit: RuleEdit): lent string {.inline.} =
  ## The edit's description for Messages.
  edit.words

proc takeStep*(edit: var RuleEdit): Option[RuleStep] {.inline.} =
  ## Transfers the history step of a changed pair to its caller.
  move edit.step

func agentEntry*(step: RuleStep): bool {.inline.} =
  ## Whether the edit named an entry held only for the session.
  step.agentEntry

func said*(step: RuleStep): lent string {.inline.} =
  ## The short description kept with the step: what changed, and who, for the history buttons.
  step.said

func stored*(step: RuleStep): bool =
  ## Whether this step changed the kept rules.
  step.before.kept != step.after.kept

proc applyRuleEdit(overlay, kept: var TraceRules; on: var bool;
    liveNext, keptNext: sink TraceRules; words: string; agentEntry = false): Option[RuleStep] =
  let liveBefore = if on: overlay else: kept
  if liveNext == liveBefore and keptNext == kept:
    return none(RuleStep)
  let onNext = liveNext != keptNext
  result = some(RuleStep(
    before: RuleSnapshot(live: liveBefore, kept: kept, on: on),
    after: RuleSnapshot(live: liveNext, kept: keptNext, on: onNext),
    agentEntry: agentEntry, said: words))
  (overlay, kept, on) = (liveNext, keptNext, onNext)

func byAgent(origin: CommandOrigin): string =
  if origin == coAgent: "agent: " else: ""

func countSaid(n: int): string =
  $n & (if n == 1: " rule" else: " rules")

func replaceSaid(origin: CommandOrigin; n: int): string =
  byAgent(origin) & "replace with " & countSaid(n)

func shortKind(kind: RuleKind): string =
  case kind
  of rkKilled: "kill"
  of rkReversed: "reverse"
  of rkExcluded: "exclude"
  of rkFilter: "filter"

func oneSaid(origin: CommandOrigin; verb, station: string): string =
  byAgent(origin) & verb & " " & station

func groupSaid(action: RuleAction; n: int): string =
  let rules = countSaid(n)
  case action
  of raRemove: "remove " & rules
  of raSetOn: "set " & rules & " on"
  of raSetOff: "set " & rules & " off"

proc replaceTraceRules*(overlay, kept: var TraceRules; on: var bool;
    rules: TraceRules; storing: bool; origin: CommandOrigin): Option[RuleStep] =
  ## Replaces the live list and, with keep authority, supplies the same explicit replacement
  ## for the kept list. Returns a step only if either copy changes. The step says
  ## "replace with N rules", or "agent: replace with N rules" when an agent asked.
  applyRuleEdit(overlay, kept, on, rules, (if storing: rules else: kept),
    replaceSaid(origin, rules.len))

func finite(x: float64): bool {.inline.} =
  x == x and abs(x) < Inf

func ruleProblem(cmd: Command): string =
  if not (finite(cmd.ruleLine) and finite(cmd.rulePoint)) or cmd.ruleIndex notin 0..32767:
    result = "a receiver station is a line, a point and an index from 0"
  elif abs(cmd.ruleLine) >= MaxStationNumber or abs(cmd.rulePoint) >= MaxStationNumber:
    result = "a line or point is below " & $int64(MaxStationNumber) &
      " (a survey file's number has eight digits and two decimals)"
  elif cmd.ruleComponent notin 0..255:
    result = "a component is a number from 0 to 255"
  elif not cmd.ruleAlways:
    if not finite(cmd.ruleFrom):
      result = "the time a rule holds from is not a number"
    elif not keptTime(cmd.ruleFrom):
      result = KeptTimeWords

func contains(rules: TraceRules; key: RuleKey): bool =
  for rule in rules:
    if rule.ruleKey == key: return true
  result = false

const RuleCapWords = "at most " & $MaxTraceRules & " trace rules are kept, " &
  $MaxFilterRules & " of them with a filter"

proc editTraceRule*(overlay, kept: var TraceRules; on: var bool;
    cmd: Command; storing: bool; utc: proc(t: float64): string {.nimcall.};
    stationWords: proc(k: StationKey): string {.nimcall.}): RuleEdit =
  ## Applies a put or forget to the live list and, with keep authority, edits the
  ## corresponding kept entry independently. A live-only entry stays live-only.
  ## Both candidates must be valid before either list is changed. The step says
  ## "kill 12/1007", "remove kill 12/1007" or "end kill 12/1007", with "agent: "
  ## in front when an agent asked.
  result.problem = ruleProblem(cmd)
  if result.problem.len > 0: return

  let station = stationKey(cmd.ruleLine, cmd.rulePoint, int16(cmd.ruleIndex))
  let rule = TraceRule(station: station, component: cmd.ruleComponent, kind: cmd.ruleKind,
    filter: OwnFilter(spec: cmd.ruleProcessing, place: cmd.rulePlace), on: cmd.ruleOn,
    always: cmd.ruleAlways, fromTime: cmd.ruleFrom)
  let key = rule.ruleKey
  let who = "component " & $cmd.ruleComponent & " of receiver " & stationWords(station)
  let whenWords = if key.always: " in all records" else: " from " & utc(key.fromTime) & " on"

  var liveNext = if on: overlay else: kept
  var keptNext = kept
  var agentEntry = false
  if cmd.ruleForget:
    if not liveNext.forget(station, key.component, key.kind, key.fromTime, key.always):
      result.problem = "no " & $key.kind & " rule of " & who & whenWords & " is kept"
      return
    if storing:
      agentEntry = not keptNext.forget(station, key.component, key.kind, key.fromTime, key.always)
    result.words = "The " & $key.kind & " rule of " & who & whenWords & " is removed"
  else:
    agentEntry = storing and on and key in liveNext and key notin keptNext
    if not liveNext.put(rule) or (storing and not agentEntry and not keptNext.put(rule)):
      result.problem = RuleCapWords
      return
    let effect = case key.kind
      of rkReversed: "polarity reversed"
      of rkKilled: "killed"
      of rkExcluded: "excluded from the plot's filters"
      of rkFilter: "filtered by its own filter"
    result.words = who.capitalizeAscii & (if rule.on: " is " else: " is no longer ") &
      effect & whenWords
  let verb =
    if cmd.ruleForget: "remove " & shortKind(key.kind)
    elif rule.on: shortKind(key.kind)
    else: "end " & shortKind(key.kind)
  result.step = applyRuleEdit(overlay, kept, on, liveNext, keptNext,
    oneSaid(cmd.origin, verb, stationWords(station)), agentEntry)

proc restoreTraceRules*(overlay, kept: var TraceRules; on: var bool;
    step: RuleStep; back: bool): bool =
  ## Restores the exact pair recorded by a rule step. Returns whether the kept list changed.
  let saved = if back: step.before else: step.after
  result = kept != saved.kept
  (overlay, kept, on) = (saved.live, saved.kept, saved.on)

func changes(rule: TraceRule; action: RuleAction): bool {.inline.} =
  action == raRemove or rule.on != (action == raSetOn)

proc editRuleGroup*(overlay, kept: var TraceRules; on: var bool;
    keys: openArray[RuleKey]; action: RuleAction; writable: bool): RuleEdit =
  ## Applies one window edit to all selected live entries and their kept counterparts.
  ## The step counts the distinct changed rules, including kept-only changes, and says
  ## "remove N rules", "set N rules on" or "set N rules off".
  ## A missing live key refuses the entire group. A live-only entry remains session-only.
  ## `writable` is false when the records store cannot keep the change: a kept entry that
  ## changes is then counted for this session, not as kept.
  let live = if on: overlay else: kept
  var liveNext = live
  if liveNext.changeGroup(keys, action) == grRefused:
    return RuleEdit(problem: "the selected trace rules are empty, invalid or no longer present")

  var selected = initHashSet[RuleKey](keys.len)
  for key in keys:
    selected.incl ruleKey(key.station, key.component, key.kind, key.fromTime, key.always)

  var keptKeys: seq[RuleKey]
  var keptChanged: HashSet[RuleKey]
  for rule in kept:
    let key = rule.ruleKey
    if key in selected:
      keptKeys.add key
      if rule.changes(action):
        keptChanged.incl key

  var keptNext = kept
  if keptKeys.len > 0:
    discard keptNext.changeGroup(keptKeys, action)
  var changed = keptChanged.len
  for rule in live:
    let key = rule.ruleKey
    if key in selected and key notin keptChanged and rule.changes(action):
      inc changed

  result.step = applyRuleEdit(overlay, kept, on, liveNext, keptNext,
    groupSaid(action, changed))
  result.words = case action
    of raRemove: "Removed trace rules"
    of raSetOn: "Set trace rules on"
    of raSetOff: "Set trace rules off"
  let sessionOnly = if writable: changed - keptChanged.len else: changed
  let keptWords = if writable: $keptChanged.len & " to keep, " else: ""
  result.words.add " (" & keptWords & $sessionOnly & " for this session)"
