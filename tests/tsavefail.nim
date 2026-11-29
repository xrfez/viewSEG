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
import viewSEG/core/[inbox, layouts, project, settings, state]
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
      let tries = calls(foWrite, cfg / "settings.nif.")
      st.apply Command(kind: ckTheme, theme: "second")
      st.pump(sdSettings, base + initDuration(seconds = 4))
      doAssert calls(foWrite, cfg / "settings.nif.") == tries + 1, "the newer change waited"
      # 30 simulated seconds of failing
      resetCounts()
      for k in 5 .. 34:
        st.pump(sdSettings, base + initDuration(seconds = k))
      let attempts = calls(foWrite, cfg / "settings.nif.")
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
      let cfg = fx.dir / "cfgB"
      createDir(cfg)
      template st: untyped = stB
      fault(cfg, fkFail, {foWrite})
      st.apply Command(kind: ckLayout, arrangement: "[Window][A]\nPos=1,1\n")
      let base = getMonoTime()
      st.pump(sdLayout, base + initDuration(seconds = 2))
      doAssert st.said("Could not save the window layout") == 1
      doAssert st.needsSave(sdLayout)
      for k in 3 .. 13:
        st.pump(sdLayout, base + initDuration(seconds = k))
      doAssert st.said("Could not save the window layout") == 1, "the warning was repeated"
      releaseAll()
      for k in 14 .. 25:
        st.pump(sdLayout, base + initDuration(seconds = k))
      doAssert not st.needsSave(sdLayout)
      doAssert st.said("Saved the window layout after an earlier failure") == 1
      doAssert fileExists(cfg / LayoutFileName)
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
      when defined(posix):
        let cfg = fx.dir / "cfgD"
        createDir(cfg)
        template st: untyped = stD
        st.logTo(fx.dir / "logsD")
        st.apply Command(kind: ckTheme, theme: "third")
        doAssert st.settle(st.settingsRevision > 0)
        fault(cfg, fkFail, {foWrite})
        # (the log is in a folder of its own, which the fault does not cover)
        let errFile = fx.dir / "stderr.txt"
        let saved = dup(2)
        let fd = posix.open(errFile.cstring, O_WRONLY or O_CREAT or O_TRUNC, 0o600)
        discard dup2(fd, 2)
        discard posix.close(fd)
        discard st.shutdown()
        discard dup2(saved, 2)
        discard posix.close(saved)
        let err = readFile(errFile)
        doAssert "Could not save the settings" in err,
            "the quit's failure is not on standard error: " & err
        var logText = ""
        for kind, path in walkDir(fx.dir / "logsD"):
          logText.add readFile(path)
        doAssert "Could not save the settings" in logText, "not in the session log: " & logText
        releaseAll()
  echo "tsavefail: ok"

when isMainModule:
  main()
