## Drive View through the same title and submenu rows as a mouse user.

from viewSEG/core/geometry import Rect, vec2
from viewSEG/ui/imgui/app import FrameInfo, markOf, moveMouse, pressMouse

type ViewOpening* = object
  ## Polling state for one attempt to open View.
  clicked: bool

proc viewItem*(f: auto; opening: var ViewOpening; submenu, item: string): Rect =
  ## Poll until the item is drawn, with a fresh `opening` each time View is opened.
  ## Click View once, then hover over the submenu row when it appears.
  mixin markOf, moveMouse, pressMouse
  result = f.markOf(item)
  if result.size.x <= 0:
    let row = f.markOf("menu-submenu." & submenu)
    if row.size.x > 0:
      f.moveMouse(vec2(row.pos.x + row.size.x / 2, row.pos.y + row.size.y / 2))
    else:
      let title = f.markOf("menu.View")
      if title.size.x > 0:
        let at = vec2(title.pos.x + title.size.x / 2, title.pos.y + title.size.y / 2)
        f.moveMouse(at)
        if not opening.clicked:
          f.pressMouse(at, true)
          f.pressMouse(at, false)
          opening.clicked = true

proc viewReady*(submenu, item: string): proc (f: FrameInfo): bool =
  ## Make a poll for a single opening. It succeeds when the item is drawn.
  var opening = ViewOpening()
  result = proc (f: FrameInfo): bool = f.viewItem(opening, submenu, item).size.x > 0

template viewStep*(name, submenu, item: string; done: untyped) =
  ## Add two steps to the caller's GUI sequence. ImGui positions a new popup
  ## after its first frame, so click the item on the next frame.
  mixin step, noop, click, centre
  step("View > " & submenu, noop, viewReady(submenu, item))
  step(name, proc (f: FrameInfo) = f.click(f.markOf(item).centre), done)
