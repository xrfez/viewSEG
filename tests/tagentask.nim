## Asks before an agent writes, through `runCommand`.
##
## At write an ungranted write is parked and answered at once, not applied.
## Allow once applies it on a later `takeAsks` and does not grant. Allow for
## the run grants that kind and folder up to the size allowed; a larger or
## unknown figure asks again. Below write the level sentence refuses and no
## ask is opened. Over a known free figure the short-drive sentence refuses
## and no ask is opened. An unanswered ask is refused after ten minutes and
## the same sentence is replayed. A level change, a project change or a folder
## change drops what was waiting and does not apply it. `busy` names an open
## ask, so `wait` is not idle. Quit drops the book.
##
## Seen to fail: with `considerWrite` returning a refusal instead of parking,
## the answer was not the asked JSON. With `offersRun` always true, an unknown
## ask offered a run grant. With `sameOpen` never matching, a retry while open
## got a new id. With the size job not armed, the short-drive give returned
## asked instead of an empty hold. With the parked file size not compared, a
## changed source was applied and the file-changed sentence was absent. With
## `sameOpen` matching the folder, a.txt and b.txt shared one ask and only the
## first was written. With the folder stamp including mtime, a touched folder
## was refused. With `namedFile` empty for a demux reopen, a changed source
## was applied. With free space not read again at apply, a short drive still
## wrote. With `sameOpen` matching `writeDest`, two generates shared one ask
## and only the first was stored; two copies of different references, with no
## project, shared one ask. With a project open those copies were asked; they
## are keep and both are copied with no ask. With `sameOpen` never matching, the
## same generate sent twice while open got a new id.

import std/[json, monotimes, os, sequtils, strutils, times]
import viewSEG/core/[agentask, agentlevel, references, state, writeest]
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

proc parkSized(st: var AppState; fe: Frontend; command: JsonNode): string =
  ## Holds for the size job, then asks. The folder must exist so it is stamped.
  var applied = false
  let raw = st.runCommand(fe, $command, applied)
  doAssert raw.len == 0, raw
  doAssert not applied
  doAssert st.settle(st.jobs.active.len == 0), "the size job did not finish"
  st.takeMeasures()
  let (asked, text) = st.give(fe, command)
  doAssert not asked, text
  askId(text)

proc allowAndSettle(st: var AppState; id: string) =
  doAssert st.answer(id, aaOnce) == ""
  st.takeAsks()
  doAssert st.settle(st.jobs.active.len == 0), "the verify job did not finish"
  st.takeAsks()

