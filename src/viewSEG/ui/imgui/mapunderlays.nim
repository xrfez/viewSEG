## The map window's underlays (GeoTIFF files drawn under the survey): what the window owns of
## them between frames, and their rows in the Layers list.
##
## `UnderlayUi` holds the tracker (`core/underlaytracker`), which works out each frame which
## pieces of each shown underlay the view needs and has them read, and the chooser of a
## coordinate system. `sync` gives the tracker what the state holds (each opened underlay, its
## order, whether it is shown), polls it, and runs its commands on the map renderer's GPU layer;
## `draws` says what to draw, bottom first. `drawRows` lists the underlays in the Layers list
## from `view/underlayrows`: the tick, the name, the opacity, up and down, the status line and
## the row's menu. Every change a row makes is a `ckUnderlay` command; the window never changes
## the state itself.

import std/[hashes, monotimes, os, strutils, tables, times]
import imguin/cimgui
import ../../core/[mapdocs, mapview, spatial, state, underlaystate, underlayplace, underlays]
import ../../core/underlaytracker except CommandKind
import ../../gpu/mapunderlay
import ../../view/[theme, underlayrows]
import crschooser, mapoutput, marks, style

export underlayrows.UnderlayRowView

const
  Wrap = 34'f32 ## the sentences wrap at this many font sizes

type
  Given = object
    id: int
    sig: Hash ## what the tracker was last given of the row; 0 for nothing

  Said = object
    kind: MessageKind
    text: string

  UnderlayUi* = object
    ## What the map window keeps of its underlays between frames.
    tracker: UnderlayTracker
    started: bool
    given: seq[Given]
    said: Table[int, Said]
      ## the sentence the tracker last said of each underlay (a drive that does not answer)
    commands: seq[UnderlayCommand] ## scratch: the tracker's commands of one frame
    chooser: CrsChooser
    chooseFor: string              ## the underlay (its key) the chooser is open for
    rows: seq[UnderlayRowView]     ## the rows as drawn last
    drawn: seq[DrawnWord]          ## the words the rows were drawn with

func gives(r: UnderlayRow): bool =
  ## Whether the tracker can be given the underlay: opened and placed.
  r.status in {usShown, usChanged} and r.info.ok and r.placement.kind in {pkDirect, pkMesh}

func signature(r: UnderlayRow; rank: int): Hash =
  ## What of a row the tracker needs again when it changes: the file, where it lies, the order.
  var h: Hash = 0
  h = h !& hash(r.id) !& hash(rank) !& hash(r.info.path) !& hash(r.info.size) !&
    hash(r.info.modified.toUnix) !& hash(r.info.modified.nanosecond) !&
    hash(ord(r.placement.kind)) !& hash(r.placement.step) !& hash(r.placement.errorMap) !&
    hash(r.placement.bounds.west) !& hash(r.placement.bounds.south) !&
    hash(r.placement.bounds.east) !& hash(r.placement.bounds.north)
  result = !$h
  if result == 0: result = 1

func hasGiven(u: UnderlayUi; id: int): int =
  result = -1
  for i, g in u.given:
    if g.id == id:
      return i

func mapBounds(r: UnderlayRow): spatial.Bounds =
  ## Where the underlay lies, as the map's own box.
  let b = r.placement.bounds
  spatial.Bounds(minX: b.west, minY: b.south, maxX: b.east, maxY: b.north)

func opacityOf(r: UnderlayRow): float32 = float32(clampOpacity(r.entry.opacity))

func bounds*(st: AppState; hiddenGroup: bool): spatial.Bounds =
  ## Where the underlays that are drawn lie (the map's own system); empty for none.
  result = spatial.Bounds()
  if not hiddenGroup:
    for r in st.underlays:
      if r.isDrawn: result.incl r.mapBounds

func anyDrawn*(st: AppState; hiddenGroup: bool): bool =
  ## Whether an underlay is drawn: a map with no survey is still drawn for it.
  if not hiddenGroup:
    for r in st.underlays:
      if r.isDrawn: return true

