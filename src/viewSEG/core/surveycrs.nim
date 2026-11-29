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

func datumField(line: string): string =
  ## The datum name of a P1/90 H1400 or H1500 record: its columns 33 to 44
  ## (12 characters), trimmed. The layout is taken from the SPS H12 copy of
  ## it and was not checked against the P1/90 text. A name that runs past
  ## column 44 (non-blank in columns 44 and 45) is cut: nothing is read.
  if line.len > 44 and line[43] != ' ' and line[44] != ' ': ""
  elif line.len > 32: line[32 ..< min(line.len, 44)].strip
  else: ""

func setDatum(h: var HeadCrs; name: string) =
  h.datum = name
  h.datumEpsg = datumCodeOf(name)

proc fromSps(lines: openArray[string]; h: var HeadCrs) =
  var text = ""
  var names: seq[string]
  var unreadable = false # an H12 with content whose datum cannot be read
  var records = 0
  for line in lines:
    if line.len > 0 and line[0] in {'S', 'R', 'X', 'O'}: break
    if line.len > 0 and line[0] == 'H':
      text.add line & "\n"
      for id in ["H12", "H18", "H19"]:
        if line.startsWith(id) and (line.len == id.len or line[id.len] notin Digits):
          h.said.add quoted(line)
      if line.startsWith("H12") and (line.len == 3 or line[3] notin Digits):
        var n = ""
        try: n = parseSps(line & "\n").crs.datum.name.strip(chars = Whitespace + {';'})
        except CatchableError: discard
        if n.len > 0: names.add n
        elif line[3 .. ^1].strip.len > 0: unreadable = true
        inc records
  var c = CoordinateReference()
  try: c = parseSps(text).crs
  except CatchableError: discard # (header text never raises)
  for n in names:
    if plainName(n) != plainName(names[0]): h.datumsDisagree = true
  # with several H12 records, one that cannot be read counts against the rest
  if not h.datumsDisagree and not (records > 1 and unreadable): h.setDatum c.datum.name.strip(
      chars = Whitespace + {';'})
  h.projection = c.projection.name
  h.zone = c.projection.zone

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
  if c.datum.epsg != 0:
    ## the code is the stronger statement: a code the table lacks proposes
    ## nothing, and a code and a name that name different datums disagree
    let byCode = datumCodeOfEpsg(c.datum.epsg)
    if byCode != 0 and h.datumEpsg != 0 and h.datumEpsg != byCode:
      h.datumsDisagree = true
      h.datumEpsg = 0
    else: h.datumEpsg = byCode
  h.projection = c.projection.name
  h.zone = c.projection.zone

proc fromP190(lines: openArray[string]; h: var HeadCrs) =
  ## H1400 and H1500 name the datum in their columns 33-44. Both naming the
  ## same one, or one record alone naming one, propose it; two that differ set
  ## `datumsDisagree`; one blank against one named, or a blank alone, name
  ## nothing (`said` says which record).
  var present: seq[(string, string)] # record id, datum field
  for line in lines:
    for id in ["H1400", "H1500"]:
      if line.startsWith(id):
        present.add (id, datumField(line))
        h.said.add quoted(line)
  var named: seq[string]
  for (id, d) in present:
    if d.len > 0: named.add d
    else: h.said.add id & " names no datum"
  if named.len == present.len and named.len > 0:
    for n in named:
      if plainName(n) != plainName(named[0]): h.datumsDisagree = true
    if not h.datumsDisagree: h.setDatum named[0]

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
