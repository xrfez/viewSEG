## Identifies survey, seismic and vibrator signature files for Files and Open.
## Survey files need text evidence in the prefix (`SniffBytes`). A recognised extension
## gives the kind. For other names, the prefix supplies the kind by its record fields or
## an SPS declaration. A full prefix can end mid-record. That last fragment is skipped.
##
## **Signature files.** A vibrator controller's `.dat` and `.vib` files are told by their
## content (never their extension) before the SEG kinds, whose detection takes some of their
## bytes for a SEG-Y header, and after the survey (text) kinds; the kind-6 `.vib` and an empty file are not signature files (`core/signatures`
## gives their refusal on an explicit open).
##
import std/[os, strutils]
from numbertext import toFloatGuarded
import parseSEG/common/seismickind
import parseSEG/model/indexwalk
from parseSEG/survey/join import RelationDomain, rdReceiver, rdSource
import sigdat, sigtypes, sigvib

type
  FileKind* = enum
    ## The type identified for a file.
    fkUnknown = "unknown"           ## neither seismic nor survey (or too short to tell yet)
    fkSegy = "SEG-Y"
    fkSegd = "SEG-D"
    fkSeg2 = "SEG-2"
    fkSpsSource = "SPS S"           ## SPS source file
    fkSpsReceiver = "SPS R"         ## SPS receiver file
    fkSpsRelation = "SPS X"         ## SPS source-domain relation file
    fkSps = "SPS"                   ## SPS of more than one kind of record, or of no data yet
    fkP1 = "P1"                     ## SEG P1 shotpoint positions
    fkDat = "vibrator .dat"         ## a vibrator controller's .dat signature file (`core/sigdat`)
    fkVib = "vibrator .vib"         ## its .vib signature record (`core/sigvib`)
    fkSpsReceiverRelation = "SPS O" ## SPS receiver-domain relation file

  SurveyContent* = enum
    ## The station or relation records a survey file supplies: one file of each is loaded.
    scReceivers = "R"
    scSources = "S"
    scXRecords = "X"
    scORecords = "O"

const
  SignatureFileKinds* = {fkDat, fkVib}
    ## signature files: decoded into SEG-Y in memory when opened (`core/signatures`)
  SeismicKinds* = {fkSegy, fkSegd, fkSeg2, fkDat, fkVib}
  SpsRelationKinds* = {fkSpsRelation, fkSpsReceiverRelation}
    ## SPS relation labels. A file with either label can also contain point records.
  SpsKinds* = {fkSpsSource, fkSpsReceiver, fkSps} + SpsRelationKinds
  SurveyKinds* = SpsKinds + {fkP1}

func sweepKindOf*(k: FileKind): SignatureKind =
  ## The signature kind a file kind is; `sgNone` for any other.
  case k
  of fkDat: sgDat
  of fkVib: sgVib
  else: sgNone

func isSeismic*(k: FileKind): bool {.inline.} = k in SeismicKinds
func isSurvey*(k: FileKind): bool {.inline.} = k in SurveyKinds

func isOutputFile*(k: FileKind): bool {.inline.} =
  ## A file the Output window lists and a batch may write: a seismic file,
  ## including a vibrator signature file.
  k.isSeismic or k in SignatureFileKinds

func fileKind*(k: SeismicKind): FileKind =
  ## The file kind of a seismic standard.
  case k
  of skUnknown: fkUnknown
  of skSegy: fkSegy
  of skSegd: fkSegd
  of skSeg2: fkSeg2

func isText(head: openArray[char]): bool =
  ## Whether `head` reads as text: no NUL or other control character but
  ## tab, line ends, form feed and DOS's end-of-file mark, and at most one
  ## byte in 20 above 127 (accented letters in a comment).
  var high = 0
  for c in head:
    if c < ' ' and c notin {'\t', '\n', '\r', '\f', '\x1A'}: return false
    if c == '\x7F': return false
    if c >= '\x80': inc high
  high * 20 <= head.len

func col(line: openArray[char]; first, last: int): string =
  ## Columns `first .. last` (1-based, as the formats count them) of `line`,
  ## blanks where it is shorter.
  result = newString(last - first + 1)
  for i in first .. last:
    result[i - first] = if i - 1 < line.len: line[i - 1] else: ' '

func number(field: string): bool =
  ## Whether a fixed-width field holds a number (blanks around it).
  let t = field.strip
  if t.len == 0: return false
  try:
    discard toFloatGuarded(t)
    true
  except ValueError:
    false

func digitsOrBlank(field: string): bool =
  not field.isEmptyOrWhitespace and field.allCharsInSet(Digits + {' '})

const SurveyExtensions = [
  # .sps, .src, .sou, .shot and .shp name no kind: the content check answers for them.
  (".s", fkSpsSource), (".s01", fkSpsSource),
  (".r", fkSpsReceiver), (".r01", fkSpsReceiver), (".rps", fkSpsReceiver),
  (".x", fkSpsRelation), (".x01", fkSpsRelation), (".xps", fkSpsRelation),
  (".o", fkSpsReceiverRelation), (".o01", fkSpsReceiverRelation),
  (".ops", fkSpsReceiverRelation),
  (".p1", fkP1), (".sp1", fkP1), (".p190", fkP1)]

func namedKind*(name: string): FileKind =
  ## The survey kind indicated by the filename's last extension, ignoring ASCII case.
  ## Returns `fkUnknown` when the extension leaves the kind to the content check.
  let ext = name.splitFile.ext.toLowerAscii
  result = fkUnknown
  for (ending, kind) in SurveyExtensions:
    if ext == ending: return kind

