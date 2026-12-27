from viewSEG/core/tiles import Tile

func lastTile*(tiles: openArray[Tile]): lent Tile {.inline.} =
  ## Borrows the newest tile from a nonempty collection.
  tiles[tiles.high]

iterator tileItems*(tiles: openArray[Tile]): lent Tile =
  ## Borrows the tiles in arrival order.
  for i in 0..<tiles.len:
    yield tiles[i]

proc copyTile*(t: Tile): Tile =
  ## Captures a tile for assertions after the viewer may have replaced it. It leaves out
  ## `panel`, `sets`, `levelOnly`, `readTime`, `chunks`, `windowed`, `windowless`, `scales`
  ## and `joined`: the copy keeps their zero values.
  result = Tile(id: t.id, request: t.request, dtMs: t.dtMs, t0Ms: t.t0Ms, columns: t.columns,
    data: t.data, envelope: t.envelope, traces: t.traces, keys: t.keys, fields: t.fields,
    header: t.header, edits: t.edits, level: t.level, failed: t.failed, cached: t.cached,
    filtered: t.filtered, raw: t.raw, dead: t.dead)
