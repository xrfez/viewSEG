## Draw the map's point menu and the hover information box beside it.

import std/[options, strutils]
import imguin/cimgui
import ../../core/[geometry, receivergather, state]
import ../../view/[maplayers, theme]
import explainmenu, mapoutput, marks, style

const
  menuId = "##mapmenu"
  menuShots = 20 ## files that hold a source's shot named one by one in its menu

type
  MapMenuUi* = object  ## Holds the right-click target, cursor and popup geometry.
    menuPoints: seq[PointRef]
    menuTitle: string
    menuShows: bool    # the menu's point shows its record on a click
    menuSelect: string # its select item's words, as drawn last
    menuCursor: string # the status bar's coordinates when it opened, held while it is open
    menuAt: ImVec2_c   # where the pointer was then
    menuRect: Rect     # where the menu was drawn last frame, ImGui's coordinates

func menuTitle*(p: MapMenuUi): lent string {.inline.} =
  ## Borrows the title captured when the menu last opened.
  p.menuTitle

func menuSelect*(p: MapMenuUi): lent string {.inline.} =
  ## Borrows the select item's label as last drawn.
  p.menuSelect

func menuPoints*(p: MapMenuUi): lent seq[PointRef] {.inline.} =
  ## Borrows the points held at the right-click position.
  p.menuPoints

func menuCursor*(p: MapMenuUi): lent string {.inline.} =
  ## Borrows the coordinates held in the status bar while the menu is open.
  p.menuCursor

proc menuOpen*(): bool {.inline.} =
  ## Returns whether the map's right-click popup is open.
  igIsPopupOpen_Str(menuId, 0)

proc captureMenu*(p: var MapMenuUi; st: AppState; under: seq[PointRef];
    info: seq[PointInfo]; cursor: string) =
  ## Captures the right-click target and its labels before the pointer moves into the menu.
  p.menuPoints = under
  p.menuTitle = if under.len > 0: info[0].title else: "No point here"
  p.menuShows = under.len > 0 and st.opensRecord(under[0])
  p.menuCursor = cursor
  p.menuAt = igGetIO_Nil().MousePos

func receiverStationOf(sv: Survey; points: openArray[PointRef]): Option[Station] =
  ## The station of the first receiver point of `points` that has one.
  result = none(Station)
  for p in points:
    let i = sv.find(p.layer)
    if result.isNone and p.role == prReceiver and i >= 0 and
        p.point in 0 ..< sv.layers[i].points[prReceiver].station.len:
      let s = sv.layers[i].points[prReceiver].station[p.point]
      if s.known: result = some(s)

func roleWord*(r: PointRole): string =
  ## Returns the plural role name used by the layer labels and point menu.
  if r == prSource: "sources" else: "receivers"

func overlaps(a, b: Rect): bool =
  a.pos.x < b.pos.x + b.size.x and b.pos.x < a.pos.x + a.size.x and
    a.pos.y < b.pos.y + b.size.y and b.pos.y < a.pos.y + a.size.y

proc textWidth(text: string): float32 =
  igCalcTextSize(text.cstring, nil, false, -1).x

proc wrapped(text: string; width: float32): seq[string] =
  ## `text` broken at its spaces into lines no wider than `width` (a word wider
  ## than that is broken between letters).
  var line = ""
  for word in text.split(' '):
    let joined = if line.len == 0: word else: line & " " & word
    if line.len == 0 or joined.textWidth <= width:
      line = joined
    else:
      result.add line
      line = word
    while line.textWidth > width and line.len > 1:
      var n = line.len - 1
      while n > 1 and line[0 ..< n].textWidth > width: dec n
      result.add line[0 ..< n]
      line = line[n .. ^1]
  result.add line

