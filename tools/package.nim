## Assembles viewSEG's release folders and archives from binaries already built.
## `nim package` (config.nims) builds the binaries, then runs this:
##
##   nim r tools/package.nim --root:<repo> --nim:<nim compiler> [--out:<dir>]
##     [--linux:<viewSEG binary>] [--windows:<viewSEG.exe>]
##
## For each binary given it writes `<out>/viewSEG-<version>-<os>-x64/` (the layout
## of docs/building.md, "Packaging") and its archive next to it: `.tar.gz` for Linux,
## `.zip` for Windows. The Windows folder also holds `viewSEG.pdb`, taken from beside
## the given `viewSEG.exe`. A missing PDB stops Windows packaging before the previous
## release folder or archive is replaced.
## `<out>` defaults to `<repo>/dist`; the version comes from
## viewSEG.nimble. An earlier folder or archive of the same name is replaced, so
## running it twice gives the same result.
##
## Every input must exist or the run stops with an error; only the optional
## licences (`required = false` below) may be missing, and the generated
## licences/README.md lists them. Nothing here touches the network or writes
## outside `<out>`; the git queries are read-only (`--no-optional-locks`).

import std/[json, os, osproc, parseopt, strutils]

type
  Target = object
    os: string     ## "linux" or "windows"
    binary: string ## the built executable
    exeName: string

  Licence = object
    component, licence: string
    source: string ## absolute path of the licence file
    dest: string   ## file name under licences/
    windowsOnly, required: bool

  Packager = object
    root, outDir, version, nimExe: string

const
  Arch = "x64"
  TopLevel* = ["vendormaps", "config", "assets", "logs", "licences", "docs", "grids"]
    ## the folders of every release, beside the executable. `grids` holds
    ## `grids/README.md` (no grid data file is shipped).
  EpsgAboutLine* =
    "EPSG Dataset v13.102, owned by IOGP, used under its Terms of Use (see licences/)"
    ## The short acknowledgement Help > About also shows.
  EpsgAcknowledgement* =
    "The EPSG Geodetic Parameter Dataset embedded in viewSEG is owned by IOGP " &
    "(International Association of Oil and Gas Producers) and used under its Terms of Use " &
    "(see licences/)."
    ## The ownership acknowledgement, the same words as Help > About.
  EpsgTermsPointer* =
    "The EPSG Geodetic Parameter Dataset embedded in viewSEG is owned by IOGP " &
    "(International Association of Oil and Gas Producers) and used under its Terms of Use, " &
    "which are passed on to you in nimProjStatic-THIRD-PARTY.md (section 'EPSG Geodetic " &
    "Parameter Dataset'); see https://epsg.org/terms-of-use.html."
    ## Points at the verbatim terms copied into the licences text and into THIRD-PARTY.md.

proc fail(msg: string) {.noreturn.} =
  quit "package: error: " & msg, QuitFailure

proc warn(msg: string) =
  stderr.writeLine "package: warning: " & msg

proc requireFile(path, what: string) =
  if not fileExists(path):
    fail what & " not found: " & path

proc requireDir(path, what: string) =
  if not dirExists(path):
    fail what & " not found: " & path

proc nimbleVersion(root: string): string =
  result = ""
  let nimble = root / "viewSEG.nimble"
  requireFile(nimble, "viewSEG.nimble")
  for line in lines(nimble):
    if result.len == 0 and line.startsWith("version"):
      result = line.split('=', 1)[1].strip.strip(chars = {'"'})
  if result.len == 0:
    fail "no version line in " & nimble

proc git(dir: string; args: varargs[string]): string =
  ## Output of a read-only git query in `dir`, or "" when git or the repository
  ## is missing.
  result = ""
  if findExe("git").len > 0 and dirExists(dir):
    var cmd = "git --no-optional-locks -C " & quoteShell(dir)
    for a in args:
      cmd.add " " & quoteShell(a)
    let (output, code) = execCmdEx(cmd, options = {poUsePath})
    if code == 0:
      result = output.strip

proc revision(dir: string; paths: varargs[string]): string =
  ## `<commit>` of the checkout in `dir`, `+dirty` when `paths` (or the whole
  ## tree) have uncommitted changes; "unknown" without git.
  let commit = git(dir, "rev-parse", "HEAD")
  if commit.len == 0:
    result = "unknown"
  else:
    result = commit
    if git(dir, @["status", "--porcelain", "--"] & @paths).len > 0:
      result.add " +dirty"

