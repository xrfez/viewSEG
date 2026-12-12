## A walk of a state type's fields (`fields`, `fieldPairs`, one value or two) is refused by
## the compiler, through what `core/state` alone passes on (`core/statewalk`).
##
## The refusal is checked with `compiles`, so a type is only counted when this file can name
## it; `Visible` lists those. A type with a marking line but no name through `core/state` is
## covered by tstateowners (every state type has its line), not here.
##
## Seen to fail first: with the `refuseWalk(ProjectState)` line removed from
## `core/statewalk.nim`, the ProjectState checks failed.

import viewSEG/core/state

type Plain = object
  a: int
  b: string

template walks(T: typedesc): bool =
  compiles(
    block:
      var x: T
      for name, value in fieldPairs(x): discard)

template pairWalks(T: typedesc): bool =
  compiles(
    block:
      var x, y: T
      for name, a, b in fieldPairs(x, y): discard)

template fieldsWalk(T: typedesc): bool =
  compiles(
    block:
      var x: T
      for value in fields(x): discard)

template fieldsPairWalk(T: typedesc): bool =
  compiles(
    block:
      var x, y: T
      for a, b in fields(x, y): discard)

template refused(T: typedesc) =
  doAssert not walks(T), "fieldPairs walks " & $T
  doAssert not pairWalks(T), "fieldPairs of two walks " & $T
  doAssert not fieldsWalk(T), "fields walks " & $T
  doAssert not fieldsPairWalk(T), "fields of two walks " & $T

proc main*() =
  block controls:
    doAssert walks(Plain) and pairWalks(Plain) and fieldsWalk(Plain) and fieldsPairWalk(Plain),
      "the checks themselves do not compile a walk of a plain object"
    doAssert walks((int, int)) and walks(Slice[int])

  block stateTypesAreRefused:
    refused(AppState)
    refused(ProjectState)
    refused(VendorState)
    refused(CrsState)
    refused(CompareState)
    refused(MemoryList)
    refused(ShotTable)
    refused(JobCountsState)
    refused(ReportRuns)

when isMainModule:
  main()
