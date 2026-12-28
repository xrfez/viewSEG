## The compare window comes back with its project.
##
## Without restoring the window, it is closed after a restart. Without dropping it on a
## project change, the next project shows it with the slots of the last one. Without the
## options' range checks and the repeat check, a damaged entry is taken as it stands.
## With the compare entry counted as a plot window, a restore says one too few were dropped.
## Without the saved bounds in the empty picture, it reports 0 ms for both boxes.
## Without the picture's defaults, an empty phase panel reports a zero delay.

import std/[assertions, math, options, os, sequtils, strutils]
import viewSEG/core/app/[comparestate, plotbook]
import viewSEG/core/[inbox, jobs, layouts, log, project, references, state]
import utils/[fixtures, steps, waiting]

const Options = CompareOptions(difference: true, shiftPeak: true, shiftMs: 8, matchRms: true,
  flip: true, fromMs: 20, toMs: 200, phasePicture: ppSigned)

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)
  result.keepLayoutsIn(config, [])

proc openProject(st: var AppState; project: string) =
  st.apply Command(kind: ckOpenProject, projectPath: project)
  doAssert st.settle(st.project.dir == project)

proc makeProject(config, project: string) =
  var st = start(config)
  defer: st.shutdown()
  st.apply Command(kind: ckNewProject, projectPath: project)
  doAssert st.settle(st.project.dir == project)

proc isBuiltIn(o: CompareOptions): bool =
  not (o.difference or o.shiftPeak or o.matchRms or o.flip) and o.shiftMs.isNaN and
    o.fromMs.isNaN and o.toMs.isNaN and o.phasePicture == ppUnwrapped

proc lateAnswers() =
  ## Answers asked for before the project was left must not reach the next one.
  var c = CompareState()
  var jobs = initJobs()
  var box = initInbox()
  var messages = initMessageLog()
  let copy = c.armCompare(jobs, box, messages, cwA) # asks for picture 1 too
  let revision = c.compareRevision
  c.dropCompare()
  doAssert c.compareRevision > revision, "the window would keep the old options"
  c.takeComparePicture(jobs, box, messages,
    Msg(kind: mkComparePicture, comparePicGen: 1, comparePicture: ComparePicture(note: "old")))
  doAssert c.comparePicture.note == "", "the left project's picture was taken"
  doAssert c.armCompare(jobs, box, messages, cwA) != copy, "a late copy would fill the slot"

