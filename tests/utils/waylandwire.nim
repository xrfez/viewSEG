## Native-endian wire messages for a private compositor fixture, and the checks
## libwayland-server makes on a client's requests.

func word*(data: string; at: int): uint32 =
  copyMem(addr result, addr data[at], 4)

proc addWord(data: var string; value: uint32) =
  let at = data.len
  data.setLen(at + 4)
  copyMem(addr data[at], addr value, 4)

proc words*(values: varargs[uint32]): string =
  for value in values:
    result.addWord(value)

proc wireString*(value: string): string =
  let size = value.len + 1
  result = words(size.uint32) & value
  result.setLen(4 + ((size + 3) and not 3))

proc event*(id, opcode: uint32; payload = ""): string =
  words(id, (8 + payload.len).uint32 shl 16 or opcode) & payload

proc global*(id: uint32; kind: string; version: uint32): string =
  event(2, 0, words(id) & wireString(kind) & words(version))

type
  Global = object
    id, version: uint32
    kind: string

  StrictCompositor* = object
    ## The globals offered to one client and the objects it has made.
    globals: seq[Global]
    objects: seq[string] # the interface of object number i + 1, "" once destroyed

func initStrictCompositor*(): StrictCompositor =
  ## A new client has the display and nothing else.
  StrictCompositor(objects: @["wl_display"])

proc offer*(c: var StrictCompositor; id: uint32; kind: string; version: uint32): string =
  ## Makes a global bindable and returns its announcement.
  c.globals.add Global(id: id, kind: kind, version: version)
  result = global(id, kind, version)

func interfaceOf(c: StrictCompositor; id: uint32): string =
  if id in 1'u32..c.objects.len.uint32: c.objects[id - 1] else: ""

func bindRefusal(c: StrictCompositor; body: string; made: var string): string =
  ## Checks wl_registry.bind(name, interface, version, new id); `made` is the interface.
  result = "invalid length of wl_registry.bind"
  if body.len >= 20:
    let size = body.word(4).int
    if size in 1..body.len and body.len == 16 + ((size + 3) and not 3):
      made = body.substr(8, 6 + size)
      result = "invalid global " & made & " (" & $body.word(0) & ")"
      for global in c.globals:
        if global.id == body.word(0) and global.kind == made:
          let version = body.word(body.len - 8)
          result = if version in 1'u32..global.version: ""
                   else: "invalid version for global " & made & ": have " & $global.version &
                     ", wanted " & $version

proc refusal*(c: var StrictCompositor; requests: string): string =
  ## Takes whole requests in order and returns why the first bad one is refused, or
  ## an empty string. Stricter than libwayland-server in one way: a destroyed
  ## object's number is not free again, so a new number is always the last one plus 1.
  result = ""
  var at = 0
  while result.len == 0 and at < requests.len:
    let size = if requests.len - at >= 8: int(requests.word(at + 4) shr 16) else: 0
    if size < 8 or size mod 4 != 0 or size > requests.len - at:
      result = "invalid request length"
    else:
      let id = requests.word(at)
      let kind = c.interfaceOf(id)
      let name = kind & "@" & $id & "." & $(requests.word(at + 4) and 0xffff)
      let body = requests.substr(at + 8, at + size - 1)
      var made = ""
      var length = 4
      case kind & "." & $(requests.word(at + 4) and 0xffff)
      of "wl_display.0": made = "wl_callback"
      of "wl_display.1": made = "wl_registry"
      of "wl_registry.0":
        length = body.len
        result = c.bindRefusal(body, made)
      of "zxdg_output_manager_v1.1":
        made = "zxdg_output_v1"
        length = 8
        if body.len == length and c.interfaceOf(body.word(4)) != "wl_output":
          result = "invalid output for " & name
      of "zxdg_output_manager_v1.0", "zxdg_output_v1.0", "wl_output.0": length = 0
      else: result = "invalid method " & name
      if result.len == 0:
        if body.len != length:
          result = "invalid length of " & name
        elif made.len == 0:
          c.objects[id - 1] = ""
        else:
          let newId = if kind == "wl_registry": body.word(body.len - 4) else: body.word(0)
          if newId == c.objects.len.uint32 + 1:
            c.objects.add made
          else:
            result = "invalid arguments for " & name & ": new object " & $newId & " after " &
              $c.objects.len
      at += size
