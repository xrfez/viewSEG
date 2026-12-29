## The window book: job settings of the windows, kept in `layout.nif`
## beside the arrangement (docs/project.md). One object, one mutator.
## The Files window's sort order, filter text and two drop-downs, the Records and Trace
## rules windows' sort orders, the Output window's write choices, the Slice dialog's
## choices and a map layer's size scale and show tick are the settings so far.

import std/[math, options]
import nif
from mapstate import MinLayerScale, MaxLayerScale, MaxMarksScale, validScale

const
  WindowsBytes* = 64 * 1024
    ## a `(windows)` node larger than this is skipped; the arrangement still loads
  FilterBytes* = 128
    ## the longest filter text a window keeps; a longer one is cut
  SliceNameBytes* = 255
    ## the longest file name the Slice dialog keeps; a longer one is cut
  MaxMapLayers* = 64
    ## layers the book keeps. A survey file has two roles, so 32 files; an entry is a
    ## path of at most `MapPathBytes` plus a few words, and 64 of those stay under
    ## `WindowsBytes`
  MapPathBytes* = 256
    ## the longest project-relative path a layer entry keeps

type
  WindowId* = enum
    ## Which window a `ckWindows` command sets.
    widFiles = "files"
    widRecords = "records"
    widRules = "rules"
    widOutput = "output"
    widSlice = "slice"
    widMap = "map"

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

  RecordsColumn* = enum
    ## A Records window column, as `layout.nif` names it, in the table's order.
    rscPlace = "place" ## the column the window titles "#"
    rscRecord = "record"
    rscEnsemble = "ensemble"
    rscSource = "source"
    rscReceiver = "receiver"
    rscSeismic = "seismic"
    rscAux = "aux"
    rscDead = "dead"
    rscMissing = "missing"

  RecordsOrder* = object
    ## How the Records window is sorted. The default is the file's own order
    ## (place), upwards.
    column*: RecordsColumn = rscPlace
    descending*: bool

  RulesColumn* = enum
    ## A Trace rules window column, as `layout.nif` names it, in the table's order.
    rucStation = "station"
    rucComponent = "component"
    rucRule = "rule"
    rucApplies = "applies"

  RulesOrder* = object
    ## How the Trace rules window is sorted. The default is by station, upwards.
    column*: RulesColumn = rucStation
    descending*: bool

  OutputKind* = enum
    ## The format the Output window writes, as `layout.nif` names it.
    okSegy = "segy"
    okSegd = "segd"

  OutputWindow* = object
    ## The Output window's write choices: the format, the name filter of its file list, and
    ## the ticks. The source, the destination, the files ticked, the revisions (the user's
    ## settings keep those) and the processing tick (off in every session, on purpose) are
    ## not here. A field is the way a choice departs from what a window that was never
    ## touched shows, so that a default-initialised book is that window; read the ticks
    ## through `reversals`, `dropKilled`, `ownFilters`, `shifts`, `sortOn` and `mirror`.
    format*: OutputKind
    filter*: string ## the file list's name filter, at most `FilterBytes` bytes; empty: none
    noReversals*: bool ## the reversals are not applied
    keepKilled*: bool ## the killed traces are written
    noOwnFilters*: bool ## the traces' own filters are not applied
    noShifts*: bool ## the shifts are not applied
    correlate*: bool ## write the correlated records
    noSort*: bool ## the plot's sort order is not used
    keepOwn*: bool ## keep the file's own positions
    noMirror*: bool ## the source's folders are not mirrored in the destination

  SliceAlignKind* = enum
    ## How the Slice dialog aligns a record's start to the samples, as `layout.nif` names it.
    sakNearest = "nearest"
    sakLinear = "linear"
    sakCubic = "cubic"
    sakSinc = "sinc"

  SliceFormatKind* = enum
    ## The format the Slice dialog writes, as `layout.nif` names it.
    sfkSegd = "segd"
    sfkSegy = "segy"

  SliceOrderKind* = enum
    ## The order of a sliced record's traces, as `layout.nif` names it.
    sokSource = "source"
    sokStation = "station"
    sokComponent = "component"

  SliceDialog* = object
    ## The Slice dialog's choices: the start, alignment, format, trace order, two SEG-Y
    ## header choices and the file name the user typed. The record length (the
    ## user's settings keep it), the correlated tick, the folders, the shots and every result
    ## are not here. A field is the way a choice departs from an untouched dialog, so that a
    ## default-initialised book is that dialog; read the header choices through `useText` and
    ## `useBinary`.
    startMs*: float64 ## Milliseconds from the shot. Negative starts before it.
    align*: SliceAlignKind
    format*: SliceFormatKind
    order*: SliceOrderKind
    noText*: bool ## the project's text header template is not used
    noBinary*: bool ## the project's binary header set is not used
    name*: string
      ## the file name the user typed, at most `SliceNameBytes` bytes, no folder; empty: the
      ## dialog proposes one

  MapBookRole* = enum
    ## A map layer's role, as `layout.nif` names it. Not a `PointRole` ordinal.
    mbrSource = "source"
    mbrReceiver = "receiver"

  MapBookKind* = enum
    ## A map layer's kind, as `layout.nif` names it. One word: a NIF tag cannot hold the
    ## space in "survey file" or "shot log". The highlight has no file and no size control,
    ## and is not here. The filters' marks have a size and no file.
    mbkSurvey = "survey"
    mbkTraces = "traces"
    mbkShotLog = "shotlog"
    mbkMarks = "marks"

  MapLayerEntry* = object
    ## One layer whose size or tick departs from untouched (scale 1, shown). The file is the
    ## project-relative token `placeOf` writes, "" for the marks. Read the size and the tick
    ## through `scaleOf` and `shown`.
    file*: string
    role*: MapBookRole
    kind*: MapBookKind
    scale: float32 = 1
    hidden: bool

  FilesWindow* = object
    ## The Files window's settings.
    order*: Option[FilesOrder] ## `none`: nothing was chosen, the table's own default stands
    filter*: string            ## the filter box's text, at most `FilterBytes` bytes; empty: none
    controller*: Option[int64]
      ## the Controller drop-down: only this serial's sweeps; `none`: all
    vibrator*: Option[int]     ## the Vibrator drop-down: only this vibrator ID's sweeps; `none`: all

  RecordsWindow* = object
    ## The Records window's settings.
    order*: Option[RecordsOrder] ## `none`: nothing was chosen, the table's own default stands

  RulesWindow* = object
    ## The Trace rules window's settings.
    order*: Option[RulesOrder] ## `none`: nothing was chosen, the table's own default stands

  WindowBook* = object
    ## Every window's settings. Missing from a layout: the defaults, unsaid.
    files*: FilesWindow
    records*: RecordsWindow
    rules*: RulesWindow
    output*: OutputWindow
    slice*: SliceDialog
    mapLayers*: seq[MapLayerEntry]
      ## layers whose size or tick departs from untouched; at most `MaxMapLayers`

  OutputPatch* = object
    ## The Output window's settings a `ckWindows` command sets; `none`: not given.
    format*: Option[OutputKind]
    filter*: Option[string] ## the name filter (cut at `FilterBytes`)
    reversals*, dropKilled*, ownFilters*, shifts*, correlate*, sortOn*, keepOwn*,
      mirror*: Option[bool]

  SlicePatch* = object
    ## The Slice dialog's settings a `ckWindows` command sets; `none`: not given.
    startMs*: Option[float64] ## Finite start relative to the shot in milliseconds.
    align*: Option[SliceAlignKind]
    format*: Option[SliceFormatKind]
    order*: Option[SliceOrderKind]
    useText*, useBinary*: Option[bool]
    name*: Option[string]
      ## the file name; one with a folder separator in it or over `SliceNameBytes` bytes is
      ## refused by the command (`sliceNameProblem`) and never taken or cut

  MapLayerPatch* = object
    ## One layer a `ckWindows` command sets. `scale` and `shown` `none`: not given, the book
    ## keeps its own. A file that is not a project-relative token is not taken; the marks
    ## (`mbkMarks`) name no file, are sources and take `scale` alone.
    file*: string
    role*: MapBookRole
    kind*: MapBookKind
    scale*: Option[float32]
    shown*: Option[bool]

  MapPatch* = object
    ## The map layers a `ckWindows` command sets. A layer not listed is not changed.
    layers*: seq[MapLayerPatch]

  WindowPatch* = object
    ## The settings a `ckWindows` command sets. A field that is `none` is not
    ## given: the book keeps its own. The Files window's sort order, filter,
    ## controller and vibrator, and the Records window's sort order
    ## (`recordsOrder`) and the Trace rules window's (`rulesOrder`), and the Output window's
    ## write choices (`output`), the Slice dialog's choices (`slice`) and the map layers'
    ## size and tick (`map`).
    order*: Option[FilesOrder]
    filter*: Option[string] ## the Files window's filter text (cut at `FilterBytes`)
    controller*: Option[int64] ## the Files window's controller serial; given below 0: all
    vibrator*: Option[int] ## the Files window's vibrator ID; given below 0: all
    recordsOrder*: Option[RecordsOrder] ## the Records window's sort order
    rulesOrder*: Option[RulesOrder] ## the Trace rules window's sort order
    output*: OutputPatch ## the Output window's write choices
    slice*: SlicePatch ## the Slice dialog's choices
    map*: MapPatch ## the map layers' size and tick

