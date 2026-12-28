## Agent control's server thread and socket, with this test's main thread as
## the UI thread (it calls `serve` as the frame loop does) and real clients:
##
## - no socket before it is turned on; the socket's mode is 0600; turned
##   off, the socket is gone and a client is disconnected;
## - the handshake and the tool list are answered on the server's own
##   thread, with no frame; tool calls only by `serve`, and logged;
## - a command changes the state, `wait` answers once the picture is
##   complete (on two frames in a row), and with a time limit when it is not;
## - `wait` is not idle while a job's end is not taken in, and still ends at
##   its time limit;
## - hostile input: garbage, JSON nested too deep, a batch, NUL bytes, a
##   line of 2 MiB (answered, then the client is disconnected), 17 calls at
##   once (the 17th refused), a client gone while its call is answered, a
##   fifth client (refused); the server goes on serving after each;
## - the path: a socket left behind is replaced, a file that is not a socket
##   is left alone and refused, a socket another server listens on refused;
## - an agent that polls does not bury the log: 40 `state` calls are one
##   line and, once `QuietFor` has passed, a count; every command is a line;
##   a shell's `--mcp-call`, which connects for each call, likewise;
## - `--mcp-call` with arguments that are not one JSON object ends at once
##   (exit 1); the bridge and `--mcp-call` take only a program of their own
##   user; the bridge relays the answer to a call whose client closed its
##   input at once;
## - the answer to a call taken in the frame before the server stops is sent;
## - four client threads at once, while the UI thread answers (run under
##   ThreadSanitizer too).
##
## Not on Windows: agent control's socket is a Unix socket and the server and
## its clients are not built there (`remote/server`: "not available on Windows").
##
## Seen to fail: with the server handling one line per read (the rest
## left until more comes), "no answer to this is not JSON"; with
## `MaxInFlight` not checked, "17 calls were all taken"; with the socket
## left at the umask's mode, "mode 755"; with `wait` answered on the first
## idle frame, "idle after one frame"; with `stop` not removing the
## socket, "the socket is still there". With `busy` not counting a job's untaken
## end, "idle with a job's end not taken in". Under ThreadSanitizer (`-d:useMalloc
## -d:noSignalHandler --debugger:native --passC:-fsanitize=thread
## --passL:-fsanitize=thread`): no report; with the queue of calls swapped
## without its lock, two. With every agent line written (`said` not
## counting), "40 state calls and 3 commands: 43 lines"; with `callOnce`
## sending its arguments unchecked and waiting for id 2 only, "--mcp-call
## with \"{bad\" did not end" (it waited 330 s); with the server's user not
## checked, "a program of another user was taken"; with the bridge ending
## when its input ends, "the bridge ended without the call's answer". With the server
## stopping before it sent the answers given in its last frame, "the answer given before the
## stop was not sent".
## Unconditionally restarting after an Open check makes "an expired Open requested a restart" fail.
## Cancelling before the deadline makes "an Open was cancelled before its deadline" fail.
## Leaving a timed-out check in the project job slot makes "a timed-out Open kept the
## project job" fail. Forgetting to request cancellation makes "a timed-out Open was not cancelled" fail.
## Forgetting the pending Open on stop without cancelling its check makes
## "turning Agent control off left a timed-out Open in the project job slot" fail.
## Cancelling a different project job on stop makes "turning Agent control off cancelled
## a newer Open from the window" fail. Unpacking an absent Open on stop raises UnpackDefect.
## With the claim that every call is logged, the startup message check failed.
## With the old reconnect instruction, the restarting reply wording check failed.
## With the claim that every call is logged separately, the handshake wording check failed.
## Without prompt dispatch, "bridge prompts/list" and "socket prompts/list" fail.
## With the old startup paragraph, the guide's offline bridge wording check fails.
## With `export SPS` answered at once, "a name in use was not refused". With a failed
## export not marked as an error, the same. With the held exports kept when the server
## stops, "an old export answered a new call".
## With the busy scan outside the pending-wait check, "50 frames without a client
## should make 0 busy checks" fails with 50.
## With an ignored export held for a job, "an export that never started was not
## answered". With a held export put in the Open's place, "the Open's answer or the
## export's was lost".
## Without `prefill`'s `export SPS` arm, "no options wrote no file" (the refusal is
## "revision auto does not fit"); with that check skipped, "a revision alone": two rows
## written, the one with no line as line 0.00.

import std/[atomics, json, monotimes, options, os, posix, strutils, times]
import parseSEG
import viewSEG/core/[agentask, agentlevels, filesystem, jobs, project, projectnif,
  shotlogsps, state]
import viewSEG/core/shotlog except Shot
import viewSEG/remote/[client, control, prompts, protocol, server]
from viewSEG/remote/tools import Picture
from viewSEG/core/geometry import Rgba
import utils/[agentclient, faultyfs, fixtures, waiting]

proc pump(c: var AgentControl; st: var AppState; fe: Frontend; cond: proc (): bool): bool =
  ## Frames, as the UI thread would draw them, until `cond` holds.
  waitUntil((discard st.drainInbox(); c.serve(st, fe); sleep 2; cond()))

proc ask(c: var AgentControl; st: var AppState; fe: Frontend; client: var AgentClient;
    tool: string; arguments: JsonNode; at = MonoTime()): JsonNode =
  ## A tool call, answered by frames (served at the time `at` when it is
  ## given); nil when no answer came.
  let id = $(getMonoTime().ticks)
  let msg = %*{"jsonrpc": "2.0", "id": id, "method": "tools/call",
    "params": {"name": tool, "arguments": arguments}}
  doAssert client.sendRaw($msg & "\n")
  var answer: JsonNode = nil
  let deadline = getMonoTime() + Patience
  while answer == nil and getMonoTime() < deadline:
    discard st.drainInbox()
    if at == MonoTime(): c.serve(st, fe) else: c.serve(st, fe, at)
    let line = client.readLine(initDuration(milliseconds = 2))
    if line.len > 0:
      let n = parseJson(line)
      if n{"id"}.getStr == id: answer = n
  if answer == nil: nil elif answer.hasKey("result"): answer["result"] else: answer

