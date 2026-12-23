## "This record's recorded reference": the record's trace with the vibrator reference code
## (21) as the reference of a cross-correlation and an envelope, chosen in the window,
## nothing stored in the archive. It is never chosen by itself: with no project
## reference a correlation still says "No reference is chosen" until the choice is
## made.
##
## Deleting the project choice used to erase an own-reference correlation and put a
## deletion notice on a vibrator signature using its recorded trace.
## Accepting a named answer without clearing goneNote kept the deletion notice over it.
## Clearing it only for an answer that names a reference kept it over a record pilot's and the
## recorded reference's; clearing it for any answer lost it to one asked before the deletion.
## Following a new choice after close used to name it on an empty correlation.
## With a file closed, a rename or an unrelated deletion used to blank every window, a choice
## blanked those that do not use it, and a deletion left its name on the correlation.
##
## - correlation on the baseplate trace: no reference chosen at first; with
##   `fileReference` it draws, against "This record's recorded reference (FFID 1,
##   auxiliary trace 1)";
## - envelope: its phase against the reference is the reference trace's, named so;
## - the same choice on a second record whose reference is auxiliary trace 2 names
##   that trace, on a cross-correlation and an envelope;
## - the same choice on a record without the code says why and draws nothing;
## - `hasFileReference` and `vibReferencePlace` find the trace.
##
## Seen to fail: with `chosenReferenceFor` ignoring `fileReference`, the correlation
## still said "No reference is chosen".
## With the old whole-record message, the trace 65 case failed to report the scan limit.
## Broken to see it fail: the length condition of `noFileReference` forced to "first 64" (the
## 4-trace record failed), and the option row's whyNot put back to its own sentence (the
## trace 65 record failed). With the bar left as the kind only, the correlation and the
## envelope still said "This record's recorded reference" and "This record's aux reference".
##
## Writing the name on request showed FFID 9 over both FFID 8 results. Keeping it on
## close left FFID 9 under the project's reference after the request was refused.

import std/[assertions, importutils, json, os, sequtils, strutils]
import parseSEG
import viewSEG/core/[analysis, explain, inbox, optiondocs, plotdocs, references, state]
import utils/[chosenref, fixtures, vibfiles, waiting]
from viewSEG/remote/tools import stateReport
from viewSEG/remote/toolargs import Frontend

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); cond))

proc answered(st: AppState; w: int): bool =
  not st.plots[w].waiting and st.plots[w].result.gen > 0 and
    st.plots[w].result.gen == st.plots[w].asked

proc referenceRow(st: AppState; w: int): OptionDoc =
  if st.plots[w].view == avCorrelation: st.correlationRow(st.plots[w], cwReference)
  else: st.envelopeRow(st.plots[w], eoReference)

proc shownReference(st: AppState; w: int): string =
  st.referenceRow(w).value

proc expectOwnReference(st: AppState; w: int; full: string) =
  ## The bar and Explain name `full`, and no reader appends the record and trace again.
  doAssert st.plots[w].reference == full, st.plots[w].reference
  doAssert st.shownReference(w) == full, st.shownReference(w)
  doAssert full & " (" notin st.plots[w].reference
  let n = max(st.plots[w].result.plots.len, 1)
  var named = false
  for pane in 0..<n:
    let explained = st.explainPane(st.plots[w], pane)
    doAssert full & " (" notin explained, explained
    if "Against the reference " & full in explained: named = true
  doAssert named, st.explainWindow(st.plots[w])
  if st.plots[w].view == avCorrelation and st.plots[w].result.plots.len > 0:
    let title = st.plots[w].result.plots[0].title
    doAssert title == "How well each trace matches " & full & ", by time shift", title
    doAssert full & " (" notin title

proc agentReference(st: AppState; w: int): string =
  let read = parseJson(parseJson(st.stateReport(Frontend(),
    """{"parts":["plots"]}"""))["content"][0]["text"].getStr)
  result = read["plots"][w]["reference"].getStr

proc shown(st: AppState; w: int): tuple[plots: int; name, agent, problem, note, gone,
    explained: string] =
  ## What window `w` shows and says: its count of plots, and its words on the bar, for the
  ## agent and in Explain.
  let window = st.plots[w]
  (window.result.plots.len, window.reference, st.agentReference(w), window.result.problem,
    window.result.note, window.goneNote, st.explainWindow(window))

proc expectNoReference(st: AppState; w: int; whyNot: string) =
  ## The bar, the agent's rows and Explain name no reference and do not say that none is
  ## chosen; the row is unavailable for the reason `whyNot` ("" while nothing is known).
  let at = $st.plots[w].view & " " & $w & ": "
  let row = st.referenceRow(w)
  doAssert row.value == "", at & "the bar says " & row.value
  doAssert not row.available and row.whyNot == whyNot, at & $row.available & " " & row.whyNot
  doAssert st.agentReference(w) == "", at & st.agentReference(w)
  let explained = st.explainWindow(st.plots[w])
  doAssert "No reference is chosen" notin explained, at & explained
  doAssert "Against the reference" notin explained, at & explained

