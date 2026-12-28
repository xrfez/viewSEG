## The layer rules of docs/architecture.md: only `ui/` may know the GUI toolkit,
## and the lower layers never import the ones above them. Checked from the import
## statements of every module under src/viewSEG/.
##
## Only core/tiffpixels.nim imports nimJPEGio. Disabling jpegUsers missed an import in view/.
## Only core/tiffpixels.nim imports nimDeflate. Disabling deflateUsers missed an import in view/.
## Only core/missingpdf.nim imports nimPDFio. Disabling pdfUsers missed an import in view/.
##
## parseSSDAT and parseSSVIB (deps/, libraries of their own) may be imported only from
## `core/`: parseSSDAT only by `core/sigdat.nim`, parseSSVIB only by `core/sigvib.nim`.
## Seen to fail: with `import parseSSDAT` planted in `src/viewSEG/view/x.nim`,
## `ssdatOnlyFromCore` names it; likewise `ssvibOnlyFromCore` for `import parseSSVIB`.
##
## `ui/imgui/uistate.nim` (the frontend's `Ui`, its fields public) is imported only by
## `ui/imgui/app.nim`, `uievents.nim` and `uicontent.nim`, and `tests/tuiparts.nim`.
## Removing the tuiparts exception flagged its import. With `import ../../ui/imgui/uistate` in
## `src/viewSEG/ui/imgui/x.nim` or `import viewSEG/ui/imgui/uistate` in another test,
## `uistateOnlyFromWiring` names it. A `{.pragma.}` after the module name is not part of
## the name: with `import uistate {.all.}` planted in `ui/imgui/lookstate.nim` (the scanner
## used to keep the pragma, so that plant passed), `uistateOnlyFromWiring` names it.
##
## And no file under src/, tests/ or tools/ imports `std/re`, `std/nre` or
## `std/pcre`: they load libpcre (PCRE1) at run time, which newer Linux
## releases no longer ship. Seen to fail: with tests/tfilesystem.nim importing
## `re` again, `noRegexEngine` names it. With `proc main*` taken out of this
## file, `testsExportMain` named it.
##
## And no file under src/viewSEG but `core/numbertext.nim` calls the standard library's
## `parseFloat` or `parseBiggestFloat` (they wrap a huge exponent). Seen to fail: with
## `strutils.parseFloat` called again in `core/units.nim`, `floatsReadOnlyByNumbertext`
## names it.

## LongRoutines records the wiring routines of 60 lines or more, from the declaration
## through the last indented line. Adding ten lines to drawUi, skipping the 60th line
## and accepting a different list each failed the check. Listing `run` at 323 after it
## measured 313 failed the check.
## Seen to fail: a column-zero line in a multiline string ended its routine early;
## a line that opened a string at column 0 was counted into the routine above it;
## routines nested in a top-level block or template body were omitted.

import std/[algorithm, assertions, macros, os, sequtils, strutils]

const
  srcDir = currentSourcePath().parentDir.parentDir / "src" / "viewSEG"
  toolkits = ["imguin", "imgui", "implot", "sdl2", "sdl3", "sdl2_nim", "sdl3_nim", "glad",
    "opengl", "glfw", "nimgl", "seaqt", "owlkettle", "windy", "boxy", "silky", "merenda",
    "stb_image"]
  # layer -> sibling layers (directories under src/viewSEG) it must not import
  forbidden = [
    ("core", @["ui", "gpu", "view", "platform", "remote"]),
    ("view", @["ui", "gpu", "platform", "remote"]),
    ("gpu", @["ui", "platform", "remote"]),
    ("platform", @["ui", "core", "view", "gpu", "remote"]),
    # agent control: a front end on core alone; only the frontend starts it
    ("remote", @["ui", "gpu", "view", "platform"])]