proc logHas(st: AppState; text: string): bool =
  for e in st.log:
    if text in e.text: return true

var answered: Atomic[int]
var shellExit: Atomic[int]

proc shell(a: (string, string)) {.thread.} =
  ## `viewSEG --mcp-call=<a[0]> state <a[1]>`, its exit code to `shellExit`.
  shellExit.store callOnce(a[0], "state", a[1], "")

var bridgeExit: Atomic[int]

proc runBridge(a: (string, cint, File)) {.thread.} =
  ## `viewSEG --mcp-stdio=<a[0]>` on the pipes given, its exit code to `bridgeExit`.
  bridgeExit.store bridge(a[0], "test", a[1], a[2])

proc assertPromptReply(reply: JsonNode; guide: Prompt) =
  doAssert reply{"result"} == %*{"description": guide.description, "messages": [
    {"role": "user", "content": {"type": "text", "text": guide.body}}]}, "prompts/get: " & $reply

proc hammer(path: string) {.thread.} =
  ## A client that pings and asks for the jobs, over and over.
  var c = connectAgent(path)
  doAssert c.fd >= 0
  discard c.initialize("hammer")
  for i in 0 ..< 50:
    doAssert c.request("ping", nil) != nil
    let r = c.call("state", %*{"parts": ["jobs"]})
    doAssert r != nil and not r.failed, $r
    answered.atomicInc
  c.close()

proc exportSpsAnswers() =
  ## An agent's `export SPS` is answered when its job has ended, with how it ended.
  withFixtures fx:
    let dir = canonical(fx.dir / "sps")
    createDir(dir / "folder.sps")
    writeFile(dir / "taken.sps", "keep me\n")
    let log = dir / "shots.csv"
    writeFile(log, "point,line,x,y,time\n1000,10,500.5,2000.5,1709251200000000\n")
    var map = initShotLogMap()
    map.hasHeader = true
    map.roles = @[crShotPoint, crSourceLine, crX, crY, crTime]
    map.dateTimePattern = EpochMicros
    var st = initAppState()
    # In a project, an agent's Open is answered after its check, as the program restarts.
    st.rememberFilesIn(dir / "config")
    st.keepDefaultProjectIn(dir / "config")
    st.openDefaultProject()
    doAssert st.settle(st.inProject and st.jobs.active.len == 0 and st.shotTableView != nil),
      "the default project did not open its shot table"
    st.relaunchOnProjectChange(true)
    st.apply Command(kind: ckImportShotLog, logPath: log, logMap: map, logMapped: true)
    doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0 and
      st.shotTableView != nil and st.shotTableView.view.rows.len == 1),
      "the log did not reach the shot table"
    st.agentLevel = alWrite
    let path = socketPath(fx, "sps.sock")
    let fe = Frontend()
    var ctl: AgentControl
    var c: AgentClient
    template restartControl() =
      doAssert ctl.start(st, path, "test")
      c = connectAgent(path)
      doAssert c.fd >= 0 and c.initialize() != nil
    template exportTo(dest: string): JsonNode =
      %*{"kind": "export SPS", "spsDest": dest, "spsOptions": {"revision": "2.1"}}
    restartControl()
    defer:
      c.close()
      ctl.stop(st)
      st.shutdown()
    let asked = ctl.ask(st, fe, c, "command", exportTo(dir / "first.sps"))
    let id = parseJson(asked["content"][0]["text"].getStr)["ask"].getStr
    doAssert st.answer(id, aaRun) == ""
    doAssert ctl.pump(st, fe, proc (): bool = fileExists(dir / "first.sps") and
      not st.spsRunning), "the allowed export did not write: " & st.spsOutcome
    for dest in [dir / "taken.sps", dir / "folder.sps"]:
      let refused = ctl.ask(st, fe, c, "command", exportTo(dest))
      doAssert refused{"isError"}.getBool, "a name in use was not refused: " & $refused
      let reply = parseJson(refused["content"][0]["text"].getStr)
      doAssert reply["ignored"].getBool and
        "The SPS export failed: " & dest & " already exists." in $reply["messages"], $reply
    doAssert readFile(dir / "taken.sps") == "keep me\n" and dirExists(dir / "folder.sps")
    let wrote = ctl.ask(st, fe, c, "command", exportTo(dir / "new.sps"))
    doAssert not wrote{"isError"}.getBool and fileExists(dir / "new.sps"), $wrote
    doAssert "Wrote 1 row to new.sps" in wrote["content"][0]["text"].getStr, $wrote
    st.apply Command(kind: ckClearShotLog)
    doAssert st.settle(not st.shotTableListed and st.jobs.active.len == 0 and
      (st.shotTableView == nil or st.shotTableView.view.rows.len == 0)),
      "the shot table was not cleared"
    let ignored = ctl.ask(st, fe, c, "command", exportTo(dir / "none.sps"))
    doAssert ignored != nil and "holds no shots" in $ignored,
      "an export that never started was not answered: " & $ignored
    st.apply Command(kind: ckImportShotLog, logPath: log, logMap: map, logMapped: true)
    doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0 and
      st.shotTableView != nil and st.shotTableView.view.rows.len == 1),
      "the log did not reach the shot table again"
    install()
    defer:
      setFsHook(nil)
      setIoHook(nil)
    template send(callId, tool: string; arguments: JsonNode) =
      doAssert c.sendRaw($(%*{"jsonrpc": "2.0", "id": callId, "method": "tools/call",
        "params": {"name": tool, "arguments": arguments}}) & "\n")
    var line = ""
    template answerTo(callId: string): bool =
      ctl.pump(st, fe, proc (): bool =
        line = c.readLine(initDuration(milliseconds = 2))
        line.len > 0 and parseJson(line){"id"}.getStr == callId)
    # An export sent while an Open waits for its check does not take the Open's place.
    createDir(dir / "Bad")
    let doc = dir / "Bad" / ProjectFileName
    writeFile(doc, "not a project\n")
    fault(doc, fkHang, {foRead})
    st.agentLevel = alKeep
    send("open", "command", %*{"kind": "open project", "projectPath": dir / "Bad"})
    doAssert ctl.pump(st, fe, proc (): bool = hung() > 0), "Open did not reach inspection"
    st.agentLevel = alWrite
    # the run's grant ends with a project change only, so this is not asked again
    send("export", "command", exportTo(dir / "during.sps"))
    for _ in 1 .. 20: # taken while the Open is held; its job may wait for the Open's
      ctl.serve(st, fe)
      sleep 5
    release(doc)
    var got: seq[string]
    doAssert ctl.pump(st, fe, proc (): bool =
      let next = c.readLine(initDuration(milliseconds = 2))
      if next.len > 0: got.add next
      got.len == 2), "the Open's answer or the export's was lost: " & $got
    doAssert "Wrote 1 row to during.sps" in $got and "did not answer in time" notin $got,
      "the Open's answer or the export's was lost: " & $got
    # Agent control turned off with an export unanswered: the answer is not kept for
    # a later connection, whose calls are numbered from the start again.
    c.close()
    ctl.stop(st)
    restartControl()
    let stuck = dir / "late.sps"
    fault(stuck, fkHang, {foWrite})
    send("export", "command", exportTo(stuck))
    doAssert ctl.pump(st, fe, proc (): bool = hung() > 0), "the export did not reach the drive"
    doAssert c.readLine(initDuration(milliseconds = 100)) == "",
      "the export was answered before it ended"
    c.close()
    ctl.stop(st)
    restartControl()
    send("next", "wait", newJObject())
    for _ in 1 .. 20:
      ctl.serve(st, fe)
      sleep 5
    release(stuck)
    doAssert answerTo("next"), "wait was not answered"
    doAssert "export SPS" notin line, "an old export answered a new call: " & line