proc main*() =
  lateAnswers()
  installSteps()
  withFixtures fx:
    let config = fx.dir / "config"
    let project = fx.dir / "Project"
    let other = fx.dir / "Other"
    let path = fx.manyTracesSegy(4, 128)
    let layout = project / ProjectLayoutName
    makeProject(config, other)
    makeProject(config, project)
    block firstRun:
      var st = start(config)
      defer: st.shutdown()
      st.openProject(project)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.panel(MainPanel).laidOut)
      st.apply Command(kind: ckSetCompare, compareSlot: cwA, compareTrace: 0, origin: coAgent)
      st.apply Command(kind: ckCompareWindow, compareOpen: true, origin: coAgent)
      st.apply Command(kind: ckCompareDisplay, compareShow: Options)
      doAssert st.settle(st.compareA.filled)

    let kept = readFile(layout)
    doAssert "(compare" in kept and "(difference true)" in kept, kept

    block restart:
      var st = start(config)
      defer: st.shutdown()
      st.openProject(project)
      doAssert st.compareOpen, "the compare window did not come back"
      doAssert toSeq(st.log.items).allIt("--reset-windows" notin it.text)
      let o = st.compareOptions
      doAssert o.difference and o.shiftPeak and o.matchRms and o.flip and o.shiftMs == 8 and
        o.fromMs == 20 and o.toMs == 200 and o.phasePicture == ppSigned, $o
      doAssert not (st.compareA.filled or st.compareA.waiting or st.compareB.filled)
      doAssert st.sessions.len == 0
      doAssert st.settle(st.comparePicture.note == "Set a trace as A and one as B.")
      let pic = st.comparePicture
      doAssert pic.usedFromMs == 20 and pic.usedToMs == 200,
        "empty picture bounds were " & $pic.usedFromMs & " and " & $pic.usedToMs
      doAssert pic.delayMs.isNaN, "an empty phase panel had a delay"
      doAssert pic.appliedShiftMs.isNaN and st.compareOptions.shiftMs == 8,
        "an empty picture changed the typed shift"

      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.panel(MainPanel).laidOut)
      st.apply Command(kind: ckSetCompare, compareSlot: cwA, compareTrace: 1)
      doAssert st.settle(st.comparePicture.signalA.xs.len > 0)
      doAssert st.comparePicture.usedFromMs == 20 and st.comparePicture.usedToMs == 200
      st.apply Command(kind: ckSetCompare, compareSlot: cwB, compareTrace: 2)
      doAssert st.settle(st.comparePicture.signalB.xs.len > 0)
      doAssert st.comparePicture.usedFromMs == 20 and st.comparePicture.usedToMs == 200
      st.apply Command(kind: ckClearCompare, compareSlot: cwA)
      doAssert st.settle(st.comparePicture.note == "Set a trace as A.")
      doAssert st.comparePicture.usedFromMs == 20 and st.comparePicture.usedToMs == 200
      st.apply Command(kind: ckClearCompare, compareSlot: cwB)
      doAssert st.settle(st.comparePicture.note == "Set a trace as A and one as B.")
      doAssert st.comparePicture.usedFromMs == 20 and st.comparePicture.usedToMs == 200

      st.apply Command(kind: ckSetCompare, compareSlot: cwA, compareTrace: 1)
      doAssert st.settle(st.comparePicture.signalA.xs.len > 0)
      st.apply Command(kind: ckClearCompare, compareSlot: cwBoth)
      doAssert st.settle(st.comparePicture.note == "Set a trace as A and one as B.")
      doAssert st.comparePicture.usedFromMs == 20 and st.comparePicture.usedToMs == 200

      # The other project has no Compare window or options of its own.
      st.apply Command(kind: ckSetCompare, compareSlot: cwA, compareTrace: 1)
      doAssert st.settle(st.compareA.filled)
      st.openProject(other)
      doAssert not st.compareOpen, "the compare window went on to another project"
      doAssert not st.compareA.filled and st.compareOptions.isBuiltIn
      st.openProject(project)
      doAssert st.compareOpen and st.compareOptions.difference and not st.compareA.filled

      st.apply Command(kind: ckCompareWindow, compareOpen: false)

    doAssert "(compare" notin readFile(layout), "a closed compare window was kept"
    block closed:
      var st = start(config)
      defer: st.shutdown()
      st.openProject(project)
      doAssert not st.compareOpen

    block damaged:
      writeFile(layout, kept.replace("(difference true)", "(difference maybe) (zoom 2)")
        .replace("(shiftMs 8.0)", "(shiftMs 1e300)"))
      var st = start(config)
      defer: st.shutdown()
      st.openProject(project)
      let o = st.compareOptions
      doAssert st.compareOpen and not o.difference and o.shiftMs.isNaN and o.flip, $o
      for words in ["difference", "(zoom)", "shiftMs"]:
        doAssert toSeq(st.log.items).countIt(words in it.text) == 1, words

    block repeated:
      var problems: seq[string]
      let doc = "(layout (imgui \"a\") (plots (compare (display (flip true)) (zoom)) (compare)))"
      writeFile(layout, doc)
      let book = loadLayoutFile(layout).layout.plots
      let notes = loadLayoutFile(layout).notes.mapIt(it.text)
      doAssert book.len == 1
      doAssert notes.countIt("repeated" in it) == 1 and
        notes.countIt("Unknown compare window setting" in it) == 1, $notes

    block reset:
      writeFile(layout, kept)
      var st = start(config)
      defer: st.shutdown()
      st.openStartupProject(some(project), coWindow, @[], resetWindows = true)
      doAssert st.settle(st.project.dir == project)
      doAssert not st.compareOpen
      doAssert toSeq(st.log.items).anyIt("dropped 1 saved plot window." in it.text)

when isMainModule: main()
