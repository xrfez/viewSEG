## Temporary plot choices for the open project. Replacing the project drops them.

import std/options
import ../[command, displaypresets, panels, processing]

type PlotChoices* = object ## Overrides that differ from the project document.
  presets: Option[seq[DisplayPreset]]
  filters: Option[Processing]
  model: Option[BreakModel]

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


func effectiveProcessing*(choices: PlotChoices; stored: Processing): Processing {.inline.} =
  ## Returns the session's filters when they differ from the project.
  choices.filters.get(stored)

func band(p: Processing): (PassBand, float64, float64, float64, float64) =
  (p.band, p.f1, p.f2, p.f3, p.f4)

func replay(base, before, after: Processing): Processing =
  # A band and its four corners form one group, as do the parts of the low-end choice. Raw
  # belongs to the panel.
  result = base
  if after.dc != before.dc: result.dc = after.dc
  if band(after) != band(before):
    (result.band, result.f1, result.f2, result.f3, result.f4) = band(after)
  if after.notches != before.notches: result.notches = after.notches
  if after.aux != before.aux: result.aux = after.aux
  if after.geophone != before.geophone: result.geophone = after.geophone

proc editProcessing*(choices: var PlotChoices; stored: var Processing; before, after: Processing;
    keep: bool): bool =
  ## Replays changed groups on the filters in effect and, when `keep`, on the project.
  ## Returns whether the project changed.
  let next = replay(choices.effectiveProcessing(stored), before, after)
  if keep:
    let saved = replay(stored, before, after)
    result = saved != stored
    stored = saved
  choices.filters = if next == stored: none(Processing) else: some(next)

func effectiveBreakModel*(choices: PlotChoices; stored: BreakModel): BreakModel {.inline.} =
  ## Returns the model in effect: the temporary one, else `stored`.
  choices.model.get(stored)

proc editBreakModel*(choices: var PlotChoices; stored: var BreakModel; model: BreakModel;
    keep: bool): bool =
  ## Sets the model in effect and, when `keep`, the project's model.
  ## Returns whether the stored model changed.
  if keep:
    result = stored != model
    stored = model
  choices.model = if model == stored: none(BreakModel) else: some(model)