proc imports(text: string): seq[string] =
  ## The module paths named by the import/from/include statements in `text`,
  ## including bracketed and multi-line lists. A `{.pragma.}` after a module name
  ## is not part of the path.
  var inList = false
  for raw in text.splitLines:
    let line = raw.split('#')[0].strip
    if line.len == 0: continue
    var body: string
    if line in ["import", "include"]: # a list on the following lines
      inList = true
      continue
    if line.startsWith("import ") or line.startsWith("from ") or line.startsWith("include "):
      body = line.split(' ', 1)[1].split(" import ")[0]
    elif inList and raw.startsWith(" "):
      body = line
    else:
      inList = false
      continue
    for part in body.multiReplace(("[", ","), ("]", ","), ("\"", "")).split(','):
      # `x as y`, `x except y`, `x / y` and `pkg/x` name the same module as `x`.
      # `{.pragma.}` after a name (`import uistate {.all.}`) is not part of the name.
      var name = part.split(" as ")[0].split(" except ")[0]
      let brace = name.find('{')
      if brace >= 0: name.setLen(brace)
      name = name.replace(" ", "")
      if name.startsWith("pkg/"): name = name[4..^1]
      if name.len > 0: result.add name
    inList = line.endsWith(",") or ('[' in line and ']' notin line)

const
  rootDir = currentSourcePath().parentDir.parentDir
  pcreModules = ["re", "nre", "pcre"] ## the std modules that load libpcre

proc pcreImports(file, text: string): seq[string] =
  ## Each import in `text` of a module that loads libpcre.
  for imp in imports(text):
    if imp.replace('\\', '/').split('/')[^1] in pcreModules:
      result.add file & " imports " & imp

proc violations(layer, file, text: string, banned: openArray[string]): seq[string] =
  for imp in imports(text):
    let parts = imp.replace('\\', '/').split('/')
    if parts.anyIt(it in toolkits):
      result.add file & " (" & layer & ") imports toolkit " & imp
    for b in banned:
      # `../ui/x`, `viewSEG/ui/x`, or `ui/x` relative to src/viewSEG
      if b in parts and (parts[0] in ["..", "viewSEG"] or parts[0] == b):
        result.add file & " (" & layer & ") imports " & imp

proc libraryUsers(lib, only, file, text: string): seq[string] =
  ## Each import of the library `lib` in `text`, when `file` (relative to src/viewSEG) is
  ## not the one module `only`.
  if file.replace('\\', '/') != only:
    for imp in imports(text):
      let name = imp.replace('\\', '/')
      if name == lib or name.startsWith(lib & "/"):
        result.add file & " imports " & imp

const uistateWiring = ["src/viewSEG/ui/imgui/app.nim", "src/viewSEG/ui/imgui/uievents.nim",
  "src/viewSEG/ui/imgui/uicontent.nim"]

proc uistateUsers(file, text: string): seq[string] =
  ## Each import of `uistate` in `text`, when `file` (relative to the repository root) is not
  ## one of the wiring modules or the test of Ui fields.
  let path = file.replace('\\', '/')
  if path notin uistateWiring and path != "tests/tuiparts.nim":
    for imp in imports(text):
      if imp.replace('\\', '/').split('/')[^1] == "uistate":
        result.add file & " imports " & imp

proc ssdatUsers(file, text: string): seq[string] =
  ## parseSSDAT: only `core/sigdat.nim` reads a `.dat` signature file.
  libraryUsers("parseSSDAT", "core/sigdat.nim", file, text)

proc ssvibUsers(file, text: string): seq[string] =
  ## parseSSVIB: only `core/sigvib.nim` reads a `.vib` signature file.
  libraryUsers("parseSSVIB", "core/sigvib.nim", file, text)

proc jpegUsers(file, text: string): seq[string] {.inline.} =
  libraryUsers("nimJPEGio", "core/tiffpixels.nim", file, text)

proc deflateUsers(file, text: string): seq[string] {.inline.} =
  libraryUsers("nimDeflate", "core/tiffpixels.nim", file, text)

proc pdfUsers(file, text: string): seq[string] {.inline.} =
  libraryUsers("nimPDFio", "core/missingpdf.nim", file, text)

