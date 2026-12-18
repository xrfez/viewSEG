## The reference archive (`core/references`): a folder of one-trace SEG-Y
## files and an index, for the program's own archive and for a project's.
##
## Store, list, rename, delete, a name already used, a damaged index, an index that
## cannot be read (every change refused, the folder left as it was; a window's store asks
## and may overwrite it, `irAsk` and `irOverwrite`), a
## missing SEG-Y file, an atomic write, a copy from one archive into
## another, and a sweep generated against processSEG called by hand.
##
## The words for a trace's length: N samples at dt are N·dt ("12 000 samples at 1 ms =
## 12 000 ms (12 s)", their times 0 to 11 999), the archive's Length column says the same,
## and a typed "to" past the last sample is brought back to it.
##
## Seen to fail: with the length taken as (N - 1)·dt, "lengthWords" said 11 999 ms and the
## column "11999 ms (12000)"; with `clampedTo` returning its argument, "a to past the end
## is clamped". With the stored window taken as samples past `toMs` as well
## (`cutSamples` keeping `i1` exclusive of the sample at `toMs` dropped),
## "the window keeps the sample at 4 ms"; with a damaged index read as
## empty and silent, "a damaged index is said". With a failed write of a fresh
## index left as `index.nif.damaged` and the new SEG-Y, "a failed index write was not
## undone"; with that undo's failure not named, "what is left was not named". With a
## failed set-aside whose SEG-Y removal also failed, and the message not naming that
## file, "the SEG-Y left behind was not named". With the refusal of a long name saying
## characters where the limit counts UTF-8 bytes, "name_limit_counts_bytes" failed.
## With `runeLen` in place of the byte length, 61 Cyrillic letters (122 bytes,
## 61 characters) were accepted and "name_limit_counts_bytes" failed. With
## `noteOrphans` still run on a newer index, "newer_index_does_not_report_orphans"
## said "1 reference file is not in the index". With `copyInto` calling `findId`
## before the version check, "copy_from_a_newer_index_says_why" said
## "there is no reference \"r1\" in the main archive".
## With the origin check removed from `storedSpan`, choosing a generated sweep with a
## Vibrator plot open raised FieldDefect on `origin.fileName`.

import std/[algorithm, assertions, math, os, strutils]
import parseSEG
import processSEG/vibroseis/[sweep, taper]
import viewSEG/core/[analysis, filesystem, references, state, vibfolderconf]
import utils/[chosenref, faultyfs, fixtures, sigfiles, waiting]

proc tempDir(): string =
  result = getTempDir() / "viewSEG-treferences-" & $getCurrentProcessId()
  createDir(result)

proc removeTemp(dir: string) =
  if dirExists(dir): removeDir(dir)

