## Where a GeoTIFF lies and in which coordinate system, from the values of its tags. Pure:
## the caller reads the tags and the sidecar files and gives their values and text; nothing
## here opens a file, links a coordinate library or raises on any input (the values may be
## hostile). A refusal is a plain sentence naming the picture.
##
## Position, first source found wins:
## 1. the model transformation tag (16 numbers, last row 0 0 0 1);
## 2. the pixel scale (3) with the first of the tiepoints (6 numbers each);
## 3. a world file, only when the picture has neither tag.
##
## A raster type of "pixel is point" moves the tags' position half a pixel back, to the
## corner. A world file is always taken as the centre of the first pixel.
##
## System, first source found wins:
## 1. the EPSG code the GeoKeys give (a projected or a geographic one);
## 2. the WKT of an "ESRI PE String = " citation (a custom system);
## 3. the `.prj` text, only when the GeoKeys state nothing.
##
## Else nothing is stated. A code of 0 or 32767 (user-defined), or past 32766, is "not
## stated by code". The code is labelled EPSG only when a key gives it.

import std/[options, strutils]
import crsdef, worldfile
export worldfile.Affine, worldfile.apply, worldfile.determinant, worldfile.isUsable

const
  MaxKeyNotes = 8               ## the notes kept for keys that could not be read
  MaxGeoKeys* = 4096            ## the most keys in a directory
  MaxGeoDoubles* = 4096         ## the most values in the double parameters
  MaxGeoAscii* = 64 * 1024      ## the longest ASCII parameters
  MaxTiepointValues* = 6 * 4096 ## the most numbers in the tiepoint tag
  EsriPrefix = "ESRI PE String = "
  # tag numbers, where a key's value is kept
  LocDoubles = 34736'u16
  LocAscii = 34737'u16
  # key numbers
  KeyModelType = 1024'u16
  KeyRasterType = 1025'u16
  KeyGtCitation = 1026'u16
  KeyGeographic = 2048'u16
  KeyProjected = 3072'u16
  KeyProjMethod = 3074'u16      # ProjectionGeoKey
  KeyProjCoordTrans = 3075'u16
  KeyPcsCitation = 3073'u16
  KeyLinearUnits = 3076'u16
  UserDefined = 32767
  UsedKeys = {KeyModelType, KeyRasterType, KeyGeographic, KeyProjected, KeyLinearUnits}
  ShortKeys = UsedKeys
  CitationKeys = {KeyGtCitation, KeyPcsCitation}

type
  GeoTags* = object
    ## The tag values as read, each empty when the picture has not the tag.
    matrix*: seq[float64]      ## ModelTransformation (34264)
    scale*: seq[float64]       ## ModelPixelScale (33550)
    tiepoints*: seq[float64]   ## ModelTiepoint (33922)
    keyDirectory*: seq[uint16] ## GeoKeyDirectory (34735)
    keyDoubles*: seq[float64]  ## GeoDoubleParams (34736)
    keyAscii*: string          ## GeoAsciiParams (34737)

  RasterType* = enum
    rtArea  ## the tiepoint is a pixel's corner (the default)
    rtPoint ## the tiepoint is a pixel's centre

  PositionSource* = enum
    psNone
    psMatrix
    psScaleTiepoint
    psWorldFile

  PositionState* = enum
    pNone    ## the tags say nothing about it
    pRefused ## they do, and cannot be used: `problem` says why
    pFound

  PositionOutcome* = object
    state*: PositionState
    affine*: Affine
    source*: PositionSource
    problem*: string
    notes*: seq[string]

  GeoKeys* = object
    ## What the directory says, with -1 for a key it does not hold.
    modelType*, rasterType*, geographic*, projected*, linearUnits*: int
    userProjection*: bool             ## a user-defined projection is described (keys 3074 or 3075)
    gtCitation*, pcsCitation*: string ## "" when absent

  GeoKeysOutcome* = object
    ok*: bool
    keys*: GeoKeys
    problem*: string
    notes*: seq[string] ## keys left out for a fault

  CrsSource* = enum
    csNone     ## nothing states a system
    csCode     ## a GeoKey gives an EPSG code
    csCitation ## a citation holds a WKT
    csPrj      ## the `.prj` text

  CrsOutcome* = object
    ## `crs` when a system is stated. Else `said` may hold the citation that was kept for
    ## the words, and `problem` a refusal (a geocentric system).
    crs*: Option[SourceCrs]
    source*: CrsSource
    said*: string
    problem*: string
    notes*: seq[string]

  GeoFacts* = object
    affine*: Affine
    positionFrom*: PositionSource
    rasterType*: RasterType
    crs*: Option[SourceCrs]
    crsFrom*: CrsSource
    said*: string        ## the citation kept for the words when no system is stated
    linearUnitsKey*: int ## ProjLinearUnitsGeoKey (an EPSG unit code), -1 when absent
    notes*: seq[string]

  GeoOutcome* = object
    ok*: bool
    facts*: GeoFacts
    problem*: string ## the refusal, when not `ok`

