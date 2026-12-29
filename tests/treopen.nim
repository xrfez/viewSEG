## The old Reading labels fail the assertions for the file's actual access.
## With no rows for a standard the file was not read as, "the kept choice was dropped on the
## way back" and "the options need a second reopen". With any kept choice stopping the
## prepare, "a hidden choice stops the prepare"; with it stopping only `showPath` from taking
## the prepared file, "the prepared file was not used". With `showPath` taking the prepared
## file whatever the kept choice, "the file prepared with the defaults was shown in place of
## its choice".
## Passing through either hidden choice fails the assertion on the options used to open.
## "Reopen with options": a file opened again with other options goes
## through the same open job as any open, in the panel that shows it, at the
## record it showed, and every later open of it this run takes the options
## too; what the open did is in its properties (`summaryLines`, "How it was
## opened"): the standard detected or named (and what detection says), the
## index from the cache, from a sample or from every header, mapped or not,
## and the options in words.
##
## A SEG-Y file read with every header checked walks every header and
## neither reads nor writes the index cache; a SEG-D file named SEG-Y is
## read as SEG-Y, says that detection says SEG-D, and nothing raises; the
## defaults again read the index cache the first open wrote. A file read
## unmapped says so. A file not open is opened and shown. Agent control may
## not name a folder for a demultiplexed copy (a file written there). The
## seismic files are never changed.
##
## A reopen is opened first, off the UI thread, and replaces the file only
## when it opened with traces: a SEG-Y file named SEG-D leaves the file, the
## record shown, the selection and the kills as they were, says once that it
## failed, and the choice is not kept (a later open reads the file as before).
## A reopen with the same traces keeps the selection and moves frozen FFT windows
## to the new ids. A matching count keeps the join. A replacement of the same size
## and time with reordered traces drops the selection and says so.
##
## A reopen whose open has already posted is not adopted after the file was
## closed: the close stands, the new session is released. The choice is
## written only when that open is taken in: a second reopen at once, or a
## close while the open is still reading, leaves the choice the file had.
## A frozen correlation whose traces are in one file and whose reference is
## in another shifts only the ids that lay in the reopened file (not frozen,
## it follows the plot to the file opened next, and the file it left
## closes). Traces
## selected in another file, and points selected on the map, stay selected.
## A file that changes on disk while a reopen is reading ends open: with the
## choice asked for when that open succeeds, never silently closed. One cut
## short while that open is kept ends as the file is on disk now, once: the
## watch does not say that new open was cut short and open it again.
## A carried survey join is said to be matching when it starts, and kept
## only once that match succeeds (or dropped, and why, when it fails).
## Every panel showing the file keeps its own record across a successful
## reopen.
##
## Seen to fail (the failing reopen): with the trace-count test taken out of
## `adoptOpened` (`elif false`), "stays as it was"; (the carried state): with
## `carryOver` not called, "the selection was lost"; (the close after a
## posted reopen): with `adoptOpened` adding the new session when the old one is
## gone, "a closed file came back"; (the choice written before the open):
## with `reopenWith` storing the choice before the job, "the untried choice
## was kept"; (a cross-file reference): with every carried id shifted,
## "traces of the other file were shifted"; (the selection replaced whole):
## with `carryOver` selecting `smReplace`, "traces selected in the other
## file were dropped"; (the watch cancelling the reopen): with `closeSession`
## cancelling that open, "the file was gone after it changed"; (the join
## said kept at once): with `carryOver` adding "kept the survey join" when
## the match is only submitted, "said kept before the match"; (a dropped
## join said to leave the file as it was): with the import's cancel and
## failure texts used for a carried join, "is as it was"; (another
## panel's record): with `showPath` showing gather 0 of a file already
## open, "the other panel came back at the first record"; (a cut while a
## reopen is kept): with the size read before the open (`openSession`
## reading it first), "said cut short again"; with the time taken after the open,
## "not opened once more"; (the close still having the
## file when the new open is shown): with that panel not shown again when
## the close ends, "not shown once the close ended". Warning on every refused
## hold said the file was busy while its own close was queued. (A carried rematch
## that matches nothing kept): with `changes` alone deciding, "a join that
## matched nothing was said kept".
##
## Every panel keeps the components it had off across a reopen and across a
## change on disk; another file starts with all on.
##
## Seen to fail with only the trace count checked, "selection landed on a different
## trace"; with the disk version, stable-read, or disappearance check removed,
## "selection survived uncertainty"; with the joining panel taking its former file's
## components on retry, "the joining panel carried another file's filter".
## Without the second panel's own open (asked for by its ckShowFile) held until the
## retry, "did not retry".
## With `switchOff` not calling `newSource`, "read unfiltered".
##
## Seen to fail: with the choice not given to the open job (`openFileWork`
## called without `choice` in `showPath`), "not reopened with every header
## checked"; with the cache used whatever the choice (`openOptions` and
## `openCached` keeping `cache`), "a named standard reads the default
## reading's cache".

import std/[assertions, os, strutils, times]
import parseSEG
import viewSEG/core/[agentlevels, filejobs, openchoice, reopendocs]
import viewSEG/core/state {.all.}
from viewSEG/core/app/reopenchoices import rfTwos, rfDemux
import viewSEG/core/watch
from viewSEG/core/viewport import fitAll
import viewSEG/view/headerviews
import utils/[faultyfs, fixtures, reopenfiles, waiting]

func valueOf(lines: openArray[SummaryLine]; label: string): string =
  for l in lines:
    if not l.heading and l.label == label: return l.value
  ""

func has(log: MessageLog; part: string): bool =
  for e in log:
    if part in e.text: return true
  false

proc layerOf(st: AppState; path: string): SurveyLayerId =
  ## The id of the map's layer of the survey file `path`.
  for l in st.survey.layers:
    if l.origin == loSurveyFile and l.path == path: return l.id
  doAssert false, "no layer of " & path

func opens(st: AppState; name: string): int =
  ## How many open jobs `name` had.
  for j in st.jobs.list:
    if j.spec.title == "Open " & name: inc result

proc shownSession(st: AppState): Session =
  let i = st.shownFile(st.findPanel(MainPanel))
  if i >= 0: st.sessions[i] else: nil

proc showIt(st: var AppState; path: string) =
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.sessions.len == 1 and st.sessions[0].path == path and
    st.panel(MainPanel).laidOut), "not shown: " & path

proc jobsIdle(st: AppState): bool =
  for j in st.jobs.list:
    if j.state in {jsQueued, jsRunning}: return false
  true

proc pump(st: var AppState; n = 100) =
  for i in 0 ..< n:
    discard st.drainInbox()
    sleep 10

proc reopen(st: var AppState; path: string; c: OpenChoice; origin = coWindow) =
  st.apply Command(origin: origin, kind: ckReopen, reopenPath: path, openChoice: c)

proc reopenByDialog(st: var AppState; path: string; c: OpenChoice) =
  ## The command the dialog gives for `c` on the file shown.
  let facts = st.shownSession.facts
  st.apply Command(kind: ckReopen, reopenPath: path, openChoice: c,
    reopenHidden: hiddenReopenFields(c.standard, facts.opened, facts.twosMantissas))

