## The proposal rows of the chooser (`view/headwords`): a file whose headers give a datum and
## a zone resolves to one system, a stated EPSG code is named, a datum the table lacks names no
## system, a file that states nothing gets no row, no files give no rows.
##
## Seen to fail: with the unit left out of the lookup (every unit `cuOther`), `resolved` found
## no system; with a file of angles that names a zone resolving nothing not falling back to
## the datum's geographic code, `angles_with_a_zone` failed.

import std/strutils
import viewSEG/core/[crsnames, crsrows, surveyunit]
import viewSEG/view/headwords

const Rows = [
  CrsRow(code: "EPSG:2278", number: 2278, kind: rkProjected, unit: cuFtUs,
    name: "NAD83 / Texas South Central (ftUS)"),
  CrsRow(code: "EPSG:32614", number: 32614, kind: rkProjected, unit: cuMetres,
    name: "WGS 84 / UTM zone 14N"),
  CrsRow(code: "EPSG:4269", number: 4269, kind: rkGeographic, unit: cuOther, name: "NAD83")]

proc main*() =
  block resolved:
    let f = HeadFile(name: "land.s", unit: suUsFeet, crs: HeadCrs(datum: "NAD83",
      datumEpsg: 4269, projection: "State Plane Coordinate System",
      zone: "Texas South Central"))
    let r = headRows([f], Rows)
    doAssert r.len == 1 and r[0].code == "EPSG:2278", $r
    doAssert r[0].text == "land.s says: NAD83; State Plane Coordinate System; " &
      "Texas South Central; US survey feet. That is NAD83 / Texas South Central (ftUS) " &
      "(EPSG:2278).", r[0].text

  block stated_code:
    let r = headRows([HeadFile(name: "shots.sgy", crs: HeadCrs(epsg: 32614))], Rows)
    doAssert r.len == 1 and r[0].code == "EPSG:32614", $r
    doAssert r[0].text == "shots.sgy's headers name EPSG:32614 (WGS 84 / UTM zone 14N).",
      r[0].text

  block unresolved:
    let f = HeadFile(name: "old.s", unit: suMetres, crs: HeadCrs(datum: "Tokyo",
      zone: "Zone 1"))
    let r = headRows([f], Rows)
    doAssert r.len == 1 and r[0].code == "" and
      r[0].text.endsWith("That names no system the program knows."), $r
    let g = headRows([HeadFile(name: "x.p1", crs: HeadCrs(epsg: 99999))], Rows)
    doAssert g.len == 1 and g[0].code == "", $g

  block angles_with_a_zone:
    let f = HeadFile(name: "deg.s", unit: suDegrees, latLon: true, crs: HeadCrs(datum: "NAD83",
      datumEpsg: 4269, zone: "Texas South Central"))
    let r = headRows([f], Rows)
    doAssert r.len == 1 and r[0].code == "EPSG:4269", $r

  block says_nothing:
    doAssert headRows([HeadFile(name: "plain.s")], Rows).len == 0
    doAssert headRows([HeadFile(name: "two.p1", unit: suMetres)], Rows).len == 0

  block no_files:
    doAssert headRows([], Rows).len == 0

  echo "theadwords: ok"

when isMainModule: main()
