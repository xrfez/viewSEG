## The job that opens a picture under the map (`underlayOpenWork`): it reads the file with
## `openUnderlay`, places it in the map's system with `placeUnderlay`, and posts the answer
## to the state (`mkUnderlayOpened`, or `mkUnderlayFailed` when the file cannot be used).
## A cancelled job posts nothing. This is apart from `underlayjobs` because the inbox
## holds that module's types.

import std/[options, os, strutils, times]
import crsdef, filesystem, identity, inbox, jobs, underlayjobs, underlayplace

proc lookedSentence(paths: seq[string]): string =
  # The row's sentence when none of `paths` is there.
  let name = if paths.len > 0: paths[0].extractFilename else: "the underlay"
  if paths.len == 0: name & " is not found."
  else: name & " is not found (looked in " & paths.join(" and ") & ")."

proc underlayOpenWork*(id: int; paths: seq[string]; identified: bool; size: int64;
    modified: Time; quick: uint64; map: CrsDef; chosen: Option[CrsDef];
    to: Poster; gridFolders: seq[string]): JobWork {.jobMaker.} =
  ## The work of a job that opens the picture for the row `id`. `paths` are where it is
  ## looked for, in order; the first that is there is opened, and a file that is there but
  ## cannot be read is that failure (the next place is not tried). `map` is the map's system
  ## (an empty `CrsDef` for none) and `chosen` the system the user chose for the picture.
  ## `identified`, `size`, `modified` and `quick` are the identity the project kept, so a
  ## change is noticed here and not on the UI thread. `gridFolders` are the transform's
  ## search paths in preference order. Nothing raises.
  result = proc (ctx: JobContext) {.gcsafe.} =
    let stop = proc (): bool {.gcsafe, raises: [].} = ctx.cancelled
    var found = ""
    {.cast(gcsafe).}:
      for p in paths:
        if fs.fileExists(p):
          found = p
          break
    if ctx.cancelled: return
    if found.len == 0:
      var info = UnderlayInfo(problem: lookedSentence(paths))
      if paths.len > 0: info.name = paths[0].extractFilename
      to.post Msg(job: ctx.id, kind: mkUnderlayFailed, failedId: id, failedInfo: info,
        underlayMissing: true)
      return
    ctx.setPhase("reading its tags")
    var info = UnderlayInfo()
    {.cast(gcsafe).}:
      info = openUnderlay(found, stop)
    if info.cancelled or ctx.cancelled: return
    if not info.ok:
      var missing = false
      {.cast(gcsafe).}:
        missing = not fs.fileExists(found)
      to.post Msg(job: ctx.id, kind: mkUnderlayFailed, failedId: id, failedInfo: info,
        underlayMissing: missing)
      return
    var hasQuick = false
    var gotQuick = 0'u64
    var changed = false
    {.cast(gcsafe).}:
      try:
        var modifiedAt = Time()
        let idn = quickIdentity(found, modifiedAt)
        gotQuick = idn.quick
        hasQuick = true
        if identified:
          changed = idn.size != size or modifiedAt != modified or idn.quick != quick
      except IOError, OSError:
        if identified:
          changed = info.size != size or info.modified != modified
    if ctx.cancelled: return
    ctx.setPhase("placing it")
    var placed = Placement()
    {.cast(gcsafe).}:
      placed = placeUnderlay(info, map, chosen, stop, gridFolders = gridFolders)
    if placed.kind != pkCancelled and not ctx.cancelled:
      to.post Msg(job: ctx.id, kind: mkUnderlayOpened, underlayId: id, underlayInfo: info,
        underlayPlace: placed, underlayChanged: changed, underlayQuick: gotQuick,
        underlayHasQuick: hasQuick)
