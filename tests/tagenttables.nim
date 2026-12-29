## Without the B row's availability checks, B was offered under Automatic or on a signature file.
## Closing before the envelope answered dropped its first pick and left no reference row
## for a trace with a closed file. Wait for both windows before checking those rows.
## Holding the previous gone count in the frontend hook while relisting a returned file
## failed "the gone count did not follow the File memory listing".
## Restoring "Open a removal confirmation in File memory" failed the confirmation reason check.
## Without registration, the named memoryOptions part is refused.
## Without registration, the named shortcutsOptions part is refused. Marking the filter
## unavailable fails "shortcuts.filter availability". Removing either check on the named
## read exposes it in the overview or in the program part.
## Leaving the filter sentence out of the Keyboard shortcuts section fails
## "agent-control.md does not say a filtered header may be off screen".
## With disabled File memory controls reported as available, the read fails "remove availability".
## With memory.remove and memory.old again reporting a reason the closed window cannot know
## ("Select a file in the list", "No listed files match the number of days"), the memoryOptions
## part fails its availability check and toptiondocs fails its closed-window row check.
## Calling a missing leap draft hook crashed the named read without a frontend.
## Reusing the date instructions for Apply failed the enabled tooltip check.
## Without archive registration the two-reference read is refused. Dropping the project
## or empty check exposes configuration entries or loses the reason. Dropping the named
## check leaks the archive. Ignoring the loaded flag loses the unread reason.
## Dropping either origin check mislabels a sweep or record rule.
## Separate wording lost the path or version for damaged and newer indexes. A folder in
## place of the index gave the empty archive reason and no read problem.
## Without the missing project reason, Slice asks for a template or set in a closed project.
## Without a written file check, Open the sliced file is available before a slice.
## Without sliceOptions the named read fails. Removing its selection checks leaks rows
## into the overview or another read. Dropping the availability, SEG-Y or chosen header
## check enables a header box that the dialog does not show.
## On the base, the named Generate read is refused. Ignoring the archive check
## makes Generate available while the dialog has nowhere to store a reference.
## Without the named-only check, Generate appears in the overview.
## Editing the shared archive header words fails the named sort explanation check.
## With the sort row's old Name label, the named read misses the additional sortable headers.
## Removing the reference read, exposing it in the overview or Project, and enabling
## Rename on an empty archive each fail the reference checks. Giving enabled controls
## a refusal also fails the check on Use.
## Omitting underlay from the chooser advice fails "crs.query omits a way to set a system".
## The old promise that every waiting file loads fails the conditional batch request check.
## Replacing "When files are waiting in the Files window" with "In the Files window" also fails it.
## The old limit advice fails "crs.use omits earlier choices in the limit".
## Leaving the generic retry advice fails the check for "load survey" on each waiting file.
## Removing "ask the user to apply the choice again" fails the other retry advice check.
## Restoring 30_000 after starting at 10_000 fails the busy wait restoration check.
## With the Files window advice back in explain, "crs.use changed the tooltip" fails.
## Dropping the source read failure or the advice to gather again left a null marks
## cell without the reason beside the affected file. The former note also omitted the
## reason for each new, identifying, unconfirmed and never-seen source.
## Retrying the indexed access while a content write was pending invalidated an unchanged frame.
## With the gather read refused or its target removed, both source marks missed their rows.
## With unknown rows rendered as arrays or their file note omitted, the unknown-source check
## failed. Omitting the revision's unknown ordinals hid a source becoming known with no
## marks. Without the name cap, the note named the sixth source instead of counting it.
##
## Compare: without the named part, "the named Compare read was refused".
## Removing either half of the named-only check exposes the rows in the wrong read.
## Leaving every Compare row unavailable fails "Compare swap unavailable with no traces".
## Settings: without the named part, "the named Settings read was refused".
## Removing either part-selection check exposes the Settings rows in the wrong read.
## Making the rows depend on inProject fails
## "Settings settings.units unavailable without a project".
## Project: without the named part, "the named Project read was refused". With Close project
## drawn with no project open, "Close project is offered with no project". With the project
## part reading the document's sensors, "the held sensor was not in project.sensors".
## New project: dropping or moving a row fails "New project rows are out of order". Dimming
## a row with no project or during a job fails the availability check. Giving Cancel a
## change fails "project.new.cancel must be user-only". The field-only changes fail after
## Allow once with "no folder was named for the project" or start creation without the
## restart consequence. With Update's relation-file
## refusal logged as an ignored command, "Update did not keep the relation-file sentence".
## With Apply's whyNot left empty when the counts differ,
## "an earlier output that does not fit gave no reason".
## Output: on the base, tagenttables fails "the named Output read was refused".
## Removing either part-selection check exposes Output in the wrong read. Without the project
## check, the pattern loses its reason. Without the SEG-Y check, the header controls are
## offered for SEG-D. With availability forced on, the held Correlated tick assertion fails.
## Omitting the Text header catalog checks fails "Delete was offered with an empty catalog"
## and "Save as new was offered at the template limit", respectively.
## Seen to fail: with projectSettingsJson reading the document's catalogs, "Held was not
## in project.textHeaders" (chosen "" and items empty at change).
## Seen to fail: with Save's change always offering a new name, "Save at the cap still
## offers a new name".
## Removing either half of their part-selection check exposes the rows in the overview or in
## an unrelated named read. Skipping the project reason check gives Delete the empty reason.
## The agent's tables of first-break picks and of geometry (`remote/tables`), without a window:
##
## On Windows the reserved name aux.sgy prevented fixture creation. Without
## shutdown in shotLogTable or projectSettings, the nested query kept the
## state alive and removing records.vsdb failed with a sharing violation.
## On Windows, outputOptionsNamed left the project it made open, so removing the
## fixture folder failed on output project/.lock (sharing violation). Seen to fail
## with that close left out. A failed row assertion skipped the trailing close, so
## the lock error hid the assertion. Seen to fail: with the deferred close removed,
## a forced miss of the first row check reported output project/.lock (sharing
## violation) instead of the row assertion. The close and settle now run on the way
## out while the project is still open. The same teardown applies to the Text header
## and Binary header project blocks, including when an assertion fails.
## seismicOptionsNamed left its survey file
## open, so removing that fixture folder failed once the project lock was gone.
##
## Adding the SNR sort choices made the old row numbers miss the Database controls.
## With the named Trace quality read omitted, "Trace quality options must be readable".
## Removing its named-only check, the no-scan reason, or the no-database reason fails
## the Trace quality options checks.
## Without the Missing traces named part, the read was refused. Omitting its named-only
## guard leaked it into the overview, and skipping the overview kept all its rows.
## Seen to fail: with Apply's reason left empty, "Apply's reason"; with the no-import reason
## left out, "a row of no import is held" (the Columns rows).
## Without the Columns command descriptions, "Apply does not say how to accept the staged map".
## With the Show Columns row kept, "a row that is no control of the window"; with a value
## row's change naming logPath and logMapped again, "describes the import's paths".
## Omitting the staged map lost the object Apply needs. Returning it unconditionally
## exposed a map with no import. Ignoring the job-count write left Cancel available.
## Without the field in valueChange, Delimiter did not say which field of the map it is.
##
## - the row builders on a hand-made result: every value is the program's own (`pickOf`,
##   `modelOf`, `differenceMs`, the rule's flags), a number the program lacks is `null`, never
##   0, with the row saying why; paging (offset, limit, past the end, the hard cap), the `only`
##   choices, the summary's counts and the residual's median and spread;
##   allowing the first-pass fallback judged a trace with an earlier onset, replacing the mask
##   made an ineligible trace comparable, and keeping that residual left it in the summary.
##   Omitting the explanation lost the pick row's reason or the map's unjudged count.
##   Omitting the record line's words lost a settled pick's other time, and omitting that time
##   from the revision made a change of it look unchanged. Reading the guided pass's other time
##   for a first-pass pick named an onset at 61.0 ms that pass never found.
##   Omitting the onset from the revision made a changed onset time look unchanged.
## - the sentences instead of rows: first breaks being made or failed, no model for a filter
##   that needs one, no record shown, the overlay off, no survey, a check that did not run;
## - the same from an `AppState` on a synthetic shot: the `state` tool's parts `picks` and
##   `geometry` give what `shownBreaks` and the file's keys hold, are offered in the tool list,
##   and are well-formed JSON; a bad argument is refused;
## - the strip's pixels (`core/pickstrip`): the plot's pixels the picks' positions and times
##   cover, for a plot turned either way and reversed or not, kept within the plot;
## - the receiver-position guide's calls on a shot of a survey: the check not run with its
##   reason, turned on at keep beside another filter, the disagreeing trace with its unit and
##   headers, and a check that cannot run without a survey.
##
## Also: the time base (`alignMs`, `editShiftMs`, `drawnPickMs`: an 8 ms edit shift moves the
## drawn pick, not the file time), a killed trace named as such and left out of `unpicked`,
## the guide of the picks, a `revision` that changes with the model, the program's own
## summary names, the offset unit of a join that replaced the offsets, a job that has the
## file to itself (a sentence, no keys read), paging's `next`, and `only` without a part.
##
## Without the named Shot log options read, it is refused on a bare frontend.
## Counting the raw layout keys makes Clear sort available for an absent column.
## Removing the running or empty-table export refusals loses those reasons from the read.
## Removing the no-shot-point refusal from shotSpsWhy loses NoSpsRows from the sps.run row and the
## command (seen: "sps.run for a table with no shot point").
## Seen to fail: with `snrDb` left out of `PickColumns`, the `picks` rows' `why` check (the
## columns shift); with `why` not saying "no SNR: " and the reason, the no-room row's check.
## Leaving out the SNR row values or errors failed the measured jobCounts row's SNR check.
## Seen to fail: with the `shotLog` part not adding its `table` (the line in `stateReport`
## that calls `shotTablePart` switched off), "key not found: table" in `shotLogTable`;
## with `projectJson` not adding the settings of `projectSettingsJson`, "key not found: sensors"
## in `projectSettings`; with a sensor row still named `component`, `value` and `unit`,
## "sensors still use the old names" in `projectSettings`;
## with a shot row not carrying `problems`, "key not found: problems" in `flaggedShotRow`;
## with a missing number written as 0.0, "a missing pick was 0.0"; with the
## off-model rows leaving out the far-off traces, "the off-model filter missed the far-off
## trace"; with a page one row too long, "two[\"returned\"].getInt == 2" failed; with the edit
## shift left out of the drawn pick, "the drawn pick is not the plot's"; with a killed trace
## counted as unpicked, "a killed trace is not unpicked"; with `revision` not hashing the model,
## "the revision did not change with the model"; with the unit taken from the header always,
## "the join's offsets are in the survey's unit"; with a reason shown for a trace that has a
## pick, "a trace that has a pick is not skipped"; with the picking job not recording its
## reasons, "killed" missing from the killed trace's flags; with the panel's places left out
## of `revision`, "the revision did not change with the positions"; with the guide's display
## example setting firstBreaks to false, "the guide did not turn on the overlay".
## With the guide following the selected Aux panel, "the guide did not turn on the overlay".
## With the guide leaving a missing pick in the flagged query, "the guide's skipped query
## missed the excluded traces" or "the guide's unpicked query missed the missing pick".
## With the guide asking for a strip without checking display.breakShowPicks, "the guide
## requested a strip with pick marks hidden".
## With the receiver guide's last query asking for all rows, "the guide's query did not give
## the disagreement alone".
## With the position check reported done after its filter is turned off (a rerun for another
## filter drops station moves), "the check is reported done with the filter off".
## With the flagged stations given every row from the offset whatever the page's limit, the
## overview check; with any of their three `notes` left out, the check of that reply.
##
## The trace rule and station move parts, seen to fail: without them, "parts: each is one of";
## with the list in the `project` part again, "the project part still lists the rules"; with
## each branch of `kept` and its note removed in turn (a failed write, no project,
## a change below keep, still opening), the check of that case; without the
## past-the-end note or the named-in-parts note, the check of that reply. A project with no
## id is given one at open and its lists are kept: with no id given, "of a project given an
## id".
## With the 300 ms busy-wait override removed, the failed move reports a 30 s wait instead of
## "waited up to 0.3 s".
##
## The stored job counts (`jobCounts`): pending, unavailable and failed say so in words;
## an empty table says no counts yet, a stale cursor says to start again; a page gives the
## CSV's columns and values, its revision, the summary and a `next` that binds the question
## (side, rows, sort, component) so `after` takes it back only for that question. A limit
## past the hard cap, an unknown side, component or argument, a broken `after`, and a cursor
## of another question are refused. With the page cap not checked in `countAskOf`, "a limit
## past the cap was taken"; with `after` not checked, "a broken after was taken"; with the
## question left out of the token, "a cursor made under another question was taken". One
## read per question is under way at a time: the same question does not send it again, an
## answer is taken only for a read under way, only for its own question and store, and kept
## for that question's later calls, each of which sends a fresh read. With the request id
## not compared in `take`, "another request's answer was taken"; with the question not
## compared in `poll`, "an answer held for one question was given for another"; with the
## answer given once, "the answer was not kept". Past `MaxCountQuestions` a new question
## drops one already answered: with the least recently asked dropped whatever it is, "a
## question still waited for was dropped"; with no bound, "more questions were kept than
## the bound". A call made while its question's read is under way sends a fresh read once
## that one lands: without it, "a call made while its read was under way had no read after
## it".
##
## Without registration of `seismicOptions`, "the named seismicOptions part was refused".
## With the part included in the overview, "the overview includes Seismic options".
## With the read using the rounded readout formatter, it reports 1.23 for 1.234.
## Without registration of `spectrumOptions`, "the named spectrumOptions part was refused"; with
## a row dropped from `spectrumDocs`, "the named read dropped a Spectrum row"; with the part in the
## overview, "the overview includes Spectrum options".
## Without registration of `mapOptions`, "the named mapOptions part was refused"; with a row
## dropped from `mapDocs`, "the named read dropped a Map row"; with the part in the overview,
## "the overview includes Map options".
## Without the named-part selection, "a different named part includes Seismic options".
## Without the empty-panel check, reading the start screen indexes an absent layer.
## Without the Raw disabled reason, "Raw is available without filters".
##
## With every Leap seconds row enabled, the leap.remove availability check fails.
## With Reload ignoring the settings folder, the leap.reload availability check fails.
## Without the named-only check, the overview includes the Leap seconds controls.
## Without the part selection check, the table read includes the Leap seconds controls.
## Leaving the leap generation changed makes the later file-open check in throughTheTool time out.
## Without registration of `leapSeconds`, the named state read is refused.
## Without the part's selection check, a request for `program` includes the leap table.
## With the window's NotSaved edited, "the unsaved leap table lost its path message".
## With a bare path when settings are absent, "the unsaved leap table lost its path message".
##
## Without registration of `projectDatabases`, its named state read is refused.
## Without its part selection check, a request for `project` includes the list.
## With the "Reading...", "could not be read", "No project database" or `NotReadText` words
## of `listStatus`/`readStatus` removed, projectDatabaseStatus (or projectDatabasesPart) fails;
## with `why` and `fromRecent` left out of the rows, projectDatabaseWords fails.
## With the shared `dpThis` wording edited, the open database's state words changed.

##
## Reopen, seen to fail when the named part was absent or included in the overview.
## Removing the no-file return indexed an empty session list. Removing the receiver-gather
## return failed "the option read offers to reopen a receiver gather".

## Correlation options fail when the named part is absent, the overview includes it, or its
## lags are not read from the window.
## Envelope options fail when the named part is absent, another window's rows are included,
## or the Phase row's value or availability is not read from the window.
## The reference rows' reasons (`referenceWhyNotIsTheHeldReason`), each seen to fail: with
## `envelopeOf` not keeping `notUsed`, "the envelope did not say why"; with the Envelope row
## available whenever the window names a reference, the row of the reference whose file is
## gone; with the reason cut at its first full stop, the 0.5 ms record's row ("...is 2 ms, this
## file is 0."); with the Correlation row not reading the answer's problem, the refused
## Correlation's row.
## Without the reference noun's trace check, empty windows index a missing trace.
## With the reference noun's open-file check removed, the closed record's row says "aux".
## Spectrogram options fail when the named part is absent, a different plot is included,
## or the named-only check is removed.

## Omitting stored FFT windows from spectrumDocs drops the stored FFT controls.

## Without registering fkOptions, "the named fkOptions part was refused".
## Removing either half of its named-part check leaks rows into the overview or another named read.
## Removing the F-K view check includes the Spectrogram window.
## Without registering vibratorOptions, "the named vibratorOptions part was refused".
## With the Details wording always using "the", empty Vibrator Details says "the reference".
## Removing the Vibrator view check in vibratorDocs includes the Spectrogram window's rows.
## Removing the `problem` check on the ground force's rows leaves them available.
## Removing the `problem` check on the 100 % force, Set from this sweep and target rows
## leaves them available.
## With the 100 % force row showing the stored newtons, "1000 lbf was 4448.22162".
## With the Ref row naming the trace, "Plan 1 was not the shown reference".
## With signature M polarity still offered, "signature mass polarity was offered".
## With Set from this sweep naming forceHundredPct while judging the made force,
## "the made force was given forceHundredPct".
## With Reset still saying targetPct 100 on a signature file, "a signature reset kept a target".
## With Judge set describing agent levels, "Judge set should explain project storage in field
## terms". With the units row always following the masses, ".vib kg | lb row should follow
## job.reaction".
## With the settings row omitting the wheel's findings, "the settings row omitted the finding".
## With the Ref row adding the tips of the combo's entries, "the Ref row said more than its
## name cell".
## With the settings row's findings added whether or not the window has a verdict, "an
## unjudged .vib's settings row kept findings".
## With Roles... offered on a SEG-Y window, "Roles... was offered on a SEG-Y window".
## With the kg and lb row omitted, "the units row was not the Units setting".
## With Advanced offered on a SEG-Y window, "Advanced was offered on a SEG-Y window".
## With the force scale offered on a SEG-Y window, "the force scale was offered on SEG-Y".
## With a .vib force scale naming datCountsPerLbf, "the .vib scale named the .dat field".
## With job weights offered without a project, "job weights were offered without a project".
## With the judge row ignoring a held problem, "the judge row did not give the held problem".
## With a limit box using scientific notation, "1e-05 was".
## With a limit change missing the closing brace, "a limit change dropped the brace".
## With the busy wait of the records thread left at its 30 s, the failed moves write
## ("the write did not fail") can outlast the 60 s every wait is given on a loaded machine.

## Headers: putting the named part in the overview fails "the named read appeared in the
## overview". The old rows fail the pair command, held Graph and Find, replacement arrays,
## Copy actions, sort row, gather refusal and absent paging checks.
## Removing the overlay check for stored marks made the picks table give the wrong reason.
## With an unsearched record treated as a searched record of zero traces, the correlation
## and envelope file-reference rows lost their selection prompts.
## Removing the prompt fallback also fails "empty windows must give their selection prompts".
## Removing the phase restriction's reason fails "the phase restriction must take precedence".

import std/[assertions, atomics, importutils, json, math, monotimes, options, os, sequtils,
  strutils, tables, times]
import parseSEG
import parseSSDAT
import parseSSVIB
from viewSEG/core/agentask import aaOnce, answer, takeAsks
from viewSEG/core/coords import HaveCoords
import viewSEG/core/[agentlevel, edits, firstbreaks, geometry, inspector, jobs, join, mapkinds,
  orientation,
  pickstrip, session, state, windowbook,
  viewport]
import viewSEG/core/[foldjobs, mapdocs, optiondocs, phaseshow, plotdocs,
  references, seismicdocs, spectrumdocs, units, vibdocs]
from viewSEG/core/outputbinary import OutputBinary, BinaryEntry
from viewSEG/core/outputtext import OutputText
from viewSEG/core/itempool import MaxItemThreads
import viewSEG/core/app/joinreports
from viewSEG/core/coordreport import FlaggedStationRange
from viewSEG/core/leapfile import installLeap, leapGenNow, pathLine, publishLeapGen
from viewSEG/core/reads/files import recordsOn
import viewSEG/core/app/jobcountpoll
import viewSEG/core/inbox
from viewSEG/core/vibprofile import VibQcProfile
from viewSEG/core/vibqcdocs import NoRows, NoRunGoing, UserChoiceWhy
from viewSEG/core/reportdocs import RunGoingWhy
from viewSEG/core/filelist import MaxTreeFiles
from viewSEG/core/app/reportruns import frVibrator, rsCancelled, rsDone, rsListing
import viewSEG/core/filesystem
import viewSEG/core/[agentlevel, tracerules]
from viewSEG/core/properties import bytesText
from viewSEG/core/shotlog import ColumnRole, crSourceLine, crTime, crGpsMicros, mapFault
from viewSEG/core/shotlogsps import initShotSpsOptions
from viewSEG/core/outputtext import OutputText
from viewSEG/core/outputbinary import BinaryEntry, OutputBinary
from viewSEG/core/outputnames import NamePart, OutputPattern, npStem, nsDot
from viewSEG/core/outputtextdocs import NothingToDelete
from viewSEG/core/outputbinarydocs import BinNothingToDelete
from viewSEG/core/project import MaxOutputBinaries, MaxOutputTexts, OriginalLook, osChanged,
  placeOf, psFound, psMissing, SurveyEntry, VibJobWeights
import viewSEG/core/app/[gathersources, jobcountsstate, listsync, projectdbs, shottable]
from viewSEG/core/appstate import AppState, Remembered, rsLookingUp, rsNew, rsSession
from viewSEG/core/pathlist import `[]`, add, len, removeAt
from viewSEG/core/flows/geometry import takeGathered
from viewSEG/core/flows/records import rememberedVisits, sourceResolutions
from viewSEG/core/records/pickstore import PickMark, psAgent, pvCannotJudge
import viewSEG/core/records/[jobcountread, queries, schema, storeprotocol, storethread, travelnames]
import viewSEG/core/store/db
import viewSEG/remote/[protocol, agenttables, strips, tools]
from viewSEG/remote/schema import toJson
import utils/[breakfiles, chosenref, fixtures, listprojects, sigfiles, vibfiles, waiting]
from utils/gatherfiles import gatherSession, shotTrace
from utils/records import recordsReady

template withFixtureProject(st: var AppState; path: string; body: untyped) =
  block:
    var bodyPassed = false
    defer:
      if st.inProject:
        st.apply Command(kind: ckCloseProject)
      let closed = st.settle(not st.inProject and st.jobs.active.len == 0)
      st.flushFiles()
      # A failed body keeps its own failure: only a passed body must leave the project closed.
      if bodyPassed:
        doAssert closed, "the fixture project stayed open"
    st.apply Command(kind: ckNewProject, projectPath: path)
    doAssert st.settle(st.inProject), "the fixture project was not made"
    body
    bodyPassed = true

const
  FirstBreakGuide = staticRead("../docs/user/prompts/check-first-breaks.md")
  ReceiverGuide = staticRead("../docs/user/prompts/check-receiver-positions.md")
  AgentControlDoc = staticRead("../docs/agent-control.md")

proc isError(answer: string): bool = parseJson(answer)["isError"].getBool

proc body(answer: string): JsonNode =
  parseJson(parseJson(answer)["content"][0]["text"].getStr)

proc handMade(): FirstBreaks =
  ## Six traces from the file's trace 2: a clean one, a pick on the model, one with no pick,
  ## one with no model time, one off its neighbours and one off the model.
  result = FirstBreaks(state: bkDone, first: 2, modelled: 5, picked: 5)
  result.pickMs = @[10.0, 20.0, NaN, 40.0, 50.0, 60.0]
  result.modelMs = @[10.5, 20.0, 30.0, NaN, 48.0, 40.0]
  result.confidence = @[1.0, 1.0, 0.0, 1.0, 1.0, 1.0]
  result.offsetAbs = @[100.0, 200.0, 300.0, NaN, 500.0, 600.0]
  result.rule.offModel = @[false, false, false, false, false, true]
  result.rule.farOff = @[false, false, false, false, false, false]
  result.rule.offNeighbours = @[false, false, false, false, true, false]
  result.rule.noBreak = @[false, false, true, false, false, false]
  result.rule.comparable = @[true, true, false, false, true, true]
  result.rule.limitMs = 12.0
  (result.rule.sigmaMs, result.rule.stationLimitMs) = (NaN, NaN)
  result.rule.medianMs = 0.25 # the program's: not the median of every residual
  (result.rule.nComparable, result.rule.nNoBreak, result.rule.nOffModel) = (4, 1, 1)
  (result.rule.nOffNeighbours, result.rule.nFlagged) = (1, 2)
  result.flagged = @[false, false, false, false, true, true]
  result.snrDb = @[12.5, 3.0, NaN, NaN, 8.0, 0.4]
  result.snrWhy = @[snMeasured, snMeasured, snNoRoom, snNoModel, snMeasured, snMeasured]
  (result.snr, result.snrGapMs) = (snrSummary(result.snrDb), 20.0)

proc keysOf(n: int): seq[TraceKeys] =
  for i in 0 ..< n:
    var k = initTraceKeys()
    (k.srcLine, k.srcPoint, k.rcvLine, k.rcvPoint) = (1.0, 7.0, 2.0, float64(100 + i))
    (k.srcX, k.srcY, k.rcvX, k.rcvY) = (1000.0, 500.0, 1000.0 + 50.0 * float64(i), 500.0)
    (k.offset, k.status, k.intervalUs) = (50.0 * float64(i), tsLive, 2000.0)
    result.add k

func rowsOf(t: JsonNode): seq[JsonNode] = t["rows"].elems

func col(t: JsonNode; name: string): int =
  for i, c in t["columns"].elems:
    if c.getStr == name: return i
  -1

proc context(base = 1000): PickContext =
  PickContext(file: RecordFile(id: 1, firstTrace: base, record: 0), offsetUnit: "metres",
    dtMs: 2.0, positions: @[0, 1, 2, 3, -1, 5])

proc table(b: FirstBreaks; only = ""; page = Page(offset: 0, limit: 100); base = 1000;
    edits = FileEdits(); ctx = context()): JsonNode =
  picksTable(b, keysOf(10), edits, ctx, only, page)

proc landed(p: var JobCountPoll; th: StoreThread; box: Inbox; all = true): bool =
  ## Takes in the store's answers until no read of `p` is under way, or (`all` false) until
  ## one of its answers is taken.
  var took = false
  template drained(): bool =
    var got: seq[Msg]
    box.drainInto(got)
    for m in got:
      if m.kind == mkRecordsPage and p.take(th, m.recAnswer): took = true
    if all: not p.reading else: took
  waitUntil(drained())

