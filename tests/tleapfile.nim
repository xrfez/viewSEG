## The leap-second table: a missing file leaves the shipped table and writes
## nothing; a saved file is read back; a broken file is named and not used;
## a file that omits or moves a shipped leap yields to the shipped table; a
## leap added to a SEG-D file's time shifts that time by about a second.
##
## Seen to fail: with `installLeap` returning before it reads, a saved file
## left `gpsMinusUtc` at 18 (`currentLeapTable().entries[^1].gpsMinusUtc == 19`);
## with `refreshKeys` left out of the re-read, `settle` never saw
## `keysRevision` move ("the keys were not read again"). With the earlier-date
## warning put back, an earlier file said "checked-to". With Apply leaving
## `checkedTo` as `withLeap` does, adding 2027-01-01 left it at 2026-06-30.
## With a failed save that did not end in "this run only", that test did not
## finish. With a file over 1 MB still read, `calls(foRead, path)` was not 0.
## With one note per parser problem, a refused file had more than one sentence.
## With a leap generation published before "cancelReread" and `VIEWSEG_JOB_DELAY_MS=100`,
## the hold of the open file failed ("the open file could not be held") until the test waited
## for the open-time re-read to end.
## With `VIEWSEG_JOB_DELAY_MS=100` and the idle wait left out of "openDuringLeap",
## the time moved by 0 seconds because the re-read had yet to finish.

## Without reapplying the vendor starts after reading the headers, the two starts collapsed.
## With the revision left alone when only the vendor starts changed a key, "the new starts
## were not published". Without progress before the read, the job still showed 2 of 2.
## Without the warning, a failed read left no message about the start times.

import std/[math, monotimes, os, strutils, times]
import parseSEG
import viewSEG/core/[leapfile, state]
from viewSEG/core/vendormaps import publishVendors
from utils/kindfiles import clockRegistry, clockStart, writeClockRecording
import utils/[faultyfs, fixtures, waiting]

const
  July2026 = 1782864000'i64
  July2027 = 1814400000'i64

var holdCache: Gate

proc holdCacheHook(id: JobId; phase: string; back: bool) {.nimcall, gcsafe, raises: [].} =
  if phase == "saving the index cache" and not back:
    let deadline = getMonoTime() + initDuration(seconds = 120)
    while not isOpen(holdCache):
      if getMonoTime() > deadline: return
      sleep 1

proc caching(st: AppState): bool =
  for j in st.jobs.list:
    if j.progress.phase == "saving the index cache": return true

proc said(st: AppState; bit: string): bool =
  for e in st.log:
    if bit in e.text: return true

proc writeSegd(path: string; whenSec: float64; channelType = sctSeismic;
    status = tsLive) =
  var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000, numSamples: 4,
    time: whenSec))
  var k = initTraceKeys()
  k.record = 1
  k.channel = 1
  k.intervalUs = 2000
  k.t0Ms = 0
  k.status = status
  w.writeTrace(k, newSeq[float32](4), channelType = channelType)
  doAssert w.close().len == 0, "the SEG-D file was not written"

