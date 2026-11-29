## The Shot log's sort index and layout: a sort by several columns is stable, lists an
## empty cell last whichever way a key goes, sorts numbers by value, times by instant and
## other text without regard to case; it never changes the log or its row numbers; a
## layout places columns by name, keeps what it does not know at the end, and survives
## its NIF form.
##
## Seen to fail: with empty cells compared as the smallest value, `emptyLast` listed a
## blank first in a descending key; with the file order not the last tie-break,
## `stable` reversed equal rows; with a number compared as text, `numbers` put 10 before
## 9; with the layout's unknown columns dropped, `newColumn` lost the new column; with
## "nan" read as text, `nanIsMissing` listed it before the empty cell; with whole numbers
## compared as float64, `longIntegers` found 17 digit values tied; with a column that has
## one cell of text sorted wholly as text, `mixedColumn` put 100 before 9; with the
## exact digits compared whenever two cells are whole but float64 otherwise (an order
## that is not transitive), `exactValues` and `totalOrder` and the 2000 random tables of
## `randomTables` found x < y < z but not x < z.

import std/[algorithm, monotimes, options, random, strutils, times]
import viewSEG/core/[nif, shotlayout, shotlog, shotsort]

proc build(text: string): tuple[log: ShotLog, view: ShotView, map: ShotLogMap] =
  var map = guessMap(text)
  result.log = parseShotLog(text, map)
  result.map = map
  result.view = result.log.shots(map)

proc finished(text: string; keys: openArray[RowKey]): SortBuild =
  let b = build(text)
  result = newSortBuild(b.log.len, keys)
  while not result.advance(b.log, b.view, b.map, 3): discard

proc sorted(text: string; keys: openArray[RowKey]): seq[int32] =
  finished(text, keys).order

proc column(cells: openArray[string]): string =
  ## A log whose second column holds `cells`, one row each.
  result = "a,b\n"
  for c in cells: result.add "x," & c & "\n"

