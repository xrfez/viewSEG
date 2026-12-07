## Settings edits shared by the keep-level option commands.

import std/strutils
import ../[command, geometry, noisearea, settings, tracetable]
from ../settingsnif import colourText

func noiseOptionsOf*(noise: NoiseSettings): NoiseOptions =
  ## The global values a partial command keeps when it omits a field.
  NoiseOptions(choice: NoiseOptionChoice(noise.choice), edgeMs: noise.edgeMs, radius: noise.radius)

func headersOptionsOf*(view: HeadersView): HeadersView =
  ## The values a partial command keeps when it omits a field. Description is
  ## included: the window never hides it, whatever a settings file says.
  result = view
  result.columns.incl hcDescription

func componentColourOptionsOf*(colours: array[4, Rgba]): ComponentColourOptions =
  ## The colours a partial command keeps when it omits a field, each as it is
  ## (with its alpha when a settings file gave one that is not opaque).
  ComponentColourOptions(hydrophone: colourText(colours[0]), vertical: colourText(colours[1]),
    inline: colourText(colours[2]), crossline: colourText(colours[3]))

func texts(options: ComponentColourOptions): array[4, string] =
  ## In the order of `Settings.componentColours`.
  [options.hydrophone, options.vertical, options.inline, options.crossline]

func componentColourProblem(options: ComponentColourOptions): string =
  result = ""
  const names = ["hydrophone", "vertical", "inline", "crossline"]
  for i, text in options.texts:
    var c = Rgba()
    if not parseColor(text.strip, c):
      return "componentColours." & names[i] & ": a colour is written #rrggbb (as #ff8000) or #rgb"

func headersProblem(view: HeadersView): string =
  ## What the Headers window's controls cannot give, or a settings file would not read back.
  result = ""
  if hcDescription notin view.columns:
    return "headersOptions.columns: " & $hcDescription & " is always shown"
  if view.tableFields.len > MaxTableColumns:
    return "headersOptions.tableFields: a table shows " & $MaxTableColumns & " columns at most"
  for i, name in view.tableFields:
    if name.len notin 1..MaxTableFieldName or name.contains({'\0'..'\31', '\127'}):
      return "headersOptions.tableFields: entry " & $(i + 1) & " is not a field's name"
    if name in view.tableFields.toOpenArray(0, i - 1):
      return "headersOptions.tableFields: " & name & " is given twice"

func optionProblem*(cmd: Command): string =
  ## An invalid value refuses the entire options edit. An empty string admits it.
  result = ""
  if cmd.kind == ckHeadersOptions:
    result = headersProblem(cmd.headersOptions)
  elif cmd.kind == ckComponentColours:
    result = componentColourProblem(cmd.componentColours)
  elif cmd.kind == ckNoiseOptions:
    for (name, value) in [("edgeMs", cmd.noiseOptions.edgeMs), ("radius", cmd.noiseOptions.radius)]:
      if not (value > 0 and value < Inf):
        return "noiseOptions." & name & " must be a positive finite number"

proc applyOptions*(s: var Settings; cmd: Command) =
  ## Applies a validated option command to one copy of the settings.
  case cmd.kind
  of ckNoiseOptions:
    let options = cmd.noiseOptions
    s.noise.choice = NoiseChoice(options.choice)
    s.noise.edgeMs = options.edgeMs
    s.noise.radius = options.radius
  of ckHeadersOptions:
    s.headers = cmd.headersOptions
  of ckShotLogOptions:
    s.shotLog = cmd.shotLogOptions
  of ckComponentColours:
    for i, text in cmd.componentColours.texts:
      var c = Rgba()
      # A colour the command leaves as it is keeps its alpha; a new one is opaque, as the
      # window's are.
      if parseColor(text.strip, c) and c != s.componentColours[i]:
        c.a = 255
        s.componentColours[i] = c
  of ckReportOptions:
    let options = cmd.reportOptions
    case cmd.reportWindow
    of rwQuality:
      s.quality = QualityView(folder: options.folder, subfolders: options.subfolders,
        untold: options.untold)
    of rwMissing:
      s.missing = MissingView(folder: options.folder, subfolders: options.subfolders,
        untold: options.untold)
  else: discard