proc main*() =
  let shipped = defaultLeapTable()
  defer: useLeapTable(shipped)

  block offsets:
    useLeapTable(shipped)
    doAssert utcMinusGps(July2026 * 1_000_000) == -18
    let next = shipped.withLeap(LeapDate(year: 2027, month: 1, day: 1), 1)
    doAssert next.entries[^1].gpsMinusUtc == 19
    doAssert next.checkedTo == shipped.checkedTo
    useLeapTable(next)
    doAssert utcMinusGps(July2026 * 1_000_000) == -18
    doAssert utcMinusGps(July2027 * 1_000_000) == -19
    useLeapTable(shipped)

  withFixtures fx:
    let dir = fx.dir / "config"
    createDir(dir)
    let path = dir / LeapFileName

    block absent:
      let extra = shipped.withLeap(LeapDate(year: 2027, month: 1, day: 1), 1)
      useLeapTable(extra)
      let notes = installLeap(dir)
      doAssert notes.len == 0, "a missing file said " & $notes
      doAssert currentLeapTable().entries.len == extra.entries.len
      doAssert not fileExists(path), "a missing file was written"
      useLeapTable(shipped)

    block saved:
      let next = shipped.withLeap(LeapDate(year: 2027, month: 1, day: 1), 1)
      writeFile(path, leapTableNif(next))
      let notes = installLeap(dir)
      doAssert notes.len == 0, "a clean file said " & $notes
      doAssert currentLeapTable().entries[^1].gpsMinusUtc == 19
      doAssert currentLeapTable().checkedTo == shipped.checkedTo
      useLeapTable(shipped)

    block tooBig:
      writeFile(path, newString(2 * (1 shl 20)))
      install()
      defer:
        releaseAll()
        setFsHook(nil)
      resetCounts()
      let notes = installLeap(dir)
      doAssert calls(foRead, path) == 0, "a file over 1 MB was read"
      doAssert calls(foOpen, path) == 0, "a file over 1 MB was opened"
      doAssert currentLeapTable().entries.len == shipped.entries.len
      var told = false
      for n in notes:
        if path in n.text and n.severity == sevWarning: told = true
      doAssert told, "a file over 1 MB was not named: " & $notes
      useLeapTable(shipped)

    block oneSentence:
      writeFile(path, "(leapSeconds (version 1) (checkedTo 2026 13 40) " &
        "(leap (date 2017 1 1) (gpsMinusUtc 3)))")
      let notes = installLeap(dir)
      doAssert notes.len == 1, "a refused file said more than one sentence: " & $notes
      doAssert notes[0].text == path &
        " was not used. The shipped leap-second table is in use.", notes[0].text
      doAssert "leap step" notin notes[0].text and "checkedTo" notin notes[0].text
      useLeapTable(shipped)

    block broken:
      writeFile(path, "not a leap table")
      let notes = installLeap(dir)
      doAssert currentLeapTable().entries.len == shipped.entries.len
      var named = false
      for n in notes:
        if path in n.text and n.severity == sevWarning: named = true
      doAssert named, "the broken file was not named: " & $notes
      useLeapTable(shipped)

    block older:
      var fewer = shipped
      fewer.entries.setLen(fewer.entries.len - 1)
      writeFile(path, leapTableNif(fewer))
      let notes = installLeap(dir)
      doAssert currentLeapTable().entries.len == shipped.entries.len
      var told = false
      for n in notes:
        if "does not hold every leap second" in n.text: told = true
      doAssert told, "a shorter file was not refused: " & $notes
      useLeapTable(shipped)

    block moreButEarlier:
      var more = shipped.withLeap(LeapDate(year: 2027, month: 1, day: 1), 1)
      more.checkedTo = LeapDate(year: 2020, month: 1, day: 1)
      writeFile(path, leapTableNif(more))
      let notes = installLeap(dir)
      doAssert currentLeapTable().entries[^1].gpsMinusUtc == 19
      for n in notes:
        doAssert "does not hold every leap second" notin n.text,
          "a file that keeps every shipped leap was refused: " & n.text
      useLeapTable(shipped)

    block movedLeap:
      var moved = shipped
      moved.entries[^1].year = 2018
      moved.checkedTo = LeapDate(year: 2028, month: 1, day: 1)
      writeFile(path, leapTableNif(moved))
      let notes = installLeap(dir)
      doAssert currentLeapTable().entries[^1].year == 2017,
        "a file that moves a shipped leap was used"
      doAssert utcMinusGps(1498867200'i64 * 1_000_000) == -18,
        "2017-07-01 was not read with the shipped offset"
      var told = false
      for n in notes:
        if "does not hold every leap second" in n.text: told = true
      doAssert told, "a moved leap was not refused: " & $notes
      useLeapTable(shipped)

    block droppedLeap:
      var dropped = shipped
      dropped.entries.setLen(dropped.entries.len - 1)
      dropped = dropped.withLeap(LeapDate(year: 2027, month: 1, day: 1), 1)
      dropped = dropped.withLeap(LeapDate(year: 2028, month: 1, day: 1), 1)
      dropped.checkedTo = LeapDate(year: 2020, month: 1, day: 1)
      writeFile(path, leapTableNif(dropped))
      let notes = installLeap(dir)
      doAssert currentLeapTable().entries.len == shipped.entries.len,
        "a file that drops a shipped leap was used"
      var told = false
      for n in notes:
        if "does not hold every leap second" in n.text: told = true
      doAssert told, "a dropped leap was not refused: " & $notes
      useLeapTable(shipped)

    block earlierDate:
      var earlier = shipped
      earlier.checkedTo = LeapDate(year: 2020, month: 1, day: 1)
      writeFile(path, leapTableNif(earlier))
      let notes = installLeap(dir)
      doAssert currentLeapTable().checkedTo == earlier.checkedTo,
        "a file that keeps every shipped leap was not used"
      doAssert currentLeapTable().entries.len == shipped.entries.len
      for n in notes:
        doAssert "checked" notin n.text, "an earlier date was announced: " & n.text
        doAssert n.severity != sevWarning, "an earlier date warned: " & n.text
      var fewer = shipped
      fewer.entries.setLen(fewer.entries.len - 1)
      fewer.checkedTo = LeapDate(year: 2020, month: 1, day: 1)
      writeFile(path, leapTableNif(fewer))
      let fewerNotes = installLeap(dir)
      var toldFewer = false
      for n in fewerNotes:
        doAssert "checked" notin n.text, "an earlier date was announced: " & n.text
        if "does not hold every leap second" in n.text and n.severity == sevWarning:
          toldFewer = true
      doAssert toldFewer, "a shorter file was not refused: " & $fewerNotes
      useLeapTable(shipped)

    block reloadRefused:
      removeFile(path)
      var st = initAppState()
      st.keepSettingsIn(dir, LoadedSettings(saveable: true))
      st.apply Command(kind: ckAddLeap, leapYear: 2027, leapMonth: 1, leapStep: 1)
      st.flushFiles()
      var fewer = shipped
      fewer.entries.setLen(fewer.entries.len - 1)
      let body = leapTableNif(fewer)
      writeFile(path, body)
      st.apply Command(kind: ckReloadLeaps)
      doAssert st.settle(said(st, "does not hold every leap second")),
        "a refused reload was not said"
      st.flushFiles()
      doAssert readFile(path) == body, "a refused file was written over"
      doAssert currentLeapTable().entries.len == shipped.entries.len,
        "a refused reload did not use the shipped table"
      useLeapTable(shipped)

    block saveFails:
      removeFile(path)
      writeFile(path, leapTableNif(shipped))
      let kept = readFile(path)
      install()
      defer:
        releaseAll()
        setFsHook(nil)
      fault(path & "." & $getCurrentProcessId() & ".tmp", fkFail, {foOpen})
      var st = initAppState()
      st.keepSettingsIn(dir, LoadedSettings(saveable: true))
      st.apply Command(kind: ckAddLeap, leapYear: 2027, leapMonth: 1, leapStep: 1)
      st.flushFiles()
      doAssert st.settle(said(st, "this run only")), "a failed save did not say this run only"
      doAssert readFile(path) == kept, "a failed save changed the file"
      doAssert currentLeapTable().entries[^1].year == 2027, "a failed save dropped the leap"
      useLeapTable(shipped)

    block commands:
      removeFile(path)
      var st = initAppState()
      st.keepSettingsIn(dir, LoadedSettings(saveable: true))
      st.apply Command(kind: ckAddLeap, leapYear: 2018, leapMonth: 1, leapStep: 1)
      doAssert currentLeapTable().entries[^1].year == 2018
      doAssert currentLeapTable().checkedTo == shipped.checkedTo,
        "a leap before the checked-to date moved it"
      st.apply Command(kind: ckResetLeaps)
      st.apply Command(kind: ckAddLeap, leapYear: 2027, leapMonth: 1, leapStep: 1)
      doAssert said(st, "2027") and said(st, "19"), "the add was not logged"
      doAssert currentLeapTable().entries[^1].gpsMinusUtc == 19
      doAssert currentLeapTable().checkedTo == LeapDate(year: 2027, month: 1, day: 1),
        "Apply left the checked-to date at " & dateText(currentLeapTable().checkedTo)
      st.flushFiles()
      let parsed = parseLeapTable(readFile(path))
      doAssert parsed.problems.len == 0, $parsed.problems
      doAssert parsed.table.entries[^1].gpsMinusUtc == 19
      doAssert parsed.table.checkedTo == LeapDate(year: 2027, month: 1, day: 1)
      st.apply Command(kind: ckRemoveLeap)
      doAssert currentLeapTable().entries.len == shipped.entries.len
      doAssert said(st, "Removed")
      st.apply Command(kind: ckRemoveLeap)
      doAssert said(st, "ships with")
      doAssert currentLeapTable().entries.len == shipped.entries.len
      st.apply Command(kind: ckAddLeap, leapYear: 2027, leapMonth: 1, leapStep: 1)
      st.apply Command(kind: ckResetLeaps)
      doAssert currentLeapTable().entries.len == shipped.entries.len
      doAssert said(st, "shipped with the program")
      useLeapTable(shipped)

    block openDuringLeap:
      useLeapTable(shipped)
      let segd = fx.dir / "open-during.sgd"
      writeSegd(segd, float64(July2027))
      var before = 0.0
      block:
        var probe = initAppState()
        probe.apply Command(kind: ckOpen, paths: @[segd])
        doAssert probe.settle(probe.sessions.len == 1), "the probe file did not open"
        before = probe.sessions[0].file.traceKeys(0).time
      holdCache.close()
      setJobHook(holdCacheHook)
      defer:
        holdCache.open()
        setJobHook(nil)
      createDir(fx.dir / "cache-open")
      var st = initAppState(indexCache = fx.dir / "cache-open")
      st.apply Command(kind: ckOpen, paths: @[segd])
      doAssert waitUntil(caching(st)), "the open did not reach the cache save"
      st.apply Command(kind: ckAddLeap, leapYear: 2027, leapMonth: 1, leapStep: 1)
      holdCache.open()
      doAssert st.settle(st.sessions.len == 1 and st.jobs.active.len == 0),
        "the file opened during the leap did not settle"
      let after = st.sessions[0].file.traceKeys(0).time
      doAssert abs(before - after - 1.0) < 0.001, "time moved by " & $(before - after) &
        " from " & $before & " to " & $after
      useLeapTable(shipped)

    block derived:
      useLeapTable(shipped)
      let segd = fx.dir / "derived.sgd"
      writeSegd(segd, float64(July2027))
      var st = initAppState()
      st.apply Command(kind: ckOpen, paths: @[segd])
      doAssert st.settle(st.sessions.len == 1), "the derived file did not open"
      st.sessions[0].asDerived()
      doAssert st.sessions[0].derived
      let before = st.sessions[0].file.traceKeys(0).time
      let rev = st.sessions[0].keysRevision
      st.apply Command(kind: ckAddLeap, leapYear: 2027, leapMonth: 1, leapStep: 1)
      doAssert st.settle(st.sessions[0].keysRevision > rev), "a derived file was not read again"
      let after = st.sessions[0].file.traceKeys(0).time
      doAssert abs(before - after - 1.0) < 0.001, "derived time moved by " & $(before - after)
      useLeapTable(shipped)

    block auxOnly:
      useLeapTable(shipped)
      let segd = fx.dir / "aux.sgd"
      writeSegd(segd, float64(July2027), sctTimeBreak, tsAuxiliary)
      var st = initAppState()
      st.apply Command(kind: ckOpen, paths: @[segd])
      doAssert st.settle(st.sessions.len == 1 and st.sessions[0].noSeismic),
        "the aux-only file did not open as aux-only"
      let before = st.sessions[0].file.traceKeys(0).time
      let rev = st.sessions[0].keysRevision
      st.apply Command(kind: ckAddLeap, leapYear: 2027, leapMonth: 1, leapStep: 1)
      doAssert st.settle(st.sessions[0].keysRevision > rev), "an aux-only file was not read again"
      let after = st.sessions[0].file.traceKeys(0).time
      doAssert abs(before - after - 1.0) < 0.001, "aux time moved by " & $(before - after)
      useLeapTable(shipped)

    block continuousStartsSurviveReread:
      useLeapTable(shipped)
      let path = fx.dir / "continuous.sgd"
      let first = utcUsToGpsUs(July2027 * 1_000_000)
      let gap = clockStart(1) - clockStart(0)
      writeClockRecording(path, [first, first + gap])
      var st = initAppState()
      defer: st.shutdown()
      publishVendors(clockRegistry(fx.dir / "clockmaps"))
      defer: publishVendors(VendorRegistry())
      st.apply Command(kind: ckOpen, paths: @[path])
      # an earlier block's leap generation makes the open queue a re-read, which raises the
      # revision too: wait for its end
      doAssert st.settle(st.sessions.len == 1 and st.jobs.active.len == 0)
      let s = st.sessions[0]
      let rev = s.keysRevision
      st.apply Command(kind: ckAddLeap, leapYear: 2027, leapMonth: 1, leapStep: 1)
      doAssert st.settle(s.keysRevision > rev), "the continuous keys were not re-read"
      for i in 0..<s.len:
        doAssert s.file.traceKeys(i).firstSampleUs.get(0) ==
          (July2027 - 1) * 1_000_000 + int64(i) * gap, "re-read lost vendor start " & $(i + 1)
      useLeapTable(shipped)

    block mapLoadedAfterTheOpen:
      # The added leap second is later than the file, so its header times stay as they are;
      # only the map, loaded since, gives the traces their own starts.
      useLeapTable(shipped)
      let path = fx.dir / "late-map.sgd"
      writeClockRecording(path, [clockStart(0), clockStart(1)])
      var st = initAppState()
      defer: st.shutdown()
      st.apply Command(kind: ckOpen, paths: @[path])
      doAssert st.settle(st.sessions.len == 1 and st.jobs.active.len == 0)
      let s = st.sessions[0]
      let rev = s.keysRevision
      install()
      fault(path, fkHang, {foHeaders})
      defer: release(path)
      doAssert s.file.traceKeys(1).time == s.file.traceKeys(0).time
      publishVendors(clockRegistry(fx.dir / "clockmaps"))
      defer: publishVendors(VendorRegistry())
      st.apply Command(kind: ckAddLeap, leapYear: 2027, leapMonth: 1, leapStep: 1)
      # The starts are read after the headers: held there, the job shows that read's progress.
      doAssert waitUntil(hung() == 1), "no header read was marked"
      for j in st.jobs.list:
        if j.state == jsRunning:
          doAssert j.progress.done == 0 and j.progress.total == 2, $j.progress
      release(path)
      doAssert st.settle(s.keysRevision > rev), "the new starts were not published"
      doAssert s.file.traceKeys(1).firstSampleUs == some(gpsUsToUtcUs(clockStart(1)))
      for entry in st.log:
        doAssert entry.text != path & ": ", "a successful read sent a warning"
      fault(path, fkFail, {foHeaders})
      st.apply Command(kind: ckRemoveLeap)
      doAssert st.settle(st.jobs.active.len == 0)
      doAssert st.said("late-map.sgd: the traces' own start times cannot be read now"),
        "no warning about the start times"
      useLeapTable(shipped)

    block noStartChanged:
      # Both traces start together, so the record keeps its header times: read again, the
      # file is as it was.
      useLeapTable(shipped)
      let path = fx.dir / "one-start.sgd"
      writeClockRecording(path, [clockStart(1), clockStart(1)])
      var st = initAppState()
      defer: st.shutdown()
      publishVendors(clockRegistry(fx.dir / "clockmaps"))
      defer: publishVendors(VendorRegistry())
      st.apply Command(kind: ckOpen, paths: @[path])
      doAssert st.settle(st.sessions.len == 1 and st.jobs.active.len == 0)
      let rev = st.sessions[0].keysRevision
      install()
      let before = calls(foHeaders, path)
      st.apply Command(kind: ckAddLeap, leapYear: 2027, leapMonth: 1, leapStep: 1)
      doAssert st.settle(calls(foHeaders, path) > before and st.jobs.active.len == 0),
        "the file was not read again"
      doAssert st.sessions[0].keysRevision == rev, "keys that stayed got a new revision"
      doAssert st.sessions[0].file.keysRevision == rev
      useLeapTable(shipped)

    block cancelReread:
      useLeapTable(shipped)
      let segd = fx.dir / "cancel.sgd"
      writeSegd(segd, float64(July2027))
      var st = initAppState()
      st.apply Command(kind: ckOpen, paths: @[segd])
      doAssert st.settle(st.sessions.len == 1), "the file to cancel did not open"
      let before = st.sessions[0].file.traceKeys(0).time
      # a leap generation published by an earlier block makes the open queue a re-read
      # of the file: hold it only once that has ended
      doAssert st.settle(st.jobs.active.len == 0), "the open-time re-read did not end"
      doAssert st.jobs.hold(segd), "the open file could not be held"
      st.apply Command(kind: ckAddLeap, leapYear: 2027, leapMonth: 1, leapStep: 1)
      var id = NoJob
      for j in st.jobs.list:
        if j.spec.title.startsWith("Read times again") and j.state == jsQueued: id = j.id
      doAssert id != NoJob, "the re-read was not queued"
      st.apply Command(kind: ckCancelJob, job: id)
      discard st.jobs.release(segd)
      doAssert st.settle(said(st, "were not read again")), "a cancelled re-read was not said"
      doAssert said(st, segd.extractFilename), "the cancelled re-read did not name the file"
      doAssert abs(st.sessions[0].file.traceKeys(0).time - before) < 0.001,
        "a cancelled re-read changed the time"
      useLeapTable(shipped)

    block shift:
      useLeapTable(shipped)
      let segd = fx.dir / "july2027.sgd"
      writeSegd(segd, float64(July2027))
      var st = initAppState()
      st.apply Command(kind: ckOpen, paths: @[segd])
      doAssert st.settle(st.sessions.len == 1 and st.sessions[0].len == 1),
        "the SEG-D file did not open"
      let before = st.sessions[0].file.traceKeys(0).time
      let rev = st.sessions[0].keysRevision
      st.apply Command(kind: ckAddLeap, leapYear: 2027, leapMonth: 1, leapStep: 1)
      doAssert st.settle(st.sessions[0].keysRevision > rev),
        "the keys were not read again"
      let after = st.sessions[0].file.traceKeys(0).time
      doAssert abs(before - after - 1.0) < 0.001, "time moved by " & $(before - after) &
        " from " & $before & " to " & $after
      useLeapTable(shipped)

when isMainModule:
  main()