proc run(u: var UnderlayUi; g: var UnderlayGpu) =
  ## Runs the tracker's commands on the GPU layer; one it could not run is told back.
  for c in u.commands.mitems:
    case c.kind
    of ukPiece:
      if g.setPiece(c.picture, c.key, c.width, c.height, c.rgba, c.mesh, c.origin):
        if u.said.getOrDefault(c.picture).kind == mkRefused: u.said.del c.picture
      else: u.tracker.markLost(c.picture, c.key)
    of ukPieceMesh: discard g.setMesh(c.picture, c.key, c.mesh, c.origin)
    of ukDropPiece: g.dropPiece(c.picture, c.key)
    of ukPreview:
      if not g.setPreview(c.picture, c.width, c.height, c.rgba, c.sourceWidth, c.sourceHeight,
          c.coveredWidth, c.coveredHeight, c.mesh, c.origin):
        u.tracker.markPreviewLost(c.picture)
    of ukPreviewMesh: discard g.setPreviewMesh(c.picture, c.mesh, c.origin)
    of ukDropPreview: g.dropPreview(c.picture)
    of ukRemovePicture: g.removePicture(c.picture)
    of ukMessage:
      if c.message == mkAnswers: u.said.del c.picture
      else: u.said[c.picture] = Said(kind: c.message, text: c.text)
  u.commands.setLen 0

proc sync*(u: var UnderlayUi; st: AppState; g: var UnderlayGpu; view: spatial.Bounds;
    perPixel: float64; hiddenGroup: bool; now: MonoTime) =
  ## One frame: gives the tracker the underlays the state holds (a new or changed one, the
  ## order, shown or not), takes what it has read and runs its commands on `g`. `view` is the
  ## map rectangle and `perPixel` the map units across a pixel.
  if not u.started:
    u.tracker = newUnderlayTracker()
    u.started = true
  var all = spatial.Bounds()
  for r in st.underlays:
    if r.gives: all.incl r.mapBounds
  if not all.isEmpty:
    u.tracker.setOrigin(MapPoint(x: all.minX, y: all.minY))
  var ids: seq[int] = @[]
  for rank, r in st.underlays:
    ids.add r.id
    var at = u.hasGiven(r.id)
    if r.gives:
      let sig = r.signature(rank)
      if at < 0:
        u.given.add Given(id: r.id)
        at = u.given.high
      if u.given[at].sig != sig:
        u.tracker.setPicture(r.id, r.info, r.placement, rank)
        u.given[at].sig = sig
      u.tracker.setShown(r.id, r.isDrawn and not hiddenGroup, now)
    elif at >= 0:
      u.given[at].sig = 0 # opened again, or refused: it is given again when it is ready
      u.tracker.setShown(r.id, false, now)
  var kept: seq[Given] = @[]
  for gv in u.given:
    if gv.id in ids: kept.add gv
    else:
      u.tracker.removePicture(gv.id)
      u.said.del gv.id
  u.given = kept
  if perPixel > 0:
    u.tracker.update(underlayplace.Bounds(west: view.minX, south: view.minY, east: view.maxX,
      north: view.maxY), perPixel, now)
  u.tracker.poll(now, u.commands)
  u.run(g)

proc draws*(u: UnderlayUi; st: AppState; hiddenGroup: bool): seq[UnderlayDraw] =
  ## What the frame draws of the underlays, the bottom one first: the pieces the GPU holds.
  if u.started and not hiddenGroup:
    for i in countdown(st.underlays.high, 0):
      let r = st.underlays[i]
      if r.isDrawn and u.hasGiven(r.id) >= 0:
        var keys: seq[PieceKey] = @[]
        for k in u.tracker.listSent(r.id):
          if u.tracker.isResident(r.id, k): keys.add k
        result.add UnderlayDraw(id: r.id, shown: true, opacity: r.opacityOf, pieces: keys)

func shownRows*(u: UnderlayUi): lent seq[UnderlayRowView] {.inline.} =
  ## The rows the Layers list drew last (for tests).
  u.rows

proc close*(u: var UnderlayUi) =
  ## Stops the tracker's reader.
  if u.started: discard u.tracker.close()

# ------------------------------------------------------------------------ rows ---

proc command(file: string; what: UnderlayActionKind): Command =
  Command(kind: ckUnderlay, underlayDo: what, underlayFile: file)

func addUnderlayCommand*(file: string): Command =
  ## The user's command to add the file `file` as an underlay. What it is, whether it can be
  ## read and how many there may be, the state judges and says in Messages.
  command(file, uaAdd)

func findUnderlayCommand*(file, found: string): Command =
  ## The user's command to relink the underlay `file` to `found`.
  result = command(file, uaFind)
  result.underlayFound = found

