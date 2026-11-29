## Which coordinate system a survey file's headers name, as words and codes:
## the small table of datum names (to EPSG geographic codes), and the pick of
## one named system from a list the caller gives. **Pure:** no coordinate
## library, no network, nothing applied to a coordinate; what comes out is a
## proposal, and a name the table does not hold gives nothing, never the
## nearest.

import std/strutils

type
  HeadCrs* = object
    ## What one survey file's headers say of their coordinate system.
    epsg*: int
      ## the EPSG code of the system, where the headers give one (OGP P1/11);
      ## 0 when they do not
    datumEpsg*: int
      ## the EPSG geographic code of the datum they name, from the table
      ## (`datumCodeOf`); 0 when they name none, name one the table lacks,
      ## or two that differ
    datum*: string
      ## the datum as written; "" when two differ or none is given
    projection*, zone*: string
      ## the projection type and the zone as written (SPS H18 and H19)
    said*: seq[string]
      ## the header lines the above come from, quoted (the reason shown)
    datumsDisagree*: bool
      ## the file names two different datums (P1/90's H1400 and H1500);
      ## nothing is then proposed

  CatalogEntry* = object
    ## One system of a list the caller holds: its EPSG code and its name.
    code*: int
    name*: string

  CatalogUnit* = enum
    ## The unit a catalogued name ends with.
    cuMetres ## no suffix
    cuFtUs   ## "(ftUS)"
    cuFt     ## "(ft)"

const DatumNames = [
  ("wgs84", 4326), ("worldgeodeticsystem1984", 4326),
  ("nad83", 4269), ("northamericandatum1983", 4269),
  ("nad27", 4267), ("northamericandatum1927", 4267),
  ("ed50", 4230), ("europeandatum1950", 4230),
  ("etrs89", 4258), ("europeanterrestrialreferencesystem1989", 4258),
  ("gda94", 4283), ("geocentricdatumofaustralia1994", 4283),
  ("nad832011", 6318), ("nad83harn", 4152), ("nad83csrs", 4617)]

func plainName*(s: string): string =
  ## `s` as the table matches it: letters and digits only, in lower case
  ## ("W.G.S. 84", "WGS-84" and "wgs_84" are all "wgs84").
  result = newStringOfCap(s.len)
  for c in s:
    if c in {'a'..'z', '0'..'9'}: result.add c
    elif c in {'A'..'Z'}: result.add char(ord(c) + 32)

func datumCodeOf*(name: string): int =
  ## The EPSG geographic code of the datum called `name` (case, spaces, dots,
  ## hyphens, underscores and brackets do not count); 0 for a name the table
  ## does not hold. Never a nearest guess.
  let key = plainName(name)
  for (k, code) in DatumNames:
    if k == key: return code

func ends(name: string; unit: CatalogUnit): bool =
  let n = name.strip
  case unit
  of cuMetres: not (n.endsWith("(ftUS)") or n.endsWith("(ft)"))
  of cuFtUs: n.endsWith("(ftUS)")
  of cuFt: n.endsWith("(ft)")

func proposeCrs*(datum: string; zoneWords: openArray[string]; unit: CatalogUnit;
    catalog: openArray[CatalogEntry]): int =
  ## The code of the one entry of `catalog` whose name is the datum
  ## (`datum` as written before " / ", so "NAD83" is not "NAD83(HARN)"),
  ## contains every one of `zoneWords` (case ignored) and ends with the
  ## unit's suffix ("(ftUS)", "(ft)", none for metres): "NAD83" with
  ## "Texas", "South", "Central" and `cuFtUs` is "NAD83 / Texas South Central
  ## (ftUS)". 0 when none or several match, or the datum or zone is empty.
  let want = plainName(datum)
  if want.len == 0 or zoneWords.len == 0: return 0
  var found = 0
  for e in catalog:
    let slash = e.name.find(" / ")
    if slash > 0 and plainName(e.name[0 ..< slash]) == want and e.name.ends(unit):
      let rest = e.name[slash + 3 .. ^1].toLowerAscii
      var all = true
      for w in zoneWords:
        if w.len > 0 and w.toLowerAscii notin rest: all = false
      if all:
        if found != 0 and found != e.code: return 0
        found = e.code
  found