proc expectUnavailable(st: AppState; w: int; name, whyNot: string) =
  ## The row names the project's reference `name`, unavailable for the reason `whyNot`.
  let row = st.referenceRow(w)
  let at = $st.plots[w].view & " " & $w & ": "
  doAssert row.value == ProjectReferencePrefix & name, at & row.value
  doAssert not row.available and row.whyNot == whyNot, at & $row.available & " " & row.whyNot
  doAssert st.agentReference(w) == name, at & st.agentReference(w)

proc expectNoneChosen(st: AppState; w: int) =
  ## Correlation `w` says that no reference is chosen, on its bar, in its row and in Explain.
  let row = st.referenceRow(w)
  doAssert row.value == ProjectReferencePrefix & "none", row.value
  doAssert not row.available and row.whyNot == NoReferenceChosen, row.whyNot
  doAssert "No reference is chosen." in st.explainWindow(st.plots[w])

proc generate(st: var AppState; name: string): string =
  ## Stores a sweep `name` at the first open file's interval, and returns its id.
  let dtMs = st.sessions[0].filePtr[].traceKeys(0).intervalUs / 1000
  st.apply Command(kind: ckGenerateReference, refGenerate: GeneratedReference(name: name,
    law: rlLinear, f1Hz: 8, f2Hz: 40, durationMs: 100, dtMs: dtMs, amplitude: 1))
  doAssert st.settle(st.references.entries.anyIt(it.name == name)), name & " was not stored"
  result = st.references.entries.filterIt(it.name == name)[0].id

proc openArchived(st: var AppState; fx: Fixtures; path: string): int =
  ## Shows the file at `path` with a reference archive ready, and returns its first trace.
  st.readyArchive(fx.dir / "refs")
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and
    st.referencesLoaded)
  result = st.sessions[0].base

proc openReferences(st: var AppState; base: int; own: bool) =
  for view in [avCorrelation, avEnvelope, avVibrator]:
    let traces = if view == avVibrator: @[base, base + 1, base + 2, base + 3] else: @[base + 1]
    st.apply Command(kind: ckOpenPlot, plotView: view, plotTraces: traces)
    if own:
      let w = st.plots.high
      var params = st.plots[w].params
      if view == avVibrator: params.projectReference = false
      else: params.fileReference = true
      st.apply Command(kind: ckPlotDisplay, plot: st.plots[w].id, plotParams: params)
  doAssert st.settle((0..st.plots.high).allIt(st.answered(it)))

