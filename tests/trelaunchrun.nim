## A project change as a new start, with the whole program: the program runs headless with
## agent control on a socket of its own and settings, data and logs in folders of its own.
## `open project` on a second project is answered (it says the program starts again) before
## the connection ends; the program it was asked of ends, and a new copy answers on the same
## socket with the second project open; `close project` there starts a third copy, in the
## default project. The new copy's command line is read back as the program reads it: agent
## control at the same socket and level, the project (as the agent's when an agent asked), no
## file. After each change the saved last project and recent projects remain the user's.
## With Close clearing the user's saved last project, the last-project comparison failed.
##
## Each change is timed, from the call to the new copy's first answer, and printed.
## `VIEWSEG_RELAUNCH_RUNS=<n>` makes n rounds of open and close (one by default).
##
## Separate binary: it runs itself again as the program (`runProgram`), and the program starts
## itself again.
## Not on Windows: agent control's socket and the reading of other processes are POSIX.
##
## Seen to fail: with the instance lock held to the end of the process, "no new copy
## answered" (the new copy said viewSEG is already running); with the new copy started
## without agent control, "no new copy answered"; with the answer's sentence not begun by
## `startsAgainWords` (the one sentence changed there, the answer's still built on its own),
## the `restarting` check; with the new copy opening `--project` as the
## window's, "an agent's open project was saved". The answer sent before the server stops is
## tests/tagentserver.nim's.
## Replying before the folder inspection says "The project open was stopped" for a missing folder.

import std/[json, monotimes, options, os, osproc, posix, strtabs, strutils, times]
import viewSEG
import viewSEG/core/[agentlevels, persist, settingsnif, state]
import viewSEG/core/app/[defaultproject, relaunch]
import utils/[agentclient, waiting]

const
  AsProgram = "VIEWSEG_TEST_AS_PROGRAM" ## set: this binary is the program
  AnswerWithin = 60                     ## seconds for a copy of the program to answer

proc programEnv(root: string): StringTableRef =
  ## The program's environment: this one's, but for its folders, Wayland and the marker.
  result = newStringTable()
  for k, v in envPairs():
    if k notin ["HOME", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME",
        "XDG_STATE_HOME", "XDG_RUNTIME_DIR", "WAYLAND_DISPLAY"]:
      result[k] = v
  result["HOME"] = root / "home"
  for (k, d) in [("XDG_CONFIG_HOME", "config"), ("XDG_DATA_HOME", "data"),
      ("XDG_CACHE_HOME", "cache"), ("XDG_STATE_HOME", "state")]:
    result[k] = root / "home" / d
  result["XDG_RUNTIME_DIR"] = root / "run"
  result[AsProgram] = "1"

proc pidsOf(root: string): seq[int] =
  ## The copies of the program under test: the processes whose home is in `root`.
  for kind, path in walkDir("/proc"):
    let name = path.extractFilename
    if kind == pcDir and name.len > 0 and name.allCharsInSet(Digits):
      try:
        if ("HOME=" & root / "home") in readFile(path / "environ").split('\0'):
          result.add parseInt(name)
      except IOError, OSError, ValueError:
        discard # gone meanwhile, or another user's

proc alive(pid: int): bool =
  ## Whether the process `pid` runs (not ended, nor ended and not yet waited for).
  try:
    result = posix.kill(Pid(pid), 0) == 0 and ") Z " notin readFile("/proc/" & $pid & "/stat")
  except IOError:
    result = false

proc projectOf(socket: string): JsonNode =
  ## The `project` part of `state` from the copy listening on `socket`, once a project is
  ## open there; nil when nothing answers.
  var c = connectAgent(socket)
  if c.fd < 0: return nil
  defer: c.close()
  if c.initialize() == nil: return nil
  let r = c.call("state", %*{"parts": ["project"]}, initDuration(seconds = 10))
  if r.failed: return nil
  let p = parseJson(r.text){"project"}
  if p != nil and p{"open"}.getBool: p else: nil

proc change(socket: string; command: JsonNode; was: int; wanted, asked: string): Duration =
  ## Asks the copy `was` for a project change to `asked` ("" for the default project), sees
  ## it answered, `was` end and a new copy answer on `socket` with the project `wanted` open;
  ## the time from the call to that answer.
  var c = connectAgent(socket)
  doAssert c.fd >= 0 and c.initialize() != nil, "the program does not answer"
  let began = getMonoTime()
  let r = c.call("command", command)
  doAssert not r.failed, $command & " was not answered: " & $r
  let done = parseJson(r.text)
  doAssert done{"restarting"}.getStr.startsWith(startsAgainWords(asked) & ": "), $done
  doAssert c.readLine(initDuration(seconds = 10)) == "", "the connection did not end"
  c.close()
  var p: JsonNode = nil
  doAssert waitUntil((p = projectOf(socket); p != nil), initDuration(seconds = AnswerWithin)),
    "no new copy answered"
  result = getMonoTime() - began
  doAssert p{"path"}.getStr == wanted, p{"path"}.getStr & " is open, not " & wanted
  doAssert waitUntil(not alive(was), initDuration(seconds = 10)), "the old copy did not end"

