## The pictures a project keeps under the map, as plain data: what is remembered of each
## (a link to the file, never a copy; its identity, so a change is noticed; whether it is
## shown; its opacity; and the coordinate system only when the user chose it), and the
## changes a user or an agent can make to the list. `apply` is pure: it keeps the order
## (the first entry is the top picture) and says in a plain sentence why it refused.

import std/[options, os, times]
import crsdef, nif

const
  MaxUnderlays* = 8       ## pictures a project keeps under the map, at most
  MaxUnderlayName* = 256  ## the longest name, in bytes
  MaxUnderlayPath* = 4096 ## the longest path, in bytes

type
  UnderlayEntry* = object
    ## One picture under the map.
    name*: string           ## what the list calls it; "" is the file's own name
    path*: string
      ## the file relative to the project folder ("/" between parts) where it can be, as
      ## `placeOf` gives it (it may climb out with "../"); "" when it cannot be
    absolute*: string ## where it was last found
    identified*: bool ## `size`, `modified` and `quick` were taken when it was added
    size*: int64
    modified*: Time
    quick*: uint64 ## hash of the first and last 64 KiB
    shown*: bool
    opacity*: float64 ## 0 (clear) to 1 (solid)
    byAgent*: bool ## an agent added it; a project keeps the mark so a later open still says so
    crs*: Option[SourceCrs]
      ## the system the user chose for it; none is "as the file says". Never an assumed
      ## or a header's system: only `coUser` is kept.
    crsLater*: seq[NifNode] ## children of its `(crs)` this version does not know
    later*: seq[NifNode] ## children of its `(underlay)` this version does not know

  UnderlayActionKind* = enum
    uaAdd = "add"
    uaRemove = "remove"
    uaShow = "show"
    uaOpacity = "opacity"
    uaMoveUp = "moveUp"
    uaMoveDown = "moveDown"
    uaSystem = "system"
    uaClearSystem = "clearSystem"
    uaFind = "find"

  UnderlayAction* = object
    ## A change to the list. All but `uaAdd` name the picture by `file`: its absolute path
    ## when it has one, else its path in the project.
    case kind*: UnderlayActionKind
    of uaAdd: entry*: UnderlayEntry
    of uaRemove, uaMoveUp, uaMoveDown, uaClearSystem: file*: string
    of uaShow:
      showFile*: string
      shown*: bool
    of uaOpacity:
      opacityFile*: string
      opacity*: float64
    of uaSystem:
      systemFile*: string
      def*: CrsDef
    of uaFind:
      findFile*: string ## the picture, named as the other actions name it
      foundPath*: string ## the file relative to the project folder; "" when it cannot be
      foundAbsolute*: string ## where the file was found

func initUnderlayEntry*(path, absolute: string; name = ""): UnderlayEntry =
  ## A new picture, shown and solid, with no identity yet and no chosen system.
  UnderlayEntry(name: name, path: path, absolute: absolute, shown: true, opacity: 1.0)

func key*(e: UnderlayEntry): string =
  ## What names the entry in an action.
  if e.absolute.len > 0: e.absolute else: e.path

func underlayAgentRefusal*(kind: UnderlayActionKind; file: string; own, canKeep: bool): string =
  ## The ownership refusal for an existing row after the level check, or "" if allowed.
  ## `canKeep` means the project keeps this row and the caller has the Keep level.
  if own: return ""
  case kind
  of uaShow, uaOpacity: discard
  of uaAdd: result = file & " is under the map already"
  of uaSystem, uaClearSystem:
    result = file & " was added by the user: an agent does not set its coordinate system"
  of uaRemove, uaMoveUp, uaMoveDown, uaFind:
    if not canKeep:
      result = file & " was added by the user: an agent can only show or hide it and set " &
        "its opacity"

func clampOpacity*(x: float64): float64 =
  ## `x` held to 0..1; a NaN is solid.
  if x != x: 1.0
  elif x < 0.0: 0.0
  elif x > 1.0: 1.0
  else: x

proc samePath(a, b: string): bool =
  a.len > 0 and b.len > 0 and (a == b or normalizedPath(a) == normalizedPath(b))

proc namesPicture*(e: UnderlayEntry; key: string): bool =
  ## Whether `key` names the picture `e`: it is its path or its absolute path.
  samePath(e.path, key) or samePath(e.absolute, key)

proc samePicture*(a, b: UnderlayEntry): bool =
  ## Two entries are one picture when their paths are equal, or their absolute paths are
  ## (a project moved to another place keeps the same relative path).
  samePath(a.path, b.path) or samePath(a.absolute, b.absolute)

