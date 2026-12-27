## Built by ttilecopy.nim: it takes a `Tile` as a sink argument and reads the
## tile again, so the compiler must copy it. The copy is refused, so this file
## does not build; the test checks the compiler's message.
import viewSEG/core/tiles

proc take(x: sink Tile) = discard x.id

proc f() =
  var t: Tile
  take(t)
  echo t.id

f()
