## Runs alone: counts idle frames over two seconds.
## Each stimulus enters a separate idle wait after one empty slice. No
## further slice may precede its first visible response. The shortcut and
## the remote command take effect after rendering, so the next draw shows
## them. A held job makes the progress bar observable even on a slow frame.
##
## Ignoring the wake check slept past the worker note. Counting frames during
## platform window creation failed with 74 frames in the detached case.

import std/[assertions, monotimes, options, os, strutils, times]
import sdl3_nim
import viewSEG/core/[geometry, inbox, jobs, log]
import viewSEG/core/state {.all.}
import viewSEG/remote/control
import viewSEG/ui/imgui/[app, shell, siminput]
import viewSEG/ui/imgui/framepace {.all.}
import utils/[fixtures, waiting]
when not defined(windows):
  import utils/agentclient

var finish: Gate

proc pacingJob(ctx: JobContext) {.gcsafe.} =
  discard ctx.progress(1, 2)
  finish.waitAt(ctx)

proc blocks(text: string): seq[string] =
  var cur = ""
  for line in text.splitLines:
    if line.startsWith("[") and cur.len > 0:
      result.add cur
      cur = ""
    if line.len > 0: cur.add line & "\n"
  if cur.len > 0: result.add cur

proc rearranged(text: string; floating: openArray[(string, Rect)]): string =
  for b in text.blocks:
    var kept = true
    for (id, _) in floating:
      if b.startsWith("[Window][" & id & "]"): kept = false
    if kept: result.add b & "\n"
  for (id, r) in floating:
    result.add "[Window][" & id & "]\nPos=" & $int(r.pos.x) & "," & $int(r.pos.y) &
      "\nSize=" & $int(r.size.x) & "," & $int(r.size.y) & "\nCollapsed=0\n\n"

const Detached = ["files", "map", "jobs", "Messages"]

