## A list found by path (`core/pathlist`): positions as a walk of the list
## gives them after adding, removing from the middle, changing a path and
## clearing, and the first entry of a path that is there twice.
##
## Seen to fail: with `removeAt` not rebuilding the table, "after a removal
## from the middle, c is at 1"; with `replaceAt` not rebuilding it when the
## path changes, "the old path is gone". Each omitted revision bump leaves the
## matching mutation invisible to a reader holding the previous revision.

import std/assertions
import viewSEG/core/pathlist

type Item = object
  path: string
  n: int

func walk(l: PathList[Item]; path: string): int =
  ## What the walk of the list that the table replaces gave.
  result = -1
  for i in 0 ..< l.len:
    if l[i].path == path: return i

proc main*() =
  block add_and_find:
    var l: PathList[Item]
    doAssert l.find("a") == -1
    for p in ["a", "b", "c"]: l.add Item(path: p)
    doAssert l.len == 3 and l.high == 2
    doAssert l.find("a") == 0 and l.find("c") == 2 and l.find("x") == -1
    l[1].n = 7
    doAssert l[1].n == 7 and l.find("b") == 1

  block remove_from_the_middle:
    var l: PathList[Item]
    for p in ["a", "b", "c", "d"]: l.add Item(path: p)
    l.removeAt 1
    doAssert l.len == 3
    doAssert l.find("b") == -1, "b is gone"
    doAssert l.find("c") == 1, "after a removal from the middle, c is at 1"
    doAssert l.find("d") == 2 and l.find("a") == 0
    for p in ["a", "b", "c", "d"]: doAssert l.find(p) == l.walk(p)

  block path_change:
    var l: PathList[Item]
    for p in ["a", "b", "c"]: l.add Item(path: p)
    l.replaceAt 1, Item(path: "z", n: 5)
    doAssert l.find("b") == -1, "the old path is gone"
    doAssert l.find("z") == 1 and l[1].n == 5
    l.replaceAt 1, Item(path: "z", n: 6)
    doAssert l.find("z") == 1 and l[1].n == 6
    for p in ["a", "b", "c", "z"]: doAssert l.find(p) == l.walk(p)

  block duplicate_path_is_the_first:
    var l: PathList[Item]
    l.add Item(path: "a", n: 1)
    l.add Item(path: "b")
    l.add Item(path: "a", n: 2)
    doAssert l.find("a") == 0 and l.walk("a") == 0
    l.removeAt 0
    doAssert l.find("a") == 1 and l.walk("a") == 1, "the other one is found now"
    l.replaceAt 1, Item(path: "q")
    doAssert l.find("a") == -1 and l.find("q") == 1

  block clear_and_mutate:
    var l: PathList[Item]
    for p in ["a", "b"]: l.add Item(path: p)
    for e in l.mitems: e.n = 3
    doAssert l[0].n == 3 and l[1].n == 3
    l.clear()
    doAssert l.len == 0 and l.find("a") == -1
    l.add Item(path: "b")
    doAssert l.find("b") == 0

  block revisions:
    var l: PathList[Item]
    template advances(message: string; change: untyped) =
      let before = l.revision
      change
      doAssert l.revision > before, message

    advances("adding an entry kept the revision"):
      l.add Item(path: "a")
    advances("indexed mutable access kept the revision"):
      l[0].n = 1
    advances("mutable iteration kept the revision"):
      for e in l.mitems: e.n = 2
    advances("replacing an entry kept the revision"):
      l.replaceAt(0, Item(path: "a", n: 3))
    let before = l.revision
    for i, e in l.pairs: doAssert i == 0 and e.n == 3
    doAssert l.revision == before, "borrowed pairs advanced the revision"
    advances("removing an entry kept the revision"):
      l.removeAt(0)
    l.add Item(path: "a")
    advances("clearing the list kept the revision"):
      l.clear()

  block many:
    var l: PathList[Item]
    for i in 0 ..< 2000: l.add Item(path: "/f/" & $i)
    for i in countup(1, 1999, 3): l.removeAt min(i, l.high)
    for i in 0 ..< 2000:
      let p = "/f/" & $i
      doAssert l.find(p) == l.walk(p), p
  echo "tpathlist: ok"

when isMainModule:
  main()
