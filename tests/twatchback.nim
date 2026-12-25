## A file that goes from the disk, or is emptied, and comes back: it is read
## again whatever its size and time say, and shown again where it was shown.
## What the windows draw is compared with a fresh open of the file, sample
## for sample (an FFT window that follows the plot, one that is frozen).
##
## - Removed and put back, also before the watch has looked at it, and in a folder
##   that went and came back, each with other samples and the size and time it had;
##   also while its open runs, with a reopen with options under way, and prepared
##   unseen; a signature file; its index cache and its correlated copy are made anew.
##   One gone every few looks is read at each return.
## - Given another time and then its own again while an open holds it; replaced by a
##   file with another time between the map and the end of an open, its first or
##   one that shows it again: opened once more, never twice.
## - Left alone while nothing happens to it (60 looks), when it changed just before
##   its open and the watch says so during it, and while it is written without a
##   pause: opened once more when that has ended.
## - Left empty for many looks of the watch, twice: nothing is tried in a loop,
##   Messages says it once each time, and both windows that showed the file
##   have it back at their records. A correlated copy is correlated again.
## - Not shown again once the user showed another file there (chosen, or open
##   already), cancelled the open or closed the correlated copy.
##
## Seen to fail, each with one thing taken out:
## - in `onDisk`, a file that is gone not marked unread: "removed: the file was not
##   read again";
## - in `adoptOpened`, the looks made during the open not asked: "removed, optioned:
##   the FFT shows the old samples"; every one taken for a change, "changed before
##   the open: read again"; in `onDisk`, those that found no file not kept, "not seen
##   gone", or those that found one, "not seen changed";
## - in `openIndex`, the time taken after the open: "first open: the FFT shows the
##   old samples";
## - in `onDisk`, a file opened again though it is changing: "written on: opened"
##   that many times;
## - the wait dropped before the open (as before): "the plot no longer waits";
## - in `onDisk` and `adoptOpened`: any changing report taken for a change, "read
##   again with nothing changed"; the watch not asked to look again after an open,
##   "optioned: old samples: the FFT shows the old samples"; the other windows not
##   shown the file, "a window lost its file"; the correlated copy taken for one of
##   the new file, "still the one of the old file";
## - in `waitAgain`: the open under way not dropped, "failed late: not shown"; what it
##   was to show not waited for, "a window did not get the file"; the watch's first
##   look at a file taken for a change, "a first look ended the open";
## - the wait not ended by `show`, "the file came back over the one shown"; by a
##   cancel, "opened again after the cancel"; by closing the copy, "came back after
##   it was closed"; the copy closed with its panel's layer, "not correlated again";
## - the failure said each time, "said 2 times"; an open under way not told by
##   `reopening`, "the open under way is not told";
## - in `reopenWith`, the index not renewed: "reopened while shown: the old index
##   was used";
## - the prepared file kept, its prepare job left to run, or its late result taken,
##   "prepared: shown as it was, then read again"; the index cache read, "the old
##   index was used";
## - in the watch: an open file not reported while its folder is away, "folder away:
##   not said gone", or not as changed when back, "not read again"; one gone before
##   its first look not reported, "at once: not said gone"; one of no known
##   kind not reported, "the open file was not reported", "its replacement was not
##   reported"; the open files not reported after a new listing, "a new listing
##   forgot the open file".
##
## Not on Windows: a file that is open mapped cannot be removed, emptied or
##   replaced there.

import std/[assertions, atomics, importutils, locks, options, os, sequtils, strutils, tables, times]
import viewSEG/core/[appstate, jobs, references, watch]
import viewSEG/core/state {.all.}
from viewSEG/core/flows/base import show, watchOpen
from viewSEG/remote/stateparts import pictureOf
from viewSEG/remote/toolargs import Frontend
import utils/[faultyfs, fixtures, sigfiles, waiting]

privateAccess(AppState)
privateAccess(Pending)
privateAccess(Reopen)

const
  Look = initDuration(milliseconds = 40) ## the watch's pause in these tests
  FirstTrace = 3600 + 3200               ## in the fixtures: after their one more text header
  HeaderBytes = 480                      ## of a trace, its extension included
  AfterMap = {foHeaders}
    ## where an open is held: it has mapped the file, and has its headers to read
let Stamp = fromUnix(1_700_000_000) ## the time every version of a file has

type Return = enum
  reRemoved = "removed"
  reAtOnce = "at once" ## removed before the watch has looked at the open file
  reFolderAway = "folder away"

func jobsIdle(st: AppState): bool =
  not st.jobs.list.anyIt(it.state in {jsQueued, jsRunning})

func said(st: AppState; part: string): int =
  ## How many messages hold `part`.
  for e in st.log:
    if part in e.text: inc result

