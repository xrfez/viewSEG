## Drive View through the same title and submenu rows as a mouse user.

import std/[monotimes, times]
from viewSEG/core/geometry import Rect, vec2
from viewSEG/ui/imgui/app import FrameInfo, markOf, moveMouse, pressMouse

type ViewOpening* = object
  ## Polling state for one attempt to open View.
  clicks*: int    ## the clicks on View so far
  since: MonoTime ## the last click on View
  quiet: int      ## polls since that click with nothing of the menu drawn
  last: Rect      ## where the item was drawn at the poll before

const
  QuietPolls = 30 ## polls and time with no menu before View is clicked again
  QuietTime = initDuration(seconds = 1)

proc viewItem*(f: auto; opening: var ViewOpening; submenu, item: string): Rect =
  ## Poll until the item is drawn, with a fresh `opening` each time View is opened.
  ## Click View, then hover over the submenu row when it appears. The item is returned
  ## once it is drawn where it was at the poll before: a new popup is hidden and not yet
  ## placed in its first frame, and a click there lands beside it and closes the menu.
  ## When nothing of the menu follows a click, View is clicked again, as a person does.
  mixin markOf, moveMouse, pressMouse
  let drawn = f.markOf(item)
  result = if drawn == opening.last: drawn else: Rect()
  opening.last = drawn
  if drawn.size.x > 0: opening.quiet = 0
  else:
    let row = f.markOf("menu-submenu." & submenu)
    if row.size.x > 0:
      opening.quiet = 0
      f.moveMouse(vec2(row.pos.x + row.size.x / 2, row.pos.y + row.size.y / 2))
    else:
      let title = f.markOf("menu.View")
      if title.size.x > 0:
        let at = vec2(title.pos.x + title.size.x / 2, title.pos.y + title.size.y / 2)
        inc opening.quiet
        f.moveMouse(at)
        if opening.clicks == 0 or
            (QuietPolls < opening.quiet and QuietTime < getMonoTime() - opening.since):
          f.pressMouse(at, true)
          f.pressMouse(at, false)
          inc opening.clicks
          if opening.clicks > 1:
            echo "viewItem: nothing followed the click on View, clicked it again"
          opening.quiet = 0
          opening.since = getMonoTime()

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
