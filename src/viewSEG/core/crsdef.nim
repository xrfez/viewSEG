## The coordinate reference systems of a project, as plain data: what the
## project document keeps of them (`core/projectnif`), with no coordinate
## library behind it.

import std/strutils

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

const MaxCrsChoices* = 32 ## survey files whose system the user chose by hand, kept at once

type
  CrsFor* = enum
    ## What a system that was looked up is to become.
    cfProject ## the project's system (or the run's, when no project is writable)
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

proc choose*(c: var ImportCrs; path: string; def: CrsDef) =
  ## Keeps `def` as the system of `path`, in place of an earlier choice.
  for i in 0 ..< c.files.len:
    if c.files[i].path == path:
      c.files.delete(i)
      break
  c.files.add (path, def)
  if c.files.len > MaxCrsChoices:
    c.files.delete(0)

proc forget*(c: var ImportCrs; path: string) =
  ## Takes the choice for `path` back: its headers say again.
  for i in 0 ..< c.files.len:
    if c.files[i].path == path:
      c.files.delete(i)
      break
