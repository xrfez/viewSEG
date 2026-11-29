## The coordinate reference systems of a project, as plain data: what the
## project document keeps of them (`core/projectnif`), with no coordinate
## library behind it.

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

func wktProblem*(wkt: string): string =
  ## Why `wkt` cannot be kept in a project document: "" when it can. A system is set with
  ## this checked first.
  result = ""
  if wkt.len > MaxWktBytes:
    result = "its definition is " & $wkt.len & " bytes; a project keeps at most " &
      $MaxWktBytes
