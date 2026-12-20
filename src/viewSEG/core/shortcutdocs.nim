## The controls of the Keyboard shortcuts window.

from optiondocs import OptionDoc
from shortcuts import ShortcutGroup

const
  GroupIds: array[ShortcutGroup, string] = ["files", "plot", "edits", "spectrum", "map",
    "tables", "windows"]

  ShortcutOptions* = block:
    ## The filter hint and group headers, in draw order. Their values belong to the window.
    var rows: array[GroupIds.len + 1, OptionDoc]
    rows[0] = OptionDoc(id: "shortcuts.filter", label: "Filter, such as zoom or ctrl",
      explain: "Filter by key, description or group. The text is entered in this window.",
      available: true, refused: "The user types the filter in Keyboard shortcuts.")
    for group in ShortcutGroup:
      rows[ord(group) + 1] = OptionDoc(id: "shortcuts.group." & GroupIds[group], label: $group,
        explain: "Expand or collapse this group. Filtering opens matching groups.",
        available: true, refused: "The user opens and closes groups in Keyboard shortcuts.")
    rows