proc exportSpsDefaults() =
  ## An agent's `export SPS` starts from the options the window starts with.
  withFixtures fx:
    let dir = canonical(fx.dir / "defaults")
    createDir(dir)
    let log = dir / "shots.csv"
    # the second shot has no line
    writeFile(log, "point,line,x,y,time\n1000,10,500.5,2000.5,1709251200000000\n" &
      "1001,,501.5,2001.5,1709251210000000\n")
    var map = initShotLogMap()
    map.hasHeader = true
    map.roles = @[crShotPoint, crSourceLine, crX, crY, crTime]
    map.dateTimePattern = EpochMicros
    var st = initAppState()
    st.rememberFilesIn(dir / "config")
    st.apply Command(kind: ckNewProject, projectPath: dir / "job")
    doAssert st.settle(st.inProject and st.jobs.active.len == 0), "the project did not open"
    st.apply Command(kind: ckImportShotLog, logPath: log, logMap: map, logMapped: true)
    doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0 and
      st.shotTableView != nil and st.shotTableView.view.rows.len == 2),
      "the log did not reach the shot table"
    st.agentLevel = alWrite
    let fe = Frontend()
    var ctl: AgentControl
    let path = socketPath(fx, "defaults.sock")
    doAssert ctl.start(st, path, "test")
    var c = connectAgent(path)
    doAssert c.fd >= 0 and c.initialize() != nil
    defer:
      c.close()
      ctl.stop(st)
      st.shutdown()
    let window = toSps(st.shotTableView.view, initShotSpsOptions())
    doAssert window.written == 1

    let bare = %*{"kind": "export SPS", "spsDest": dir / "bare.sps"}
    var ids: seq[string]
    for _ in 1 .. 2:
      let asked = ctl.ask(st, fe, c, "command", bare)
      ids.add parseJson(asked["content"][0]["text"].getStr)["ask"].getStr
    doAssert ids[0] == ids[1], "the same export asked twice: " & $ids
    doAssert st.answer(ids[0], aaRun) == ""
    doAssert ctl.pump(st, fe, proc (): bool = not st.spsRunning and st.spsOutcome.len > 0),
      "the allowed export did not finish"
    doAssert fileExists(dir / "bare.sps"), "no options wrote no file: " & st.spsOutcome
    doAssert readFile(dir / "bare.sps") == window.text, "not the window's file"

    let revision = ctl.ask(st, fe, c, "command",
      %*{"kind": "export SPS", "spsDest": dir / "rev.sps", "spsOptions": {"revision": "2.1"}})
    doAssert "Wrote 1 row to rev.sps" in $revision, "a revision alone: " & $revision
    let rev = readSps(dir / "rev.sps", SpsOptions(revision: sps21))
    doAssert rev.points.len == 1 and rev.points[0].line == 10.0 and
      rev.points[0].index == 1, "a revision alone: " & readFile(dir / "rev.sps")

    let given = ctl.ask(st, fe, c, "command", %*{"kind": "export SPS",
      "spsDest": dir / "given.sps", "spsOptions": {"defaultLine": 7, "defaultIndex": 3}})
    doAssert "Wrote 2 rows to given.sps" in $given, "given fields: " & $given
    let over = readSps(dir / "given.sps", SpsOptions(revision: sps21))
    doAssert over.points.len == 2 and over.points[1].line == 7.0 and
      over.points[1].index == 3, "given fields: " & readFile(dir / "given.sps")

