## A save of the program's own files (the settings, the window layout, the project's
## file) that fails is told once, kept as a change still to save, tried again, and
## told at the quit:
##
## - the write fails (the file system's hook): one warning, the document still needs
##   saving; the disk answers again: it is written within the retry time with no new
##   change, and "Saved ... after an earlier failure" is said once;
## - 30 simulated seconds of failing: at most 4 writes tried, and one warning;
## - a newer change is tried at once (it does not wait for the retry time);
## - a save that fails at the quit is on standard error and in the session log.
##
## Seen to fail: with `takeSaved` leaving the revision marked as saved, "the settings
## need no save after the failure" and no retry; with the retry gate (`held`) removed,
## "a retry storm: ..."; with `tellLateWarnings` not called in `shutdown`, "the quit's
## failure is not on standard error".
import std/[monotimes, os, strutils, times]
when defined(posix):
  import std/posix
import viewSEG/core/[inbox, layouts, nif, project, settings]
import viewSEG/core/state {.all.}
from viewSEG/core/flows/survey import projectChanged
import utils/[faultyfs, fixtures, steps, waiting]

proc said(st: AppState; words: string): int =
  for e in st.log:
    if words in e.text: inc result

proc pump(st: var AppState; doc: SavedDoc; now: MonoTime) =
  ## One frame at `now`, and the outcome of what it handed over.
  discard st.drainInbox()
  st.persist(now)
  doAssert waitUntil((discard st.drainInbox(); not st.savePending(doc))),
    "the disk thread did not report"

when defined(posix):
  proc quitCapturing(st: var AppState; errFile: string): string =
    ## Shuts `st` down with standard error going to `errFile`; what it wrote.
    let saved = dup(2)
    let fd = posix.open(errFile.cstring, O_WRONLY or O_CREAT or O_TRUNC, 0o600)
    discard dup2(fd, 2)
    discard posix.close(fd)
    discard st.shutdown()
    discard dup2(saved, 2)
    discard posix.close(saved)
    result = readFile(errFile)

proc logText(dir: string): string =
  for kind, path in walkDir(dir):
    result.add readFile(path)

proc settingsState(cfg: string): AppState =
  result = initAppState()
  result.keepSettingsIn(cfg, loadSettings(cfg / "settings.nif"))