proc main*() =
  block closed_file_cannot_use_a_new_choice:
    withFixtures fx:
      var st = initAppState()
      let base = st.openArchived(fx, fx.vibFourSegy())
      let sweepA = st.generate("sweep A")
      let sweepB = st.generate("sweep B")
      st.apply Command(kind: ckSelectReference, refId: sweepA)
      st.openReferences(base, false)
      st.openReferences(base, true)
      for w in 0..5:
        doAssert st.plots[w].result.plots.len > 0
      st.apply Command(kind: ckClose, file: st.sessions[0].id)
      doAssert st.settle(st.sessions.len == 0)
      let recorded = st.shown(5)
      doAssert recorded.plots > 0
      st.apply Command(kind: ckSelectReference, refId: sweepB)
      for w in 0..4:
        let window = st.plots[w]
        doAssert window.reference == "", "closed plot named " & window.reference
        doAssert window.result.problem == NoFilePilot, "missing closed-file reason"
        doAssert window.result.view == window.view
        doAssert window.result.plots.len == 0
        if window.view == avVibrator:
          doAssert st.agentReference(w) == ""
          doAssert "sweep A" notin st.explainWindow(window)
          doAssert "sweep B" notin st.explainWindow(window)
        else:
          st.expectNoReference(w, NoFilePilot)
      doAssert st.shown(5) == recorded, "a choice it does not use changed a recorded reference"
      st.apply Command(kind: ckSelectReference, refId: "")
      st.expectNoneChosen(0)
      for w in 1..4:
        doAssert st.plots[w].result.problem == NoFilePilot, $w & " " & st.plots[w].result.problem
      doAssert st.shown(5) == recorded, "None changed a recorded reference"
      discard st.shutdown()

  block a_closed_file_follows_only_the_choice:
    type Event = enum
      renamed = "sweep A renamed", otherDeleted = "sweep B deleted", noneChosen = "None chosen",
      deleted = "sweep A deleted"
    for event in Event:
      withFixtures fx:
        var st = initAppState()
        let base = st.openArchived(fx, fx.vibFourSegy())
        let sweepA = st.generate("sweep A")
        let sweepB = st.generate("sweep B")
        st.apply Command(kind: ckSelectReference, refId: sweepA)
        # 0 to 2 use the project's reference, 3 to 5 the record's own, 6 none; 7 is frozen,
        # 8 and 9 (the record's own) only until the file is closed, so they keep their plots
        st.openReferences(base, false)
        st.openReferences(base, true)
        st.apply Command(kind: ckOpenPlot, plotView: avEnvelope, plotTraces: @[base + 1])
        var itself = st.plots[6].params
        itself.phaseAgainst = paSelf
        st.apply Command(kind: ckPlotDisplay, plot: st.plots[6].id, plotParams: itself)
        st.apply Command(kind: ckOpenPlot, plotView: avVibrator,
          plotTraces: @[base, base + 1, base + 2, base + 3])
        var project = st.plots[7].params # a new window opens with the last one's options
        project.projectReference = true
        st.apply Command(kind: ckPlotDisplay, plot: st.plots[7].id, plotParams: project)
        for view in [avCorrelation, avEnvelope]:
          st.apply Command(kind: ckOpenPlot, plotView: view, plotTraces: @[base + 1])
          var own = st.plots[st.plots.high].params
          (own.fileReference, own.phaseAgainst) = (true, paReference)
          st.apply Command(kind: ckPlotDisplay, plot: st.plots[st.plots.high].id, plotParams: own)
        doAssert st.settle((0..9).allIt(st.answered(it)))
        doAssert "sweep A" in st.plots[7].reference, st.plots[7].reference
        st.apply Command(kind: ckPlotDisplay, plot: st.plots[7].id, plotParams: project,
          plotFrozen: true)
        for frozen in [true, false]:
          for w in 8..9:
            st.apply Command(kind: ckPlotDisplay, plot: st.plots[w].id,
              plotParams: st.plots[w].params, plotFrozen: frozen)
          if frozen:
            st.apply Command(kind: ckClose, file: st.sessions[0].id)
            doAssert st.settle(st.sessions.len == 0)
        doAssert not st.plots[8].frozen and not st.plots[9].frozen
        for w in [0, 1, 2, 5, 6, 7, 8, 9]:
          doAssert st.plots[w].result.plots.len > 0, $w & " lost its plots with the file"
        doAssert st.plots[3].result.problem == NoFilePilot and
          st.plots[4].result.problem == NoFilePilot
        let before = (0..9).mapIt(st.shown(it))
        case event
        of renamed:
          st.apply Command(kind: ckRenameReference, refId: sweepA, refNewName: "sweep C")
          doAssert st.settle(st.references.entries.anyIt(it.name == "sweep C"))
        of otherDeleted:
          st.apply Command(kind: ckDeleteReference, refId: sweepB)
          doAssert st.settle(st.references.entries.len == 1)
        of noneChosen: st.apply Command(kind: ckSelectReference, refId: "")
        of deleted:
          st.apply Command(kind: ckDeleteReference, refId: sweepA)
          doAssert st.settle(st.chosenReference == "")
        for w in [3, 4, 5, 6, 8, 9]:
          doAssert st.shown(w) == before[w], $event & ": window " & $w & " shows " & $st.shown(w)
        if event in {renamed, otherDeleted}:
          for w in 0..2:
            doAssert st.shown(w) == before[w], $event & ": window " & $w & " shows " &
              $st.shown(w)
        else:
          for w in 0..2:
            doAssert st.plots[w].result.plots.len == 0, $event & ": old curves in window " & $w
            doAssert st.plots[w].reference == "", $event & ": window " & $w & " names " &
              st.plots[w].reference
            doAssert st.plots[w].goneNote == "", $event & ": " & st.plots[w].goneNote
          st.expectNoneChosen(0)
          st.expectNoReference(1, NoFilePilot)
          doAssert st.plots[2].result.problem == NoFilePilot, st.plots[2].result.problem
        doAssert st.plots[7].result.plots.len == before[7].plots
        doAssert ("sweep A" in st.plots[7].goneNote) == (event == deleted),
          $event & ": the frozen window says " & st.plots[7].goneNote
        discard st.shutdown()

  block a_closed_plot_made_without_the_choice_stays:
    # The windows are set to the project's reference, and none was chosen: the envelope is
    # the trace's own, the vibrator signature is against its recorded trace.
    withFixtures fx:
      var st = initAppState()
      let base = st.openArchived(fx, fx.vibFourSegy())
      let sweepA = st.generate("sweep A")
      st.openReferences(base, false)
      st.apply Command(kind: ckClose, file: st.sessions[0].id)
      doAssert st.settle(st.sessions.len == 0)
      let before = (0..2).mapIt(st.shown(it))
      doAssert before[1].plots > 0 and before[2].plots > 0
      st.apply Command(kind: ckSelectReference, refId: sweepA)
      st.expectNoReference(0, NoFilePilot)
      for w in 1..2:
        doAssert st.shown(w) == before[w], "window " & $w & " shows " & $st.shown(w)
      discard st.shutdown()

  block a_file_closed_before_the_first_answer:
    # A window that uses the project's reference follows a later choice; one that uses the
    # recorded reference keeps its reason.
    withFixtures fx:
      privateAccess(AppState)
      var st = initAppState()
      let base = st.openArchived(fx, fx.vibFourSegy())
      let sweepA = st.generate("sweep A")
      for project in [true, false]:
        var params = AnalysisParams()
        params.projectReference = project
        st.apply Command(kind: ckOpenPlot, plotView: avVibrator,
          plotTraces: @[base, base + 1, base + 2, base + 3])
        st.apply Command(kind: ckPlotDisplay, plot: st.plots[st.plots.high].id,
          plotParams: params)
      st.apply Command(kind: ckClose, file: st.sessions[0].id)
      var mail: seq[Msg] = @[]
      st.inbox.drainInto(mail) # an answer may have been posted already: it is lost here
      for m in mail.mitems:
        if m.kind != mkAnalysis: st.inbox.poster.post move m
      doAssert st.settle(st.sessions.len == 0)
      const closed = "its file was closed"
      for w in 0..1: doAssert st.plots[w].result.problem == closed, st.plots[w].result.problem
      st.apply Command(kind: ckSelectReference, refId: sweepA)
      doAssert st.plots[0].result.problem == NoFilePilot, st.plots[0].result.problem
      doAssert st.plots[1].result.problem == closed, st.plots[1].result.problem
      discard st.shutdown()

  block replacement_retires_deletion_notice:
    withFixtures fx:
      var st = initAppState()
      let base = st.openArchived(fx, fx.vibFourSegy())
      let sweepA = st.generate("sweep A")
      let sweepB = st.generate("sweep B")
      st.apply Command(kind: ckSelectReference, refId: sweepB)
      st.openReferences(base, false)
      st.apply Command(kind: ckDeleteReference, refId: sweepB)
      doAssert st.settle(st.chosenReference == "")
      doAssert st.plots[2].waiting, "the vibrator signature was not asked again"
      for w in [0, 2]:
        doAssert "sweep B" in st.plots[w].goneNote, "the deletion notice left too early"
      # the recorded reference has no archive name, and its answer ends the notice too
      doAssert st.settle(st.answered(2))
      doAssert st.plots[2].reference == "" and st.plots[2].result.plots.len > 0
      doAssert st.plots[2].goneNote == "", "the notice outlived the recorded reference's answer"
      doAssert "sweep B" in st.plots[0].goneNote, "nothing was asked for the correlation yet"
      st.apply Command(kind: ckSelectReference, refId: sweepA)
      doAssert st.settle(st.answered(0) and st.answered(2))
      for w in [0, 2]:
        let answer = st.plots[w].result
        doAssert "sweep A" in answer.reference and answer.plots.len > 0
        doAssert st.plots[w].goneNote == "", "the deletion notice hid the new answer"
        doAssert answer.note.len > 0 and "sweep B" notin answer.note, answer.note
      discard st.shutdown()

  block a_record_pilot_retires_the_notice:
    withFixtures fx:
      var st = initAppState()
      let base = st.openArchived(fx, fx.vibFourSegy())
      let sweepA = st.generate("sweep A")
      st.apply Command(kind: ckPilotReference, refFromRecord: PilotRule(name: "record pilot",
        aux: true, trace: 1, startMs: 0, spanMs: 1000))
      doAssert st.settle(st.references.entries.len == 2)
      let pilot = st.references.entries.filterIt(it.name == "record pilot")[0].id
      st.apply Command(kind: ckSelectReference, refId: sweepA)
      st.openReferences(base, false)
      st.apply Command(kind: ckDeleteReference, refId: sweepA)
      doAssert st.settle(st.chosenReference == "")
      for w in [0, 2]: doAssert "sweep A" in st.plots[w].goneNote
      st.apply Command(kind: ckSelectReference, refId: pilot)
      doAssert st.settle((0..2).allIt(st.answered(it)))
      for w in [0, 2]:
        doAssert st.plots[w].result.plots.len > 0
        doAssert st.plots[w].goneNote == "", "window " & $w & " still says " & st.plots[w].goneNote
      doAssert st.plots[2].reference == "", st.plots[2].reference
      discard st.shutdown()

  block an_answer_asked_before_the_deletion_keeps_the_notice:
    # Both messages are held back, then taken in one drain with the deletion first.
    withFixtures fx:
      privateAccess(AppState)
      var st = initAppState()
      let base = st.openArchived(fx, fx.vibFourSegy())
      let sweepA = st.generate("sweep A")
      st.apply Command(kind: ckSelectReference, refId: sweepA)
      st.apply Command(kind: ckOpenPlot, plotView: avVibrator,
        plotTraces: @[base, base + 1, base + 2, base + 3])
      st.apply Command(kind: ckDeleteReference, refId: sweepA)
      var others, analyses, posted: seq[Msg] = @[]
      proc bothPosted(): bool =
        st.inbox.drainInto(posted)
        for m in posted.mitems:
          if m.kind == mkAnalysis: analyses.add move m
          else: others.add move m
        result = analyses.len > 0 and
          others.anyIt(it.kind == mkReferences and it.refNews.act == raDeleted)
      doAssert waitUntil(bothPosted())
      for m in others.mitems: st.inbox.poster.post move m
      for m in analyses.mitems: st.inbox.poster.post move m
      discard st.drainInbox()
      doAssert st.chosenReference == "" and "sweep A" in st.plots[0].reference
      doAssert st.plots[0].waiting, "the vibrator signature was not asked again"
      doAssert "sweep A" in st.plots[0].goneNote, "the deleted reference's answer ended the notice"
      doAssert st.settle(st.answered(0))
      doAssert st.plots[0].reference == "" and st.plots[0].goneNote == "", st.plots[0].goneNote
      discard st.shutdown()

  block deletion_keeps_record_references:
    withFixtures fx:
      var st = initAppState()
      let base = st.openArchived(fx, fx.vibFourSegy())
      let choice = st.generate("sweep A")
      st.apply Command(kind: ckSelectReference, refId: choice)
      st.openReferences(base, true)
      let counts = st.plots.mapIt(it.result.plots.len)
      let names = st.plots.mapIt(it.reference)
      doAssert counts.allIt(it > 0)
      doAssert names.allIt("sweep A" notin it)
      st.apply Command(kind: ckDeleteReference, refId: choice)
      doAssert st.settle(st.chosenReference == "")
      for w in 0..2:
        doAssert st.plots[w].result.plots.len == counts[w], "deletion erased a record plot"
        doAssert st.plots[w].reference == names[w]
        doAssert st.plots[w].result.problem == ""
        doAssert st.plots[w].goneNote == "", "deletion marked a record plot"
      discard st.shutdown()

  block no_answer_names_no_reference:
    withFixtures fx:
      var st = initAppState()
      let base = st.openArchived(fx, fx.vibFourSegy())
      const views = [avCorrelation, avEnvelope]
      # none chosen: a correlation refuses at once; an envelope has no answer yet
      for view in views: st.apply Command(kind: ckOpenPlot, plotView: view, plotTraces: @[base + 1])
      st.expectNoneChosen(0)
      st.expectNoReference(1, "")
      doAssert st.settle(st.answered(0) and st.answered(1))
      st.expectNoneChosen(0)
      doAssert st.referenceRow(1).value == "" and st.referenceRow(1).whyNot == ChooseReference
      let sweepA = st.generate("sweep A")
      st.apply Command(kind: ckSelectReference, refId: sweepA)
      # the refusal stays with its answer while the chosen one is awaited
      doAssert st.plots[0].waiting and st.plots[1].waiting
      st.expectNoneChosen(0)
      doAssert st.referenceRow(1).value == "" and st.referenceRow(1).whyNot == ChooseReference
      # chosen, and not answered yet
      for view in views: st.apply Command(kind: ckOpenPlot, plotView: view, plotTraces: @[base + 1])
      for w in 2..3:
        doAssert st.plots[w].waiting and st.plots[w].result.gen == 0
        st.expectNoReference(w, "")
      doAssert st.settle((0..3).allIt(st.answered(it)))
      for w in 0..3:
        let row = st.referenceRow(w)
        doAssert row.value == ProjectReferencePrefix & "sweep A" and row.available and
          row.whyNot == "", $w & " " & row.value & " " & row.whyNot
      # a window with no trace yet: its reason is what to click
      st.apply Command(kind: ckOpenPlot, plotView: avCorrelation)
      st.apply Command(kind: ckOpenPlot, plotView: avEnvelope)
      st.expectNoReference(4, awaitingWords(avCorrelation))
      st.expectNoReference(5, awaitingWords(avEnvelope))
      # and stays it through a choice
      st.apply Command(kind: ckSelectReference, refId: "")
      st.expectNoReference(4, awaitingWords(avCorrelation))
      st.expectNoReference(5, awaitingWords(avEnvelope))
      discard st.shutdown()

  block a_closed_record_pilot_names_no_reference:
    withFixtures fx:
      var st = initAppState()
      let base = st.openArchived(fx, fx.vibFourSegy())
      st.apply Command(kind: ckPilotReference, refFromRecord: PilotRule(name: "record pilot",
        aux: true, trace: 1, startMs: 0, spanMs: 1000))
      doAssert st.settle(st.references.entries.len == 1)
      st.apply Command(kind: ckSelectReference, refId: st.references.entries[0].id)
      st.apply Command(kind: ckOpenPlot, plotView: avCorrelation, plotTraces: @[base + 1])
      st.apply Command(kind: ckOpenPlot, plotView: avEnvelope, plotTraces: @[base + 1])
      doAssert st.settle(st.answered(0) and st.answered(1))
      for w in 0..1:
        doAssert "record pilot (" in st.shownReference(w), st.shownReference(w)
      st.apply Command(kind: ckClose, file: st.sessions[0].id)
      doAssert st.settle(st.sessions.len == 0)
      for w in 0..1:
        doAssert st.plots[w].result.problem == NoFilePilot, st.plots[w].result.problem
        st.expectNoReference(w, NoFilePilot)
      discard st.shutdown()

  block a_refused_reference_keeps_its_reason_until_the_next_answer:
    withFixtures fx:
      var st = initAppState()
      let base = st.openArchived(fx, fx.vibFourSegy())
      let sweepA = st.generate("sweep A")
      let sweepB = st.generate("sweep B")
      let at = st.references.findId(sweepB)
      removeFile(st.referencesHome / st.references.entries[at].file)
      st.apply Command(kind: ckSelectReference, refId: sweepB)
      st.apply Command(kind: ckOpenPlot, plotView: avCorrelation, plotTraces: @[base + 1])
      st.apply Command(kind: ckOpenPlot, plotView: avEnvelope, plotTraces: @[base + 1])
      doAssert st.settle(st.answered(0) and st.answered(1))
      let notUsed = st.plots[1].result.notUsed
      doAssert "no longer in the archive" in notUsed, notUsed
      st.expectUnavailable(0, "sweep B", st.plots[0].result.problem)
      st.expectUnavailable(1, "sweep B", notUsed)
      st.apply Command(kind: ckDeleteReference, refId: sweepB)
      doAssert st.settle(st.chosenReference == "")
      doAssert st.plots[1].waiting, "the envelope was not asked again"
      st.expectUnavailable(1, "sweep B", notUsed)
      st.expectUnavailable(0, "sweep B", referenceGone("sweep B"))
      doAssert st.settle(st.answered(1))
      st.apply Command(kind: ckSelectReference, refId: sweepA)
      doAssert st.plots[0].waiting
      st.expectUnavailable(0, "sweep B", referenceGone("sweep B"))
      doAssert st.settle(st.answered(0) and st.answered(1))
      for w in 0..1:
        doAssert st.referenceRow(w).value == ProjectReferencePrefix & "sweep A"
        doAssert st.referenceRow(w).available
      discard st.shutdown()

  block a_deleted_reference_leaves_with_its_result:
    withFixtures fx:
      var st = initAppState()
      let base = st.openArchived(fx, fx.vibFourSegy())
      let sweepB = st.generate("sweep B")
      st.apply Command(kind: ckSelectReference, refId: sweepB)
      for _ in 0..1:
        st.apply Command(kind: ckOpenPlot, plotView: avVibrator,
          plotTraces: @[base, base + 1, base + 2, base + 3])
      doAssert st.settle(st.answered(0) and st.answered(1))
      const named = "sweep B (archive)"
      for w in 0..1: doAssert st.agentReference(w) == named, st.agentReference(w)
      st.apply Command(kind: ckPlotDisplay, plot: st.plots[0].id,
        plotParams: st.plots[0].params, plotFrozen: true)
      let kept = st.plots[0].result.plots.len
      doAssert kept > 0
      st.apply Command(kind: ckDeleteReference, refId: sweepB)
      doAssert st.settle(st.chosenReference == "")
      doAssert st.plots[1].waiting, "the vibrator signature was not asked again"
      doAssert st.agentReference(1) == named, "the name left before its result"
      doAssert st.settle(st.answered(1))
      doAssert st.agentReference(1) == "", st.agentReference(1)
      doAssert st.plots[0].result.plots.len == kept
      doAssert st.agentReference(0) == named, "a frozen window lost the name of its result: " &
        st.agentReference(0)
      discard st.shutdown()

  withFixtures fx:
    var st = initAppState()
    let path = fx.vibFourSegy()
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
    let base = st.sessions[0].base
    st.apply Command(kind: ckOpenPlot, plotView: avCorrelation, plotTraces: @[base + 1])
    doAssert st.settle(st.answered(0))
    doAssert st.plots[0].result.problem == NoReferenceChosen, st.plots[0].result.problem
    doAssert not st.plots[0].params.fileReference, "chosen by itself"
    doAssert st.hasFileReference(0)
    var p = st.plots[0].params
    p.fileReference = true
    st.apply Command(kind: ckPlotDisplay, plot: st.plots[0].id, plotParams: p)
    doAssert st.settle(st.answered(0) and st.plots[0].result.problem.len == 0 and
      st.plots[0].result.plots.len > 0), st.plots[0].result.problem
    const recorded = "This record's recorded reference (FFID 1, auxiliary trace 1)"
    st.expectOwnReference(0, recorded)
    doAssert st.agentReference(0) == recorded, st.agentReference(0)
    st.apply Command(kind: ckOpenPlot, plotView: avEnvelope, plotTraces: @[base + 1])
    doAssert st.settle(st.answered(1))
    var q = st.plots[1].params
    q.fileReference = true
    st.apply Command(kind: ckPlotDisplay, plot: st.plots[1].id, plotParams: q)
    doAssert st.settle(st.answered(1) and st.plots[1].result.problem.len == 0),
      st.plots[1].result.problem
    st.expectOwnReference(1, recorded)
    doAssert st.agentReference(1) == recorded, st.agentReference(1)
    doAssert st.plots[1].result.problem == "", st.plots[1].result.problem
    st.apply Command(kind: ckOpenPlot, plotView: avVibrator, plotTraces: @[base])
    doAssert st.settle(st.answered(2))
    doAssert st.vibReferencePlace(2) == 0
    # the file decides the name, the same for its one-trace and its four-trace window
    doAssert st.vibRefWords(st.plots[0]) == "the recorded reference"
    doAssert st.vibRefWords(st.plots[2]) == "the recorded reference"
    discard st.shutdown()

  withFixtures seismic:
    # a seismic record with an auxiliary trace of code 21: the aux reference, in a window of
    # one seismic trace and in a window of the four auxiliary traces alike. Seen to fail
    # with the name taken from the window (the four auxiliary traces read "recorded").
    var st = initAppState()
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: seismic.vibLongSegy())
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
    let base = st.sessions[0].base
    st.apply Command(kind: ckOpenPlot, plotView: avCorrelation, plotTraces: @[base + 4])
    st.apply Command(kind: ckOpenPlot, plotView: avVibrator,
      plotTraces: @[base, base + 1, base + 2, base + 3])
    doAssert st.vibRefWords(st.plots[0]) == "the aux reference"
    doAssert st.vibRefWords(st.plots[1]) == "the aux reference"
    var p = st.plots[0].params
    p.fileReference = true
    st.apply Command(kind: ckPlotDisplay, plot: st.plots[0].id, plotParams: p)
    doAssert st.settle(st.answered(0) and st.plots[0].result.problem.len == 0),
      st.plots[0].result.problem
    const aux = "This record's aux reference (FFID 6, auxiliary trace 1)"
    st.expectOwnReference(0, aux)
    doAssert st.agentReference(0) == aux, st.agentReference(0)
    st.apply Command(kind: ckOpenPlot, plotView: avEnvelope, plotTraces: @[base + 4])
    doAssert st.settle(st.answered(2))
    var q = st.plots[2].params
    q.fileReference = true
    st.apply Command(kind: ckPlotDisplay, plot: st.plots[2].id, plotParams: q)
    doAssert st.settle(st.answered(2) and st.plots[2].result.problem.len == 0),
      st.plots[2].result.problem
    st.expectOwnReference(2, aux)
    doAssert st.agentReference(2) == aux, st.agentReference(2)
    discard st.shutdown()

  withFixtures other:
    var st = initAppState()
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: other.vibPlainSegy())
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
    let base = st.sessions[0].base
    st.apply Command(kind: ckOpenPlot, plotView: avCorrelation, plotTraces: @[base + 1])
    doAssert st.settle(st.answered(0))
    doAssert not st.hasFileReference(0)
    var p = st.plots[0].params
    p.fileReference = true
    st.apply Command(kind: ckPlotDisplay, plot: st.plots[0].id, plotParams: p)
    doAssert st.settle(st.answered(0) and st.plots[0].result.problem == noFileReference(4)),
      st.plots[0].result.problem
    let row = st.fileReferenceRow(AnalysisWindow(id: st.plots[0].id), "correlation", true, "")
    doAssert row.whyNot == "None of this record's traces has trace identification code 21 " &
      "(the vibrator reference).", row.whyNot
    discard st.shutdown()
  withFixtures late:
    let path = late.dir / "late-reference.sgy"
    var writer = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1))
    var keys = initTraceKeys()
    (keys.record, keys.intervalUs, keys.t0Ms) = (1.0, 1000.0, 0.0)
    (keys.traceCode, keys.status) = (1'i16, tsLive)
    let samples = [1'f32, -1, 0.5, 0]
    for channel in 1..64:
      keys.channel = float64(channel)
      writer.writeTrace(keys, samples)
    (keys.channel, keys.traceCode, keys.status) = (65.0, 21'i16, tsAuxiliary)
    writer.writeTrace(keys, samples)
    let log = writer.close()
    doAssert log.len == 0, $log

    var st = initAppState()
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
    let base = st.sessions[0].base
    st.apply Command(kind: ckOpenPlot, plotView: avCorrelation, plotTraces: @[base, base + 64])
    doAssert st.settle(st.answered(0))
    doAssert st.vibReferencePlace(0) == 1
    doAssert not st.hasFileReference(0)
    var p = st.plots[0].params
    p.fileReference = true
    st.apply Command(kind: ckPlotDisplay, plot: st.plots[0].id, plotParams: p)
    doAssert st.settle(st.answered(0) and st.plots[0].result.problem != NoReferenceChosen)
    let problem = st.plots[0].result.problem
    doAssert problem == "None of this record's first 64 traces has trace identification code 21 " &
      "(the vibrator reference).", problem
    # the refusal is of the record's own reference, so the bar does not call it the project's
    doAssert st.shownReference(0) == "This record's aux reference", st.shownReference(0)
    doAssert not st.referenceRow(0).available and st.referenceRow(0).whyNot == problem
    doAssert st.agentReference(0) == "This record's aux reference", st.agentReference(0)
    let row = st.fileReferenceRow(AnalysisWindow(id: st.plots[0].id), "correlation", true, "")
    doAssert row.whyNot == problem, row.whyNot
    discard st.shutdown()
  withFixtures second:
    # the reference is the second auxiliary trace, so the bar cannot be a fixed "trace 1"
    let path = second.dir / "aux-trace-two.sgy"
    var writer = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1))
    var keys = initTraceKeys()
    (keys.record, keys.intervalUs, keys.t0Ms) = (8.0, 2000.0, 0.0)
    let samples = [1'f32, -1, 0.5, 0]
    (keys.channel, keys.traceCode, keys.status) = (1.0, 19'i16, tsAuxiliary)
    writer.writeTrace(keys, samples)
    (keys.channel, keys.traceCode, keys.status) = (2.0, 21'i16, tsAuxiliary)
    writer.writeTrace(keys, samples)
    (keys.channel, keys.traceCode, keys.status) = (3.0, 1'i16, tsLive)
    writer.writeTrace(keys, samples)
    keys.record = 9
    (keys.channel, keys.traceCode, keys.status) = (1.0, 21'i16, tsAuxiliary)
    writer.writeTrace(keys, samples)
    (keys.channel, keys.traceCode, keys.status) = (2.0, 1'i16, tsLive)
    writer.writeTrace(keys, samples)
    let log = writer.close()
    doAssert log.len == 0, $log
    var st = initAppState()
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
    let base = st.sessions[0].base
    st.apply Command(kind: ckOpenPlot, plotView: avCorrelation, plotTraces: @[base + 2])
    doAssert st.settle(st.answered(0))
    var p = st.plots[0].params
    p.fileReference = true
    st.apply Command(kind: ckPlotDisplay, plot: st.plots[0].id, plotParams: p)
    doAssert st.settle(st.answered(0) and st.plots[0].result.problem.len == 0 and
      st.plots[0].result.plots.len > 0), st.plots[0].result.problem
    const auxTwo = "This record's aux reference (FFID 8, auxiliary trace 2)"
    st.expectOwnReference(0, auxTwo)
    doAssert st.agentReference(0) == auxTwo, st.agentReference(0)
    st.apply Command(kind: ckOpenPlot, plotView: avEnvelope, plotTraces: @[base + 2])
    doAssert st.settle(st.answered(1))
    var q = st.plots[1].params
    q.fileReference = true
    st.apply Command(kind: ckPlotDisplay, plot: st.plots[1].id, plotParams: q)
    doAssert st.settle(st.answered(1) and st.plots[1].result.problem.len == 0),
      st.plots[1].result.problem
    st.expectOwnReference(1, auxTwo)
    doAssert st.agentReference(1) == auxTwo, st.agentReference(1)
    const auxOne = "This record's aux reference (FFID 9, auxiliary trace 1)"
    st.apply Command(kind: ckGather, panel: MainPanel, gather: 1)
    doAssert st.plots[0].waiting and st.plots[1].waiting
    for w in 0..1:
      st.expectOwnReference(w, auxTwo)
      doAssert st.agentReference(w) == auxTwo
    doAssert st.settle(st.answered(0) and st.answered(1))
    for w in 0..1:
      st.expectOwnReference(w, auxOne)
      doAssert st.agentReference(w) == auxOne
    q.fileReference = false
    st.apply Command(kind: ckPlotDisplay, plot: st.plots[1].id, plotParams: q)
    doAssert st.plots[1].waiting
    st.expectOwnReference(1, auxOne)
    q.fileReference = true
    st.apply Command(kind: ckPlotDisplay, plot: st.plots[1].id, plotParams: q)
    doAssert st.settle(st.answered(1))
    st.apply Command(kind: ckOpenPlot, plotView: avCorrelation, plotTraces: @[base + 4],
      plotParams: p)
    doAssert st.plots[2].waiting
    st.expectNoReference(2, "")
    st.apply Command(kind: ckClose, file: st.sessions[0].id)
    doAssert st.settle(st.sessions.len == 0)
    p.fileReference = false
    st.apply Command(kind: ckPlotDisplay, plot: st.plots[0].id, plotParams: p)
    doAssert "is not open any more, or busy: it shows what it had." in st.log[st.log.len - 1].text
    for w in 0..2:
      doAssert st.plots[w].result.plots.len == 0
      st.expectNoReference(w, st.plots[w].result.problem)
    discard st.shutdown()
  echo "tfilereference: ok"

when isMainModule:
  main()
