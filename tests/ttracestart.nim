## Two scans of the sources for a field of `TraceKeys` that has one owner.
##
## A trace's start (`TraceKeys.t0Ms`) and a clock that times its first sample belong together,
## so `core/recordtime.moveStart` gives a trace another start and moves both. This test names
## every place under `src/viewSEG` that assigns a field `t0Ms`: a new one fails until it is
## placed, and one that is gone must be taken off the list.
##
## A trace rule and a station move "from this record on" go by a record's time zero
## (`core/recordtime.shotTime`), never by `TraceKeys.time`, which times the first sample in
## some files. In every source file that makes or compares such a time (`RuleWords`), each
## field `time` that is read must be listed with what it is; a new one fails.
##
## The scan of `t0Ms` reads code lines, not types, so a plot's own time axis is listed as such. It
## sees `x.t0Ms = v`, the operators that change a field in place, a field in a tuple of targets,
## and `addr x.t0Ms`. It does not see a field handed to a `var` parameter or a target on a line of
## its own above its `=`.
##
## Seen to fail: with `place` in receivergather.nim assigning the field again,
## "core/receivergather.nim assigns t.keys.t0Ms"; with only `=` looked for, `everyForm` said
## "not seen: k.t0Ms += 4"; with the stale entries not compared, "an entry without its line
## was accepted"; with `holdsFor` in tracerules.nim comparing the keys' time again,
## "core/tracerules.nim reads keys.time", and the same for each of its readers.

import std/[algorithm, assertions, os, strutils]

type
  Place = object
    file, target, why: string

const
  Field = "t0Ms"
  Root = currentSourcePath().parentDir.parentDir / "src" / "viewSEG"
  Places = [
    # keys of a trace
    Place(file: "core/recordtime.nim", target: "k.t0Ms", why: "moveStart, the owner"),
    Place(file: "core/references.nim", target: "k.t0Ms", why: "a new file's keys, no clock"),
    Place(file: "core/unknownstart.nim", target: "k.t0Ms", why: "an unknown start is zero"),
    Place(file: "core/firstbreakjobs.nim", target: "keys[i].t0Ms",
      why: "a job's own copy without a start; no clock is read from it"),
    # axes and slots, which hold no clock
    Place(file: "core/reader.nim", target: "layout.t0Ms", why: "the plot's axis"),
    Place(file: "core/reader.nim", target: "pr.t0Ms", why: "the plot's axis"),
    Place(file: "core/correlateview.nim", target: "p.t0Ms", why: "the listen time's axis"),
    Place(file: "core/comparejobs.nim", target: "news.t0Ms", why: "a compared trace's axis"),
    Place(file: "core/app/comparestate.nim", target: "slot.t0Ms", why: "a compared trace's axis"),
    Place(file: "core/inspector.nim", target: "d.t0Ms", why: "the detail's axis")]

  RuleWords = ["inForce", "moveInForce", "movedPosition", "stationMoveAt", "holdsFor",
    "ruleFrom", "moveFrom", "fromTime"]
    ## what a file names that makes or compares the time a rule or a move starts at
  Times = [
    Place(file: "core/app/stationsuggest.nim", target: "row.time", why: "holds a shotTime"),
    Place(file: "ui/imgui/stationmovemenu.nim", target: "ui.time", why: "holds a shotTime"),
    Place(file: "remote/agenttables.nim", target: "r.time", why: "a job count's shot time"),
    Place(file: "remote/agenttables.nim", target: "c.time", why: "a job count's shot time")]

func codeOf(line: string): string =
  ## `line` without its comment and the text of its string literals.
  result = ""
  var quoted = false
  var i = 0
  while i < line.len and (quoted or line[i] != '#'):
    if line[i] == '"': quoted = not quoted
    elif not quoted: result.add line[i]
    elif line[i] == '\\': inc i
    inc i

func assigns(code: string; at: int): bool =
  ## Whether an assignment's operator (`=`, `+=`, ...) comes next in `code` from `at` on.
  var i = at
  while i < code.len and code[i] == ' ': inc i
  while i < code.len and code[i] in {'+', '-', '*', '/'}: inc i
  result = i < code.len and code[i] == '=' and (i + 1 == code.len or code[i + 1] != '=')

func inTargets(code: string; first, stop: int): bool =
  ## Whether `code[first ..< stop]` is an item of a tuple that is assigned to. A call's or a
  ## routine's parenthesis follows its name; a tuple's does not.
  var a = first
  var depth = 0
  while a > 0 and (depth > 0 or code[a - 1] != '('):
    dec a
    if code[a] in {')', ']'}: inc depth
    elif code[a] in {'(', '['}: dec depth
  let close = code.find(')', stop)
  result = a > 0 and close >= 0 and code.assigns(close + 1) and
    (a == 1 or code[a - 2] notin IdentChars)

