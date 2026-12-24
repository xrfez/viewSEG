## One versioned NIF record per stamp. Both complete headers are hex strings so that
## arbitrary bytes, including the two retained cards, round-trip without conversion.
## The record knows its file by size and `fileMark`. Its path is only where to look first.

from std/strutils import HexDigits, allCharsInSet, fromHex, parseHexStr, rfind, toHex
import parseSEG except CardWidth
from parseSEG/segy/textheader import CardWidth
import ./[filesystem, identity, nif]

type
  StampRecord* = object
    ## One stamp and the two raw text headers used to undo it.
    path*: string           ## Where to look first for the stamped file.
    size*: int64            ## File size in bytes, including the tape label if present.
    offset*: int64          ## Bytes before the text header, zero or one tape label.
    mark*: uint64           ## Hash of the file ends excluding the text header (see `fileMark`).
    encoding*: TextEncoding ## Character encoding of both headers.
    original*: string       ## All 3,200 bytes before stamping, including cards 39 and 40.
    updated*: string        ## All 3,200 bytes the stamp intends to write.
    finished*: bool         ## True after a synced stamp until undo starts restoring the header.

const MaxRecord = 512 * 1024 # two hex headers and room for an escaped long path

proc fileMark*(f: File; path: string; size, offset: int64): uint64 =
  ## Hashes the first and last `QuickSpan` bytes of `f`, opened from `path` with `size`
  ## bytes, without the text header at `offset`. A file of up to twice `QuickSpan` is
  ## hashed whole. A stamp keeps the mark, and so does a copy. A change between the two
  ## ends does not show in it. Raises `IOError` when `f` holds less than `size` bytes or
  ## no whole text header.
  let headerEnd = offset + TextHeaderSize
  if size < headerEnd:
    raise newException(IOError, "cannot read the whole text header")
  var h = initHasher()
  var buf = newSeq[byte](int(min(size, QuickSpan)))
  fs.seek(f, 0)
  if fs.readBuffer(f, path, addr buf[0], buf.len) != buf.len:
    raise newException(IOError, "cannot read the whole start of the file")
  h.update(buf.toOpenArray(0, offset.int - 1))
  h.update(buf.toOpenArray(headerEnd.int, buf.high))
  let tail = min(size - buf.len, QuickSpan)
  if tail > 0:
    buf.setLen(int(tail))
    fs.seek(f, size - tail)
    if fs.readBuffer(f, path, addr buf[0], buf.len) != buf.len:
      raise newException(IOError, "cannot read the whole end of the file")
    h.update(buf)
  result = h.digest

func checksumLine(body: string): string =
  "(checksum \"" & xxh64(body).hex & "\")\n"

func document(r: StampRecord; finished: bool): string =
  var w = initNifWriter()
  w.open("stamp")
  w.add(2)
  w.add(r.path)
  w.add(r.size)
  w.add(r.offset)
  w.add(r.mark.hex)
  w.ident($r.encoding)
  w.add(r.original.toHex)
  w.add(r.updated.toHex)
  w.add(finished)
  w.close()
  result = w.finish()
  result.add checksumLine(result)

proc save*(r: StampRecord; recordPath: string) =
  ## Exclusively creates and syncs the undo record before the first header write.
  ## A failed save can leave an incomplete record at the named path.
  let text = r.document(false)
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

proc setFinished*(r: StampRecord; recordPath: string; finished: bool) =
  ## Replaces the record with a synced copy in the new state. The caller syncs the
  ## directory separately so it can distinguish a failed rename from a failed sync.
  fs.writeTextAtomic(recordPath, r.document(finished))

proc loadRecord*(recordPath: string): StampRecord =
  ## Checks the version 2 record's checksum and requires identical cards 39 and 40
  ## in both headers, a nonempty path and room for the header at its recorded offset.
  ## Raises `IOError` naming the record on read failure and `ValueError` for invalid data.
  ## The caller checks the target against `size` and `mark`.
  var f: File
  if not fs.open(f, recordPath):
    raise newException(IOError, "cannot read undo record " & recordPath)
  var text = newString(MaxRecord + 1)
  try:
    try:
      text.setLen(fs.readBuffer(f, recordPath, addr text[0], text.len))
    finally:
      fs.closeChecked(f, recordPath)
  except IOError as e:
    raise newException(IOError, "cannot read undo record " & recordPath & ": " & e.msg, e)
  let invalid = "Invalid undo record " & recordPath
  # The last line covers every preceding byte, including the directives and final newline.
  let start = text.rfind("\n(checksum ") + 1
  let stored = text.substr(start)
  text.setLen(start)
  if stored != checksumLine(text):
    raise newException(ValueError, invalid)
  let doc =
    try: parseNif(text, recordPath, MaxRecord - stored.len, nodes = 16)
    except NifError as e: raise newException(ValueError, invalid, e)
  if doc.len != 3 or not doc[0].isTree(".nif27") or not doc[1].isTree(".vendor") or
      not doc[2].isTree("stamp") or doc[2].kids.len != 9:
    raise newException(ValueError, invalid)
  let fields = doc[2].kids
  if fields[0].kind != nkInt or fields[0].intVal != 2 or
      fields[1].kind != nkString or fields[1].text.len == 0 or fields[2].kind != nkInt or
      fields[3].kind != nkInt or fields[3].intVal notin [0'i64, TapeLabelSize.int64] or
      fields[2].intVal < fields[3].intVal + TextHeaderSize or
      fields[4].kind != nkString or fields[4].text.len != 16 or
      fields[5].kind != nkIdent or fields[5].text notin [$teAscii, $teEbcdic] or
      fields[6].kind != nkString or fields[7].kind != nkString or
      fields[6].text.len != 2 * TextHeaderSize or fields[7].text.len != 2 * TextHeaderSize or
      fields[8].kind != nkIdent or fields[8].text notin ["true", "false"] or
      not allCharsInSet(fields[4].text & fields[6].text & fields[7].text, HexDigits):
    raise newException(ValueError, invalid)
  result = StampRecord(path: fields[1].text, size: fields[2].intVal, offset: fields[3].intVal,
    mark: fromHex[uint64](fields[4].text),
    encoding: (if fields[5].text == $teAscii: teAscii else: teEbcdic),
    original: parseHexStr(fields[6].text), updated: parseHexStr(fields[7].text),
    finished: fields[8].text == "true")
  const Retained = (CardCount - 2) * CardWidth
  if result.original.toOpenArray(Retained, TextHeaderSize - 1) !=
      result.updated.toOpenArray(Retained, TextHeaderSize - 1):
    raise newException(ValueError, invalid)