func cutBytes(text: string; limit: int): string =
  ## `text` cut to `limit` bytes, not through a UTF-8 character.
  if text.len <= limit: return text
  var n = limit
  while n > 0 and (ord(text[n]) and 0xC0) == 0x80: dec n
  text[0 ..< n]

func cutFilter*(text: string): string =
  ## `text` cut to `FilterBytes` bytes, not through a UTF-8 character.
  cutBytes(text, FilterBytes)

func cutName*(text: string): string =
  ## `text` cut to `SliceNameBytes` bytes, not through a UTF-8 character.
  cutBytes(text, SliceNameBytes)

func isFileName*(text: string): bool =
  ## Whether `text` is a name, not a path: no folder separator, either kind.
  '/' notin text and '\\' notin text

func sliceNameProblem*(text: string): string =
  ## Why `text` cannot be the Slice dialog's file name, in a sentence; "" when it can: a name
  ## holds no folder separator, `/` or `\` on every platform, and is at most `SliceNameBytes`
  ## bytes. A name is never cut to fit.
  if not text.isFileName:
    "The Slice file name holds a folder separator: it is a file name, not a path"
  elif text.len > SliceNameBytes:
    "The Slice file name is over " & $SliceNameBytes & " bytes"
  else: ""

func isMapToken*(text: string): bool =
  ## Whether `text` is a project-relative path the book keeps: no empty piece, no `.` or
  ## `..`, not absolute, no `\` and no `:`, at most `MapPathBytes` bytes. An outside path
  ## is not one, and is not stored.
  if text.len == 0 or text.len > MapPathBytes: return false
  if text[0] == '/' or '\\' in text or ':' in text: return false
  var n = 0
  var dots = true
  for c in text:
    if c == '/':
      if n == 0 or dots: return false
      n = 0
      dots = true
    else:
      if c != '.': dots = false
      inc n
  n > 0 and not dots