iterator uses(code, field: string): Slice[int] =
  ## Where each expression ending in `.field` stands in `code`.
  var at = code.find("." & field)
  while at >= 0:
    let stop = at + 1 + field.len
    if stop == code.len or code[stop] notin IdentChars:
      var a = at
      var depth = 0
      while a > 0 and (depth > 0 or code[a - 1] in IdentChars + {'.', ']'}):
        dec a
        if code[a] == ']': inc depth
        elif code[a] == '[': dec depth
      yield a ..< stop
    at = code.find("." & field, stop)

func targetsIn(line: string): seq[string] =
  ## The expressions ending in `.t0Ms` that `line` assigns or takes the address of.
  result = @[]
  let code = codeOf(line)
  for u in code.uses(Field):
    if code.assigns(u.b + 1) or code.inTargets(u.a, u.b + 1) or
        code[0 ..< u.a].strip.endsWith("addr"):
      result.add code[u]

func timesIn(source: string): seq[string] =
  ## The expressions ending in `.time` in the code of `source`, each once; none when it names
  ## nothing of `RuleWords`.
  result = @[]
  var ruled = false
  for line in source.splitLines:
    let code = codeOf(line)
    for word in RuleWords: ruled = ruled or word in code
    for u in code.uses("time"):
      if code[u] notin result: result.add code[u]
  if not ruled: result = @[]

func problems(found, places: openArray[Place]; does, instead: string): seq[string] =
  ## What `found` has that `places` lacks, and the reverse. `does` is what a place does
  ## with its target, `instead` what it should do.
  result = @[]
  for f in found:
    var known = false
    for p in places:
      if p.file == f.file and p.target == f.target: known = true
    if not known:
      result.add f.file & " " & does & " " & f.target & ": call " & instead &
        " (core/recordtime.nim), or list it with the reason"
  for p in places:
    var used = false
    for f in found:
      if p.file == f.file and p.target == f.target: used = true
    if not used: result.add p.file & " is listed and no longer " & does & " " & p.target

proc main*() =
  block everyForm:
    for (line, want) in [("  k.t0Ms = 0", "k.t0Ms"), ("  k.t0Ms += 4", "k.t0Ms"),
        ("k.t0Ms=4", "k.t0Ms"), ("  if fresh: keys[i + 1].t0Ms = NaN", "keys[i + 1].t0Ms"),
        ("  (k.time, k.t0Ms) = (1.0, 2.0)", "k.t0Ms"),
        ("  (k.t0Ms, k.time) = (2.0, 1.0)", "k.t0Ms"),
        ("  change(addr s.keys[at].t0Ms)", "s.keys[at].t0Ms"),
        ("  if k.t0Ms == 0: k.t0Ms = 1 # none", "k.t0Ms"),
        ("  for k in keys.mitems: k.t0Ms = 0", "k.t0Ms"),
        ("func fresh(k: var TraceKeys) = k.t0Ms = 0", "k.t0Ms")]:
      doAssert want in targetsIn(line), "not seen: " & line.strip
    for line in ["  if k.t0Ms == 0: x = 1", "  let t = k.t0Ms", "  x = k.t0Ms", "  # k.t0Ms = 1",
        "  say \"k.t0Ms = 1\"", "  if a.t0Ms <= 3: discard", "  d = f(k.t0Ms, b = 2)",
        "  k.t0MsOf = 3", "func f(k: TraceKeys; t = k.t0Ms) = discard"]:
      doAssert targetsIn(line).len == 0, "taken for an assignment: " & line.strip

  block everyRead:
    for source in ["  if r.fromTime <= keys.time: x", "let t = keys.get.time\nr.inForce(s, t)",
        "r.holdsFor(k)\n  row.time = 1", "(k.time, ruleFrom)"]:
      doAssert timesIn(source).len == 1, "not seen: " & source
    for source in ["  let t = keys.time", "  # fromTime, k.time", "fromTime(k.timeOrigin)",
        "  if r.fromTime <= keys.shotTime: x"]:
      doAssert timesIn(source).len == 0, "taken for a rule's time: " & source

  block everyAssignmentIsPlaced:
    var found, times: seq[Place] = @[]
    var files = 0
    for path in walkDirRec(Root):
      if path.endsWith(".nim"):
        inc files
        let source = readFile(path)
        let file = path.relativePath(Root, '/')
        for line in source.splitLines:
          for target in targetsIn(line): found.add Place(file: file, target: target)
        for target in timesIn(source): times.add Place(file: file, target: target)
    doAssert files > 100, "only " & $files & " files under " & Root
    let wrong = problems(found, Places, "assigns", "moveStart") &
      problems(times, Times, "reads", "shotTime")
    doAssert wrong.len == 0, wrong.sorted.join("\n")
    doAssert problems(found, @Places & Place(file: "core/gone.nim", target: "k.t0Ms"),
      "assigns", "moveStart").len == 1,
      "an entry without its line was accepted"

when isMainModule:
  main()
