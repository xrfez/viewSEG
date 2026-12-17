## What is remembered about files (`core/filememory`), as text: a file's list read back as
## written (identity, where and when the file was seen, the lists, all reversed), trace numbers
## from 1 in runs, a damaged or later list said and never raising anything else (a part edited
## by hand that cannot be read said, the rest brought back), a later version's parts written
## back as they were, a place told gone or not reached (a folder that is not there is not
## gone), and a file's list as CSV read back (naming its file on every row), with one made by
## hand and one as a spreadsheet saves it; a list naming far more traces than the file has cut
## at its last before anything is expanded, and a list's total bounded.
##
## Seen to fail: with `runsText` writing trace indices from 0, "the runs are 2 6-9 119"; with
## `later` not written, "a later version's part is dropped"; with a missing folder taken as a
## file gone, "a file on a drive not connected counts as gone"; with the byte order mark left
## on the header, "a byte order mark: no line at its start names a trace column"; the old
## reader (cells split at every `,`, `;` and tab, no quotes) took the spreadsheet's table as
## having no trace column; with the runs expanded first and cut at the file's last trace
## after, "the runs were expanded before the cut: 39 MB more" (merged; as `readRuns` was, each
## run on its own, 320 MB).
## With the integer parsing exception uncaught, an oversized trace aborted the CSV.
## Without the old shift layout fallback, its row was rejected. With the original
## filename warning, a different name was reported as proof of different data.
## With shifts written to 17 digits, 5 ms was "5.0000000000000000" and 0.1 ms was
## "0.10000000000000001".

import std/[os, strutils, times]
import viewSEG/core/[edits, filememory, identity, nif, processing]

func lists(killed, reversed: openArray[int]; all = false): EditLists =
  result.lists[teKilled] = @killed
  result.lists[teReversed] = @reversed
  result.allReversed = all

