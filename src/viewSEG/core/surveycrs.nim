## What a survey file's headers say of its coordinate system (`headCrsOf`),
## read from the start of the file only, as a proposal: **pure**, no
## coordinate library, nothing applied to a coordinate, and a datum the
## table (`crsnames`) lacks is named but proposes no code.
##
## - SPS: parseSEG's `crs` of H12 (datum), H18 (projection) and H19 (zone);
## - OGP P1/11: `parseCrsText` of the HC records, EPSG codes as stated;
## - P1/90: the text of H1400 and H1500; two that name different datums
##   propose nothing and set `datumsDisagree`;
## - SEG P1 (1983): "DATUM:", "SPHEROID:", "PROJECTION:" and "ZONE:" lines.
##
## `latLonOf` says whether the headers give the coordinates as angles (SPS
## H20 and H201 say degrees).

import std/strutils
import parseSEG
import crsnames, join

func quoted(line: string): string =
  line.strip

func valueOf(line: string; idLen: int): string =
  ## The text of a header record: from column 33 when the record reaches it
  ## and has text before it only as the record's name, else after its name.
  let from33 = if line.len > 32: line[32 .. ^1] else: ""
  if from33.strip.len > 0: from33.strip(chars = Whitespace + {';'})
  elif line.len > idLen: line[idLen .. ^1].strip(chars = Whitespace + {';'})
  else: ""

func setDatum(h: var HeadCrs; name: string) =
  h.datum = name
  h.datumEpsg = datumCodeOf(name)

proc fromSps(lines: openArray[string]; h: var HeadCrs) =
  var text = ""
  for line in lines:
    if line.len > 0 and line[0] in {'S', 'R', 'X', 'O'}: break
    if line.len > 0 and line[0] == 'H': text.add line & "\n"
  var c = CoordinateReference()
  try: c = parseSps(text).crs
  except CatchableError: discard # (header text never raises)
  h.setDatum c.datum.name.strip(chars = Whitespace + {';'})
  h.projection = c.projection.name
  h.zone = c.projection.zone
  for line in lines:
    for id in ["H12", "H18", "H19"]:
      if line.startsWith(id) and (line.len == id.len or line[id.len] notin Digits):
        h.said.add quoted(line)

proc fromP111(lines: openArray[string]; h: var HeadCrs) =
  var text = ""
  for line in lines:
    if line.startsWith("HC,"):
      text.add line & "\n"
      h.said.add quoted(line)
  var c = CoordinateReference()
  try: c = parseCrsText(text)
  except CatchableError: discard # (a header that says nothing)
  h.epsg = c.epsg
  h.setDatum c.datum.name
  h.projection = c.projection.name
  h.zone = c.projection.zone

proc fromP190(lines: openArray[string]; h: var HeadCrs) =
  var d1, d2 = ""
  for line in lines:
    if line.startsWith("H1400"):
      d1 = valueOf(line, 5)
      h.said.add quoted(line)
    elif line.startsWith("H1500"):
      d2 = valueOf(line, 5)
      h.said.add quoted(line)
  if d1.len > 0 and d2.len > 0 and plainName(d1) != plainName(d2):
    h.datumsDisagree = true
  elif d1.len > 0: h.setDatum d1
  elif d2.len > 0: h.setDatum d2

proc fromSegP1(lines: openArray[string]; h: var HeadCrs) =
  ## SEG P1 (1983): "KEY: value" lines, the informal convention of its
  ## example header. The datum is named by "DATUM:"; "SPHEROID:" only says
  ## the ellipsoid and names a datum when it is the only one given.
  var datum, spheroid = ""
  for line in lines:
    let colon = line.find(':')
    if colon > 0:
      let key = line[0 ..< colon].strip.toUpperAscii
      let value = line[colon + 1 .. ^1].strip
      if value.len > 0:
        case key
        of "DATUM":
          if datum.len == 0: datum = value
          h.said.add quoted(line)
        of "SPHEROID":
          if spheroid.len == 0: spheroid = value
          h.said.add quoted(line)
        of "PROJECTION":
          if h.projection.len == 0: h.projection = value
          h.said.add quoted(line)
        of "ZONE":
          if h.zone.len == 0: h.zone = value
          h.said.add quoted(line)
        else: discard
  h.setDatum datum

proc headCrsOf*(head: string; kind: JoinFileKind; whole = false): HeadCrs =
  ## What the start of a survey file, `head` (its first `HeadBytes` or
  ## fewer), says of its coordinate system. `whole`: `head` is the whole
  ## file. Never raises: a file that says nothing gives an empty `HeadCrs`.
  let lines = headLines(head, whole)
  var ogp = false
  for line in lines:
    if line.startsWith("HC,1,"): ogp = true
  if ogp and kind != jkCsv: fromP111(lines, result)
  else:
    case kind
    of jkSps: fromSps(lines, result)
    of jkP1:
      fromP190(lines, result)
      if result.datum.len == 0 and not result.datumsDisagree: fromSegP1(lines, result)
    of jkCsv: discard

proc latLonOf*(head: string; kind: JoinFileKind; whole = false): bool =
  ## Whether the headers give the coordinates as angles (SPS H20 and H201:
  ## degrees, arc seconds, or degrees, minutes and seconds).
  headUnitOf(head, kind, whole).unit in {suDegrees, suArcSeconds, suDms}