func stemOf(name: string): string =
  let dot = name.rfind('.')
  if dot > 0:
    name[0 ..< dot]
  else:
    name

func allFinite(v: openArray[float64]): bool =
  for x in v:
    if not x.finiteNumber:
      return false
  true

func noPlace*(name: string): string =
  ## The sentence for a picture that says nothing about where it lies.
  name & " does not say where it lies (no GeoTIFF tags and no " & stemOf(name) &
    ".tfw beside it): viewSEG cannot place it."

func refusedPosition(name, why: string): PositionOutcome =
  PositionOutcome(state: pRefused, problem: name & why)

func nearlySame(t, o: Affine, width, height: int): bool =
  ## Corners of the picture agree to within one pixel.
  let size = max(abs(t.a) + abs(t.b), abs(t.d) + abs(t.e))       # a generous pixel length
  let w = float64(max(width, 1))
  let h = float64(max(height, 1))
  for (col, row) in [(0.0, 0.0), (w, 0.0), (0.0, h), (w, h)]:
    let p = t.apply(col, row)
    let q = o.apply(col, row)
    if abs(p.x - q.x) > size or abs(p.y - q.y) > size:
      return false
  true

func finished(name: string, t: Affine, source: PositionSource, rasterType: RasterType,
    notes: seq[string]): PositionOutcome =
  ## The shift of a pixel-is-point picture, and the check that the pixels have an area.
  var t = t
  if rasterType == rtPoint:
    t.c -= (t.a + t.b) / 2
    t.f -= (t.d + t.e) / 2
  if not t.isUsable:
    return refusedPosition(name, "'s position tags give its pixels no area " &
      "(or a number out of range).")
  PositionOutcome(state: pFound, affine: t, source: source, notes: notes)

func fromMatrix(name: string, matrix: openArray[float64], rasterType: RasterType):
    PositionOutcome =
  if matrix.len != 16:
    return refusedPosition(name, " has a model transformation of " & $matrix.len &
      " values instead of 16.")
  # the z column (2, 6, 10, 11) is not used, so it need not be finite
  for i in [0, 1, 3, 4, 5, 7, 12, 13, 14, 15]:
    if not matrix[i].finiteNumber:
      return refusedPosition(name, " has a position tag with a number that is not finite.")
  if matrix[12] != 0.0 or matrix[13] != 0.0 or matrix[14] != 0.0 or matrix[15] != 1.0:
    return refusedPosition(name, "'s model transformation is not a flat map " &
      "transformation (its last row is not 0 0 0 1).")
  let t = Affine(a: matrix[0], b: matrix[1], c: matrix[3], d: matrix[4], e: matrix[5],
    f: matrix[7])
  finished(name, t, psMatrix, rasterType, @[])

func fromScaleTiepoint(name: string, scale, tiepoints: openArray[float64],
    rasterType: RasterType): PositionOutcome =
  if tiepoints.len > MaxTiepointValues:
    return refusedPosition(name, " has " & $tiepoints.len &
      " tiepoint values; at most " & $MaxTiepointValues & " are read.")
  if tiepoints.len mod 6 != 0:
    return refusedPosition(name, " has a tiepoint tag of " & $tiepoints.len &
      " values, which is not a multiple of 6.")
  let n = tiepoints.len div 6
  if scale.len == 0:
    if n > 1:
      return refusedPosition(name, " is placed by " & $n &
        " control points, which viewSEG does not use yet.")
    return refusedPosition(name, " has a tiepoint but no pixel scale: " &
      "viewSEG cannot place it.")
  if scale.len != 3:
    return refusedPosition(name, " has a pixel scale of " & $scale.len &
      " values instead of 3.")
  if n == 0:
    return refusedPosition(name, " has a pixel scale but no tiepoint: " &
      "viewSEG cannot place it.")
  # I, J, K, X, Y, Z: picture position (I, J) is at map position (X, Y). K, Z, the scale's
  # z and the tiepoints after the first are not used, so they need not be finite.
  for x in [scale[0], scale[1], tiepoints[0], tiepoints[1], tiepoints[3], tiepoints[4]]:
    if not x.finiteNumber:
      return refusedPosition(name, " has a position tag with a number that is not finite.")
  var t = Affine(a: scale[0], e: -scale[1])
  t.c = tiepoints[3] - tiepoints[0] * t.a
  t.f = tiepoints[4] - tiepoints[1] * t.e
  var notes: seq[string] = @[]
  if n > 1:
    notes.add name & " has " & $n & " tiepoints; the first is used."
  finished(name, t, psScaleTiepoint, rasterType, notes)