proc jobCountTables() =
  let ask = CountAsk(side: cnSources, rows: crAll, limit: 1)
  for (state, why) in [(cqPending, "ask again"), (cqUnavailable, "no store"),
      (cqFailed, "disk")]:
    let part = jobCountsPart(CountPollAnswer(state: state, why: why), ask)
    doAssert part["state"].getStr == $state and why in part["why"].getStr, $part
    doAssert not part.hasKey("table") and part["side"].getStr == "sources"
  let empty = jobCountsPart(CountPollAnswer(state: cqAnswered,
    page: CountPage(state: cpEmpty, revision: CountRevision(counts: 0, shots: 4))), ask)
  doAssert empty["state"].getStr == "empty" and empty["why"].getStr == NoCountsWords
  let stale = jobCountsPart(CountPollAnswer(state: cqAnswered,
    page: CountPage(state: cpStale, revision: CountRevision(counts: 5, shots: 4))), ask)
  doAssert stale["state"].getStr == "stale" and stale["revision"]["counts"].getInt == 5
  let row = CountRow(id: 9, line: 5.0, point: 2.5, time: 1_700_000_000_000_001, valid: false,
    status: "void, late", expected: some(20'i64), loaded: some(0'i64),
    rmsSum: some(3.0), rmsCount: some(2'i64), errorLoaded: some(0.125))
  let next = CountCursor(started: true, revision: CountRevision(counts: 5, shots: 4),
    value: -3, line: 1.5, point: 2.25, time: 7, id: 9)
  let page = jobCountsPart(CountPollAnswer(state: cqAnswered, page: CountPage(state: cpPage,
    revision: next.revision, rows: @[row], next: some(next),
    summary: some(CountSummary(rows: 1, rmsSum: 3.0, rmsCount: 2)))), ask)
  doAssert page["columns"].to(seq[string]) == csvHeader(cnSources).split(',')
  var cells: seq[string]
  for c in page["table"][0].elems:
    cells.add(case c.kind
      of JNull: ""
      of JFloat: $c.getFloat
      of JBool: (if c.getBool: "1" else: "0")
      of JString: (if ',' in c.getStr: "\"" & c.getStr & "\"" else: c.getStr)
      else: $c)
  doAssert cells.join(",") == csvLine(cnSources, row), cells.join(",")
  doAssert page["summary"]["rmsMean"].getFloat == 1.5 and
    page["summary"]["missingPercent"].kind == JNull, $page["summary"]
  let measured = CountRow(id: 1, line: 8.0, point: 8.0, time: 11, valid: true, status: "ok",
    snrSum: some(-80.0), snrCount: some(1'i64), errorSnrSum: some(0.5),
    errorSnrCount: some(0.125))
  let zero = CountRow(id: 3, line: 8.0, point: 8.0, time: 13, valid: true, status: "ok",
    snrSum: some(0.0), snrCount: some(1'i64))
  let blank = CountRow(id: 4, line: 8.0, point: 8.0, time: 14, valid: true, status: "")
  let pooled = jobCountsPart(CountPollAnswer(state: cqAnswered, page: CountPage(state: cpPage,
    revision: next.revision, rows: @[measured, zero, blank],
    summary: some(CountSummary(rows: 2, snrSum: -80.0, snrCount: 2)))), ask)
  let cols = pooled["columns"].to(seq[string])
  doAssert cols[^5..^1] == @["snrSum", "snrCount", "snrMean", "errorSnrSum", "errorSnrCount"]
  doAssert pooled["summary"]["snrMean"].getFloat == -40.0, $pooled["summary"]
  doAssert pooled["table"][2][cols.find("snrMean")].kind == JNull, "an unmeasured mean was a number"
  let figures = pooled["table"][0].elems[^5..^1]
  doAssert figures == (%*[-80.0, 1, -80.0, 0.5, 0.125]).elems,
    "agent row lost the measured SNR figures: " & $figures
  doAssert pooled["table"][1][cols.find("snrCount")].getInt == 1
  doAssert page["next"].getStr.startsWith("sources:all:station:all:"), page["next"].getStr
  var problems: seq[string]
  let back = countAskOf(%*{"after": page["next"].getStr, "side": "sources", "rows": "all",
    "sort": "station", "component": "all"}, problems)
  doAssert problems.len == 0 and back.after == next and back.side == cnSources and
    back.rows == crAll and back.sort == byStation and back.component == -1, $problems
  for (patch, words) in [(%*{"sort": "unusable"}, "sort"), (%*{"side": "receivers"}, "side"),
      (%*{"rows": "missing"}, "rows"), (%*{"component": "inline"}, "component")]:
    var asked = %*{"after": page["next"].getStr, "side": "sources", "rows": "all",
      "sort": "station", "component": "all"}
    for k, v in patch: asked[k] = v
    var found: seq[string]
    discard countAskOf(asked, found)
    doAssert found.len == 1 and "another side, rows, sort or component" in found[0],
      words & ": a cursor made under another question was taken " & $found
  let plain = countAskOf(nil, problems)
  doAssert plain.side == cnReceivers and plain.rows == crMissing and plain.component == -1 and
    plain.limit == DefaultRows and not plain.after.started
  for (bad, words) in [(%*{"limit": MaxCountPage + 1}, "a limit past the cap was taken"),
      (%*{"after": "5:4:x:1:2:7:9"}, "a broken after was taken"),
      (%*{"side": "shots"}, "an unknown side was taken"),
      (%*{"component": 2}, "a number component was taken"),
      (%*{"page": 2}, "an unknown argument was taken")]:
    var found: seq[string]
    discard countAskOf(bad, found)
    doAssert found.len == 1, words
  # one read at a time: an answer is held for its own question and store only
  var box = initInbox()
  let th = newStoreThread(box.poster())
  var poll: JobCountPoll
  let other = CountAsk(side: cnSources, rows: crAll, limit: 2)
  doAssert poll.poll(th, StoreId(1), ask).state == cqPending
  doAssert poll.poll(th, StoreId(1), ask).state == cqPending, "the same read was not kept"
  var answers: seq[Msg]
  doAssert waitUntil((box.drainInto(answers); answers.anyIt(it.kind == mkRecordsPage)))
  let sent = answers[answers.mapIt(it.kind).find(mkRecordsPage)].recAnswer
  doAssert not poll.take(th, Answer(request: RequestId(uint64(sent.request) + 7))),
    "another request's answer was taken"
  doAssert poll.take(th, sent)
  doAssert poll.poll(th, StoreId(1), other).state == cqPending,
    "an answer held for one question was given for another"
  doAssert poll.poll(th, StoreId(2), other).state == cqPending
  doAssert not poll.take(th, sent), "an older read's answer was taken"
  doAssert poll.landed(th, box), "the store did not answer"
  let got = poll.poll(th, StoreId(2), other)
  doAssert got.state == cqUnavailable and got.why.len > 0, $got.state
  doAssert poll.reading, "no fresh read was sent with the answer"
  let again = poll.poll(th, StoreId(2), other)
  doAssert again.state == cqUnavailable and again.why == got.why, "the answer was not kept"
  # past the bound a new question drops one already answered, not one waited for
  var keyed: JobCountPoll
  let questions = toSeq(0 .. MaxCountQuestions).mapIt(CountAsk(side: cnReceivers,
    rows: crAll, limit: it + 1))
  for i in 0 ..< MaxCountQuestions:
    doAssert keyed.poll(th, StoreId(3), questions[i]).state == cqPending
  doAssert keyed.landed(th, box), "the store did not answer"
  doAssert keyed.poll(th, StoreId(3), questions[0]).state == cqUnavailable
  doAssert keyed.poll(th, StoreId(3), questions[1]).state == cqUnavailable
  doAssert keyed.poll(th, StoreId(3), questions[MaxCountQuestions]).state == cqPending
  doAssert keyed.poll(th, StoreId(3), questions[2]).state == cqUnavailable,
    "a question still waited for was dropped"
  doAssert keyed.poll(th, StoreId(3), questions[0]).state == cqPending,
    "more questions were kept than the bound"
  doAssert keyed.landed(th, box)
  # asked again while its read is under way: a fresh read follows once that one lands
  var chained: JobCountPoll
  doAssert chained.poll(th, StoreId(4), other).state == cqPending
  doAssert chained.poll(th, StoreId(4), other).state == cqPending
  doAssert chained.landed(th, box, all = false)
  doAssert chained.reading, "a call made while its read was under way had no read after it"
  doAssert chained.landed(th, box)
  doAssert th.stop()

proc listParts() =
  ## The `traceRules` and `stationMoves` parts: rows only when named, paged, and what is
  ## kept of the list.
  withFixtures fx:
    let config = fx.dir / "config"
    createDir(config)
    var st = initAppState()
    defer: st.shutdown()
    st.rememberFilesIn(config)
    proc ask(arguments: string): JsonNode =
      let answer = st.stateReport(Frontend(), arguments)
      doAssert not answer.isError, answer
      answer.body
    proc part(name: string; more = ""): JsonNode =
      ask("{\"parts\":[\"" & name & "\"]" & more & "}")[name]
    proc move(line: float64; origin = coWindow) =
      st.apply Command(kind: ckStationMove, origin: origin, moveLine: line, movePoint: 1,
        moveX: 10 * line, moveY: 2)
    proc rule(line: float64) =
      st.apply Command(kind: ckTraceRule, ruleLine: line, rulePoint: 1, ruleComponent: 2,
        ruleKind: rkKilled, ruleOn: true, ruleAlways: true)
    const Names = ["traceRules", "stationMoves"]

    # no project open
    for name in Names:
      let p = part(name)
      doAssert p["total"] == %0 and p["rows"].len == 0 and p["kept"] == %"session only" and
        "no project is open" in $p["notes"], name & " with no project: " & $p
    doAssert not ask("""{"parts":["project"]}""")["project"].hasKey("traceRules"),
      "the project part still lists the rules"

    st.apply Command(kind: ckNewProject, projectPath: fx.dir / "project")
    doAssert st.settle(st.inProject and not st.listSync.opening), "the project was not made"
    for i in 1 .. 3:
      move(float64(i))
      rule(float64(i))
    st.apply Command(kind: ckStationMove, moveLine: 3, movePoint: 1, moveX: 31, moveY: 4,
      moveHasFrom: true, moveFrom: 1_772_323_200, moveHasElev: true, moveElev: 7,
      moveNote: "re-laid")
    let all = ask("{}")
    for (name, total) in [("traceRules", 3), ("stationMoves", 4)]:
      let o = all[name]
      doAssert o["total"] == %total and o["rows"].len == 0 and o["returned"] == %0 and
        o["kept"] == %"kept" and "named in `parts`" in $o["notes"] and o["next"].kind == JNull,
        name & " in the overview: " & $o
      let first = part(name, ",\"rows\":2")
      doAssert first["rows"].len == 2 and first["next"] == %2 and first["total"] == %total and
        first["limit"] == %2 and first["notes"].len == 0, name & ": " & $first
      let second = part(name, ",\"rows\":2,\"offset\":2")
      doAssert second["rows"][0]["line"] == %3.0, name & " the second page: " & $second
      let past = part(name, ",\"offset\":9")
      doAssert past["rows"].len == 0 and "past the last row" in $past["notes"], $past
      doAssert part(name)["limit"] == %DefaultRows
    let r = part("traceRules")["rows"][0]
    doAssert r == %*{"line": 1.0, "point": 1.0, "index": 0, "station": "1/1", "component": 2,
      "kind": $rkKilled, "on": true, "always": true, "from": nil, "rule": "Killed",
      "applies": "All records"}, $r
    let moves = part("stationMoves")["rows"]
    doAssert moves[2] == %*{"line": 3.0, "point": 1.0, "index": 0, "station": "3/1",
      "from": nil, "applies": "every trace", "x": 30.0, "y": 2.0, "elev": nil, "unit": "",
      "note": ""}, $moves[2]
    doAssert moves[3] == %*{"line": 3.0, "point": 1.0, "index": 0, "station": "3/1",
      "from": 1_772_323_200.0, "applies": "from " & utcWords(1_772_323_200), "x": 31.0,
      "y": 4.0, "elev": 7.0, "unit": "", "note": "re-laid"}, $moves[3]

    # an agent's move below keep is in effect for the run, and not the project's
    st.agentLevel = alChange
    move(8, coAgent)
    let held = part("stationMoves")
    doAssert held["total"] == %5 and held["kept"] == %"session only" and
      "below the keep level" in $held["notes"], "an agent's move at change: " & $held
    doAssert part("traceRules")["kept"] == %"kept", "the rules were not touched"

    # a write that fails marks the list it was of
    # (a locked database answers soon: the write fails at its own busy wait, not at the
    # 30 s a loaded machine can stretch past the wait's limit)
    let initialBusyMs = storeBusyMs
    block shortBusyWait:
      storeBusyMs = 300
      defer: storeBusyMs = initialBusyMs
      st.apply Command(kind: ckCloseProject)
      st.apply Command(kind: ckOpenProject, projectPath: fx.dir / "project")
      doAssert st.settle(st.inProject and not st.listSync.opening), "not opened again"
      var other = lockWrites(st.recordsFile)
      move(9)
      doAssert st.settle(st.listSync.unkept(lpMoves).len > 0), "the write did not fail"
      doAssert "waited up to 0.3 s" in st.listSync.unkept(lpMoves),
        "the move failure did not report the short busy wait: " & st.listSync.unkept(lpMoves)
      let failed = part("stationMoves")
      doAssert failed["kept"] == %"not kept" and "were not kept in the project" in
        $failed["notes"], "a failed write: " & $failed
      doAssert ask("{}")["stationMoves"]["kept"] == %"not kept"
      doAssert part("traceRules")["kept"] == %"kept", "a failed moves write marked the rules"
      unlockWrites(other)
      st.apply Command(kind: ckCloseProject)
    doAssert storeBusyMs == initialBusyMs,
      "the records busy wait was not restored after the failure step"

    # a project with no id is given one at open: its lists are kept
    makeIdless(fx.dir / "idless", fx.dir / "idlessConfig")
    st.apply Command(kind: ckOpenProject, projectPath: fx.dir / "idless")
    doAssert st.settle(st.inProject and not st.listSync.opening), "the id-less one"
    for name in Names:
      let p = part(name)
      doAssert p["kept"] == %"kept" and NoIdKept notin p["notes"].elems.mapIt(it.getStr),
        name & " of a project given an id: " & $p
    # while the database is still opening, the lists are not read yet
    privateAccess(AppState)
    st.lists.restart(StoreId(99), project = true)
    for name in Names:
      let p = part(name)
      doAssert StillOpeningWords in p["notes"].elems.mapIt(it.getStr),
        name & " while opening: " & $p

proc projectSettings() =
  ## The `project` part gives the project's own settings under the commands' field names.
  withFixtures fx:
    let config = fx.dir / "config"
    createDir(config)
    var st = initAppState()
    defer: st.shutdown()
    st.rememberFilesIn(config)
    proc project(): JsonNode =
      let answer = st.stateReport(Frontend(), """{"parts":["project"]}""")
      doAssert not answer.isError, answer
      answer.body["project"]
    doAssert project()["crsCode"] == %"", "no system before any is chosen"
    st.apply Command(kind: ckNewProject, projectPath: fx.dir / "project")
    doAssert st.settle(st.inProject and not st.listSync.opening), "the project was not made"
    let fresh = project()
    doAssert fresh["sensors"].len == 0 and fresh["qcLimits"]["toleranceStored"] == %false and
      fresh["vibProfile"].kind == JNull and fresh["vibWeights"]["holdDownKg"].kind == JNull and
      fresh["textHeaders"]["stored"] == %false and fresh["namePatterns"]["items"].len == 0,
      "a new project's settings: " & $fresh
    st.apply Command(kind: ckSensor, sensorComponent: 2, sensorValue: 2.032,
      sensorUnit: "V/(m/s)")
    st.apply Command(kind: ckVibWeights, vibWeights: VibJobWeights(holdDownKg: 1000))
    st.apply Command(kind: ckQcLimits, qcSetTolerance: true, qcPositionTolerance: 12.5)
    st.apply Command(kind: ckOutputText, textAction: otaSave,
      textTemplate: OutputText(name: "field", encoding: teAscii, lines: @["C01 ONE"]))
    st.apply Command(kind: ckOutputText, textAction: otaChoose,
      textTemplate: OutputText(name: "field"))
    let p = project()
    let row = p["sensors"][0]
    doAssert p["sensors"].len == 1 and row.hasKey("sensorComponent") and
      row.hasKey("sensorValue") and row.hasKey("sensorUnit") and not row.hasKey("component"),
      "sensors still use the old names: " & $row
    doAssert row["sensorComponent"] == %2 and row["sensorValue"].getFloat == 2.032 and
      row["sensorUnit"] == %"V/(m/s)", "sensors: " & $row
    # a row copied into a `sensor` command is read whole
    var again = row.copy
    again["kind"] = %"sensor"
    again["sensorValue"] = %4.5
    var applied = false
    let answer = st.runCommand(Frontend(), $again, applied)
    doAssert applied and not answer.isError, "a copied sensor row: " & answer
    doAssert project()["sensors"][0]["sensorValue"].getFloat == 4.5, $project()["sensors"]
    doAssert p["vibWeights"]["holdDownKg"].getFloat == 1000.0 and
      p["vibWeights"]["baseplateMassKg"].kind == JNull, $p["vibWeights"]
    doAssert p["qcLimits"]["toleranceStored"] == %true and
      p["qcLimits"]["qcPositionTolerance"].getFloat == 12.5, $p["qcLimits"]
    doAssert p["textHeaders"]["stored"] == %true and p["textHeaders"]["chosen"] == %"field" and
      p["textHeaders"]["items"][0]["lines"][0] == %"C01 ONE", $p["textHeaders"]
    doAssert p.hasKey("crsCode") and p.hasKey("binaryHeaders") and p.hasKey("namePatterns"),
      "the settings' names: " & $p

proc newProjectCommands() =
  # Submit the field named by each row, plus the destination if that row calls for it.
  var failures: seq[string]
  for (suffix, field) in [("name", "projectName"), ("place", "projectPath"),
      ("adddata", "dataFolders"), ("presets", "takePresets")]:
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      st.rememberFilesIn(fx.dir / "config")
      st.relaunchOnProjectChange(true)
      st.useLiveAgentLevel(alWrite)
      let fe = Frontend()
      let id = "project.new." & suffix
      let rows = st.stateReport(fe, """{"parts":["projectOptions"]}""").body[
        "projectOptions"]["options"]
      var change = ""
      for row in rows:
        if row["id"].getStr == id: change = row{"change"}.getStr
      doAssert change.startsWith("command \"new project\"") and field in change, id & ": " & change
      let projectPath = fx.dir / "New"
      let folder = fx.dir / "Field"
      createDir(folder)
      let values = %*{"projectPath": projectPath, "projectName": "New job",
        "dataFolders": [folder], "takePresets": true}
      let command = %*{"kind": "new project", field: values[field]}
      if "projectPath" in change: command["projectPath"] = values["projectPath"]
      var applied = false
      let asked = st.runCommand(fe, $command, applied)
      doAssert not applied and asked.body{"status"}.getStr == "asked", id & ": " & asked
      doAssert st.answer(asked.body["ask"].getStr, aaOnce).len == 0, id & ": " & asked
      st.takeAsks()
      const NoFolder = "no folder was named for the project"
      if st.log.anyIt(NoFolder in it.text):
        failures.add id & ": " & NoFolder
      else:
        doAssert st.settle(st.inProject and st.projectOpening.len == 0 and st.jobs.active.len == 0),
          id & ": the approved project did not open"
        doAssert st.project.dir == projectPath and not st.relaunchWanted,
          id & ": first creation should open in place"
        if "when a project is already open" notin change or "connection ends" notin change:
          failures.add id & ": creation started without the restart consequence"
  doAssert failures.len == 0, failures.join("\n")

proc sliceOptionsNamed() =
  withFixtures fx:
    var st = initAppState()
    defer: st.shutdown()
    let fe = Frontend()
    proc check(headers = false) =
      let reply = st.stateReport(fe, """{"parts":["sliceOptions"]}""")
      doAssert not reply.isError and reply.body.hasKey("sliceOptions"),
        "the named Slice read was refused"
      let rows = reply.body["sliceOptions"]["options"]
      doAssert rows.len == 16
      for row in rows:
        let id = row["id"].getStr
        let enabled = if id in ["slice.text", "slice.binary"]: headers
          else: id notin ["slice.correlated", "slice.run", "slice.open", "slice.folder"]
        doAssert row["available"].getBool == enabled, id & " availability"
        doAssert row.hasKey("whyNot") != enabled, id & " reason"
        doAssert row.hasKey("change") != row.hasKey("refused"), id
      doAssert rows[3]["id"].getStr == "slice.start" and rows[3]["unit"].getStr == "ms"
      doAssert rows[3]["value"].getStr == $st.windows.slice.startMs
      doAssert rows[11]["value"].getStr == st.windows.slice.name
      doAssert rows[12]["whyNot"].getStr == st.cutProblem
    doAssert not st.inProject
    check()
    let rows = st.stateReport(fe, """{"parts":["sliceOptions"]}""").body["sliceOptions"]["options"]
    doAssert rows[7]["whyNot"].getStr ==
      "Open or make a writable project to keep text header templates.", "slice.text needs a project"
    doAssert rows[8]["whyNot"].getStr ==
      "Open or make a writable project to keep binary header sets.", "slice.binary needs a project"
    doAssert not st.stateReport(fe, "{}").body.hasKey("sliceOptions"), "Slice in overview"
    doAssert not st.stateReport(fe, """{"parts":["generateOptions"]}""").body.hasKey(
        "sliceOptions"),
      "Slice in Generate"
    doAssert "sliceOptions" in toolList()
    st.apply Command(kind: ckNewProject, projectPath: fx.dir / "project")
    doAssert st.settle(st.inProject and st.referencesLoaded and not st.listSync.opening)
    st.apply Command(kind: ckWindows, window: widSlice, windowPatch: WindowPatch(
      slice: SlicePatch(name: some("chosen.sgy"), format: some(sfkSegy))))
    doAssert st.windows.slice.name == "chosen.sgy"
    check()
    st.apply Command(kind: ckOutputText, textAction: otaSave, textTemplate: OutputText(
      name: "Survey", encoding: teAscii, lines: @["SLICE {stem}"]))
    st.apply Command(kind: ckOutputText, textAction: otaChoose,
      textTemplate: OutputText(name: "Survey"))
    st.apply Command(kind: ckOutputBinary, binaryAction: obaSave, binarySet: OutputBinary(
      name: "Job", entries: @[BinaryEntry(field: "jobId", value: "12")]))
    st.apply Command(kind: ckOutputBinary, binaryAction: obaChoose,
      binarySet: OutputBinary(name: "Job"))
    check(true)
    st.apply Command(kind: ckWindows, window: widSlice, windowPatch: WindowPatch(
      slice: SlicePatch(format: some(sfkSegd))))
    check()

proc generateOptionsNamed() =
  withFixtures fx:
    var st = initAppState()
    defer: st.shutdown()
    let fe = Frontend()
    proc check(store: bool) =
      let reply = st.stateReport(fe, """{"parts":["generateOptions"]}""")
      doAssert not reply.isError and reply.body.hasKey("generateOptions"),
        "the named Generate read was refused"
      let rows = reply.body["generateOptions"]["options"]
      doAssert rows.len > 0
      for row in rows:
        let id = row["id"].getStr
        let enabled = id != "generate.ok" or store
        doAssert row["available"].getBool == enabled, id & " availability"
        doAssert row.hasKey("whyNot") != enabled, id & " reason"
        if not enabled:
          doAssert row["whyNot"].getStr == "there is no reference archive in this run"
        doAssert row.hasKey("change") != row.hasKey("refused"), id
        doAssert row["value"].getStr.len == 0, id & " exposed a draft"
    doAssert not st.inProject
    check(false)
    st.readyArchive(fx.dir / "config")
    doAssert st.settle(st.referencesLoaded)
    doAssert not st.inProject
    check(true)
    doAssert not st.stateReport(fe, "{}").body.hasKey("generateOptions"), "Generate in overview"
    doAssert not st.stateReport(fe, """{"parts":["generate"]}""").body.hasKey("generateOptions"),
      "Generate controls in the preview read"
    doAssert "generateOptions" in toolList()
    st.apply Command(kind: ckNewProject, projectPath: fx.dir / "project")
    doAssert st.settle(st.inProject and st.referencesLoaded and not st.listSync.opening)
    check(true)

proc referenceOptionsNamed() =
  withFixtures fx:
    var st = initAppState()
    defer: st.shutdown()
    let fe = Frontend()
    let dir = fx.dir / "config"
    st.readyArchive(dir)
    doAssert st.settle(st.referencesLoaded)
    proc check(populated, selected, trace: bool) =
      let reply = st.stateReport(fe, """{"parts":["referenceOptions"]}""")
      doAssert not reply.isError and reply.body.hasKey("referenceOptions"), "missing reference read"
      let rows = reply.body["referenceOptions"]["options"]
      doAssert rows.len == 22, $rows.len
      for row in rows:
        let id = row["id"].getStr
        let enabled = case id
          of "reference.radio": populated and not selected
          of "reference.chosen": selected
          of "reference.fix": false
          of "reference.store.name", "reference.store.phase", "reference.store.from",
              "reference.store.to", "reference.store.ok": trace
          of "reference.sort", "reference.none", "reference.store.cancel", "reference.overwrite.ok",
              "reference.overwrite.cancel": true
          else: populated
        doAssert row["available"].getBool == enabled, id & " availability"
        doAssert row.hasKey("whyNot") != enabled, id & " reason"
        doAssert row.hasKey("change") != row.hasKey("refused"), id
        let value = if id == "reference.chosen": st.chosenReference else: ""
        doAssert row["value"].getStr == value, id
        if id == "reference.sort":
          doAssert row["label"].getStr == "Length, Sample interval, Frequency, Source, Date",
            "Sort must name the additional sortable headers"
          doAssert row["explain"].getStr ==
            "Click a column header to sort by it: Name, Length, Sample interval, " &
            "Frequency, Source, Date.", "The archive read does not explain the sortable headers"
    doAssert not st.inProject
    check(false, false, false)
    st.apply Command(kind: ckGenerateReference, refGenerate: GeneratedReference(
      name: "Sweep", law: rlLinear, f1Hz: 8, f2Hz: 40, durationMs: 400, dtMs: 2, amplitude: 1))
    doAssert st.settle(st.references.entries.len == 1)
    check(true, false, false)
    const Query = """{"parts":["archive"]}"""
    let closed = st.stateReport(fe, Query)
    doAssert not st.stateReport(fe, "{}").body.hasKey("referenceOptions"), "archive in overview"
    doAssert not st.stateReport(fe, """{"parts":["project"]}""").body.hasKey("referenceOptions"),
      "archive in Project"
    doAssert "referenceOptions" in toolList()
    st.apply Command(kind: ckNewProject, projectPath: fx.dir / "project")
    doAssert st.settle(st.inProject and st.referencesLoaded and not st.listSync.opening)
    check(false, false, false)
    let empty = st.stateReport(fe, Query)
    block unread:
      privateAccess(AppState)
      st.refsLoaded = false
      let loading = st.stateReport(fe, Query)
      st.refsLoaded = true
      doAssert loading.body["archive"]["why"] == %"The reference archive has not been read yet.",
        "unread archive reason"
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: fx.vibFourSegy())
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
    let trace = st.sessions[0].base
    let id = st.chooseStored(dir, trace)
    check(true, true, true)
    st.apply Command(kind: ckSelectReference, refId: "absent")
    doAssert st.chosenReference == id and "there is no reference" in st.log[st.log.len - 1].text
    st.apply Command(kind: ckRenameReference, refId: id, refNewName: " ")
    doAssert "a reference needs a name" in st.log[st.log.len - 1].text
    st.apply Command(kind: ckStoreReference, refStore: StoredReference(name: "bad phase",
      trace: trace, toMs: -1, phaseDeg: 90))
    doAssert "the phase of a recorded trace is 0 or 180 degrees" in st.log[st.log.len - 1].text
    st.apply Command(kind: ckRenameReference, refId: id, refNewName: "New name")
    doAssert st.settle(st.references.entries[0].name == "New name")
    doAssert st.chosenReference == id

    block archive:
      st.apply Command(kind: ckGenerateReference, refGenerate: GeneratedReference(
        name: "Second", law: rlLinear, f1Hz: 8, f2Hz: 40, durationMs: 400, dtMs: 2, amplitude: 1))
      doAssert st.settle(st.references.entries.len == 2)
      let reply = st.stateReport(fe, Query)
      doAssert not reply.isError, "archive read refused"
      let part = reply.body["archive"]
      let rows = part["entries"]
      doAssert rows.len == 2 and part["why"] == %"" and part["problems"].len == 0
      doAssert rows[0]["id"] == %id and rows[0]["name"] == %"New name"
      doAssert rows[0]["kind"] == %"stored" and rows[0]["inUse"] == %true
      let second = rows[1]["id"].getStr
      doAssert second == st.references.entries[1].id and rows[1]["name"] == %"Second"
      doAssert rows[1]["kind"] == %"generated", "sweep kind"
      doAssert rows[1]["samples"] == %st.references.entries[1].samples
      doAssert rows[1]["intervalUs"].getFloat == 2000 and rows[1]["inUse"] == %false
      doAssert closed.body["archive"] == %*{"entries": [], "problems": [],
        "why": "No project is open."}, "configuration archive exposed"
      doAssert empty.body["archive"] == %*{"entries": [], "problems": [],
        "why": "The project has no references."}, "empty archive reason"
      doAssert not st.stateReport(fe, "{}").body.hasKey("archive"), "archive in overview"
      doAssert not st.stateReport(fe, """{"parts":["references"]}""").body.hasKey("archive"),
        "archive in plots"
      st.agentLevel = alChange
      var applied = false
      let answer = st.runCommand(fe, $(%*{"kind": "select reference", "refId": second}), applied)
      doAssert applied and st.chosenReference == second, answer
      let changed = st.stateReport(fe, Query).body["archive"]["entries"]
      doAssert changed[0]["inUse"] == %false and changed[1]["inUse"] == %true
      st.apply Command(kind: ckPilotReference, refFromRecord: PilotRule(name: "Each record",
        trace: 1, spanMs: 200))
      doAssert st.settle(st.references.entries.len == 3)
      moveFile(st.referencesHome / st.references.entries[0].file, st.referencesHome / "extra.sgy")
      st.apply Command(kind: ckListReferences)
      doAssert st.settle(st.references.entries[0].missing and st.references.problems.len > 0)
      let read = st.stateReport(fe, Query).body["archive"]
      doAssert read["entries"][2]["kind"] == %"from record", "record rule kind"
      doAssert read["entries"][0]["missing"] == %true and read["entries"][0]["blocked"] == %false
      doAssert read["problems"] == %st.references.problems

proc archiveIndexReasons() =
  withFixtures fx:
    var st = initAppState()
    defer: st.shutdown()
    st.readyArchive(fx.dir / "config")
    let project = fx.dir / "project"
    st.withFixtureProject(project):
      discard
    let index = indexPath(referencesFolder(project))
    createDir(index.parentDir)
    writeFile(index.parentDir / "unlisted.sgy", "")
    let newerIndex = "(.nif27)\n(references (version " & $(ReferenceVersion + 1) & "))\n"
    for (name, contents, problem) in [
        ("damaged", "(.nif27)\n(notReferences)\n", "holds no reference index"),
        ("newer", newerIndex, "was written by a newer viewSEG"),
        ("unreadable", "", "cannot be read:")]:
      if name == "unreadable":
        removeFile(index)
        createDir(index)
      else:
        writeFile(index, contents)
      st.apply Command(kind: ckOpenProject, projectPath: project)
      doAssert st.settle(st.inProject and st.referencesLoaded), name & " index was not read"
      doAssert st.references.damaged == (name == "damaged"), name & " index damage status"
      doAssert st.references.newer == (name == "newer"), name & " index version status"
      let reply = st.stateReport(Frontend(), """{"parts":["archive"]}""")
      doAssert not reply.isError, name & " archive read refused"
      let part = reply.body["archive"]
      doAssert part["entries"].len == 0, name & " archive showed entries"
      doAssert part["problems"] == %st.references.problems, name & " archive lost problems"
      doAssert st.references.problems.len > 0, name & " index problem missing"
      let sentence = st.references.problems[0]
      doAssert problem in sentence, name & " index problem: " & sentence
      doAssert part["why"].getStr == sentence, name & ": " & part["why"].getStr
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject and st.jobs.active.len == 0), "the project stayed open"

proc crsOptionsNamed() =
  ## The chooser's rows in the named read, with a project and with none.
  ## Seen to fail: with Open project grids available when no project is open,
  ## "grids with no project".
  ## With only "Requires change" on the underlay command, "a kept agent underlay requires
  ## keep" fails after the command is refused for the agent's reopened underlay.
  ## Removing either half of the named-only read guard includes the chooser in the
  ## overview or the named Project read.
  ## Without the shared result row, "with no project: expected 10 rows, got 9".
  withFixtures fx:
    let config = fx.dir / "config"
    createDir(config)
    var st = initAppState()
    defer: st.shutdown()
    st.rememberFilesIn(config)
    let fe = Frontend()
    const ids = ["crs.query", "crs.projected", "crs.geographic", "crs.deprecated", "crs.result",
      "crs.use", "crs.grids.open", "crs.ok", "crs.cancel", "crs.grids.close"]
    proc readRows(): JsonNode =
      let reply = st.stateReport(fe, """{"parts":["crsOptions"]}""")
      doAssert not reply.isError and reply.body.hasKey("crsOptions"), $reply.body
      result = reply.body["crsOptions"]["options"]
    proc check(where: string; inProject: bool) =
      let rows = readRows()
      doAssert rows.len == ids.len, where & ": expected " & $ids.len & " rows, got " & $rows.len
      for i, id in ids:
        let row = rows[i]
        doAssert row["id"].getStr == id, where & " row " & $i & " is " & $row["id"]
        doAssert row["label"].getStr.len > 0 and row["explain"].getStr.len > 0, $row
        doAssert row["value"].getStr.len == 0, id & " exposed a window value " & where
        doAssert row.hasKey("change") != row.hasKey("refused"), $row
        if id == "crs.grids.open":
          doAssert row["available"].getBool == inProject, id & " availability " & where
          if inProject: doAssert not row.hasKey("whyNot"), $row
          else: doAssert row["whyNot"].getStr == "No project is open", "grids with no project"
          doAssert "No command opens" in row["refused"].getStr, $row
        elif id in ["crs.use", "crs.ok"]:
          doAssert row["available"].getBool and not row.hasKey("whyNot"), id & " " & where
          let change = row["change"].getStr
          let commands = change.split("command \"")
          doAssert commands.len == 3, id & ": " & change
          doAssert commands[1].startsWith("project crs\": crsCode") and
            "Requires keep." in commands[1], id & ": project crs requires keep"
          doAssert commands[2].startsWith("underlay\": underlayDo system"), id & ": " & change
          doAssert "A file the user added is refused" in commands[2], id & ": " & change
        elif id in ["crs.query", "crs.projected", "crs.geographic", "crs.deprecated", "crs.result"]:
          doAssert row["available"].getBool and not row.hasKey("whyNot"), id & " " & where
          let refused = row["refused"].getStr
          doAssert "no read of the coordinate-system list" in refused, $row
          doAssert "project crs" in refused and "choose crs" in refused and
            "\"underlay\" with underlayDo system" in refused, id & " omits a way to set a system"
        else:
          doAssert row["available"].getBool and not row.hasKey("whyNot"), id & " " & where
          doAssert "Only the user" in row["refused"].getStr, $row
    check("with no project", false)
    let project = fx.dir / "crsrows"
    st.apply Command(kind: ckNewProject, projectPath: project)
    doAssert st.settle(st.inProject and not st.listSync.opening), "the project was not made"
    check("with a project", true)
    when HaveCoords:
      # Ownership and the level apply even if the underlay's file is missing.
      let kept = fx.dir / "kept.tif"
      st.apply Command(kind: ckAgentLevel, agentLevel: alKeep)
      st.apply Command(kind: ckUnderlay, origin: coAgent, underlayDo: uaAdd, underlayFile: kept)
      st.flushFiles()
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject), "the project did not close"
      st.apply Command(kind: ckOpenProject, projectPath: project)
      doAssert st.settle(st.inProject and st.underlays.len == 1 and st.jobs.active.len == 0),
        "the agent's kept underlay did not reopen"
      doAssert st.underlays[0].entry.key == kept and st.underlays[0].entry.byAgent and
        not st.underlays[0].sessionOnly
      st.apply Command(kind: ckAgentLevel, agentLevel: alChange)
      let start = st.log.len
      st.apply Command(kind: ckUnderlay, origin: coAgent, underlayDo: uaSystem,
        underlayFile: kept, underlayCode: "EPSG:4326")
      doAssert st.log.len > start and "It needs keep" in st.log[st.log.len - 1].text,
        "a kept agent underlay was not refused at change"
      doAssert st.underlays[0].entry.crs.isNone
    for row in readRows():
      let id = row["id"].getStr
      if id in ["crs.use", "crs.ok"]:
        # The explain text is the tooltip every chooser draws: the agent-only words stay in change.
        doAssert row["explain"].getStr == (if id == "crs.use":
          "Use this system, the one the files' headers name"
        else: "Use the system that is picked"), id & " changed the tooltip"
        let words = row["change"].getStr
        doAssert ("When files are waiting in the Files window, OK, Use or a double-click " &
          "on a result sends one load request") in words,
          id & " omits the conditional batch request"
        doAssert "At most 32 files keep a choice, including files already loaded" in words and
          "Messages names the oldest choices" in words, id & " omits earlier choices in the limit"
        doAssert "A waiting file whose choice is dropped stays waiting" in words and
          "With 33 waiting files and no other file with a choice" in words,
          id & " omits the condition and effect of the 33-file example"
        doAssert "the choice is recorded and the load is refused" in words,
          id & " omits the refusal during survey work"
        doAssert "ask the user to apply the choice again" in words,
          id & " omits asking the user to apply the choice again"
        doAssert "send \"load survey\" for each waiting file" in words,
          id & " omits load survey for each waiting file"
        doAssert "\"choose crs\" sets the system for one file and loads nothing" in words,
          id & " omits the single-file limit in change"
        let underlay = row["change"].getStr.split("command \"")[2]
        doAssert "Requires keep for a project-kept underlay" in underlay,
          id & ": a kept agent underlay requires keep"
        doAssert "change for a session-only underlay" in underlay,
          id & ": a session-only agent underlay requires change"
    doAssert not st.stateReport(fe, "{}").body.hasKey("crsOptions"),
      "the overview includes the chooser"
    doAssert not st.stateReport(fe, """{"parts":["project"]}""").body.hasKey("crsOptions"),
      "the named Project read includes the chooser"
    doAssert "crsOptions" in toolList(), "crsOptions is missing from the tool list"

proc projectOptionsNamed() =
  ## The Project window's rows in the named read, with no project and at each agent level, and
  ## the sensors and vibrator weights an agent holds at change.
  withFixtures fx:
    let config = fx.dir / "config"
    createDir(config)
    var st = initAppState()
    defer: st.shutdown()
    st.rememberFilesIn(config)
    let fe = Frontend()
    proc readRows(): JsonNode =
      let reply = st.stateReport(fe, """{"parts":["projectOptions"]}""")
      doAssert not reply.isError and reply.body.hasKey("projectOptions"),
        "the named Project read was refused"
      result = reply.body["projectOptions"]["options"]
    proc check(where: string; inProject: bool) =
      let rows = readRows()
      var ids: seq[string]
      for row in rows:
        let id = row["id"].getStr
        ids.add id
        doAssert row["available"].getBool and not row.hasKey("whyNot"),
          "Project " & id & " unavailable " & where
        doAssert row["label"].getStr.len > 0 and row["explain"].getStr.len > 0, $row
        doAssert row.hasKey("change") != row.hasKey("refused"), $row
        doAssert id.startsWith("project."), id
      var wanted = @["project.crs.change", "project.amplitude.counts",
        "project.amplitude.volts", "project.amplitude.physical"]
      if inProject:
        wanted.add ["project.adddata", "project.qc.clip-run", "project.qc.noise.choice.auto",
          "project.qc.noise.all-lines", "project.qc.tolerance", "project.qc.min-snr",
          "project.job.kind.shot", "project.job.clear", "project.close"]
      for id in wanted:
        doAssert id in ids, "the Project read dropped " & id & " " & where
      let newIds = @["project.new.name", "project.new.place", "project.new.remove",
        "project.new.adddata", "project.new.presets", "project.new.make", "project.new.cancel"]
      let start = ids.len - newIds.len
      doAssert start >= 0 and ids[start..^1] == newIds, "New project rows are out of order: " & $ids
      let make = rows[rows.len - 2]["change"].getStr
      for i, id in newIds:
        let row = rows[start + i]
        doAssert row["value"] == %"", "New project exposed the user's draft: " & $row
        case id
        of "project.new.remove", "project.new.cancel":
          doAssert "Only the user" in row{"refused"}.getStr, id & " must be user-only"
        else:
          let change = row{"change"}.getStr
          doAssert change == make, id & " differs from Make: " & change
          doAssert change.startsWith("command \"new project\": projectPath (required"),
            id & " must require projectPath: " & change
          for field in ["projectName", "dataFolders", "takePresets"]:
            doAssert field & " (optional" in change, id & " must describe " & field & ": " & change
          doAssert "Requires write" in change and "the user's draft" in change and
            "when a project is already open" in change and "connection ends" in change,
            id & " is missing the draft, level or restart consequence: " & change
      doAssert inProject or "project.close" notin ids, "Close project is offered with no project"
      for side in ["receivers", "sources"]:
        doAssert inProject or "project.job." & side & ".files" notin ids,
          "by-the-files is offered with no project"
    st.agentLevel = alLook
    check("at look with no project", false)
    st.apply Command(kind: ckNewProject, projectPath: fx.dir / "rows")
    doAssert st.settle(st.inProject and not st.listSync.opening), "the project was not made"
    for level in [alLook, alChange, alKeep]:
      st.agentLevel = level
      check("at " & $level, true)
    st.agentLevel = alKeep
    block:
      privateAccess(AppState)
      privateAccess(ProjectState)
      let held = st.project.job
      st.project.job = JobId(1)
      check("while a job holds the project", true)
      st.project.job = held
    let reply = st.stateReport(fe, "{}")
    doAssert not reply.body.hasKey("projectOptions"), "the overview includes Project options"
    doAssert "projectOptions" in toolList(), "the Project part is missing from the tool list"
    # held at change: the document stores neither, and the read shows what is in effect
    st.agentLevel = alChange
    st.apply Command(kind: ckSensor, origin: coAgent, sensorComponent: 2, sensorValue: 2.5,
      sensorUnit: "V/(m/s)")
    st.apply Command(kind: ckVibWeights, origin: coAgent,
      vibWeights: VibJobWeights(holdDownKg: 1000))
    doAssert st.settle(st.sensors.len == 1 and st.vibWeightsInEffect.holdDownKg == 1000),
      "the sensor and weights were not held"
    doAssert st.project.doc.sensors.len == 0, "the document stored a held sensor"
    let p = st.stateReport(fe, """{"parts":["project"]}""").body["project"]
    doAssert p["sensors"].len == 1 and p["sensors"][0]["sensorValue"].getFloat == 2.5 and
      p["sensorsStored"] == %false, "the held sensor was not in project.sensors: " & $p["sensors"]
    doAssert p["vibWeights"]["holdDownKg"].getFloat == 1000.0 and
      p["vibWeightsStored"] == %false, "the held weights were not in project.vibWeights"
    var ids: seq[string]
    for row in readRows(): ids.add row["id"].getStr
    doAssert "project.sensor.value.2" in ids and "project.sensor.remove.2" in ids,
      "the held sensor has no rows"

proc projectCommandRows() =
  ## Keeping the original Project rows advertises Clear at change and Locate without folderWas.
  ## With survey availability read from the restore state, the busy, committing and unavailable
  ## rows disagree with their commands. Offering both defaults after setting a gather kind leaves
  ## the by-the-files rows in the read.
  withFixtures fx:
    var st = initAppState()
    defer: st.shutdown()
    st.rememberFilesIn(fx.dir / "config")
    let original = fx.dir / "original" / "field"
    let moved = fx.dir / "moved" / "field"
    createDir(original)
    st.apply Command(kind: ckNewProject, projectPath: fx.dir / "project",
      dataFolders: @[original])
    doAssert st.settle(st.inProject and st.recordsReady and st.jobs.active.len == 0)
    st.apply Command(kind: ckCloseProject)
    doAssert st.settle(not st.inProject)
    createDir(moved.parentDir)
    moveDir(original, moved)
    st.apply Command(kind: ckOpenProject, projectPath: fx.dir / "project")
    doAssert st.settle(st.inProject and st.recordsReady and st.jobs.active.len == 0 and
      st.project.folders.len == 1 and st.project.folders[0].state == psMissing),
      "the original folder was not marked missing"

    let fe = Frontend()
    proc readRows(): JsonNode =
      let response = st.stateReport(fe, """{"parts":["projectOptions"]}""")
      doAssert not response.isError, response
      result = response.body["projectOptions"]["options"]
    proc row(id: string): JsonNode =
      for entry in readRows():
        if entry["id"].getStr == id: return entry
      result = newJNull()
    proc send(command: JsonNode): string =
      var applied = false
      result = st.runCommand(fe, $command, applied)

    var failures: seq[string] = @[]
    let locate = row("project.folder.locate.0")
    let project = st.stateReport(fe, """{"parts":["project"]}""").body["project"]
    let folder = project["dataFolders"][0]
    let change = locate["change"].getStr
    var request = %*{"kind": "project folder", "folderAction": "locate", "folderPath": moved}
    if "folderWas" in change: request["folderWas"] = folder["absolute"]
    st.agentLevel = alKeep
    let located = send(request)
    if located.isError or "project.dataFolders" notin change or
        not st.settle(st.project.folders[0].state == psFound and
          st.project.folders[0].path == moved):
      failures.add "Locate did not identify its original folder: " & change & " " & located

    let survey = fx.surveySps()
    st.apply Command(kind: ckJoin, joinFiles: @[JoinFile(path: survey.r, kind: jkSps)])
    doAssert st.settle(st.project.surveyHeld and st.jobs.active.len == 0),
      "the survey was not kept"
    privateAccess(AppState)
    privateAccess(ProjectState)
    privateAccess(JobCountsState)
    # Keep all three controls in view while changing only the command's blocker.
    st.project.offer = true
    st.project.originals[0] = OriginalLook(state: osChanged, path: survey.r)
    st.project.doc.unheld.add SurveyEntry(kind: jkP1, original: placeOf(st.project.dir,
      fx.dir / "missing.p1"))
    const SurveyRows = [
      ("project.survey.clear", "clear survey"), ("project.update", "update survey"),
      ("project.survey.again", "import survey again")]
    st.agentLevel = alChange
    let clear = row(SurveyRows[0][0])
    let lower = send(%*{"kind": SurveyRows[0][1]})
    doAssert lower.isError and "needs keep" in lower and st.project.surveyHeld, lower
    if not clear["change"].getStr.endsWith("Requires keep."):
      failures.add "Clear advertised change when the agent command needed keep"

    st.agentLevel = alKeep
    proc blocked(first: int; why: string) =
      for (id, kind) in SurveyRows[first..^1]:
        let shown = row(id)
        let reply = send(%*{"kind": kind})
        doAssert reply.isError and why in reply,
          kind & " command did not refuse with " & why & ": " & reply
        if shown["available"].getBool or shown{"whyNot"}.getStr != why:
          failures.add kind & " row did not refuse with " & why & ": " & $shown

    st.project.survey = srKeeping
    blocked(0, "Survey work is running: try again when it ends")
    st.project.survey = srLoaded
    st.jobCounts.commitOn = true
    blocked(1, "job counts are being committed")
    st.jobCounts.commitOn = false
    let recordsPath = st.recordsPath
    let recordsState = st.recordsState
    st.recordsState = ssUnavailable
    blocked(1, "the project's records database is unavailable")
    st.recordsState = recordsState
    st.recordsPath = st.userRecordsPath
    blocked(1, "the project's records database is unavailable")
    st.recordsPath = recordsPath

    let cleared = send(%*{"kind": "clear survey"})
    doAssert not cleared.isError and not st.project.surveyHeld, cleared
    doAssert st.settle(st.jobs.active.len == 0), "Clear did not finish"
    for side in ["receivers", "sources"]:
      let id = "project.job." & side & ".files"
      doAssert row(id)["value"].getStr == "on", "the unset kind lost " & id
      let changed = send(%*{"kind": "job switches",
        (if side == "receivers": "jobReceivers" else: "jobSources"): "default"})
      doAssert not changed.isError, changed
    let asked = send(%*{"kind": "clear job counts", "jobSetKind": true, "jobKind": "shot"})
    doAssert asked.body{"status"}.getStr == "asked" and
      st.answer(asked.body["ask"].getStr, aaOnce).len == 0, asked
    st.takeAsks()
    doAssert st.settle(st.jobs.active.len == 0), "the gather kind was not set"
    st.refreshJobLook()
    doAssert st.settle(st.jobCounts.job.have and st.jobCounts.job.page.kind == "shot"),
      "the Project window did not read the shot gather kind"
    for side in ["receivers", "sources"]:
      let prefix = "project.job." & side
      let chosen = if side == "receivers": ".append" else: ".overwrite"
      doAssert row(prefix & chosen)["value"].getStr == "on",
        "the shot gather kind did not set append for " & side
      if row(prefix & ".files").kind != JNull:
        failures.add "by-the-files row was offered for counted shot gathers: " & side
    doAssert failures.len == 0, failures.join("\n")

proc updateRelationRow() =
  withFixtures fx:
    let survey = fx.surveySps()
    let folder = fx.dir / "relation"
    let config = fx.dir / "config"
    let (a, b) = (folder / "a.x", folder / "b.x")
    let sentence = "Name one relation file: a.x and b.x both hold relations"
    var st = initAppState()
    defer: st.shutdown()
    st.rememberFilesIn(config)
    st.apply Command(kind: ckNewProject, projectPath: folder)
    doAssert st.settle(st.inProject and st.recordsReady and st.jobs.active.len == 0)
    st.apply Command(kind: ckJoin, joinFiles: @[
      JoinFile(path: survey.s, kind: jkSps), JoinFile(path: survey.r, kind: jkSps)])
    doAssert st.settle(st.project.surveyHeld and st.jobs.active.len == 0)
    privateAccess(AppState)
    privateAccess(ProjectState)
    st.project.offer = true
    st.project.originals = @[
      OriginalLook(path: a, state: osChanged),
      OriginalLook(path: b, state: osChanged)]
    st.agentLevel = alKeep
    let fe = Frontend()
    var shown = newJNull()
    let response = st.stateReport(fe, """{"parts":["projectOptions"]}""")
    doAssert not response.isError, response
    for entry in response.body["projectOptions"]["options"]:
      if entry["id"].getStr == "project.update": shown = entry
    doAssert shown{"whyNot"}.getStr == sentence,
      "Update did not keep the relation-file sentence: " & $shown
    var applied = false
    let reply = st.runCommand(fe, """{"kind":"update survey"}""", applied)
    doAssert sentence in reply and "Ignored" notin reply,
      "Update did not keep the relation-file sentence: " & reply

proc earlierApplyWhy() =
  withFixtures fx:
    var st = initAppState()
    defer: st.shutdown()
    let path = fx.surveySegy()
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: path, listFolder: false)
    doAssert st.settle(st.shownFile(st.findPanel(MainPanel)) >= 0)
    let s = st.sessions[st.shownFile(st.findPanel(MainPanel))]
    doAssert s.len > 0, "the shown file has no traces"
    privateAccess(AppState)
    st.earlier[s.path] = @[
      FileRecord(traces: 0, name: "none.sgy"),
      FileRecord(traces: s.len + 3, name: "other.sgy"),
      FileRecord(traces: s.len, name: "same.sgy")]
    let response = st.stateReport(Frontend(), """{"parts":["projectOptions"]}""")
    doAssert not response.isError, response
    var rows: array[3, JsonNode]
    for i in 0..2: rows[i] = newJNull()
    for entry in response.body["projectOptions"]["options"]:
      let id = entry["id"].getStr
      for i in 0..2:
        if id == "project.earlier.apply." & $i: rows[i] = entry
    doAssert rows[0]{"whyNot"}.getStr.startsWith("Not offered:"),
      "an earlier output that does not fit gave no reason: " & $rows[0]
    doAssert "how many traces" in rows[0]["whyNot"].getStr, $rows[0]
    doAssert rows[1]{"whyNot"}.getStr.startsWith("Not offered:"),
      "an earlier output that does not fit gave no reason: " & $rows[1]
    doAssert $(s.len + 3) in rows[1]["whyNot"].getStr, $rows[1]
    doAssert rows[2]{"whyNot"}.getStr.len == 0, "a fitting output was refused: " & $rows[2]

var projectWriteGate: Gate

proc projectCloseRow() =
  ## The original row stayed available when the agent's Close command refused.
  withFixtures fx:
    let config = fx.dir / "config"
    let project = fx.dir / "project"
    var st = initAppState()
    defer: st.shutdown()
    st.rememberFilesIn(config)
    st.keepDefaultProjectIn(config)
    st.openDefaultProject()
    doAssert st.settle(st.inProject and st.jobs.active.len == 0)
    st.apply Command(kind: ckNewProject, projectPath: project)
    doAssert st.settle(st.project.dir == project and st.jobs.active.len == 0)
    st.useLiveAgentLevel(alKeep)
    st.askBeforeLeaving(true)
    let fe = Frontend()
    proc closeRow(): JsonNode =
      let report = st.stateReport(fe, """{"parts":["projectOptions"]}""").body
      for row in report["projectOptions"]["options"]:
        if row["id"].getStr == "project.close": return row
      doAssert false, "the Close project row is missing"
    proc sendClose(): string =
      var applied = false
      result = st.runCommand(fe, """{"kind":"close project"}""", applied)
    proc writeWork() =
      projectWriteGate.close()
      discard st.jobs.submit(JobSpec(title: "Write files", lane: jlBackground, ordered: true,
        userWrite: true), proc (ctx: JobContext) {.gcsafe.} = projectWriteGate.waitAt(ctx))
    defer: projectWriteGate.open()

    writeWork()
    let row = closeRow()
    let refused = sendClose()
    doAssert refused.isError and "work is still writing (Write files)" in refused and
      st.project.dir == project and not st.leaveAsking, refused
    doAssert not row["available"].getBool and row{"whyNot"}.getStr.len > 0 and
      refused.body["messages"][0]["text"].getStr ==
        "Ignored \"close project\": " & row["whyNot"].getStr & ".",
      "Close project row did not give the command's ordered-write refusal: " & $row

    st.apply Command(kind: ckCloseProject)
    doAssert st.leaveAsking, "the window could not ask before leaving"
    st.answerLeave(false)
    projectWriteGate.open()
    doAssert st.settle(st.jobs.active.len == 0)
    doAssert closeRow()["available"].getBool, "Close stayed dimmed after the write"
    doAssert not sendClose().isError
    doAssert st.settle(st.project.dir == st.defaultProjectDir and st.jobs.active.len == 0)
    writeWork()
    doAssert closeRow()["available"].getBool and not sendClose().isError,
      "Close was refused in the default project while writing"

proc heldCatalogs() =
  ## An agent at change holds catalogs the project file does not store.
  ## Seen to fail: with projectSettingsJson reading the document, "Held was not
  ## in project.textHeaders" (chosen "" and items empty).
  withFixtures fx:
    let config = fx.dir / "config"
    createDir(config)
    var st = initAppState()
    defer: st.shutdown()
    st.rememberFilesIn(config)
    st.apply Command(kind: ckNewProject, projectPath: fx.dir / "held")
    doAssert st.settle(st.inProject and not st.listSync.opening), "the project was not made"
    st.agentLevel = alChange
    st.apply Command(kind: ckOutputText, origin: coAgent, textAction: otaSave,
      textTemplate: OutputText(name: "Held", encoding: teAscii, lines: @["C01 HELD"]))
    st.apply Command(kind: ckOutputText, origin: coAgent, textAction: otaChoose,
      textTemplate: OutputText(name: "Held"))
    st.apply Command(kind: ckNamePattern, origin: coAgent, patternAction: npaSave,
      namePattern: OutputPattern(name: "Held", separator: nsDot,
        parts: @[NamePart(kind: npStem)]))
    st.apply Command(kind: ckNamePattern, origin: coAgent, patternAction: npaChoose,
      namePattern: OutputPattern(name: "Held"))
    st.apply Command(kind: ckOutputBinary, origin: coAgent, binaryAction: obaSave,
      binarySet: OutputBinary(name: "Held",
        entries: @[BinaryEntry(field: "jobId", value: "3")]))
    st.apply Command(kind: ckOutputBinary, origin: coAgent, binaryAction: obaChoose,
      binarySet: OutputBinary(name: "Held"))
    doAssert st.settle(st.outputTextInEffect == "Held" and
      st.outputPatternInEffect == "Held" and st.outputBinaryInEffect == "Held"),
      "Held was not in effect"
    doAssert st.project.doc.outputTexts.len == 0 and st.project.doc.outputPatterns.len == 0 and
      st.project.doc.outputBinaries.len == 0, "the document stored a held catalog"
    proc project(): JsonNode =
      let answer = st.stateReport(Frontend(), """{"parts":["project"]}""")
      doAssert not answer.isError, answer
      answer.body["project"]
    let p = project()
    proc held(part: JsonNode; name: string) =
      doAssert part["stored"] == %false and part["chosen"] == %"Held" and
        part["items"].len == 1 and part["items"][0]["name"] == %"Held",
        "Held was not in project." & name & ": " & $part
    held(p["textHeaders"], "textHeaders")
    held(p["namePatterns"], "namePatterns")
    held(p["binaryHeaders"], "binaryHeaders")
    doAssert "catalog in effect" in AgentControlDoc,
      "agent-control does not say the catalogs are in effect"
    st.agentLevel = alKeep
    proc resend(kind, actionKey, action, field: string; item: JsonNode) =
      var applied = false
      var command = %*{"kind": kind, actionKey: action}
      command[field] = item
      let answer = st.runCommand(Frontend(), $command, applied)
      doAssert applied and not answer.isError, field & " read back was refused: " & answer
    resend("output text", "textAction", "save", "textTemplate", p["textHeaders"]["items"][0])
    resend("name pattern", "patternAction", "save", "namePattern",
      p["namePatterns"]["items"][0])
    resend("output binary", "binaryAction", "save", "binarySet",
      p["binaryHeaders"]["items"][0])
    doAssert st.project.doc.outputTexts.len == 0, "resending Held stored the template"

proc storedBesideHeld() =
  withFixtures fx:
    ## Base is kept in the project file, then Held is held at change: `stored` stays true.
    ## Seen to fail: with `stored` made to require the live items to equal the document's,
    ## "Base was not stored" for all three catalogs.
    let config = fx.dir / "config"
    createDir(config)
    var st = initAppState()
    defer: st.shutdown()
    st.rememberFilesIn(config)
    st.apply Command(kind: ckNewProject, projectPath: fx.dir / "base")
    doAssert st.settle(st.inProject and not st.listSync.opening), "the project was not made"
    st.agentLevel = alKeep
    st.apply Command(kind: ckOutputText, origin: coAgent, textAction: otaSave,
      textTemplate: OutputText(name: "Base", encoding: teAscii, lines: @["C01 BASE"]))
    st.apply Command(kind: ckNamePattern, origin: coAgent, patternAction: npaSave,
      namePattern: OutputPattern(name: "Base", separator: nsDot,
        parts: @[NamePart(kind: npStem)]))
    st.apply Command(kind: ckOutputBinary, origin: coAgent, binaryAction: obaSave,
      binarySet: OutputBinary(name: "Base",
        entries: @[BinaryEntry(field: "jobId", value: "3")]))
    doAssert st.settle(st.project.doc.outputTexts.len == 1 and
      st.project.doc.outputPatterns.len == 1 and st.project.doc.outputBinaries.len == 1),
      "Base was not kept in the project file"
    st.agentLevel = alChange
    st.apply Command(kind: ckOutputText, origin: coAgent, textAction: otaSave,
      textTemplate: OutputText(name: "Held", encoding: teAscii, lines: @["C01 HELD"]))
    st.apply Command(kind: ckNamePattern, origin: coAgent, patternAction: npaSave,
      namePattern: OutputPattern(name: "Held", separator: nsDot,
        parts: @[NamePart(kind: npStem)]))
    st.apply Command(kind: ckOutputBinary, origin: coAgent, binaryAction: obaSave,
      binarySet: OutputBinary(name: "Held",
        entries: @[BinaryEntry(field: "jobId", value: "3")]))
    doAssert st.settle(st.outputTextsInEffect.len == 2 and st.outputPatternsInEffect.len == 2 and
      st.outputBinariesInEffect.len == 2), "Held was not held beside Base"
    let answer = st.stateReport(Frontend(), """{"parts":["project"]}""")
    doAssert not answer.isError, answer
    for name in ["textHeaders", "namePatterns", "binaryHeaders"]:
      let part = answer.body["project"][name]
      doAssert part["stored"] == %true and part["items"].len == 2, "Base was not stored: " & $part

proc shotLogTable() =
  ## The `shotLog` part's `table`: the columns and a page of rows the Shot log window holds,
  ## each row with the number `edit shot log cell` takes.
  const ShotSample = currentSourcePath().parentDir.parentDir / "samples" / "land" / "shotlog.csv"
  withFixtures fx:
    let config = fx.dir / "config"
    createDir(config)
    var st = initAppState()
    defer: st.shutdown()
    st.rememberFilesIn(config)
    proc ask(arguments: string): JsonNode =
      let answer = st.stateReport(Frontend(), arguments)
      doAssert not answer.isError, answer
      answer.body
    const optionsPart = """{"parts":["shotLogOptions"]}"""
    proc options(): JsonNode =
      let reply = st.stateReport(Frontend(), optionsPart)
      doAssert not reply.isError, "Shot log options must be readable without a frontend"
      reply.body["shotLogOptions"]["options"]
    proc rowOf(rows: JsonNode; id: string): JsonNode =
      for row in rows:
        if row["id"].getStr == "shot-log." & id: return row
      doAssert false, "Missing Shot log option " & id
    let closed = options()
    doAssert closed.len > 8, "the Shot log controls are missing"
    doAssert not ask("{}").hasKey("shotLogOptions"), "Shot log options leaked into the overview"
    doAssert not ask("""{"parts":["shotLog"]}""").hasKey("shotLogOptions"),
      "Shot log options appeared under a different named part"
    doAssert closed.rowOf("sort"){"whyNot"}.getStr == NoShotTable, "A layout needs a project or log"
    doAssert closed.rowOf("edit-cell"){"whyNot"}.getStr == ShotEditNeedsTable,
      "Cell edits need a loaded table"
    doAssert closed.rowOf("sps.run")["whyNot"].getStr == "the shot table holds no shots: " &
      "import a shot log first", "Export lacked the empty-table reason"
    for id in ["filter", "problems-only", "only-selected", "allow-editing", "sps.revision",
        "sps.line", "sps.index", "sps.code", "sps.time", "sps.choose"]:
      let row = closed.rowOf(id)
      doAssert row["value"].getStr == "" and row{"refused"}.getStr.startsWith("The user's"),
        "The read exposed a window-only choice for " & id
    st.agentLevel = alKeep
    var changed = false
    for command in ["""{"kind":"shot log options","shotLogOptions":{"followPlot":true}}""",
        """{"kind":"headers options","headersOptions":{"followPointer":true}}"""]:
      let answer = st.runCommand(Frontend(), command, changed)
      doAssert changed and not answer.isError, answer
    let updated = options()
    for id in ["follow-plot", "follow-pointer"]:
      doAssert updated.rowOf(id)["value"].getStr == "on", "The read used a stale " & id
    let none = ask("""{"parts":["shotLog"]}""")["shotLog"]["table"]
    doAssert none["total"] == %0 and none["rows"].len == 0 and "no shots" in $none["notes"],
      "the table before any import: " & $none
    st.apply Command(kind: ckNewProject, projectPath: fx.dir / "project")
    doAssert st.settle(st.inProject), "the project was not made"
    st.apply Command(kind: ckImportShotLog, logPath: ShotSample)
    doAssert options().rowOf("export-sps"){"whyNot"}.getStr == "The log is still being read.",
      "The named options missed the running import"
    doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0), "the log was not stored"
    let loaded = options()
    let exportOption = loaded.rowOf("sps.run")
    doAssert exportOption["available"].getBool, "Export refused a loaded table"
    doAssert "Requires a file name." in exportOption["change"].getStr
    st.apply Command(kind: ckExportShotSps, spsOptions: initShotSpsOptions())
    let refused = st.log[st.log.len - 1].text
    doAssert not st.spsRunning and "no file name was given" in refused,
      "The command accepted a missing file name"
    st.apply Command(kind: ckExportShotSps, spsOptions: initShotSpsOptions(),
      spsDest: fx.dir / "points.sps")
    let running = options().rowOf("sps.run")
    doAssert not running["available"].getBool and
      running{"whyNot"}.getStr == SpsRunning,
      "The named options missed the running export"
    doAssert st.shotLogWhy(slSpsRun) == SpsRunning,
      "The window's Export tip and the sps.run row say different things"
    st.apply Command(kind: ckExportShotSps, spsOptions: initShotSpsOptions(),
      spsDest: fx.dir / "other.sps")
    doAssert st.log[st.log.len - 1].text ==
      "Ignored \"export SPS\": An SPS export is already running.",
      "a second export: " & st.log[st.log.len - 1].text
    doAssert st.settle(not st.spsRunning), "the SPS export did not end"
    doAssert loaded.rowOf("undo")["value"].getStr == "0" and
      loaded.rowOf("undo"){"whyNot"}.getStr == "No cell edit to undo.", "Undo has no history yet"
    doAssert loaded.rowOf("clear-sort"){"whyNot"}.getStr == "No column sort is set.",
      "Clear sort should say why it is disabled"
    let unknownSort = """{"kind":"shot log layout","slogLayout":{
      "sort":[{"name":"Absent column","descending":true}]}}"""
    let unknownAnswer = st.runCommand(Frontend(), unknownSort, changed)
    doAssert changed and not unknownAnswer.isError, unknownAnswer
    let clearSort = options().rowOf("clear-sort")
    doAssert not clearSort["available"].getBool and
      clearSort{"whyNot"}.getStr == "No column sort is set." and
      clearSort["value"].getStr.len == 0, "Clear sort counted an absent column: " & $clearSort
    let layout = """{"kind":"shot log layout","slogLayout":{"columns":[
      {"name":"SourceLine","hidden":true,"width":8}],"sort":[
      {"name":"SourcePoint","descending":true}]}}"""
    let layoutAnswer = st.runCommand(Frontend(), layout, changed)
    doAssert changed and not layoutAnswer.isError, layoutAnswer
    let arranged = options()
    doAssert arranged.rowOf("sort")["value"].getStr == "SourcePoint descending"
    doAssert arranged.rowOf("clear-sort")["available"].getBool
    doAssert "SourceLine hidden" in arranged.rowOf("show-columns")["value"].getStr
    let whole = ask("""{"parts":["shotLog"]}""")["shotLog"]
    doAssert whole.hasKey("followPlot") and whole.hasKey("options"), "the present fields went"
    let t = whole["table"]
    let n = st.shotTableView.view.rows.len
    doAssert n >= 3 and t["total"].getInt == n and t["rows"].len == n, $t{"total"}
    let names = t["columns"].mapIt(it["name"].getStr)
    doAssert names.len > 3 and "SourceLine" in names, "columns: " & $names
    for i, r in t["rows"].elems:
      doAssert r["row"].getInt == i and r["cells"].len == names.len, "row " & $i & ": " & $r
      doAssert r["timeUs"].getBiggestInt == st.shotTableView.view.rows[i].timeUtcUs.get,
        "time of row " & $i
    doAssert t["rows"][0]["time"].getStr == "2026-03-01 00:00:00.000000", $t["rows"][0]
    # paged like the other tables, and only when `shotLog` is named
    let all = ask("{}")["shotLog"]["table"]
    doAssert all["rows"].len == 0 and all["total"].getInt == n, "rows without naming the part"
    let page = ask("""{"parts":["shotLog"],"offset":1,"rows":2}""")["shotLog"]["table"]
    doAssert page["rows"].len == 2 and page["rows"][0]["row"].getInt == 1 and
      page["next"].getInt == 3 and page["total"].getInt == n, $page
    # the row number is the one the edit takes
    let col = t["columns"].elems.filterIt(it["name"].getStr == "SourceLine")[0]["col"].getInt
    let at = names.find("SourceLine")
    st.agentLevel = alKeep
    var applied = false
    let r1 = st.runCommand(Frontend(), $(%*{"kind": "edit shot log cell", "logRow": 1,
      "logCol": col, "logCell": "2999"}), applied)
    doAssert applied and not r1.startsWith("error"), "the edit: " & r1
    doAssert st.settle(st.shotTableView[].shownCell(1, crSourceLine, "") == "2999" and
      not st.shotTableState.editing), "the edit did not end"
    let back = ask("""{"parts":["shotLog"],"offset":1,"rows":1}""")["shotLog"]["table"]
    doAssert back["rows"][0]["cells"][at].getStr in ["2999", "2999.0"],
      "the edited cell reads back as " & $back["rows"][0]["cells"][at]
    doAssert options().rowOf("undo")["value"].getStr == "1", "The undo count stayed stale"
    let undo = st.runCommand(Frontend(), """{"kind":"undo shot log edit"}""", applied)
    doAssert applied and not undo.isError, undo
    doAssert st.settle(not st.shotTableState.editing), "the undo did not end"
    doAssert options().rowOf("redo")["value"].getStr == "1", "The redo count stayed stale"
    let redo = st.runCommand(Frontend(), """{"kind":"redo shot log edit"}""", applied)
    doAssert applied and not redo.isError, redo
    doAssert st.settle(not st.shotTableState.editing), "the redo did not end"
    doAssert options().rowOf("redo"){"whyNot"}.getStr == "No cell edit to redo.",
      "Redo should say why the history is empty"

    var withoutProject = initAppState()
    defer: withoutProject.shutdown()
    withoutProject.apply Command(kind: ckImportShotLog, logPath: ShotSample)
    doAssert withoutProject.settle(withoutProject.shotTableListed and
      withoutProject.shotTableState.session), "the log was not read for this run"
    let temporary = withoutProject.stateReport(Frontend(), optionsPart).body["shotLogOptions"]
    doAssert temporary["options"].rowOf("edit-cell"){"whyNot"}.getStr == SessionNotEdited,
      "The named options missed the read-only table"
    # rows but no shot point: the row and the command give the window's own sentence
    let noPoint = fx.dir / "nopoint.csv"
    writeFile(noPoint, "X,Y,UTC microseconds\n5,6,1300000010000000\n7,8,1300000020000000\n")
    withoutProject.apply Command(kind: ckImportShotLog, logPath: noPoint)
    doAssert withoutProject.settle(withoutProject.shotTableListed and
      withoutProject.jobs.active.len == 0 and withoutProject.shotTableView.view.rows.len == 2),
      "the log without a shot point was not read"
    doAssert not withoutProject.shotTableView[].hasShotPoint, "the log has a shot point"
    let noRows = withoutProject.stateReport(Frontend(), optionsPart)
      .body["shotLogOptions"]["options"].rowOf("sps.run")
    doAssert not noRows["available"].getBool and noRows{"whyNot"}.getStr == NoSpsRows,
      "sps.run for a table with no shot point: " & $noRows
    withoutProject.apply Command(kind: ckExportShotSps, spsOptions: initShotSpsOptions(),
      spsDest: fx.dir / "nopoint.sps")
    doAssert not withoutProject.spsRunning and
      withoutProject.log[withoutProject.log.len - 1].text ==
      "Ignored \"export SPS\": " & NoSpsRows,
      "the command with no shot point: " & withoutProject.log[withoutProject.log.len - 1].text

