## Reads compositor output names and logical sizes over a private Wayland connection.

when defined(linux):
  import std/[monotimes, posix, strutils, times]

  {.push raises: [].}

  const
    Display = 1'u32
    Registry = 2'u32
    RegistrySync = 3'u32
    # The server refuses a new object whose number is not the next one, so these
    # follow the order of the requests. The second sync comes after the outputs.
    OutputManager = 4'u32
    FirstOutput = 5'u32
    MaxOutputs = 64
    MaxMessage = 4096
    MaxPending = 16384
    MaxErrorText = 200
    StartWaitMs = 100
    SilenceSeconds = 10

  type
    OutputPhase = enum
      listing, binding, ready

    LogicalOutput* = object
      ## A Wayland output with its last complete logical size, in points.
      globalId, objectId: uint32
      name, connector: string
      size, pendingSize: (int, int)

    WaylandSocket = object
      fd: SocketHandle
      opened: bool

    WaylandScreens* = object
      ## A nonblocking read-only subscription to the compositor's outputs.
      socket: WaylandSocket
      phase: OutputPhase
      outputs: seq[LogicalOutput]
      manager: uint32
      nextId, syncId: uint32
      heard: MonoTime
      incoming, outgoing, problem: string

  proc `=destroy`(socket: WaylandSocket) =
    if socket.opened:
      discard posix.close(socket.fd)

  proc `=wasMoved`(socket: var WaylandSocket) =
    socket.opened = false

  proc `=copy`(dst: var WaylandSocket; src: WaylandSocket) {.error.}
  proc `=dup`(src: WaylandSocket): WaylandSocket {.error.}

  func name*(output: LogicalOutput): string =
    ## The xdg-output name, with wl_output's connector name as a fallback.
    if output.name.len > 0: output.name else: output.connector

  func size*(output: LogicalOutput): (int, int) {.inline.} =
    ## The most recent completed width and height in points, or (0, 0).
    output.size

  func outputs*(screens: WaylandScreens): lent seq[LogicalOutput] {.inline.} =
    ## The outputs announced on this connection. A removed output is dropped.
    screens.outputs

  proc takeProblem*(screens: var WaylandScreens): string =
    ## Consumes the reason the connection stopped, or returns an empty string.
    result = move(screens.problem)

  proc fail(s: var WaylandScreens; reason: string) =
    s.socket = WaylandSocket()
    s.incoming.setLen(0)
    s.outgoing.setLen(0)
    s.outputs.setLen(0)
    s.problem = reason

  func word(data: openArray[char]; at: int): uint32 =
    # Wayland uses the host's byte order, including on big-endian clients.
    copyMem(addr result, addr data[at], 4)

  func readString(data: openArray[char]; at: int; text: var string): int =
    ## Returns the offset after the padded wire string, or zero for malformed input.
    result = 0
    if data.len - at >= 4:
      let size = word(data, at)
      let start = at + 4
      if size > 0 and size <= (data.len - start).uint32:
        let length = size.int
        let after = start + ((length + 3) and not 3)
        if after <= data.len and data[start + length - 1] == '\0':
          text = newString(length - 1)
          result = after
          for i in 0..<text.len:
            if data[start + i] == '\0':
              return 0
            text[i] = data[start + i]

  proc addWord(data: var string; value: uint32) =
    let at = data.len
    data.setLen(at + 4)
    copyMem(addr data[at], addr value, 4)

  proc header(data: var string; id, opcode, size: uint32) =
    data.addWord(id)
    data.addWord(size shl 16 or opcode)

  proc request(s: var WaylandScreens; id, opcode: uint32; args: varargs[uint32]) =
    s.outgoing.header(id, opcode, (8 + 4 * args.len).uint32)
    for arg in args:
      s.outgoing.addWord(arg)

  proc bindGlobal(s: var WaylandScreens; kind: string; globalId, version, id: uint32) =
    let n = (kind.len + 4) and not 3
    s.outgoing.header(Registry, 0, (24 + n).uint32)
    s.outgoing.addWord(globalId)
    s.outgoing.addWord((kind.len + 1).uint32)
    s.outgoing.add(kind)
    s.outgoing.setLen(s.outgoing.len + n - kind.len)
    s.outgoing.addWord(version)
    s.outgoing.addWord(id)

  proc bindOutput(s: var WaylandScreens; i: int): bool =
    # Client IDs must stay below the object ID range reserved for the server.
    result = s.nextId < 0xff000000'u32 - 1
    if result:
      let id = s.nextId
      s.nextId += 2
      s.outputs[i].objectId = id
      s.bindGlobal("wl_output", s.outputs[i].globalId, 4, id)
      s.request(OutputManager, 1, id + 1, id)

  proc registryEvent(s: var WaylandScreens; op: uint32; data: openArray[char]): bool =
    result = false
    case op
    of 0: # global(name, interface, version)
      if data.len >= 12:
        let id = word(data, 0)
        var kind = ""
        let after = readString(data, 4, kind)
        if after == data.len - 4:
          let version = word(data, after)
          if kind == "wl_output" and version >= 4:
            if s.outputs.len < MaxOutputs:
              for output in s.outputs:
                if output.globalId == id:
                  return false
              s.outputs.add LogicalOutput(globalId: id)
              result = s.phase == listing or s.bindOutput(s.outputs.high)
          else:
            if kind == "zxdg_output_manager_v1" and version >= 2 and s.manager == 0:
              s.manager = id
            result = true
    of 1: # global_remove(name)
      if data.len == 4:
        let id = word(data, 0)
        result = id != s.manager
        for i, output in s.outputs:
          if output.globalId == id:
            if output.objectId != 0:
              s.request(output.objectId + 1, 0) # zxdg_output_v1.destroy
              s.request(output.objectId, 0) # wl_output.release
            s.outputs.delete(i)
            break
    else: discard

  proc outputEvent(output: var LogicalOutput; logical: bool; op: uint32;
      data: openArray[char]): bool =
    result = false
    var text = ""
    if logical:
      case op
      of 0: result = data.len == 8 # logical_position
      of 1: # logical_size
        if data.len == 8:
          let w = cast[int32](word(data, 0))
          let h = cast[int32](word(data, 4))
          result = w > 0 and h > 0
          if result:
            output.pendingSize = (w.int, h.int)
      of 2: # done
        result = data.len == 0
        if result:
          output.size = output.pendingSize
      of 3, 4: # name, description
        result = data.len >= 8 and readString(data, 0, text) == data.len
        if result and op == 3:
          output.name = move(text)
      else: discard
    else:
      case op
      of 0: # geometry: x, y, physical size, subpixel, make, model, transform
        if data.len >= 40:
          let after = readString(data, 20, text)
          if after != 0:
            result = readString(data, after, text) == data.len - 4
      of 1: result = data.len == 16 # mode
      of 2: result = data.len == 0 # done
      of 3: result = data.len == 4 # scale
      of 4, 5: # name, description
        result = data.len >= 8 and readString(data, 0, text) == data.len
        if result and op == 4:
          output.connector = move(text)
      else: discard

  proc displayError(s: var WaylandScreens; data: openArray[char]) =
    ## Keeps the text of wl_display.error(object, code, message) as the problem.
    var text = ""
    if readString(data, 8, text) == data.len and text.len > 0:
      text.setLen(min(text.len, MaxErrorText))
      for c in text.mitems:
        if c notin ' '..'~':
          c = '?'
      s.problem = "the compositor reported an error: " & text

  proc finishExchange(s: var WaylandScreens): bool =
    result = true
    s.phase = ready
    for output in s.outputs:
      # The round trip only covers outputs bound before we requested it.
      if output.objectId < s.syncId and output.size == (0, 0):
        s.problem = "the compositor did not provide a logical output size"
        result = false

  proc dispatch(s: var WaylandScreens; id, op: uint32; data: openArray[char]): bool =
    result = false
    case id
    of Display:
      if op == 0:
        s.displayError(data)
      else:
        result = op == 1 and data.len == 4 # delete_id
    of Registry:
      result = s.registryEvent(op, data)
    of RegistrySync:
      if op == 0 and data.len == 4 and s.phase == listing and s.manager != 0:
        s.phase = binding
        s.nextId = FirstOutput
        # v2 sends xdg_output.done even when the compositor supports v3.
        s.bindGlobal("zxdg_output_manager_v1", s.manager, 2, OutputManager)
        result = true
        for i in 0..<s.outputs.len:
          if not s.bindOutput(i):
            return false
        s.syncId = s.nextId
        inc s.nextId
        s.request(Display, 0, s.syncId)
    else:
      if id == s.syncId:
        if op == 0 and data.len == 4 and s.phase == binding:
          result = s.finishExchange()
      else:
        for output in s.outputs.mitems:
          if output.objectId != 0 and id in output.objectId..output.objectId + 1:
            return output.outputEvent(id != output.objectId, op, data)
        # Events already in flight can arrive after registry.global_remove.
        result = id in FirstOutput..<s.nextId

  proc feed(s: var WaylandScreens; bytes: openArray[char]): bool =
    let start = s.incoming.len
    s.incoming.setLen(start + bytes.len)
    if bytes.len > 0:
      copyMem(addr s.incoming[start], addr bytes[0], bytes.len)
    var at = 0
    result = true
    while s.incoming.len - at >= 8:
      let code = word(s.incoming, at + 4)
      let size = int(code shr 16)
      if size < 8 or size > MaxMessage or size mod 4 != 0:
        return false
      if size > s.incoming.len - at:
        break
      if not s.dispatch(word(s.incoming, at), code and 0xffff,
          s.incoming.toOpenArray(at + 8, at + size - 1)):
        return false
      at += size
    if at > 0:
      s.incoming.delete(0..<at)
    result = s.outgoing.len <= MaxPending

  proc retryable(): bool =
    errno in [EAGAIN, EINTR]

  proc poll*(s: var WaylandScreens) =
    ## Receives one bounded batch and sends queued requests without waiting. Ends the
    ## connection when the compositor falls silent for 10 s before `open`'s round trips
    ## are complete.
    let fd = s.socket.fd
    if s.socket.opened:
      var buf {.noinit.}: array[MaxMessage, char]
      let n = recv(fd, addr buf[0], buf.len, 0)
      if n == 0:
        s.fail("the Wayland socket closed")
      elif n < 0:
        if not retryable():
          s.fail("the Wayland socket could not be read")
        elif s.phase != ready and (getMonoTime() - s.heard).inSeconds >= SilenceSeconds:
          s.fail("the compositor did not answer within " & $SilenceSeconds & " s")
      else:
        # Counted from the last answer: the program's own pause is not the compositor's.
        s.heard = getMonoTime()
        if not s.feed(buf.toOpenArray(0, n - 1)):
          s.fail(if s.problem.len > 0: move(s.problem)
                 else: "the compositor did not provide valid Wayland output data")

      if s.outgoing.len > 0:
        let n = send(fd, addr s.outgoing[0], s.outgoing.len, MSG_NOSIGNAL)
        if n > 0:
          s.outgoing.delete(0..<n)
        elif n < 0:
          if not retryable():
            s.fail("Wayland output information could not be requested")

  proc open*(s: var WaylandScreens; name, runtime: string) =
    ## Opens the named Unix socket and waits up to 100 ms for its first round trips.
    ## `poll` completes them when the compositor answers later.
    ## Relative socket names are resolved in the Wayland runtime directory.
    let path = if name.startsWith('/'): name
               elif runtime.startsWith('/'): runtime & "/" & name
               else: ""
    var address = Sockaddr_un(sun_family: AF_UNIX.TSa_Family)
    if path.len == 0 or path.len >= address.sun_path.len:
      s.fail("the Wayland socket path is unavailable")
    else:
      copyMem(addr address.sun_path[0], cstring(path), path.len)
      let fd = socket(AF_UNIX, SOCK_STREAM or SOCK_CLOEXEC, 0)
      if fd != SocketHandle(-1):
        s.socket = WaylandSocket(fd: fd, opened: true)
      if fd == SocketHandle(-1) or fcntl(fd, F_SETFL, O_NONBLOCK) < 0 or
          connect(fd, cast[ptr SockAddr](addr address), sizeof(address).SockLen) < 0:
        s.fail("the Wayland socket could not be opened")
      else:
        s.request(Display, 1, Registry)
        s.request(Display, 0, RegistrySync)
        s.heard = getMonoTime()
        let deadline = s.heard + initDuration(milliseconds = StartWaitMs)
        var remaining = StartWaitMs.int64
        while remaining > 0 and s.problem.len == 0 and s.phase != ready:
          let events = POLLIN or (if s.outgoing.len > 0: POLLOUT else: 0.cshort)
          var wait = TPollfd(fd: fd.cint, events: events)
          if posix.poll(addr wait, 1, remaining.cint) > 0:
            s.poll()
          remaining = (deadline - getMonoTime()).inMilliseconds

  {.pop.}