proc lockedCommit(root, name: string): string =
  ## The commit atlas.lock pins for `name`, or "".
  result = ""
  let lock = root / "atlas.lock"
  if fileExists(lock):
    let items = parseFile(lock){"items"}
    if items != nil and items.hasKey(name):
      result = items[name]{"commit"}.getStr

proc zigLibDir(): string =
  ## zig's lib directory (libc++, mingw-w64 sources), or "" without zig.
  result = ""
  if findExe("zig").len > 0:
    let (output, code) = execCmdEx("zig env", options = {poUsePath})
    if code == 0:
      for line in output.splitLines:
        let s = line.strip
        if s.startsWith(".lib_dir"):
          result = s.split('"')[1]

proc licences(p: Packager): seq[Licence] =
  ## What is linked into the binaries or bundled with them, and where each
  ## licence comes from. Add a row when a library is linked or bundled.
  let
    imgui = p.root / "deps/imguin/src/imguin/private"
    nimHome = p.nimExe.parentDir.parentDir
    zig = zigLibDir()
  func row(component, licence, source, dest: string; required = true;
      windowsOnly = false): Licence =
    Licence(component: component, licence: licence, source: source, dest: dest,
      required: required, windowsOnly: windowsOnly)
  result = @[
    row("viewSEG", "MIT", p.root / "LICENSE", "viewSEG-LICENSE.txt"),
    row("parseSEG", "MIT", p.root / "deps/parseSEG/LICENSE",
        "parseSEG-LICENSE.txt"),
    row("processSEG", "MIT", p.root / "deps/processSEG/LICENSE",
      "processSEG-LICENSE.txt",
      required = false),
    row("SDL 3", "zlib", p.root / "deps/sdl3/src/sdl3_nim/private/SDL3/LICENSE.txt",
      "SDL3-LICENSE.txt"),
    row("sdl3_nim (SDL 3 bindings)", "MIT", p.root / "deps/sdl3/LICENSE",
      "sdl3_nim-LICENSE.txt"),
    row("Dear ImGui", "MIT", imgui / "cimgui/imgui/LICENSE.txt",
        "DearImGui-LICENSE.txt"),
    row("cimgui", "MIT", imgui / "cimgui/LICENSE", "cimgui-LICENSE.txt"),
    row("ImPlot", "MIT", imgui / "cimplot/implot/LICENSE",
        "ImPlot-LICENSE.txt"),
    row("cimplot", "MIT", imgui / "cimplot/LICENSE", "cimplot-LICENSE.txt"),
    row("imguin (Dear ImGui bindings)", "MIT", p.root / "deps/imguin/LICENSE",
      "imguin-LICENSE.txt"),
    row("glad OpenGL loader (generated, in imguin)",
      "public domain / Apache-2.0", "",
      "glad-LICENSE.txt", required = false),
    row("SQLite", "public domain", p.root / "third_party/sqlite3/LICENSE",
      "SQLite-LICENSE.txt"),
    row("nimJPEGio", "MIT", p.root / "deps/nimjpegio/LICENSE",
      "nimJPEGio-LICENSE.txt"),
    row("nimDeflate", "MIT", p.root / "deps/nimdeflate/LICENSE",
      "nimDeflate-LICENSE.txt"),
    row("nimPDFio", "MIT", p.root / "deps/nimpdfio/LICENSE",
      "nimPDFio-LICENSE.txt"),
    row("nimProjStatic", "MIT", p.root / "deps/nimProjStatic/LICENSE",
      "nimProjStatic-LICENSE.txt"),
    row("PROJ 9.9.0, EPSG Geodetic Parameter Dataset v13.102 (IOGP), libtiff 4.7.1, " &
      "zlib 1.3.1 (inside nimProjStatic)",
      "MIT / EPSG Terms of Use / libtiff / zlib",
      p.root / "deps/nimProjStatic/THIRD-PARTY.md",
      "nimProjStatic-THIRD-PARTY.md"),
    row("Arraymancer (laser CPU detection)", "Apache-2.0",
      p.root / "deps/arraymancer/LICENSE", "Arraymancer-LICENSE.txt"),
    row("Nim runtime and standard library", "MIT", nimHome / "copying.txt",
      "Nim-LICENSE.txt", required = false),
    row("LLVM libc++ (static, from zig)", "Apache-2.0 WITH LLVM-exception",
      (if zig.len > 0: zig / "libcxx/LICENSE.TXT" else: ""),
          "libcxx-LICENSE.txt",
      required = false, windowsOnly = true),
    row("LLVM libc++abi (static, from zig)", "Apache-2.0 WITH LLVM-exception",
      (if zig.len > 0: zig / "libcxxabi/LICENSE.TXT" else: ""),
          "libcxxabi-LICENSE.txt",
      required = false, windowsOnly = true),
    row("LLVM libunwind (static, from zig)", "Apache-2.0 WITH LLVM-exception",
      (if zig.len > 0: zig / "libunwind/LICENSE.TXT" else: ""),
          "libunwind-LICENSE.txt",
      required = false, windowsOnly = true),
    row("mingw-w64 runtime (static, from zig)", "ZPL-2.1 and others",
      (if zig.len > 0: zig / "libc/mingw/COPYING" else: ""),
          "mingw-w64-COPYING.txt",
      required = false, windowsOnly = true)]