func opens(st: AppState; path: string): int =
  for j in st.jobs.list:
    if j.spec.title == "Open " & path.extractFilename: inc result

func falseSaid(st: AppState): int =
  st.said("is being changed by another program") + st.said("put back or written again")

proc looks(st: var AppState; n = 8) =
  ## Goes on until the watch may have looked `n` times.
  let until = getTime() + Look * n
  while getTime() < until:
    discard st.drainInbox()
    sleep 5

proc put(path, bytes: string; stamp = Stamp) =
  ## Puts a file of `bytes` at `path` in one step, with the time `stamp`.
  let aside = path.parentDir.parentDir / "aside.tmp"
  writeFile(aside, bytes)
  setLastModificationTime(aside, stamp)
  moveFile(aside, path)

proc takeAway(st: var AppState; path: string) =
  ## Removes `path`, open or being opened, and waits until a look has missed it.
  removeFile(path)
  doAssert st.settle(dmGone in st.onDiskSaid.getOrDefault(path) or
    st.opening.anyIt(it.path == path and it.looks.anyIt(it.size == -1))), "not seen gone"

func blanked(whole: string): string =
  ## `whole`, a `spectrumSegy`, with every trace but the first zeroed.
  result = whole
  const size = HeaderBytes + SpectrumSamples * 4
  doAssert whole.len == FirstTrace + SpectrumTraces * size
  for t in 1 ..< SpectrumTraces:
    for i in HeaderBytes ..< size: result[FirstTrace + t * size + i] = '\0'

proc prepare(fx: Fixtures; name: string): string =
  ## `spectrumSegy` alone in the folder `name`, with the time `Stamp`.
  createDir(fx.dir / name)
  result = canonical(fx.dir / name / "shot.sgy")
  put(result, readFile(fx.spectrumSegy))

proc showIt(st: var AppState; path: string; panel = MainPanel) =
  st.apply Command(kind: ckShowFile, panel: panel, path: path)
  doAssert st.settle(st.shownFile(st.findPanel(panel)) >= 0 and
    st.sessions[st.shownFile(st.findPanel(panel))].path == path and st.panel(panel).laidOut),
    "not shown: " & path

func shows(st: AppState; path: string; panel = MainPanel): bool =
  let i = st.shownFile(st.findPanel(panel))
  i >= 0 and st.sessions[i].path == path and st.panel(panel).laidOut

proc fft(st: var AppState; frozen = false): int =
  ## An FFT window of all traces of the file shown; its id.
  let s = st.sessions[st.shownFile(0)]
  st.apply Command(kind: ckSpectrum, spectrumOf: MainPanel,
    spectrumTraces: toSeq(s.base ..< s.base + s.len))
  let w = st.spectra.high
  result = st.spectra[w].id
  doAssert st.settle(not st.spectra[w].waiting and st.spectra[w].spectrum.raw.len > 0)
  if frozen:
    st.apply Command(kind: ckSpectrumDisplay, spectrum: result,
      spectrumShow: st.spectra[w].display, frozen: true)

func curve(st: AppState; id: int): seq[float64] = st.spectra[st.findSpectrum(id)].spectrum.raw

proc freshCurve(path: string): seq[float64] =
  ## What an FFT of `path` is when the file is opened for the first time.
  var st = initAppState(watchEvery = initDuration(hours = 1))
  st.showIt(path)
  result = st.curve(st.fft())
  discard st.shutdown()

proc drawsFresh(st: var AppState; path: string; id: int; what: string) =
  ## The plot shows `path`, and FFT window `id` what a fresh open of it gives.
  doAssert st.settle(st.shows(path) and st.jobsIdle), what & ": not shown"
  let fresh = freshCurve(path)
  let w = st.findSpectrum(id)
  doAssert waitUntil((discard st.drainInbox(); not st.spectra[w].waiting and
    st.curve(id) == fresh), initDuration(seconds = 5)), what & ": the FFT shows the old samples"

