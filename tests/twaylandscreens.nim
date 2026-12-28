## Accept complete batches across reads and reject malformed output messages.
## Without the framing, field and object checks, the bad messages below are accepted.

import std/assertions
when defined(linux):
  import std/[importutils, monotimes, net, posix, times]
  import viewSEG/platform/waylandscreens {.all.}
  import utils/[fixtures, waylandwire]
  privateAccess(WaylandScreens)
  privateAccess(LogicalOutput)
  privateAccess(WaylandSocket)

  proc sizeEvent(id, w, h: uint32): string =
    event(id, 1, words(w, h))

  proc known(): WaylandScreens =
    doAssert result.feed(global(21, "wl_output", 4) &
      global(22, "zxdg_output_manager_v1", 3) & event(3, 0, words(0)))
    doAssert result.phase == binding and result.outputs.len == 1
    doAssert result.outputs[0].objectId == 6

  proc rejects(data, reason: string) =
    var s = known()
    doAssert not s.feed(data), reason

  proc badSocketPaths() =
    withFixtures fx:
      var s: WaylandScreens
      s.open("wayland-missing", fx.socketDir())
      doAssert s.takeProblem() == "the Wayland socket could not be opened",
        "a missing socket did not report why"
      doAssert s.takeProblem().len == 0, "the missing socket explained itself twice"
      s.poll()
      doAssert s.takeProblem().len == 0, "the missing socket was polled again"

  proc silentSocket() =
    withFixtures fx:
      let path = fx.socketPath("silent")
      let listener = newSocket(net.AF_UNIX, net.SOCK_STREAM, net.IPPROTO_IP)
      defer: listener.close()
      listener.bindUnix(path)
      listener.listen()
      let start = getMonoTime()
      var s: WaylandScreens
      s.open(path, "")
      doAssert s.takeProblem() == "the compositor did not answer within 100 ms",
        "a silent compositor did not time out"
      doAssert (getMonoTime() - start).inMilliseconds < 1000,
        "starting on a silent compositor took too long"
      doAssert s.outputs.len == 0 and s.takeProblem().len == 0

  proc malformedSocket() =
    var pair: array[2, cint]
    doAssert socketpair(posix.AF_UNIX, posix.SOCK_STREAM, 0, pair) == 0
    let peer = SocketHandle(pair[1])
    defer: discard posix.close(peer)
    var s = known()
    s.socket = WaylandSocket(fd: SocketHandle(pair[0]), opened: true)
    let bytes = sizeEvent(7, 0, 720)
    doAssert posix.send(peer, cstring(bytes), bytes.len, MSG_NOSIGNAL) == bytes.len
    s.poll()
    doAssert s.takeProblem() == "the compositor did not provide valid Wayland output data",
      "a malformed socket was kept open without a diagnostic"
    doAssert s.outputs.len == 0 and not s.socket.opened
    doAssert s.takeProblem().len == 0

  proc check() =
    block split:
      var s = known()
      let wire = event(7, 3, wireString("DP-1")) & sizeEvent(7, 1600, 900) & event(7, 2)
      for i in 0..<wire.high:
        doAssert s.feed(wire.toOpenArray(i, i)), "a split message was rejected"
        doAssert s.outputs[0].size == (0, 0), "logical size became visible before done"
      doAssert s.feed(wire.toOpenArray(wire.high, wire.high))
      doAssert s.outputs[0].size == (1600, 900) and s.outputs[0].name == "DP-1",
        "the split batch did not become visible"
      doAssert s.feed(event(4, 0, words(0))) and s.phase == ready
      doAssert s.feed(sizeEvent(7, 1280, 720))
      doAssert s.outputs[0].size == (1600, 900), "an incomplete change escaped"
      doAssert s.feed(event(7, 2)) and s.outputs[0].size == (1280, 720)

    block hotplug:
      var s = known()
      doAssert s.feed(event(4, 0, words(0)))
      doAssert s.feed(global(31, "wl_output", 4)) and s.outputs.len == 2
      doAssert s.feed(event(6, 4, wireString("DP-1")) &
        sizeEvent(7, 2560, 1440) & event(7, 2) &
        event(9, 3, wireString("DP-2")) & sizeEvent(9, 1280, 720) & event(9, 2))
      doAssert name(s.outputs[0]) == "DP-1", "the wl_output connector name was lost"
      doAssert s.outputs[1].size == (1280, 720) and s.outputs[1].name == "DP-2"
      doAssert s.feed(event(2, 1, words(21)) & sizeEvent(7, 640, 360))
      doAssert s.outputs.len == 1 and s.outputs[0].name == "DP-2", "removed output survived"
      doAssert s.feed(global(21, "wl_output", 4)) and s.outputs[1].objectId == 10
      doAssert s.feed(event(11, 3, wireString("DP-1")) & sizeEvent(11, 1280, 720) &
        event(11, 2))
      doAssert s.outputs[1].name == "DP-1" and s.outputs[1].size == (1280, 720)

    block malformed:
      rejects(words(7, 4'u32 shl 16), "undersized frame accepted")
      rejects(words(7, 4100'u32 shl 16), "oversized frame accepted")
      rejects(words(7, 9'u32 shl 16), "unaligned frame accepted")
      rejects(event(7, 1, words(1)), "short logical size accepted")
      rejects(sizeEvent(7, 0, 720), "zero logical side accepted")
      rejects(sizeEvent(7, 640, high(uint32)), "negative logical side accepted")
      rejects(event(7, 3, words(high(uint32), 0)), "oversized string accepted")
      rejects(event(7, 3, words(0, 0)), "null output name accepted")
      rejects(event(7, 3, words(4) & "DP-1"), "unterminated name accepted")
      rejects(event(7, 3, words(4) & "D\0P\0"), "embedded NUL accepted")
      rejects(event(2, 0, words(31) & wireString("wl_output")), "short global accepted")
      rejects(event(2, 1), "short global_remove accepted")
      rejects(global(21, "wl_output", 4), "duplicate output accepted")
      rejects(event(40, 2), "unknown object accepted")
      rejects(event(1, 0, words(7, 0) & wireString("protocol error")),
        "display error accepted")

    block bounds:
      var s = known()
      for i in 1'u32..63'u32:
        doAssert s.feed(global(100 + i, "wl_output", 4)), "a usable output was rejected"
      doAssert not s.feed(global(164, "wl_output", 4)), "output count limit was ignored"
      s = known()
      s.nextId = 0xff000000'u32 - 1
      doAssert not s.feed(global(31, "wl_output", 4)), "server object ID allocated"
      s = known()
      s.outgoing.setLen(MaxPending)
      doAssert not s.feed(global(31, "wl_output", 4)), "pending request limit was ignored"

    block noManager:
      var s: WaylandScreens
      doAssert s.feed(global(21, "wl_output", 4) &
        global(22, "zxdg_output_manager_v1", 1))
      doAssert not s.feed(event(3, 0, words(0))), "handshake continued without xdg-output v2"

    badSocketPaths()
    silentSocket()
    malformedSocket()

proc main*() =
  when defined(linux):
    check()

when isMainModule:
  main()
