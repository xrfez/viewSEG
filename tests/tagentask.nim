## Asks before an agent writes, through `runCommand`.
##
## At write an ungranted write is parked and answered at once, not applied.
## The ask names the kind and the folder. Allow once applies it on a later
## `takeAsks` and does not grant. Allow for this run grants that kind and
## folder until the project changes or the program closes; a level change does
## not drop the grant. Below write the level sentence refuses and no ask is
## opened. Refuse tells the agent and is not remembered. The same command sent
## again while its ask is open is that ask. Two different commands are two
## asks. At most 16 wait. An unanswered ask is refused after ten minutes and
## is not remembered. A project change refuses what was waiting and drops the
## grants. A level change does not. `busy` names an open ask. Quit drops the
## book. With no project a copy of a reference is asked; with a project it is
## keep and is not asked.
##
## Seen to fail: with `considerWrite` refusing every write, the answer was not
## the asked JSON. With `sameOpen` never matching, a retry while open got a
## new id. With an empty folder not covering a grant, the second generate was
## asked. With expiry skipped, the ten-minute ask was still open. With the cap
## at 100, the 17th ask was not the cap sentence. With grants kept across a
## project change, the same export was applied. With a level drop clearing
## parks, the waiting ask was gone. With `sameCommand` matching kind only, a
## later export was the open ask of another file. With a refusal not said, the
## log had no "The user refused". With a project change applying the parked
## write, the project-changed sentence was absent. With the level door skipped,
## a keep-level export was asked. With no-project writes not raised, a generate
## was applied instead of asked.

import std/[json, monotimes, os, sequtils, strutils, times]
import viewSEG/core/[agentask, agentlevel, references, state]
import viewSEG/remote/tools
import utils/waiting

proc appIn(dir: string): AppState =
  createDir(dir)
  result = initAppState()
  result.rememberFilesIn(dir)

proc textOf(raw: string): string =
  parseJson(raw)["content"][0]["text"].getStr

proc give(st: var AppState; fe: Frontend; command: JsonNode): tuple[applied: bool; text: string] =
  var applied = false
  let raw = st.runCommand(fe, $command, applied)
  (applied, textOf(raw))

proc askId(text: string): string =
  let n = parseJson(text)
  doAssert n["status"].getStr == "asked", text
  doAssert "ten minutes" in n["words"].getStr and "wait" in n["words"].getStr, text
  n["ask"].getStr

proc said(st: AppState; part: string): bool =
  for e in st.log:
    if e.source == "agent" and part in e.text: return true
  false

proc clearDest(path: string) =
  if fileExists(path): removeFile(path)

proc exportTo(path: string): JsonNode =
  %*{"kind": "export messages", "docPath": path}