proc off(st: AppState; panel: PanelId): set[uint8] =
  st.panel(panel).layers[0].filter.components

proc switchOff(st: var AppState; panel: PanelId; components: set[uint8]) =
  doAssert st.settle(st.panel(panel).laidOut)
  st.apply Command(kind: ckFilter, panel: panel,
    filter: TraceFilter(seismic: true, components: components))
  doAssert st.off(panel) == components and st.settle(st.panel(panel).laidOut), "not switched off"

proc saw(st: var AppState; path: string; changing = false; size = -1'i64) =
  ## What the watch would post of `path` now, or with `size` bytes.
  st.mailbox.post Msg(kind: mkWatched, watched: @[WatchedFile(path: path, exists: true,
    kind: fkSegd, size: if size < 0: getFileSize(path) else: size,
    modified: getLastModificationTime(path), changing: changing)])
  discard st.drainInbox()

proc openIds(st: AppState; name: string): seq[JobId] =
  for j in st.jobs.list:
    if j.spec.title == "Open " & name: result.add j.id

proc postedSince(st: AppState; name: string; known: seq[JobId]): bool =
  ## Whether an open of `name` started after `known` has posted (done, not
  ## yet taken in).
  for j in st.jobs.list:
    if j.spec.title == "Open " & name and j.id notin known and j.state == jsDone:
      return true

proc preparePosted(st: AppState; name: string): bool =
  ## Whether a prepare of `name` has posted (done, not yet taken in).
  for j in st.jobs.list:
    if j.spec.title == "Prepare " & name and j.state == jsDone: return true

proc baseOf(st: AppState; path: string): int =
  ## The first survey-wide id of the open file `path`; -1 when it is not open.
  let want = canonical(path)
  result = -1
  for s in st.sessions:
    if s.path == want: return s.base

proc joined(st: var AppState; path, spsS, spsR, spsX: string) =
  st.showIt(path)
  var files: seq[JoinFile]
  for p in [spsS, spsR, spsX]: files.add JoinFile(path: p, kind: jkSps)
  st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id, joinFiles: files)
  doAssert st.settle(st.joinedOf(st.sessions[0].id) >= 0), "not joined"

func cutShorts(log: MessageLog): int =
  for e in log:
    if "cut short" in e.text: inc result

var
  delayJobEnd: Gate
  hookHeld: Gate

proc delayHook(id: JobId; phase: string; back: bool) {.nimcall, gcsafe, raises: [].} =
  ## Holds the lane after a job's work returns, so a close queued next is
  ## still queued when the new open is shown.
  discard id
  discard phase
  if not back: return
  hookHeld.open()
  var n = 0
  while not delayJobEnd.isOpen and n < 30000:
    sleep 1
    inc n

