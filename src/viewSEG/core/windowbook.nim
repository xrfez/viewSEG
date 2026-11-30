## The window book: job settings of the windows, kept in `layout.nif`
## beside the arrangement (docs/project.md). One object, one mutator.
## The Files window's sort order is the first setting.

import std/options
import nif

const
  WindowsBytes* = 64 * 1024
    ## a `(windows)` node larger than this is skipped; the arrangement still loads

type
  WindowId* = enum
    ## Which window a `ckWindows` command sets.
    widFiles = "files"

  FilesColumn* = enum
    ## A Files window column, as `layout.nif` names it. Not a `FileColumn`
    ## ordinal: the view owns those, and this module does not import it.
    fscName = "name"
    fscType = "type"
    fscSize = "size"
    fscModified = "modified"
    fscFolder = "folder"
    fscTrigger = "trigger"
    fscController = "controller"
    fscVibrator = "vibrator"
    fscLine = "line"
    fscStation = "station"
    fscShot = "shot"
    fscSweep = "sweep"
    fscLength = "length"
    fscState = "state"
    fscPair = "pair"
    fscForce = "force"
    fscThd = "thd"
    fscLimits = "limits"
    fscKind = "kind"
    fscTraces = "traces" ## the column the window titles "Order"

  FilesOrder* = object
    ## How the Files window is sorted. The default is by name, upwards.
    column*: FilesColumn = fscName
    descending*: bool

  FilesWindow* = object
    ## The Files window's settings.
    order*: FilesOrder

  WindowBook* = object
    ## Every window's settings. Missing from a layout: the defaults, unsaid.
    files*: FilesWindow

  WindowPatch* = object
    ## The settings a `ckWindows` command sets. The Files window's sort order.
    order*: FilesOrder

proc apply*(book: var WindowBook; id: WindowId; patch: WindowPatch) =
  ## The one way a window book changes: `id`'s settings become `patch`'s.
  case id
  of widFiles: book.files.order = patch.order

proc writeWindows*(w: var NifWriter; book: WindowBook) =
  ## `(windows (files (order column)))`, or `(order column down)` when
  ## descending. The default is written too, so a round trip compares equal.
  w.open("windows")
  w.open("files")
  w.open("order")
  w.ident($book.files.order.column)
  if book.files.order.descending: w.ident("down")
  w.close()
  w.close()
  w.close()

func writtenBytes(n: NifNode): int =
  ## The bytes `n` takes written back, without a document header.
  var w = initNifWriter(breakDepth = -1)
  let mark = w.text.len
  w.add n
  w.text.len - mark - 1

proc say(problems: var seq[string]; text: string) =
  if problems.len < WordedProblems: problems.add text
  else: problems.add ""

func filesColumn(word: string): Option[FilesColumn] =
  for c in FilesColumn:
    if $c == word: return some(c)

proc readOrder(n: NifNode; name: string; problems: var seq[string]): FilesOrder =
  ## `(order name)` or `(order name down)`. An unknown word is said once
  ## and ignored: no column yet, and the default stands; a column already
  ## read is kept.
  if n.kids.len == 0:
    say(problems, name & " line " & $n.line & ": (order) names no column; the default stands.")
    return
  var have = false
  var said = false
  for k in n.kids:
    if not have and k.kind == nkIdent and k.text != "down":
      let col = filesColumn(k.text)
      if col.isSome:
        result.column = col.get
        have = true
      elif not said:
        say(problems, name & " line " & $k.line & ": " & describe(k) &
          " is not a Files column; the default sort stands.")
        said = true
        return FilesOrder()
    elif have and k.kind == nkIdent and k.text == "down":
      result.descending = true
    elif not said:
      say(problems, name & " line " & $k.line & ": " & describe(k) &
        " in (order) is not a column or down; skipped.")
      said = true
  if not have: result = FilesOrder()

proc readFiles(n: NifNode; name: string; problems: var seq[string]): FilesWindow =
  var orderSet = false
  for c in n.kids:
    if c.isTree("order"):
      if orderSet:
        say(problems, name & " line " & $c.line &
          ": (order) is already set; the later one is skipped.")
      else:
        result.order = readOrder(c, name, problems)
        orderSet = true
    else:
      say(problems, name & " line " & $c.line & ": " & describe(c) &
        " in (files) is not known; skipped.")

proc readWindows*(n: NifNode; name: string; problems: var seq[string]): WindowBook =
  ## The window book in `(windows ...)`. A node over `WindowsBytes` is
  ## skipped, said once, and the default stands. A child this version does
  ## not know is said and left out, not written back.
  if writtenBytes(n) > WindowsBytes:
    say(problems, name & " line " & $n.line & ": (windows) is over 64 KiB; the Files " &
      "window starts in the default order.")
    return
  var filesSet = false
  for c in n.kids:
    if c.isTree("files"):
      if filesSet:
        say(problems, name & " line " & $c.line &
          ": (files) is already set; the later one is skipped.")
      else:
        result.files = readFiles(c, name, problems)
        filesSet = true
    else:
      say(problems, name & " line " & $c.line & ": " & describe(c) &
        " in (windows) is not known; skipped.")
