## Inputs to survey reading. A file keeps its own column choices, even when several
## files are read together. Placement uses the chosen source system after parsing.

import std/[options, os]
from parseSEG import ColumnProblem, Columns, SpsFile, SpsOptions, SpsPointColumns,
  SpsPointField, SpsReadAs, SpsRelationColumns, SpsRelationField, SpsRevision, `[]=`,
  check, rdSource, specPointColumns, specRelationColumns, spsAuto, sraLetter,
  sraReceivers, sraRelation, sraSources
from ../crsdef import SourceCrs
from ../filekinds import FileKind, SurveyContent, fkSps, fkSpsRelation, namedKind, xRecordDomain

type
  SpsChoices* = object ## How to read one SPS file. The default follows the specification.
    revision: SpsRevision
    pointColumns: Option[SpsPointColumns]
    relationColumns: Option[SpsRelationColumns]
    headerLines: int
    readAs: SpsReadAs

  SurveyFileSpec* = object ## How to read one survey file or a prefix of it.
    path: string
    kind: FileKind
    contents: set[SurveyContent]
    options: SpsOptions
    source: Option[SourceCrs]

  SurveyImportMode* = enum ## How a project import incorporates the files it reads.
    simMerge               ## Update the stations named and replace each supplied relation domain.
    simOverwrite           ## Replace the entire held survey with this import.

  SurveyRequest* = object ## Files in selection order and the project import mode.
    files: seq[SurveyFileSpec]
    mode: SurveyImportMode

func initSpsChoices*(revision = spsAuto; pointColumns = none(SpsPointColumns);
    relationColumns = none(SpsRelationColumns); headerLines: Natural = 0;
    readAs = sraLetter): SpsChoices {.inline.} =
  ## Describe a file independently of its layout and the records each stage retains.
  ## Check any supplied maps with `problems` before using the choices.
  SpsChoices(revision: revision, pointColumns: pointColumns, relationColumns: relationColumns,
    headerLines: headerLines, readAs: readAs)

func revision*(c: SpsChoices): SpsRevision {.inline.} =
  ## The selected revision, or `spsAuto` to detect it at each read.
  c.revision

func pointColumns*(c: SpsChoices): lent Option[SpsPointColumns] {.inline.} =
  ## The station ranges. A missing map uses the revision's standard columns.
  c.pointColumns

func relationColumns*(c: SpsChoices): lent Option[SpsRelationColumns] {.inline.} =
  ## The relation ranges. A missing map uses the revision's standard columns.
  c.relationColumns

func headerLines*(c: SpsChoices): int {.inline.} =
  ## Number of initial lines reserved for the header.
  c.headerLines

func readAs*(c: SpsChoices): SpsReadAs {.inline.} =
  ## Use record letters or force one kind for every row after the fixed header.
  c.readAs

func withColumns*(c: SpsChoices; field: SpsPointField; columns: Columns;
    revision: SpsRevision): SpsChoices =
  ## Replace one point range, starting a missing map at the preview revision's specification.
  ## The first typed range keeps that revision when none is chosen yet, so a later read
  ## does not detect again. An already chosen revision stays. The caller supplies the
  ## preview's resolved revision. Use `Columns()` to omit the field.
  ## Call `problems` to check the resulting choices.
  result = c
  if result.revision == spsAuto:
    result.revision = revision
  var points = c.pointColumns.get(specPointColumns(revision))
  points[field] = columns
  result.pointColumns = some(points)

func withColumns*(c: SpsChoices; field: SpsRelationField; columns: Columns;
    revision: SpsRevision): SpsChoices =
  ## Replace one relation range, starting a missing map at the preview revision's specification.
  ## The first typed range keeps that revision when none is chosen yet, so a later read
  ## does not detect again. An already chosen revision stays. The caller supplies the
  ## preview's resolved revision. Use `Columns()` to omit the field.
  ## Call `problems` to check the resulting choices.
  result = c
  if result.revision == spsAuto:
    result.revision = revision
  var links = c.relationColumns.get(specRelationColumns(revision))
  links[field] = columns
  result.relationColumns = some(links)

func backToSpecification*(choices: SpsChoices): SpsChoices {.inline.} =
  ## Restore the specification's ranges and clear the fixed header count.
  ## Preserve the revision and Read as. The caller stores the explicit edit.
  initSpsChoices(revision = choices.revision, readAs = choices.readAs)

func atSpecification*(c: SpsChoices): bool =
  ## Whether Back would leave the ranges and header count unchanged.
  let points = specPointColumns(c.revision)
  let links = specRelationColumns(c.revision)
  result = c.headerLines == 0 and c.pointColumns.get(points) == points and
    c.relationColumns.get(links) == links

func problems*(c: SpsChoices): seq[ColumnProblem] =
  ## All issues with the chosen ranges under this record rule. Empty means usable.
  result = @[]
  if c.pointColumns.isSome: result.add c.pointColumns.get.check(c.readAs)
  if c.relationColumns.isSome: result.add c.relationColumns.get.check(c.readAs)

func initSurveyRequest*(files: sink seq[SurveyFileSpec];
    mode = simMerge): SurveyRequest {.inline.} =
  ## Keep each file's choices in the order supplied. A project import merges by default.
  SurveyRequest(files: files, mode: mode)

func files*(request: SurveyRequest): lent seq[SurveyFileSpec] {.inline.} =
  ## The inputs, including any repeated paths.
  request.files

func mode*(request: SurveyRequest): SurveyImportMode {.inline.} =
  ## The mode used when publishing the files into a project.
  request.mode

