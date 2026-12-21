## Drive View through the same title and submenu rows as a mouse user.

from viewSEG/core/geometry import Rect, vec2
from viewSEG/ui/imgui/app import FrameInfo, markOf, moveMouse, pressMouse

proc viewItem*(f: FrameInfo; submenu, item: string): Rect =
  ## Call until the item is drawn. Click View, then hover the submenu.
  result = f.markOf(item)
  if result.size.x == 0:
    let row = f.markOf("menu-submenu." & submenu)
    if row.size.x > 0:
      f.moveMouse(vec2(row.pos.x + row.size.x / 2, row.pos.y + row.size.y / 2))
    else:
      let title = f.markOf("menu.View")
      let at = vec2(title.pos.x + title.size.x / 2, title.pos.y + title.size.y / 2)
      f.moveMouse(at)
      f.pressMouse(at, true)
      f.pressMouse(at, false)

template viewStep*(name, submenu, item: string; done: untyped) =
  ## Add two steps to the caller's GUI sequence. ImGui positions a new popup
  ## after its first frame, so click the item on the next frame.
  mixin step, noop, click, centre
  step("View > " & submenu, noop, proc (f: FrameInfo): bool =
    f.viewItem(submenu, item).size.x > 0)
  step(name, proc (f: FrameInfo) = f.click(f.markOf(item).centre), done)
