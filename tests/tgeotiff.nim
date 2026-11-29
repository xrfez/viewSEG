## Where a picture lies and in what system, from tag values and sidecar text
## (`core/geotiff`, `core/worldfile`), without a file:
##
## - the position from each source: a rotated matrix (corners to 1e-9), a scale with one
##   tiepoint (north-up, negative y step), several tiepoints with a scale (the first, a
##   note), several without (control points refused), a tiepoint or a scale alone,
##   a bad matrix (count, last row, NaN, no area), a world file (centre moved to the
##   corner) and its variants;
## - pixel-is-point moving the corner half a pixel, for a scale and for a matrix, and
##   not for a world file;
## - the tags winning over a world file, with a note when they differ by over a pixel;
## - the system: a projected and a geographic code, user-defined and out-of-range codes
##   (not stated by code), a WKT in an "ESRI PE String = " citation, a `.prj`, a
##   geocentric one refused, the citation kept in `said`;
## - a GeoKey directory with a wrong version, a key count over its array, an offset past
##   the doubles or the text, a text without its `|`, and an unknown place, each refused
##   with a sentence, and none of them raising.
##
## Seen to fail: with the half-pixel shift taken out, "point shift" failed; with the
## world file's centre-to-corner step taken out, "world file corner" failed; with the
## bounds check on the text offset removed, "text offset" raised an IndexDefect.

import std/[math, options, strutils]
import viewSEG/core/[crsdef, geotiff, worldfile]

proc near(a, b: float64, eps = 1e-9): bool =
  abs(a - b) <= eps

