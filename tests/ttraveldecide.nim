## What happens to a project's records when it is opened (`core/records/traveldecide`): every row
## of the two tables by name, and every combination of the classes of what was read, held to the
## safety properties that must be true of all of them.
##
## - the writable table, rows 1 to 16, one test each (an unusable or unreadable folder copy
##   is renamed aside under the name it carries, rows 4 and 15; one that failed to read is held,
##   rows 3 and 14; a copy of a newer version
##   is left as it is); the read-only table, its three rows, and
##   the cases the tables do not name (a working copy that cannot be used, a folder copy that
##   is only the pending one in a read-only project), which take the outcome that touches
##   nothing;
## - the properties, over every combination of: working copy absent, unusable, or present (ahead
##   or in step, with a base or none, a pending copy or none); folder copy none, read failed,
##   unusable, newer, or readable (copy id empty, the base's, the pending one's, or another;
##   project id this project's, another's or none; generation below, at or above the base's);
##   writable or not: a folder copy that cannot be used is never taken; a working copy that
##   is ahead is never replaced without being set aside; a write-back is only ever made over the
##   copy this computer wrote or over nothing; a read-only project never writes, sets aside or
##   replaces; the same inputs give the same decision; every row has words exactly when it
##   speaks; a copy set aside names where.
##
## Seen to fail (the module edited, the test run, the edit undone): with row 13 replacing the
## working copy without setting it aside, "row 13"; with another project's id accepted, "row 4,
## another project's id"; with row 12 written back over the other line, "row 12"; with the
## pending copy not recognised, "row 10 then 8"; with the read-only view setting the working
## copy aside, "read-only row 2"; with a generation equal to the base's counted as newer, "row
## 12"; with the blocked row taking the folder copy, "row 15"; with row 6 pausing the
## write-back, "row 6, no base"; with a folder copy that cannot be used left in place (session
## only), "row 15"; with a read-only project renaming the unusable copy, "a read-only project
## writes nothing".

import std/[sets, strutils]
import viewSEG/core/records/traveldecide

const
  Pid = "p1"
  Base = "base-copy"
  Pending = "pending-copy"
  Other = "other-copy"
  Aside = "/aside/x.vsdb"
  FolderAside = "/proj/records.aside.vsdb"

