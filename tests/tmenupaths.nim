## Keep menu paths in source (including schema comments), guides and the README
## in step with the labels checked in tguimenubar. Both vendor map guides failed
## on "File > Reload vendor maps". Without joining wrapped lines the missing
## item after a comment break went undetected. Accepting a submenu title
## alone hid a missing Database choice. A listed short form or place hid a
## longer path after it, and config/ and assets/ were never read: two shipped notes
## named menus that are not drawn.

import std/[assertions, os, strutils]
import support/menutree

const
  Root = currentSourcePath().parentDir.parentDir
  Separator = " > "
  ShortForms = [
    "File > Open", "Project > Open, New and Close", "Project > Open, New or Close",
    "Edit > Select all", "Edit > Clear all edits", "Help > About", "Window > a preset"]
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
  result = result.multiReplace([("\" & \"", ""), ("\\n", " "), ("**", ""), ("`", ""), ("...", "")])

func begins(text: string; pos: int; path: string): bool =
  let label = path.replace("...", "")
  let stop = pos + label.len
  result = text.continuesWith(label, pos) and (stop == text.len or text[stop] notin IdentChars)

func ends(text: string; pos: int; path: string): bool =
  ## A listed short form or place stands for a whole path: a longer path after
  ## it (" > ...") is not covered by the listing.
  let stop = pos + path.replace("...", "").len
  result = text.begins(pos, path) and not text.continuesWith(Separator, stop)

func known(text: string; pos: int): bool =
  result = false
  for path in Places:
    if text.ends(pos, path): result = true
  # Check a third part when the submenu has fixed choices. The title alone
  # would otherwise accept every name below it.
  var inSubmenu = false
  for (menu, title, children) in Submenus:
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
    for (menu, items) in Menus:
      for item in items:
        if text.begins(pos, menu & Separator & item): result = true
    for i in 1..StationMenu.high:
      if text.begins(pos, StationMenu[0] & Separator & StationMenu[i]): result = true

func unknown(text: string): seq[string] =
  let words = joined(text)
  var titles = @[StationMenu[0], "Settings"]
  for (title, _) in Menus:
    titles.add title
  result = @[]
  for title in titles:
    let start = title & Separator
    var pos = words.find(start)
    while pos >= 0:
      if pos == 0 or words[pos - 1] notin IdentChars:
        if not words.known(pos):
          result.add words.substr(pos, pos + 99).strip()
      pos = words.find(start, pos + start.len)

iterator files(): string =
  for dir in ["src", "docs"]:
    for path in walkDirRec(Root / dir):
      if not path.endsWith(".png"):
        yield path
  for path in walkFiles(Root / "vendormaps" / "*.md"):
    yield path
  yield Root / "README.md"
  # The notes a release copies: config/ and assets/ whole, the licence and grid notes.
  for dir in ["config", "assets", "licences"]:
    for path in walkDirRec(Root / dir):
      if path.splitFile.ext notin [".ttf", ".otf", ".png", ".tif"]:
        yield path
  yield Root / "grids" / "README.md"

proc main*() =
  block wrapped:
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
  block repository:
    var failures: seq[string] = @[]
    for path in files():
      for phrase in unknown(readFile(path)):
        failures.add relativePath(path, Root) & ": " & phrase
    doAssert failures.len == 0, "Unknown menu paths:\n" & failures.join("\n")

when isMainModule:
  main()
