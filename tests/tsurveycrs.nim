## What a survey file's headers say of its coordinate system (`headCrsOf`),
## with header texts written here, and the datum table and the one-name pick
## (`crsnames`): nothing is applied, a name the table lacks proposes nothing.
##
## Seen to fail: with the unit read from the name's suffix, NAD27 with metres
## gave 32040; with zone words matched as substrings, "UTM zone 4N" gave
## 32614; with H1400 and H1500 taken as the first that is given (the two
## datums not compared), "two datums: ..." (a datum 4326 where there should
## be none). Without the arc-second words, "arc seconds" was no unit known; with "arc" let
## stand without "second", or with an arc second beside degrees, "arc" and "arc seconds
## (degrees)" named a unit.

import std/[os, strutils]
import viewSEG/core/[crsnames, join, surveycrs, surveyunit]

func rec(id, datum: string; tail = ""): string =
  ## A P1/90 header record: the name in its first 32 columns, the datum in 33-44.
  (id & " Geodetic datum").alignLeft(32) & datum.alignLeft(12) & tail & "\n"

const
  P190 = "H0100 UKOOA P1/90\n"
  Catalog = [
    CatalogEntry(code: 2277, name: "NAD83 / Texas South Central (ftUS)", unit: cuFtUs),
    CatalogEntry(code: 2278, name: "NAD83 / Texas South Central (ftUS)", unit: cuFtUs),
    CatalogEntry(code: 32140, name: "NAD83 / Texas South Central", unit: cuMetres),
    CatalogEntry(code: 2920, name: "NAD83(HARN) / Texas South Central (ftUS)", unit: cuFtUs),
    CatalogEntry(code: 32040, name: "NAD27 / Texas South Central", unit: cuFtUs),
    CatalogEntry(code: 32138, name: "NAD83 / Texas South", unit: cuMetres),
    CatalogEntry(code: 32139, name: "NAD83 / Texas Central", unit: cuMetres),
    CatalogEntry(code: 32614, name: "WGS 84 / UTM zone 14N", unit: cuMetres),
    CatalogEntry(code: 32604, name: "WGS 84 / UTM zone 4N", unit: cuMetres),
    CatalogEntry(code: 32601, name: "WGS 84 / UTM zone 1N", unit: cuMetres),
    CatalogEntry(code: 32609, name: "WGS 84 / UTM zone 9N", unit: cuMetres),
    CatalogEntry(code: 9999, name: "NAD83 / Odd zone", unit: cuOther)]

