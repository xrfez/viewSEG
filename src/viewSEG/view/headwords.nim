## The proposals of the coordinate-system chooser from the survey files' headers: one row
## per file whose headers state a system, as a sentence and, when the program knows the
## system, its code. **Pure**: nothing is read here; the files' header words are kept on
## their layers when they are read, and a proposal is never applied by itself.

import std/strutils
import ../core/[crsrows, surveyunit]

type
  HeadFile* = object
    ## What one survey file's headers say, as its layer keeps it.
    name*: string ## the file's name
    crs*: HeadCrs
    unit*: SurveyUnit
    latLon*: bool ## its coordinates are angles

  HeadRow* = object
    ## One proposal row.
    text*: string ## the sentence
    code*: string ## "EPSG:2278"; "" when the headers name no system the program knows

func catalogUnitOf(u: SurveyUnit): CatalogUnit =
  case u
  of suMetres: cuMetres
  of suFeet: cuFt
  of suUsFeet: cuFtUs
  else: cuOther

func nameOf(rows: openArray[CrsRow]; number: int): string =
  ## The name of the system with EPSG `number`; "" when the list lacks it.
  if number > 0:
    for r in rows:
      if r.number == number: return r.name

func headRow*(f: HeadFile; rows: openArray[CrsRow];
    entries: openArray[CatalogEntry]): HeadRow =
  ## The row of `f`; its text is "" when the headers state nothing. `entries` is
  ## `catalogEntries(rows)`.
  let h = f.crs
  var number = h.epsg
  if number == 0 and not h.datumsDisagree:
    if h.datum.len > 0 and h.zone.len > 0:
      number = proposeCrs(h.datum, h.zone.splitWhitespace, f.unit.catalogUnitOf, entries)
    if number == 0 and h.datum.len > 0 and f.latLon:
      number = h.datumEpsg
  let name = rows.nameOf(number)
  var says: seq[string]
  for part in [h.datum, h.projection, h.zone]:
    if part.len > 0: says.add part
  if says.len > 0 and f.unit != suNotGiven: says.add $f.unit
  if name.len > 0:
    result.code = "EPSG:" & $number
    if h.epsg != 0: result.text = f.name & "'s headers name EPSG:" & $number & " (" & name & ")."
    else:
      result.text = f.name & " says: " & says.join("; ") & ". That is " & name &
        " (EPSG:" & $number & ")."
  elif h.epsg != 0:
    result.text = f.name & "'s headers name EPSG:" & $h.epsg &
      ", which is no system the program knows."
  elif h.datumsDisagree:
    result.text = f.name & "'s headers name two different datums."
  elif says.len > 0:
    result.text = f.name & " says: " & says.join("; ") & ". That names no system the " &
      "program knows."

func headRows*(files: openArray[HeadFile]; rows: openArray[CrsRow]): seq[HeadRow] =
  ## The rows of the files whose headers state a system, in the files' order.
  let entries = catalogEntries(rows)
  for f in files:
    let r = headRow(f, rows, entries)
    if r.text.len > 0: result.add r