proc shotColumnsRows() =
  # Read the staged map by name, cancel it, then apply an edited map and an unchanged one.
  withFixtures fx:
    var st = initAppState()
    defer: discard st.shutdown()
    st.rememberFilesIn(fx.dir / "config")
    st.apply Command(kind: ckNewProject, projectPath: fx.dir / "project")
    doAssert st.settle(st.inProject and st.jobs.active.len == 0), "the project was not made"
    const part = """{"parts":["shotColumnsOptions"]}"""
    st.agentLevel = alKeep
    proc columns(): JsonNode =
      let reply = st.stateReport(Frontend(), part)
      doAssert not reply.isError, "the Columns options must be readable without a frontend"
      result = reply.body["shotColumnsOptions"]
    proc rowOf(all: JsonNode; option: ColumnsOption): JsonNode =
      for row in all:
        if row["id"].getStr == columnsWords(option).id: return row
      doAssert false, "no Columns row " & $option
    proc importLog(arguments: JsonNode) =
      arguments["kind"] = %"import shot log"
      var applied = false
      let answer = st.runCommand(Frontend(), $arguments, applied)
      doAssert applied and not answer.isError, answer
    doAssert not st.stateReport(Frontend(), "{}").body.hasKey("shotColumnsOptions"),
      "the Columns options leaked into the overview"
    let empty = columns()
    doAssert not empty.hasKey("map"), "map with no staged import"
    let none = empty["options"]
    for option in ColumnsOption:
      let row = none.rowOf(option)
      doAssert row["label"].getStr == columnsWords(option).label and
        row["explain"].getStr == columnsWords(option).explain, "words differ for " & $option
      doAssert not row["available"].getBool and row["whyNot"].getStr == "No shot log is being " &
        "imported.", "a row of no import is held for " & $option & ": " & $row
      doAssert row{"value"}.getStr == "", "a value with no import for " & $option
      doAssert (row{"change"}.getStr.len > 0) != (row{"refused"}.getStr.len > 0), $option
    let held = fx.dir / "held.csv"
    writeFile(held, "ticks;note\n1300000001000000;a\n")
    importLog(%*{"logPath": held, "logShowMap": true})
    doAssert st.settle(st.shotImportMapping.open and st.jobs.active.len == 0),
      "the map was not held"
    let read = columns()
    let staged = read["options"]
    let map = st.shotImportMapping.map
    doAssert read.hasKey("map"), "missing staged map"
    doAssert read["map"] == toJson(map), "the staged map differs from Apply's map"
    doAssert staged.rowOf(coDelimiter)["value"].getStr == $map.delimiter
    doAssert staged.rowOf(coSkip)["value"].getStr == $map.skipLines
    doAssert staged.rowOf(coHeader)["value"].getStr == (if map.hasHeader: "on" else: "off")
    doAssert staged.rowOf(coClock)["value"].getStr == $map.clock
    doAssert staged.rowOf(coPattern)["value"].getStr == map.dateTimePattern
    doAssert staged.rowOf(coRole)["value"].getStr.startsWith("Column 1: "),
      $staged.rowOf(coRole)
    for option in [coDelimiter, coSkip, coHeader, coClock, coPattern, coSentinels, coRole,
        coName, coApply]:
      doAssert staged.rowOf(option)["available"].getBool == (option != coApply or
        mapFault(map).len == 0), $option
    let review = st.shotImportMapping.review
    let reviewArg = "logReview (" & $review & ")"
    let applyChange = staged.rowOf(coApply){"change"}.getStr
    doAssert "logAcceptMap (true)" in applyChange and reviewArg in applyChange and
      "logMap" in applyChange and "shotColumnsOptions.map" in applyChange,
      "Apply does not say how to accept the staged map"
    let cancelChange = staged.rowOf(coCancel){"change"}.getStr
    doAssert "logDropMap (true)" in cancelChange and reviewArg in cancelChange,
      "Cancel does not say how to discard the staged map"
    for option in [coApply, coCancel]:
      doAssert staged.rowOf(option){"refused"}.getStr == "", $option
    doAssert none.len == ord(high(ColumnsOption)) + 1, "a row that is no control of the window"
    for row in none:
      for words in [row["explain"].getStr, row{"change"}.getStr, row{"refused"}.getStr]:
        for path in ["logPath", "logShowMap", "logMapped"]:
          doAssert path notin words, row["id"].getStr & " describes the import's paths: " & words
    for option in [coDelimiter, coSkip, coHeader, coClock, coPattern, coSentinels, coRole,
        coName]:
      let change = staged.rowOf(option)["change"].getStr
      doAssert "logAcceptMap (true)" in change and reviewArg in change and
        "logMap" in change and "shotColumnsOptions.map" in change,
        "the value row does not carry Apply's command: " & $option & ": " & change
      doAssert "Unapplied edits are the user's" in change,
        "The staged value needs a scope for " & $option
    doAssert "delimiter" in staged.rowOf(coDelimiter)["change"].getStr,
      "Delimiter does not say which field of the map it is"
    for option in [coPresets, coGuess]:
      doAssert staged.rowOf(option){"refused"}.getStr.len > 0 and
        staged.rowOf(option){"change"}.getStr == "", $option
    # a map with GPSTB on two columns cannot be applied: Apply says why, as the window does
    var offer = st.shotImportMapping
    offer.map.roles = @[crGpsMicros, crGpsMicros]
    let fault = mapFault(offer.map)
    doAssert fault.len > 0
    let held2 = offer.columnsDocs[ord(coApply)]
    doAssert not held2.available and held2.whyNot == fault, "Apply's reason: " & held2.whyNot
    doAssert offer.columnsDocs[ord(coDelimiter)].available
    # A clear stays busy until the next drain, even if the worker has already finished.
    st.apply Command(kind: ckClearJobCounts, jobConfirmed: true)
    doAssert st.jobCounts.writing
    let busy = columns()
    doAssert busy["map"] == read["map"]
    for option in [coCancel, coApply, coDelimiter, coSkip, coHeader, coClock, coPattern,
        coSentinels, coRole, coName]:
      let row = busy["options"].rowOf(option)
      doAssert not row["available"].getBool and
        row{"whyNot"}.getStr == "job counts are being committed", "busy " & $option
    for option in [coPresets, coGuess]:
      doAssert busy["options"].rowOf(option) == staged.rowOf(option), $option
    doAssert not st.shotColumnsDocs[ord(coCancel)].available, "busy Cancel in the core read"
    doAssert st.settle(not st.jobCounts.writing), "the job-count clear did not finish"
    doAssert columns()["options"] == staged, "a finished clear still blocks the map"
    importLog(%*{"logDropMap": true, "logReview": review})
    doAssert st.settle(not st.shotImportMapping.open), "the dialog was not answered"
    let dropped = columns()
    doAssert not dropped.hasKey("map"), "Cancel kept the map"
    doAssert not dropped["options"].rowOf(coApply)["available"].getBool and
      dropped["options"].rowOf(coDelimiter){"value"}.getStr == "",
      "a dropped import kept its value"
    doAssert not st.shotTableListed, "Cancel installed the staged log"

    let supplied = %*{"delimiter": "semicolon", "hasHeader": true,
      "roles": ["Time (UTC)", "User defined"], "names": ["", "Crew"],
      "dateTimePattern": "epoch microseconds"}
    # a value row's change, sent with a changed map, applies that map: the staged one skips
    # the only row, the one accepted reads it again
    let skipping = supplied.copy
    skipping["skipLines"] = %1
    importLog(%*{"logPath": held, "logMapped": true, "logMap": skipping, "logShowMap": true})
    doAssert st.settle(st.shotImportMapping.open and st.jobs.active.len == 0),
      "the mapped import was not held"
    let mapped = columns()
    let restaged = mapped["options"]
    doAssert restaged.rowOf(coSkip)["value"].getStr == "1", $restaged.rowOf(coSkip)
    let skipChange = restaged.rowOf(coSkip)["change"].getStr
    let review2 = st.shotImportMapping.review
    doAssert "logAcceptMap (true)" in skipChange and
      "logReview (" & $review2 & ")" in skipChange, skipChange
    let edited = mapped["map"]
    edited["skipLines"] = %0
    importLog(%*{"logAcceptMap": true, "logReview": review2, "logMap": edited})
    doAssert st.settle(st.shotTableListed and not st.shotImportMapping.open and
      st.jobs.active.len == 0), "Apply did not install the mapped import"
    let table = st.shotTableView
    doAssert table.view.rows.len == 1 and
      table.view.rows[0].timeUtcUs == some(1_300_000_001_000_000'i64),
      "the full semicolon map did not read the expected time"
    doAssert toJson(st.project.doc.lastShotMap.get.map) == edited

    let depths = fx.dir / "depths.csv"
    writeFile(depths, """
GPSTB;Depth
1300000001000000;1,5
1300000002000000;2,25
""")
    importLog(%*{"logPath": depths, "logShowMap": true, "logAnswer": "remove"})
    doAssert st.settle(st.shotImportMapping.open and st.jobs.active.len == 0),
      "the decimal-comma import was not held"
    let offerDepths = st.shotImportMapping
    let whole = columns()["map"]
    doAssert offerDepths.map.decimalComma and whole == toJson(offerDepths.map)
    for field in ["decimalComma", "timeSplit", "lengthUnit"]:
      doAssert whole.hasKey(field), "missing " & field
    importLog(%*{"logAcceptMap": true, "logReview": offerDepths.review, "logMap": whole})
    doAssert st.settle(st.shotTableListed and not st.shotImportMapping.open and
      st.jobs.active.len == 0), "Apply did not install the decimal-comma import"
    doAssert st.project.doc.lastShotMap.get.map == offerDepths.map, "Apply changed the map"
    let shots = st.shotTableView.view.rows
    doAssert shots.len == 2 and shots[0].sourceDepth == 1.5 and shots[1].sourceDepth == 2.25,
      "Apply lost the decimal-comma depths"
    doAssert not columns().hasKey("map"), "Apply kept the map"

proc flaggedShotRow() =
  ## A row the Shot log window flags carries that status text; a clean row is empty.
  withFixtures fx:
    var st = initAppState()
    defer: discard st.shutdown()
    st.rememberFilesIn(fx.dir / "config")
    st.apply Command(kind: ckNewProject, projectPath: fx.dir / "project")
    doAssert st.settle(st.inProject and st.jobs.active.len == 0), "the project was not made"
    let flagged = fx.dir / "flagged.csv"
    writeFile(flagged, "shot point,X,UTC microseconds\n1,abc,1300000030000000\n" &
      "2,5,1300000010000000\n")
    st.apply Command(kind: ckImportShotLog, logPath: flagged)
    doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0 and
      st.shotTableState.problems.items.len > 0),
      "the flagged log left no problem: " & $st.shotTableState.problems.items
    let shown = st.stateReport(Frontend(), """{"parts":["shotLog"]}""").body["shotLog"]["table"]
    var expected = newSeq[string](shown["rows"].len)
    for p in st.shotTableState.problems.items:
      if p.row in 0 ..< expected.len:
        if expected[p.row].len > 0: expected[p.row].add "; "
        expected[p.row].add p.text
    var saw = false
    for i, r in shown["rows"].elems:
      doAssert r["problems"].getStr == expected[i], "row " & $i & " problems: " & $r
      if expected[i].len > 0: saw = true
    doAssert saw, "no flagged row: " & $st.shotTableState.problems.items