proc main*() =

  block readingLabels:
    let labels = [reopenWords(roAuto).label, reopenWords(roMapped).label,
      reopenWords(roUnmapped).label]
    doAssert labels == ["Automatic", "Through memory (fastest)",
      "By reads (network or USB drive; the file can be replaced)"], $labels
    doAssert "On Windows, close the file before another is renamed over it." in
      reopenWords(roUnmapped).explain, "the By reads tip does not name the rename"

  block optionsForParseSEG:
    doAssert OpenChoice().isDefault and OpenChoice().usesCache
    let o = openOptions(OpenChoice(), "/c/x.pidx")
    doAssert o.kind == skUnknown and o.verify == vfSampled and not o.twosComplement8015 and
      o.access == faAuto and o.cache == "/c/x.pidx" and o.demuxDir == ""
    let named = openOptions(OpenChoice(standard: scSegd, verifyAll: true, twosComplement: true,
      access: acUnmapped, demuxDir: "/d"), "/c/x.pidx")
    doAssert named.kind == skSegd and named.verify == vfFull and named.twosComplement8015 and
      named.access == faUnmapped and named.demuxDir == "/d"
    doAssert named.cache == "", "a named standard reads the default reading's cache"
    doAssert OpenChoice(access: acMapped).usesCache, "the access changes no index"
    doAssert not OpenChoice(twosComplement: true).usesCache
    doAssert choiceText(OpenChoice()) == "the defaults"
    doAssert choiceWords(OpenChoice(standard: scSeg2, access: acMapped)) ==
      @["read as SEG-2, not detected", "through memory, wherever it lies"]
    doAssert choiceWords(OpenChoice(access: acUnmapped)) == @["by reads, wherever it lies"]
    doAssert choiceMark(OpenChoice(access: acMapped)) == "through memory"
    doAssert choiceMark(OpenChoice(access: acUnmapped)) == "by reads"

  block formatSpecificRows:
    let choice = OpenChoice()
    let withoutFormats = reopenDocs(choice, OpenFacts(), sgNone, "", false)
    for row in withoutFormats:
      doAssert row.id notin ["reopen.twos", "reopen.demux"], "unknown format: " & row.id
    let noFile = reopenDocs(choice, OpenFacts(), sgNone, "", false, "No file is shown")
    for row in noFile:
      doAssert not row.available and row.whyNot == "No file is shown", row.id
    for kind in [skSegd, skSeg2]:
      let facts = OpenFacts(kind: kind, detected: kind)
      var on = false
      for row in reopenDocs(choice, facts, sgNone, "", false, twosMantissas = true):
        doAssert row.id != "reopen.demux", "non-multiplexed file has a folder row"
        if row.id == "reopen.twos": on = true
      doAssert on, "20-bit format is missing the mantissa row"
      for row in reopenDocs(choice, facts, sgNone, "", false):
        doAssert row.id != "reopen.twos", "a different format has the mantissa row"

  block unknownFileHasNoFormatChoices:
    withFixtures fx:
      let path = fx.dir / "unknown.sgy"
      writeFile(path, "Unrecognised test data")
      var st = initAppState()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.log.has("so it was not opened")), "the unknown file was not refused"
      doAssert st.shownSession.isNil, "the unknown file was shown"
      for row in st.reopenDocs:
        doAssert not row.available and row.id notin ["reopen.twos", "reopen.demux"], row.id
      st.shutdown()

  block hiddenChoicesAreRemembered:
    withFixtures fx:
      let path = fx.surveySegy()
      let raw = OpenChoice(twosComplement: true, demuxDir: fx.dir)
      var st = initAppState()
      st.showIt(path)
      let before = st.shownSession.id
      st.apply Command(kind: ckReopen, reopenPath: path, openChoice: raw,
        reopenHidden: {rfTwos, rfDemux})
      doAssert st.settle(not st.shownSession.isNil and st.shownSession.id != before),
        "the file was not reopened"
      let used = st.shownSession.facts.opened.choice
      doAssert not used.twosComplement, "hidden mantissa choice was applied"
      doAssert used.demuxDir.len == 0, "hidden folder was applied"
      doAssert st.reopenChoiceOf(path) == raw, "hidden choices were lost"
      doAssert st.openChoiceOf(path).isDefault, "a later open applies hidden choices"
      st.shutdown()

  block keptChoiceOnTheWayBack:
    # A SEG-2 file with the mantissa option on is named SEG-Y, then detected again.
    withFixtures fx:
      let path = fx.dir / "crossed.seg2"
      writeSeg2(path, 3, alsoSegy = true)
      var st = initAppState()
      st.showIt(path)
      st.reopenByDialog(path, OpenChoice(standard: scSegy, twosComplement: true))
      doAssert st.settle(st.shownSession.facts.opened.kind == skSegy), "not read as SEG-Y"
      doAssert not st.shownSession.facts.opened.choice.twosComplement
      var back = st.reopenChoiceOf(path)
      doAssert back.twosComplement, "the choice was lost"
      back.standard = scDetect
      st.reopenByDialog(path, back)
      doAssert st.settle(st.shownSession.facts.opened.kind == skSeg2), "not read as SEG-2"
      doAssert st.shownSession.facts.opened.choice.twosComplement,
        "the kept choice was dropped on the way back"
      st.shutdown()

  block oneReopenIsEnough:
    # A multiplexed SEG-D file read as SEG-Y takes both SEG-D options with the standard.
    withFixtures fx:
      let path = fx.dir / "crossed.sgd"
      writeMux(path, alsoSegy = true)
      var st = initAppState()
      st.reopen(path, OpenChoice(standard: scSegy))
      doAssert st.settle(not st.shownSession.isNil and st.panel(MainPanel).laidOut)
      doAssert st.shownSession.facts.opened.kind == skSegy, "not read as SEG-Y"
      st.reopenByDialog(path, OpenChoice(standard: scSegd, twosComplement: true,
        demuxDir: fx.dir))
      doAssert st.settle(st.shownSession.facts.opened.kind == skSegd), "not read as SEG-D"
      let opened = st.shownSession.facts.opened
      doAssert opened.demuxed and opened.choice.twosComplement and
        opened.choice.demuxDir == fx.dir, "the options need a second reopen"
      st.shutdown()

  block hiddenChoiceIsPrepared:
    # A file whose only kept choice is hidden opens with the defaults, so it is prepared and
    # shown from there. One whose choice is applied is not.
    withFixtures fx:
      let folder = fx.dir / "next"
      createDir(folder)
      let a = canonical(folder / "a.sgy")
      let b = canonical(folder / "b.sgy")
      copyFile(fx.surveySegy, a)
      copyFile(fx.surveySegy, b)
      var st = initAppState(watchEvery = initDuration(hours = 1))
      st.apply Command(kind: ckBrowse, paths: @[folder])
      doAssert st.settle(not st.fileList.scanning), "the folder was not listed"
      for hidden in [true, false]:
        st.apply Command(kind: ckReopen, reopenPath: b,
          openChoice: OpenChoice(twosComplement: true),
          reopenHidden: (if hidden: {rfTwos, rfDemux} else: {}))
        doAssert st.settle(not st.shownSession.isNil and st.shownSession.path == b and
          st.shownSession.facts.opened.choice.twosComplement != hidden and
          st.panel(MainPanel).laidOut), "b was not opened"
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: a)
        doAssert st.settle(st.sessions.len == 1 and st.sessions[0].path == a and
          st.panel(MainPanel).laidOut), "a was not shown"
        st.apply Command(kind: ckView, panel: MainPanel,
          view: fitAll(st.panel(MainPanel).layout, 800, 600))
        doAssert st.settle(st.tiles(st.findPanel(MainPanel)).len > 0 and
          st.jobs.active.len == 0), "a has no tile"
        st.apply Command(kind: ckPrepare, panel: MainPanel, path: b)
        doAssert st.settle(st.jobs.active.len == 0)
        doAssert st.hasPrepared(b) == hidden, (if hidden: "a hidden choice stops the prepare"
          else: "prepared without the choice it opens with")
        if hidden:
          let before = st.opens("b.sgy")
          st.apply Command(kind: ckShowFile, panel: MainPanel, path: b)
          doAssert st.settle(st.shownSession.path == b and st.panel(MainPanel).laidOut)
          doAssert st.opens("b.sgy") == before, "the prepared file was not used"
      st.shutdown()

  block preparedBeforeAReopen:
    # The next file is prepared with the defaults when a reopen of it starts: the prepared
    # file arrives first and is kept while the reopen opens. Shown again later, the file
    # opens with its choice, not from the prepared one.
    withFixtures fx:
      let folder = fx.dir / "crossing"
      createDir(folder)
      let a = canonical(folder / "a.sgy")
      let b = canonical(folder / "b.sgy")
      copyFile(fx.surveySegy, a)
      copyFile(fx.surveySegy, b)
      var st = initAppState(watchEvery = initDuration(hours = 1))
      st.apply Command(kind: ckBrowse, paths: @[folder])
      doAssert st.settle(not st.fileList.scanning), "the folder was not listed"
      st.showIt(a)
      st.apply Command(kind: ckView, panel: MainPanel,
        view: fitAll(st.panel(MainPanel).layout, 800, 600))
      doAssert st.settle(st.tiles(st.findPanel(MainPanel)).len > 0 and
        st.jobs.active.len == 0), "a has no tile"
      st.apply Command(kind: ckPrepare, panel: MainPanel, path: b)
      doAssert waitUntil(st.preparePosted("b.sgy")), "b was not prepared"
      st.reopen(b, OpenChoice(verifyAll: true))
      doAssert st.settle(not st.shownSession.isNil and st.shownSession.path == b and
        st.panel(MainPanel).laidOut and st.jobs.active.len == 0), "b was not reopened"
      doAssert st.shownSession.facts.opened.choice.verifyAll
      doAssert st.hasPrepared(b), "the prepared file did not outlast the reopen"
      st.showIt(a)
      doAssert st.hasPrepared(b), "the prepared file was dropped before b was shown"
      st.showIt(b)
      doAssert st.shownSession.facts.opened.choice.verifyAll,
        "the file prepared with the defaults was shown in place of its choice"
      st.shutdown()

  block everyHeaderChecked:
    withFixtures fx:
      let path = fx.surveySegy()
      let name = path.extractFilename
      let before = (readFile(path), getLastModificationTime(path))
      let cacheDir = fx.dir / "cache"
      let cache = indexCacheFile(cacheDir, path)
      var st = initAppState(indexCache = cacheDir)
      st.showIt(path)
      st.apply Command(kind: ckGather, panel: MainPanel, gather: 1)
      doAssert st.settle(st.panel(MainPanel).layers[0].source.gather == 1)
      let first = summaryLines(st.shownSession, 1)
      doAssert first.valueOf("Read as") == "SEG-Y, detected", first.valueOf("Read as")
      doAssert first.valueOf("Options").startsWith("the defaults"), first.valueOf("Options")
      let reading = first.valueOf("Reading")
      case st.shownSession.file.access
      of faMapped:
        doAssert reading.startsWith("through memory:") and reading.endsWith("(a local disk)"),
          reading
      of faUnmapped:
        doAssert reading.startsWith("by reads:") and
          reading.endsWith("(not on a disk known to stay)"), reading
      of faAuto:
        doAssert false, "automatic access was not resolved"
      doAssert fileExists(cache), "the first open wrote no cache"
      let cachedAt = getLastModificationTime(cache)
      sleep 20
      st.reopen(path, OpenChoice(standard: scSegy, verifyAll: true))
      doAssert st.settle(not st.shownSession.isNil and
        st.shownSession.facts.opened.choice.verifyAll), "not reopened with every header checked"
      doAssert st.log.has(name & " is opened again: read as SEG-Y, not detected; every " &
        "trace header checked.")
      let s = st.shownSession
      doAssert st.opens(name) == 2, "not the open job: " & $st.opens(name)
      doAssert not s.facts.opened.fromCache, "the index came from the cache"
      doAssert getLastModificationTime(cache) == cachedAt, "the cache was written"
      doAssert st.panel(MainPanel).layers[0].source.gather == 1, "not shown again at record 2"
      let lines = summaryLines(s, 1)
      doAssert lines.valueOf("Read as") == "SEG-Y, as chosen", lines.valueOf("Read as")
      doAssert lines.valueOf("Index") == "made from every trace header (as chosen)",
        lines.valueOf("Index")
      doAssert lines.valueOf("Options") == "read as SEG-Y, not detected; every trace header " &
        "checked", lines.valueOf("Options")
      doAssert lines.valueOf("Traces") == $SurveyTraces
      # Shown again from the file list: the options hold for this run.
      st.apply Command(kind: ckClose, file: s.id)
      doAssert st.settle(st.sessions.len == 0)
      st.showIt(path)
      doAssert st.shownSession.facts.opened.choice.verifyAll, "the options went with the close"
      # The defaults again: the cache the first open wrote is read.
      st.reopen(path, OpenChoice())
      doAssert st.settle(not st.shownSession.isNil and st.opens(name) == 4 and
        st.shownSession.facts.opened.choice.isDefault)
      doAssert st.shownSession.facts.opened.fromCache, "the defaults did not read the cache"
      doAssert (readFile(path), getLastModificationTime(path)) == before, "the file changed"
      st.shutdown()

  block anotherStandardNamed:
    withFixtures fx:
      let path = fx.twoSetSegd()
      let before = (readFile(path), getLastModificationTime(path))
      var st = initAppState()
      st.showIt(path)
      # Named as what it is.
      st.reopen(path, OpenChoice(standard: scSegd))
      doAssert st.settle(not st.shownSession.isNil and
        st.shownSession.facts.opened.choice.standard == scSegd)
      doAssert summaryLines(st.shownSession, 0).valueOf("Read as") == "SEG-D, as chosen"
      # Named SEG-Y, it has no traces: it stays as it was, with the choice it had.
      st.reopen(path, OpenChoice(standard: scSegy))
      doAssert st.settle(st.log.has("failed") and not st.shownSession.isNil and
        st.shownSession.file.kind == skSegd and st.shownSession.len > 0),
        "the failed reopen did not end"
      doAssert st.openChoiceOf(canonical(path)).standard == scSegd, "the failed choice was kept"
      doAssert (readFile(path), getLastModificationTime(path)) == before, "the file changed"
      st.shutdown()

  block autoUnmappedReason:
    # The reason after Automatic's unmapped choice holds on every platform and names no one
    # kind of storage (a share, a FUSE mount, on Windows a disk that can be unplugged, ...).
    doAssert accessWords(faUnmapped, acAuto).endsWith(" (not on a disk known to stay)"),
      "Automatic's unmapped reason: " & accessWords(faUnmapped, acAuto)

  block readUnmapped:
    withFixtures fx:
      let path = fx.surveySegy()
      var st = initAppState()
      st.reopen(path, OpenChoice(access: acUnmapped)) # not open: opened and shown
      doAssert st.settle(not st.shownSession.isNil and st.panel(MainPanel).laidOut),
        "a file not open was not opened"
      let s = st.shownSession
      doAssert s.facts.opened.access == faUnmapped
      doAssert summaryLines(s, 0).valueOf("Reading").startsWith("by reads:") and
        summaryLines(s, 0).valueOf("Reading").endsWith("(as chosen)")
      st.shutdown()

  block agentsWriteNoCopy:
    withFixtures fx:
      let path = fx.surveySegy()
      var st = initAppState()
      st.showIt(path)
      st.reopen(path, OpenChoice(demuxDir: fx.dir), coAgent)
      doAssert st.log.has("Ignored \"reopen\": " & AskingNotBuilt)
      doAssert st.opens(path.extractFilename) == 1
      st.reopen("", OpenChoice())
      doAssert st.log.has("Ignored \"reopen\": no file was named")
      st.shutdown()

  block failedReopenKeepsTheFile:
    withFixtures fx:
      let path = fx.surveySegy()
      var st = initAppState()
      st.showIt(path)
      st.apply Command(kind: ckGather, panel: MainPanel, gather: 1)
      doAssert st.settle(st.panel(MainPanel).layers[0].source.gather == 1)
      let (id, base) = (st.sessions[0].id, st.sessions[0].base)
      st.apply Command(kind: ckSelect, traces: @[base + 3, base + 4], mode: smReplace)
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, edited: @[base + 5],
        on: true)
      let logged = st.log.len
      st.reopen(path, OpenChoice(standard: scSegd))
      doAssert st.settle(st.log.has("stays as it was")), "the failed reopen did not end"
      doAssert st.opens(path.extractFilename) == 2
      doAssert st.sessions.len == 1 and st.sessions[0].id == id, "a failed reopen replaced the file"
      doAssert st.sessions[0].len == SurveyTraces
      doAssert st.panel(MainPanel).layers[0].source.gather == 1, "the record shown was lost"
      doAssert st.selection.selectedCount == 2, "the selection was lost"
      doAssert teKilled in st.editsOf(st.findPanel(MainPanel)).editsOf(5), "the kill was lost"
      doAssert st.openChoiceOf(canonical(path)).isDefault,
        "the failed choice was kept"
      var failures = 0
      var count = 0
      for e in st.log:
        inc count
        if count > logged and e.severity >= sevError and "Reopening" in e.text:
          inc failures
          doAssert "failed" in e.text and "stays as it was" in e.text, e.text
      doAssert failures == 1, "not one message of the failure: " & $failures
      doAssert st.log.len - logged < 8, "a page of messages: " & $(st.log.len - logged)
      # a later open of the file reads it as before
      st.apply Command(kind: ckClose, file: id)
      doAssert st.settle(st.sessions.len == 0)
      st.showIt(path)
      doAssert st.sessions[0].file.kind == skSegy and st.sessions[0].len == SurveyTraces
      st.shutdown()

  block successfulReopenKeepsWhatItCan:
    withFixtures fx:
      let path = fx.surveySegy()
      let sps = fx.surveySps()
      var st = initAppState()
      st.showIt(path)
      st.apply Command(kind: ckGather, panel: MainPanel, gather: 2)
      doAssert st.settle(st.panel(MainPanel).layers[0].source.gather == 2)
      let base = st.sessions[0].base
      var files: seq[JoinFile]
      for p in [sps.s, sps.r, sps.x]: files.add JoinFile(path: p, kind: jkSps)
      st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id, joinFiles: files)
      doAssert st.settle(st.joinedOf(st.sessions[0].id) >= 0), "not joined"
      st.apply Command(kind: ckSelect, traces: @[base + 3, base + 4], mode: smReplace)
      st.apply Command(kind: ckSpectrum, spectrumOf: MainPanel,
        spectrumTraces: @[base + 6, base + 7])
      st.pump(50)
      doAssert st.spectra.len == 2
      # frozen, it keeps its traces (unfrozen it would follow the plot's)
      st.apply Command(kind: ckSpectrumDisplay, spectrum: st.spectra[1].id,
        spectrumShow: st.spectra[1].display, frozen: true)
      st.reopen(path, OpenChoice(verifyAll: true))
      doAssert st.settle(st.sessions.len == 1 and st.sessions[0].facts.opened.choice.verifyAll and
        st.panel(MainPanel).laidOut)
      let s = st.sessions[0]
      doAssert s.base != base, "the file kept its first id"
      doAssert st.selection.selectedCount == 2 and s.base + 3 in st.selection.selected and
        s.base + 4 in st.selection.selected, "the selection was lost"
      doAssert st.panel(MainPanel).layers[0].source.gather == 2, "the record was lost"
      doAssert st.settle(st.joinedOf(s.id) >= 0), "the join was lost"
      doAssert st.spectra[1].traces == @[s.base + 6, s.base + 7],
          "the FFT window kept the old ids: " &
        $st.spectra[1].traces
      doAssert st.log.has("kept the selection")
      st.apply Command(kind: ckSelect, traces: @[s.base + 3], mode: smReplace)
      st.shutdown()

  block anotherTraceCountKeepsTheWindow:
    withFixtures fx:
      let path = fx.surveySegy()
      var st = initAppState()
      st.showIt(path)
      let base = st.sessions[0].base
      let count = st.sessions[0].len
      st.apply Command(kind: ckSelect, traces: @[base + 3], mode: smReplace)
      st.apply Command(kind: ckSpectrum, spectrumOf: MainPanel, spectrumTraces: @[base + 6])
      st.pump(50)
      doAssert st.spectra.len == 2
      # the file grows by a trace (a copy of its last) before it is read again
      var bytes = readFile(path)
      let step = (bytes.len - 3600 - 3200) div count # (one extended text header)
      doAssert 3600 + 3200 + step * count == bytes.len
      # appended, as a recorder does: Windows refuses to cut a file that is mapped (and
      # `writeFile` cuts it first), but lets another program append to it
      var more: File
      doAssert open(more, path, fmAppend)
      more.write(bytes[bytes.len - step ..< bytes.len])
      more.close()
      st.reopen(path, OpenChoice(verifyAll: true))
      doAssert st.settle(st.sessions.len == 1 and st.sessions[0].len == count + 1 and
        st.panel(MainPanel).laidOut), "not reopened"
      doAssert st.selection.selectedCount == 0, "the selection of another file's ids was kept"
      doAssert st.spectra.len == 2, "a changed trace count closed the FFT window"
      doAssert st.settle(not st.spectra[1].waiting and
        st.spectra[1].traces == @[st.sessions[0].base + 3]), "the FFT did not choose again"
      doAssert st.log.has("dropped the selection (it has " & $(count + 1) &
        " traces, it had " & $count & " traces)"), "what was dropped was not said"
      st.shutdown()

  when not defined(windows): # replacing a file with a mapped view requires delete sharing
    type Replacement = enum
      beforeOpen, duringRead, wentAway
    for change in Replacement:
      install()
      defer:
        setFsHook(nil)
        setIoHook(nil)
      withFixtures fx:
        let path = canonical(fx.surveySegy())
        var st = initAppState(watchEvery = initDuration(hours = 1))
        st.showIt(path)
        st.folderWatch.stop()
        let old = st.sessions[0]
        let oldId = old.id
        let oldChannel = old.file.index.keys[0].channel
        st.apply Command(kind: ckSelect, traces: @[old.base], mode: smReplace)
        let replacement = fx.dir / "replacement.sgy"
        let bytes = readFile(path)
        let start = 3600 + 3200 # one extended text header
        let step = (bytes.len - start) div old.len
        let next = start + step
        let rest = next + step
        writeFile(replacement, bytes[0..<start] & bytes[next..<rest] & bytes[start..<next] &
          bytes[rest..^1])
        setLastModificationTime(replacement, old.modified)
        doAssert getFileSize(replacement) == old.size
        case change
        of duringRead:
          fault(path, fkHang, {foMapped})
          st.reopenByDialog(path, OpenChoice(verifyAll: true))
          doAssert waitUntil(hung() > 0), "reopen did not reach the index read"
          moveFile(replacement, path)
          releaseAll()
        of beforeOpen:
          moveFile(replacement, path)
          st.reopenByDialog(path, OpenChoice(verifyAll: true))
        of wentAway:
          st.mailbox.post Msg(kind: mkWatched, watched: @[WatchedFile(path: path, exists: false)])
          discard st.drainInbox()
          st.reopenByDialog(path, OpenChoice(verifyAll: true))
        doAssert st.settle(st.sessions.len == 1 and st.sessions[0].id != oldId and
          st.panel(MainPanel).laidOut), "replacement was not shown"
        if change != wentAway:
          doAssert st.sessions[0].file.index.keys[0].channel != oldChannel, "trace did not change"
        doAssert st.selection.selectedCount == 0, $change & ": selection survived uncertainty"
        doAssert st.log.has("dropped the selection (could not confirm the same traces)"),
          "selection loss was not reported"
        st.shutdown()

  block closedAfterTheOpenPostedStaysClosed:
    # The open job has posted (jsDone) and the inbox has not been drained: closing
    # then does not cancel it. The new session must not undo the close.
    withFixtures fx:
      let path = fx.surveySegy()
      let name = path.extractFilename
      var st = initAppState()
      st.showIt(path)
      let id = st.sessions[0].id
      let known = st.openIds(name)
      st.reopen(path, OpenChoice(verifyAll: true))
      doAssert waitUntil(st.postedSince(name, known)), "the reopen did not post"
      st.apply Command(kind: ckClose, file: id)
      doAssert st.sessions.len == 0, "the close did not take the file out"
      doAssert st.settle(st.sessions.len == 0), "a closed file came back"
      doAssert st.sessions.len == 0, "a closed file came back"
      doAssert st.openChoiceOf(canonical(path)).isDefault, "the untried choice was kept"
      st.shutdown()

  block supersededReopenKeepsNoChoice:
    # SEG-D, then SEG-2 at once, on a SEG-Y: both fail. The first's untried
    # choice must not become what a later open uses.
    withFixtures fx:
      let path = fx.surveySegy()
      var st = initAppState()
      st.showIt(path)
      st.reopen(path, OpenChoice(standard: scSegd))
      st.reopen(path, OpenChoice(standard: scSeg2))
      doAssert st.settle(st.log.has("stays as it was") and st.jobsIdle and
        st.sessions.len == 1 and st.sessions[0].file.kind == skSegy and
        st.sessions[0].len == SurveyTraces), "the failed reopens did not end"
      doAssert st.openChoiceOf(canonical(path)).isDefault, "the untried choice was kept"
      st.apply Command(kind: ckClose, file: st.sessions[0].id)
      doAssert st.settle(st.sessions.len == 0)
      st.showIt(path)
      doAssert st.sessions[0].file.kind == skSegy and st.sessions[0].facts.opened.choice.isDefault,
        "a later open used a choice that was never in force"
      st.shutdown()

  block closeMidReopenKeepsNoChoice:
    # The open is held in its read, then the file is closed: the choice asked
    # for was never in force.
    install()
    withFixtures fx:
      let path = fx.surveySegy()
      var st = initAppState()
      st.showIt(path)
      let id = st.sessions[0].id
      fault(path, fkHang, {foMapped})
      st.reopen(path, OpenChoice(standard: scSegd, verifyAll: true))
      doAssert waitUntil(hung() > 0), "the reopen was not held in its read"
      st.apply Command(kind: ckClose, file: id)
      releaseAll()
      doAssert st.settle(st.sessions.len == 0), "the file came back"
      doAssert st.openChoiceOf(canonical(path)).isDefault, "the untried choice was kept"
      st.shutdown()
    releaseAll()

  block unfrozenWindowFollowsTheNewFile:
    # Not frozen, the plot of `a`'s traces follows the plot to `b`, and `a`,
    # which nothing shows or uses any more, is closed.
    withFixtures fx:
      let a = fx.surveySegy()
      let b = fx.dir / "other.sgy"
      copyFile(a, b)
      var st = initAppState()
      st.showIt(a)
      st.apply Command(kind: ckOpenPlot, plotView: avCorrelation,
        plotTraces: @[st.sessions[0].base + 3, st.sessions[0].base + 4])
      doAssert st.plots.len == 1, "the correlation window was not opened"
      st.apply Command(kind: ckOpen, paths: @[b])
      doAssert st.settle(st.sessions.len == 1 and st.baseOf(b) >= 0 and
        st.plots[0].file == "other.sgy"), "the window did not follow to the new file"
      doAssert st.baseOf(a) < 0, "the file followed away from was kept open"
      st.shutdown()

  block anotherFilesSelectionStays:
    # Traces selected in the other file, and a point selected on the map, are
    # not the reopened file's: they stay. A selected point of a survey layer on
    # the map stays through the reopen; a point of a layer removed before it
    # does not come back. Seen to fail: with the selection's points cleared at
    # the reopen, "the map's selected points were dropped".
    withFixtures fx:
      let a = fx.surveySegy()
      let b = fx.dir / "other.sgy"
      copyFile(a, b)
      var st = initAppState()
      st.showIt(a)
      st.apply Command(kind: ckOpen, paths: @[b])
      doAssert st.settle(st.sessions.len == 2), "the second file did not open"
      let (baseA, baseB) = (st.baseOf(a), st.baseOf(b))
      doAssert baseB >= 0 and baseB != baseA
      # a frozen window of the other file keeps it open when this one is shown again
      st.apply Command(kind: ckOpenPlot, plotView: avEnvelope, plotTraces: @[baseB + 1])
      doAssert st.plots.len == 1, "the other file's window was not opened"
      st.apply Command(kind: ckPlotDisplay, plot: st.plots[0].id, plotParams: st.plots[0].params,
        plotFrozen: true)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: a)
      doAssert st.settle(st.sessions.len == 2 and st.baseOf(a) == baseA)
      let sps = fx.mapSps()
      st.apply Command(kind: ckLoadSurvey, paths: @[sps.s, sps.r])
      doAssert st.settle(st.jobs.active.len == 0 and st.survey.layers.len >= 2),
        "the survey did not load"
      let sourceLayer = st.layerOf(canonical(sps.s))
      let receiverLayer = st.layerOf(canonical(sps.r))
      st.apply Command(kind: ckSelect, traces: @[baseA + 3], mode: smReplace)
      st.apply Command(kind: ckSelect, traces: @[baseB + 5, baseB + 6], mode: smAdd)
      let point = PointRef(layer: sourceLayer, role: prSource, point: 3)
      let gone = PointRef(layer: receiverLayer, role: prReceiver, point: 3)
      st.apply Command(kind: ckSelectPoints, points: @[point, gone], pointMode: smAdd)
      doAssert st.selection.selectedCount == 3 and st.selection.points == @[point, gone]
      st.apply Command(kind: ckUnloadSurvey, layer: receiverLayer)
      doAssert st.settle(st.survey.find(receiverLayer) < 0), "the layer was not removed"
      st.reopen(a, OpenChoice(verifyAll: true))
      doAssert st.settle(st.baseOf(a) != baseA and st.sessions.len == 2),
        "the file was not opened again"
      let newA = st.baseOf(a)
      doAssert newA + 3 in st.selection.selected, "the reopened file's trace was not kept"
      doAssert baseB + 5 in st.selection.selected and baseB + 6 in st.selection.selected,
        "traces selected in the other file were dropped"
      doAssert st.selection.points == @[point], "the map's selected points were dropped"
      st.shutdown()

  block changedDuringReopenStaysOpen:
    # The open is held in its read when the watch says the file changed: the
    # close that shows it again must not cancel that open and then attach to
    # the cancelled one. The file ends open, with the choice asked for.
    install()
    withFixtures fx:
      let path = fx.surveySegy()
      var st = initAppState()
      st.showIt(path)
      let size = st.sessions[0].size
      fault(path, fkHang, {foMapped})
      st.reopen(path, OpenChoice(verifyAll: true))
      doAssert waitUntil(hung() > 0), "the reopen was not held in its read"
      st.mailbox.post Msg(kind: mkWatched, watched: @[WatchedFile(path: canonical(path),
        exists: true, kind: fkSegy, size: size + 1, modified: getTime(), changing: false)])
      discard st.drainInbox()
      releaseAll()
      doAssert st.settle(st.sessions.len == 1 and st.sessions[0].path == canonical(path) and
        st.sessions[0].facts.opened.choice.verifyAll), "the file was gone after it changed"
      st.shutdown()
    releaseAll()

  block carriedJoinIsKeptWhenItSucceeds:
    withFixtures fx:
      let path = fx.surveySegy()
      let sps = fx.surveySps()
      var st = initAppState()
      st.joined(path, sps.s, sps.r, sps.x)
      st.reopen(path, OpenChoice(verifyAll: true))
      doAssert st.settle(st.log.has("matching the survey again")), "the match was not said to start"
      doAssert not st.log.has("kept the survey join"), "said kept before the match"
      doAssert st.settle(st.sessions.len == 1 and st.joinedOf(st.sessions[0].id) >= 0 and
        st.log.has("kept the survey join")), "a join that succeeded was not said kept"
      st.shutdown()

  block carriedJoinIsDroppedWhenItFails:
    withFixtures fx:
      let path = fx.surveySegy()
      let sps = fx.surveySps()
      var st = initAppState()
      st.joined(path, sps.s, sps.r, sps.x)
      removeFile(sps.x) # gone when the match runs again
      st.reopen(path, OpenChoice(verifyAll: true))
      doAssert st.settle(st.log.has("matching the survey again"))
      doAssert not st.log.has("kept the survey join"), "said kept before the match"
      doAssert st.settle(st.sessions.len == 1 and st.log.has(path.extractFilename &
        " dropped the survey join: the match failed:")), "a join that failed was not said dropped"
      doAssert st.joinedOf(st.sessions[0].id) < 0, "a failed join was kept"
      doAssert not st.log.has("is as it was"), "a dropped join was said to leave the file as it was"
      doAssert not st.log.has("The survey match"), "the drop was said again in the words"
      doAssert not st.log.has("Import the survey for"), "the failed import was said again"
      var drops = 0
      for e in st.log:
        if "dropped the survey join" in e.text: inc drops
      doAssert drops == 1, "the drop was said " & $drops & " times"
      st.shutdown()

  block componentsOffAreKept:
    ## A reopen the user asks for, and a file changed on disk, leave each
    ## panel its own components off; the user's reopen keeps the selection too.
    withFixtures fx:
      let path = canonical(fx.threeComponentSegd())
      var st = initAppState(watchEvery = initDuration(hours = 1))
      let second = st.addPanel()
      st.showIt(path)
      st.folderWatch.stop() # the looks below are the test's, not the watch thread's
      st.apply Command(kind: ckShowFile, panel: second, path: path)
      doAssert st.settle(st.panel(second).laidOut)
      st.switchOff(MainPanel, {2'u8})
      st.switchOff(second, {1'u8, 3'u8})
      discard st.addPanel() # empty: it has no components to keep
      st.apply Command(kind: ckSelect, traces: @[st.sessions[0].base + 3], mode: smReplace)
      st.reopen(path, OpenChoice(verifyAll: true))
      doAssert st.settle(st.sessions.len == 1 and st.sessions[0].facts.opened.choice.verifyAll and
        st.panel(MainPanel).laidOut and st.panel(second).laidOut and st.jobsIdle), "not reopened"
      doAssert st.off(MainPanel) == {2'u8}, "reopen: the first panel lost its components"
      doAssert st.off(second) == {1'u8, 3'u8}, "reopen: the other panel lost its components"
      doAssert st.selection.selectedCount == 1 and
        st.sessions[0].base + 3 in st.selection.selected, "the selection was lost"
      # the traces read are the filtered ones: two components of three, and one
      doAssert st.settle(st.panel(MainPanel).shown.len > 0 and st.panel(second).shown.len > 0)
      doAssert st.panel(MainPanel).shown.len == 2 * st.panel(second).shown.len,
        "read unfiltered: " & $st.panel(MainPanel).shown.len & ", " &
          $st.panel(second).shown.len
      let id = st.sessions[0].id
      setLastModificationTime(path, getTime() + initDuration(seconds = 30))
      st.saw(path)
      doAssert st.settle(st.sessions.len == 1 and st.sessions[0].id != id and
        st.panel(MainPanel).laidOut and st.panel(second).laidOut and st.jobsIdle), "not read again"
      doAssert st.off(MainPanel) == {2'u8}, "disk: the first panel lost its components"
      doAssert st.off(second) == {1'u8, 3'u8}, "disk: the other panel lost its components"
      doAssert st.selection.selectedCount == 0 and
        st.log.has("dropped the selection while reopening"), "disk: selection loss was not reported"
      # another file of the same folder starts with every component on
      let other = canonical(fx.dir / "other.sgd")
      copyFile(path, other)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: other)
      doAssert st.settle(st.sessions.len == 2 and st.panel(MainPanel).laidOut)
      doAssert st.off(MainPanel) == {}, "another file inherited the components"
      st.shutdown()

  block anotherFileChosenWhileWaiting:
    withFixtures fx:
      let path = canonical(fx.threeComponentSegd())
      let other = canonical(fx.dir / "other.sgd")
      copyFile(path, other)
      var st = initAppState(watchEvery = initDuration(hours = 1))
      st.showIt(path)
      st.folderWatch.stop()
      st.switchOff(MainPanel, {2'u8})
      st.saw(path, changing = true, size = 1) # let go of, waiting for the file
      doAssert st.settle(st.sessions.len == 0)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: other)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      doAssert st.off(MainPanel) == {}, "another file inherited the components"
      st.shutdown()

  block emptyPanelWaitsToo:
    ## A panel that asked for the file while it was still changing showed
    ## nothing yet: it has no components to keep.
    withFixtures fx:
      let path = canonical(fx.threeComponentSegd())
      var st = initAppState(watchEvery = initDuration(hours = 1))
      st.showIt(path)
      st.folderWatch.stop()
      st.switchOff(MainPanel, {2'u8})
      st.saw(path, changing = true, size = 1)
      doAssert st.settle(st.sessions.len == 0)
      let second = st.addPanel()
      st.apply Command(kind: ckShowFile, panel: second, path: path)
      st.saw(path, changing = true) # changes again: that panel waits as well
      st.saw(path)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and
        st.panel(second).laidOut), "not read again"
      doAssert st.off(MainPanel) == {2'u8} and st.off(second) == {}
      st.shutdown()

  block joiningPanelStartsUnfiltered:
    # The second panel's own open, asked for at the ckShowFile below, is held
    # in its read until the retry is asked: a small file would otherwise post
    # first, and the retry would say nothing.
    install()
    defer: releaseAll()
    withFixtures fx:
      let path = canonical(fx.threeComponentSegd())
      let other = canonical(fx.dir / "other.sgd")
      copyFile(path, other)
      var st = initAppState(watchEvery = initDuration(hours = 1))
      let second = st.addPanel()
      st.showIt(path)
      st.folderWatch.stop()
      st.apply Command(kind: ckShowFile, panel: second, path: other)
      st.switchOff(MainPanel, {2'u8})
      st.switchOff(second, {1'u8})
      st.saw(path, changing = true, size = 1)
      doAssert st.settle(st.sessions.len == 1 and st.sessions[0].path == other)
      fault(path, fkHang, {foMapped})
      st.apply Command(kind: ckShowFile, panel: second, path: path)
      st.saw(path, changing = true)
      let waitingGen = st.panel(MainPanel).sourceGen
      st.saw(path)
      doAssert waitUntil(hung() > 0), "the joining panel's open was not held in its read"
      doAssert st.panel(MainPanel).sourceGen == waitingGen, "filter restored before the file opened"
      st.apply Command(kind: ckRetry, panel: second)
      doAssert st.log.has("Opening " & path.extractFilename & " again."), "did not retry"
      releaseAll()
      doAssert st.settle(st.panel(MainPanel).laidOut and st.panel(second).laidOut and
        st.jobsIdle), "not read again"
      doAssert st.off(MainPanel) == {2'u8}, "the returning panel lost its filter on retry"
      doAssert st.off(second) == {}, "the joining panel carried another file's filter"
      st.shutdown()

  block eachPanelKeepsItsRecord:
    withFixtures fx:
      let path = fx.surveySegy()
      var st = initAppState()
      let second = st.addPanel()
      st.showIt(path)
      st.apply Command(kind: ckGather, panel: MainPanel, gather: 2)
      doAssert st.settle(st.panel(MainPanel).layers[0].source.gather == 2)
      st.apply Command(kind: ckShowFile, panel: second, path: path)
      doAssert st.settle(st.panel(second).layers[0].source.gather == 0)
      st.apply Command(kind: ckGather, panel: second, gather: 1)
      doAssert st.settle(st.panel(second).layers[0].source.gather == 1)
      st.reopen(path, OpenChoice(verifyAll: true))
      doAssert st.settle(st.sessions.len == 1 and st.sessions[0].facts.opened.choice.verifyAll and
        st.panel(MainPanel).laidOut and st.panel(second).laidOut), "not reopened"
      doAssert st.panel(MainPanel).layers[0].source.gather == 2, "the first panel lost its record"
      doAssert st.panel(second).layers[0].source.gather == 1,
        "the other panel came back at the first record"
      st.shutdown()

  when not defined(windows):
    # Windows refuses to cut a file that has a mapped view (error 1224): the file this test
    # cuts cannot be cut there.
    block cutDuringKeptReopenIsReadOnce:
      # The open is held after it has read the file's time, the file is cut, and
      # the watch sees it. The kept open comes back with the size the file has now, so
      # the watch's next look must not say that session was cut short. Its time is from
      # before the cut, so the file is opened once more, and never a second time.
      install()
      withFixtures fx:
        let path = fx.surveySegy()
        let name = path.extractFilename
        var st = initAppState(watchEvery = initDuration(hours = 1))
        st.showIt(path)
        let before = st.sessions[0].len
        st.folderWatch.stop() # the looks below are the test's, not the watch thread's
        fault(path, fkHang, {foMapped})
        st.reopen(path, OpenChoice(verifyAll: true))
        doAssert waitUntil(hung() > 0), "the reopen was not held after it read the time"
        let whole = readFile(path)
        writeFile(path, whole[0 ..< whole.len div 2])
        let nowSize = getFileSize(path)
        let nowTime = getLastModificationTime(path)
        proc postWatch() =
          st.mailbox.post Msg(kind: mkWatched, watched: @[WatchedFile(path: canonical(path),
            exists: true, kind: fkSegy, size: nowSize, modified: nowTime, changing: false)])
        postWatch()
        discard st.drainInbox()
        releaseAll()
        doAssert st.settle(st.sessions.len == 1 and st.sessions[0].facts.opened.choice.verifyAll and
          st.sessions[0].len > 0 and st.sessions[0].len < before), "the reopen did not come back"
        let cuts = st.log.cutShorts
        let opens = st.opens(name)
        postWatch() # the look once the new session is open
        discard st.drainInbox()
        doAssert st.log.cutShorts == cuts, "said cut short again (" & $st.log.cutShorts & ")"
        doAssert st.settle(st.opens(name) == opens + 1 and st.sessions.len == 1 and
          st.sessions[0].size == nowSize and st.sessions[0].modified == nowTime),
          "not opened once more, as the file is now"
        for _ in 1 .. 3:
          postWatch()
          doAssert st.settle(st.jobs.active.len == 0)
        doAssert st.opens(name) == opens + 1, "opened again (" & $st.opens(name) & ")"
        doAssert st.log.cutShorts == cuts, "said cut short again (" & $st.log.cutShorts & ")"
        doAssert st.sessions[0].facts.opened.choice.verifyAll
        st.shutdown()
      releaseAll()

  block shownOnceTheCloseEnds:
    # The open's lane is held after the reopen posts, so the close of the open
    # it replaces is still queued when the new one is shown: the panel cannot
    # take the file, and must be shown once that close ends.
    withFixtures fx:
      let path = fx.surveySegy()
      var st = initAppState()
      st.showIt(path)
      doAssert st.settle(st.jobsIdle), "a job was still running"
      delayJobEnd.close()
      hookHeld.close()
      setJobHook(delayHook)
      try:
        st.reopen(path, OpenChoice(verifyAll: true))
        doAssert waitUntil(hookHeld.isOpen), "the reopen did not finish its work"
        discard st.drainInbox() # taken in while the lane is held in the hook
        doAssert not st.log.has("is busy"), "the old file's close warned that it was busy"
        doAssert not st.panel(MainPanel).laidOut, "shown while the close still had the file"
        delayJobEnd.open()
        doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and
          st.sessions[0].facts.opened.choice.verifyAll), "not shown once the close ended"
      finally:
        delayJobEnd.open()
        setJobHook(nil)
      st.shutdown()

  block carriedJoinIsDroppedWhenNothingMatches:
    # The survey's S and R lines are rewritten (x100) before the reopen. The
    # relation file still fills the stations the headers lack, which counts as
    # a key change, but no seismic trace is in the station lists: the join is
    # dropped, and no trace keeps a survey station.
    withFixtures fx:
      let path = fx.surveySegy()
      let name = path.extractFilename
      let sps = fx.surveySps()
      var st = initAppState()
      st.joined(path, sps.s, sps.r, sps.x)
      proc scaleLines(p: string) =
        var f = readSps(p)
        for pt in f.points.mitems: pt.line = pt.line * 100
        let wrote = writeSps(f, p)
        doAssert wrote.len == 0, $wrote
      scaleLines(sps.s)
      scaleLines(sps.r)
      st.reopen(path, OpenChoice(verifyAll: true))
      let dropped = name & " dropped the survey join: the survey matches none of its traces."
      doAssert st.settle(st.sessions.len == 1 and st.log.has(dropped)),
        "a join that matched nothing was not said dropped"
      doAssert not st.log.has("kept the survey join"), "a join that matched nothing was said kept"
      var drops = 0
      for e in st.log:
        if "dropped the survey join" in e.text: inc drops
      doAssert drops == 1, "the drop was said " & $drops & " times"
      doAssert st.joinedOf(st.sessions[0].id) < 0, "a join that matched nothing was kept"
      let keys = st.sessions[0].file.traceKeys([0, 10, 40, 71])
      for k in keys:
        doAssert k.srcLine.isNaN and k.rcvLine.isNaN, "a trace kept a survey station"
      st.shutdown()

  block carriedJoinIsDroppedWhenCancelled:
    # The rematch reads a survey file of a million receivers, which takes a
    # second or two: the import is cancelled while it reads. The drop line names
    # the cancel once, and the import's own "was cancelled" line is not said.
    withFixtures fx:
      let path = fx.surveySegy()
      let name = path.extractFilename
      let sps = fx.surveySps()
      let own = (s: fx.dir / "cancelled.s", r: fx.dir / "cancelled.r", x: fx.dir / "cancelled.x")
      copyFile(sps.s, own.s)
      copyFile(sps.r, own.r)
      copyFile(sps.x, own.x)
      var st = initAppState()
      st.joined(path, own.s, own.r, own.x)
      copyFile(fx.bigSps(1000, 1000), own.r) # what the rematch reads
      st.reopen(path, OpenChoice(verifyAll: true))
      doAssert st.settle(st.joinUnderWay.job != NoJob and st.joinUnderWay.step == jpReading),
        "the rematch was not reading"
      st.apply Command(kind: ckCancelJob, job: st.joinUnderWay.job)
      let dropped = name & " dropped the survey join: the match was cancelled."
      doAssert st.settle(st.joinUnderWay.job == NoJob and st.log.has(dropped)),
        "a cancelled carried join was not said dropped"
      doAssert not st.log.has("Import the survey for"), "the cancelled import was said again"
      var drops = 0
      for e in st.log:
        if "dropped the survey join" in e.text: inc drops
      doAssert drops == 1, "the drop was said " & $drops & " times"
      doAssert st.joinedOf(st.sessions[0].id) < 0, "a cancelled join was kept"
      st.shutdown()

when isMainModule:
  main()
