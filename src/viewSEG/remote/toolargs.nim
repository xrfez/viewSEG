## What the tools share (`remote/tools`, `remote/stateparts`): reading a call's arguments, the
## screenshot targets, what only the frontend can do, the pieces of `state` a
## command needs too and the answer that refuses a call.

import std/[json, strutils]
import ../core/[agentask, agentlevel, explain, firstbreaks, geometry, optiondocs, pickstrip, state]
import protocol

const
  ShotTargets* = ["window", "plot", "seismic", "aux", "aux plot", "map", "files", "records",
    "headers", "messages",
    "jobs", "toolbar", "statusbar", "spectrum", "fft", "compare"]
    ## what `screenshot` takes a picture of: the whole window, the Seismic
    ## window's picture of the traces alone ("aux plot": the Aux window's), or one window
    ## ("aux" the Aux window, "spectrum" the
    ## live spectrum panel, "fft" the FFT window opened last; "fft 2" names
    ## FFT window 2, "new plot 3" the analysis window 3)
  DefaultListed* = 200 ## the longest list `state` returns, unless asked
  MaxListed* = 100_000 ## the most `limit` may ask of a list
  DefaultMessages* = 20 ## the messages `state` returns, unless asked
  MaxMessages* = 1000 ## the most `messages` may ask

type
  Shot* = object
    ## A picture the frontend took, as it took it.
    pixels*: seq[Rgba] ## rows from the top; empty when there is none
    width*, height*: int
    error*: string     ## why there is none, in plain words

  PlotAxes* = object
    ## The axes of one plot of an analysis window as the frontend drew them last
    ## frame (NaN limits: not drawn, or not numbers) and whether the user moved
    ## each off its fit.
    xLo*, xHi*, yLo*, yHi*: float64
    xZoomed*, yZoomed*: bool

  Frontend* = object
    ## What only the frontend can do. A nil hook: that part is not available
    ## (a test without a window).
    shoot*: proc (target: string): Shot {.closure.}
      ## the pixels of `target` (one of `ShotTargets`) as the last frame drew
      ## them
    drawnView*: proc (panel: PanelId; view: var Viewport): bool {.closure.}
      ## the view `panel`'s picture was last drawn for; false when the
      ## frontend draws no picture of that panel
    plotDrawn*: proc (mark: string): bool {.closure.}
      ## Whether a plot's drawing area was marked in the last frame.
    generateExplain*: proc (): GenerateExplain {.closure.}
      ## The explanations of Generate's previews, as drawn in the last frame.
    leapProblem*: proc (): string {.closure.}
      ## Why the open Leap seconds window refuses Apply, or empty when there is no refusal.
    memoryOptions*: proc (): seq[OptionDoc] {.closure.}
      ## The File memory controls with the choices shown in its window.
    reopenOptions*: proc (): seq[OptionDoc] {.closure.}
      ## The Reopen dialog's current rows, including edits while it is open.
    seismicOptions*: proc (): seq[OptionDoc] {.closure.}
      ## The Seismic window's option rows with its live input values.
    mapOptions*: proc (): seq[OptionDoc] {.closure.}
      ## The Map window's option rows with its live words.
    plotAxes*: proc (id: string): PlotAxes {.closure.}
      ## the axes of plot `id` ("new plot 2.plot 3": the window's mark, the plot's index)
    showView*: proc (panel: PanelId; view: Viewport): bool {.closure.}
      ## shows `view` in `panel`'s plot, as a pan or zoom of the user's would;
      ## false when the frontend has no plot for it
    shootStrip*: proc (panel: PanelId; ask: StripAsk; breaks: FirstBreaks;
        region: var PixelRect): Shot {.closure.}
      ## the pixels of the part of `panel`'s plot image (as `plot` takes it) that `ask`
      ## covers, with the first-break marks of `breaks` (the result the panel shows) painted
      ## on them, and where it lies in that image;
      ## an `error` when the plot is not drawn or the part is outside what it shows
    showMapView*: proc (view: MapView): bool {.closure.}
      ## shows `view` in the map, as a pan or zoom of the user's would; false
      ## when the frontend has no map
    arrangement*: proc (): string {.closure.}
      ## the windows' arrangement as the toolkit has it now; nil when this
      ## frontend has no window (a test). Empty leaves the copy already held.