proc projUsers(file, text: string): seq[string] =
  ## nimProjStatic: only `core/coords.nim` imports the coordinate library.
  libraryUsers("nimProjStatic", "core/coords.nim", file, text)

proc codeOf(line: string): string =
  ## `line` without a trailing comment: a `#` inside a string literal does not start one.
  var inString = false
  var i = 0
  while i < line.len:
    let c = line[i]
    if inString:
      if c == '\\':
        inc i
      elif c == '"':
        inString = false
    elif c == '"':
      inString = true
    elif c == '#':
      return line.substr(0, i - 1)
    inc i
  line

proc stdFloatCalls(file, text: string): seq[string] =
  ## Each identifier in `text` that is the standard library's `parseFloat` or
  ## `parseBiggestFloat` as Nim reads names (case after the first letter and underscores
  ## do not matter; a comment excepted): they wrap a huge exponent, so
  ## `core/numbertext.nim` is the one place that reads a float from text.
  for raw in text.splitLines:
    let line = codeOf(raw)
    var at = 0
    while at < line.len:
      if line[at] in IdentStartChars:
        var stop = at
        while stop < line.len and line[stop] in IdentChars:
          inc stop
        let word = line.substr(at, stop - 1)
        for name in ["parseFloat", "parseBiggestFloat"]:
          if word[0] == name[0] and cmpIgnoreStyle(word, name) == 0:
            result.add file & " calls " & name
        at = stop
      else:
        inc at

const
  LongRoutines = [
    ("app.nim", "runWindow", 305), ("uicontent.nim", "drawUi", 377),
    ("uievents.nim", "onActions", 101), ("uievents.nim", "onShellEvent", 101)]

type Routine = (string, string, int)

proc multilineStringLines(text: string): seq[bool] {.compileTime.} =
  # A line is a string line only when it starts inside a string. The line that opens a
  # string is judged by its indentation like any other line.
  var inTriple = false
  var blockCommentDepth = 0
  for line in text.splitLines:
    let inLine = inTriple
    var i = 0
    while i < line.len:
      if blockCommentDepth > 0:
        if line.continuesWith("#[", i):
          inc blockCommentDepth
          i += 2
        elif line.continuesWith("]#", i):
          dec blockCommentDepth
          i += 2
        else:
          inc i
      elif not inTriple and line.continuesWith("##[", i):
        blockCommentDepth = 1
        i += 3
      elif not inTriple and line.continuesWith("#[", i):
        blockCommentDepth = 1
        i += 2
      elif inTriple:
        if line.continuesWith("\"\"\"", i):
          inTriple = false
          i += 3
        else:
          inc i
      elif line[i] == '#':
        break
      elif line.continuesWith("\"\"\"", i):
        inTriple = true
        i += 3
      elif line[i] == '"':
        inc i
        while i < line.len and line[i] != '"':
          if line[i] == '\\': inc i
          inc i
        if i < line.len: inc i
      else:
        inc i
    result.add inLine

proc measure(stmts: NimNode; file: string; lines: seq[string]; stringLines: seq[bool];
    found: var seq[Routine]) {.compileTime.} =
  # Visit both sides of platform switches. Local routines count towards their parent.
  for stmt in stmts:
    case stmt.kind
    of nnkWhenStmt:
      for branch in stmt:
        measure(branch[^1], file, lines, stringLines, found)
    of nnkBlockStmt, nnkStaticStmt:
      measure(stmt[^1], file, lines, stringLines, found)
    of nnkProcDef, nnkFuncDef, nnkTemplateDef, nnkIteratorDef, nnkMethodDef,
        nnkConverterDef, nnkMacroDef:
      if stmt.kind == nnkTemplateDef:
        measure(stmt[^1], file, lines, stringLines, found)
      let start = stmt.lineInfoObj
      var last = start.line
      for i in start.line..<lines.len:
        let line = lines[i]
        if stringLines[i]:
          last = i + 1
        elif not line.isEmptyOrWhitespace:
          if line.indentation > start.column:
            last = i + 1
          elif not line.strip.startsWith('#'):
            break
      let length = last - start.line + 1
      if length >= 60:
        found.add (file, stmt.name.repr, length)
    else:
      discard

