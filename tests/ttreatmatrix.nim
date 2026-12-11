## What is remembered about a file, run through every state a content of the records database
## may be in when the file is next met, and every way it is met, to the state the next run finds.
##
## The content of the file's size and first and last 64 KiB (one at most here), seeded before
## the run:
##   kind:  none (no content) | treat (only what the file is treated as: continuous) | edits
##          (trace 1 killed) | both
##   time:  the modification time its sighting has is the file's (the stamp proves it) | another
##          (the file touched or copied)
##   hash:  the hash of every byte not known | known, the file's | known, another content's
##          (seen at another path; a content the stamp proves is never one of these)
## What this run does: list the folder | list it, then open the file | open the file | open,
## kill trace 0 | open and, while it is being decided, set the file to time sliced (refused,
## with words, while its hash decides) | list, set the file to time sliced.
## The next run opens the file and waits for what is remembered; then:
##   - the content is the file's ("own") when the stamp proves it, or when its hash is the
##     file's (the hash of every byte decides when the stamp does not; a content whose hash is
##     not known cannot be told, and the file is new);
##   - the choice shown: time sliced after a choice; continuous when the content is own and has
##     it; else none (automatic);
##   - its edits (trace 1): applied when it is own and has them;
##   - trace 0 killed: applied after an edit;
##   - a content that is not the file's stands as it was written.
## In the list of the first run, a choice of the content shows whether or not the stamp proves
## it; when it does not, it is shown as not in use (no job goes by it) until the file's hash
## says whose it is. Listed, then opened in the same run, the file shows once it is identified
## what the next run shows of it.
##
## Every cell is compared with the model above; a failing run lists the cells that differ.

import std/[importutils, json, options, os, sequtils, strutils, tables, times]
import parseSEG
import viewSEG/core/state {.all.}
import viewSEG/core/reads/files
import viewSEG/core/appstate
import viewSEG/core/[agentlevel, edits, filelist, identity, jobs, pathlist, recordingkind, treatas]
import viewSEG/remote/[protocol, tools]
import viewSEG/view/[filetable, recordingwords]
import utils/[fixtures, kindfiles, records, steps, waiting]

privateAccess(AppState)
privateAccess(Remembered)

type
  DocKind = enum dkNone = "none", dkTreat = "treat", dkEdits = "edits", dkBoth = "both"
  DocTime = enum tmSame = "time same", tmOther = "time other"
  DocHash = enum hhUnknown = "hash unknown", hhSame = "hash same", hhOther = "hash other"
  Action = enum
    acList = "list", acListOpen = "list+open", acOpen = "open", acEdit = "open+edit"
    acForceOpen = "open+force"
    acForce = "list+force"
  Ours = enum oAbsent = "absent", oApplied = "applied"

  Expected = object
    listed: bool ## the choice shows in the first run's list (`acList`, or before the open)
    inRun: Option[RecordingKind]
      ## `acListOpen`: the choice once the file is identified
    shown: Option[RecordingKind]
    stored: bool ## the content's edits (trace 1) are applied
    ours: Ours   ## trace 0

func expected(k: DocKind; t: DocTime; h: DocHash; a: Action): Expected =
  let own = k != dkNone and (t == tmSame or h == hhSame)
  # (open+force while the hash decides: the choice is refused, its content not known yet)
  let checking = k != dkNone and t != tmSame
  result.listed = k in {dkTreat, dkBoth}
  result.shown =
    if a == acForce or (a == acForceOpen and not checking): some rkReceiverSliced
    elif own and k in {dkTreat, dkBoth}: some rkReceiverContinuous
    else: none(RecordingKind)
  result.stored = own and k in {dkEdits, dkBoth}
  if a == acListOpen: result.inRun = result.shown
  result.ours = if a == acEdit: oApplied else: oAbsent

proc appIn(dir: string): AppState =
  result = initAppState()
  result.rememberFilesIn(dir)

proc idle(st: var AppState): bool =
  ## No job left (identifications, hashes, look-ups), every write answered.
  st.settle(st.jobs.active.len == 0 and st.treatJobs.len == 0 and st.allWritten and
    st.remembered.allIt(it.job == NoJob and it.hashJob == NoJob))

