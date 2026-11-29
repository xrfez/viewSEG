## Correlating a SEG-D record: asking whether it is already correlated reads no SEG-Y
## binary-header field, because a SEG-D file has none (SEG-D, like SEG-2, says nothing
## about it, so it is "not known", which is "not already correlated").
##
## Seen to fail: with `alreadyCorrelated` reading
## `binary.correlated` from any file, the call on `samples/vibroseis/shots/ffid_101.sgd`
## raised "binary.correlated: the file-level block is the SEG-Y binary header", and the
## Correlate button of the main plot crashed the program.
## A SEG-Y copy cut short (3400 bytes) also raised `SegTruncatedError` from
## `alreadyCorrelated`, uncaught by `startCorrelate`.

import std/[os, sequtils, strutils, times]
import parseSEG
import viewSEG/core/[correlatejobs, session]
import viewSEG/core/state {.all.}
import utils/[chosenref, fixtures, waiting]

const Shot = currentSourcePath().parentDir.parentDir / "samples" / "vibroseis" / "shots" /
  "ffid_101.sgd"

const SegyShot = currentSourcePath().parentDir.parentDir / "samples" / "vibroseis" /
  "shots" / "ffid_101.sgy"

proc said(st: AppState; text: string): bool =
  for e in st.log:
    if text in e.text: return true
  false

proc main*() =
  block header_questions_on_segd:
    doAssert fileExists(Shot), Shot
    var f = openSeismic(Shot, keys = true)
    try:
      doAssert f.kind == skSegd
      doAssert not alreadyCorrelated(addr f), "a SEG-D record was called correlated"
      doAssert binaryUncorrelatedLine(addr f).len == 0
    finally:
      f.close()

  block correlate_the_sample:
    withFixtures fx:
      var st = initAppState(watchEvery = initDuration(hours = 1))
      var settings = st.settings
      settings.files.prepareNext = false
      st.apply Command(kind: ckSettings, settings: settings)
      st.readyArchive(fx.dir / "archive")
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: Shot)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      var aux = -1
      block find:
        for t in 0 ..< st.sessions[0].filePtr[].len:
          if st.sessions[0].filePtr[].traceKeys(t).status == tsAuxiliary:
            aux = t
            break find
      doAssert aux >= 0, "the record has no auxiliary trace"
      doAssert st.settle(st.referencesLoaded), "the archive was not read"
      st.apply Command(kind: ckStoreReference, refStore: StoredReference(
        name: "four",
        trace: st.sessions[0].base + aux, fromMs: 0, toMs: 4000))
      doAssert st.settle(st.references.entries.anyIt(it.name == "four")), "not stored"
      for e in st.references.entries:
        if e.name == "four": st.apply Command(kind: ckSelectReference, refId: e.id)
      st.apply Command(kind: ckCorrelate, panel: MainPanel, correlate: true)
      doAssert st.settle(st.sessions.anyIt(it.derived) and st.jobs.active.len == 0),
        "the correlated record was not made"
      doAssert st.correlateOn, "the toggle turned off"
      doAssert not st.said("already correlated"), "a SEG-D record was called correlated"
      doAssert st.said("of listen time"), "the listen time was not said"
      discard st.shutdown()

  block cut_segy_file:
    when defined(windows):
      break cut_segy_file # Windows refuses to cut a file that is mapped
    withFixtures fx:
      let cut = fx.dir / "cut.sgy"
      copyFile(SegyShot, cut)
      var st = initAppState(watchEvery = initDuration(hours = 1))
      var settings = st.settings
      settings.files.prepareNext = false
      st.apply Command(kind: ckSettings, settings: settings)
      st.readyArchive(fx.dir / "archive")
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: cut)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      doAssert st.settle(st.referencesLoaded), "the archive was not read"
      discard st.chooseStored(fx.dir / "archive", st.sessions[0].base, "cutref")
      # cut short through std: POSIX `truncate` does not exist under MinGW
      let whole = readFile(cut)
      doAssert whole.len > 3400
      writeFile(cut, whole[0 ..< 3400])
      st.apply Command(kind: ckCorrelate, panel: MainPanel, correlate: true)
      doAssert st.settle(st.jobs.active.len == 0)
      doAssert not st.sessions.anyIt(it.derived), "a correlated view was made"
      doAssert st.said("cut short"), "the cut file was not said"
      discard st.shutdown()
  echo "tcorrsegd: ok"

when isMainModule: main()
