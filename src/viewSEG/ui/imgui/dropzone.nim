## Files and folders dropped on the window: the paths of a drop in progress,
## where the drag was last seen, the hint drawn while it is over the window, and
## what a finished drop does (opens its paths, or adds its GeoTIFF files as
## underlays when it ended over the map). `DropZone` keeps its fields to itself;
## `ui/imgui/app` holds one, feeds it the SDL drop events and asks it to open
## the drop. Test drops come through `siminput` as the same SDL events.

import imguin/cimgui
import ../../core/[geometry, state]
import ../../view/theme
import mapunderlays, mapwindow, style

type
  DropZone* = object
    ## A drop in progress and the last place a drag was seen.
    paths: seq[string] ## paths dropped on the window, until the drop ends
    seenAt: float64    ## when a drag was last seen over the window
    window: uint32     ## the OS window the drag was last seen over
    pos: Vec2          ## where in it, in its coordinates

proc beginDrop*(z: var DropZone) =
  ## A drop begins: the paths of the last one go, and the drag is seen now, over no window.
  z.paths.setLen 0
  z.seenAt = igGetTime()
  z.window = 0

proc dragOver*(z: var DropZone; window: uint32; pos: Vec2) =
  ## The drag is over `window` at `pos` (its coordinates), seen now.
  z.seenAt = igGetTime()
  (z.window, z.pos) = (window, pos)

proc addPath*(z: var DropZone; path: cstring; window: uint32; pos: Vec2) =
  ## One file or folder of the drop (none when `path` is nil), dropped over `window` at `pos`.
  if path != nil: z.paths.add $path
  (z.window, z.pos) = (window, pos)

proc endDrop*(z: var DropZone) =
  ## The drop is complete: the hint goes; the paths stay for `takePaths`, `openOnMap` and `open`.
  z.seenAt = 0

proc takePaths*(z: var DropZone): seq[string] =
  ## The paths of the drop, which leave it.
  result = z.paths
  z.paths.setLen 0

proc openOnMap*(z: var DropZone; map: MapUi; core: var AppState) =
  ## A drop that ended over the map window: its GeoTIFF files (`.tif`, `.tiff`) are added as
  ## underlays and leave the drop; whatever else came stays in it. A drop anywhere else is
  ## left whole.
  if map.over(z.window, z.pos.x, z.pos.y):
    var rest: seq[string] = @[]
    for p in z.paths:
      if p.isGeoTiffName: core.apply addUnderlayCommand(p)
      else: rest.add p
    z.paths = rest

proc open*(z: var DropZone; core: var AppState) =
  ## Opens what was dropped on the window: one file is shown with its folder
  ## listed; a folder, or several files, are listed and the first seismic
  ## file is shown; survey files dropped are loaded into the survey. A single
  ## dropped project opens as a project. The paths leave the drop.
  if z.paths.len > 0:
    core.apply Command(kind: ckBrowse, paths: z.paths, showFirst: true, projectDrop: true)
    z.paths.setLen 0

proc drawDropHint*(z: DropZone; theme: Theme) =
  ## While files are dragged over the window: a frame and a line saying
  ## what dropping them does.
  if z.seenAt <= 0 or igGetTime() - z.seenAt > 0.5: return
  let vp = igGetMainViewport()
  let dl = igGetForegroundDrawList_ViewportPtr(vp)
  let a = vp.WorkPos
  let b = ImVec2_c(x: vp.WorkPos.x + vp.WorkSize.x, y: vp.WorkPos.y + vp.WorkSize.y)
  ImDrawList_AddRectFilled(dl, a, b, u32(withAlpha(theme.roles[rlAccent], 40)), 0, 0)
  ImDrawList_AddRect(dl, a, b, u32(theme.roles[rlAccent]), 0, 4, 0) # 4 pixels thick
  let text = "Drop to open: a folder lists its files; a seismic file is shown, its folder " &
    "listed; survey files (SPS, P1) are loaded into the survey"
  let ts = igCalcTextSize(text.cstring, nil, false, -1)
  let at = ImVec2_c(x: a.x + (vp.WorkSize.x - ts.x) / 2, y: a.y + (vp.WorkSize.y - ts.y) / 2)
  let pad = igGetStyle().FramePadding
  ImDrawList_AddRectFilled(dl, ImVec2_c(x: at.x - 2 * pad.x, y: at.y - 2 * pad.y),
    ImVec2_c(x: at.x + ts.x + 2 * pad.x, y: at.y + ts.y + 2 * pad.y),
    u32(theme.roles[rlPopup]), igGetStyle().FrameRounding, 0)
  ImDrawList_AddText_Vec2(dl, at, u32(theme.roles[rlText]), text.cstring, nil)
