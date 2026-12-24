## Reading stored filter placement in panels left an excluded band-pass at after.
## Omitting archive, referenceOptions, generateOptions or sliceOptions fails the overview check.
## Omitting memoryOptions from the named-only list fails the overview check with "memoryOptions".
## Omitting shortcutsOptions from the named-only list fails the overview check.
## Omitting leapOptions from the named-only list fails the overview check with "leapOptions".
## Adding the joined suffix back to a Recorded layer mislabelled the map's header positions.
## Agent control without a window and without a socket:
##
## Saving fold sizes via settings left both obsolete keys in the file after an edit.
## Treating the agent's requested minimum like the Map box accepted a size below 1e-6.
## Seen to fail: with the refusal always saying "from 1e-6", "window refusal named the agent bound".
## Reading fold sizes from every option command raised FieldDefect on noise options.
##
## Seen to fail: with the Columns part omitted from the `state` tool description,
## "State does not describe the Columns options".
## Removing the folder Stop check for an active run leaves Stop available after cancellation.
## With the scan allowed to finish between the Stop check and cancellation, the cancel was refused.
## Removing the missing-page or held-read-error check fails the Trace quality Database read.
## Giving Run the old result location fails "Run must name the part that holds quality.run".
##
## - the protocol's framing and parsing, bounded: lines cut and limited,
##   JSON nested too deep refused before it is parsed (a comment, which
##   could hide brackets from the count, refused too), garbage, batches,
##   wrong ids and versions answered with JSON-RPC errors;
## - the handshake, `ping`, `tools/list`, unknown methods and tools;
## - the `command` tool's schema, made from `Command`: every kind offered is
##   there and described (from `core/state`'s doc comments) with the fields
##   it takes, and no refused kind is; every kind is decided on (offered,
##   or refused as writing a file or as a preference);
## - the tools answered from an `AppState`: bad commands are refused and
##   change nothing; a command changes the state (a file shown, a view, a
##   sort, a display given in part, a selection, a kill of the selected
##   trace); numbers no control gives (null, infinite, huge, negative) are
##   brought within core's bounds, and a header field or sort key given
##   twice is taken once; `state` and `headers` answer with what the state holds
##   (`state`'s `headers`: what the Headers window's reader read of the
##   traces an agent's `headers shown` and selection named); `busy`
##   (what `wait` waits for) empties once the picture is complete; the other
##   tools refuse bad arguments;
## - the program's folders and the map in `state`; the map's commands
##   (a layer hidden and shown again, a point selected with its traces, a
##   point hovered); a path relative to the program's folder;
## - screenshots: the frontend's pixels are scaled down (each pixel the mean
##   of those it covers) and encoded off the UI thread; a picture too large,
##   an encoder that fails or none is an error.
##
## Seen to fail: with the `options` of the `fileList` part left out of `state`, "the files part
## lists every option with its value"; with `prefill` not taking the panel's display, the check
## that a display given in part keeps the gain amount; with `kindOf` letting
## the kinds that write a file through, "export messages was not refused";
## with `nestingDepth` returning 0, the depth checks; with the docs read from
## the wrong block of `core/state`, "no description of \"paths\"".
## With the scaling taking each block's first pixel instead of its mean, the
## pictures check (a pixel of the scaled picture is not the grey). A plot
## squeezed to no pixels has "no room to draw" and `wait` settles (seen to
## fail as "not drawn yet" for the whole wait).
## With relative paths read against the working folder, "a path relative to
## the program's folder was not found"; with the field users read from a
## doc comment's first segment only, the check of `takes(ckHoverPoints)`;
## with `prefill` not defaulting `shown`, "\"shown\" did not default to
## true". With the display taken as given (`withGainDb` alone, not
## `bounded`), the numbers' check: the program ended, "NIF has no literal for
## nan" (AssertionDefect); with the header's fields and the sort's keys
## taken as given, "5001" fields and "@[(field: FFID ...), (field: FFID
## ...)]"; with `hasComment` not checked, "a comment hid 900 levels"; with
## `ckShowPoints` left out of `Offered`, "\"show points' record\" is not
## decided on". With `headersJson` listing none of the traces read, "the
## trace's header fields were not read: []". With the survey import's files
## not loaded onto the map, the map part's check after `join geometry` (no S
## file's sources). With a derived session's virtual key left in `path`,
## the correlate check finds `correlated\u0000` in a tool reply.
## Without the map filters command, "map filters failed at keep" names the missing
## kind. With its level lowered, "map filters door" catches admission at change.
## With the core refusal removed, "map filters core gate" catches a direct edit.
## Without the report options command, "report options failed at keep" names the missing kind.
## Lowering its level fails "report options door". Removing its core refusal fails
## "report options core gate". Dropping the required window check fails "report options window".
## Normalizing an omitted report folder changes a saved relative folder and fails
## "omitted report folder".
## With the map filter guide's command naming "killed" alone, "the guide's change did not
## keep the other filter".
## With a header-only file open, the reply and map must both say that enabled record filters are
## not checked because no record is shown. A signature record still says noise does not apply.
## With the old schema, the state tool still advertised a revision argument, and its `offset` and
## `rows` did not name the flagged stations.
## Table parts: without the refusal of `rows` and `offset` when no table part is named,
## "accepted {\"rows\":5}"; counting the parts of a call that names none, the same; without the
## refusal of an offset over two tables, "accepted" that call. With the shortcuts list left in
## every reply, "the overview lists the shortcuts". With the flagged stations given a page in the
## overview, or the picks and geometry, the overview passes its byte bound; so with the rules
## listed in the `project` part again. With the two list parts not table parts, "refused" a
## call that pages one. With a list part left out of the descriptions of `rows` and `offset`,
## "State does not say that ..."; out of the tool's description, "State does not describe".
## Without the remove-job annotation, cancel job advertised and decoded queuedOnly.
## Without the waiting removal check, remove job at Change removed shot-log saves and
## output writes with either queuedOnly value.
## Without the missing grids in the state reply, both the project and survey requests
## omit their names and download addresses.
## With no records store in the fixture, the survey import was refused and never reached
## the project's held set.
## Without the noise options command, "noise options failed at keep" names the missing kind.
## Lowering the tool's level fails "noise options door"; removing the core level check
## fails "noise options core gate". Applying despite a validation problem or dropping the
## positive bound accepts a negative radius; dropping the finite bound accepts infinity.
## Restoring the old settings file range drops a valid time; allowing zero accepts it.
## Reading the noise payload for a report command fails because that field is inaccessible.
## Without the noise options in the state report, "map state did not show the global noise options".
## With the old initialize instructions, the handshake lacks the write approval sentence.
## With export SPS left out of the instructions' list of writes, "the write-class kind
## export SPS is not named".
## With a shipped guide's name left out of the instructions, "the instructions lack the guide".
## With the how-to-work text taken out of `Instructions`, the handshake lacks the level, the
## order of work, the guides' names or the new-instance sentence.
## With the restart part as it was (a Messages trigger and a list of exceptions), the
## handshake lacks the restart sentence.
## With the immediate-reply claim restored, the handshake lacks the project Open instructions.
## With the logging claim restored, the handshake wording check failed.
## With the unqualified reconnect instruction restored, the handshake wording check failed.
## With the old asking-step sentence, resetSettingsPermanentlyRefused failed at Write.
## Without the prompt handlers and capability, "initialize prompt capabilities" fails.
## Routing list requests to get fails "prompts/list" with an invalid-params error.
## With the old offline prompt link, the README check fails.
## Bypassing each validation check in turn admits array params, a supplied cursor,
## array arguments or extra keys, or raises UnpackDefect for a missing name.
## Without `killedCount` in the reply, "killedCount with no file shown"; with it taken
## from the cut list, "killedCount is not the length of the whole killed".

## With Compare's pane text omitted, "missing or incorrect Compare explanation: signal".
## Removing its window check gives "closed Compare has an explanation: signal".
## With Generate's pane text omitted, "missing or incorrect Generate explanation".
## Without checking for a frontend hook, the Generate case without a frontend faults.
## With Import survey's preview in the command set, the preview command is offered.
## With the empty preview check removed, "Generate describes a spectrum before it is shown".
## Without the reference pane text, "missing or incorrect Reference explanation: signal".
## Removing the reference preview check gives "a reference still reading has an explanation".
## With Headers graph explain omitted, "missing or incorrect Headers graph explanation: record".
## Removing the graph availability check gives "a Headers table without a graph has an explanation".
## Removing the answered graph field check gives "Headers explains an unanswered graph".
## Removing the frontend graph check gives "Headers explains a graph it did not draw".
## Without checking for a frontend plot hook, a Headers report without a frontend faults.
## With map explain omitted, "missing or incorrect map explanation". With its plot
## availability check removed, "an empty map has an explanation".
## With panel explain omitted, "missing or incorrect plot explanation: seismic".
## With its plot availability check removed, "an empty Seismic window has an explanation".
## Without checking the drawn panels, "a collapsed panel has an explanation: seismic".
## Without checking the drawn map, "a closed Map has an explanation".
## Without checking the drawn reference panes, "a collapsed Reference has an explanation".
## Without checking the drawn Compare panes, "a collapsed Compare has an explanation".
## Without the headers options command, `ckHeadersOptions` is undeclared. With any one of its
## checks removed (Description shown, 32 columns, a field's name, none twice), "headers options
## accepted ..." names the value; without Description put back into a partial command, "a partial
## edit of a bare columns list"; without its level or core refusal, "headers options door" or
## "headers options core gate"; without the prefill, the omitted fields do not stay.
## Swapping two saved Headers rows fails "the overview keeps its seven rows". Reading raw
## saved columns from a file without Description fails "the columns array must be command-ready".
## Before map options existed, "map options failed at keep" reported the missing command.
## Without bounding the template, "map template was not bounded"; without keeping omitted
## fields, "map options changed an omitted field" or "map fold state"; without accepting every
## positive finite template half-width on reload, "map options did not survive reload".
## Without a fold value check, "map options accepted invalid fold" names its field. Without
## a check against the classes in effect, "map options accepted an offset class past the edges".
## Without a check against the sectors in effect, "map options accepted a sector past the sectors".
## Without refusing both, "map options accepted a class and a sector". Without resetting a pick
## that no longer exists, "a change of offsets left a class" or "a change of sectors left a
## sector". Without zeroing the other pick, "map fold state" keeps the class beside the sector,
## or "a class pick left the sector set" or "a sector pick left the class set". Without
## the keep admission or the direct command's guard, "map options door" or "map options core gate".
## Without turning the recorded fold on when stored is set and no layer is named, "stored fold
## left every layer off". Without checking that no fold layer is already on before turning the
## recorded fold on, "pre-plot is no longer the only fold layer".
## Without the fold layer's presence guard, the first partial edit raises
## UnpackDefect. Without
## its readback branch, "map fold state" or "map fold layer state" gives the missing selection.
## Before follow latest existed, "follow latest failed at keep" reported the missing command.
## Without the required-value guard, "follow latest accepted a missing value". Without the
## keep admission or the direct command's guard, "follow latest door" or "follow latest core gate".
## Without starting the follow or checking the toggle's prior value, "follow latest did not
## choose the waiting file at once" or "follow latest chose another file when already on".
## Without the shot log options command, `ckShotLogOptions` is undeclared; without its level or
## core refusal, "shot log options door" or "shot log options core gate"; without the prefill,
## "shot log options changed an omitted field".
## Without the component colours command, `ckComponentColours` is undeclared. Without its value
## check, "component colours accepted"; without its level or core refusal, "component colours
## door" or "component colours core gate"; without the prefill, "component colours failed at
## keep"; without the opaque alpha, "component colours kept an alpha"; without leaving an
## unchanged colour alone, "component colours changed an omitted field"; without the strip,
## "component colours did not take".
## The stored job counts (`jobCounts`): with the user's own database the read is pending,
## then unavailable; in a new project empty; with counts, a page equal to the reports' page
## and CSV (figures and errors, 64-bit), its `next` page, then once the revision moved that
## page again with its revision, and stale a call later;
## a limit past the cap, an unknown side, a broken `after`, or `jobCounts` without its part
## are refused; a state call for all parts sends one summary read and no rows; a part
## list that leaves `jobCounts` out sends no read; no job or seismic file is opened.
## A `next` token made under another sort, side, rows filter or component is refused,
## so the page is not followed and a row is not skipped (receivers missing 1/9/2 at
## lines -10/5/6). With the cursor followed under another sort, "a cursor made under
## sort missing was followed".
## Without the mail arm in `takeRecords`, "the job-count read was never answered"; without
## the part check in `reportOf`, `{"parts":["map"],"jobCounts":{}}` was answered; with the
## read sent for a part list that leaves it out, "a read was sent unasked"; with the
## overview returning no summary, "the overview has no count summary".
## The overview's summary has a slot of its own: called alone, every call after the first
## landing carries it; alternated with a named page (x6, the store answering in between),
## both get answers. With the summary read sharing the page's slot, "the overview had no
## summary" (the overview alone: every other call pending; with the page: every call).
## Another project's first overview says pending. A kept answer says its revision: after
## the table moved, the overview's next call gives the summary read before, with its
## revision, and the call after it the newer one; the same for a named page.
## Two named questions alternated (x6) are both answered. With one slot for every named
## question, "a named question was not answered"; with no fresh read sent when a kept answer
## is given, "the job-count read was never answered" (the page once the table was filled).
## `add job counts` over the agent door is asked first, and the user's yes commits the
## ready preview's file. With the add left out of the kinds the door asks, the first call
## "was not asked" ("an add is asked first"). With no ready preview the call is refused
## before it is asked; without that check, "an add with no ready preview was not refused
## before its ask".
##
## Including a zero-count SNR balance changed the jobCounts summary from −40 dB.
## Job counts, seen to fail: without the refusal before the ask, "a clear to no gather kind
## was asked"; without the project check, "switches with no project".
##
## QC limits, seen to fail: with the sentence in every `qc limits` reply, "a rejected
## value"; without it, "a set said nothing".
## Removing the lower-bound check before looking up the previous pick verdict overflowed.
## Omitting the SNR command fields made its set a refusal.
## Omitting its set and clear each failed the corresponding change reply. Removing finite
## validation accepted a non-finite value, and allowing set and clear together failed its refusal.
## Skipping low SNR when writing the Map settings failed "low SNR filter preference did not round trip".
## With the job reading parseSEG's rows alone, "no phase control of the source block in the
## trace's extension".
## The blanket gather refusal hid an unknown source trace. Without the source trace check
## the command tried to use a missing source.

import std/[assertions, base64, importutils, json, math, monotimes, options, os, sequtils, sets,
  strutils, tables, times]
import parseSEG
import viewSEG/core/[agentask, agentlevel, components, coords, crsdef, explain, geometry,
  noisearea, outputbatch, outputjobs, qualityjobs, receivergather, session, settingsnif, state]
from viewSEG/core/reportdocs import relationsLayer
from viewSEG/core/shotlog import ShotView
import viewSEG/core/app/[jobcountcommit, jobcountpoll, jobcounttabs]
import viewSEG/core/units
import viewSEG/core/[stationindex, stationmoves, tracerules]
import viewSEG/core/app/joinreports
from viewSEG/core/coordreport import FlaggedStationRange
import viewSEG/remote/[prompts, protocol, schema, tools]
import viewSEG/view/maplayers
import viewSEG/core/store/db
import viewSEG/core/records/[jobcountread, schema]
import utils/[fixtures, jobcountfiles, noisefiles, shotinputs, sigfiles,
  waiting]
from utils/breakfiles import arrivalMs, customShot
from utils/gatherfiles import gatherSession
from viewSEG/core/flows/geometry import takeGathered
from viewSEG/core/inbox import Msg, mkGathered

const OverviewBytes = 60_000
  ## What a `state` call for all parts may be, however many traces and stations there are.
  ## It grows with the number of windows and options whose rows the all-parts read carries
  ## (the Files controls through the sort header, the part summaries), never with the data:
  ## raise it only when such a row is added, and say which.

proc body(answer: string): JsonNode =
  ## The JSON a tool's text holds.
  parseJson(parseJson(answer)["content"][0]["text"].getStr)

const MapFilterGuide = staticRead("../docs/user/prompts/explain-map-filter.md")

proc isError(answer: string): bool = parseJson(answer)["isError"].getBool

var backgroundGate: Gate

proc holdBackground(ctx: JobContext) {.gcsafe.} = backgroundGate.waitAt(ctx)

proc headers(st: var AppState; arguments: string): string =
  ## The `headers` tool's answer: at once when refused, else once its job
  ## has read the trace (the frames meanwhile drain the inbox).
  var ask = st.askTraceHeaders(arguments)
  doAssert waitUntil((discard st.drainInbox(); st.headersAnswer(ask))), "no answer to " &
    arguments
  ask.answer

proc jobCounts(st: var AppState; arguments: JsonNode; until = ""): JsonNode =
  ## The `jobCounts` part once the store has answered (with `until`, once its state is
  ## that: a kept answer is one call behind); the calls meanwhile say pending and the
  ## frames drain the inbox.
  var got: JsonNode = nil
  doAssert waitUntil((discard st.drainInbox();
    got = st.stateReport(Frontend(), $arguments).body["jobCounts"];
    got["state"].getStr != "pending" and until in ["", got["state"].getStr])),
    "the job-count read was never answered"
  privateAccess(AppState)
  doAssert st.settle(not st.jobCountPoll.reading), "the fresh job-count read was never answered"
  got

proc part(st: var AppState; arguments: JsonNode): JsonNode =
  ## The `jobCounts` part of one call, then the store's answer to what it sent taken in.
  privateAccess(AppState)
  result = st.stateReport(Frontend(), $arguments).body["jobCounts"]
  doAssert st.settle(not st.jobCountPoll.reading), "the job-count read was never answered"

