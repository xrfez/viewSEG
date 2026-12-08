## A failed write onto a damaged reference index (read, but not an index):
## the folder is left as it was. Every path that writes the index of an
## archive whose index.nif is damaged, beside an older index.nif.damaged, is
## run with the write failing (a full disk): an agent's store and generate
## (`storeSamples`, `irNone`), a copy of a reference and of a rule
## (`copyInto`), and a trace of each record (`storePilotRule`). Each leaves
## index.nif and index.nif.damaged as they were, no new SEG-Y and no temporary
## file, and says the write's error. A successful write still moves the
## damaged index aside over the older one.
##
## Seen to fail: with `writeIndex` moving the damaged index aside before the
## new one was written, "index.nif was not left as it was" (no index.nif, the
## older index.nif.damaged replaced); with `storeSamples` removing its SEG-Y
## only for a fresh index, "a new SEG-Y was left"; with the rename's failure
## not moving the damaged index back, "the damaged index was not moved back";
## with that branch's temporary file not removed, "a temporary file was
## left"; with the set-aside's failure keeping its temporary file, "a
## temporary file was left"; with the move back's failure not added to the
## message, "what is left was not named".

import std/[algorithm, os, strutils]
import viewSEG/core/[filesystem, references]

const
  Damaged = "this is not nif"
  Older = "older kept index"
  Full = "no space left on device"

var writes = 0 # the hooks' count of the writes they watch

proc tempDir(): string =
  result = getTempDir() / "viewSEG-treferenceindex-" & $getCurrentProcessId()
  createDir(result)

proc removeTemp(dir: string) =
  if dirExists(dir): removeDir(dir)

proc folderBytes(folder: string): seq[string] =
  ## Every file in `folder`, by name, with its bytes: read past the file-system hook.
  result = @[]
  for kind, p in walkDir(folder):
    if kind == pcFile: result.add p.extractFilename & "=" & readFile(p)
  result.sort()

