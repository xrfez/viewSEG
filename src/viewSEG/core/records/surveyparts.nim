## Packed survey records and their database storage. The loose survey store shares
## the payload codec. Database operations run on the records connection's owner.

import std/[options, strutils]
import parseSEG
import ../identity
import ../store/db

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
  P1InfoMinBytes = 4 + 4 + 8 + 1 + 8 + 8 + 8 + 5 * 4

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

  DamagedPartError* = object of IOError ## A packed payload does not decode.
                                        ## Its message is "survey part is damaged": the caller names the file and part.

proc damaged() {.noinline, noreturn.} =
  raise newException(DamagedPartError, "survey part is damaged")

proc initBlockCursor*(data: sink string): BlockCursor =
  ## Starts a cursor at the first byte of `data`.
  BlockCursor(s: data)

proc takeBuffer*(c: var BlockCursor): string =
  ## Takes the backing buffer from the cursor so the caller can reuse its storage.
  result = move c.s
  c.at = 0

proc need(c: var BlockCursor; n: int) {.inline.} =
  if n < 0 or c.at + n > c.s.len: damaged()

proc needRecords(c: var BlockCursor; count: uint32; minBytes: int) =
  ## Fails when `count` records of at least `minBytes` each cannot be in the
  ## bytes left in the block.
  if int64(count) * int64(minBytes) > int64(c.s.len - c.at):
    damaged()

proc get*[T](c: var BlockCursor; x: var T) {.inline.} =
  ## Reads a fixed-width field or raises `DamagedPartError` for a short block.
  c.need sizeof(T)
  copyMem(addr x, addr c.s[c.at], sizeof(T))
  c.at += sizeof(T)

proc getStr*(c: var BlockCursor): string =
  ## Reads a length-prefixed string or raises `DamagedPartError` for an invalid length.
  var n = 0'u32
  c.get n
  if n > MaxStoreString: damaged()
  c.need int(n)
  result = c.s[c.at ..< c.at + int(n)]
  c.at += int(n)

proc read8*[T: enum](c: var BlockCursor; lo, hi: T): T =
  ## Reads a byte enum in the supplied range or raises `DamagedPartError`.
  var b = 0'u8
  c.get b
  if int(b) < ord(lo) or int(b) > ord(hi): damaged()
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
  ## Reads the legacy point payload. Raises `DamagedPartError` for damaged data.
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
  ## Reads the relation payload. Raises `DamagedPartError` for damaged data.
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
  ## Replaces the longitude and latitude list. Raises `DamagedPartError` for damaged data.
  c.needRecords(count, AngleMinBytes)
  angles.setLen 0
  for i in 0 ..< int(count):
    var lon, lat: float64
    c.get lon
    c.get lat
    angles.add P1Angle(lon: lon, lat: lat)

proc readP1Block*(c: var BlockCursor): PLogicalFile =
  ## Reads a P1 logical file payload. Raises `DamagedPartError` for damaged data.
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

type
  SurveyFileFormat* = enum ## Disk formats represented by survey provenance.
    sfSps = "sps"
    sfP1 = "p1"

  SurveyFileDraft* = object         ## Provenance and headers for one incoming survey file.
    format*: SurveyFileFormat       ## The disk format the file was read as.
    contents*: string               ## The kinds held from the file, written with the letters R, S, X and O.
    name*, path*: string            ## The display name and original path.
    madeFrom*: string               ## Source file IDs of a generated file, when supplied.
    size*, modified*: Option[int64] ## Original size in bytes and modification time in Unix ns.
    quick*, full*: Option[uint64]   ## Quick identity and full hash of the original bytes.
    importedAt*: int64              ## Import time in Unix ns.
    revision*: string               ## Survey format revision, when supplied.
    domain*: Option[RelationDomain] ## The domain of the relation records.
    choices*, crs*: string          ## Reading choices and coordinate system used at import.
    head*: string                   ## The original P1 file's leading text, when supplied.
    headers*: seq[SpsHeader]        ## The SPS H records in original order.

  SurveyPartKind* = enum          ## The record codec and the kind to replace.
    spX = "x"                     ## Source-domain SPS relations.
    spO = "o"                     ## Receiver-domain SPS relations.
    spP1 = "p1"                   ## Legacy SEG P1 shotpoints with grid coordinates.
    spP1Angles = "p1angles"       ## Geographic coordinates paired with legacy SEG P1 shotpoints.
    spP1GridInfo = "p1grid"       ## Shotpoint details for a P1 whose grid coordinates use source rows.
    spP1AngularInfo = "p1angular" ## Shotpoint details for a P1 that supplies only angles.

  SurveyPartCommit* = object      ## Packed changes made in the same transaction as the points.
    files*: seq[int64]            ## Incoming files to publish in order.
    replace*: set[SurveyPartKind] ## Previously held kinds to remove before publication.

  SurveyPart* = object    ## One packed payload with its record kind and count.
    kind*: SurveyPartKind ## The codec of `data` and the kind a replace clears.
    records*: int         ## How many records `data` holds, at most `PartRecords`.
    data*: string         ## Encoded block bytes.

  SurveyPartPage* = object ## One held part at its ordinal in the file.
    n*: int64              ## The part's ordinal in its file; pass it as `after` for the next.
    part*: SurveyPart      ## The part's records, its hash checked.