proc checkBinary(t: Target) =
  ## The binary exists and is an executable for `t.os` (ELF or PE).
  requireFile(t.binary, t.os & " binary")
  var f = open(t.binary)
  var magic = newString(4)
  let n = f.readChars(toOpenArray(magic, 0, 3))
  f.close()
  let want = if t.os == "windows": "MZ" else: "\x7FELF"
  if n < want.len or not magic.startsWith(want):
    fail t.binary & " is not a " & t.os & " executable"

proc copyMaps(src, dest: string; seen: var seq[string]) =
  ## Copies the `*.nif` maps of `src` into `dest`, flat (parseSEG does not
  ## search subfolders). The shipped maps live in parseSEG and here: a second
  ## copy of the same bytes is skipped, two different maps of one name are an error.
  for f in walkFiles(src / "*.nif"):
    let name = f.extractFilename
    if name in seen:
      if readFile(f) != readFile(dest / name):
        fail "two different vendor maps named " & name & " (" & src & ")"
      continue
    seen.add name
    copyFile(f, dest / name)

proc writeVendormaps(p: Packager; dir: string) =
  let
    parseSEGMaps = p.root / "deps/parseSEG/vendormaps"
    ownMaps = p.root / "vendormaps"
  requireDir(parseSEGMaps, "parseSEG's vendormaps/")
  requireFile(ownMaps / "README.md", "vendormaps/README.md")
  requireFile(ownMaps / "WRITING-A-MAP.md", "vendormaps/WRITING-A-MAP.md")
  let dest = dir / "vendormaps"
  createDir(dest)
  var seen: seq[string]
  copyMaps(parseSEGMaps, dest, seen)
  copyMaps(ownMaps, dest, seen)
  copyFile(ownMaps / "README.md", dest / "README.md")
  copyFile(ownMaps / "WRITING-A-MAP.md", dest / "WRITING-A-MAP.md")

func epsgTermsParagraph(thirdParty: string): string =
  ## The EPSG Terms of Use prose quoted in nimProjStatic's THIRD-PARTY.md, without
  ## the quote marks: the same words as the terms passed on to a recipient.
  let text = thirdParty.replace("\r\n", "\n")
  let start = text.find("> In this document the following definitions of terms apply:")
  if start < 0: return ""
  var lines: seq[string] = @[]
  for line in text[start .. ^1].splitLines:
    if line.startsWith("> "):
      lines.add line[2 .. ^1]
    elif line.strip == ">":
      lines.add ""
    elif lines.len > 0:
      break
  lines.join("\n").strip

const ConusGrid* = "us_noaa_conus.tif"

proc writeGrids*(root, dir: string) =
  ## The release's `grids/` folder: its README and the one grid file that ships,
  ## `us_noaa_conus.tif` (NAD27 to NAD83, conterminous US).
  createDir(dir / "grids")
  for name in ["README.md", ConusGrid]:
    let src = root / "grids" / name
    requireFile(src, "grids/" & name)
    copyFile(src, dir / "grids" / name)