proc fullDisk(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  ## The first write into the new index's temporary file fails (the disk is
  ## full); its removal afterwards is allowed.
  if op == foWrite and ReferenceIndexName & "." in path and path.endsWith(".tmp"):
    inc writes
    if writes == 1: raise newException(OSError, Full)

proc failedRename(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  ## The first write of index.nif itself (the rename of the new index onto
  ## it) fails; a later one is allowed.
  if op == foWrite and path.endsWith(ReferenceIndexName):
    inc writes
    if writes == 1: raise newException(OSError, Full)

proc noIndexWrite(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  ## Every write of index.nif itself fails: the rename and the move back.
  if op == foWrite and path.endsWith(ReferenceIndexName):
    raise newException(OSError, Full)

proc noSetAside(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  ## The damaged index cannot be moved aside.
  if op == foWrite and path.endsWith(ReferenceIndexName & ".damaged"):
    raise newException(OSError, "read-only file")

proc damagedArchive(folder: string) =
  ## A damaged index.nif beside an older index.nif.damaged.
  createDir(folder)
  writeFile(indexPath(folder), Damaged)
  writeFile(indexPath(folder) & ".damaged", Older)

type Path = enum
  pStore = "an agent's store"
  pGenerate = "an agent's generate"
  pCopy = "a copy"
  pCopyRule = "a copy of a rule"
  pRule = "a trace of each record"

proc source(dir: string): string =
  ## A healthy archive holding a stored trace ("trace") and a rule ("rule").
  result = referencesFolder(dir / "source")
  if not fileExists(indexPath(result)):
    let origin = ReferenceOrigin(generated: false, fileName: "a.sgy", trace: 1, fromMs: 0,
      toMs: 2)
    discard storeSamples(result, "trace", 2000, @[1'f32, 2], origin)
    discard storePilotRule(result, PilotRule(name: "rule", aux: true, trace: 2, startMs: 0,
      spanMs: 100))

proc idOf(folder, name: string): string =
  let index = loadIndex(folder)
  result = index.entries[index.findName(name)].id

proc write(p: Path; dir, folder: string) =
  ## Writes into `folder` by the path `p`.
  case p
  of pStore:
    discard storeSamples(folder, "stored", 2000, @[5'f32, 6], ReferenceOrigin(generated: false,
      fileName: "a.sgy", trace: 1, fromMs: 0, toMs: 2))
  of pGenerate:
    discard storeSamples(folder, "made", 2000, @[7'f32, 8, 9], ReferenceOrigin(generated: true,
      law: rlLinear, f1Hz: 8, f2Hz: 40, durationMs: 4, dtMs: 2, amplitude: 1))
  of pCopy:
    let src = source(dir)
    discard copyInto(src, folder, idOf(src, "trace"))
  of pCopyRule:
    let src = source(dir)
    discard copyInto(src, folder, idOf(src, "rule"))
  of pRule:
    discard storePilotRule(folder, PilotRule(name: "each", aux: true, trace: 3, startMs: 0,
      spanMs: 50))

proc failedWrite(p: Path; dir, folder: string; hook: FsHook): string =
  ## The message of `p`'s write into `folder` under `hook`; "" when it was not refused.
  result = ""
  writes = 0
  setFsHook(hook)
  try:
    write(p, dir, folder)
  except CatchableError as e:
    result = e.msg
  setFsHook(nil)

proc main*() =

  block a_full_disk_leaves_the_folder_as_it_was:
    let dir = tempDir()
    for p in Path:
      discard source(dir) # made before the hook is set
      let folder = referencesFolder(dir / $p.ord)
      damagedArchive(folder)
      let before = folderBytes(folder)
      let why = failedWrite(p, dir, folder, fullDisk)
      doAssert why.startsWith("cannot write " & indexPath(folder) & ": "), $p & ": " & why
      doAssert Full in why, $p & ": " & why
      doAssert fileExists(indexPath(folder)) and readFile(indexPath(folder)) == Damaged and
        fileExists(indexPath(folder) & ".damaged") and
        readFile(indexPath(folder) & ".damaged") == Older,
        $p & ": index.nif was not left as it was: " & $folderBytes(folder)
      for name in folderBytes(folder):
        doAssert not name.contains(".sgy="), $p & ": a new SEG-Y was left: " & name.split("=")[0]
        doAssert not name.contains(".tmp="), $p & ": a temporary file was left: " &
          name.split("=")[0]
      doAssert folderBytes(folder) == before, $p & ": the folder changed"
    removeTemp(dir)

  block a_failed_rename_moves_the_damaged_index_back:
    # The new index is written, the damaged one moved aside, and the rename of
    # the new index onto index.nif fails: the damaged one is moved back, and
    # the store's SEG-Y and the temporary file are removed. The older
    # index.nif.damaged was replaced by the move aside: it is not brought back.
    let dir = tempDir()
    for p in [pStore, pRule]:
      let folder = referencesFolder(dir / $p.ord)
      damagedArchive(folder)
      let why = failedWrite(p, dir, folder, failedRename)
      doAssert why == "cannot write " & indexPath(folder) & ": " & Full, $p & ": " & why
      doAssert fileExists(indexPath(folder)) and readFile(indexPath(folder)) == Damaged,
        $p & ": the damaged index was not moved back: " & $folderBytes(folder)
      doAssert folderBytes(folder) == @[ReferenceIndexName & "=" & Damaged],
        $p & ": a new SEG-Y or a temporary file was left: " & $folderBytes(folder)
    removeTemp(dir)

  block a_failed_move_back_names_what_is_left:
    let dir = tempDir()
    let folder = referencesFolder(dir / "back")
    damagedArchive(folder)
    let why = failedWrite(pRule, dir, folder, noIndexWrite)
    doAssert why.startsWith("cannot write " & indexPath(folder) & ": " & Full), why
    doAssert (indexPath(folder) & ".damaged was left") in why, "what is left was not named: " &
      why
    doAssert not fileExists(indexPath(folder))
    doAssert readFile(indexPath(folder) & ".damaged") == Damaged
    removeTemp(dir)

  block a_failed_set_aside_leaves_the_folder_as_it_was:
    let dir = tempDir()
    for p in [pStore, pRule]:
      let folder = referencesFolder(dir / $p.ord)
      damagedArchive(folder)
      let before = folderBytes(folder)
      let why = failedWrite(p, dir, folder, noSetAside)
      doAssert "could not be set aside as index.nif.damaged: read-only file" in why,
        $p & ": " & why
      for name in folderBytes(folder):
        doAssert not name.contains(".tmp="), $p & ": a temporary file was left: " &
          name.split("=")[0]
      doAssert folderBytes(folder) == before, $p & ": the folder changed: " &
        $folderBytes(folder)
    removeTemp(dir)

  block a_write_that_succeeds_replaces_the_older_aside:
    # The stays: the damaged index is moved aside over the older one, and the new
    # index holds what was written.
    let dir = tempDir()
    for p in Path:
      let folder = referencesFolder(dir / $p.ord)
      damagedArchive(folder)
      write(p, dir, folder)
      let index = loadIndex(folder)
      doAssert not index.damaged and index.entries.len == 1, $p & ": " & $index.problems
      doAssert readFile(indexPath(folder) & ".damaged") == Damaged,
        $p & ": the damaged index was not moved aside"
    removeTemp(dir)

  block a_failed_write_onto_a_healthy_index_leaves_no_segy:
    let dir = tempDir()
    let folder = referencesFolder(dir / "healthy")
    write(pStore, dir, folder)
    let before = folderBytes(folder)
    let why = failedWrite(pGenerate, dir, folder, fullDisk)
    doAssert why.startsWith("cannot write " & indexPath(folder) & ": "), why
    doAssert folderBytes(folder) == before, "a new SEG-Y was left: " & $folderBytes(folder)
    removeTemp(dir)

  echo "treferenceindex: ok"

when isMainModule:
  main()