func positionFromTags*(name: string, matrix, scale, tiepoints: openArray[float64],
    rasterType: RasterType, width, height: int): PositionOutcome =
  ## The position the tags give, or `pNone` when the picture has none of the three. A
  ## picture with a matrix and also a scale with a tiepoint is placed by the matrix when the
  ## two agree to within a pixel at the corners of `width` by `height`, and refused when
  ## they do not. The matrix wins over a scale or tiepoint that cannot be used.
  if matrix.len == 0 and scale.len == 0 and tiepoints.len == 0:
    return PositionOutcome(state: pNone)
  if width < 1 or height < 1:
    return refusedPosition(name, " has no size: viewSEG cannot place it.")
  if matrix.len == 0:
    return fromScaleTiepoint(name, scale, tiepoints, rasterType)
  result = fromMatrix(name, matrix, rasterType)
  if result.state == pFound and scale.len > 0 and tiepoints.len > 0:
    let s = fromScaleTiepoint(name, scale, tiepoints, rasterType)
    if s.state == pFound and not result.affine.nearlySame(s.affine, width, height):
      return refusedPosition(name, " states its position twice (a transformation and a " &
        "pixel scale with a tiepoint) and the two disagree: viewSEG cannot place it.")

func positionFromWorldFile*(name, text: string): PositionOutcome =
  ## The position a world file's text gives.
  let w = parseWorldFile(text)
  if w.ok:
    var notes: seq[string] = @[]
    for n in w.notes:
      notes.add name & ": " & n & "."
    PositionOutcome(state: pFound, source: psWorldFile, affine: w.affine, notes: notes)
  else:
    refusedPosition(name, ": " & w.problem & ".")