proc writeLicences(p: Packager; t: Target; dir: string) =
  let dest = dir / "licences"
  createDir(dest)
  var table, missing: seq[string]
  for l in p.licences:
    if l.windowsOnly and t.os != "windows":
      discard
    elif l.source.len > 0 and fileExists(l.source):
      copyFile(l.source, dest / l.dest)
      table.add "| " & l.component & " | " & l.licence & " | `" & l.dest & "` |"
    elif l.required:
      fail "licence of " & l.component & " not found: " & l.source
    else:
      missing.add "- " & l.component & " (" & l.licence &
          "): no licence file found" &
        (if l.source.len > 0: " at `" & l.source.relativePath(p.root) &
            "`" else: "") & "."
  var extra: seq[string]
  let repoLicences = p.root / "licences"
  if dirExists(repoLicences):
    for f in walkDirRec(repoLicences, relative = true):
      if fileExists(dest / f):
        fail "licences/" & f & " clashes with a collected licence"
      createDir((dest / f).parentDir)
      copyFile(repoLicences / f, dest / f)
      extra.add "- `" & f.replace('\\', '/') & "`"
  var text = "# Licences\n\n" &
    "viewSEG is released under the MIT licence (`viewSEG-LICENSE.txt`). This " &
    (if t.os == "windows": "Windows" else: "Linux") &
    " build includes the software below, each under its own licence.\n\n" &
    "| Component | Licence | File |\n|---|---|---|\n" & table.join("\n") & "\n"
  if extra.len > 0:
    text.add "\nBundled assets (fonts, icons) and their licences:\n\n" &
        extra.join("\n") & "\n"
  if missing.len > 0:
    text.add "\nNot found when this release was built (licence as the project declares " &
      "it):\n\n" & missing.join("\n") & "\n"
  if t.os == "linux":
    text.add "\nThe Linux build also uses the system's C and C++ runtime libraries (glibc, " &
      "libstdc++, libgcc) and its OpenGL driver; they are not part of this release.\n"
  let thirdParty = p.root / "deps/nimProjStatic/THIRD-PARTY.md"
  let terms = epsgTermsParagraph(if fileExists(thirdParty): readFile(
      thirdParty) else: "")
  if terms.len == 0:
    fail "EPSG terms not found in " & thirdParty
  text.add "\n" & EpsgAcknowledgement & "\n\n" & EpsgAboutLine & "\n\n" &
      EpsgTermsPointer &
    "\n\n" & terms & "\n"
  writeFile(dest / "README.md", text)

proc writeLicencesTo*(root, dest: string; os = "linux") =
  ## Writes `dest/licences/` as a release of `os` would, from the repository `root`.
  var p = Packager(root: root.absolutePath, nimExe: findExe("nim"))
  if p.nimExe.len == 0:
    p.nimExe = "nim"
  p.writeLicences(Target(os: os), dest)

proc writeDocs(p: Packager; dir: string) =
  let
    dest = dir / "docs"
    source = p.root / "docs"
    readme = p.root / "README.md"
  requireFile(readme, "README.md")
  requireFile(source / "user/QUICKSTART.md", "docs/user/QUICKSTART.md")
  copyDir(source, dest)
  # The release keeps README.md inside docs/, beside the pages it links to.
  writeFile(dest / "README.md", readFile(readme).replace("](docs/", "]("))
  writeFile(dest / "QUICKSTART.md", "# viewSEG quick start\n\n" &
    "[Open the quick start](user/QUICKSTART.md).\n\n" &
    "## No graphics card, or an old driver (Windows)\n\n" &
    "[Set up OpenGL on Windows](user/QUICKSTART.md#no-graphics-card-or-an-old-driver-windows).\n")
  let parseSEGDir = p.root / "deps/parseSEG"
  let parseSEGRev = revision(parseSEGDir, "vendormaps")
  let locked = lockedCommit(p.root, "parseSEG")
  if locked.len > 0 and not parseSEGRev.startsWith(locked):
    warn "deps/parseSEG is at " & parseSEGRev & ", atlas.lock pins " & locked &
      "; its vendormaps/ are copied as checked out"
  writeFile(dest / "BUILD.txt",
    "viewSEG " & p.version & "\n" &
    "viewSEG commit: " & revision(p.root) & "\n" &
    "parseSEG commit (vendormaps/): " & parseSEGRev & "\n" &
    "processSEG commit: " & revision(p.root / "deps/processSEG") & "\n" &
    "Nim: " & NimVersion & " (packager)\n")