proc keyDir(keys: openArray[array[4, uint16]], version = 1'u16, count = -1): seq[uint16] =
  ## A directory of `keys`; `count` overrides the header's key count.
  let n = if count >= 0: uint16(count) else: uint16(keys.len)
  result = @[version, 1'u16, 0'u16, n]
  for k in keys:
    result.add k

proc inPlace(key, value: uint16): array[4, uint16] =
  [key, 0'u16, 1'u16, value]

proc inText(key, count, offset: uint16): array[4, uint16] =
  [key, 34737'u16, count, offset]

proc inDoubles(key, count, offset: uint16): array[4, uint16] =
  [key, 34736'u16, count, offset]

proc tags(matrix: seq[float64] = @[], scale: seq[float64] = @[],
    tie: seq[float64] = @[], dir: seq[uint16] = @[], doubles: seq[float64] = @[],
    ascii = ""): GeoTags =
  GeoTags(matrix: matrix, scale: scale, tiepoints: tie, keyDirectory: dir,
    keyDoubles: doubles, keyAscii: ascii)

const
  Wkt = "PROJCS[\"Invented\",GEOGCS[\"G\",DATUM[\"D\",SPHEROID[\"S\",6378137,298.25]]," &
    "PRIMEM[\"Greenwich\",0],UNIT[\"degree\",0.0174532925199433]],PROJECTION[\"X\"]]"

proc place(name: string, matrix, scale, tiepoints: openArray[float64],
    rasterType = rtArea, width = 100, height = 100): PositionOutcome =
  ## `positionFromTags` with a picture size.
  positionFromTags(name, matrix, scale, tiepoints, rasterType, width, height)

proc cannotRaise() {.raises: [].} =
  ## Compiles only if none of the readers can raise.
  let t = GeoTags()
  discard readGeoKeys("a", t.keyDirectory, t.keyDoubles, t.keyAscii)
  discard crsFromKeys("a", GeoKeys())
  discard positionFromTags("a", [], [], [], rtArea, 1, 1)
  discard positionFromWorldFile("a", "")
  discard parseWorldFile("")
  discard parsePrj("")
  discard georeference("a", 1, 1, t)

proc refused(o: PositionOutcome, part: string) =
  doAssert o.state == pRefused, "should be refused: " & part
  doAssert part in o.problem, o.problem

proc main*() =
  const nm = "ortho.tif"

  block position_scale_tiepoint:
    # north-up: the scale's y is positive, so y falls as the row grows
    let p = place(nm, [], [10.0, 20.0, 0.0], [0.0, 0.0, 0.0, 500000.0, 4000000.0, 0.0])
    doAssert p.state == pFound and p.source == psScaleTiepoint
    doAssert p.affine == Affine(a: 10.0, b: 0.0, c: 500000.0, d: 0.0, e: -20.0, f: 4000000.0)
    doAssert p.affine.apply(3, 2) == (500030.0, 3999960.0)
    # a tiepoint inside the picture
    let q = place(nm, [], [2.0, 2.0, 0.0], [5.0, 4.0, 0.0, 100.0, 200.0, 0.0])
    doAssert q.affine.c == 90.0 and q.affine.f == 208.0
    doAssert q.affine.apply(5, 4) == (100.0, 200.0)

  block point_shift:
    let area = place(nm, [], [10.0, 20.0, 0.0], [0.0, 0.0, 0.0, 100.0, 200.0, 0.0])
    let pt = place(nm, [], [10.0, 20.0, 0.0], [0.0, 0.0, 0.0, 100.0, 200.0, 0.0],
      rtPoint)
    doAssert area.affine.c == 100.0 and area.affine.f == 200.0
    doAssert pt.affine.c == 95.0 and pt.affine.f == 210.0 # half a pixel back
    # and a matrix, with a rotation term
    let m = @[2.0, 1.0, 0, 100, 0.5, -3.0, 0, 200, 0, 0, 0, 0, 0, 0, 0, 1]
    let mp = place(nm, m, [], [], rtPoint)
    doAssert near(mp.affine.c, 100 - 1.5) and near(mp.affine.f, 200 - (0.5 - 3.0) / 2)

  block matrix_rotated:
    let th = 30.0 * PI / 180.0
    let (cs, sn) = (cos(th), sin(th))
    let m = @[2 * cs, -2 * sn, 0.0, 1000.0, 2 * sn, 2 * cs, 0.0, 2000.0,
      0.0, 0.0, 1.0, 5.0, 0.0, 0.0, 0.0, 1.0] # a z column is ignored
    let p = place(nm, m, [1.0, 1.0, 1.0], [])
    doAssert p.state == pFound and p.source == psMatrix
    for (col, row) in [(0.0, 0.0), (100.0, 0.0), (0.0, 50.0), (100.0, 50.0)]:
      let got = p.affine.apply(col, row)
      doAssert near(got.x, 2 * cs * col - 2 * sn * row + 1000.0)
      doAssert near(got.y, 2 * sn * col + 2 * cs * row + 2000.0)

  block several_tiepoints:
    let tie = [0.0, 0.0, 0, 100, 200, 0, 9, 9, 0, 1, 1, 0]
    let p = place(nm, [], [1.0, 1.0, 0.0], tie)
    doAssert p.state == pFound and p.affine.c == 100.0
    doAssert p.notes.len == 1 and "2 tiepoints" in p.notes[0]
    let g = place(nm, [], [], tie)
    g.refused "ortho.tif is placed by 2 control points, which viewSEG does not use yet."
    place(nm, [], [], tie[0 .. 5]).refused "a tiepoint but no pixel scale"
    place(nm, [], [1.0, 1.0, 0.0], []).refused "a pixel scale but no tiepoint"
    place(nm, [], [1.0, 1.0], tie[0 .. 5]).refused "pixel scale of 2 values"
    place(nm, [], [1.0, 1.0, 0.0], tie[0 .. 6]).refused "not a multiple of 6"
    let big = newSeq[float64](6 * 4096 + 6)
    place(nm, [], [1.0, 1.0, 0.0], big).refused "tiepoint values"

  block both_position_tags:
    let m = @[10.0, 0, 0, 100, 0, -20.0, 0, 200, 0, 0, 0, 0, 0, 0, 0, 1]
    let tie = [0.0, 0.0, 0.0, 100.0, 200.0, 0.0]
    let agree = place(nm, m, [10.0, 20.0, 0.0], tie, rtArea, 100, 50)
    doAssert agree.state == pFound and agree.source == psMatrix
    # a tiepoint 50 map units away at a 10 by 20 pixel: more than a pixel
    let far = [0.0, 0.0, 0.0, 150.0, 200.0, 0.0]
    place(nm, m, [10.0, 20.0, 0.0], far, rtArea, 100, 50).refused(
      "ortho.tif states its position twice (a transformation and a pixel scale with a " &
      "tiepoint) and the two disagree: viewSEG cannot place it.")
    # a different pixel size, with the same origin, differs at the far corner
    place(nm, m, [1.0, 1.0, 0.0], tie, rtArea, 1000, 1000).refused "twice"
    # a scale and tiepoint that cannot be used do not stop the matrix
    doAssert place(nm, m, [NaN, 1.0, 0.0], tie).state == pFound
    doAssert place(nm, m, [10.0, 20.0, 0.0], tie[0 .. 2]).state == pFound
    doAssert georeference(nm, 100, 50, tags(matrix = m, scale = @[10.0, 20.0, 0.0],
      tie = @[0.0, 0.0, 0.0, 100.0, 200.0, 0.0])).ok

  block unused_numbers:
    # the z column, the scale's z, K, Z and the later tiepoints are not used
    var m = @[10.0, 0, NaN, 100, 0, -20.0, Inf, 200, NaN, NaN, NaN, Inf, 0, 0, 0, 1]
    doAssert place(nm, m, [], []).state == pFound
    let tie = [0.0, 0.0, NaN, 100.0, 200.0, Inf, NaN, NaN, NaN, NaN, NaN, NaN]
    let p = place(nm, [], [10.0, 20.0, NaN], tie)
    doAssert p.state == pFound and p.affine.c == 100.0
    # a number that is used still refuses
    place(nm, [], [10.0, 20.0, 0.0], [NaN, 0.0, 0.0, 1.0, 1.0, 0.0]).refused "not finite"
    m[3] = NaN
    place(nm, m, [], []).refused "not finite"
    # a pixel whose inverse overflows
    place(nm, [], [1e-160, 1e-160, 0.0], [0.0, 0.0, 0.0, 1.0, 1.0,
        0.0]).refused "no area"
    doAssert not Affine(a: 1e-160, e: -1e-160).isUsable
    doAssert Affine(a: 1e-3, e: -1e-3, c: 5, f: 5).isUsable

  block sizes:
    cannotRaise()
    let mat = @[10.0, 0, 0, 100, 0, -20.0, 0, 200, 0, 0, 0, 0, 0, 0, 0, 1]
    for (w, h) in [(0, 5), (5, 0), (-1, -1)]:
      let g = georeference(nm, w, h, tags(matrix = mat))
      doAssert not g.ok and g.problem == "ortho.tif has no size: viewSEG cannot place it."
      positionFromTags(nm, mat, [], [], rtArea, w, h).refused "has no size"
    # a pixel of 10 against 10.5 at the same origin: 5000 apart at the far corner
    let m2 = @[10.0, 0, 0, 0, 0, -10.0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1]
    positionFromTags(nm, m2, [10.5, 10.5, 0.0], [0.0, 0.0, 0.0, 0.0, 0.0, 0.0], rtArea, 10000,
      10000).refused "states its position twice"
    doAssert positionFromTags(nm, m2, [10.0, 10.0, 0.0], [0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
      rtArea, 10000, 10000).state == pFound

  block bad_tags:
    doAssert place(nm, [], [], []).state == pNone
    var m = @[1.0, 0, 0, 0, 0, -1.0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1]
    doAssert place(nm, m, [], []).state == pFound
    place(nm, m[0 .. 14], [], []).refused "15 values instead of 16"
    m[15] = 2.0
    place(nm, m, [], []).refused "last row is not 0 0 0 1"
    m[15] = 1.0
    m[12] = 0.5
    place(nm, m, [], []).refused "last row"
    m[12] = 0.0
    m[0] = NaN
    place(nm, m, [], []).refused "not finite"
    m[0] = Inf
    place(nm, m, [], []).refused "not finite"
    m[0] = 0.0 # a = 0 and b = 0: no area
    place(nm, m, [], []).refused "no area"
    m[0] = 1.0
    m[1] = 1.0
    m[4] = 1.0
    m[5] = 1.0 # a*e - b*d = 0
    place(nm, m, [], []).refused "no area"
    place(nm, [], [0.0, 1.0, 0.0], [0.0, 0.0, 0.0, 1.0, 1.0, 0.0]).refused "no area"
    place(nm, [], [1.0, NaN, 0.0], [0.0, 0.0, 0.0, 1.0, 1.0, 0.0]).refused "not finite"
    place(nm, [], [1e200, 1e200, 0.0], [0.0, 0.0, 0.0, 1.0, 1.0, 0.0]).refused "no area"

  block world_file:
    let w = positionFromWorldFile(nm, "2.0\n0.0\n0.0\n-2.0\n100.0\n200.0\n")
    doAssert w.state == pFound and w.source == psWorldFile
    # world file corner: C, F are the centre of the first pixel
    doAssert w.affine == Affine(a: 2.0, b: 0.0, c: 99.0, d: 0.0, e: -2.0, f: 201.0)
    let r = positionFromWorldFile(nm, "\r\n 3 \r\n 1\r\n 0.5\r\n -3e0\r\n 10\r\n 20\r\n\r\n\r\n")
    doAssert r.state == pFound
    doAssert near(r.affine.c, 10 - (3 + 0.5) / 2) and near(r.affine.f, 20 - (1 - 3) / 2)
    # the order is A D B E C F
    doAssert r.affine.d == 1.0 and r.affine.b == 0.5
    for bad in ["", "1\n0\n0\n-1\n5\n", "1\n0\n\n0\n-1\n5\n",
        "1,5\n0\n0\n-1,5\n5\n6\n", "1\n0\n0\n-1\nabc\n6\n", "1\n0\n0\n-1\nnan\n6\n",
        "1\n0\n0\n-1\ninf\n6\n", "1\n0\n0\n-1\n1e999\n6\n", "0\n0\n0\n0\n5\n6\n",
        "1\n1\n1\n1\n5\n6\n", "1_0\n0\n0\n-1\n5\n6\n", "1 2\n0\n0\n-1\n5\n6\n",
        "1\n0\n0\n-1\n5\n6\0\n", "-\n0\n0\n-1\n5\n6\n", "1\n0\n0\n-1\n1e\n6\n"]:
      let o = positionFromWorldFile(nm, bad)
      o.refused "ortho.tif: "
    positionFromWorldFile(nm, repeat("1\n", 3000)).refused "bytes; at most 4096"
    positionFromWorldFile(nm, "1\n0\n0\n-1\n5\n").refused "only 5 lines of numbers; 6 are needed"
    positionFromWorldFile(nm, "\n\n").refused "only 0 lines"
    # blank lines anywhere, a byte order mark, and lines after the sixth number
    let plain = positionFromWorldFile(nm, "1\n0\n0\n-1\n5\n6\n").affine
    for ok in ["\xEF\xBB\xBF1\n0\n0\n-1\n5\n6\n", "1\n\n0\n \n0\n-1\n\n5\n6\n",
        "1\n0\n0\n-1\n5\n6\n7\nrubbish\n\n"]:
      let o = positionFromWorldFile(nm, ok)
      doAssert o.state == pFound and o.affine == plain, ok
    doAssert positionFromWorldFile(nm, "1\n0\n0\n-1\n5\n6\n").notes.len == 0
    doAssert positionFromWorldFile(nm, "\n1\n0\n0\n-1\n5\n6\n\n\n").notes.len == 0
    let nb = positionFromWorldFile(nm, "1\n\n0\n0\n-1\n5\n6\n")
    doAssert nb.notes == @["ortho.tif: its world file has blank lines between its numbers; " &
      "they were skipped."]
    let ne = positionFromWorldFile(nm, "1\n0\n0\n-1\n5\n6\n7\n")
    doAssert ne.notes == @["ortho.tif: its world file has lines after the sixth number; " &
      "they were ignored."]
    let gw = georeference(nm, 1, 1, tags(), some("1\n0\n\n0\n-1\n5\n6\n7\n"))
    doAssert gw.ok and gw.facts.notes.len == 2
    # tags that win do not carry the world file's notes
    let mw = @[1.0, 0, 0, 10, 0, -1.0, 0, 20, 0, 0, 0, 0, 0, 0, 0, 1]
    doAssert georeference(nm, 1, 1, tags(matrix = mw), some(
        "1\n\n0\n0\n-1\n10.5\n19.5\n")).facts.notes.len == 0
    # Exponents: the standard library's `parseFloat` overflows from 19 exponent digits and
    # reads "5e18446744073709551616" as 5.0 (this block failed when the check was removed
    # from `parseNumber`). Three significant digits and 8 characters are the limits.
    for bad in ["5e18446744073709551616", "1e30244442444424442440",
        "5e-18446744073709551615", "1e10000", "1e-10000", "1E+10000", "1e00010000", "1e1000",
        "1e-1000",
        "18446744073709551616e1000", "36893488147419103232e1000",
        "1844674407370955161.6e1001", "-18446744073709551616e1000",
        ".e1", "+.e5", "-.E3", ".", "-.",
        "1e000000007", "5e-000000007", "1e9999", repeat("1", 65),
        repeat("1", 40) & "e" & repeat("0", 40)]:
      positionFromWorldFile(nm, "1\n0\n0\n-1\n" & bad & "\n6\n").refused "line 5"
      positionFromWorldFile(nm, bad & "\n0\n0\n-1\n5\n6\n").refused "line 1"
    let big = parseWorldFile("1\n0\n0\n-1\n1e308\n-1E-300\n")
    doAssert big.ok and big.affine.c == 1e308 - 0.5 and big.affine.f == -1e-300 + 0.5
    # the corner is the centre minus half a pixel: c = C - 0.5
    for (t, v) in [("1e0007", 1e7), ("1e00007", 1e7), ("0.5", 0.5), ("-12.25", -12.25),
        ("1e+0004", 1e4), ("1E0000", 1.0)]:
      let o = parseWorldFile("1\n0\n0\n-1\n" & t & "\n6\n")
      doAssert o.ok, t
      doAssert o.affine.c + 0.5 == v, t
    # the whole number may be 64 characters long, not 65
    # legal numbers, as the correctly rounding literal reads them, bit for bit; the number
    # stands on the second line (D), which is stored as it is
    for (t, v) in [("1.7976931348623157e308", 1.7976931348623157e308), ("4.9e-324", 4.9e-324),
        ("2.2e-308", 2.2e-308), ("1e-00000308", 1e-308), ("1e308", 1e308),
        ("1e-300", 1e-300), ("1e300", 1e300), ("0.1", 0.1), ("0.2", 0.2), ("0.3", 0.3),
        ("123456789.123456789", 123456789.123456789), ("1e22", 1e22), ("1e23", 1e23),
        ("9007199254740993", 9007199254740993.0), ("2.5e-5", 2.5e-5), ("-0.75", -0.75),
        ("+3.5", 3.5), ("1e+5", 1e5), ("1E5", 1e5), ("5e-1", 0.5), ("4.35", 4.35),
        ("0.000001", 1e-6), ("100e-2", 1.0), ("0.3e1", 3.0),
        ("12345.678e-3", 12.345678), ("1.0e0", 1.0), ("-2e2", -200.0), ("6.02214076e23",
        6.02214076e23), ("1e0007", 1e7), ("1e-0000308", 1e-308)]:
      let o = parseWorldFile("1\n" & t & "\n0\n-1\n0\n6\n")
      doAssert o.ok, t
      doAssert cast[uint64](o.affine.d) == cast[uint64](v), t
    for (t, v) in [(".5e1", 5.0), ("5.e1", 50.0)]:
      let o = parseWorldFile("1\n" & t & "\n0\n-1\n0\n6\n")
      doAssert o.ok and o.affine.d == v, t
    let m64 = "0." & repeat("0", 61) & "1"
    doAssert m64.len == 64
    doAssert parseWorldFile("1\n0\n0\n-1\n" & m64 & "\n6\n").ok
    doAssert not parseWorldFile("1\n0\n0\n-1\n" & m64 & "0\n6\n").ok
    # the decimal comma stays refused, also after the sixth line's turn
    positionFromWorldFile(nm, "1\n0\n0\n-1\n5,5\n6\n").refused "line 5"
    # the sidecar names
    doAssert WorldFileExtensions.len == 6 and WorldFileExtensions[0] == ".tfw" and
      WorldFileExtensions[5] == ".WLD" and PrjExtensions == [".prj", ".PRJ"]

  block georeference_order:
    let mat = @[1.0, 0, 0, 10, 0, -1.0, 0, 20, 0, 0, 0, 0, 0, 0, 0, 1]
    let world = some("1\n0\n0\n-1\n10.5\n19.5\n") # the same place as the matrix
    var g = georeference(nm, 100, 50, tags(matrix = mat), world)
    doAssert g.ok and g.facts.positionFrom == psMatrix and g.facts.notes.len == 0, g.problem
    # the tags win over a world file a long way off, with a note
    g = georeference(nm, 100, 50, tags(matrix = mat), some("1\n0\n0\n-1\n500\n500\n"))
    doAssert g.ok and g.facts.positionFrom == psMatrix and g.facts.affine.c == 10.0
    doAssert g.facts.notes.len == 1 and "more than a pixel" in g.facts.notes[0]
    # a bad world file beside good tags is left alone
    g = georeference(nm, 100, 50, tags(matrix = mat), some("junk"))
    doAssert g.ok and g.facts.notes.len == 0
    # the same origin with another pixel size: the far corner is a long way off
    g = georeference(nm, 1000, 1000, tags(matrix = @[1.0, 0, 0, 10, 0, -1.0, 0, 20, 0, 0, 0, 0,
      0, 0, 0, 1]), some("2\n0\n0\n-2\n11\n19\n"))
    doAssert g.ok and g.facts.affine.a == 1.0 and g.facts.notes.len == 1 and
      "more than a pixel" in g.facts.notes[0]
    # a world file alone
    g = georeference(nm, 100, 50, tags(), world)
    doAssert g.ok and g.facts.positionFrom == psWorldFile and g.facts.affine.c == 10.0
    # nothing, and a bad world file alone
    g = georeference(nm, 100, 50, tags())
    doAssert not g.ok and g.problem ==
      "ortho.tif does not say where it lies (no GeoTIFF tags and no ortho.tfw beside it): " &
      "viewSEG cannot place it."
    g = georeference(nm, 100, 50, tags(), some("junk"))
    doAssert not g.ok and "world file" in g.problem
    # a refused tag is not rescued by a world file
    g = georeference(nm, 100, 50, tags(tie = @[0.0, 0, 0, 1, 1, 0]), world)
    doAssert not g.ok and "no pixel scale" in g.problem
    # a point raster type shifts a tag position, not a world file
    let rt = keyDir([inPlace(1025, 2)])
    g = georeference(nm, 100, 50, tags(matrix = mat, dir = rt), world)
    doAssert g.facts.rasterType == rtPoint and near(g.facts.affine.c, 9.5) and
      near(g.facts.affine.f, 20.5)
    g = georeference(nm, 100, 50, tags(dir = rt), world)
    doAssert g.facts.affine.c == 10.0
    g = georeference(nm, 100, 50, tags(matrix = mat, dir = keyDir([inPlace(1025, 7)])))
    doAssert g.ok and g.facts.rasterType == rtArea and "raster type 7" in g.facts.notes[0]

  block system_by_code:
    let mat = @[1.0, 0, 0, 10, 0, -1.0, 0, 20, 0, 0, 0, 0, 0, 0, 0, 1]
    var g = georeference(nm, 1, 1, tags(matrix = mat,
      dir = keyDir([inPlace(1024, 1), inPlace(3072, 32614), inPlace(3076, 9001)])))
    doAssert g.ok and g.facts.crsFrom == csCode
    doAssert g.facts.crs.get.def.code == "EPSG:32614" and not g.facts.crs.get.def.custom
    doAssert g.facts.crs.get.origin == coHeader
    doAssert g.facts.crs.get.said == "GeoKey ProjectedCRSGeoKey 32614"
    doAssert g.facts.linearUnitsKey == 9001
    g = georeference(nm, 1, 1, tags(matrix = mat,
      dir = keyDir([inPlace(1024, 2), inPlace(2048, 4326)])))
    doAssert g.facts.crs.get.def.code == "EPSG:4326"
    doAssert g.facts.crs.get.said == "GeoKey GeographicTypeGeoKey 4326"
    # the key for the other model type is not used
    g = georeference(nm, 1, 1, tags(matrix = mat,
      dir = keyDir([inPlace(1024, 1), inPlace(2048, 4326)])))
    doAssert g.facts.crs.isNone and g.facts.crsFrom == csNone
    # codes not stated: 0, user-defined, out of range, absent
    for code in [0'u16, 32767, 32768, 60000]:
      g = georeference(nm, 1, 1, tags(matrix = mat,
        dir = keyDir([inPlace(1024, 1), inPlace(3072, code)])))
      doAssert g.ok and g.facts.crs.isNone and g.facts.crsFrom == csNone, $code
    g = georeference(nm, 1, 1, tags(matrix = mat, dir = keyDir([inPlace(1024, 1)])))
    doAssert g.ok and g.facts.crs.isNone
    # no directory at all
    g = georeference(nm, 1, 1, tags(matrix = mat))
    doAssert g.ok and g.facts.crs.isNone and g.facts.linearUnitsKey == -1
    # geocentric
    g = georeference(nm, 1, 1, tags(matrix = mat, dir = keyDir([inPlace(1024, 3)])))
    doAssert not g.ok and "geocentric" in g.problem
    # a repeated key with the same value is fine; with another value it is refused when
    # the key is used, and a note when it is not
    g = georeference(nm, 1, 1, tags(matrix = mat,
      dir = keyDir([inPlace(1024, 1), inPlace(3072, 32614), inPlace(3072, 32614)])))
    doAssert g.ok and g.facts.crs.get.def.code == "EPSG:32614"
    g = georeference(nm, 1, 1, tags(matrix = mat,
      dir = keyDir([inPlace(1024, 1), inPlace(3072, 32614), inPlace(3072, 32615)])))
    doAssert not g.ok and "states key 3072 twice with different values" in g.problem
    g = georeference(nm, 1, 1, tags(matrix = mat,
      dir = keyDir([inPlace(1024, 1), inPlace(9000, 1), inPlace(9000, 2)])))
    doAssert g.ok and "key 9000 twice" in g.facts.notes[0]
    # a user-defined projection on a geographic base is not the base's code
    for model in [-1, 0, 32767]:
      let m = if model < 0: newSeq[array[4, uint16]]() else: @[inPlace(1024, uint16(model))]
      for extra in [@[inPlace(3072, 32767)], @[inPlace(3072, 32767), inPlace(3074, 32767)],
          @[inPlace(3074, 32767)], @[inPlace(3075, 1)], @[inPlace(3072, 40000)]]:
        g = georeference(nm, 1, 1, tags(matrix = mat,
          dir = keyDir(m & @[inPlace(2048, 4267)] & extra)))
        doAssert g.ok and g.facts.crs.isNone and g.facts.crsFrom == csNone,
          $model & $extra
        doAssert g.facts.notes.len >= 1
        doAssert g.facts.notes.join(" ").contains("4267"), g.facts.notes.join(" ")
      # 3072 = 0 and no projection keys: the geographic code stands
      g = georeference(nm, 1, 1, tags(matrix = mat,
        dir = keyDir(m & @[inPlace(2048, 4267), inPlace(3072, 0)])))
      doAssert g.facts.crs.get.def.code == "EPSG:4267"
    # no model type: a lone code is used, with a note; two codes, or none, state nothing
    for model in [-1, 0, 32767]:
      let m = if model < 0: newSeq[array[4, uint16]]() else: @[inPlace(1024, uint16(model))]
      g = georeference(nm, 1, 1, tags(matrix = mat,
        dir = keyDir(m & @[inPlace(3072, 32614)])))
      doAssert g.ok and g.facts.crs.get.def.code == "EPSG:32614" and
        "projected or geographic; the code is used" in g.facts.notes[0], $model
      g = georeference(nm, 1, 1, tags(matrix = mat,
        dir = keyDir(m & @[inPlace(2048, 4326)])))
      doAssert g.facts.crs.get.def.code == "EPSG:4326"
      g = georeference(nm, 1, 1, tags(matrix = mat,
        dir = keyDir(m & @[inPlace(2048, 4326), inPlace(3072, 32614)])))
      doAssert g.ok and g.facts.crs.isNone and "EPSG:32614 (projected)" in g.facts.notes[0]
      g = georeference(nm, 1, 1, tags(matrix = mat,
        dir = keyDir(m & @[inPlace(2048, 40000)])))
      doAssert g.ok and g.facts.crs.isNone and "GeographicTypeGeoKey 40000" in g.facts.notes[0]

  block system_by_citation_and_prj:
    let mat = @[1.0, 0, 0, 10, 0, -1.0, 0, 20, 0, 0, 0, 0, 0, 0, 0, 1]
    let cit = "ESRI PE String = " & Wkt & "|"
    var g = georeference(nm, 1, 1, tags(matrix = mat, ascii = cit, dir = keyDir([
      inPlace(1024, 1), inPlace(3072, 32767), inText(1026, uint16(cit.len), 0)])))
    doAssert g.ok and g.facts.crsFrom == csCitation, g.problem
    let def = g.facts.crs.get.def
    doAssert def.custom and def.code == "" and def.wkt == Wkt
    doAssert g.facts.crs.get.said.len == 80 and g.facts.crs.get.said.startsWith("ESRI PE")
    # an unrelated citation: not stated, the text kept for the words
    let plain = "UTM Zone 99 / invented|"
    g = georeference(nm, 1, 1, tags(matrix = mat, ascii = plain, dir = keyDir([
      inPlace(1024, 1), inPlace(3072, 32767), inText(3073, uint16(plain.len), 0)])))
    doAssert g.ok and g.facts.crs.isNone and g.facts.said == "UTM Zone 99 / invented"
    # a .prj when the keys state nothing; the keys win when they state one
    g = georeference(nm, 1, 1, tags(matrix = mat), prjText = some("  " & Wkt & "\n"))
    doAssert g.facts.crsFrom == csPrj and g.facts.crs.get.def.wkt == Wkt
    doAssert g.facts.crs.get.def.custom and g.facts.crs.get.said == "ortho.prj"
    g = georeference(nm, 1, 1, tags(matrix = mat, dir = keyDir([
      inPlace(1024, 1), inPlace(3072, 26914)])), prjText = some(Wkt))
    doAssert g.facts.crsFrom == csCode and g.facts.crs.get.def.code == "EPSG:26914"
    # the citation wins over the .prj
    g = georeference(nm, 1, 1, tags(matrix = mat, ascii = cit, dir = keyDir([
      inText(1026, uint16(cit.len), 0)])), prjText = some("OTHER[]"))
    doAssert g.facts.crsFrom == csCitation
    # a .prj that cannot be kept: not stated, with a note
    g = georeference(nm, 1, 1, tags(matrix = mat), prjText = some(repeat('x', MaxWktBytes + 1)))
    doAssert g.ok and g.facts.crs.isNone and "cannot be kept" in g.facts.notes[0]
    g = georeference(nm, 1, 1, tags(matrix = mat), prjText = some("   "))
    doAssert g.ok and g.facts.crs.isNone and "empty" in g.facts.notes[0]
    # an ESRI citation that cannot be kept (a control character) or is empty is not used
    let ctl = "ESRI PE String = PROJCS[\"a\0b\"]|"
    g = georeference(nm, 1, 1, tags(matrix = mat, ascii = ctl, dir = keyDir([
      inText(1026, uint16(ctl.len), 0)])))
    doAssert g.ok and g.facts.crs.isNone and "control character" in g.facts.notes[0]
    g = georeference(nm, 1, 1, tags(matrix = mat), prjText = some("PROJCS[\"a\x01b\"]"))
    doAssert g.ok and g.facts.crs.isNone and "control character" in g.facts.notes[0]
    doAssert wktTextProblem("a\tb\r\n").len == 0 and wktTextProblem("a\0b").len > 0
    # control characters in what the header said become spaces
    let ctlsay = "UTM\tzone\n9\x01|"
    g = georeference(nm, 1, 1, tags(matrix = mat, ascii = ctlsay, dir = keyDir([
      inText(1026, uint16(ctlsay.len), 0)])))
    doAssert g.facts.said == "UTM zone 9 "
    # a long text is cut before a UTF-8 character, never inside it
    let wide = "é".repeat(60) # 120 bytes
    g = georeference(nm, 1, 1, tags(matrix = mat, ascii = wide & "|", dir = keyDir([
      inText(1026, uint16(wide.len + 1), 0)])))
    doAssert g.facts.said == "é".repeat(40) and g.facts.said.len == 80
    g = georeference(nm, 1, 1, tags(matrix = mat, ascii = "a" & wide & "|", dir = keyDir([
      inText(1026, uint16(wide.len + 2), 0)])))
    doAssert g.facts.said == "a" & "é".repeat(39) and g.facts.said.len == 79
    let empty = "ESRI PE String = |"
    g = georeference(nm, 1, 1, tags(matrix = mat, ascii = empty, dir = keyDir([
      inText(1026, uint16(empty.len), 0)])))
    doAssert g.ok and g.facts.crs.isNone and g.facts.notes.len == 1

  block directory_refusals:
    let mat = @[1.0, 0, 0, 10, 0, -1.0, 0, 20, 0, 0, 0, 0, 0, 0, 0, 1]
    proc refusal(t: GeoTags, part: string) =
      let g = georeference(nm, 1, 1, t)
      doAssert not g.ok and "ortho.tif's GeoKey directory" in g.problem and
        part in g.problem, g.problem & " (wanted: " & part & ")"
    refusal tags(matrix = mat, dir = keyDir([inPlace(1024, 1)], version = 2)), "version 2 instead of 1"
    refusal tags(matrix = mat, dir = keyDir([inPlace(1024, 1)], version = 0)), "version 0"
    refusal tags(matrix = mat, dir = @[1'u16, 1, 0]), "cut short"
    refusal tags(matrix = mat, dir = keyDir([inPlace(1024, 1)], count = 2)),
      "says it holds 2 keys, but it has room for 1"
    refusal tags(matrix = mat, dir = keyDir([], count = 65535)), "holds 65535 keys"
    # a used key (here 3072) with a fault refuses
    refusal tags(matrix = mat, dir = keyDir([inDoubles(3072, 2, 1)]), doubles = @[1.0, 2.0]),
      "outside its 2 numbers"
    refusal tags(matrix = mat, dir = keyDir([inDoubles(3072, 1, 0)])), "outside its 0 numbers"
    refusal tags(matrix = mat, dir = keyDir([inDoubles(3072, 1, 0)]), doubles = @[NaN]),
      "not finite"
    # the model type through a place other than the directory is refused, not read
    refusal tags(matrix = mat, dir = keyDir([inDoubles(1024, 1, 0)]), doubles = @[1.0]),
      "away from the directory"
    refusal tags(matrix = mat, dir = keyDir([inText(1024, 2, 0)]), ascii = "1|"),
      "away from the directory"
    refusal tags(matrix = mat, dir = keyDir([inText(1024, 5, 3)]), ascii = "abcdef|"),
      "outside its 7 characters"
    refusal tags(matrix = mat, dir = keyDir([inText(1025, 65535, 65535)]), ascii = "a|"),
      "outside"
    refusal tags(matrix = mat, dir = keyDir([inText(2048, 3, 0)]), ascii = "abc|"),
      "no | at its end"
    refusal tags(matrix = mat, dir = keyDir([inText(3076, 0, 0)]), ascii = "abc|"), "outside"
    refusal tags(matrix = mat, dir = keyDir([[3072'u16, 12345, 1, 0]])), "tag 12345"
    refusal tags(matrix = mat, dir = keyDir([[1024'u16, 0, 2, 1]])), "count of 2 in place"
    # a key the reader does not use, or a citation, with a fault: a note, the rest is read
    for bad in [inText(9999, 9, 0), inDoubles(9999, 1, 5), [9999'u16, 12345, 1, 0],
        [9999'u16, 0, 2, 1], inText(1026, 3, 0), inText(3073, 9, 9), [1026'u16, 0, 1, 5],
        inDoubles(3073, 1, 0)]:
      let g = georeference(nm, 1, 1, tags(matrix = mat, ascii = "abc|",
        dir = keyDir([inPlace(1024, 1), inPlace(3072, 32614), bad])))
      doAssert g.ok and g.facts.crs.get.def.code == "EPSG:32614" and
        g.facts.notes.len == 1 and "the key is not used" in g.facts.notes[0], $bad
    # thousands of faulty keys give eight notes and one count
    var many: seq[array[4, uint16]] = @[]
    for i in 0 ..< 4096:
      many.add [9999'u16, 12345, 1, 0]
    let gm = georeference(nm, 1, 1, tags(matrix = mat, dir = keyDir(many)))
    doAssert gm.ok and gm.facts.notes.len == 9 and
      gm.facts.notes[8] == "and 4088 more keys were not read."
    # a faulty citation means no citation: nothing said
    let gc = georeference(nm, 1, 1, tags(matrix = mat, ascii = "abc|", dir = keyDir([
      inText(1026, 3, 0)])))
    doAssert gc.ok and gc.facts.said == "" and gc.facts.notes.len == 1
    # a non-finite double no key uses is not a fault
    doAssert georeference(nm, 1, 1, tags(matrix = mat, dir = keyDir([inPlace(1024, 1)]),
      doubles = @[NaN])).ok
    # text may end at a zero byte instead of |
    var z = georeference(nm, 1, 1, tags(matrix = mat, ascii = "abc\0", dir = keyDir([
      inText(3073, 4, 0)])))
    doAssert z.ok and z.facts.said == "abc" and z.facts.notes.len == 0
    # a good text value, with the | cut off, and one in the middle of the array
    let g = georeference(nm, 1, 1, tags(matrix = mat, ascii = "xx|abc|", dir = keyDir([
      inText(3073, 4, 3)])))
    doAssert g.ok and g.facts.said == "abc"
    # the over-long arrays
    doAssert not georeference(nm, 1, 1, tags(matrix = mat, dir = keyDir([inPlace(1024, 1)]),
      doubles = newSeq[float64](4097))).ok
    doAssert not georeference(nm, 1, 1, tags(matrix = mat, dir = keyDir([inPlace(1024, 1)]),
      ascii = repeat('a', 64 * 1024 + 1))).ok

  block hostile_directories:
    # every short number in every place of a small directory: nothing raises
    let mat = @[1.0, 0, 0, 10, 0, -1.0, 0, 20, 0, 0, 0, 0, 0, 0, 0, 1]
    let base = keyDir([inPlace(1024, 1), inText(1026, 3, 0), inDoubles(2060, 1, 0)])
    for pos in 0 ..< base.len:
      for v in [0'u16, 1, 2, 3, 4, 100, 34736, 34737, 65535]:
        var d = base
        d[pos] = v
        discard georeference(nm, 1, 1, tags(matrix = mat, dir = d, doubles = @[1.0],
          ascii = "ab|"))
    for n in 0 .. 12:
      discard georeference(nm, 1, 1, tags(matrix = mat, dir = base[0 ..< min(n, base.len)]))

  echo "tgeotiff: done"

when isMainModule:
  main()
