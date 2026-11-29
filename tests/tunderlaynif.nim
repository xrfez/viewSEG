## The pictures under the map (`core/underlays`) and their node in the project document
## (`core/projectnif`), without a window:
##
## - several entries with every field read back as written, and written again to the same
##   bytes; only a system the user chose is written;
## - each action, with its edges: the first moved up, the last moved down, a missing file,
##   an opacity out of range (held) and a NaN (refused), a second add, a full list, a
##   system with no code;
## - an over-long list cut at the cap, a malformed entry said and left out, an unknown
##   child ignored, a document with no node read as no pictures.
##
## Seen to fail: with the writer leaving out `opacity`, "round trip" failed; with the cap
## not applied on reading, "cut at the cap" failed.

import std/[options, strutils, times]
import viewSEG/core/[crsdef, nif, project, projectnif, underlays]

proc entry(name, path, absolute: string; opacity = 1.0): UnderlayEntry =
  result = initUnderlayEntry(path, absolute, name)
  result.opacity = opacity

proc textOf(d: ProjectDoc): string = projectDocument(d)

proc readBack(text: string; problems: var seq[string]): ProjectDoc =
  readProject(text, "project.nif", problems)

proc doc(entries: seq[UnderlayEntry]): ProjectDoc =
  result = ProjectDoc(name: "t")
  result.underlays = entries

proc act(list: var seq[UnderlayEntry]; a: UnderlayAction): string = list.apply(a)