proc jobCountsPart() =
  ## The agent's page of the stored job counts, read by the store thread.
  withFixtures fx:
    var st = initAppState()
    defer: discard st.shutdown()
    st.rememberFilesIn(fx.dir / "config")
    let ask = %*{"parts": ["jobCounts"], "jobCounts": {"rows": "all", "limit": 2}}
    let first = st.stateReport(Frontend(), $ask).body["jobCounts"]
    doAssert first["state"].getStr == "pending", $first
    let mine = st.jobCounts(ask)
    doAssert mine["state"].getStr == "unavailable" and
      "belong to a project" in mine["why"].getStr, $mine
    st.apply Command(kind: ckNewProject, projectPath: fx.dir / "project")
    doAssert st.settle(st.inProject and st.jobs.active.len == 0 and st.shotTableView != nil),
      "project did not open"
    let jobsBefore = st.jobs.list.len
    let empty = st.jobCounts(ask)
    doAssert empty["state"].getStr == "empty" and "No job counts yet" in empty["why"].getStr,
      $empty
    var d = open(st.recordsFile, RecordsAppId, Migrations)
    d.exec "INSERT INTO job_receiver(id, line, point, expected_sources, loaded_sources, " &
      "traces, error_loaded) VALUES(1, 10, 1, 10, 7, 5000000000, 0.25), " &
      "(2, 10, 2, 10, 10, 3, NULL), (3, 10, 3, 4, 1, NULL, NULL)"
    d.exec "UPDATE job_meta SET counts_started = 1, count_revision = 2"
    let page = st.jobCounts(ask, until = "page")
    doAssert page["state"].getStr == "page" and page["returned"].getInt == 2, $page
    doAssert page["revision"]["counts"].getInt == 2 and page["summary"]["rows"].getInt == 3
    # the same figures and errors as the reports' page and CSV
    let shown = d.readJobCounts(CountAsk(side: cnReceivers, rows: crAll, limit: 2))
    doAssert page["columns"].to(seq[string]) == csvHeader(cnReceivers).split(',')
    for i, row in page["table"].elems:
      var cells: seq[string]
      for c in row.elems:
        cells.add(if c.kind == JNull: "" elif c.kind == JFloat: $c.getFloat else: $c)
      doAssert cells.join(",") == csvLine(cnReceivers, shown.rows[i]),
        cells.join(",") & " | " & csvLine(cnReceivers, shown.rows[i])
    doAssert page["table"][0][3].getInt == 10 and page["table"][0][8].getFloat == 0.25 and
      page["table"][0][9].getInt == 5_000_000_000, $page["table"][0]
    var next = ask
    next["jobCounts"]["after"] = page["next"]
    let second = st.jobCounts(next)
    doAssert second["state"].getStr == "page" and second["returned"].getInt == 1 and
      second["next"].kind == JNull and not second.hasKey("summary"), $second
    d.exec "UPDATE job_meta SET count_revision = 3"
    let held = st.part(next)
    doAssert held["state"].getStr == "page" and held["revision"]["counts"].getInt == 2, $held
    let stale = st.part(next)
    doAssert stale["state"].getStr == "stale" and stale["revision"]["counts"].getInt == 3, $stale
    d.close()
    ## A `next` made under sort missing is refused under sort station, so line -10
    ## is not dropped. The same token continues the missing page, which keeps it.
    d = open(st.recordsFile, RecordsAppId, Migrations)
    d.exec "DELETE FROM job_receiver"
    d.exec "INSERT INTO job_receiver(id, line, point, expected_sources, loaded_sources) " &
      "VALUES(1, -10, 1, 1, 0), (2, 5, 1, 9, 0), (3, 6, 1, 2, 0)"
    d.exec "UPDATE job_meta SET counts_started = 1, count_revision = 4, shot_revision = 1"
    d.close()
    let missing = %*{"parts": ["jobCounts"], "jobCounts": {"rows": "missing",
      "sort": "missing", "limit": 1}}
    let bound = st.jobCounts(missing)
    doAssert bound["state"].getStr == "page" and bound["returned"].getInt == 1 and
      bound["table"][0][0].getFloat == 5.0, $bound
    let token = bound["next"].getStr
    doAssert token.startsWith("receivers:missing:missing:all:"), token
    var otherAsk = missing.copy
    otherAsk["jobCounts"]["sort"] = %"station"
    otherAsk["jobCounts"]["after"] = %token
    let refused = st.stateReport(Frontend(), $otherAsk)
    doAssert refused.isError and "another side, rows, sort or component" in refused,
      "a cursor made under sort missing was followed: " & refused
    var same = missing.copy
    same["jobCounts"]["after"] = %token
    let followed = st.jobCounts(same)
    doAssert followed["returned"].getInt == 1 and followed["table"][0][0].getFloat == 6.0,
      $followed
    var thirdAsk = missing.copy
    thirdAsk["jobCounts"]["after"] = followed["next"]
    let third = st.jobCounts(thirdAsk)
    doAssert third["returned"].getInt == 1 and third["table"][0][0].getFloat == -10.0,
      "line -10 was dropped: " & $third
    for bad in [%*{"parts": ["jobCounts"], "jobCounts": {"limit": MaxCountPage + 1}},
        %*{"parts": ["jobCounts"], "jobCounts": {"side": "shots"}},
        %*{"parts": ["jobCounts"], "jobCounts": {"after": "1:2"}},
        %*{"parts": ["map"], "jobCounts": {}}]:
      doAssert st.stateReport(Frontend(), $bad).isError, $bad
    let overview = st.jobCounts(%*{})
    doAssert overview["state"].getStr == "page" and overview.hasKey("summary") and
      not overview.hasKey("table") and not overview.hasKey("returned"),
      "the overview has no count summary: " & $overview
    doAssert overview["side"].getStr == "receivers" and overview["rows"].getStr == "all" and
      overview["summary"]["rows"].getInt == 3 and overview["summary"]["missing"].getInt == 12,
      $overview
    doAssert "no rows are given unless the part is named" in $overview["notes"], $overview
    let mapOnly = st.stateReport(Frontend(), """{"parts":["map"]}""").body
    var snrDb = open(st.recordsFile, RecordsAppId, Migrations)
    snrDb.exec "INSERT INTO job_source(id, time_utc_us, source_line, shot_point, valid, " &
      "status_text, status_known, source_type, source_id, snr_sum, snr_count) VALUES" &
      "(11, 1700000000000011, 8, 8, 1, 'ok', 1, '', '', -80.0, 1), " &
      "(12, 1700000000000012, 8, 8, 0, 'void', 1, '', '', 100.0, 1), " &
      "(13, 1700000000000013, 8, 8, 1, 'ok', 1, '', '', 0.0, 1), " &
      "(14, 1700000000000014, 8, 8, 1, '', 0, '', '', NULL, NULL), " &
      "(15, 1700000000000015, 8, 8, 1, 'ok', 1, '', '', 13.0, 0)"
    snrDb.exec "UPDATE job_meta SET counts_started = 1, count_revision = count_revision + 1"
    snrDb.close()
    let snrAsk = %*{"parts": ["jobCounts"], "jobCounts": {"side": "sources", "rows": "all",
      "limit": 1}}
    var snrPage = st.jobCounts(snrAsk, until = "page")
    doAssert snrPage["summary"]["snrCount"].getInt == 2 and
      abs(snrPage["summary"]["snrMean"].getFloat - (-40.0)) < 1e-12,
      "pooling: -80 and 0 dB plus an unmeasured shot give -40 dB over two, got " &
      $snrPage["summary"]
    var snrSum = 0.0
    var snrN = 0
    var sawBlank, sawBalance = false
    while true:
      let cols = snrPage["columns"].to(seq[string])
      let si = cols.find("snrSum")
      let ci = cols.find("snrCount")
      let mi = cols.find("snrMean")
      let vi = cols.find("valid")
      for row in snrPage["table"].elems:
        if row[mi].kind == JNull:
          sawBlank = true
          if row[ci] == %0 and row[si] == %13.0: sawBalance = true
        elif row[vi].getBool and row[ci].kind != JNull and row[ci].getInt > 0:
          snrSum += row[si].getFloat
          snrN += row[ci].getInt
      if snrPage["next"].kind == JNull: break
      var follow = snrAsk
      follow["jobCounts"]["after"] = snrPage["next"]
      snrPage = st.jobCounts(follow, until = "page")
    doAssert sawBlank and snrN == 2 and abs(snrSum / float64(snrN) - (-40.0)) < 1e-9,
      "pages do not pool to -40: " & $snrSum & " / " & $snrN
    doAssert sawBalance, "agent jobCounts lost the zero-count row's stored SNR sum"
    doAssert not mapOnly.hasKey("jobCounts"), "a read was sent unasked"
    doAssert st.sessions.len == 0 and st.jobs.list.len == jobsBefore,
      "a job or a seismic file was opened"

proc jobCountsOverview() =
  ## The overview's summary and a named page do not replace each other.
  withFixtures fx:
    var st = initAppState()
    defer: discard st.shutdown()
    st.rememberFilesIn(fx.dir / "config")
    st.apply Command(kind: ckNewProject, projectPath: fx.dir / "project")
    doAssert st.settle(st.inProject and st.jobs.active.len == 0), "project did not open"
    let overview = %*{}
    let page = %*{"parts": ["jobCounts"], "jobCounts": {"rows": "all", "limit": 2}}
    doAssert st.part(overview)["state"].getStr == "pending"
    var d = open(st.recordsFile, RecordsAppId, Migrations)
    d.exec "INSERT INTO job_receiver(id, line, point, expected_sources, loaded_sources) " &
      "VALUES(1, 10, 1, 10, 7), (2, 10, 2, 10, 10), (3, 10, 3, 4, 1)"
    d.exec "UPDATE job_meta SET counts_started = 1, count_revision = 2"
    d.close()
    discard st.part(overview) # the summary read before the rows went in, or pending
    for i in 1 .. 6:
      let o = st.part(overview)
      doAssert o["state"].getStr == "page" and o["summary"]["rows"].getInt == 3 and
        o["revision"]["counts"].getInt == 2, "the overview had no summary, call " & $i & ": " & $o
    doAssert st.part(page)["state"].getStr == "pending"
    for i in 1 .. 6:
      let p = st.part(page)
      doAssert p["state"].getStr == "page" and p["returned"].getInt == 2,
        "the page was not answered, call " & $i & ": " & $p
      let o = st.part(overview)
      doAssert o["state"].getStr == "page" and o["summary"]["rows"].getInt == 3,
        "the overview had no summary after a page, call " & $i & ": " & $o
    # the table moves: each says its revision and gives the newer one a call later
    d = open(st.recordsFile, RecordsAppId, Migrations)
    d.exec "INSERT INTO job_receiver(id, line, point, expected_sources, loaded_sources) " &
      "VALUES(4, 10, 4, 10, 0), (5, 10, 5, 10, 0)"
    d.exec "UPDATE job_meta SET count_revision = 3"
    d.close()
    for (arguments, what) in [(overview, "the overview"), (page, "the page")]:
      let before = st.part(arguments)
      doAssert before["revision"]["counts"].getInt == 2 and
        before["summary"]["rows"].getInt == 3, what & " was not the one read: " & $before
      let after = st.part(arguments)
      doAssert after["revision"]["counts"].getInt == 3 and after["summary"]["rows"].getInt == 5,
        what & " did not give the newer revision a call later: " & $after
    # two named questions alternated (as two agents would) are both answered
    let missing = %*{"parts": ["jobCounts"], "jobCounts": {"rows": "missing", "limit": 2}}
    doAssert st.part(missing)["state"].getStr == "pending"
    for i in 1 .. 6:
      for (arguments, rows) in [(page, 5), (missing, 4)]:
        let got = st.part(arguments)
        doAssert got["state"].getStr == "page" and got["summary"]["rows"].getInt == rows,
          "a named question was not answered, call " & $i & ": " & $got
    # another project's store: its first overview says pending, not the last one's summary
    st.apply Command(kind: ckNewProject, projectPath: fx.dir / "other")
    doAssert st.settle(st.inProject and st.jobs.active.len == 0), "the other project did not open"
    let switched = st.part(overview)
    doAssert switched["state"].getStr == "pending",
      "the last project's summary was given: " & $switched
    doAssert st.part(overview)["state"].getStr == "empty"

proc agentAdd() =
  ## The agent's `add job counts`: asked first, nothing written; the user's yes commits
  ## the ready preview's file against the shot table.
  withFixtures fx:
    var st = initAppState()
    defer: discard st.shutdown()
    st.rememberFilesIn(fx.dir / "config")
    let data = fx.dir / "data"
    createDir(data)
    st.apply Command(kind: ckNewProject, projectPath: fx.dir / "project", dataFolders: @[data])
    doAssert st.settle(st.inProject and st.jobs.active.len == 0 and
      st.recordsStatus.state == ssReady), "project did not open"
    st.apply Command(kind: ckLoadSurvey, paths: writeSurvey(data))
    doAssert st.settle(st.jobs.active.len == 0 and st.survey.layers.len >= 3),
      "the survey did not load"
    st.apply Command(kind: ckMapOptions,
      mapOptions: MapOptionEdit(fold: FoldEdit(along: some(50.0), across: some(50.0))))
    let shot = data / "shot.sgd"
    writeShot(shot, 1_700_000_000.0)
    seedShot(st.recordsFile, shotTime(shot))
    let grid = st.jobFoldGrid
    doAssert grid.isSome, "no survey fold grid"
    let (x, o) = (st.qcRelations(rdSource)[0], st.qcRelations(rdReceiver)[0])
    var roster: seq[StationKey] = @[]
    for p in 1 .. 4: roster.add stationKey(10, float64(p), 0)
    let inputs = tableInputs(ShotView(), roster, x, o, some(grid.get),
      fx.dir / "project")
    st.agentLevel = alKeep
    var applied = false
    let none = st.runCommand(Frontend(), $(%*{"kind": "add job counts"}), applied)
    doAssert not applied and none.isError and "nothing is selected to add" in none,
      "an add with no ready preview was not refused before its ask: " & none
    discard st.requestJobCountPreview(jcQuality, inputs, "agent add", @[shot])
    doAssert st.settle(st.jobCounts.previewStatus(jcQuality) == psReady),
      "the preview did not finish"
    let first = st.runCommand(Frontend(), $(%*{"kind": "add job counts"}), applied)
    let asked = first.body
    doAssert not applied and asked{"status"}.getStr == "asked",
      "the agent's add was not asked: " & first
    doAssert "Receivers: append with shot gathers, overwrite with receiver gathers. Sources: " &
      "overwrite with shot gathers, append with receiver gathers." in st.openAsks[^1].words,
      "the agent's add question does not name the switches it will use: " &
        st.openAsks[^1].words
    doAssert storedSums(st.recordsFile).traces == 0, "an add was written before its ask"
    doAssert st.answer(asked["ask"].getStr, aaOnce) == ""
    st.takeAsks()
    doAssert st.settle(not st.jobCounts.writing and st.jobCounts.commitRun.applied),
      "the approved add did not commit: " & st.jobCounts.commitRun.why
    doAssert storedSums(st.recordsFile).traces > 0, "the approved add stored no traces"

proc agentJobCounts() =
  ## The agent's `clear job counts` and `job switches`: what the window greys the button
  ## for is refused before the user is asked, and the question names the project, the
  ## change of kind, and for an add the switches chosen.
  withFixtures fx:
    var st = initAppState()
    defer: discard st.shutdown()
    st.rememberFilesIn(fx.dir / "config")
    st.agentLevel = alKeep
    var applied = false
    proc run(st: var AppState; command: JsonNode): string =
      st.runCommand(Frontend(), $command, applied)
    let lone = st.run(%*{"kind": "job switches", "jobSources": "append"})
    doAssert lone.isError and "no project is open" in lone, "switches with no project: " & lone
    let data = fx.dir / "data"
    createDir(data)
    st.apply Command(kind: ckNewProject, projectPath: fx.dir / "project", dataFolders: @[data])
    doAssert st.settle(st.inProject and st.jobs.active.len == 0 and
      st.recordsStatus.state == ssReady), "project did not open"
    let bad = st.run(%*{"kind": "clear job counts", "jobSetKind": true, "jobKind": "line"})
    doAssert bad.isError and "neither shot nor receiver" in bad and st.openAsks.len == 0,
      "a clear to no gather kind was asked: " & bad
    let kind = st.run(%*{"kind": "clear job counts", "jobSetKind": true,
      "jobKind": "receiver", "jobConfirmed": true})
    doAssert kind.body{"status"}.getStr == "asked" and
      "Set project project to count receiver gathers? Mixing shot and receiver gathers " &
      "is not supported" in st.openAsks[^1].words, kind & " " & st.openAsks[^1].words
    let plain = st.run(%*{"kind": "clear job counts"})
    doAssert "Clear the job counts of project project?" in st.openAsks[^1].words,
      plain & " " & st.openAsks[^1].words
    doAssert not st.jobCounts.writing, "a clear ran before its yes"
    doAssert not st.run(%*{"kind": "job switches", "jobSources": "append"}).isError
    doAssert st.jobCounts.switchChoice.sources == some(jswAppend)
    doAssert jobCountQuestion(false, choice = st.jobCounts.switchChoice).endsWith(
      "? Receivers: append with shot gathers, overwrite with receiver gathers. Sources: append."),
      "the add's question does not name the switches it will use"
    doAssert clearRefusal(true, true) == "job counts are being committed"
    doAssert clearRefusal(false, false) == "no project is open"

proc agentLimits() =
  ## The agent's `qc limits` reply says that stored counts stay, only when the project's
  ## own limits changed: a set and a give-back, not a group already given back, a rejected
  ## value or a request below keep.
  withFixtures fx:
    var st = initAppState()
    defer: discard st.shutdown()
    st.rememberFilesIn(fx.dir / "config")
    st.apply Command(kind: ckNewProject, projectPath: fx.dir / "project")
    doAssert st.settle(st.inProject and st.jobs.active.len == 0), "project did not open"
    st.agentLevel = alKeep
    var applied = false
    proc run(st: var AppState; command: JsonNode): string =
      st.runCommand(Frontend(), $command, applied)
    const Note = "Changing a limit leaves stored job counts and earlier reports as they were."
    let set = st.run(%*{"kind": "qc limits", "qcSetTolerance": true,
      "qcPositionTolerance": 12.5})
    doAssert set.body{"sentence"}.getStr == Note, "a set said nothing: " & set
    let rejected = st.run(%*{"kind": "qc limits", "qcSetTolerance": true,
      "qcPositionTolerance": -1})
    doAssert rejected.isError and Note notin rejected, "a rejected value: " & rejected
    let same = st.run(%*{"kind": "qc limits", "qcSetTolerance": true,
      "qcPositionTolerance": 12.5})
    doAssert not same.isError and Note notin same, "the value already kept: " & same
    st.agentLevel = alChange
    let below = st.run(%*{"kind": "qc limits", "qcClearTolerance": true})
    doAssert below.isError and Note notin below and
      st.project.doc.qcLimits.hasPositionTolerance, "below keep: " & below
    st.agentLevel = alKeep
    let back = st.run(%*{"kind": "qc limits", "qcClearTolerance": true})
    doAssert back.body{"sentence"}.getStr == Note, "a give-back said nothing: " & back
    let again = st.run(%*{"kind": "qc limits", "qcClearTolerance": true})
    doAssert not again.isError and Note notin again, "already given back: " & again
    proc snr(st: AppState): JsonNode =
      st.stateReport(Frontend(), """{"parts":["project"]}""").body["project"]["qcLimits"]
    let unset = st.snr
    doAssert unset["qcMinSnrDb"].kind == JNull and not unset["snrStored"].getBool,
      "minimum SNR must start unset: " & $unset
    let setSnr = st.run(%*{"kind": "qc limits", "qcSetSnr": true, "qcMinSnrDb": -3.25})
    doAssert not setSnr.isError and setSnr.body{"sentence"}.getStr == Note,
      "minimum SNR set: " & setSnr
    let stored = st.snr
    doAssert stored["qcMinSnrDb"].getFloat == -3.25 and stored["snrStored"].getBool,
      "minimum SNR state after set: " & $stored
    let missing = st.run(%*{"kind": "qc limits", "qcSetSnr": true})
    doAssert missing.isError and st.snr == stored, "setting SNR requires a value: " & missing
    for value in ["null", "1e999", "-1e999"]:
      let bad = st.runCommand(Frontend(),
        """{"kind":"qc limits","qcSetSnr":true,"qcMinSnrDb":""" & value & "}", applied)
      doAssert bad.isError and "finite number" in bad and st.snr == stored,
        "non-finite minimum SNR was not refused: " & bad
    let both = st.run(%*{"kind": "qc limits", "qcSetSnr": true, "qcMinSnrDb": 0,
      "qcClearSnr": true})
    doAssert both.isError and st.snr == stored, "setting and clearing SNR must be refused"
    let clearSnr = st.run(%*{"kind": "qc limits", "qcClearSnr": true})
    doAssert not clearSnr.isError and clearSnr.body{"sentence"}.getStr == Note,
      "minimum SNR clear: " & clearSnr
    doAssert st.snr == unset, "minimum SNR state after clear: " & $st.snr

proc alreadyOpenDoesNotRestart() =
  ## With relaunch on, opening the project already open does not start a new instance:
  ## the reply has no `restarting`, and Messages say it is open already.
  withFixtures fx:
    var st = initAppState()
    defer: discard st.shutdown()
    st.rememberFilesIn(fx.dir / "config")
    st.apply Command(kind: ckNewProject, projectPath: fx.dir / "project")
    doAssert st.settle(st.inProject and st.jobs.active.len == 0), "the project was not made"
    st.relaunchOnProjectChange(true)
    var applied = false
    let answer = st.runCommand(Frontend(),
      $(%*{"kind": "open project", "projectPath": st.project.dir}), applied)
    doAssert applied and not answer.isError, answer
    doAssert not answer.body.hasKey("restarting"),
      "reopening the open project restarted: " & answer
    doAssert not st.relaunchWanted, "reopening the open project asked for a new start"
    var said = false
    for m in answer.body["messages"].elems:
      if "is open already" in m["text"].getStr: said = true
    doAssert said, "Messages did not say the project is open already: " & $answer.body["messages"]

proc windowBinRefusal() =
  ## A refused bin size names the door it came by: 0 for the window, 1e-6 for an agent.
  var st = initAppState()
  defer: discard st.shutdown()
  let at = st.log.nextSerial
  st.apply Command(kind: ckMapOptions, origin: coWindow,
    mapOptions: MapOptionEdit(fold: FoldEdit(along: some(-1.0))))
  var text = ""
  for e in st.log.since(at):
    if "mapOptions.fold.along" in e.text: text = e.text
  doAssert "from 0 to 1e12" in text, "window refusal named the agent bound: " & text
  doAssert "1e-6" notin text, "window refusal used the agent bound: " & text
  st.useLiveAgentLevel(alKeep)
  let agentAt = st.log.nextSerial
  st.apply Command(kind: ckMapOptions, origin: coAgent,
    mapOptions: MapOptionEdit(fold: FoldEdit(across: some(-1.0))))
  var agentText = ""
  for e in st.log.since(agentAt):
    if "mapOptions.fold.across" in e.text: agentText = e.text
  doAssert "from 1e-6 to 1e12" in agentText, "agent refusal: " & agentText

