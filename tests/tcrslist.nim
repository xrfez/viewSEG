## The chooser's search over the list of coordinate systems (`searchCrs`), on
## rows made here: a code ("2278", "EPSG:2278") finds it, words must all match
## the name, area or code as whole-word beginnings and case is ignored, the kind
## and deprecated filters, the ranking (exact code, then names that start with
## the words, then the rest, ties by code number), the cap of 200, an empty
## query, and the units that `catalogEntries` hands on as the library gave them.
##
## Seen to fail: with the words matched anywhere inside a word (a substring
## search), the `words` block found rows it should not; with the cap at 201,
## `cap` found 201.

import std/sequtils
import viewSEG/core/crsrows
import viewSEG/view/crslist

func row(number: int; name: string; area = ""; unit = cuMetres;
    kind = rkProjected; deprecated = false): CrsRow =
  CrsRow(code: "EPSG:" & $number, number: number, name: name, areaName: area, unit: unit,
    unitName: (case unit
    of cuMetres: "metre"
    of cuFtUs: "US survey foot"
    of cuFt: "foot"
    of cuOther: "degree"),
    kind: kind, deprecated: deprecated)

func codes(rows: openArray[CrsRow]; found: seq[int]): seq[int] =
  for i in found: result.add rows[i].number

proc main*() =
  let rows = @[
    row(32140, "NAD83 / Texas South Central", "United States (USA) - Texas"),
    row(2278, "NAD83 / Texas South Central (ftUS)", "United States (USA) - Texas",
      cuFtUs),
    row(32040, "NAD27 / Texas South Central", "United States (USA) - Texas", cuFtUs),
    row(32614, "WGS 84 / UTM zone 14N", "Between 102 W and 96 W, northern hemisphere"),
    row(32604, "WGS 84 / UTM zone 4N", "Between 162 W and 156 W"),
    row(4326, "WGS 84", "World", cuOther, rkGeographic),
    row(4267, "NAD27", "North America", cuOther, rkGeographic),
    row(2277, "NAD83 / Texas Central (ftUS)", "Texas - central", cuFtUs),
    row(3081, "NAD83 / Texas State Mapping System", "Texas"),
    row(9001, "Old Texas South Central", "Texas", deprecated = true),
    row(9002, "Mapping of Texas South Central area", "Elsewhere")]

  block code:
    doAssert rows.codes(searchCrs(rows, "2278")) == @[2278]
    doAssert rows.codes(searchCrs(rows, "EPSG:2278")) == @[2278]
    doAssert rows.codes(searchCrs(rows, " epsg:32140 ")) == @[32140]
    doAssert rows.codes(searchCrs(rows, "99999")).len == 0
    # a geographic code is found only when the filter lets it in
    doAssert searchCrs(rows, "4326").len == 0
    doAssert rows.codes(searchCrs(rows, "4326", CrsFilters(projected: true, geographic: true))) ==
      @[4326]

  block words:
    doAssert rows.codes(searchCrs(rows, "texas south central")) ==
      @[2278, 9002, 32040, 32140]
    doAssert rows.codes(searchCrs(rows, "TEXAS SOUTH CENTRAL FTUS")) ==
      @[2278, 32040], "the unit counts, whatever the name says"
    doAssert rows.codes(searchCrs(rows, "nad83 utm")).len == 0, "all words must match"
    doAssert rows.codes(searchCrs(rows, "wgs utm 14n")) == @[32614]
    doAssert rows.codes(searchCrs(rows, "nad27 usa")) == @[32040], "the area counts"
    doAssert rows.codes(searchCrs(rows, "zone 4")) == @[32604]
    doAssert rows.codes(searchCrs(rows, "zone 4n")) == @[32604]
    doAssert rows.codes(searchCrs(rows, "nad83/texas,central")) == @[2277, 2278, 32140]

  block unitWords:
    let feet = row(7001, "Foot system", "Somewhere", cuFt)
    let all = rows & feet
    doAssert all.codes(searchCrs(all, "texas south central ftus")) == @[2278, 32040]
    doAssert all.codes(searchCrs(all, "nad27 texas south central ftus")) == @[32040]
    doAssert all.codes(searchCrs(all, "nad27 texas south central metres")).len == 0
    doAssert all.codes(searchCrs(all, "nad83 texas south central meters")) == @[32140]
    doAssert all.codes(searchCrs(all, "nad83 texas south central metre")) == @[32140]
    doAssert all.codes(searchCrs(all, "nad27 texas south central us survey feet")) == @[32040]
    doAssert all.codes(searchCrs(all, "nad27 texas south central survey foot")) == @[32040]
    doAssert all.codes(searchCrs(all, "nad27 texas south central usft")) == @[32040]
    doAssert all.codes(searchCrs(all, "system ftus")).len == 0
    doAssert all.codes(searchCrs(all, "system intl")) == @[7001]
    # a bare foot word matches both kinds of foot, "ftus" only the US one
    for bare in ["ft", "foot", "feet"]:
      doAssert all.codes(searchCrs(all, "texas south central " & bare)) == @[2278, 32040]
      doAssert 7001 in all.codes(searchCrs(all, bare)), bare
    doAssert 7001 notin all.codes(searchCrs(all, "ftus"))

  block lettersAndDigits:
    doAssert rows.codes(searchCrs(rows, "nad 83 texas south")) == @[2278, 32140]
    doAssert rows.codes(searchCrs(rows, "nad83 texas south")) == @[2278, 32140]
    doAssert rows.codes(searchCrs(rows, "utm 14n")) == @[32614]
    doAssert rows.codes(searchCrs(rows, "utm14n")) == @[32614]
    doAssert rows.codes(searchCrs(rows, "wgs84")) == @[32604, 32614]
    doAssert rows.codes(searchCrs(rows, "wgs 84 zone 14 n")) == @[32614]
    doAssert rows.codes(searchCrs(rows, "epsg2278")) == @[2278]
    doAssert rows.codes(searchCrs(rows, "EPSG 2278")) == @[2278]
    # a bare number: the code first, then names that start with it, then the rest
    let ranked = @[row(7, "Texas 20 b", "Z"), row(20, "Zone", "Z"), row(9, "20 Texas", "Z"),
      row(1, "Other 200", "Z")]
    doAssert ranked.codes(searchCrs(ranked, "20")) == @[20, 9, 1, 7]

  block accents:
    let places = @[row(3727, "Reunion 1947 / TM Reunion", "Réunion"),
      row(2975, "RGR92 / UTM zone 40S", "Réunion - onshore"),
      row(2990, "Réunion 1947", "France - RÉUNION"),
      row(2991, "Zürich Ñandú naïve", "Straße 日本"),
      row(2992, "Plain", "Elsewhere")]
    let found = places.codes(searchCrs(places, "reunion"))
    doAssert found == @[2990, 3727, 2975], "names that start with it first"
    doAssert places.codes(searchCrs(places, "Réunion")) == found
    doAssert places.codes(searchCrs(places, "RÉUNION")) == found
    doAssert places.codes(searchCrs(places, "zurich nandu naive")) == @[2991]
    doAssert places.codes(searchCrs(places, "Zürich")) == @[2991]
    doAssert places.codes(searchCrs(places, "straße 日本")) == @[2991]
    doAssert places.codes(searchCrs(places, "日本")) == @[2991]
    doAssert places.codes(searchCrs(places, "stra")) == @[2991]

  block substring:
    doAssert rows.codes(searchCrs(rows, "outh central")).len == 0
    doAssert rows.codes(searchCrs(rows, "exas")).len == 0

  block deprecated:
    doAssert 9001 notin rows.codes(searchCrs(rows, "texas south central"))
    let all = CrsFilters(projected: true, deprecated: true)
    doAssert 9001 in rows.codes(searchCrs(rows, "texas south central", all))
    doAssert rows.codes(searchCrs(rows, "9001")).len == 0

  block kinds:
    doAssert rows.codes(searchCrs(rows, "wgs")) == @[32604, 32614]
    let both = CrsFilters(projected: true, geographic: true)
    doAssert rows.codes(searchCrs(rows, "wgs", both)) == @[4326, 32604, 32614]
    let geo = CrsFilters(projected: false, geographic: true)
    doAssert rows.codes(searchCrs(rows, "", geo)) == @[4267, 4326]
    doAssert rows.codes(searchCrs(rows, "nad", geo)) == @[4267]

  block ranking:
    let ranked = @[
      row(30, "Texas A", "Zone"),
      row(10, "Zone Texas", "Texas"),
      row(20, "Texas B", "Zone"),
      row(5, "Texas 20 mapping", "Zone"),
      row(40, "20 Texas", "Zone")]
    # names that start with the words (by code) come before the others (by code)
    doAssert ranked.codes(searchCrs(ranked, "texas")) == @[5, 20, 30, 10, 40]
    # the exact code, then the name that starts with the number, then the rest
    doAssert ranked.codes(searchCrs(ranked, "20")) == @[20, 40, 5]

  block cap:
    var many: seq[CrsRow]
    for n in countdown(1000, 1):
      many.add row(n, "System " & $n, "Area")
    let found = searchCrs(many, "")
    doAssert found.len == MaxCrsMatches
    doAssert many.codes(found) == (1 .. 200).toSeq, "the first by code number"
    doAssert searchCrs(many, "system").len == MaxCrsMatches
    doAssert many.codes(searchCrs(many, "system 99")).len == 11 # 99, 990..999
    doAssert searchCrs(many, "nothing").len == 0

  block empty:
    doAssert rows.codes(searchCrs(rows, "")) ==
      @[2277, 2278, 3081, 9002, 32040, 32140, 32604, 32614]
    doAssert rows.codes(searchCrs(rows, "   ")) == rows.codes(searchCrs(rows, ""))
    doAssert searchCrs(newSeq[CrsRow](), "texas").len == 0

  block units:
    let entries = rows.catalogEntries
    doAssert entries.len == 8 and entries[0].code == 32140
    doAssert (rows & row(0, "No number")).catalogEntries.len == 8, "number 0 is left out"
    for e in entries:
      if e.code == 32040: doAssert e.unit == cuFtUs, "no suffix in its name"
      if e.code == 32140: doAssert e.unit == cuMetres
    for e in entries:
      doAssert e.code notin [4326, 4267, 9001], "geographic and deprecated left out"
  echo "tcrslist: ok"

when isMainModule:
  main()
