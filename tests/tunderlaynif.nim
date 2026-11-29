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
import viewSEG/core/[crsdef, project, projectnif, underlays]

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

  echo "tunderlaynif: ok"

when isMainModule:
  main()
