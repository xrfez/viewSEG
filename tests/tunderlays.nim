## The pictures under the map in the state (`ckUnderlay`), without a window:
##
## - a picture added in a window is opened on a job and shown (placed directly with no
##   map system), and kept for a project; one that is not a picture, or not there, is
##   refused or missing, in words, and stays in the list;
## - the same picture twice, and a ninth, are refused in words and change nothing;
## - show, opacity, move up and down and remove, in a window; a picture taken away stops its
##   open and its answer is dropped;
## - what an agent may do (`ckUnderlay` is offered): its picture is for the session and not
##   kept; it may show, hide and set the opacity of a picture the user added, for the session,
##   with what the project keeps unchanged; it may not remove, move or choose the system of
##   one; the same through the `command` tool, and the `state` tool's map part lists them;
## - a system code that is not one is refused; a system chosen for a picture is kept;
## - with the coordinate library, a map system set after the picture was opened places it
##   again, through a mesh.
##
## Seen to fail: with `mapFacts` leaving `underlays` unfilled, "drawn over 1 underlay" not
## found in the map's explain text (block map_explain_names_underlays); with the agent's picture kept (`sessionOnly` ignored by `keptUnderlays`),
## "an agent's picture was kept"; with an agent's opacity written to `kept`, "the project's
## opacity changed"; with the agent's remove allowed, "an agent removed the user's picture";
## with a stale answer taken, "a removed picture came back"; with the ninth accepted, "a
## ninth picture". With `onFinished` ending an underlay row only for `jsCancelled`, a running
## open that returned cleanly stayed `usOpening` with its dead job ("the row keeps a dead job"),
## and one that ended done or failed with nothing posted stayed opening
## ("the open ended without a result").

import std/[atomics, json, options, os, strutils, tempfiles]
import viewSEG/core/[coords, crsdef, explain, inbox, jobs, underlayjobs, underlayplace]
import viewSEG/core/state {.all.}
import viewSEG/remote/[protocol, schema, tools]
import utils/[tiffwrite, waiting]

var
  holdRead: Gate
  readHeld: Gate

proc holdUnderlayRead(id: JobId; phase: string; back: bool) {.nimcall, gcsafe, raises: [].} =
  ## Holds the underlay open at "reading its tags", so a cancel is asked while it runs.
  discard id
  if phase != "reading its tags" or back: return
  readHeld.open()
  var n = 0
  while not holdRead.isOpen and n < 120000:
    sleep 1
    inc n

const
  Utm14 = [uint64 1, 1, 0, 3, 1024, 0, 1, 1, 1025, 0, 1, 1, 3072, 0, 1, 32614]
    ## a GeoKey directory: projected, pixel is area, EPSG:32614

proc rgbPicture(w, h: int): PictureSpec =
  ## An RGB picture of `w` x `h` pixels in strips of four rows, placed at 1000, 2000 with
  ## a pixel of one metre, in EPSG:32614.
  result = picture(w, h, 8, 3, 2)
  result.rowsPerStrip = 4
  var y = 0
  while y < h:
    result.content.add newSeq[byte](min(4, h - y) * w * 3)
    y += 4
  result.extra.add doubleTag(33550, [1.0, 1.0, 0.0], false)
  result.extra.add doubleTag(33922, [0.0, 0.0, 0.0, 1000.0, 2000.0, 0.0], false)
  result.extra.add intTag(34735, 3, Utm14, false)

proc save(dir, name: string): string =
  result = dir / name
  var s = ""
  for b in build(TiffSpec(pictures: @[rgbPicture(16, 16)])).data: s.add char(b)
  writeFile(result, s)

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); cond) and (discard st.drainInbox(); cond))

proc said(st: AppState; words: string): bool =
  for e in st.log:
    if words in e.text: return true

proc add(st: var AppState; file: string; origin = coWindow; code = "") =
  st.apply Command(kind: ckUnderlay, origin: origin, underlayDo: uaAdd, underlayFile: file,
    underlayCode: code)

proc paths(st: AppState): seq[string] =
  for r in st.underlays: result.add r.entry.key.extractFilename

proc row(st: AppState; file: string): UnderlayRow =
  let i = st.underlays.find(file)
  doAssert i >= 0, file & " is not in the list"
  st.underlays[i]