proc listed(st: AppState): bool =
  not st.fileList.scanning and st.fileList.entries.len == 1 and
    st.fileList.entries[0].kindState != ksUnread and st.kindJob == NoJob

proc show(st: var AppState; path: string) =
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.sessions.len == 1 and st.remembered.len == 1), "not shown: " & path

proc open(st: var AppState; path: string) =
  ## Shows `path` and waits until what is remembered of it is decided.
  st.show(path)
  doAssert st.settle(st.decided(path) and not st.remembering(path).looking),
    "not decided: " & path & " (" & $st.recordState(path) & ")"

proc kill(st: var AppState; trace: int) =
  st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled,
    edited: @[st.sessions[^1].base + trace], on: true, origin: coWindow)

proc seedFor(cfg: string; f: string; k: DocKind; t: DocTime; h: DocHash) =
  ## The content `k`, `t` and `h` describe, for the file `f`.
  var modified: Time
  let id = quickIdentity(f, modified)
  let real = fullHash(f)
  var treat = TreatAs()
  var edits = EditLists()
  if k in {dkTreat, dkBoth}: treat = TreatAs(kind: some rkReceiverContinuous)
  if k in {dkEdits, dkBoth}: edits.lists[teKilled] = @[1]
  let full = case h
    of hhUnknown: none(uint64)
    of hhSame: some(real)
    of hhOther: some(real xor 1)
  discard seedContentWithChoice(cfg, id, if h == hhOther: "/elsewhere/f.sgd" else: f,
    if t == tmSame: modified else: modified - initDuration(hours = 2), full, treat, edits)

