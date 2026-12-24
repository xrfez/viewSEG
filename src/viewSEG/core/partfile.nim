## An exclusive part file beside a destination name, and the removal of that
## part and the writer's temporary file. The destination is never created or
## removed here.

import std/[os, random, strutils, times]
import filesystem

proc claimPart*(dest: string): string =
  ## An empty file next to `dest`, `<dest>.part-<random>`, created exclusively
  ## so it is ours. "" when every name tried already exists.
  const hex = "0123456789abcdef"
  var rng = initRand(getTime().toUnix * 1_000_000_007 + getTime().nanosecond +
    int64(getCurrentProcessId()) * 7919)
  for attempt in 0 ..< 16:
    var name = dest & ".part-"
    for k in 0 ..< 12: name.add hex[rng.rand(15)]
    if fs.createExclusive(name): return name
  ""

proc dropOurs*(part: string): bool =
  ## Removes `part` and the writer's temporary file next to it
  ## (`<part>.<random>.tmp`). Never a destination name: `part` is a file this
  ## job created. True when `part` is gone.
  if part.len == 0: return false
  result = fs.tryRemoveFile(part)
  let folder = part.parentDir
  let dir = if folder.len == 0: "." else: folder
  let prefix = extractFilename(part) & "."
  try:
    for kind, path in fs.walkDir(dir):
      if kind notin {pcFile, pcLinkToFile}: continue
      let name = extractFilename(path)
      if name.startsWith(prefix) and name.endsWith(".tmp"):
        discard fs.tryRemoveFile(path)
  except OSError:
    discard