proc main*() =
  let root = currentSourcePath().parentDir.parentDir
  block datum_table:
    for name in ["WGS 84", "WGS-84", "W.G.S. 84", "wgs84", "WGS_84", "World Geodetic System 1984"]:
      doAssert datumCodeOf(name) == 4326, name
    for name in ["NAD83", "NAD 83", "nad-83", "North American Datum 1983"]:
      doAssert datumCodeOf(name) == 4269, name
    for name in ["NAD27", "NAD 27", "N.A.D. 27", "North American Datum 1927"]:
      doAssert datumCodeOf(name) == 4267, name
    for name in ["WGS 1984", "WGS_1984", "D_WGS_1984"]:
      doAssert datumCodeOf(name) == 4326, name
    for name in ["NAD 1983", "NAD_1983", "D_North_American_1983"]:
      doAssert datumCodeOf(name) == 4269, name
    for name in ["NAD 1927", "D_North_American_1927"]:
      doAssert datumCodeOf(name) == 4267, name
    doAssert baseGeographicCode("PROJCRS[\"x\",BASEGEOGCRS[\"y\",ID[\"EPSG\",4269]]]") == 4269
    doAssert baseGeographicCode("BASEGEOGCRS[\"y\",ID[\"EPSG\",12345678901234567890123456]]") == 0
    doAssert datumCodeOf("ED50") == 4230 and datumCodeOf("ED 50") == 4230
    doAssert datumCodeOf("ETRS89") == 4258 and datumCodeOf("ETRS-89") == 4258
    doAssert datumCodeOf("GDA94") == 4283 and datumCodeOf("GDA 94") == 4283
    doAssert datumCodeOf("NAD83(2011)") == 6318 and datumCodeOf("NAD 83 (2011)") == 6318
    doAssert datumCodeOf("NAD83(HARN)") == 4152 and datumCodeOf("nad83 harn") == 4152
    doAssert datumCodeOf("NAD83(CSRS)") == 4617 and datumCodeOf("NAD83_CSRS") == 4617
    for name in ["", "Tokyo", "WGS 72", "NAD83 something", "NAD 84", "Clarke 1866"]:
      doAssert datumCodeOf(name) == 0, name

  block propose:
    let tx = ["Texas", "South", "Central"]
    doAssert proposeCrs("NAD83", tx, cuFtUs, Catalog) == 0,
      "two entries with the one name are no single answer"
    let one = Catalog[1 .. ^1]
    doAssert proposeCrs("NAD83", tx, cuFtUs, one) == 2278
    doAssert proposeCrs("nad 83", ["texas", "south", "central"], cuFtUs, one) == 2278
    doAssert proposeCrs("NAD83", tx, cuMetres, one) == 32140
    doAssert proposeCrs("NAD83", tx, cuFt, one) == 0
    doAssert proposeCrs("NAD83", tx, cuOther, one) == 0
    # a name with no suffix is not metres: the unit is the entry's
    doAssert proposeCrs("NAD27", tx, cuFtUs, one) == 32040
    doAssert proposeCrs("NAD27", tx, cuMetres, one) == 0
    doAssert proposeCrs("NAD83", ["Odd", "zone"], cuOther, one) == 0
    doAssert proposeCrs("NAD83", ["Odd", "zone"], cuMetres, one) == 0
    # whole words, in order
    doAssert proposeCrs("NAD83", ["Texas", "South"], cuMetres, one) == 32138
    doAssert proposeCrs("NAD83", ["Texas", "South"], cuFtUs, one) == 0
    doAssert proposeCrs("NAD83", ["Texas", "Central"], cuMetres, one) == 32139
    doAssert proposeCrs("NAD83", ["Texas", "North"], cuFtUs, one) == 0
    doAssert proposeCrs("NAD83", ["Central", "South", "Texas"], cuFtUs, one) == 0
    doAssert proposeCrs("WGS 84", ["UTM", "zone", "14N"], cuMetres, one) == 32614
    doAssert proposeCrs("WGS 84", ["UTM", "zone", "4N"], cuMetres, one) == 32604
    doAssert proposeCrs("WGS 84", ["UTM", "zone", "1N"], cuMetres, one) == 32601
    doAssert proposeCrs("WGS 84", ["UTM", "zone", "9N"], cuMetres, one) == 32609
    doAssert proposeCrs("WGS 84", ["UTM", "zone", "N"], cuMetres, one) == 0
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
    for unit in ["arc seconds", "Seconds of arc", "arc-second", "arcsec", "Arc sec."]:
      let said = headUnitOf(head.replace("degrees", unit), jkSps)
      doAssert said.unit == suArcSeconds, unit & ": " & $said
      doAssert latLonOf(head.replace("degrees", unit), jkSps), unit
    for unit in ["seconds", "arc", "arc minutes", "arc seconds (degrees)",
        "degrees, minutes, seconds", "DMS", "grads"]:
      let said = headUnitOf(head.replace("degrees", unit), jkSps)
      doAssert said.unit == suNotGiven, unit & ": " & $said

  block p190_wgs84:
    let h = headCrsOf(P190 & rec("H1500", "WGS84", " description tail"), jkP1)
    doAssert h.datumEpsg == 4326 and h.datum == "WGS84" and not h.datumsDisagree, $h
    doAssert h.said.len == 1 and h.said[0].startsWith("H1500"), $h.said
    let both = headCrsOf(P190 & rec("H1400", "WGS84") & rec("H1500", "WGS 84"), jkP1)
    doAssert both.datumEpsg == 4326 and not both.datumsDisagree, "WGS84 and WGS 84 are one"
    let digits = headCrsOf(rec("H1400", "NAD83") & rec("H1500", "NAD 83"), jkP1)
    doAssert digits.datumEpsg == 4269 and not digits.datumsDisagree, $digits
    let alone = headCrsOf(rec("H1400", "NAD27", "  more text beyond column 44"), jkP1)
    doAssert alone.datumEpsg == 4267, $alone

  block p190_two_datums:
    let h = headCrsOf(rec("H1400", "WGS84") & rec("H1500", "NAD27"), jkP1)
    doAssert h.datumsDisagree, $h
    doAssert h.datumEpsg == 0 and h.datum == "", "two datums: " & $h
    doAssert h.said.len == 2

  block p190_blank_field:
    let h = headCrsOf(rec("H1400", "WGS84") & rec("H1500", "", "text only here"), jkP1)
    doAssert h.datumEpsg == 0 and h.datum == "" and not h.datumsDisagree, $h
    doAssert "H1500 names no datum" in h.said, $h.said
    let blank = headCrsOf(rec("H1400", ""), jkP1)
    doAssert blank.datumEpsg == 0 and "H1400 names no datum" in blank.said, $blank

  block more_checks:
    # three records: the first name does not win
    let three = headCrsOf(rec("H1400", "WGS84") & rec("H1500", "WGS84") &
      rec("H1500", "NAD27"), jkP1)
    doAssert three.datumsDisagree and three.datumEpsg == 0, $three
    let three2 = headCrsOf(rec("H1400", "NAD27") & rec("H1400", "NAD27") &
      rec("H1500", "WGS84"), jkP1)
    doAssert three2.datumsDisagree and three2.datumEpsg == 0, $three2
    # a name running past column 44 is cut: nothing
    let cut = headCrsOf(rec("H1400", "NAD83      (2011)"), jkP1)
    doAssert cut.datumEpsg == 0 and cut.datum == "", $cut
    let cut2 = headCrsOf(rec("H1400", "NAD 83 (2011)"), jkP1)
    doAssert cut2.datumEpsg == 0 and cut2.datum == "", $cut2
    let exact = headCrsOf(rec("H1400", "NAD83(2011)", " tail"), jkP1)
    doAssert exact.datumEpsg == 6318, $exact
    let fits = headCrsOf(rec("H1400", "NAD83(HARN)  ", "x"), jkP1)
    doAssert fits.datumEpsg == 4152, $fits
    # P1/11: the code is the stronger statement
    let base = "HC,1,4,0,CRS,1,4326,2,geographic 2D,WGS 84\n" &
      "HC,1,4,3,Base Geographic CRS,1,1,4326,WGS 84\n"
    let unknownCode = headCrsOf(base & "HC,1,4,4,Geodetic Datum,1,9999,WGS 84,1984:01:01\n",
      jkP1)
    doAssert unknownCode.datumEpsg == 0 and not unknownCode.datumsDisagree, $unknownCode
    let clash = headCrsOf(base & "HC,1,4,4,Geodetic Datum,1,6326,NAD27,1984:01:01\n", jkP1)
    doAssert clash.datumEpsg == 0 and clash.datumsDisagree, $clash
    let agree = headCrsOf(base & "HC,1,4,4,Geodetic Datum,1,6326,WGS 84,1984:01:01\n", jkP1)
    doAssert agree.datumEpsg == 4326 and not agree.datumsDisagree, $agree
    # SPS: an unreadable H12 counts against a readable one
    let bessel = headCrsOf("H12 Geodetic datum spheroid     WGS84;\n" &
      "H12 Geodetic datum".alignLeft(32) & "RD datum Bessel 1841 6377397.155 299.15281\n", jkSps)
    doAssert bessel.datumEpsg == 0, $bessel
    let single = headCrsOf("H12 Geodetic datum".alignLeft(32) &
        "RD datum Bessel 1841 6377397.155 299.15281\n", jkSps)
    doAssert single.datumEpsg == 0, $single

  block sps_datums:
    let two = headCrsOf("H12 Geodetic datum spheroid     NAD83;\n" &
      "H12 Geodetic datum spheroid     NAD27;\n", jkSps)
    doAssert two.datumsDisagree and two.datumEpsg == 0 and two.datum == "", $two
    let same = headCrsOf("H12 Geodetic datum spheroid     NAD83;\n" &
      "H12 Geodetic datum spheroid     NAD 83;\n", jkSps)
    doAssert same.datumEpsg == 4269 and not same.datumsDisagree, $same
    let late = headCrsOf("H12 Geodetic datum spheroid     NAD83;\nS1 100\n" &
      "H12 Geodetic datum spheroid     NAD27;\nH19 Zone   late\n", jkSps)
    doAssert late.datumEpsg == 4269 and not late.datumsDisagree and late.said.len == 1, $late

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
    # current names for the datum: the code the record gives
    let ens = headCrsOf(head.replace("World Geodetic System 1984",
      "World Geodetic System 1984 ensemble"), jkP1)
    doAssert ens.datumEpsg == 4326, $ens
    let harn = headCrsOf("HC,1,4,0,CRS,1,4152,2,geographic 2D,NAD83(HARN)\n" &
      "HC,1,4,3,Base Geographic CRS,1,1,4152,NAD83(HARN)\n" &
      "HC,1,4,4,Geodetic Datum,1,6152,NAD83 (High Accuracy Reference Network),1997:01:01\n",
      jkP1)
    doAssert harn.datumEpsg == 4152, $harn
    doAssert datumCodeOfEpsg(6326) == 4326 and datumCodeOfEpsg(6269) == 4269 and
      datumCodeOfEpsg(6267) == 4267 and datumCodeOfEpsg(6230) == 4230 and
      datumCodeOfEpsg(6258) == 4258 and datumCodeOfEpsg(6283) == 4283 and
      datumCodeOfEpsg(1116) == 6318 and datumCodeOfEpsg(6152) == 4152 and
      datumCodeOfEpsg(6140) == 4617 and datumCodeOfEpsg(1234) == 0
    when false:
      # Skipped until the coordinate library's catalog is wired: each pair of
      # `datumCodeOfEpsg` (datum code to geographic CRS code) is to be checked
      # against the catalog (CRS 4326 uses datum 6326, and so on).
      discard

  block seg_p1_1983:
    let head = "DATUM: NAD 27\nSPHEROID: Clarke 1866\nPROJECTION: UTM\nZONE: 14\n"
    let h = headCrsOf(head, jkP1)
    doAssert h.datum == "NAD 27" and h.datumEpsg == 4267, $h
    doAssert h.projection == "UTM" and h.zone == "14" and h.said.len == 4, $h
    let sphOnly = headCrsOf("SPHEROID: Clarke 1866\n", jkP1)
    doAssert sphOnly.datumEpsg == 0 and sphOnly.datum == "", $sphOnly

  block nothing_stated:
    for kind in [jkSps, jkP1]:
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
