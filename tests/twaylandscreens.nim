## Accept complete batches across reads and reject malformed output messages.
## Without the framing, field and object checks, the bad messages below are accepted.
## Every request goes through a compositor as strict as libwayland-server: with the
## manager numbered 5 and the second sync 4, "invalid arguments for wl_registry@2.0: new
## object 5 after 3". Closing the socket after the start's 100 ms fails `lateAnswer`.

import std/assertions
when defined(linux):
  import std/[importutils, monotimes, net, posix, strutils, times]
  import viewSEG/platform/waylandscreens {.all.}
  import utils/[fixtures, waylandwire]
  privateAccess(WaylandScreens)
  privateAccess(LogicalOutput)
  privateAccess(WaylandSocket)

  proc sizeEvent(id, w, h: uint32): string =
    event(id, 1, words(w, h))

  proc accept(c: var StrictCompositor; s: var WaylandScreens) =
    ## Hands the queued requests to the compositor.
    let refusal = c.refusal(s.outgoing)
    doAssert refusal.len == 0, refusal
    s.outgoing.setLen(0)

  proc known(c: var StrictCompositor): WaylandScreens =
    ## One output (objects 5 and 6) is bound, and the second sync (7) is not answered.
    c = initStrictCompositor()
    result.request(Display, 1, Registry)
    result.request(Display, 0, RegistrySync)
    c.accept(result)
    doAssert result.feed(c.offer(21, "wl_output", 4) &
      c.offer(22, "zxdg_output_manager_v1", 3) & event(3, 0, words(0)))
    c.accept(result)
    doAssert result.phase == binding and result.outputs.len == 1
    doAssert result.outputs[0].objectId == 5 and result.syncId == 7

  proc known(): WaylandScreens =
    var c: StrictCompositor
    result = known(c)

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

  proc listen(path: string): Socket =
    result = newSocket(net.AF_UNIX, net.SOCK_STREAM, net.IPPROTO_IP)
    result.bindUnix(path)
    result.listen()

  proc accepted(listener: Socket): Socket =
    let fd = posix.accept(listener.getFd(), nil, nil)
    doAssert fd != SocketHandle(-1), "the screens did not connect"
    result = newSocket(fd, net.AF_UNIX, net.SOCK_STREAM, net.IPPROTO_IP, buffered = false)

  proc waiting(client: Socket): string =
    ## The requests sent so far.
    var wait = TPollfd(fd: client.getFd().cint, events: POLLIN)
    doAssert posix.poll(addr wait, 1, 1000) == 1, "no request was sent"
    result = newString(MaxMessage)
    result.setLen(max(0, posix.recv(client.getFd(), addr result[0], result.len, 0)))

  proc silentSocket() =
    withFixtures fx:
      let path = fx.socketPath("silent")
      let listener = listen(path)
      defer: listener.close()
      let start = getMonoTime()
      var s: WaylandScreens
      s.open(path, "")
      doAssert (getMonoTime() - start).inMilliseconds < 1000,
        "starting on a silent compositor took too long"
      doAssert s.socket.opened and s.takeProblem().len == 0, "a silent start was given up"
      s.heard = getMonoTime() - initDuration(seconds = 9)
      s.poll()
      doAssert s.socket.opened, "a compositor silent for 9 s was given up"
      s.heard = getMonoTime() - initDuration(seconds = 10)
      s.poll()
      doAssert s.takeProblem() == "the compositor did not answer within 10 s",
        "a silent compositor did not time out"
      s.poll()
      doAssert not s.socket.opened and s.takeProblem().len == 0

  proc lateAnswer(sized: bool) =
    withFixtures fx:
      let path = fx.socketPath("late")
      let listener = listen(path)
      defer: listener.close()
      var s: WaylandScreens
      s.open(path, "")
      doAssert s.socket.opened and s.outputs.len == 0, "a late compositor was given up"
      let client = listener.accepted()
      defer: client.close()
      var c = initStrictCompositor()
      doAssert c.refusal(client.waiting()) == ""
      client.send(c.offer(21, "wl_output", 4) & c.offer(22, "zxdg_output_manager_v1", 3) &
        event(3, 0, words(0)))
      # The program itself was held up for longer than the limit.
      s.heard = getMonoTime() - initDuration(seconds = 11)
      s.poll()
      s.poll()
      doAssert s.phase == binding, "an answer that was waiting was given up"
      let refusal = c.refusal(client.waiting())
      doAssert refusal.len == 0, refusal
      client.send((if sized: sizeEvent(6, 1280, 720) & event(6, 2) else: "") &
        event(7, 0, words(0)))
      s.poll()
      if sized:
        doAssert s.phase == ready and s.outputs[0].size == (1280, 720),
          "the late answer was not taken"
        s.heard = getMonoTime() - initDuration(seconds = 11)
        s.poll()
        doAssert s.socket.opened, "a quiet desktop was taken for a silent compositor"
      else:
        doAssert s.takeProblem() == "the compositor did not provide a logical output size",
          "an output without a size was accepted"

  proc endedLate(last, reason: string) =
    ## The compositor sends `last` after the start's wait and closes.
    withFixtures fx:
      let path = fx.socketPath("ended")
      let listener = listen(path)
      defer: listener.close()
      var s: WaylandScreens
      s.open(path, "")
      let client = listener.accepted()
      discard client.waiting()
      client.send(last)
      client.close()
      s.poll()
      let problem = s.takeProblem()
      doAssert problem == reason, "the connection ended with: " & problem
      s.poll()
      doAssert not s.socket.opened and s.takeProblem().len == 0, "the end was told twice"

  proc strictness() =
    proc refused(request, reason: string) =
      var c = initStrictCompositor()
      discard c.offer(21, "wl_output", 4)
      doAssert c.refusal(event(1, 1, words(2))) == ""
      let refusal = c.refusal(request)
      doAssert refusal == reason, "expected \"" & reason & "\", got \"" & refusal & "\""
    proc bindOutput(version, id: uint32): string =
      event(2, 0, words(21) & wireString("wl_output") & words(version, id))
    refused(bindOutput(4, 3), "")
    refused(bindOutput(4, 4), "invalid arguments for wl_registry@2.0: new object 4 after 2")
    refused(bindOutput(4, 2), "invalid arguments for wl_registry@2.0: new object 2 after 2")
    refused(bindOutput(5, 3), "invalid version for global wl_output: have 4, wanted 5")
    refused(event(2, 1), "invalid method wl_registry@2.1")
    refused(event(9, 0), "invalid method @9.0")
    refused(event(2, 0, words(22) & wireString("wl_output") & words(4, 3)),
      "invalid global wl_output (22)")
    refused(event(1, 0, words(3)) & words(1, 4), "invalid request length")
    refused(event(1, 0, words(3, 0)), "invalid length of wl_display@1.0")
    refused(bindOutput(4, 3) & event(3, 0) & event(3, 0), "invalid method @3.0")

  proc malformedSocket() =
    var pair: array[2, cint]
    doAssert socketpair(posix.AF_UNIX, posix.SOCK_STREAM, 0, pair) == 0
    let peer = SocketHandle(pair[1])
    defer: discard posix.close(peer)
    var s = known()
    s.socket = WaylandSocket(fd: SocketHandle(pair[0]), opened: true)
    let bytes = sizeEvent(6, 0, 720)
    doAssert posix.send(peer, cstring(bytes), bytes.len, MSG_NOSIGNAL) == bytes.len
    s.poll()
    doAssert s.takeProblem() == "the compositor did not provide valid Wayland output data",
      "a malformed socket was kept open without a diagnostic"
    doAssert s.outputs.len == 0 and not s.socket.opened
    doAssert s.takeProblem().len == 0

  proc check() =
    block split:
      var s = known()
      let wire = event(6, 3, wireString("DP-1")) & sizeEvent(6, 1600, 900) & event(6, 2)
      for i in 0..<wire.high:
        doAssert s.feed(wire.toOpenArray(i, i)), "a split message was rejected"
        doAssert s.outputs[0].size == (0, 0), "logical size became visible before done"
      doAssert s.feed(wire.toOpenArray(wire.high, wire.high))
      doAssert s.outputs[0].size == (1600, 900) and s.outputs[0].name == "DP-1",
        "the split batch did not become visible"
      doAssert s.feed(event(7, 0, words(0))) and s.phase == ready
      doAssert not s.feed(event(7, 0, words(0))), "the second sync was answered twice"
      for bad in [event(7, 1, words(0)), event(7, 0)]:
        s = known()
        doAssert not s.feed(wire & bad), "a malformed end of the second sync was accepted"
      s = known()
      doAssert s.feed(wire & event(7, 0, words(0)) & sizeEvent(6, 1280, 720))
      doAssert s.outputs[0].size == (1600, 900), "an incomplete change escaped"
      doAssert s.feed(event(6, 2)) and s.outputs[0].size == (1280, 720)

    block hotplug:
      var c: StrictCompositor
      var s = known(c)
      doAssert s.feed(event(5, 4, wireString("DP-1")) &
        sizeEvent(6, 2560, 1440) & event(6, 2) & event(7, 0, words(0)))
      doAssert s.feed(c.offer(31, "wl_output", 4)) and s.outputs.len == 2
      c.accept(s)
      doAssert s.feed(event(9, 3, wireString("DP-2")) & sizeEvent(9, 1280, 720) & event(9, 2))
      doAssert name(s.outputs[0]) == "DP-1", "the wl_output connector name was lost"
      doAssert s.outputs[1].size == (1280, 720) and s.outputs[1].name == "DP-2"
      doAssert s.feed(event(2, 1, words(21)) & sizeEvent(6, 640, 360))
      doAssert s.outputs.len == 1 and s.outputs[0].name == "DP-2", "removed output survived"
      c.accept(s)
      doAssert s.feed(event(1, 1, words(6)) & event(1, 1, words(5)))
      doAssert s.feed(c.offer(21, "wl_output", 4)) and s.outputs[1].objectId == 10
      c.accept(s)
      doAssert s.feed(event(11, 3, wireString("DP-1")) & sizeEvent(11, 1280, 720) &
        event(11, 2))
      doAssert s.outputs[1].name == "DP-1" and s.outputs[1].size == (1280, 720)

    block addedWhileBinding:
      var c: StrictCompositor
      var s = known(c)
      doAssert s.feed(c.offer(31, "wl_output", 4) & sizeEvent(6, 1280, 720) & event(6, 2))
      c.accept(s)
      doAssert s.feed(event(7, 0, words(0))) and s.phase == ready,
        "an output announced after the second sync was expected to have a size"

    block malformed:
      rejects(words(6, 4'u32 shl 16), "undersized frame accepted")
      rejects(words(6, 4100'u32 shl 16), "oversized frame accepted")
      rejects(words(6, 9'u32 shl 16), "unaligned frame accepted")
      rejects(event(6, 1, words(1)), "short logical size accepted")
      rejects(sizeEvent(6, 0, 720), "zero logical side accepted")
      rejects(sizeEvent(6, 640, high(uint32)), "negative logical side accepted")
      rejects(event(6, 3, words(high(uint32), 0)), "oversized string accepted")
      rejects(event(6, 3, words(0, 0)), "null output name accepted")
      rejects(event(6, 3, words(4) & "DP-1"), "unterminated name accepted")
      rejects(event(6, 3, words(4) & "D\0P\0"), "embedded NUL accepted")
      rejects(event(2, 0, words(31) & wireString("wl_output")), "short global accepted")
      rejects(event(2, 1), "short global_remove accepted")
      rejects(global(21, "wl_output", 4), "duplicate output accepted")
      rejects(event(40, 2), "unknown object accepted")
      rejects(event(3, 0, words(0)), "a second end of the registry's list accepted")
      rejects(event(1, 0), "empty display error accepted")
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

    strictness()
    badSocketPaths()
    silentSocket()
    lateAnswer(sized = true)
    lateAnswer(sized = false)
    endedLate("", "the Wayland socket closed")
    endedLate(event(1, 0, words(2, 1) & wireString("invalid arguments for wl_registry@2.bind")),
      "the compositor reported an error: invalid arguments for wl_registry@2.bind")
    endedLate(event(1, 0, words(2, 1) & wireString("a\nb\xff" & repeat('x', 300))),
      "the compositor reported an error: a?b?" & repeat('x', 196))
    endedLate(event(1, 0, words(2, 1) & wireString("")),
      "the compositor did not provide valid Wayland output data")
    endedLate(event(1, 0, words(2, 1) & wireString("cut") & words(0)),
      "the compositor did not provide valid Wayland output data")
    malformedSocket()

proc main*() =
  when defined(linux):
    check()

when isMainModule:
  main()