proc find*(list: openArray[UnderlayEntry]; key: string): int =
  ## The index of the entry `key` names, or -1.
  result = -1
  for i, e in list:
    if e.namesPicture(key):
      return i

proc findPicture*(list: openArray[UnderlayEntry]; e: UnderlayEntry): int =
  ## The index of the entry that is the same picture as `e`, or -1.
  result = -1
  for i, x in list:
    if x.samePicture(e):
      return i

func kept(def: CrsDef): CrsDef =
  ## The system as a project keeps it: its code in the normal form and, with a code, no
  ## WKT (the code identifies it); a system with no code keeps its WKT.
  result = def
  result.code = normalCode(def.code)
  if result.code.len > 0: result.wkt = ""

proc systemProblem*(def: CrsDef): string =
  ## Why a system the user chose cannot be kept: "" when it can.
  result = wktProblem(def.wkt)
  if result.len == 0 and normalCode(def.code).len == 0 and def.wkt.len == 0:
    result = "a coordinate system needs a code or a definition"

proc entryProblem*(e: UnderlayEntry): string =
  ## Why `e` cannot be kept: "" when it can.
  result = ""
  if e.key.len == 0: result = "an underlay needs a file"
  elif e.name.len > MaxUnderlayName:
    result = "an underlay's name is at most " & $MaxUnderlayName & " bytes"
  elif e.path.len > MaxUnderlayPath or e.absolute.len > MaxUnderlayPath:
    result = "an underlay's path is at most " & $MaxUnderlayPath & " bytes"
  elif e.crs.isSome and e.crs.get.origin == coUser:
    result = systemProblem(e.crs.get.def)

proc missing(key: string): string = "no underlay " & key & " is under the map"

proc apply*(list: var seq[UnderlayEntry]; a: UnderlayAction): string =
  ## Makes the change `a` to `list`. Returns "" when done, else the sentence saying why
  ## nothing was changed.
  case a.kind
  of uaAdd:
    var e = a.entry
    e.opacity = clampOpacity(e.opacity)
    if e.crs.isSome and e.crs.get.origin != coUser: e.crs = none(SourceCrs)
    if e.crs.isSome: e.crs.get.def = kept(e.crs.get.def)
    e.crsLater = if e.crs.isSome: e.crsLater else: @[]
    result = e.entryProblem
    if result.len > 0: discard
    elif list.findPicture(e) >= 0: result = e.key & " is under the map already"
    elif list.len >= MaxUnderlays:
      result = "at most " & $MaxUnderlays & " underlays go under the map"
    else: list.add e
  of uaRemove:
    let i = list.find(a.file)
    if i < 0: result = missing(a.file)
    else: list.delete i
  of uaShow:
    let i = list.find(a.showFile)
    if i < 0: result = missing(a.showFile)
    else: list[i].shown = a.shown
  of uaOpacity:
    let i = list.find(a.opacityFile)
    if i < 0: result = missing(a.opacityFile)
    elif a.opacity != a.opacity: result = "the opacity must be a number from 0 to 1"
    else: list[i].opacity = clampOpacity(a.opacity)
  of uaMoveUp:
    let i = list.find(a.file)
    if i < 0: result = missing(a.file)
    elif i == 0: result = a.file & " is the top underlay already"
    else: swap(list[i], list[i - 1])
  of uaMoveDown:
    let i = list.find(a.file)
    if i < 0: result = missing(a.file)
    elif i == list.high: result = a.file & " is the bottom underlay already"
    else: swap(list[i], list[i + 1])
  of uaSystem:
    let i = list.find(a.systemFile)
    if i < 0: result = missing(a.systemFile)
    else:
      let def = kept(a.def)
      result = systemProblem(def)
      if result.len == 0:
        list[i].crs = some(SourceCrs(def: def, origin: coUser))
        list[i].crsLater = @[]
  of uaClearSystem:
    let i = list.find(a.file)
    if i < 0: result = missing(a.file)
    else:
      list[i].crs = none(SourceCrs)
      list[i].crsLater = @[]
  of uaFind:
    let i = list.find(a.findFile)
    if i < 0: result = missing(a.findFile)
    else:
      var e = list[i]
      e.path = a.foundPath
      e.absolute = a.foundAbsolute
      e.identified = false
      e.size = 0
      e.modified = Time()
      e.quick = 0
      result = e.entryProblem
      if result.len == 0:
        for j, x in list:
          if j != i and x.samePicture(e):
            result = e.key & " is under the map already"
        if result.len == 0: list[i] = e
