## "Only traces in the template" while the record's check has not answered, in `core`, without
## a window, on `mapSps`'s spread with its X file and the SEG-D shots of source 1003 and 1004
## of line 1 (a time break, then 63 receivers; the X record of each plans 30 of them):
##
## - with the option on, showing another record never lays out more seismic traces than the
##   template lists: the plot waits (`templateWait`, `templateView.waiting`, the agent's
##   picture "waiting for the check ...") and is read once, with the unlisted traces left out;
##   in every frame the test looks at, the layout is empty or holds the 30;
## - the check is made once: no job is started again over 200 frames;
## - a check stopped before it ends is an answer: every trace shows, once, and the plot does
##   not wait for ever;
## - the option turned off while the plot waits reads every trace at once;
## - with the option off, showing a record reads it at once (no waiting, no check).
##
## Seen to fail: with `newSource` reading the record at once whatever `templatePending` says
## (`if false and`), the plot never waited (`waited`) and laid out all 63 traces first.
## With a cancelled check never counted as an answer (`endMapWork`), `stopped` failed with
## "the plot waits for a stopped check".

import parseSEG
import viewSEG/core/[settingsnif, state]
from viewSEG/core/jobs import setJobHook
import utils/[fixtures, steps, waiting]

proc plan(st: AppState): TemplateView = st.templateView(st.findPanel(MainPanel))

proc panel(st: AppState): Panel = st.panel(MainPanel)

proc show(st: var AppState; path: string) =
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)

proc filter(st: var AppState; f: TraceFilter) =
  st.apply Command(kind: ckFilter, panel: MainPanel, filter: f)

proc main*() =

  withFixtures fx:
    let sps = fx.mapSps()
    let first = fx.mapShotSegd(0, 2)
    let second = fx.mapShotSegd(0, 3)
    var st = initAppState()
    st.apply Command(kind: ckLoadSurvey, paths: @[sps.s, sps.r, fx.mapXps])
    doAssert st.settle(st.survey.layers.len == 3 and st.jobs.active.len == 0)
    st.filter(TraceFilter(seismic: true)) # (a plot of its own to choose with)
    st.show first
    doAssert st.settle(st.sessions.len == 1 and st.panel.laidOut and st.panel.layers.len > 0 and
      st.jobs.active.len == 0)
    doAssert st.panel.layout.traces == 63

    block offReadsAtOnce:
      st.show second
      doAssert not st.panel.templateWait, "nothing to wait for with the option off"
      doAssert st.settle(st.sessions.len > 0 and st.sessions[^1].path == second and
        st.panel.laidOut and st.panel.layout.traces == 63)
      doAssert st.recordQc.key.file == NoSession, "no check with the option off"

    st.filter(TraceFilter(seismic: true, templateOnly: true))
    doAssert st.settle(st.plan.known and st.panel.laidOut and st.panel.layout.traces == 30)

    block stepping:
      var seen: seq[int]
      var loads = 0
      var waited = false
      var was = st.panel.laidOut
      template note() =
        let p = st.panel
        waited = waited or p.templateWait
        if p.templateWait: doAssert st.plan.waiting and not p.laidOut
        if p.laidOut and p.layout.traces > 0:
          seen.add p.layout.traces
        if p.laidOut and not was: inc loads
        was = p.laidOut
      st.show first
      note()
      let done = st.settle((note(); st.panel.laidOut and st.panel.layout.traces == 30 and
        st.jobs.active.len == 0))
      let rev = st.recordQc.revision
      for frame in 0 ..< 200:
        discard st.drainInbox()
        note()
      doAssert waited
      for n in seen:
        doAssert n == 30, "a layout of " & $n & " traces was seen"
      doAssert done, "the record was not laid out with its 30 traces"
      doAssert loads == 1, "one read of the record: " & $loads
      doAssert st.jobs.active.len == 0 and not st.panel.templateWait
      doAssert st.recordQc.revision == rev, "the check is not made again"

    block stopped:
      # held in a step, the check is running when it is cancelled; it looks for a cancel
      # after each part of the samples, which it reads for the clipped traces
      const Step = "reading the record"
      var s = st.settings
      s.map.filters = {mfClipped}
      st.apply Command(kind: ckSettings, settings: s)
      doAssert st.settle(st.recordQc.hits[mfClipped].state == fsDone and
        st.jobs.active.len == 0)
      installSteps()
      defer: setJobHook(nil)
      holdStep(Step)
      st.show second
      doAssert st.settle(st.recordQc.job != NoJob and st.recordQc.job in inStep(Step))
      doAssert st.panel.templateWait
      doAssert st.jobs.cancel(st.recordQc.job)
      releaseStep(Step)
      doAssert st.settle(st.panel.laidOut and not st.panel.templateWait and
        st.jobs.active.len == 0), "the plot waits for a stopped check"
      let n = st.panel.layout.traces
      doAssert st.recordQc.hits[mfUnlisted].state == fsNotChecked and n == 63,
        "a stopped check shows every trace: " & $n
      let rev = st.recordQc.revision
      for frame in 0 ..< 200: discard st.drainInbox()
      doAssert st.recordQc.revision == rev, "a stopped check is not made again"

    block offWhileWaiting:
      st.show first
      doAssert st.settle(st.panel.templateWait or st.panel.laidOut and st.panel.layout.traces == 30)
      st.filter(TraceFilter(seismic: true))
      doAssert not st.panel.templateWait
      doAssert st.settle(st.panel.laidOut and st.panel.layout.traces == 63 and
        st.jobs.active.len == 0)

when isMainModule:
  main()
