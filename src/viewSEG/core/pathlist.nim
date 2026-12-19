## A list of entries that each have a `path`, found by path without a scan.
##
## The entries keep their order and their positions. A table from path to
## position is kept beside them, so finding an entry costs one lookup, not a
## walk of the list: with thousands of files, a walk for each of them made
## the work quadratic. Entries are added, replaced and removed only through
## the procs here, which keep the table true; a path is never assigned
## through `[]` or `mitems` (use `replaceAt`). When two entries have the
## same path, `find` gives the first, as a walk of the list did.
##
## A build that is not `release` checks the table against the list after a
## change.

import std/tables

type
  PathList*[T] = object
    ## `T` has a `path: string` field.
    revision: int
    entries: seq[T]
    index: Table[string, int] ## path to the position of the first entry of it

func len*[T](l: PathList[T]): int {.inline.} =
  l.entries.len

func high*[T](l: PathList[T]): int {.inline.} =
  l.entries.high

func revision*[T](l: PathList[T]): int {.inline.} =
  ## Changes when entries are added, removed, replaced or exposed to mutable access.
  ## A borrowed mutable entry must be used before reading the revision again.
  l.revision

when not defined(release):
  func isTrue[T](l: PathList[T]): bool =
    ## Whether the table is exactly what a walk of the list would find.
    var first = initTable[string, int]()
    for i, e in l.entries:
      if e.path notin first: first[e.path] = i
    result = first.len == l.index.len
    for path in first.keys:
      if l.index.getOrDefault(path, -1) != first[path]: result = false

func reindex[T](l: var PathList[T]) =
  l.index.clear()
  for i, e in l.entries:
    if e.path notin l.index: l.index[e.path] = i
  when not defined(release):
    assert l.isTrue

func find*[T](l: PathList[T]; path: string): int =
  ## The position of the first entry at `path`; -1 for none.
  result = l.index.getOrDefault(path, -1)
  when not defined(release):
    assert result < 0 or l.entries[result].path == path

func add*[T](l: var PathList[T]; e: sink T) =
  ## Appends `e`.
  let at = l.entries.len
  if e.path notin l.index: l.index[e.path] = at
  l.entries.add e
  inc l.revision
  when not defined(release):
    assert l.index.len <= l.entries.len and l.entries[l.index[l.entries[at].path]].path ==
      l.entries[at].path

func removeAt*[T](l: var PathList[T]; i: int) =
  ## Takes out the entry at `i`; those after it move up one.
  l.entries.delete i
  inc l.revision
  l.reindex

func replaceAt*[T](l: var PathList[T]; i: int; e: sink T) =
  ## Puts `e` in place of the entry at `i`, whatever its path.
  let same = l.entries[i].path == e.path
  l.entries[i] = e
  inc l.revision
  if not same: l.reindex

func clear*[T](l: var PathList[T]) =
  l.entries.setLen 0
  inc l.revision
  l.index.clear()

func `[]`*[T](l: PathList[T]; i: int): lent T {.inline.} =
  l.entries[i]

func `[]`*[T](l: var PathList[T]; i: int): var T {.inline.} =
  ## For changing the entry's fields, never its `path` (see `replaceAt`).
  ## Use `items` or `pairs` for reads from a mutable list without changing its revision.
  inc l.revision
  l.entries[i]

iterator items*[T](l: PathList[T]): lent T =
  for e in l.entries: yield e

iterator pairs*[T](l: PathList[T]): (int, lent T) =
  ## Borrow each entry with its list position.
  for i, e in l.entries: yield (i, e)

iterator mitems*[T](l: var PathList[T]): var T =
  ## The fields may change, never a `path`.
  inc l.revision
  for e in l.entries.mitems: yield e
  when not defined(release):
    assert l.isTrue
