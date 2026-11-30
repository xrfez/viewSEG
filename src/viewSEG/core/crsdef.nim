## The coordinate reference systems of a project, as plain data: what the
## project document keeps of them (`core/projectnif`), with no coordinate
## library behind it.

import std/[sequtils, strutils]

const MaxWktBytes* = 64 * 1024 ## the longest WKT a project keeps

type
  CrsDef* = object
    ## A coordinate reference system as the project keeps it. The code is its
    ## identity; the WKT is a snapshot of its definition, written by the library
    ## as it was and never edited. The other fields are for people.
    code*: string ## authority and code ("EPSG:2278"); "" for a system with none
    wkt*: string ## its definition (WKT2) as the library wrote it; "" when none was kept
    name*: string ## "NAD83 / Texas South Central (ftUS)"
    custom*: bool ## it has no code: a WKT of the user's, or one built from header values
    unit*: string ## the unit of its axes as a word ("usFeet"); "" when not known
    epsgVersion*: string ## the EPSG dataset version the code was looked up in ("v13.102")

  CrsOrigin* = enum
    ## Where a survey file's system came from.
    coHeader  ## the file's header says it
    coUser    ## the user chose it
    coAssumed ## taken to be the project's system

  SourceCrs* = object
    ## The system a survey file's coordinates are in, and why it is taken to be.
    def*: CrsDef
    origin*: CrsOrigin
    said*: string ## what the header said, as written ("H1500 GEODETIC DATUM ..."); "" when none

func normalCode*(code: string): string =
  ## The code with its blanks trimmed and its authority in capitals: " epsg:2278 " is
  ## "EPSG:2278". What follows the colon is kept as written.
  result = code.strip
  let colon = result.find(':')
  if colon > 0:
    result = result[0 ..< colon].toUpperAscii & result[colon .. ^1]

func wktProblem*(wkt: string): string =
  ## Why `wkt` cannot be kept in a project document: "" when it can. A system is set with
  ## this checked first.
  result = ""
  if wkt.len > MaxWktBytes:
    result = "its definition is " & $wkt.len & " bytes; a project keeps at most " &
      $MaxWktBytes

const
  MaxCrsCodeBytes* = 64 ## the longest code that is looked up, or shown in words
  MaxCrsChoices* = 32   ## survey files whose system the user chose by hand, kept at once

type
  CrsFor* = enum
    ## What a system that was looked up is to become.
    cfProject ## the project's system (or the run's, when no project is open)
    cfFile    ## a survey file's, chosen by hand

  CrsChoice* = object
    ## A system the user chose for a survey file, or took back.
    path*: string ## the survey file
    code*: string ## the system's code ("EPSG:4267"); not read when `byHand` is false
    byHand*: bool ## true: `code` is the user's; false: back to what the headers say

  ImportCrs* = object
    ## The systems the user chose by hand for survey files, kept while the program
    ## runs, the oldest dropped past `MaxCrsChoices`.
    files*: seq[tuple[path: string; def: CrsDef]]

func chosenFor*(c: ImportCrs; path: string; def: var CrsDef): bool =
  ## Whether the user chose a system for the survey file `path`; it is put in `def`.
  for f in c.files:
    if f.path == path:
      def = f.def
      return true

proc choose*(c: var ImportCrs; path: string; def: CrsDef): string =
  ## Keeps `def` as the system of `path`, in place of an earlier choice. The result is the
  ## file whose choice was dropped to make room (the oldest, past `MaxCrsChoices`); "" when none.
  result = ""
  for i in 0 ..< c.files.len:
    if c.files[i].path == path:
      c.files.delete(i)
      break
  c.files.add (path, def)
  if c.files.len > MaxCrsChoices:
    result = c.files[0].path
    c.files.delete(0)

proc forget*(c: var ImportCrs; path: string) =
  ## Takes the choice for `path` back: its headers say again.
  for i in 0 ..< c.files.len:
    if c.files[i].path == path:
      c.files.delete(i)
      break

func shownCode*(code: string): string =
  ## `code` as words may show it: at most `MaxCrsCodeBytes` bytes, a control character or a
  ## byte of a multi-byte character a "?" (so that a cut never leaves half a character).
  result = code[0 ..< min(code.len, MaxCrsCodeBytes)]
  for c in result.mitems:
    if c < ' ' or c >= '\x7f': c = '?'
  if code.len > MaxCrsCodeBytes: result.add "..."

func crsCodeProblem*(code: string): string =
  ## Why `code` cannot be a system's code ("EPSG:2278": an authority, a colon, a number or
  ## name): "" when it can. Another way to say a system (WKT, a PROJ string, a URN, "+" for
  ## a compound) is refused here, before anything is looked up.
  result = ""
  if code.len > MaxCrsCodeBytes or code.anyIt(it < ' ' or it == '\x7f'):
    return "it is not a coordinate system code"
  let c = normalCode(code)
  let colon = c.find(':')
  const Word = {'a' .. 'z', 'A' .. 'Z', '0' .. '9', '_', '-', '.'}
  if colon < 0:
    result = "it is not written as AUTHORITY:code, such as EPSG:2278"
  elif colon == 0 or colon == c.high or c.count(':') != 1 or
      not c.allIt(it == ':' or it in Word):
    result = "it is not a single system's code, written as AUTHORITY:code, such as EPSG:2278"

const
  Needs = "; the project needs a projected or a latitude/longitude system"
  EarthAuthorities = ["EPSG", "ESRI", "OGC"]

func crsKindProblem*(code, wkt: string): string =
  ## Why the system with this `code` and WKT2 is not one a project can be in: only a projected
  ## system or a two-dimensional latitude/longitude one, of the Earth, is. "" when it is.
  ## The library's binding gives no body, so a system of any authority other than EPSG, ESRI
  ## and OGC is taken to be of another body; the kind is read from the WKT's keyword and its
  ## axes.
  result = ""
  let auth = code[0 ..< max(code.find(':'), 0)]
  let head = wkt[0 ..< max(wkt.find('['), 0)]
  if auth notin EarthAuthorities:
    result = "its authority is " & auth.shownCode & ", which may name a system of another " &
      "body than the Earth (only EPSG, ESRI and OGC are taken)" & Needs
  else:
    case head
    of "PROJCRS", "PROJECTEDCRS":
      if wkt.count("AXIS[") != 2:
        result = "it is a three-dimensional projected system" & Needs
    of "GEOGCRS", "GEOGRAPHICCRS":
      if wkt.count("AXIS[") != 2:
        result = "it is a three-dimensional latitude/longitude system" & Needs
    of "VERTCRS", "VERTICALCRS": result = "it is a vertical system" & Needs
    of "GEODCRS", "GEODETICCRS": result = "it is a geocentric system" & Needs
    of "COMPOUNDCRS": result = "it is a compound system" & Needs
    of "ENGCRS", "ENGINEERINGCRS": result = "it is an engineering system" & Needs
    else: result = "it is no projected or latitude/longitude system" & Needs
