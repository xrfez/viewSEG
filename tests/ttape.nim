## With the image read bypassed, the double-mark fixture produced no label or shots.
## Removing the empty-section stop or look-ahead loses the closing marks or the data after them.
## Removing the SEG-Y header checks loses file boundaries or cuts the raw section.
## Removing the join boundaries joins unselected shots or attaches unknown bytes to SEG-D.
## Removing the FIXREC choice or override changes the number of files or loses the label.
## Omitting the cancel check, part cleanup or checked close leaves unfinished output.
## Skipping destination, open, space or range validation admits a refused read.
## Omitting recovery or incomplete naming loses a later section or publishes a cut as whole.

import std/[assertions, options, os, sequtils, strutils, tempfiles]
import parseSEG
from parseSEG/segd/rev3 import TocHeaderSize, TocIdentifier
from parseSEG/segy/textheader import teAscii, initTextHeader
import viewSEG/core/[filesystem, jobs, tapejobs]
import utils/[faultyfs, waiting]

when defined(linux):
  from std/posix import RLimit, getrlimit, setrlimit, signal, SIGXFSZ, SIG_IGN, SIG_DFL
  let rlimitFsize {.importc: "RLIMIT_FSIZE", header: "<sys/resource.h>".}: cint

func label(structure = "RECORD"): seq[byte] =
  result = newSeq[byte](128)
  for b in result.mitems:
    b = byte(' ')
  for (at, field) in [(4, "SD3.1"), (9, structure), (50, "TAPE01")]:
    for i, c in field:
      result[at + i] = byte(c)

func shot(number: int): seq[byte] =
  result = newSeq[byte](SegdBlockSize)
  result[0] = byte(number div 1000 * 16 + number div 100 mod 10)
  result[1] = byte(number div 10 mod 10 * 16 + number mod 10)
  result[2] = 0x80
  result[3] = 0x58

proc writeImage(path: string; items: openArray[TapeItem]) =
  let sink = openTapeImageSink(path)
  defer: sink.close()
  for item in items:
    case item.kind
    of tiBlock: sink.writeRecord(item.data)
    of tiMark: sink.writeTapeMark()

func text(data: openArray[byte]): string =
  result = newString(data.len)
  for i, b in data:
    result[i] = char(b)

proc noParts(folder: string): bool =
  result = toSeq(walkFiles(folder / "*.part-*")).len == 0