proc comesBack(fx: Fixtures; how: Return) =
  ## The file goes and comes back with other samples and the size and time it had.
  let path = fx.prepare("back " & $ord(how))
  let dir = path.parentDir
  let whole = readFile(path)
  var st = initAppState(watchEvery = Look)
  if how == reFolderAway:
    st.apply Command(kind: ckBrowse, paths: @[dir], showFirst: true)
    doAssert st.settle(st.shows(path) and not st.fileList.scanning)
  else: st.showIt(path)
  let following = st.fft()
  let frozen = st.fft(frozen = true)
  let old = st.curve(frozen)
  let id = st.sessions[0].id
  if how != reAtOnce: st.looks()
  doAssert st.sessions[0].id == id, $how & ": read again with nothing changed"
  case how
  of reRemoved, reAtOnce:
    if how == reAtOnce: # another watch, which has seen nothing yet
      st.folderWatch.stop()
      discard st.drainInbox()
      st.watch = FolderWatch()
    removeFile(path)
    if how == reAtOnce: st.watchOpen()
    doAssert st.settle(st.said("was removed or renamed") == 1), $how & ": not said gone"
    doAssert st.shows(path) and st.curve(following) == old, $how & ": the plot went with the file"
    put(path, blanked(whole))
  of reFolderAway:
    moveDir(dir, dir & " away")
    doAssert st.settle(st.said("was removed or renamed") == 1), $how & ": not said gone"
    doAssert st.fileList.entries.len == 1, $how & ": the list lost its rows"
    writeFile(dir & " away" / "shot.sgy", blanked(whole))
    setLastModificationTime(dir & " away" / "shot.sgy", Stamp)
    moveDir(dir & " away", dir)
  doAssert getFileSize(path) == whole.len and getLastModificationTime(path) == Stamp
  doAssert st.settle(st.sessions.len == 1 and st.sessions[0].id != id),
    $how & ": the file was not read again"
  st.drawsFresh(path, following, $how)
  doAssert st.curve(following) != old
  doAssert st.curve(frozen) == old, $how & ": the frozen window changed"
  let now = st.sessions[0].id
  st.looks()
  doAssert st.sessions[0].id == now, $how & ": read again and again"
  doAssert st.said("put back or written again") == 1
  discard st.shutdown()

proc emptiedTwice(fx: Fixtures) =
  ## The file is empty for many looks, changes and is still no file, and is whole again.
  let path = fx.prepare("empty")
  let whole = readFile(path)
  var st = initAppState(watchEvery = Look)
  st.showIt(path)
  let following = st.fft()
  var texts = [whole, blanked(whole)]
  for turn in 1 .. 2:
    let old = st.curve(following)
    writeFile(path, "")
    doAssert st.settle(st.brokenOnDisk(path) and st.jobsIdle), "the empty file was not tried"
    let tried = st.opens(path)
    st.looks()
    doAssert st.opens(path) == tried, "tried again with nothing changed"
    doAssert st.reopening(MainPanel) == (path, true), "the plot no longer waits"
    doAssert st.pictureOf(0, Frontend()) == "its file cannot be opened until it changes again"
    doAssert st.curve(following) == old, "the FFT was emptied"
    let errors = st.log.toSeq.countIt(it.severity == sevError)
    writeFile(path, "no seismic file")
    doAssert st.settle(st.opens(path) > tried and st.jobsIdle), "not tried once it had changed"
    let after = st.log.toSeq.countIt(it.severity == sevError)
    doAssert after == errors, "said " & $(after - errors + 1) & " times"
    put(path, texts[turn - 1])
    st.drawsFresh(path, following, "not shown once whole, turn " & $turn)
    doAssert not st.brokenOnDisk(path) and st.reopens.len == 0
  discard st.shutdown()

proc bothWindows(fx: Fixtures) =
  ## Two windows show the file, each its own record.
  createDir(fx.dir / "two")
  let path = canonical(fx.dir / "two" / "survey.sgy")
  let whole = readFile(fx.surveySegy)
  put(path, whole)
  var st = initAppState(watchEvery = Look)
  let second = st.addPanel()
  st.showIt(path)
  st.showIt(path, second)
  st.apply Command(kind: ckGather, panel: MainPanel, gather: 2)
  st.apply Command(kind: ckGather, panel: second, gather: 1)
  writeFile(path, "")
  doAssert st.settle(st.brokenOnDisk(path) and st.jobsIdle)
  put(path, whole)
  doAssert st.settle(st.shows(path) and st.shows(path, second)), "a window lost its file"
  doAssert st.panel(MainPanel).layers[0].source.gather == 2 and
    st.panel(second).layers[0].source.gather == 1, "a window lost its record"
  discard st.shutdown()

type Withdrawal = enum
  wiChosen = "another file chosen"
  wiOpen = "an open file shown"

proc withdrawn(fx: Fixtures; how: Withdrawal) =
  ## The user shows another file where the broken one is waited for.
  let path = fx.prepare("withdrawn " & $ord(how))
  let whole = readFile(path)
  let other = canonical(fx.surveySegy)
  var st = initAppState(watchEvery = Look)
  let second = st.addPanel()
  st.showIt(path)
  if how == wiOpen: st.showIt(other, second)
  writeFile(path, "")
  doAssert st.settle(st.brokenOnDisk(path) and st.jobsIdle)
  case how
  of wiChosen: st.showIt(other)
  of wiOpen:
    st.show(MainPanel, st.sessions[st.shownFile(st.findPanel(second))].id, 1)
    doAssert st.settle(st.shows(other))
  let tried = st.opens(path)
  put(path, whole)
  st.looks()
  doAssert st.settle(st.jobsIdle)
  doAssert st.shows(other) and st.opens(path) == tried,
    $how & ": the file came back over the one shown"
  discard st.shutdown()

