## Settings edits shared by the keep-level option commands.

import ../[command, noisearea, settings]

func noiseOptionsOf*(noise: NoiseSettings): NoiseOptions =
  ## The global values a partial command keeps when it omits a field.
  NoiseOptions(choice: NoiseOptionChoice(noise.choice), edgeMs: noise.edgeMs, radius: noise.radius)

func optionProblem*(cmd: Command): string =
  ## An invalid value refuses the entire options edit. An empty string admits it.
  if cmd.kind == ckNoiseOptions:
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
