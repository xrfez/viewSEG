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

type PresetEdit* = enum ## What a list edit did.
  peRefused             ## nothing: `why` says why
  peInEffect            ## the list in effect alone; `why` says why a window edit was not kept
  peStored              ## the list in effect and the stored list

proc editPreset*(choices: var PlotChoices; stored: var seq[DisplayPreset]; cmd: Command;
    display: DisplaySettings; keep: bool; why: var string): PresetEdit =
  ## Edits the list in effect (the override, else `stored`). When `keep`, replays the
  ## accepted edit by name on `stored`; a conflict there leaves the edit in effect for
  ## this run alone and says so in `why`.
  let next =
    if choices.presets.isSome: edited(choices.presets.get, cmd, display, why)
    else: edited(stored, cmd, display, why)
  if why.len > 0: return peRefused
  result = peInEffect
  if keep:
    let replay = edited(stored, cmd, display, why)
    if why.len > 0:
      why = "Changed for this run only because in the project " & why
    elif not samePresets(stored, replay):
      stored = replay
      result = peStored
  if samePresets(next, stored):
    choices.presets = none(seq[DisplayPreset])
  else:
    choices.presets = some(next)