proc detach(f: FrameInfo) =
  let x = f.mainWindowRect.size.x + 25
  var floating: seq[(string, Rect)] = @[]
  for i, id in Detached:
    floating.add (id, Rect(pos: vec2(x, 12'f32 + 231 * i.float32), size: vec2(290, 212)))
  f.arrangeWindows(rearranged(f.layoutText(), floating))

proc lineShown(f: FrameInfo; text: string): bool =
  for name in f.markNames("messages.line "):
    if text in name: return true
  result = false

type Step = enum
  sMain, sApart, sNote, sAfterNote, sJob, sEnd, sTray, sDialog, sSystem, sWatch, sCommand,
  sNord, sKey, sList, sOff, sDone

proc main*() =
  withFixtures fx:
    let folder = fx.dir / "records"
    createDir(folder)
    copyFile(fx.surveySegy(), folder / "one.sgy")
    let fresh = fx.twoSetSegd()
    let socket = fx.dir / "s" # leave room for a long temporary directory
    var
      step = sMain
      since = getMonoTime()
      firstIdle = none(MonoTime)
      probes, frames, dialogs: int
      injected = false
      job: JobId
      light: bool
    finish.close()
    defer: finish.open()

    when not defined(windows):
      var client = AgentClient(fd: -1)
      defer: client.close()

    proc advance() =
      step = succ(step)
      since = getMonoTime()
      injected = false
      firstIdle = none(MonoTime)
      frames = 0

    proc idle(core: var AppState; agent: AgentControl; window: ptr SDL_Window) =
      inc probes
      doAssert not injected, "slept past " & $step
      doAssert step notin {sAfterNote, sEnd, sList, sNord, sOff}, "wait before " & $step
      if probes != 2 or step in {sMain, sApart}: return
      injected = true
      case step
      of sNote: core.mailbox.post(inbox.Msg(job: NoJob, kind: mkLog, entry: LogEntry(time: getTime(),
        severity: sevInfo, source: "note", text: "idle worker note")))
      of sJob:
        job = core.jobs.submit(JobSpec(title: "Idle progress", lane: jlBackground), pacingJob)
        doAssert waitUntil(core.jobs.info(job).get.progress.done == 1), "no job progress"
      of sTray: postShellEvent ShellEvent(kind: seTray, action: taOpenFile)
      of sDialog:
        postShellEvent ShellEvent(kind: seDialogFailed, dialog: dkOpenFile, error: "idle answer")
      of sSystem:
        postShellEvent ShellEvent(kind: seThemeChanged, theme: (if light: stDark else: stLight))
      of sWatch:
        copyFile(fresh, folder / "new.sgd")
        doAssert waitUntil(core.mailWaiting), "watch did not post"
      of sCommand:
        when not defined(windows):
          doAssert agent.running, "no listener at " & socket
          client = connectAgent(socket)
          doAssert client.fd >= 0 and client.initialize() != nil
          let request = "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/call\"," &
            "\"params\":{\"name\":\"command\",\"arguments\":{\"kind\":\"theme\",\"theme\":\"nord\"}}}\n"
          doAssert client.sendRaw(request) and waitUntil(agent.callsWaiting)
      of sKey:
        var sim: SimInput
        sim.pressKey(window, skF1, true)
        sim.pressKey(window, skF1, false)
        sim.deliverInput()
      else: doAssert false, $step

    proc onFrame(f: FrameInfo) =
      let now = getMonoTime()
      doAssert now - since < Patience, "no response for " & $step
      let waited = probes >= 2
      probes = 0
      case step
      of sMain, sApart:
        if step == sApart and firstIdle.isNone:
          for id in Detached:
            let place = f.windowPlace(id)
            if not place.apart or not place.inSight: return
          # The platform creates and shows the windows after the hook.
          inc frames
          if frames <= 3: return
        if waited and firstIdle.isNone:
          firstIdle = some(now)
          frames = 0
        elif firstIdle.isSome:
          inc frames
          if now - firstIdle.get >= initDuration(seconds = 2):
            doAssert frames in 1..18, $step & " idle frames " & $frames
            if step == sMain:
              f.detach()
            else:
              for id in Detached:
                let place = f.windowPlace(id)
                doAssert place.apart and place.inSight, id & " not detached"
            advance()
      of sAfterNote:
        doAssert f.lineShown("idle worker note")
        advance()
      of sJob:
        if injected:
          doAssert f.core.jobs.info(job).get.progress.done == 1
          doAssert f.markOf("status.progress").size.x > 0, "progress missing on first draw"
          finish.open()
          doAssert waitUntil(f.core.jobs.info(job).get.state == jsDone)
          advance()
      of sEnd:
        doAssert f.markOf("status.progress").size.x == 0, "finished job still drawn"
        advance()
      of sNord:
        doAssert f.theme.name == "Nord", "first draw after command used " & f.theme.name
        advance()
      of sList:
        doAssert f.markOf("shortcuts").size.x > 0, "first draw after F1 missed shortcuts"
        f.apply Command(kind: ckIdleDraw, idleDraw: false)
        f.pressKey(skEscape, true)
        f.pressKey(skEscape, false)
        advance()
      of sOff:
        inc frames
        if frames >= 3 and now - since >= initDuration(seconds = 1):
          doAssert not f.core.settings.idleDraw
          advance()
          f.stop()
      else:
        if injected:
          case step
          of sNote: doAssert f.lineShown("idle worker note"), "note missing on first draw"
          of sTray: doAssert dialogs == 1, "tray did not ask for a file"
          of sDialog:
            doAssert f.lineShown("idle answer"), "dialog missing on first draw"
            light = f.theme.mode == tmLight
          of sSystem: doAssert (f.theme.mode == tmLight) != light, "system theme missed"
          of sWatch: doAssert f.markOf("files.mark new.sgd").size.x > 0, "new file missing"
          of sCommand: doAssert f.core.settings.theme == "nord", "command not applied"
          of sKey: discard # the menu action runs after this frame
          else: doAssert false, $step
          advance()
          when defined(windows):
            if step == sCommand: step = sKey # no local socket server

    onIdleProbe = idle
    defer: onIdleProbe = nil
    var opts = RunOptions(openPaths: @[folder], windowSize: (1200, 900), onFrame: onFrame,
      keepPace: true, agentSocket: socket, indexCacheDir: some(fx.dir / "cache"),
      userThemeDir: some(fx.dir / "themes"))
    when not defined(windows):
      opts.agent = true
      opts.agentLevel = some(alChange)
    opts.dialogs = proc (kind: DialogKind; location: string): seq[string] =
      doAssert kind == dkOpenFile
      inc dialogs
      result = @[]
    doAssert run(opts) == 0
    doAssert step == sDone, "stopped at " & $step

when isMainModule:
  main()