proc cancelled(fx: Fixtures) =
  ## The user cancels the open that shows the changed file again.
  let path = fx.prepare("cancelled")
  let whole = readFile(path)
  var st = initAppState(watchEvery = Look)
  st.showIt(path)
  st.takeAway(path)
  fault(path, fkHang, AfterMap)
  put(path, blanked(whole))
  doAssert waitUntil((discard st.drainInbox(); hung() > 0)), "no open was held"
  doAssert st.reopening(MainPanel) == (path, false), "the open under way is not told"
  st.mailbox.post Msg(kind: mkWatched, watched: @[WatchedFile(path: path, exists: true,
    kind: fkSegy, size: whole.len, modified: Stamp, changing: true, first: true)])
  discard st.drainInbox()
  doAssert st.opening.anyIt(it.path == path and not it.unwanted), "a first look ended the open"
  st.apply Command(kind: ckCancelJob, job: st.opening[^1].job)
  release(path)
  doAssert st.settle(st.said("was cancelled") == 1 and st.jobsIdle)
  let tried = st.opens(path)
  put(path, whole)
  st.looks()
  doAssert st.opens(path) == tried and st.sessions.len == 0, "opened again after the cancel"
  discard st.shutdown()

type Meanwhile = enum
  mwRemoved = "removed" ## removed, and put back with the size and time it had
  mwRetimed = "retimed" ## replaced with another time, then with the one it had

proc changedDuringOpen(fx: Fixtures; optioned: bool; how: Meanwhile) =
  ## The file changes while the open that shows it again, or a reopen with
  ## options, holds what was there before, and ends with the size and time it had.
  let what = $how & (if optioned: ", optioned" else: ", shown again")
  let path = fx.prepare(what)
  let whole = readFile(path)
  var third = whole # neither the first samples nor the last
  third[FirstTrace + HeaderBytes + 1] = '\1'
  var st = initAppState(watchEvery = Look)
  st.showIt(path)
  let following = st.fft()
  if not optioned: st.takeAway(path)
  fault(path, fkHang, AfterMap)
  if optioned:
    st.apply Command(kind: ckReopen, reopenPath: path, openChoice: OpenChoice(verifyAll: true))
  else: put(path, third)
  doAssert waitUntil((discard st.drainInbox(); hung() > 0)), what & ": no open was held"
  case how
  of mwRemoved: st.takeAway(path)
  of mwRetimed:
    let stamp = Stamp + initDuration(seconds = 5)
    put(path, third, stamp)
    doAssert st.settle(st.opening.anyIt(it.looks.anyIt(it.modified == stamp))), "not seen changed"
  put(path, blanked(whole))
  st.looks() # the watch sees it while the open is held
  release(path)
  st.drawsFresh(path, following, what)
  if optioned: doAssert st.sessions[0].facts.opened.choice.verifyAll, "the choice was lost"
  discard st.shutdown()

proc holdAtEnd(st: var AppState; path: string) =
  ## Waits until the open of `path`, under an `fkPermits` fault on `foMapped`, has
  ## mapped the file and is held where it asks for its size: its last look at the disk.
  doAssert waitUntil((discard st.drainInbox(); hung() > 0)), "the open was not held"
  fault(path, fkHang, {foStat})
  let opener = caller(foMapped, path)
  template stats(): int = calls(foStat, path) - callsExcept(foStat, path, opener)
  let before = stats()
  grant(1000) # its walk asks for more than one read
  doAssert waitUntil((discard st.drainInbox(); stats() > before)),
    "the open was not held at its end"

proc replacedDuringOpen(fx: Fixtures; listed, reopened: bool) =
  ## The file is replaced by one of its size with another time after an open has mapped
  ## it and before that open ends: its first open, or one that shows it again.
  let what = (if reopened: "reopen" else: "first open") & (if listed: ", listed" else: "")
  let path = fx.prepare(what)
  let whole = readFile(path)
  var st = initAppState(watchEvery = Look)
  if listed:
    st.apply Command(kind: ckBrowse, paths: @[path.parentDir])
    doAssert st.settle(not st.fileList.scanning)
  if reopened: st.showIt(path)
  fault(path, fkPermits, {foMapped})
  if reopened: put(path, whole, Stamp + initDuration(seconds = 5))
  else: st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  st.holdAtEnd(path)
  put(path, blanked(whole), Stamp + initDuration(seconds = 9))
  let opened = st.opens(path)
  release(path)
  doAssert st.settle(st.shows(path) and st.jobsIdle and st.sessions[0].modified ==
    getLastModificationTime(path)), what & ": the replacement was not read"
  st.drawsFresh(path, st.fft(), what)
  st.looks()
  doAssert st.opens(path) == opened + 1, what & ": opened " & $(st.opens(path) - opened) &
    " times more"
  discard st.shutdown()