proc main*() =
  let fe = Frontend()
  let scratch = currentSourcePath().parentDir.parentDir / ".scratch" / "tagentask-files"
  let dest = scratch / "messages.txt"
  let exportCmd = exportTo(dest)
  clearDest(dest)

  block parksAndSaysWhatAndWhere:
    var st = appIn(scratch / "park")
    st.agentLevel = alWrite
    let (applied, text) = st.give(fe, exportCmd)
    doAssert not applied, text
    let id = askId(text)
    doAssert id == "1", id
    doAssert not fileExists(dest), "a parked export wrote the file"
    doAssert st.openAsks.len == 1 and st.openAsks[0].id == id
    doAssert st.openAsks[0].kind == "export messages", st.openAsks[0].kind
    doAssert st.openAsks[0].folder == dest.parentDir, st.openAsks[0].folder
    doAssert "export messages" in st.openAsks[0].words and dest.parentDir in st.openAsks[0].words,
      st.openAsks[0].words
    doAssert st.busy(fe).anyIt("ask " & id in it), $st.busy(fe)
    let part = st.stateReport(fe, """{"parts":["agent"]}""")
    let asks = parseJson(textOf(part))["agent"]["asks"]
    doAssert asks.len == 1 and asks[0]["id"].getStr == id, $asks
    doAssert asks[0]["kind"].getStr == "export messages", $asks
    doAssert asks[0]["folder"].getStr == dest.parentDir, $asks
    doAssert not asks[0].hasKey("estimate") and not asks[0].hasKey("runOffered"), $asks
    doAssert "no ask" in st.answer("999", aaOnce)
    doAssert st.answer(id, aaOnce) == ""
    doAssert "already answered" in st.answer(id, aaOnce)
    st.takeAsks()
    st.flushFiles()
    doAssert fileExists(dest), "an allowed export did not write"
    doAssert not st.busy(fe).anyIt("ask " & id in it), $st.busy(fe)
    doAssert st.said("allowed this once")
    let held = getLastModificationTime(dest)
    let (again, againText) = st.give(fe, exportCmd)
    doAssert not again, againText
    doAssert askId(againText) != id
    doAssert getLastModificationTime(dest) == held, "once granted a second write"
    st.shutdown()
    doAssert st.askBook == 0
    doAssert st.openAsks.len == 0

  block runGrantRemembersKindAndFolder:
    clearDest(dest)
    let home = scratch / "grant"
    createDir(home)
    let here = home / "messages.txt"
    let also = home / "other.txt"
    let elsewhere = home / "side" / "messages.txt"
    createDir(elsewhere.parentDir)
    clearDest(here)
    clearDest(also)
    clearDest(elsewhere)
    var st = appIn(home)
    st.agentLevel = alWrite
    let id = askId(st.give(fe, exportTo(here)).text)
    doAssert st.openAsks[0].folder == home, st.openAsks[0].folder
    doAssert st.answer(id, aaRun) == ""
    st.takeAsks()
    st.flushFiles()
    doAssert fileExists(here)
    doAssert st.said("for the run")
    removeFile(here)
    let (applied, text) = st.give(fe, exportTo(here))
    doAssert applied, text
    doAssert "status" notin text
    st.flushFiles()
    doAssert fileExists(here), "a covering grant did not write"
    clearDest(also)
    let (sameFolder, sameText) = st.give(fe, exportTo(also))
    doAssert sameFolder, sameText
    st.flushFiles()
    doAssert fileExists(also), "the same kind into the same folder was asked again"
    let (otherFolder, otherText) = st.give(fe, exportTo(elsewhere))
    doAssert not otherFolder, otherText
    doAssert askId(otherText).len > 0, otherText
    doAssert not fileExists(elsewhere)
    st.agentLevel = alKeep
    st.takeAsks()
    st.agentLevel = alWrite
    clearDest(here)
    let (afterLevel, afterText) = st.give(fe, exportTo(here))
    doAssert afterLevel, afterText
    st.flushFiles()
    doAssert fileExists(here), "a level change dropped the grant"
    let job = scratch / "grant-proj"
    if dirExists(job): removeDir(job)
    st.apply Command(kind: ckNewProject, projectPath: job)
    doAssert st.settle(st.inProject), st.log[st.log.len - 1].text
    st.takeAsks()
    clearDest(here)
    let (afterProject, projectText) = st.give(fe, exportTo(here))
    doAssert not afterProject and askId(projectText).len > 0, projectText
    doAssert not fileExists(here), "a project change kept the grant"
    st.shutdown()

  block emptyFolderIsAGrant:
    var st = appIn(scratch / "emptygrant")
    doAssert st.settle(st.referencesLoaded), "the archive was not read"
    st.agentLevel = alWrite
    let one = %*{"kind": "generate reference", "refGenerate": {
      "name": "grant-one", "law": "linear", "f1Hz": 8.0, "f2Hz": 40.0,
      "durationMs": 200.0, "dtMs": 2.0, "amplitude": 1.0}}
    let two = %*{"kind": "generate reference", "refGenerate": {
      "name": "grant-two", "law": "linear", "f1Hz": 10.0, "f2Hz": 60.0,
      "durationMs": 200.0, "dtMs": 2.0, "amplitude": 1.0}}
    let id = askId(st.give(fe, one).text)
    doAssert st.openAsks[0].folder.len == 0, st.openAsks[0].folder
    doAssert ", into " notin st.openAsks[0].words, st.openAsks[0].words
    doAssert st.answer(id, aaRun) == ""
    st.takeAsks()
    doAssert st.settle(st.references.entries.anyIt(it.name == "grant-one")),
      st.log[st.log.len - 1].text
    let (covered, coveredText) = st.give(fe, two)
    doAssert covered, coveredText
    doAssert st.openAsks.len == 0, "an empty-folder grant did not cover the same kind"
    doAssert st.settle(st.references.entries.anyIt(it.name == "grant-two")),
      st.log[st.log.len - 1].text
    st.shutdown()

  block belowWriteDoesNotAsk:
    clearDest(dest)
    var st = appIn(scratch / "low")
    st.agentLevel = alKeep
    let (applied, text) = st.give(fe, exportCmd)
    doAssert not applied, text
    doAssert "needs write" in text and "keep" in text, text
    doAssert st.openAsks.len == 0
    doAssert not fileExists(dest)
    st.shutdown()

  block refuseIsNotRemembered:
    clearDest(dest)
    var st = appIn(scratch / "refuse")
    st.agentLevel = alWrite
    let (applied, text) = st.give(fe, exportCmd)
    doAssert not applied, text
    let id = askId(text)
    doAssert st.answer(id, aaRefuse) == ""
    st.takeAsks()
    doAssert not fileExists(dest), "a refused export wrote the file"
    doAssert st.said("The user refused")
    doAssert st.openAsks.len == 0
    let (again, againText) = st.give(fe, exportCmd)
    doAssert not again, againText
    doAssert askId(againText) != id, againText
    doAssert "The user refused" notin againText, againText
    doAssert st.openAsks.len == 1
    st.shutdown()

  block tenMinutesIsNotRemembered:
    clearDest(dest)
    var st = appIn(scratch / "time")
    st.agentLevel = alWrite
    var t = getMonoTime()
    st.setAskClock(proc (): MonoTime = t)
    let (applied, text) = st.give(fe, exportCmd)
    doAssert not applied and askId(text).len > 0, text
    t = t + initDuration(minutes = 10)
    st.takeAsks()
    doAssert st.openAsks.len == 0
    doAssert st.said("no answer in ten minutes")
    doAssert st.said("The user refused")
    let (again, againText) = st.give(fe, exportCmd)
    doAssert not again, againText
    doAssert askId(againText).len > 0, againText
    doAssert "The user refused" notin againText, againText
    doAssert st.openAsks.len == 1
    st.shutdown()

  block projectChangeRefusesWaiting:
    clearDest(dest)
    var st = appIn(scratch / "stale")
    st.agentLevel = alWrite
    let id = askId(st.give(fe, exportCmd).text)
    doAssert st.answer(id, aaOnce) == ""
    let other = scratch / "other"
    if dirExists(other): removeDir(other)
    st.apply Command(kind: ckNewProject, projectPath: other)
    doAssert st.settle(st.inProject), st.log[st.log.len - 1].text
    st.takeAsks()
    doAssert st.said("the project changed while this was waiting")
    doAssert st.openAsks.len == 0
    doAssert not fileExists(dest)
    st.shutdown()

  block levelChangeLeavesTheAsk:
    clearDest(dest)
    var st = appIn(scratch / "level")
    st.agentLevel = alWrite
    discard askId(st.give(fe, exportCmd).text)
    st.agentLevel = alChange
    st.takeAsks()
    doAssert st.openAsks.len == 1, "a level change refused a waiting ask"
    doAssert not st.said("the level changed")
    doAssert st.answer(st.openAsks[0].id, aaOnce) == ""
    st.takeAsks()
    st.flushFiles()
    doAssert fileExists(dest), "an allow after a level drop did not write"
    st.shutdown()

  block retryWhileOpenIsTheSameAsk:
    clearDest(dest)
    var st = appIn(scratch / "retry")
    st.agentLevel = alWrite
    let id = askId(st.give(fe, exportCmd).text)
    let (again, againText) = st.give(fe, exportCmd)
    doAssert not again, againText
    doAssert askId(againText) == id, againText
    doAssert st.openAsks.len == 1
    st.shutdown()

  block openAskCap:
    var st = appIn(scratch / "cap")
    st.agentLevel = alWrite
    for i in 1 .. 16:
      let dir = scratch / "cap" / $i
      let (applied, text) = st.give(fe, exportTo(dir / "m.txt"))
      doAssert not applied and askId(text).len > 0, text
    doAssert st.openAsks.len == 16
    let (full, fullText) = st.give(fe, exportTo(scratch / "cap" / "more" / "m.txt"))
    doAssert not full, fullText
    doAssert "Too many asks are open (16). Answer one, or wait until one is refused." in
      fullText, fullText
    doAssert st.openAsks.len == 16
    st.shutdown()

  block twoFilesAreTwoAsks:
    let folder = scratch / "two"
    createDir(folder)
    let a = folder / "a.txt"
    let b = folder / "b.txt"
    clearDest(a)
    clearDest(b)
    var st = appIn(scratch / "two-cfg")
    st.agentLevel = alWrite
    let idA = askId(st.give(fe, exportTo(a)).text)
    let (applied, text) = st.give(fe, exportTo(b))
    doAssert not applied, text
    let idB = askId(text)
    doAssert idA != idB, "two files in one folder shared ask " & idA
    doAssert st.openAsks.len == 2, $st.openAsks.len
    doAssert st.answer(idA, aaOnce) == ""
    doAssert st.answer(idB, aaOnce) == ""
    st.takeAsks()
    st.flushFiles()
    doAssert fileExists(a), "a.txt was not written"
    doAssert fileExists(b), "b.txt was not written"
    clearDest(a)
    clearDest(b)
    let idR = askId(st.give(fe, exportTo(a)).text)
    doAssert st.answer(idR, aaRefuse) == ""
    st.takeAsks()
    let (other, otherText) = st.give(fe, exportTo(b))
    doAssert not other, otherText
    doAssert askId(otherText).len > 0, otherText
    doAssert "The user refused" notin otherText, otherText
    st.shutdown()

  block twoGeneratesAreTwoAsks:
    var st = appIn(scratch / "genask")
    doAssert st.settle(st.referencesLoaded), "the archive was not read"
    st.agentLevel = alWrite
    let one = %*{"kind": "generate reference", "refGenerate": {
      "name": "one", "law": "linear", "f1Hz": 8.0, "f2Hz": 40.0,
      "durationMs": 200.0, "dtMs": 2.0, "amplitude": 1.0}}
    let two = %*{"kind": "generate reference", "refGenerate": {
      "name": "two", "law": "linear", "f1Hz": 10.0, "f2Hz": 60.0,
      "durationMs": 200.0, "dtMs": 2.0, "amplitude": 1.0}}
    let id1 = askId(st.give(fe, one).text)
    let (again, againText) = st.give(fe, one)
    doAssert not again, againText
    doAssert askId(againText) == id1, againText
    doAssert st.openAsks.len == 1
    let (other, otherText) = st.give(fe, two)
    doAssert not other, otherText
    let id2 = askId(otherText)
    doAssert id1 != id2, "two generates shared ask " & id1
    doAssert st.answer(id1, aaOnce) == ""
    st.takeAsks()
    doAssert st.settle(st.references.entries.anyIt(it.name == "one")),
      st.log[st.log.len - 1].text
    doAssert st.answer(id2, aaOnce) == ""
    st.takeAsks()
    doAssert st.settle(st.references.entries.anyIt(it.name == "two")),
      st.log[st.log.len - 1].text
    st.shutdown()

  block twoCopiesAreTwoAsks:
    var st = appIn(scratch / "copyask")
    doAssert st.settle(st.referencesLoaded), "the archive was not read"
    st.apply Command(kind: ckGenerateReference, refGenerate: GeneratedReference(
      name: "alpha", law: rlLinear, f1Hz: 8, f2Hz: 40, durationMs: 200, dtMs: 2,
      amplitude: 1))
    st.apply Command(kind: ckGenerateReference, refGenerate: GeneratedReference(
      name: "beta", law: rlLinear, f1Hz: 12, f2Hz: 50, durationMs: 200, dtMs: 2,
      amplitude: 1))
    doAssert st.settle(st.references.entries.len >= 2), st.log[st.log.len - 1].text
    var idA, idB = ""
    for e in st.references.entries:
      if e.name == "alpha": idA = e.id
      elif e.name == "beta": idB = e.id
    doAssert idA.len > 0 and idB.len > 0 and idA != idB, idA & " " & idB
    st.agentLevel = alWrite
    let c1 = %*{"kind": "copy reference", "refId": idA}
    let c2 = %*{"kind": "copy reference", "refId": idB}
    let ask1 = askId(st.give(fe, c1).text)
    let (same, sameText) = st.give(fe, c1)
    doAssert not same, sameText
    doAssert askId(sameText) == ask1, sameText
    let (other, otherText) = st.give(fe, c2)
    doAssert not other, otherText
    let ask2 = askId(otherText)
    doAssert ask1 != ask2, "two copies shared ask " & ask1
    doAssert st.answer(ask1, aaRefuse) == ""
    doAssert st.answer(ask2, aaRefuse) == ""
    st.takeAsks()
    let job = scratch / "copyask-proj"
    if dirExists(job): removeDir(job)
    st.apply Command(kind: ckNewProject, projectPath: job)
    doAssert st.settle(st.inProject), st.log[st.log.len - 1].text
    st.takeAsks()
    st.agentLevel = alKeep
    let (one, oneText) = st.give(fe, c1)
    doAssert one and parseJson(oneText).hasKey("command"), oneText
    doAssert st.openAsks.len == 0, "a copy into the project was asked"
    doAssert st.settle(st.references.entries.anyIt(it.name == "alpha")),
      st.log[st.log.len - 1].text
    let (two, twoText) = st.give(fe, c2)
    doAssert two and parseJson(twoText).hasKey("command"), twoText
    doAssert st.openAsks.len == 0
    doAssert st.settle(st.references.entries.anyIt(it.name == "beta")),
      st.log[st.log.len - 1].text
    st.shutdown()

when isMainModule:
  main()
