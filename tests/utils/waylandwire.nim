## Native-endian wire messages for a private compositor fixture.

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