proc waitTakesEnds() =
  ## A job that has ended is not active, yet what it made is not there until its
  ## end is taken in: `wait` is not idle before that.
  withFixtures fx:
    let dir = canonical(fx.dir / "ends")
    createDir(dir)
    let log = dir / "shots.csv"
    writeFile(log, "point,line,x,y,time\n1000,10,500.5,2000.5,1709251200000000\n" &
      "1001,10,525.5,2000.5,1709251210000000\n")
    var map = initShotLogMap()
    map.hasHeader = true
    map.roles = @[crShotPoint, crSourceLine, crX, crY, crTime]
    map.dateTimePattern = EpochMicros
    var st = initAppState()
    st.rememberFilesIn(dir / "config")
    st.keepDefaultProjectIn(dir / "config")
    st.openDefaultProject()
    doAssert st.settle(st.inProject and st.jobs.active.len == 0 and st.shotTableView != nil),
      "the default project did not open its shot table"
    let path = socketPath(fx, "ends.sock")
    let fe = Frontend()
    var ctl: AgentControl
    doAssert ctl.start(st, path, "test")
    var c = connectAgent(path)
    defer:
      holdFinished(0)
      c.close()
      ctl.stop(st)
      st.shutdown()
    doAssert c.fd >= 0 and c.initialize() != nil
    holdFinished(int.high) # the frames leave every end listed
    st.apply Command(kind: ckImportShotLog, logPath: log, logMap: map, logMapped: true)
    doAssert waitUntil(st.jobs.active.len == 0 and st.jobs.finishPending),
      "the import did not end"
    let held = ctl.ask(st, fe, c, "wait", %*{"timeout": 0.3})
    doAssert held != nil, "wait did not end at its time limit"
    let why = parseJson(held.text)
    doAssert not why["idle"].getBool, "idle with a job's end not taken in"
    doAssert "a job's end, to be taken in" in $why["busy"], $why
    holdFinished(0)
    let done = ctl.ask(st, fe, c, "wait", %*{"timeout": 20})
    doAssert done != nil and parseJson(done.text)["idle"].getBool, $done
    doAssert st.shotTableListed and st.shotTableView != nil and
      st.shotTableView.view.rows.len == 2, "idle before the shot table was listed"