func isGeoTiffName*(path: string): bool =
  ## Whether the file's name ends `.tif` or `.tiff`, in any case: a file dropped on the map
  ## with such a name is added as an underlay.
  let ext = path.splitFile.ext.toLowerAscii
  ext == ".tif" or ext == ".tiff"

proc tipOf(text: string) =
  if text.len > 0 and igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint or
      ImGui_HoveredFlags_AllowWhenDisabled.cint) and igBeginItemTooltip():
    igPushTextWrapPos(Wrap * igGetFontSize())
    igTextUnformatted(text.cstring, nil)
    igPopTextWrapPos()
    igEndTooltip()

proc sentence(text: string; tone: RowTone; t: Theme) =
  ## One line under a row's name, in the row's tone, wrapped at the popover's width.
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(case tone
    of tnNormal: t.roles[rlTextDim]
    of tnDim: t.roles[rlTextDisabled]
    of tnWarning: t.roles[rlWarning]))
  igPushTextWrapPos(igGetCursorPosX() + Wrap * igGetFontSize())
  igTextUnformatted(text.cstring, nil)
  igPopTextWrapPos()
  igPopStyleColor(1)

proc itemTip(item: RowItem; enabled: bool): string =
  case item
  of riChooseSystem: UnderlayWords[ucChooseSystem].explain
  of riAsTheFileSays: UnderlayWords[ucAsTheFileSays].explain
  of riFind: (if enabled: UnderlayWords[ucFind].explain else: "")
  of riRemove: UnderlayWords[ucRemove].explain

proc rowMenu(u: var UnderlayUi; v: UnderlayRowView; marks: var Marks; cmds: var seq[Command];
    findUnderlay: var string) =
  ## The row's menu button and its items.
  let id = "##underlaymenu"
  if igSmallButton("...##menu"): igOpenPopup_Str(id.cstring, 0)
  marks.mark("map.underlay menu " & v.name)
  # Opened with its right edge under the button, inside the main window: past its edge a
  # popup becomes a window of its own, which takes the keyboard focus.
  let vp = igGetMainViewport()
  var wide = 0'f32
  for m in v.menu: wide = max(wide, igCalcTextSize(($m.item).cstring, nil, false, -1).x)
  let room = wide + 2 * igGetStyle().WindowPadding.x + 2 * igGetFontSize()
  igSetNextWindowPos(ImVec2_c(x: max(vp.WorkPos.x, min(igGetItemRectMax().x - room,
    vp.WorkPos.x + vp.WorkSize.x - room)), y: igGetItemRectMax().y), ImGui_Cond_Always.cint,
    ImVec2_c(x: 0, y: 0))
  tipOf(UnderlayWords[ucMenu].explain)
  if igBeginPopup(id.cstring, 0):
    for m in v.menu:
      let on = m.enabled
      if igMenuItem_Bool(($m.item).cstring, nil, false, on):
        case m.item
        of riChooseSystem:
          u.chooser.open()
          u.chooseFor = v.key
        of riAsTheFileSays: cmds.add command(v.key, uaClearSystem)
        of riFind: findUnderlay = v.key
        of riRemove: cmds.add command(v.key, uaRemove)
      marks.mark("map.underlay item " & $m.item)
      let words = UnderlayWords[case m.item
        of riChooseSystem: ucChooseSystem
        of riAsTheFileSays: ucAsTheFileSays
        of riFind: ucFind
        of riRemove: ucRemove]
      tipOf(u.drawn.say(words.id & "." & v.name, $m.item, m.item.itemTip(on)))
    igEndPopup()