const WriteApproval* = "need write and the user's approval in Messages. A run grant covers " &
  "the same kind of write into the same folder."
  ## what a write-class kind needs, as the schema and the `agent` part say it

func classSentence(level: AgentLevel; need: Need): string =
  ## One class of the `agent` part: how many kinds, and whether `level` allows them.
  let n = offeredCount(need)
  let kinds = $n & (if n == 1: " kind" else: " kinds")
  if need == nWrite:
    $classCount(need) & " kinds have the write class. They " & WriteApproval
  elif ord(need) <= ord(level): kinds & ": allowed."
  else: kinds & ": need " & needWord(need) & "; this run is at " & agentLevelWord(level) & "."

proc agentJson*(state: AppState): JsonNode =
  ## The `agent` part of `state`: the level this run is at, the saved level when it
  ## differs (the run was started with `--mcp-level`), a sentence for each class, and how
  ## many kinds are offered now, need a higher level (by the level) or are refused at every
  ## level. All counts come from `NeedOf` and the two refused sets. `asks` lists each
  ## write waiting for an answer.
  let level = state.agentLevel
  var classes = newJObject()
  var offered = 0
  var higher = newJObject()
  for need in nLook .. nWrite:
    classes[needWord(need)] = %classSentence(level, need)
    if need != nWrite:
      if ord(need) <= ord(level): offered += offeredCount(need)
      else: higher[needWord(need)] = %offeredCount(need)
  var asks = newJArray()
  for a in state.openAsks:
    asks.add %*{"id": a.id, "kind": a.kind, "folder": a.folder, "words": a.words}
  result = %*{"level": agentLevelWord(level), "classes": classes, "offeredNow": offered,
    "needHigherLevel": higher, "refusedAtEveryLevel": refusedCount(), "asks": asks}
  if state.settings.agent.level != level:
    result["savedLevel"] = %agentLevelWord(state.settings.agent.level)

# ------------------------------------------------------------ helpers --

func isShotTarget*(t: string): bool =
  ## Whether `screenshot` can take `t`: one of `ShotTargets`, or "fft N",
  ## FFT window N.
  if t in ShotTargets: return true
  for (prefix, longest) in [("fft ", 8), ("new plot ", 13)]:
    if t.len in prefix.len + 1 .. longest and t.startsWith(prefix) and
        t[prefix.len] in {'1' .. '9'}:
      for c in t.substr(prefix.len):
        if c notin Digits: return false
      return true
  false

proc args*(text: string; n: var JsonNode): string =
  ## Parses a call's arguments into `n`; "" when they are a JSON object.
  result = parseBounded(text, n)
  if result.len == 0 and n.kind != JObject: result = "the arguments are an object"

proc intArg*(n: JsonNode; key: string; default, lo, hi: int; problems: var seq[string]): int =
  ## The integer `n[key]` within `lo .. hi`, `default` when not given.
  result = default
  let v = n.getOrDefault(key)
  if v != nil:
    if v.kind != JInt: problems.add key & ": an integer"
    elif v.num < lo or v.num > hi: problems.add key & ": from " & $lo & " to " & $hi
    else: result = int(v.num)

proc refused*(problems: openArray[string]): string =
  textResult("refused: " & problems.join("; "), isError = true)

func clipped*(xs: openArray[int]; limit: int): JsonNode =
  ## The first `limit` of `xs` as a JSON array.
  result = newJArray()
  for i in 0 ..< min(xs.len, limit): result.add newJInt(xs[i])

proc mapFilterResults*(state: AppState; limit: int): JsonNode =
  ## The enabled Map filters and their findings on the record shown.
  result = newJObject()
  let hits = state.filterHits
  for f in state.settings.map.filters:
    result[$f] = %*{"state": $hits[f].state, "count": hits[f].count, "note": hits[f].note,
      "traces": clipped(hits[f].traces, limit)}
