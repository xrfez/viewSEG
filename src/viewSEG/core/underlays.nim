## The pictures a project keeps under the map, as plain data: what is remembered of each
## (a link to the file, never a copy; its identity, so a change is noticed; whether it is
## shown; its opacity; and the coordinate system only when the user chose it), and the
## changes a user or an agent can make to the list. `apply` is pure: it keeps the order
## (the first entry is the top picture) and says in a plain sentence why it refused.

import std/[options, times]
import crsdef

const
  MaxUnderlays* = 8 ## pictures a project keeps under the map, at most

type
  UnderlayEntry* = object
    ## One picture under the map.
    name*: string     ## what the list calls it; "" is the file's own name
    path*: string
      ## the file relative to the project folder ("/" between parts) when it is inside
      ## it, else ""
    absolute*: string ## where it was last found; the only path of a file outside the folder
    identified*: bool ## `size`, `modified` and `quick` were taken when it was added
    size*: int64
    modified*: Time
    quick*: uint64 ## hash of the first and last 64 KiB
    shown*: bool
    opacity*: float64 ## 0 (clear) to 1 (solid)
    crs*: Option[SourceCrs]
      ## the system the user chose for it; none is "as the file says". Never an assumed
      ## or a header's system: only `coUser` is kept.

  UnderlayActionKind* = enum
    uaAdd, uaRemove, uaShow, uaOpacity, uaMoveUp, uaMoveDown, uaSystem, uaClearSystem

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

func initUnderlayEntry*(path, absolute: string; name = ""): UnderlayEntry =
  ## A new picture, shown and solid, with no identity yet and no chosen system.
  UnderlayEntry(name: name, path: path, absolute: absolute, shown: true, opacity: 1.0)

func key*(e: UnderlayEntry): string =
  ## What names the entry in an action.
  if e.absolute.len > 0: e.absolute else: e.path

func clampOpacity*(x: float64): float64 =
  ## `x` held to 0..1; a NaN is solid.
  if x != x: 1.0
  elif x < 0.0: 0.0
  elif x > 1.0: 1.0
  else: x

func find*(list: openArray[UnderlayEntry]; key: string): int =
  ## The index of the entry named `key`, or -1.
  result = -1
  for i, e in list:
    if e.key == key:
      return i

func hasUserSystem(def: CrsDef): bool = def.code.len > 0 or def.wkt.len > 0

proc missing(key: string): string = "no picture " & key & " is under the map"

proc apply*(list: var seq[UnderlayEntry]; a: UnderlayAction): string =
  ## Makes the change `a` to `list`. Returns "" when done, else the sentence saying why
  ## nothing was changed.
  case a.kind
  of uaAdd:
    var e = a.entry
    e.opacity = clampOpacity(e.opacity)
    if e.key.len == 0: result = "a picture needs a file"
    elif list.find(e.key) >= 0: result = e.key & " is under the map already"
    elif list.len >= MaxUnderlays:
      result = "at most " & $MaxUnderlays & " pictures go under the map"
    else:
      if e.crs.isSome and e.crs.get.origin != coUser: e.crs = none(SourceCrs)
      list.add e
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
    elif i == 0: result = a.file & " is the top picture already"
    else: swap(list[i], list[i - 1])
  of uaMoveDown:
    let i = list.find(a.file)
    if i < 0: result = missing(a.file)
    elif i == list.high: result = a.file & " is the bottom picture already"
    else: swap(list[i], list[i + 1])
  of uaSystem:
    let i = list.find(a.systemFile)
    if i < 0: result = missing(a.systemFile)
    elif not a.def.hasUserSystem: result = "a coordinate system needs a code or a definition"
    else: list[i].crs = some(SourceCrs(def: a.def, origin: coUser))
  of uaClearSystem:
    let i = list.find(a.file)
    if i < 0: result = missing(a.file)
    else: list[i].crs = none(SourceCrs)