proc main*() =

  block runs:
    doAssert runsText([2, 6, 7, 8, 119]) == "3 7-9 120", "the runs are " & runsText([2, 6, 7, 8, 119])
    doAssert runsText([]) == "" and runsText([0]) == "1"
    var t: seq[int]
    var problems: seq[string]
    readRuns("3 7-9 120 9 x 5-2 0", t, problems, "killed")
    doAssert t == @[2, 6, 7, 8, 119], $t
    doAssert problems.len == 3 and "\"x\"" in problems[0], $problems

  let dir = getTempDir() / "viewSEG-tfilememory-" & $getCurrentProcessId()
  createDir(dir)
  try:
    let id = FileIdentity(size: 123_456, quick: 0x1234_5678_9abc_def0'u64, full: 42,
      fullKnown: true)
    let rec = FileRecord(identity: id, name: "shot 12.sgd", path: dir / "shot 12.sgd",
      opened: initTime(1_763_200_961, 0), modified: initTime(1_763_100_000, 120_000_000),
      edits: lists([2, 6, 7, 8, 119], [11], all = true), doc: "c1")
    block document:
      let text = memoryDocument(rec)
      doAssert "(killed \"3 7-9 120\")" in text and "(reversed \"12\")" in text, text
      var problems: seq[string]
      let back = readMemory(parseNif(text, "x"), rec.doc, problems)
      doAssert problems.len == 0, $problems
      doAssert back.identity == id and back.name == rec.name and back.path == rec.path
      doAssert back.opened == rec.opened and back.modified == rec.modified
      doAssert back.edits == rec.edits and back.doc == rec.doc
      var noFull = rec
      noFull.identity.fullKnown = false
      doAssert "full" notin memoryDocument(noFull)
      doAssert not readMemory(parseNif(memoryDocument(noFull), "x"), "x",
          problems).identity.fullKnown
    block damaged:
      var problems: seq[string]
      doAssertRaises NifError: discard readMemory(parseNif("(settings)", "x"), "x", problems)
      doAssertRaises NifError:
        discard readMemory(parseNif("(fileMemory (version 9))", "x"), "x", problems)
      let r = readMemory(parseNif("(fileMemory (identity (size -1) (quick \"zz\")) " &
        "(killed \"1 two 3\" 7) (allReversed maybe) (later (things 1)))", "x"), "x", problems)
      doAssert r.edits.lists[teKilled] == @[0, 2, 6] and not r.edits.allReversed
      doAssert problems.len == 4, $problems
    block later:
      # what a later version adds to a document is written back as it was
      var problems: seq[string]
      let text = memoryDocument(rec).replace("(allReversed true)",
        "(allReversed true)\n (processing (band lowCut) (corners 4.5 8 \"x\" (f bad)))")
      let r = readMemory(parseNif(text, "x"), "x", problems)
      doAssert problems.len == 0 and not r.damaged, $problems
      let again = memoryDocument(r)
      doAssert "(processing (band lowCut) (corners 4.5 8 \"x\" (f bad)))" in again,
        "a later version's part is dropped: " & again
      doAssert memoryDocument(readMemory(parseNif(again, "x"), "x", problems)) == again
    block hand:
      # a list edited by hand with a part that is not a trace number: the rest is brought
      # back, the part said, the list marked damaged
      var problems: seq[string]
      let text = memoryDocument(rec).replace("(killed \"3 7-9 120\")",
        "(killed \"3 7-9 x 120\")")
      let r = readMemory(parseNif(text, "x"), rec.doc, problems)
      doAssert r.edits.lists[teKilled] == @[2, 6, 7, 8, 119]
      doAssert r.damaged and problems.len == 1 and "\"x\"" in problems[0],
        "a part not read was not said: " & $problems
    block place:
      # a file gone, one of another size, and one whose folder is not there
      # (a drive not connected: not gone, "Remove the gone" must not take it)
      let file = dir / "shot 12.sgd"
      doAssert placeOf(file, 123_456) == (true, false), "no file in a folder that is there"
      writeFile(file, newString(123_456))
      doAssert placeOf(file, 123_456) == (false, false)
      doAssert placeOf(file, 5) == (true, false), "a file of another size is not this one"
      doAssert placeOf(dir / "share not connected" / "shot 12.sgd", 123_456) == (false, true),
        "a file on a drive not connected counts as gone"
      doAssert placeOf("", 1) == (true, false)
    block csv:
      let l = lists([2, 6], [6], all = true)
      doAssert csvRows(l) == @[2, 6, 6]
      let text = editsCsv(l, [1001.0, 1001, 1001], [3.0, 7, 7], "shot, 12.sgd")
      doAssert text == CsvHeader & "\nall,,,reversed,\"shot, 12.sgd\"\n" &
        "3,1001,3,killed,\"shot, 12.sgd\"\n7,1001,7,killed,\"shot, 12.sgd\"\n" &
        "7,1001,7,reversed,\"shot, 12.sgd\"\n", "the export does not name its file: " & text
      var problems: seq[string]
      doAssert readEditsCsv(text, "a.csv", problems) == l and problems.len == 0, $problems
      # as a spreadsheet saves it: a byte order mark, CRLF, every cell quoted,
      # a title row above the header, a column of notes with commas in them
      let sheet = "\xEF\xBB\xBF\"Bad traces, line 7\",,\r\n\"Trace\",\"Note\",\"Edit\"\r\n" &
        "\"3\",\"noisy, \"\"very\"\"\",\"killed\"\r\n7.0,,Reversed\r\n"
      let fromSheet = readEditsCsv(sheet, "sheet.csv", problems)
      doAssert problems.len == 0 and fromSheet.lists[teKilled] == @[2] and
        fromSheet.lists[teReversed] == @[6], "a spreadsheet's table: " & $problems & " " & $fromSheet
      doAssert csvCells("a;\"b;c\";d", ';') == @["a", "b;c", "d"]
      let bom = readEditsCsv("\xEF\xBB\xBFtrace,edit\r\n4,kill\r\n", "bom.csv", problems)
      doAssert problems.len == 0 and bom.lists[teKilled] == @[3], "a byte order mark: " & $problems
      let hand = "Trace;Edit\n5;kill\n6;R\n\n# a note\n9;mute\nx;kill\n"
      let h = readEditsCsv(hand, "hand.csv", problems)
      doAssert h.lists[teKilled] == @[4] and h.lists[teReversed] == @[5]
      doAssert problems.len == 2, $problems
      problems.setLen 0
      doAssert readEditsCsv("5\n6\n", "bare.csv", problems).isEmpty and problems.len == 1
      var fid: FileIdentity
      var has: bool
      var outside = 0
      doAssertRaises ValueError:
        discard readEdits("5\n6\n", "bare.csv", [], "", high(int), problems, fid, has, outside)
      problems.setLen 0
      let fromNif = readEdits("", "x.nif", parseNif(memoryDocument(rec), "x.nif"), "", high(int),
        problems, fid, has, outside)
      doAssert fromNif == rec.edits and has and fid == id and outside == 0
    block csvOversizedTrace:
      var problems: seq[string]
      let huge = "9223372036854775808"
      let table = "trace,edit,ms\n1,kill,\n" & huge & ",kill,\n" &
        huge & ",auxMarked,1\n2,reverse,\n"
      let got = readEditsCsv(table, "large.csv", problems)
      doAssert got == lists([0], [1]), "an oversized trace kept the usable rows from importing"
      doAssert problems == @[
        "large.csv line 3: \"" & huge & "\" is not a trace number",
        "large.csv line 4: \"" & huge & "\" is not an auxiliary trace position"], $problems
    block csvLegacyShift:
      var problems: seq[string]
      let header = CsvHeader & ",place,band,dc,f1,f2,f3,f4,notches,ms\n"
      let prefix = "2,,,shifted,shot.sgy"
      let old = readEditsCsv(header & prefix & repeat(',', 8) & "1.0625\n", "old.csv", problems)
      doAssert old.shifts == @[ShiftEntry(trace: 1, ms: 1.0625)] and problems.len == 0,
        "the legacy short shift row did not import: " & $problems
      let current = readEditsCsv(header & prefix & repeat(',', 9) & "1.125\n", "current.csv",
        problems)
      doAssert current.shifts == @[ShiftEntry(trace: 1, ms: 1.125)] and problems.len == 0,
        "a current shift row lost its ms value"
      for (columns, row) in [(header, prefix & repeat(',', 7) & "1.0625\n"),
          (header.replace("notches,ms", "notes,ms"), prefix & repeat(',', 8) & "1.0625\n"),
          (header.replace("ms\n", "ms,note\n"), prefix & repeat(',', 8) & "1.0625\n")]:
        problems.setLen(0)
        doAssert readEditsCsv(columns & row, "short.csv", problems).isEmpty and
          problems.len == 1 and "is not a shift in milliseconds" in problems[0],
          "an unrelated short row was treated as a legacy shift"
    block csvAuxPositions:
      var problems: seq[string]
      var outside = 0
      let table = "trace,edit,ms\n5,auxUnmarked,\n3,auxMarked,0\n3,auxMarked,5\n" &
        "1001,auxUnmarked,\n0,auxUnmarked,\nx,auxUnmarked,\n" &
        "4,auxMarked,nan\n4,auxMarked,\n4,auxMarked,3x\n"
      let got = readEditsCsv(table, "aux.csv", problems, 1, outside)
      doAssert got.auxMarks == @[AuxMarkEntry(position: 3, marked: true), AuxMarkEntry(
          position: 5)],
        "invalid or duplicate auxiliary rows changed the marks"
      doAssert outside == 0 and problems.len == 6, $problems
      let csv = editsCsv(got, [], [], "shot.sgy")
      doAssert csv.startsWith(CsvHeader & ",ms\n3,,,auxMarked,shot.sgy,") and
        csv.endsWith("\n5,,,auxUnmarked,shot.sgy,\n"), "the aux-only CSV has the wrong cells: " & csv
      problems.setLen(0)
      doAssert readEditsCsv(csv, "aux.csv", problems) == got and problems.len == 0, $problems
      for row in ["1001,auxUnmarked,\n", "2,auxMarked,\n"]:
        problems.setLen(0)
        let many = "trace,edit,ms\n" & row.repeat(WordedProblems + 1)
        doAssert readEditsCsv(many, "aux.csv", problems).isEmpty
        doAssert problems.len == WordedProblems, "too many auxiliary row warnings"
    block csvFileColumn:
      var problems: seq[string]
      var outside = 0
      let table = "file,Notes\ntrace,edit\n1,kill\n"
      doAssert readEditsCsv(table, "list.csv", problems, 10, outside, "shot.sgy") ==
        lists([0], [])
      doAssert problems.len == 0, "the title row was treated as a file column"
      let unused = "trace,edit,file\n12,kill,other.sgy\n"
      doAssert readEditsCsv(unused, "list.csv", problems, 10, outside, "shot.sgy").isEmpty
      doAssert problems.len == 0 and outside == 1, "an unused CSV warned about a different file"
      let mixed = "file;edit;trace\nshot.sgy;kill;1\nfirst.sgy;kill;2\nlast.sgy;kill;3\n"
      doAssert readEditsCsv(mixed, "list.csv", problems, 10, outside, "shot.sgy") ==
        lists([0, 1, 2], [])
      doAssert problems == @["list.csv names first.sgy in its file column, not the open " &
        "file's name shot.sgy."], "the CSV warning did not describe the name comparison"
      problems.setLen(0)
      let changedCase = "trace,edit,file\n1,kill,SHOT.SGY\n"
      doAssert readEditsCsv(changedCase, "list.csv", problems, 10, outside, "shot.sgy") ==
        lists([0], [])
      when defined(windows):
        doAssert problems.len == 0, "the CSV compared filenames case-sensitively on Windows"
      else:
        doAssert problems.len == 1 and "names SHOT.SGY in its file column, not the open " &
          "file's name shot.sgy" in problems[0],
          "the CSV missed a different spelling of the name"
    block csvShortNumbers:
      ## Ordinary shifts and corners stay short, and a 17-digit value still comes back.
      const long = 1.0000000000000002
      var l: EditLists
      l.shifts = @[
        ShiftEntry(trace: 0, ms: 0.1),
        ShiftEntry(trace: 1, ms: 5.0),
        ShiftEntry(trace: 2, ms: -12.5),
        ShiftEntry(trace: 3, ms: long),
      ]
      l.filters = @[FilterEntry(trace: 4, filter: bounded(OwnFilter(spec: Processing(
        band: pbBandPass, f1: 2.123456, f2: 8.0, f3: 20.0, f4: 30.0))))]
      let csv = editsCsv(l, [], [], "shot.sgy")
      var ms: seq[string]
      var corners: seq[string]
      for line in csv.splitLines:
        if line.len > 0:
          let cells = csvCells(line, ',')
          if cells.len > 3 and cells[3] == "shifted": ms.add cells[^1]
          elif cells.len > 11 and cells[3] == "filtered": corners = cells[8 .. 11]
      doAssert ms.len == 4, $ms
      doAssert ms[0] == "0.1", ms[0]
      doAssert ms[1] in ["5", "5.0"], ms[1]
      doAssert "000000000000000" notin ms[1], ms[1]
      doAssert ms[2] == "-12.5", ms[2]
      doAssert ms[3] == $long and ms[3].len > 10, ms[3]
      doAssert corners.len == 4, $corners
      doAssert corners[0] == "2.123456", corners[0]
      doAssert corners[1] in ["8", "8.0"], corners[1]
      doAssert "000000000000000" notin corners[1], corners[1]
      var problems: seq[string]
      let back = readEditsCsv(csv, "short.csv", problems)
      doAssert problems.len == 0, $problems
      doAssert back.shifts == l.shifts, $back.shifts
      doAssert back.filters == l.filters, $back.filters
    block bounded:
      # a list from elsewhere naming far more traces than the file has: cut
      # at the file's last trace before anything is expanded (eight runs of
      # five million were 40 million indices, 320 MB, before the cut), and a
      # list's total bounded, what is past the bound said
      var problems: seq[string]
      var fid: FileIdentity
      var has: bool
      var outside = 0
      let text = "(fileMemory (version 1) (killed" & " \"1-5000000\"".repeat(8) & " 7))"
      # Nim's heap counters do not exist under -d:useMalloc (`nim asan`): skipped there
      when not defined(useMalloc):
        let peak = getMaxMem()
      let l = readEdits("", "far.nif", parseNif(text, "far.nif"), "", 1000, problems, fid, has,
        outside)
      when not defined(useMalloc):
        doAssert getMaxMem() - peak < 32 shl 20, "the runs were expanded before the cut: " &
          $((getMaxMem() - peak) shr 20) & " MB more"
      doAssert l.lists[teKilled].len == 1000 and l.lists[teKilled][^1] == 999, $l.lists[teKilled].len
      doAssert outside == 5_000_000 - 1000, "the traces past the file's last are not counted: " &
        $outside
      doAssert problems.len == 0, $problems
      outside = 0
      let csv = readEdits("trace\n3\n2000\n4\n", "far.csv", [], "", 1000, problems, fid, has,
        outside)
      doAssert csv.lists[teKilled] == @[2, 3] and outside == 1, $outside
      var t: seq[int]
      readRuns("1-30 41-50 20-35", t, problems, "killed", bound = 25)
      doAssert t.len == 25 and t[^1] == 24, $t
      doAssert problems.len == 1 and "left out" in problems[0], $problems
    block mergedFromTwo:
      # a document two programs changed from one base: each change kept
      let base = lists([1, 2, 3], [7])
      let ours = lists([1, 3, 4], [7], all = true) # 2 restored, 4 killed, all reversed
      let theirs = lists([1, 2, 3, 9], []) # 9 killed, 7 put back
      let m = merged(base, ours, theirs)
      doAssert m.lists[teKilled] == @[1, 3, 4, 9] and m.lists[teReversed].len == 0 and
        m.allReversed, $m
    block words:
      doAssert keptWords(lists([1, 2], [], all = true)) == "2 killed, all reversed"
      doAssert keptWords(EditLists()) == "nothing"
      var marked = EditLists()
      marked.auxMarks = @[AuxMarkEntry(position: 1, marked: true, ms: 500.0)]
      doAssert keptWords(marked) == "1 auxiliary mark", keptWords(marked)
      marked.auxMarks.add AuxMarkEntry(position: 2, marked: true)
      doAssert keptWords(marked) == "2 auxiliary marks", keptWords(marked)
  finally:
    removeDir(dir)
  echo "tfilememory: ok"

when isMainModule:
  main()
