## Returns a detached window, or all the windows in a detached dock tree, to the main dockspace.

import std/[strutils, tables]
import imguin/cimgui
from frames {.all.} import frameWindows
import explainmenu, icons, marks

type
  PreviousDock = object
    id: ImGuiID
    node: ptr ImGuiDockNode # identity only; ImGui may delete the node and reuse the ID

  WindowReturn = object
    previous: PreviousDock
    floatingSize: ImVec2_c
    wasDocked: bool

  DockBack* = object
    ## Return destinations and floating sizes for the current layout and ImGui context.
    windows: Table[ImGuiID, WindowReturn]
    pending, arriving: seq[ImGuiID]

const
  ReturnTooltip = "Put back into the main window"
  ReturnLabel = "##dockback"
  Ineligible = ImGui_WindowFlags_NoDocking.cint or ImGui_WindowFlags_Popup.cint or
    ImGui_WindowFlags_Tooltip.cint or ImGui_WindowFlags_DockNodeHost.cint

proc mainLeaf*(node: ptr ImGuiDockNode; space: ImGuiID): bool =
  ## Whether `node` can accept a tab in the main dockspace.
  result = false
  if node != nil:
    result = ImGuiDockNode_IsLeafNode(node) and igDockNodeGetRootNode(node).ID == space

proc windowKey(w: ptr ImGuiWindow): string =
  let title = $w.Name
  let sep = title.rfind("###")
  if sep >= 0: title.substr(sep + 3) else: title

proc restore*(back: var DockBack; space: ImGuiID;
    defaultDock: proc (key: string; space: ImGuiID): ImGuiID {.nimcall.}): bool =
  ## Assigns requested windows their dock IDs before the main dockspace lays out its tabs.
  ## Returns whether any window moved.
  result = false
  for id in back.pending:
    let w = igFindWindowByID(id)
    let was = back.windows.getOrDefault(id).previous
    let node = igDockBuilderGetNode(was.id)
    let dock = if node == was.node and node.mainLeaf(space): was.id
      else: defaultDock(w.windowKey, space)
    igDockBuilderDockWindow(w.Name, dock)
    back.arriving.add id
    result = true
  back.pending.setLen 0
  if result: igMarkIniSettingsDirty_Nil()

proc drawGlyph(bb: ImRect_c; hovered, held: bool; marks: var Marks; name: string) =
  let drawList = igGetWindowDrawList()
  if hovered:
    let col = if held: ImGui_Col_ButtonActive else: ImGui_Col_ButtonHovered
    ImDrawList_AddRectFilled(drawList, bb.Min, bb.Max, igGetColorU32_Col(col.cint, 1), 0, 0)
  let text = igCalcTextSize(IconDockBack.cstring, nil, false, -1)
  igRenderText(ImVec2_c(x: (bb.Min.x + bb.Max.x - text.x) / 2,
    y: (bb.Min.y + bb.Max.y - text.y) / 2), IconDockBack.cstring, nil, false)
  marks.mark(name)
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint):
    setWrappedTooltip(ReturnTooltip)