proc main*() =
  installSteps()
  withFixtures fx:
    var cells, wrong: seq[string]
    for k in DocKind:
      for t in DocTime:
        for h in DocHash:
          if k == dkNone and (t != tmSame or h != hhUnknown): continue # (one cell of no content)
          if t == tmSame and h == hhOther: continue # (the stamp would prove another content)
          for a in Action:
            let name = $k & ", " & $t & ", " & $h & ", " & $a
            let at = fx.dir / ("cell" & $cells.len)
            cells.add name
            let cfg = at / "config"
            let f = canonical(writeSpecs(at / "data", "f", [spec(0, 0), spec(0, 1000),
              spec(0, 2000)]))
            let real = fullHash(f)
            if k != dkNone: seedFor(cfg, f, k, t, h)
            let want = expected(k, t, h, a)
            var got = Expected()
            # this run
            var one = appIn(cfg)
            case a
            of acList, acForce:
              one.apply Command(kind: ckBrowse, paths: @[at / "data"])
              doAssert one.settle(one.listed), name & ": not listed"
              got.listed = one.fileList.entries[0].treat.isSet
              # a listing does not hash: a choice of a content the stamp does not prove is
              # shown, but no job uses it until the file's hash confirms the content
              if a == acList and one.treatOf(f).isSet and
                  one.treatInForce(f).isSet != (t == tmSame):
                wrong.add name & ": the listed choice is in force for jobs: " &
                  $one.treatInForce(f).isSet
              if a == acForce:
                one.apply Command(kind: ckTreatAs, treatPath: f, treatKind: "sliced")
                doAssert one.idle, name & ": the choice's look-up did not end"
            of acListOpen:
              one.apply Command(kind: ckBrowse, paths: @[at / "data"])
              doAssert one.settle(one.listed), name & ": not listed"
              got.listed = one.fileList.entries[0].treat.isSet
              one.open(f)
              doAssert one.idle, name & ": what is remembered was not read"
              got.inRun = one.treatOf(f).kind
              doAssert one.treatInForce(f) == one.treatOf(f), name & ": a choice still pending"
              if one.fileList.entries[0].treat.kind != got.inRun:
                got.inRun = some rkShotGather # (the row and the file disagree: never wanted)
            of acOpen, acEdit:
              one.open(f)
              doAssert one.idle, name & ": what is remembered was not read"
              if a == acEdit:
                one.kill(0)
                doAssert one.idle, name & ": not written"
            of acForceOpen:
              holdStep("reading every byte") # the file is not decided before the choice
              one.show(f)
              doAssert one.settle(one.recordState(f) in {rsChecking, rsNew, rsConfirmed}),
                name & ": " & $one.recordState(f)
              let checking = one.recordState(f) == rsChecking
              one.apply Command(kind: ckTreatAs, treatPath: f, treatKind: "sliced")
              doAssert not checking or one.log.anyIt("its choice waits" in it.text),
                name & ": the choice made while the file is checked was not refused in words"
              releaseStep("reading every byte")
              doAssert one.idle, name & ": the choice was not written"
            one.shutdown()
            # the next run
            var two = appIn(cfg)
            two.open(f)
            doAssert two.idle, name & ": the next run did not settle"
            got.shown = two.treatOf(f).kind
            got.stored = two.editsOf(0).has(teKilled, 1)
            got.ours = if two.editsOf(0).has(teKilled, 0): oApplied else: oAbsent
            two.shutdown()
            if a notin {acList, acListOpen}: got.listed = want.listed # (looked at in the list only)
            if a != acListOpen: got.inRun = want.inRun
            var said: seq[string] = @[]
            if got != want: said.add "got " & $got & ", wanted " & $want
            let rows = rowsIn(cfg)
            if h == hhOther: # another content's row stands as it was written
              let theirs = rows.filterIt(it.full == some(real xor 1))
              let theirEdits = if k in {dkEdits, dkBoth}: @[1] else: @[]
              if theirs.len != 1 or theirs[0].listsOf.lists[teKilled] != theirEdits or
                  theirs[0].treatOf.kind.isSome != (k in {dkTreat, dkBoth}):
                said.add "another content's row changed: " & $theirs.len
            if rows.countIt(it.full == some(real)) > 1:
              said.add "two contents of the file's hash: " & dumpRows(cfg)
            if said.len > 0: wrong.add name & ": " & said.join("; ")
    block pendingParts:
      # a listing finds a force in a content the stamp does not prove (it may be another's):
      # shown, not in force. A command that sets another part starts from what is in force, not
      # from what is pending; the hash then confirms the pending part or drops it, and the
      # command's part stays either way
      var n = 0
      for confirms in [true, false]:
        for (origin, level) in [(coWindow, alKeep), (coAgent, alKeep), (coAgent, alChange)]:
          inc n
          let at = fx.dir / ("pending" & $n)
          let cfg = at / "config"
          let f = canonical(writeSpecs(at / "data", "f", [spec(0, 0), spec(0, 1000),
            spec(0, 2000)]))
          seedFor(cfg, f, dkTreat, tmOther, if confirms: hhSame else: hhOther)
          let name = (if confirms: "confirmed" else: "refuted") & " by " & $origin & " at " & $level
          var st = appIn(cfg)
          st.agentLevel = level
          st.apply Command(kind: ckBrowse, paths: @[at / "data"])
          doAssert st.settle(st.listed), name & ": not listed"
          doAssert st.treatOf(f).kind == some(rkReceiverContinuous) and
            not st.treatInForce(f).isSet and tpKind in st.fileList.entries[0].treatPending,
            name & ": the listed choice is not shown pending"
          let row = st.fileList.entries[0]
          doAssert row.kindPending and kindText(row).endsWith(ForcedMark) and
            PendingWords in kindTip(row), name & ": the row does not say it is not in use"
          let answer = st.stateReport(Frontend(), """{"parts":["fileList"]}""")
          let told = parseJson(parseJson(answer)["content"][0]["text"].getStr)["fileList"][
            "entries"][0]["treated"]
          doAssert told["pending"]["recording"].getBool and told["forced"]["recording"].getBool and
            not told["pending"]["grouping"].getBool, name & ": the agent is not told: " & $told
          st.apply Command(kind: ckTreatAs, treatPath: f, treatGrouping: "flag", origin: origin)
          doAssert st.treatInForce(f).kind.isNone and
            st.treatInForce(f).grouping == some(tgByFlag), name & ": the command took the pending"
          doAssert st.treatOf(f).kind.isSome and tpKind in st.fileList.entries[0].treatPending,
            name & ": the pending kind is not shown beneath"
          st.open(f)
          doAssert st.idle, name & ": not settled"
          doAssert st.treatInForce(f).grouping == some(tgByFlag), name & ": the command's part went"
          doAssert st.treatInForce(f).kind == (if confirms: some rkReceiverContinuous
            else: none(RecordingKind)), name & ": the pending kind after the hash"
          doAssert st.treatOf(f) == st.treatInForce(f) and
            st.fileList.entries[0].treatPending == {} and st.treatPendingOf(f) == {},
            name & ": still pending after the hash"
          st.shutdown()
          # what the next run finds: the user's grouping and an agent's from keep up are kept,
          # an agent's at change is not
          let kept = treatAt(cfg, f)
          doAssert kept.grouping == (if origin == coWindow or level == alKeep: some(tgByFlag)
            else: none(TraceGrouping)), name & ": the grouping kept is " & $kept.grouping
    block userBeforeTheConfirm:
      # a content the stamp does not prove holds a force; the user picks another kind before the
      # hash confirms it: the confirmation must not write the old kind over the user's
      let at = fx.dir / "userfirst"
      let cfg = at / "config"
      let f = canonical(writeSpecs(at / "data", "f", [spec(0, 0), spec(0, 1000), spec(0, 2000)]))
      seedFor(cfg, f, dkTreat, tmOther, hhSame)
      var one = appIn(cfg)
      one.apply Command(kind: ckBrowse, paths: @[at / "data"])
      doAssert one.settle(one.listed), "userBeforeTheConfirm: not listed"
      one.apply Command(kind: ckTreatAs, treatPath: f, treatKind: "shot", origin: coWindow)
      one.open(f)
      doAssert one.idle, "userBeforeTheConfirm: not settled"
      doAssert one.treatInForce(f).kind == some rkShotGather
      one.shutdown()
      doAssert treatAt(cfg, f).kind == some rkShotGather,
        "userBeforeTheConfirm: the database says " & dumpRows(cfg)
      doAssert countsIn(cfg).contents == 1, dumpRows(cfg)
      var two = appIn(cfg)
      two.open(f)
      doAssert two.idle, "userBeforeTheConfirm: the next run did not settle"
      doAssert two.treatOf(f).kind == some rkShotGather, "userBeforeTheConfirm: the next run"
      two.shutdown()
    block agentThenUser:
      # the file's own content says continuous and flag; an agent at change sets the kind (shot)
      # before the hash confirms; then the user sets the sort in a window: the agent's kind goes
      # (the user's choice starts from what is kept) and the content's comes back
      let at = fx.dir / "agentuser"
      let cfg = at / "config"
      let f = canonical(writeSpecs(at / "data", "f", [spec(0, 0), spec(0, 1000), spec(0, 2000)]))
      var modified: Time
      let id = quickIdentity(f, modified)
      discard seedContentWithChoice(cfg, id, f, modified - initDuration(hours = 2),
        some(fullHash(f)), TreatAs(kind: some rkReceiverContinuous, grouping: some tgByFlag))
      var st = appIn(cfg)
      st.apply Command(kind: ckBrowse, paths: @[at / "data"])
      doAssert st.settle(st.listed), "agentThenUser: not listed"
      st.agentLevel = alChange
      st.apply Command(kind: ckTreatAs, treatPath: f, treatKind: "shot", origin: coAgent)
      st.open(f)
      doAssert st.idle, "agentThenUser: not settled"
      doAssert st.treatInForce(f).kind == some rkShotGather, "agentThenUser: the agent's kind"
      st.apply Command(kind: ckTreatAs, treatPath: f, treatSubSort: "time", origin: coWindow)
      doAssert st.idle, "agentThenUser: not written"
      doAssert st.treatInForce(f) == TreatAs(kind: some(rkReceiverContinuous),
        grouping: some(tgByFlag), subSort: some(tsByTime)),
        "agentThenUser: the content's kind did not come back: " & $st.treatInForce(f)
      doAssert treatAt(cfg, f) == st.treatInForce(f), "agentThenUser: " & dumpRows(cfg)
      st.shutdown()
    doAssert wrong.len == 0, $wrong.len & " of " & $cells.len & " cells:\n" & wrong.join("\n")
    echo "ttreatmatrix: ", cells.len, " cells"

when isMainModule:
  main()
