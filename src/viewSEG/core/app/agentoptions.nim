## Settings edits shared by the keep-level option commands.

import std/[options, strutils]
import ../[command, foldsplit, geometry, mapkinds, noisearea, settings, tracetable]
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

func classCount(offsets: string): int =
  max(0, parseEdges(offsets).edges.len - 1)

func sectorLimit(sectors: int): int =
  if sectors >= MinSectors: sectors else: 0

func foldProblem(fold: FoldEdit; map: MapOptions; origin: CommandOrigin): string =
  # The Map boxes accept smaller positive sizes than the command interface.
  let minimum = if origin == coWindow: 0.0 else: 1e-6
  let low = if origin == coWindow: "0" else: "1e-6"
  for (name, value) in [("along", fold.along), ("across", fold.across)]:
    let size = value.get(0.0)
    if not (size == 0 or size in minimum..1e12):
      return "mapOptions.fold." & name & " needs 0 for the natural bin size, or a number " &
        "from " & low & " to 1e12"
  let sectors = parseSectors($fold.sectors.get(map.foldSectors))
  if sectors.error.len > 0:
    return "mapOptions.fold.sectors: " & sectors.error
  let offsets = parseEdges(fold.offsets.get(map.foldOffsets))
  if offsets.error.len > 0:
    return "mapOptions.fold.offsets: " & offsets.error
  let classes = max(0, offsets.edges.len - 1)
  if fold.offsetClass.isSome and fold.offsetClass.get notin 0 .. classes:
    return "mapOptions.fold.offsetClass needs a whole number from 0 to " & $classes
  let cap = sectorLimit(sectors.sectors)
  if fold.sector.isSome and fold.sector.get notin 0 .. cap:
    return "mapOptions.fold.sector needs a whole number from 0 to " & $cap
  if fold.offsetClass.get(0) > 0 and fold.sector.get(0) > 0:
    return "mapOptions.fold: choose an offset class or an azimuth sector, not both"
  result = ""

func offsetEdges(text: string): string =
  # Use the canonical form of validated offset edges.
  edgesText(parseEdges(text).edges)

proc applyMapOptions(m: var MapOptions; edit: MapOptionEdit) =
  let t = edit.spreadTemplate
  let was = m.spreadTemplate
  m.spreadTemplate = bounded(TemplateSpec(shape: t.shape.get(was.shape),
    lines: t.lines.get(was.lines), channels: t.channels.get(was.channels),
    inlineHalf: t.inlineHalf.get(was.inlineHalf), crosslineHalf: t.crosslineHalf.get(
        was.crosslineHalf)))
  let f = edit.fold
  if f.layer.isSome:
    let layer = f.layer.get
    m.foldLayer = layer == flPreplot
    m.foldActual = layer == flActual
    m.foldDifference = layer == flDifference
  m.foldStored = f.stored.get(m.foldStored)
  if f.stored.get(false) and not f.layer.isSome and
      not (m.foldLayer or m.foldActual or m.foldDifference):
    m.foldActual = true
  let oldOffsets = m.foldOffsets
  let oldSectors = m.foldSectors
  m.foldOffsets = f.offsets.map(offsetEdges).get(m.foldOffsets)
  m.foldOffsetClass = f.offsetClass.get(m.foldOffsetClass)
  m.foldSectors = f.sectors.get(m.foldSectors)
  m.foldSector = f.sector.get(m.foldSector)
  if f.offsetClass.get(0) > 0:
    m.foldSector = 0
  elif f.sector.get(0) > 0:
    m.foldOffsetClass = 0
  else:
    if m.foldOffsets != oldOffsets and m.foldOffsetClass > classCount(m.foldOffsets):
      m.foldOffsetClass = 0
    if m.foldSectors != oldSectors and m.foldSector > sectorLimit(m.foldSectors):
      m.foldSector = 0
  m.colourBy = edit.colourBy.get(m.colourBy)
  m.colourSide = ord(edit.colourSide.get(MapColourSide(m.colourSide)))
  m.colourComponent = ord(edit.colourComponent.get(MapColourComponent(m.colourComponent + 1))) - 1
  m.folderShots = edit.folderShots.get(m.folderShots)

func optionProblem*(cmd: Command; map: MapOptions): string =
  ## An invalid value refuses the entire options edit. An empty string admits it.
  ## `map` is the fold already in effect, so a pick is judged after this edit.
  result = ""
  if cmd.kind == ckHeadersOptions:
    result = headersProblem(cmd.headersOptions)
  elif cmd.kind == ckMapOptions:
    result = foldProblem(cmd.mapOptions.fold, map, cmd.origin)
  elif cmd.kind == ckComponentColours:
    result = componentColourProblem(cmd.componentColours)
  elif cmd.kind == ckNoiseOptions:
    for (name, value) in [("edgeMs", cmd.noiseOptions.edgeMs), ("radius", cmd.noiseOptions.radius)]:
      if not (value > 0 and value < Inf):
        return "noiseOptions." & name & " must be a positive finite number"

proc applyOptions*(s: var Settings; cmd: Command) =
  ## Applies the settings fields of a validated option command to one copy of the settings.
  ## Fold bin sizes belong to the project document.
  case cmd.kind
  of ckFollowLatest:
    s.files.followLatest = cmd.followLatest
  of ckMapOptions:
    s.map.applyMapOptions(cmd.mapOptions)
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
