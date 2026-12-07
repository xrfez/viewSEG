## Toolkit-neutral geometry and colour types. `core` and `view` use these, never a
## GUI toolkit's types (docs/architecture.md, rule 1); the frontend converts at its edge.
## `parseColor` is the one rule for a colour typed in hex.

import std/strutils

type
  Vec2* = object
    x*, y*: float32

  Rect* = object
    ## Axis-aligned, `pos` is the top-left corner.
    pos*, size*: Vec2

  Rgba* = object
    r*, g*, b*, a*: uint8

func vec2*(x, y: float32): Vec2 = Vec2(x: x, y: y)

func contains*(r: Rect, p: Vec2): bool =
  p.x >= r.pos.x and p.y >= r.pos.y and p.x < r.pos.x + r.size.x and p.y < r.pos.y + r.size.y

func parseColor*(s: string; c: var Rgba): bool =
  ## Reads `#rgb`, `#rrggbb` or `#rrggbbaa` (the `#` may be left out). False,
  ## with `c` unchanged, for anything else.
  let h = if s.startsWith("#"): s[1..^1] else: s
  result = false
  if h.len in [3, 6, 8] and h.allCharsInSet(HexDigits):
    if h.len == 3:
      let v = parseHexInt(h)
      c = Rgba(r: uint8((v shr 8 and 0xf) * 17), g: uint8((v shr 4 and 0xf) * 17),
        b: uint8((v and 0xf) * 17), a: 255)
    else:
      let v = parseHexInt(h[0..5])
      c = Rgba(r: uint8(v shr 16 and 0xff), g: uint8(v shr 8 and 0xff), b: uint8(v and 0xff),
        a: (if h.len == 8: uint8(parseHexInt(h[6..7])) else: 255'u8))
    result = true