proc main*() =
  withFixtures fx:
    installSteps()
    # (the states read their settings before the fault file system is in place)
    var stA = settingsState(fx.dir / "cfgA")
    var stB = settingsState(fx.dir / "cfgB")
    var stC = settingsState(fx.dir / "cfgC")
    var stD = settingsState(fx.dir / "cfgD")
    var stE = settingsState(fx.dir / "cfgE")
    var stF = settingsState(fx.dir / "cfgF")
    var stG = settingsState(fx.dir / "cfgG")
    var stH = settingsState(fx.dir / "cfgH")
    install()

    block settingsRetry:
      let cfg = fx.dir / "cfgA"
      createDir(cfg)
      template st: untyped = stA
      fault(cfg, fkFail, {foWrite})
      st.apply Command(kind: ckTheme, theme: "first")
      let base = getMonoTime()
      st.pump(sdSettings, base + initDuration(seconds = 2))
      doAssert st.said("Could not save the settings") == 1
      doAssert st.needsSave(sdSettings), "the settings need no save after the failure"
      # a newer change is not held for the retry time
      let tries = calls(foWrite, cfg)
      st.apply Command(kind: ckTheme, theme: "second")
      let at = getMonoTime()
      st.pump(sdSettings, at + initDuration(seconds = 2))
      doAssert calls(foWrite, cfg) == tries + 1, "the newer change waited"
      # 30 simulated seconds of failing
      resetCounts()
      for k in 5 .. 34:
        st.pump(sdSettings, base + initDuration(seconds = k))
      let attempts = calls(foWrite, cfg)
      doAssert attempts in 2 .. 4, "a retry storm: " & $attempts & " writes in 30 s"
      doAssert st.said("Could not save the settings") == 1, "the warning was repeated"
      doAssert st.needsSave(sdSettings)
      # the disk answers again: written without any new change, within the retry time
      releaseAll()
      var k = 35
      while st.needsSave(sdSettings) and k < 60:
        st.pump(sdSettings, base + initDuration(seconds = k))
        inc k
      doAssert not st.needsSave(sdSettings), "never written"
      doAssert k <= 35 + 10, "not written within the retry time: " & $k
      doAssert st.said("Saved the settings after an earlier failure") == 1
      doAssert "second" in readFile(cfg / "settings.nif")
      discard st.shutdown()

    block layoutRetry:
      # the window layout is the project's: its folder fails the write
      let field = fx.dir / "layoutField"
      createDir(field)
      let job = fx.dir / "LayoutJob"
      template st: untyped = stB
      st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
      doAssert st.settle(st.inProject)
      st.flushFiles()
      fault(job, fkFail, {foWrite})
      st.apply Command(kind: ckLayout, arrangement: "[Window][A]\nPos=1,1\n")
      let base = getMonoTime()
      st.pump(sdLayout, base + initDuration(seconds = 2))
      doAssert st.said("Could not save the project's window layout") == 1
      doAssert st.needsSave(sdLayout)
      for k in 3 .. 13:
        st.pump(sdLayout, base + initDuration(seconds = k))
      doAssert st.said("Could not save the project's window layout") == 1,
        "the warning was repeated"
      releaseAll()
      for k in 14 .. 25:
        st.pump(sdLayout, base + initDuration(seconds = k))
      doAssert not st.needsSave(sdLayout)
      doAssert st.said("Saved the project's window layout after an earlier failure") == 1
      doAssert "Pos=1,1" in readFile(job / ProjectLayoutName), "the layout was not written"
      discard st.shutdown()

    block projectRetry:
      let field = fx.dir / "field"
      createDir(field)
      let extra = fx.dir / "extra"
      createDir(extra)
      let job = fx.dir / "Job"
      template st: untyped = stC
      st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
      doAssert st.settle(st.inProject)
      st.flushFiles()
      fault(job, fkFail, {foWrite})
      st.apply Command(kind: ckProjectFolder, folderAction: faAdd, folderPath: extra)
      let base = getMonoTime()
      st.pump(sdProject, base + initDuration(seconds = 2))
      doAssert st.said("Could not save the project") == 1
      doAssert st.needsSave(sdProject), "the project needs no save after the failure"
      for k in 3 .. 13:
        st.pump(sdProject, base + initDuration(seconds = k))
      doAssert st.said("Could not save the project") == 1, "the warning was repeated"
      releaseAll()
      for k in 14 .. 25:
        st.pump(sdProject, base + initDuration(seconds = k))
      doAssert not st.needsSave(sdProject), "never written"
      doAssert st.said("after an earlier failure") == 1
      doAssert "extra" in readFile(documentOf(job))
      discard st.shutdown()

    block failureAtTheQuit:
      # a document already in a failing streak (its warning said) fails again at the quit:
      # the quit says it, on standard error and in the session log
      when defined(posix):
        let cfg = fx.dir / "cfgD"
        template st: untyped = stD
        st.logTo(fx.dir / "logsD")
        fault(cfg, fkFail, {foWrite})
        st.apply Command(kind: ckTheme, theme: "third")
        let base = getMonoTime()
        st.pump(sdSettings, base + initDuration(seconds = 2))
        doAssert st.said("Could not save the settings") == 1
        st.apply Command(kind: ckTheme, theme: "fourth")
        # (the log is in a folder of its own, which the fault does not cover)
        let err = st.quitCapturing(fx.dir / "stderr.txt")
        doAssert "Could not save the settings" in err,
          "the quit's failure is not on standard error: " & err
        doAssert "Could not save the settings" in logText(fx.dir / "logsD"),
          "not in the session log"
        releaseAll()

    block causeChanges:
      let cfg = fx.dir / "cfgE"
      template st: untyped = stE
      fault(cfg, fkFail, {foWrite}) # the folder cannot be made
      st.apply Command(kind: ckTheme, theme: "one")
      let base = getMonoTime()
      st.pump(sdSettings, base + initDuration(seconds = 2))
      doAssert st.said("Could not save the settings") == 1
      releaseAll()
      createDir(cfg)
      fault(cfg / "settings.nif", fkFail, {foOpen}) # the temporary cannot be made: another cause
      st.pump(sdSettings, base + initDuration(seconds = 13))
      doAssert st.said("Could not save the settings") == 2, "a changed cause was not said"
      st.pump(sdSettings, base + initDuration(seconds = 24))
      doAssert st.said("Could not save the settings") == 2, "the same cause was said again"
      releaseAll()
      discard st.shutdown()

    block olderOutcome:
      # save 1 fails, save 2 is slow, save 3 is waiting; save 2's failure arrives: the
      # settings still need a save, the quit hands them over again and says the failure
      when defined(posix):
        let cfg = fx.dir / "cfgF"
        createDir(cfg)
        template st: untyped = stF
        st.logTo(fx.dir / "logsF")
        fault(cfg, fkFail, {foWrite})
        st.apply Command(kind: ckTheme, theme: "r1")
        let base = getMonoTime()
        st.pump(sdSettings, base + initDuration(seconds = 2))
        st.apply Command(kind: ckTheme, theme: "r2")
        fault(cfg, fkHang, {foWrite})
        let at2 = getMonoTime()
        st.persist(at2 + initDuration(seconds = 2))
        doAssert waitUntil(hung() > 0), "the second save did not start"
        st.apply Command(kind: ckTheme, theme: "r3")
        let at3 = getMonoTime()
        st.persist(at3 + initDuration(seconds = 2))
        let serial = st.saveSerial(sdSettings)
        # the second save's failure arrives (the disk thread is held in it)
        st.mailbox.post Msg(kind: mkSaved, outcomeDoc: sdSettings, outcomeRev: 2,
          outcomeSerial: serial - 1, outcomeOk: false)
        discard st.drainInbox()
        doAssert st.savePending(sdSettings), "an older save's outcome cleared the newer's"
        doAssert st.needsSave(sdSettings)
        fault(cfg, fkFail, {foWrite}) # the held write fails, and so does the third
        let err = st.quitCapturing(fx.dir / "stderrF.txt")
        doAssert "Could not save the settings" in err, "the quit did not say it: " & err
        doAssert "Could not save the settings" in logText(fx.dir / "logsF")
        doAssert not fileExists(cfg / "settings.nif")
        releaseAll()

    block otherProject:
      # a late outcome of project A's save is not project B's
      let field = fx.dir / "fieldG"
      createDir(field)
      let extra = fx.dir / "extraG"
      createDir(extra)
      template st: untyped = stG
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "JobA",
        dataFolders: @[field])
      doAssert st.settle(st.inProject)
      st.flushFiles()
      st.apply Command(kind: ckProjectFolder, folderAction: faAdd, folderPath: extra)
      let base = getMonoTime()
      st.pump(sdProject, base + initDuration(seconds = 2))
      let old = st.saveSerial(sdProject)
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "JobB",
        dataFolders: @[field])
      doAssert st.settle(st.inProject and st.project.dir == fx.dir / "JobB")
      st.flushFiles()
      st.mailbox.post Msg(kind: mkSaved, outcomeDoc: sdProject, outcomeRev: 1,
        outcomeSerial: old, outcomeOk: false)
      discard st.drainInbox()
      doAssert not st.needsSave(sdProject), "A's failure was taken for B's"
      st.apply Command(kind: ckProjectFolder, folderAction: faAdd, folderPath: extra)
      let at = getMonoTime()
      st.pump(sdProject, at + initDuration(seconds = 2))
      doAssert not st.needsSave(sdProject)
      doAssert st.said("after an earlier failure") == 0, "B's first save said it recovered"
      discard st.shutdown()
    block tooLarge:
      # a project document over the size limit is not handed over: no save is counted as
      # handed, the document stays marked as needing one, the refusal is said once (not
      # again each frame), and it is written once it fits
      let field = fx.dir / "fieldH"
      createDir(field)
      template st: untyped = stH
      let job = fx.dir / "JobH"
      st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
      doAssert st.settle(st.inProject)
      st.flushFiles()
      let serial = st.saveSerial(sdProject)
      # (the document is made too large by hand: the state's own field)
      let doc = cast[ptr ProjectState](addr st.project)
      let name = doc.doc.name
      doc.doc.name = "x".repeat(MaxNifBytes + 1)
      st.projectChanged()
      let base = getMonoTime()
      for k in 2 .. 6:
        st.persist(base + initDuration(seconds = k))
      doAssert st.said("could not be opened again") == 1, "the refusal was not said once"
      doAssert st.needsSave(sdProject), "a refused document counts as saved"
      doAssert not st.savePending(sdProject), "a refused document counts as handed over"
      doAssert st.saveSerial(sdProject) == serial
      doc.doc.name = name
      st.projectChanged()
      st.pump(sdProject, getMonoTime() + initDuration(seconds = 2))
      doAssert not st.needsSave(sdProject)
      doAssert name in readFile(documentOf(job))
      discard st.shutdown()
  echo "tsavefail: ok"

when isMainModule:
  main()
