## One versioned NIF record per stamp. Both complete headers are hex strings so that
## arbitrary bytes, including the two retained cards, round-trip without conversion.

from std/strutils import parseHexStr, toHex
import parseSEG
import ./[filesystem, nif]

type
  StampRecord* = object
    ## File size and tape label length in bytes, and the two raw text headers.
    size*, offset*: int64
    encoding*: TextEncoding
    original*, updated*: string

const MaxRecord = 512 * 1024 # two hex headers and room for an escaped long path

func document(r: StampRecord; path: string): string =
  var w = initNifWriter()
  w.open("stamp")
  w.add(1)
  w.add(path)
  w.add(r.size)
  w.add(r.offset)
  w.ident($r.encoding)
  w.add(r.original.toHex)
  w.add(r.updated.toHex)
  w.close()
  result = w.finish()

proc save*(r: StampRecord; path, recordPath: string) =
  ## Exclusively creates and syncs the undo record before the first header write.
  ## A failed save can leave an incomplete record at the named path.
  let text = r.document(path)
  var f: File
  try:
    if not fs.createNew(f, recordPath):
      raise newException(IOError, "the undo record already exists")
    try:
      fs.writeAll(f, recordPath, text)
      fs.syncChecked(f, recordPath)
    finally:
      fs.closeChecked(f, recordPath)
    fs.syncParent(recordPath)
  except IOError, OSError:
    raise newException(IOError, "cannot save undo record " & recordPath & ": " &
      getCurrentExceptionMsg())

proc loadRecord*(path, recordPath: string): StampRecord =
  ## Reads a complete version 1 record for exactly `path`. The caller supplies the
  ## target so a record cannot redirect a confirmed write to another file.
  var f: File
  if not fs.open(f, recordPath):
    raise newException(IOError, "cannot read undo record " & recordPath)
  var text = newString(MaxRecord + 1)
  try:
    text.setLen(fs.readBuffer(f, recordPath, addr text[0], text.len))
  finally:
    fs.closeChecked(f, recordPath)
  let doc = parseNif(text, recordPath, MaxRecord, nodes = 16)
  if doc.len != 3 or not doc[0].isTree(".nif27") or not doc[1].isTree(".vendor") or
      not doc[2].isTree("stamp") or doc[2].kids.len != 7:
    raise newException(ValueError, "Invalid undo record " & recordPath)
  let fields = doc[2].kids
  if fields[0].kind != nkInt or fields[0].intVal != 1 or
      fields[1].kind != nkString or fields[1].text != path or fields[2].kind != nkInt or
      fields[3].kind != nkInt or fields[3].intVal notin [0'i64, TapeLabelSize.int64] or
      fields[4].kind != nkIdent or fields[4].text notin [$teAscii, $teEbcdic] or
      fields[5].kind != nkString or fields[6].kind != nkString or
      fields[5].text.len != 2 * TextHeaderSize or fields[6].text.len != 2 * TextHeaderSize:
    raise newException(ValueError, "Invalid undo record for this file at " & recordPath)
  result = StampRecord(size: fields[2].intVal, offset: fields[3].intVal,
    encoding: (if fields[4].text == $teAscii: teAscii else: teEbcdic),
    original: parseHexStr(fields[5].text), updated: parseHexStr(fields[6].text))
