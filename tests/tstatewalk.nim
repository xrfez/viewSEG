## A walk of a state type's fields (`fields`, `fieldPairs`, one value or two) is refused by
## the compiler, through what `core/state` alone passes on (`core/statewalk`).
##
## The set is found by the compiler, not typed here: `parts` reads `AppState`'s fields by
## symbol and keeps each object type declared in `core/appstate.nim` or under `core/app/`
## that a field holds directly or behind a reference, including a generic object written as
## a bracket (`Overlay[T]`). A tuple is skipped on purpose: its fields are public. A
## distinct, an enum, a plain value and a seq or Table of a part are skipped on purpose
## too. A new part nobody marked fails this test and is named.
##
## Seen to fail first, each change made alone in `core/statewalk.nim`: without the
## `refuseWalk(ProjectState)` line the test named ProjectState; without `refuseDeref(MapCounts)`
## it named MapCounts; with any one of the four overloads of the mark removed, or without
## `export statewalk` in `core/state.nim`, a walk of AppState compiled. With the line of `parts`
## that follows a reference removed, the check of `Holder` no longer listed LooseRef; without
## the line for a field written `ref T` it no longer listed Kept; without `expectKind` the
## `case` section of `Variant` was passed over. Without `refuseWalk(Overlay)`,
## `fieldPairs(state.moveOverlay)` compiled. Without the bracket line of `parts`, the check
## of `Holder` no longer listed Gen[int].
## Without `refuseWalk(SurveyPreviewState)`, the test named SurveyPreviewState.
## Without `refuseWalk(FftImageState)`, the test named FftImageState.

import std/[importutils, macros, strutils]
import viewSEG/core/state

const
  StateHomes = @["/core/appstate.nim", "/core/app/"]
  HereToo = StateHomes & "/tests/tstatewalk.nim"

type
  Plain = object
    a: int
    b: string
  Loose = object
    a: int
  LooseRef = ref object
    a: int
  Kept = object
    a: int
  Gen[T] = object
    a: T
  Tie = tuple[a, b: int]
  Holder = object
    count: int
    names: seq[Loose]
    crs: CrsState
    loose: Loose
    behind: LooseRef
    kept: ref Kept
    gen: Gen[int]
    tie: Tie
    bare: (int, string)
  Variant = object
    case wide: bool
    of true: loose: Loose
    of false: discard

template walked(x: ref): untyped = x[]
template walked(x: object | tuple): untyped = x

template walks(T: untyped): bool =
  ## Whether any of the four walks of a `T` compiles; a reference is walked as `x[]`.
  compiles((block:
    proc one(x: T) =
      for v in fields(walked(x)): discard)) or
  compiles((block:
    proc two(x, y: T) =
      for v, w in fields(walked(x), walked(y)): discard)) or
  compiles((block:
    proc named(x: T) =
      for n, v in fieldPairs(walked(x)): discard)) or
  compiles((block:
    proc namedTwo(x, y: T) =
      for n, v, w in fieldPairs(walked(x), walked(y)): discard))

macro parts(Root: typedesc, homes: static[seq[string]]): untyped =
  ## The types of `Root`'s fields that are declared in `homes` and are an object or a
  ## reference to one, or a generic object (`Gen[T]`, a bracket whose head is that
  ## object), each as `(name, whether a walk of it still compiles)`. A tuple is skipped
  ## on purpose: its fields are public, so it is not in the set. A distinct, an enum, a
  ## plain value and a seq or Table of a part are skipped on purpose too (a seq or Table
  ## is the documented miss). A `case` or `when` section of `Root` stops the build: its
  ## fields would go unread.
  result = nnkBracket.newTree()
  for field in getTypeImpl(getTypeImpl(Root)[1])[2]:
    field.expectKind nnkIdentDefs
    var part = field[^2]
    if part.kind == nnkRefTy: part = part[0]
    if part.kind in {nnkTupleTy, nnkTupleConstr}:
      # A tuple is skipped on purpose: its fields are public, so it is not in the set.
      discard
    elif part.kind == nnkBracketExpr and part.len > 0 and part[0].kind == nnkSym:
      # A generic object (`Overlay[T]`). A seq or Table is not one: its head is not an
      # object type declared in the homes (the documented miss).
      let head = part[0]
      var impl = getTypeImpl(head)
      if impl.kind == nnkRefTy: impl = getTypeImpl(impl[0])
      let file = head.getImpl.lineInfoObj.filename.replace('\\', '/')
      var known = false
      for home in homes: known = known or home in file
      if known and impl.kind == nnkObjectTy:
        let name = newLit(part.repr)
        result.add quote do: (`name`, walks(`part`))
    elif part.kind == nnkSym:
      var impl = getTypeImpl(part)
      if impl.kind == nnkRefTy: impl = getTypeImpl(impl[0])
      # A named tuple is skipped on purpose: its fields are public, so it is not in the set.
      # A distinct, an enum and a plain value are not objects, so they are skipped too.
      if impl.kind == nnkTupleTy:
        discard
      elif impl.kind == nnkObjectTy:
        let file = part.getImpl.lineInfoObj.filename.replace('\\', '/')
        var known = false
        for home in homes: known = known or home in file
        if known:
          let name = newLit($part)
          result.add quote do: (`name`, walks(`part`))

proc main*() =
  privateAccess(AppState)
  block controls:
    doAssert walks(Plain) and walks((int, int)) and walks(Slice[int]) and walks(ref Plain),
      "the check does not compile a walk of a plain object"
    doAssert not walks(AppState), "a walk of AppState compiles"
    doAssert not compiles(block:
      proc named(state: AppState) =
        for n, v in fieldPairs(state.moveOverlay): discard),
      "fieldPairs(state.moveOverlay) compiles"

  block theCheckFindsAnUnmarkedPart:
    doAssert parts(Holder, HereToo) ==
      [("CrsState", false), ("Loose", true), ("LooseRef", true), ("Kept", true),
        ("Gen[int]", true)]
    doAssert not compiles(parts(Variant, HereToo)), "a case section was passed over"

  block everyPartOfTheStateIsRefused:
    const found = parts(AppState, StateHomes)
    var unmarked: seq[string] = @[]
    doAssert found.len > 0, "no part of AppState was found"
    for (name, walked) in found:
      doAssert name != "Linked", "a tuple part was kept: " & name
      doAssert "PathList" notin name, "a type of another module was kept: " & name
      if walked: unmarked.add name
    doAssert unmarked.len == 0, "fields or fieldPairs walks " & unmarked.join(", ") &
      ": core/statewalk.nim has no mark for it"

when isMainModule:
  main()