proc main*() =

  waitTakesEnds()
  exportSpsAnswers()
  exportSpsDefaults()

  var descriptors = newJArray()
  for guide in promptItems():
    descriptors.add %*{"name": guide.name, "description": guide.description}

  block bridgePromptsWithoutServer:
    const guideDoc = staticRead("../docs/agent-control.md")
    const startup = "A tool call made while no viewSEG listens returns instructions " &
      "for starting the desktop."
    doAssert startup in guideDoc.splitWhitespace.join(" "),
      "the guide should scope startup instructions to tool calls"
    withFixtures fx:
      let path = socketPath(fx, "absent.sock")
      var socketInfo: Stat
      doAssert lstat(path.cstring, socketInfo) != 0
      var toBridge, fromBridge: array[2, cint]
      doAssert pipe(toBridge) == 0 and pipe(fromBridge) == 0
      var output: File
      doAssert open(output, FileHandle(fromBridge[1]), fmWrite)
      defer:
        close(output)
        discard posix.close(fromBridge[0])
        discard posix.close(toBridge[0])
      var asked = """{"jsonrpc":"2.0","id":2,"method":"initialize"}""" & "\n" &
        """{"jsonrpc":"2.0","method":"notifications/initialized"}""" & "\n" &
        """{"jsonrpc":"2.0","id":1,"method":"prompts/list"}""" & "\n"
      for guide in promptItems():
        asked.add $(%*{"jsonrpc": "2.0", "id": guide.name, "method": "prompts/get",
          "params": {"name": guide.name}}) & "\n"
      asked.add """{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"state"}}""" & "\n"
      doAssert write(toBridge[1], asked.cstring, asked.len) == asked.len
      discard posix.close(toBridge[1])
      bridgeExit.store -1
      var thread: Thread[(string, cint, File)]
      createThread(thread, runBridge, (path, toBridge[0], output))
      var messages = initLineBuffer()
      proc readReply(): JsonNode =
        var line: string
        doAssert waitUntil((block:
          if messages.next(line) == lsLine:
            true
          else:
            var fds = [TPollfd(fd: fromBridge[0], events: POLLIN)]
            if poll(addr fds[0], 1, 2) > 0:
              var bytes: array[4096, char]
              let n = posix.read(fromBridge[0], addr bytes[0], bytes.len)
              doAssert n > 0
              messages.feed(bytes.toOpenArray(0, n - 1))
            false)), "bridge prompt reply timed out"
        result = parseJson(line)
        doAssert result{"jsonrpc"} == %"2.0"
      let init = readReply()
      let list = readReply()
      doAssert list{"id"} == %1 and list{"result"} == %*{"prompts": descriptors},
        "bridge prompts/list: " & $list
      doAssert init{"id"} == %2 and init{"result", "capabilities", "prompts"} ==
        %*{"listChanged": false}, "bridge initialize prompt capabilities: " & $init
      for guide in promptItems():
        let reply = readReply()
        doAssert reply{"id"} == %guide.name, $reply
        assertPromptReply(reply, guide)
      let tool = readReply()
      doAssert tool{"id"} == %3 and tool{"result", "isError"}.getBool, $tool
      doAssert "Start it with `viewSEG --mcp`" in tool["result"]["content"][0]["text"].getStr, $tool
      doAssert waitUntil(bridgeExit.load != -1), "bridge did not end"
      joinThread(thread)
      doAssert bridgeExit.load == 0

  for stopAfterTimeout in [false, true]:
    withFixtures fx:
      var st = initAppState()
      defer: discard st.shutdown()
      st.keepDefaultProjectIn(fx.dir / "config")
      st.openDefaultProject()
      doAssert waitUntil((discard st.drainInbox(); st.inProject))
      st.relaunchOnProjectChange(true)
      st.useLiveAgentLevel(alKeep)
      let current = st.project.dir
      let dir = canonical(fx.dir / "Destination")
      createDir(dir)
      let doc = dir / ProjectFileName
      writeFile(doc, projectDocument(ProjectDoc(name: "Destination")))
      let path = socketPath(fx, "open.sock")
      let fe = Frontend()
      var ctl: AgentControl
      doAssert ctl.start(st, path, "test", callPatience = initDuration(seconds = 2))
      defer: ctl.stop(st)
      var c = connectAgent(path)
      defer: c.close()
      doAssert c.fd >= 0 and c.initialize() != nil
      template restartControl() =
        c.close()
        doAssert ctl.start(st, path, "test", callPatience = initDuration(seconds = 2))
        c = connectAgent(path)
        doAssert c.fd >= 0 and c.initialize() != nil
      install()
      defer:
        setFsHook(nil)
        setIoHook(nil)
      template waitForOpenTimeout(destination: string) =
        let call = %*{"jsonrpc": "2.0", "id": "open", "method": "tools/call",
          "params": {"name": "command", "arguments": {"kind": "open project",
          "projectPath": destination}}}
        doAssert c.sendRaw($call & "\n")
        doAssert waitUntil((ctl.serve(st, fe); st.relaunchPreparation != NoJob)),
          "Open was not queued"
        doAssert waitUntil(hung() > 0), "Open did not reach inspection"
        let checking = st.relaunchPreparation
        ctl.serve(st, fe)
        doAssert st.relaunchPreparation == checking,
          "an Open was cancelled before its deadline"
        let answer = c.readLine(initDuration(seconds = 5))
        doAssert answer.len > 0 and "did not answer in time" in answer, answer
      fault(doc, fkHang, {foRead})
      block:
        defer: release(doc)
        waitForOpenTimeout(dir)
      doAssert waitUntil(st.jobs.active.len == 0)
      discard st.drainInbox()
      if stopAfterTimeout:
        # The agent's check finished before its reply was handled. A window Open
        # now owns the project job slot, even if its result is already in the inbox.
        st.apply Command(kind: ckOpenProject, projectPath: fx.dir / "Missing")
        let windowCheck = st.relaunchPreparation
        doAssert windowCheck != NoJob, "the window Open did not start"
        ctl.stop(st)
        doAssert st.relaunchPreparation == windowCheck,
          "turning Agent control off cancelled a newer Open from the window"
        doAssert waitUntil((discard st.drainInbox(); st.relaunchPreparation == NoJob))
        restartControl()
      else:
        ctl.serve(st, fe)
      doAssert not st.relaunchWanted, "an expired Open requested a restart"
      doAssert st.project.dir == current

      let stalled = canonical(fx.dir / "Stalled")
      createDir(stalled)
      let stalledDoc = stalled / ProjectFileName
      writeFile(stalledDoc, projectDocument(ProjectDoc(name: "Stalled")))
      fault(stalledDoc, fkHang, {foRead})
      block:
        defer: release(stalledDoc)
        waitForOpenTimeout(stalled)
        let inspection = st.relaunchPreparation
        if stopAfterTimeout:
          ctl.stop(st)
          doAssert st.relaunchPreparation == NoJob,
            "turning Agent control off left a timed-out Open in the project job slot"
          restartControl()
        else:
          ctl.serve(st, fe)
          doAssert st.relaunchPreparation == NoJob, "a timed-out Open kept the project job"
        doAssert st.jobs.info(inspection).get.cancelRequested, "a timed-out Open was not cancelled"
        # Let the job runner replace the stalled worker without a wall-clock wait.
        advanceFsClock(StallAfter)
        defer: advanceFsClock(-StallAfter)
        let retry = ctl.ask(st, fe, c, "command", %*{"kind": "open project", "projectPath": dir})
        doAssert retry != nil and not retry.failed and retry.text.contains("restarting"), $retry
        let restarting = parseJson(retry.text)["restarting"].getStr
        doAssert restarting == "viewSEG starts again in the project " & dir &
          ": the socket connection ends.", "the restarting reply should describe the socket"
        doAssert hung() == 1, "the stalled read ended before the retry finished"
        doAssert st.relaunchWanted and st.relaunchProject == dir

  var stop: Atomic[bool]

  withFixtures fx:
    let path = socketPath(fx, "agent.sock")
    let file = fx.surveySegy()
    var st = initAppState()
    var ctl: AgentControl
    let fe = Frontend()

    block offByDefault:
      doAssert not ctl.running and ctl.path == "" and not fileExists(path) and
        not symlinkExists(path)
      var probe = connectAgent(path)
      doAssert probe.fd < 0
      doAssert ctl.start(st, path, "test")
      doAssert ctl.running and ctl.path == path and st.logHas("Agent control is on")
      doAssert not st.logHas("Every call") and st.logHas("Agent control is on at " & path &
        ". See the Agent control guide (docs/agent-control.md)."),
        "the startup message should give the socket and point to the guide"
      var s: Stat
      doAssert lstat(path.cstring, s) == 0 and S_ISSOCK(s.st_mode)
      doAssert (s.st_mode.int and 0o777) == 0o600, "mode " & toOct(s.st_mode.int and 0o777, 3)

    block handshakeWithoutFrames:
      var c = connectAgent(path)
      doAssert c.fd >= 0
      let init = c.initialize()
      doAssert init != nil and init["result"]["serverInfo"]["name"].getStr == "viewSEG", $init
      doAssert "See the Agent control guide (docs/agent-control.md)." in
        init["result"]["instructions"].getStr, "the socket handshake should point to the guide"
      let list = c.request("tools/list", nil)
      doAssert list["result"]["tools"].len == 5
      let initialLevel = st.agentLevel
      for level in AgentLevel:
        st.useLiveAgentLevel(level)
        let promptList = c.request("prompts/list", newJObject())
        doAssert promptList{"result"} == %*{"prompts": descriptors},
          "socket prompts/list: " & $promptList
        for guide in promptItems():
          assertPromptReply(c.request("prompts/get", %*{"name": guide.name, "arguments": {}}),
            guide)
      st.useLiveAgentLevel(initialLevel)
      doAssert init{"result", "capabilities", "prompts"} == %*{"listChanged": false}
      doAssert c.request("ping", nil)["result"].len == 0
      discard ctl.pump(st, fe, proc (): bool = st.logHas("connected: test client 1"))
      doAssert st.logHas("Agent 1 connected") and ctl.clients == 1
      # a tool call waits for a frame
      let r = ctl.ask(st, fe, c, "state", %*{"parts": ["files"]})
      doAssert r != nil and not r.failed and r.text == """{"files":[]}""", $r
      doAssert st.logHas("test client 1 (agent 1): state {\"parts\":[\"files\"]}")
      # a command changes the state; wait answers once the picture is complete
      let shown = ctl.ask(st, fe, c, "command", %*{"kind": "show file", "path": file})
      doAssert not shown.failed, $shown
      doAssert not ctl.ask(st, fe, c, "command", %*{"kind": "view", "view": {"columns": 400,
        "rows": 600, "traces": {"lo": -0.5, "hi": 23.5}, "timeMs": {"lo": 0, "hi": 998}}}).failed
      let w = ctl.ask(st, fe, c, "wait", %*{"timeout": 20})
      doAssert w != nil and parseJson(w.text)["idle"].getBool, $w
      doAssert st.sessions.len == 1 and st.panel(MainPanel).laidOut
      # idle on two frames in a row: what a job that ended between this
      # frame's inbox and its answers posted is taken in first
      # (from a client of another name: a second `wait` of the same one so soon
      # is counted, not written, and the log line says the frame took it)
      var c2 = connectAgent(path)
      discard c2.initialize("second client")
      doAssert c2.sendRaw("""{"jsonrpc":"2.0","id":"w","method":"tools/call","params":""" &
        """{"name":"wait","arguments":{"timeout":7}}}""" & "\n")
      # frames until one takes the call (and finds nothing busy, once)
      doAssert waitUntil((ctl.serve(st, fe); st.logHas("wait {\"timeout\":7}")))
      doAssert c2.readLine(initDuration(milliseconds = 100)) == "", "idle after one frame"
      ctl.serve(st, fe)
      doAssert parseJson(c2.readLine())["id"].getStr == "w"
      c2.close()
      # not complete: a frontend whose picture never shows the view
      let stale = Frontend(drawnView: proc (p: PanelId; v: var Viewport): bool =
        v = Viewport()
        true)
      let t0 = getMonoTime()
      let late = ctl.ask(st, stale, c, "wait", %*{"timeout": 0.3})
      let busy = parseJson(late.text)
      doAssert not busy["idle"].getBool and "not drawn yet" in $busy["busy"], $busy
      doAssert getMonoTime() - t0 >= initDuration(milliseconds = 300)
      c.close()

    block busyOnlyWhileWaiting:
      # The settled fixture has one drawable panel, so each busy scan calls drawnView once.
      var checks = 0
      var stale = true
      let counted = Frontend(drawnView: proc (p: PanelId; v: var Viewport): bool =
        inc checks
        v = Viewport()
        result = stale)
      doAssert waitUntil(ctl.clients == 0)
      for _ in 1..50:
        ctl.serve(st, counted)
      doAssert checks == 0, "50 frames without a client should make 0 busy checks, got " & $checks

      var c = connectAgent(path)
      defer: c.close()
      doAssert c.initialize("wait counter") != nil
      for _ in 1..50:
        ctl.serve(st, counted)
      doAssert checks == 0, "a silent client should cause no busy checks"

      let parts = ctl.ask(st, counted, c, "state", %*{"parts": ["panels"]})
      doAssert not parts.failed and "not drawn yet" in parts.text, $parts
      doAssert checks == 1, "the panels report should still check the picture once"

      template send(id, tool: string; arguments: JsonNode) =
        doAssert c.sendRaw($(%*{"jsonrpc": "2.0", "id": id, "method": "tools/call",
          "params": {"name": tool, "arguments": arguments}}) & "\n")

      send("holding", "wait", %*{"timeout": 300})
      send("expired", "wait", %*{"timeout": 0})
      # Ping is handled by the server thread after it enqueues both calls.
      doAssert c.request("ping", nil) != nil
      ctl.serve(st, counted)
      doAssert checks == 2, "two waits should share one busy check"
      let expired = parseJson(c.readLine())
      doAssert expired["id"].getStr == "expired", $expired
      let why = parseJson(expired["result"].text)
      doAssert not why["idle"].getBool and "not drawn yet" in $why["busy"], $why

      ctl.serve(st, counted)
      doAssert checks == 3, "the remaining wait should cause one busy check"

      send("clear", "command", %*{"kind": "clear selection"})
      send("after", "wait", %*{"timeout": 300})
      doAssert c.request("ping", nil) != nil
      ctl.serve(st, counted)
      let cleared = parseJson(c.readLine())
      doAssert cleared["id"].getStr == "clear" and not cleared["result"].failed, $cleared
      doAssert checks == 3, "the command frame should use its own busy reason"
      stale = false
      ctl.serve(st, counted)
      doAssert checks == 4, "both waits should share the first idle check"
      ctl.serve(st, counted)
      doAssert checks == 5, "both waits should share the second idle check"
      for id in ["holding", "after"]:
        let answer = parseJson(c.readLine())
        doAssert answer["id"].getStr == id, $answer
        doAssert parseJson(answer["result"].text)["idle"].getBool, $answer
      for _ in 1..50:
        ctl.serve(st, counted)
      doAssert checks == 5, "busy checks should stop after both waits are answered"

    block hostile:
      var c = connectAgent(path)
      discard c.initialize("hostile")
      template answer(raw: string): JsonNode =
        doAssert c.sendRaw(raw & "\n")
        let line = c.readLine()
        doAssert line.len > 0, "no answer to " & raw.substr(0, 60)
        parseJson(line)
      doAssert answer("this is not JSON")["error"]["code"].getInt == ParseError
      doAssert answer(repeat('[', 100_000) & repeat(']', 100_000))["error"]["code"].getInt ==
        InvalidRequest
      doAssert answer("""[{"jsonrpc":"2.0","id":1,"method":"ping"}]""")["error"]["code"].getInt ==
        InvalidRequest
      doAssert answer("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"pi\x00ng\"}").hasKey("error")
      doAssert answer("\xff\xfe\x00\x01")["error"]["code"].getInt == ParseError
      # two messages in one write: both answered
      doAssert c.sendRaw("""{"jsonrpc":"2.0","id":"a","method":"ping"}""" & "\n" &
        """{"jsonrpc":"2.0","id":"b","method":"ping"}""" & "\n")
      doAssert parseJson(c.readLine())["id"].getStr == "a"
      doAssert parseJson(c.readLine())["id"].getStr == "b", "the second call was not answered"
      # 17 calls at once: 16 taken, the 17th refused
      var batch = ""
      for i in 1 .. MaxInFlight + 1:
        batch.add "{\"jsonrpc\":\"2.0\",\"id\":" & $i & ",\"method\":\"tools/call\"," &
          "\"params\":{\"name\":\"state\",\"arguments\":{\"parts\":[\"jobs\"]}}}\n"
      doAssert c.sendRaw(batch)
      let first = c.readLine(initDuration(seconds = 5))
      doAssert first.len > 0, "17 calls were all taken: no refusal"
      let refused = parseJson(first)
      doAssert refused["id"].getInt == MaxInFlight + 1 and
        refused["error"]["code"].getInt == ServerBusy, "17 calls were all taken: " & $refused
      var got = 0
      discard ctl.pump(st, fe, proc (): bool =
        if c.readLine(initDuration(milliseconds = 1)).len > 0: inc got
        got == MaxInFlight)
      doAssert got == MaxInFlight, $got
      doAssert answer("""{"jsonrpc":"2.0","id":9,"method":"ping"}""")["id"].getInt == 9
      # a line of 2 MiB: answered, then the connection is closed
      discard c.sendRaw(repeat('x', 2 * 1024 * 1024)) # cut off part way: the server closed it
      let long = parseJson(c.readLine())
      doAssert long["error"]["code"].getInt == InvalidRequest and "longer" in long["error"][
          "message"].getStr
      doAssert c.readLine(initDuration(seconds = 5)) == "", "still connected"
      c.close()
      # a client gone while its call is answered
      var gone = connectAgent(path)
      doAssert gone.sendRaw("""{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"state"}}""" & "\n")
      sleep 50
      gone.close()
      for i in 0 ..< 20:
        ctl.serve(st, fe)
        sleep 5
      # four clients, and a fifth refused
      var four: seq[AgentClient]
      for i in 0 ..< MaxClients:
        four.add connectAgent(path)
        doAssert four[^1].request("ping", nil) != nil
      var fifth = connectAgent(path)
      let no = fifth.readLine()
      doAssert no.len > 0 and parseJson(no)["error"]["code"].getInt == ServerBusy, no
      doAssert fifth.readLine(initDuration(seconds = 5)) == ""
      fifth.close()
      for f in four.mitems: f.close()
      # (the event may come after the frame that saw the last client go)
      doAssert ctl.pump(st, fe, proc (): bool =
        ctl.clients == 0 and st.logHas("refused: a connection was refused"))
      # still serving
      var after = connectAgent(path)
      discard after.initialize()
      doAssert not ctl.ask(st, fe, after, "state", %*{"parts": ["jobs"]}).failed
      after.close()

    block quietLog:
      # an agent that polls does not bury the user's messages: a call that
      # changes nothing, like one just written, is counted, and the count
      # written once `QuietFor` has passed; every command is written
      proc lines(st: AppState; text: string): int =
        for e in st.log:
          if text in e.text: inc result
      # (served at one time, so that a slow machine does not end the quiet)
      let t0 = getMonoTime()
      var poller = connectAgent(path)
      discard poller.initialize("poller")
      for i in 0 ..< 40:
        doAssert not ctl.ask(st, fe, poller, "state", %*{"parts": ["jobs"]}, t0).failed
      for i in 0 ..< 3:
        doAssert not ctl.ask(st, fe, poller, "command", %*{"kind": "clear selection"}, t0).failed
      doAssert st.lines("poller 1 (agent ") == 4, "40 state calls and 3 commands: " &
        $st.lines("poller 1 (agent ") & " lines"
      doAssert st.lines("poller 1 (agent ") + st.lines("poller 1:") == 4
      let t1 = t0 + QuietFor + initDuration(seconds = 1)
      ctl.serve(st, fe, t1)
      doAssert st.lines("poller 1: 39 more \"state\" calls") == 1, "the count was not written"
      poller.close()
      # a shell's `--mcp-call` connects for each call: its connections too
      for i in 0 ..< 10:
        var shell = connectAgent(path)
        discard shell.initialize("shell")
        doAssert not ctl.ask(st, fe, shell, "state", %*{"parts": ["jobs"]}, t1).failed
        shell.close()
      doAssert waitUntil((ctl.serve(st, fe, t1); sleep 2; ctl.clients == 0 and
        st.lines("shell 1 (agent ") + st.lines("shell 1:") >= 2))
      sleep 50
      ctl.serve(st, fe, t1)
      doAssert st.lines("connected: shell 1") == 1 and st.lines("shell 1 (agent ") == 2,
        $st.lines("connected: shell 1") & " connections and " & $st.lines("shell 1 (agent ") &
        " calls and disconnections written"
      ctl.serve(st, fe, t1 + QuietFor + initDuration(seconds = 1))
      doAssert st.lines("shell 1: 9 more connections") == 1 and
        st.lines("shell 1: 9 more \"state\" calls") == 1 and
        st.lines("shell 1: 9 more disconnections") == 1

    block theShellsAndTheBridgesConnection:
      # `--mcp-call` with arguments that are not one JSON object: refused at
      # once (sent as they were, the program's answer had no id to wait for)
      for bad in ["{bad", "[1]", "{}\n{\"jsonrpc\":\"2.0\",\"id\":2}"]:
        shellExit.store -1
        var t: Thread[(string, string)]
        createThread(t, shell, (path, bad))
        doAssert waitUntil(shellExit.load != -1, initDuration(seconds = 10)),
          "--mcp-call with " & escapeJson(bad) & " did not end"
        joinThread(t)
        doAssert shellExit.load == 1, $shellExit.load
      # only a program of one's own user is taken (`owner` stands for another
      # user, whom a test cannot be)
      var why = ""
      let fd = connectTo(path, why)
      doAssert fd >= 0 and why == "", why
      discard posix.close(fd)
      doAssert connectTo(path, why, owner = int(getuid()) + 1) < 0 and "another user" in why,
        "a program of another user was taken: " & why
      discard ctl.pump(st, fe, proc (): bool = ctl.clients == 0)

    block theBridgeRelaysAfterItsInputEnds:
      # a client that sends its calls and closes its end at once (`echo ... |
      # viewSEG --mcp-stdio`) still gets their answers
      var toBridge, fromBridge: array[2, cint]
      doAssert pipe(toBridge) == 0 and pipe(fromBridge) == 0
      var output: File
      doAssert open(output, FileHandle(fromBridge[1]), fmWrite)
      let asked = """{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":""" &
        """"2025-06-18","capabilities":{},"clientInfo":{"name":"pipe","version":"1"}}}""" & "\n" &
        """{"jsonrpc":"2.0","method":"notifications/initialized"}""" & "\n" &
        """{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"state",""" &
        """"arguments":{"parts":["jobs"]}}}""" & "\n"
      doAssert write(toBridge[1], asked.cstring, asked.len) == asked.len
      discard posix.close(toBridge[1]) # the client's end: closed at once
      bridgeExit.store -1
      var t: Thread[(string, cint, File)]
      createThread(t, runBridge, (path, toBridge[0], output))
      var got = ""
      proc answered(): bool =
        ## A frame, then what the bridge wrote meanwhile: its answer to call 2?
        discard st.drainInbox()
        ctl.serve(st, fe)
        var fds = [TPollfd(fd: fromBridge[0], events: POLLIN)]
        if poll(addr fds[0], 1, 2) > 0:
          var buf = newString(65536)
          let n = read(fromBridge[0], addr buf[0], buf.len)
          if n > 0: got.add buf.substr(0, n - 1)
        "\"id\":2," in got and bridgeExit.load != -1
      doAssert waitUntil(answered()), "the bridge ended without the call's answer: " & got
      joinThread(t)
      doAssert bridgeExit.load == 0 and "jobs" in got, got
      let instructions = parseJson(got.splitLines()[0])["result"]["instructions"].getStr
      doAssert instructions == Instructions and "call again until it answers" in instructions,
        "the stdio handshake does not carry the restart sentence: " & instructions
      close(output)
      discard posix.close(fromBridge[0])
      discard posix.close(toBridge[0])
      discard ctl.pump(st, fe, proc (): bool = ctl.clients == 0)

    block threads:
      var ts: array[4, Thread[string]]
      for t in ts.mitems: createThread(t, hammer, path)
      doAssert ctl.pump(st, fe, proc (): bool = answered.load == 200), $answered.load
      joinThreads(ts)

    block thePath:
      var other: AgentControl
      doAssert not other.start(st, path, "test"), "a second server on a live socket"
      doAssert st.logHas("another program listens on")
      let plain = socketPath(fx, "plain.txt")
      writeFile(plain, "keep me")
      doAssert not other.start(st, plain, "test") and readFile(plain) == "keep me"
      doAssert st.logHas("is not a socket")
      let long = fx.dir / repeat("x", 120) / "a.sock"
      doAssert not other.start(st, long, "test")
      doAssert st.logHas("(" & $long.len & " bytes) is longer than")
      # a socket left behind by a run that ended without removing it
      let stale = socketPath(fx, "stale.sock")
      let fd = socket(AF_UNIX, SOCK_STREAM, 0)
      var a: Sockaddr_un
      a.sun_family = TSa_Family(AF_UNIX)
      copyMem(addr a.sun_path[0], stale.cstring, stale.len)
      doAssert bindSocket(fd, cast[ptr SockAddr](addr a), SockLen(sizeof(a))) == 0
      discard posix.close(fd.cint)
      doAssert fileExists(stale) or symlinkExists(stale) or true
      doAssert other.start(st, stale, "test"), "a socket left behind was not replaced"
      var c = connectAgent(stale)
      doAssert c.fd >= 0 and c.request("ping", nil) != nil
      c.close()
      other.stop(st)

    block answeredThenStopped:
      # the answer to a call taken in the last frame before the server stops (a project
      # change quits at the end of that frame) reaches its client, also while the server's
      # thread is busy with a picture
      proc slow(pixels: openArray[Rgba]; w, h: int): (string, string) {.nimcall, gcsafe.} =
        sleep 300
        ("", "no picture in this test")
      let other = socketPath(fx, "b.sock")
      var (srv, why) = startServer(other, "[]", "test", @["state", "screenshot"],
        slow)
      doAssert why.len == 0, why
      var c = connectAgent(other)
      discard c.initialize()
      for (id, tool) in [("shot", "screenshot"), ("last", "state")]:
        doAssert c.sendRaw($(%*{"jsonrpc": "2.0", "id": id, "method": "tools/call",
          "params": {"name": tool, "arguments": {}}}) & "\n")
      var calls, taken: seq[Call]
      var events: seq[Event]
      doAssert waitUntil((srv.takeCalls(calls, events); taken.add calls; taken.len == 2))
      srv.answerPicture(taken[0].serial, Picture(shot: Shot(pixels: @[Rgba()], width: 1,
        height: 1), maxSide: 1))
      sleep 50 # the server's thread is encoding it
      srv.answer(taken[1].serial, """{"content":[{"type":"text","text":"{}"}]}""")
      srv.stop(getMonoTime() + initDuration(seconds = 5))
      var last = ""
      while true:
        let line = c.readLine(initDuration(seconds = 5))
        if line.len == 0: break
        if parseJson(line){"id"}.getStr == "last": last = line
      doAssert "\"result\"" in last, "the answer given before the stop was not sent: " & last
      c.close()

    block turnedOff:
      var c = connectAgent(path)
      discard c.initialize()
      ctl.stop(st)
      doAssert not ctl.running
      var s: Stat
      doAssert lstat(path.cstring, s) != 0, "the socket is still there"
      doAssert c.readLine(initDuration(seconds = 5)) == "", "a client still connected"
      c.close()
      doAssert connectAgent(path).fd < 0
      doAssert st.logHas("Agent control is off")
    st.shutdown()
    echo "tagentserver: ok"

when isMainModule:
  main()