func readGeoKeys*(name: string, directory: openArray[uint16],
    doubles: openArray[float64], ascii: string): GeoKeysOutcome =
  ## Checks the directory (version 1; every key's place, count and index inside its array;
  ## each text value ends at "|" or a zero byte) and takes the keys the system and the
  ## raster type need. An empty directory is fine and holds no key.
  ##
  ## A fault in the header or the key count refuses the directory, and so does a fault in
  ## a key that is used (1024, 1025, 2048, 3072, 3076). A fault in any other key is a note
  ## and the key is left out; for a citation (1026, 3073) that means no citation. A key
  ## repeated with another value is a fault too.
  result = GeoKeysOutcome()
  result.keys = GeoKeys(modelType: -1, rasterType: -1, geographic: -1, projected: -1,
    linearUnits: -1)
  template refuse(why: string) =
    result.problem = name & "'s GeoKey directory " & why & "."
    result.keys = GeoKeys()
    result.notes = @[]
    return
  if directory.len == 0:
    result.ok = true
    return
  if directory.len < 4:
    refuse "is cut short (" & $directory.len & " numbers)"
  if directory[0] != 1:
    refuse "has version " & $directory[0] & " instead of 1"
  let count = int(directory[3])
  if count > MaxGeoKeys:
    refuse "holds " & $count & " keys; at most " & $MaxGeoKeys & " are read"
  if 4 + 4 * count > directory.len:
    refuse "says it holds " & $count & " keys, but it has room for " &
      $((directory.len - 4) div 4)
  if doubles.len > MaxGeoDoubles or ascii.len > MaxGeoAscii:
    refuse "has parameter arrays longer than are read"
  var seen: seq[(uint16, string)] = @[]
  var faults = 0
  for i in 0 ..< count:
    let at = 4 + 4 * i
    let key = directory[at]
    let loc = directory[at + 1]
    let n = int(directory[at + 2])
    let off = int(directory[at + 3])
    let used = key in UsedKeys
    template fault(why: string) =
      if used:
        refuse why
      inc faults
      if faults <= MaxKeyNotes:
        result.notes.add name & "'s GeoKey directory " & why & "; the key is not used."
      continue
    var text = ""
    var value = -1
    var shown = ""
    if loc == 0:
      if n != 1:
        fault "gives key " & $key & " a count of " & $n & " in place"
      value = off
      shown = "v" & $value
    elif loc == LocDoubles:
      if n < 1 or off + n > doubles.len:
        fault "gives key " & $key & " values (" & $off & ", " & $n & ") outside its " &
          $doubles.len & " numbers"
      if not doubles.toOpenArray(off, off + n - 1).allFinite:
        fault "gives key " & $key & " a value that is not finite"
      shown = "d" & $doubles.toOpenArray(off, off + n - 1)
    elif loc == LocAscii:
      if n < 1 or off + n > ascii.len:
        fault "gives key " & $key & " text (" & $off & ", " & $n & ") outside its " &
          $ascii.len & " characters"
      if ascii[off + n - 1] notin {'|', '\0'}:
        fault "gives key " & $key & " text with no | at its end"
      text = ascii[off ..< off + n - 1]
      shown = "t" & text
    else:
      fault "keeps key " & $key & " in tag " & $loc & ", which holds no GeoKey values"
    # a short is used in place, a citation as text
    if key in ShortKeys and loc != 0:
      fault "keeps key " & $key & " away from the directory, where it is not read"
    if key in CitationKeys and loc != LocAscii:
      fault "gives key " & $key & " as something other than text"
    var first = -1
    for j in 0 ..< seen.len:
      if seen[j][0] == key:
        first = j
        break
    if first >= 0:
      if seen[first][1] != shown:
        fault "states key " & $key & " twice with different values"
      continue
    seen.add (key, shown)
    case key
    of KeyModelType: result.keys.modelType = value
    of KeyRasterType: result.keys.rasterType = value
    of KeyGeographic: result.keys.geographic = value
    of KeyProjected: result.keys.projected = value
    of KeyLinearUnits: result.keys.linearUnits = value
    of KeyGtCitation: result.keys.gtCitation = text
    of KeyPcsCitation: result.keys.pcsCitation = text
    of KeyProjMethod, KeyProjCoordTrans: result.keys.userProjection = true
    else: discard
  if faults > MaxKeyNotes:
    result.notes.add "and " & $(faults - MaxKeyNotes) & " more keys were not read."
  result.ok = true

func rasterTypeOf*(keys: GeoKeys, notes: var seq[string], name: string): RasterType =
  ## The raster type the keys give; area when absent (an unknown value is area, with a note).
  case keys.rasterType
  of 2:
    rtPoint
  of -1, 1:
    rtArea
  else:
    notes.add name & " has raster type " & $keys.rasterType &
      ", which is not known; its tiepoint is taken as a pixel corner."
    rtArea

func said80(s: string): string =
  ## The first 80 bytes, cut before a UTF-8 character rather than inside it, with each
  ## control character made a space.
  var cut = s.len
  if cut > 80:
    cut = 80
    while cut > 0 and (ord(s[cut]) and 0xC0) == 0x80:
      dec cut
  result = s[0 ..< cut]
  for ch in result.mitems:
    if ch < ' ' or ch == '\x7f':
      ch = ' '

func codeFromKey(value: int): bool =
  ## An EPSG code a key states (not 0, not user-defined, not out of range).
  value >= 1 and value <= 32766

