## The Settings window's labels, tooltips and current values for its named read.

import agentlevels, itempool, noisearea, optiondocs, settings, units

type
  SettingsOption* = enum ## Settings rows in draw order, apart from the thread menu entries.
    soUnits = "settings.units"
    soMetric = "settings.unit.metric"
    soImperial = "settings.unit.imperial"
    soThreads = "settings.threads"
    soNoiseAuto = "noise.choice"
    soNoiseTime = "settings.noise.choice.time"
    soTimeBox = "noise.edge-ms"
    soNoiseRadius = "settings.noise.choice.radius"
    soRadiusBox = "noise.radius"
    soNoiseSteps = "settings.noise.steps"
    soStepsBox = "settings.noise.steps.count"
    soAllLines = "settings.noise.all-lines"
    soFallback = "settings.noise.fallback"
    soTemplate = "settings.noise.template-only"
    soLook = "settings.agent.look"
    soChange = "settings.agent.change"
    soKeep = "settings.agent.keep"
    soWrite = "settings.agent.write"

const
  UnitOptions: array[UnitSystem, SettingsOption] = [soMetric, soImperial]
  NoiseOptions: array[NoiseChoice, SettingsOption] =
    [soNoiseAuto, soNoiseTime, soNoiseRadius, soNoiseSteps]
  LevelOptions: array[AgentLevel, SettingsOption] = [soLook, soChange, soKeep, soWrite]
  UnitsRefusal = "Choose the units in Project > Program settings."
  ThreadsRefusal = "Choose the thread count in Project > Program settings."
  NoiseRefusal = "Change this value in Project > Program settings."
  LevelRefusal = "Only the user can change the agent level, in Project > Program settings."
  ThreadHelp = "How many files the folder reports (Missing traces, Trace quality and Vibrator " &
    "QC of a folder) read at once. More is faster and uses more memory; 1 reads one file at " &
    "a time. The result is the same whatever the number. A report already running keeps the " &
    "number it started with."
  StepsHelp* = "The traces within this many stations of the source, along each receiver " &
    "line, are left out of the judgement. Each line is counted on its own: the count never " &
    "runs onto another receiver line."
    ## The tooltip of the stations choice and its boxes.
  AllLinesHelp* = "For a count of stations: every receiver line is counted on its own. Off, a " &
    "line counts only when the shot is loud on it. The automatic choice falls back to the " &
    "count (default 8) when it has neither a model nor offsets."
    ## The tooltip of the every-line checkbox.
  TemplateOnlyHelp* = "With a relation file, the record's template is the stations it plans " &
    "for the record. Traces outside it are not judged for noise, and do not count in what " &
    "the others are judged against. Off, every trace is judged. Without a relation file " &
    "there is no template, and every trace is judged."
    ## The tooltip of the template checkbox.
  AllLinesLabel* = "Count on every line, not only the lines the shot reaches"
    ## The label of the every-line checkbox, shared with the Project window.
  TemplateOnlyLabel* = "Only inside the template, when a relation file gives one"
    ## The label of the template checkbox, shared with the Project window.

func levelLabel*(level: AgentLevel): string =
  ## The radio button's text for the level.
  case level
  of alLook: "Look"
  of alChange: "Change"
  of alKeep: "Keep"
  of alWrite: "Write"

func levelLine*(level: AgentLevel): string =
  ## The description drawn beside the radio and in its tooltip.
  case level
  of alLook: "Read what is shown; change nothing."
  of alChange: "Change what is shown, for this session; nothing is kept."
  of alKeep: "Also change what the project and the settings keep, and keep trace edits and " &
    "Treat as with the file. (the default)"
  of alWrite: "Also request supported file writes outside the project."

func settingsOption*(u: UnitSystem): SettingsOption {.inline.} =
  ## The Units radio row for this system.
  UnitOptions[u]

func settingsOption*(choice: NoiseChoice): SettingsOption {.inline.} =
  ## The noise-area radio row for this choice.
  NoiseOptions[choice]

func settingsOption*(level: AgentLevel): SettingsOption {.inline.} =
  ## The Agent radio row for this level.
  LevelOptions[level]

func onOff(on: bool): string {.inline.} =
  if on: "on" else: "off"

