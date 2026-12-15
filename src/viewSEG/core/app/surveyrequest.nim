## Inputs to survey reading. A file keeps its own column choices, even when several
## files are read together. Placement uses the chosen source system after parsing.

from std/options import Option, none
from parseSEG import SpsFile, SpsOptions
from ../crsdef import SourceCrs
from ../filekinds import FileKind, fkSps
from ../survey import SurveyContent

type
  SurveyFileSpec* = object ## How to read one survey file or a prefix of it.
    path: string
    kind: FileKind
    contents: set[SurveyContent]
    options: SpsOptions
    source: Option[SourceCrs]

  SurveyRequest* = object ## Files in selection order for one read.
    files: seq[SurveyFileSpec]

func initSurveyRequest*(files: sink seq[SurveyFileSpec]): SurveyRequest {.inline.} =
  ## Keep each file's choices in the order supplied.
  SurveyRequest(files: files)

func files*(request: SurveyRequest): lent seq[SurveyFileSpec] {.inline.} =
  ## The inputs, including any repeated paths.
  request.files

func initSurveyFileSpec*(path = ""; kind = fkSps; options = SpsOptions();
    contents: set[SurveyContent] = {}; source = none(SourceCrs)): SurveyFileSpec {.inline.} =
  ## By default read SPS by letter, detecting revision and layout, with standard columns
  ## and no fixed header rows. Header probes keep raw text and names. P1 uses layout only.
  ## A door that has not looked at the file yet passes `fkUnknown`, and the job names the
  ## kind with a stage below: a map load or a join tells it from the file's first bytes, a
  ## project copy is read as the kind its import told (`SurveyCopy.kind`), and a header
  ## (`forHead`) as SPS.
  SurveyFileSpec(path: path, kind: kind, contents: contents, options: options, source: source)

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
  ## Project copies and updates keep names and let the parser skip binary lines.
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