proc packRelations*(rel: openArray[SpsRelation]; domain: RelationDomain): SurveyPart =
  ## Packs the relations in their input order. Supply at most `PartRecords` per stored part.
  result = SurveyPart(kind: if domain == rdSource: spX else: spO, records: rel.len)
  result.data.putRelations(rel)

proc packP1*(lf: PLogicalFile): SurveyPart =
  ## Packs the logical file's shotpoints. Supply at most `PartRecords` per stored part.
  result = SurveyPart(kind: spP1)
  result.records = result.data.putP1(lf)

proc packP1Angles*(lf: PLogicalFile): SurveyPart =
  ## Packs the coordinates paired with the shotpoints written by `packP1`.
  result = SurveyPart(kind: spP1Angles)
  result.records = result.data.putP1Angles(lf)

proc packP1Info*(records: openArray[P1Record]; anglesOnly: bool): SurveyPart =
  ## Packs the shotpoint identities, reshoot codes, angles, depths and times in file order.
  ## The source rows hold the grid coordinates. Supply at most `PartRecords` records.
  result = SurveyPart(kind: if anglesOnly: spP1AngularInfo else: spP1GridInfo)
  for r in records:
    if r.lineName.len > 0 or not r.point.isNaN:
      inc result.records
      result.data.str r.lineName
      result.data.str r.pointName
      result.data.raw r.point
      result.data.raw r.reshoot
      result.data.raw r.longitude
      result.data.raw r.latitude
      result.data.raw r.depthOrElevation
      for value in [r.year, r.dayOfYear, r.hour, r.minute, r.second]:
        result.data.raw int32(value)

proc readP1Info*(c: var BlockCursor; count: uint32): PLogicalFile =
  ## Reads the P1 shotpoint details with missing grid coordinates.
  ## Raises `DamagedPartError` for damaged data.
  c.needRecords(count, P1InfoMinBytes)
  result = PLogicalFile(format: pfP1, records: newSeqOfCap[P1Record](int(count)))
  for i in 0..<int(count):
    var r = initP1Record()
    r.lineName = c.getStr
    r.pointName = c.getStr
    c.get r.point
    c.get r.reshoot
    c.get r.longitude
    c.get r.latitude
    c.get r.depthOrElevation
    var year, day, hour, minute, second: int32
    c.get year
    c.get day
    c.get hour
    c.get minute
    c.get second
    (r.year, r.dayOfYear, r.hour, r.minute, r.second) =
      (int(year), int(day), int(hour), int(minute), int(second))
    result.records.add r

proc bindFileInt[T: int64 | uint64](s: Statement; i: int; value: Option[T]) =
  if value.isSome: s.bindInt(i, cast[int64](value.get))
  else: s.bindNull(i)

proc partHash(kind: string; records: int64; data: openArray[byte]): uint64 =
  # XXH64 of the row's kind, a zero byte, its count (8 bytes, little-endian) and its
  # payload: a change to any of the three is refused.
  var head: array[9, byte]
  for i in 0..7: head[i + 1] = byte((records shr (8 * i)) and 0xff)
  var h = initHasher()
  h.update(kind)
  h.update(head)
  h.update(data)
  h.digest