proc local(ahead = false; base = true; pending = false;
    baseGen = 5'i64): LocalInfo =
  result = LocalInfo(projectId: Pid, present: true, readable: true,
    changeSeq: 10,
    writtenSeq: 10, asidePath: Aside, changedAtText: "10:00")
  if ahead:
    result.changeSeq = 12
  if base:
    result.baseCopyId = Base
    result.baseGeneration = baseGen
  if pending:
    result.pendingCopyId = Pending
    result.pendingSeq = 11
    result.changeSeq = 11
    result.writtenSeq = 10 # ahead of what was written, the pending copy holds up to 11

proc none(): LocalInfo =
  LocalInfo(projectId: Pid, asidePath: Aside)

proc readable(copy: string; gen: int64 = 6): FolderInfo =
  FolderInfo(kind: fkReadable, projectId: Pid, copyId: copy, generation: gen,
    writtenBy: "host user", writtenAtText: "09:00", asidePath: FolderAside)

proc ofKind(k: FolderKind): FolderInfo =
  FolderInfo(kind: k, asidePath: FolderAside)

proc check(d: OpenDecision; outcome: OpenOutcome; row: int; sev: Severity;
    what: string; confirm = false; offer = false) =
  doAssert d.outcome == outcome, what & ": outcome " & $d.outcome &
      ", wanted " & $outcome
  doAssert d.row == row, what & ": row " & $d.row
  doAssert d.severity == sev, what & ": severity " & $d.severity
  doAssert d.confirmPending == confirm, what & ": confirmPending"
  doAssert d.offerImport == offer, what & ": offerImport"
  doAssert (d.words.len == 0) == (sev == svNone), what & ": words " & d.words

proc says(d: OpenDecision; part, what: string) =
  doAssert part in d.words, what & ": the words lack \"" & part & "\": " & d.words

const
  AllKinds = [fkNone, fkReadFailed, fkUnusable, fkNewerSchema, fkReadable]

proc usable(l: LocalInfo; f: FolderInfo): bool =
  f.kind == fkReadable and f.copyId.len > 0 and f.projectId.len > 0 and
      f.projectId == l.projectId

proc main*() =
  block writableRows:
    # 1 to 5: no working copy
    check(decideOpen(none(), ofKind(fkNone), true), ooNewEmpty, 1, svNone, "row 1")
    check(decideOpen(none(), readable(Other), true), ooTakeFolder, 2, svNone, "row 2")
    check(decideOpen(none(), ofKind(fkReadFailed), true), ooSessionOnly, 3,
        svWarning, "row 3")
    check(decideOpen(none(), ofKind(fkUnusable), true), ooAsideFolderNewEmpty, 4,
        svWarning, "row 4")
    decideOpen(none(), ofKind(fkUnusable), true).says(FolderAside, "row 4")
    decideOpen(none(), ofKind(fkReadFailed), true).says("could not be read", "row 3")
    doAssert FolderAside notin decideOpen(none(), ofKind(fkReadFailed), true).words
    var otherProject = readable(Other)
    otherProject.projectId = "p2"
    check(decideOpen(none(), otherProject, true), ooAsideFolderNewEmpty, 4,
        svWarning,
      "row 4, another project's id")
    var noCopyId = readable("")
    check(decideOpen(none(), noCopyId, true), ooAsideFolderNewEmpty, 4, svWarning,
      "row 4, no copy id")
    check(decideOpen(none(), ofKind(fkNewerSchema), true), ooSessionOnly, 5,
        svWarning, "row 5")
    # 6, 7: no folder copy
    check(decideOpen(local(base = false), ofKind(fkNone), true), ooUseLocal, 6,
        svNone,
      "row 6, no base")
    let r6 = decideOpen(local(), ofKind(fkNone), true)
    check(r6, ooUseLocalWriteBack, 6, svWarning, "row 6, copy removed")
    r6.says("gone", "row 6")
    let r7 = decideOpen(local(ahead = true), ofKind(fkNone), true)
    check(r7, ooUseLocalWriteBack, 7, svInfo, "row 7")
    r7.says("10:00", "row 7")
    # 8, 9: the folder copy is the base
    check(decideOpen(local(), readable(Base, 5), true), ooUseLocal, 8, svNone, "row 8")
    let r9 = decideOpen(local(ahead = true), readable(Base, 5), true)
    check(r9, ooUseLocalWriteBack, 9, svInfo, "row 9")
    r9.says("written into the project", "row 9")
    # 10: the pending copy was placed, then row 8 or 9
    check(decideOpen(local(pending = true), readable(Pending, 6), true),
        ooUseLocal, 8, svNone,
      "row 10 then 8", confirm = true)
    var moreWork = local(pending = true)
    moreWork.changeSeq = 14
    check(decideOpen(moreWork, readable(Pending, 6), true), ooUseLocalWriteBack,
        9, svInfo,
      "row 10 then 9", confirm = true)
    # 11, 12, 13: another line
    let r11 = decideOpen(local(), readable(Other, 6), true)
    check(r11, ooReplaceWithFolder, 11, svInfo, "row 11")
    r11.says("host user", "row 11")
    r11.says("09:00", "row 11")
    let r12 = decideOpen(local(), readable(Other, 5), true)
    check(r12, ooSetAsideTakeFolder, 12, svWarning, "row 12, generation at the base's")
    r12.says(Aside, "row 12")
    check(decideOpen(local(), readable(Other, 2), true), ooSetAsideTakeFolder,
        12, svWarning,
      "row 12, generation below")
    let r13 = decideOpen(local(ahead = true), readable(Other, 9), true)
    check(r13, ooSetAsideTakeFolder, 13, svWarning, "row 13", offer = true)
    r13.says(Aside, "row 13")
    check(decideOpen(local(ahead = true), readable(Other, 1), true),
        ooSetAsideTakeFolder, 13,
      svWarning, "row 13, a lower generation", offer = true)
    # 14, 15, 16: a folder copy that cannot be used, with a working copy
    for l in [local(), local(ahead = true), local(base = false)]:
      check(decideOpen(l, ofKind(fkReadFailed), true), ooUseLocalHold, 14,
          svWarning, "row 14")
      check(decideOpen(l, ofKind(fkUnusable), true), ooAsideFolderUseLocal, 15,
          svWarning, "row 15")
      check(decideOpen(l, ofKind(fkNewerSchema), true), ooSessionOnly, 16,
          svWarning, "row 16")

  block readOnlyRows:
    for f in [ofKind(fkNone), readable(Base, 5), ofKind(fkReadFailed), ofKind(
        fkUnusable), ofKind(fkNewerSchema)]:
      check(decideOpen(local(), f, false), ooReadOnlyLocal, 1, svNone, "read-only row 1")
    check(decideOpen(none(), readable(Other), false), ooReadOnlyView, 2, svInfo, "read-only row 2")
    check(decideOpen(local(), readable(Other), false), ooReadOnlyView, 2,
        svInfo,
      "read-only row 2, another line")
    for f in [ofKind(fkNone), ofKind(fkReadFailed), ofKind(fkUnusable), ofKind(
        fkNewerSchema)]:
      check(decideOpen(none(), f, false), ooReadOnlySession, 3, svInfo, "read-only row 3")

  block notInTheTables:
    # a working copy that cannot be used: nothing touched, for any folder copy, writable or not
    var broken = local()
    broken.readable = false
    for f in [ofKind(fkNone), readable(Base), readable(Other), ofKind(fkUnusable)]:
      check(decideOpen(broken, f, true), ooSessionOnly, 0, svWarning, "unusable working copy")
    check(decideOpen(broken, readable(Other), false), ooReadOnlyView, 2, svInfo,
      "read-only, unusable working copy counts as none")
    check(decideOpen(broken, ofKind(fkNone), false), ooReadOnlySession, 3,
        svInfo,
      "read-only, unusable working copy, no folder copy")
    # the pending copy in a read-only project is our line: the working copy is shown
    check(decideOpen(local(pending = true), readable(Pending), false),
        ooReadOnlyLocal, 1, svNone,
      "read-only, the pending copy")
    # a project whose own id is not known cannot vouch for any folder copy
    var noId = local()
    noId.projectId = ""
    check(decideOpen(noId, readable(Base), true), ooSessionOnly, 0, svWarning,
        "no project id")
    check(decideOpen(noId, readable(Base), false), ooReadOnlyLocal, 1, svNone,
        "no project id, read-only")

  block everyCombination:
    var seen = initHashSet[OpenOutcome]()
    var rows = initHashSet[(bool, int)]()
    var count = 0
    for presence in 0 .. 2: # absent, unusable, present
      for ahead in [false, true]:
        for base in [false, true]:
          for pending in [false, true]:
            for pid in ["p1", ""]:
              var l = none()
              l.projectId = pid
              if presence > 0:
                l = local(ahead, base, pending)
                l.projectId = pid
                l.readable = presence == 2
              for kind in AllKinds:
                for copy in ["", Base, Pending, Other]:
                  for fpid in ["p1", "p2", ""]:
                    for gen in [2'i64, 5, 9]:
                      for writable in [false, true]:
                        var f = FolderInfo(kind: kind, asidePath: FolderAside)
                        if kind == fkReadable:
                          f = FolderInfo(kind: kind, asidePath: FolderAside, projectId: fpid,
                              copyId: copy, generation: gen)
                        let d = decideOpen(l, f, writable)
                        let what = "L " & $l & " F " & $f & " writable " &
                            $writable & ": " & $d
                        inc count
                        seen.incl d.outcome
                        rows.incl (writable, d.row)
                        # determinism
                        doAssert d == decideOpen(l, f, writable),
                            "deterministic: " & what
                        # words exactly when it speaks; a set-aside names where
                        doAssert (d.words.len == 0) == (d.severity == svNone),
                          "every outcome has words: " & what
                        # an unusable folder copy is set aside under a new name (never
                        # written over or deleted), only in a writable project, and only
                        # when the copy is not from a newer version and the project's id
                        # is known; the words name the new name
                        if d.outcome in {ooAsideFolderNewEmpty, ooAsideFolderUseLocal}:
                          doAssert writable and kind in {fkUnusable, fkReadable} and
                            not (kind == fkReadable and (l.usable(f) or l.projectId.len == 0)),
                            "nothing is renamed but an unusable copy of a writable project: " & what
                          doAssert FolderAside in d.words, "the new name is said: " & what
                          doAssert presence != 1, "an unusable working copy is not touched: " & what
                        # a copy that failed to read is never renamed, taken or written over
                        if kind == fkReadFailed:
                          doAssert d.outcome in {ooSessionOnly, ooUseLocalHold,
                              ooReadOnlyLocal, ooReadOnlySession},
                            "a read-failed copy is only held: " & what
                          doAssert (d.outcome == ooUseLocalHold) == (writable and presence == 2),
                            "held with a working copy: " & what
                        if kind == fkNewerSchema or kind == fkNone:
                          doAssert d.outcome notin {ooAsideFolderNewEmpty, ooAsideFolderUseLocal},
                            "a newer or absent copy is not renamed: " & what
                        if writable and presence != 1 and
                            (kind == fkUnusable or
                              (kind == fkReadable and l.projectId.len > 0 and not l.usable(f))):
                          doAssert d.outcome in {ooAsideFolderNewEmpty, ooAsideFolderUseLocal},
                            "an unusable copy is set aside: " & what
                        if d.outcome == ooSetAsideTakeFolder:
                          doAssert l.asidePath in d.words,
                              "an aside names where: " & what
                        # an unusable folder copy is never taken, nor a view made of it
                        if not l.usable(f):
                          doAssert d.outcome notin {ooTakeFolder,
                            ooReplaceWithFolder,
                            ooSetAsideTakeFolder, ooReadOnlyView},
                            "an unusable folder copy is never taken: " & what
                        # the read-only table never writes, sets aside or replaces
                        if not writable:
                          doAssert d.outcome in {ooReadOnlyLocal,
                              ooReadOnlyView, ooReadOnlySession} and
                            not d.confirmPending and not d.offerImport,
                            "a read-only project writes nothing: " & what
                        else:
                          doAssert d.outcome notin {ooReadOnlyLocal,
                            ooReadOnlyView,
                            ooReadOnlySession}, "writable table: " & what
                        # a working copy ahead is never replaced without being set aside
                        if presence == 2 and l.changeSeq > l.writtenSeq and writable:
                          doAssert d.outcome notin {ooReplaceWithFolder,
                            ooTakeFolder, ooNewEmpty,
                            ooAsideFolderNewEmpty},
                                "an ahead working copy is never replaced: " & what
                        # an unusable working copy is never touched
                        if presence == 1 and writable:
                          doAssert d.outcome == ooSessionOnly,
                              "unusable working copy: " & what
                        # a write-back only over our own line, or over nothing
                        if d.outcome == ooUseLocalWriteBack:
                          doAssert kind == fkNone or (l.usable(f) and
                            (f.copyId == l.baseCopyId and base or
                             f.copyId == l.pendingCopyId and pending)),
                            "a write-back only over our own line: " & what
                        # a set-aside or replace needs a working copy to put aside or replace
                        if d.outcome in {ooSetAsideTakeFolder,
                            ooReplaceWithFolder}:
                          doAssert presence == 2 and kind == fkReadable,
                            "needs a working copy and a readable folder copy: " & what
                        if d.outcome in {ooNewEmpty, ooTakeFolder,
                            ooAsideFolderNewEmpty}:
                          doAssert presence == 0,
                              "a new copy only where there is none: " & what
                        # the pending copy is confirmed only when it is the folder's
                        if d.confirmPending:
                          doAssert kind == fkReadable and pending and
                              f.copyId == Pending and
                            writable, "confirm only the pending copy: " & what
                        # an import is offered only for work that was set aside
                        if d.offerImport:
                          doAssert d.outcome == ooSetAsideTakeFolder and
                              l.changeSeq > l.writtenSeq,
                            "import offered only for unwritten work: " & what
    doAssert count == 48 * 5 * 36 * 2, "the enumeration ran " & $count
    # every outcome is reachable, and every row of both tables is reached
    doAssert seen.len == ord(high(OpenOutcome)) + 1,
        "an outcome is never produced: " & $seen
    for row in [1, 2, 3, 4, 5, 6, 7, 8, 9, 11, 12, 13, 14, 15,
        16]: # 10 reports as 8 or 9, confirming
      doAssert (true, row) in rows, "writable row " & $row & " never reached"
    for row in 1 .. 3:
      doAssert (false, row) in rows, "read-only row " & $row & " never reached"
  echo "ttraveldecide: ok"

when isMainModule:
  main()