proc changedBeforeOpen(fx: Fixtures) =
  ## A listed file changes just before it is opened, and the watch says so only while
  ## the open runs: what the open has is what is there.
  let path = fx.prepare("just before")
  let whole = readFile(path)
  var st = initAppState(watchEvery = Look)
  st.apply Command(kind: ckBrowse, paths: @[path.parentDir])
  doAssert st.settle(not st.fileList.scanning)
  st.looks()
  st.watch.stop() # the looks below are the test's
  discard st.drainInbox()
  let stamp = Stamp + initDuration(seconds = 5)
  put(path, blanked(whole), stamp)
  fault(path, fkHang, AfterMap)
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert waitUntil((discard st.drainInbox(); hung() > 0)), "no open was held"
  var look = WatchedFile(path: path, exists: true, kind: fkSegy, size: whole.len,
    modified: stamp, changing: true, listed: true)
  for changing in [true, false]:
    look.changing = changing
    st.mailbox.post Msg(kind: mkWatched, watched: @[look])
  discard st.drainInbox()
  release(path)
  doAssert st.settle(st.shows(path) and st.jobsIdle)
  st.mailbox.post Msg(kind: mkWatched, watched: @[look]) # the look asked for after an open
  doAssert st.settle(st.jobsIdle)
  doAssert st.opens(path) == 1 and st.falseSaid == 0, "changed before the open: read again"
  discard st.shutdown()

proc idle(fx: Fixtures; listed: bool) =
  ## Nothing happens to an open file for 60 looks (a few of the stats are the open's own jobs').
  let path = fx.prepare("idle " & $listed)
  var st = initAppState(watchEvery = Look)
  if listed: st.apply Command(kind: ckBrowse, paths: @[path.parentDir], showFirst: true)
  else: st.showIt(path)
  doAssert st.settle(st.shows(path) and not st.fileList.scanning)
  let (said, before) = (st.log.len, calls(foStat, path))
  doAssert waitUntil((discard st.drainInbox(); calls(foStat, path) >= before + 64))
  doAssert st.opens(path) == 1 and st.log.len == said, "idle: read again or talked about"
  discard st.shutdown()

proc comesAndGoes(fx: Fixtures) =
  ## A file that is gone at every third look is read at each return, and only then.
  let path = fx.prepare("comes and goes")
  let whole = readFile(path)
  var st = initAppState(watchEvery = Look)
  st.showIt(path)
  for turn in 1 .. 4:
    let id = st.sessions[0].id
    st.takeAway(path)
    doAssert st.settle(st.said("was removed or renamed") == turn), "not said gone"
    put(path, if turn mod 2 == 1: blanked(whole) else: whole)
    doAssert st.settle(st.sessions.len == 1 and st.sessions[0].id != id and st.shows(path) and
      st.jobsIdle), "comes and goes: not read at return " & $turn
    st.looks(3)
    doAssert st.opens(path) == 1 + turn, "comes and goes: read again without a return"
  st.drawsFresh(path, st.fft(), "comes and goes")
  discard st.shutdown()

var
  growing, growth: string ## a file that is written on, and the piece added; set while no job runs
  writing: Gate           ## open while it is
  stats: Atomic[int]      ## how often it was asked about since
  growLock: Lock
initLock growLock

