## A trace's start (`TraceKeys.t0Ms`) and a clock that times its first sample belong together,
## so `core/recordtime.moveStart` gives a trace another start and moves both. This test names
## every place under `src/viewSEG` that assigns a field `t0Ms`: a new one fails until it is
## placed, and one that is gone must be taken off the list.
##
## The scan reads code lines, not types, so a plot's own time axis is listed as such. It sees
## `x.t0Ms = v`, the operators that change a field in place, a field in a tuple of targets, and
## `addr x.t0Ms`. It does not see a field handed to a `var` parameter or a target on a line of
## its own above its `=`.
##
## Seen to fail: with `place` in receivergather.nim assigning the field again,
## "core/receivergather.nim assigns t.keys.t0Ms"; with only `=` looked for, `everyForm` said
## "not seen: k.t0Ms += 4"; with the stale entries not compared, "an entry without its line
## was accepted".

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

func targetsIn(line: string): seq[string] =
  ## The expressions ending in `.t0Ms` that `line` assigns or takes the address of.
  result = @[]
  let code = codeOf(line)
  var at = code.find("." & Field)
  while at >= 0:
    let stop = at + 1 + Field.len
    if stop == code.len or code[stop] notin IdentChars:
      var a = at
      var depth = 0
      while a > 0 and (depth > 0 or code[a - 1] in IdentChars + {'.', ']'}):
        dec a
        if code[a] == ']': inc depth
        elif code[a] == '[': dec depth
      if code.assigns(stop) or code.inTargets(a, stop) or
          code[0 ..< a].strip.endsWith("addr"):
        result.add code[a ..< stop]
    at = code.find("." & Field, stop)

func problems(found, places: openArray[Place]): seq[string] =
  ## What `found` has that `places` lacks, and the reverse.
  result = @[]
  for f in found:
    var known = false
    for p in places:
      if p.file == f.file and p.target == f.target: known = true
    if not known:
      result.add f.file & " assigns " & f.target & ": call moveStart (core/recordtime.nim), " &
        "or list it with the reason"
  for p in places:
    var used = false
    for f in found:
      if p.file == f.file and p.target == f.target: used = true
    if not used: result.add p.file & " is listed and no longer assigns " & p.target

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

  block everyAssignmentIsPlaced:
    var found: seq[Place] = @[]
    var files = 0
    for path in walkDirRec(Root):
      if path.endsWith(".nim"):
        inc files
        for line in readFile(path).splitLines:
          for target in targetsIn(line):
            found.add Place(file: path.relativePath(Root, '/'), target: target)
    doAssert files > 100, "only " & $files & " files under " & Root
    let wrong = problems(found, Places)
    doAssert wrong.len == 0, wrong.sorted.join("\n")
    doAssert problems(found, @Places & Place(file: "core/gone.nim", target: "k.t0Ms")).len == 1,
      "an entry without its line was accepted"

when isMainModule:
  main()