proc main*() =
  if getEnv(AsProgram) == "1":
    runProgram(commandLineParams())
  block commandLine:
    # what the program reads from the new copy's command line
    let c = parseCommandLine(relaunchArgs(CarriedOn(agent: true, socket: "/s/a.sock",
      level: alChange), "/p/Job"))
    doAssert c.action == caRun and c.agent and c.socket == "/s/a.sock" and
      c.agentLevel == some(alChange) and c.project == some("/p/Job") and c.files.len == 0, $c
    let d = parseCommandLine(relaunchArgs(CarriedOn(), ""))
    doAssert not d.agent and d.agentLevel.isNone and d.project == some(""), $d
    doAssert not c.projectByAgent and not d.projectByAgent
    let e = parseCommandLine(relaunchArgs(CarriedOn(agent: true, socket: "/s/a.sock",
      level: alKeep), "/p/Job", coAgent))
    doAssert e.project == some("/p/Job") and e.projectByAgent, $e
  let root = getTempDir() / ("vrl" & $getCurrentProcessId())
  removeDir(root)
  for d in ["config", "data", "cache", "state"]: createDir(root / "home" / d)
  createDir(root / "run")
  setFilePermissions(root / "run", {fpUserRead, fpUserWrite, fpUserExec})
  let socket = root / "run" / "a.sock"
  let output = root / "output.log"
  let second = canonical(root / "Second")
  let config = root / "home" / "config" / "viewSEG"
  let home = canonical(config / DefaultProjectName)
  let user = canonical(root / "User Project")
  let settings = config / SettingsFileName
  let kept = Settings(lastProject: user, recentProjects: @[user])
  proc checkSaved() =
    doAssert fileExists(settings), "the settings file is missing"
    let saved = loadSettings(settings)
    doAssert saved.settings.lastProject == kept.lastProject, "the user's last project changed"
    doAssert saved.settings.recentProjects == kept.recentProjects,
      "the user's recent projects changed"
  try:
    for dir in [user, second]:
      var holder = initAppState()
      holder.rememberFilesIn(root / "holder")
      holder.apply Command(kind: ckNewProject, projectPath: dir)
      doAssert waitUntil((discard holder.drainInbox(); holder.inProject and
        holder.jobs.active.len == 0))
      discard holder.shutdown()
    createDir(config)
    writeFile(settings, settingsDocument(kept))
    let first = startProcess("/bin/sh", args = @["-c", "exec \"$0\" \"$@\" > " &
      quoteShell(output) & " 2>&1", getAppFilename(), "--mcp=" & socket, "--mcp-level=keep"],
      env = programEnv(root), options = {poUsePath})
    var p: JsonNode = nil
    doAssert waitUntil((p = projectOf(socket); p != nil), initDuration(seconds = AnswerWithin)),
      "the program did not answer"
    doAssert p{"path"}.getStr == user, p{"path"}.getStr
    block refusedOpen:
      var client = connectAgent(socket)
      defer: client.close()
      doAssert client.initialize() != nil
      let refused = client.call("command", %*{"kind": "open project",
        "projectPath": root / "missing"})
      doAssert refused.failed and "there is no project.nif" in refused.text, $refused
      let stillOpen = client.call("state", %*{"parts": ["project"]})
      doAssert not stillOpen.failed and parseJson(stillOpen.text){"project"}{"path"}.getStr ==
        user, "a refused Open lost the connection or project"
    var was = first.processID
    let runs = max(1, parseInt(getEnv("VIEWSEG_RELAUNCH_RUNS", "1")))
    for run in 1 .. runs:
      let opened = change(socket, %*{"kind": "open project", "projectPath": second}, was,
        second, second)
      checkSaved()
      doAssert not first.running
      let copies = pidsOf(root)
      doAssert copies.len == 1, "copies: " & $copies
      was = copies[0]
      let closed = change(socket, %*{"kind": "close project"}, was, home, "")
      checkSaved()
      was = pidsOf(root)[0]
      echo "trelaunchrun: run ", run, ": open project answered again after ",
        opened.inMilliseconds, " ms, close project after ", closed.inMilliseconds, " ms"
    first.close()
    discard posix.kill(Pid(was), SIGINT)
    doAssert waitUntil(not alive(was), initDuration(seconds = 20)), "the last copy did not end"
    let text = readFile(output)
    doAssert "already running" notin text, text
    checkSaved()
  finally:
    for pid in pidsOf(root): discard posix.kill(Pid(pid), SIGKILL)
    removeDir(root)
  echo "trelaunchrun: ok"

when isMainModule:
  main()