proc titleButton(w: ptr ImGuiWindow; marks: var Marks; name: string): bool =
  # Append to the real window so ImGui routes the hit and keyboard focus as for its X.
  # The X keeps its place. Omit the control when both do not fit.
  result = false
  let style = igGetStyle()
  let size = igGetFontSize()
  let bar = ImGuiWindow_TitleBarRect(w)
  let right = bar.Max.x - w.WindowBorderSize - style.FramePadding.x -
    (if w.HasCloseButton: size + style.ItemInnerSpacing.x else: 0)
  let y = bar.Min.y + style.FramePadding.y
  let bb = ImRect_c(Min: ImVec2_c(x: right - size, y: y),
    Max: ImVec2_c(x: right, y: y + size))
  if bb.Min.x >= bar.Min.x:
    discard igBegin(w.Name, nil, w.Flags)
    igPushClipRect(w.OuterRectClipped.Min, w.OuterRectClipped.Max, false)
    let layer = w.DC.NavLayerCurrent
    w.DC.NavLayerCurrent = ImGui_NavLayer_Menu
    let id = igGetID_Str(ReturnLabel.cstring)
    var hovered, held: bool
    if igItemAdd(bb, id, nil, ImGui_ItemFlags_NoNavDefaultFocus.cint):
      result = igButtonBehavior(bb, id, addr hovered, addr held, 0)
      if held and igIsMouseDragging(ImGui_MouseButton_Left.cint, -1):
        igStartMouseMovingWindow(w)
      # The native title runs up to the close button. Clear the extra control's
      # slot before drawing the glyph, including when the title is clipped.
      let bg = if w.Collapsed: ImGui_Col_TitleBgCollapsed else: ImGui_Col_TitleBg
      ImDrawList_AddRectFilled(w.DrawList, ImVec2_c(x: bb.Min.x - style.ItemInnerSpacing.x, y: y),
        ImVec2_c(x: right + style.ItemInnerSpacing.x, y: bb.Max.y),
        igGetColorU32_Col(bg.cint, 1) or 0xff000000'u32, 0, 0)
      igRenderNavCursor(bb, id, ImGui_NavRenderCursorFlags_Compact.cint, -1)
      drawGlyph(bb, hovered, held, marks, name)
    w.DC.NavLayerCurrent = layer
    igPopClipRect()
    igEnd()

proc tabButton(node: ptr ImGuiDockNode; marks: var Marks; name: string): bool =
  result = false
  if igDockNodeBeginAmendTabBar(node):
    let bar = node.TabBar
    let size = igGetFontSize()
    let span = bar.BarRect.Max.x - bar.BarRect.Min.x # what the X leaves; negative on a short bar
    if span >= size:
      # Use a trailing slot so tabs leave room for the button even when they scroll.
      # ImGui otherwise leaves the slot next to the last tab when there is spare room.
      let tab = igTabBarFindTabByID(bar, igGetID_Str(ReturnLabel.cstring))
      if tab != nil:
        tab.Offset = max(0, span - tab.Width)
      igPushStyleColor_U32(ImGui_Col_Tab.cint, 0)
      igPushStyleColor_U32(ImGui_Col_TabDimmed.cint, 0)
      igPushStyleColor_U32(ImGui_Col_TabHovered.cint, 0)
      igSetNextItemWidth(size)
      result = igTabItemButton(ReturnLabel.cstring,
        ImGui_TabItemFlags_Trailing.cint or ImGui_TabItemFlags_NoTooltip.cint)
      igPopStyleColor(3)
      let held = igIsItemActive()
      # ImGui treats the empty end of this bar as a drag handle.
      # Keep that gesture when the pointer starts on the return button.
      if held and igIsMouseDragging(ImGui_MouseButton_Left.cint, -1):
        igStartMouseMovingWindowOrNode(node.VisibleWindow, node, false)
      if igIsItemVisible():
        let a = igGetItemRectMin()
        let b = igGetItemRectMax()
        let y = a.y + igGetStyle().FramePadding.y
        drawGlyph(ImRect_c(Min: ImVec2_c(x: a.x, y: y), Max: ImVec2_c(x: b.x, y: y + size)),
          igIsItemHovered(0), held, marks, name)
    igDockNodeEndAmendTabBar()

proc draw*(back: var DockBack; space: ImGuiID; marks: var Marks) =
  ## Remembers main-window docks and draws the return controls after the windows.
  ## Docking takes effect when the main dockspace is assembled on the next frame.
  for id in back.arriving:
    let w = igFindWindowByID(id)
    if w.DockNode.mainLeaf(space):
      if w.DockNode.TabBar != nil: w.DockNode.TabBar.NextSelectedTabId = w.TabId
      igFocusWindow(w, ImGui_FocusRequestFlags_UnlessBelowModal.cint)
  back.arriving.setLen 0

  var count: cint
  var moving: ptr ImGuiWindow
  let windows = frameWindows(addr count, addr moving)
  var outside: seq[ptr ImGuiWindow] = @[]
  for i in 0..<count:
    let w = windows[i]
    if w.Active and not w.IsFallbackWindow and (w.Flags and Ineligible) == 0 and
        not w.IsExplicitChild:
      var state = back.windows.getOrDefault(w.ID)
      let docked = w.DockNode.mainLeaf(space)
      if docked:
        state.previous = PreviousDock(id: w.DockNode.ID, node: w.DockNode)
      if state.wasDocked and not docked and not w.DockIsActive and state.floatingSize.x > 0:
        igSetWindowSize_WindowPtr(w, state.floatingSize, ImGui_Cond_Always.cint)
      state.wasDocked = docked
      back.windows[w.ID] = state
      if w.Viewport != nil and cast[ptr ImGuiViewport](w.Viewport) != igGetMainViewport():
        outside.add w

  for w in outside:
    let node = w.DockNode
    let name = "dockback." & w.windowKey
    var pressed = false
    if w.DockIsActive and node != nil:
      if node.VisibleWindow == w:
        pressed = tabButton(node, marks, name)
    elif not w.Hidden and (w.Flags and ImGui_WindowFlags_NoTitleBar.cint) == 0:
      pressed = titleButton(w, marks, name)
    if pressed:
      # Click any leaf's button to return the whole desktop window, including
      # its other splits. The tab visible where the user clicked gets focus last.
      for member in outside:
        if member != w and member.RootWindowDockTree == w.RootWindowDockTree:
          back.windows[member.ID].floatingSize = member.SizeFull
          back.pending.add member.ID
      back.windows[w.ID].floatingSize = w.SizeFull
      back.pending.add w.ID