proc writeOn(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  ## Adds a piece to the file each time anything asks for its size, so no two looks
  ## find it the same.
  {.cast(gcsafe).}:
    if op == foStat and path == growing and writing.isOpen:
      try:
        withLock growLock:
          var f = open(path, fmAppend)
          f.write(growth)
          f.close()
      except IOError as e: raise newException(OSError, e.msg)
      discard stats.fetchAdd(1)

proc writtenOnAndOn(fx: Fixtures) =
  ## The file grows without a pause for many times longer than an open takes.
  let path = fx.prepare("written on")
  let whole = readFile(path)
  var st = initAppState(watchEvery = Look)
  growing = path
  growth = whole[whole.len - (HeaderBytes + SpectrumSamples * 4) .. whole.high]
  writing.open()
  setFsHook(writeOn)
  try:
    st.showIt(path)
    let before = stats.load
    doAssert waitUntil((discard st.drainInbox(); stats.load >= before + 30))
    doAssert st.opens(path) == 1, "written on: opened " & $st.opens(path) & " times"
    doAssert st.said("is being changed by another program") == 1
  finally:
    writing.close()
  doAssert st.settle(st.sessions.len == 1 and st.sessions[0].size == getFileSize(path) and
    st.shows(path) and st.jobsIdle), "written on: not read once it was whole"
  st.looks()
  doAssert st.opens(path) == 2, "written on: opened " & $st.opens(path) & " times in all"
  st.drawsFresh(path, st.fft(), "written on")
  discard st.shutdown()
  install()

var
  letEnd: Gate ## a job whose work has returned may end
  held: Gate   ## one waits to

proc holdEnd(id: JobId; phase: string; back: bool) {.nimcall, gcsafe, raises: [].} =
  ## Holds each job between its work's return and its end.
  if back:
    held.open()
    var n = 0
    while not letEnd.isOpen and n < 30_000:
      sleep 1
      inc n

proc failedLate(fx: Fixtures) =
  ## The open of a broken file has failed, and the window hears of it only after
  ## the watch found the file whole.
  let path = fx.prepare("late")
  let whole = readFile(path)
  var st = initAppState(watchEvery = Look)
  st.showIt(path)
  let following = st.fft()
  writeFile(path, "")
  doAssert st.settle(st.brokenOnDisk(path) and st.jobsIdle)
  letEnd.close()
  held.close()
  setJobHook(holdEnd)
  try:
    writeFile(path, "no seismic file")
    doAssert waitUntil((discard st.drainInbox(); held.isOpen)), "no open was held"
    put(path, blanked(whole))
    st.looks()
  finally:
    letEnd.open()
    setJobHook(nil)
  st.drawsFresh(path, following, "failed late")
  discard st.shutdown()

proc askedMeanwhile(fx: Fixtures) =
  ## While the changed file is opened for one window, the user asks for it in
  ## another; then it is replaced once more.
  let path = fx.prepare("asked")
  let whole = readFile(path)
  var st = initAppState(watchEvery = Look)
  let second = st.addPanel()
  st.showIt(path)
  writeFile(path, "")
  doAssert st.settle(st.brokenOnDisk(path) and st.jobsIdle)
  fault(path, fkHang, AfterMap)
  put(path, whole)
  doAssert waitUntil((discard st.drainInbox(); hung() > 0)), "no open was held"
  st.apply Command(kind: ckShowFile, panel: second, path: path)
  put(path, blanked(whole))
  st.looks()
  release(path)
  doAssert st.settle(st.shows(path) and st.shows(path, second) and st.jobsIdle),
    "asked for meanwhile: a window did not get the file"
  discard st.shutdown()

type Preparation = enum
  prReady    ## prepared when the file goes
  prHeld     ## being prepared: it has mapped the file
  prFinished ## as `prHeld`, and it ends before the window hears of the replacement

proc preparedFile(fx: Fixtures; how: Preparation) =
  ## The next file, prepared or being prepared unseen, is replaced.
  let held = how != prReady
  let first = fx.prepare("prepared " & $how)
  let path = canonical(first.parentDir / "tale.sgy")
  let whole = readFile(first)
  put(path, whole)
  var st = initAppState(watchEvery = Look)
  var settings = st.settings
  settings.files.prepareNext = true
  st.apply Command(kind: ckSettings, settings: settings)
  st.apply Command(kind: ckBrowse, paths: @[first.parentDir], showFirst: true)
  doAssert st.settle(st.shows(first) and not st.fileList.scanning)
  let following = st.fft()
  st.apply Command(kind: ckView, panel: MainPanel,
    view: fitAll(st.panel(MainPanel).layout, 640, 512))
  doAssert st.settle(st.tiles(0).len > 0)
  if held: fault(path, fkHang, AfterMap)
  st.apply Command(kind: ckPrepare, panel: MainPanel, path: path)
  if held: doAssert waitUntil((discard st.drainInbox(); hung() > 0)), "nothing was being prepared"
  else: doAssert st.settle(st.hasPrepared(path)), "nothing was prepared"
  let job = st.preparing.job
  removeFile(path)
  if how == prFinished:
    # the watch posts that it went and came back, and nobody takes it in yet
    sleep int((Look * 8).inMilliseconds)
    put(path, blanked(whole))
    sleep int((Look * 8).inMilliseconds)
    release(path)
    doAssert waitUntil(st.jobs.info(job).get.state == jsDone)
  else:
    doAssert st.settle(st.fileList.find(path) < 0)
    put(path, blanked(whole))
  doAssert st.settle(st.fileList.find(path) >= 0 and
    st.fileList.entries[st.fileList.find(path)].status == fsSteady)
  if how == prHeld: release(path)
  doAssert st.settle(st.jobsIdle)
  st.showIt(path)
  st.drawsFresh(path, following, "prepared")
  st.looks()
  doAssert st.said("put back or written again") == 0, "prepared: shown as it was, then read again"
  discard st.shutdown()

type Renewal = enum
  rnWatch = "by the watch"
  rnDuringOpen = "reopened during the open" ## with options, while the watch's open runs
  rnStillShown = "reopened while shown"     ## with options, the old file still on show

proc renewedIndex(fx: Fixtures; how: Renewal) =
  ## Trace headers in the middle of the file change: the index cache, which knows a
  ## file by its size, time and ends, would give the old records.
  let dir = fx.dir / ("index " & $how)
  createDir(dir)
  let path = canonical(dir / "survey.sgy")
  let whole = readFile(fx.surveySegy)
  put(path, whole)
  var st = initAppState(indexCache = dir / "cache", watchEvery = Look)
  st.showIt(path)
  doAssert st.sessions[0].gathers.len == Shots
  let id = st.sessions[0].id
  var other = whole
  for t in 34 .. 38: # field record 99, away from both ends
    let at = FirstTrace + t * (HeaderBytes + Samples * 4)
    doAssert other[at + 11] == char(FirstRecord + 1) and other[at + 263] == char(FirstRecord + 1)
    other[at + 11] = char(99)
    other[at + 263] = char(99) # in the extension
  removeFile(path)
  doAssert st.settle(st.said("was removed or renamed") == 1)
  case how
  of rnWatch: put(path, other)
  of rnDuringOpen:
    fault(path, fkHang, {foMapped}) # held before it can save the cache
    put(path, other)
    doAssert waitUntil((discard st.drainInbox(); hung() > 0)), "no open was held"
    st.apply Command(kind: ckReopen, reopenPath: path, openChoice: OpenChoice())
    release(path)
  of rnStillShown:
    st.watch.stop() # it has not looked again when the user asks
    discard st.drainInbox()
    put(path, other)
    st.apply Command(kind: ckReopen, reopenPath: path, openChoice: OpenChoice())
  doAssert st.settle(st.sessions.len == 1 and st.sessions[0].id != id and st.shows(path) and
    st.jobsIdle)
  var fresh = initAppState(watchEvery = initDuration(hours = 1))       # no index cache
  fresh.showIt(path)
  doAssert fresh.sessions[0].gathers.len > Shots
  doAssert st.sessions[0].gathers == fresh.sessions[0].gathers,
    $how & ": the old index was used"
  discard fresh.shutdown()
  discard st.shutdown()

type CopyChange = enum
  ccReplaced = "replaced" ## removed, and one with its size and time put there
  ccEmptied = "emptied"   ## empty, then whole
  ccClosed = "closed"     ## the user closes the copy while the file is being written

proc correlatedCopy(fx: Fixtures; change: CopyChange) =
  ## The file of the correlated copy on show changes.
  createDir(fx.dir / "correlated")
  let path = canonical(fx.dir / "correlated" / "raw " & $change & ".sgy")
  let whole = readFile(fx.oneTraceSegy)
  put(path, whole)
  var st = initAppState(watchEvery = if change == ccClosed: initDuration(hours = 1) else: Look)
  var settings = st.settings
  settings.files.prepareNext = false
  st.apply Command(kind: ckSettings, settings: settings)
  st.rememberFilesIn(fx.dir / "correlated" / "config " & $change)
  st.showIt(path)
  doAssert st.settle(st.referencesLoaded)
  st.apply Command(kind: ckStoreReference, refStore: StoredReference(name: "sweep",
    trace: st.sessions[0].base, fromMs: 0, toMs: 100))
  doAssert st.settle(st.references.entries.anyIt(it.name == "sweep"))
  let id = st.references.entries.filterIt(it.name == "sweep")[0].id
  st.apply Command(kind: ckSelectReference, refId: id)
  st.apply Command(kind: ckCorrelate, panel: MainPanel, correlate: true)
  template derivedShown(): bool =
    st.shownFile(0) >= 0 and st.sessions[st.shownFile(0)].derived and st.panel(MainPanel).laidOut
  doAssert st.settle(derivedShown() and st.jobsIdle), "not correlated"
  let copy = st.sessions[st.shownFile(0)].id
  case change
  of ccClosed:
    st.watch.stop() # the looks below are the test's
    discard st.drainInbox()
    var look = WatchedFile(path: path, exists: true, kind: fkSegy, size: 4000,
      modified: getTime(), changing: true)
    st.mailbox.post Msg(kind: mkWatched, watched: @[look])
    doAssert st.settle(st.sessions.len == 1 and derivedShown() and st.jobsIdle)
    st.apply Command(kind: ckClose, file: st.sessions[0].id)
    look.changing = false
    st.mailbox.post Msg(kind: mkWatched, watched: @[look])
    discard st.drainInbox()
    doAssert st.settle(st.jobsIdle)
    doAssert st.sessions.len == 0, "correlated copy: came back after it was closed"
  of ccReplaced:
    let raw = st.sessions[0].id
    st.takeAway(path)
    put(path, whole)
    doAssert st.settle(st.findSession(raw) < 0 and st.sessions.len == 2 and st.jobsIdle)
    doAssert derivedShown() and st.sessions[st.shownFile(0)].id != copy,
      "correlated copy: still the one of the old file"
  of ccEmptied:
    writeFile(path, "")
    doAssert st.settle(st.brokenOnDisk(path) and st.jobsIdle)
    put(path, whole)
    doAssert st.settle(derivedShown() and st.jobsIdle), "correlated copy: not correlated again"
  discard st.shutdown()

proc watchReports(fx: Fixtures) =
  ## What the watch says of an open file it cannot tell the kind of, and of one that
  ## was changing when another folder was listed.
  createDir(fx.dir / "reports")
  let path = fx.dir / "reports" / "odd.dat"
  put(path, "unrecognised")
  let box = initInbox()
  let watcher = newFolderWatch(box.poster, Look)
  var reports: seq[WatchedFile] = @[]
  proc collect(): int =
    var mail: seq[Msg] = @[]
    box.drainInto(mail)
    for m in mail: reports.add m.watched
    reports.len
  watcher.watchOpen(@[path])
  doAssert waitUntil(collect() >= 2 and not reports[^1].changing), "the open file was not reported"
  removeFile(path)
  doAssert waitUntil(collect() >= 3 and not reports[^1].exists), "not said gone"
  put(path, "unrecognised")
  doAssert waitUntil(collect() >= 5, initDuration(seconds = 5)), "its return was not reported"
  doAssert reports[3].changing and reports[4].exists and not reports[4].changing
  watcher.watch(1, @[path], @[WatchedFile(path: path, kind: fkUnknown, size: getFileSize(path),
    modified: getLastModificationTime(path))])
  doAssert waitUntil(collect() >= 6, initDuration(seconds = 5)),
    "a new listing forgot the open file"
  doAssert not reports[5].changing
  # Opened when it was listed already: a replacement is reported, whatever it reads as.
  watcher.watchOpen(@[])
  sleep int((Look * 4).inMilliseconds)
  watcher.watchOpen(@[path])
  doAssert waitUntil(collect() >= 7), "the file opened was not reported"
  put(path, "UNRECOGNISED", Stamp + initDuration(seconds = 5))
  doAssert waitUntil(collect() >= 9, initDuration(seconds = 5)), "its replacement was not reported"
  doAssert reports[7].changing and not reports[8].changing
  watcher.stop()

proc signature(fx: Fixtures) =
  ## A signature file removed and put back with the size and time it had.
  let path = canonical(datFile(fx.dir / "signature", "sweep.dat"))
  let whole = readFile(path)
  put(path, whole)
  var st = initAppState(watchEvery = Look)
  st.showIt(path)
  st.looks()
  let id = st.sessions[0].id
  var other = whole
  other[^1] = char(ord(other[^1]) xor 1)
  st.takeAway(path)
  put(path, other)
  doAssert st.settle(st.sessions.len == 1 and st.sessions[0].id != id and st.shows(path)),
    "the signature file was not read again"
  discard st.shutdown()

proc main*() =
  install()
  defer:
    releaseAll()
    setFsHook(nil)
    setIoHook(nil)
  withFixtures fx:
    for how in Return: comesBack(fx, how)
    emptiedTwice(fx)
    bothWindows(fx)
    for how in Withdrawal: withdrawn(fx, how)
    cancelled(fx)
    for how in Meanwhile:
      for optioned in [false, true]: changedDuringOpen(fx, optioned, how)
    for listed in [false, true]:
      for reopened in [false, true]: replacedDuringOpen(fx, listed, reopened)
      idle(fx, listed)
    changedBeforeOpen(fx)
    comesAndGoes(fx)
    writtenOnAndOn(fx)
    failedLate(fx)
    askedMeanwhile(fx)
    for how in Preparation: preparedFile(fx, how)
    for how in Renewal: renewedIndex(fx, how)
    for change in CopyChange: correlatedCopy(fx, change)
    watchReports(fx)
    signature(fx)

when isMainModule:
  main()