func heldKind*(name, contents: string; p1 = false): FileKind =
  ## Labels a survey layer by its filename, or by its format and retained record
  ## letters (`contents`, one per kind) when the name gives no kind. An X name
  ## with O records shows SPS O or, with both relation domains, mixed SPS.
  let named = namedKind(name)
  if named == fkSpsRelation and 'O' in contents:
    result = if 'X' in contents: fkSps else: fkSpsReceiverRelation
  elif named != fkUnknown:
    result = named
  elif p1:
    result = fkP1
  else:
    case contents
    of "R": result = fkSpsReceiver
    of "S": result = fkSpsSource
    of "X": result = fkSpsRelation
    of "O": result = fkSpsReceiverRelation
    else: result = fkSps

func surveyExtensions*(kinds: set[FileKind]): seq[string] =
  ## The extensions for the specified survey kinds, without leading dots.
  result = @[]
  for (ext, kind) in SurveyExtensions:
    if kind in kinds: result.add ext.substr(1)

func xRecordDomain*(name: string): RelationDomain =
  ## X-letter records have receiver domain under an O name and source domain otherwise.
  ## O-letter records always have receiver domain.
  if name.namedKind == fkSpsReceiverRelation: rdReceiver else: rdSource

type
  SurveyTally = object
    sources, receivers, xRecords, oRecords, p1, headers, others: int
    declared: bool

func tally(head: string; at: int; whole: bool): SurveyTally =
  ## Counts survey evidence in text, skipping a partial last record in a prefix.
  result = SurveyTally()
  var lines: seq[Slice[int]]
  var hasEnds = false
  block cut:
    var lo = at
    for i in at ..< head.len:
      if head[i] in {'\n', '\r'}:
        hasEnds = true
        if i > lo: lines.add lo ..< i
        lo = i + 1
    if not hasEnds:
      # Fixed 80-byte cards: no line ends at all.
      lo = at
      while lo + 80 <= head.len:
        lines.add lo ..< lo + 80
        lo += 80
    if lo < head.len and whole: lines.add lo ..< head.len
  for s in lines:
    let line = head[s.a .. s.b]
    if line.len == 0 or line[0] notin {'H', 'S', 'R', 'X', 'O', 'C', ' '}:
      if not line.isEmptyOrWhitespace: inc result.others
    else:
      case line[0]
      of 'H':
        inc result.headers
        if line.col(2, 3) == "00" and "SPS" in line.col(1, line.len).toUpperAscii:
          result.declared = true
      of 'S', 'R':
        if number(line.col(47, 55)) and number(line.col(56, 65)):
          if line[0] == 'R': inc result.receivers
          else: inc result.sources
        else: inc result.others
      of 'X', 'O':
        if digitsOrBlank(line.col(39, 48)):
          if line[0] == 'O': inc result.oRecords
          else: inc result.xRecords
        else:
          inc result.others
      of 'C': discard
      else: # a blank first column: SEG P1 data, or a blank line
        if line.col(35, 35)[0] in {'N', 'S'} and line.col(45, 45)[0] in {'E', 'W'} and
            line.col(27, 34).allCharsInSet(Digits + {' '}):
          inc result.p1

func spsRecords(t: SurveyTally): int {.inline.} =
  t.sources + t.receivers + t.xRecords + t.oRecords

func contentKind(t: SurveyTally): FileKind =
  let sps = t.spsRecords
  if t.p1 > sps:
    result = fkP1
  elif sps > 0 and sps >= t.others:
    let kinds = ord(t.sources > 0) + ord(t.receivers > 0) +
      ord(t.xRecords > 0) + ord(t.oRecords > 0)
    result = if kinds > 1: fkSps
             elif t.sources > 0: fkSpsSource
             elif t.receivers > 0: fkSpsReceiver
             elif t.oRecords > 0: fkSpsReceiverRelation
             else: fkSpsRelation
  elif sps == 0 and t.others == 0 and t.declared:
    result = fkSps
  else:
    result = fkUnknown

func surveyKind*(head: string; name: string; whole: bool): FileKind =
  ## Identifies a survey type from a filename and a text prefix with survey evidence.
  ## A recognised extension supplies the kind. An X name with O records in the prefix
  ## shows SPS O or mixed SPS according to the relations present. For other names,
  ## recognises the type by the records in the prefix. With `whole`, includes the last
  ## record even without a line ending. Returns `fkUnknown` when neither check succeeds.
  result = fkUnknown
  let at = if head.startsWith("\xEF\xBB\xBF"): 3 else: 0
  if isText(head.toOpenArray(at, head.high)):
    let t = tally(head, at, whole)
    let named = namedKind(name)
    let records = t.spsRecords + t.p1
    if named == fkUnknown:
      result = t.contentKind
    elif (t.headers > 0 or records > 0) and t.others <= records:
      if named == fkSpsRelation and t.oRecords > 0:
        result = if t.xRecords > 0: fkSps else: fkSpsReceiverRelation
      else:
        result = named

func fileKindOf*(head: openArray[byte]; name: string; whole: bool): FileKind =
  ## Identifies a file from `head` (all of it with `whole`) and `name`.
  ## Checks the survey type first, then signature and seismic formats.
  if head.len == 0: return fkUnknown
  var text = newString(head.len)
  copyMem(addr text[0], addr head[0], head.len)
  result = surveyKind(text, name, whole)
  if result == fkUnknown:
    # The signature kinds are told before parseSEG's `detectKind`, which takes some of their
    # bytes for a SEG-Y header. Their own tests are strict (a checksummed first block, `VIB` and
    # 11 and a date), and none of the SEG samples passes them (`tests/tdatopen`, `tvibopen`).
    result = case datKind(head)
      of sgDat: fkDat
      else: (if vibKindOf(head) == sgVib: fkVib else: fkUnknown)
  if result == fkUnknown: result = fileKind(detectKind(head))