func scaleOf*(e: MapLayerEntry): float32 {.inline.} =
  ## The size scale of `e`'s items: 1 is the automatic size.
  e.scale

func shown*(e: MapLayerEntry): bool {.inline.} =
  ## Whether `e`'s own tick is on.
  not e.hidden

func mapAt*(book: WindowBook; file: string; role: MapBookRole; kind: MapBookKind): int =
  ## Where `book` keeps the layer `file`, `role` and `kind` name; -1 when it does not.
  result = -1
  for i, e in book.mapLayers:
    if e.file == file and e.role == role and e.kind == kind: return i

func named(file: string; role: MapBookRole; kind: MapBookKind): bool =
  ## Whether the book can keep an entry by this name.
  if kind == mbkMarks: file.len == 0 and role == mbrSource
  else: file.isMapToken

func maxScale(kind: MapBookKind): float32 =
  ## The largest size scale the book keeps for a layer of `kind`.
  if kind == mbkMarks: MaxMarksScale else: MaxLayerScale

func departs(e: MapLayerPatch): bool =
  (e.scale.isSome and e.scale.get != 1'f32) or (e.shown.isSome and not e.shown.get)

func mapLayersProblem*(book: WindowBook; patch: MapPatch): string =
  ## Why `patch` cannot be taken, in a sentence; "" when it can. A scale outside
  ## `MinLayerScale` .. `MaxLayerScale` (the marks: `MaxMarksScale`), one that is not a
  ## number, a layer given twice, an empty file, a path over `MapPathBytes` or a list that
  ## would pass `MaxMapLayers` refuses the whole command. A path that is not a
  ## project-relative token is not an error: it is left out, not stored.
  if patch.layers.len > MaxMapLayers:
    return "The map keeps at most " & $MaxMapLayers & " layers"
  var seen: seq[string] = @[]
  var adding = 0
  for e in patch.layers:
    if e.scale.isSome:
      let s = e.scale.get
      if s != s: return "The map layer's size scale is not a number"
      let largest = maxScale(e.kind)
      if not validScale(s, largest):
        return (if e.kind == mbkMarks: "The marks'" else: "The map layer's") &
          " size scale is outside " & $MinLayerScale & " to " & $largest
    if e.kind == mbkMarks:
      if not named(e.file, e.role, e.kind):
        return "The map's marks name no file and are sources"
      if e.shown.isSome and not e.shown.get:
        return "The map's marks are hidden by their filters, not by a tick"
    elif e.file.len == 0: return "The map layer names no file"
    if e.file.len > MapPathBytes:
      return "The map layer's file is over " & $MapPathBytes & " bytes"
    let id = e.file & "\0" & $e.role & "\0" & $e.kind
    if id in seen: return "The map layer is given twice"
    seen.add id
    if named(e.file, e.role, e.kind) and book.mapAt(e.file, e.role, e.kind) < 0 and e.departs:
      inc adding
  if book.mapLayers.len + adding > MaxMapLayers:
    return "The map keeps at most " & $MaxMapLayers & " layers"
  ""

func useText*(d: SliceDialog): bool {.inline.} = not d.noText
  ## Whether the project's text header template is used (on in an untouched dialog).
func useBinary*(d: SliceDialog): bool {.inline.} = not d.noBinary
  ## Whether the project's binary header set is used (on in an untouched dialog).

func reversals*(o: OutputWindow): bool {.inline.} = not o.noReversals
  ## Whether the reversals are applied (on in an untouched window).
func dropKilled*(o: OutputWindow): bool {.inline.} = not o.keepKilled
  ## Whether the killed traces are left out (on in an untouched window).
func ownFilters*(o: OutputWindow): bool {.inline.} = not o.noOwnFilters
  ## Whether the traces' own filters are applied (on in an untouched window).
func shifts*(o: OutputWindow): bool {.inline.} = not o.noShifts
  ## Whether the shifts are applied (on in an untouched window).
func sortOn*(o: OutputWindow): bool {.inline.} = not o.noSort
  ## Whether the plot's sort order is used (on in an untouched window).
func mirror*(o: OutputWindow): bool {.inline.} = not o.noMirror
  ## Whether the source's folders are mirrored in the destination (on in an untouched window).

func given(book: OutputWindow; asked: OutputPatch): OutputPatch =
  if asked.format.isSome: result.format = some(book.format)
  if asked.filter.isSome: result.filter = some(book.filter)
  if asked.reversals.isSome: result.reversals = some(book.reversals)
  if asked.dropKilled.isSome: result.dropKilled = some(book.dropKilled)
  if asked.ownFilters.isSome: result.ownFilters = some(book.ownFilters)
  if asked.shifts.isSome: result.shifts = some(book.shifts)
  if asked.correlate.isSome: result.correlate = some(book.correlate)
  if asked.sortOn.isSome: result.sortOn = some(book.sortOn)
  if asked.keepOwn.isSome: result.keepOwn = some(book.keepOwn)
  if asked.mirror.isSome: result.mirror = some(book.mirror)

proc apply(book: var OutputWindow; patch: OutputPatch) =
  if patch.format.isSome: book.format = patch.format.get
  if patch.filter.isSome: book.filter = cutFilter(patch.filter.get)
  if patch.reversals.isSome: book.noReversals = not patch.reversals.get
  if patch.dropKilled.isSome: book.keepKilled = not patch.dropKilled.get
  if patch.ownFilters.isSome: book.noOwnFilters = not patch.ownFilters.get
  if patch.shifts.isSome: book.noShifts = not patch.shifts.get
  if patch.correlate.isSome: book.correlate = patch.correlate.get
  if patch.sortOn.isSome: book.noSort = not patch.sortOn.get
  if patch.keepOwn.isSome: book.keepOwn = patch.keepOwn.get
  if patch.mirror.isSome: book.noMirror = not patch.mirror.get

func given(book: SliceDialog; asked: SlicePatch): SlicePatch =
  if asked.startMs.isSome: result.startMs = some(book.startMs)
  if asked.align.isSome: result.align = some(book.align)
  if asked.format.isSome: result.format = some(book.format)
  if asked.order.isSome: result.order = some(book.order)
  if asked.useText.isSome: result.useText = some(book.useText)
  if asked.useBinary.isSome: result.useBinary = some(book.useBinary)
  if asked.name.isSome: result.name = some(book.name)

proc apply(book: var SliceDialog; patch: SlicePatch) =
  if patch.startMs.isSome:
    let startMs = patch.startMs.get
    if startMs.classify notin {fcNan, fcInf, fcNegInf}: book.startMs = startMs
  if patch.align.isSome: book.align = patch.align.get
  if patch.format.isSome: book.format = patch.format.get
  if patch.order.isSome: book.order = patch.order.get
  if patch.useText.isSome: book.noText = not patch.useText.get
  if patch.useBinary.isSome: book.noBinary = not patch.useBinary.get
  if patch.name.isSome and patch.name.get.sliceNameProblem.len == 0:
    book.name = patch.name.get

func given(book: WindowBook; asked: MapPatch): MapPatch =
  for e in asked.layers:
    var g = MapLayerPatch(file: e.file, role: e.role, kind: e.kind)
    let at = book.mapAt(e.file, e.role, e.kind)
    if e.scale.isSome:
      g.scale = some(if at >= 0: book.mapLayers[at].scaleOf else: 1'f32)
    if e.shown.isSome:
      g.shown = some(if at >= 0: book.mapLayers[at].shown else: true)
    result.layers.add g

proc putMap(book: var WindowBook; e: MapLayerPatch) =
  if not named(e.file, e.role, e.kind): return
  let at = book.mapAt(e.file, e.role, e.kind)
  var scale = if at >= 0: book.mapLayers[at].scaleOf else: 1'f32
  var on = if at >= 0: book.mapLayers[at].shown else: true
  if e.scale.isSome: scale = e.scale.get
  if e.shown.isSome: on = e.shown.get
  if scale == 1'f32 and on:
    if at >= 0: book.mapLayers.delete(at)
  elif at >= 0:
    book.mapLayers[at].scale = scale
    book.mapLayers[at].hidden = not on
  elif book.mapLayers.len < MaxMapLayers:
    book.mapLayers.add MapLayerEntry(file: e.file, role: e.role, kind: e.kind, scale: scale,
      hidden: not on)

proc apply(book: var WindowBook; patch: MapPatch) =
  for e in patch.layers: book.putMap(e)

func given*(book: WindowBook; id: WindowId; asked: WindowPatch): WindowPatch =
  ## The patch holding `book`'s own value of every setting `asked` gives, and
  ## none of the others. A command object given in part is decoded onto it, so
  ## that only the fields given change.
  case id
  of widFiles:
    if asked.order.isSome: result.order = some(book.files.order.get(FilesOrder()))
    if asked.filter.isSome: result.filter = some(book.files.filter)
    if asked.controller.isSome: result.controller = some(book.files.controller.get(-1'i64))
    if asked.vibrator.isSome: result.vibrator = some(book.files.vibrator.get(-1))
  of widRecords:
    if asked.recordsOrder.isSome:
      result.recordsOrder = some(book.records.order.get(RecordsOrder()))
  of widRules:
    if asked.rulesOrder.isSome:
      result.rulesOrder = some(book.rules.order.get(RulesOrder()))
  of widOutput:
    result.output = book.output.given(asked.output)
  of widSlice:
    result.slice = book.slice.given(asked.slice)
  of widMap:
    result.map = book.given(asked.map)

proc apply*(book: var WindowBook; id: WindowId; patch: WindowPatch) =
  ## The one way a window book changes: the settings `patch` gives, of `id`,
  ## replace the book's; those it does not give stay.
  case id
  of widFiles:
    if patch.order.isSome: book.files.order = patch.order
    if patch.filter.isSome: book.files.filter = cutFilter(patch.filter.get)
    if patch.controller.isSome:
      book.files.controller = if patch.controller.get < 0: none(int64) else: patch.controller
    if patch.vibrator.isSome:
      book.files.vibrator = if patch.vibrator.get < 0: none(int) else: patch.vibrator
  of widRecords:
    if patch.recordsOrder.isSome: book.records.order = patch.recordsOrder
  of widRules:
    if patch.rulesOrder.isSome: book.rules.order = patch.rulesOrder
  of widOutput:
    book.output.apply(patch.output)
  of widSlice:
    book.slice.apply(patch.slice)
  of widMap:
    book.apply(patch.map)

type SliceKey = enum
  ## The Slice dialog's choices, as `(slice ...)` names them.
  slkStart = "startMs"
  slkAlign = "align"
  slkFormat = "format"
  slkOrder = "order"
  slkText = "text"
  slkBinary = "binary"
  slkName = "name"

type OutputTick = enum
  ## The Output window's ticks, as `(output ...)` names them.
  otReversals = "reversals"
  otKilled = "killed"
  otFilters = "filters"
  otShifts = "shifts"
  otCorrelate = "correlate"
  otSort = "sort"
  otKeepOwn = "keepOwn"
  otMirror = "mirror"

func tick(o: OutputWindow; t: OutputTick): bool =
  case t
  of otReversals: o.reversals
  of otKilled: o.dropKilled
  of otFilters: o.ownFilters
  of otShifts: o.shifts
  of otCorrelate: o.correlate
  of otSort: o.sortOn
  of otKeepOwn: o.keepOwn
  of otMirror: o.mirror

func setTick(o: var OutputWindow; t: OutputTick; on: bool) =
  case t
  of otReversals: o.noReversals = not on
  of otKilled: o.keepKilled = not on
  of otFilters: o.noOwnFilters = not on
  of otShifts: o.noShifts = not on
  of otCorrelate: o.correlate = on
  of otSort: o.noSort = not on
  of otKeepOwn: o.keepOwn = on
  of otMirror: o.noMirror = not on

proc writeWindows*(w: var NifWriter; book: WindowBook) =
  ## `(windows (files (order column) (filter "text") (controller 4321)
  ## (vibrator 12)) (records (order column)) (rules (order column)))`, or
  ## `(order column down)` when descending. An order is written only when one was chosen
  ## (Name upwards too); the filter only when it is not empty; a drop-down only when it
  ## names one (not "all"); `(records)` and `(rules)` only when their order was chosen.
  ## `(output (format segd) (filter "text") (reversals off) (killed off) (filters off)
  ## (shifts off) (correlate on) (sort off) (keepOwn on) (mirror off))` holds only what
  ## differs from the untouched window, and is left out when nothing does. So does
  ## `(slice (align linear) (format segy) (order station) (text off) (binary off)
  ## (name "file.sgy"))` for the Slice dialog. `(map (layer (file (path "survey/files/a.rps"))
  ## (role source) (kind survey) (scale 2.0) (shown off)))` holds a layer whose size or tick
  ## departs from untouched, named by the project-relative path and the role; a layer not
  ## loaded is kept, and `(map)` is left out when every layer is untouched.
  w.open("windows")
  w.open("files")
  if book.files.order.isSome:
    let order = book.files.order.get
    w.open("order")
    w.ident($order.column)
    if order.descending: w.ident("down")
    w.close()
  if book.files.filter.len > 0:
    w.open("filter")
    w.add cutFilter(book.files.filter)
    w.close()
  if book.files.controller.isSome:
    w.open("controller")
    w.add book.files.controller.get
    w.close()
  if book.files.vibrator.isSome:
    w.open("vibrator")
    w.add int64(book.files.vibrator.get)
    w.close()
  w.close()
  if book.records.order.isSome:
    let order = book.records.order.get
    w.open("records")
    w.open("order")
    w.ident($order.column)
    if order.descending: w.ident("down")
    w.close()
    w.close()
  if book.rules.order.isSome:
    let order = book.rules.order.get
    w.open("rules")
    w.open("order")
    w.ident($order.column)
    if order.descending: w.ident("down")
    w.close()
    w.close()
  if book.output != OutputWindow():
    let o = book.output
    w.open("output")
    if o.format != OutputWindow().format:
      w.open("format")
      w.ident($o.format)
      w.close()
    if o.filter.len > 0:
      w.open("filter")
      w.add cutFilter(o.filter)
      w.close()
    for t in OutputTick:
      if o.tick(t) != OutputWindow().tick(t):
        w.open($t)
        w.ident(if o.tick(t): "on" else: "off")
        w.close()
    w.close()
  if book.slice != SliceDialog():
    let d = book.slice
    w.open("slice")
    if d.startMs != 0:
      w.open("startMs")
      w.add d.startMs
      w.close()
    if d.align != SliceDialog().align:
      w.open("align")
      w.ident($d.align)
      w.close()
    if d.format != SliceDialog().format:
      w.open("format")
      w.ident($d.format)
      w.close()
    if d.order != SliceDialog().order:
      w.open("order")
      w.ident($d.order)
      w.close()
    if d.noText:
      w.open("text")
      w.ident("off")
      w.close()
    if d.noBinary:
      w.open("binary")
      w.ident("off")
      w.close()
    if d.name.len > 0:
      w.open("name")
      w.add cutName(d.name)
      w.close()
    w.close()
  if book.mapLayers.len > 0:
    w.open("map")
    for e in book.mapLayers:
      if e.scaleOf == 1'f32 and e.shown: continue
      w.open("layer")
      if e.kind != mbkMarks:
        w.open("file")
        w.open("path")
        w.add e.file
        w.close()
        w.close()
      w.open("role")
      w.ident($e.role)
      w.close()
      w.open("kind")
      w.ident($e.kind)
      w.close()
      if e.scaleOf != 1'f32:
        w.open("scale")
        w.add float64(e.scaleOf)
        w.close()
      if not e.shown:
        w.open("shown")
        w.ident("off")
        w.close()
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

func columnNamed[C: enum](word: string): Option[C] =
  for c in C:
    if $c == word: return some(c)

proc readOrder[O: FilesOrder | RecordsOrder | RulesOrder](n: NifNode; name, what: string;
    problems: var seq[string]): Option[O] =
  ## `(order name)` or `(order name down)` of the window `what`. An unknown word is
  ## said once and ignored: no column yet, and nothing is chosen; a column already
  ## read is kept.
  var order = O()
  if n.kids.len == 0:
    say(problems, name & " line " & $n.line & ": (order) names no column; nothing is chosen.")
    return
  var have = false
  var said = false
  for k in n.kids:
    if not have and k.kind == nkIdent and k.text != "down":
      let col = columnNamed[typeof(order.column)](k.text)
      if col.isSome:
        order.column = col.get
        have = true
      elif not said:
        say(problems, name & " line " & $k.line & ": " & describe(k) &
          " is not a " & what & " column; the default sort stands.")
        said = true
        return none(O)
    elif have and k.kind == nkIdent and k.text == "down":
      order.descending = true
    elif not said:
      say(problems, name & " line " & $k.line & ": " & describe(k) &
        " in (order) is not a column or down; skipped.")
      said = true
  if have: result = some(order)

proc readFilter(n: NifNode; name: string; problems: var seq[string]): string =
  ## `(filter "text")`. Over `FilterBytes` it is cut, said once; not one
  ## string it is said and left empty.
  if n.kids.len != 1 or n.kids[0].kind != nkString:
    say(problems, name & " line " & $n.line & ": (filter) is not one string; skipped.")
    return
  result = cutFilter(n.kids[0].text)
  if result.len < n.kids[0].text.len:
    say(problems, name & " line " & $n.line & ": the filter is over " & $FilterBytes &
      " characters; it was cut.")

proc readChoice(n: NifNode; name: string; problems: var seq[string]): Option[int64] =
  ## `(controller 4321)` or `(vibrator 12)`: one whole number, 0 or more. Anything else
  ## is said and left out: "all" stands.
  if n.kids.len != 1 or n.kids[0].kind != nkInt or n.kids[0].intVal < 0:
    say(problems, name & " line " & $n.line & ": (" & n.tag &
      ") is not one number of 0 or more; skipped.")
    return
  result = some(n.kids[0].intVal)

proc readFiles(n: NifNode; name: string; problems: var seq[string]): FilesWindow =
  var orderSet = false
  var filterSet = false
  var controllerSet = false
  var vibratorSet = false
  for c in n.kids:
    if c.isTree("order"):
      if orderSet:
        say(problems, name & " line " & $c.line &
          ": (order) is already set; the later one is skipped.")
      else:
        result.order = readOrder[FilesOrder](c, name, "Files", problems)
        orderSet = true
    elif c.isTree("filter"):
      if filterSet:
        say(problems, name & " line " & $c.line &
          ": (filter) is already set; the later one is skipped.")
      else:
        result.filter = readFilter(c, name, problems)
        filterSet = true
    elif c.isTree("controller"):
      if controllerSet:
        say(problems, name & " line " & $c.line &
          ": (controller) is already set; the later one is skipped.")
      else:
        result.controller = readChoice(c, name, problems)
        controllerSet = true
    elif c.isTree("vibrator"):
      if vibratorSet:
        say(problems, name & " line " & $c.line &
          ": (vibrator) is already set; the later one is skipped.")
      else:
        let choice = readChoice(c, name, problems)
        if choice.isSome: result.vibrator = some(int(choice.get))
        vibratorSet = true
    else:
      say(problems, name & " line " & $c.line & ": " & describe(c) &
        " in (files) is not known; skipped.")

proc readRecords(n: NifNode; name: string; problems: var seq[string]): RecordsWindow =
  var orderSet = false
  for c in n.kids:
    if c.isTree("order"):
      if orderSet:
        say(problems, name & " line " & $c.line &
          ": (order) is already set; the later one is skipped.")
      else:
        result.order = readOrder[RecordsOrder](c, name, "Records", problems)
        orderSet = true
    else:
      say(problems, name & " line " & $c.line & ": " & describe(c) &
        " in (records) is not known; skipped.")

proc readRules(n: NifNode; name: string; problems: var seq[string]): RulesWindow =
  var orderSet = false
  for c in n.kids:
    if c.isTree("order"):
      if orderSet:
        say(problems, name & " line " & $c.line &
          ": (order) is already set; the later one is skipped.")
      else:
        result.order = readOrder[RulesOrder](c, name, "Trace rules", problems)
        orderSet = true
    else:
      say(problems, name & " line " & $c.line & ": " & describe(c) &
        " in (rules) is not known; skipped.")

proc readOutput(n: NifNode; name: string; problems: var seq[string]): OutputWindow =
  var formatSet = false
  var filterSet = false
  var ticksSet: set[OutputTick]
  for c in n.kids:
    if c.isTree("format"):
      if formatSet:
        say(problems, name & " line " & $c.line &
          ": (format) is already set; the later one is skipped.")
      else:
        formatSet = true
        let word = if c.kids.len == 1 and c.kids[0].kind == nkIdent: c.kids[0].text else: ""
        let kind = columnNamed[OutputKind](word)
        if kind.isSome: result.format = kind.get
        else:
          say(problems, name & " line " & $c.line &
            ": (format) is not segy or segd; SEG-Y stands.")
    elif c.isTree("filter"):
      if filterSet:
        say(problems, name & " line " & $c.line &
          ": (filter) is already set; the later one is skipped.")
      else:
        result.filter = readFilter(c, name, problems)
        filterSet = true
    else:
      let found = if c.kind == nkTree: columnNamed[OutputTick](c.tag) else: none(OutputTick)
      if found.isNone:
        say(problems, name & " line " & $c.line & ": " & describe(c) &
          " in (output) is not known; skipped.")
      elif found.get in ticksSet:
        say(problems, name & " line " & $c.line & ": (" & c.tag &
          ") is already set; the later one is skipped.")
      else:
        ticksSet.incl found.get
        let word = if c.kids.len == 1 and c.kids[0].kind == nkIdent: c.kids[0].text else: ""
        if word == "on" or word == "off":
          result.setTick(found.get, word == "on")
        else:
          say(problems, name & " line " & $c.line & ": (" & c.tag &
            ") is not on or off; the default stands.")

proc readSlice(n: NifNode; name: string; problems: var seq[string]): SliceDialog =
  var seen: set[SliceKey]
  for c in n.kids:
    let key = if c.kind == nkTree: columnNamed[SliceKey](c.tag) else: none(SliceKey)
    if key.isNone:
      say(problems, name & " line " & $c.line & ": " & describe(c) &
        " in (slice) is not known; skipped.")
    elif key.get in seen:
      say(problems, name & " line " & $c.line & ": (" & c.tag &
        ") is already set; the later one is skipped.")
    else:
      seen.incl key.get
      let word = if c.kids.len == 1 and c.kids[0].kind == nkIdent: c.kids[0].text else: ""
      case key.get
      of slkStart:
        let value = if c.kids.len == 1: c.kids[0] else: NifNode()
        case value.kind
        of nkFloat: result.startMs = value.floatVal
        of nkInt: result.startMs = float64(value.intVal)
        else:
          say(problems, name & " line " & $c.line & ": (startMs) needs one number; skipped.")
      of slkAlign:
        let v = columnNamed[SliceAlignKind](word)
        if v.isSome: result.align = v.get
        else:
          say(problems, name & " line " & $c.line &
            ": (align) is not nearest, linear, cubic or sinc; nearest stands.")
      of slkFormat:
        let v = columnNamed[SliceFormatKind](word)
        if v.isSome: result.format = v.get
        else:
          say(problems, name & " line " & $c.line &
            ": (format) is not segd or segy; SEG-D stands.")
      of slkOrder:
        let v = columnNamed[SliceOrderKind](word)
        if v.isSome: result.order = v.get
        else:
          say(problems, name & " line " & $c.line &
            ": (order) is not source, station or component; source stands.")
      of slkText, slkBinary:
        if word == "on" or word == "off":
          if key.get == slkText: result.noText = word == "off"
          else: result.noBinary = word == "off"
        else:
          say(problems, name & " line " & $c.line & ": (" & c.tag &
            ") is not on or off; the default stands.")
      of slkName:
        if c.kids.len != 1 or c.kids[0].kind != nkString:
          say(problems, name & " line " & $c.line & ": (name) is not one string; skipped.")
        elif not c.kids[0].text.isFileName:
          say(problems, name & " line " & $c.line &
            ": (name) holds a folder, not a file name; skipped.")
        else:
          result.name = cutName(c.kids[0].text)
          if result.name.len < c.kids[0].text.len:
            say(problems, name & " line " & $c.line & ": the name is over " &
              $SliceNameBytes & " bytes; it was cut.")

proc readMapPath(n: NifNode; name: string; problems: var seq[string]): string =
  ## `(file (path "survey/files/a.rps"))`. An absolute child is ignored: the book keeps the
  ## relative token. Anything else is said and left out.
  for c in n.kids:
    if c.isTree("path"):
      if result.len > 0:
        say(problems, name & " line " & $c.line &
          ": (path) is already set; the later one is skipped.")
      elif c.kids.len == 1 and c.kids[0].kind == nkString:
        result = c.kids[0].text
      else:
        say(problems, name & " line " & $c.line & ": (path) is not one string; skipped.")
    elif c.isTree("absolute"):
      discard
    else:
      say(problems, name & " line " & $c.line & ": " & describe(c) &
        " in (file) is not known; skipped.")

proc readMapWord[E: enum](n: NifNode): string =
  if n.kids.len == 1 and n.kids[0].kind == nkIdent: n.kids[0].text else: ""

proc readMapScale(n: NifNode; largest: float32): tuple[ok: bool; scale: float32] =
  if n.kids.len != 1: return
  let k = n.kids[0]
  var x = 0.0
  if k.kind == nkFloat: x = k.floatVal
  elif k.kind == nkInt: x = float64(k.intVal)
  else: return
  let s = float32(x)
  if s != s or not validScale(s, largest): return
  (true, s)

proc readMap(n: NifNode; name: string; problems: var seq[string]): seq[MapLayerEntry] =
  ## `(map (layer ...))`. A second entry for one layer is refused in words and skipped, and
  ## so is one past `MaxMapLayers`, a scale out of its kind's range, a path that is not a
  ## project-relative token, or marks with a file or as receivers. Marks said to be hidden
  ## keep their size and lose the tick, in words. A layer not loaded is kept. An unknown
  ## child is said and skipped.
  for c in n.kids:
    if not c.isTree("layer"):
      say(problems, name & " line " & $c.line & ": " & describe(c) &
        " in (map) is not known; skipped.")
      continue
    var file = ""
    var role = mbrSource
    var kind = mbkSurvey
    var scale = 1'f32
    var on = true
    var haveFile, haveRole, haveKind, bad = false
    for k in c.kids:
      if k.isTree("file"):
        if haveFile:
          say(problems, name & " line " & $k.line &
            ": (file) is already set; the later one is skipped.")
        else:
          haveFile = true
          file = readMapPath(k, name, problems)
      elif k.isTree("role"):
        if haveRole:
          say(problems, name & " line " & $k.line &
            ": (role) is already set; the later one is skipped.")
        else:
          haveRole = true
          let v = columnNamed[MapBookRole](readMapWord[MapBookRole](k))
          if v.isSome: role = v.get
          else:
            bad = true
            say(problems, name & " line " & $k.line &
              ": (role) is not source or receiver; skipped.")
      elif k.isTree("kind"):
        if haveKind:
          say(problems, name & " line " & $k.line &
            ": (kind) is already set; the later one is skipped.")
        else:
          haveKind = true
          let v = columnNamed[MapBookKind](readMapWord[MapBookKind](k))
          if v.isSome: kind = v.get
          else:
            bad = true
            say(problems, name & " line " & $k.line &
              ": (kind) is not survey, traces, shotlog or marks; skipped.")
      elif k.isTree("scale"):
        discard # the kind sets its largest: read below
      elif k.isTree("shown"):
        let word = readMapWord[MapBookRole](k)
        if word == "on" or word == "off": on = word == "on"
        else:
          bad = true
          say(problems, name & " line " & $k.line &
            ": (shown) is not on or off; skipped.")
      else:
        say(problems, name & " line " & $k.line & ": " & describe(k) &
          " in (layer) is not known; skipped.")
    let largest = maxScale(kind)
    for k in c.kids:
      if k.isTree("scale"):
        let got = readMapScale(k, largest)
        if got.ok: scale = got.scale
        else:
          bad = true
          say(problems, name & " line " & $k.line &
            ": (scale) is not a size from " & $MinLayerScale & " to " & $largest &
            "; skipped.")
    if bad: continue
    if kind == mbkMarks and not on:
      on = true
      say(problems, name & " line " & $c.line &
        ": the marks have no tick, their filters show and hide them; (shown off) is skipped.")
    if not haveRole or not haveKind or not (haveFile or kind == mbkMarks):
      say(problems, name & " line " & $c.line &
        ": (layer) names no file, role and kind; skipped.")
    elif not named(file, role, kind):
      say(problems, name & " line " & $c.line &
        (if kind == mbkMarks: ": the marks name no file and are sources; skipped."
        else: ": (file) is not a project-relative path; skipped."))
    elif scale == 1'f32 and on:
      discard
    elif result.len >= MaxMapLayers:
      say(problems, name & " line " & $c.line & ": The map keeps at most " & $MaxMapLayers &
        " layers; the later one is skipped.")
    else:
      var twice = false
      for e in result:
        if e.file == file and e.role == role and e.kind == kind: twice = true
      if twice:
        say(problems, name & " line " & $c.line &
          ": The map layer is given twice; the later one is skipped.")
      else:
        result.add MapLayerEntry(file: file, role: role, kind: kind, scale: scale,
          hidden: not on)

proc readWindows*(n: NifNode; name: string; problems: var seq[string]): WindowBook =
  ## The window book in `(windows ...)`. A node over `WindowsBytes` is
  ## skipped, said once, and the default stands. A child this version does
  ## not know is said and left out, not written back.
  if writtenBytes(n) > WindowsBytes:
    say(problems, name & " line " & $n.line & ": (windows) is over 64 KiB; the Files " &
      "window starts in the default order.")
    return
  var filesSet = false
  var recordsSet = false
  var rulesSet = false
  var outputSet = false
  var sliceSet = false
  var mapSet = false
  for c in n.kids:
    if c.isTree("files"):
      if filesSet:
        say(problems, name & " line " & $c.line &
          ": (files) is already set; the later one is skipped.")
      else:
        result.files = readFiles(c, name, problems)
        filesSet = true
    elif c.isTree("records"):
      if recordsSet:
        say(problems, name & " line " & $c.line &
          ": (records) is already set; the later one is skipped.")
      else:
        result.records = readRecords(c, name, problems)
        recordsSet = true
    elif c.isTree("rules"):
      if rulesSet:
        say(problems, name & " line " & $c.line &
          ": (rules) is already set; the later one is skipped.")
      else:
        result.rules = readRules(c, name, problems)
        rulesSet = true
    elif c.isTree("output"):
      if outputSet:
        say(problems, name & " line " & $c.line &
          ": (output) is already set; the later one is skipped.")
      else:
        result.output = readOutput(c, name, problems)
        outputSet = true
    elif c.isTree("slice"):
      if sliceSet:
        say(problems, name & " line " & $c.line &
          ": (slice) is already set; the later one is skipped.")
      else:
        result.slice = readSlice(c, name, problems)
        sliceSet = true
    elif c.isTree("map"):
      if mapSet:
        say(problems, name & " line " & $c.line &
          ": (map) is already set; the later one is skipped.")
      else:
        result.mapLayers = readMap(c, name, problems)
        mapSet = true
    else:
      say(problems, name & " line " & $c.line & ": " & describe(c) &
        " in (windows) is not known; skipped.")