proc drawInfoBox(info: openArray[PointInfo]; at: ImVec2_c; plotPos, plotSize: ImVec2_c;
    t: Theme; marks: var Marks; menu = Rect()) =
  ## What the map says of the points under the pointer, in a box beside the
  ## pointer, kept inside the plot (drawn in the window, not as a window of
  ## its own: a tooltip past the main window's edge would become a window of
  ## its own and take the keyboard focus from the map). With the right-click
  ## `menu` open (its area, not empty), on a side of the pointer where the
  ## menu does not cover it, if the plot has room there, else anywhere in the
  ## window (drawn over what lies beside the map).
  var all: seq[(string, bool)] # text, a title
  for i in info.merged:
    if i.title.len > 0: all.add (i.title, true)
    for l in i.lines: all.add (l, false)
  let pad = igGetStyle().WindowPadding
  let lineH = igGetTextLineHeightWithSpacing()
  type Box = object
    rows: seq[(string, bool)]
    size, lo: ImVec2_c
    clear: bool ## inside the bounds and not covering the pointer
  proc layout(bpos, bsize: ImVec2_c): Box =
    # lines wider than the bounds are broken at their spaces
    let room = max(bsize.x - 2 * pad.x - 2, 1'f32)
    var w = 0'f32
    for (text, title) in all:
      for part in text.wrapped(room):
        result.rows.add (part, title)
        w = max(w, part.textWidth)
    result.size = ImVec2_c(x: w + 2 * pad.x, y: float32(result.rows.len) * lineH + 2 * pad.y -
      igGetStyle().ItemSpacing.y)
    let size = result.size
    var lo = ImVec2_c(x: at.x + 18, y: at.y + 18)
    if lo.x + size.x > bpos.x + bsize.x: lo.x = at.x - 18 - size.x
    if lo.y + size.y > bpos.y + bsize.y: lo.y = at.y - 18 - size.y
    lo = ImVec2_c(x: max(lo.x, bpos.x), y: max(lo.y, bpos.y))
    let covers = at.x >= lo.x and at.x <= lo.x + size.x and at.y >= lo.y and
      at.y <= lo.y + size.y
    if covers:
      # a box as wide as a narrow bounds would cover the pointer: above or below it
      let x = clamp(at.x - size.x / 2, bpos.x, max(bpos.x, bpos.x + bsize.x - size.x))
      if at.y + 18 + size.y <= bpos.y + bsize.y: lo = ImVec2_c(x: x, y: at.y + 18)
      elif at.y - 18 - size.y >= bpos.y: lo = ImVec2_c(x: x, y: at.y - 18 - size.y)
    result.lo = lo
    result.clear = lo.x >= bpos.x and lo.y >= bpos.y and lo.x + size.x <= bpos.x + bsize.x and
      lo.y + size.y <= bpos.y + bsize.y and not (at.x >= lo.x and at.x <= lo.x + size.x and
      at.y >= lo.y and at.y <= lo.y + size.y)
  var box = layout(plotPos, plotSize)
  var dl = igGetWindowDrawList()
  if not box.clear and menu.size.x <= 0:
    # A plot too small for it (a map docked narrow): over what lies beside the
    # map, kept inside the window.
    let vp = igGetMainViewport()
    let other = layout(vp.Pos, vp.Size)
    if other.clear:
      box = other
      dl = igGetForegroundDrawList_ViewportPtr(vp)
  let (rows, size) = (box.rows, box.size)
  var lo = box.lo
  if menu.size.x > 0:
    # Beside the pointer, beside the menu, or above or below it, kept inside
    # the plot (a box wider than the plot from its left edge, cut there); when
    # no place in the plot fits, the same places inside the window.
    let plot = Rect(pos: vec2(plotPos.x, plotPos.y), size: vec2(plotSize.x, plotSize.y))
    let vp = igGetMainViewport()
    let window = Rect(pos: vec2(vp.Pos.x, vp.Pos.y), size: vec2(vp.Size.x, vp.Size.y))
    var placed = false
    for (bounds, inPlot) in [(plot, true), (window, false)]:
      let right = max(bounds.pos.x, bounds.pos.x + bounds.size.x - size.x)
      for c in [vec2(at.x + 18, at.y + 18), vec2(at.x - 18 - size.x, at.y + 18),
          vec2(at.x + 18, at.y - 18 - size.y), vec2(at.x - 18 - size.x, at.y - 18 - size.y),
          vec2(menu.pos.x - 8 - size.x, menu.pos.y),
          vec2(menu.pos.x + menu.size.x + 8, menu.pos.y),
          vec2(at.x - size.x / 2, menu.pos.y + menu.size.y + 8),
          vec2(at.x - size.x / 2, menu.pos.y - 8 - size.y)]:
        let r = Rect(pos: vec2(clamp(c.x, bounds.pos.x, right), c.y), size: vec2(size.x, size.y))
        if not placed and r.pos.y >= bounds.pos.y and
            r.pos.y + r.size.y <= bounds.pos.y + bounds.size.y and not r.overlaps(menu):
          lo = ImVec2_c(x: r.pos.x, y: r.pos.y)
          placed = true
          if not inPlot:
            dl = igGetForegroundDrawList_ViewportPtr(vp)
  let hi = ImVec2_c(x: lo.x + size.x, y: lo.y + size.y)
  ImDrawList_AddRectFilled(dl, lo, hi, u32(t.roles[rlPopup]), igGetStyle().PopupRounding, 0)
  ImDrawList_AddRect(dl, lo, hi, u32(t.roles[rlBorder]), igGetStyle().PopupRounding, 1, 0)
  var y = lo.y + pad.y
  for (text, title) in rows:
    ImDrawList_AddText_Vec2(dl, ImVec2_c(x: lo.x + pad.x, y: y),
      u32(if title: t.roles[rlAccent] else: t.roles[rlText]), text.cstring, nil)
    y += lineH
  marks.markRect("map.info", lo, hi)

proc drawMenu(p: var MapMenuUi; st: AppState; marks: var Marks; res: var MapOutput) =
  ## The right-click menu: only what acts on the point under the pointer.
  p.menuRect = Rect()
  if igBeginPopup(menuId, 0):
    marks.markWindow("map menu")
    let (at, size) = (igGetWindowPos(), igGetWindowSize())
    p.menuRect = Rect(pos: vec2(at.x, at.y), size: vec2(size.x, size.y))
    if p.menuPoints.len == 0:
      igTextDisabled("No point here")
    else:
      igTextDisabled("%s", p.menuTitle.cstring)
      igSeparator()
      let traces = st.survey.tracesAt(p.menuPoints).len # each once, as selected
      let selected = p.menuPoints[0].key in st.selection.pointKeys
      var places: seq[ShotPlace] # the listed files that hold a source's shot
      for point in p.menuPoints:
        if places.len == 0: places = st.shots.shotsAt(point)
      if p.menuShows and traces > 0:
        if igMenuItem_Bool("Show its record", "Click", false, true):
          res.commands.add Command(kind: ckShowPoints, points: p.menuPoints)
        marks.mark("map menu.show")
        tip("Show the record this point belongs to (Click)")
      # Each listed file that holds the shot; a click shows the first when no
      # open file has its traces.
      for k in 0 ..< min(places.len, menuShots):
        let label = "Show " & places[k].shotName & "##shot" & $k
        let key: cstring = if k == 0 and traces == 0: "Click" else: nil
        if igMenuItem_Bool(label.cstring, key, false, true):
          res.commands.add Command(kind: ckShowPoints, points: p.menuPoints,
            shotPath: places[k].path)
        marks.mark(if k == 0 and traces == 0: "map menu.show" else: "map menu.shot " & $k)
        tip("Show this file's record of the shot")
      if places.len > menuShots:
        igTextDisabled("%s", ("... and " & $(places.len - menuShots) & " more").cstring)
      let gatherAt = receiverStationOf(st.survey, p.menuPoints)
      if p.menuPoints[0].role == prReceiver:
        if igMenuItem_Bool("Show this receiver across the listed files", nil, false,
            gatherAt.isSome):
          res.commands.add Command(kind: ckReceiverGather, gatherLine: gatherAt.get.line,
            gatherPoint: gatherAt.get.point, gatherComponent: AnyComponent)
        marks.mark("map menu.gather")
        tip(if gatherAt.isSome: "Collects this receiver's trace, of any component, " &
            "from every seismic file the Files window lists into a temporary, read-only view."
          else: "This receiver has no station (its line or point is not known).")
      let what = if traces == 0: "Select it"
                 elif traces == 1: "Select it and its trace"
                 else: "Select it and its " & $traces & " traces"
      let key: cstring = if p.menuShows: nil else: "Click"
      p.menuSelect = what
      if igMenuItem_Bool(what.cstring, key, false, true):
        res.commands.add Command(kind: ckSelectPoints, points: p.menuPoints,
          pointMode: smReplace)
      marks.mark("map menu.select")
      tip("Select this point, and its traces in the plot when it has them")
      let toggle = if selected: "Take it out of the selection" else: "Add it to the selection"
      if igMenuItem_Bool(toggle.cstring, "Ctrl+Click", false, true):
        res.commands.add Command(kind: ckSelectPoints, points: p.menuPoints,
          pointMode: (if selected: smRemove else: smAdd))
      marks.mark("map menu.add")
      tip(if selected: "Take this point out of the selection (Ctrl+Click)"
          else: "Add this point to the selection (Ctrl+Click)")
      igSeparator()
      let i = st.survey.find(p.menuPoints[0].layer)
      if i >= 0:
        let key = st.survey.layers[i].keyOf(p.menuPoints[0].role)
        let name = roleWord(p.menuPoints[0].role) & " of " & st.survey.layers[i].name
        if igMenuItem_Bool(("Hide the " & name).cstring, nil, false, true):
          res.commands.add Command(kind: ckMapLayer, mapLayer: key, shown: false)
        marks.mark("map menu.hide")
        tip("Hide this layer (show it again from Layers)")
    explainEntry("map.explain", marks)
    igEndPopup()

proc addNearInfo*(info: var seq[PointInfo]; near: seq[(MapFilter, int)]; said: seq[string]) =
  ## Adds a summary when the marks under the pointer exceed the first point's filter count.
  var things = 0
  for (_, n) in near: things += n
  let named = if said.len > 0: said[0].count(", ") + 1 else: 0
  if things > named:
    if info.len == 0: info.add PointInfo(title: "Marks here")
    info[0].lines.add markedHereText(near)

proc drawHoverInfo*(p: MapMenuUi; info: seq[PointInfo]; held: bool; pos, size: ImVec2_c;
    t: Theme; marks: var Marks) =
  ## Draws the hover box at the pointer or at the held menu position.
  drawInfoBox(info, (if held: p.menuAt else: igGetIO_Nil().MousePos), pos, size, t,
    marks, (if held: p.menuRect else: Rect()))

proc drawMapMenu*(p: var MapMenuUi; st: AppState; open: bool; marks: var Marks;
    res: var MapOutput) =
  ## Opens the popup on a right click and draws it, appending any chosen command to `res`.
  if open: igOpenPopup_Str(menuId, 0)
  p.drawMenu(st, marks, res)