proc writeDraft(db: Database; file: SurveyFileDraft; id: int64): int64 =
  let s = if id == 0:
    db.prepare("""
      INSERT INTO survey_file(state,kind,contents,made_from,name,path,size,modified,
        quick,full,imported_at,revision,domain,choices,crs,head)
      VALUES(0,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
      """)
  else:
    db.prepare("""
      UPDATE survey_file SET kind=?,contents=?,made_from=?,name=?,path=?,size=?,modified=?,
        quick=?,full=?,imported_at=?,revision=?,domain=?,choices=?,crs=?,head=?
      WHERE id=? AND state=0
      """)
  s.bindText(1, $file.format)
  s.bindText(2, file.contents)
  s.bindText(3, file.madeFrom)
  s.bindText(4, file.name)
  s.bindText(5, file.path)
  s.bindFileInt(6, file.size)
  s.bindFileInt(7, file.modified)
  s.bindFileInt(8, file.quick)
  s.bindFileInt(9, file.full)
  s.bindInt(10, file.importedAt)
  s.bindText(11, file.revision)
  if file.domain.isSome: s.bindInt(12, ord(file.domain.get))
  else: s.bindNull(12)
  s.bindText(13, file.choices)
  s.bindText(14, file.crs)
  s.bindText(15, file.head)
  if id != 0: s.bindInt(16, id)
  discard s.step()
  if db.changes == 0:
    raise newException(StoreError, "Survey file " & $id & " is no longer incoming")
  result = if id == 0: db.lastInsertRowId else: id
  let header = db.prepare("""
    INSERT INTO survey_header(file,n,code,description,data) VALUES(?,?,?,?,?)
    """)
  header.bindInt(1, result)
  for i, row in file.headers:
    header.bindInt(2, i)
    header.bindText(3, row.code)
    header.bindText(4, row.description)
    header.bindText(5, row.data)
    discard header.step()
    header.reset()

proc beginSurveyFile*(db: Database; file: SurveyFileDraft): int64 =
  ## Creates an incoming file with its headers in one transaction. Returns its ID.
  db.transaction:
    result = db.writeDraft(file, 0)

proc finishSurveyDraft*(db: Database; id: int64; file: SurveyFileDraft) =
  ## Adds the final identity and headers to a file staged without headers.
  ## The caller publishes it within the same transaction.
  discard db.writeDraft(file, id)

type HeldSurveyFile* = object ## An imported file's provenance and headers.
  id*: int64                  ## ID used when paging its points and parts.
  draft*: SurveyFileDraft     ## The finalized file description.

proc heldSurveyFiles*(db: Database): seq[HeldSurveyFile] =
  ## Lists the published survey files in import order, with their headers.
  let rows = db.prepare("""
    SELECT id,kind,contents,made_from,name,path,size,modified,quick,full,
      imported_at,revision,domain,choices,crs,head FROM survey_file WHERE state=1 ORDER BY id
    """)
  let headers = db.prepare("""
    SELECT code,description,data FROM survey_header WHERE file=? ORDER BY n
    """)
  while rows.step():
    let id = rows.columnInt(0)
    var draft = SurveyFileDraft(format: parseEnum[SurveyFileFormat](rows.columnText(1)),
      contents: rows.columnText(2), madeFrom: rows.columnText(3), name: rows.columnText(4),
      path: rows.columnText(5), importedAt: rows.columnInt(10), revision: rows.columnText(11),
      choices: rows.columnText(13), crs: rows.columnText(14), head: rows.columnText(15))
    if not rows.columnIsNull(6): draft.size = some(rows.columnInt(6))
    if not rows.columnIsNull(7): draft.modified = some(rows.columnInt(7))
    if not rows.columnIsNull(8): draft.quick = some(cast[uint64](rows.columnInt(8)))
    if not rows.columnIsNull(9): draft.full = some(cast[uint64](rows.columnInt(9)))
    if not rows.columnIsNull(12):
      let domain = rows.columnInt(12)
      if domain notin ord(low(RelationDomain)).int64 .. ord(high(RelationDomain)).int64:
        raise newException(StoreError, draft.name & ": unknown relation domain")
      draft.domain = some(RelationDomain(domain))
    headers.bindInt(1, id)
    while headers.step():
      draft.headers.add SpsHeader(code: headers.columnText(0), description: headers.columnText(1),
        data: headers.columnText(2))
    headers.reset()
    result.add HeldSurveyFile(id: id, draft: draft)

type HeldSurveyCounts* = object ## What the published survey files hold, by kind.
  receivers*, sources*: int
    ## Stations (line, point and index), placed or not, including angular P1 shotpoints.
  xRecords*, oRecords*: int
    ## Relation records of the source and of the receiver domain.

