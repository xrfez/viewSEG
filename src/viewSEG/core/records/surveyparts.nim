## Packed survey record payloads shared with the loose survey store.

import parseSEG

static: doAssert cpuEndian == littleEndian, "survey blocks are written little-endian"

const
  PartRecords* = 65_536 ## records of one kind in a block, at most
  MaxStoreString = 64 * 1024 * 1024
  # The least a record takes in format 1 (its fields as the writer puts them,
  # a name as its length word and text): a count read from a block is
  # checked against them before anything is sized by it.
  PointMinBytes = 1 + 4 + 4 + 8 + 8 + 4 + 8 + 8 + 8
  RelationMinBytes = 1 + 4 + 8 + 4 + 1 + 4 + 4 + 8 + 8 + 4 + 8 + 8 + 4 + 4 + 4 + 4 + 8 + 8 + 8 + 4
  P1MinBytes = 4 + 4 + 8 + 1 + 8 + 8 + 8
  AngleMinBytes = 8 + 8

proc raw*[T](s: var string; x: T) {.inline.} =
  ## Appends a fixed-width field in little-endian order.
  let at = s.len
  s.setLen at + sizeof(T)
  copyMem(addr s[at], addr x, sizeof(T))

proc str*(s: var string; x: string) =
  ## Appends the string length and bytes.
  s.raw uint32(x.len)
  s.add x

type
  BlockCursor* = object ## Cursor over one packed survey block payload.
    s: string
    at: int

  P1Angle* = object     ## Geographic coordinates paired with one P1 shotpoint.
    lon*, lat*: float64 ## Longitude and latitude as read from the file.

proc initBlockCursor*(data: sink string): BlockCursor =
  ## Starts a cursor at the first byte of `data`.
  BlockCursor(s: data)

proc takeBuffer*(c: var BlockCursor): string =
  ## Takes the backing buffer from the cursor so the caller can reuse its storage.
  result = move c.s
  c.at = 0

proc need(c: var BlockCursor; n: int) {.inline.} =
  if n < 0 or c.at + n > c.s.len: raise newException(IOError, "survey.bin is damaged")

proc needRecords(c: var BlockCursor; count: uint32; minBytes: int) =
  ## Fails when `count` records of at least `minBytes` each cannot be in the
  ## bytes left in the block.
  if int64(count) * int64(minBytes) > int64(c.s.len - c.at):
    raise newException(IOError, "survey.bin is damaged")

proc get*[T](c: var BlockCursor; x: var T) {.inline.} =
  ## Reads a fixed-width field or raises `IOError` for a short block.
  c.need sizeof(T)
  copyMem(addr x, addr c.s[c.at], sizeof(T))
  c.at += sizeof(T)

proc getStr*(c: var BlockCursor): string =
  ## Reads a length-prefixed string or raises `IOError` for an invalid length.
  var n = 0'u32
  c.get n
  if n > MaxStoreString: raise newException(IOError, "survey.bin is damaged")
  c.need int(n)
  result = c.s[c.at ..< c.at + int(n)]
  c.at += int(n)

proc read8*[T: enum](c: var BlockCursor; lo, hi: T): T =
  ## Reads a byte enum in the supplied range or raises `IOError`.
  var b = 0'u8
  c.get b
  if int(b) < ord(lo) or int(b) > ord(hi): raise newException(IOError, "survey.bin is damaged")
  T(b)

proc putHeaders*(buf: var string; headers: openArray[SpsHeader]) =
  ## Appends the header fields of each SPS header.
  for h in headers:
    buf.str h.code
    buf.str h.description
    buf.str h.data


proc putPoints*(buf: var string; points: openArray[SpsPoint]) =
  ## Appends legacy SPS point records in input order.
  for p in points:
    buf.raw uint8(ord(p.kind))
    buf.str p.lineName
    buf.str p.pointName
    buf.raw p.line
    buf.raw p.point
    buf.raw int32(p.index)
    buf.raw p.easting
    buf.raw p.northing
    buf.raw p.elevation


