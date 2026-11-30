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

  CatalogUnit* = enum
    ## The unit of a catalogued system's grid, as the coordinate library says.
    cuOther ## not known, or another unit: never matches
    cuMetres
    cuFtUs
    cuFt

  CatalogEntry* = object
    ## One system of a list the caller holds: its EPSG code, its name and
    ## its grid unit (filled by the caller from the coordinate library; the
    ## name's suffix is not read for it).
    code*: int
    name*: string
    unit*: CatalogUnit

const DatumNames = [
  ("wgs84", 4326), ("worldgeodeticsystem1984", 4326),
  ("nad83", 4269), ("northamericandatum1983", 4269),
  ("nad27", 4267), ("northamericandatum1927", 4267),
  ("ed50", 4230), ("europeandatum1950", 4230),
  ("etrs89", 4258), ("europeanterrestrialreferencesystem1989", 4258),
  ("gda94", 4283), ("geocentricdatumofaustralia1994", 4283),
  ("wgs1984", 4326), ("dwgs1984", 4326), ("nad1983", 4269), ("dnorthamerican1983", 4269),
  ("nad1927", 4267), ("dnorthamerican1927", 4267),
  ("nad832011", 6318), ("nad83harn", 4152), ("nad83csrs", 4617)]

# EPSG datum code to the geographic CRS code of the same nine systems. To be
# checked against the coordinate library's catalog by a test once it is wired.
const DatumCodes = [(6326, 4326), (6269, 4269), (6267, 4267), (6230, 4230), (6258, 4258),
  (6283, 4283), (1116, 6318), (6152, 4152), (6140, 4617)]

func datumCodeOfEpsg*(datum: int): int =
  ## The EPSG geographic code of the datum with EPSG datum code `datum`
  ## (6326 gives 4326); 0 for a datum the table does not hold.
  for (d, code) in DatumCodes:
    if d == datum: return code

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

func words(s: string): seq[string] =
  ## The runs of letters and digits of `s`, in lower case.
  var w = ""
  for c in s:
    if c in {'a'..'z', 'A'..'Z', '0'..'9'}: w.add c.toLowerAscii
    elif w.len > 0:
      result.add w
      w = ""
  if w.len > 0: result.add w

func proposeCrs*(datum: string; zoneWords: openArray[string]; unit: CatalogUnit;
    catalog: openArray[CatalogEntry]): int =
  ## The code of the one entry of `catalog` whose name is the datum (as
  ## written before " / ", so "NAD83" is not "NAD83(HARN)"), whose words
  ## after it (its "(ftUS)" or "(ft)" dropped) are exactly `zoneWords`, in
  ## order ("UTM zone 4N" is not "UTM zone 14N", "Texas South" not "Texas
  ## South Central"), and whose grid `unit` is `unit`. "NAD83" with "Texas",
  ## "South", "Central" and `cuFtUs` is "NAD83 / Texas South Central (ftUS)".
  ## 0 when none or several match, or the datum or zone is empty or `unit` is
  ## `cuOther`.
  let want = plainName(datum)
  var zone: seq[string]
  for w in zoneWords: zone.add words(w)
  if want.len == 0 or zone.len == 0 or unit == cuOther: return 0
  for e in catalog:
    let slash = e.name.find(" / ")
    if e.unit == unit and slash > 0 and plainName(e.name[0 ..< slash]) == want:
      var rest = e.name[slash + 3 .. ^1].strip
      for suffix in ["(ftUS)", "(ft)"]:
        if rest.endsWith(suffix): rest.setLen rest.len - suffix.len
      if words(rest) == zone:
        if result != 0 and result != e.code: return 0
        result = e.code
