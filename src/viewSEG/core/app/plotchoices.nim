## Temporary plot choices for the open project. Replacing the project drops them.

import std/options
import ../[command, displaypresets, panels]

type PlotChoices* = object ## Overrides that differ from the project document.
  presets: Option[seq[DisplayPreset]]

func presetOverride*(choices: PlotChoices): lent Option[seq[DisplayPreset]] {.inline.} =
  ## Borrows the list in effect when it differs from the document, even if empty.
  choices.presets

func edited(presets: seq[DisplayPreset]; cmd: Command; display: DisplaySettings;
    why: var string): seq[DisplayPreset] =
  case cmd.presetAction
  of paSave: saved(presets, cmd.presetName, display, why)
  of paRename: renamed(presets, cmd.presetName, cmd.presetNewName, why)
  of paDelete: deleted(presets, cmd.presetName, why)
  of paApply: raiseAssert "Apply does not edit the list"

proc editPreset*(choices: var PlotChoices; stored: var seq[DisplayPreset];
    live: seq[DisplayPreset]; cmd: Command; display: DisplaySettings; keep: bool;
    why: var string): bool =
  ## Edits the live list and replays an accepted window edit by name on the stored
  ## list. Returns whether the document changed. A conflict there leaves the edit
  ## in effect for this run alone. Reports a refusal or conflict in `why`.
  let next = edited(live, cmd, display, why)
  result = false
  if keep and why.len == 0:
    let replay = edited(stored, cmd, display, why)
    if why.len > 0:
      why = "Changed for this run only because in the project " & why
    elif not samePresets(stored, replay):
      stored = replay
      result = true
  if samePresets(next, stored):
    choices.presets = none(seq[DisplayPreset])
  else:
    choices.presets = some(next)