proc main*() =
  windowBinRefusal()
  alreadyOpenDoesNotRestart()

  block pickVerdictBelowFileBase:
    withFixtures fx:
      privateAccess(AppState)
      var st = initAppState()
      defer: st.shutdown()
      st.nextBase = 1000
      st.rememberFilesIn(fx.dir / "config")
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "project")
      doAssert st.settle(st.inProject and st.projectOpening.len == 0 and
        st.recordsStatus.state == ssReady)
      let path = fx.customShot("shot.sgy", 12, proc (i: int; k: var TraceKeys): float64 =
        arrivalMs(k.offset))
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      var display = st.panel(MainPanel).layers[0].display
      display.firstBreaks = true
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: display)
      let fe = Frontend()
      doAssert st.settle(busy(st, fe).len == 0)
      st.useLiveAgentLevel(alKeep)
      var applied = false
      let request = %*{"kind": "pick verdict", "trace": low(int),
        "verdict": "cannot judge", "reason": "noise"}
      let reply = st.runCommand(fe, $request, applied)
      doAssert reply.isError and "is not in the record" in reply, reply
      doAssert st.pickWritesOut.len == 0, "a verdict outside the record was handed"

      let gather = gatherSession([0])
      gather.asGathered("receiver", @["shot.sgy"], @[0'i32])
      st.takeGathered(Msg(kind: mkGathered, gathered: gather))
      request["trace"] = %gather.base
      let missing = st.runCommand(fe, $request, applied)
      doAssert missing.isError and "the source trace of trace " & $gather.base &
        " is not known" in missing, missing
      doAssert st.pickWritesOut.len == 0

  block lines:
    var b = initLineBuffer(10)
    var l: string
    b.feed("ab\ncd")
    doAssert b.next(l) == lsLine and l == "ab"
    doAssert b.next(l) == lsWaiting
    b.feed("e\r\n\n")
    doAssert b.next(l) == lsLine and l == "cde"
    doAssert b.next(l) == lsLine and l == ""
    b.feed("0123456789X")
    doAssert b.next(l) == lsTooLong, "11 bytes without a line end"
    var c = initLineBuffer(10)
    c.feed("0123456789AB\n")
    doAssert c.next(l) == lsTooLong, "a 12-byte line"

  block parse:
    var r: Request
    doAssert parseRequest("""{"jsonrpc":"2.0","id":7,"method":"ping"}""", r) == (0, "")
    doAssert r.id == "7" and r.meth == "ping" and r.params == nil
    doAssert parseRequest("""{"jsonrpc":"2.0","id":"a\"b","method":"x","params":{}}""",
      r).code == 0 and r.id == "\"a\\\"b\""
    doAssert parseRequest("""{"jsonrpc":"2.0","method":"notifications/initialized"}""",
      r).code == 0 and r.id == ""
    doAssert parseRequest("""{"jsonrpc":"2.0","id":1,"result":{}}""", r).code == 0 and
      r.meth == "", "a response is no request"
    for (text, code) in [("not json", ParseError), ("", ParseError), ("[1, 2]", InvalidRequest),
        ("3", InvalidRequest), ("""{"id":1,"method":"x"}""", InvalidRequest),
        ("""{"jsonrpc":"1.0","id":1,"method":"x"}""", InvalidRequest),
        ("""{"jsonrpc":"2.0","id":{},"method":"x"}""", InvalidRequest),
        ("""{"jsonrpc":"2.0","id":1.5,"method":"x"}""", InvalidRequest),
        ("""{"jsonrpc":"2.0","id":1,"method":7}""", InvalidRequest),
        ("""{"jsonrpc":"2.0","id":1,"method":"x","params":3}""", InvalidRequest),
        ("""{"jsonrpc":"2.0","id":1}""", InvalidRequest)]:
      doAssert parseRequest(text, r).code == code, text & ": " & $parseRequest(text, r)
    # nested too deep: refused before the parser (which recurses) sees it
    let deep = repeat('[', 200_000) & repeat(']', 200_000)
    doAssert deep.nestingDepth == 200_000
    doAssert parseRequest(deep, r).code == InvalidRequest
    doAssert parseRequest("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"x\",\"params\":{\"a\":" &
      repeat("[", 70) & repeat("]", 70) & "}}", r).code == InvalidRequest
    doAssert nestingDepth("""{"a": "[[[[[[", "b": "\"[["}""") == 1, "brackets in strings"
    # a comment (std/json skips them) with a quote in it would hide the
    # brackets after it from the count: refused, JSON has no comments
    let hidden = "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"x\",\"params\":{\"a\":/*\"*/" &
      repeat("[", 900) & repeat("]", 900) & "}}"
    doAssert parseRequest(hidden, r).code == ParseError, "a comment hid 900 levels: " &
      $parseRequest(hidden, r)
    doAssert parseRequest("""{"jsonrpc":"2.0","id":1,"method":"x"} // c""", r).code == ParseError
    doAssert parseRequest("""{"jsonrpc":"2.0","id":1,"method":"a/b"}""", r).code == 0,
      "a slash in a string"
    # odd but harmless: a huge number, bytes that are not UTF-8, a NUL
    for text in ["{\"jsonrpc\":\"2.0\",\"id\":123456789012345678901234567890,\"method\":\"x\"}",
        "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"\xff\xfe\"}",
        "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"a\x00b\"}", "\x00\x01\x02"]:
      discard parseRequest(text, r) # answers something, never raises

  block meta:
    let list = toolList()
    var answer, tool, arguments: string
    template ask(text: string): MetaAnswer =
      var r: Request
      doAssert parseRequest(text, r).code == 0, text
      answerMeta(r, list, "9.9", ToolNames, answer, tool, arguments)
    doAssert ask("""{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":
    "2024-11-05","clientInfo":{"name":"probe","version":"2"}}}""") == maInitialize
    let init = parseJson(answer)["result"]
    doAssert init["protocolVersion"].getStr == "2024-11-05", "an older revision is spoken"
    doAssert init["serverInfo"]["name"].getStr == "viewSEG" and
      init["serverInfo"]["version"].getStr == "9.9"
    doAssert init["capabilities"].hasKey("tools") and init["instructions"].getStr.len > 100
    const writeSentence = "At write you can also ask for these writes, each with the user's " &
      "approval in Messages:"
    const restart = "A project change (yours or the user's) ends this instance and starts a " &
      "NEW one. The sure sign is the connection closing, or a call answered that viewSEG is " &
      "closing or not running; a reply's `restarting` says it is coming. Then call again " &
      "until it answers and read `state` again: `project` names the one open. Nothing else " &
      "means a restart."
    for revision in @ProtocolVersions & @["1999-01-01"]:
      let request = %*{"jsonrpc": "2.0", "id": 1, "method": "initialize",
        "params": {"protocolVersion": revision}}
      doAssert ask($request) == maInitialize
      let reply = parseJson(answer)["result"]
      let expected = if revision in ProtocolVersions: revision else: ProtocolVersions[0]
      doAssert reply["protocolVersion"].getStr == expected
      let instructions = reply["instructions"].getStr
      doAssert writeSentence in instructions, revision & ": missing write approval sentence"
      for kind in CommandKind:
        if NeedOf[kind] == nWrite:
          doAssert $kind in instructions.split(writeSentence, 1)[^1],
            revision & ": the write-class kind " & $kind & " is not named"
      doAssert restart in instructions, revision & ": missing the restart sentence"
      for exception in ["viewSEG starts again", "already open", "Close of the open default",
          "do not wait for a disconnect", "reconnect on the same socket"]:
        doAssert exception notin instructions,
          revision & ": the restart part still predicts with \"" & exception & "\""
      doAssert "Commands and failures are logged" notin instructions and
        "Repeated read-only calls" notin instructions,
        revision & ": the handshake still makes a logging claim"
      doAssert "See the Agent control guide (docs/agent-control.md)." in instructions,
        revision & ": missing Agent control guide"
      doAssert "return at once" notin instructions, revision & ": obsolete immediate-reply claim"
      for guide in promptItems():
        doAssert guide.name in instructions, revision & ": the instructions lack the guide " &
          guide.name
      doAssert instructions.len < 1500, revision & ": the instructions are " & $instructions.len
      for word in AgentLevelNames:
        doAssert "`state.agent`" in instructions and (word & " ") in instructions,
          revision & ": the level " & word & " is not named"
      for phrase in ["open or make a project, load the survey, open a file, `wait`, then QC",
          "starts a NEW one", "read `state` again"]:
        doAssert phrase in instructions, revision & ": missing \"" & phrase & "\""
      for guide in promptItems():
        doAssert guide.name in instructions, revision & ": the guide " & guide.name &
          " is not named"
      doAssert "No export or other new file is offered" notin instructions,
        revision & ": obsolete file write clause"
    doAssert ask("""{"jsonrpc":"2.0","id":"p","method":"ping"}""") == maAnswered and
      parseJson(answer)["id"].getStr == "p" and parseJson(answer)["result"].len == 0
    doAssert ask("""{"jsonrpc":"2.0","method":"notifications/initialized"}""") == maAnswered and
      answer.len == 0, "a notification is not answered"
    doAssert ask("""{"jsonrpc":"2.0","id":2,"method":"resources/list"}""") == maAnswered and
      parseJson(answer)["error"]["code"].getInt == MethodNotFound
    doAssert ask("""{"jsonrpc":"2.0","id":3,"method":"tools/list"}""") == maAnswered
    let tools = parseJson(answer)["result"]["tools"]
    let commandDescription = tools[0]["description"].getStr
    doAssert "An admitted `open project` that switches projects replies after the folder check." in
        commandDescription and "the reply follows the folder check" notin commandDescription,
      "the command description should explain project Open replies"
    doAssert "reconnect before calling" notin commandDescription and
      "See the Agent control guide (docs/agent-control.md)." in commandDescription,
      "the command description should refer readers to the guide for reconnection"
    var names: seq[string]
    for t in tools:
      names.add t["name"].getStr
      doAssert t["inputSchema"]["type"].getStr == "object" and t["description"].getStr.len > 50
      if t["name"].getStr == "state":
        let props = t["inputSchema"]["properties"]
        doAssert not props.hasKey("revision"), "State still advertises a report revision"
        for key in ["offset", "rows"]:
          doAssert "`flaggedStations`" in props[key]["description"].getStr,
            "State does not say that " & key & " pages the flagged stations"
          for part in ["`traceRules`", "`stationMoves`"]:
            doAssert part in props[key]["description"].getStr,
              "State does not say that " & key & " pages " & part
        for part in ["`traceRules`", "`stationMoves`"]:
          doAssert part in t["description"].getStr, "State does not describe " & part
        let description = t["description"].getStr
        doAssert "fkOptions, only when named" in description, "State does not describe F-K options"
        doAssert "shotColumnsOptions, only when named" in description,
          "State does not describe the Columns options"
        doAssert "shotLogOptions, only when named" in description,
          "State does not describe Shot log options"
        # Seen to fail: with vibratorQcOptions left out of the State tool text,
        # "State does not describe Vibrator QC options".
        doAssert "vibratorQcOptions, only when named" in description,
          "State does not describe Vibrator QC options"
        # Seen to fail: with vibratorOptions left out of the State tool text,
        # "State does not describe Vibrator options".
        doAssert "vibratorOptions, only when named" in description,
          "State does not describe Vibrator options"
        doAssert "paged the same way" in description and "`path`" in description and
          "shortcutCount" in description, "State does not describe the flagged station reply"
    doAssert names == @ToolNames, $names
    doAssert ask("""{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"state",
    "arguments":{"parts":["jobs"]}}}""") == maToolCall
    doAssert tool == "state" and parseJson(arguments) == %*{"parts": ["jobs"]}
    doAssert ask("""{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"state"}}""") ==
      maToolCall and arguments == "{}"
    for bad in ["""{"name":"format disk"}""", """{"arguments":{}}""",
        """{"name":"state","arguments":[1]}""", """{"name":3}"""]:
      doAssert ask("{\"jsonrpc\":\"2.0\",\"id\":6,\"method\":\"tools/call\",\"params\":" & bad &
        "}") == maAnswered and parseJson(answer)["error"]["code"].getInt == InvalidParams, bad

  block promptMeta:
    let list = toolList()
    var descriptors = newJArray()
    for guide in promptItems():
      descriptors.add %*{"name": guide.name, "description": guide.description}
    doAssert descriptors.len > 0
    proc dispatch(msg: JsonNode; expected = maAnswered): string =
      var req: Request
      doAssert parseRequest($msg, req).code == 0, $msg
      var tool, arguments: string
      doAssert answerMeta(req, list, "9.9", ToolNames, result, tool, arguments) == expected, $msg
      doAssert tool.len == 0 and arguments.len == 0, $msg

    proc request(meth: string; params: JsonNode = nil; expected = maAnswered): JsonNode =
      let id = if meth == "prompts/get": %("get \"guide\"") else: %17
      var msg = %*{"jsonrpc": "2.0", "id": id, "method": meth}
      if params != nil: msg["params"] = params
      result = parseJson(dispatch(msg, expected))
      doAssert result{"jsonrpc"} == %"2.0" and result{"id"} == id, $result

    let metadata = %*{"_meta": {"example.test/context": "field QC"}}
    for (asked, revision) in [("2024-11-05", "2024-11-05"), ("2025-03-26", "2025-03-26"),
        ("2025-06-18", "2025-06-18"), ("1999-01-01", "2025-06-18")]:
      let init = request("initialize", %*{"protocolVersion": asked}, maInitialize)["result"]
      doAssert init["protocolVersion"] == %revision
      doAssert init["serverInfo"] == %*{"name": "viewSEG", "version": "9.9"}
      doAssert init["instructions"] == %Instructions
      doAssert init["capabilities"] == %*{"tools": {"listChanged": false},
        "prompts": {"listChanged": false}}, "initialize prompt capabilities for " & asked
      doAssert request("tools/list")["result"] == parseJson(list)

      for params in [nil, newJObject(), metadata]:
        let reply = request("prompts/list", params)
        doAssert reply{"result"} == %*{"prompts": descriptors}, "prompts/list: " & $reply
      for guide in promptItems():
        let retrieved = %*{"description": guide.description, "messages": [
          {"role": "user", "content": {"type": "text", "text": guide.body}}]}
        for params in [%*{"name": guide.name}, %*{"name": guide.name, "arguments": {}},
            %*{"name": guide.name, "_meta": metadata["_meta"]}]:
          let reply = request("prompts/get", params)
          doAssert reply{"result"} == retrieved, "prompts/get: " & $reply

      let name = descriptors[0]["name"].getStr
      for (meth, params) in [("prompts/list", newJArray()), ("prompts/get", newJArray()),
          ("prompts/list", %*{"cursor": "next"}), ("prompts/list", %*{"cursor": nil}),
          ("prompts/get", nil), ("prompts/get", %*{}), ("prompts/get", %*{"name": 7}),
          ("prompts/get", %*{"name": "unknown-guide"}), ("prompts/get", %*{"name": name & " "}),
          ("prompts/get", %*{"name": name, "arguments": []}),
          ("prompts/get", %*{"name": name, "arguments": nil}),
          ("prompts/get", %*{"name": name, "arguments": "text"}),
          ("prompts/get", %*{"name": name, "arguments": {"extra": "x"}})]:
        let reply = request(meth, params)
        doAssert reply{"error", "code"}.getInt == InvalidParams and
          reply{"error", "message"}.getStr.len > 0 and not reply.hasKey("result"),
          "invalid params for " & meth & " " & $params & ": " & $reply

      for meth in ["resources/list", "resources/templates/list", "resources/read",
          "resources/subscribe", "resources/unsubscribe", "prompts/unknown"]:
        let reply = request(meth)
        doAssert reply{"error", "code"}.getInt == MethodNotFound and
          reply{"error", "message"}.getStr == "Unknown method \"" & meth & "\"", $reply
      for meth in ["prompts/list", "prompts/get"]:
        doAssert dispatch(%*{"jsonrpc": "2.0", "method": meth, "params": []}) == "",
          "prompt notification answered: " & meth
      doAssert dispatch(%*{"jsonrpc": "2.0", "id": 17, "result": {}}) == ""

  block readmePromptPlatforms:
    const readme = staticRead("../README.md")
    const guide = staticRead("../docs/agent-control.md")
    doAssert "[Agent control](docs/agent-control.md)" in readme,
      "the README should link to the agent-control guide"
    doAssert "offline prompt bridge works on Linux and macOS" in guide and
      "Agent control works on Linux only" in guide,
      "the agent-control guide should name the available platforms"

  block schemaFromCommand:
    let s = commandSchema()
    doAssert s["type"].getStr == "object" and s["required"] == %*["kind"]
    doAssert s["additionalProperties"].getBool == false
    var kinds: HashSet[string]
    for k in s["properties"]["kind"]["enum"]: kinds.incl k.getStr
    doAssert "backup database" in kinds and needOf(newCommand(ckBackupDatabase)) == nKeep and
      ckBackupDatabase notin RaisedWithoutProject, "a project database backup is offered at keep"
    doAssert "store reference" in kinds and needOf(newCommand(ckStoreReference)) == nKeep and
      ckStoreReference in RaisedWithoutProject, "archive storage outside a project needs write"
    for k in CommandKind:
      doAssert (k in Offered) == ($k in kinds), $k
      # each kind decided on: offered, or refused as writing a file or as a
      # preference; one that is neither (a kind added later) is refused
      doAssert ord(k in Offered) + ord(k in WritesAFile) + ord(k in Preferences) == 1,
        "\"" & $k & "\" is not decided on: offer it to agents in remote/schema, or refuse it"
    doAssert "export messages" notin kinds and "settings" notin kinds and "sort" in kinds
    for k in Offered:
      doAssert Docs.kinds.getOrDefault($k).len > 0, "no description of the command \"" & $k & "\""
    for f in commandFields():
      doAssert Docs.fields.getOrDefault(f.name).len > 0, "no description of \"" & f.name & "\""
      doAssert s["properties"].hasKey(f.name), f.name
      doAssert "Used by" in s["properties"][f.name]["description"].getStr
    # each kind names only the fields it uses (one branch is shared by thirteen)
    doAssert takes(ckSort) == @["panel", "order"], $takes(ckSort)
    doAssert ckCorrelate in Offered and takes(ckCorrelate) == @["panel", "correlate"],
      $takes(ckCorrelate)
    doAssert takes(ckTimeShift) == @["panel", "edited", "on", "ms"], $takes(ckTimeShift)
    doAssert takes(ckShowFile) == @["panel", "path", "listFolder"], $takes(ckShowFile)
    doAssert takes(ckClearSelection).len == 0
    # the map's commands are a user's in a window: offered, each with its own fields
    for k in [ckMapView, ckMapBack, ckMapLayer, ckSelectPoints, ckHoverPoints, ckShowPoints]:
      doAssert k in Offered and $k in kinds and Docs.kinds.getOrDefault($k).len > 0, $k
    doAssert takes(ckMapView) == @["mapView", "mapRemember"], $takes(ckMapView)
    doAssert takes(ckMapLayer) == @["mapLayer", "shown", "mapScale"], $takes(ckMapLayer)
    doAssert takes(ckSelectPoints) == @["points", "pointMode", "zoomMap", "jump"], $takes(ckSelectPoints)
    doAssert ckSelectShotRows in Offered and takes(ckSelectShotRows) ==
      @["shotRows", "shotTraces"], $takes(ckSelectShotRows)
    doAssert takes(ckHoverPoints) == @["points"] and
      takes(ckShowPoints) == @["points", "shotPath"], $takes(ckShowPoints)
    # Survey imports and trace matching share the window's command.
    for k in [ckJoin, ckSelectUnmatched]:
      doAssert k in Offered and $k in kinds and Docs.kinds.getOrDefault($k).len > 0, $k
    doAssert takes(ckJoin) == @["joinFile", "joinFiles", "joinOptions", "joinUnits", "overwrite"],
      $takes(ckJoin)
    doAssert s["properties"]["overwrite"]["type"].getStr == "boolean"
    doAssert takes(ckSelectUnmatched) == @["unmatchedOf"], $takes(ckSelectUnmatched)
    # what the Headers window has on screen: read off the UI thread, nothing changed
    doAssert ckInspect in Offered and "headers shown" in kinds and
      takes(ckInspect) == @["inspect", "table"], $takes(ckInspect)
    doAssert s["properties"]["inspect"]["items"]["enum"] ==
      %*["record headers", "trace headers", "trace samples", "trace table"]
    # core's bounds, stated
    let gainDb = s["properties"]["display"]["properties"]["gainDb"]
    doAssert gainDb["maximum"].getFloat == MaxGainDb and gainDb["minimum"].getFloat == -MaxGainDb
    doAssert s["properties"]["display"]["properties"]["mode"]["enum"] ==
      %*["density", "wiggle", "wiggle over density"]
    # decoded as given, refused where it is wrong
    var problems: seq[string]
    var c = newCommand(ckSort)
    decodeFields(parseJson("""{"kind":"sort","panel":2,"order":[{"field":"channel",
    "descending":true},{"field":"FFID"}]}"""), c, problems)
    doAssert problems.len == 0 and int(c.panel) == 2 and c.order == @[SortKey(field: hfChannel,
      descending: true), SortKey(field: hfRecord)], $problems
    # a name that is no built-in field is a vendor field of the file
    decodeFields(parseJson("""{"order":[{"field":"nope","descending":true}]}"""), c, problems)
    doAssert problems.len == 0 and c.order == @[vendorKey("nope", true)], $problems
    for (text, want) in [("""{"panel":"one"}""", "panel: an integer, not a string"),
        ("""{"order":[{"field":3}]}""", "order[0].field: a header's name, not a number"),
        ("""{"order":[{"feld":"FFID"}]}""", "order[0]: no field \"feld\""),
        ("""{"gather":1}""", "\"sort\" takes no field \"gather\""),
        ("""{"order":{}}""", "order: an array, not an object")]:
      problems.setLen 0
      var d = newCommand(ckSort)
      decodeFields(parseJson(text), d, problems)
      doAssert problems.len == 1 and want in problems[0], text & ": " & $problems
    # an agent names the receiver gather's sensor by its kind; its format is not given
    var g = newCommand(ckReceiverGather)
    problems.setLen 0
    decodeFields(parseJson("""{"gatherComponent":1,"gatherKind":"hydrophone"}"""), g, problems)
    doAssert problems.len == 0 and g.gatherKind == ckHydrophone and
      g.gatherFamily == sfNotGiven and g.gatherComponent == 1, $problems
    doAssert s["properties"]["gatherKind"]["enum"] ==
      %*["other", "hydrophone", "vertical", "inline", "crossline"]
    var k: CommandKind
    doAssert kindOf(parseJson("""{"kind":"Show File"}"""), k) == "" and k == ckShowFile
    doAssert kindOf(parseJson("""{"kind":"export messages"}"""), k) == "",
      "export messages was refused before the door"

    doAssert "preferences" in kindOf(parseJson("""{"kind":"settings"}"""), k)
    doAssert "no command" in kindOf(parseJson("""{"kind":"rm -rf"}"""), k)
    doAssert kindOf(parseJson("[]"), k).len > 0 and kindOf(parseJson("{}"), k).len > 0
    # NaN is null both ways
    doAssert $toJson(DisplaySettings().fixedClip) == "null"
    var d = DisplaySettings(fixedClip: 3)
    problems.setLen 0
    decode(parseJson("""{"fixedClip":null,"gainDb":-6}"""), d, "display", problems)
    doAssert problems.len == 0 and d.fixedClip != d.fixedClip and d.gainDb == -6

  block queuedOnlyForRemoval:
    let args = %*{"kind": "cancel job", "job": 7, "queuedOnly": true}
    var cancel = newCommand(ckCancelJob)
    var remove = newCommand(ckRemoveJob)
    var problems: seq[string]
    decodeFields(args, cancel, problems)
    doAssert takes(ckCancelJob) == @["job"] and
      problems == @["\"cancel job\" takes no field \"queuedOnly\""],
      "cancel job takes " & $takes(ckCancelJob) & " and returned " & $problems
    problems.setLen 0
    args["kind"] = %"remove job"
    decodeFields(args, remove, problems)
    doAssert takes(ckRemoveJob) == @["job", "queuedOnly"] and
      problems.len == 0 and remove.queuedOnly and remove.job == JobId(7), $problems

  block waitingWritesCannotBeRemoved:
    withFixtures fx:
      let project = fx.dir / "Job"
      let sample = fx.surveySegy()
      let input = fx.dir / "input"
      let dest = fx.dir / "output"
      createDir(input)
      createDir(dest)
      let source = input / sample.extractFilename
      moveFile(sample, source)
      var st = initAppState()
      defer: discard st.shutdown()
      st.rememberFilesIn(fx.dir / "config")
      st.apply Command(kind: ckNewProject, projectPath: project)
      doAssert st.settle(st.inProject and st.jobs.active.len == 0), "project did not open"
      backgroundGate.close()
      defer: backgroundGate.open()
      discard st.jobs.submit(JobSpec(title: "Hold writes", lane: jlBackground), holdBackground)
      let ask = BatchAsk(root: input, destRoot: dest,
        items: @[BatchItem(source: source, relative: source.extractFilename)],
        options: OutputOptions(format: ofSegy))
      let sink = BatchSink()
      let output = st.jobs.submit(outputBatchSpec(ask),
        outputBatchWork(ask, st.recordsAccess, @[], addr sink[]))
      doAssert st.jobs.info(output).get.state == jsQueued, "output write was not waiting"
      st.useLiveAgentLevel(alChange)
      let fe = Frontend()
      var failures: seq[string] = @[]
      for (id, name) in [(output, "output write")]:
        for queuedOnly in [false, true]:
          var applied = false
          let command = %*{"kind": "remove job", "job": int(id), "queuedOnly": queuedOnly}
          let answer = st.runCommand(fe, $command, applied)
          let info = st.jobs.info(id)
          if not (applied and answer.isError and
              "cannot be removed before it has finished" in answer and
              info.isSome and info.get.state == jsQueued):
            failures.add name & " with queuedOnly=" & $queuedOnly
      doAssert failures.len == 0, "waiting writes were not preserved: " & failures.join(", ")
      backgroundGate.open()
      doAssert st.settle(st.jobs.active.len == 0), "the queued writes did not finish"
      let written = st.jobs.info(output).get
      doAssert written.state == jsDone and sink.result.written == 1 and
        fileExists(dest / source.extractFilename),
        "the output file was not written: " & written.error & " " & sink.result.reason

  when HaveCoords:
    block missingSurveyGrids:
      withFixtures fx:
        let path = fx.dir / "texas.s"
        let header = SpsHeader(code: "00", description: "SPS format version num.", data: "SPS 2.1;")
        let point = SpsPoint(kind: pkSource, line: 1, point: 1, index: 1, code: "G1",
          easting: 2_100_000, northing: 500_000)
        doAssert writeSps(SpsFile(headers: @[header], points: @[point]), path).len == 0
        let project = fx.dir / "job"
        var st = initAppState()
        defer: st.shutdown()
        st.rememberFilesIn(fx.dir / "config")
        st.apply Command(kind: ckNewProject, projectPath: project)
        doAssert st.settle(st.project.dir == project and st.recordsStatus.state == ssReady),
          "the project's records database did not open"
        st.apply Command(kind: ckProjectCrs, crsCode: "EPSG:2277")
        st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: path,
          code: "EPSG:32039", byHand: true))
        var chosen = CrsDef()
        doAssert st.settle(st.mapCrs.isSome and st.crsChoices.chosenFor(path, chosen)),
          "the project and source file should have a coordinate system"
        st.apply Command(kind: ckJoin, joinFile: NoSession,
          joinFiles: @[JoinFile(path: path, kind: jkSps)])
        doAssert st.settle(st.project.surveyHeld and st.project.survey == srLoaded and
          st.jobs.active.len == 0), "the survey was not held by the project"
        doAssert st.surveyMissingGrids.len == 2, "the survey should need both grids"
        let expected = %*[
          {"name": "us_noaa_nadcon5_nad27_nad83_1986_conus.tif",
            "url": "https://cdn.proj.org/us_noaa_nadcon5_nad27_nad83_1986_conus.tif"},
          {"name": "us_noaa_conus.tif", "url": "https://cdn.proj.org/us_noaa_conus.tif"}]
        let fe = Frontend()
        template checkGrids(expectedGrids: JsonNode) =
          let p = st.stateReport(fe, """{"parts":["project"],"limit":1}""").body
          let s = st.stateReport(fe, """{"parts":["survey"],"limit":1}""").body
          let projectGrids = p["project"]["survey"].getOrDefault("missingGrids")
          let surveyGrids = s.getOrDefault("surveyMissingGrids")
          doAssert (projectGrids, surveyGrids) == (expectedGrids, expectedGrids),
            "project and survey should give the same missing grid names and URLs: " & $p & " " & $s
          doAssert s["survey"].kind == JArray, "the survey part should still list map layers"
        checkGrids(expected)
        st.apply Command(kind: ckClearSurvey)
        doAssert st.settle(not st.surveyInEffect)
        checkGrids(newJArray())

  block surveyPreviewIsLocal:
    var st = initAppState()
    defer: st.shutdown()
    st.useLiveAgentLevel(alLook)
    var applied = false
    let reply = st.runCommand(Frontend(), $(%*{"kind": "preview survey file"}), applied)
    doAssert not applied and reply.isError and "no command" in reply,
      "the Import survey preview is offered as a command"

  block resetSettingsPermanentlyRefused:
    var st = initAppState()
    defer: st.shutdown()
    for level in [alWrite, alLook, alChange, alKeep]:
      st.useLiveAgentLevel(level)
      var applied = false
      let reply = parseJson(st.runCommand(Frontend(), """{"kind":"reset settings"}""", applied))
      let message = reply["content"][0]["text"].getStr
      doAssert not applied and reply["isError"].getBool and
        message == "refused: \"reset settings\": The user does this in the window.",
        $level & ": " & message

  block mapFilters:
    withFixtures fx:
      let path = fx.dir / SettingsFileName
      var st = initAppState()
      defer: st.shutdown()
      st.keepSettingsIn(fx.dir, loadSettings(path))
      let fe = Frontend()
      let command = """{"kind":"map filters","mapFilters":["noisy","DC offset"]}"""
      var applied = false
      let answer = st.runCommand(fe, command, applied)
      doAssert applied and not answer.isError, "map filters failed at keep: " & answer
      let map = st.stateReport(fe, """{"parts":["map"]}""").body["map"]
      doAssert not map.hasKey("explain"), "an empty map has an explanation"
      let filters = map["filters"]
      doAssert filters.len == 2 and filters.hasKey("noisy") and filters.hasKey("DC offset")
      doAssert answer.body["filters"] == filters
      let noRecord = %*{"kind": "map filters", "mapFilters": ["noisy", "killed"]}
      doAssert not st.runCommand(fe, $noRecord, applied).isError
      let noRecordFilters = st.stateReport(fe, """{"parts":["map"]}""").body["map"]["filters"]
      for name in ["noisy", "killed"]:
        doAssert noRecordFilters[name]["state"] == %"not checked" and
          "no record is shown" in noRecordFilters[name]["note"].getStr,
          name & " without a record: " & $noRecordFilters[name]
      doAssert not st.runCommand(fe, command, applied).isError
      let schema = commandSchema()["properties"]
      doAssert %"map filters" in schema["kind"]["enum"]
      doAssert schema["mapFilters"]["items"]["enum"].len == 24
      doAssert %"low SNR" in schema["mapFilters"]["items"]["enum"]
      for level in [alChange, alLook]:
        st.useLiveAgentLevel(level)
        applied = false
        let refused = st.runCommand(fe, """{"kind":"map filters","mapFilters":[]}""", applied)
        doAssert not applied and refused.isError and "needs keep" in refused and
          "this run is at " & agentLevelWord(level) in refused, "map filters door: " & refused
        st.apply Command(kind: ckMapFilters, origin: coAgent, mapFilters: {})
        doAssert st.settings.map.filters == {mfNoisy, mfDcOffset}, "map filters core gate"
      st.flushFiles()
      doAssert loadSettings(path).settings.map.filters == {mfNoisy, mfDcOffset}
      st.useLiveAgentLevel(alKeep)
      let unchanged = st.runCommand(fe, """{"kind":"map filters"}""", applied)
      doAssert applied and not unchanged.isError and unchanged.body["filters"] == filters
      let snr = st.runCommand(fe, """{"kind":"map filters","mapFilters":["low SNR"]}""", applied)
      doAssert not snr.isError and "Minimum SNR" in snr.body["filters"]["low SNR"]["note"].getStr
      st.flushFiles()
      doAssert loadSettings(path).settings.map.filters == {mfLowSnr},
        "low SNR filter preference did not round trip"
      let cleared = st.runCommand(fe, """{"kind":"map filters","mapFilters":[]}""", applied)
      doAssert applied and not cleared.isError and cleared.body["filters"].len == 0
      doAssert not st.stateReport(fe, """{"parts":["map"]}""").body["map"].hasKey("filters")
      st.flushFiles()
      doAssert loadSettings(path).settings.map.filters == {}

  block theMapFilterGuide:
    # the guide's own calls: the explanation at look, the change refused at change, and at keep
    # one filter turned on while another stays on
    let calls = MapFilterGuide.split("```json")[1 .. ^1].mapIt(parseJson(it.split("```", 1)[0]))
    doAssert calls.mapIt(it["name"].getStr) == @["state", "command", "wait", "state"]
    let (look, change, wait, again) = (calls[0], calls[1], calls[2], calls[3])
    withFixtures fx:
      let path = fx.dir / SettingsFileName
      var st = initAppState()
      defer: st.shutdown()
      st.keepSettingsIn(fx.dir, loadSettings(path))
      let fe = Frontend()
      var cfg = st.settings
      cfg.map.filters = {mfNoisy}
      st.apply Command(kind: ckSettings, settings: cfg)
      proc option(map: JsonNode; id: string): JsonNode =
        map["options"].elems.filterIt(it["id"].getStr == id)[0]
      st.useLiveAgentLevel(alLook)
      let first = st.stateReport(fe, $look["arguments"]).body
      doAssert first["agent"]["level"].getStr == "look"
      let killed = first["map"].option("map.filter.killed")
      for name in ["label", "value", "explain", "available"]:
        doAssert "`" & name & "`" in MapFilterGuide and killed.hasKey(name), name
      doAssert killed["label"].getStr == "Killed" and killed["value"].getStr == "off" and
        killed["explain"].getStr.len > 0 and killed["available"].getBool, $killed
      let blocked = first["map"].option("map.filter.noisy")
      doAssert "`whyNot`" in MapFilterGuide and not blocked["available"].getBool and
        "no record is shown" in blocked["whyNot"].getStr, $blocked
      var applied = false
      st.useLiveAgentLevel(alChange)
      let refused = st.runCommand(fe, $change["arguments"], applied)
      doAssert not applied and refused.isError and "needs keep" in refused, refused
      doAssert st.settings.map.filters == {mfNoisy}
      st.useLiveAgentLevel(alKeep)
      doAssert toSeq(first["map"]["filters"].keys) == @["noisy"]
      let done = st.runCommand(fe, $change["arguments"], applied)
      doAssert applied and not done.isError, done
      var seconds = 0.0
      doAssert waitArgs($wait["arguments"], seconds) == ""
      doAssert st.settle(busy(st, fe).len == 0), $busy(st, fe)
      let map = st.stateReport(fe, $again["arguments"]).body["map"]
      doAssert map.option("map.filter.noisy")["value"].getStr == "on" and
        map.option("map.filter.killed")["value"].getStr == "on",
        "the guide's change did not keep the other filter: " & $map["filters"]
      let entry = map["filters"]["killed"]
      for name in ["state", "count", "note"]:
        doAssert "`" & name & "`" in MapFilterGuide and entry.hasKey(name), name
      doAssert entry["state"].getStr == "not checked" and
        "no record is shown" in entry["note"].getStr, $entry
      st.flushFiles()
      doAssert loadSettings(path).settings.map.filters == {mfNoisy, mfKilled},
        "the saved set is not the guide's"

  block mapFiltersWithoutGather:
    withFixtures fx:
      let source = currentSourcePath.parentDir.parentDir / "samples" / "land" / "shots.sgy"
      let path = fx.dir / "headers only.sgy"
      writeFile(path, readFile(source)[0 ..< 10_000])
      var st = initAppState()
      defer: st.shutdown()
      st.rememberFilesIn(fx.dir)
      let fe = Frontend()
      var applied = false
      let opened = st.runCommand(fe, $(%*{"kind": "show file", "path": path}), applied)
      doAssert applied and not opened.isError, opened
      doAssert st.settle(st.sessions.len == 1), "the header-only file did not open"
      var recordFilters: seq[string] = @[]
      for f in MapFilter:
        if f notin {mfDead, mfSpreadDiffers}: recordFilters.add $f
      let answer = st.runCommand(fe, $(%*{"kind": "map filters", "mapFilters": recordFilters}),
        applied)
      doAssert applied and not answer.isError, answer
      let replyFilters = answer.body["filters"]
      let mapFilters = st.stateReport(fe, """{"parts":["map"]}""").body["map"]["filters"]
      for name in recordFilters:
        let note = if name == $mfLowSnr: "set Minimum SNR (dB)" else: "no record is shown"
        for filters in [replyFilters, mapFilters]:
          doAssert filters[name]["state"] == %"not checked" and note in filters[name][
              "note"].getStr,
            name & " without a gather: " & $filters[name]
      doAssert st.filterHits[mfDead].state == fsOff,
        "a disabled record filter must stay off"
      let signature = vibFile(fx.dir, "signature.VIB")
      var signatureState = initAppState()
      defer: signatureState.shutdown()
      signatureState.apply Command(kind: ckMapFilters, origin: coWindow,
        mapFilters: {mfNoisy, mfKilled})
      signatureState.apply Command(kind: ckShowFile, panel: MainPanel, path: signature)
      doAssert signatureState.settle(signatureState.sessions.len == 1 and
        signatureState.sessions[0].isSignature),
        "the signature file did not open"
      let signatureFilters = signatureState.stateReport(fe,
        """{"parts":["map"]}""").body["map"]["filters"]
      doAssert signatureFilters["noisy"]["state"] == %"done" and
        signatureFilters["noisy"]["note"] == %"does not apply to a signature file",
        "signature noise filter: " & $signatureFilters["noisy"]

  block noiseOptions:
    withFixtures fx:
      let settingsPath = fx.dir / SettingsFileName
      var st = initAppState()
      defer: st.shutdown()
      st.keepSettingsIn(fx.dir, loadSettings(settingsPath))
      var settings = st.settings
      settings.noise = NoiseSettings(steps: 4, allLines: true, templateOnly: false)
      settings.map.filters = {mfNoisy}
      st.apply Command(kind: ckSettings, settings: settings)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: fx.noisyShot("shot.sgy"))
      doAssert st.settle(st.recordQc.noise.ready and st.filterHits[mfNoisy].state == fsDone)
      let fe = Frontend()
      var applied = false
      let command = """{"kind":"noise options","noiseOptions":{"choice":"radius","radius":50}}"""
      let answer = st.runCommand(fe, command, applied)
      doAssert applied and not answer.isError, "noise options failed at keep: " & answer
      let fields = commandSchema()["properties"]["noiseOptions"]["properties"]
      doAssert fields.len == 3 and fields["choice"]["enum"] == %*["auto", "time", "radius", "steps"]
      for field in ["edgeMs", "radius"]:
        doAssert fields[field]["type"] == %"number" and fields[field]["exclusiveMinimum"] == %0
      let expected = NoiseSettings(choice: ncRadius, radius: 50, steps: 4, allLines: true,
        templateOnly: false)
      doAssert st.settings.noise == expected, "noise options changed an omitted field"
      doAssert st.filterHits[mfNoisy].state == fsComputing, "noise options did not restart map QC"
      doAssert st.settle(st.recordQc.noise.ready and st.recordQc.noise.asked == expected and
        st.filterHits[mfNoisy].state == fsDone), "map QC did not use the new noise options"
      st.flushFiles()
      doAssert loadSettings(settingsPath).settings.noise == expected
      for (field, bad) in [("radius", "-1"), ("radius", "null"), ("edgeMs", "0")]:
        let invalid = """{"kind":"noise options","noiseOptions":{"choice":"steps","""" &
          field & "\":" & bad & "}}"
        let refused = st.runCommand(fe, invalid, applied)
        doAssert refused.isError and "noiseOptions." & field in refused,
          "noise options accepted " & field & "=" & bad
        doAssert st.settings.noise == expected and st.keptSettings.noise == expected
      st.apply Command(kind: ckNoiseOptions, origin: coAgent,
        noiseOptions: NoiseOptions(choice: nocSteps, radius: Inf))
      doAssert st.settings.noise == expected and st.keptSettings.noise == expected,
        "noise options accepted an infinite radius"
      for level in [alChange, alLook]:
        st.useLiveAgentLevel(level)
        applied = false
        let refused = st.runCommand(fe, command, applied)
        doAssert not applied and refused.isError and "needs keep" in refused and
          "this run is at " & agentLevelWord(level) in refused, "noise options door: " & refused
        st.apply Command(kind: ckNoiseOptions, origin: coAgent,
          noiseOptions: NoiseOptions(choice: nocSteps, radius: 20))
        doAssert st.settings.noise == expected and st.keptSettings.noise == expected,
          "noise options core gate"
      st.useLiveAgentLevel(alKeep)
      let partial = """{"kind":"noise options","noiseOptions":{"edgeMs":0.0001}}"""
      doAssert not st.runCommand(fe, partial, applied).isError
      let updated = NoiseSettings(choice: ncRadius, edgeMs: 0.0001, radius: 50, steps: 4,
        allLines: true, templateOnly: false)
      doAssert st.settings.noise == updated, "noise edge-only edit changed the radius or choice"
      st.flushFiles()
      doAssert loadSettings(settingsPath).settings.noise == updated,
        "a positive finite noise time did not survive reloading settings"

      var invalid = st.settings
      invalid.noise.edgeMs = 0
      invalid.noise.radius = -1
      var problems: seq[string]
      let restored = readSettings(settingsDocument(invalid), settingsPath, st.settings, problems)
      doAssert restored.noise == updated and problems.len == 2,
        "settings file accepted nonpositive noise values"

      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "project")
      doAssert st.settle(st.inProject and st.projectOpening.len == 0)
      let projectNoise = NoiseSettings(choice: ncTime, edgeMs: 125)
      st.apply Command(kind: ckQcLimits, qcSetNoise: true, qcNoise: projectNoise)
      let projectLimits = st.project.doc.qcLimits
      let projectKey = st.qualityInputsKey
      let global = """{"kind":"noise options","noiseOptions":{"choice":"steps","radius":1e13}}"""
      doAssert not st.runCommand(fe, global, applied).isError
      doAssert st.settings.noise.choice == ncSteps and st.settings.noise.radius == 1e13
      doAssert st.project.doc.qcLimits == projectLimits and st.noiseInEffect == projectNoise and
        st.qualityInputsKey == projectKey, "global noise options changed the project override"
      st.flushFiles()
      doAssert loadSettings(settingsPath).settings.noise.radius == 1e13,
        "a positive finite noise radius did not survive reloading settings"

  block headersOptions:
    withFixtures fx:
      let settingsPath = fx.dir / SettingsFileName
      var st = initAppState()
      defer: st.shutdown()
      st.keepSettingsIn(fx.dir, loadSettings(settingsPath))
      let fe = Frontend()
      var applied = false
      let command = """{"kind":"headers options",
        "headersOptions":{"followPointer":false,"tableScope":"file"}}"""
      let answer = st.runCommand(fe, command, applied)
      doAssert applied and not answer.isError, "headers options failed at keep: " & answer
      var expected = HeadersView(followPointer: false, tableScope: tsFile)
      doAssert st.settings.headers == expected, "headers options changed an omitted field"
      let full = %*{"kind": "headers options", "headersOptions": {"tab": "Trace table",
        "traceTab": "Data", "asDisplayed": true, "columns": ["Description", "Name"],
        "tableFields": ["keys.channel", "trace.sourceX"]}}
      doAssert not st.runCommand(fe, $full, applied).isError
      expected = HeadersView(tab: htTable, traceTab: ttData, followPointer: false,
        asDisplayed: true, columns: {hcDescription, hcName},
        tableFields: @["keys.channel", "trace.sourceX"], tableScope: tsFile)
      doAssert st.settings.headers == expected and st.keptSettings.headers == expected
      st.flushFiles()
      doAssert loadSettings(settingsPath).settings.headers == expected,
        "headers options were not saved"

      let headers = st.stateReport(fe, """{"parts":["headers"]}""").body["headers"]
      doAssert headers{"columns"} == %*["Description", "Name"] and
        headers{"tableFields"} == %*["keys.channel", "trace.sourceX"] and
        headers{"tableScope"} == %"file", "headers state lacks the saved options: " & $headers
      const saved = ["headers.tab", "headers.trace-tab", "headers.follow-pointer",
        "headers.as-displayed", "headers.columns", "headers.table-fields", "headers.table-scope"]
      var ids: seq[string]
      for option in headers["options"]:
        ids.add option["id"].getStr
        if ids[^1] in saved:
          doAssert "headers options" in option["change"].getStr and
            "Requires keep" in option["change"].getStr, "headers option change: " & $option
      for id in saved:
        doAssert id in ids, "the saved option row is gone: " & id
      let overview = st.stateReport(fe, "{}").body["headers"]["options"]
      doAssert overview.mapIt(it["id"].getStr) == @saved, "the overview keeps its seven rows"

      let fields = commandSchema()["properties"]["headersOptions"]["properties"]
      doAssert fields.len == 7 and fields["tableScope"]["enum"] == %*["record", "file"]
      doAssert fields["tableFields"]["maxItems"] == %MaxTableColumns and
        fields["tableFields"]["uniqueItems"] == %true and
        fields["tableFields"]["items"]["minLength"] == %1 and
        fields["tableFields"]["items"]["maxLength"] == %MaxTableFieldName

      var many: seq[string]
      for i in 0 .. MaxTableColumns: many.add "trace.field" & $i
      for (field, bad, why) in [
          ("columns", %*["Name"], "Description is always shown"),
          ("columns", %*[], "Description is always shown"),
          ("tableFields", %many, $MaxTableColumns & " columns at most"),
          ("tableFields", %*["keys.record", "keys.record"], "given twice"),
          ("tableFields", %*[""], "not a field's name"),
          ("tableFields", %*["a\nb"], "not a field's name"),
          ("tableFields", %*[repeat('a', MaxTableFieldName + 1)], "not a field's name"),
          ("tableScope", %"line", "tableScope"),
          ("tab", %"Graph", "tab")]:
        var options = %*{"followPointer": true}
        options[field] = bad
        applied = false
        let refused = st.runCommand(fe,
          $(%*{"kind": "headers options", "headersOptions": options}), applied)
        doAssert refused.isError and why in refused and "headersOptions" in refused,
          "headers options accepted " & field & "=" & $bad & ": " & refused
        doAssert st.settings.headers == expected and st.keptSettings.headers == expected,
          "a refused headers edit changed something: " & field & "=" & $bad

      for level in [alChange, alLook]:
        st.useLiveAgentLevel(level)
        applied = false
        let refused = st.runCommand(fe, command, applied)
        doAssert not applied and refused.isError and "needs keep" in refused and
          "this run is at " & agentLevelWord(level) in refused, "headers options door: " & refused
        st.apply Command(kind: ckHeadersOptions, origin: coAgent, headersOptions: HeadersView())
        doAssert st.settings.headers == expected and st.keptSettings.headers == expected,
          "headers options core gate"

      # a settings file without Description: the window shows it all the same
      st.useLiveAgentLevel(alKeep)
      var bare = st.settings
      bare.headers.columns = {hcName}
      st.apply Command(kind: ckSettings, settings: bare)
      let options = st.stateReport(fe, """{"parts":["headersOptions"]}""").body["headersOptions"]
      let columns = options["columns"]
      doAssert columns == %*["Description", "Name"], "the columns array must be command-ready"
      let replaceColumns = %*{"kind": "headers options", "headersOptions": {"columns": columns}}
      let roundTrip = st.runCommand(fe, $replaceColumns, applied)
      doAssert not roundTrip.isError, roundTrip
      st.apply Command(kind: ckSettings, settings: bare)
      let repaired = st.runCommand(fe, command, applied)
      doAssert not repaired.isError, "a partial edit of a bare columns list: " & repaired
      doAssert st.settings.headers.columns == {hcDescription, hcName}

  block mapOptions:
    withFixtures fx:
      let settingsPath = fx.dir / SettingsFileName
      var st = initAppState()
      defer: st.shutdown()
      st.keepSettingsIn(fx.dir, loadSettings(settingsPath))
      let fe = Frontend()
      let edit = %*{"kind": "map options", "mapOptions": {
        "colourBy": "faults", "colourSide": "sources", "folderShots": false}}
      var applied = false
      let answer = st.runCommand(fe, $edit, applied)
      doAssert applied and not answer.isError, "map options failed at keep: " & answer
      let report = st.stateReport(fe, $(%*{"parts": ["map"]})).body["map"]
      doAssert report["colourBy"]["kind"] == %"faults"
      doAssert report["colourBy"]["side"] == %"sources"
      doAssert report["folderShots"]["shown"] == %false
      doAssert st.settings.map.colourSide == 1 and not st.settings.map.folderShots
      let shape = %*{"kind": "map options", "mapOptions": {
        "spreadTemplate": {"shape": "box", "lines": 0, "channels": 200_000,
          "inlineHalf": 1.1e12, "crosslineHalf": 1.0e-7},
        "fold": {"layer": "actual", "stored": true, "along": 25.0, "across": 30.0,
          "offsets": "0 10 20", "offsetClass": 2, "sectors": 4, "sector": 0},
        "colourComponent": "vertical"}}
      doAssert not st.runCommand(fe, $shape, applied).isError
      # With the command writing settings, the current project never received the sizes.
      st.flushFiles()
      let kept = readFile(settingsPath)
      doAssert "foldAlong" notin kept and "foldAcross" notin kept, "agent kept bins in settings"
      doAssert (st.project.doc.foldAlong, st.project.doc.foldAcross) == (25.0, 30.0),
        "agent did not change the current project's bins"
      let settings = st.settings.map
      doAssert settings.spreadTemplate.lines == 1 and settings.spreadTemplate.channels ==
        MaxTemplateChannels, "map template was not bounded"
      doAssert settings.colourSide == 1 and not settings.folderShots,
        "map options changed an omitted field"
      let partial = %*{"kind": "map options", "mapOptions": {
        "spreadTemplate": {"lines": 6}, "fold": {"sector": 2}}}
      doAssert not st.runCommand(fe, $partial, applied).isError
      let back = st.stateReport(fe, $(%*{"parts": ["map"]})).body["map"]
      let spread = back["template"]
      doAssert spread["shown"] == %false and spread["shape"] == %"box" and
        spread["lines"] == %6 and spread["channels"] == %MaxTemplateChannels and
        spread["inlineHalf"] == %1.1e12 and spread["crosslineHalf"] == %1.0e-7,
        "map template state: " & $spread
      doAssert back["fold"] == %*{"layer": "actual", "stored": true, "along": 25.0, "across": 30.0,
        "offsets": "0, 10, 20", "offsetClass": 0, "sectors": 4, "sector": 2},
        "map fold state: " & $back["fold"]
      doAssert back["colourBy"]["component"] == %"vertical"
      let rows = st.stateReport(fe, """{"parts":["mapOptions"]}""").body["mapOptions"]["options"]
      for (id, value) in [("map.fold.along", "25.0"), ("map.fold.across", "30.0")]:
        doAssert rows.elems.anyIt(it["id"].getStr == id and it["value"].getStr == value),
          "map description did not read the project bin: " & id
      for (field, value) in [("along", %(-1)), ("along", %1e-7), ("across", %1.0e20),
          ("offsetClass", %17),
          ("sector", %37), ("sectors", %1), ("offsets", %"20 10")]:
        let invalid = %*{"kind": "map options", "mapOptions": {"folderShots": true, "fold": {}}}
        invalid["mapOptions"]["fold"][field] = value
        let error = st.runCommand(fe, $invalid, applied)
        doAssert error.isError and ("mapOptions.fold." & field) in error,
          "map options accepted invalid fold " & field
        doAssert not st.settings.map.folderShots, "refused map options partly applied"
        doAssert (st.project.doc.foldAlong, st.project.doc.foldAcross) == (25.0, 30.0),
          "refused map options changed the project's bins"
      let pastClass = %*{"kind": "map options", "mapOptions": {"folderShots": true,
        "fold": {"offsetClass": 9}}}
      let pastClassError = st.runCommand(fe, $pastClass, applied)
      doAssert pastClassError.isError and "mapOptions.fold.offsetClass" in pastClassError,
        "map options accepted an offset class past the edges"
      doAssert not st.settings.map.folderShots, "refused map options partly applied"
      let pastSector = %*{"kind": "map options", "mapOptions": {"folderShots": true,
        "fold": {"sector": 5}}}
      let pastSectorError = st.runCommand(fe, $pastSector, applied)
      doAssert pastSectorError.isError and "mapOptions.fold.sector" in pastSectorError,
        "map options accepted a sector past the sectors"
      doAssert not st.settings.map.folderShots, "refused map options partly applied"
      let bothPicks = %*{"kind": "map options", "mapOptions": {"folderShots": true,
        "fold": {"offsetClass": 1, "sector": 1}}}
      let bothError = st.runCommand(fe, $bothPicks, applied)
      doAssert bothError.isError and "not both" in bothError,
        "map options accepted a class and a sector"
      doAssert not st.settings.map.folderShots, "refused map options partly applied"
      doAssert not st.runCommand(fe, $(%*{"kind": "map options", "mapOptions": {"fold": {
        "offsets": "0 10 20", "offsetClass": 1, "sector": 0}}}), applied).isError
      doAssert not st.runCommand(fe, $(%*{"kind": "map options", "mapOptions": {"fold": {
        "offsets": "0, 5, 20"}}}), applied).isError
      doAssert st.settings.map.foldOffsetClass == 1 and st.settings.map.foldSector == 0,
        "a still-valid offset class was reset"
      doAssert not st.runCommand(fe, $(%*{"kind": "map options", "mapOptions": {"fold": {
        "offsets": "0 10 20 30", "offsetClass": 3}}}), applied).isError
      doAssert not st.runCommand(fe, $(%*{"kind": "map options", "mapOptions": {"fold": {
        "offsets": "0 10"}}}), applied).isError
      doAssert st.settings.map.foldOffsets == "0, 10" and st.settings.map.foldOffsetClass == 0,
        "a change of offsets left a class that no longer exists"
      doAssert not st.runCommand(fe, $(%*{"kind": "map options", "mapOptions": {"fold": {
        "sectors": 8, "sector": 5}}}), applied).isError
      doAssert not st.runCommand(fe, $(%*{"kind": "map options", "mapOptions": {"fold": {
        "sectors": 4}}}), applied).isError
      doAssert st.settings.map.foldSectors == 4 and st.settings.map.foldSector == 0,
        "a change of sectors left a sector that no longer exists"
      doAssert not st.runCommand(fe, $(%*{"kind": "map options", "mapOptions": {"fold": {
        "sectors": 4, "sector": 2}}}), applied).isError
      doAssert not st.runCommand(fe, $(%*{"kind": "map options", "mapOptions": {"fold": {
        "offsets": "0, 10, 20", "offsetClass": 2}}}), applied).isError
      doAssert st.settings.map.foldOffsetClass == 2 and st.settings.map.foldSector == 0,
        "a class pick left the sector set"
      doAssert not st.runCommand(fe, $(%*{"kind": "map options", "mapOptions": {"fold": {
        "sector": 1}}}), applied).isError
      doAssert st.settings.map.foldOffsetClass == 0 and st.settings.map.foldSector == 1,
        "a sector pick left the class set"
      for layer in ["pre-plot", "difference", "off", "actual"]:
        let pick = %*{"kind": "map options", "mapOptions": {"fold": {"layer": layer}}}
        doAssert not st.runCommand(fe, $pick, applied).isError
        let back = st.stateReport(fe, $(%*{"parts": ["map"]})).body["map"]
        doAssert back["fold"]["layer"] == %layer, "map fold layer state: " & layer
      doAssert st.settings.map.foldActual and not st.settings.map.foldLayer and
        not st.settings.map.foldDifference
      block storedKeepsPreplot:
        let preplot = %*{"kind": "map options", "mapOptions": {
          "fold": {"layer": "pre-plot", "stored": false}}}
        doAssert not st.runCommand(fe, $preplot, applied).isError
        let stored = %*{"kind": "map options", "mapOptions": {"fold": {"stored": true}}}
        doAssert not st.runCommand(fe, $stored, applied).isError
        let map = st.settings.map
        doAssert map.foldStored and map.foldLayer and not (map.foldActual or map.foldDifference),
          "pre-plot is no longer the only fold layer"
      doAssert not st.runCommand(fe, $(%*{"kind": "map options", "mapOptions": {"fold": {
        "layer": "off", "stored": false}}}), applied).isError
      doAssert not st.runCommand(fe, $(%*{"kind": "map options", "mapOptions": {"fold": {
        "stored": true}}}), applied).isError
      doAssert st.settings.map.foldStored and st.settings.map.foldActual and
        not st.settings.map.foldLayer and not st.settings.map.foldDifference,
        "stored fold left every layer off"
      doAssert not st.runCommand(fe, $(%*{"kind": "map options", "mapOptions": {"fold": {
        "layer": "off", "stored": true}}}), applied).isError
      doAssert st.settings.map.foldStored and not st.settings.map.foldActual,
        "an explicit off layer was turned on with stored fold"
      st.flushFiles()
      let saved = loadSettings(settingsPath).settings.map
      doAssert saved == st.settings.map, "map options did not survive reload"
      var s = st.settings
      s.map.colourSide = 0
      s.map.folderShots = true
      st.apply Command(kind: ckSettings, settings: s)
      st.useLiveAgentLevel(alLook)
      applied = false
      let refused = st.runCommand(fe, $edit, applied)
      doAssert not applied and refused.isError and "needs keep" in refused and
        "this run is at look" in refused, "map options door: " & refused
      st.apply Command(kind: ckMapOptions, origin: coAgent,
        mapOptions: MapOptionEdit(folderShots: some(false)))
      doAssert st.settings.map.colourSide == 0 and st.settings.map.folderShots and
        st.keptSettings.map.folderShots, "map options core gate"

  block followLatest:
    withFixtures fx:
      let settingsPath = fx.dir / SettingsFileName
      var st = initAppState()
      defer: st.shutdown()
      st.keepSettingsIn(fx.dir, loadSettings(settingsPath))
      let fe = Frontend()
      var applied = false
      privateAccess(AppState)
      let newest = fx.surveySegy()
      st.files.entries.add FileEntry(path: newest, kind: fkSegy, status: fsSteady, isNew: true,
        modified: fromUnix(1))
      let on = %*{"kind": "follow latest", "followLatest": true}
      let answer = st.runCommand(fe, $on, applied)
      doAssert applied and not answer.isError, "follow latest failed at keep: " & answer
      doAssert st.fileList.chosen == newest, "follow latest did not choose the waiting file at once"
      doAssert st.settings.files.followLatest and st.keptSettings.files.followLatest
      let later = fx.longSpreadSegy()
      st.files.entries.add FileEntry(path: later, kind: fkSegy, status: fsSteady, isNew: true,
        modified: fromUnix(2))
      doAssert not st.runCommand(fe, $on, applied).isError
      doAssert st.fileList.chosen == newest, "follow latest chose another file when already on"
      let report = st.stateReport(fe, $(%*{"parts": ["fileList"]})).body["fileList"]
      doAssert report["followLatest"] == %true
      var filesOptions = initTable[string, JsonNode]()
      for o in report["options"]: filesOptions[o["id"].getStr] = o
      doAssert filesOptions.len == 30 and filesOptions["files.follow"]["value"] == %"on" and
        filesOptions["files.follow"]["explain"].getStr.len > 0 and
        "follow latest" in filesOptions["files.follow"]["change"].getStr,
        "the files part lists every option with its value: " & $report["options"]
      doAssert filesOptions["files.sort"]["value"].getStr == "default"
      doAssert filesOptions["files.treat-as.automatic"]["value"].getStr == "on"
      doAssert not filesOptions["files.signatures"]["available"].getBool and
        filesOptions["files.signatures"]["whyNot"].getStr == "The listing holds no signature files"
      st.flushFiles()
      doAssert loadSettings(settingsPath).settings.files.followLatest
      let off = %*{"kind": "follow latest", "followLatest": false}
      st.useLiveAgentLevel(alLook)
      applied = false
      let refused = st.runCommand(fe, $off, applied)
      doAssert not applied and refused.isError and "needs keep" in refused and
        "this run is at look" in refused, "follow latest door: " & refused
      st.apply Command(kind: ckFollowLatest, origin: coAgent, followLatest: false)
      doAssert st.settings.files.followLatest and st.keptSettings.files.followLatest,
        "follow latest core gate"
      st.useLiveAgentLevel(alKeep)
      doAssert not st.runCommand(fe, $off, applied).isError
      doAssert not st.settings.files.followLatest and not st.keptSettings.files.followLatest
      var settings = st.settings
      settings.files.followLatest = true
      st.apply Command(kind: ckSettings, settings: settings)
      doAssert st.fileList.chosen == later, "the window did not choose the waiting file at once"
      let missing = st.runCommand(fe, $(%*{"kind": "follow latest"}), applied)
      doAssert missing.isError and "followLatest is required" in missing,
        "follow latest accepted a missing value"

  block shotLogOptions:
    withFixtures fx:
      let settingsPath = fx.dir / SettingsFileName
      var st = initAppState()
      defer: st.shutdown()
      st.keepSettingsIn(fx.dir, loadSettings(settingsPath))
      let fe = Frontend()
      var applied = false
      let command = """{"kind":"shot log options","shotLogOptions":{"followPlot":true}}"""
      let answer = st.runCommand(fe, command, applied)
      doAssert applied and not answer.isError, "shot log options failed at keep: " & answer
      doAssert st.settings.shotLog.followPlot and st.keptSettings.shotLog.followPlot
      let empty = """{"kind":"shot log options","shotLogOptions":{}}"""
      doAssert not st.runCommand(fe, empty, applied).isError
      doAssert st.settings.shotLog.followPlot, "shot log options changed an omitted field"
      st.flushFiles()
      doAssert loadSettings(settingsPath).settings.shotLog.followPlot,
        "shot log options were not saved"
      let report = st.stateReport(fe, """{"parts":["shotLog"]}""").body{"shotLog"}
      doAssert report{"followPlot"} == %true, "shot log state: " & $report
      let option = report["options"][0]
      doAssert option["id"] == %"shot-log.follow-plot" and option["value"] == %"on" and
        "shot log options" in option["change"].getStr and
        "Requires keep" in option["change"].getStr, "shot log option: " & $option
      let off = """{"kind":"shot log options","shotLogOptions":{"followPlot":false}}"""
      for level in [alChange, alLook]:
        st.useLiveAgentLevel(level)
        applied = false
        let refused = st.runCommand(fe, off, applied)
        doAssert not applied and refused.isError and "needs keep" in refused and
          "this run is at " & agentLevelWord(level) in refused, "shot log options door: " & refused
        st.apply Command(kind: ckShotLogOptions, origin: coAgent, shotLogOptions: ShotLogView())
        doAssert st.settings.shotLog.followPlot and st.keptSettings.shotLog.followPlot,
          "shot log options core gate"
      st.useLiveAgentLevel(alKeep)
      doAssert not st.runCommand(fe, off, applied).isError
      st.flushFiles()
      doAssert not st.settings.shotLog.followPlot and
        not loadSettings(settingsPath).settings.shotLog.followPlot

  block componentColours:
    withFixtures fx:
      let settingsPath = fx.dir / SettingsFileName
      var initial = loadSettings(settingsPath)
      # Only a settings file gives a colour that is not opaque.
      initial.settings.componentColours[0] = Rgba(r: 1, g: 2, b: 3, a: 128)
      var st = initAppState()
      defer: st.shutdown()
      st.keepSettingsIn(fx.dir, initial)
      let fe = Frontend()
      var applied = false
      var expected = initial.settings.componentColours
      let command = """{"kind":"component colours","componentColours":{"vertical":"#ff0000"}}"""
      let answer = st.runCommand(fe, command, applied)
      doAssert applied and not answer.isError, "component colours failed at keep: " & answer
      expected[1] = Rgba(r: 255, g: 0, b: 0, a: 255)
      doAssert st.settings.componentColours == expected and
        st.keptSettings.componentColours == expected,
        "component colours changed an omitted field: " & $st.settings.componentColours
      st.flushFiles()
      doAssert loadSettings(settingsPath).settings.componentColours == expected,
        "component colours were not saved"
      # The window's hex rule: without "#", three digits, spaces round it, alpha made opaque.
      let others = %*{"kind": "component colours", "componentColours": {
        "hydrophone": "0A0b0C", "inline": "#f80", "crossline": " #11223344 "}}
      let took = st.runCommand(fe, $others, applied)
      doAssert not took.isError, "component colours did not take: " & took
      expected[0] = Rgba(r: 10, g: 11, b: 12, a: 255)
      expected[2] = Rgba(r: 255, g: 136, b: 0, a: 255)
      doAssert st.settings.componentColours[3] == Rgba(r: 0x11, g: 0x22, b: 0x33, a: 255),
        "component colours kept an alpha"
      expected[3] = Rgba(r: 0x11, g: 0x22, b: 0x33, a: 255)
      doAssert st.settings.componentColours == expected, $st.settings.componentColours
      let report = st.stateReport(fe, """{"parts":["componentColours"]}""").body{
        "componentColours"}
      doAssert report{"hydrophone"} == %"#0a0b0c" and report{"vertical"} == %"#ff0000" and
        report{"inline"} == %"#ff8800" and report{"crossline"} == %"#112233",
        "component colours state: " & $report
      doAssert report["options"].len == 4
      let option = report["options"][1]
      doAssert option["id"] == %"component-colours.vertical" and option["value"] == %"#ff0000" and
        "component colours" in option["change"].getStr and
        "Requires keep" in option["change"].getStr, "component colour option: " & $option
      let fields = commandSchema()["properties"]["componentColours"]["properties"]
      for name in ["hydrophone", "vertical", "inline", "crossline"]:
        doAssert fields[name]{"pattern"}.getStr.len > 0, "component colour schema: " & name
      for bad in ["#12345", "red", ""]:
        let refused = st.runCommand(fe, $(%*{"kind": "component colours",
          "componentColours": {"hydrophone": "#000000", "crossline": bad}}), applied)
        doAssert refused.isError and "componentColours.crossline" in refused,
          "component colours accepted \"" & bad & "\": " & refused
        doAssert st.settings.componentColours == expected and
          st.keptSettings.componentColours == expected, "a refused command changed a colour"
      let black = """{"kind":"component colours","componentColours":{"vertical":"#000000"}}"""
      for level in [alChange, alLook]:
        st.useLiveAgentLevel(level)
        applied = false
        let refused = st.runCommand(fe, black, applied)
        doAssert not applied and refused.isError and "needs keep" in refused and
          "this run is at " & agentLevelWord(level) in refused,
          "component colours door: " & refused
        st.apply Command(kind: ckComponentColours, origin: coAgent,
          componentColours: ComponentColourOptions(hydrophone: "#000", vertical: "#000",
            inline: "#000", crossline: "#000"))
        doAssert st.settings.componentColours == expected and
          st.keptSettings.componentColours == expected, "component colours core gate"

  block reportOptions:
    withFixtures fx:
      let settingsPath = fx.dir / SettingsFileName
      var st = initAppState()
      defer: st.shutdown()
      st.keepSettingsIn(fx.dir, loadSettings(settingsPath))
      let fe = Frontend()
      let folder = fx.dir / "reports"
      var applied = false
      let command = %*{"kind": "report options", "reportWindow": "missing",
        "reportOptions": {"folder": folder, "subfolders": true, "untold": "receiver"}}
      let answer = st.runCommand(fe, $command, applied)
      doAssert applied and not answer.isError, "report options failed at keep: " & answer
      let schema = commandSchema()["properties"]
      doAssert %"report options" in schema["kind"]["enum"]
      doAssert schema["reportWindow"]["enum"] == %*["quality", "missing"]
      let fields = schema["reportOptions"]["properties"]
      doAssert fields["folder"]["type"] == %"string" and fields["subfolders"]["type"] == %"boolean"
      doAssert fields["untold"]["enum"] == %*["not checked", "shot", "receiver"]

      proc options(window: string): Table[string, JsonNode] =
        let report = st.stateReport(fe, $(%*{"parts": [window]})).body
        for opt in report[window]["options"]:
          result[opt["id"].getStr] = opt

      let missing = options("missingOptions")
      doAssert missing["missing.folder"]["value"] == %folder
      doAssert missing["missing.subfolders"]["value"] == %"on"
      doAssert missing["missing.untold"]["value"] == %"receiver gathers"
      doAssert "report options" in missing["missing.folder"]["change"].getStr
      doAssert options("quality")["quality.folder"]["value"] == %"none"

      let relativeFolder = ".." / "quality"
      let qualityFolder = normalizedPath(getAppDir() / relativeFolder)
      let quality = %*{"kind": "report options", "reportWindow": "quality",
        "reportOptions": {"folder": relativeFolder, "subfolders": true, "untold": "shot"}}
      doAssert not st.runCommand(fe, $quality, applied).isError
      let change = """{"kind":"report options","reportWindow":"quality","reportOptions":{"subfolders":false}}"""
      doAssert not st.runCommand(fe, change, applied).isError
      let named = st.stateReport(fe, """{"parts":["qualityOptions"]}""").body["qualityOptions"]
      doAssert named["options"] ==
        st.stateReport(fe, """{"parts":["quality"]}""").body["quality"]["options"],
        "the named read did not follow report options"
      for row in named["options"]:
        if row["id"].getStr == "quality.run":
          doAssert "quality.run" in row["change"].getStr and
            "request `quality`" in row["change"].getStr,
            "Run must name the part that holds quality.run"
      let current = options("quality")
      doAssert current["quality.folder"]["value"] == %qualityFolder, "report folder path"
      doAssert current["quality.subfolders"]["value"] == %"off"
      doAssert current["quality.untold"]["value"] == %"shot gathers"

      applied = false
      let noWindow = st.runCommand(fe, """{"kind":"report options","reportOptions":{"folder":""}}""",
        applied)
      doAssert not applied and noWindow.isError and "reportWindow is required" in noWindow,
        "report options window: " & noWindow
      for level in [alChange, alLook]:
        st.useLiveAgentLevel(level)
        let refused = st.runCommand(fe, $command, applied)
        doAssert not applied and refused.isError and "needs keep" in refused and
          "this run is at " & agentLevelWord(level) in refused, "report options door: " & refused
        st.apply Command(kind: ckReportOptions, origin: coAgent, reportWindow: rwMissing)
        doAssert st.settings.missing.folder == folder, "report options core gate"
      st.flushFiles()
      let saved = loadSettings(settingsPath).settings
      doAssert saved.missing.folder == folder and saved.missing.subfolders and
        saved.missing.untold == ukReceiver
      doAssert saved.quality.folder == qualityFolder and not saved.quality.subfolders and
        saved.quality.untold == ukShot

      # An existing relative folder is left as saved when only another field is given.
      var windowSettings = st.settings
      windowSettings.quality.folder = relativeFolder
      st.apply Command(kind: ckSettings, settings: windowSettings)
      st.useLiveAgentLevel(alKeep)
      let partial = %*{"kind": "report options", "reportWindow": "quality",
        "reportOptions": {"untold": "not checked"}}
      doAssert not st.runCommand(fe, $partial, applied).isError
      doAssert st.settings.quality.folder == relativeFolder, "omitted report folder"
      doAssert st.settings.quality.untold == ukNotChecked

  block missingRunOptions:
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      st.useLiveAgentLevel(alKeep)
      discard fx.mapShotSegy(0, 2)
      let fe = Frontend()
      var applied = false
      proc row(id: string): JsonNode =
        let answer = st.stateReport(fe, """{"parts":["missingOptions"]}""").body
        for opt in answer["missingOptions"]["options"]:
          if opt["id"].getStr == "missing." & id: return opt
        doAssert false, "missing Missing traces option " & id
      const run = """{"kind":"run missing traces"}"""
      let noRelations = st.runCommand(fe, run, applied)
      doAssert noRelations.isError and row("run")["whyNot"].getStr in noRelations
      let sps = fx.mapSps()
      st.apply Command(kind: ckLoadSurvey, paths: @[sps.s, sps.r, fx.mapXps])
      doAssert st.settle(st.relationsLayer >= 0 and st.jobs.active.len == 0)
      let noFolder = st.runCommand(fe, run, applied)
      doAssert noFolder.isError and row("run")["whyNot"].getStr in noFolder
      let setFolder = %*{"kind": "report options", "reportWindow": "missing",
        "reportOptions": {"folder": fx.dir}}
      doAssert not st.runCommand(fe, $setFolder, applied).isError
      let started = st.runCommand(fe, run, applied)
      doAssert not started.isError, started
      let job = started.body["job"].getInt
      let stop = row("folder.stop")
      doAssert job != int(NoJob) and stop["available"].getBool and stop["value"].getStr == $job
      doAssert "cancel job" in stop["change"].getStr
      let busy = st.runCommand(fe, run, applied)
      let reason = row("run")["whyNot"].getStr
      doAssert reason.len > 0 and busy.isError and
        busy.body["messages"].elems.anyIt(reason in it["text"].getStr)
      let cancel = %*{"kind": "cancel job", "job": job}
      doAssert not st.runCommand(fe, $cancel, applied).isError
      doAssert st.settle(st.jobs.active.len == 0)
      doAssert not row("folder.stop")["available"].getBool, "Stop still available after the scan"

      st.rememberFilesIn(fx.dir / "config")
      doAssert row("database.export"){"whyNot"}.getStr == "No Database page is ready.",
        "Missing traces Database export should give the no-page reason"
      const missingCountsError = "The stored missing counts could not be read."
      block:
        privateAccess(AppState)
        privateAccess(CountView)
        st.jobCounts.tabs[ctMissing].why = missingCountsError
      doAssert row("database.next"){"whyNot"}.getStr == missingCountsError,
        "Missing traces Database paging should give the held read error"
      block:
        privateAccess(AppState)
        privateAccess(CountView)
        st.jobCounts.tabs[ctMissing].why = ""
        st.jobCounts.tabs[ctMissing].have = true
        st.jobCounts.tabs[ctMissing].page.state = cpEmpty
      doAssert row("database.export"){"whyNot"}.getStr == "No job counts yet.",
        "Missing traces Database export should give the empty-page reason"

  block traceQualityRunOptions:
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      st.useLiveAgentLevel(alKeep)
      discard fx.mapShotSegy(0, 2)
      let fe = Frontend()
      var applied = false
      proc row(id: string): JsonNode =
        let answer = st.stateReport(fe, """{"parts":["qualityOptions"]}""").body
        for opt in answer["qualityOptions"]["options"]:
          if opt["id"].getStr == "quality." & id: return opt
        doAssert false, "missing Trace quality option " & id
      const run = """{"kind":"run trace quality"}"""
      let empty = st.runCommand(fe, run, applied)
      doAssert empty.isError and row("run")["whyNot"].getStr in empty,
        "Run with no folder disagrees with the option row"
      let setFolder = %*{"kind": "report options", "reportWindow": "quality",
        "reportOptions": {"folder": fx.dir}}
      doAssert not st.runCommand(fe, $setFolder, applied).isError
      doAssert row("run")["available"].getBool
      backgroundGate.close()
      defer: backgroundGate.open()
      discard st.jobs.submit(JobSpec(title: "Hold Trace quality", lane: jlBackground),
        holdBackground)
      let started = st.runCommand(fe, run, applied)
      doAssert not started.isError, started
      let job = started.body["job"].getInt
      let stop = row("folder.stop")
      doAssert job != int(NoJob) and stop["value"].getStr == $job,
        "Stop did not name the running folder job " & $job & ": " & $stop
      let busy = st.runCommand(fe, run, applied)
      let busyReason = row("run")["whyNot"].getStr
      doAssert busy.isError and busy.body["messages"].elems.anyIt(busyReason in it["text"].getStr),
        "Run while running disagrees with the option row"
      doAssert row("folder.stop")["available"].getBool and
        "cancel job" in row("folder.stop")["change"].getStr
      let cancel = %*{"kind": "cancel job", "job": job}
      let stopped = st.runCommand(fe, $cancel, applied)
      doAssert not stopped.isError, stopped
      backgroundGate.open()
      doAssert st.settle(st.jobs.active.len == 0), "the Trace quality scan did not end"
      doAssert st.jobs.info(JobId(job)).get.state == jsCancelled
      doAssert not row("folder.stop")["available"].getBool

      st.rememberFilesIn(fx.dir / "config")
      doAssert row("database.export"){"whyNot"}.getStr == "No Database page is ready.",
        "Database export should give the no-page reason"
      const readError = "The job counts could not be read."
      block:
        privateAccess(AppState)
        privateAccess(CountView)
        st.jobCounts.tabs[ctQuality].why = readError
      doAssert row("database.export"){"whyNot"}.getStr == readError,
        "Database export should give the held read error"

  block noiseOptionsInState:
    var st = initAppState()
    defer: st.shutdown()
    var applied = false
    let fe = Frontend()
    let command = %*{"kind": "noise options",
      "noiseOptions": {"choice": "radius", "edgeMs": 125, "radius": 50}}
    let answer = st.runCommand(fe, $command, applied)
    doAssert applied and not answer.isError, answer
    let map = st.stateReport(fe, """{"parts":["map"]}""").body["map"]
    doAssert map.hasKey("noiseOptions"),
      "map state did not show the global noise options"
    let noise = map["noiseOptions"]
    doAssert noise["choice"] == %"radius" and noise["edgeMs"].getFloat == 125 and
      noise["radius"].getFloat == 50
    var options: Table[string, JsonNode]
    for option in map["options"]:
      options[option["id"].getStr] = option
    for id in ["noise.choice", "noise.edge-ms", "noise.radius"]:
      doAssert options.hasKey(id) and options[id]["available"] == %true and
        "noise options" in options[id]["change"].getStr and
        "Requires keep" in options[id]["change"].getStr,
        "map state did not explain " & id
    doAssert options["noise.choice"]["value"] == %"A radius"
    doAssert options["noise.edge-ms"]["unit"] == %"ms"
    doAssert options["noise.radius"]["unit"] == %"offsets' length unit"

  block pictures:
    # the frontend only reads pixels back; scaling and encoding are pure work
    let grey = Rgba(r: 100, g: 100, b: 100, a: 255)
    var shot = Shot(pixels: newSeq[Rgba](160 * 40), width: 160, height: 40)
    for i in 0 ..< shot.pixels.len:
      shot.pixels[i] = if i mod 2 == 0: Rgba(a: 255) else: Rgba(r: 200, g: 200, b: 200, a: 255)
    let fe = Frontend(shoot: proc (target: string): Shot =
      if target == "plot": shot else: Shot(error: "not on screen"))
    var picture: Picture
    doAssert screenshot(fe, """{"window":"plot","maxSize":80}""", picture) == ""
    doAssert picture.shot.width == 160 and picture.maxSide == 80 and picture.target == "plot"
    let (small, w, h) = scaledDown(picture.shot.pixels, 160, 40, 80)
    doAssert (w, h) == (80, 20) and small.len == 1600 and small[7] == grey, $small[7]
    doAssert scaledDown(shot.pixels, 160, 40, 160)[1] == 160, "as it is when it fits"
    doAssert screenshot(fe, """{"window":"files"}""", picture).isError
    proc fake(pixels: openArray[Rgba]; w, h: int): (string, string) {.nimcall, gcsafe.} =
      ("PNG " & $w & "x" & $h & " " & $pixels.len, "")
    proc huge(pixels: openArray[Rgba]; w, h: int): (string, string) {.nimcall, gcsafe.} =
      (newString(MaxShotBytes + 1), "")
    proc broken(pixels: openArray[Rgba]; w, h: int): (string, string) {.nimcall, gcsafe.} =
      ("", "out of memory")
    let answer = parseJson(pictureAnswer(picture, fake))
    doAssert not answer["isError"].getBool and answer["content"][0]["type"].getStr == "image"
    doAssert decode(answer["content"][0]["data"].getStr) == "PNG 80x20 1600"
    doAssert answer["content"][1]["text"].getStr == "plot: 80 x 20 pixels"
    doAssert pictureAnswer(picture, huge).isError and pictureAnswer(picture, broken).isError
    doAssert pictureAnswer(picture, nil).isError

  block tableArgumentsAndShortcuts:
    var st = initAppState()
    let fe = Frontend()
    for bad in ["""{"rows":5}""", """{"offset":0}""", """{"parts":["survey"],"rows":5}""",
        """{"parts":["survey"],"offset":1}""",
        """{"parts":["picks","flaggedStations"],"offset":1}""",
        """{"parts":["geometry","picks"],"offset":1}""",
        """{"parts":["traceRules","stationMoves"],"offset":1}"""]:
      doAssert st.stateReport(fe, bad).isError, "accepted " & bad
    for good in ["""{"parts":["flaggedStations"],"offset":1,"rows":5}""",
        """{"parts":["survey","geometry"],"offset":1}""",
        """{"parts":["picks","flaggedStations"],"offset":0,"rows":5}""",
        """{"parts":["traceRules"],"offset":1,"rows":2000}""",
        """{"parts":["stationMoves"],"offset":1,"rows":2000}"""]:
      doAssert not st.stateReport(fe, good).isError, "refused " & good
    let overview = st.stateReport(fe, "{}").body["program"]
    doAssert not overview.hasKey("shortcuts"), "the overview lists the shortcuts"
    let named = st.stateReport(fe, """{"parts":["program"]}""").body["program"]
    doAssert named["shortcuts"].len > 20 and
      overview["shortcutCount"].getInt == named["shortcuts"].len, $overview
    st.shutdown()

  block overviewStaysSmall:
    # a record of 10,000 traces with its first breaks made, 2,500 flagged survey stations, and a
    # project with as many trace rules and station moves as it keeps
    privateAccess(AppState)
    withFixtures fx:
      var st = initAppState()
      let path = fx.customShot("big.sgy", 10_000, proc (i: int; k: var TraceKeys): float64 =
        arrivalMs(k.offset), dtMs = 8.0)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and
        st.jobs.active.len == 0), "the record was not shown"
      var display = st.panel(MainPanel).layers[0].display
      display.firstBreaks = true
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: display)
      let fe = Frontend()
      proc picks(st: AppState): JsonNode =
        st.stateReport(fe, """{"parts":["picks"]}""").body["picks"]
      doAssert st.settle(st.picks["available"].getBool and st.jobs.active.len == 0),
        $st.picks
      var report = JoinReport(outcome: joMapOnly)
      for i in 0 ..< 2500: report.words.add "2050.0/" & $i & ".0 | ballpark | -96.0 | 120.0"
      report.flaggedStationRanges.add FlaggedStationRange(path: fx.dir / "many.s",
        rows: 0 ..< 2500)
      st.survey.joinReports.publish(report, replacesImport = true)
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "project")
      doAssert st.settle(st.inProject and st.jobs.active.len == 0), "the project was not made"
      for i in 0 ..< MaxStationMoves:
        st.project.doc.stationMoves.add StationMove(
          station: StationKey(line: 1, point: float64(i)), x: 1, y: 2)
      for i in 0 ..< MaxTraceRules:
        discard st.project.doc.traceRules.put TraceRule(station: StationKey(line: 1, point: float64(
            i)),
          component: 2, kind: rkKilled, on: true, always: true)
      let answer = st.stateReport(fe, "{}")
      let all = answer.body
      doAssert all["flaggedStations"]["total"] == %2500 and all["picks"]["total"] == %10_000 and
        all["geometry"]["total"] == %10_000, "the overview is not of the large data"
      doAssert all["project"]["open"].getBool
      let fileOptions = all["fileList"]["options"]
      doAssert fileOptions.len == 13 and fileOptions[^1]["id"] == %"files.sort",
        "the overview includes Files controls through the sort header"
      doAssert not all.hasKey("reopenOptions"), "the overview includes Reopen options"
      doAssert not all.hasKey("seismicOptions"), "the overview includes Seismic options"
      doAssert not all.hasKey("mapOptions"), "the overview includes Map options"
      doAssert not all.hasKey("spectrumOptions"), "the overview includes Spectrum options"
      doAssert not all.hasKey("spectrogramOptions"),
        "the overview includes Spectrogram options"
      doAssert not all.hasKey("envelopeOptions"), "the overview includes Envelope options"
      doAssert not all.hasKey("correlationOptions"),
        "the overview includes Correlation options"
      doAssert not all.hasKey("fkOptions"), "the overview includes F-K options"
      # Seen to fail: with vibratorOptions included in the overview,
      # "the overview includes Vibrator options".
      doAssert not all.hasKey("vibratorOptions"), "the overview includes Vibrator options"
      doAssert not all.hasKey("vibratorQcOptions"), "the overview includes Vibrator QC options"
      # Seen to fail at 61208 bytes with a long TMPDIR and the raw wire length.
      # The fixture root is escaped in both the state JSON and its text envelope.
      let fixture = escapeJsonUnquoted(escapeJsonUnquoted(fx.dir))
      let bytes = answer.replace(fixture, "<fixture>").len
      doAssert bytes < OverviewBytes, "the overview is " & $bytes & " bytes"
      doAssert all["traceRules"]["total"] == %MaxTraceRules and
        all["stationMoves"]["total"] == %MaxStationMoves, "the overview lacks the lists"
      st.shutdown()

  block seismicExplain:
    withFixtures fx:
      var st = initAppState()
      var panelsDrawn = true
      var hiddenMark = ""
      let fe = Frontend(plotDrawn: proc (mark: string): bool =
        panelsDrawn and mark != hiddenMark and mark in ["plot.explain", "aux.explain"])
      let parts = """{"parts":["panels"]}"""
      var applied = false
      doAssert not st.stateReport(fe, parts).body["panels"][0].hasKey("explain"),
        "an empty Seismic window has an explanation"
      let path = fx.spectrumAuxSegy()
      doAssert not st.runCommand(fe, $(%*{"kind": "show file", "path": path}), applied).isError
      doAssert not st.runCommand(fe, """{"kind":"aux window","onScreen":true}""", applied).isError
      doAssert st.settle(st.panel(MainPanel).laidOut and st.auxIndex >= 0 and
        st.panels[st.auxIndex].laidOut and st.panels[st.auxIndex].layout.traces > 0)
      let panels = st.stateReport(fe, parts).body["panels"]
      doAssert panels.len == 2
      for k in [st.findPanel(MainPanel), st.auxIndex]:
        let panel = panels[k]
        doAssert panel.getOrDefault("explain").getStr == st.explainSeismic(k),
          "missing or incorrect plot explanation: " & panel["role"].getStr
      panelsDrawn = false
      for panel in st.stateReport(fe, parts).body["panels"]:
        doAssert not panel.hasKey("explain"), "a collapsed panel has an explanation: " &
          panel["role"].getStr
      panelsDrawn = true
      hiddenMark = "aux.explain"
      let withoutAux = st.stateReport(fe, parts).body["panels"]
      doAssert withoutAux[0].hasKey("explain") and not withoutAux[1].hasKey("explain"),
        "the Aux window shares Seismic's plot visibility"
      doAssert not st.runCommand(fe, """{"kind":"aux window","onScreen":false}""", applied).isError
      doAssert st.stateReport(fe, parts).body["panels"].len == 1

  withFixtures fx:
    let path = fx.surveySegy()
    let before = (readFile(path), getLastModificationTime(path))
    var st = initAppState()
    let fe = Frontend()
    var applied = false

    proc run(st: var AppState; command: JsonNode): string =
      applied = false
      result = st.runCommand(fe, $command, applied)

    block refusedChangeNothing:
      for bad in ["", "[]", "{", "{\"kind\":3}", "{\"kind\":\"nope\"}",
          "{\"kind\":\"export messages\",\"docPath\":\"" & fx.dir / "x.txt" & "\"}",
          "{\"kind\":\"save layout\",\"layoutName\":\"x\"}", "{\"kind\":\"reset settings\"}",
          "{\"kind\":\"settings\"}", "{\"kind\":\"show file\",\"gather\":2}",
          "{\"kind\":\"display\",\"display\":{\"mode\":\"x\"}}",
          "{\"kind\":\"select\",\"traces\":\"all\"}", "{\"kind\":\"open\",\"paths\":[1]}"]:
        applied = false
        let answer = st.runCommand(fe, bad, applied)
        doAssert answer.isError and not applied, bad & ": " & answer
        doAssert parseJson(answer)["content"][0]["text"].getStr.startsWith("refused: "), answer
      doAssert st.sessions.len == 0 and st.panel(MainPanel).layers.len == 0
      doAssert not fileExists(fx.dir / "x.txt")

    block aCommandChangesTheState:
      let shown = st.run(%*{"kind": "show file", "path": path})
      doAssert applied and not shown.isError, shown
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      doAssert st.run(%*{"kind": "view", "view": {"traces": {"lo": -0.5, "hi": 23.5},
        "timeMs": {"lo": 0, "hi": 998}, "columns": 640, "rows": 1000}}).body["command"].getStr ==
        "view"
      doAssert st.panel(MainPanel).view.columns == 640, "the view was not taken"
      doAssert st.settle(busy(st, fe).len == 0), $busy(st, fe)

    block theJoin:
      # Project > Survey > Import survey through the command tool: the plot's file and the
      # window's options when not given; in memory, no file written.
      let sps = fx.surveySps()
      let joined = st.run(%*{"kind": "join geometry", "joinFiles": [
        {"path": sps.s, "kind": "SPS"}, {"path": sps.r, "kind": "SPS"},
        {"path": sps.x, "kind": "SPS"}]})
      doAssert applied and not joined.isError, joined
      doAssert st.settle(st.joinReport.serial > 0 and st.joinUnderWay.job == NoJob)
      doAssert st.joinReport.outcome == joJoined, $st.joinReport.words
      doAssert st.joins[0].plan.matched == SurveyTraces
      # No units given: the import worked them out from the headers it read.
      doAssert st.joins[0].units.surveyFromHeaders and st.joins[0].units.fileFromHeaders,
        $st.joins[0].units
      # The survey is on the map, as the map part of `state` says: the S file's
      # sources and the R file's receivers beside the file's own points.
      var points: Table[string, int]
      doAssert st.settle(busy(st, fe).len == 0)
      let map = st.stateReport(fe, """{"parts":["map"]}""").body["map"]
      let layers = map["layers"]
      for l in layers:
        points[l["mapLayer"]["path"].getStr.extractFilename & " " &
          l["mapLayer"]["role"].getStr] = l["points"].getInt
      doAssert points.getOrDefault("survey.s source") == Shots and
        points.getOrDefault("survey.r receiver") == Channels and layers.len == 4, $layers
      let receiverLabel = "Receivers in " & path.extractFilename
      var describesHeaders = false
      for o in map["options"]:
        if o["label"].getStr.startsWith(receiverLabel):
          describesHeaders = "trace headers" in o["explain"].getStr and
            "(joined)" notin o["label"].getStr
      doAssert describesHeaders, "the agent's Recorded layer must describe the file's trace headers"
      let unmatched = st.run(%*{"kind": "select unmatched"})
      doAssert applied and not unmatched.isError, unmatched
      doAssert st.selection.selected.len == 0 # none is unmatched
      doAssert st.settle(busy(st, fe).len == 0), $busy(st, fe)
      for path in [sps.s, sps.r, sps.x]: # off the map again, for the blocks below
        let i = st.survey.findFile(path)
        doAssert i >= 0 and not st.run(%*{"kind": "unload survey",
          "layer": int(st.survey.layers[i].id)}).isError

    block noRoomToDraw:
      # The plot squeezed to nothing (a window too small for it): `wait`
      # settles, the picture has no room, rather than "not drawn yet" for
      # ever while the window draws no plot.
      let drawnNone = Frontend(drawnView: proc (panel: PanelId; view: var Viewport): bool =
        view = Viewport() # what a window that drew no plot reports
        true)
      let was = st.panel(MainPanel).view
      var squeezed = was
      (squeezed.columns, squeezed.rows) = (0, 0)
      st.apply Command(kind: ckView, panel: MainPanel, view: squeezed)
      doAssert st.panel(MainPanel).view.columns == 0, $st.panel(MainPanel).view
      doAssert st.settle(busy(st, drawnNone).len == 0), $busy(st, drawnNone)
      let p = st.stateReport(drawnNone, """{"parts":["panels"]}""").body["panels"][0]
      doAssert p["picture"].getStr == "no room to draw", $p["picture"]
      st.apply Command(kind: ckView, panel: MainPanel, view: was)
      doAssert st.settle(busy(st, fe).len == 0), $busy(st, fe)

    block stateAnswers:
      let s = st.stateReport(fe, "{}").body
      for part in StateParts:
        doAssert s.hasKey(part) == (part notin ["reopenOptions", "seismicOptions", "mapOptions",
            "spectrumOptions", "spectrogramOptions", "envelopeOptions",
            "correlationOptions", "fkOptions", "vibratorOptions", "vibratorQcOptions",
            "shotLogOptions", "shotColumnsOptions", "qualityOptions", "missingOptions",
            "headersOptions", "outputOptions", "outputTextOptions", "outputBinaryOptions",
            "compareOptions", "settingsOptions", "projectOptions", "crsOptions",
            "archive", "referenceOptions", "generateOptions", "sliceOptions", "leapOptions",
            "memoryOptions", "shortcutsOptions"]), part
      let p = s["panels"][0]
      doAssert p["id"].getInt == 1 and p["title"].getStr == "Seismic" and
        p["picture"].getStr == "complete", $p["picture"]
      doAssert p["file"]["path"].getStr == path and p["positionCount"].getInt == Channels
      doAssert p["positions"][0].getInt == 0 and p["positions"][Channels - 1].getInt == Channels - 1
      doAssert p["view"]["columns"].getInt == 640 and p["layout"]["samples"].getInt == Samples
      doAssert s["files"][0]["traces"].getInt == SurveyTraces and s["files"][0]["gathers"].getInt == Shots
      doAssert s["jobs"].len >= 1 and s["jobs"][0]["state"].getStr == "done"
      let few = st.stateReport(fe, """{"parts":["panels"],"limit":3}""").body
      doAssert few.len == 1 and few["panels"][0]["positions"].len == 3
      let messages = st.stateReport(fe, """{"parts":["messages"],"messages":2}""").body
      doAssert st.log.len >= 1 and messages["messages"].len == min(2, st.log.len), $messages
      # each message says when it was logged: local date and time, as the Messages window copies it
      doAssert messages["messages"][0]["time"].getStr.len == len("2026-11-18 14:03:59") and
        messages["messages"][0]["time"].getStr[4] == '-', $messages
      let none = st.stateReport(fe, """{"parts":["messages"],"messages":0}""").body
      doAssert none["messages"].len == 0
      let later = st.stateReport(fe, "{\"parts\":[\"messages\"],\"since\":" &
        $st.log.nextSerial & "}").body
      doAssert later["messages"].len == 0
      for bad in ["""{"parts":["secrets"]}""", """{"parts":"jobs"}""", """{"limit":0}""",
          """{"messages":-1}""", """{"what":1}""", "[]"]:
        doAssert st.stateReport(fe, bad).isError, bad
      let revision = st.stateReport(fe, """{"parts":["flaggedStations"],"revision":1}""")
      doAssert revision.isError and "no argument" in revision.parseJson["content"][0][
          "text"].getStr,
        "State accepted a removed revision argument"

    block sortAndPartialDisplay:
      doAssert not st.run(%*{"kind": "sort", "order": [{"field": "channel",
        "descending": true}]}).isError
      doAssert st.settle(busy(st, fe).len == 0), $busy(st, fe)
      let p = st.stateReport(fe, """{"parts":["panels"]}""").body["panels"][0]
      doAssert p["positions"][0].getInt == Channels - 1, $p["positions"]
      doAssert p["order"] == %*[{"field": "channel", "descending": true}]
      doAssert not st.run(%*{"kind": "display", "display": {"gain": "none", "gainDb": 6}}).isError
      let gain = st.panel(MainPanel).layers[0].display.gain
      doAssert gain == dgNone and st.panel(MainPanel).layers[0].display.gainDb == 6
      doAssert not st.run(%*{"kind": "display", "display": {"mode": "density"}}).isError
      doAssert st.panel(MainPanel).layers[0].display.mode == dmDensity and
        st.panel(MainPanel).layers[0].display.gainDb == 6
      doAssert st.panel(MainPanel).layers[0].display.gain == gain,
        "a display given in part kept the gain: " & $st.panel(MainPanel).layers[0].display.gain

    block numbersAnyCommandMayGive:
      # null (NaN) and numbers no control gives: taken within core's bounds,
      # never a crash (the settings file has no literal for NaN or infinity)
      for (field, given) in [("agcWindowMs", "null"), ("agcWindowMs", "1e999"),
          ("agcWindowMs", "-5"), ("clipPercentile", "null"), ("clipPercentile", "1e9"),
          ("dbPerS", "null"), ("dbPerS", "1e308"), ("power", "-1e308"), ("untilMs", "null"),
          ("overlap", "1e999"), ("gainDb", "null"), ("fixedClip", "-1"), ("fixedClip", "1e999")]:
        let answer = st.runCommand(fe, "{\"kind\":\"display\",\"display\":{\"" & field & "\":" &
          given & "}}", applied)
        doAssert applied and not answer.isError, field & " " & given & ": " & answer
        let d = st.panel(MainPanel).layers[0].display
        doAssert d.agcWindowMs in MinAgcWindowMs .. MaxAgcWindowMs and
          d.clipPercentile in MinClipPercentile .. 100.0 and abs(d.dbPerS) <= MaxDbPerS and
          abs(d.power) <= MaxPower and d.untilMs in MinUntilMs .. MaxUntilMs and
          d.overlap in MinOverlap .. MaxOverlap and abs(d.gainDb) <= MaxGainDb and
          (d.fixedClip.isNaN or d.fixedClip in MinFixedClip .. MaxFixedClip),
          field & " " & given & ": " & $d
        doAssert settingsDocument(st.settings).len > 0
      doAssert st.panel(MainPanel).layers[0].display.agcWindowMs == MinAgcWindowMs
      doAssert st.panel(MainPanel).layers[0].display.fixedClip.isNaN
      # a field given twice is taken once, as the menus give it
      doAssert not st.run(%*{"kind": "display header", "header": {"auto": false,
        "fields": newSeqWith(5000, "channel") & @["FFID"]}}).isError
      doAssert st.panel(MainPanel).header.fields == @[hfChannel, hfRecord],
        $st.panel(MainPanel).header.fields.len
      doAssert not st.run(%*{"kind": "display header", "header": {"auto": true}}).isError
      doAssert not st.run(%*{"kind": "sort", "order": [{"field": "FFID"}, {
          "field": "FFID"}]}).isError
      doAssert st.panel(MainPanel).layers[0].order == @[SortKey(field: hfRecord)],
        $st.panel(MainPanel).layers[0].order
      doAssert not st.run(%*{"kind": "sort", "order": [{"field": "channel",
        "descending": true}, {"field": "channel"}, {"field": "channel"}]}).isError
      doAssert st.panel(MainPanel).layers[0].order == @[SortKey(field: hfChannel,
        descending: true)], $st.panel(MainPanel).layers[0].order
      # a vendor field by name, built-in names winning; one with no usable name is refused
      doAssert not st.run(%*{"kind": "sort", "order": [{"field": "counter", "descending": true},
        {"field": "CHANNEL"}]}).isError
      doAssert st.panel(MainPanel).layers[0].order == @[vendorKey("counter", true),
        SortKey(field: hfChannel)], $st.panel(MainPanel).layers[0].order
      doAssert st.run(%*{"kind": "sort", "order": [{"field": ""}]}).isError
      doAssert not st.run(%*{"kind": "sort", "order": [{"field": "channel",
        "descending": true}]}).isError # as it was
      doAssert st.settle(busy(st, fe).len == 0), $busy(st, fe)

    block headersByFileRevision:
      for (major, minor, meaning) in [(1'u8, 0'u8, "optional use"),
          (2'u8, 1'u8, "electric field, in-line")]:
        var own = initAppState()
        defer: own.shutdown()
        own.apply Command(kind: ckShowFile, panel: MainPanel, path: fx.codedSegy(major, minor))
        doAssert own.settle(own.sessions.len == 1 and own.panel(MainPanel).laidOut)
        let reply = own.headers("""{"file":1,"index":0}""").body
        var seen = false
        for row in reply["headers"]:
          if row["field"].getStr == "traceIdCode":
            doAssert row["value"].getStr == "29" and row["meaning"].getStr == meaning, $row
            seen = true
        doAssert seen, "no trace identification code"

    block headersOfASourceBlock:
      var own = initAppState()
      own.apply Command(kind: ckShowFile, panel: MainPanel, path: fx.sourceExtensionSegd())
      doAssert own.settle(own.sessions.len == 1 and own.panel(MainPanel).laidOut)
      let answer = own.headers($(%*{"trace": own.sessions[0].base})).body
      var phase: JsonNode = nil
      for row in answer["headers"]:
        if row["block"].getStr == "ext2" and row["field"].getStr == "phaseControl": phase = row
      doAssert phase != nil, "no phase control of the source block in the trace's extension"
      doAssert phase["value"].getStr == "1" and
        phase{"meaning"}.getStr == "baseplate accelerometer", $phase
      own.shutdown()

    block headersAnswer:
      let h = st.headers("""{"panel":1,"position":0}""").body
      doAssert h["index"].getInt == Channels - 1 and h["keys"]["channel"].getFloat == Channels,
        $h["keys"]
      doAssert h["gather"].getInt == 0 and h["headers"].len > 50
      var fields: seq[string]
      for row in h["headers"]:
        let name = row["field"].getStr
        fields.add name
        if name == "traceIdCode":
          doAssert row["value"].getStr == "1" and row{"meaning"}.getStr == "seismic data", $row
        elif name == "traceNumberInField":
          doAssert not row.hasKey("meaning"), $row
      doAssert "traceIdCode" in fields
      doAssert "fieldRecord" in fields or "FFID" in fields or fields.len > 50, $fields
      let byId = st.headers("""{"trace":5}""").body
      doAssert byId["index"].getInt == 5 and byId["keys"]["channel"].getFloat == 6
      doAssert st.headers("""{"file":1,"index":30}""").body["gather"].getInt == 1
      # The read's job ends after the frame's inbox was drained: its trace comes
      # with the next frame, and is waited for, not said to be lost.
      var late = st.askTraceHeaders("""{"trace":7}""")
      doAssert waitUntil(st.jobs.info(late.job).get.state == jsDone)
      doAssert not st.headersAnswer(late), "answered before its trace came: " & late.answer
      discard st.drainInbox()
      doAssert st.headersAnswer(late) and not late.answer.isError and
        late.answer.body["index"].getInt == 7, late.answer
      for bad in ["{}", """{"trace":999999}""", """{"panel":9,"position":0}""",
          """{"panel":1,"position":24}""", """{"file":5,"index":0}""", """{"file":1,"index":72}""",
          """{"trace":-1}""", """{"trace":"5"}""", """{"color":1}"""]:
        var ask = st.askTraceHeaders(bad)
        doAssert ask.answer.len > 0 and ask.answer.isError and ask.job == NoJob, bad

    block theHeadersWindow:
      # What the Headers window has on screen is read by its reader, and
      # `state` gives it: the tab, the traces its Trace tab is about and what
      # was read of them, the facts of the file shown and its join.
      let id = st.sessions[0].base + 7
      doAssert not st.run(%*{"kind": "headers shown", "inspect": ["trace headers"]}).isError
      doAssert st.inspection.parts == {ipTraceHeaders}, $st.inspection.parts
      doAssert not st.run(%*{"kind": "select", "traces": [id], "mode": "replace"}).isError
      doAssert st.settle(busy(st, fe).len == 0), $busy(st, fe)
      let h = st.stateReport(fe, """{"parts":["headers"]}""").body["headers"]
      doAssert h["tab"].getStr == "Summary" and h["onScreen"] == %*["trace headers"], $h
      doAssert h["trace"]["chosenBy"].getStr == "the selection" and
        h["trace"]["traces"] == %*[id] and not h["trace"]["reading"].getBool, $h["trace"]
      let read = h["trace"]["read"]
      doAssert read.len == 1 and read[0]["trace"].getInt == id and
        read[0]["fields"].getInt > 50 and read[0]["samples"].getInt == 0,
        "the trace's header fields were not read: " & $read
      let file = h["file"]
      doAssert file["path"].getStr == path and file["summary"]["standard"].getStr == "SEG-Y" and
        file["summary"]["traceCount"].getInt == SurveyTraces, $file
      doAssert file["fileHeaderFields"].getInt > 20 and file["textualHeader"].getStr.len > 0
      doAssert file["join"]["matched"].getInt == SurveyTraces, $file["join"] # (joined above)
      doAssert read[0]["joined"].kind == JArray, $read[0] # the groups a join gave it
      doAssert not st.run(%*{"kind": "headers shown", "inspect": []}).isError
      doAssert not st.run(%*{"kind": "clear selection"}).isError
      doAssert st.settle(busy(st, fe).len == 0), $busy(st, fe)

    block headersGraphExplain:
      let parts = """{"parts":["headers"]}"""
      var graphDrawn = true
      let headersFe = Frontend(plotDrawn: proc (mark: string): bool =
        graphDrawn and mark == "table.explain")
      for (scope, words) in [(tsRecord, "the record shown"), (tsFile, "the whole file")]:
        let view = TableView(fields: @["keys.offset"], scope: scope, graph: "keys.offset",
          rows: 0..10)
        st.apply Command(kind: ckInspect, inspect: {ipTable}, table: view)
        doAssert st.settle(st.inspection.answer.table.view.scope == scope and
          st.inspection.answer.table.graphMin.len > 0)
        let table = st.stateReport(headersFe, parts).body["headers"]["table"]
        doAssert table.getOrDefault("explain").getStr ==
          explain(pkHeaderGraph, graphFacts("Offset", words)),
          "missing or incorrect Headers graph explanation: " & $scope
      graphDrawn = false
      doAssert not st.stateReport(headersFe, parts).body["headers"]["table"].hasKey("explain"),
        "Headers explains a graph it did not draw"
      doAssert not st.stateReport(Frontend(), parts).body["headers"]["table"].hasKey("explain"),
        "Headers explains a graph with no frontend"
      graphDrawn = true
      var next = st.inspection.table
      next.graph = "keys.rcvPoint"
      st.apply Command(kind: ckInspect, inspect: {ipTable}, table: next)
      doAssert st.inspection.answer.table.view.graph == "keys.offset",
        "the previous Headers graph was cleared before the new answer"
      doAssert not st.stateReport(headersFe, parts).body["headers"]["table"].hasKey("explain"),
        "Headers explains an unanswered graph"
      st.apply Command(kind: ckInspect, inspect: {ipTable},
        table: TableView(fields: @["keys.offset"], rows: 0..10))
      doAssert not st.stateReport(headersFe, parts).body["headers"]["table"].hasKey("explain"),
        "a Headers table without a graph has an explanation"
      st.apply Command(kind: ckInspect)

    block theProgramAndTheMap:
      var mapDrawn = true
      let mapFe = Frontend(plotDrawn: proc (mark: string): bool =
        mapDrawn and mark == "map.explain")
      let s = st.stateReport(mapFe, """{"parts":["program","map","quality","missing"]}""").body
      doAssert s["program"]["folder"].getStr == getAppDir() and
        s["program"]["workingFolder"].getStr == getCurrentDir(), $s["program"]
      let mapWords = explain(pkMap, st.mapFacts(st.unitsOf, st.shownLengths.unit.abbreviation))
      doAssert s["map"].getOrDefault("explain").getStr == mapWords,
        "missing or incorrect map explanation"
      mapDrawn = false
      doAssert not st.stateReport(mapFe, """{"parts":["map"]}""").body["map"].hasKey(
        "explain"), "a closed Map has an explanation"
      let layers = s["map"]["layers"]
      doAssert layers.len == 2, $layers # the file's sources and receivers
      let options = s["map"]["options"]
      doAssert options.len > 2 and options[0]["explain"].getStr.len > 0 and
        options[options.len - 1]["id"].getStr == "map.layer.marks", $options
      for window in ["quality", "missing"]:
        let own = s[window]["options"]
        doAssert own.len > 5 and own[0]["id"].getStr.startsWith(window & ".") and
          own[0]["explain"].getStr.len > 0, $own
      var receivers = newJNull()
      for l in layers:
        doAssert l["shown"].getBool and l["points"].getInt > 0, $l
        if l["mapLayer"]["role"].getStr == "receiver": receivers = l
      doAssert receivers.kind == JObject, $layers
      let key = receivers["mapLayer"]
      doAssert not st.run(%*{"kind": "map layer", "mapLayer": key, "shown": false}).isError
      let hidden = st.stateReport(fe, """{"parts":["map"]}""").body["map"]["layers"]
      doAssert hidden.len == 2 and (hidden[0]["shown"].getBool != hidden[1]["shown"].getBool),
        "the receivers were not hidden: " & $hidden
      doAssert not st.run(%*{"kind": "map layer", "mapLayer": key}).isError # shown again
      doAssert not st.run(%*{"kind": "map layer", "mapLayer": {"kind": "highlight"}}).isError,
        "the highlight's key as the options spell it"
      for l in st.stateReport(fe, """{"parts":["map"]}""").body["map"]["layers"]:
        doAssert l["shown"].getBool, "\"shown\" did not default to true"
      let point = %*{"layer": receivers["layer"], "role": "receiver", "point": 0}
      doAssert not st.run(%*{"kind": "select points", "points": [point]}).isError
      let m = st.stateReport(fe, """{"parts":["map","selection"]}""").body
      doAssert m["map"]["selectedCount"].getInt == 1, $m["map"]
      let selected = m["map"]["selected"][0]
      doAssert selected["point"].getInt == 0 and selected["x"].kind == JFloat and
        selected.hasKey("station"), $selected
      doAssert m["selection"]["count"].getInt >= 1, "the point's traces were not selected"
      doAssert not st.run(%*{"kind": "hover points", "points": [point]}).isError
      doAssert st.stateReport(fe, """{"parts":["map"]}""").body["map"]["hovered"].len == 1
      doAssert not st.run(%*{"kind": "hover points", "points": []}).isError
      doAssert not st.run(%*{"kind": "clear selection"}).isError

    # On Windows a path on another drive than the program has no relative form.
    when defined(windows):
      let sameDrive = fx.dir[0].toLowerAscii == getAppDir()[0].toLowerAscii
    else:
      let sameDrive = true
    if sameDrive:
      block pathsFromTheProgramsFolder:
        # an agent elsewhere (a container) knows the program's folder, not its paths
        let other = fx.twoSetSegd()
        let relative = relativePath(other, getAppDir())
        doAssert not relative.isAbsolute
        doAssert not st.run(%*{"kind": "show file", "path": relative}).isError
        doAssert st.settle(st.sessions.anyIt(it.path == other) and busy(st, fe).len == 0),
          "a path relative to the program's folder was not found: " & relative
        doAssert not st.run(%*{"kind": "show file", "path": path}).isError
        doAssert st.settle(st.fileList.chosen == path and busy(st, fe).len == 0)

    block selectAndKill:
      let id = st.sessions[0].base + 4
      doAssert not st.run(%*{"kind": "select", "traces": [id], "mode": "replace"}).isError
      doAssert st.selection.selected.len == 1
      let killed = st.run(%*{"kind": "edit traces", "edit": "killed"}) # the selected traces, on
      doAssert not killed.isError, killed
      doAssert st.traceEdits(id) == {teKilled}, $st.traceEdits(id)
      doAssert st.settle(busy(st, fe).len == 0), $busy(st, fe)
      let p = st.stateReport(fe, """{"parts":["panels"]}""").body["panels"][0]
      doAssert p["killed"] == %*[4] and p["canUndoEdit"].getBool
      # a command that does not fit the state is carried out as the windows' are: ignored, said
      let ignored = st.run(%*{"kind": "go to gather", "gather": 99})
      doAssert ignored.isError and ignored.body["ignored"].getBool and
        "Ignored" in ignored.body["messages"][0]["text"].getStr, ignored

    block otherToolsRefuse:
      var picture: Picture
      doAssert screenshot(fe, "{}", picture).isError, "no window: no picture"
      for bad in ["""{"window":"desktop"}""", """{"maxSize":10}""", """{"x":1}""", "3"]:
        doAssert screenshot(fe, bad, picture).isError, bad
      var seconds = 0.0
      doAssert waitArgs("""{"timeout":2.5}""", seconds) == "" and seconds == 2.5
      doAssert waitArgs("{}", seconds) == "" and seconds == DefaultWaitSeconds
      for bad in ["""{"timeout":-1}""", """{"timeout":1e9}""", """{"timeout":"1"}""",
          """{"until":1}""", "[]"]:
        doAssert waitArgs(bad, seconds).len > 0, bad

    doAssert (readFile(path), getLastModificationTime(path)) == before, "the file changed"

  block compareExplain:
    var st = initAppState()
    var compareDrawn = true
    var hiddenMark = ""
    let fe = Frontend(plotDrawn: proc (mark: string): bool =
      compareDrawn and mark != hiddenMark and mark in ["compare.signal.data",
        "compare.spectrum.data",
        "compare.phase.data", "compare.correlation.data"])
    let parts = """{"parts":["compare"]}"""
    let panes = [("signal", pkCompareSignal), ("spectrum", pkCompareSpectrum),
      ("phase", pkComparePhase), ("correlation", pkCompareCorrelation)]
    let closed = st.stateReport(fe, parts).body["compare"]
    for (name, _) in panes:
      doAssert not closed.hasKey(name), "closed Compare has an explanation: " & name
    var applied = false
    doAssert not st.runCommand(fe, """{"kind":"compare window"}""", applied).isError
    let opened = st.stateReport(fe, parts).body["compare"]
    for (name, kind) in panes:
      doAssert opened.getOrDefault(name) == %*{"explain": st.explainCompare(kind)},
        "missing or incorrect Compare explanation: " & name
    compareDrawn = false
    let collapsed = st.stateReport(fe, parts).body["compare"]
    doAssert collapsed["open"].getBool
    for (name, _) in panes:
      doAssert not collapsed.hasKey(name), "a collapsed Compare has an explanation"
    compareDrawn = true
    hiddenMark = "compare.phase.data"
    let withoutPhase = st.stateReport(fe, parts).body["compare"]
    doAssert withoutPhase.hasKey("signal") and not withoutPhase.hasKey("phase"),
      "Compare explains a pane it did not draw"

  block generateExplain:
    let st = initAppState()
    let parts = """{"parts":["generate"]}"""
    let sweep = GeneratedReference(f1Hz: 8, f2Hz: 80, durationMs: 1000, dtMs: 2)
    let signal = explain(pkGenerateSignal, generateFacts(sweep))
    let spectrum = explain(pkGenerateSpectrum, generateFacts(sweep))
    doAssert st.stateReport(Frontend(), parts).body.getOrDefault("generate") == newJObject(),
      "Generate without a frontend has no empty state part"
    var shown = GenerateExplain(signal: signal, spectrum: spectrum)
    let frontend = Frontend(generateExplain: proc (): GenerateExplain = shown)
    let both = st.stateReport(frontend, parts).body["generate"]
    doAssert both == %*{"signal": {"explain": signal}, "spectrum": {"explain": spectrum}},
      "missing or incorrect Generate explanation"
    shown.spectrum = ""
    let one = st.stateReport(frontend, parts).body["generate"]
    doAssert one["signal"]["explain"].getStr == signal and not one.hasKey("spectrum"),
      "Generate describes a spectrum before it is shown"
    shown = GenerateExplain()
    doAssert st.stateReport(frontend, parts).body["generate"].len == 0,
      "closed Generate dialog has an explanation"

  block correlatedRepliesNameTheFile:
    withFixtures fx:
      let raw = fx.oneTraceSegy()
      var st = initAppState(watchEvery = initDuration(hours = 1))
      let fe = Frontend()
      var applied = false
      st.rememberFilesIn(fx.dir / "agent-config")
      doAssert not st.runCommand(fe, $(%*{"kind": "show file", "path": raw}), applied).isError
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      doAssert st.settle(st.referencesLoaded), "the archive was not read"
      let trace = st.sessions[0].base
      st.apply Command(kind: ckStoreReference, refStore: StoredReference(name: "agent",
        trace: trace, fromMs: 0, toMs: 100))
      doAssert st.settle(st.references.entries.anyIt(it.name == "agent")),
        "the sweep was not stored"
      var id = ""
      for e in st.references.entries:
        if e.name == "agent": id = e.id
      block referenceExplain:
        let parts = """{"parts":["references"]}"""
        doAssert st.stateReport(fe, parts).body["references"].len == 0
        st.apply Command(kind: ckViewReference, refId: id)
        let reading = st.stateReport(fe, parts).body["references"]
        doAssert reading.len == 1 and st.refViews[0].waiting
        doAssert not reading[0].hasKey("signal") and not reading[0].hasKey("spectrum"),
          "a reference still reading has an explanation"
        doAssert st.settle(not st.refViews[0].waiting and st.refViews[0].ys.len > 0)
        let w = st.refViews[0]
        var referenceDrawn = true
        var spectrumDrawn = true
        let mark = "reference.view " & $w.id & "."
        let refFe = Frontend(plotDrawn: proc (name: string): bool =
          referenceDrawn and (name == mark & "signal" or
            (spectrumDrawn and name == mark & "spectrum")))
        let shown = st.stateReport(refFe, parts).body["references"][0]
        doAssert shown["id"].getInt == w.id
        for (key, kind) in [("signal", pkReferenceSignal), ("spectrum", pkReferenceSpectrum)]:
          doAssert shown.getOrDefault(key) == %*{"explain": explain(kind, refViewFacts(w))},
            "missing or incorrect Reference explanation: " & key
        referenceDrawn = false
        let collapsed = st.stateReport(refFe, parts).body["references"][0]
        doAssert collapsed["id"].getInt == w.id
        doAssert not collapsed.hasKey("signal") and not collapsed.hasKey("spectrum"),
          "a collapsed Reference has an explanation"
        referenceDrawn = true
        spectrumDrawn = false
        let withoutSpectrum = st.stateReport(refFe, parts).body["references"][0]
        doAssert withoutSpectrum.hasKey("signal") and not withoutSpectrum.hasKey("spectrum"),
          "Reference explains a pane it did not draw"
        st.apply Command(kind: ckCloseRefView, refWindow: w.id)
        doAssert st.stateReport(fe, parts).body["references"].len == 0
      st.apply Command(kind: ckSelectReference, refId: id)
      let toggled = st.runCommand(fe, $(%*{"kind": "correlate", "correlate": true}), applied)
      doAssert not toggled.isError, toggled
      doAssert st.settle(st.sessions.anyIt(it.derived) and st.jobs.active.len == 0),
        "the correlated record was not shown"
      var picture: Picture
      var seconds = 0.0
      let since = getMonoTime()
      var replies = @[
        toggled,
        st.stateReport(fe, "{}"),
        headers(st, """{"trace":""" & $trace & "}"),
        screenshot(fe, """{"window":"plot"}""", picture),
        waited(busy(st, fe).len == 0, since, getMonoTime(), busy(st, fe)),
      ]
      let refused = waitArgs("{}", seconds)
      if refused.len > 0: replies.add refused
      let key = correlatedPath(raw)
      let once = "correlated\\u0000"
      let twice = "correlated\\\\u0000"
      for reply in replies:
        doAssert key notin reply and once notin reply and twice notin reply, reply
      let files = st.stateReport(fe, """{"parts":["files"]}""").body["files"]
      var derived = false
      for f in files:
        if f.hasKey("derived") and f["derived"].getBool:
          derived = true
          doAssert f["path"].getStr == raw and f["origin"].getStr == raw
      doAssert derived, "no derived session was described"
  block ruleEditsInTheListsOfTheState:
    # the lists of killed, reversed and excluded traces are the effective ones, and
    # `ruleEdits` names what a project rule gives and since when
    var st = initAppState()
    let fe = Frontend()
    var applied = false
    let land = currentSourcePath.parentDir.parentDir / "samples" / "land" / "shots.sgy"
    st.rememberFilesIn(getTempDir() / ("viewseg-agent-rules-" & $getCurrentProcessId()))
    doAssert not st.runCommand(fe, $(%*{"kind": "show file", "path": land}), applied).isError
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
    for (kind, comp) in [("killed", 12), ("reversed", 12)]:
      doAssert not st.runCommand(fe, $(%*{"kind": "trace rule", "ruleLine": 1001,
        "rulePoint": 101, "ruleIndex": 1, "ruleComponent": comp, "ruleKind": kind,
        "ruleOn": true, "ruleFrom": 1772323230}), applied).isError
    doAssert not st.runCommand(fe, $(%*{"kind": "go to gather", "gather": 1}), applied).isError
    doAssert st.settle(st.panel(MainPanel).laidOut)
    discard st.drainInbox()
    var p = st.stateReport(fe, """{"parts":["panels"]}""").body["panels"][0]
    doAssert p["killed"] == %*[96], "the killed list is not the effective one: " & $p["killed"]
    doAssert p["reversedTraces"] == %*[96]
    doAssert p["ruleEdits"].len == 1 and p["ruleEdits"][0]["trace"].getInt == 96 and
      p["ruleEdits"][0]["kinds"]["killed"]["since"].getFloat == 1772323230.0 and
      "UTC" in p["ruleEdits"][0]["kinds"]["reversed"]["sinceWords"].getStr, $p["ruleEdits"]
    doAssert not st.runCommand(fe, $(%*{"kind": "go to gather", "gather": 0}), applied).isError
    doAssert st.settle(st.panel(MainPanel).laidOut)
    discard st.drainInbox()
    p = st.stateReport(fe, """{"parts":["panels"]}""").body["panels"][0]
    doAssert p["killed"].len == 0 and p["ruleEdits"].len == 0, "the first record has no rule"
    st.shutdown()

  block cutListsOfThePanelsSayHowManyThereAre:
    # each edit list is cut at `limit`; the count beside it is of the whole list
    var st = initAppState()
    let fe = Frontend()
    var applied = false
    let land = currentSourcePath.parentDir.parentDir / "samples" / "land" / "shots.sgy"
    st.rememberFilesIn(getTempDir() / ("viewseg-agent-cut-" & $getCurrentProcessId()))
    const Counts = ["killedCount", "reversedTraceCount", "excludedTraceCount",
      "ruleEditCount", "ownFilterCount"]
    let empty = st.stateReport(fe, """{"parts":["panels"]}""").body["panels"][0]
    for key in Counts:
      doAssert empty.getOrDefault(key) == %0, key & " with no file shown: " & $empty
    doAssert not st.runCommand(fe, $(%*{"kind": "show file", "path": land}), applied).isError
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
    doAssert st.settle(not st.editsChecking(st.sessions[0].path)), "the edits still wait"
    # a different number in each list, so that no count can pass for another
    for (edit, traces) in [("killed", @[0, 1, 2, 3, 4, 5, 6]), ("reversed", @[0, 1, 2, 3, 4, 5]),
        ("excluded", @[10, 11, 12, 13, 14])]:
      for t in traces:
        let reply = st.runCommand(fe, $(%*{"kind": "edit traces", "edit": edit,
          "edited": [t], "on": true}), applied)
        doAssert applied and not reply.isError, reply
    for t in 14..17:
      let reply = st.runCommand(fe, $(%*{"kind": "own filter", "edited": [t], "on": true,
        "processing": {"band": "band-pass", "f1": 10, "f2": 12, "f3": 55, "f4": 60}}), applied)
      doAssert applied and not reply.isError, reply
    for point in 101 .. 103:
      doAssert not st.runCommand(fe, $(%*{"kind": "trace rule", "ruleLine": 1001,
        "rulePoint": point, "ruleIndex": 1, "ruleComponent": 12, "ruleKind": "killed",
        "ruleOn": true}), applied).isError
    discard st.drainInbox()
    let whole = st.stateReport(fe, """{"parts":["panels"]}""").body["panels"][0]
    let few = st.stateReport(fe, """{"parts":["panels"],"limit":2}""").body["panels"][0]
    doAssert few["ownFilters"][0]["place"].getStr == "instead", "panel still says after"
    doAssert few["ownFilters"][0]["words"].getStr ==
      "Band-pass 12-55 Hz, instead of the plot's filters"
    doAssert few["ownFilters"][1]["place"].getStr == "after"
    for (list, count) in [("killed", "killedCount"), ("reversedTraces", "reversedTraceCount"),
        ("excludedTraces", "excludedTraceCount"), ("ruleEdits", "ruleEditCount"),
        ("ownFilters", "ownFilterCount")]:
      doAssert whole[list].len > 2 and few[list].len == 2, list & ": " & $whole[list]
      doAssert few.getOrDefault(count) == %whole[list].len and
        whole.getOrDefault(count) == %whole[list].len,
        count & " is not the length of the whole " & list & ": " & $few.getOrDefault(count)
    st.shutdown()

  jobCountsPart()
  jobCountsOverview()
  agentAdd()
  agentJobCounts()
  agentLimits()
  echo "tagenttools: ok"

when isMainModule:
  main()
