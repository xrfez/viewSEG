## The release package and Help > About carry the coordinate library's licences,
## the EPSG terms word for word, and the ownership acknowledgement. `grids/README.md`
## is in the package list. No window and no network.
##
## Seen to fail: with the EPSG paragraph left out of `writeLicences` (the
## `text.add` of `terms` removed), "licences text lacks the EPSG terms"; with
## `EpsgAcknowledgement` not added to the About lines, "About lines lack the
## acknowledgement"; with `"grids"` taken out of `TopLevel`, "package list lacks grids".

import std/os
import ./package/coordrelease
import viewSEG/core/[coords, versions]

proc main*() =
  doAssert coords.HaveCoords == CoordsCompiledIn
  checkCoordRelease(currentSourcePath().parentDir.parentDir)

when isMainModule:
  main()