template importChoices*(chosen: Option[SpsChoices]; kept: SpsChoices): SpsChoices =
  ## Use supplied choices, including explicit standard choices. Evaluate the project's
  ## lookup only for an input with no choices; the lookup defaults to the specification.
  block:
    let supplied = chosen
    if supplied.isSome: supplied.get else: kept

func namesXRecords(spec: SurveyFileSpec): bool =
  result = false
  if spec.kind == fkSps and xRecordDomain(spec.path) == rdSource:
    case spec.options.readAs
    of sraLetter: result = namedKind(spec.path) == fkSpsRelation
    of sraRelation: result = true
    of sraReceivers, sraSources: discard

func relationConflict*(first, second: string): string =
  ## Names both files supplying X records in the refusal of a survey import.
  "Name one relation file: " & first.extractFilename & " and " & second.extractFilename &
    " both hold relations"

proc noteX*(first: var string; path: string; supplied: bool): string =
  ## Remembers the first path supplying source-domain relations in this import.
  ## Returns the refusal for a different supplier, or an empty string.
  result = ""
  if supplied:
    if first.len > 0 and first != path:
      result = relationConflict(first, path)
    else:
      first = path

func relationProblem*(request: SurveyRequest): string =
  ## Refuses two X names under the standard reading or two inputs known to supply X by
  ## their reading choices. Returns an empty string when there is no preflight conflict.
  ## Import workers also check which records each file actually supplies.
  result = ""
  var first = ""
  for spec in request.files:
    if spec.namesXRecords:
      if first.len > 0:
        return relationConflict(first, spec.path)
      first = spec.path

func initSurveyFileSpec*(path = ""; kind = fkSps; choices = SpsChoices();
    contents: set[SurveyContent] = {}; source = none(SourceCrs)): SurveyFileSpec {.inline.} =
  ## By default read SPS by letter, detecting revision and layout, with standard columns
  ## and no fixed header rows. Header probes keep raw text and names. P1 uses layout only.
  ## A door that has not looked at the file yet passes `fkUnknown`, and the job names the
  ## kind after inspecting the file. A header probe (`forHead`) uses SPS.
  let options = SpsOptions(revision: choices.revision, pointColumns: choices.pointColumns,
    relationColumns: choices.relationColumns, headerLines: choices.headerLines,
    readAs: choices.readAs)
  result = SurveyFileSpec(path: path, kind: kind, contents: contents, options: options,
      source: source)

func choices*(spec: SurveyFileSpec): SpsChoices =
  ## SPS choices without stage policy or detected layout. Use the initial spec before
  ## later chunks inherit the first chunk's revision and skip the header.
  let o = spec.options
  result = initSpsChoices(revision = o.revision, pointColumns = o.pointColumns,
    relationColumns = o.relationColumns, headerLines = o.headerLines, readAs = o.readAs)

func withPath*(spec: SurveyFileSpec; path: string): SurveyFileSpec {.inline.} =
  ## The same choices, read from `path`: an import's original found again, a
  ## project's copy or the temporary that becomes it.
  result = spec
  result.path = path

func retained(spec: SurveyFileSpec; kind: FileKind;
    keepRaw, keepNames, skipBinary: bool): SurveyFileSpec {.inline.} =
  ## The description with a stage's record retention and binary policy, read as
  ## `kind`. Columns, header rows, read-as, revision and layout stay the door's.
  result = spec
  result.kind = kind
  result.options.keepRaw = keepRaw
  result.options.keepNames = keepNames
  result.options.skipBinary = skipBinary

func forMap*(spec: SurveyFileSpec; kind: FileKind): SurveyFileSpec {.inline.} =
  ## Map loads, joins, geometry rereads and the O file's header omit raw records and
  ## numeric names. The map and join workers blank binary lines before parsing.
  spec.retained(kind, keepRaw = false, keepNames = false, skipBinary = false)

func forCopy*(spec: SurveyFileSpec; kind: FileKind): SurveyFileSpec {.inline.} =
  ## Project imports and updates keep names and let the parser skip binary lines.
  spec.retained(kind, keepRaw = false, keepNames = true, skipBinary = true)

func forHead*(spec: SurveyFileSpec): SurveyFileSpec {.inline.} =
  ## A join reusing mapped relations reads the header without raw station records.
  spec.retained(fkSps, keepRaw = false, keepNames = true, skipBinary = false)

func path*(spec: SurveyFileSpec): lent string {.inline.} =
  ## Source name for diagnostics, empty for an anonymous header.
  spec.path

func kind*(spec: SurveyFileSpec): FileKind {.inline.} =
  ## The format identified by the caller.
  spec.kind

func contents*(spec: SurveyFileSpec): set[SurveyContent] {.inline.} =
  ## Selected R, S, X or O records. An empty set leaves detection to the reader.
  spec.contents

func options*(spec: SurveyFileSpec): lent SpsOptions {.inline.} =
  ## Revision, text layout, optional point and relation ranges, header lines and read-as,
  ## together with the record retention and binary line policy.
  spec.options

func source*(spec: SurveyFileSpec): lent Option[SourceCrs] {.inline.} =
  ## The chosen coordinate system, if any. A missing choice leaves the headers in charge.
  spec.source

proc afterFirstChunk*(spec: var SurveyFileSpec; first: SpsFile) =
  ## Keep the first chunk's revision and layout for every later chunk. Header rows
  ## belong only to the beginning of the file.
  spec.options.revision = first.revision
  spec.options.layout = first.layout
  spec.options.forceLayout = true
  spec.options.headerLines = 0
