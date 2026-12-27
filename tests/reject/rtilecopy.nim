## Removing Tile's copy hook lets this assignment compile.
## Expect: '=copy' is not available for type <Tile>
import viewSEG/core/tiles

var source = Tile(data: @[1'f32])
var target = Tile(data: @[2'f32])
target = source
doAssert source.data == target.data