proc row(u: var UnderlayUi; v: UnderlayRowView; said: string; marks: var Marks;
    cmds: var seq[Command]; t: Theme; findUnderlay: var string) =
  ## One underlay of the list.
  igPushID_Int(cint(v.id))
  var on = v.tick
  if v.tone != tnNormal:
    igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(
      if v.tone == tnWarning: t.roles[rlWarning] else: t.roles[rlTextDisabled]))
  var shown = on
  if igCheckbox((v.name & "##tick").cstring, addr shown):
    var c = command(v.key, uaShow)
    c.underlayShown = shown
    cmds.add c
  if v.tone != tnNormal: igPopStyleColor(1)
  marks.mark("map.underlay " & v.name)
  let rowTip = if v.tooltip.len > 0: v.tooltip else: UnderlayWords[ucShow].explain
  tipOf(u.drawn.say(UnderlayWords[ucShow].id & "." & v.name, v.name, rowTip))
  igSameLine(0, -1)
  igSetCursorPosX(igGetCursorPosX() + max(0'f32,
    igGetContentRegionAvail().x - igGetFrameHeight() * 1.5))
  u.rowMenu(v, marks, cmds, findUnderlay)
  igIndent(0)
  igSetNextItemWidth(igGetFontSize() * 9)
  var percent = cint(v.percent)
  if igSliderInt("##opacity", addr percent, 0, 100, "", 0):
    let snapped = ((int(percent) + OpacityStep div 2) div OpacityStep) * OpacityStep
    if snapped != v.percent:
      var c = command(v.key, uaOpacity)
      c.underlayOpacity = float64(snapped) / 100
      cmds.add c
  marks.mark("map.underlay opacity " & v.name)
  tipOf(u.drawn.say(UnderlayWords[ucOpacity].id & "." & v.name, UnderlayWords[ucOpacity].label,
    UnderlayWords[ucOpacity].explain))
  igSameLine(0, -1)
  let label = $(clamp(percent, 0, 100)) & "%"
  let labelWidth = igCalcTextSize("100%", nil, false, -1).x
  igSetCursorPosX(igGetCursorPosX() + labelWidth - igCalcTextSize(label.cstring, nil, false, -1).x)
  igAlignTextToFramePadding()
  igTextUnformatted(label.cstring, nil)
  igSameLine(0, -1)
  igBeginDisabled(not v.canMoveUp)
  if igArrowButton("##up", ImGui_Dir_Up): cmds.add command(v.key, uaMoveUp)
  igEndDisabled()
  marks.mark("map.underlay up " & v.name)
  tipOf(u.drawn.say(UnderlayWords[ucUp].id & "." & v.name, UnderlayWords[ucUp].label,
    UnderlayWords[ucUp].explain))
  igSameLine(0, -1)
  igBeginDisabled(not v.canMoveDown)
  if igArrowButton("##down", ImGui_Dir_Down): cmds.add command(v.key, uaMoveDown)
  igEndDisabled()
  marks.mark("map.underlay down " & v.name)
  tipOf(u.drawn.say(UnderlayWords[ucDown].id & "." & v.name, UnderlayWords[ucDown].label,
    UnderlayWords[ucDown].explain))
  if v.status.len > 0:
    sentence(v.status, v.tone, t)
    marks.mark("map.underlay status " & v.name)
  if said.len > 0 and said != v.status:
    sentence(said, tnWarning, t)
  igUnindent(0)
  igPopID()

proc pieces(u: UnderlayUi; st: AppState): seq[UnderlayPieces] =
  ## How far the tracker is with each underlay: the pieces held of those wanted.
  if u.started:
    for r in st.underlays:
      if r.gives and r.isDrawn:
        var p = UnderlayPieces(id: r.id)
        for k in u.tracker.wantedKeys(r.id):
          inc p.total
          if u.tracker.isResident(r.id, k): inc p.done
        result.add p

proc drawRows*(u: var UnderlayUi; st: AppState; marks: var Marks; cmds: var seq[Command];
    t: Theme; findUnderlay: var string) =
  ## The rows of the Underlays group, the top underlay first. **Find...** on a missing row
  ## sets `findUnderlay` to that row's key.
  u.rows = underlayRows(st.underlays, u.pieces(st))
  u.drawn.setLen(0)
  for v in u.rows:
    u.row(v, u.said.getOrDefault(v.id).text, marks, cmds, t, findUnderlay)

proc pollGridFolders*(u: var UnderlayUi; st: var AppState) =
  ## Handles grid job results while the underlay chooser is closed.
  u.chooser.pollGridFolders(st)

proc drawChooser*(u: var UnderlayUi; st: AppState; t: Theme; marks: var Marks;
    cmds: var seq[Command]; needCatalog: var bool) =
  ## The coordinate-system chooser, while it is open for an underlay: the system the user
  ## accepts goes to that underlay.
  let code = u.chooser.drawCrsChooser(st, t, marks, needCatalog)
  if code.len > 0 and u.chooseFor.len > 0:
    var c = command(u.chooseFor, uaSystem)
    c.underlayCode = code
    cmds.add c
    u.chooseFor = ""

func underlayDrawn*(u: UnderlayUi): lent seq[DrawnWord] {.inline.} =
  ## The words the underlay rows were last drawn with (for tests).
  u.drawn