proc main*() =
  let root = createTempDir("ttape-", "", currentSourcePath().parentDir / ".." / ".scratch")
  defer: removeDir(root)

  block double_mark:
    let image = root / "double.tap"
    var items = @[dataBlock(label()), tapeMark()]
    for i in 1..6:
      items.add [dataBlock(shot(1000 + i)), tapeMark()]
    items.add tapeMark()
    items.add [dataBlock(shot(1007)), tapeMark(), dataBlock(shot(1008)), tapeMark(), tapeMark()]
    writeImage(image, items)
    let first = root / "first"
    let read = readTape(image, first)
    doAssert fileExists(first / "label.txt"), "the first section's label was not saved"
    for i in 1..6:
      doAssert fileExists(first / ("ffid_" & $(1000 + i) & ".sgd")), "a shot was not saved"
    doAssert read.sections.len == 8 and read.sections[^1].content.kind == sckEmpty,
      "the double mark did not retain its numbered empty section"
    doAssert "two marks" in read.sentence and "More is recorded" in read.sentence,
      "the summary lost the double mark or the data after it"
    doAssert not fileExists(first / "ffid_1007.sgd"), "a read of all crossed the double mark"
    let later = root / "later"
    let tail = readTape(image, later, TapeReadOptions(first: 9))
    doAssert tail.sections[0].number == 9 and fileExists(later / "ffid_1007.sgd") and
      fileExists(later / "ffid_1008.sgd"), "an explicit range did not read beyond the double mark"

  block line_and_kinds:
    let image = root / "line.tap"
    let folder = root / "line"
    var toc = newSeq[byte](TocHeaderSize)
    for i, c in TocIdentifier:
      toc[i] = byte(c)
    let noise = @[0xAA'u8, 0, 0xFD]
    let cards = initTextHeader(teAscii)
    let rawText = @(cards.data)
    writeImage(image, [dataBlock(shot(1101)), dataBlock(shot(1102)), tapeMark(),
      dataBlock(noise), dataBlock(rawText), tapeMark(), dataBlock(toc), tapeMark(), tapeMark()])
    let listed = listTape(image)
    let read = readTape(image, folder)
    doAssert listed.sections == read.sections and listed.files.len == 0,
      "listing and reading disagree on the section contents"
    doAssert read.sections[0].content.kind == sckSegd and
      read.sections[0].content.firstShot == some(1101'i64) and
      read.sections[0].records == 2 and read.sections[0].bytes == 64,
      "the line's start shot, tape records or bytes were lost"
    doAssert readFile(folder / "ffid_1101.sgd") == text(shot(1101) & shot(1102)),
      "a line section did not keep both shots in one file"
    doAssert read.sections[1].content.kind == sckUnknown and
      readFile(folder / "tapefile_0002.bin") == text(noise & rawText),
      "the unknown bytes were changed"
    doAssert read.sections[2].content.kind == sckToc and
      readFile(folder / "tapefile_0003.bin") == text(toc), "the table of contents was lost"
    let csv = readFile(folder / read.contentsName)
    doAssert "1,ffid_1101.sgd,SEG-D,64,2,32,1101,0" in csv and
      "4,,empty,0,0,0,,0" in csv, "the CSV lost names, section numbers or the empty section"

  block a_label_with_data:
    let image = root / "label-data.tap"
    let folder = root / "label-data"
    let combined = label() & shot(1201)
    writeImage(image, [dataBlock(combined), tapeMark(), tapeMark()])
    let read = readTape(image, folder)
    doAssert read.sections[0].content.serialNumber == "TAPE01" and
      readFile(folder / "ffid_1201.sgd") == text(combined),
      "the label and the data in its section must stay together"

  block segy_without_a_mark:
    let image = root / "segy.tap"
    let folder = root / "segy"
    let cards = initTextHeader(teAscii)
    let header = @(cards.data)
    var trace = header
    trace[80] = 0
    let binary = @[7'u8, 2]
    var segyLabel = label()
    segyLabel[4] = byte('S')
    segyLabel[5] = byte('Y')
    writeImage(image, [dataBlock(segyLabel), dataBlock(header), dataBlock(binary),
      dataBlock(trace), dataBlock(header), dataBlock(binary), tapeMark(),
      dataBlock(header), dataBlock(binary), tapeMark()])
    let read = readTape(image, folder, TapeReadOptions(layout: tlJoined))
    doAssert read.sections[0].segyFiles == 2 and "Section 1 held 2 SEG-Y files" in read.sentence,
      "the missing mark was not reported as two SEG-Y files"
    doAssert read.files.len == 3 and
      readFile(folder / "tapefile_0001.sgy") == text(segyLabel & header & binary & trace) and
      readFile(folder / "tapefile_0001_2.sgy") == text(header & binary) and
      readFile(folder / "tapefile_0002.sgy") == text(header & binary),
      "SEG-Y boundaries or bytes changed"

  block join_only_consecutive_selected_data:
    let image = root / "join.tap"
    let folder = root / "join"
    writeImage(image, [dataBlock(shot(1301)), tapeMark(), dataBlock(shot(1302)), tapeMark(),
      dataBlock(shot(1303)), tapeMark(), dataBlock(shot(1304)), tapeMark(),
      dataBlock([0x82'u8]), tapeMark(), dataBlock(shot(1306)), tapeMark(), tapeMark()])
    let read = readTape(image, folder,
      TapeReadOptions(sections: @[6, 1, 4, 2, 5, 2], layout: tlJoined))
    doAssert read.files.mapIt(it.name) ==
      @["ffid_1301.sgd", "ffid_1304.sgd", "tapefile_0005.bin", "ffid_1306.sgd"],
      "a gap or an unknown section failed to end the joined file"
    doAssert readFile(folder / "ffid_1301.sgd") == text(shot(1301) & shot(1302)) and
      "Skipped 1 unselected section" in read.sentence, "the selected shots were not joined"
    let bounded = readTape(image, root / "bounded", TapeReadOptions(first: 2, last: 3))
    doAssert bounded.sections.mapIt(it.number) == @[2, 3] and bounded.endedBy == teSelection,
      "a bounded range did not stop at its inclusive end"
    for opts in [TapeReadOptions(first: 2, last: 1), TapeReadOptions(sections: @[0])]:
      let invalid = listTape(image, opts)
      doAssert invalid.endedBy == teFailed and invalid.sections.len == 0,
        "invalid section numbers were accepted"

  block fixrec:
    let image = root / "fixed.tap"
    let folder = root / "fixed"
    let fixed = label("FIXREC")
    writeImage(image, [dataBlock(fixed), tapeMark(), dataBlock(shot(1401)), tapeMark(),
      dataBlock(shot(1402)), tapeMark(), tapeMark()])
    let read = readTape(image, folder, TapeReadOptions(first: 2))
    doAssert read.files.len == 1 and
      readFile(folder / "ffid_1401.sgd") == text(fixed & shot(1401) & shot(1402)),
      "the FIXREC range lost its label or did not join its shots"
    let separate = root / "fixed-separate"
    let perSection = readTape(image, separate, TapeReadOptions(first: 2, layout: tlPerSection))
    doAssert perSection.files.len == 2 and
      readFile(separate / "ffid_1401.sgd") == text(shot(1401)),
      "the explicit one-per-section choice did not override FIXREC joining"

  block blank_and_missing:
    let image = root / "blank.tap"
    let folder = root / "blank"
    writeImage(image, [])
    let read = readTape(image, folder, TapeReadOptions(first: 3, last: 5))
    doAssert read.endedBy == teBlank and read.sections.len == 0 and not dirExists(folder) and
      "Requested sections after 0 are not there" in read.sentence,
      "blank tape made a folder or failed to report missing sections"
    let unmarked = root / "no-mark.tap"
    writeImage(unmarked, [dataBlock(shot(1501))])
    let last = readTape(unmarked, root / "unmarked")
    doAssert last.files.len == 1 and "without a tape mark" in last.sentence,
      "the last readable section without a mark was lost"

  block damaged_but_can_skip:
    let image = root / "oversize.tap"
    let folder = root / "oversize"
    let big = newSeq[byte](DefaultMaxBlockSize + 1)
    writeImage(image, [dataBlock(shot(1601)), tapeMark(), dataBlock(shot(1602)), dataBlock(big),
      tapeMark(), dataBlock(shot(1603)), tapeMark(), tapeMark()])
    let read = readTape(image, folder)
    doAssert read.files.mapIt(it.name) ==
      @["ffid_1601.sgd", "ffid_1602_incomplete.sgd", "ffid_1603.sgd"],
      "a recoverable damaged section lost its prefix or stopped the later sections"
    doAssert read.files[1].incomplete and "Section 2, record 2" in read.sentence and
      readFile(folder / "ffid_1602_incomplete.sgd") == text(shot(1602)),
      "damage in the second record did not identify and preserve its readable prefix"

  block framing_damage:
    let image = root / "framing.tap"
    let folder = root / "framing"
    writeImage(image, [dataBlock(shot(1701)), tapeMark(), dataBlock(shot(1702))])
    let file = open(image, fmAppend)
    file.write("\4\0")
    file.close()
    let read = readTape(image, folder)
    doAssert read.endedBy == teFailed and read.files.len == 2 and read.files[1].incomplete and
      "Could not reach the next section" in read.sentence,
      "unreadable framing was treated as a recoverable mark"

  block memory_cancel:
    proc opener(path: string): TapeDevice {.nimcall, gcsafe.} =
      result = newMemoryTape(@[dataBlock(shot(1801)), tapeMark(), dataBlock(shot(1802)),
        dataBlock(shot(1803)), tapeMark()])
    let folder = root / "cancel"
    var callbacks = 0
    let stop: TapeProgress = proc (section: int; done, total: int64): bool =
      inc callbacks
      result = done < 64
    let read = readTape("memory", folder, opener = opener, progress = stop)
    doAssert read.endedBy == teCancelled and callbacks == 4 and "Stopped at section 2" in
      read.sentence, "cancellation did not run before the next record"
    doAssert read.files.len == 1 and noParts(folder) and not fileExists(folder / "ffid_1802.sgd"),
      "cancellation published or left a part file"

  block a_full_disk:
    let image = root / "full.tap"
    let folder = root / "full"
    writeImage(image, [dataBlock(shot(1901)), tapeMark(), dataBlock(shot(1902)), tapeMark()])
    install()
    defer:
      releaseAll()
      setFsHook(nil)
      setIoHook(nil)
    fault(folder / "ffid_1902.sgd.part-", fkFail, {foClose})
    let read = readTape(image, folder)
    doAssert read.endedBy == teFailed and read.files.len == 1 and
      "ffid_1902.sgd was left out" in read.sentence and "disk" in read.sentence.toLowerAscii and
      noParts(folder),
      "a failed close placed an incomplete file or lost a whole file: " & read.sentence
    let preflight = root / "no-space"
    let refused = readTape(image, preflight, TapeReadOptions(availableBytes: 1))
    doAssert refused.endedBy == teFailed and "free space" in refused.sentence and
      not dirExists(preflight), "the available-space check ran after extraction began"

    let cannotOpen = root / "cannot-open"
    fault(cannotOpen / "ffid_1901.sgd.part-", fkFail, {foOpen})
    let denied = readTape(image, cannotOpen)
    doAssert denied.endedBy == teFailed and "Could not open a part file" in denied.sentence and
      noParts(cannotOpen), "a part file that could not be opened was left behind"

  when defined(linux):
    block short_write:
      proc opener(path: string): TapeDevice {.nimcall, gcsafe.} =
        var large = shot(1952)
        large.setLen(16384)
        result = newMemoryTape(@[dataBlock(shot(1951)), tapeMark(), dataBlock(large), tapeMark()])
      let folder = root / "short-write"
      var original: RLimit
      doAssert getrlimit(rlimitFsize, original) == 0
      var limit = original
      limit.rlim_cur = 4096
      signal(SIGXFSZ, SIG_IGN)
      defer: signal(SIGXFSZ, SIG_DFL)
      doAssert setrlimit(rlimitFsize, limit) == 0
      defer: doAssert setrlimit(rlimitFsize, original) == 0
      var advanced = false
      let progress: TapeProgress = proc (section: int; done, total: int64): bool =
        if done > 4096:
          advanced = true
        result = true
      let read = readTape("memory", folder, opener = opener, progress = progress)
      doAssert not advanced, "the reader advanced after a short write"
      doAssert read.endedBy == teFailed and read.files.len == 1 and noParts(folder) and
        not fileExists(folder / "ffid_1952.sgd"), "a short write published a truncated file"

  block zero_byte_record:
    proc opener(path: string): TapeDevice {.nimcall, gcsafe.} =
      result = newMemoryTape(@[dataBlock([]), tapeMark()])
    let folder = root / "zero-byte"
    let read = readTape("memory", folder, opener = opener)
    doAssert read.sections[0].records == 1 and read.sections[0].bytes == 0 and
      read.files.len == 1 and readFile(folder / "tapefile_0001.bin") == "",
      "a zero-byte block was treated as a mark"

  block names_already_used:
    let image = root / "names.tap"
    let folder = root / "names"
    writeImage(image, [dataBlock(shot(2001)), tapeMark(), dataBlock(shot(2001)), tapeMark()])
    let read = readTape(image, folder)
    doAssert read.files.mapIt(it.name) == @["ffid_2001.sgd", "ffid_2001_2.sgd"],
      "a repeated shot number was not given a distinct name"
    writeFile(folder / "ffid_2001.sgd", "existing")
    let refused = readTape(image, folder)
    doAssert refused.endedBy == teFailed and "already exists" in refused.sentence and
      readFile(folder / "ffid_2001.sgd") == "existing", "an existing folder's file was replaced"

  block database_images_are_refused:
    proc opener(path: string): TapeDevice {.nimcall, gcsafe.} =
      result = newMemoryTape(@[dataBlock(shot(2201)), tapeMark()])
    let listed = listTape(root / "protected.vsdb", opener = opener)
    doAssert listed.endedBy == teFailed and listed.sections.len == 0 and
      "database file" in listed.sentence, "a protected path reached the tape opener"

  block job_entry:
    let image = root / "job.tap"
    let folder = root / "job"
    writeImage(image, [dataBlock(shot(2101)), tapeMark()])
    var read = TapeResult()
    var queue = initJobs()
    let spec = tapeSpec(image, folder)
    doAssert spec.lane == jlBackground and spec.userWrite and spec.exclusive == @[image, folder],
      "the tape worker lacks its write lane or exclusivity"
    let id = queue.submit(spec, tapeWork(image, folder, TapeReadOptions(), addr read))
    doAssert waitUntil(queue.info(id).get.state == jsDone), "the tape job did not finish"
    doAssert read.files.len == 1 and fileExists(folder / "ffid_2101.sgd"),
      "the worker did not deliver its result"

when isMainModule:
  main()
