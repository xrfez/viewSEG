## Keep menu paths in source (including schema comments), guides and the README
## in step with the labels checked in tguimenubar. Both vendor map guides failed
## on "File > Reload vendor maps". Without joining wrapped lines the missing
## item after a comment break went undetected. Accepting a submenu title
## alone hid a missing Database choice. A listed short form or place hid a
## longer path after it, and config/ and assets/ were never read: two shipped notes
## named menus that are not drawn.
## Dropping Analysis and Reports from the tree hid their old paths. Ignoring
## arrows missed Export messages. Searching inside a path reported it twice.
## Restoring each old path failed its move check. The file walk missed
## tools/package.nim and the .nif vendor maps.

import std/[assertions, os, strutils]
from std/sequtils import deduplicate
import support/menutree

type Tree = object
  menus: seq[typeof(Menus[0])]
  submenus: seq[typeof(Submenus[0])]

const
  Drawn = Tree(menus: @Menus, submenus: @Submenus)
  Root = currentSourcePath().parentDir.parentDir
  Separator = " > "
  Retired = ["Analysis", "Reports"]
  ShortForms = [
    "File > Open", "Project > Open, New and Close", "Project > Open, New or Close",
    "Edit > Select all", "Edit > Clear all edits", "Help > About", "Window > a preset",
    "File > Load velocities…"] # Listed as planned in the coverage table.
  ShortChoices = ["Analysis > New plot > Vibrator", "Analysis > New plot > a view"]
  # Window sections, the project reference and the Windows settings page.
  Places = ["Project > Sensors", "Project > QC limits", "Project > References",
    "Settings > Agent", "Settings > Units", "Settings > Personalization > Colors",
    "Settings > Personalization > Colors > Accent color"]

func joined(text: string): string =
  # A path can cross Markdown lines, Nim comment lines or adjacent string literals.
  result = newStringOfCap(text.len)
  for line in text.splitLines:
    result.add line.strip(chars = Whitespace + {'#'})
    result.add ' '
  result = result.multiReplace([("\" & \"", ""), ("\\n", " "), ("**", ""), ("`", ""), ("...", ""),
    (" → ", Separator), (" →", Separator), ("→ ", Separator), ("→", Separator)])

func begins(text: string; pos: int; path: string): bool =
  let label = path.replace("...", "")
  let stop = pos + label.len
  result = text.continuesWith(label, pos) and (stop == text.len or text[stop] notin IdentChars)

func ends(text: string; pos: int; path: string): bool =
  ## A listed short form or place stands for a whole path: a longer path after
  ## it (" > ...") is not covered by the listing.
  let stop = pos + path.replace("...", "").len
  result = text.begins(pos, path) and not text.continuesWith(Separator, stop)

func known(text: string; pos: int; tree: Tree): bool =
  result = false
  for path in Places:
    if text.ends(pos, path): result = true
  # Check a third part when the submenu has fixed choices. The title alone
  # would otherwise accept every name below it.
  var inSubmenu = false
  for (menu, title, children) in tree.submenus:
    let prefix = menu & Separator & title & Separator
    if text.continuesWith(prefix, pos):
      inSubmenu = true
      for path in ShortChoices:
        if path.startsWith(prefix) and text.ends(pos, path): result = true
      for child in children:
        if text.begins(pos, prefix & child): result = true
  if not inSubmenu:
    for path in ShortForms:
      if text.ends(pos, path): result = true
    for (menu, items) in tree.menus:
      for item in items:
        if text.begins(pos, menu & Separator & item): result = true
    for i in 1..StationMenu.high:
      if text.begins(pos, StationMenu[0] & Separator & StationMenu[i]): result = true

func unknown(text: string; tree = Drawn): seq[string] =
  let words = joined(text)
  var titles = @[StationMenu[0], "Settings"]
  titles.add Retired
  for (title, _) in tree.menus:
    titles.add title
  result = @[]
  for title in titles.deduplicate:
    let start = title & Separator
    var pos = words.find(start)
    while pos >= 0:
      if pos == 0 or words[pos - 1] notin IdentChars:
        let inner = pos >= Separator.len and words.continuesWith(Separator, pos - Separator.len)
        if not inner and not words.known(pos, tree):
          result.add words.substr(pos, pos + 99).strip()
      pos = words.find(start, pos + start.len)

iterator files(): string =
  for dir in ["src", "docs", "vendormaps", "config", "assets", "licences", "tools"]:
    for path in walkDirRec(Root / dir):
      if path.splitFile.ext notin [".ttf", ".otf", ".png", ".tif"]:
        yield path
  yield Root / "README.md"
  yield Root / "grids" / "README.md"

proc main*() =
  block wrapped:
    doAssert unknown("Reports→Absent") == @["Reports > Absent"]
    doAssert unknown("View → Analysis > Absent") == @["View > Analysis > Absent"]
    doAssert unknown("File >\n## Absent") == @["File > Absent"], "missed wrapped File > Absent"
    doAssert unknown("**Window\r\n> Absent**") == @["Window > Absent"]
    doAssert unknown("Project > Database > \" &\n \"Absent") ==
      @["Project > Database > Absent"], "accepted Project > Database > Absent"
    doAssert unknown("File > Open not-a-real-item") == @[], "a sentence after a short form"
    doAssert unknown("Project > Sensors > Absent") == @["Project > Sensors > Absent"],
      "accepted Project > Sensors > Absent"
    doAssert unknown("File > Open > Absent") == @["File > Open > Absent"],
      "accepted File > Open > Absent"
    doAssert unknown("Move this station > Absent") == @["Move this station > Absent"]
  block moves:
    const Moved = Tree(menus: @[("View", @["Missing traces", "Grids"]),
      ("Tools", @["Leap seconds"]), ("File", @["Export messages", "Exit"])],
      submenus: @[("View", "Grids", @["Trace quality"])])
    doAssert unknown("View > Missing traces replaces Reports → Missing traces", Moved) ==
      @["Reports > Missing traces"], "retired title"
    doAssert unknown("File > Export messages replaces Tools > Export messages", Moved) ==
      @["Tools > Export messages"], "changed menu"
    doAssert unknown("View > Grids > Trace quality replaces View > Trace quality", Moved) ==
      @["View > Trace quality"], "moved under a submenu"
    doAssert unknown("File > Exit replaces File > Quit", Moved) == @["File > Quit"], "renamed row"
  block repository:
    var failures: seq[string] = @[]
    for path in files():
      for phrase in unknown(readFile(path)):
        failures.add relativePath(path, Root) & ": " & phrase
    doAssert failures.len == 0, "Unknown menu paths:\n" & failures.join("\n")

when isMainModule:
  main()
