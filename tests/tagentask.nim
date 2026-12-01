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
## the answer was not the asked JSON.

import std/[json, monotimes, os, sequtils, strutils, times]
import viewSEG/core/[agentask, agentlevel, state]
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

when isMainModule:
  main()
