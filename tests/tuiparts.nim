## Ui holds objects from the frontend or core. LooseFields records the remaining fields
## by name and type. A planted flag on Ui failed, as did matching types by name, skipping
## ref and ptr targets, ignoring conditional fields and listing an unknown pointer.
## Leaving quitAsking on Ui failed with "Move quitAsking: bool into its part's module".
## Skipping an unfamiliar field section hid its discriminant.
## A stale entry or a changed type also fails. The existing remote control and SDL window
## are exceptions only for the two fields named here.

import std/[assertions, macros, os, sequtils, strutils]
from sdl3_nim import SDL_Window
from viewSEG/core/jobs import JobId
from viewSEG/core/pathlist import PathList
from viewSEG/core/shotlog import ShotLog
from viewSEG/core/store/sqlite import Sqlite3
from viewSEG/remote/control import AgentControl
from viewSEG/ui/imgui/lookstate import Look
from viewSEG/ui/imgui/marks import Marks
from viewSEG/ui/imgui/uistate import Ui, DialogHook

const srcDir = currentSourcePath().parentDir.parentDir / "src" / "viewSEG"

type LooseFields = object
  # This list only shrinks.
  # The SDL handle that the frame's window calls take (move, size, tray, input).
  # It is a C pointer from sdl3_nim, made at start-up, so no part's module owns it.
  window: ptr SDL_Window
  auxSeen, echoing, running: bool
  mapCursor, findUnderlay, titled, askSeen, agentSocket, version: string
  echoed, refusalClosed: int
  marks: Marks
  # Served and switched on by the frame (app.nim). The type is in remote/, which is
  # not a part, so it stays listed here rather than in a part's module.
  agent: AgentControl
  statusJob: JobId
  dialogs: DialogHook

type FieldKind = enum fkPart, fkLoose, fkRemote, fkUnknown

proc fieldKind(t: NimNode): FieldKind {.compileTime.} =
  # The implementation carries the object's declaration site even through generic aliases.
  var impl = t.getTypeImpl
  if impl.kind in {nnkRefTy, nnkPtrTy}:
    impl = impl[0].getTypeImpl
    if impl.kind != nnkObjectTy:
      return fkUnknown
  case impl.kind
  of nnkObjectTy:
    let file = impl.lineInfoObj.filename.replace('\\', '/')
    const base = srcDir.replace('\\', '/')
    if file.startsWith(base & "/ui/imgui/") or file.startsWith(base & "/core/"):
      result = fkPart
    elif file.startsWith(base & "/remote/"):
      result = fkRemote
    else:
      result = fkLoose
  of nnkSym, nnkBracketExpr, nnkEnumTy, nnkDistinctTy, nnkTupleTy, nnkTupleConstr, nnkProcTy:
    result = fkLoose
  else:
    result = fkUnknown

proc takeEntry(listed: NimNode; name: string; t: NimNode): bool {.compileTime.} =
  result = false
  for i, entry in listed:
    if entry[0].strVal == name and sameType(entry[^2], t):
      listed.del(i)
      return true

macro fieldProblems(root, allowed: typedesc): untyped =
  let fields = root.getTypeImpl[1].getTypeImpl[2]
  let listed = allowed.getTypeImpl[1].getTypeImpl[2].copyNimTree
  var problems: seq[string] = @[]
  if root.getTypeImpl[1].getTypeImpl[1].kind != nnkEmpty:
    # The base's fields are not in this list, so an inherited shape is not checked.
    problems.add "Cannot classify the base of " & root.repr
  for field in fields:
    if field.kind != nnkIdentDefs:
      problems.add "Cannot classify " & field.repr
    else:
      let name = field[0].strVal
      let t = field[^2]
      let label = name & ": " & t.repr
      let kind = fieldKind(t)
      case kind
      of fkPart:
        discard
      of fkUnknown:
        problems.add "Cannot classify " & label
      of fkLoose, fkRemote:
        if not listed.takeEntry(name, t):
          let remote = if kind == fkRemote: " (a remote type)" else: ""
          problems.add "Move " & label & " into its part's module" & remote
  for entry in listed:
    problems.add "Remove " & entry[0].strVal & " from LooseFields"
  result = newLit(problems)

proc main*() =
  ## Checks Ui against the compiler-resolved field types and the remaining exceptions.

  block uiFieldTypes:
    type
      AgentControl = lookstate.Look
      LogAlias = ShotLog
      Connection = Sqlite3
      Paths = PathList[int]
      Sample = object
        flag: bool
        sibling: AgentControl
        collision: control.AgentControl
        log: LogAlias
        connection: Connection
        generic: Paths
        when true:
          conditional: bool
        unknown: ptr int
        changed: int
      Listed = object
        unknown: ptr int
        changed: bool
        gone: string
    let problems = fieldProblems(Sample, Listed)
    doAssert problems.anyIt("Move flag: bool" in it), "accepted a loose bool"
    doAssert problems.anyIt("Move collision:" in it), "accepted a remote namesake"
    doAssert problems.anyIt("Move collision:" in it and "a remote type" in it),
      "did not name a remote type"
    doAssert problems.anyIt("Move flag: bool" in it and "a remote type" notin it),
      "called a loose bool a remote type"
    doAssert problems.anyIt("Move conditional:" in it), "missed a field under when"
    doAssert problems.anyIt("Cannot classify unknown:" in it), "listed an unknown pointer"
    doAssert problems.anyIt("Move changed:" in it), "ignored a changed type"
    doAssert "Remove gone from LooseFields" in problems, "kept a stale entry"
    doAssert problems.allIt("sibling:" notin it), "rejected a UI alias"
    doAssert problems.allIt("log:" notin it), "rejected a ref alias"
    doAssert problems.allIt("connection:" notin it), "rejected a ptr object"
    doAssert problems.allIt("generic:" notin it), "rejected a generic alias"

  block variantSection:
    type
      Variant = object
        case mode: bool
        of true: text: string
        else: count: int
      Empty = object
    doAssert fieldProblems(Variant, Empty).anyIt("mode" in it), "skipped a case field"

  block baseType:
    # Breaking the base check fails this block: a base's fields would go unseen.
    type
      Base = object of RootObj
        hidden: bool
      Probe = object of Base
        flag: bool
      Empty = object
    doAssert fieldProblems(Probe, Empty).anyIt("Cannot classify the base of Probe" in it),
      "accepted an object with a base"

  block localTypeUnderWhen:
    when true:
      if true:
        type
          Look = object
          Sample = object
            shadow: Look
          Empty = object
        doAssert fieldProblems(Sample, Empty).anyIt("Move shadow:" in it),
          "accepted a local namesake"

  block uiFieldsBelongToParts:
    let problems = fieldProblems(Ui, LooseFields)
    doAssert problems.len == 0, problems.join("\n") &
      "\nKeep LooseFields exact. List a loose field only if it must stay."

when isMainModule:
  main()
