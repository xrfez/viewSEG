## What a survey file's headers say of its coordinate system (`headCrsOf`),
## with header texts written here, and the datum table and the one-name pick
## (`crsnames`): nothing is applied, a name the table lacks proposes nothing.
##
## Seen to fail: with H1400 and H1500 taken as the first that is given (the
## two datums not compared), "two datums: ..." (a datum 4326 where there
## should be none).

import std/[os, strutils]
import viewSEG/core/[crsnames, join, surveycrs]

const
  P190 = "H0100 UKOOA P1/90\nH1400 Geodetic datum                WGS84\n" &
    "H1500 Geodetic datum                WGS 84\n"
  Catalog = [
    CatalogEntry(code: 2277, name: "NAD83 / Texas South Central (ftUS)"),
    CatalogEntry(code: 2278, name: "NAD83 / Texas South Central (ftUS)"),
    CatalogEntry(code: 32140, name: "NAD83 / Texas South Central"),
    CatalogEntry(code: 2920, name: "NAD83(HARN) / Texas South Central (ftUS)"),
    CatalogEntry(code: 32039, name: "NAD27 / Texas South Central"),
    CatalogEntry(code: 32614, name: "WGS 84 / UTM zone 14N")]

proc main*() =
  let root = currentSourcePath().parentDir.parentDir
  block datum_table:
    for name in ["WGS 84", "WGS-84", "W.G.S. 84", "wgs84", "WGS_84", "World Geodetic System 1984"]:
      doAssert datumCodeOf(name) == 4326, name
    for name in ["NAD83", "NAD 83", "nad-83", "North American Datum 1983"]:
      doAssert datumCodeOf(name) == 4269, name
    for name in ["NAD27", "NAD 27", "N.A.D. 27", "North American Datum 1927"]:
      doAssert datumCodeOf(name) == 4267, name
    doAssert datumCodeOf("ED50") == 4230 and datumCodeOf("ED 50") == 4230
    doAssert datumCodeOf("ETRS89") == 4258 and datumCodeOf("ETRS-89") == 4258
    doAssert datumCodeOf("GDA94") == 4283 and datumCodeOf("GDA 94") == 4283
    doAssert datumCodeOf("NAD83(2011)") == 6318 and datumCodeOf("NAD 83 (2011)") == 6318
    doAssert datumCodeOf("NAD83(HARN)") == 4152 and datumCodeOf("nad83 harn") == 4152
    doAssert datumCodeOf("NAD83(CSRS)") == 4617 and datumCodeOf("NAD83_CSRS") == 4617
    for name in ["", "Tokyo", "WGS 72", "NAD83 something", "NAD 84", "Clarke 1866"]:
      doAssert datumCodeOf(name) == 0, name

  block propose:
    doAssert proposeCrs("NAD83", ["Texas", "South", "Central"], cuFtUs, Catalog) == 0,
      "two entries with the one name are no single answer"
    let one = Catalog[1 .. ^1]
    doAssert proposeCrs("NAD83", ["Texas", "South", "Central"], cuFtUs, one) == 2278
    doAssert proposeCrs("nad 83", ["texas", "south", "central"], cuFtUs, one) == 2278
    doAssert proposeCrs("NAD83", ["Texas", "South", "Central"], cuMetres, one) == 32140
    doAssert proposeCrs("NAD83", ["Texas", "South", "Central"], cuFt, one) == 0
    doAssert proposeCrs("NAD83", ["Texas", "South"], cuFtUs, one) == 2278
    doAssert proposeCrs("NAD83", ["Texas", "North"], cuFtUs, one) == 0
    doAssert proposeCrs("NAD27", ["Texas", "South", "Central"], cuMetres, one) == 32039
    doAssert proposeCrs("WGS 84", ["UTM", "zone", "14N"], cuMetres, one) == 32614
    doAssert proposeCrs("Tokyo", ["Texas"], cuMetres, one) == 0
    doAssert proposeCrs("", ["Texas"], cuMetres, one) == 0
    doAssert proposeCrs("NAD83", [], cuMetres, one) == 0

  block land_sps:
    let head = readFile(root / "samples" / "land" / "land.s")
    let h = headCrsOf(head, jkSps)
    doAssert h.datum == "NAD83", $h
    doAssert h.datumEpsg == 4269 and h.epsg == 0, $h
    doAssert h.projection == "State Plane Coordinate System", $h
    doAssert h.zone == "Texas South Central", $h
    doAssert h.said.len == 3 and h.said[0].startsWith("H12"), $h.said
    doAssert not h.datumsDisagree
    doAssert not latLonOf(head, jkSps)
    let words = h.zone.splitWhitespace
    doAssert headUnitOf(head, jkSps).unit == suUsFeet
    doAssert proposeCrs(h.datum, words, cuFtUs, Catalog[1 .. ^1]) == 2278

  block sps_degrees:
    let head = "H00 SPS format version num.     SPS 2.1;\n" &
      "H12 Geodetic datum spheroid     WGS 84;\nH20 Description of grid units   degrees;\n"
    doAssert latLonOf(head, jkSps)
    doAssert headCrsOf(head, jkSps).datumEpsg == 4326

  block p190_wgs84:
    let h = headCrsOf("H0100 UKOOA P1/90\nH1500 Geodetic datum                WGS84\n", jkP1)
    doAssert h.datumEpsg == 4326 and h.datum == "WGS84" and not h.datumsDisagree, $h
    doAssert h.said.len == 1 and h.said[0].startsWith("H1500"), $h.said
    let both = headCrsOf(P190, jkP1)
    doAssert both.datumEpsg == 4326 and not both.datumsDisagree, "WGS84 and WGS 84 are one"

  block p190_two_datums:
    let h = headCrsOf("H1400 Geodetic datum                WGS84\n" &
      "H1500 Geodetic datum                NAD27\n", jkP1)
    doAssert h.datumsDisagree, $h
    doAssert h.datumEpsg == 0 and h.datum == "", "two datums: " & $h
    doAssert h.said.len == 2

  block p111_code:
    let head = "HC,1,0,0,Reference Systems Summary,5,1,4,2\n" &
      "HC,1,4,0,CRS Number/EPSG Code/Type/Name,2,32631,1,projected,WGS 84 / UTM zone 31N\n" &
      "HC,1,4,0,CRS Number/EPSG Code/Type/Name,3,4326,2,geographic 2D,WGS 84\n" &
      "HC,1,4,3,Base Geographic CRS,2,3,4326,WGS 84\n" &
      "HC,1,4,4,Geodetic Datum,3,6326,World Geodetic System 1984,1984:01:01\n" &
      "HC,1,5,0,Map Projection,2,16031,UTM zone 31N\n"
    let h = headCrsOf(head, jkP1)
    doAssert h.epsg == 32631, $h
    doAssert h.datumEpsg == 4326 and h.said.len == 6, $h

  block seg_p1_1983:
    let head = "DATUM: NAD 27\nSPHEROID: Clarke 1866\nPROJECTION: UTM\nZONE: 14\n"
    let h = headCrsOf(head, jkP1)
    doAssert h.datum == "NAD 27" and h.datumEpsg == 4267, $h
    doAssert h.projection == "UTM" and h.zone == "14" and h.said.len == 4, $h
    let sphOnly = headCrsOf("SPHEROID: Clarke 1866\n", jkP1)
    doAssert sphOnly.datumEpsg == 0 and sphOnly.datum == "", $sphOnly

  block nothing_stated:
    for kind in [jkSps, jkP1, jkCsv]:
      let h = headCrsOf("H00 SPS format version num.     SPS 2.1;\nS1 100\n", kind)
      doAssert h.datum == "" and h.datumEpsg == 0 and h.epsg == 0 and h.said.len == 0, $h
      doAssert not h.datumsDisagree

  block unknown_datum:
    let h = headCrsOf("H1500 Geodetic datum                Tokyo\n", jkP1)
    doAssert h.datum == "Tokyo" and h.datumEpsg == 0, $h
    let s = headCrsOf("H12 Geodetic datum spheroid     Bessel 1841;\n", jkSps)
    doAssert s.datumEpsg == 0, $s
  echo "tsurveycrs: done"

when isMainModule:
  main()