proc main*() =
  let fe = Frontend()
  let scratch = currentSourcePath().parentDir.parentDir / ".scratch" / "tagentask-files"
  let dest = scratch / "messages.txt"
  let exportCmd = %*{"kind": "export messages", "docPath": dest}
  clearDest(dest)

  block parksAndAnswersAtOnce:
    var st = appIn(scratch / "park")
    st.agentLevel = alWrite
    let (applied, text) = st.give(fe, exportCmd)
    doAssert not applied, text
    let id = askId(text)
    doAssert id == "1", id
    doAssert not fileExists(dest), "a parked export wrote the file"
    doAssert st.openAsks.len == 1 and st.openAsks[0].id == id
    doAssert st.openAsks[0].kind == "export messages"
    doAssert st.busy(fe).anyIt("ask " & id in it), $st.busy(fe)
    let part = st.stateReport(fe, """{"parts":["agent"]}""")
    let asks = parseJson(textOf(part))["agent"]["asks"]
    doAssert asks.len == 1 and asks[0]["id"].getStr == id, $asks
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

  block runCoversTheSizeAllowed:
    clearDest(dest)
    var st = appIn(scratch / "grant")
    st.agentLevel = alWrite
    var bytes = 1000'i64
    let folder = scratch / "grant"
    st.setAskEstimate(proc (cmd: Command): WriteEstimate =
      WriteEstimate(bytes: bytes, figure: fgExact, folder: folder, files: 1))
    let id = askId(st.give(fe, exportCmd).text)
    doAssert st.answer(id, aaRun) == ""
    st.takeAsks()
    st.flushFiles()
    doAssert fileExists(dest)
    doAssert st.said("allowed this for the run")
    removeFile(dest)
    let (applied, text) = st.give(fe, exportCmd)
    doAssert applied, text
    doAssert "status" notin text
    st.flushFiles()
    doAssert fileExists(dest), "a covering grant did not write"
    bytes = 5000
    let (bigger, biggerText) = st.give(fe, exportCmd)
    doAssert not bigger, biggerText
    doAssert askId(biggerText).len > 0
    bytes = -1
    st.setAskEstimate(proc (cmd: Command): WriteEstimate =
      WriteEstimate(bytes: -1, figure: fgUnknown, folder: folder, files: 1))
    let (unknown, unknownText) = st.give(fe, exportCmd)
    doAssert not unknown, unknownText
    doAssert askId(unknownText).len > 0
    st.agentLevel = alKeep
    st.takeAsks()
    st.agentLevel = alWrite
    bytes = 1000
    st.setAskEstimate(proc (cmd: Command): WriteEstimate =
      WriteEstimate(bytes: bytes, figure: fgExact, folder: folder, files: 1))
    let (after, afterText) = st.give(fe, exportCmd)
    doAssert not after and askId(afterText).len > 0, afterText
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

  block overSpaceDoesNotAsk:
    clearDest(dest)
    var st = appIn(scratch / "full")
    st.agentLevel = alWrite
    st.setAskEstimate(proc (cmd: Command): WriteEstimate =
      WriteEstimate(bytes: 10_000, figure: fgExact, folder: scratch, files: 1))
    st.setAskFree(proc (folder: string): int64 = 100)
    let (applied, text) = st.give(fe, exportCmd)
    doAssert not applied, text
    doAssert "Not done" in text, text
    doAssert st.openAsks.len == 0
    doAssert not fileExists(dest)
    st.shutdown()

  block timeoutReplays:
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
    doAssert "The user refused" in againText and "no answer in ten minutes" in againText, againText
    doAssert st.openAsks.len == 0
    let (third, thirdText) = st.give(fe, exportCmd)
    doAssert thirdText == againText, thirdText
    doAssert not third
    st.shutdown()

  block refusedDoesNotApply:
    clearDest(dest)
    var st = appIn(scratch / "refuse")
    st.agentLevel = alWrite
    var t = getMonoTime()
    st.setAskClock(proc (): MonoTime = t)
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
    doAssert "The user refused" in againText, againText
    doAssert st.openAsks.len == 0
    st.shutdown()

  block staleProjectAndFolder:
    clearDest(dest)
    var st = appIn(scratch / "stale")
    st.agentLevel = alWrite
    let folder = scratch / "stale"
    let other = scratch / "other"
    if dirExists(other): removeDir(other)
    st.setAskEstimate(proc (cmd: Command): WriteEstimate =
      WriteEstimate(bytes: -1, figure: fgUnknown, folder: folder, files: 1))
    discard askId(st.give(fe, exportCmd).text)
    st.apply Command(kind: ckNewProject, projectPath: other)
    doAssert st.settle(st.inProject), st.log[st.log.len - 1].text
    st.takeAsks()
    doAssert st.said("the project changed while this was waiting")
    doAssert st.openAsks.len == 0
    doAssert not fileExists(dest)
    discard askId(st.give(fe, exportCmd).text)
    st.noteFolder(folder, "changed")
    st.takeAsks()
    doAssert st.said("the folder changed while this was waiting")
    doAssert st.openAsks.len == 0
    doAssert not fileExists(dest)
    discard askId(st.give(fe, exportCmd).text)
    st.agentLevel = alChange
    st.takeAsks()
    doAssert st.said("the level changed while this was waiting")
    doAssert st.openAsks.len == 0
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

  block unknownRunStoresNoGrant:
    clearDest(dest)
    var st = appIn(scratch / "unknown-run")
    st.agentLevel = alWrite
    let folder = scratch / "unknown-run"
    st.setAskEstimate(proc (cmd: Command): WriteEstimate =
      WriteEstimate(bytes: -1, figure: fgUnknown, folder: folder, files: 1))
    let id = askId(st.give(fe, exportCmd).text)
    doAssert not st.openAsks[0].runOffered
    doAssert "not on offer" in st.openAsks[0].words
    let part = st.stateReport(fe, """{"parts":["agent"]}""")
    doAssert parseJson(textOf(part))["agent"]["asks"][0]["runOffered"].getBool == false
    doAssert st.answer(id, aaRun) == ""
    st.takeAsks()
    st.flushFiles()
    doAssert fileExists(dest), "allowing an unknown size once did not write"
    doAssert st.said("allowed this once")
    removeFile(dest)
    let (again, againText) = st.give(fe, exportCmd)
    doAssert not again, againText
    doAssert askId(againText).len > 0, againText
    doAssert not fileExists(dest), "an unknown run grant covered a later write"
    st.shutdown()

  block openAskCap:
    var st = appIn(scratch / "cap")
    st.agentLevel = alWrite
    for i in 1 .. 16:
      let dir = scratch / "cap" / $i
      let (applied, text) = st.give(fe, %*{"kind": "export messages", "docPath": dir / "m.txt"})
      doAssert not applied and askId(text).len > 0, text
    doAssert st.openAsks.len == 16
    let (full, fullText) = st.give(fe, %*{"kind": "export messages",
      "docPath": scratch / "cap" / "more" / "m.txt"})
    doAssert not full, fullText
    doAssert "Too many asks" in fullText, fullText
    doAssert st.openAsks.len == 16
    st.shutdown()

  block refusalDropsAfterTenMinutes:
    clearDest(dest)
    var st = appIn(scratch / "drop")
    st.agentLevel = alWrite
    var t = getMonoTime()
    st.setAskClock(proc (): MonoTime = t)
    discard askId(st.give(fe, exportCmd).text)
    t = t + initDuration(minutes = 10)
    st.takeAsks()
    doAssert st.openAsks.len == 0
    t = t + initDuration(minutes = 10)
    let (again, againText) = st.give(fe, exportCmd)
    doAssert not again, againText
    doAssert askId(againText).len > 0, againText
    doAssert "The user refused" notin againText, againText
    st.shutdown()

  block shortDriveUsesTheJob:
    var st = appIn(scratch / "drive")
    st.agentLevel = alWrite
    let sample = currentSourcePath().parentDir.parentDir / "samples" / "land" / "shotlog.csv"
    setDriveFree(proc (folder: string): int64 {.nimcall, gcsafe, raises: [].} = 100)
    try:
      var applied = false
      let raw = st.runCommand(fe, $(%*{"kind": "import shot log", "logPath": sample}), applied)
      doAssert raw.len == 0, raw
      doAssert not applied
      doAssert st.writePending
      doAssert st.settle(st.jobs.active.len == 0), "the size job did not finish"
      st.takeMeasures()
      let (again, text) = st.give(fe, %*{"kind": "import shot log", "logPath": sample})
      doAssert not again, text
      doAssert "Not done" in text, text
      doAssert st.openAsks.len == 0
    finally:
      setDriveFree(nil)
    st.shutdown()

  block emptyFolderStoresNoGrant:
    clearDest(dest)
    var st = appIn(scratch / "nofolder")
    st.agentLevel = alWrite
    st.setAskEstimate(proc (cmd: Command): WriteEstimate =
      WriteEstimate(bytes: 100, figure: fgExact, folder: "", files: 1))
    let id = askId(st.give(fe, exportCmd).text)
    doAssert not st.openAsks[0].runOffered
    doAssert st.answer(id, aaRun) == ""
    st.takeAsks()
    st.flushFiles()
    doAssert fileExists(dest)
    removeFile(dest)
    let (again, againText) = st.give(fe, exportCmd)
    doAssert not again and askId(againText).len > 0, againText
    doAssert not fileExists(dest)
    st.shutdown()

  block changedSourceIsRefused:
    var st = appIn(scratch / "changed")
    st.agentLevel = alWrite
    let sample = scratch / "changed" / "shotlog.csv"
    copyFile(currentSourcePath().parentDir.parentDir / "samples" / "land" / "shotlog.csv", sample)
    setDriveFree(proc (folder: string): int64 {.nimcall, gcsafe, raises: [].} = 1_000_000_000)
    try:
      var applied = false
      let raw = st.runCommand(fe, $(%*{"kind": "import shot log", "logPath": sample}), applied)
      doAssert raw.len == 0, raw
      doAssert st.settle(st.jobs.active.len == 0)
      st.takeMeasures()
      let (asked, askedText) = st.give(fe, %*{"kind": "import shot log", "logPath": sample})
      doAssert not asked, askedText
      let id = askId(askedText)
      let f = open(sample, fmAppend)
      f.write("x")
      f.close()
      doAssert st.answer(id, aaOnce) == ""
      st.takeAsks()
      doAssert st.settle(st.jobs.active.len == 0)
      st.takeAsks()
      doAssert st.said("the file changed while this was waiting")
      doAssert st.shotLogCount == 0
    finally:
      setDriveFree(nil)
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
    let idA = askId(st.give(fe, %*{"kind": "export messages", "docPath": a}).text)
    let (applied, text) = st.give(fe, %*{"kind": "export messages", "docPath": b})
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
    let idR = askId(st.give(fe, %*{"kind": "export messages", "docPath": a}).text)
    doAssert st.answer(idR, aaRefuse) == ""
    st.takeAsks()
    let (other, otherText) = st.give(fe, %*{"kind": "export messages", "docPath": b})
    doAssert not other, otherText
    doAssert askId(otherText).len > 0, otherText
    doAssert "The user refused" notin otherText, otherText
    st.shutdown()

  block touchedFolderStillWrites:
    let folder = scratch / "touch"
    createDir(folder)
    let dest = folder / "a.txt"
    clearDest(dest)
    var st = appIn(scratch / "touch-cfg")
    st.agentLevel = alWrite
    let cmd = %*{"kind": "export messages", "docPath": dest}
    setDriveFree(proc (folder: string): int64 {.nimcall, gcsafe, raises: [].} =
      1_000_000_000)
    try:
      let id = st.parkSized(fe, cmd)
      let was = getLastModificationTime(folder)
      setLastModificationTime(folder, was - initDuration(seconds = 2))
      doAssert getLastModificationTime(folder) != was
      st.allowAndSettle(id)
      st.flushFiles()
      doAssert not st.said("the folder changed while this was waiting")
      doAssert fileExists(dest), "a touched folder was not written"
    finally:
      setDriveFree(nil)
    st.shutdown()

  block replacedFolderIsRefused:
    let folder = scratch / "replaced"
    createDir(folder)
    let dest = folder / "a.txt"
    clearDest(dest)
    var st = appIn(scratch / "replaced-cfg")
    st.agentLevel = alWrite
    let cmd = %*{"kind": "export messages", "docPath": dest}
    setDriveFree(proc (folder: string): int64 {.nimcall, gcsafe, raises: [].} =
      1_000_000_000)
    try:
      let id = st.parkSized(fe, cmd)
      let aside = scratch / "replaced-aside"
      if dirExists(aside): removeDir(aside)
      moveDir(folder, aside)
      createDir(folder)
      st.allowAndSettle(id)
      st.flushFiles()
      doAssert st.said("the folder changed while this was waiting")
      doAssert not fileExists(dest), "a replaced folder was written"
    finally:
      setDriveFree(nil)
    st.shutdown()

  block demuxSourceChangeIsRefused:
    let home = scratch / "demux"
    createDir(home)
    let src = home / "shot.sgd"
    writeFile(src, "not-segd")
    let copy = home / "out"
    if dirExists(copy): removeDir(copy)
    createDir(copy)
    var st = appIn(scratch / "demux-cfg")
    st.agentLevel = alWrite
    let cmd = %*{"kind": "reopen", "reopenPath": src, "openChoice": {"demuxDir": copy}}
    setDriveFree(proc (folder: string): int64 {.nimcall, gcsafe, raises: [].} =
      1_000_000_000)
    try:
      let id = st.parkSized(fe, cmd)
      let f = open(src, fmAppend)
      f.write("x")
      f.close()
      st.allowAndSettle(id)
      doAssert st.said("the file changed while this was waiting")
      var wrote = false
      for _, path in walkDir(copy):
        wrote = true
        doAssert false, "a changed source wrote " & path
      doAssert not wrote
    finally:
      setDriveFree(nil)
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
    # no project: still asked, and two different copies are two asks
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
    let job = scratch / "copyask-proj"
    if dirExists(job): removeDir(job)
    st.apply Command(kind: ckNewProject, projectPath: job)
    doAssert st.settle(st.inProject), st.log[st.log.len - 1].text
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

  block freeSpaceRecheckedAtApply:
    var st = appIn(scratch / "freecheck")
    st.agentLevel = alWrite
    let sample = scratch / "freecheck" / "shotlog.csv"
    copyFile(currentSourcePath().parentDir.parentDir / "samples" / "land" / "shotlog.csv",
      sample)
    setDriveFree(proc (folder: string): int64 {.nimcall, gcsafe, raises: [].} =
      1_000_000_000)
    try:
      let id = st.parkSized(fe, %*{"kind": "import shot log", "logPath": sample})
      setDriveFree(proc (folder: string): int64 {.nimcall, gcsafe, raises: [].} = 1)
      st.allowAndSettle(id)
      doAssert st.said("Not done"), "a short drive at apply was not refused"
      doAssert st.shotLogCount == 0
    finally:
      setDriveFree(nil)
    st.shutdown()

when isMainModule:
  main()
