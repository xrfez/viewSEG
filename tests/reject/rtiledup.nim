## Removing Tile's copy hook lets a sink call duplicate a live tile.
## Expect: '=dup' is not available for type <Tile>
import viewSEG/core/tiles

proc consume(tile: sink Tile) =
  doAssert tile.data.len == 1

var tile = Tile(data: @[1'f32])
consume(tile)
doAssert tile.data.len == 1