proc heldSurveyCounts*(db: Database): HeldSurveyCounts =
  ## Counts the stations and relation records of the published survey files.
  result = HeldSurveyCounts()
  let stations = db.prepare("""
    SELECT (SELECT count(*) FROM (SELECT DISTINCT line_key,point_key,idx FROM preplot_receiver)),
      (SELECT count(*) FROM (SELECT DISTINCT line_key,point_key,idx FROM preplot_source))
    """)
  discard stations.step()
  result.receivers = int(stations.columnInt(0))
  result.sources = int(stations.columnInt(1))
  let parts = db.prepare("""
    SELECT survey_part.kind,coalesce(sum(records),0) FROM survey_part
    JOIN survey_file ON id=file WHERE state=1 GROUP BY survey_part.kind
    """)
  while parts.step():
    let records = int(parts.columnInt(1))
    case parts.columnText(0)
    of $spX: result.xRecords = records
    of $spO: result.oRecords = records
    of $spP1, $spP1AngularInfo: result.sources += records
    else: discard # Grid P1 stations are counted in the source rows.

proc dropSurveyDraft*(db: Database; id: int64) =
  ## Discards an unpublished file and its staged records.
  let s = db.prepare("DELETE FROM survey_file WHERE id=? AND state=0")
  s.bindInt(1, id)
  discard s.step()

proc stageSurveyPart*(db: Database; file: int64; n: Natural; part: SurveyPart) =
  ## Stages one part of an incoming file at ordinal `n`. Raises `StoreError` if the
  ## count is outside 0..`PartRecords`, the ordinal exists, or the file is no longer incoming.
  if part.records notin 0..PartRecords:
    raise newException(StoreError, "Survey part " & $n & " has " & $part.records &
      " records; the limit is " & $PartRecords)
  let s = db.prepare("""
    INSERT INTO survey_part(file,n,kind,records,hash,data)
    SELECT id,?,?,?,?,? FROM survey_file WHERE id=? AND state=0
    """)
  s.bindInt(1, n)
  s.bindText(2, $part.kind)
  s.bindInt(3, part.records)
  s.bindInt(4, cast[int64](partHash($part.kind, part.records,
    part.data.toOpenArrayByte(0, part.data.high))))
  s.bindBlob(5, part.data.toOpenArrayByte(0, part.data.high))
  s.bindInt(6, file)
  discard s.step()
  if db.changes == 0:
    raise newException(StoreError, "Survey file " & $file & " is no longer incoming")

proc holdSurveyFile*(db: Database; file: int64) =
  ## Publishes an incoming file and all its parts. Call inside the import transaction.
  ## Raises `StoreError` if the file is missing or already held.
  let s = db.prepare("UPDATE survey_file SET state=1 WHERE id=? AND state=0")
  s.bindInt(1, file)
  discard s.step()
  if db.changes == 0:
    raise newException(StoreError, "Survey file " & $file & " is no longer incoming")

proc surveyPartPage*(db: Database; file: int64; after = -1'i64): Option[SurveyPartPage] =
  ## Reads and verifies the first held part of `file` after ordinal `after`.
  ## Returns none when there is no further held part. A damaged part raises a
  ## `StoreError` naming the survey file and ordinal.
  let s = db.prepare("""
    SELECT part.n,part.kind,coalesce(part.records,-1),part.hash,part.data,f.name
    FROM survey_part AS part JOIN survey_file AS f ON f.id=part.file
    WHERE part.file=? AND f.state=1 AND part.n>?
    ORDER BY part.n LIMIT 1
    """)
  s.bindInt(1, file)
  s.bindInt(2, after)
  if s.step():
    let n = s.columnInt(0)
    let label = s.columnText(5) & ", part " & $n
    let records = s.columnInt(2)
    if records notin 0'i64..PartRecords.int64:
      raise newException(StoreError, label & ": invalid survey record count")
    let kindText = s.columnText(1)
    let kind =
      try: parseEnum[SurveyPartKind](kindText)
      except ValueError:
        raise newException(StoreError, label & ": unknown survey part kind")
    let hash = cast[uint64](s.columnInt(3))
    var data = ""
    s.withColumnBlob(4, bytes):
      if partHash(kindText, records, bytes) != hash:
        raise newException(StoreError, label & ": survey part hash does not match")
      data = newString(bytes.len)
      if bytes.len > 0:
        copyMem(addr data[0], addr bytes[0], bytes.len)
    result = some(SurveyPartPage(n: n,
      part: SurveyPart(kind: kind, records: records.int, data: data)))

proc clearSurveyParts*(db: Database; kind: SurveyPartKind) =
  ## Replaces held parts of this kind inside the survey write transaction.
  ## Incoming files and other kinds keep their parts.
  let s = db.prepare("""
    DELETE FROM survey_part WHERE kind=? AND file IN (SELECT id FROM survey_file WHERE state=1)
    """)
  s.bindText(1, $kind)
  discard s.step()

proc sweepSurveyParts*(db: Database) =
  ## Removes incoming files and their headers and parts after an interrupted import.
  db.exec "DELETE FROM survey_file WHERE state=0"