proc putRelations*(buf: var string; rel: openArray[SpsRelation]) =
  ## Appends SPS relation records in input order.
  for r in rel:
    buf.raw r.recordType
    buf.str r.fieldTape
    buf.raw r.fieldRecord
    buf.raw int32(r.recordIncrement)
    buf.raw r.instrumentCode
    buf.str r.srcLineName
    buf.str r.srcPointName
    buf.raw r.srcLine
    buf.raw r.srcPoint
    buf.raw int32(r.srcIndex)
    buf.raw r.fromChannel
    buf.raw r.toChannel
    buf.raw int32(r.channelIncrement)
    buf.str r.rcvLineName
    buf.str r.fromReceiverName
    buf.str r.toReceiverName
    buf.raw r.rcvLine
    buf.raw r.fromReceiver
    buf.raw r.toReceiver
    buf.raw int32(r.rcvIndex)


proc putP1*(buf: var string; lf: PLogicalFile): int =
  ## Appends the logical file format and its shotpoint records. Returns their count.
  buf.raw uint8(ord(lf.format))
  var n = 0
  for r in lf.records:
    if r.lineName.len > 0 or not r.point.isNaN: inc n
  buf.raw uint32(n)
  for r in lf.records:
    if r.lineName.len > 0 or not r.point.isNaN:
      buf.str r.lineName
      buf.str r.pointName
      buf.raw r.point
      buf.raw r.reshoot
      buf.raw r.easting
      buf.raw r.northing
      buf.raw r.depthOrElevation
  result = n


proc putP1Angles*(buf: var string; lf: PLogicalFile): int =
  ## Appends longitude and latitude in the order written by `putP1`.
  var n = 0
  for r in lf.records:
    if r.lineName.len > 0 or not r.point.isNaN: inc n
  for r in lf.records:
    if r.lineName.len > 0 or not r.point.isNaN:
      buf.raw r.longitude
      buf.raw r.latitude

  result = n

proc readPoints*(c: var BlockCursor; count: uint32): seq[SpsPoint] =
  ## Reads the legacy point payload. Raises `IOError` for damaged data.
  c.needRecords(count, PointMinBytes)
  result = newSeqOfCap[SpsPoint](int(count))
  for i in 0 ..< int(count):
    var p = SpsPoint()
    p.kind = c.read8(pkReceiver, pkSource)
    p.lineName = c.getStr
    p.pointName = c.getStr
    c.get p.line
    c.get p.point
    var idx = 0'i32
    c.get idx
    p.index = idx
    c.get p.easting
    c.get p.northing
    c.get p.elevation
    result.add p

proc readRelations*(c: var BlockCursor; count: uint32): seq[SpsRelation] =
  ## Reads the relation payload. Raises `IOError` for damaged data.
  c.needRecords(count, RelationMinBytes)
  result = newSeqOfCap[SpsRelation](int(count))
  for i in 0 ..< int(count):
    var x = SpsRelation()
    c.get x.recordType
    x.fieldTape = c.getStr
    c.get x.fieldRecord
    var v = 0'i32
    c.get v
    x.recordIncrement = v
    c.get x.instrumentCode
    x.srcLineName = c.getStr
    x.srcPointName = c.getStr
    c.get x.srcLine
    c.get x.srcPoint
    c.get v
    x.srcIndex = v
    c.get x.fromChannel
    c.get x.toChannel
    c.get v
    x.channelIncrement = v
    x.rcvLineName = c.getStr
    x.fromReceiverName = c.getStr
    x.toReceiverName = c.getStr
    c.get x.rcvLine
    c.get x.fromReceiver
    c.get x.toReceiver
    c.get v
    x.rcvIndex = v
    result.add x

proc readP1Angles*(c: var BlockCursor; count: uint32; angles: var seq[P1Angle]) =
  ## Replaces the longitude and latitude list. Raises `IOError` for damaged data.
  c.needRecords(count, AngleMinBytes)
  angles.setLen 0
  for i in 0 ..< int(count):
    var lon, lat: float64
    c.get lon
    c.get lat
    angles.add P1Angle(lon: lon, lat: lat)

proc readP1Block*(c: var BlockCursor): PLogicalFile =
  ## Reads a P1 logical file payload. Raises `IOError` for damaged data.
  result = PLogicalFile()
  result.format = c.read8(low(PFormat), high(PFormat))
  var n = 0'u32
  c.get n
  c.needRecords(n, P1MinBytes)
  result.records = newSeqOfCap[P1Record](int(n))
  for i in 0 ..< int(n):
    var x = P1Record()
    x.longitude = NaN
    x.latitude = NaN
    x.lineName = c.getStr
    x.pointName = c.getStr
    c.get x.point
    c.get x.reshoot
    c.get x.easting
    c.get x.northing
    c.get x.depthOrElevation
    result.records.add x