proc unreadableIndex(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  ## The index of an archive under an "unreadable" folder cannot be opened or read.
  if op in {foOpen, foRead} and "unreadable" in path and path.endsWith("index.nif"):
    raise newException(OSError, "permission denied")

proc unreadableNoAside(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  ## `unreadableIndex`, and the index cannot be moved aside either.
  unreadableIndex(op, path)
  if op == foWrite and "unreadable" in path and path.endsWith("index.nif.damaged"):
    raise newException(OSError, "read-only folder")

proc folderBytes(folder: string): seq[string] =
  ## Every file in `folder`, by name, with its bytes: read past the file-system hook.
  result = @[]
  for kind, p in walkDir(folder):
    if kind == pcFile: result.add p.extractFilename & "=" & readFile(p)
  result.sort()

proc fileNames(folder: string): seq[string] =
  result = @[]
  for kind, p in walkDir(folder):
    if kind == pcFile and not p.extractFilename.endsWith(".tmp"): result.add p.extractFilename
  result.sort()

var indexRenames = 0

proc failFirstIndexRename(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  ## The index cannot be read, and the first write of `index.nif` itself fails
  ## (the rename of a new index onto it). A later write of that path is allowed.
  if op in {foOpen, foRead} and path.endsWith("index.nif"):
    raise newException(OSError, "permission denied")
  if op == foWrite and path.endsWith("index.nif"):
    inc indexRenames
    if indexRenames == 1: raise newException(OSError, "no space left on device")

proc main*() =

  block cut_keeps_both_ends:
    let x = @[1'f32, 2, 3, 4, 5]
    let cut = cutSamples(x, 2000, 2, 6) # 2 ms samples: times 0, 2, 4, 6, 8
    doAssert cut == @[2'f32, 3, 4], "the window keeps the sample at 4 ms, got " & $cut
    doAssert cutSamples(x, 2000, 0, -1) == x

  block length_words:
    doAssert lengthWords(12_000, 1) == "12 000 samples at 1 ms = 12 000 ms (12 s)",
      lengthWords(12_000, 1)
    doAssert rangeWords(0, 11_999, 12_000, 1) ==
      "0 to 11 999 ms: 12 000 samples at 1 ms = 12 000 ms (12 s)", rangeWords(0, 11_999, 12_000, 1)
    doAssert lengthWords(500, 0.5) == "500 samples at 0.5 ms = 250 ms", lengthWords(500, 0.5)
    doAssert traceLengthMs(12_000, 1) == 12_000
    let e = ReferenceEntry(samples: 12_000, intervalUs: 1000, origin: ReferenceOrigin(
      generated: false, fileName: "a.sgy"))
    doAssert lengthText(e) == "12000 ms (12000)", lengthText(e)
    let r = cutRange(12_000, 1000, 0, 11_999)
    doAssert r.a == 0 and r.b == 11_999
    doAssert clampedTo(20_000, 11_999, 1) == (11_999.0, true), "a to past the end is clamped"
    doAssert clampedTo(5000, 11_999, 1) == (5000.0, false)
    doAssert clampedTo(11_999, 11_999, 1) == (11_999.0, false)
    doAssert clampedTo(-1, 11_999, 1) == (-1.0, false)
    # the range is the reference's own length, not its origin's To and not NaN.
    # Seen to fail: storedSpan returned (NaN, NaN), so the recorded pilot was never cut.
    let filed = ReferenceEntry(samples: 1000, intervalUs: 1000, name: "pilot",
      origin: ReferenceOrigin(generated: false, fileName: "a.sgy", trace: 2,
        fromMs: 0, toMs: 999))
    let span = storedSpan(filed)
    doAssert span.fromMs == 0 and span.toMs == 999, $span
    doAssert span.where == "a.sgy, trace 2", span.where
    let missing = ReferenceEntry(samples: 1000, intervalUs: 1000,
      origin: ReferenceOrigin(generated: false, fileName: "b.sgy", fromMs: 0, toMs: NaN))
    doAssert storedSpan(missing).fromMs == 0 and storedSpan(missing).toMs == 999
    let shifted = ReferenceEntry(samples: 1000, intervalUs: 1000,
      origin: ReferenceOrigin(generated: false, fileName: "c.sgy", fromMs: 500, toMs: 2000))
    doAssert storedSpan(shifted).fromMs == 500 and storedSpan(shifted).toMs == 1499
    let rule = ReferenceEntry(samples: 0, intervalUs: 1000, name: "each record",
      origin: ReferenceOrigin(generated: false, pilot: true, fileName: ""))
    doAssert storedSpan(rule).fromMs.isNaN and storedSpan(rule).toMs.isNaN

  block store_list_rename_delete:
    let dir = tempDir()
    let folder = referencesFolder(dir)
    var origin = ReferenceOrigin(generated: false, fileName: "shot.sgy", record: 12,
      trace: 3, fromMs: 0, toMs: 4)
    let samples = @[0.5'f32, -0.25, 0.125]
    let id = storeSamples(folder, "pilot A", 2000, samples, origin)
    let index = loadIndex(folder)
    doAssert index.entries.len == 1, $index.problems
    doAssert index.entries[0].id == id
    doAssert index.entries[0].name == "pilot A"
    doAssert index.entries[0].samples == 3
    doAssert index.entries[0].intervalUs == 2000
    doAssert not index.entries[0].missing
    doAssert index.entries[0].origin.fileName == "shot.sgy"
    doAssert index.entries[0].origin.trace == 3
    let back = readReferenceFile(folder / index.entries[0].file)
    doAssert back.samples == samples, "the SEG-Y is not the samples stored"
    doAssert abs(back.intervalUs - 2000) < 1e-3, $back.intervalUs
    var f = openSeismic(folder / index.entries[0].file, keys = true)
    let text = f.textHeader
    f.close()
    doAssert "pilot A" in text, "the name is not in the textual header: " & text
    doAssertRaises ValueError: discard storeSamples(folder, "pilot A", 2000, samples, origin)
    renameIn(folder, id, "pilot B")
    doAssert loadIndex(folder).entries[0].name == "pilot B"
    doAssertRaises ValueError: renameIn(folder, id, "")
    # a second name, then the first cannot take it
    let id2 = storeSamples(folder, "other", 2000, samples, origin)
    doAssertRaises ValueError: renameIn(folder, id, "other")
    let gone = deleteIn(folder, id)
    doAssert gone == "pilot B"
    let left = loadIndex(folder)
    doAssert left.entries.len == 1 and left.entries[0].id == id2
    doAssert not fileExists(folder / (id & ".sgy")), "the SEG-Y was not removed"
    removeTemp(dir)

  block damaged_index_and_missing_file:
    let dir = tempDir()
    let folder = referencesFolder(dir)
    createDir(folder)
    writeFile(indexPath(folder), "this is not nif")
    let bad = loadIndex(folder)
    doAssert bad.damaged, "a damaged index is said"
    doAssert bad.entries.len == 0
    doAssert bad.problems.len > 0, "a damaged index is said"
    doAssert readFile(indexPath(folder)) == "this is not nif", "a damaged index was overwritten"
    # a document with one usable entry and one without a name
    writeFile(indexPath(folder), """(.nif27)
(.vendor "viewSEG")
(references
  (version 1)
  (entry (id "r1") (name "kept") (intervalUs 2000.0) (samples 1) (date "2026-01-01T00:00:00Z") (file "r1.sgy")
    (source (generated false) (fileName "a.sgy") (trace 1) (fromMs 0.0) (toMs 2.0)))
  (entry (id "r2") (samples 1)))
""")
    let partial = loadIndex(folder)
    doAssert not partial.damaged
    doAssert partial.entries.len == 1 and partial.entries[0].name == "kept"
    doAssert partial.entries[0].missing, "a missing SEG-Y is marked"
    doAssert partial.problems.len > 0, "an entry with no name is said"
    removeTemp(dir)

  # An index written by a newer viewSEG is refused whole: none of its entries is
  # loaded, and its problem says why. Seen failing when readIndexDoc keeps the
  # entries of a newer version (the `newer` check runs after them).
  block newer_index_is_refused:
    let dir = tempDir()
    let folder = referencesFolder(dir)
    createDir(folder)
    writeFile(indexPath(folder), ("""(.nif27)
(.vendor "viewSEG")
(references
  (version REFVER)
  (entry (id "r1") (name "must not load") (intervalUs 2000.0) (samples 1)
    (date "2026-01-01T00:00:00Z") (file "r1.sgy")))
""").replace("REFVER", $(ReferenceVersion + 1)))
    let newer = loadIndex(folder)
    doAssert newer.entries.len == 0, "a newer index was loaded"
    doAssert newer.newer, "a newer index is marked"
    doAssert newer.problems.len > 0 and
      ("was written by a newer viewSEG (version " & $(ReferenceVersion + 1) &
        "): none of it is loaded, and it is not changed") in newer.problems[0],
      $newer.problems
    removeTemp(dir)

  # A SEG-Y beside a refused newer index is left, and is not reported as missing
  # from the index. Seen failing when readIndex still calls noteOrphans after
  # readIndexDoc on a newer index ("1 reference file is not in the index").
  block newer_index_does_not_report_orphans:
    let dir = tempDir()
    let folder = referencesFolder(dir)
    createDir(folder)
    writeFile(folder / "r1.sgy", "kept")
    writeFile(indexPath(folder), ("""(.nif27)
(.vendor "viewSEG")
(references
  (version REFVER)
  (entry (id "r1") (name "must not load") (intervalUs 2000.0) (samples 1)
    (date "2026-01-01T00:00:00Z") (file "r1.sgy")))
""").replace("REFVER", $(ReferenceVersion + 1)))
    let newer = loadIndex(folder)
    doAssert newer.newer and newer.entries.len == 0, "a newer index was loaded"
    doAssert newer.problems.len == 1, $newer.problems
    doAssert "not in the index" notin newer.problems[0], $newer.problems
    doAssert "written by a newer viewSEG" in newer.problems[0], $newer.problems
    doAssert readFile(folder / "r1.sgy") == "kept", "a file beside a refused index was changed"
    removeTemp(dir)

  block atomic_write:
    let dir = tempDir()
    let folder = referencesFolder(dir)
    var index = ReferenceIndex(version: 1)
    index.entries.add ReferenceEntry(id: "r1", name: "one", intervalUs: 2000, samples: 1,
      date: "2026-01-01T00:00:00Z", file: "r1.sgy",
      origin: ReferenceOrigin(generated: false, fileName: "a.sgy", trace: 1, fromMs: 0, toMs: 2))
    writeIndex(folder, index)
    doAssert fileExists(indexPath(folder))
    for kind, p in walkDir(folder):
      doAssert not p.endsWith(".tmp"), "a temporary file was left: " & p
    let back = loadIndex(folder)
    doAssert back.entries.len == 1 and back.entries[0].name == "one"
    # a second write replaces the file whole
    index.entries[0].name = "two"
    writeIndex(folder, index)
    doAssert loadIndex(folder).entries[0].name == "two"
    removeTemp(dir)

  block copy_between_archives:
    let dir = tempDir()
    let main = referencesFolder(dir / "main")
    let proj = referencesFolder(dir / "project")
    let origin = ReferenceOrigin(generated: false, fileName: "a.sgy", record: 1, trace: 1,
      fromMs: 0, toMs: 2)
    let id = storeSamples(main, "shared", 4000, @[1'f32, 2, 3], origin)
    let copied = copyInto(main, proj, id)
    doAssert copied.len > 0
    let there = loadIndex(proj)
    doAssert there.entries.len == 1 and there.entries[0].name == "shared"
    doAssert there.entries[0].id == copied
    doAssert readReferenceFile(proj / there.entries[0].file).samples == @[1'f32, 2, 3]
    doAssertRaises ValueError: discard copyInto(main, proj, id)
    removeTemp(dir)

  # Copy from a newer source says that index's version problem, not that the
  # id is missing. Seen failing when copyInto calls findId first ("there is no
  # reference \"r1\" in the main archive").
  block copy_from_a_newer_index_says_why:
    let dir = tempDir()
    let main = referencesFolder(dir / "main")
    let proj = referencesFolder(dir / "project")
    createDir(main)
    createDir(proj)
    writeFile(indexPath(main), ("""(.nif27)
(.vendor "viewSEG")
(references
  (version REFVER)
  (entry (id "r1") (name "must not load") (intervalUs 2000.0) (samples 1)
    (date "2026-01-01T00:00:00Z") (file "r1.sgy")))
""").replace("REFVER", $(ReferenceVersion + 1)))
    var why = ""
    try:
      discard copyInto(main, proj, "r1")
    except ValueError as e:
      why = e.msg
    doAssert "written by a newer viewSEG" in why, "copy from a newer index: " & why
    doAssert "there is no reference" notin why, why
    doAssert not fileExists(indexPath(proj)), "a refused copy wrote the destination"
    doAssert readFile(indexPath(main)).contains("must not load"), "the source index was changed"
    removeTemp(dir)

  block generate_matches_processSEG:
    let g = GeneratedReference(name: "", law: rlLinear, f1Hz: 8, f2Hz: 80, durationMs: 8000,
      dtMs: 2, taperStartMs: 200, taperEndMs: 300, amplitude: 1)
    doAssert defaultGenerateName(g) == "Linear 8-80 Hz 8 s"
    let made = generateSamples(g)
    let spec = linearSweep(8, 80, 8000, 2, initSweepTaper(200, 300), amplitude = 1)
    let hand = spec.sweepSamples(float32)
    doAssert made == hand, "generate is not processSEG's sweep"
    let dir = tempDir()
    let folder = referencesFolder(dir)
    let id = storeSamples(folder, defaultGenerateName(g), g.dtMs * 1000, made,
      ReferenceOrigin(generated: true, law: g.law, f1Hz: g.f1Hz, f2Hz: g.f2Hz,
        durationMs: g.durationMs, dtMs: g.dtMs, taperStartMs: 200, taperEndMs: 300, amplitude: 1))
    let e = loadIndex(folder).entries[0]
    doAssert e.id == id and e.origin.generated and e.origin.f1Hz == 8 and e.origin.f2Hz == 80
    doAssert frequencyText(e) == "8-80 Hz"
    removeTemp(dir)

  block a_bad_file_is_left:
    # Seen to fail: with `deleteIn` joining `file` onto the folder, the file
    # outside the archive was removed.
    let dir = tempDir()
    let folder = referencesFolder(dir)
    let outside = dir / "outside.sgy"
    writeFile(outside, "keep")
    createDir(folder)
    writeFile(indexPath(folder), """(.nif27)
(references
  (version 1)
  (entry (id "rbad") (name "bad") (intervalUs 2000.0) (samples 1)
    (date "2026-01-01T00:00:00Z") (file "../outside.sgy")
    (source (generated false) (fileName "a.sgy") (trace 1) (fromMs 0.0) (toMs 2.0))))
""")
    let index = loadIndex(folder)
    doAssert index.entries.len == 1 and index.entries[0].blocked
    doAssert index.problems.len > 0, "a bad file name is said"
    doAssertRaises ValueError: discard deleteIn(folder, "rbad")
    doAssertRaises ValueError: renameIn(folder, "rbad", "other")
    doAssert readFile(outside) == "keep", "a bad entry was deleted through"
    doAssert fileExists(indexPath(folder))
    removeTemp(dir)

  block file_names_that_windows_reads_as_more_than_a_name:
    # Seen to fail: with `singleFileName` as it was (separators and ".." only),
    # "C:evil.sgy", "nul.sgy" and "r1.sgy " were taken for names in the archive.
    for good in ["r1700000000-1.sgy", "a.b.sgy", "x"]:
      doAssert singleFileName(good), good
    for bad in ["", ".", "..", "../x.sgy", "a/b.sgy", "a\\b.sgy", "C:evil.sgy", "a:stream",
        "nul.sgy", "CON", "com1.sgy", "Lpt9", "r1.sgy.", "r1.sgy ", "x\0y"]:
      doAssert not singleFileName(bad), bad.escape

  block orphans_are_said_and_left:
    # Seen to fail: with no word about a SEG-Y the index does not name,
    # the message was empty and the file was removed.
    let dir = tempDir()
    let folder = referencesFolder(dir)
    createDir(folder)
    writeFile(folder / "left.sgy", "orphan")
    writeFile(indexPath(folder), """(.nif27)
(references (version 1))
""")
    let index = loadIndex(folder)
    doAssert index.problems.len == 1 and "1 reference file is not in the index" in index.problems[0],
      $index.problems
    doAssert readFile(folder / "left.sgy") == "orphan", "an unlisted file was deleted"
    removeTemp(dir)

  block sweep_too_long_is_refused:
    # Seen to fail: with no check before generateSamples, a sweep past 2³¹
    # samples was started.
    let g = GeneratedReference(law: rlLinear, f1Hz: 8, f2Hz: 80, durationMs: 1e12, dtMs: 0.001,
      amplitude: 1)
    let why = sweepTooLong(g)
    doAssert "over 2" in why and "samples" in why, why
    doAssert sweepTooLong(GeneratedReference(law: rlLinear, f1Hz: 8, f2Hz: 80,
      durationMs: 1000, dtMs: 2, amplitude: 1)).len == 0
    let shown = previewGenerate(GeneratedReference(law: rlLinear, f1Hz: 8, f2Hz: 80,
      durationMs: 100_000, dtMs: 2, amplitude: 1))
    doAssert shown.durationMs == 100_000, "a preview is the whole sweep, not its start"

  block the_lock_is_the_per_user_one:
    # Seen to fail: with no lock around the index write, files.lock was not made.
    let dir = tempDir()
    let folder = referencesFolder(dir)
    doAssert archiveLockPath(folder).endsWith("files.lock"), archiveLockPath(folder)
    let origin = ReferenceOrigin(generated: false, fileName: "a.sgy", trace: 1, fromMs: 0,
      toMs: 2)
    discard storeSamples(folder, "one", 2000, @[1'f32, 2], origin)
    doAssert fileExists(archiveLockPath(folder)), "the per-user lock was not taken"
    # a second writer re-reads: an entry written before the call is kept
    discard storeSamples(folder, "two", 2000, @[1'f32, 2], origin)
    var names: seq[string] = @[]
    for e in loadIndex(folder).entries: names.add e.name
    doAssert names == @["one", "two"], $names
    removeTemp(dir)

  block an_unreadable_index_changes_nothing:
    # An index that is there but cannot be read refuses every change and changes nothing;
    # reading the archive says the problem as before. Seen to fail: with `readForChange`
    # reading through `loadIndex` (as it did), "the store changed the folder" (its SEG-Y was
    # written; with the save's guard gone too the index held only "second" and
    # index.nif.damaged appeared); with `writeIndex` taking such a file as damaged (as it
    # did), "the save was not refused".
    let dir = tempDir()
    let folder = referencesFolder(dir / "unreadable")
    let other = referencesFolder(dir / "other")
    let origin = ReferenceOrigin(generated: false, fileName: "a.sgy", trace: 1, fromMs: 0,
      toMs: 2)
    let pilot = PilotRule(name: "each record", trace: 1, startMs: 0, spanMs: 200)
    let id = storeSamples(folder, "keep one", 2000, @[1'f32, 2], origin)
    let away = storeSamples(other, "from away", 2000, @[3'f32, 4], origin)
    let rule = storePilotRule(other, pilot)
    let before = folderBytes(folder)
    doAssert before.len == 2, $before
    setFsHook(unreadableIndex)
    template refused(what: string; body: untyped) =
      var why = ""
      try:
        body
      except IOError as e:
        why = e.msg
      doAssert why.startsWith(indexPath(folder) & " cannot be read: permission denied"),
        "the " & what & " was not refused: " & why
      doAssert folderBytes(folder) == before, "the " & what & " changed the folder"
    refused("store"): discard storeSamples(folder, "second", 2000, @[5'f32, 6], origin)
    refused("pilot rule"): discard storePilotRule(folder, PilotRule(name: "rule two",
      trace: 2, startMs: 0, spanMs: 200))
    refused("rename"): renameIn(folder, id, "renamed")
    refused("delete"): discard deleteIn(folder, id)
    refused("copy"): discard copyInto(other, folder, away)
    refused("rule copy"): discard copyInto(other, folder, rule)
    refused("save"): writeIndex(folder, ReferenceIndex(version: ReferenceVersion))
    let seen = loadIndex(folder)
    doAssert seen.entries.len == 0 and seen.problems.len == 1 and not seen.damaged
    doAssert seen.problems[0].startsWith(indexPath(folder) & " cannot be read: "),
      $seen.problems
    setFsHook(nil)
    doAssert loadIndex(folder).entries.len == 1, "the archive was not kept"
    # a damaged index (read, but not an index) keeps its handling: changes of an entry are
    # refused, a store moves it aside and writes a new index
    writeFile(indexPath(folder), "this is not nif")
    doAssertRaises ValueError: renameIn(folder, id, "renamed")
    doAssertRaises ValueError: discard deleteIn(folder, id)
    let second = storeSamples(folder, "second", 2000, @[5'f32, 6], origin)
    doAssert readFile(indexPath(folder) & ".damaged") == "this is not nif"
    let now = loadIndex(folder)
    doAssert now.entries.len == 1 and now.entries[0].id == second, $now.problems
    removeTemp(dir)

  block a_broken_index_is_overwritten_only_when_asked:
    # A window's store (`irAsk`) refuses an index that cannot be read, or a damaged one,
    # with `BrokenIndexError` and changes nothing; "Overwrite index" (`irOverwrite`) moves
    # it aside and writes a new index holding the new reference alone, the old references'
    # files left; when the move fails the folder is left as it was; an agent's store
    # (`irNone`) is refused as before. Seen to fail: with `readForStore` ignoring `irAsk`
    # for a damaged index, "the window's store of a damaged index was not refused"; with
    # `setAside` leaving the written file, "a failed set-aside changed the folder"; with
    # `newId` not passing over files already there, the same (the old reference's file was
    # written over, then removed with the failed move: both stores fall in one second).
    let dir = tempDir()
    let origin = ReferenceOrigin(generated: false, fileName: "a.sgy", trace: 1, fromMs: 0,
      toMs: 2)
    for damaged in [false, true]:
      let folder = referencesFolder(dir / (if damaged: "damaged" else: "unreadable"))
      let id = storeSamples(folder, "keep one", 2000, @[1'f32, 2], origin)
      let oldFile = folder / loadIndex(folder).entries[0].file
      let oldBytes = readFile(oldFile)
      if damaged: writeFile(indexPath(folder), "this is not nif")
      let oldIndex = readFile(indexPath(folder))
      let before = folderBytes(folder)
      if not damaged: setFsHook(unreadableIndex)
      var why = ""
      try:
        discard storeSamples(folder, "second", 2000, @[5'f32, 6], origin, irAsk)
      except BrokenIndexError as e:
        why = e.msg
      let kind = if damaged: "a damaged" else: "an unreadable"
      doAssert why.len > 0, "the window's store of " & kind & " index was not refused"
      if not damaged: doAssert why.startsWith(indexPath(folder) &
          " cannot be read: permission denied"),
        why
      doAssert folderBytes(folder) == before, "the window's store changed the folder"
      if not damaged:
        # an agent's store: refused as before, not asked about
        var agent = ""
        try:
          discard storeSamples(folder, "second", 2000, @[5'f32, 6], origin)
        except BrokenIndexError:
          agent = "asked"
        except IOError as e:
          agent = e.msg
        doAssert agent.startsWith(indexPath(folder) & " cannot be read: "), agent
        doAssert folderBytes(folder) == before, "the agent's store changed the folder"
        setFsHook(unreadableNoAside)
        var failed = ""
        try:
          discard storeSamples(folder, "second", 2000, @[5'f32, 6], origin, irOverwrite)
        except IOError as e:
          failed = e.msg
        doAssert failed.startsWith(indexPath(folder) & " could not be set aside as " &
          "index.nif.damaged: read-only folder"), failed
        doAssert folderBytes(folder) == before, "a failed set-aside changed the folder"
        setFsHook(unreadableIndex)
      let second = storeSamples(folder, "second", 2000, @[5'f32, 6], origin, irOverwrite)
      setFsHook(nil)
      let now = loadIndex(folder)
      doAssert now.entries.len == 1 and now.entries[0].id == second and
        now.entries[0].name == "second", $now.entries.len & " " & $now.problems
      doAssert now.problems == @["1 reference file is not in the index"], $now.problems
      doAssert readFile(indexPath(folder) & ".damaged") == oldIndex, "the old index was not kept"
      doAssert second != id and readFile(oldFile) == oldBytes,
        "the old reference's file was overwritten"
    removeTemp(dir)

  block a_failed_index_rename_puts_the_old_one_back:
    # Overwrite moved the index aside; the rename of the new index.nif fails (a full
    # disk). The new SEG-Y is removed and index.nif.damaged is put back: the folder
    # is as it was. Seen to fail: with storeSamples not undoing that write, "a failed
    # index write was not undone" (index.nif.damaged, the new SEG-Y, no index.nif).
    let dir = tempDir()
    let folder = referencesFolder(dir / "unreadable")
    let origin = ReferenceOrigin(generated: false, fileName: "a.sgy", trace: 1, fromMs: 0,
      toMs: 2)
    discard storeSamples(folder, "keep one", 2000, @[1'f32, 2], origin)
    let before = folderBytes(folder)
    let beforeNames = fileNames(folder)
    indexRenames = 0
    setFsHook(failFirstIndexRename)
    var why = ""
    try:
      discard storeSamples(folder, "second", 2000, @[5'f32, 6], origin, irOverwrite)
    except CatchableError as e:
      why = e.msg
    setFsHook(nil)
    doAssert why.len > 0, "the fresh index write was not refused"
    doAssert fileNames(folder) == beforeNames, "a failed index write was not undone: " &
      $fileNames(folder)
    doAssert folderBytes(folder) == before, "a failed index write changed a file"
    doAssert "no space left on device" in why, why
    removeTemp(dir)

  block a_failed_index_write_puts_the_old_one_back:
    # The new index's temporary file cannot be written (`writeBuffer`). Seen to fail:
    # the same undo missing, "a failed index write was not undone". The fault also
    # blocks removal of that temporary file, so a `.tmp` may remain; the index and
    # the SEG-Y files are what the store promised to put back.
    let dir = tempDir()
    let folder = referencesFolder(dir / "damaged")
    let origin = ReferenceOrigin(generated: false, fileName: "a.sgy", trace: 1, fromMs: 0,
      toMs: 2)
    discard storeSamples(folder, "keep one", 2000, @[1'f32, 2], origin)
    let oldFile = folder / loadIndex(folder).entries[0].file
    writeFile(indexPath(folder), "this is not nif")
    let oldIndex = readFile(indexPath(folder))
    install()
    fault(indexPath(folder) & "." & $getCurrentProcessId(), fkFail, {foWrite})
    var why = ""
    try:
      discard storeSamples(folder, "second", 2000, @[5'f32, 6], origin, irOverwrite)
    except CatchableError as e:
      why = e.msg
    releaseAll()
    setFsHook(nil)
    doAssert why.startsWith("cannot write " & indexPath(folder)), why
    doAssert fileExists(indexPath(folder)),
      "a failed index write was not undone: index.nif is missing"
    doAssert not fileExists(indexPath(folder) & ".damaged"), "index.nif.damaged was left"
    doAssert readFile(indexPath(folder)) == oldIndex, "the old index was not put back"
    var extras: seq[string] = @[]
    for kind, p in walkDir(folder):
      if kind == pcFile and p.extractFilename.endsWith(".sgy") and p != oldFile:
        extras.add p.extractFilename
    doAssert extras.len == 0, "the new SEG-Y was left: " & $extras
    removeTemp(dir)

  block a_failed_restore_names_what_is_left:
    # The new index cannot be written, and putting the folder back also fails.
    # The message names the SEG-Y and index.nif.damaged left, and where.
    # Seen to fail: with the write's error not naming them, "what is left was not named".
    let dir = tempDir()
    let folder = referencesFolder(dir / "damaged")
    let origin = ReferenceOrigin(generated: false, fileName: "a.sgy", trace: 1, fromMs: 0,
      toMs: 2)
    discard storeSamples(folder, "keep one", 2000, @[1'f32, 2], origin)
    let oldFile = folder / loadIndex(folder).entries[0].file
    writeFile(indexPath(folder), "this is not nif")
    let oldIndex = readFile(indexPath(folder))
    install()
    fault(indexPath(folder), fkFail, {foWrite})
    fault(indexPath(folder) & ".damaged", fkNone, {foWrite})
    fault(folder / "r", fkFail, {foWrite})
    var why = ""
    try:
      discard storeSamples(folder, "second", 2000, @[5'f32, 6], origin, irOverwrite)
    except CatchableError as e:
      why = e.msg
    releaseAll()
    setFsHook(nil)
    var leftSgy = ""
    for kind, p in walkDir(folder):
      if kind == pcFile and p.extractFilename.endsWith(".sgy") and p != oldFile:
        leftSgy = p
    doAssert leftSgy.len > 0, "the new SEG-Y was not left to name: " & why
    doAssert leftSgy in why, "what is left was not named: " & why
    doAssert (indexPath(folder) & ".damaged") in why, "what is left was not named: " & why
    doAssert not fileExists(indexPath(folder))
    doAssert readFile(indexPath(folder) & ".damaged") == oldIndex
    removeTemp(dir)

  block a_failed_set_aside_names_a_segy_left_behind:
    # The index cannot be moved aside, and the SEG-Y just written cannot be
    # removed either. The message names that SEG-Y and where it was left.
    # Seen to fail: with setAside discarding tryRemoveFile's false, "the SEG-Y
    # left behind was not named" (the message only said the index could not be moved).
    let dir = tempDir()
    let origin = ReferenceOrigin(generated: false, fileName: "a.sgy", trace: 1, fromMs: 0,
      toMs: 2)
    let generated = ReferenceOrigin(generated: true, law: rlLinear, f1Hz: 8, f2Hz: 40,
      durationMs: 20, dtMs: 2, amplitude: 1)
    for damaged in [true, false]:
      let folder = referencesFolder(dir / (if damaged: "damaged" else: "unreadable"))
      let kind = if damaged: "a damaged" else: "an unreadable"
      discard storeSamples(folder, "keep one", 2000, @[1'f32, 2], origin)
      let oldFile = folder / loadIndex(folder).entries[0].file
      if damaged: writeFile(indexPath(folder), "this is not nif")
      let oldIndex = readFile(indexPath(folder))
      if damaged:
        install()
        fault(indexPath(folder) & ".damaged", fkFail, {foWrite})
        fault(folder / "r", fkFail, {foWrite})
      else:
        setFsHook(proc (op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
          if op in {foOpen, foRead} and path.endsWith("index.nif"):
            raise newException(OSError, "permission denied")
          if op == foWrite and (path.endsWith("index.nif.damaged") or path.endsWith(".sgy")):
            raise newException(OSError, "read-only file"))
      var why = ""
      let samples = if damaged: @[5'f32, 6] else: @[7'f32, 8, 9]
      let stored = if damaged: origin else: generated
      try:
        discard storeSamples(folder, "second", 2000, samples, stored, irOverwrite)
      except CatchableError as e:
        why = e.msg
      releaseAll()
      setFsHook(nil)
      var leftSgy = ""
      for kind, p in walkDir(folder):
        if kind == pcFile and p.extractFilename.endsWith(".sgy") and p != oldFile:
          leftSgy = p
      doAssert leftSgy.len > 0, kind & " index: the new SEG-Y was not left: " & why
      doAssert leftSgy in why, kind & " index: the SEG-Y left behind was not named: " & why
      doAssert "could not be set aside as index.nif.damaged" in why, why
      doAssert readFile(indexPath(folder)) == oldIndex, kind & " index was changed"
      doAssert not fileExists(indexPath(folder) & ".damaged"), kind & " index was moved aside"
    removeTemp(dir)

  block name_limit_counts_bytes:
    # the limit is in UTF-8 bytes: 60 Cyrillic letters are 120 bytes and fit, 61 are
    # 122 bytes and do not (61 characters would fit a character count), 121 ASCII
    # letters do not, and the refusal says bytes
    let index = ReferenceIndex()
    doAssert nameProblem(index, "я".repeat(60)) == "", "60 Cyrillic letters are 120 bytes"
    let over = nameProblem(index, "я".repeat(61))
    doAssert "at most 120 bytes" in over, "61 Cyrillic letters are 122 bytes: " & over
    let why = nameProblem(index, "a".repeat(121))
    doAssert "at most 120 bytes" in why, why

  # App state marks this thread as UI, so run this after the archive writes.
  block vibrator_reference_choices:
    withFixtures fx:
      let path = vibFile(fx.dir, "sweep.vib")
      var st = initAppState(indexCache = fx.dir / "cache")
      defer: discard st.shutdown()
      st.readyArchive(fx.dir / "config")
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      let trace = st.sessions[0].base
      st.apply Command(kind: ckOpenPlot, plotView: avVibrator, plotTraces: @[trace])
      doAssert st.settle(st.plots.len == 1 and not st.plots[0].waiting and
        st.plots[0].result.gen > 0)
      let stored = st.chooseStored(fx.dir / "config", trace, "Stored sweep")
      doAssert st.settle(not st.plots[0].waiting)
      doAssert st.plots[0].reference == "Stored sweep (archive)"
      let file = referenceChoice(true, st.references, st.referencesHome, stored)
      doAssert file.state == rfStored and file.reference.where == "sweep.vib, trace 1"

      st.apply Command(kind: ckPilotReference, refFromRecord: PilotRule(
        name: "Each record", trace: 1, startMs: 0, spanMs: 100))
      doAssert st.settle(st.references.entries.len == 2)
      let pilot = st.references.entries[st.references.findName("Each record")].id
      let before = st.plots[0].result.gen
      st.apply Command(kind: ckSelectReference, refId: pilot)
      doAssert st.settle(not st.plots[0].waiting and st.plots[0].result.gen > before)
      doAssert "Each record is a trace of each record" in st.plots[0].result.note
      let recorded = referenceChoice(true, st.references, st.referencesHome, pilot)
      doAssert recorded.state == rfRecorded and recorded.reference.recorded
      doAssert recorded.reference.name == "Each record"

      st.apply Command(kind: ckGenerateReference, refGenerate: GeneratedReference(
        name: "Generated sweep", law: rlLinear, f1Hz: 8, f2Hz: 40, durationMs: 200,
        dtMs: 0.5, amplitude: 1))
      doAssert st.settle(st.references.entries.len == 3)
      let e = st.references.entries[st.references.findName("Generated sweep")]
      let beforeGenerated = st.plots[0].result.gen
      st.apply Command(kind: ckSelectReference, refId: e.id)
      doAssert st.settle(not st.plots[0].waiting and st.plots[0].result.gen > beforeGenerated)
      doAssert st.plots[0].reference == "Generated sweep (archive)"
      let generated = referenceChoice(true, st.references, st.referencesHome, e.id)
      doAssert generated.state == rfStored and generated.reference.where == e.name
      doAssert generated.reference.startMs == 0 and generated.reference.toMs == 199.5

  echo "treferences: ok"

when isMainModule:
  main()
