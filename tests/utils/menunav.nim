import viewSEG/core/geometry
import viewSEG/ui/imgui/app

func centre(row: Rect): Vec2 =
  vec2(row.pos.x + row.size.x / 2, row.pos.y + row.size.y / 2)

proc hoverMenu*(f: FrameInfo; name: string): bool =
  ## Hovers a submenu row once the parent menu has drawn it.
  let row = f.markOf("menu." & name)
  result = row.size.x > 0
  if result:
    f.moveMouse(row.centre)

proc chooseProjectItem*(f: FrameInfo; submenu, item: string; drawnFrames: var int): bool =
  ## Clicks once after the submenu's layout settles. Returns true on the click frame.
  ## Nothing is done while earlier input waits for the window (`inputWaiting`): a second
  ## click on Project queued behind the first would close the menu that one opened.
  if not f.inputWaiting:
    let row = f.markOf("menu." & item)
    if row.size.x > 0:
      inc drawnFrames
      if drawnFrames == 3:
        let at = row.centre
        f.moveMouse(at)
        f.pressMouse(at, true)
        f.pressMouse(at, false)
        result = true
    else:
      drawnFrames = 0
      if not f.hoverMenu(submenu) and f.index mod 8 == 0:
        let at = f.markOf("menu.Project").centre
        f.moveMouse(at)
        f.pressMouse(at, true)
        f.pressMouse(at, false)