proc main*() =
  let dir = createTempDir("underlays", "")
  defer: removeDir(dir)
  var st = initAppState()
  st.rememberFilesIn(dir / "config")

  doAssert ckUnderlay in Offered and ckUnderlay notin Preferences and
    ckUnderlay notin WritesAFile, "an agent may ask for an underlay"
  let a = save(dir, "a.tif")
  let b = save(dir, "b.tif")

  block add_opens_and_shows:
    st.add a
    doAssert st.row(a).status == usOpening and st.underlays.len == 1
    doAssert st.settle(st.row(a).status == usShown), "never opened: " & st.row(a).sentence
    doAssert st.row(a).placement.kind == pkDirect, "no map system: drawn as it is"
    doAssert st.row(a).info.width == 16 and st.row(a).entry.shown and
      st.row(a).entry.opacity == 1.0
    doAssert st.keptUnderlays.len == 1 and not st.row(a).sessionOnly

  block map_explain_names_underlays:
    let drawn = explain(pkMap, st.mapFacts("m", "m"))
    doAssert "drawn over 1 underlay" in drawn and "a.tif, placed" in drawn and
      "An underlay is placed where its file says" in drawn, drawn
    st.apply Command(kind: ckUnderlay, underlayDo: uaShow, underlayFile: a,
      underlayShown: false)
    let hidden = explain(pkMap, st.mapFacts("m", "m"))
    doAssert "a.tif" notin hidden and "underlay" notin hidden and "with no basemap" in hidden,
      hidden
    st.apply Command(kind: ckUnderlay, underlayDo: uaShow, underlayFile: a,
      underlayShown: true)

  block refusals:
    st.add a
    doAssert st.said("is under the map already"), "the same picture twice"
    doAssert st.underlays.len == 1
    st.add "relative.tif"
    doAssert st.said("absolute path") and st.underlays.len == 1
    let text = dir / "words.tif"
    writeFile(text, "not a picture at all")
    st.add text
    doAssert st.settle(st.row(text).status == usRefused), "a text file shown"
    doAssert st.row(text).sentence.len > 0
    let gone = dir / "gone.tif"
    st.add gone
    doAssert st.settle(st.row(gone).status == usMissing), "a missing file not said"
    doAssert "not found" in st.row(gone).sentence, st.row(gone).sentence
    doAssert st.paths == @["a.tif", "words.tif", "gone.tif"], "added at the bottom"
    st.add b, code = "junk"
    doAssert st.underlays.len == 3, "a bad system code added a picture"
    for n in ["words.tif", "gone.tif"]:
      st.apply Command(kind: ckUnderlay, underlayDo: uaRemove, underlayFile: dir / n)
    doAssert st.paths == @["a.tif"]

  block ninth:
    for i in 1 .. 7:
      st.add save(dir, "p" & $i & ".tif")
    doAssert st.underlays.len == MaxUnderlays
    st.add save(dir, "p8.tif")
    doAssert st.underlays.len == MaxUnderlays, "a ninth picture"
    doAssert st.said("at most 8 underlays"), "the limit is not said"
    doAssert st.settle(st.underlays[^1].status == usShown)
    for i in 2 .. 7:
      st.apply Command(kind: ckUnderlay, underlayDo: uaRemove,
        underlayFile: dir / ("p" & $i & ".tif"))
    doAssert st.paths == @["a.tif", "p1.tif"]
    doAssert st.settle(st.underlays.len == 2)

  block window_changes:
    let p1 = dir / "p1.tif"
    st.apply Command(kind: ckUnderlay, underlayDo: uaMoveUp, underlayFile: p1)
    doAssert st.paths == @["p1.tif", "a.tif"]
    st.apply Command(kind: ckUnderlay, underlayDo: uaMoveDown, underlayFile: p1)
    doAssert st.paths == @["a.tif", "p1.tif"]
    st.apply Command(kind: ckUnderlay, underlayDo: uaOpacity, underlayFile: a,
      underlayOpacity: 0.4)
    st.apply Command(kind: ckUnderlay, underlayDo: uaShow, underlayFile: a,
      underlayShown: false)
    doAssert st.row(a).entry.opacity == 0.4 and not st.row(a).entry.shown
    doAssert st.row(a).kept == st.row(a).entry, "a window's change is kept"
    doAssert st.row(a).status == usShown, "the open was not redone for a show"
    st.apply Command(kind: ckUnderlay, underlayDo: uaShow, underlayFile: a,
      underlayShown: true)
    st.apply Command(kind: ckUnderlay, underlayDo: uaOpacity, underlayFile: a,
      underlayOpacity: 1.0)
    st.apply Command(kind: ckUnderlay, underlayDo: uaSystem, underlayFile: a,
      underlayCode: "nonsense")
    doAssert st.row(a).entry.crs.isNone, "a bad code chosen"
    st.apply Command(kind: ckUnderlay, underlayDo: uaRemove, underlayFile: dir / "nothing.tif")
    doAssert st.said("no underlay"), "removing what is not there is not said"

  block stale_answer:
    let c = save(dir, "c.tif")
    st.add c
    st.apply Command(kind: ckUnderlay, underlayDo: uaRemove, underlayFile: c)
    discard st.settle(st.jobs.active.len == 0)
    discard st.drainInbox()
    doAssert st.underlays.find(c) < 0, "a removed picture came back"

  block agent_rules:
    let d = save(dir, "d.tif")
    st.add d, coAgent
    doAssert st.row(d).sessionOnly
    doAssert st.settle(st.row(d).status == usShown)
    for r in st.keptUnderlays:
      doAssert r.key != d, "an agent's picture was kept"
    doAssert st.keptUnderlays.len == 2
    st.apply Command(kind: ckUnderlay, origin: coAgent, underlayDo: uaOpacity,
      underlayFile: a, underlayOpacity: 0.25)
    st.apply Command(kind: ckUnderlay, origin: coAgent, underlayDo: uaShow, underlayFile: a,
      underlayShown: false)
    doAssert st.row(a).entry.opacity == 0.25 and not st.row(a).entry.shown,
      "the session shows the agent's change"
    doAssert st.row(a).kept.opacity == 1.0 and st.row(a).kept.shown,
      "the project's opacity changed"
    doAssert st.keptUnderlays[0].opacity == 1.0 and st.keptUnderlays[0].shown
    for kind in [uaRemove, uaMoveUp, uaMoveDown]:
      st.apply Command(kind: ckUnderlay, origin: coAgent, underlayDo: kind, underlayFile: a)
    st.apply Command(kind: ckUnderlay, origin: coAgent, underlayDo: uaSystem,
      underlayFile: a, underlayCode: "EPSG:4326")
    doAssert st.paths == @["a.tif", "p1.tif", "d.tif"], "an agent removed or moved the user's"
    doAssert st.row(a).entry.crs.isNone, "an agent chose the user's picture's system"
    doAssert st.said("added by the user")
    st.apply Command(kind: ckUnderlay, origin: coAgent, underlayDo: uaMoveUp, underlayFile: d)
    doAssert st.paths == @["a.tif", "d.tif", "p1.tif"], "an agent moves its own"
    # a window's change to the picture makes it the user's value
    st.apply Command(kind: ckUnderlay, underlayDo: uaOpacity, underlayFile: a,
      underlayOpacity: 0.5)
    doAssert st.row(a).kept.opacity == 0.5

  block through_the_tools:
    let e = save(dir, "e.tif")
    var applied = false
    let fe = Frontend()
    let said = st.runCommand(fe, $(%*{"kind": "underlay", "underlayDo": "add",
      "underlayFile": e}), applied)
    doAssert applied, said
    doAssert st.row(e).sessionOnly, "the command tool's picture is for the session"
    doAssert st.settle(st.row(e).status == usShown)
    let raw = st.stateReport(fe, """{"parts":["map"]}""")
    let report = parseJson(parseJson(raw)["content"][0]["text"].getStr)
    var found = false
    for u in report["map"]["underlays"]:
      if u["path"].getStr == e:
        found = true
        doAssert u["status"].getStr == "shown" and u["sessionOnly"].getBool and
          u["shown"].getBool and u["opacity"].getFloat == 1.0 and u["width"].getInt == 16 and
          u["placement"].getStr == "pkDirect" and u["name"].getStr == "e.tif", $u
    doAssert found, "the state tool does not list the picture"
    doAssert report["map"]["underlays"].len == st.underlays.len

  block user_change_leaves_agents_out_of_kept:
    # a window's change is made to what the project keeps, never copied from the session
    var s = initAppState()
    s.rememberFilesIn(dir / "config-kept")
    let a2 = save(dir, "ka.tif")
    let b2 = save(dir, "kb.tif")
    s.add a2
    s.add b2
    doAssert s.settle(s.row(a2).status == usShown and s.row(b2).status == usShown)
    s.apply Command(kind: ckUnderlay, origin: coAgent, underlayDo: uaShow, underlayFile: a2,
      underlayShown: false)
    s.apply Command(kind: ckUnderlay, origin: coAgent, underlayDo: uaOpacity,
      underlayFile: a2, underlayOpacity: 0.2)
    s.apply Command(kind: ckUnderlay, underlayDo: uaOpacity, underlayFile: b2,
      underlayOpacity: 0.5)
    doAssert s.row(a2).kept.shown and s.row(a2).kept.opacity == 1.0,
      "an agent's change reached what the project keeps"
    doAssert s.row(b2).kept.opacity == 0.5 and s.row(b2).entry.opacity == 0.5
    doAssert not s.row(a2).entry.shown and s.row(a2).entry.opacity == 0.2,
      "the session lost the agent's change"
    s.apply Command(kind: ckUnderlay, underlayDo: uaMoveDown, underlayFile: a2)
    doAssert s.paths == @["kb.tif", "ka.tif"]
    doAssert s.row(a2).kept.shown and s.row(a2).kept.opacity == 1.0,
      "a move reached the agent's change into what the project keeps"
    when HaveCoords:
      s.apply Command(kind: ckUnderlay, underlayDo: uaSystem, underlayFile: a2,
        underlayCode: "EPSG:32614")
      doAssert s.row(a2).kept.crs.isSome, "the chosen system is not kept"
      doAssert s.row(a2).kept.shown and s.row(a2).kept.opacity == 1.0,
        "a system choice reached the agent's change into what the project keeps"
      doAssert not s.row(a2).entry.shown and s.row(a2).entry.opacity == 0.2
    # an agent's picture the user then edits stays for the session: out of the project
    let g = save(dir, "kg.tif")
    s.add g, coAgent
    s.apply Command(kind: ckUnderlay, underlayDo: uaOpacity, underlayFile: g,
      underlayOpacity: 0.3)
    doAssert s.row(g).entry.opacity == 0.3 and s.row(g).sessionOnly
    for e in s.keptUnderlays:
      doAssert e.key != g, "an agent's underlay the user edited was kept"
    discard s.shutdown()

  block cancelled_open_is_refused:
    # the lane is held, so the open waits queued; a cancelled or removed job leaves no row
    # opening with a dead job
    var s = initAppState()
    s.rememberFilesIn(dir / "config-cancel")
    var release: Atomic[bool]
    let holder = s.jobs.submit(JobSpec(title: "Holds the lane", lane: jlInteractive),
      proc (ctx: JobContext) {.gcsafe.} =
      while not release.load: sleep 5)
    for remove in [false, true]:
      let f = save(dir, "w" & $remove & ".tif")
      s.add f
      doAssert s.row(f).status == usOpening
      let job = s.row(f).job
      doAssert job != NoJob
      s.apply(if remove: Command(kind: ckRemoveJob, job: job)
              else: Command(kind: ckCancelJob, job: job))
      doAssert s.settle(s.row(f).job == NoJob), "the row keeps a dead job, removed: " & $remove
      doAssert s.row(f).status == usRefused and s.row(f).sentence == "the open was cancelled",
        $s.row(f).status & ": " & s.row(f).sentence
    release.store true
    s.apply Command(kind: ckCancelJob, job: holder)
    doAssert s.settle(s.jobs.active.len == 0)
    discard s.shutdown()

  block cancelled_running_open_is_refused:
    # the open is held in its read, so the cancel is asked while it runs; a clean return
    # must still refuse the row. A second add while the refused row remains is the duplicate
    # refusal: the retry removes it, then the same file opens again.
    var s = initAppState()
    s.rememberFilesIn(dir / "config-run")
    let f = save(dir, "run.tif")
    holdRead.close()
    readHeld.close()
    setJobHook(holdUnderlayRead)
    var id = NoJob
    var rowId = 0
    try:
      s.add f
      doAssert waitUntil(readHeld.isOpen), "the open never reached reading"
      id = s.row(f).job
      let info = s.jobs.info(id)
      doAssert info.isSome and info.get.state == jsRunning, "the open is not running"
      rowId = s.row(f).id
      s.apply Command(kind: ckCancelJob, job: id)
      holdRead.open()
      doAssert s.settle(s.jobs.active.len == 0), "job did not end"
      doAssert s.row(f).status == usRefused and s.row(f).job == NoJob and
        s.row(f).sentence == "the open was cancelled",
        "the row keeps a dead job: " & $s.row(f).status & " job " & $s.row(f).job &
        " [" & s.row(f).sentence & "]"
      s.mailbox.post Msg(job: id, kind: mkUnderlayOpened, underlayId: rowId,
        underlayInfo: UnderlayInfo(ok: true, width: 99),
        underlayPlace: Placement(kind: pkDirect))
      discard s.drainInbox()
      doAssert s.row(f).status == usRefused and s.row(f).info.width == 0 and
        s.row(f).job == NoJob, "a late opened message was taken"
    finally:
      holdRead.open()
      setJobHook(nil)
    s.apply Command(kind: ckUnderlay, underlayDo: uaRemove, underlayFile: f)
    s.add f
    doAssert s.row(f).status == usOpening and s.row(f).id != rowId
    doAssert s.settle(s.row(f).status == usShown), "the same file did not open again: " &
      s.row(f).sentence
    discard s.shutdown()

  block open_that_ended_with_nothing_is_refused:
    # the read is held, so nothing has been posted; ending the job done, and failed, with
    # no cancel must refuse the row. The real answer that follows is dropped.
    var s = initAppState()
    s.rememberFilesIn(dir / "config-empty")
    let f = save(dir, "empty.tif")
    let g = save(dir, "failed.tif")
    holdRead.close()
    readHeld.close()
    setJobHook(holdUnderlayRead)
    try:
      s.add f
      doAssert waitUntil(readHeld.isOpen), "the open never reached reading"
      let id = s.row(f).job
      s.onFinished(JobInfo(id: id, state: jsDone))
      doAssert s.row(f).status == usRefused and s.row(f).job == NoJob and
        s.row(f).sentence == "the open ended without a result",
        "the open ended without a result: " & $s.row(f).status & " job " & $s.row(f).job &
        " [" & s.row(f).sentence & "]"
      s.add g
      doAssert s.row(g).status == usOpening, "the second open did not wait"
      let failed = s.row(g).job
      s.onFinished(JobInfo(id: failed, state: jsFailed, error: "the read failed"))
      doAssert s.row(g).status == usRefused and s.row(g).job == NoJob and
        s.row(g).sentence == "the open ended without a result",
        "a failed open with nothing posted stayed opening: " & $s.row(g).status &
        " [" & s.row(g).sentence & "]"
      holdRead.open()
      setJobHook(nil)
      doAssert s.settle(s.jobs.active.len == 0), "the held opens did not end"
      doAssert s.row(f).info.width == 0 and s.row(g).info.width == 0 and
        s.row(f).sentence == "the open ended without a result" and
        s.row(g).sentence == "the open ended without a result",
        "a late answer after an empty end was taken"
    finally:
      holdRead.open()
      setJobHook(nil)
    discard s.shutdown()

  block late_answer_after_readd:
    var s = initAppState()
    s.rememberFilesIn(dir / "config-late")
    var release: Atomic[bool]
    discard s.jobs.submit(JobSpec(title: "Holds the lane", lane: jlInteractive),
      proc (ctx: JobContext) {.gcsafe.} =
      while not release.load: sleep 5)
    let f = save(dir, "late.tif")
    s.add f
    let oldId = s.row(f).id
    let oldJob = s.row(f).job
    s.apply Command(kind: ckUnderlay, underlayDo: uaRemove, underlayFile: f)
    s.add f
    doAssert s.row(f).id != oldId
    var late = UnderlayInfo(ok: true, width: 99)
    s.mailbox.post Msg(job: oldJob, kind: mkUnderlayOpened, underlayId: oldId,
      underlayInfo: late, underlayPlace: Placement(kind: pkDirect))
    discard s.drainInbox()
    doAssert s.row(f).status == usOpening and s.row(f).info.width == 0,
      "a late answer of the removed row was taken"
    release.store true
    doAssert s.settle(s.row(f).status == usShown and s.row(f).info.width == 16)
    discard s.shutdown()

  block refusals_say_underlay:
    var s = initAppState()
    s.rememberFilesIn(dir / "config-words")
    let f = save(dir, "words1.tif")
    s.add f
    doAssert s.settle(s.row(f).status == usShown)
    let before = s.paths
    let seen = s.log.len
    s.add ""
    s.add "relative.tif"
    s.apply Command(kind: ckUnderlay, underlayDo: uaOpacity, underlayFile: f,
      underlayOpacity: NaN)
    s.apply Command(kind: ckUnderlay, underlayDo: uaRemove, underlayFile: dir / "no.tif")
    s.apply Command(kind: ckUnderlay, underlayDo: uaMoveUp, underlayFile: f)
    var refusals = 0
    for i in seen ..< s.log.len:
      inc refusals
      doAssert "picture" notin s.log[i].text.toLowerAscii, s.log[i].text
    doAssert refusals >= 5, "the refusals were not all said"
    doAssert s.paths == before and s.row(f).entry.opacity == 1.0,
      "a refused change changed the list"
    let gone = dir / "nowhere.tif"
    s.add gone
    doAssert s.settle(s.row(gone).status == usMissing)
    doAssert "picture" notin s.row(gone).sentence.toLowerAscii
    let text = dir / "words2.tif"
    writeFile(text, "not an underlay")
    s.add text
    doAssert s.settle(s.row(text).status == usRefused)
    doAssert "picture" notin s.row(text).sentence.toLowerAscii, s.row(text).sentence
    discard s.shutdown()

  when HaveCoords:
    block project_system_reopens_each_once:
      var s = initAppState()
      s.rememberFilesIn(dir / "config-reopen")
      var names: seq[string] = @[]
      for i in 1 .. 5:
        let f = save(dir, "r" & $i & ".tif")
        s.add f
        names.add f
      s.apply Command(kind: ckUnderlay, underlayDo: uaShow, underlayFile: names[2],
        underlayShown: false)
      s.apply Command(kind: ckUnderlay, underlayDo: uaOpacity, underlayFile: names[3],
        underlayOpacity: 0.3)
      proc reads(s: AppState): int =
        for j in s.jobs.list:
          if j.spec.title.startsWith("Read r"): inc result
      doAssert s.settle(s.underlays.len == 5 and s.jobs.active.len == 0)
      doAssert s.reads == 5
      let order = s.paths
      s.apply Command(kind: ckProjectCrs, crsCode: "EPSG:32140")
      doAssert s.settle(s.reads == 10 and s.jobs.active.len == 0), $s.reads
      s.apply Command(kind: ckProjectCrs)
      doAssert s.settle(s.reads == 15 and s.jobs.active.len == 0), $s.reads
      doAssert s.paths == order and not s.row(names[2]).entry.shown and
        s.row(names[3]).entry.opacity == 0.3
      discard s.shutdown()

  when HaveCoords:
    block map_system_places_again:
      doAssert st.underlays.len > 0
      st.apply Command(kind: ckProjectCrs, crsCode: "EPSG:32140")
      doAssert st.settle(st.row(a).placement.kind == pkMesh and st.row(a).status == usShown),
        "the picture was not placed in the new system"
      st.apply Command(kind: ckUnderlay, underlayDo: uaSystem, underlayFile: a,
        underlayCode: "EPSG:32614")
      doAssert st.row(a).entry.crs.get.origin == coUser and
        st.row(a).entry.crs.get.def.code == "EPSG:32614"
      doAssert st.row(a).kept.crs.isSome, "a window's choice of system is kept"
      doAssert st.settle(st.row(a).status == usShown and st.row(a).placement.kind == pkMesh)
      st.apply Command(kind: ckUnderlay, underlayDo: uaClearSystem, underlayFile: a)
      doAssert st.row(a).entry.crs.isNone

  discard st.shutdown()
  echo "tunderlays: ok"

when isMainModule:
  main()