proc main*() =
  block round_trip:
    var a = entry("ortho", "maps/ortho.tif", "/data/job/maps/ortho.tif", 0.8)
    a.identified = true
    a.size = 123456789
    a.modified = initTime(1763200961, 120000000)
    a.quick = 0x1f2e3d4c5b6a7988'u64
    a.crs = some(SourceCrs(def: CrsDef(code: "EPSG:32614", name: "WGS 84 / UTM 14N"),
      origin: coUser, said: ""))
    var b = entry("", "", "/mnt/other/\"q\" é.tif", 0.0)
    b.shown = false
    let c = entry("c", "c.tif", "", 1.0)
    let text = textOf(doc(@[a, b, c]))
    var problems: seq[string] = @[]
    let back = readBack(text, problems)
    doAssert problems.len == 0, problems.join("; ")
    doAssert back.underlays.len == 3
    doAssert back.underlays[0] == a, "round trip: first entry"
    doAssert back.underlays[1] == b, "round trip: second entry"
    doAssert back.underlays[2] == c
    doAssert textOf(back) == text, "written text is stable"
    doAssert text.find("(underlays") > 0
    doAssert text.find("(from user)") > 0

  block only_a_user_system_is_written:
    var a = entry("a", "a.tif", "")
    a.crs = some(SourceCrs(def: CrsDef(code: "EPSG:4326"), origin: coAssumed))
    let text = textOf(doc(@[a]))
    doAssert text.find("EPSG:4326") < 0, "an assumed system is never written"
    var problems: seq[string] = @[]
    doAssert readBack(text, problems).underlays[0].crs.isNone

  block absent_node:
    var problems: seq[string] = @[]
    let text = textOf(ProjectDoc(name: "t"))
    doAssert text.find("underlays") < 0
    doAssert readBack(text, problems).underlays.len == 0
    doAssert problems.len == 0

  block malformed:
    let base = textOf(doc(@[entry("ok", "ok.tif", "")]))
    let bad = base.replace("(underlays", """(underlays
    (underlay (name "nofile") (shown true))
    (underlay (file (path "x.tif")) (opacity "high"))
    (underlay (file (path "y.tif")) (crs (code "EPSG:4326") (from header)))
    (underlay (file (path "ok.tif")))
    (underlay (file (path "z.tif")) (opacity 7) (future 1) (shown false))
    (stray)""")
    var problems: seq[string] = @[]
    let back = readBack(bad, problems)
    doAssert problems.len >= 4, "said: " & $problems.len
    var keys: seq[string] = @[]
    for e in back.underlays: keys.add e.key
    doAssert keys == @["x.tif", "y.tif", "ok.tif", "z.tif"], $keys
    doAssert back.underlays[0].opacity == 1.0, "a bad opacity keeps the default"
    doAssert back.underlays[1].crs.isNone, "a header's system is left out"
    doAssert back.underlays[3].opacity == 1.0, "7 is held to 1"
    doAssert not back.underlays[3].shown

  block cut_at_the_cap:
    var text = "(.nif27)\n(project (version 1) (underlays\n"
    for i in 0 ..< MaxUnderlays + 3: text.add "(underlay (file (path \"p" & $i & ".tif\")))\n"
    text.add "))\n"
    var problems: seq[string] = @[]
    let back = readBack(text, problems)
    doAssert back.underlays.len == MaxUnderlays
    doAssert back.underlays[^1].key == "p" & $(MaxUnderlays - 1) & ".tif"
    doAssert problems.len == 3

  block actions:
    var l: seq[UnderlayEntry] = @[]
    doAssert l.act(UnderlayAction(kind: uaAdd, entry: entry("a", "", "/a.tif"))) == ""
    doAssert l.act(UnderlayAction(kind: uaAdd, entry: entry("b", "", "/b.tif", 5.0))) == ""
    doAssert l.act(UnderlayAction(kind: uaAdd, entry: entry("c", "", "/c.tif"))) == ""
    doAssert l[1].opacity == 1.0, "add holds opacity"
    doAssert l.act(UnderlayAction(kind: uaAdd, entry: entry("a", "", "/a.tif"))).len > 0,
      "a second add of one file is refused"
    doAssert l.act(UnderlayAction(kind: uaAdd, entry: initUnderlayEntry("", ""))).len > 0
    doAssert l.len == 3
    # move
    doAssert l.act(UnderlayAction(kind: uaMoveUp, file: "/a.tif")).len > 0, "first up"
    doAssert l.act(UnderlayAction(kind: uaMoveDown, file: "/c.tif")).len > 0, "last down"
    doAssert l.act(UnderlayAction(kind: uaMoveUp, file: "/c.tif")) == ""
    doAssert l[1].key == "/c.tif" and l[2].key == "/b.tif"
    doAssert l.act(UnderlayAction(kind: uaMoveDown, file: "/a.tif")) == ""
    doAssert l[0].key == "/c.tif" and l[1].key == "/a.tif"
    # show, opacity
    doAssert l.act(UnderlayAction(kind: uaShow, showFile: "/a.tif", shown: false)) == ""
    doAssert not l[1].shown
    doAssert l.act(UnderlayAction(kind: uaOpacity, opacityFile: "/a.tif", opacity: -2.0)) == ""
    doAssert l[1].opacity == 0.0
    doAssert l.act(UnderlayAction(kind: uaOpacity, opacityFile: "/a.tif", opacity: 9.0)) == ""
    doAssert l[1].opacity == 1.0
    doAssert l.act(UnderlayAction(kind: uaOpacity, opacityFile: "/a.tif", opacity: 0.25)) == ""
    doAssert l.act(UnderlayAction(kind: uaOpacity, opacityFile: "/a.tif", opacity: NaN)).len > 0
    doAssert l[1].opacity == 0.25, "a NaN changes nothing"
    # system
    doAssert l.act(UnderlayAction(kind: uaSystem, systemFile: "/a.tif",
      def: CrsDef(name: "no code"))).len > 0
    doAssert l.act(UnderlayAction(kind: uaSystem, systemFile: "/a.tif",
      def: CrsDef(code: "EPSG:32614"))) == ""
    doAssert l[1].crs.get.origin == coUser
    doAssert l.act(UnderlayAction(kind: uaClearSystem, file: "/a.tif")) == ""
    doAssert l[1].crs.isNone
    # missing
    doAssert l.act(UnderlayAction(kind: uaRemove, file: "/none.tif")).len > 0
    doAssert l.act(UnderlayAction(kind: uaMoveUp, file: "/none.tif")).len > 0
    doAssert l.act(UnderlayAction(kind: uaMoveDown, file: "/none.tif")).len > 0
    doAssert l.act(UnderlayAction(kind: uaClearSystem, file: "/none.tif")).len > 0
    doAssert l.act(UnderlayAction(kind: uaShow, showFile: "/none.tif")).len > 0
    doAssert l.act(UnderlayAction(kind: uaOpacity, opacityFile: "/none.tif", opacity: 1.0)).len > 0
    doAssert l.act(UnderlayAction(kind: uaSystem, systemFile: "/none.tif",
      def: CrsDef(code: "EPSG:1"))).len > 0
    # remove keeps the order
    doAssert l.act(UnderlayAction(kind: uaRemove, file: "/a.tif")) == ""
    doAssert l.len == 2 and l[0].key == "/c.tif" and l[1].key == "/b.tif"

  block full_list:
    var l: seq[UnderlayEntry] = @[]
    for i in 0 ..< MaxUnderlays:
      doAssert l.act(UnderlayAction(kind: uaAdd, entry: entry("", "", "/" & $i & ".tif"))) == ""
    let said = l.act(UnderlayAction(kind: uaAdd, entry: entry("", "", "/x.tif")))
    doAssert said.len > 0 and l.len == MaxUnderlays
    doAssert said.find("8") >= 0

  block add_drops_an_assumed_system:
    var l: seq[UnderlayEntry] = @[]
    var e = entry("", "", "/a.tif")
    e.crs = some(SourceCrs(def: CrsDef(code: "EPSG:4326"), origin: coAssumed))
    doAssert l.act(UnderlayAction(kind: uaAdd, entry: e)) == ""
    doAssert l[0].crs.isNone

  block unknown_children_are_kept:
    let text = "(.nif27)\n(project (version 1)\n (underlays\n" &
      "  (underlay (file (path \"a.tif\")) (shown true) (opacity 1.0)\n" &
      "   (crs (code \"EPSG:32614\") (from user) (said \"\") (future2 1))\n" &
      "   (future1 \"x\" (deep 2)))\n" &
      "  (future0 3)))\n"
    var problems: seq[string] = @[]
    let back = readBack(text, problems)
    doAssert problems.len == 0, problems.join("; ")
    doAssert back.underlaysLater.len == 1
    doAssert back.underlays[0].later.len == 1
    doAssert back.underlays[0].crsLater.len == 1
    let again = textOf(back)
    doAssert again.find("(future0 3)") > 0 and again.find("(future1") > 0 and
      again.find("(future2 1)") > 0, again
    doAssert textOf(readBack(again, problems)) == again

  block second_node_is_ignored:
    let text = "(.nif27)\n(project (version 1)\n (underlays (underlay (file (path \"a.tif\"))))\n" &
      " (underlays (underlay (file (path \"b.tif\")))))\n"
    var problems: seq[string] = @[]
    let back = readBack(text, problems)
    doAssert back.underlays.len == 1 and back.underlays[0].key == "a.tif"
    doAssert problems.len == 1 and problems[0].find("twice") > 0

  block remove_the_first_of_three:
    var l: seq[UnderlayEntry] = @[]
    for n in ["/a.tif", "/b.tif", "/c.tif"]:
      doAssert l.act(UnderlayAction(kind: uaAdd, entry: entry("", "", n))) == ""
    doAssert l.act(UnderlayAction(kind: uaRemove, file: "/a.tif")) == ""
    doAssert l.len == 2 and l[0].key == "/b.tif" and l[1].key == "/c.tif"

  block same_picture_moved_project:
    var l: seq[UnderlayEntry] = @[]
    doAssert l.act(UnderlayAction(kind: uaAdd,
      entry: entry("", "maps/o.tif", "/old/job/maps/o.tif"))) == ""
    let said = l.act(UnderlayAction(kind: uaAdd,
      entry: entry("", "maps/o.tif", "/new/job/maps/o.tif")))
    doAssert said.find("already") > 0, said
    doAssert l.act(UnderlayAction(kind: uaAdd,
      entry: entry("", "", "/old/job/maps/../maps/o.tif"))).len > 0, "same absolute path"
    doAssert l.find("maps/o.tif") == 0 and l.find("/new/job/maps/o.tif") < 0
    doAssert l.find("/old/job/maps/o.tif") == 0
    # the reader says it and keeps the first
    let text = "(.nif27)\n(project (version 1) (underlays\n" &
      "(underlay (file (path \"m/o.tif\") (absolute \"/old/m/o.tif\")))\n" &
      "(underlay (file (path \"m/o.tif\") (absolute \"/new/m/o.tif\")))\n" &
      "(underlay (file (path \"x.tif\") (absolute \"/old/m/o.tif\")))))\n"
    var problems: seq[string] = @[]
    let back = readBack(text, problems)
    doAssert back.underlays.len == 1 and back.underlays[0].absolute == "/old/m/o.tif"
    doAssert problems.len == 2

  block a_bad_value_does_not_replace_a_good_one:
    let text = "(.nif27)\n(project (version 1) (underlays\n" &
      "(underlay (file (path \"a.tif\")) (size 3) (size -5) (modified 1 2)" &
      " (quick \"0000000000000001\") (quick \"zz\"))))\n"
    var problems: seq[string] = @[]
    let back = readBack(text, problems)
    doAssert back.underlays[0].identified and back.underlays[0].size == 3
    doAssert back.underlays[0].quick == 1'u64
    doAssert problems.len == 2, $problems
    let none = "(.nif27)\n(project (version 1) (underlays\n" &
      "(underlay (file (path \"a.tif\")) (size -5) (modified 1 2)" &
      " (quick \"0000000000000001\"))))\n"
    problems = @[]
    doAssert not readBack(none, problems).underlays[0].identified

  block a_new_system_forgets_the_old_ones_children:
    let text = "(.nif27)\n(project (version 1) (underlays (underlay (file (path \"a.tif\"))\n" &
      " (crs (code \"EPSG:1\") (from user) (old 1)))))\n"
    var problems: seq[string] = @[]
    var l = readBack(text, problems).underlays
    doAssert l[0].crsLater.len == 1
    doAssert l.act(UnderlayAction(kind: uaSystem, systemFile: "a.tif",
      def: CrsDef(code: "EPSG:2"))) == ""
    doAssert l[0].crsLater.len == 0
    l = readBack(text, problems).underlays
    doAssert l.act(UnderlayAction(kind: uaClearSystem, file: "a.tif")) == ""
    doAssert l[0].crsLater.len == 0

  block a_code_is_kept_without_its_wkt:
    var l: seq[UnderlayEntry] = @[]
    doAssert l.act(UnderlayAction(kind: uaAdd, entry: entry("", "", "/a.tif"))) == ""
    doAssert l.act(UnderlayAction(kind: uaSystem, systemFile: "/a.tif",
      def: CrsDef(code: "EPSG:1", wkt: "W"))) == ""
    doAssert l[0].crs.get.def.wkt == ""
    doAssert l.act(UnderlayAction(kind: uaSystem, systemFile: "/a.tif",
      def: CrsDef(wkt: "W"))) == ""
    doAssert l[0].crs.get.def.wkt == "W"

  block partial_identity:
    let text = "(.nif27)\n(project (version 1) (underlays\n" &
      "(underlay (file (path \"a.tif\")) (size 5) (quick \"00000000000000ff\"))\n" &
      "(underlay (file (path \"b.tif\")) (size 5) (modified 1 2) (quick \"00000000000000ff\"))))\n"
    var problems: seq[string] = @[]
    let back = readBack(text, problems)
    doAssert not back.underlays[0].identified and back.underlays[0].size == 0
    doAssert back.underlays[1].identified and back.underlays[1].quick == 0xff'u64
    doAssert problems.len == 1, $problems

  block crs_messages_and_first_valid_counts:
    let text = "(.nif27)\n(project (version 1) (underlays (underlay (file (path \"a.tif\"))\n" &
      " (crs (code \"EPSG:1\"))\n (crs (code \"EPSG:2\") (from header))\n" &
      " (crs (code \"EPSG:3\") (from user))\n (crs (code \"EPSG:4\") (from user)))))\n"
    var problems: seq[string] = @[]
    let back = readBack(text, problems)
    doAssert back.underlays[0].crs.get.def.code == "EPSG:3"
    var twice = 0
    for pr in problems:
      doAssert pr.find("survey file") < 0, pr
      if pr.find("twice") >= 0: inc twice
    doAssert twice == 1, $problems

  block unusable_systems_are_refused:
    var l: seq[UnderlayEntry] = @[]
    doAssert l.act(UnderlayAction(kind: uaAdd, entry: entry("", "", "/a.tif"))) == ""
    doAssert l.act(UnderlayAction(kind: uaSystem, systemFile: "/a.tif",
      def: CrsDef(code: "  "))).len > 0, "a blank code"
    doAssert l.act(UnderlayAction(kind: uaSystem, systemFile: "/a.tif",
      def: CrsDef(wkt: 'W'.repeat(MaxWktBytes + 1)))).len > 0, "a long wkt"
    doAssert l[0].crs.isNone
    doAssert l.act(UnderlayAction(kind: uaSystem, systemFile: "/a.tif",
      def: CrsDef(code: " epsg:32614 "))) == ""
    doAssert l[0].crs.get.def.code == "EPSG:32614", "the code is made normal"
    var e = entry("", "", "/b.tif")
    e.crs = some(SourceCrs(def: CrsDef(name: "nothing"), origin: coUser))
    doAssert l.act(UnderlayAction(kind: uaAdd, entry: e)).len > 0
    doAssert l.len == 1

  block caps_on_name_and_path:
    var l: seq[UnderlayEntry] = @[]
    doAssert l.act(UnderlayAction(kind: uaAdd,
      entry: entry('n'.repeat(MaxUnderlayName + 1), "", "/a.tif"))).len > 0
    doAssert l.act(UnderlayAction(kind: uaAdd,
      entry: entry("", "", "/" & 'p'.repeat(MaxUnderlayPath)))).len > 0
    doAssert l.act(UnderlayAction(kind: uaAdd,
      entry: entry('n'.repeat(MaxUnderlayName), "", "/" & 'p'.repeat(MaxUnderlayPath - 1)))) == ""
    let text = "(.nif27)\n(project (version 1) (underlays\n" &
      "(underlay (name \"" & 'n'.repeat(MaxUnderlayName + 1) & "\") (file (path \"a.tif\")))\n" &
      "(underlay (file (path \"" & 'p'.repeat(MaxUnderlayPath + 1) & "\")))))\n"
    var problems: seq[string] = @[]
    doAssert readBack(text, problems).underlays.len == 0
    doAssert problems.len == 2

  block write_read_write_is_stable_after_any_action:
    # A fixed pseudo-random run over every action, odd inputs included.
    var
      l: seq[UnderlayEntry] = @[]
      seed = 12345'u32
    proc next(n: int): int =
      seed = seed * 1664525'u32 + 1013904223'u32
      int((seed shr 8) mod uint32(n))
    let files = ["/a.tif", "/b.tif", "/c é.tif", "/d\"q\".tif", "rel/e.tif", "/none.tif"]
    let codes = ["EPSG:32614", " epsg:2278 ", "", "  ", "EPSG:4326"]
    let opac = [0.0, 0.25, 1.0, 7.0, -3.0, NaN, Inf]
    for step in 0 ..< 400:
      let f = files[next(files.len)]
      var a: UnderlayAction
      case next(8)
      of 0:
        var e = entry("n" & $step, (if f[0] == '/': "" else: f), (if f[0] == '/': f else: ""),
          opac[next(opac.len)])
        if next(2) == 0:
          e.identified = true
          e.size = int64(next(1000))
          e.modified = initTime(int64(next(100000)), next(1000))
          e.quick = uint64(next(100000))
        if next(3) == 0:
          e.crs = some(SourceCrs(def: CrsDef(code: codes[next(codes.len)]),
            origin: (if next(2) == 0: coUser else: coAssumed)))
        a = UnderlayAction(kind: uaAdd, entry: e)
      of 1: a = UnderlayAction(kind: uaRemove, file: f)
      of 2: a = UnderlayAction(kind: uaShow, showFile: f, shown: next(2) == 0)
      of 3: a = UnderlayAction(kind: uaOpacity, opacityFile: f, opacity: opac[next(opac.len)])
      of 4: a = UnderlayAction(kind: uaMoveUp, file: f)
      of 5: a = UnderlayAction(kind: uaMoveDown, file: f)
      of 6: a = UnderlayAction(kind: uaSystem, systemFile: f,
        def: CrsDef(code: codes[next(codes.len)], wkt: (if next(4) == 0: "W" else: "")))
      else: a = UnderlayAction(kind: uaClearSystem, file: f)
      discard l.act(a)
      doAssert l.len <= MaxUnderlays
      let text = textOf(doc(l))
      var problems: seq[string] = @[]
      let back = readBack(text, problems)
      doAssert problems.len == 0 and back.underlays.len == l.len,
        "step " & $step & ": " & problems.join("; ")
      doAssert textOf(back) == text, "step " & $step
      doAssert back.underlays == l, "step " & $step & ": what is read is what is kept"

  echo "tunderlaynif: ok"

when isMainModule:
  main()