proc writeFolder(dir, readme: string) =
  createDir(dir)
  writeFile(dir / "README.md", readme)

proc archive(p: Packager; t: Target; name: string): string =
  ## Packs `<out>/<name>/` into `<out>/<name>.tar.gz` (Linux) or `.zip`
  ## (Windows, with CMake's built-in libarchive) and returns the archive's path.
  var cmd: string
  if t.os == "windows":
    if findExe("cmake").len == 0:
      fail "cmake is needed to write the .zip (it also builds SDL for Windows)"
    result = p.outDir / name & ".zip"
    cmd = "cmake -E tar cf " & quoteShell(result) & " --format=zip " &
        quoteShell(name)
  else:
    result = p.outDir / name & ".tar.gz"
    cmd = "tar --sort=name --owner=0 --group=0 --numeric-owner -czf " &
        quoteShell(result) &
      " " & quoteShell(name)
  removeFile(result)
  let (output, code) = execCmdEx(cmd, options = {poUsePath, poStdErrToStdOut},
    workingDir = p.outDir)
  if code != 0 or not fileExists(result):
    fail "`" & cmd & "` failed:\n" & output

proc package(p: Packager; t: Target): string =
  ## Writes the release folder of `t` and its archive; returns the archive.
  checkBinary(t)
  let pdb = t.binary.changeFileExt("pdb")
  if t.os == "windows":
    requireFile(pdb, "program database of " & t.binary)
  let name = "viewSEG-" & p.version & "-" & t.os & "-" & Arch
  let dir = p.outDir / name
  removeDir(dir)
  createDir(dir)
  copyFile(t.binary, dir / t.exeName)
  if t.os == "windows":
    copyFile(pdb, dir / t.exeName.changeFileExt("pdb"))
  if t.os != "windows":
    setFilePermissions(dir / t.exeName, {fpUserRead, fpUserWrite, fpUserExec,
      fpGroupRead, fpGroupExec, fpOthersRead, fpOthersExec})
  p.writeVendormaps(dir)
  requireFile(p.root / "config/README.md", "config/README.md")
  copyDir(p.root / "config", dir / "config")
  if dirExists(p.root / "assets"):
    copyDir(p.root / "assets", dir / "assets")
  else:
    warn "no assets/ in the repository; the release's assets/ is empty"
    writeFolder(dir / "assets", "# assets\n\nThemes, fonts and colour maps.\n")
  writeFolder(dir / "logs", "# logs\n\nIn portable mode (see `config/README.md`) viewSEG " &
    "writes one log file per session here. Old files are removed automatically.\n")
  p.writeLicences(t, dir)
  writeGrids(p.root, dir)
  p.writeDocs(dir)
  result = p.archive(t, name)

proc main() =
  var p = Packager(root: getCurrentDir())
  var targets: seq[Target]
  for kind, key, val in getopt():
    case kind
    of cmdLongOption, cmdShortOption:
      case key
      of "root": p.root = val
      of "out": p.outDir = val
      of "nim": p.nimExe = val
      of "linux": targets.add Target(os: "linux", binary: val,
          exeName: "viewSEG")
      of "windows": targets.add Target(os: "windows", binary: val,
          exeName: "viewSEG.exe")
      else: fail "unknown option --" & key
    else:
      fail "unexpected argument " & key
  if targets.len == 0:
    fail "nothing to package: pass --linux:<binary> and/or --windows:<exe>"
  p.root = p.root.absolutePath
  if p.outDir.len == 0:
    p.outDir = p.root / "dist"
  p.outDir = p.outDir.absolutePath
  if p.nimExe.len == 0:
    p.nimExe = findExe("nim")
  p.version = nimbleVersion(p.root)
  createDir(p.outDir)
  for t in targets:
    var t = t
    t.binary = t.binary.absolutePath
    let file = p.package(t)
    echo "package: ", file, " (", getFileSize(file) div 1024, " KiB)"

when isMainModule:
  main()
