## The text of a kept layout, converted to the scales of the screens it is loaded on.
## No toolkit: callers pass the scales and the main window's work area.

import std/[math, strutils, tables]
from std/strscans import scanf
from ../../core/geometry import Rect, Vec2, vec2
from ../../core/numbertext import toFloatGuarded
from ../../core/screens import fitOnto

const SectionHeader* = "[viewSEG][Windows]"
  ## The layout section that holds which windows are hidden, and each `Scale=` line.

type
  KeptWindow* = object
    ## One section of a layout text, as far as its window's pixels go.
    name*: string   ## "" when the section is not a window's
    past*: int      ## the line after the section
    undocked*: bool ## neither in a dock nor a child
    outside: bool   # in a viewport of its own
    readable: bool  # every pair of numbers in it is one
    place: Rect     # from the corner of its viewport
    corner: Vec2    # that viewport's place on the desktop, when `outside`

  ScaleLine = object
    ## A valid `Scale=` line of the windows section.
    index: int # of the line in the text
    name: string
    scale: float32

func readPair(line, key: string; pair: var Vec2): bool =
  ## Reads `line`'s whole numbers "x,y" after `key`. False when they are not that the way
  ## Dear ImGui reads them (no `_` in a number), or not the 16-bit ones it keeps.
  const Kept = low(int16).int..high(int16).int
  var x, y: int
  result = false
  if '_' notin line:
    try:
      if scanf(line.substr(key.len), "$i,$i$.", x, y):
        result = x in Kept and y in Kept
        if result: pair = vec2(x.float32, y.float32)
    except ValueError:
      discard # a number too large for an int

func keptWindow*(lines: openArray[string]; first: int): KeptWindow =
  ## The section of a layout text that starts at `first`.
  const windowKey = "[Window]["
  result = KeptWindow(past: first + 1, readable: true)
  var header = lines[first]
  header.stripLineEnd()
  if header.startsWith(windowKey) and header.endsWith("]"):
    result.name = header.substr(windowKey.len, header.high - 1)
  result.undocked = result.name.len > 0
  var inside = true
  while inside and result.past < lines.len:
    var line = lines[result.past]
    line.stripLineEnd()
    if line.startsWith("["):
      inside = false
    else:
      if line.startsWith("DockId=") or line.startsWith("IsChild=1"):
        result.undocked = false
      elif line.startsWith("ViewportPos="):
        result.outside = true
        result.readable = line.readPair("ViewportPos=", result.corner) and result.readable
      elif line.startsWith("Pos="): # Dear ImGui leaves out a place of 0,0
        result.readable = line.readPair("Pos=", result.place.pos) and result.readable
      elif line.startsWith("Size="):
        result.readable = line.readPair("Size=", result.place.size) and result.readable
      inc result.past

func keptScale*(line: string): (string, float32) =
  ## The window a `Scale=` line names and its scale; ("", 0) for any other line, and for a
  ## scale outside 0.5 to 8.
  const key = "Scale="
  result = ("", 0'f32)
  let comma = line.find(',')
  if line.startsWith(key) and comma >= 0:
    try:
      let scale = toFloatGuarded(line.substr(key.len, comma - 1))
      if scale >= 0.5 and scale <= 8: result = (line.substr(comma + 1), scale.float32)
    except ValueError:
      discard

func scaleLine*(name: string; scale: float32): string =
  ## The `Scale=` line for window `name` at `scale`.
  "Scale=" & $scale & "," & name

func scaleLines(lines: openArray[string]): seq[ScaleLine] =
  ## The valid `Scale=` lines of the windows section.
  result = @[]
  var settings = false
  for i, text in lines:
    var line = text
    line.stripLineEnd()
    if line.startsWith("["):
      settings = line == SectionHeader
    elif settings:
      let (name, scale) = keptScale(line)
      if scale > 0: result.add ScaleLine(index: i, name: name, scale: scale)

func ending(line: string): string =
  ## The end of line that `line` holds.
  var body = line
  body.stripLineEnd()
  line.substr(body.len)

func scaledPixels(v: Vec2; ratio: float32): Vec2 =
  ## `v` times `ratio` in the whole 16-bit pixels Dear ImGui keeps.
  func pixel(a: float32): float32 =
    clamp(round(a * ratio), low(int16).float32, high(int16).float32)
  vec2(pixel(v.x), pixel(v.y))

func pairLine(key: string; pair: Vec2; before: string): string =
  ## The line "key=x,y" with the end of line of the line `before`.
  key & $pair.x.int & "," & $pair.y.int & before.ending

proc scaledLayout*(text: string; main: float32; work: Rect;
    outside: proc (place: Rect): float32): string =
  ## The layout `text` with each undocked window brought from the scale it was saved in to
  ## that of its screen: `main` for one inside the main window, what `outside` says for one
  ## at `place` on the desktop. The window keeps its size in UI points. One inside the main
  ## window keeps its place in points too and is then fitted into `work`, the main window's
  ## work area counted from its corner (no fit while `work` is empty); one outside keeps
  ## its place on the desktop. A window is left as it was when its screen's scale is not
  ## known (0) or is the saved one, when it has no valid `Scale` line, or when a Pos, Size
  ## or ViewportPos of it is no pair of whole numbers.
  var lines = text.splitLines(keepEol = true)
  let kept = scaleLines(lines)
  var saved, now: Table[string, float32]
  for k in kept: saved[k.name] = k.scale
  var first = 0
  while first < lines.len:
    let w = keptWindow(lines, first)
    let before = saved.getOrDefault(w.name)
    if w.undocked and w.readable and before > 0:
      let scale =
        if w.outside:
          outside(Rect(pos: vec2(w.place.pos.x + w.corner.x, w.place.pos.y + w.corner.y),
            size: w.place.size))
        else: main
      if scale > 0 and scale != before: # the same scale: not a pixel moves, nothing is fitted
        now[w.name] = scale
        var to = Rect(pos: scaledPixels(w.place.pos, scale / before),
          size: scaledPixels(w.place.size, scale / before))
        if not w.outside and work.size.x > 0 and work.size.y > 0: to = to.fitOnto(work)
        for i in first + 1 ..< w.past:
          # ViewportPos stays: scaled, it can be on another screen.
          if lines[i].startsWith("Pos="): lines[i] = pairLine("Pos=", to.pos, lines[i])
          elif lines[i].startsWith("Size="): lines[i] = pairLine("Size=", to.size, lines[i])
    first = w.past
  for k in kept:
    if k.name in now: lines[k.index] = scaleLine(k.name, now[k.name]) & lines[k.index].ending
  result = lines.join
