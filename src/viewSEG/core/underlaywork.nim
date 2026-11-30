## The job that opens a picture under the map (`underlayOpenWork`): it reads the file with
## `openUnderlay`, places it in the map's system with `placeUnderlay`, and posts the answer
## to the state (`mkUnderlayOpened`, or `mkUnderlayFailed` when the file cannot be used).
## A cancelled job posts nothing. This is apart from `underlayjobs` because the inbox
## holds that module's types.

import std/options
import crsdef, filesystem, inbox, jobs, underlayjobs, underlayplace

proc underlayOpenWork*(id: int; path: string; map: CrsDef; chosen: Option[CrsDef];
    to: Poster): JobWork =
  ## The work of a job that opens the picture at `path` for the row `id`: `map` is the
  ## map's system (an empty `CrsDef` for none) and `chosen` the system the user chose for
  ## the picture. Nothing raises.
  result = proc (ctx: JobContext) {.gcsafe.} =
    let stop = proc (): bool {.gcsafe, raises: [].} = ctx.cancelled
    ctx.setPhase("reading its tags")
    var info = UnderlayInfo()
    {.cast(gcsafe).}:
      info = openUnderlay(path, stop)
    if info.cancelled or ctx.cancelled: return
    if not info.ok:
      to.post Msg(job: ctx.id, kind: mkUnderlayFailed, failedId: id, failedInfo: info,
        underlayMissing: not fs.fileExists(path))
    else:
      ctx.setPhase("placing it")
      var placed = Placement()
      {.cast(gcsafe).}:
        placed = placeUnderlay(info, map, chosen, stop)
      if placed.kind != pkCancelled and not ctx.cancelled:
        to.post Msg(job: ctx.id, kind: mkUnderlayOpened, underlayId: id, underlayInfo: info,
          underlayPlace: placed)