proc longRoutinesIn(file, text: string): seq[Routine] {.compileTime.} =
  result = @[]
  let lines = text.splitLines
  measure(parseStmt(text), file, lines, multilineStringLines(text), result)

func lengthsMatch(found, listed: openArray[Routine]): bool =
  found.sorted == listed.sorted

proc main*() =

  block routineLengthsAreExact:
    const
      body = "    discard\n".repeat(58)
      sample = "when false:\n  proc draw*() =\n" & body &
        "    # end\n\nelse:\n  proc short() =\n" & body
      found = longRoutinesIn("part.nim", sample)
      exact = ("part.nim", "draw", 60)
    doAssert found == @[exact], "missed a 60-line routine under when"
    doAssert lengthsMatch(found, [exact])
    doAssert not lengthsMatch(found, [("other.nim", "draw", 60)]), "lost the file"
    doAssert not lengthsMatch(found, []), "accepted a new long routine"
    doAssert not lengthsMatch(found, [("part.nim", "draw", 59)]), "accepted growth"
    doAssert not lengthsMatch(found, [("part.nim", "draw", 61)]), "accepted shrinkage"
    doAssert not lengthsMatch([], [exact]), "accepted a stale length"
    doAssert not lengthsMatch(found, [exact, exact]), "lost an overload"

  block routineLengthsIncludeStringsAndModuleBlocks:
    const
      nestedBody = "    discard\n".repeat(59)
      stringSample = "proc stringBlock() =\n  let text = \"\"\"\nleft edge\n  \"\"\"\n" &
        "  discard\n".repeat(58)
      blockSample = "block:\n  proc blockRoutine() =\n" & nestedBody
      commentSample = "proc commentBlock() =\n" & "  discard\n".repeat(58) &
        "#[\n  #[ nested ]#\n  \"\"\"\n]#\necho \"after comment\"\n"
      tripleStringCommentSample = "proc tripleStringComment() =\n" &
        "  let text = \"\"\"\n#[ text\n  \"\"\"\n" & "  discard\n".repeat(58)
      docCommentSample = "proc docComment() =\n" & "  discard\n".repeat(58) &
        "##[\n  \"\"\"\n]##\necho \"after comment\"\n"
      staticSample = "static:\n  proc staticRoutine() =\n" & nestedBody
      templateSample = "template wrapper() =\n  proc templateRoutine() =\n" & nestedBody
      stringFound = longRoutinesIn("part.nim", stringSample)
      blockFound = longRoutinesIn("part.nim", blockSample)
      commentFound = longRoutinesIn("part.nim", commentSample)
      tripleStringCommentFound = longRoutinesIn("part.nim", tripleStringCommentSample)
      docCommentFound = longRoutinesIn("part.nim", docCommentSample)
      staticFound = longRoutinesIn("part.nim", staticSample)
      templateFound = longRoutinesIn("part.nim", templateSample)
    doAssert stringFound == @[("part.nim", "stringBlock", 62)],
      "stopped a routine inside a column-zero multiline string: " & $stringFound
    doAssert blockFound == @[ ("part.nim", "blockRoutine", 60)],
      "missed a routine inside a module-level block: " & $blockFound
    # Seen to fail: nnkStaticStmt did not recurse into its module-level body.
    doAssert staticFound == @[ ("part.nim", "staticRoutine", 60)],
      "missed a routine inside a module-level static block: " & $staticFound
    # Seen to fail: the quote inside the block comment hid the top-level echo as a string.
    doAssert commentFound == @[ ("part.nim", "commentBlock", 62)],
      "counted a triple quote inside a block comment as a string: " & $commentFound
    # Seen to fail: #[ inside a triple-quoted string opened a block comment.
    doAssert tripleStringCommentFound == @[ ("part.nim", "tripleStringComment", 62)],
      "treated #[ inside a triple-quoted string as a block comment: " &
      $tripleStringCommentFound
    # Seen to fail: ##[ was treated as a line comment, so its triple quote opened a string.
    doAssert docCommentFound == @[ ("part.nim", "docComment", 61)],
      "counted a triple quote inside a doc block comment as a string: " & $docCommentFound
    doAssert templateFound == @[
      ("part.nim", "templateRoutine", 60), ("part.nim", "wrapper", 61)],
      "missed a routine inside a top-level template body: " & $templateFound

  block columnZeroStringOpenedOutsideRoutine:
    # A line that opens a triple-quoted string at column 0 ends the routine above it,
    # and so do the lines of that string: only a string opened inside a routine is its part.
    # Seen to fail: each of the three samples, with the string-line marking restored.
    const
      body = "  discard\n".repeat(58)
      constSample = "proc before() =\n" & body &
        "const usage = \"\"\"\nleft edge\n\"\"\"\n"
      procSample = "proc before() =\n" & body &
        "proc tail*(): string = \"\"\"\nhi\n\"\"\"\n"
      echoSample = "proc before() =\n" & body & "echo \"\"\"hi\"\"\"\n"
      constFound = longRoutinesIn("part.nim", constSample)
      procFound = longRoutinesIn("part.nim", procSample)
      echoFound = longRoutinesIn("part.nim", echoSample)
    var problems: seq[string]
    if constFound.len > 0: problems.add "a const string: " & $constFound
    if procFound.len > 0: problems.add "a proc with a string: " & $procFound
    if echoFound.len > 0: problems.add "an echo with a string: " & $echoFound
    doAssert problems.len == 0,
      "counted a column-zero string into the routine above: " & $problems

  block longUiRoutines:
    const found = block:
      var rows: seq[Routine] = @[]
      for file in uistateWiring:
        rows.add longRoutinesIn(file.extractFilename, staticRead(rootDir / file))
      rows
    doAssert lengthsMatch(found, LongRoutines),
      "Move the work into its part. Keep LongRoutines exact for routines of 60 lines or more." &
      "\nMeasured " & $found.sorted & "\nListed " & $LongRoutines

  block layerRules:
    var problems: seq[string]
    for (layer, banned) in forbidden:
      let dir = srcDir / layer
      if not dirExists(dir): continue
      for file in walkDirRec(dir):
        if file.endsWith(".nim"):
          problems.add violations(layer, file.relativePath(srcDir), readFile(file), banned)
    doAssert problems.len == 0, "layer rule broken:\n  " & problems.join("\n  ")

  block checkerCatchesViolations:
    let bad = "import std/os\nimport ../ui/imgui/app, imguin/cimgui\nfrom ../gpu/textures import x\n" &
      "import\n  std/strutils,\n  ../platform/theme\n"
    let found = violations("core", "bad.nim", bad, ["ui", "gpu", "view", "platform"])
    # ../ui/imgui/app twice (layer ui, toolkit imgui), imguin, ../gpu, ../platform
    doAssert found.len == 5, $found
    doAssert found.anyIt("platform/theme" in it), $found
    doAssert violations("view", "v.nim", "import sdl3_nim\nimport imguin/glad/gl\n", []).len == 2
    doAssert violations("core", "ok.nim", "import std/[os, strutils]\nimport geometry\n",
      ["ui"]).len == 0
    doAssert violations("remote", "r.nim", "import ../core/state\nimport ../ui/imgui/app\n",
      ["ui", "gpu", "view", "platform"]).len == 2 # the layer and the toolkit
    doAssert violations("core", "c.nim", "from ../remote/tools import busy\n",
      ["remote"]).len == 1

  block ssdatOnlyFromCore:
    var problems: seq[string]
    for file in walkDirRec(srcDir):
      if file.endsWith(".nim"):
        problems.add ssdatUsers(file.relativePath(srcDir), readFile(file))
    doAssert problems.len == 0,
      "only core/sigdat.nim may import parseSSDAT:\n  " & problems.join("\n  ")

  block uistateOnlyFromWiring:
    var problems: seq[string]
    for dir in ["src", "tests", "tools"]:
      for file in walkDirRec(rootDir / dir):
        if file.endsWith(".nim"):
          problems.add uistateUsers(file.relativePath(rootDir), readFile(file))
    doAssert problems.len == 0,
      "only app, uievents, uicontent and tuiparts may import uistate:\n  " & problems.join("\n  ")

  block uistateCheckerCatchesViolations:
    const app = "src/viewSEG/ui/imgui/app.nim"
    doAssert uistateUsers("src/viewSEG/ui/imgui/x.nim", "import ../../ui/imgui/uistate\n").len == 1
    doAssert uistateUsers("tests/tuiparts.nim", "from viewSEG/ui/imgui/uistate import Ui").len == 0
    doAssert uistateUsers("tests/tx.nim", "import viewSEG/ui/imgui/uistate\n").len == 1
    doAssert uistateUsers("src/viewSEG/remote/x.nim",
        "import std/os, ../ui/imgui/[a, uistate]\n").len == 1
    doAssert uistateUsers("tools/x.nim", "from viewSEG/ui/imgui/uistate import Ui\n").len == 1
    doAssert uistateUsers("src/viewSEG/ui/imgui/lookstate.nim", "import uistate\n").len == 1
    doAssert uistateUsers("src/viewSEG/ui/imgui/lookstate.nim", "import uistate {.all.}\n").len == 1
    doAssert uistateUsers("src/viewSEG/ui/imgui/x.nim", "import ./uistate {.all.}\n").len == 1
    doAssert uistateUsers("src/viewSEG/ui/imgui/x.nim", "import a, uistate {.all.}\n").len == 1
    doAssert uistateUsers(app, "import uistate {.all.}\n").len == 0
    doAssert uistateUsers(app, "import uistate, uievents\n").len == 0
    doAssert uistateUsers("src/viewSEG/ui/imgui/uievents.nim", "import uistate\n").len == 0
    doAssert uistateUsers("src/viewSEG/ui/imgui/uicontent.nim", "import uistate\n").len == 0
    doAssert uistateUsers("tests/tx.nim", "import utils/uistatelike\nimport lookstate\n").len == 0

  block ssvibOnlyFromCore:
    var problems: seq[string]
    for file in walkDirRec(srcDir):
      if file.endsWith(".nim"):
        problems.add ssvibUsers(file.relativePath(srcDir), readFile(file))
    doAssert problems.len == 0,
      "only core/sigvib.nim may import parseSSVIB:\n  " & problems.join("\n  ")

  block decodersOnlyFromTiffPixels:
    doAssert jpegUsers("view/x.nim", "import nimJPEGio\n").len == 1,
      "missed nimJPEGio import in view/"
    doAssert jpegUsers("core/tiffpixels.nim", "import nimJPEGio\n").len == 0
    doAssert deflateUsers("view/x.nim", "import nimDeflate\n").len == 1,
      "missed nimDeflate import in view/"
    doAssert deflateUsers("core/tiffpixels.nim", "import nimDeflate\n").len == 0
    var problems: seq[string] = @[]
    for file in walkDirRec(srcDir):
      if file.endsWith(".nim"):
        let path = file.relativePath(srcDir)
        let source = readFile(file)
        problems.add jpegUsers(path, source)
        problems.add deflateUsers(path, source)
    doAssert problems.len == 0, problems.join("\n")

  block pdfOnlyFromMissingPdf:
    doAssert pdfUsers("view/x.nim", "import nimPDFio\n").len == 1,
      "missed nimPDFio import in view/"
    doAssert pdfUsers("ui/imgui/x.nim", "import nimPDFio/parser\n").len == 1
    doAssert pdfUsers("core/missingpdf.nim", "import nimPDFio\n").len == 0
    var problems: seq[string] = @[]
    for file in walkDirRec(srcDir):
      if file.endsWith(".nim"):
        problems.add pdfUsers(file.relativePath(srcDir), readFile(file))
    doAssert problems.len == 0, problems.join("\n")

  block projOnlyFromCoords:
    var problems: seq[string]
    for file in walkDirRec(srcDir):
      if file.endsWith(".nim"):
        problems.add projUsers(file.relativePath(srcDir), readFile(file))
    doAssert problems.len == 0,
      "only core/coords.nim may import nimProjStatic:\n  " & problems.join("\n  ")

  block projCheckerCatchesViolations:
    doAssert projUsers("view/x.nim", "import nimProjStatic\n").len == 1
    doAssert projUsers("ui/imgui/x.nim", "import nimProjStatic/transform\n").len == 1
    doAssert projUsers("core/surveycrs.nim", "import std/os, nimProjStatic/[crs, context]\n").len == 1
    doAssert projUsers("core/coords.nim", "import nimProjStatic\nimport nimProjStatic/crs\n").len == 0
    doAssert projUsers("view/x.nim", "import ../core/coords\n").len == 0
    doAssert projUsers("view/x.nim", "import nimProjStatic as nps\n").len == 1
    doAssert projUsers("view/x.nim", "import nimProjStatic / transform\n").len == 1
    doAssert projUsers("view/x.nim", "import nimProjStatic except Coord\n").len == 1
    doAssert projUsers("view/x.nim", "import pkg/nimProjStatic\n").len == 1

  block ssdatCheckerCatchesViolations:
    doAssert ssdatUsers("view/x.nim", "import parseSSDAT\n").len == 1
    doAssert ssdatUsers("ui/imgui/x.nim", "import parseSSDAT/decode\n").len == 1
    doAssert ssdatUsers("view/x.nim", "import std/os, parseSSDAT/[types, decode]\n").len == 1
    doAssert ssdatUsers("core/sigvib.nim", "import parseSSDAT\n").len == 1
    doAssert ssdatUsers("core/signatures.nim", "import parseSSDAT/types\n").len == 1
    doAssert ssdatUsers("core/sigdat.nim", "import parseSSDAT\nimport parseSSDAT/decode\n").len == 0
    doAssert ssdatUsers("view/x.nim", "import parseSEG\nimport ../core/parseSSDATlike\n").len == 0

  block ssvibCheckerCatchesViolations:
    doAssert ssvibUsers("view/x.nim", "import parseSSVIB\n").len == 1
    doAssert ssvibUsers("ui/imgui/x.nim", "import parseSSVIB/decode\n").len == 1
    doAssert ssvibUsers("view/x.nim", "import std/os, parseSSVIB/[types, decode]\n").len == 1
    doAssert ssvibUsers("core/sigdat.nim", "import parseSSVIB\n").len == 1
    doAssert ssvibUsers("core/signatures.nim", "import parseSSVIB/types\n").len == 1
    doAssert ssvibUsers("core/sigvib.nim", "import parseSSVIB\nimport parseSSVIB/decode\n").len == 0
    doAssert ssvibUsers("view/x.nim", "import parseSEG\nimport ../core/parseSSVIBlike\n").len == 0

  block noLibraryPathProcs:
    # The signature libraries' path forms use std IO, which goes past `fs` (docs/architecture.md,
    # "Network drives"): viewSEG hands them bytes only.
    const names = ["readDat", "readDatInfo", "readDatInto", "readVib", "readVibInfo",
      "readVibInto", "writeSegy", "writeSegd", "writeSegyTo", "writeSegdTo"]
    var problems: seq[string]
    for file in walkDirRec(srcDir):
      if file.endsWith(".nim"):
        let text = readFile(file)
        for n in names:
          for sep in ["(", " "]:
            var at = text.find(n & sep)
            while at >= 0:
              let before = if at > 0: text[at - 1] else: ' '
              if before notin IdentChars and not text.substr(max(0, at - 8), at - 1).contains("proc "):
                problems.add file.relativePath(srcDir) & " calls " & n
              at = text.find(n & sep, at + 1)
    doAssert problems.len == 0, "a library path proc is called:\n  " & problems.join("\n  ")

  block floatsReadOnlyByNumbertext:
    var problems: seq[string]
    for file in walkDirRec(srcDir):
      let rel = file.relativePath(srcDir).replace('\\', '/')
      if file.endsWith(".nim") and rel != "core/numbertext.nim":
        problems.add stdFloatCalls(rel, readFile(file))
    doAssert problems.len == 0,
      "read a float with core/numbertext, not the standard library:\n  " & problems.join("\n  ")

  block floatCheckerCatchesViolations:
    doAssert stdFloatCalls("x.nim", "let v = parseFloat(s)\n").len == 1
    doAssert stdFloatCalls("x.nim", "if parseutils.parseFloat(s, v) == s.len:\n").len == 1
    doAssert stdFloatCalls("x.nim", "n = s.parseBiggestFloat(v)\n").len == 1
    doAssert stdFloatCalls("x.nim", "let v = parseFloatGuarded(s, x)\n").len == 0
    doAssert stdFloatCalls("x.nim", "let v = toFloatGuarded(s)  # not parseFloat\n").len == 0
    doAssert stdFloatCalls("x.nim", "let v = myparseFloat(s)\n").len == 0
    doAssert stdFloatCalls("x.nim", "let v = parsefloat(s)\n").len == 1
    doAssert stdFloatCalls("x.nim", "let v = parse_float(s)\n").len == 1
    doAssert stdFloatCalls("x.nim", "let v = strutils.parseFLOAT(s)\n").len == 1
    doAssert stdFloatCalls("x.nim", "let v = ParseFloat(s)\n").len == 0 # the first letter counts
    doAssert stdFloatCalls("x.nim", "let v = \"#\" & parseFloat(s)\n").len == 1

  block noRegexEngine:
    var problems: seq[string]
    for dir in ["src", "tests", "tools"]:
      for file in walkDirRec(rootDir / dir):
        if file.endsWith(".nim") or file.endsWith(".nims"):
          problems.add pcreImports(file.relativePath(rootDir), readFile(file))
    doAssert problems.len == 0, "libpcre at run time (write the match by hand):\n  " &
      problems.join("\n  ")

  block regexCheckerCatchesImports:
    doAssert pcreImports("a.nim", "import std/[os, re]\nfrom std/nre import find\n" &
      "import\n  strutils,\n  pure/re\nimport pcre\n").len == 4
    doAssert pcreImports("b.nim", "import std/[os, strutils]\nimport nre2, parseutils\n" &
      "import ../core/regions\n").len == 0

  block testsExportMain:
    ## One program imports every test and calls `main`. A file that must be
    ## its own binary says so; the runner reads the same line.
    const separateLine = "## Separate binary:"
    let testDir = currentSourcePath().parentDir
    var problems: seq[string] = @[]
    var separate = 0
    for f in walkFiles(testDir / "t*.nim"):
      let name = f.extractFilename
      if name == "tester.nim":
        continue
      let text = readFile(f)
      var head: seq[string] = @[]
      for line in text.splitLines:
        if not line.startsWith("#"):
          break
        head.add line
      var exported = false
      for line in text.splitLines:
        if line.strip.startsWith("proc main*()"):
          exported = true
          break
      if not exported:
        problems.add name & " has no exported main"
      if "when isMainModule:" notin text:
        problems.add name & " does not call main when it is the main module"
      if head.anyIt(it.startsWith(separateLine)):
        inc separate
        if head.filterIt(it.startsWith(separateLine)).join(" ").len <= separateLine.len + 1:
          problems.add name & " is a separate binary with no reason"
    let runner = readFile(testDir / "tester.nim")
    if separateLine notin runner:
      problems.add "the runner does not read `" & separateLine & "`"
    doAssert problems.len == 0, "\n" & problems.join("\n")
    doAssert separate == 8, "separate binaries: " & $separate &
      ", expected tchrome, tcorrhandle, tcrashfile, tcutfolderunread, tguiquitlog, " &
      "tlastselectcost, tmapthin and trelaunchrun"

when isMainModule:
  main()