proc refuseList(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  if op == foList and path.endsWith("projects"):
    raise newException(OSError, "the folder went away")

proc gatherPickRows() =
  privateAccess(AppState)
  privateAccess(Remembered)
  withFixtures fx:
    var st = initAppState()
    defer: st.shutdown()
    st.rememberFilesIn(fx.dir / "config")
    st.apply Command(kind: ckNewProject, projectPath: fx.dir / "project")
    doAssert st.settle(st.inProject and st.projectOpening.len == 0 and st.recordsReady)
    let store = st.recordsStore
    let made = st.records.ask(writeRequest(store, @[
      contentOp(100, 1, none(uint64), Traces, 10),
      contentOp(100, 2, none(uint64), Traces, 10),
      contentOp(100, 3, none(uint64), Traces, 10)]), 30_000)
    doAssert made.kind == akOk and made.results.len == 3, made.why
    let gather = gatherSession([8, 3, 6, 4, 0, 1, 2, 5])
    var looks: seq[SourceLook] = @[]
    for path in gather.gatherSources:
      looks.add SourceLook(path: path, standing: ssNothing, traces: Traces)
    for i, shot in [8, 3]:
      let content = made.results[i].id
      looks[i].standing = ssRemembered
      looks[i].content = content
      let mark = PickMark(trace: shotTrace(shot), source: psAgent, verdict: pvCannotJudge,
        reason: "shot " & $shot, madeAt: 100)
      var unrelated = mark
      unrelated.trace = 0
      unrelated.reason = "another trace"
      let written = st.records.ask(picksWriteRequest(store, content, @[unrelated, mark]), 30_000)
      doAssert written.kind == akOk, written.why
    looks[4].standing = ssUnconfirmed
    st.remembered.add Remembered(path: looks[3].path, state: rsNew)
    st.remembered.add Remembered(path: looks[5].path, state: rsLookingUp)
    st.takeGathered(Msg(kind: mkGathered, gathered: gather, gatherLooks: looks))
    doAssert st.settle(st.panel(MainPanel).laidOut)
    var display = st.panel(MainPanel).layers[0].display
    display.firstBreaks = true
    st.apply Command(kind: ckDisplay, panel: MainPanel, display: display)
    let fe = Frontend()
    doAssert st.settle(busy(st, fe).len == 0)
    proc picks(only = "all"; offset = 0; rows = 4): JsonNode =
      let ask = %*{"parts": ["picks"], "only": only, "offset": offset, "rows": rows}
      result = st.stateReport(fe, $ask).body["picks"]
    doAssert st.records.ask(fenceRequest(store), 30_000).kind == akOk
    discard st.drainInbox()
    discard st.drainInbox()
    rememberedVisits = 0
    sourceResolutions = 0
    discard st.drainInbox()
    doAssert rememberedVisits == 0 and sourceResolutions == 0,
      "an unchanged inbox frame revisited remembered files or gather sources"
    let waitingPath = fx.dir / "waiting.sgy"
    let waitingIndex = st.remembered.len
    st.remembered.add Remembered(path: waitingPath, state: rsNew,
      making: RequestId(high(uint64)))
    discard st.edits.mgetOrPut(waitingPath, FileEdits()).change(teKilled, [0], true)
    discard st.drainInbox()
    sourceResolutions = 0
    discard st.drainInbox()
    st.remembered.removeAt(waitingIndex)
    st.edits.del(waitingPath)
    doAssert sourceResolutions == 0, "a pending content write invalidated an unchanged frame"
    let table = picks(rows = 8)
    let marks = table.col("marks")
    doAssert table.rowsOf[0][marks]{0}{"reason"}.getStr == "shot 8" and
      table.rowsOf[1][marks]{0}{"reason"}.getStr == "shot 3",
      "source marks did not land on the gather rows"
    doAssert "on another view" in table.rowsOf[0][marks][0]["stale"].getStr
    doAssert table["marks"]["state"].getStr == "ready", $table["marks"]
    doAssert table.rowsOf[2][marks].kind == JNull and
      table.rowsOf[3][marks].kind == JNull, "unknown gather marks were not null"
    doAssert table["notes"].elems.anyIt("shot-07.sgy" in it.getStr and
      "shot-05.sgy" in it.getStr and "1 more" in it.getStr and
      "shot-06.sgy" notin it.getStr), "the marks note did not name the first five unknown sources"
    for (row, expected) in [(
        3, "shot-05.sgy (no content in the records database yet)"),
        (5, "shot-02.sgy (still being identified in the records database: call wait and send it " &
          "again)"),
        (4, "shot-01.sgy (not yet known to be a remembered content: open it to check " &
          "(command open file), call wait and send it again)"),
        (2, "shot-07.sgy (has no content in the records database yet: open it " &
          "(command open file) and send it again)")].items:
      doAssert table.rowsOf[row][marks].kind == JNull
      doAssert table["notes"].elems.anyIt(expected in it.getStr),
        "missing source reason " & expected & ": " & $table["notes"]
    let first = picks("marked", rows = 1)
    let next = picks("marked", offset = first["next"].getInt, rows = 1)
    doAssert first["total"].getInt == 2 and first["next"].getInt == 1 and
      next["next"].kind == JNull and first["revision"] == next["revision"]
    doAssert first.rowsOf[0] == table.rowsOf[0] and next.rowsOf[0] == table.rowsOf[1],
      "marked pages did not keep the marked gather rows"
    looks[2].standing = ssRemembered
    looks[2].content = made.results[2].id
    st.gatherSources.bindGather(gather.path, looks)
    doAssert st.settle(picks().rowsOf[2][marks].kind == JArray)
    let known = picks()
    doAssert known.rowsOf[2][marks].len == 0 and known.rowsOf[3][marks].kind == JNull
    doAssert known["revision"] != table["revision"], "known empty marks kept the old revision"
    doAssert known["notes"].elems.allIt("shot-07.sgy" notin it.getStr),
      "the note still named a known source"

    inc looks[0].identity.quick
    st.remembered.removeAt(0)
    looks[3].standing = ssUnread
    looks[3].why = "could not read source bytes"
    st.gatherSources.bindGather(gather.path, looks)
    let unavailable = picks()
    doAssert unavailable.rowsOf[0][marks].kind == JNull and
      unavailable.rowsOf[3][marks].kind == JNull
    doAssert unavailable["notes"].elems.anyIt("shot-09.sgy (gather again)" in it.getStr),
      "changed source lost gather again"
    doAssert unavailable["notes"].elems.anyIt(
      "shot-05.sgy (could not read source bytes)" in it.getStr),
      "unreadable source lost its reason"

    looks[4].standing = ssNotLooked
    st.remembered[0].state = rsSession
    st.gatherSources.bindGather(gather.path, looks)
    let noLookup = picks()
    doAssert noLookup["notes"].elems.anyIt(
      "shot-01.sgy (this gather could not look up the source in the records database)" in
      it.getStr),
      "the source without a lookup lost its reason"
    doAssert noLookup["notes"].elems.anyIt(
      "shot-02.sgy (nothing is remembered in this run)" in it.getStr),
      "the session-only source lost its reason"

proc medianSpreadParity() =
  ## The median and spread an agent reads of the pick residuals and of the position errors,
  ## to the last bit: an odd count, an even one, one value, none and all equal.
  const Unjudged = @[NaN, NaN, NaN]
  for (name, values, median, spread, largest) in [
      ("odd", @[9.0, 1.0, 4.0, 2.0, 7.0], 4.0, 1.4826 * 3.0, 9.0),
      ("even", @[8.0, 1.0, 2.0, 4.0], 3.0, 1.4826 * 1.5, 8.0),
      ("one value", @[5.5], 5.5, 0.0, 5.5),
      ("none", newSeq[float64](), NaN, NaN, NaN),
      ("all equal", @[3.0, 3.0, 3.0, 3.0], 3.0, 0.0, 3.0)]:
    # traces without a value stand beside the others: they are not counted
    let all = values & Unjudged
    var b = FirstBreaks(state: bkDone, first: 0, modelled: all.len)
    b.pickMs = newSeq[float64](all.len)
    b.modelMs = newSeq[float64](all.len)
    for i, v in all: (b.pickMs[i], b.modelMs[i]) = (100.0 + v, 100.0)
    b.confidence = newSeqWith(all.len, 1.0)
    b.offsetAbs = newSeqWith(all.len, 100.0)
    let page = Page(offset: 0, limit: 100)
    let picks = picksTable(b, keysOf(all.len), FileEdits(), context(0), "", page)["summary"]
    let facts = PositionFacts(checked: true, tolerance: 100.0, unit: "metres", distance: all)
    let ctx = GeometryContext(file: RecordFile(id: 1), coordinateUnit: "metres",
      offsetUnit: "metres")
    let geometry = geometryTable(keysOf(all.len), 0 ..< all.len, ctx, facts, "", page)["summary"]
    doAssert picks["residualRows"].getInt == values.len and
      geometry["positionErrors"].getInt == values.len, name
    for (key, got, want) in [
        ("residualMedianAllMs", picks["residualMedianAllMs"], median),
        ("residualSpreadAllMs", picks["residualSpreadAllMs"], spread),
        ("positionErrorMedian", geometry["positionErrorMedian"], median),
        ("positionErrorMax", geometry["positionErrorMax"], largest)]:
      let same = if want.isNaN: got.kind == JNull
                 else: got.kind == JFloat and got.getFloat == want
      doAssert same, name & ": " & key & " is " & $got & ", not " & $want

proc main*() =
  sliceOptionsNamed()
  generateOptionsNamed()
  referenceOptionsNamed()
  archiveIndexReasons()
  gatherPickRows()
  block traceQualityOptions:
    var st = initAppState()
    defer: st.shutdown()
    const part = """{"parts":["qualityOptions"]}"""
    let reply = st.stateReport(Frontend(), part)
    doAssert not reply.isError, "Trace quality options must be readable"
    let rows = reply.body["qualityOptions"]["options"]
    let ids = ["tab.file", "file.add", "add.confirm", "add.cancel", "file.stop", "tab.folder",
      "folder", "subfolders", "run", "untold", "folder.add", "folder.stop", "side", "export",
      "statistics", "unread", "filter", "sort.line", "sort.point", "sort.lacking",
      "sort.lackfiles", "sort.traces", "sort.killed", "sort.bad", "sort.dead", "sort.zero",
      "sort.constant", "sort.clipped", "sort.spiky", "sort.offset", "sort.nonfinite",
      "sort.noisytested", "sort.noisy", "sort.weaktested", "sort.weak",
      "sort.snrtested", "sort.lowsnr", "tab.database",
      "database.side", "database.component", "database.sort", "database.export",
      "database.previous", "database.next"]
    doAssert rows.len == ids.len, "the Trace quality read should cover all controls"
    for i, id in ids:
      let row = rows[i]
      doAssert row["id"].getStr == "quality." & id, $row
      doAssert row["label"].getStr.len > 0 and row["explain"].getStr.len > 0, $row
      doAssert row.hasKey("change") != row.hasKey("refused"), $row
    doAssert rows[0]["whyNot"].getStr == "Open a file first."
    doAssert rows[1]["whyNot"].getStr == "no project is open"
    doAssert rows[4]{"whyNot"}.getStr == "No scan is running for this tab.",
      "File Stop should give the no-scan reason"
    doAssert rows[8]["whyNot"].getStr == "Choose a folder first."
    let component = rows[ids.find("database.component")]
    doAssert component["value"].getStr == "" and "user's choice" in component["refused"].getStr
    doAssert rows[ids.find("database.export")]{"whyNot"}.getStr ==
      "Nothing is remembered in this run, so there are no job counts.",
      "Database export should give the no-database reason"
    doAssert not st.stateReport(Frontend(), "{}").body.hasKey("qualityOptions"),
      "the named Trace quality part appeared in the overview"
    doAssert "qualityOptions" in toolList(), "the Trace quality read is missing from the tool list"
    doAssert st.stateReport(Frontend(), """{"parts":["quality"]}""").body["quality"]["options"] ==
      rows, "the named report and options give different Trace quality controls"

  block missingOptionsNamed:
    let st = initAppState()
    let fe = Frontend()
    let envelope = parseJson(st.stateReport(fe, """{"parts":["missingOptions"]}"""))
    doAssert not envelope{"isError"}.getBool, "the named Missing traces read was refused"
    let reply = parseJson(envelope["content"][0]["text"].getStr)
    doAssert reply.hasKey("missingOptions"), "the named Missing traces read was refused"
    let rows = reply["missingOptions"]["options"]
    let ids = ["tab.file", "file.add", "add.confirm", "add.cancel", "file.stop",
      "tab.folder", "folder", "subfolders", "run", "untold", "folder.add", "folder.stop",
      "figures", "export", "export.pdf", "pdf.paper", "statistics", "skipped", "unmatched",
      "notchecked", "filter",
      "sort.receiver.line", "sort.receiver.point", "sort.source.line", "sort.source.point",
      "sort.missing", "tab.database", "database.side", "database.allrows", "database.sort",
      "database.export", "database.previous", "database.next"]
    doAssert rows.len == ids.len, "the Missing traces read should cover all controls"
    var byId: Table[string, JsonNode]
    for i, id in ids:
      let row = rows[i]
      doAssert row["id"].getStr == "missing." & id, $row
      doAssert row["label"].getStr.len > 0 and row["explain"].getStr.len > 0, $row
      doAssert row.hasKey("change") != row.hasKey("refused"), $row
      byId[id] = row
    doAssert byId["tab.file"]["whyNot"].getStr ==
      "No relation records (X records) are imported, so there is nothing to" &
        " check against: import a survey with an X or O relation file."
    doAssert byId["file.add"]["whyNot"].getStr == "no project is open"
    doAssert byId["folder.stop"]["whyNot"].getStr == "No scan is running for this tab."
    doAssert byId["figures"]["label"] == %"Help for the statistic lines" and
      byId["figures"]["refused"].getStr.startsWith("Informational."), $byId["figures"]
    doAssert byId["export.pdf"]["label"] == %"Export PDF..." and
      byId["export.pdf"].hasKey("refused")
    doAssert byId["pdf.paper"]["value"] == %"Letter" and byId["pdf.paper"].hasKey("refused")
    for id in ["database.side", "database.allrows", "database.sort", "filter", "statistics"]:
      doAssert byId[id]["value"].getStr == "" and "user's choice" in byId[id]["refused"].getStr
    doAssert byId["database.export"]["whyNot"].getStr ==
      "Nothing is remembered in this run, so there are no job counts."
    let overview = st.stateReport(fe, "{}").body
    doAssert not overview.hasKey("missingOptions"), "the named read appeared in the overview"
    doAssert overview["missing"]["options"].len == 9, "the overview lost the original report rows"
    doAssert "missingOptions" in toolList(), "the Missing traces read is missing from the tool list"
    doAssert st.stateReport(fe, """{"parts":["missing"]}""").body["missing"]["options"] == rows

  block headersCommandContracts:
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      st.agentLevel = alKeep
      const named = """{"parts":["headersOptions","headers"]}"""
      var failures: seq[string]
      template expect(condition: bool; message: string) =
        if not condition: failures.add message
      proc readPart(): JsonNode = st.stateReport(Frontend(), named).body
      proc row(report: JsonNode; id: string): JsonNode =
        for item in report["headersOptions"]["options"]:
          if item["id"].getStr == "headers." & id: return item
        result = newJObject()

      let initial = readPart()
      for (id, label) in [("copy.value", "Copy"), ("summary.copy", "Copy the summary"),
          ("copy.column", "Copy the column of"), ("copy.table", "Copy the table"),
          ("copy.text", "Copy the text"), ("table.copy.row", "Copy the row"),
          ("table.copy.rows", "Copy the rows read")]:
        let item = initial.row(id)
        expect(item{"label"}.getStr == label and "clipboard" in item{"refused"}.getStr,
          "missing user-only Copy action " & label)

      let dir = fx.dir / "4321" / "20010203"
      let datTime = DatTime(year: 2001, month: 2, day: 3, hour: 4, second: 30,
        nanosecond: 500_000_000)
      let vibTime = VibTime(year: 2001, month: 2, day: 3, hour: 4, second: 30)
      let path = datFile(dir, "4321_0.dat", SynthDat(samples: 600, serial: 4321,
        vibrator: 12, trigger: datTime))
      let partner = vibFile(dir, "0007.VIB", SynthVib(start: vibTime))
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path, listFolder: false)
      doAssert st.settle(st.sessions.len == 1 and st.shownFile(st.findPanel(MainPanel)) >= 0)
      let dat = readPart()
      let pair = dat.row("summary.pair")
      expect(pair["available"].getBool and "not looked for yet" in pair["value"].getStr and
        "open pair" in pair["change"].getStr and "Omit path" in pair["change"].getStr and
        "main panel" in pair["change"].getStr, "the partner row must search with path omitted")
      expect(pair["label"].getStr == "Open the .vib of this sweep", "the .dat button names .vib")
      for id in ["sets.previous", "sets.next"]:
        let page = dat.row(id)
        expect(not page["available"].getBool and
          page["whyNot"].getStr == "The record shown has no channel sets to page through.",
          "signature file should have no paging: " & id)
      var applied = false
      expect(not st.runCommand(Frontend(), """{"kind":"open pair","panel":1}""", applied).isError,
        "open pair refused the advertised request")
      doAssert st.settle(st.shownFile(st.findPanel(MainPanel)) >= 0 and
        st.sessions[st.shownFile(st.findPanel(MainPanel))].path == partner),
        "open pair did not find the signature partner: " & st.pairText(path)
      let vib = readPart().row("summary.pair")
      doAssert vib["label"] == %"Open the .dat of this sweep" and
        "4321_0.dat" in vib["value"].getStr, $vib

      let segy = fx.surveySegy()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: segy, listFolder: false)
      doAssert st.settle(st.shownFile(st.findPanel(MainPanel)) >= 0 and
        st.sessions[st.shownFile(st.findPanel(MainPanel))].path == segy)
      let request = %*{"fields": ["keys.offset"], "graph": "keys.offset",
        "findField": "keys.offset", "findValue": "10..20", "sortBy": "keys.offset",
        "descending": true, "rows": {"a": 0, "b": 9}}
      let inspect = %*{"kind": "headers shown", "inspect": ["trace table"], "table": request}
      doAssert not st.runCommand(Frontend(), $inspect, applied).isError
      let shown = readPart()
      let asked = shown["headers"]["table"]["asked"]
      for (id, field) in [("table.graph", "graph"), ("table.find.field", "findField"),
          ("table.find.value", "findValue")]:
        let item = shown.row(id)
        expect(item{"value"} == asked[field] and item{"value"} == request[field] and
          "headers shown" in item{"change"}.getStr and "headers.table.asked" in
          item{"change"}.getStr and "user" in item{"change"}.getStr,
          "held reader request and the user's choice are separate for " & field)
      let unrelated = %*{"kind": "headers shown", "inspect": ["record headers"],
        "table": request}
      doAssert not st.runCommand(Frontend(), $unrelated, applied).isError
      let record = readPart()
      for id in ["table.graph", "table.find.field", "table.find.value", "table.sort"]:
        doAssert record.row(id){"value"} == %"", "inactive trace-table request leaks into " & id
      let sort = shown.row("table.sort")
      expect(sort{"value"}.getStr == "keys.offset (descending)" and
        "Click to sort by it" in sort{"explain"}.getStr and "sortBy" in
        sort{"change"}.getStr and "descending" in sort{"change"}.getStr,
        "sort row must describe the held sortBy and descending")

      let settings = %*{"columns": ["Description", "Name"], "tableFields": ["a, b"]}
      let command = %*{"kind": "headers options", "headersOptions": settings}
      doAssert not st.runCommand(Frontend(), $command, applied).isError
      let saved = readPart()
      let arrays = saved["headersOptions"]
      expect(arrays{"columns"} == settings["columns"] and
        arrays{"tableFields"} == settings["tableFields"] and
        arrays{"defaultTableFields"} == %(@DefaultTableFields),
        "saved and default arrays are missing or lose field boundaries")
      for (id, field) in [("columns", "columns"), ("table-fields", "tableFields"),
          ("table-fields.defaults", "defaultTableFields")]:
        expect("headersOptions." & field in saved.row(id){"change"}.getStr,
          "replacement array is not named for " & id)
      if arrays.hasKey("defaultTableFields"):
        command["headersOptions"]["tableFields"] = arrays["defaultTableFields"]
        expect(not st.runCommand(Frontend(), $command, applied).isError and
          st.settings.headers.tableFields == @DefaultTableFields, "Defaults array is not reusable")

      let session = st.sessions[st.shownFile(st.findPanel(MainPanel))]
      session.asGathered("Receiver gather", @[segy], newSeq[int32](session.len))
      let reopen = readPart().row("summary.reopen")
      let why = readPart()["headers"]["options"].elems.filterIt(it["id"] ==
          %"headers.summary.reopen")
      expect(not reopen["available"].getBool and reopen["whyNot"] == %GatherNoReopen and
        why == @[reopen], "Headers Reopen must give the receiver gather command's refusal")

      let empty = fx.dir / "headers only.sgy"
      writeFile(empty, readFile(segy)[0..<3600])
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: empty, listFolder: false)
      doAssert st.settle(st.shownFile(st.findPanel(MainPanel)) >= 0 and
        st.sessions[st.shownFile(st.findPanel(MainPanel))].path == empty)
      let noRecord = readPart()
      for id in ["sets.previous", "sets.next"]:
        let page = noRecord.row(id)
        doAssert not page["available"].getBool, "no record for channel-set paging: " & id
      let ordinary = noRecord.row("summary.pair")
      doAssert not ordinary["available"].getBool and ordinary["value"].getStr == "" and
        ordinary["label"] == %"Open the .vib / .dat of this sweep", $ordinary

      for count in [64, 65]:
        let sets = fx.manySetsSegd(count)
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: sets, listFolder: false)
        doAssert st.settle(st.shownFile(st.findPanel(MainPanel)) >= 0 and
          st.sessions[st.shownFile(st.findPanel(MainPanel))].path == sets)
        let pages = readPart()
        let previous = pages.row("sets.previous")
        let next = pages.row("sets.next")
        doAssert previous["available"] == %(count > 64) and next["available"] == %(count > 64),
          "page availability with " & $count & " channel sets"
        doAssert "first page" in previous["refused"].getStr and
          "last page" in next["refused"].getStr, "paging refusals name the page boundaries"
      doAssert failures.len == 0, failures.join("\n")

  block headersOptionsNamed:
    var st = initAppState()
    defer: st.shutdown()
    let fe = Frontend()
    const named = """{"parts":["headersOptions"]}"""
    const headers = """{"parts":["headers"]}"""
    let envelope = st.stateReport(fe, named)
    doAssert not envelope.isError, "the named Headers read was refused"
    let part = envelope.body["headersOptions"]
    let rows = part["options"]
    doAssert rows.len == 34, "the Headers read should cover all controls"
    var ids: seq[string]
    for row in rows:
      ids.add row["id"].getStr
      doAssert row["label"].getStr.len > 0 and row["explain"].getStr.len > 0, $row
      doAssert row.hasKey("change") != row.hasKey("refused"), $row
    let original = ["tab", "summary.reopen", "summary.pair", "find", "find.clear",
      "sets.previous", "sets.next", "follow-pointer", "trace-tab", "trace.edits", "as-displayed",
      "columns", "table-scope", "table-scope.record", "table-scope.file", "table-fields",
      "table-fields.filter", "table-fields.defaults", "table.graph", "table.find.field",
      "table.find.value", "table.find.clear"].mapIt("headers." & it)
    doAssert ids.filterIt(it in original) == original, "an existing Headers row moved or vanished"
    for id in ["find", "find.clear", "sets.previous", "sets.next", "table-fields.filter",
        "table.find.clear", "file.block", "file.stanzas", "file.user-data", "trace.vendor"]:
      let at = ids.find("headers." & id)
      doAssert at >= 0 and rows[at]["value"].getStr == "" and
        "user's choice" in rows[at]["refused"].getStr, "a window-only control is the user's: " & id
    for id in ["summary.reopen", "summary.pair", "table-scope.record", "sets.previous",
        "sets.next"]:
      doAssert rows[ids.find("headers." & id)]["whyNot"].getStr == "No file is shown."
    let follow = rows[ids.find("headers.follow-pointer")]
    doAssert follow["value"].getStr == "on" and follow["available"].getBool
    let overview = st.stateReport(fe, "{}").body
    doAssert not overview.hasKey("headersOptions"), "the named read appeared in the overview"
    doAssert overview["headers"]["options"].len == 7, "the overview lost the original rows"
    doAssert not overview["headers"]["trace"].hasKey("edits"), "the overview included edit rows"
    doAssert "headersOptions" in toolList(), "the Headers read is missing from the tool list"
    doAssert st.stateReport(fe, headers).body["headers"]["options"] == rows

  block outputOptionsNamed:
    var st = initAppState()
    defer: st.shutdown()
    const named = """{"parts":["outputOptions"]}"""
    let fe = Frontend()
    proc readOptions(): JsonNode =
      let answer = st.stateReport(fe, named)
      doAssert not answer.isError, "the named Output read was refused"
      result = answer.body["outputOptions"]["options"]

    proc row(rows: JsonNode; id: string): JsonNode =
      for item in rows:
        if item["id"].getStr == "output." & id: return item
      doAssert false, "missing Output row " & id

    let rows = readOptions()
    let order = rows.elems.mapIt(it["id"].getStr)
    let controls = @["source", "source.change", "selection.all", "selection.none",
      "selection.shown", "filter", "selection.folder", "selection.file", "destination",
      "destination.change", "names", "names.edit", "pattern.name", "pattern.separator",
      "pattern.separator.dot", "pattern.separator.underscore", "pattern.separator.hyphen",
      "pattern.part", "pattern.width", "pattern.text", "pattern.vendor", "pattern.up",
      "pattern.down", "pattern.remove", "pattern.add", "pattern.save", "pattern.delete",
      "format", "format.segy", "format.segd", "revision", "text", "text.edit", "binary",
      "binary.edit", "reversals", "drop-killed", "own-filters", "processing", "shifts",
      "sort", "keep-own", "correlated", "keep-folders", "run", "stop",
      "results.file", "results.outcome", "results.written", "results.dropped", "results.notes",
      "results.copy", "results.export", "results.open"]
    doAssert order == controls.mapIt("output." & it), "Output controls out of draw order"
    for item in rows:
      doAssert item["label"].getStr.len > 0 and item["explain"].getStr.len > 0, $item
      doAssert item.hasKey("change") != item.hasKey("refused"), $item
    for id in ["source", "destination", "selection.file", "selection.folder", "pattern.name",
        "pattern.save", "processing", "run", "stop", "results.copy", "results.export"]:
      let item = rows.row(id)
      doAssert item["value"].getStr == "" and "user's choice" in item["refused"].getStr, $item
    doAssert not st.stateReport(fe, "{}").body.hasKey("outputOptions"),
      "the named Output read appeared in the overview"
    doAssert not st.stateReport(fe, """{"parts":["program"]}""").body.hasKey("outputOptions"),
      "the Output read appeared in an unrelated named read"
    doAssert "outputOptions" in toolList(), "the Output read is missing from the tool list"
    doAssert rows.row("correlated")["whyNot"] ==
      %"Choose a reference sweep in the project to write correlated data."
    doAssert rows.row("text")["whyNot"] ==
      %"Open or make a writable project to keep text header templates."
    doAssert rows.row("binary")["whyNot"] ==
      %"Open or make a writable project to keep binary header sets."
    doAssert rows.row("names"){"whyNot"}.getStr == "Open or make a project to keep name patterns.",
      "the Output pattern choice lost its missing-project reason"

    st.agentLevel = alKeep
    let patch = %*{"format": "segd", "filter": "line", "reversals": false, "dropKilled": false,
      "ownFilters": false, "shifts": false, "sortOn": false, "keepOwn": true,
      "correlate": true, "mirror": false}
    let change = %*{"kind": "window settings", "window": "output", "windowPatch": {"output": patch}}
    proc send(c: JsonNode) =
      var applied = false
      let answer = st.runCommand(fe, $c, applied)
      doAssert applied and not answer.isError, answer
    send(change)
    let changed = readOptions()
    doAssert changed.row("format")["value"] == %"SEG-D" and
      changed.row("format.segd")["value"] == %"on" and changed.row("format.segy")["value"] == %"off"
    doAssert changed.row("filter")["value"] == %"line"
    for id in ["reversals", "drop-killed", "own-filters", "shifts", "sort", "keep-folders"]:
      doAssert changed.row(id)["value"] == %"off", id
    doAssert changed.row("keep-own")["value"] == %"on"
    doAssert changed.row("correlated")["value"] == %"on" and
      not changed.row("correlated")["available"].getBool, "the held Correlated tick was lost"
    for id in ["text", "text.edit", "binary", "binary.edit"]:
      doAssert changed.row(id){"whyNot"}.getStr == "This control is shown for SEG-Y output.",
        "a SEG-Y-only control was offered for SEG-D: " & id
    doAssert "Rev 3.0" in changed.row("revision")["explain"].getStr

    withFixtures fx:
      withFixtureProject(st, fx.dir / "output project"):
        send(%*{"kind": "window settings", "window": "output",
          "windowPatch": {"output": {"format": "segy"}}})
        send(%*{"kind": "name pattern", "patternAction": "save",
          "namePattern": toJson(OutputPattern(name: "Source stem", separator: nsDot,
            parts: @[NamePart(kind: npStem)]))})
        send(%*{"kind": "name pattern", "patternAction": "choose",
          "namePattern": {"name": "Source stem"}})
        send(%*{"kind": "output text", "textAction": "save",
          "textTemplate": toJson(OutputText(name: "Field", encoding: teAscii, lines: @[
              "C01 FIELD"]))})
        send(%*{"kind": "output text", "textAction": "choose", "textTemplate": {"name": "Field"}})
        send(%*{"kind": "output binary", "binaryAction": "save",
          "binarySet": toJson(OutputBinary(name: "Set",
            entries: @[BinaryEntry(field: "jobId", value: "3")]))})
        send(%*{"kind": "output binary", "binaryAction": "choose", "binarySet": {"name": "Set"}})
        let selected = readOptions()
        for (id, value) in [("names", "Source stem"), ("text", "Field"), ("binary", "Set")]:
          let item = selected.row(id)
          doAssert item["available"].getBool and item["value"] == %value, $item

  block outputTextOptionsNamed:
    ## Seen to fail: removing the `row.whyNot = st.textWhy` line of `textDocs`
    ## (core/outputtextdocs.nim) leaves Save available with no project and fails
    ## "Save was offered without a project".
    var st = initAppState()
    defer: st.shutdown()
    const named = """{"parts":["outputTextOptions"]}"""
    let fe = Frontend()
    proc readRows(): JsonNode =
      let answer = st.stateReport(fe, named)
      doAssert not answer.isError, "the named Text header read was refused"
      result = answer.body["outputTextOptions"]["options"]

    proc row(rows: JsonNode; id: string): JsonNode =
      for item in rows:
        if item["id"].getStr == "outputText." & id: return item
      doAssert false, "missing Text header row " & id

    let rows = readRows()
    let controls = @["name", "charset.ebcdic", "charset.ascii", "lines", "insert", "import",
      "import.undo", "save", "save.new", "delete", "cancel"]
    doAssert rows.elems.mapIt(it["id"].getStr) == controls.mapIt("outputText." & it),
      "Text header controls out of draw order"
    for item in rows:
      doAssert item["label"].getStr.len > 0 and item["explain"].getStr.len > 0, $item
      doAssert item.hasKey("change") != item.hasKey("refused"), $item
    for id in ["name", "charset.ebcdic", "charset.ascii", "lines", "insert", "import",
        "import.undo", "cancel"]:
      let item = rows.row(id)
      doAssert item["value"].getStr == "" and "user's draft" in item["refused"].getStr, $item
    for id in ["save", "save.new", "delete"]:
      let item = rows.row(id)
      doAssert not item["available"].getBool and item["whyNot"] ==
        %"Open or make a writable project to keep text header templates.",
        "Save was offered without a project: " & id
      doAssert item["value"] == %"none kept" and item["change"].getStr.startsWith("command"), $item
    doAssert "textAction \"delete\"" in rows.row("delete")["change"].getStr
    doAssert not st.stateReport(fe, "{}").body.hasKey("outputTextOptions"),
      "the named Text header read appeared in the overview"
    doAssert not st.stateReport(fe, """{"parts":["program"]}""").body.hasKey("outputTextOptions"),
      "the Text header read appeared in an unrelated named read"
    doAssert "outputTextOptions" in toolList(), "the Text header read is missing from the tool list"
    withFixtures fx:
      withFixtureProject(st, fx.dir / "text project"):
        let emptyDelete = readRows().row("delete")
        doAssert emptyDelete["value"] == %"0 kept" and not emptyDelete["available"].getBool and
          emptyDelete{"whyNot"}.getStr == NothingToDelete,
          "Delete was offered with an empty catalog"
        st.apply Command(kind: ckOutputText, textAction: otaSave,
          textTemplate: OutputText(name: "Field", encoding: teAscii, lines: @["C01 FIELD"]))
        doAssert st.settle(st.outputTextsInEffect.len == 1), "the template was not kept"
        for id in ["save", "save.new", "delete"]:
          let item = readRows().row(id)
          doAssert item["available"].getBool and not item.hasKey("whyNot") and
            item["value"] == %"1 kept", $item
        doAssert "adds the template" in readRows().row("save")["change"].getStr,
          "Save below the cap no longer offers a new name"
        for i in 1 ..< MaxOutputTexts:
          st.apply Command(kind: ckOutputText, textAction: otaSave,
            textTemplate: OutputText(name: "Field " & $i, encoding: teAscii, lines: @["C01 FIELD"]))
        doAssert st.settle(st.outputTextsInEffect.len == MaxOutputTexts), "the catalog is not full"
        let full = readRows()
        let saveNew = full.row("save.new")
        doAssert saveNew["value"] == %($MaxOutputTexts & " kept") and
          not saveNew["available"].getBool and saveNew{"whyNot"}.getStr == outputTextCap(),
          "Save as new was offered at the template limit"
        doAssert full.row("save")["available"].getBool, "Save cannot replace a kept template"
        doAssert "only replaces a kept name" in full.row("save")["change"].getStr and
          "adds the template" notin full.row("save")["change"].getStr,
          "Save at the cap still offers a new name: " & full.row("save")["change"].getStr

  block settingsOptionsNamed:
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      let fe = Frontend()
      proc readOptions(): JsonNode =
        let reply = st.stateReport(fe, """{"parts":["settingsOptions"]}""")
        doAssert not reply.isError and reply.body.hasKey("settingsOptions"),
          "the named Settings read was refused"
        result = reply.body["settingsOptions"]

      proc checkRows(project: string) =
        let part = readOptions()
        var ids = @["settings.units", "settings.unit.metric", "settings.unit.imperial",
          "settings.threads"]
        for n in 0..MaxItemThreads: ids.add "settings.threads." & $n
        ids.add ["noise.choice", "settings.noise.choice.time", "noise.edge-ms",
          "settings.noise.choice.radius", "noise.radius", "settings.noise.steps",
          "settings.noise.steps.count",
          "settings.noise.all-lines", "settings.noise.fallback", "settings.noise.template-only",
          "settings.agent.look", "settings.agent.change", "settings.agent.keep",
          "settings.agent.write"]
        doAssert part["options"].len == ids.len, "the Settings read dropped a row"
        for i, id in ids:
          let row = part["options"][i]
          doAssert row["id"].getStr == id, $row
          doAssert row["available"].getBool and not row.hasKey("whyNot"),
            "Settings " & id & " unavailable " & project
          doAssert row["label"].getStr.len > 0 and row["explain"].getStr.len > 0, $row
          if id.startsWith("noise.") or id in ["settings.noise.choice.time",
              "settings.noise.choice.radius", "settings.noise.steps"]:
            doAssert "settingsOptions.noiseOptions" in row["change"].getStr and
              not row.hasKey("refused"), $row
          else:
            doAssert row["refused"].getStr.len > 0 and not row.hasKey("change"), $row
        let map = st.stateReport(fe, """{"parts":["map"]}""").body["map"]
        doAssert part["noiseOptions"] == map["noiseOptions"]

      checkRows("without a project")
      doAssert not st.stateReport(fe, "{}").body.hasKey("settingsOptions"),
        "the overview includes Settings options"
      doAssert not st.stateReport(fe, """{"parts":["map"]}""").body.hasKey("settingsOptions"),
        "an unrelated read includes Settings options"
      doAssert "settingsOptions" in toolList(), "the Settings part is missing from the tool list"
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "settings-project")
      doAssert st.settle(st.inProject and st.jobs.active.len == 0), "the project was not made"
      checkRows("with a project")
      st.agentLevel = alKeep
      var args = readOptions()["noiseOptions"]
      args["choice"] = %"steps"
      args["edgeMs"] = %70.0
      args["radius"] = %120.0
      var applied = false
      let reply = st.runCommand(fe, $(%*{"kind": "noise options", "noiseOptions": args}), applied)
      doAssert applied and not reply.isError, reply
      doAssert readOptions()["noiseOptions"] == args
      checkRows("with changed noise options")

  block compareOptionsNamed:
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      let fe = Frontend()
      proc send(args: JsonNode) =
        var applied = false
        let reply = st.runCommand(fe, $args, applied)
        doAssert applied and not reply.isError, reply
      proc readOptions(): JsonNode =
        let reply = st.stateReport(fe, """{"parts":["compareOptions"]}""")
        doAssert not reply.isError, "the named Compare read was refused"
        result = reply.body["compareOptions"]
      proc checkRows(slots: string) =
        let part = readOptions()
        let ids = ["swap", "clear.a", "clear.b", "clear.both", "difference", "shift.peak",
          "shift.typed", "shift.ms", "match.rms", "flip", "from", "to", "whole", "phase",
          "phase.unwrapped", "phase.magnitude", "phase.signed", "phase.delay.removed"]
        doAssert part["options"].len == ids.len, "the Compare read dropped a row"
        for i, id in ids:
          let row = part["options"][i]
          doAssert row["id"].getStr == "compare." & id, $row
          doAssert row["available"].getBool and not row.hasKey("whyNot"),
            "Compare " & id & " unavailable with " & slots
          doAssert row["label"].getStr.len > 0 and row["explain"].getStr.len > 0, $row
          doAssert row.hasKey("change") and not row.hasKey("refused"), $row
        let compare = st.stateReport(fe, """{"parts":["compare"]}""").body["compare"]
        doAssert part["compareShow"] == compare["options"], "the display arguments differ"

      checkRows("no traces")
      doAssert not st.stateReport(fe, "{}").body.hasKey("compareOptions"),
        "the overview includes Compare options"
      doAssert not st.stateReport(fe, """{"parts":["compare"]}""").body.hasKey("compareOptions"),
        "an unrelated read includes Compare options"
      doAssert "compareOptions" in toolList(), "the Compare part is missing from the tool list"
      st.agentLevel = alChange
      let path = fx.spectrumSegy()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      let trace = st.sessions[0].base
      send(%*{"kind": "set compare", "compareSlot": "A", "compareTrace": trace})
      doAssert st.settle(st.compareA.filled)
      checkRows("A only")
      send(%*{"kind": "swap compare"})
      doAssert not st.compareA.filled and st.compareB.filled
      checkRows("B only")
      send(%*{"kind": "set compare", "compareSlot": "A", "compareTrace": trace + 1})
      doAssert st.settle(st.compareA.filled)
      checkRows("both traces")

      var options = readOptions()["compareShow"]
      options["difference"] = %true
      options["shiftPeak"] = %true
      options["shiftMs"] = %4.0
      options["matchRms"] = %true
      options["flip"] = %true
      options["fromMs"] = %10.0
      options["toMs"] = %100.0
      options["phasePicture"] = %"Signed +-180"
      send(%*{"kind": "compare display", "compareShow": options})
      doAssert st.settle(st.jobs.active.len == 0)
      let changed = readOptions()
      doAssert changed["compareShow"] == options
      let rows = changed["options"]
      let values = [("difference", "on"), ("shift.peak", "on"), ("shift.typed", "on"),
        ("shift.ms", "4.0"), ("match.rms", "on"), ("flip", "on"), ("from", "10.0"),
        ("to", "100.0"), ("whole", "off"), ("phase", "Signed +-180"), ("phase.signed", "on")]
      for (id, value) in values:
        var found = false
        for row in rows:
          if row["id"].getStr == "compare." & id:
            doAssert row["value"].getStr == value, $row
            found = true
        doAssert found, "missing Compare row " & id
      options["fromMs"] = newJNull()
      options["toMs"] = newJNull()
      options["shiftMs"] = newJNull()
      send(%*{"kind": "compare display", "compareShow": options})
      doAssert readOptions()["compareShow"] == options

      send(%*{"kind": "clear compare", "compareSlot": "A"})
      doAssert not st.compareA.filled and st.compareB.filled
      send(%*{"kind": "set compare", "compareSlot": "A", "compareTrace": trace})
      doAssert st.settle(st.compareA.filled)
      send(%*{"kind": "clear compare", "compareSlot": "B"})
      doAssert st.compareA.filled and not st.compareB.filled
      send(%*{"kind": "clear compare", "compareSlot": "both"})
      doAssert not (st.compareA.filled or st.compareB.filled)
      checkRows("cleared traces")

  block outputBinaryOptionsNamed:
    ## Seen to fail: removing the `row.whyNot = st.binaryWhy` line of `binaryDocs`
    ## (core/outputbinarydocs.nim) leaves Save available with no project and fails
    ## "Save was offered without a project". Seen to fail: with the cap test taken out of
    ## Save's change, "Save at the cap still offers a new name". Seen to fail: Delete
    ## without the empty-catalog reason fails "Delete was offered with an empty catalog".
    ## Using the stored count instead of the live count in binaryDocs fails
    ## "Save as new was offered at the set limit" with 31 held sets beside one stored set.
    var st = initAppState()
    defer: st.shutdown()
    const named = """{"parts":["outputBinaryOptions"]}"""
    let fe = Frontend()
    proc readRows(): JsonNode =
      let answer = st.stateReport(fe, named)
      doAssert not answer.isError, "the named Binary header read was refused"
      result = answer.body["outputBinaryOptions"]["options"]

    proc row(rows: JsonNode; id: string): JsonNode =
      for item in rows:
        if item["id"].getStr == "outputBinary." & id: return item
      doAssert false, "missing Binary header row " & id

    let rows = readRows()
    let controls = @["name", "filter", "onlyset", "value", "save", "save.new", "delete",
      "cancel"]
    doAssert rows.elems.mapIt(it["id"].getStr) == controls.mapIt("outputBinary." & it),
      "Binary header controls out of draw order"
    for item in rows:
      doAssert item["label"].getStr.len > 0 and item["explain"].getStr.len > 0, $item
      doAssert item.hasKey("change") != item.hasKey("refused"), $item
    for id in ["name", "filter", "onlyset", "value", "cancel"]:
      let item = rows.row(id)
      doAssert item["value"].getStr == "" and "user's draft" in item["refused"].getStr, $item
    for id in ["save", "save.new", "delete"]:
      let item = rows.row(id)
      doAssert not item["available"].getBool and item["whyNot"] ==
        %"Open or make a writable project to keep binary header sets.",
        "Save was offered without a project: " & id
      doAssert item["value"] == %"none kept" and item["change"].getStr.startsWith("command"), $item
    doAssert "binaryAction \"delete\"" in rows.row("delete")["change"].getStr
    doAssert not st.stateReport(fe, "{}").body.hasKey("outputBinaryOptions"),
      "the named Binary header read appeared in the overview"
    doAssert not st.stateReport(fe, """{"parts":["program"]}""").body.hasKey(
      "outputBinaryOptions"), "the Binary header read appeared in an unrelated named read"
    doAssert "outputBinaryOptions" in toolList(),
      "the Binary header read is missing from the tool list"
    withFixtures fx:
      withFixtureProject(st, fx.dir / "binary project"):
        let emptyDelete = readRows().row("delete")
        doAssert emptyDelete["value"] == %"0 kept" and not emptyDelete["available"].getBool and
          emptyDelete{"whyNot"}.getStr == BinNothingToDelete,
          "Delete was offered with an empty catalog"
        proc keep(name: string; origin = coWindow) =
          st.apply Command(kind: ckOutputBinary, origin: origin, binaryAction: obaSave,
            binarySet: OutputBinary(name: name,
              entries: @[BinaryEntry(field: "jobId", value: "3")]))
        keep("Field")
        doAssert st.settle(st.outputBinariesInEffect.len == 1), "the set was not kept"
        for level in [alKeep, alChange]:
          st.agentLevel = level
          for id in ["save", "save.new", "delete"]:
            let item = readRows().row(id)
            doAssert item["available"].getBool and not item.hasKey("whyNot") and
              item["value"] == %"1 kept", $level & ": " & $item
          doAssert "adds the set" in readRows().row("save")["change"].getStr,
            "Save below the cap no longer offers a new name"
        st.agentLevel = alChange
        for i in 1 ..< MaxOutputBinaries: keep("Field " & $i, coAgent)
        doAssert st.settle(st.outputBinariesInEffect.len == MaxOutputBinaries),
          "the catalog is not full"
        doAssert st.project.doc.outputBinaries.len == 1, "held sets were stored in the project"
        for level in [alKeep, alChange]:
          st.agentLevel = level
          let full = readRows()
          let saveNew = full.row("save.new")
          doAssert saveNew["value"] == %($MaxOutputBinaries & " kept") and
            not saveNew["available"].getBool and saveNew{"whyNot"}.getStr == outputBinaryCap(),
            "Save as new was offered at the set limit"
          doAssert full.row("save")["available"].getBool, "Save cannot replace a kept set"
          doAssert "only replaces a kept name" in full.row("save")["change"].getStr and
            "adds the set" notin full.row("save")["change"].getStr,
            "Save at the cap still offers a new name: " & full.row("save")["change"].getStr

  block seismicOptionsNamed:
    var st = initAppState()
    const part = """{"parts":["seismicOptions"]}"""
    let empty = st.stateReport(Frontend(), part)
    doAssert not empty.isError, "the named seismicOptions part was refused"
    doAssert empty.body["seismicOptions"]["options"].len == 0,
      "the start screen has no Seismic strip"
    withFixtures fx:
      defer: st.shutdown()
      let path = fx.surveySegy()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.shownFile(st.findPanel(MainPanel)) >= 0)
      let named = st.stateReport(Frontend(), part)
      let rows = named.body["seismicOptions"]["options"]
      let expected = st.seismicDocs
      doAssert rows.len > 50 and rows.len == expected.len, "the named read dropped options"
      var ids: seq[string]
      for i, row in rows.elems:
        let doc = expected[i]
        let id = row["id"].getStr
        doAssert id == doc.id and id notin ids, "a Seismic row is repeated or out of order"
        ids.add id
        doAssert row["label"].getStr == doc.label and row["value"].getStr == doc.value
        doAssert row{"explain"}.getStr == doc.explain
        doAssert row["available"].getBool == doc.available and row{"whyNot"}.getStr == doc.whyNot
        doAssert (row{"change"}.getStr.len > 0) xor (row{"refused"}.getStr.len > 0), $row
      for option in [soPlace, soFfid, soCursorLine, soAcross, soAutoFields, soHideKilled,
          soAuxFilter, soGain, soSort]:
        doAssert seismicWords(option).id in ids, seismicWords(option).id
      let raw = rows[ids.find(seismicWords(soRaw).id)]
      doAssert not raw["available"].getBool and raw["whyNot"].getStr == raw["explain"].getStr,
        "Raw is available without filters"
      let words = "a live input"
      let live = Frontend(seismicOptions: proc(): seq[OptionDoc] =
        st.seismicDocs(SeismicInputs(goToOpen: true, position: words,
          sortDraft: some(@[SortKey(field: hfVendor, name: "example", descending: true)]),
          ownFilter: some(OwnFilter(spec: Processing(dc: dcMean), place: fpInstead)),
          timeShift: some("invalid"))))
      let liveRows = st.stateReport(live, part).body["seismicOptions"]["options"]
      doAssert liveRows[ids.find(seismicWords(soPlace).id)]["value"].getStr == words,
        "the named read did not take the live input"
      proc readLive(id: string): JsonNode =
        for row in liveRows:
          if row["id"].getStr == id: return row
        doAssert false, "option missing from the live read: " & id
      doAssert readLive("seismic.sort.direction.0")["value"].getStr == "Descending"
      let own = readLive(seismicWords(soOwnInstead).id)
      doAssert own["value"].getStr == "on" and "own filter" in own["change"].getStr
      let timeShift = readLive(seismicWords(soShiftApply).id)
      doAssert not timeShift["available"].getBool and timeShift["whyNot"].getStr.len > 0,
        "invalid time shift can be applied"
      doAssert not st.stateReport(Frontend(), """{"parts":["program"]}""").body.hasKey(
        "seismicOptions"), "a different named part includes Seismic options"
      doAssert not st.stateReport(Frontend(), "{}").body.hasKey("seismicOptions"),
        "the overview includes Seismic options"
  block mapTolerance:
    var st = initAppState()
    defer: st.shutdown()
    var settings = st.settings
    settings.map.positionTolerance = 1.234
    settings.map.filters.incl mfPositionOff
    st.apply Command(kind: ckSettings, settings: settings)
    let named = st.stateReport(Frontend(), """{"parts":["mapOptions"]}""")
    let rows = named.body["mapOptions"]["options"]
    let tolerance = rows.elems.filterIt(it["id"].getStr == "map.filter.tolerance")
    doAssert tolerance.len == 1 and tolerance[0]["value"].getStr == "1.234",
      "the named read rounded the tolerance box value: " & $tolerance

  block mapOptionsNamed:
    var st = initAppState()
    defer: st.shutdown()
    const part = """{"parts":["mapOptions"]}"""
    let named = st.stateReport(Frontend(), part)
    doAssert not named.isError, "the named mapOptions part was refused"
    let rows = named.body["mapOptions"]["options"]
    let expected = st.mapDocs(MapInputs())
    doAssert rows.len > 60 and rows.len == expected.len, "the named read dropped a Map row"
    for i, row in rows.elems:
      let doc = expected[i]
      doAssert row["id"].getStr == doc.id and row["label"].getStr == doc.label, doc.id
      doAssert row["value"].getStr == doc.value and row{"explain"}.getStr == doc.explain
      doAssert row["available"].getBool == doc.available and row{"whyNot"}.getStr == doc.whyNot
      doAssert (row{"change"}.getStr.len > 0) xor (row{"refused"}.getStr.len > 0), $row
    var live = MapInputs()
    live.foldWhy[fkActual] = "a live reason"
    let seen = Frontend(mapOptions: proc(): seq[OptionDoc] = st.mapDocs(live))
    var found = false
    for row in st.stateReport(seen, part).body["mapOptions"]["options"]:
      if row["id"].getStr == "map.fold.actual":
        found = true
        doAssert row["whyNot"].getStr == "a live reason", "the named read took no live word"
    doAssert found
    doAssert not st.stateReport(Frontend(), """{"parts":["program"]}""").body.hasKey(
      "mapOptions"), "a different named part includes Map options"
    doAssert not st.stateReport(Frontend(), "{}").body.hasKey("mapOptions"),
      "the overview includes Map options"
    let map = st.stateReport(Frontend(), """{"parts":["map"]}""").body["map"]["options"]
    for row in map:
      doAssert not row["id"].getStr.startsWith("map.zoom"), "the map part grew Map rows"

  block spectrogramOptionsNamed:
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      const part = """{"parts":["spectrogramOptions"]}"""
      let fe = Frontend()
      let empty = st.stateReport(fe, part)
      doAssert not empty.isError, "the named spectrogramOptions part was refused"
      doAssert empty.body["spectrogramOptions"]["options"].len == 0
      let path = fx.surveySegy()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.panel(MainPanel).laidOut), "the record was not shown"

      st.useLiveAgentLevel(alChange)
      var applied = false
      for view in ["spectrogram", "envelope", "spectrogram"]:
        let opened = st.runCommand(fe, $(%*{"kind": "open plot", "plotView": view,
          "plotOf": int(MainPanel), "plotTraces": [0]}), applied)
        doAssert applied and not opened.isError, opened
      doAssert st.plots.len == 3, "the three analysis windows did not open"
      let first = st.plots[0].id
      let second = st.plots[2].id

      proc check(rows: JsonNode; plot: int; start: int; values: array[6, string]) =
        const ids = ["frame", "overlap", "floor", "map", "reset", "freeze"]
        const labels = ["Frame", "overlap", "floor", "Colour map", "Reset options",
          "Freeze"]
        const units = ["ms", "%", "dB", "", "", ""]
        const fields = ["windowMs", "overlap", "floorDb", "colourMap", "", "plotFrozen"]
        for i, id in ids:
          let row = rows[start + i]
          let key = "spectrogram." & $plot & "." & id
          doAssert row["id"].getStr == key, "the named read dropped or reordered " & key
          doAssert row["label"].getStr == labels[i] and row["value"].getStr == values[i], $row
          doAssert row["available"].getBool and row["explain"].getStr.len > 0, $row
          doAssert row{"unit"}.getStr == units[i], $row
          let change = row{"change"}.getStr
          if id == "reset":
            let refused = row{"refused"}.getStr
            doAssert change.len == 0 and refused.len > 0, "the Reset row must give a refusal only"
            doAssert "windowMs 128" in refused and "overlap 75" in refused and
              "floorDb -60" in refused and "colourMap \"viridis\"" in refused,
              "Reset's refusal must name the built-in values: " & refused
          else:
            doAssert change.startsWith("command \"plot display\": plot (the window's id: " &
              $plot & ")") and fields[i] in change and row{"refused"}.getStr.len == 0, $row

      let initial = st.stateReport(fe, part).body["spectrogramOptions"]["options"]
      doAssert initial.len == 12, "the named read must include only the two Spectrogram windows"
      check(initial, first, 0, ["128", "75", "-60", "viridis", "", "off"])
      check(initial, second, 6, ["128", "75", "-60", "viridis", "", "off"])
      let edited = st.runCommand(fe, $(%*{"kind": "plot display", "plot": first,
        "plotParams": {"windowMs": 40.125, "overlap": 50.25, "floorDb": -80.5,
          "colourMap": "red-black"}, "plotFrozen": true}), applied)
      doAssert applied and not edited.isError, edited
      let changed = st.stateReport(fe, part).body["spectrogramOptions"]["options"]
      check(changed, first, 0, ["40.125", "50.25", "-80.5", "red-black", "", "on"])
      check(changed, second, 6, ["128", "75", "-60", "viridis", "", "off"])
      doAssert not st.stateReport(fe, """{"parts":["plots"]}""").body.hasKey("spectrogramOptions"),
        "a different named part includes Spectrogram options"
      doAssert not st.stateReport(fe, "{}").body.hasKey("spectrogramOptions"),
        "the overview includes Spectrogram options"

  block envelopeOptionsNamed:
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      const part = """{"parts":["envelopeOptions"]}"""
      let fe = Frontend()
      let empty = st.stateReport(fe, part)
      doAssert not empty.isError, "the named envelopeOptions part was refused"
      doAssert empty.body["envelopeOptions"]["options"].len == 0
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: fx.surveySegy())
      doAssert st.settle(st.panel(MainPanel).laidOut), "the record was not shown"
      st.useLiveAgentLevel(alChange)
      var applied = false
      for view in ["envelope", "spectrogram", "envelope"]:
        let opened = st.runCommand(fe, $(%*{"kind": "open plot", "plotView": view,
          "plotOf": int(MainPanel), "plotTraces": [0]}), applied)
        doAssert applied and not opened.isError, opened
      doAssert st.settle(st.plots.allIt(it.result.gen > 0 and not it.waiting)),
        "the analysis windows did not answer"
      let first = st.plots[0].id
      let second = st.plots[2].id
      proc check(rows: JsonNode; plot: int; start: int; values: array[5, string]) =
        const ids = ["show", "reference", "filereference", "reset", "freeze"]
        for i, id in ids:
          let row = rows[start + i]
          doAssert row["id"].getStr == "envelope." & $plot & "." & id, "the named read " &
            "dropped or reordered " & id & ": " & $row
          doAssert row["value"].getStr == values[i] and row["explain"].getStr.len > 0, $row
          let change = row{"change"}.getStr
          if id in ["reference", "reset"]:
            doAssert change.len == 0 and row{"refused"}.getStr.len > 0, $row
          else:
            doAssert change.startsWith("command \"plot display\": plot (the window's id: " &
              $plot & ")") and row{"refused"}.getStr.len == 0, $row
      let initial = st.stateReport(fe, part).body["envelopeOptions"]["options"]
      doAssert initial.len == 10, "the named read must include only the two Envelope windows"
      check(initial, first, 0, ["Followed", "", "off", "", "off"])
      doAssert initial[0]["available"].getBool and not initial[2]["available"].getBool,
        "the record has no reference trace"
      let edited = st.runCommand(fe, $(%*{"kind": "plot display", "plot": first,
        "plotParams": {"phaseShow": "Signed"},
        "plotFrozen": true}), applied)
      doAssert applied and not edited.isError, edited
      let changed = st.stateReport(fe, part).body["envelopeOptions"]["options"]
      check(changed, first, 0, ["Signed", "", "off", "", "on"])
      check(changed, second, 5, ["Followed", "", "off", "", "off"])
      doAssert not changed[1]["available"].getBool and changed[1]["whyNot"].getStr.len > 0
      doAssert PhaseShowChange in changed[0]["change"].getStr
      doAssert changed[0]["explain"].getStr == PhaseShowTip and
        changed[0]["label"].getStr == PhaseLabel and
        changed[3]["explain"].getStr == ResetTip and changed[4]["explain"].getStr == FreezeTip,
        "the rows must carry the shared words"
      doAssert not st.stateReport(fe, """{"parts":["plots"]}""").body.hasKey("envelopeOptions")
      doAssert not st.stateReport(fe, "{}").body.hasKey("envelopeOptions"),
        "the overview includes Envelope options"

  block referenceWhyNotIsTheHeldReason:
    ## The reference row's `whyNot` equals the reason the window's answer holds, through the
    ## real flow: a 0.5 ms and a 0.25 ms record against a 2 ms reference (an Envelope with
    ## an unusable reference and a refused Correlation), and a
    ## reference whose file is gone, which only the reader finds.
    proc answered(st: AppState; w: int): bool =
      st.plots.len > w and not st.plots[w].waiting and st.plots[w].result.gen > 0
    proc referenceRow(st: AppState; kind: string; w: int): JsonNode =
      ## The reference row of window `plots[w]`, read as an agent reads it.
      result = nil
      let rows = st.stateReport(Frontend(), $(%*{"parts": [kind & "Options"]})).body[
        kind & "Options"]["options"]
      for row in rows:
        if row["id"].getStr == kind & "." & $st.plots[w].id & ".reference": result = row
      doAssert result != nil, "no reference row of the " & kind & " window: " & $rows
    proc chooseGenerated(st: var AppState; name: string; dtMs: float64): string =
      ## Generates reference `name` at `dtMs`, selects it and returns its file's name.
      st.apply Command(kind: ckGenerateReference, refGenerate: GeneratedReference(name: name,
        law: rlLinear, f1Hz: 8, f2Hz: 40, durationMs: 200, dtMs: dtMs, amplitude: 1))
      doAssert st.settle(st.references.entries.anyIt(it.name == name)),
        "the reference was not generated"
      let e = st.references.entries.filterIt(it.name == name)[0]
      st.apply Command(kind: ckSelectReference, refId: e.id)
      e.file
    proc noBreak(i: int; k: var TraceKeys): float64 = NaN

    for (dtMs, said) in [(0.5, "0.5 ms"), (0.25, "0.25 ms")]:
      withFixtures fx:
        var st = initAppState()
        defer: st.shutdown()
        st.readyArchive(fx.dir / "refs")
        st.apply Command(kind: ckShowFile, panel: MainPanel,
          path: fx.customShot("fine.sgy", 4, noBreak, dtMs))
        doAssert st.settle(st.panel(MainPanel).laidOut), "the record was not shown"
        let base = st.sessions[0].base
        st.apply Command(kind: ckOpenPlot, plotView: avEnvelope, plotTraces: @[base])
        doAssert st.settle(st.answered(0)), "the envelope did not answer"
        var row = st.referenceRow("envelope", 0)
        doAssert not row["available"].getBool and row["whyNot"].getStr == ChooseReference, $row
        doAssert st.plots[0].result.plots.len == 2
        doAssert st.plots[0].result.phaseMethod == row["whyNot"].getStr
        discard st.chooseGenerated("two ms", 2.0)
        let reason = "the project's reference is 2 ms, this file is " & said
        doAssert st.settle(st.answered(0) and st.plots[0].result.notUsed.len > 0),
          "the envelope did not say why: " & st.plots[0].result.note
        doAssert st.plots[0].result.notUsed == reason, st.plots[0].result.notUsed
        doAssert st.plots[0].result.note.startsWith("The reference was not used: " & reason &
          "."), st.plots[0].result.note
        row = st.referenceRow("envelope", 0)
        doAssert not row["available"].getBool and row["whyNot"].getStr == reason, $row
        doAssert st.plots[0].result.plots.len == 2
        doAssert st.plots[0].result.phaseMethod == ChooseReference
        # a Correlation is refused for the same reason: its problem, whole
        st.apply Command(kind: ckOpenPlot, plotView: avCorrelation, plotTraces: @[base + 1])
        doAssert st.settle(st.answered(1)), "the correlation did not answer"
        doAssert st.plots[1].result.problem == reason, st.plots[1].result.problem
        row = st.referenceRow("correlation", 1)
        doAssert not row["available"].getBool and row["whyNot"].getStr == reason, $row
        doAssert row["value"].getStr.startsWith("Project's reference: "), $row

    withFixtures fx:
      # the reader's own reason: the chosen reference is listed and at the record's interval,
      # so the window names it, and its file is gone when the plot is worked out
      var st = initAppState()
      defer: st.shutdown()
      st.readyArchive(fx.dir / "refs")
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: fx.surveySegy())
      doAssert st.settle(st.panel(MainPanel).laidOut), "the record was not shown"
      let file = st.chooseGenerated("same.interval v1.2", DtMs)
      removeFile(st.referencesHome / file)
      st.apply Command(kind: ckOpenPlot, plotView: avEnvelope, plotTraces: @[st.sessions[0].base])
      doAssert st.settle(st.answered(0)), "the envelope did not answer"
      let held = st.plots[0].result.notUsed
      doAssert held.startsWith("the reference \"same.interval v1.2\" is no longer in the " &
        "archive ("), "the reader did not say the file is gone: " & st.plots[0].result.note
      doAssert st.plots[0].reference.len > 0, "the window was refused before the reader read"
      doAssert st.plots[0].result.note.startsWith("The reference was not used: " & held & "."),
        st.plots[0].result.note
      let row = st.referenceRow("envelope", 0)
      doAssert not row["available"].getBool and row["whyNot"].getStr == held, $row
      doAssert row["value"].getStr == "Project's reference: " & st.plots[0].reference,
        "the bar still names the reference: " & $row

  block correlationOptionsNamed:
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      const part = """{"parts":["correlationOptions"]}"""
      let fe = Frontend()
      let empty = st.stateReport(fe, part)
      doAssert not empty.isError, "the named correlationOptions part was refused"
      doAssert empty.body["correlationOptions"]["options"].len == 0
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: fx.surveySegy())
      doAssert st.settle(st.panel(MainPanel).laidOut), "the record was not shown"
      st.useLiveAgentLevel(alChange)
      var applied = false
      for view in ["cross-correlation", "envelope", "cross-correlation"]:
        let opened = st.runCommand(fe, $(%*{"kind": "open plot", "plotView": view,
          "plotOf": int(MainPanel), "plotTraces": [0]}), applied)
        doAssert applied and not opened.isError, opened
      let first = st.plots[0].id
      let second = st.plots[2].id
      proc check(rows: JsonNode; plot: int; start: int; values: array[7, string]) =
        const ids = ["reference", "references", "filereference", "lags", "show", "reset",
          "freeze"]
        for i, id in ids:
          let row = rows[start + i]
          doAssert row["id"].getStr == "correlation." & $plot & "." & id, "the named read " &
            "dropped or reordered " & id & ": " & $row
          doAssert row["value"].getStr == values[i] and row["explain"].getStr.len > 0, $row
          let change = row{"change"}.getStr
          if id in ["reference", "references", "reset"]:
            doAssert change.len == 0 and row{"refused"}.getStr.len > 0, $row
          else:
            doAssert change.startsWith("command \"plot display\": plot (the window's id: " &
              $plot & ")") and row{"refused"}.getStr.len == 0, $row
      let initial = st.stateReport(fe, part).body["correlationOptions"]["options"]
      doAssert initial.len == 16, "the named read must include only the two Correlation windows"
      check(initial, first, 0, ["Project's reference: none", "", "off", "250", "Followed", "",
        "off"])
      doAssert initial[7]["id"].getStr.endsWith(".references.area") and
        initial[15]["id"].getStr.endsWith(".references.area"),
        "a reference problem adds the error area's References row after Freeze"
      doAssert initial[3]["label"].getStr == "lags ±" and initial[3]{"unit"}.getStr == "ms"
      doAssert not initial[2]["available"].getBool and initial[2]["whyNot"].getStr.len > 0,
        "the record has no reference trace"
      doAssert not initial[0]["available"].getBool and
        initial[0]["whyNot"].getStr == NoReferenceChosen, "the reference row must say the " &
        "window's problem: " & $initial[0]
      let edited = st.runCommand(fe, $(%*{"kind": "plot display", "plot": first,
        "plotParams": {"maxLagMs": 40.5, "phaseShow": "Signed"}, "plotFrozen": true}), applied)
      doAssert applied and not edited.isError, edited
      let changed = st.stateReport(fe, part).body["correlationOptions"]["options"]
      check(changed, first, 0, ["Project's reference: none", "", "off", "40.5", "Signed", "",
        "on"])
      check(changed, second, 8, ["Project's reference: none", "", "off", "250", "Followed", "",
        "off"])
      doAssert changed[4]["explain"].getStr == PhaseShowTip and
        changed[5]["explain"].getStr == ResetTip and changed[6]["explain"].getStr == FreezeTip
      doAssert not st.stateReport(fe, """{"parts":["plots"]}""").body.hasKey("correlationOptions")
      doAssert not st.stateReport(fe, "{}").body.hasKey("correlationOptions"),
        "the overview includes Correlation options"

  block fileReferenceRows:
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: fx.vibFourSegy())
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      const part = """{"parts":["correlationOptions","envelopeOptions"]}"""
      for view in [avCorrelation, avEnvelope]:
        st.apply Command(kind: ckOpenPlot, plotView: view, plotOf: MainPanel)
        doAssert st.plots[^1].traces.len == 0, "the window already has a trace"
      let report = st.stateReport(Frontend(), part)
      doAssert not report.isError, $report.body
      let correlation = report.body["correlationOptions"]["options"][2]
      let envelope = report.body["envelopeOptions"]["options"][2]
      let correlationPrompt = "Click a trace in the Seismic window to correlate it with " &
        "the chosen reference."
      let envelopePrompt = "Click a trace in the Seismic window to show its envelope and " &
        "instantaneous frequency."
      let correlationWhy = correlation{"whyNot"}.getStr
      let envelopeWhy = envelope{"whyNot"}.getStr
      doAssert not correlation["available"].getBool and
        not envelope["available"].getBool and correlationWhy == correlationPrompt and
        envelopeWhy == envelopePrompt,
        "empty windows must give their selection prompts: " & correlationWhy & " / " & envelopeWhy
      let correlationLabel = correlation["label"].getStr
      let envelopeLabel = envelope["label"].getStr
      doAssert correlationLabel == "Use this record's reference" and
        envelopeLabel == "Use this record's reference",
        "empty windows must use a neutral reference label: " & correlationLabel & " / " &
          envelopeLabel

      st.apply Command(kind: ckSelect, traces: @[st.sessions[0].base], mode: smReplace)
      let selected = st.stateReport(Frontend(), part)
      doAssert not selected.isError, $selected.body
      for row in [selected.body["correlationOptions"]["options"][2],
          selected.body["envelopeOptions"]["options"][2]]:
        doAssert row["available"].getBool and not row.hasKey("whyNot"), $row
        doAssert row["label"].getStr == "Use this record's recorded reference", $row

      doAssert st.settle(st.plots[0].result.problem == NoReferenceChosen and
        not st.plots[1].waiting)
      st.apply Command(kind: ckClose, file: st.sessions[0].id)
      doAssert st.sessions.len == 0 and st.plots.len == 2
      for w in st.plots:
        doAssert w.traces.len > 0 and not w.frozen
      let closed = st.stateReport(Frontend(), part)
      doAssert not closed.isError, $closed.body
      let correlationRows = closed.body["correlationOptions"]["options"]
      let areaRows = correlationRows.elems.filterIt(it["id"].getStr.endsWith(".filereference.area"))
      doAssert areaRows.len == 1, $correlationRows
      for row in [correlationRows[2], areaRows[0],
          closed.body["envelopeOptions"]["options"][2]]:
        let label = row["label"].getStr
        doAssert row["available"].getBool, $row
        doAssert label == "Use this record's reference",
          "closed record must use a neutral reference label: " & label

  block correlationErrorAreaRows:
    ## No project reference, and the record has a code-21 trace: the error area's References
    ## button and record button are rows after Freeze. Seen to fail with only the seven
    ## toolbar rows.
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: fx.vibFourSegy())
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      let base = st.sessions[0].base
      st.apply Command(kind: ckOpenPlot, plotView: avCorrelation, plotTraces: @[base + 1])
      doAssert st.settle(st.plots.len > 0 and not st.plots[0].waiting and
        st.plots[0].result.gen > 0), "the correlation did not answer"
      doAssert st.plots[0].result.problem == NoReferenceChosen, st.plots[0].result.problem
      doAssert st.hasFileReference(0), "the record has no code-21 trace"
      let rows = st.stateReport(Frontend(), """{"parts":["correlationOptions"]}""").body[
        "correlationOptions"]["options"]
      var freezeAt, refsAt, recordAt = -1
      for i in 0 ..< rows.len:
        let row = rows[i]
        let id = row["id"].getStr
        if id.endsWith(".freeze"): freezeAt = i
        elif id.endsWith(".references.area"):
          refsAt = i
          let bar = correlationWords(cwReferences)
          doAssert row["label"].getStr == bar.label and row["explain"].getStr == bar.explain and
            row["refused"].getStr == bar.refused, "the area's References button is the " &
            "bar's row again: " & $row
          doAssert row{"change"}.getStr.len == 0 and row["available"].getBool, $row
        elif id.endsWith(".filereference.area"):
          recordAt = i
          let bar = st.correlationRow(st.plots[0], cwFileReference)
          doAssert row["label"].getStr == "Use this record's recorded reference" and
            row["label"].getStr == bar.label, $row
          doAssert row["explain"].getStr == "The record's trace with the vibrator " &
            "reference code (21), whole, as the reference" and
            bar.explain.startsWith(row["explain"].getStr & ", "), $row
          doAssert row["change"].getStr == bar.change and "fileReference" in bar.change, $row
      doAssert freezeAt >= 0 and refsAt > freezeAt and recordAt > refsAt,
        "the error area's second pair must follow Freeze"
      var p = st.plots[0].params
      p.fileReference = true
      st.apply Command(kind: ckPlotDisplay, plot: st.plots[0].id, plotParams: p)
      doAssert st.settle(not st.plots[0].waiting and st.plots[0].result.problem.len == 0)
      let drawn = st.stateReport(Frontend(), """{"parts":["correlationOptions"]}""").body[
        "correlationOptions"]["options"]
      for row in drawn:
        doAssert not row["id"].getStr.endsWith(".area"),
          "the error area is not drawn, so its rows must be absent: " & $row

  block fkOptionsNamed:
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      const part = """{"parts":["fkOptions"]}"""
      let fe = Frontend()
      let empty = st.stateReport(fe, part)
      doAssert not empty.isError, "the named fkOptions part was refused"
      doAssert empty.body["fkOptions"]["options"].len == 0
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: fx.surveySegy())
      doAssert st.settle(st.panel(MainPanel).laidOut), "the record was not shown"
      st.useLiveAgentLevel(alChange)
      var applied = false
      for view in ["f-k", "spectrogram", "f-k"]:
        let opened = st.runCommand(fe, $(%*{"kind": "open plot", "plotView": view,
          "plotOf": int(MainPanel), "plotTraces": [0, 1, 2, 3]}), applied)
        doAssert applied and not opened.isError, opened
      let first = st.plots[0].id
      let second = st.plots[2].id
      proc check(rows: JsonNode; plot: int; start: int; values: array[7, string]) =
        const ids = ["from", "to", "floor", "map", "raw", "reset", "freeze"]
        const fields = ["fkFromMs", "fkToMs", "floorDb", "colourMap", "fkRaw", "", "plotFrozen"]
        for i, id in ids:
          let row = rows[start + i]
          doAssert row["id"].getStr == "fk." & $plot & "." & id, $row
          doAssert row["value"].getStr == values[i] and row["explain"].getStr.len > 0, $row
          doAssert row["available"].getBool and not row.hasKey("whyNot"), $row
          if id == "reset":
            doAssert not row.hasKey("change") and "floorDb -60" in row["refused"].getStr and
              "colourMap \"viridis\"" in row["refused"].getStr and
              "fkRaw false" in row["refused"].getStr, $row
          else:
            doAssert row["change"].getStr.startsWith("command \"plot display\": plot (" &
              "the window's id: " & $plot & ")") and fields[i] in row["change"].getStr and
              not row.hasKey("refused"), $row
      let initial = st.stateReport(fe, part).body["fkOptions"]["options"]
      doAssert initial.len == 14, "the named read must include only F-K windows"
      check(initial, first, 0, ["", "", "-60", "viridis", "off", "", "off"])
      let edited = st.runCommand(fe, $(%*{"kind": "plot display", "plot": first,
        "plotParams": {"fkFromMs": -8.5, "fkToMs": 32.25, "floorDb": -80,
        "colourMap": "grey", "fkRaw": true}, "plotFrozen": true}), applied)
      doAssert applied and not edited.isError, edited
      let changed = st.stateReport(fe, part).body["fkOptions"]["options"]
      check(changed, first, 0, ["-8.5", "32.25", "-80", "grey", "on", "", "on"])
      check(changed, second, 7, ["", "", "-60", "viridis", "off", "", "off"])
      let reset = st.runCommand(fe, $(%*{"kind": "plot display", "plot": first,
        "plotParams": {"floorDb": -60, "colourMap": "viridis", "fkRaw": false}}), applied)
      doAssert applied and not reset.isError, reset
      check(st.stateReport(fe, part).body["fkOptions"]["options"], first, 0,
        ["-8.5", "32.25", "-60", "viridis", "off", "", "on"])
      let cleared = st.runCommand(fe, $(%*{"kind": "plot display", "plot": first,
        "plotParams": {"fkFromMs": nil, "fkToMs": nil}, "plotFrozen": false}), applied)
      doAssert applied and not cleared.isError, cleared
      check(st.stateReport(fe, part).body["fkOptions"]["options"], first, 0,
        ["", "", "-60", "viridis", "off", "", "off"])
      doAssert not st.stateReport(fe, """{"parts":["plots"]}""").body.hasKey("fkOptions"),
        "a different named part includes F-K options"
      doAssert not st.stateReport(fe, "{}").body.hasKey("fkOptions"),
        "the overview includes F-K options"

  proc checkVibratorUnits(st: AppState; after, kind: string) =
    let rows = st.stateReport(Frontend(), """{"parts":["vibratorOptions"]}""").body[
      "vibratorOptions"]["options"]
    let ids = rows.elems.mapIt(it["id"].getStr)
    let prefix = "vibrator." & $st.plots[0].id & "."
    let at = ids.find(prefix & after)
    doAssert at >= 0 and ids.find(prefix & "units") == at + 1 and
      ids.count(prefix & "units") == 1, kind & " kg | lb row should follow " & after

  block vibratorQcOptionsNamed:
    # The rows describe what AppState holds: the going or last run's folder and subfolders,
    # the command's refusal for Run, Folder and Subfolders, Cancel, Copy and Export by the
    # run's stage; the user's unrun choices give no value. The read takes nothing from a
    # window, so it is the same with the window open, closed, never opened or the app
    # minimized: a bare Frontend (no window) and a minimized one read alike at every stage.
    # Seen to fail: with the window's own Run reason, "Run is refused though the command
    # brings its folder"; with the folder from the window's choice, "the folder is not the
    # run's"; with Cancel available while listing, "Cancel while listing"; with the callback
    # field put back on Frontend, "the window supplies the rows".
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      const part = """{"parts":["vibratorQcOptions"]}"""
      let bare = Frontend()
      let asleep = Frontend(shoot: proc (target: string): Shot =
        Shot(error: "the window is minimized"))
      doAssert not compiles(bare.vibratorQcOptions), "the window supplies the rows"
      const ids = ["run", "cancel", "copy", "export", "tab.files", "folder", "files",
        "subfolders", "all", "none", "selection", "tab.results", "filter", "sort"]
      const users = ["files", "all", "none", "selection", "filter", "sort"]
      proc rowsOf(fe: Frontend): JsonNode =
        st.stateReport(fe, part).body["vibratorQcOptions"]["options"]
      proc row(id: string): JsonNode =
        let rows = rowsOf(bare)
        doAssert rows == rowsOf(asleep), "a minimized app reads other rows"
        for r in rows:
          if r["id"].getStr == "vibratorQc." & id: return r
        doAssert false, "no row " & id
      proc why(id: string): string = row(id){"whyNot"}.getStr
      let rows = rowsOf(bare)
      doAssert rows.len == ids.len
      for i in 0 ..< rows.len:
        let r = rows[i]
        doAssert r["id"].getStr == "vibratorQc." & ids[i], $r
        doAssert r["explain"].getStr.len > 0 and r["label"].getStr.len > 0, $r
        doAssert r["available"].getBool == not r.hasKey("whyNot"), $r
        doAssert r.hasKey("change") != r.hasKey("refused"), "change or refused: " & $r
      doAssert "New project..." in why("run") and
        "Set a QC limit" in why("run") and why("folder") == why("run"), $row("run")
      doAssert why("copy") == NoRows and why("export") == NoRows and
        why("cancel") == NoRunGoing, $rows
      doAssert row("folder")["value"].getStr == "" and row("subfolders")["value"].getStr == "off"
      for id in users:
        doAssert why(id) == UserChoiceWhy and row(id)["value"].getStr == "", $row(id)
        doAssert row(id)["refused"].getStr.len > 0, id
      for id in ["run", "folder", "subfolders"]:
        doAssert "run vibrator qc" in row(id)["change"].getStr, id
        # Seen to fail with the change that said every file of the folder is judged.
        doAssert insertSep($MaxTreeFiles, ',') & " files" in row(id)["change"].getStr,
          "the change does not name the listing's limit: " & $row(id)
      doAssert "cancel job" in row("cancel")["change"].getStr
      for id in ["copy", "export"]:
        doAssert row(id)["refused"].getStr.len > 0, id
      # Seen to fail with the two sentences left out of the folder reports' section.
      let doc = AgentControlDoc.splitWhitespace.join(" ")
      for words in ["The Vibrator QC window follows its run until the user picks a folder or" &
          " files there: the pick is kept.", "Running writes no file"]:
        doAssert words in doc, "agent-control.md does not say: " & words
      doAssert not st.stateReport(bare, """{"parts":["plots"]}""").body.hasKey(
        "vibratorQcOptions"), "a different named part includes Vibrator QC options"
      doAssert not st.stateReport(bare, "{}").body.hasKey("vibratorQcOptions"),
        "the overview includes Vibrator QC options"

      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "qcproject")
      doAssert st.settle(st.inProject), "the project was not opened"
      st.apply Command(kind: ckVibProfile, vibProfile: VibQcProfile(harmonics: 7))
      doAssert st.hasVibProfileInEffect
      for id in ["run", "folder", "subfolders"]:
        doAssert row(id)["available"].getBool,
          "Run is refused though the command brings its folder: " & $row(id)
      st.useLiveAgentLevel(alChange)
      var applied = false
      let sigs = fx.dir / "sigs"
      createDir(sigs)
      discard datFile(sigs, "one.dat")
      let judged = st.runCommand(bare, $(%*{"kind": "run vibrator qc", "vibFolder": sigs,
        "vibSubfolders": true}), applied)
      doAssert applied and not judged.isError, judged
      doAssert st.folderRun(frVibrator).stage == rsListing
      doAssert row("folder")["value"].getStr == sigs and
        row("subfolders")["value"].getStr == "on", "the folder is not the run's: " & $rowsOf(bare)
      for id in ["run", "folder", "subfolders"]:
        doAssert why(id) == RunGoingWhy, $row(id)
      doAssert "no Cancel" in why("cancel") and "cancel job" in why("cancel") and
        "vibratorQc.listJob" in why("cancel"), "Cancel while listing: " & $row("cancel")
      doAssert st.settle(st.folderRun(frVibrator).stage == rsDone), $st.folderRun(frVibrator)
      for id in ["copy", "export", "run", "folder"]:
        doAssert row(id)["available"].getBool, $row(id)
      doAssert why("cancel") == NoRunGoing and row("folder")["value"].getStr == sigs
      for id in users: doAssert why(id) == UserChoiceWhy, id

      let empty = fx.dir / "novib"
      createDir(empty)
      let started = st.runCommand(bare, $(%*{"kind": "run vibrator qc", "vibFolder": empty}),
        applied)
      doAssert applied and not started.isError, started
      doAssert st.folderRun(frVibrator).stage == rsListing
      const runPart = """{"parts":["vibratorQc"]}"""
      let listing = st.stateReport(bare, runPart).body["vibratorQc"]
      doAssert listing["state"].getStr == "listing", $listing
      let id = listing["listJob"].getInt
      doAssert id == started.body["job"].getInt and id > 0, $listing
      doAssert "no Cancel" in why("cancel") and "cancel job" in why("cancel") and
        "vibratorQc.listJob" in why("cancel"), "Cancel while listing: " & $row("cancel")
      let stopped = st.runCommand(bare, $(%*{"kind": "cancel job", "job": id}), applied)
      doAssert applied and not stopped.isError, stopped
      doAssert st.settle(st.folderRun(frVibrator).stage == rsCancelled)
      let run = st.stateReport(bare, runPart).body["vibratorQc"]
      doAssert run["state"].getStr == "cancelled" and run["job"].kind == JNull, $run
      doAssert row("folder")["value"].getStr == empty and
        row("subfolders")["value"].getStr == "off", $rowsOf(bare)
      doAssert why("copy") == NoRows and why("cancel") == NoRunGoing, $rowsOf(bare)

  block vibratorDetailsReference:
    withFixtures fx:
      for (path, noun) in [(fx.vibFourSegy(), "recorded reference"),
          (fx.vibLongSegy(), "aux reference")]:
        var st = initAppState()
        defer: st.shutdown()
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
        doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
        st.apply Command(kind: ckOpenPlot, plotView: avVibrator, plotOf: MainPanel)
        doAssert st.plots.len == 1 and st.plots[0].traces.len == 0

        proc detailsTip(): string =
          const part = """{"parts":["vibratorOptions"]}"""
          let reply = st.stateReport(Frontend(), part)
          doAssert not reply.isError, $reply.body
          for row in reply.body["vibratorOptions"]["options"]:
            if row["id"].getStr == "vibrator." & $st.plots[0].id & ".details":
              result = row["explain"].getStr
          doAssert result.len > 0, "the Vibrator Details row has no tooltip"

        let emptyTip = detailsTip()
        doAssert "B, this record's reference and the harmonics" in emptyTip,
          "empty Vibrator Details must name this record's reference: " & emptyTip

        st.apply Command(kind: ckSelect, traces: @[st.sessions[0].base], mode: smReplace)
        doAssert st.settle(st.plots[0].traces.len > 0 and not st.plots[0].waiting)
        let filledTip = detailsTip()
        doAssert "B, the " & noun & " and the harmonics" in filledTip, filledTip
        doAssert fileRefLabel(st.vibRefNoun(st.plots[0])) == "This record's " & noun

        let traces = st.plots[0].traces
        st.apply Command(kind: ckPlotDisplay, plot: st.plots[0].id,
          plotParams: st.plots[0].params, plotFrozen: true)
        doAssert st.plots[0].frozen
        st.apply Command(kind: ckClose, file: st.sessions[0].id)
        doAssert st.sessions.len == 0 and st.plots.len == 1
        doAssert st.plots[0].traces == traces
        let frozenTip = detailsTip()
        doAssert frozenTip == st.vibTip(st.plots[0], voDetails)
        doAssert "B, this record's reference and the harmonics" in frozenTip,
          "frozen Vibrator Details must name this record's reference: " & frozenTip
        doAssert fileRefLabel(st.vibRefNoun(st.plots[0])) == "This record's reference"
        doAssert st.vibSettingTip(st.plots[0], vsSameSweep).startsWith(
          "This record's reference against the project's reference")

  block vibratorOptionsNamed:
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      const part = """{"parts":["vibratorOptions"]}"""
      let fe = Frontend()
      let empty = st.stateReport(fe, part)
      doAssert not empty.isError, "the named vibratorOptions part was refused"
      doAssert empty.body["vibratorOptions"]["options"].len == 0
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: fx.vibFourSegy())
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      let base = st.sessions[0].base
      st.apply Command(kind: ckOpenPlot, plotView: avVibrator,
        plotTraces: @[base, base + 1, base + 2, base + 3])
      st.apply Command(kind: ckOpenPlot, plotView: avSpectrogram, plotTraces: @[base])
      doAssert st.settle(st.plots.len == 2 and not st.plots[0].waiting and
        not st.plots[1].waiting), "the windows did not answer"
      st.useLiveAgentLevel(alChange)
      const ids = ["roles.link", "roles", "limits", "details", "settings", "freeze",
        "role.ref", "roles.codes", "role.gf", "polarity.gf", "role.m", "polarity.m",
        "role.b", "polarity.b", "swap", "judge", "harmonics", "phase", "top", "reaction",
        "baseplate", "units", "target", "hundred", "hundred.set", "advanced", "forcescale",
        "job.holddown", "job.baseplate", "job.reaction", "set", "set.b", "set.a", "reset",
        "limit.avgphase", "limit.peakphase", "limit.avgdistortion", "limit.peakdistortion",
        "limit.avgforce", "limit.peakforce", "limit.samesweep", "limit.delay", "qcwindow"]
      st.checkVibratorUnits("baseplate", "SEG-Y")
      let id = st.plots[0].id
      proc rowsOf(): JsonNode =
        st.stateReport(fe, part).body["vibratorOptions"]["options"]
      var rows = rowsOf()
      doAssert rows.len == ids.len, "the named read must include only Vibrator windows"
      for i in 0 ..< rows.len:
        let row = rows[i]
        doAssert row["id"].getStr == "vibrator." & $id & "." & ids[i], $row
        doAssert row["explain"].getStr.len > 0, $row
        doAssert row["available"].getBool == not row.hasKey("whyNot"), $row
      doAssert rows[3]["value"].getStr == "off" and rows[5]["value"].getStr == "off"
      doAssert rows[9]["value"].getStr == "as recorded", $rows[9]
      doAssert "details" in rows[3]["change"].getStr and
        "groundForcePolarity" in rows[9]["change"].getStr and
        "massPolarity" in rows[11]["change"].getStr and
        "baseplatePolarity" in rows[13]["change"].getStr and
        "baseplatePolarity: \"as recorded\" or \"reversed\"" in rows[13]["change"].getStr and
        "plot (the window's id: " & $id & ")" in rows[5]["change"].getStr, $rows
      for i in [0, 2, 4, 7, 14]:
        doAssert not rows[i].hasKey("change") and rows[i]["refused"].getStr.len > 0, $rows[i]
      doAssert rows[1]["explain"].getStr.startsWith("Ref: ") or
        rows[1]["explain"].getStr.startsWith("Roles: ") or "Roles: which trace" in
        rows[1]["explain"].getStr, rows[1]["explain"].getStr
      proc byId(rows: JsonNode; suffix: string): JsonNode =
        for row in rows:
          if row["id"].getStr == "vibrator." & $id & "." & suffix: return row
        doAssert false, "no row " & suffix
      doAssert not rows.byId("roles.link")["available"].getBool and
        rows.byId("roles.link")["label"].getStr == "Roles...",
        "Roles... was offered on a SEG-Y window: " & $rows.byId("roles.link")
      let units = rows.byId("units")
      doAssert units["available"].getBool and units["value"].getStr in ["kg", "lb"] and
        "units" in units["refused"].getStr and not units.hasKey("change") and
        unitToggleTip(usMetric) in units["explain"].getStr and
        unitToggleTip(usImperial) in units["explain"].getStr,
        "the units row was not the Units setting: " & $units
      doAssert not rows.byId("advanced")["available"].getBool and
        AdvancedWhy in rows.byId("advanced")["whyNot"].getStr,
        "Advanced was offered on a SEG-Y window"
      doAssert not rows.byId("forcescale")["available"].getBool and
        ForceScaleWhy in rows.byId("forcescale")["whyNot"].getStr,
        "the force scale was offered on SEG-Y"
      doAssert not rows.byId("job.holddown")["available"].getBool and
        JobWeightsWhy in rows.byId("job.holddown")["whyNot"].getStr,
        "job weights were offered on a SEG-Y window"
      # the settings, in the same read
      for suffix in ["harmonics", "phase", "top", "target", "limit.avgphase", "qcwindow"]:
        doAssert rows.byId(suffix)["change"].getStr.startsWith("command \"plot display\": " &
          "plot (the window's id: " & $id & ")"), suffix
      doAssert rows.byId("harmonics")["value"].getStr == "5" and
        rows.byId("phase")["value"].getStr == "Followed" and
        rows.byId("limit.avgphase")["value"].getStr == "5" and
        rows.byId("limit.peakforce")["value"].getStr == "120" and
        rows.byId("qcwindow")["value"].getStr == "500", $rows
      doAssert not rows.byId("set")["available"].getBool and
        "Only a .vib" in rows.byId("set")["whyNot"].getStr, "a SEG-Y record has one set"
      doAssert "floorDb" notin rows.byId("reset")["refused"].getStr and
        "harmonics 5" in rows.byId("reset")["refused"].getStr and
        not rows.byId("reset").hasKey("change"), $rows.byId("reset")
      doAssert rows.byId("limit.samesweep")["explain"].getStr.len > 0 and
        rows.byId("limit.delay")["unit"].getStr == "samples", $rows.byId("limit.delay")
      var applied = false
      let edited = st.runCommand(fe, $(%*{"kind": "plot display", "plot": id,
        "plotParams": {"details": true, "harmonics": 7, "qcWindowMs": 250,
        "qc": {"avgPhaseDeg": nil}, "roles": {"groundForcePolarity": "reversed",
        "baseplatePolarity": "reversed"}},
        "plotFrozen": true}), applied)
      doAssert applied and not edited.isError, edited
      rows = rowsOf()
      doAssert rows[3]["value"].getStr == "on" and rows[5]["value"].getStr == "on" and
        rows[9]["value"].getStr == "reversed", $rows
      doAssert rows[3]["explain"].getStr.startsWith("Details (on): "), rows[3]["explain"].getStr
      doAssert rows.byId("harmonics")["value"].getStr == "7" and
        rows.byId("qcwindow")["value"].getStr == "250" and
        rows.byId("limit.avgphase")["value"].getStr == "", $rows
      doAssert rows.byId("polarity.b")["value"].getStr == "reversed"
      let auto = st.runCommand(fe, $(%*{"kind": "plot display", "plot": id,
        "plotParams": {"roles": {"massPolarity": "automatic"}}}), applied)
      doAssert applied and not auto.isError, auto
      let plate = rowsOf().byId("polarity.b")
      doAssert not plate["available"].getBool and plate["value"].getStr == "automatic" and
        plate["whyNot"].getStr == BaseplateAutomatic, "B was offered under Automatic"
      let tiny = st.runCommand(fe, $(%*{"kind": "plot display", "plot": id,
        "plotParams": {"qc": {"avgPhaseDeg": 0.00001}, "roles": {"massPolarity": "as recorded"}}}),
        applied)
      doAssert applied and not tiny.isError, tiny
      doAssert rowsOf().byId("polarity.b")["value"].getStr == "reversed",
        "B's choice was lost under Automatic"
      doAssert rowsOf().byId("limit.avgphase")["value"].getStr == "0.00001",
        "1e-05 was " & rowsOf().byId("limit.avgphase")["value"].getStr
      for suffix in ["limit.avgphase", "limit.peakphase", "limit.avgdistortion",
          "limit.peakdistortion", "limit.avgforce", "limit.peakforce"]:
        doAssert "or null})" in rowsOf().byId(suffix)["change"].getStr,
          "a limit change dropped the brace: " & suffix
      # a window with no analysis (no Ref here, as a .vib without ground force is not judged):
      # the ground force's rows say why, as the analysis holds it
      let unjudged = st.runCommand(fe, $(%*{"kind": "plot display", "plot": id,
        "plotParams": {"roles": {"reference": -1}}}), applied)
      doAssert applied and not unjudged.isError, unjudged
      doAssert st.settle(not st.plots[0].waiting and st.plots[0].result.problem.len > 0),
        "the window has an analysis"
      rows = rowsOf()
      for i in [8, 9]:
        doAssert not rows[i]["available"].getBool and
          rows[i]["whyNot"].getStr == st.plots[0].result.problem, $rows[i]
      for i in [10, 11, 12, 13]:
        doAssert rows[i]["available"].getBool, $rows[i]
      doAssert not rows.byId("judge")["available"].getBool and
        rows.byId("judge")["whyNot"].getStr == st.plots[0].result.problem,
        "the judge row did not give the held problem"
      for suffix in ["hundred", "hundred.set", "target"]:
        doAssert not rows.byId(suffix)["available"].getBool and
          rows.byId(suffix)["whyNot"].getStr == st.plots[0].result.problem, suffix
      doAssert rows.byId("harmonics")["available"].getBool
      doAssert not st.stateReport(fe, """{"parts":["plots"]}""").body.hasKey("vibratorOptions"),
        "a different named part includes Vibrator options"
      doAssert not st.stateReport(fe, "{}").body.hasKey("vibratorOptions"),
        "the overview includes Vibrator options"

  block vibratorOptionsSignature:
    ## A .vib's roles are named by its codes and it has no masses; it has two accelerometer
    ## sets. Seen to fail with the signature checks of vibRow and vibSettingRow removed.
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: vibFile(fx.dir, "s.vib"))
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      let base = st.sessions[0].base
      st.apply Command(kind: ckOpenPlot, plotView: avVibrator,
        plotTraces: @[base, base + 1, base + 2, base + 3])
      doAssert st.settle(st.plots.len == 1 and not st.plots[0].waiting), "no answer"
      let rows = st.stateReport(Frontend(), """{"parts":["vibratorOptions"]}""").body[
        "vibratorOptions"]["options"]
      st.checkVibratorUnits("job.reaction", ".vib")
      var seen: seq[string]
      for row in rows:
        let id = row["id"].getStr
        seen.add id
        if id.endsWith(".role.ref") or id.endsWith(".swap") or id.endsWith(".roles.codes"):
          doAssert not row["available"].getBool and
            row["whyNot"].getStr == "from the controller's channels (trace codes)", $row
        elif (id.endsWith(".reaction") or id.endsWith(".baseplate")) and ".job." notin id:
          doAssert not row["available"].getBool and
            row["whyNot"].getStr.startsWith("No masses are asked for this file. "), $row
        elif id.endsWith(".hundred.set"):
          doAssert not row["available"].getBool and
            row["whyNot"].getStr.startsWith("Type the target force first"), $row
        elif id.endsWith(".set") or id.endsWith(".set.b") or id.endsWith(".set.a"):
          doAssert row["available"].getBool and not row.hasKey("whyNot"), $row
        elif id.endsWith(".job.holddown") or id.endsWith(".job.baseplate") or
            id.endsWith(".job.reaction"):
          doAssert not row["available"].getBool and
            row["whyNot"].getStr == NeedProjectWeights,
            "job weights were offered without a project: " & $row
      doAssert seen.len == 43, $seen.len

  block vibratorRowMatchesWindow:
    ## The row says what the window shows or does: the 100 % force in the display unit
    ## (blank when the box is), the Ref combo's project label, a signature file's polarity,
    ## Set from this sweep's field, Reset's built-in words, Judge set's persistence and the
    ## settings row's tooltip with a finding.
    ## Seen to fail: with the row showing the stored newtons, "1000 lbf was 4448.22162";
    ## with the Ref row naming the trace, "Plan 1 was not the shown reference"; with signature
    ## M polarity still offered, "signature mass polarity was offered"; with Set from this
    ## sweep naming forceHundredPct while judging the made force, "the made force was given
    ## forceHundredPct"; with Reset still saying targetPct 100 on a signature file, "a
    ## signature reset kept a target"; with the settings row omitting the wheel's findings,
    ## "the settings row omitted the finding".
    proc row(st: AppState; suffix: string): JsonNode =
      let id = st.plots[0].id
      let rows = st.stateReport(Frontend(), """{"parts":["vibratorOptions"]}""").body[
        "vibratorOptions"]["options"]
      for one in rows:
        if one["id"].getStr == "vibrator." & $id & "." & suffix: return one
      doAssert false, "no row " & suffix
    proc openVib(st: var AppState; path: string) =
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      let base = st.sessions[0].base
      st.apply Command(kind: ckOpenPlot, plotView: avVibrator,
        plotTraces: @[base, base + 1, base + 2, base + 3])
      doAssert st.settle(st.plots.len == 1 and not st.plots[0].waiting), "no answer"
    block projectReferenceShown:
      withFixtures fx:
        var st = initAppState()
        defer: st.shutdown()
        st.readyArchive(fx.dir / "refs")
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: fx.vibFourSegy())
        doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
        discard st.chooseStored(fx.dir / "refs", st.sessions[0].base, "Plan 1")
        let base = st.sessions[0].base
        st.apply Command(kind: ckOpenPlot, plotView: avVibrator,
          plotTraces: @[base, base + 1, base + 2, base + 3])
        doAssert st.settle(st.plots.len == 1 and not st.plots[0].waiting), "no answer"
        let refRow = st.row("role.ref")
        doAssert refRow["value"].getStr == "Project's reference: Plan 1",
          "Plan 1 was not the shown reference: " & refRow["value"].getStr
        doAssert "projectReference" in refRow["change"].getStr, refRow["change"].getStr
        doAssert refRow["explain"].getStr == st.vibTip(st.plots[0], voRef) and
          ProjectRefTip notin refRow["explain"].getStr and
          FileRefTip notin refRow["explain"].getStr,
          "the Ref row said more than its name cell: " & refRow["explain"].getStr
        var weighted = st.plots[0].params
        weighted.roles.judge = joWeighted
        (weighted.reactionMassKg, weighted.baseplateMassKg) = (1800.0, 900.0)
        st.apply Command(kind: ckPlotDisplay, plot: st.plots[0].id, plotParams: weighted)
        doAssert st.settle(not st.plots[0].waiting and
          st.plots[0].result.judged == "GF (M, B)")
        doAssert st.plots[0].judgedWeighted, "the made force was not judged apart"
        doAssert "The 100 in its box is only the built-in value" in
          st.row("hundred.set")["whyNot"].getStr, "the built-in 100 passed for a target"
        let made = st.row("hundred.set")
        doAssert "forceHundredWeighted" in made["refused"].getStr and
          "forceHundredPct" notin made["refused"].getStr,
          "the made force was given forceHundredPct: " & made["refused"].getStr
        var recorded = st.plots[0].params
        recorded.roles.judge = joRecorded
        st.apply Command(kind: ckPlotDisplay, plot: st.plots[0].id, plotParams: recorded)
        doAssert st.settle(not st.plots[0].waiting and not st.plots[0].judgedWeighted)
        let sweep = st.row("hundred.set")
        doAssert "forceHundredPct" in sweep["refused"].getStr and
          "forceHundredUnit" in sweep["refused"].getStr, sweep["refused"].getStr
        var offPlan = st.plots[0].params
        offPlan.projectReference = false
        st.apply Command(kind: ckPlotDisplay, plot: st.plots[0].id, plotParams: offPlan)
        doAssert st.settle(not st.plots[0].waiting)
        doAssert "projectReference true" in st.row("reset")["refused"].getStr,
          st.row("reset")["refused"].getStr
    block signatureHundredAndPolarity:
      withFixtures fx:
        var st = initAppState()
        defer: st.shutdown()
        var settings = st.settings
        settings.units = usImperial
        settings.forceScale = ForceScale(datCountsPerLbf: 8.0, vibAccMvPerCount: 12.5)
        st.apply Command(kind: ckSettings, settings: settings)
        st.openVib(vibFile(fx.dir, "cal.vib"))
        var p = st.plots[0].params
        (p.forceHundredPct, p.forceHundredUnit) = (1000.0 * NPerLbf, "N")
        st.apply Command(kind: ckPlotDisplay, plot: st.plots[0].id, plotParams: p)
        doAssert st.settle(not st.plots[0].waiting and st.plots[0].result.problem.len == 0),
          st.plots[0].result.problem
        doAssert st.plots[0].result.judgedAxis.endsWith("(N)"), st.plots[0].result.judgedAxis
        doAssert st.plots[0].result.hundredProblem.len == 0, st.plots[0].result.hundredProblem
        let w = st.plots[0]
        let shown = shownHundredValue(w.params, w.judgedWeighted, true, w.result.qc.hundredPct)
        let expect = sensible(showScaled(shown,
          forceLimitOf(w.judgedForceAxis, usImperial).divisor))
        let hundred = st.row("hundred")
        doAssert hundred["value"].getStr == "1000" and hundred["unit"].getStr == "lbf" and
          hundred["value"].getStr == expect, "1000 lbf was " & hundred["value"].getStr &
          " " & hundred["unit"].getStr & " (box " & expect & ")"
        var bad = st.plots[0].params
        (bad.forceHundredPct, bad.forceHundredUnit) = (1000.0 * NPerLbf, "counts")
        st.apply Command(kind: ckPlotDisplay, plot: st.plots[0].id, plotParams: bad)
        doAssert st.settle(not st.plots[0].waiting and
          st.plots[0].result.hundredProblem.len > 0), "the mismatched unit was applied"
        let blank = st.row("hundred")
        doAssert blank["value"].getStr == "", "the blank 100 % box was not blank: " &
          blank["value"].getStr
        for id in ["polarity.m", "polarity.b"]:
          let mass = st.row(id)
          doAssert not mass["available"].getBool and
            SignatureMassPolarity in mass["whyNot"].getStr and
            "reversed in the GF row" in mass["explain"].getStr and
            "as recorded" in mass["refused"].getStr,
            "a signature file's " & id & " was offered: " & $mass
        let gf = st.row("polarity.gf")
        doAssert "automatic" notin gf["change"].getStr and
          "as recorded" in gf["change"].getStr and "reversed" in gf["change"].getStr,
          gf["change"].getStr
        let reset = st.row("reset")
        doAssert "targetPct null" in reset["refused"].getStr and
          "forceHundredUnit \"\"" in reset["refused"].getStr and
          "projectReference true" in reset["refused"].getStr and
          "harmonics 5" in reset["refused"].getStr,
          "a signature reset kept a target: " & reset["refused"].getStr
        let judge = st.row("set")
        let judgeTip = "Which of the two accelerometer sets the window judges: M, B and the " &
          "ground force computed from them. Set B is the default. A writable project stores " &
          "this choice on the vibrator QC profile, and the next .vib opens with it. With no " &
          "project it is not stored."
        doAssert judge["explain"].getStr == judgeTip,
          "Judge set should explain project storage in field terms: " & judge["explain"].getStr
        let findings = st.vibFindingLines(st.plots[0], st.findPlot(st.plots[0].id),
          st.vibWeightFindings())
        let finding = "typed in counts; the axis is now in lbf: type it again"
        doAssert findings.len > 0 and findings[0] == finding, $findings
        let settingsRow = st.row("settings")
        let tip = settingsWheelTip(st.vibTip(st.plots[0], voSettings), findings)
        doAssert settingsRow["explain"].getStr == tip and
          finding in settingsRow["explain"].getStr,
          "the settings row omitted the finding"
        doAssert st.row("units")["value"].getStr == "lb", st.row("units")["value"].getStr
        let scale = st.row("forcescale")
        doAssert scale["available"].getBool and
          "vibAccMvPerCount" in scale["refused"].getStr and
          "datCountsPerLbf" notin scale["refused"].getStr and
          scale["label"].getStr == forceScaleLabel(sgVib) and
          scale["explain"].getStr == forceScaleTip(sgVib),
          "the .vib scale named the .dat field: " & $scale
        doAssert st.row("advanced")["available"].getBool and
          AdvancedNote in st.row("advanced")["explain"].getStr and
          not st.row("advanced").hasKey("change")
        var reversed = st.plots[0].params
        reversed.roles.groundForcePolarity = poReversed
        st.apply Command(kind: ckPlotDisplay, plot: st.plots[0].id, plotParams: reversed)
        doAssert st.settle(not st.plots[0].waiting and st.plots[0].result.problem.len == 0)
        let pol = st.plots[0].result.polarity
        doAssert pol.line.len > 0, "the polarity line was empty"
        let linkShown = pol.kind == pkOpposite or
          st.plots[0].params.roles.groundForcePolarity == poReversed
        let link = st.row("roles.link")
        doAssert link["available"].getBool == linkShown and link["label"].getStr == "Roles..." and
          link["explain"].getStr == RolesLinkTip and not link.hasKey("change"),
          "Roles... availability did not match the window: " & $link
    block unjudgedVibKeepsNoFindings:
      ## A .vib of a folder whose header weights differ: the settings row adds no finding
      ## while the window has no verdict, and that finding once it has one, as the window
      ## tells it under the verdict.
      withFixtures fx:
        let dir = fx.dir / "fleet"
        var other = SynthVib()
        other.header.holdDownLb = 25000
        other.header.baseplateLb = 5000
        var k = 0
        var first = ""
        for (vibrator, header) in [(11, SynthVib().header), (11, SynthVib().header),
            (12, SynthVib().header), (12, SynthVib().header), (13, other.header),
            (13, other.header)]:
          inc k
          let secs = 10 * k
          var dat = SynthDat(samples: 600, vibrator: vibrator, serial: 4321)
          dat.trigger = DatTime(year: 2001, month: 2, day: 3, hour: 4, minute: 5 + secs div 60,
            second: secs mod 60, nanosecond: 500_000_000)
          discard datFile(dir, "d" & $k & ".dat", dat)
          var v = SynthVib()
          v.header = header
          v.start = VibTime(year: 2001, month: 2, day: 3, hour: 4, minute: 5 + secs div 60,
            second: secs mod 60)
          let path = vibFile(dir, intToStr(k, 4) & ".VIB", v)
          if first.len == 0: first = path
        var st = initAppState(indexCache = fx.dir / "cache",
          watchEvery = initDuration(hours = 1))
        defer: st.shutdown()
        # the project's reference is of a 2 ms record: at the .vib's interval it is refused,
        # so the window has no analysis while it is measured against that reference
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: fx.vibFourSegy())
        doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
        let coarse = st.sessions[0].base
        discard st.chooseStored(fx.dir / "refs", coarse, "coarse")
        st.apply Command(kind: ckBrowse, paths: @[dir])
        doAssert st.settle(not st.fileList.scanning and st.fileList.entries.len == 12)
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: first)
        doAssert st.settle(st.sessions.len == 1 and st.sessions[0].base != coarse and
          st.panel(MainPanel).laidOut), "the .vib was not shown"
        let base = st.sessions[0].base
        st.apply Command(kind: ckOpenPlot, plotView: avVibrator,
          plotTraces: @[base, base + 1, base + 2, base + 3])
        doAssert st.settle(st.plots.len == 1 and not st.plots[0].waiting), "no answer"
        doAssert st.plots[0].result.problem.len > 0 and not st.plots[0].result.vibJudged,
          "the window has an analysis"
        let unjudged = st.row("settings")["explain"].getStr
        doAssert st.vibWeightFindings().flagged and
          unjudged == st.vibTip(st.plots[0], voSettings) and
          "Findings kept here" notin unjudged,
          "an unjudged .vib's settings row kept findings: " & unjudged
        var recorded = st.plots[0].params
        recorded.projectReference = false
        st.apply Command(kind: ckPlotDisplay, plot: st.plots[0].id, plotParams: recorded)
        doAssert st.settle(not st.plots[0].waiting and st.plots[0].result.vibJudged),
          "the .vib was not judged against its recorded reference"
        let judged = st.row("settings")["explain"].getStr
        doAssert "Findings kept here" in judged and "Weights from the header differ" in judged,
          "a judged .vib's settings row omitted the weights finding: " & judged
    block jobWeightsNeedAProject:
      withFixtures fx:
        var st = initAppState()
        defer: st.shutdown()
        st.openVib(vibFile(fx.dir, "s.vib"))
        let held = st.row("job.holddown")
        doAssert not held["available"].getBool and held["whyNot"].getStr == NeedProjectWeights,
          "job weights were offered without a project: " & $held
        st.apply Command(kind: ckNewProject, projectPath: fx.dir / "job")
        doAssert st.settle(st.inProject), "the project was not opened"
        let change = st.row("job.reaction")["change"].getStr
        doAssert "vibrator weights" in change and "holdDownKg" in change and
          "baseplateMassKg" in change and "reactionMassKg" in change and
          change.endsWith("Requires keep."),
          "job weights did not name every field: " & change
        st.useLiveAgentLevel(alKeep)
        st.apply Command(kind: ckVibWeights, vibWeights: VibJobWeights(holdDownKg: 1000,
          baseplateMassKg: 500, reactionMassKg: 2000))
        let shown = sensible(massBoxValue(2000, st.settings.units))
        doAssert st.row("job.reaction")["value"].getStr == shown and
          st.row("job.holddown")["value"].getStr == sensible(massBoxValue(1000,
            st.settings.units)),
          "the reaction weight was " & st.row("job.reaction")["value"].getStr
    block datForceScale:
      withFixtures fx:
        var st = initAppState()
        defer: st.shutdown()
        st.openVib(datFile(fx.dir, "a.dat"))
        st.checkVibratorUnits("job.reaction", ".dat")
        let scale = st.row("forcescale")
        doAssert scale["available"].getBool and "datCountsPerLbf" in scale["refused"].getStr and
          "vibAccMvPerCount" notin scale["refused"].getStr and
          scale["label"].getStr == forceScaleLabel(sgDat),
          "the .dat scale named the wrong field: " & $scale

  block spectrumOptionsNamed:
    var st = initAppState()
    defer: st.shutdown()
    const part = """{"parts":["spectrumOptions"]}"""
    let named = st.stateReport(Frontend(), part)
    doAssert not named.isError, "the named spectrumOptions part was refused"
    let rows = named.body["spectrumOptions"]["options"]
    let expected = st.spectrumDocs
    doAssert rows.len == 8 and rows.len == expected.len, "the named read dropped a Spectrum row"
    for i, row in rows.elems:
      let doc = expected[i]
      doAssert row["id"].getStr == doc.id and row["label"].getStr == doc.label, doc.id
      doAssert row["value"].getStr == doc.value and row{"explain"}.getStr == doc.explain
      doAssert row["available"].getBool == doc.available and row{"whyNot"}.getStr == doc.whyNot
      doAssert (row{"change"}.getStr.len > 0) xor (row{"refused"}.getStr.len > 0), $row
    doAssert not st.stateReport(Frontend(), """{"parts":["program"]}""").body.hasKey(
      "spectrumOptions"), "a different named part includes Spectrum options"
    doAssert not st.stateReport(Frontend(), "{}").body.hasKey("spectrumOptions"),
      "the overview includes Spectrum options"

  block storedFftOptionsNamed:
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      let path = fx.spectrumAuxSegy()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.panel(MainPanel).laidOut), "the spectrum fixture was not shown"
      var pr = st.panel(MainPanel).layers[0].processing
      pr.dc = dcMean
      st.apply Command(kind: ckProcessing, panel: MainPanel, processing: pr)
      let base = st.sessions[0].base
      st.apply Command(kind: ckSpectrum, spectrumOf: MainPanel, spectrumTraces: @[base])
      st.apply Command(kind: ckSpectrum, spectrumOf: MainPanel,
        spectrumTraces: toSeq(base ..< base + 5))
      doAssert st.settle(st.spectra.len == 3 and not st.spectra[1].waiting and
        not st.spectra[2].waiting and st.spectra[2].spectrum.raw.len > 0),
        "the stored FFT windows were not answered"
      let answer = st.stateReport(Frontend(), """{"parts":["spectrumOptions"]}""")
      const first = ["db", "linear", "log", "raw", "processed", "response"]
      var expected: seq[string]
      for id in 0..2:
        let prefix = "spectrum." & $id & "."
        for suffix in first: expected.add prefix & suffix
        expected.add prefix & "time"
        if id != 0: expected.add prefix & "reset"
        expected.add prefix & "freeze"
        if id == 2: expected.add prefix & "filter-aux"
      let rows = answer.body["spectrumOptions"]["options"]
      let ids = rows.elems.mapIt(it["id"].getStr)
      doAssert ids == expected, "the named read dropped or reordered stored FFT controls: " & $ids
      doAssert rows[^1]["change"].getStr.contains("with aux: true")

  block reopenOptionsNamed:
    var st = initAppState()
    defer: st.shutdown()
    const namedPart = """{"parts":["reopenOptions"]}"""
    let named = st.stateReport(Frontend(), namedPart)
    doAssert not named.isError, "the named reopenOptions part was refused"
    let opts = named.body["reopenOptions"]["options"]
    const ids = ["standard", "standard.detect", "standard.seg-y", "standard.seg-d",
      "standard.seg-2", "verify", "reading", "access.auto", "access.mapped",
      "access.unmapped", "reopen", "defaults", "cancel"]
    doAssert opts.mapIt(it["id"].getStr) == ids.mapIt("reopen." & it),
      "the seismic controls are listed in draw order"
    for option in opts:
      doAssert not option["available"].getBool and option["whyNot"] == %"No file is shown",
        "an empty Seismic panel has no file to reopen"
    doAssert not st.stateReport(Frontend(), "{}").body.hasKey("reopenOptions"),
      "the overview includes Reopen options"
    withFixtures fx:
      var shownState = initAppState()
      defer: shownState.shutdown()
      let path = fx.surveySegy()
      shownState.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert shownState.settle(shownState.sessions.len == 1 and shownState.shownFile(
          shownState.findPanel(MainPanel)) >= 0)
      let shown = shownState.stateReport(Frontend(), namedPart).body["reopenOptions"]["options"]
      doAssert shown[1]["value"] == %"on" and shown[1]["available"] == %true
      let s = shownState.sessions[0]
      s.asGathered("Receiver gather", @[path], newSeq[int32](s.len))
      let gathered = shownState.stateReport(Frontend(), namedPart).body["reopenOptions"]["options"]
      for option in gathered:
        doAssert not option["available"].getBool and option["whyNot"] == %GatherNoReopen,
          "the option read offers to reopen a receiver gather"
  const ProjectDatabases = """{"parts":["projectDatabases"]}"""
  block projectDatabasesPart:
    var st = initAppState()
    defer: st.shutdown()
    let named = st.stateReport(Frontend(), ProjectDatabases)
    doAssert not named.isError, "the named projectDatabases part was refused"
    let part = named.body["projectDatabases"]
    doAssert part["databases"] == newJArray()
    doAssert part["status"].getStr == NotReadText, "a list never read did not say so"
    doAssert not st.projectDbs.listed and not st.projectDbs.listing,
      "reading state started a listing"
    doAssert st.stateReport(Frontend(), "{}").body["projectDatabases"] == part
    let project = st.stateReport(Frontend(), """{"parts":["project"]}""").body
    doAssert not project.hasKey("projectDatabases"), "a request for project includes the list"

  block projectDatabaseWords:
    withFixtures fx:
      let config = fx.dir / "config"
      let path = fx.dir / "field"
      let unnamed = projectKey("old", canonicalFolder(fx.dir / "old"))
      createDir(localDir(config, unnamed))
      let damaged = projectKey("bad", canonicalFolder(fx.dir / "bad"))
      createDir(localDir(config, damaged))
      writeFile(localDir(config, damaged) / WorkingName, "this is not a database")
      let recentFolder = fx.dir / "Recent one"
      createDir(recentFolder)
      let recent = projectKey("rec", canonicalFolder(recentFolder))
      createDir(localDir(config, recent))
      var st = initAppState()
      defer: st.shutdown()
      st.rememberFilesIn(config)
      st.apply Command(kind: ckNewProject, projectPath: path)
      doAssert st.settle(st.inProject and st.recordsReady), "the project did not open"
      var set = st.settings
      set.recentProjects.add recentFolder
      st.apply Command(kind: ckSettings, settings: set)
      st.listProjectDbs()
      doAssert st.settle(st.projectDbs.listed and not st.projectDbs.listing), "no list came"
      let revision = st.projectDbs.dbsRevision
      let rows = st.stateReport(Frontend(), ProjectDatabases).body["projectDatabases"]["databases"]
      doAssert rows.len == 4, $rows
      proc rowFor(name: string): JsonNode =
        for r in rows:
          if r["name"].getStr == name: return r
        doAssert false, "no row named " & name
      doAssert rows[0]["state"].getStr == "this project", "the open database's state words changed"
      let db = st.projectDbs.dbs[0]
      doAssert rows[0] == %*{"name": "field", "path": st.project.dir,
        "lastOpened": openedText(db.lastOpened), "size": bytesText(db.size),
        "state": "this project", "why": "", "fromRecent": false}
      let unnamedRow = rowFor(unnamed)
      doAssert unnamedRow["path"].getStr == "" and unnamedRow["state"].getStr == "unnamed" and
        unnamedRow["fromRecent"].getBool == false, "the unnamed database differs from the window"
      let bad = rowFor(damaged)
      doAssert bad["why"].getStr.len > 0, "a damaged database gave no reason"
      let matched = rowFor("Recent one")
      doAssert matched["fromRecent"].getBool and matched["path"].getStr == recentFolder,
        "a recent project's folder did not name its database"
      doAssert st.stateReport(Frontend(), ProjectDatabases).body["projectDatabases"]["status"]
        .getStr == "", "a list with rows has a status"
      doAssert st.projectDbs.dbsRevision == revision, "reading state changed the listing"

  block projectDatabaseStatus:
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      proc status(st: var AppState): string =
        st.stateReport(Frontend(), ProjectDatabases).body["projectDatabases"]["status"].getStr
      st.rememberFilesIn(fx.dir / "config")
      st.listProjectDbs()
      doAssert st.projectDbs.listing
      doAssert st.status == "Reading...", st.status
      doAssert st.settle(st.projectDbs.listed and not st.projectDbs.listing), "no list came"
      doAssert st.projectDbs.dbs.len == 0
      doAssert st.status == "No project database on this computer.", st.status
      createDir(fx.dir / "config" / "records" / "projects")
      setFsHook(refuseList)
      defer: setFsHook(nil)
      st.listProjectDbs()
      doAssert st.settle(st.projectDbs.listWhy.len > 0 and not st.projectDbs.listing),
        "the unreadable list gave no reason"
      doAssert st.status == "The list could not be read: " & st.projectDbs.listWhy, st.status

  block shortcutsOptionsPart:
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      const Named = """{"parts":["shortcutsOptions"]}"""
      proc check(): JsonNode =
        let reply = st.stateReport(Frontend(), Named)
        doAssert not reply.isError, "the named shortcutsOptions part was refused: " & reply
        result = reply.body["shortcutsOptions"]["options"]
        doAssert result.len == 8, "expected the filter and seven shortcut groups"
        for row in result:
          let id = row["id"].getStr
          doAssert row["available"].getBool and not row.hasKey("whyNot"), id & " availability"
          doAssert row["value"].getStr == "", id & " exposed a window choice"
          doAssert row.hasKey("refused") and not row.hasKey("change"), id & " command"
      let page = AgentControlDoc.splitWhitespace.join(" ")
      const hidden =
        "The headers are listed whatever filter the user typed in the window, " &
        "so a header may be off screen."
      doAssert hidden in page,
        "agent-control.md does not say a filtered header may be off screen"
      doAssert not st.inProject
      let withoutProject = check()
      doAssert not st.stateReport(Frontend(), "{}").body.hasKey("shortcutsOptions"),
        "the overview includes Keyboard shortcuts controls"
      doAssert not st.stateReport(Frontend(), """{"parts":["program"]}""").body.hasKey(
        "shortcutsOptions"), "the program part includes Keyboard shortcuts controls"
      doAssert "shortcutsOptions" in toolList()
      st.apply(Command(kind: ckNewProject, projectPath: fx.dir / "shortcuts"))
      doAssert st.settle(st.inProject and st.projectOpening.len == 0), "the project did not open"
      doAssert check() == withoutProject, "a project changed the Keyboard shortcuts controls"

  block memoryOptionsPart:
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      const Named = """{"parts":["memoryOptions"]}"""
      proc check(listing = false) =
        let reply = st.stateReport(Frontend(), Named)
        doAssert not reply.isError, "the named memoryOptions part was refused: " & reply
        let rows = reply.body["memoryOptions"]["options"]
        let ids = ["remove", "gone", "refresh", "compact", "old", "days", "age",
          "confirm.remove", "confirm.cancel", "compact.go", "compact.cancel"]
        doAssert rows.len == ids.len, "a File memory control is missing"
        for i in 0..<rows.len:
          let row = rows[i]
          let id = ids[i]
          let enabled = id in ["days", "age"] or
            (id in ["remove", "refresh", "old"] and not listing)
          doAssert row["id"].getStr == "memory." & id, $row
          doAssert row["available"].getBool == enabled, id & " availability"
          let why = row{"whyNot"}.getStr
          doAssert (why.len == 0) == enabled, id & " disabled reason"
          if not enabled:
            doAssert row["explain"].getStr == why, id & " tooltip must show its disabled reason"
          if listing and id in ["remove", "gone", "refresh", "old"]:
            doAssert why == "The file memory is being read", id & " listing reason"
        if not listing:
          doAssert "The window's choice is the selected file" in rows[0]["explain"].getStr
          doAssert "The window's choice is the number of days" in rows[4]["explain"].getStr
        doAssert rows[6]["value"].getStr == $st.settings.recordsAgeDays
        doAssert rows[5]["value"].getStr == "", "the read invented a draft number of days"
        for i in 7..10:
          doAssert rows[i]["whyNot"].getStr.endsWith("confirmation is opened in File memory"),
            rows[i]["id"].getStr & " must describe where the confirmation is opened"
      check()
      doAssert not st.inProject
      doAssert not st.stateReport(Frontend(), "{}").body.hasKey("memoryOptions"),
        "the overview includes File memory controls"
      doAssert not st.stateReport(Frontend(), """{"parts":["memory"]}""").body.hasKey(
        "memoryOptions")
      doAssert "memoryOptions" in toolList()
      st.apply(Command(kind: ckLookDatabase))
      doAssert toSeq(st.log.items)[^1].text ==
        "Ignored \"look at records database\": the records database is not open."
      st.rememberFilesIn(fx.dir)
      st.apply(Command(kind: ckNewProject, projectPath: fx.dir / "memory project"))
      doAssert st.settle(st.inProject and st.projectOpening.len == 0), "the project did not open"
      check()
      doAssert st.settle(st.recordsOn), "the records database did not open"
      st.apply(Command(kind: ckFileMemory))
      doAssert st.memoryList.listing
      check(listing = true)
      doAssert st.settle(not st.memoryList.listing)
      st.apply(Command(kind: ckLookDatabase))
      doAssert st.settle(st.recordsPage.planned)
      check()

      const RemovalRefusal = "what is remembered about files is the user's: an agent cannot " &
        "remove it."
      st.apply(Command(kind: ckForgetFiles, origin: coAgent))
      doAssert toSeq(st.log.items)[^1].text == "Ignored \"forget files\": " & RemovalRefusal
      st.apply(Command(kind: ckCompactDatabase, origin: coAgent))
      doAssert toSeq(st.log.items)[^1].text == "Ignored \"remove old records\": " & RemovalRefusal

      let path = fx.dir / "returned.sgy"
      block seed:
        var conn = db.open(st.recordsFile, RecordsAppId, Migrations, dmReadWrite)
        defer: conn.close()
        let seen = nsOf(initTime(1_577_836_800, 0))
        let edits = EditLists(allReversed: true)
        conn.writing ch:
          let id = conn.upsertContent(ch, 5000, 1, none(uint64), 0, seen)
          doAssert conn.upsertSighting(ch, id, path, path.extractFilename, seen, seen)
          doAssert conn.writeEdits(ch, id, 0, edits.toEditsRow(seen)).outcome == ewWritten

      proc refresh(gone: bool) =
        st.apply(Command(kind: ckFileMemory, origin: coAgent))
        doAssert st.settle(st.memoryList.listed and not st.memoryList.listing and
          st.memoryList.records.anyIt(it.path == path and not it.looking and it.gone == gone)),
          "File memory did not finish checking " & path

      let fe = Frontend()
      proc checkGone(count: int) =
        let body = st.stateReport(fe, """{"parts":["memory","memoryOptions"]}""").body
        let files = body["memory"]["files"]
        doAssert files.len == 1 and files[0]["path"].getStr == path
        doAssert files[0]["gone"].getBool == (count == 1)
        let row = body["memoryOptions"]["options"][1]
        doAssert row["id"].getStr == "memory.gone"
        doAssert row["label"].getStr == "Remove the gone (" & $count & ")",
          "the gone count did not follow the File memory listing"
        doAssert row["available"].getBool == (count == 1)

      refresh(true)
      checkGone(1)
      writeFile(path, newString(5000))
      refresh(false)
      checkGone(0)

  block leapOptionsPart:
    let previous = currentLeapTable()
    let generation = leapGenNow()
    defer:
      useLeapTable(previous)
      # Restoring the generation is safe only after this test's AppState has shut down.
      publishLeapGen(generation)
    useLeapTable(defaultLeapTable())
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      const Named = """{"parts":["leapOptions"]}"""
      proc check(canRemove, canReload: bool) =
        let reply = st.stateReport(Frontend(), Named)
        doAssert not reply.isError, "the named leapOptions part was refused: " & reply
        let rows = reply.body["leapOptions"]["options"]
        doAssert rows.len == 8, "a Leap seconds control is missing"
        for row in rows:
          let id = row["id"].getStr
          let enabled = case id
            of "leap.remove": canRemove
            of "leap.reload": canReload
            else: true
          doAssert row["available"].getBool == enabled, id & " availability"
          doAssert row.hasKey("whyNot") != enabled, id & " reason"
          if not enabled:
            doAssert row["explain"] == row["whyNot"], id & " tooltip reason"
        doAssert rows[4]["explain"].getStr == "Add the leap second entered above."
        if not canRemove:
          doAssert rows[5]["whyNot"].getStr ==
            "Only a leap second added here can be removed, not one the program ships with."
        if not canReload:
          doAssert rows[6]["whyNot"].getStr == pathLine("")
      doAssert not st.inProject
      check(false, false)
      doAssert not st.stateReport(Frontend(), "{}").body.hasKey("leapOptions"),
        "the overview includes the Leap seconds controls"
      doAssert not st.stateReport(Frontend(), """{"parts":["leapSeconds"]}""").body.hasKey(
        "leapOptions"), "the table read includes the Leap seconds controls"
      doAssert "leapOptions" in toolList()

      st.apply(Command(kind: ckRemoveLeap))
      doAssert toSeq(st.log.items)[^1].text ==
        "Ignored \"remove leap second\": Only a leap second added here can be removed, " &
          "not one the program ships with."
      st.apply(Command(kind: ckReloadLeaps))
      doAssert toSeq(st.log.items)[^1].text ==
        "There is no settings folder, so there is no leap-second file to read."
      st.apply(Command(kind: ckAddLeap, leapYear: 2027, leapMonth: 1, leapStep: 0))
      doAssert toSeq(st.log.items)[^1].text ==
        "Ignored \"add leap second\": leap step must be +1 or -1, not 0."
      st.apply(Command(kind: ckAddLeap, leapYear: 2027, leapMonth: 1, leapStep: -1))
      doAssert toSeq(st.log.items).anyIt(it.text ==
        "There is no settings folder, so the leap-second table was not saved.")
      check(true, false)

      st.apply(Command(kind: ckNewProject, projectPath: fx.dir / "leap project"))
      doAssert st.settle(st.inProject and st.projectOpening.len == 0), "the project did not open"
      check(true, false)
      st.keepSettingsIn(fx.dir, LoadedSettings(saveable: true))
      check(true, true)
      st.apply(Command(kind: ckResetLeaps))
      check(false, true)

  block leapSecondsPart:
    let previous = currentLeapTable()
    defer: useLeapTable(previous)
    withFixtures fx:
      let path = fx.dir / "leapseconds.nif"
      var table = defaultLeapTable().withLeap(LeapDate(year: 2027, month: 1, day: 1), 1)
      table.checkedTo = LeapDate(year: 2027, month: 6, day: 30)
      writeFile(path, leapTableNif(table))
      doAssert installLeap(fx.dir).len == 0

      var st = initAppState()
      defer: st.shutdown()
      const Named = """{"parts":["leapSeconds"]}"""
      let unsaved = st.stateReport(Frontend(), Named)
      doAssert not unsaved.isError, "the named leapSeconds part was refused: " & unsaved
      doAssert unsaved.body["leapSeconds"]["path"].getStr ==
        "Not saved: there is no settings folder.", "the unsaved leap table lost its path message"
      doAssert pathLine("") == unsaved.body["leapSeconds"]["path"].getStr,
        "the agent's unsaved-path words differ from the window's"

      st.keepSettingsIn(fx.dir, LoadedSettings(saveable: true))
      let part = st.stateReport(Frontend(), Named).body["leapSeconds"]
      doAssert part["path"].getStr == path
      doAssert part["knownCompleteThrough"].getStr == "2027-06-30"
      let entries = part["entries"]
      doAssert entries.len == table.entries.len
      doAssert entries[0] == %*{"date": "2027-01-01", "gpsMinusUtc": 19}
      doAssert entries[1] == %*{"date": "2017-01-01", "gpsMinusUtc": 18}
      doAssert st.stateReport(Frontend(), "{}").body["leapSeconds"] == part
      let program = st.stateReport(Frontend(), """{"parts":["program"]}""").body
      doAssert not program.hasKey("leapSeconds"), "a request for program includes the leap table"

  let page = Page(offset: 0, limit: 100)

  block picksValues:
    let b = handMade()
    let t = b.table()
    doAssert t["available"].getBool and t["total"].getInt == 6 and t["returned"].getInt == 6
    doAssert t["unit"]["time"].getStr == "ms" and t["unit"]["offset"].getStr == "metres"
    doAssert "drawnPickMs" in t["timeBase"].getStr and "file time" in t["timeBase"].getStr
    doAssert t["file"]["firstTrace"].getInt == 1000 and not t["file"]["derived"].getBool
    let (cTrace, cPick, cModel, cRes, cConf, cFlags, cWhy, cOff) = (t.col("trace"),
      t.col("pickMs"), t.col("modelMs"), t.col("residualMs"), t.col("confidence"),
      t.col("flags"), t.col("why"), t.col("offset"))
    let rows = t.rowsOf
    for i in 0 ..< 6:
      doAssert rows[i][cTrace].getInt == 1000 + 2 + i, "survey-wide id"
      let (p, m) = (b.pickOf(2 + i), b.modelOf(2 + i))
      if p.isNaN:
        doAssert rows[i][cPick].kind == JNull, "a missing pick was " & $rows[i][cPick]
        doAssert rows[i][cConf].kind == JNull
        doAssert rows[i][t.col("drawnPickMs")].kind == JNull
      else: doAssert rows[i][cPick].getFloat == p
      if m.isNaN: doAssert rows[i][cModel].kind == JNull
      else: doAssert rows[i][cModel].getFloat == m
      if p.isNaN or m.isNaN:
        doAssert rows[i][cRes].kind == JNull and rows[i][cWhy].kind == JString
      else: doAssert rows[i][cRes].getFloat == b.differenceMs(2 + i)
    doAssert rows[2][cWhy].getStr.contains("no pick"), $rows[2][cWhy]
    doAssert rows[3][cWhy].getStr.contains("no model time") and
      rows[3][cWhy].getStr.contains("no offset") and rows[3][cOff].kind == JNull
    doAssert rows[0][cWhy].kind == JNull, "a complete row has no reason"
    let cSnr = t.col("snrDb")
    doAssert cSnr >= 0 and rows[0][cSnr].getFloat == 12.5 and rows[5][cSnr].getFloat == 0.4,
      "the trace's signal-to-noise ratio: " & $rows[0]
    doAssert rows[2][cSnr].kind == JNull and
      rows[2][cWhy].getStr.contains("no SNR: no room before the first break"), $rows[2][cWhy]
    doAssert rows[3][cWhy].getStr.contains("no SNR: no first-break model time"), $rows[3][cWhy]
    doAssert rows[5][cFlags].elems == @[%"offModel"], $rows[5][cFlags]
    doAssert rows[4][cFlags].elems == @[%"offNeighbours"]
    doAssert %"noBreak" in rows[2][cFlags].elems and %"faint" notin rows[2][cFlags].elems,
      "faint is for a pick: " & $rows[2][cFlags]
    doAssert rows[1][t.col("srcPoint")].getFloat == 7.0 and
      rows[1][t.col("rcvPoint")].getFloat == 103.0, "stations from the keys of trace 3"
    doAssert rows[0][t.col("position")].getInt == 0 and
      rows[4][t.col("position")].kind == JNull, "a trace the filter hides has no position"
    let s = t["summary"]
    doAssert s["traces"].getInt == 6 and s["picked"].getInt == 5 and s["unpicked"].getInt == 1
    doAssert s["modelled"].getInt == 5 and s["offModelTraces"].getInt == 1 and
      s["offNeighbourTraces"].getInt == 1 and s["flaggedTraces"].getInt == 2 and
      s["noBreakFoundTraces"].getInt == 1 and s["comparableTraces"].getInt == 4
    doAssert s["medianPickMinusModelMs"].getFloat == 0.25, "the program's median, its name"
    # residuals -0.5, 0, 2, 20 (the traces with both): median 1; deviations 1, 1, 1.5, 19
    doAssert s["residualRows"].getInt == 4 and s["residualMedianAllMs"].getFloat == 1.0
    doAssert abs(s["residualSpreadAllMs"].getFloat - 1.4826 * 1.25) < 1e-12
    doAssert s["snrMedianDb"].getFloat == 5.5 and s["snrMeasuredTraces"].getInt == 4 and
      s["snrGapMs"].getFloat == 20.0 and "noise alone" in s["snrMeaning"].getStr,
      "the record's median signal-to-noise ratio: " & $s
    doAssert not s.hasKey("residualMedianMs") and not s.hasKey("offModel")
    doAssert s["limitMs"].getFloat == 12.0 and s["sigmaMs"].kind == JNull

  block earlierOnsetIsNotAComparison:
    var b = handMade()
    b.geometry.firstMs = @[10.0, 20.0, NaN, NaN, 62.0, 60.0]
    b.geometry.firstConf = @[1.0, 1.0, 0.0, 0.0, 1.0, 1.0]
    b.confidence[4] = 0
    b.earlierMs[4] = 41.2
    b.setRule()
    doAssert b.rule.nComparable == 3 and not b.mismatched(6) and not b.rule.firstPick[4],
      "the rule judged an earlier-onset trace by its first-pass pick"
    let t = b.table()
    let row = t.rowsOf[4]
    doAssert row[t.col("pickMs")].getFloat == 50.0 and row[t.col("confidence")].getFloat == 0.0
    doAssert row[t.col("flags")].elems == @[%"faint"], $row
    doAssert row[t.col("residualMs")].kind == JNull and t["summary"]["residualRows"].getInt == 3,
      "the earlier-onset trace still has a residual"
    doAssert row[t.col("why")].getStr == "cannot judge: earlier onset at 41.2 ms",
      "the pick row lost the onset reason: " & $row
    let hits = b.filterHitsOf(1000)
    doAssert 1006 notin hits.offModel.traces and 1006 notin hits.offNeighbours.traces
    doAssert "1 trace with an earlier onset" in hits.notJudged,
      "the map lost its unjudged onset count: " & hits.notJudged
    b.earlierMs[4] = 40.0
    doAssert b.table()["revision"] != t["revision"], "the onset time did not change the revision"
    b.geometry.eligible = @[false, true, true, true, true, true]
    b.setRule()
    doAssert b.rule.nComparable == 2, "the onset re-enabled a trace outside the rule's mask"

  block aSettledPickNamesItsOtherTime:
    var b = handMade()
    b.setRule()
    let before = b.table()
    doAssert "record's line" notin b.readoutText(6), b.readoutText(6)
    b.otherMs[4] = 61.0
    let t = b.table()
    let row = t.rowsOf[4]
    doAssert row[t.col("pickMs")].getFloat == 50.0 and row[t.col("residualMs")].kind == JFloat
    doAssert "moved from 61.0 ms by the record's line" in row[t.col("why")].getStr,
      "the pick row lost the time not taken: " & $row
    doAssert t["revision"] != before["revision"], "the time not taken did not change the revision"
    doAssert b.lineWords(6, 10) == "moved from 71.0 ms by the record's line", b.lineWords(6, 10)
    b.geometry.firstMs = @[10.0, 20.0, NaN, NaN, 62.0, 60.0]
    b.rule.firstPick = @[false, false, false, false, true, false]
    doAssert b.lineWords(6) == "", "a guided pick's other time for a first-pass pick: " &
      b.lineWords(6)
    b.firstOtherMs[4] = 42.0
    doAssert b.lineWords(6) ==
      "kept by the record's line over an earlier onset at 42.0 ms", b.lineWords(6)
    doAssert b.lineWords(b.first - 1) == "", "a trace outside the record was settled"

  block timeBase:
    # trace 4 of the file (row 2... row index 4 - 2 = 2 is the unpicked): use trace 5 (row 3)
    # with an 8 ms edit shift and a header alignment of 3 ms
    var b = handMade()
    b.shiftMs = @[0.0, 0.0, 0.0, 0.0, 3.0, 0.0]
    let plain = b.table()
    let e = FileEdits()
    doAssert e.shiftOf(6) == 0.0
    let r = plain.rowsOf[4] # file trace 6
    doAssert r[plain.col("alignMs")].getFloat == 3.0 and r[plain.col("editShiftMs")].getFloat ==
      0.0
    doAssert r[plain.col("drawnPickMs")].getFloat == 53.0 and
      r[plain.col("drawnModelMs")].getFloat == 51.0, "the drawn pick is not the plot's: " & $r
    doAssert r[plain.col("pickMs")].getFloat == 50.0, "the file time is unchanged"

  block skippedTraces:
    var b = handMade()
    b.skipped = newSeq[SkipReason](6)
    b.skipped[2] = srKilled # file trace 4 is row 2, the one with no pick
    b.skipped[3] = srInterval
    b.pickMs[3] = NaN
    b.skipped[4] = srUnreadable # row 4 has a pick: a reason is for a trace that has none
    let t = b.table()
    let rows = t.rowsOf
    doAssert %"killed" in rows[2][t.col("flags")].elems and
      "killed" in rows[2][t.col("why")].getStr and %"faint" notin rows[2][t.col("flags")].elems
    doAssert "sample interval" in rows[3][t.col("why")].getStr
    doAssert "no pick" notin rows[4][t.col("why")].getStr and rows[4][t.col("why")].kind == JNull,
      "a trace that has a pick is not skipped: " & $rows[4]
    let s = t["summary"]
    doAssert s["unpicked"].getInt == 0, "a killed trace is not unpicked"
    doAssert s["skipped"]["killed"].getInt == 1 and s["skipped"]["otherInterval"].getInt == 1 and
      s["skipped"]["unreadable"].getInt == 0 and s["skippedTotal"].getInt == 2, $s["skipped"]
    doAssert s["picked"].getInt + s["unpicked"].getInt + s["skippedTotal"].getInt ==
      s["traces"].getInt
    doAssert b.table("skipped")["total"].getInt == 2 and b.table("unpicked")["total"].getInt == 0
    doAssert handMade().table("unpicked")["total"].getInt == 1

  block guideRevisionAndNames:
    var b = handMade()
    doAssert b.table()["picksGuided"].getStr == "by this model"
    b.guided = gdMaking
    let g = b.table()
    doAssert "another model" in g["picksGuided"].getStr and g["guideNote"].getStr.len > 0 and
      g["notes"].len > 0, "the guide of the picks is said"
    let base = handMade()
    let rev = base.table()["revision"].getInt
    doAssert base.table(page = Page(offset: 3, limit: 2))["revision"].getInt == rev,
      "a page does not change the revision"
    var other = base
    other.modelMs[0] = 11.0
    doAssert other.table()["revision"].getInt != rev, "the revision did not change with the model"
    var swapped = context()
    swapped.positions = @[1, 0, 2, 3, -1, 5]
    doAssert base.table(ctx = swapped)["revision"].getInt != rev,
      "the revision did not change with the positions"
    var shifted = base
    shifted.shiftMs = @[1.0, 0, 0, 0, 0, 0]
    doAssert shifted.table()["revision"].getInt != rev

  block picksPaging:
    let b = handMade()
    let two = b.table(page = Page(offset: 0, limit: 2))
    doAssert two["returned"].getInt == 2 and two["total"].getInt == 6 and
      two["next"].getInt == 2, "returned " & $two["returned"]
    let last = b.table(page = Page(offset: 4, limit: 5))
    doAssert last["returned"].getInt == 2 and last["next"].kind == JNull
    let past = b.table(page = Page(offset: 40, limit: 5))
    doAssert past["returned"].getInt == 0 and past["total"].getInt == 6 and
      "past the last row" in $past["notes"] and past["next"].kind == JNull,
      "an empty page says why and has no next: " & $past["notes"]
    let none = b.table(page = Page(offset: 0, limit: 0))
    doAssert none["returned"].getInt == 0 and "named" in $none["notes"] and
      none["next"].kind == JNull
    doAssert none["summary"]["picked"].getInt == 5, "the summary needs no rows"
    for (only, want) in [("picked", 5), ("unpicked", 1), ("offModel", 1), ("offNeighbours", 1),
        ("flagged", 2), ("all", 6)]:
      let t = b.table(only)
      doAssert t["total"].getInt == want and t.rowsOf.len == want, only & ": " & $t["total"]
    var far = b # a far-off trace is off the model too
    far.rule.farOff[0] = true
    far.flagged[0] = true
    far.rule.nFarOff = 1
    doAssert far.table("offModel")["total"].getInt == 2,
      "the off-model filter missed the far-off trace"
    doAssert far.table()["summary"]["offModelRows"].getInt == 2

  block flaggedStationsPaging:
    # 2,500 flagged lines in three files (the last has none), among the report's other words
    var report = JoinReport(serial: 7, words: @["a summary line"])
    for (path, n) in [("/a/one.s", 1200), ("/b/two.r", 1300), ("/c/none.s", 0)]:
      report.words.add "heading of " & path
      let first = report.words.len
      for i in 0 ..< n: report.words.add path & " " & $i
      report.flaggedStationRanges.add FlaggedStationRange(path: path,
        rows: first ..< report.words.len)
    proc ask(offset, limit: int): JsonNode =
      flaggedStationsPart(report, Page(offset: offset, limit: limit))
    proc row(path: string; i: int): JsonNode = %*{"path": path, "words": path & " " & $i}
    let overview = ask(0, 0)
    doAssert overview["rows"].len == 0 and overview["total"] == %2500 and
      overview["revision"] == %7 and overview["next"].kind == JNull, $overview
    doAssert overview["files"] == %*[{"path": "/a/one.s", "rows": 1200},
      {"path": "/b/two.r", "rows": 1300}, {"path": "/c/none.s", "rows": 0}], $overview["files"]
    doAssert "named in `parts`" in overview["notes"][0].getStr, $overview["notes"]
    let usual = ask(0, DefaultRows)
    doAssert usual["rows"].len == 200 and usual["next"] == %200 and usual["notes"].len == 0 and
      usual["rows"][199] == row("/a/one.s", 199), $usual["next"]
    let across = ask(1199, 3)
    doAssert across["rows"] == %*[row("/a/one.s", 1199), row("/b/two.r", 0),
      row("/b/two.r", 1)] and across["next"] == %1202, $across["rows"]
    let last = ask(2400, DefaultRows)
    doAssert last["rows"].len == 100 and last["next"].kind == JNull and
      last["rows"][99] == row("/b/two.r", 1299), $last["next"]
    let past = ask(int.high, DefaultRows)
    doAssert past["rows"].len == 0 and "past the last row" in past["notes"][0].getStr, $past
    let none = flaggedStationsPart(JoinReport(), Page(offset: 0, limit: DefaultRows))
    doAssert none["total"] == %0 and "no station is flagged" in none["notes"][0].getStr, $none

  block picksSentences:
    var b = handMade()
    b.state = bkComputing
    let computing = b.table()
    doAssert not computing["available"].getBool and "being made" in computing["why"].getStr
    doAssert not computing.hasKey("rows")
    b.state = bkFailed
    b.why = "no samples"
    doAssert "no samples" in b.table()["why"].getStr
    b = handMade()
    b.modelled = 0 # no model: a pick list is still true, a judgement is not
    let plain = b.table()
    doAssert plain["available"].getBool and not plain["hasModel"].getBool and
      plain["notes"].len > 0
    let judged = b.table("offModel")
    doAssert not judged["available"].getBool and "no trace can be off the model" in
      judged["why"].getStr, "no model must not look like a clean record"

  block geometryRows:
    let keys = keysOf(8)
    var facts = PositionFacts(checked: true, tolerance: 5.0, unit: "metres", judged: 6)
    facts.distance = @[0.0, 1.0, NaN, 9.0, 2.0, NaN, 0.5, 30.0]
    var dead = keys
    dead[1].status = tsDead
    dead[2].rcvX = 0 # no position at all
    dead[2].rcvY = 0
    dead[5].offset = NaN
    let ctx = GeometryContext(file: RecordFile(id: 1, firstTrace: 500), lengths: true,
      coordinateUnit: "metres", offsetUnit: "metres", positions: @[0, 1, 2, 3, 4, 5, 6, -1])
    let t = geometryTable(dead, 0 .. 7, ctx, facts, "", page)
    doAssert t["available"].getBool and t["total"].getInt == 8
    let (cTrace, cStatus, cOff, cBetween, cErr, cOver, cWhy) = (t.col("trace"),
      t.col("status"), t.col("offset"), t.col("offsetFromPositions"), t.col("positionError"),
      t.col("exceedsTolerance"), t.col("why"))
    let rows = t.rowsOf
    doAssert rows[3][cTrace].getInt == 503 and rows[3][cErr].getFloat == 9.0 and
      rows[3][cOver].getBool
    doAssert rows[4][cOver].kind == JBool and not rows[4][cOver].getBool
    doAssert rows[1][cStatus].getStr == "dead"
    doAssert rows[2][cErr].kind == JNull and rows[2][cOver].kind == JNull
    doAssert rows[2][cBetween].kind == JNull and "no receiver position" in rows[2][cWhy].getStr
    doAssert rows[5][cOff].kind == JNull and "no offset in the headers" in rows[5][cWhy].getStr
    doAssert rows[4][cBetween].getFloat == 200.0 and rows[4][cOff].getFloat == 200.0
    doAssert rows[7][t.col("position")].kind == JNull
    let s = t["summary"]
    doAssert s["traces"].getInt == 8 and s["dead"].getInt == 1 and s["live"].getInt == 7 and
      s["positionsJudged"].getInt == 6 and s["positionErrors"].getInt == 6 and
      s["positionDisagrees"].getInt == 2 and
      s["positionErrorMax"].getFloat == 30.0 and s["withReceiverPosition"].getInt == 7
    doAssert geometryTable(dead, 0 .. 7, ctx, facts, "disagree", page)["total"].getInt == 2
    doAssert geometryTable(dead, 0 .. 7, ctx, facts, "noPosition", page)["total"].getInt == 1
    doAssert geometryTable(dead, 0 .. 7, ctx, facts, "notJudged", page)["total"].getInt == 2
    var angles = ctx
    angles.lengths = false
    doAssert geometryTable(dead, 0 .. 7, angles, facts, "", page).rowsOf[4][cBetween].kind ==
      JNull, "angles are no lengths"
    let rev = t["revision"].getInt
    dead[3].rcvX += 1.0
    doAssert geometryTable(dead, 0 .. 7, ctx, facts, "", page)["revision"].getInt != rev
    dead[3].rcvX -= 1.0
    for change in 0 .. 3: # the stations, their indices, and the panel's order
      var keys2 = dead
      var ctx2 = ctx
      case change
      of 0: keys2[2].srcLine += 1
      of 1: keys2[2].rcvLine += 1
      of 2: keys2[2].srcIndex += 1
      else: ctx2.positions = @[1, 0, 2, 3, 4, 5, 6, -1]
      doAssert geometryTable(keys2, 0 .. 7, ctx2, facts, "", page)["revision"].getInt != rev,
        "the revision did not change with change " & $change
    # no survey: rows from the headers, the check said not to have run
    let bare = PositionFacts(why: "no survey is imported")
    let nosurvey = geometryTable(dead, 0 .. 7, ctx, bare, "", page)
    doAssert nosurvey["available"].getBool and not nosurvey["positionCheck"]["done"].getBool and
      nosurvey["positionCheck"]["why"].getStr == "no survey is imported"
    doAssert nosurvey.rowsOf[0][cErr].kind == JNull
    let refused = geometryTable(dead, 0 .. 7, ctx, bare, "disagree", page)
    doAssert not refused["available"].getBool and refused["why"].getStr ==
      "no survey is imported", "a filter on a check that did not run is no empty table"
    doAssert not geometryTable(dead, 0 .. -1, ctx, bare, "", page)["available"].getBool
    let paged = geometryTable(dead, 0 .. 7, ctx, facts, "", Page(offset: 6, limit: 5))
    doAssert paged["returned"].getInt == 2 and paged["total"].getInt == 8 and
      paged["next"].kind == JNull

  block theStripsPixels:
    # a view of positions 0 .. 100 over time 0 .. 1000 ms in a plot of 400 x 300 pixels at
    # (50, 20): traces across, time down, then turned
    let view = Viewport(traces: Span(lo: -0.5, hi: 99.5), timeMs: Span(lo: 0, hi: 1000),
      columns: 400, rows: 300)
    let plot = Rect(pos: Vec2(x: 50, y: 20), size: Vec2(x: 400, y: 300))
    let ask = StripAsk(firstPos: 10, lastPos: 19, loMs: 200, hiMs: 400)
    var r = stripRect(view, turnOf(orTimeDown), plot, ask)
    doAssert (r.x, r.w) == (50 + 40, 40) and (r.y, r.h) == (20 + 60, 60), $r
    # time across: time along x, the traces down
    let turned = turnOf(orTimeAcross)
    var across = view
    across.columns = 300
    across.rows = 400
    let plot2 = Rect(pos: Vec2(x: 50, y: 20), size: Vec2(x: 400, y: 300))
    r = stripRect(across, turned, plot2, ask)
    doAssert r.w > 0 and r.h > 0 and r.x >= 50 and r.y >= 20 and r.x + r.w <= 450 and
      r.y + r.h <= 320, $r
    doAssert (r.x, r.w) == (50 + 80, 80), "the strip's pixels are not the picks': " & $r
    # outside the view, and partly outside (kept within the plot)
    doAssert stripRect(view, turnOf(orTimeDown), plot, StripAsk(firstPos: 200, lastPos: 210,
      loMs: 200, hiMs: 400)).isEmpty
    r = stripRect(view, turnOf(orTimeDown), plot, StripAsk(firstPos: 90, lastPos: 120,
      loMs: -100, hiMs: 100))
    doAssert r.x + r.w == 450 and r.y == 20 and r.h == 30, $r

  block throughTheTool:
    let list = parseJson(toolList())
    var stateTool, shot: JsonNode
    for t in list["tools"]:
      if t["name"].getStr == "state": stateTool = t
      if t["name"].getStr == "screenshot": shot = t
    let parts = stateTool["inputSchema"]["properties"]["parts"]["items"]["enum"]
    doAssert %"picks" in parts and %"geometry" in parts and %"reopenOptions" in parts,
      "the parts are offered"
    for key in ["panel", "offset", "rows", "only"]:
      doAssert stateTool["inputSchema"]["properties"].hasKey(key), key
    doAssert stateTool["inputSchema"]["properties"]["rows"]["maximum"].getInt == MaxRows
    doAssert shot["inputSchema"]["properties"].hasKey("strip")
    withFixtures fx:
      var st = initAppState()
      # nothing shown: a sentence for each
      var a = st.stateReport(Frontend(), """{"parts":["picks","geometry"]}""").body
      for part in ["picks", "geometry"]:
        doAssert not a[part]["available"].getBool and "no record is shown" in
          a[part]["why"].getStr, $a[part]
      doAssert a{"picks", "marks", "whyNot"}.getStr == "no record is shown",
        "stored marks did not say the panel had no record"
      let missingPanel = st.stateReport(Frontend(), """{"parts":["picks"],"panel":50}""").body
      doAssert missingPanel{"picks", "marks", "whyNot"}.getStr == "there is no such panel",
        "stored marks did not say the panel was missing"
      let path = fx.customShot("shot.sgy", Traces, proc (i: int; k: var TraceKeys): float64 =
        if i == 7: k.status = tsAuxiliary
        arrivalMs(offsetOf(i)) + (if i == PlantedTrace: PlantedMs else: 0.0))
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and
        st.jobs.active.len == 0)
      a = st.stateReport(Frontend(), """{"parts":["picks"]}""").body
      doAssert "overlay is off" in a["picks"]["why"].getStr, $a["picks"]
      doAssert a{"picks", "marks", "state"}.getStr == "whyNot" and
        "overlay is off" in a{"picks", "marks", "whyNot"}.getStr,
        "marks did not say why they are unavailable with the overlay off"
      let examples = FirstBreakGuide.split("```json")
      doAssert examples.len == 6
      let calls = examples[1..^1].mapIt(parseJson(it.split("```", 1)[0]))
      doAssert calls.mapIt(it["name"].getStr) ==
        @["state", "command", "wait", "state", "screenshot"]
      let fe = Frontend()
      st.apply Command(kind: ckAuxWindow, onScreen: true)
      st.useLiveAgentLevel(alLook)
      let initial = st.stateReport(fe, $calls[0]["arguments"]).body
      doAssert initial["agent"]["level"].getStr == "look"
      let selected = initial["panels"].elems.filterIt(it["role"].getStr == "aux")[0]
      doAssert selected["file"]["path"].getStr == path
      var panel = selected
      if "whose `role` is `seismic`" in examples[0]:
        panel = initial["panels"].elems.filterIt(it["role"].getStr == "seismic" and
          it["file"]["id"] == selected["file"]["id"] and it["gather"] == selected["gather"])[0]
      doAssert not panel["display"]["firstBreaks"].getBool
      calls[1]["arguments"]["panel"] = panel["id"]
      calls[3]["arguments"]["panel"] = panel["id"]
      calls[4]["arguments"]["strip"]["panel"] = panel["id"]
      var applied = false
      let display = $calls[1]["arguments"]
      let refused = st.runCommand(fe, display, applied)
      doAssert refused.isError and not applied and "needs change" in refused, refused
      st.useLiveAgentLevel(alChange)
      let since = getMonoTime()
      let enabled = st.runCommand(fe, display, applied)
      doAssert applied and not enabled.isError, enabled
      doAssert st.panel(MainPanel).layers[0].display.firstBreaks,
        "the guide did not turn on the overlay"
      doAssert not st.panels[st.auxIndex].layers[0].display.firstBreaks
      var seconds = 0.0
      doAssert waitArgs($calls[2]["arguments"], seconds) == ""
      let idle = st.settle(busy(st, fe).len == 0)
      let waitedReply = waited(idle, since, getMonoTime(), busy(st, fe)).body
      doAssert waitedReply["idle"].getBool, $waitedReply
      let k = st.findPanel(MainPanel)
      var b = st.shownBreaks(k)
      doAssert b.state == bkDone and b.hasModel
      let base = st.sessions[0].base
      st.useLiveAgentLevel(alLook)
      let flagged = st.stateReport(fe, $calls[3]["arguments"]).body["picks"]
      doAssert flagged["available"].getBool
      doAssert flagged["summary"]["flaggedTraces"].getInt == b.rule.nFlagged
      doAssert flagged["summary"]["limitMs"].getFloat == b.rule.limitMs
      doAssert flagged["total"].getInt == b.rule.nFlagged
      doAssert flagged["returned"].getInt == min(b.rule.nFlagged, 20)
      let traceCol = flagged.col("trace")
      let plantedId = base + PlantedTrace
      let planted = flagged.rowsOf.filterIt(it[traceCol].getInt == plantedId)
      doAssert planted.len == 1, "the guide's flagged rows missed the planted trace"
      doAssert planted[0][flagged.col("residualMs")].getFloat == b.differenceMs(PlantedTrace)
      var strip: StripAsk
      let guideFrontend = Frontend(shootStrip: proc (panel: PanelId; ask: StripAsk;
          breaks: FirstBreaks; region: var PixelRect): Shot =
        doAssert panel == MainPanel
        strip = ask
        region = PixelRect(w: 1, h: 1)
        Shot(pixels: newSeq[Rgba](1), width: 1, height: 1))
      let shotArgs = calls[4]["arguments"]
      var guidePicture: Picture
      let shotResult = st.stripShot(guideFrontend, $shotArgs, guidePicture)
      doAssert shotResult == "", shotResult
      doAssert "plot time" in guidePicture.target
      let drawn = planted[0][flagged.col("drawnPickMs")].getFloat
      doAssert strip.loMs <= drawn - 100.0 and strip.hiMs >= drawn + 100.0
      shotArgs["strip"]["traces"] = %*[plantedId, plantedId]
      let focused = st.stripShot(guideFrontend, $shotArgs, guidePicture)
      doAssert focused == "", focused
      doAssert strip.firstPos == strip.lastPos
      doAssert abs(strip.loMs - (drawn - 100.0)) < 1e-9
      doAssert abs(strip.hiMs - (drawn + 100.0)) < 1e-9
      block hiddenPickMarks:
        let shownDisplay = st.panel(MainPanel).layers[0].display
        var hiddenDisplay = shownDisplay
        hiddenDisplay.breakShowPicks = false
        st.apply Command(kind: ckDisplay, panel: MainPanel, display: hiddenDisplay)
        let latest = st.stateReport(fe, $calls[0]["arguments"]).body
        let displayNow = latest["panels"].elems.filterIt(it["id"] == panel["id"])[0]["display"]
        doAssert displayNow["firstBreaks"].getBool and
          not displayNow["breakShowPicks"].getBool
        let instructions = examples[^2].split("```", 1)[1]
        if "`display.breakShowPicks` is false" notin instructions or
            displayNow["breakShowPicks"].getBool:
          let hiddenShot = st.stripShot(guideFrontend, $shotArgs, guidePicture)
          doAssert hiddenShot == "", "the guide requested a strip with pick marks hidden: " &
            hiddenShot
        let hiddenTable = st.stateReport(fe, $calls[3]["arguments"]).body["picks"]
        doAssert hiddenTable == flagged, "hidden pick marks changed the picks table"
        st.apply Command(kind: ckDisplay, panel: MainPanel, display: shownDisplay)
      a = st.stateReport(Frontend(), """{"parts":["picks"],"rows":1000}""").body
      let p = a["picks"]
      doAssert p["available"].getBool and p["total"].getInt == Traces and
        p["returned"].getInt == Traces and p["file"]["firstTrace"].getInt == base
      for r in p.rowsOf:
        let t = r[p.col("trace")].getInt - base
        doAssert r[p.col("pickMs")].getFloat == b.pickOf(t)
        doAssert r[p.col("modelMs")].getFloat == b.modelOf(t)
        doAssert r[p.col("residualMs")].getFloat == b.differenceMs(t)
        doAssert r[p.col("offset")].getFloat == b.offsetAbs[t - b.first]
        doAssert r[p.col("position")].getInt == st.panels[k].shown.find(t)
      doAssert p["summary"]["flaggedTraces"].getInt == b.rule.nFlagged
      doAssert base + PlantedTrace in p.rowsOf.mapIt(it[0].getInt) and
        p["summary"]["offModelTraces"].getInt + p["summary"]["farOffModelTraces"].getInt >= 1
      let off = st.stateReport(Frontend(),
        """{"parts":["picks"],"only":"offModel","rows":5}""").body["picks"]
      doAssert off["total"].getInt == p["summary"]["offModelRows"].getInt and
        off.rowsOf.anyIt(it[0].getInt == base + PlantedTrace), "the planted trace is off"
      # the default answer has the summaries and no rows
      let all = st.stateReport(Frontend(), "{}").body
      doAssert all["picks"]["returned"].getInt == 0 and all["picks"]["next"].kind == JNull and
        all["picks"]["summary"]["picked"].getInt == p["summary"]["picked"].getInt
      let g = st.stateReport(Frontend(), """{"parts":["geometry"],"rows":10}""").body["geometry"]
      doAssert g["available"].getBool and g["total"].getInt == Traces and g["returned"].getInt == 10
      doAssert not g["positionCheck"]["done"].getBool and
        g["positionCheck"]["why"].getStr.len > 0, $g["positionCheck"]
      let keys = st.sessions[0].filePtr[].index.keys
      doAssert g.rowsOf[3][g.col("offset")].getFloat == keys[3].offset
      doAssert g.rowsOf[3][g.col("trace")].getInt == base + 3
      # refused
      for bad in ["""{"parts":["picks"],"only":"disagree"}""", """{"parts":["picks"],"rows":0}""",
          """{"parts":["picks"],"rows":5000}""", """{"only":"x"}""",
          """{"parts":["picks"],"offset":-1}""", """{"panel":0}""", """{"only":"offModel"}""",
          """{"parts":["flaggedStations"],"rows":2001}"""]:
        doAssert st.stateReport(Frontend(), bad).isError, bad
      # a time shift edit on trace 10 moves the drawn pick, not the file time; a kill on
      # trace 5 is no picker failure
      let rev = p["revision"].getInt
      st.apply Command(kind: ckTimeShift, panel: MainPanel, edited: @[base + 10], on: true,
        ms: 8.0)
      doAssert st.settle(st.jobs.active.len == 0)
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, on: true,
        edited: @[base + 5])
      doAssert st.settle(st.jobs.active.len == 0)
      b = st.shownBreaks(k)
      let after = st.stateReport(Frontend(), """{"parts":["picks"],"rows":1000}""").body["picks"]
      let r10 = after.rowsOf[10 - b.first]
      let shift = displayShiftMs(st.editsOf(k), 10, st.panels[k].layout.dtMs, false)
      doAssert shift != 0.0 and r10[after.col("editShiftMs")].getFloat == shift
      doAssert r10[after.col("drawnPickMs")].getFloat == r10[after.col("pickMs")].getFloat +
        r10[after.col("alignMs")].getFloat + shift, "the drawn pick is not the plot's"
      doAssert r10[after.col("pickMs")].getFloat == b.pickOf(10), "file time is unchanged"
      doAssert after["revision"].getInt != rev, "the revision did not change with the edit"
      let r5 = after.rowsOf[5 - b.first]
      doAssert %"killed" in r5[after.col("flags")].elems, $r5
      doAssert after["summary"]["skipped"]["killed"].getInt == 1 and
        after["summary"]["unpicked"].getInt == p["summary"]["unpicked"].getInt,
        "a killed trace is not unpicked: " & $after["summary"]
      # the strip names the traces it holds, in the plot's order, under a sort
      let fake = Frontend(shootStrip: proc (panel: PanelId; ask: StripAsk;
          breaks: FirstBreaks; region: var PixelRect): Shot =
        region = PixelRect(x: 1, y: 2, w: 3, h: 3)
        Shot(pixels: newSeq[Rgba](9), width: 3, height: 3))
      st.apply Command(kind: ckView, panel: MainPanel, view: Viewport(
        traces: Span(lo: -0.5, hi: float64(Traces) - 0.5), timeMs: Span(lo: 0, hi: 998),
        columns: 640, rows: 1000))
      st.apply Command(kind: ckSort, panel: MainPanel,
        order: @[SortKey(field: hfChannel, descending: true)])
      doAssert st.settle(busy(st, Frontend()).len == 0), $busy(st, Frontend())
      doAssert st.panels[k].shown[0] == Traces - 1, $st.panels[k].shown[0 .. 3]
      var picture: Picture
      let said = st.stripShot(fake, "{\"strip\":{\"traces\":[" & $(base + 10) & "," & $(base + 12) &
        "]}}", picture)
      doAssert said == "", said
      doAssert " " & $(base + 12) & " " & $(base + 11) & " " & $(base + 10) & ";" in
          picture.target or
        "ids " & $(base + 12) & " " & $(base + 11) & " " & $(base + 10) & ";" in picture.target,
        picture.target
      doAssert "plot time" in picture.target
      # a job that has the file to itself, queued or running (a join's step changes the
      # keys on its thread): no keys are read
      var release: Atomic[bool]
      let holder = st.jobs.submit(JobSpec(title: "Hold the file", lane: jlInteractive,
        exclusive: @[path]), proc (ctx: JobContext) {.gcsafe.} =
        while not release.load: sleep 5)
      doAssert st.jobs.info(holder).get.state in {jsQueued, jsRunning}
      for part in ["picks", "geometry"]:
        let busy = st.stateReport(Frontend(), """{"parts":["""" & part & """"]}""").body[part]
        doAssert not busy["available"].getBool and "has the file to itself" in busy["why"].getStr,
          $busy
      release.store true
      st.apply Command(kind: ckCancelJob, job: holder)
      doAssert st.settle(st.jobs.active.len == 0)
      doAssert st.stateReport(Frontend(), """{"parts":["geometry"]}""").body["geometry"][
        "available"].getBool
      st.shutdown()

  block pickedAuxiliaryAndSkippedThroughThePicker:
    # the real picker: an auxiliary trace is picked, a killed trace and one of another sample
    # interval are left out and say why, and every trace is picked, unpicked or skipped
    withFixtures fx:
      var st = initAppState()
      let path = fx.customShot("auxiliary.sgy", Traces, proc (i: int; k: var TraceKeys): float64 =
        if i == 7: k.status = tsAuxiliary
        if i == 9: k.intervalUs = 4000.0
        if i == 11: NaN else: arrivalMs(offsetOf(i)))
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and
        st.jobs.active.len == 0)
      var d = st.panel(MainPanel).layers[0].display
      d.firstBreaks = true
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
      doAssert st.settle(st.jobs.active.len == 0)
      let base = st.sessions[0].base
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, on: true,
        edited: @[base + 5])
      doAssert st.settle(st.jobs.active.len == 0)
      let k = st.findPanel(MainPanel)
      let b = st.shownBreaks(k)
      doAssert b.state == bkDone and b.skipped.len == Traces
      let t = st.stateReport(Frontend(), """{"parts":["picks"],"rows":100}""").body["picks"]
      let (cPick, cWhy, cFlags) = (t.col("pickMs"), t.col("why"), t.col("flags"))
      doAssert t.rowsOf[7][cPick].kind == JFloat, "the auxiliary trace is picked: " & $t.rowsOf[7]
      doAssert t.rowsOf[7][cWhy].kind == JNull and %"killed" notin t.rowsOf[7][cFlags].elems
      doAssert b.skipped[5] == srKilled and %"killed" in t.rowsOf[5][cFlags].elems
      doAssert t.rowsOf[9][cPick].kind == JNull and "sample interval" in t.rowsOf[9][cWhy].getStr
      let s = t["summary"]
      doAssert s["skipped"]["killed"].getInt == 1 and s["skipped"]["otherInterval"].getInt == 1
      doAssert s["picked"].getInt + s["unpicked"].getInt + s["skippedTotal"].getInt ==
        s["traces"].getInt, "picked, unpicked and skipped do not add up: " & $s
      let examples = FirstBreakGuide.split("```json")
      let instructions = examples[3].split("```", 1)[1]
      let args = parseJson(examples[4].split("```", 1)[0])["arguments"]
      for (filter, reasons, message) in [
          ("skipped", @[(base + 5, "killed"), (base + 9, "sample interval")],
            "the guide's skipped query missed the excluded traces"),
          ("unpicked", @[(base + 11, "picker found no break")],
            "the guide's unpicked query missed the missing pick")]:
        if ("`only: \"" & filter & "\"`") in instructions:
          args["only"] = %filter
        else:
          args["only"] = %"flagged"
        let explained = st.stateReport(Frontend(), $args).body["picks"]
        doAssert explained["available"].getBool, $explained
        let (trace, why) = (explained.col("trace"), explained.col("why"))
        for (id, reason) in reasons:
          doAssert explained.rowsOf.anyIt(it[trace].getInt == id and
            reason in it[why].getStr), message
      st.shutdown()

  block geometryOffsetUnitAfterAJoinThatReplaced:
    withFixtures fx:
      var st = initAppState()
      let path = fx.surveySegy()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      let sps = fx.surveySps()
      let before = st.joinReport.serial
      st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id,
        joinFiles: @[JoinFile(path: sps.s, kind: jkSps), JoinFile(path: sps.r, kind: jkSps),
        JoinFile(path: sps.x, kind: jkSps)], joinUnits: JoinUnits(survey: suFeet, file: suMetres),
        joinOptions: JoinOptions(coordinates: hcReplace))
      doAssert st.settle(st.joinReport.serial > before and st.jobs.active.len == 0)
      doAssert st.joinReport.outcome == joJoined and st.joins[0].plan.replace
      let g = st.stateReport(Frontend(), """{"parts":["geometry"],"rows":1}""").body["geometry"]
      doAssert g["unit"]["offset"].getStr == $suFeet,
        "the join's offsets are in the survey's unit: " & $g["unit"] & " " & $st.joins[0].units
      doAssert "survey" in g["positionsFrom"].getStr
      # another filter on, the position filter not: the check ran for its own filter, and the
      # positions were not asked for; the answer says when the check runs, not "not asked"
      var cfg = st.settings
      cfg.map.filters = {mfNoisy}
      st.apply Command(kind: ckSettings, settings: cfg)
      doAssert st.settle(st.jobs.active.len == 0 and st.recordQc.geometry.ready)
      let why = st.stateReport(Frontend(), """{"parts":["geometry"],"rows":1}""").body[
        "geometry"]["positionCheck"]["why"].getStr
      doAssert "runs while the map shows its filter" in why and "not asked" notin why, why
      st.shutdown()

  block theReceiverPositionGuide:
    # a shot of the survey whose channel 12 has its header receiver 30 m east of its station,
    # read by the guide's own calls
    doAssert "`positionCheck.done` is true only while" in ReceiverGuide,
      "the guide does not read that done is only while the filter is on"
    let examples = ReceiverGuide.split("```json")
    let calls = examples[1..^1].mapIt(parseJson(it.split("```", 1)[0]))
    doAssert calls.mapIt(it["name"].getStr) ==
      @["state", "state", "state", "command", "wait", "state", "headers"]
    let (panels, one, map, turnOn, wait, disagree, headers) =
      (calls[0], calls[1], calls[2], calls[3], calls[4], calls[5], calls[6])
    withFixtures fx:
      var st = initAppState(indexCache = fx.dir / "cache")
      defer: st.shutdown()
      let fe = Frontend()
      st.apply Command(kind: ckShowFile, panel: MainPanel,
        path: fx.surveyShotSegy("shot.sgy", movedReceiver = 11))
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      proc ask(st: var AppState; call: JsonNode): JsonNode =
        st.stateReport(Frontend(), $call["arguments"]).body
      proc settleFilter(st: var AppState) =
        var seconds = 0.0
        doAssert waitArgs($wait["arguments"], seconds) == ""
        doAssert st.settle(busy(st, Frontend()).len == 0), $busy(st, Frontend())
      # joined, another filter on and this one off, at look: no result, the reason, and
      # the command is refused
      var cfg = st.settings
      cfg.map.filters = {mfNoisy}
      st.apply Command(kind: ckSettings, settings: cfg)
      let sps = fx.surveySps()
      let before = st.joinReport.serial
      st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id,
        joinFiles: @[JoinFile(path: sps.s, kind: jkSps), JoinFile(path: sps.r, kind: jkSps),
        JoinFile(path: sps.x, kind: jkSps)], joinUnits: JoinUnits(survey: suMetres),
        joinOptions: JoinOptions(coordinates: hcReplace))
      doAssert st.settle(st.joinReport.serial > before and st.jobs.active.len == 0)
      st.settleFilter()
      st.useLiveAgentLevel(alLook)
      let first = st.ask(panels)
      doAssert first["agent"]["level"].getStr == "look"
      doAssert first["panels"].elems.anyIt(it["role"].getStr == "seismic" and
        it["id"] == one["arguments"]["panel"])
      var g = st.ask(one)["geometry"]
      doAssert g["available"].getBool and not g["positionCheck"]["done"].getBool
      doAssert $mfPositionOff in g["positionCheck"]["why"].getStr, $g["positionCheck"]
      doAssert not st.ask(map)["map"]["filters"].hasKey($mfPositionOff)
      var applied = false
      let refused = st.runCommand(fe, $turnOn["arguments"], applied)
      doAssert not applied and refused.isError and "needs keep" in refused, refused
      # at keep, turned on as the guide says: the other filter stays on
      st.useLiveAgentLevel(alKeep)
      var enabled = %toSeq(st.ask(map)["map"]["filters"].keys)
      for name in turnOn["arguments"]["mapFilters"]: enabled.add name
      var update = turnOn["arguments"].copy
      update["mapFilters"] = enabled
      doAssert not st.runCommand(fe, $update, applied).isError and applied
      doAssert st.settings.map.filters == {mfNoisy, mfPositionOff}
      st.settleFilter()
      st.useLiveAgentLevel(alLook) # reading needs no more
      g = st.ask(one)["geometry"]
      doAssert g["positionCheck"]["done"].getBool, $g["positionCheck"]
      let off = st.ask(disagree)["geometry"]
      for name in ["positionCheck.done", "positionCheck.why", "positionCheck.tolerance",
          "summary.positionsJudged", "summary.positionDisagrees", "unit.positionError"]:
        let path = name.split('.')
        doAssert "`" & name & "`" in ReceiverGuide and off{path[0], path[1]} != nil, name
      doAssert off["summary"]["positionsJudged"].getInt > 1 and
        off["summary"]["positionDisagrees"].getInt == 1 and off["total"].getInt == 1,
        "the guide's query did not give the disagreement alone: " & $off["summary"]
      doAssert off["unit"]["positionError"].getStr == $suMetres, $off["unit"]
      doAssert off["positionCheck"]["tolerance"].getFloat == 5.0
      let row = off.rowsOf[0]
      doAssert abs(row[off.col("positionError")].getFloat - 30.0) < 1e-6
      for name in ["rcvLine", "rcvPoint", "rcvIndex"]:
        doAssert row[off.col(name)].kind != JNull, name & ": " & $row
      let id = row[off.col("trace")].getInt
      doAssert id == st.sessions[0].base + 11
      headers["arguments"]["trace"] = %id
      var call = st.askTraceHeaders($headers["arguments"])
      doAssert st.settle(st.headersAnswer(call))
      let read = call.answer.body
      # the file's own receiver X, 30 m east of the survey's in `keys`
      doAssert read["trace"].getInt == id
      proc stored(name: string): float =
        parseFloat(read["headers"].elems.filterIt(it["field"].getStr == name)[0]["value"].getStr)
      for name in ["groupX", "groupY", "coordinateScalar"]:
        doAssert "`" & name & "`" in ReceiverGuide, name
      doAssert abs(stored("groupX") / -stored("coordinateScalar") -
        read["keys"]["rcvX"].getFloat - 30.0) < 1e-6, "the header is not 30 m east of the survey"

    block withoutASurvey:
      withFixtures fx:
        # no survey: with the filter on the check still cannot run, and says why in place of rows
        var st = initAppState()
        defer: st.shutdown()
        st.apply Command(kind: ckShowFile, panel: MainPanel,
          path: fx.surveyShotSegy("alone.sgy"))
        doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
        var applied = false
        doAssert not st.runCommand(Frontend(), $turnOn["arguments"], applied).isError and applied
        doAssert st.settle(busy(st, Frontend()).len == 0)
        let g = st.stateReport(Frontend(), $one["arguments"]).body["geometry"]
        doAssert not g["positionCheck"]["done"].getBool and
          "no survey is imported" in g["positionCheck"]["why"].getStr, $g["positionCheck"]
        let none = st.stateReport(Frontend(), $disagree["arguments"]).body["geometry"]
        doAssert not none["available"].getBool and none["why"] == g["positionCheck"]["why"], $none

  block aMoveClearsAndTheFilterOffDoesNotReportIt:
    # joined shot, channel 12's header 30 m east. A station move to that header clears the
    # disagreement (0). Turning the position filter off while noisy stays on reruns the record
    # check without today's moves: the state must not report that rerun as the check, and the
    # check itself must give no result (its summary, `map.geometry` and the Headers column
    # read that summary), also with no filter and only the template box on. Back on, the
    # result has the move, from the headers kept: the file is gone by then.
    # Seen to fail with the record job handing the check the kept headers with the filter off
    # (positionOff 1), for the last part with it dropping them with the filter on, and with
    # `map.geometry` giving its counts when the check did not judge.
    withFixtures fx:
      var st = initAppState(indexCache = fx.dir / "cache")
      defer: st.shutdown()
      st.apply Command(kind: ckShowFile, panel: MainPanel,
        path: fx.surveyShotSegy("moved.sgy", movedReceiver = 11))
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      var cfg = st.settings
      cfg.map.filters = {mfNoisy, mfPositionOff}
      st.apply Command(kind: ckSettings, settings: cfg)
      let sps = fx.surveySps()
      let before = st.joinReport.serial
      st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id,
        joinFiles: @[JoinFile(path: sps.s, kind: jkSps), JoinFile(path: sps.r, kind: jkSps),
        JoinFile(path: sps.x, kind: jkSps)], joinUnits: JoinUnits(survey: suMetres),
        joinOptions: JoinOptions(coordinates: hcReplace))
      doAssert st.settle(st.joinReport.serial > before and st.jobs.active.len == 0 and
        st.recordQc.geometry.ready)
      proc geometry(only: string): JsonNode =
        var args = %*{"parts": ["geometry"], "panel": 1, "rows": 20}
        if only.len > 0: args["only"] = %only
        st.stateReport(Frontend(), $args).body["geometry"]
      var g = geometry("")
      doAssert g["positionCheck"]["done"].getBool and
        g["summary"]["positionDisagrees"].getInt == 1, $g["summary"]
      st.apply Command(kind: ckStationMove, moveLine: RcvLine,
        movePoint: FirstRcvPoint + 11, moveIndex: 0, moveX: rcvX(12) + 30.0, moveY: OriginY)
      let view = TableView(fields: @[PositionErrorColumn], scope: tsRecord, rows: 0 ..< 24)
      st.apply Command(kind: ckInspect, inspect: {ipTable}, table: view)
      doAssert st.settle(st.jobs.active.len == 0 and st.recordQc.geometry.movedAgree == 1),
        "the move did not clear the station: " & $st.recordQc.geometry
      g = geometry("disagree")
      doAssert g["available"].getBool and g["positionCheck"]["done"].getBool and
        g["summary"]["positionDisagrees"].getInt == 0 and g["total"].getInt == 0,
        "the move did not clear the reported disagreement: " & $g["summary"]
      proc column(): seq[float64] =
        ## the Headers table's position errors, once it has answered
        doAssert st.settle(st.jobs.active.len == 0 and not st.inspection.waiting and
          st.inspection.answer.table.view == view)
        for row in st.inspection.answer.table.values: result.add row[0]
      doAssert abs(column()[11]) < 1e-6, "the Headers column with the filter on: " & $column()
      const Counts = ["positionDisagrees", "receiversOff", "sourcesOff", "notInSurvey",
        "movedToAgree", "sharedShiftStations", "furtherOff"]
      let judged = st.stateReport(Frontend(), $(%*{"parts": ["map"]})).body["map"]["geometry"]
      for name in Counts:
        doAssert judged.hasKey(name), "no " & name & " with the filter on: " & $judged
        doAssert "`" & name & "`" in AgentControlDoc, name & " is not documented"
      doAssert judged["movedToAgree"].getInt == 1 and judged["positionDisagrees"].getInt == 0,
        $judged
      proc show(filters: set[MapFilter]; templateBox = false) =
        var cfg = st.settings
        (cfg.map.filters, cfg.map.templateBox) = (filters, templateBox)
        st.apply Command(kind: ckSettings, settings: cfg)
        doAssert st.settle(st.jobs.active.len == 0 and st.recordQc.geometry.ready)
      proc noResult(what: string) =
        let q = st.recordQc.geometry
        doAssert "runs while the map shows its filter" in q.positionWhy and
          q.positionOff == 0 and q.receiversOff == 0 and
          q.positionDistance.allIt(it.isNaN), what & ": the check judged: " & $q
        let c = column()
        doAssert c.len == 24 and c.allIt(it.isNaN), what & ": the Headers column: " & $c
      show({mfNoisy})
      noResult("noisy only")
      let map = st.stateReport(Frontend(), $(%*{"parts": ["map"]})).body["map"]["geometry"]
      doAssert "runs while the map shows its filter" in map["positionNotJudged"].getStr, $map
      for name in Counts:
        doAssert not map.hasKey(name), "a count of a check that did not judge: " & $map
      g = geometry("")
      doAssert g["available"].getBool and not g["positionCheck"]["done"].getBool,
        "the check is reported done with the filter off: " & $g["positionCheck"] &
        " disagrees " & $g["summary"]["positionDisagrees"]
      doAssert g["summary"]["positionDisagrees"].getInt == 0, $g["summary"]
      let row = g.rowsOf[11]
      doAssert row[g.col("positionError")].kind == JNull, "positionError " &
        $row[g.col("positionError")]
      let off = geometry("disagree")
      doAssert not off["available"].getBool, "a disagreement the map does not mark: " & $off
      show({}, templateBox = true)
      noResult("the template box only")
      moveFile(fx.dir / "moved.sgy", fx.dir / "away.sgy")
      show({mfPositionOff})
      let again = st.recordQc.geometry
      doAssert again.positionWhy.len == 0 and again.positionOff == 0 and again.movedAgree == 1,
        "the filter on again: " & $again

  listParts()
  shotLogTable()
  flaggedShotRow()
  shotColumnsRows()
  projectSettings()
  newProjectCommands()
  projectOptionsNamed()
  crsOptionsNamed()
  projectCommandRows()
  updateRelationRow()
  earlierApplyWhy()
  projectCloseRow()
  heldCatalogs()
  storedBesideHeld()
  jobCountTables()
  medianSpreadParity()
  echo "tagenttables: ok"

when isMainModule:
  main()