func crsFromKeys*(name: string, keys: GeoKeys, prjText = none(string)): CrsOutcome =
  ## The system the keys state, else the `.prj` text, else none. The model type says whether
  ## the projected or the geographic key is read. When it is absent, 0 or user-defined and
  ## exactly one of the two holds a code, that code is used, with a note; when both do, no
  ## system is stated.
  result = CrsOutcome(crs: none(SourceCrs), source: csNone)
  var code = -1
  var keyName = ""
  case keys.modelType
  of 3:
    result.problem = name & " is in a geocentric coordinate system, which viewSEG does " &
      "not use."
    return
  of 1:
    code = keys.projected
    keyName = "ProjectedCRSGeoKey"
  of 2:
    code = keys.geographic
    keyName = "GeographicTypeGeoKey"
  else:
    # no model type: a code in one of the two keys says which it is
    let p = keys.projected.codeFromKey
    let g = keys.geographic.codeFromKey
    # the geographic code stands for the picture only when no projection is stated or
    # described: 3072 absent or 0, and no 3074 or 3075
    let projectionStated = keys.projected notin [-1, 0] or keys.userProjection
    if p and g:
      result.notes.add name & " names both EPSG:" & $keys.projected & " (projected) and " &
        "EPSG:" & $keys.geographic & " (geographic) without saying which applies; " &
        "neither is used."
    elif p:
      code = keys.projected
      keyName = "ProjectedCRSGeoKey"
      result.notes.add name & " names EPSG:" & $code &
        " but not whether it is projected or geographic; the code is used."
    elif g and not projectionStated:
      code = keys.geographic
      keyName = "GeographicTypeGeoKey"
      result.notes.add name & " names EPSG:" & $code &
        " but not whether it is projected or geographic; the code is used."
    elif g:
      result.notes.add name & " is projected by a user-defined projection; its geographic " &
        "base EPSG:" & $keys.geographic & " is not its system and is not used."
  if code.codeFromKey:
    result.crs = some(SourceCrs(def: CrsDef(code: "EPSG:" & $code), origin: coHeader,
      said: "GeoKey " & keyName & " " & $code))
    result.source = csCode
    return
  for (key, value) in [("ProjectedCRSGeoKey", keys.projected),
      ("GeographicTypeGeoKey", keys.geographic)]:
    if value notin [-1, 0, UserDefined] and not value.codeFromKey:
      result.notes.add name & " has " & key & " " & $value &
        ", which is not an EPSG code; it is not used."
  # Not stated by code (0, user-defined, absent, out of range): a citation may hold WKT.
  for cit in [keys.pcsCitation, keys.gtCitation]:
    if cit.len == 0:
      continue
    if result.said.len == 0:
      result.said = cit.said80
    if cit.startsWith(EsriPrefix):
      let wkt = cit[EsriPrefix.len .. ^1].strip
      let why = if wkt.len == 0: "it is empty" else: wktTextProblem(wkt)
      if why.len > 0:
        result.notes.add name & "'s coordinate system citation cannot be used: " & why &
          "."
        continue
      result.crs = some(SourceCrs(def: CrsDef(wkt: wkt, custom: true), origin: coHeader,
        said: cit.said80))
      result.source = csCitation
      return
  if prjText.isSome:
    let p = parsePrj(prjText.get)
    if p.ok:
      result.crs = some(SourceCrs(def: CrsDef(wkt: p.wkt, custom: true), origin: coHeader,
        said: stemOf(name) & ".prj"))
      result.source = csPrj
    else:
      result.notes.add name & ": " & p.problem & "."

func georeference*(name: string, width, height: int, tags: GeoTags,
    worldText = none(string), prjText = none(string)): GeoOutcome =
  ## Position and system together. `worldText` and `prjText` are the sidecar files' text
  ## when the caller found them. The tags win over a world file; when they differ by more
  ## than a pixel at a corner, a note says so.
  result = GeoOutcome()
  let k = readGeoKeys(name, tags.keyDirectory, tags.keyDoubles, tags.keyAscii)
  if not k.ok:
    result.problem = k.problem
    return
  if width < 1 or height < 1:
    result.problem = name & " has no size: viewSEG cannot place it."
    return
  var f = GeoFacts(linearUnitsKey: k.keys.linearUnits)
  f.notes.add k.notes
  f.rasterType = k.keys.rasterTypeOf(f.notes, name)
  var pos = positionFromTags(name, tags.matrix, tags.scale, tags.tiepoints, f.rasterType,
    width, height)
  case pos.state
  of pRefused:
    result.problem = pos.problem
    return
  of pNone:
    if worldText.isNone:
      result.problem = noPlace(name)
      return
    pos = positionFromWorldFile(name, worldText.get)
    if pos.state != pFound:
      result.problem = pos.problem
      return
  of pFound:
    if worldText.isSome:
      let w = positionFromWorldFile(name, worldText.get)
      if w.state == pFound and not pos.affine.nearlySame(w.affine, width, height):
        pos.notes.add name & "'s world file places it more than a pixel away from its " &
          "tags; the tags are used."
  f.affine = pos.affine
  f.positionFrom = pos.source
  f.notes.add pos.notes
  let c = crsFromKeys(name, k.keys, prjText)
  if c.problem.len > 0:
    result.problem = c.problem
    return
  f.crs = c.crs
  f.crsFrom = c.source
  f.said = c.said
  f.notes.add c.notes
  result.facts = f
  result.ok = true