proc main*() =
  const text = "shot point,name,Y\n" &
    "9,bravo,5\n" & "10,Alpha,\n" & "9,alpha,5\n" & "11,,7\n" & "10,charlie,1\n"
  let b = build(text)
  doAssert b.log.len == 5

  block numbers:
    let o = sorted(text, [RowKey(col: 0, kind: rkNumber)])
    doAssert o == @[0'i32, 2, 1, 4, 3], $o # 9 before 10 (by value, not by text)

  block stable:
    # rows 0 and 2 tie on the shot point 9; the file order breaks the tie, either way
    let up = sorted(text, [RowKey(col: 0, kind: rkNumber)])
    let down = sorted(text, [RowKey(col: 0, kind: rkNumber, descending: true)])
    doAssert down == @[3'i32, 1, 4, 0, 2], $down
    doAssert up[0] == 0 and up[1] == 2

  block multiKey:
    let o = sorted(text, [RowKey(col: 0, kind: rkNumber),
      RowKey(col: 1, kind: rkText, descending: true)])
    doAssert o == @[0'i32, 2, 4, 1, 3], $o # 9: bravo before alpha; 10: charlie before Alpha

  block emptyLast:
    for desc in [false, true]:
      let o = sorted(text, [RowKey(col: 2, kind: rkNumber, descending: desc)])
      doAssert o[^1] == 1, "the blank Y was not last, descending " & $desc & ": " & $o
    let t = sorted(text, [RowKey(col: 1, kind: rkText)])
    doAssert t[^1] == 3 and t[0] == 1, $t

  block textWithoutCase:
    let o = sorted(text, [RowKey(col: 1, kind: rkText)])
    doAssert o[0] == 1 and o[1] == 2, "Alpha and alpha tie, in file order: " & $o

  block numberTextColumn:
    # a text column of numbers sorts by value
    let o = sorted("a,b\nx,10\ny,9\nz,\n", [RowKey(col: 1, kind: rkText)])
    doAssert o == @[1'i32, 0, 2], $o

  block longIntegers:
    # whole numbers of 17 or more digits tie as float64: they compare by their digits
    let t = "a,b\nx,12345678901234569\ny,12345678901234568\n"
    doAssert sorted(t, [RowKey(col: 1, kind: rkText)]) == @[1'i32, 0]
    doAssert sorted(t, [RowKey(col: 1, kind: rkNumber)]) == @[1'i32, 0]
    doAssert sorted(t, [RowKey(col: 1, kind: rkNumber, descending: true)]) == @[0'i32, 1]
    # signs, leading zeros and mixed lengths
    let m = "a,b\nx,-7\ny,+007\nz,-12345678901234568\nw,-12345678901234569\nv,0\n"
    doAssert sorted(m, [RowKey(col: 1, kind: rkText)]) == @[3'i32, 2, 0, 4, 1]
    # three 5000 digit cells that differ in the last digit
    let big = repeat('7', 4999)
    let h = "a,b\nx," & big & "3\ny," & big & "1\nz," & big & "2\n"
    doAssert sorted(h, [RowKey(col: 1, kind: rkText)]) == @[1'i32, 2, 0]
    doAssert sorted(h, [RowKey(col: 1, kind: rkNumber, descending: true)]) == @[0'i32, 2, 1]
    # one cell of other text does not make the column text: the numbers come first
    let n = "a,b\nx,10\ny,9\nz,n/a\n"
    doAssert sorted(n, [RowKey(col: 1, kind: rkText)]) == @[1'i32, 0, 2]

  block nanIsMissing:
    # "nan" is a missing number: last like an empty cell, and a text column of numbers
    # and "nan" still sorts by value
    let t = "a,b\nx,10\ny,9\nz,nan\nw,NaN\n"
    doAssert sorted(t, [RowKey(col: 1, kind: rkText)]) == @[1'i32, 0, 2, 3]
    doAssert sorted(t, [RowKey(col: 1, kind: rkNumber)]) == @[1'i32, 0, 2, 3]

  block mixedColumn:
    # numbers by value, then text without regard to case, then empty cells
    let t = column(["100", "pear", "9", "", "Apple", "-2.5", "1e3", "n/a", "apple", " 7 ",
      "+5", "-0", "0x10", "2024-01-05", "inf", "NaN"])
    let up = sorted(t, [RowKey(col: 1, kind: rkText)])
    # -2.5, -0, 5, 7, 9, 100, 1e3, inf; then 0x10, 2024-01-05, Apple, apple, n/a, pear;
    # then "" and NaN
    doAssert up == @[5'i32, 11, 10, 9, 2, 0, 6, 14, 12, 13, 4, 8, 7, 1, 3, 15], $up
    let down = sorted(t, [RowKey(col: 1, kind: rkNumber, descending: true)])
    doAssert down == @[1'i32, 7, 4, 8, 13, 12, 14, 6, 0, 2, 9, 10, 11, 5, 3, 15], $down
    # a second key breaks ties between values that are equal
    let two = "a,b\nx,2\ny,2.0\nz,02\nw,1\n"
    doAssert sorted(two, [RowKey(col: 1, kind: rkText),
      RowKey(col: 0, kind: rkText, descending: true)]) == @[3'i32, 2, 1, 0]

  block exactValues:
    # the order is that of the exact values: a whole number is its digits, any other
    # cell its float64 value (9007199254740992.5 is 9007199254740992), "1e400" is above
    # every whole number and a cell of text above both; each list is in ascending order
    let one = "1" & repeat('0', 400)
    let two = "2" & repeat('0', 400)
    let lists = [
      @["1400000000000000002.5", "1400000000000000001", "1400000000000000003"],
      @["-9007199254740993", "-9007199254740991", "-3.5", "0", "9007199254740992",
        "9007199254740993", "9007199254740995"],
      @["-1e400", "-" & two, "-" & one, "-1e300", "5", "1e300", one, two, "1e400",
        "abc", "bcd", ""]]
    var rng = initRand(7)
    for cells in lists:
      # the list reversed, rotated and shuffled 200 ways
      var tries = @[cells]
      tries.add cells.reversed
      for k in 1 ..< cells.len: tries.add cells[k .. ^1] & cells[0 ..< k]
      for _ in 0 ..< 200:
        var m = cells
        rng.shuffle m
        tries.add m
      for shuffled in tries:
        for kind in [rkText, rkNumber]:
          let o = sorted(column(shuffled), [RowKey(col: 1, kind: kind)])
          var got: seq[string]
          for r in o: got.add shuffled[r]
          doAssert got == cells, $shuffled & " " & $kind & ": " & $got
    # 1e300 as float64 is not 10^300 as a whole number: they do not tie, whichever comes first
    let w = "1" & repeat('0', 300)
    let a = sorted(column([w, "1e300"]), [RowKey(col: 1, kind: rkText)])
    let b = sorted(column(["1e300", w]), [RowKey(col: 1, kind: rkText)])
    doAssert a[0] == 1 - b[0], "1e300 and 10^300 tied: " & $a & $b
    # equal values tie and keep the file order
    let eq = column(["9007199254740992", "9007199254740992.0", "9.007199254740992e15"])
    doAssert sorted(eq, [RowKey(col: 1, kind: rkText)]) == @[0'i32, 1, 2]
    doAssert sorted(eq, [RowKey(col: 1, kind: rkText, descending: true)]) == @[0'i32, 1, 2]

  block totalOrder:
    # the comparison is a total order (antisymmetric, transitive, ties only a row with
    # itself) on a key of whole numbers and on one mixing them with other numbers; the
    # mixed key puts a fraction between two long whole numbers it cannot tell apart
    let ints = @["0", "-0", "+0", "000", "7", "+007", "-7", "-12", "9007199254740993",
      "9007199254740992", "-9007199254740993", "-9007199254740992", "1400000000000000003",
      "1400000000000000001", "12345678901234567890", "-12345678901234567890",
      "1" & repeat('0', 400), "2" & repeat('0', 400), "-1" & repeat('0', 400), "", "nan",
      "NaN"]
    let others = @["0.0", "-0.0", "1e3", "1000.0", "9.5", "-3.25", "1e-300", "-1e-300",
      "9007199254740992.5", "9007199254740993.0", "-9007199254740992.5",
      "9.007199254740993e15", "1400000000000000002.5", "inf", "-inf", "+5.0", "1e400",
      "-1e400", "5e0"]
    var mixed: seq[string]
    for i in 0 ..< ints.len:
      mixed.add ints[i]
      if i < others.len: mixed.add others[i]
    for cells in [ints, mixed, others & ints]:
      for kind in [rkText, rkNumber]:
        for desc in [false, true]:
          let s = finished(column(cells), [RowKey(col: 1, kind: kind, descending: desc)])
          let n = int32(cells.len)
          let what = $kind & " descending " & $desc & " of " & $n
          for x in 0'i32 ..< n:
            for y in 0'i32 ..< n:
              let c = s.cmpRows(x, y)
              doAssert c == -s.cmpRows(y, x), what & ": " & cells[x] & " " & cells[y]
              doAssert (c == 0) == (x == y), what
              if c < 0:
                for z in 0'i32 ..< n:
                  if s.cmpRows(y, z) < 0:
                    doAssert s.cmpRows(x, z) < 0,
                      what & ": " & cells[x] & " < " & cells[y] & " < " & cells[z]
          for i in 1 ..< s.order.len:
            doAssert s.cmpRows(s.order[i - 1], s.order[i]) < 0, what

  block randomTables:
    # 2000 random tables of mixed cells: the comparison is antisymmetric and transitive
    # over every triple of rows, and sorting a sorted table changes nothing
    const pool = ["0", "-0", "7", "007", "+7", " 7 ", "-12", "12.5", "1e3", "1000", "-1e-2",
      ".5", "9007199254740992", "9007199254740993", "9007199254740992.5", "-9007199254740993",
      "12345678901234567890", "1400000000000000001", "1400000000000000002.5", "1e400",
      "-1e400", "inf", "NaN", "nan", "abc", "Abc", "n/a", "2024-01-05", "0x1F", "", "", "x1",
      "1" & "0".repeat(60), "2" & "0".repeat(60), ".", "-.", ".e5", "1_000", "1_", "1_.5", "inf",
          "+Inf", "-inf", "Infinity", "-INFINITY"]
    var rng = initRand(12345)
    for round in 0 ..< 2000:
      let n = rng.rand(3 .. 12)
      # every other table draws from the cells that float64 cannot tell apart, and others
      let cells = if round mod 2 == 0: @pool else: @pool[12 .. 18] & @["0", "abc", ""]
      var rows: seq[array[2, string]]
      for r in 0 ..< n: rows.add [rng.sample(cells), rng.sample(cells)]
      var keys: seq[RowKey]
      for c in 0 ..< rng.rand(1 .. 2):
        keys.add RowKey(col: c, kind: rng.sample([rkNumber, rkText]),
          descending: rng.rand(1) == 1)
      proc table(order: openArray[int32]): string =
        result = "a,b\n"
        for r in order: result.add rows[r][0] & "," & rows[r][1] & "\n"
      var identity = newSeq[int32](n)
      for r in 0 ..< n: identity[r] = int32(r)
      let s = finished(table(identity), keys)
      let what = "round " & $round & " " & $rows & " " & $keys
      for x in 0'i32 ..< int32(n):
        for y in 0'i32 ..< int32(n):
          let c = s.cmpRows(x, y)
          doAssert c == -s.cmpRows(y, x), what
          doAssert (c == 0) == (x == y), what
          if c < 0:
            for z in 0'i32 ..< int32(n):
              if s.cmpRows(y, z) < 0: doAssert s.cmpRows(x, z) < 0, what
      let again = finished(table(s.order), keys)
      for r in 0 ..< n: doAssert again.order[r] == int32(r), "not idempotent: " & what

  block notNumbers:
    # a point without a digit and a `_` digit separator are text, after every number.
    # (Seen to fail with the digit and underscore checks of `readNumber` removed.)
    for cell in [".", "+.", "-.", ".e5", "+.e1", "1_000", "1_", "1__0", "1_.5", "_1"]:
      let o = sorted(column([cell, "5", "-3"]), [RowKey(col: 1, kind: rkNumber)])
      doAssert o == @[2'i32, 1, 0], cell & " " & $o
    let o = sorted(column([".5", "1_000", "1000"]), [RowKey(col: 1, kind: rkNumber)])
    doAssert o == @[0'i32, 2, 1], $o

  block infinities:
    # inf is a number: above every finite number and every whole number, however long;
    # -inf below. It ties with 1e400 (-inf with -1e400), so the next key decides.
    # (Seen to fail with inf read as text.)
    let big = "1" & repeat('0', 400)
    let o = sorted(column(["inf", "abc", big, "-INF", "5", "-" & big, "nan"]),
      [RowKey(col: 1, kind: rkNumber)])
    doAssert o == @[3'i32, 5, 4, 2, 0, 1, 6], $o
    for spelling in ["inf", "+inf", "Infinity", "+INFINITY"]:
      doAssert sorted(column(["5", spelling, big]), [RowKey(col: 1, kind: rkNumber)]) ==
        @[0'i32, 2, 1], spelling
    doAssert sorted(column(["-infinity", "-" & big]), [RowKey(col: 1, kind: rkNumber)]) ==
      @[0'i32, 1]
    let tie = "a,b,c\nx,1e400,2\nx,inf,1\nx,-1e400,2\nx,-inf,1\n"
    doAssert sorted(tie, [RowKey(col: 1, kind: rkNumber), RowKey(col: 2, kind: rkNumber)]) ==
      @[3'i32, 2, 1, 0]

  block decimalCommaFirst:
    # with a decimal comma `,5` and `-,5` are numbers like `.5`; without one they are
    # text. (Seen to fail with the comma left out of readNumber's first character.)
    var g = build("a\tb\nx\t7\nx\t,5\nx\t-,5\nx\tz\n")
    doAssert g.log.len == 4
    let key = [RowKey(col: 1, kind: rkNumber)]
    for comma in [true, false]:
      g.map.decimalComma = comma
      let s = newSortBuild(g.log.len, key)
      while not s.advance(g.log, g.view, g.map, 3): discard
      let want = if comma: @[2'i32, 1, 0, 3] else: @[0'i32, 1, 2, 3]
      doAssert s.order == want, $comma & " " & $s.order

  block noKeys:
    doAssert sorted(text, newSeq[RowKey]()) == @[0'i32, 1, 2, 3, 4]

  block rowsUntouched:
    let before = b.log.cell(1, 1)
    discard sorted(text, [RowKey(col: 1, kind: rkText)])
    doAssert b.log.cell(1, 1) == before and b.log.len == 5

  block layoutPlaces:
    let keys = @["A", "B", "C", "D"]
    let l = ShotLayout(columns: @[ShotColumnLayout(name: "C", width: 12),
      ShotColumnLayout(name: "A", hidden: true), ShotColumnLayout(name: "Gone")],
      sort: @[(name: "B", descending: true), (name: "Gone", descending: false)])
    let p = l.places(keys, [true, true, true, true])
    doAssert p.len == 4
    doAssert p[0].col == 2 and p[0].width == 12'f32 and p[1].col == 0 and p[1].hidden
    doAssert p[2].col == 1 and p[3].col == 3 and not p[2].hidden, "newColumn: unknown go last"
    doAssert l.sortColumns(keys) == @[(col: 1, descending: true)]
    let ignored = l.places(keys, [true, false, true, true])
    doAssert ignored.len == 3 and ignored[2].col == 3, "an ignored column stays out"

  block twinNames:
    let keys = @["X", "X"]
    let l = ShotLayout(columns: @[ShotColumnLayout(name: "X", hidden: true),
      ShotColumnLayout(name: "X")])
    let p = l.places(keys, [true, true])
    doAssert p[0].col == 0 and p[0].hidden and p[1].col == 1 and not p[1].hidden

  block nifRoundTrip:
    let l = ShotLayout(columns: @[ShotColumnLayout(name: "Shot \"point\"", width: 10.5),
      ShotColumnLayout(name: "Y", hidden: true)], sort: @[(name: "Y", descending: true)])
    var w = initNifWriter()
    w.writeLayout l
    let nodes = parseNif(w.text, "t")
    var back = ShotLayout()
    for n in nodes:
      if n.kind == nkTree and n.tag == "layout": back = readLayout(n)
    doAssert back == l, $back
    var empty = initNifWriter()
    empty.writeLayout ShotLayout()
    doAssert "layout" notin empty.text

  block savedLayouts:
    var saved: seq[SavedShotLayout]
    let l = ShotLayout(sort: @[(name: "A", descending: false)])
    saved.remember("h1", l)
    saved.remember("h2", l)
    saved.remember("h1", ShotLayout(sort: @[(name: "B", descending: false)]))
    doAssert saved.len == 2 and saved[0].headers == "h1"
    doAssert saved.layoutFor("h1").sort[0].name == "B"
    saved.remember("h1", ShotLayout())
    doAssert saved.len == 1 and saved.layoutFor("h1").isDefault

  block bigLog:
    var big = "shot point,t,name\n"
    for i in 0 ..< 200_000:
      big.add $((i * 7919) mod 100_003) & "," & $(i mod 977) & ",n" & $(i mod 5003) & "\n"
    let g = build(big)
    let t0 = getMonoTime()
    let s = newSortBuild(g.log.len, [RowKey(col: 0, kind: rkNumber),
      RowKey(col: 2, kind: rkText, descending: true)])
    while not s.advance(g.log, g.view, g.map, 20_000): discard
    let ms = (getMonoTime() - t0).inMilliseconds
    echo "sorted 200000 rows by two columns in ", ms, " ms"
    doAssert ms < 5000
    for i in 1 ..< s.order.len:
      doAssert cmp(g.log.cell(s.order[i - 1], 0).parseInt, g.log.cell(s.order[i], 0).parseInt) <= 0

  echo "tshotsort: ok"

when isMainModule:
  main()