func settingsThreadDoc*(n: range[0..MaxItemThreads]; chosen: int): OptionDoc =
  ## The menu entry for this thread count. Zero uses the automatic count.
  OptionDoc(id: "settings.threads." & $n, available: true, refused: ThreadsRefusal,
    label: (if n == 0: "Automatic (" & $defaultItemThreads() & ")" else: $n),
    explain: ThreadHelp, value: onOff(chosen == n))

func levelRow(level, live: AgentLevel): OptionDoc =
  ## The Agent radio row for `level`, on when it is the live one.
  OptionDoc(label: levelLabel(level), explain: levelLine(level), value: onOff(level == live),
    refused: LevelRefusal)

func settingsDocs*(s: Settings; level: AgentLevel): array[SettingsOption, OptionDoc] =
  ## The window's rows for the program settings and the live agent level.
  let noise = s.noise.noiseDocs(ndSettings)
  var autoRow = noise[0]
  autoRow.value = onOff(s.noise.choice == ncAuto)
  let choiceArgs = " Use settingsOptions.noiseOptions as noiseOptions."
  result = [
    soUnits: OptionDoc(label: "Units", value: systemName(s.units), refused: UnitsRefusal,
      explain: "How the Vibrator window shows masses (kg or lb) and forces (N or lbf), and how a " &
        "mass box reads what you type. What is saved stays in kilograms and newtons. " &
        "Distances, offsets and velocities are not changed by it."),
    soMetric: OptionDoc(label: systemName(usMetric), value: onOff(s.units == usMetric),
      refused: UnitsRefusal, explain: "Kilograms, metres per second, newtons (the default)"),
    soImperial: OptionDoc(label: systemName(usImperial), value: onOff(s.units == usImperial),
      refused: UnitsRefusal, explain: "Pounds, feet per second, pounds-force"),
    soThreads: OptionDoc(label: "Threads for folder reports", value: $s.itemThreads,
      refused: ThreadsRefusal, explain: ThreadHelp),
    soNoiseAuto: autoRow,
    soNoiseTime: OptionDoc(label: $ncTime, explain: noise[1].explain,
      value: onOff(s.noise.choice == ncTime),
      change: noise[0].change & choiceArgs & " Set choice to time."),
    soTimeBox: noise[1],
    soNoiseRadius: OptionDoc(label: $ncRadius, explain: noise[2].explain,
      value: onOff(s.noise.choice == ncRadius),
      change: noise[0].change & choiceArgs & " Set choice to radius."),
    soRadiusBox: noise[2],
    soNoiseSteps: OptionDoc(label: $ncSteps, explain: StepsHelp,
      value: onOff(s.noise.choice == ncSteps),
      change: noise[0].change & choiceArgs & " Set choice to steps."),
    soStepsBox: OptionDoc(label: "stations either side of the source", explain: StepsHelp,
      value: $s.noise.steps, unit: "stations", refused: NoiseRefusal),
    soAllLines: OptionDoc(label: AllLinesLabel,
      explain: AllLinesHelp,
      value: onOff(s.noise.allLines), refused: NoiseRefusal),
    soFallback: OptionDoc(label: "Fallback count when nothing better is known:",
      explain: StepsHelp, value: $s.noise.steps, unit: "stations", refused: NoiseRefusal),
    soTemplate: OptionDoc(label: TemplateOnlyLabel,
      explain: TemplateOnlyHelp,
      value: onOff(s.noise.templateOnly), refused: NoiseRefusal),
    soLook: levelRow(alLook, level), soChange: levelRow(alChange, level),
    soKeep: levelRow(alKeep, level), soWrite: levelRow(alWrite, level)]
  result[soNoiseAuto].change.add choiceArgs & " Set choice to auto."
  result[soTimeBox].change.add choiceArgs & " Set edgeMs."
  result[soRadiusBox].change.add choiceArgs & " Set radius."
  for option in SettingsOption:
    result[option].id = $option
    result[option].available = true

iterator settingsRows*(s: Settings; level: AgentLevel): OptionDoc =
  ## Rows in draw order, including all menu entries and the automatic fallback.
  let rows = s.settingsDocs(level)
  for option in soUnits..soThreads: yield rows[option]
  for n in 0..MaxItemThreads: yield settingsThreadDoc(n, s.itemThreads)
  for option in soNoiseAuto..soWrite: yield rows[option]
