## Guard test: contrib/devcontainer, the container for people who use this repository, keeps up with
## CI. It fails when the Dockerfile's Nim (version, release, addresses, checksums) differs from
## ci.yml's, or its SDL tag from the branch ci.yml builds; when ci.yml installs a system package the
## Dockerfile lacks (a line that holds `# container: not needed` is left out); when a README no
## longer names what is there; or when ci.yml no longer builds the image (a comment that tells of it
## does not count). CI's job `container` builds it and runs the suite in it.
## Both files name each checksum of Nim (Linux x64, Linux arm64, Windows x64), with the same 64
## hexadecimal digits, also where only one of them uses it (arm64 the Dockerfile, Windows ci.yml).
## That it is the checksum of the file at either place, only the download itself proves.
## Each step that downloads Nim (three in ci.yml, one in the Dockerfile) checks its archive with
## `sha256sum --check --strict`, not commented out, and its second `get` ends the step (`|| exit 1`).
## No line of ci.yml names `setup-nim-action`: a job that gets Nim that way checks no checksum.
##
## Seen to fail, one file changed at a time: with `NIM_VERSION: '2.4.0'` in ci.yml, "NIM_VERSION:
## ci.yml has 2.4.0, the Dockerfile 2.4.4"; with one digit of a checksum or of NIM_NIGHTLY changed,
## the same message with that name; with a digit added to a checksum in both files, "not a
## SHA-256"; without an ARG in the Dockerfile and its line in ci.yml, "the Dockerfile has no ARG";
## without the GitHub address in the Dockerfile, "the Dockerfile does not name two places for Nim";
## with one address changed in ci.yml, "ci.yml gets Nim from"; with `ARG SDL_TAG=release-3.4.0` in
## the Dockerfile, "ci.yml
## builds SDL release-3.4.18, the Dockerfile release-3.4.0"; with `cmake` out of the Dockerfile,
## "CI installs cmake, the Dockerfile does not"; with "Nim 2.4.2" out of the folder's README,
## "contrib/devcontainer/README.md does not name Nim 2.4.2"; with the folder out of README.md,
## "README.md does not tell of contrib/devcontainer"; with the `docker build` step out of ci.yml,
## "CI does not build contrib/devcontainer". The readers have their own cases below: before
## `installed` read options and `apt`, `sudo apt-get -y install libfoo-dev` failed it.
## Each reader's check, removed alone, fails one of them: the comment stop, "an install in a comment
## counts"; the whole-path comparison, "a longer path counts as the folder". With the tester
## command out of the folder README, "one test file is not run by tester". With `nim test
## tsmoke` written there, "nim test is given a file name". With the copy step silent on the
## shell, "the copy step names no Unix command". With no word to remove an old
## `.devcontainer`, "an old .devcontainer is left in place". With x86-64 only left out, "the
## container is not named as x86-64 only". With "needs AVX2" left out, "the container does not
## say the program needs AVX2".
## Without the Dockerfile's system Git setting, "the Dockerfile must trust mounted Git
## repositories before USER".
## A build in a commented command chain or in a step name hid a missing build. A package in a
## commented chain was collected. Commenting out the Nim pins and SDL clone, separately, left
## each pin check passing.
## With `setup-nim-action` as a job's Nim (the windows job, `nim-version: '2.2.0'`), "a job of
## ci.yml gets Nim another way". With one `sha256sum --check --strict` commented out, "a Nim
## download is not checked". With every `sha256sum --check --strict` line counted, the check of
## another download in ci.yml gives "a Nim download is not checked". With `|| exit 1` left off the second `get` of ci.yml's Windows step
## or of the Dockerfile's RUN, "the second get does not end its step".

import std/[assertions, os, parseutils, sequtils, strutils]

const root = currentSourcePath().parentDir.parentDir

proc uncommented(line: string): string =
  let at = line.find('#')
  result = if at >= 0: line.substr(0, at - 1) else: line

proc installed(text: string): seq[string] =
  ## The packages of every `apt-get install` and `apt install` in `text`, with options before or
  ## after `install`, continuation lines included and comments left out.
  result = @[]
  var logicalLine = ""
  var excluded = false
  for raw in text.splitLines:
    let line = raw.uncommented
    excluded = excluded or "# container: not needed" in raw
    if line.endsWith("\\"):
      logicalLine.add line.substr(0, line.len - 2)
      logicalLine.add ' '
    else:
      logicalLine.add line
      if not excluded:
        for command in logicalLine.multiReplace(("&&", ";"), ("|", ";")).split(';'):
          var manager, install = false
          for word in command.splitWhitespace:
            if install and not word.startsWith("-"):
              result.add word
            elif word in ["apt", "apt-get"]:
              manager = true
            elif manager and word == "install":
              install = true
      logicalLine.setLen(0)
      excluded = false

proc builds(ci, folder: string): bool =
  ## Whether a `run:` command builds the image with exactly `folder` among its words.
  var script = ""
  var runIndent = -1
  for raw in ci.splitLines:
    let line = raw.uncommented
    let indent = line.skipWhitespace
    if indent < line.len:
      let field = line.substr(indent)
      if indent <= runIndent:
        runIndent = -1
      if runIndent >= 0:
        script.add field
        script.add '\n'
      else:
        let offset = if field.startsWith("- "): 2 else: 0
        let colon = field.find(':', offset)
        if colon >= 0:
          if field.substr(offset, colon - 1) == "run":
            runIndent = indent + offset
            script.add '\n'
            script.add field.substr(colon + 1)
            script.add '\n'

  result = false
  for line in script.replace("\\\n", " ").splitLines:
    for command in line.multiReplace(("&&", ";"), ("|", ";")).split(';'):
      let words = command.splitWhitespace
      if words.len >= 2:
        if words[0] == "docker" and words[1] == "build":
          for i in 2..<words.len:
            if words[i].strip(chars = {'\'', '"'}) == folder:
              return true

proc names(text, name: string): bool =
  ## Whether `text` holds `name` whole: not as a part of a longer word, version or folder name.
  const Word = Letters + Digits + {'_', '-'}
  result = false
  var at = text.find(name)
  while at >= 0 and not result:
    let after = at + name.len
    var longer = false
    if at > 0:
      longer = text[at - 1] in Word
    if after < text.len:
      if text[after] in Word:
        longer = true
      elif text[after] == '.' and after + 1 < text.len:
        if text[after + 1] in Word:
          longer = true
    result = not longer
    at = text.find(name, at + 1)

proc arg(dockerfile, name: string): string =
  ## The default of the Dockerfile's `ARG name=`, or "" without one.
  result = ""
  let prefix = "ARG " & name & "="
  for line in dockerfile.splitLines:
    if line.startsWith(prefix):
      result = line[prefix.len .. ^1].strip

proc setting(ci, name: string): string =
  ## The value of `name` in ci.yml's top `env:` block, without quotes, or "" without one.
  result = ""
  let prefix = "  " & name & ": "
  for line in ci.splitLines:
    if line.startsWith(prefix):
      result = line[prefix.len .. ^1].strip(chars = {' ', '\'', '"'})

proc addresses(text: string): seq[string] =
  ## The quoted addresses `text` gets an archive of Nim from, in their order, comments left out.
  result = @[]
  for line in text.splitLines:
    for part in line.uncommented.split('"'):
      if part.startsWith("https://") and "/nim-${NIM_VERSION}" in part:
        result.add part

proc wrongSize(text: string): seq[string] =
  ## The lines of `text` that set a `NIM_..SHA256..` value which is not 64 hexadecimal digits.
  result = @[]
  for line in text.splitLines:
    let words = line.strip.multiReplace(("ARG ", ""), (": ", "=")).split('=')
    if words.len == 2 and words[0].startsWith("NIM_") and "SHA256" in words[0]:
      if words[1].len != 64 or not words[1].allCharsInSet(HexDigits):
        result.add line.strip

proc following(line, key: string): string =
  ## The word after `key` in `line`, without quotes or braces, or "" without one.
  result = ""
  let at = line.find(key)
  if at >= 0:
    let words = line[at + key.len .. ^1].splitWhitespace
    if words.len > 0:
      result = words[0].strip(chars = {'\'', '"', '}', ','})

proc main*() =
  ## Checks the container recipe and its documentation against CI.
  block reads_apt_and_options:
    doAssert installed("sudo apt-get -y install libfoo-dev") == @["libfoo-dev"],
      "options before install are not read"
    doAssert installed("sudo apt install -y libfoo-dev") == @["libfoo-dev"], "apt is not read"
    doAssert installed("apt-get install -y a \\\n  b && apt-get install c") == @["a", "b", "c"],
      "continued lines and second commands are not read"

  block comments:
    doAssert installed("apt-get install a # for b") == @["a"],
      "a comment behind an install names a package"
    doAssert installed("# apt-get install a") == newSeq[string](),
      "an install in a comment counts"
    doAssert installed("apt-get update # note && apt-get install a") == newSeq[string](),
      "an install in a commented chain counts"
  block line_ends:
    doAssert installed("apt-get install a; echo b | cat") == @["a"],
      "the next command's words are packages"
    doAssert installed("apt-get install a # container: not needed") == newSeq[string](),
      "a line marked as not needed counts"

  block builds_the_folder:
    doAssert builds("run: docker build -t x \\\n  contrib/devcontainer", "contrib/devcontainer"),
      "a continued docker build is not read"
    doAssert not builds("run: docker build contrib/devcontainer-old", "contrib/devcontainer"),
      "a longer path counts as the folder"
    doAssert not builds("run: true # docker build contrib/devcontainer", "contrib/devcontainer"),
      "a docker build in a comment counts"
    doAssert not builds("run: docker build . && ls contrib/devcontainer", "contrib/devcontainer"),
      "another command's words count"
    doAssert not builds("run: docker run contrib/devcontainer", "contrib/devcontainer"),
      "docker without build counts"
    doAssert not builds("run: docker", "contrib/devcontainer"), "docker alone counts as a build"
    doAssert builds("run: docker version && docker build -t viewseg-dev contrib/devcontainer",
      "contrib/devcontainer"), "a build in a command chain is not read"
    doAssert not builds("# run: docker version && docker build -t viewseg-dev contrib/devcontainer",
      "contrib/devcontainer"), "a build in a commented chain counts"
    doAssert not builds("run: docker version # note && docker build contrib/devcontainer",
      "contrib/devcontainer"), "a build after an inline comment counts"
    doAssert not builds("""
- name: docker build contrib/devcontainer
  run: docker build .
""", "contrib/devcontainer"), "a build in the step name counts"
    doAssert builds("""
- run: |
    docker version

    docker build -t viewseg-dev \
      contrib/devcontainer
""", "contrib/devcontainer"), "a build in an indented run body is not read"
    doAssert not builds("""
- run: |
    docker build .
  env:
    NOTE: |
      docker build contrib/devcontainer
""", "contrib/devcontainer"), "a YAML field after a run body counts"
    doAssert not builds("run: echo docker build contrib/devcontainer", "contrib/devcontainer"),
      "an argument containing docker build counts"

  block whole_names:
    doAssert names("Nim 2.4.2", "Nim 2.4.2"), "a name at the start of the text is not read"
    doAssert names("with Nim 2.4.2.", "Nim 2.4.2"), "a version before a full stop is not read"
    doAssert not names("with Nim 2.4.20", "Nim 2.4.2"), "a longer version counts"
    doAssert not names("with Nim 2.4.2.1", "Nim 2.4.2"), "a longer dotted version counts"
    doAssert not names("in contrib/devcontainer-old", "contrib/devcontainer"),
      "a longer folder name counts"
    doAssert not names("in oldcontrib/devcontainer", "contrib/devcontainer"),
      "a longer first folder name counts"

  let folder = root / "contrib" / "devcontainer"
  let dockerfile = readFile(folder / "Dockerfile")
  let ci = readFile(root / ".github" / "workflows" / "ci.yml")

  block trusts_mounted_repositories:
    var trusted = false
    for line in dockerfile.splitLines:
      if line.startsWith("USER "):
        break
      if line == "RUN git config --system --add safe.directory '*'":
        trusted = true
    doAssert trusted, "the Dockerfile must trust mounted Git repositories before USER"

  let nim = dockerfile.arg("NIM_VERSION")
  let sdl = dockerfile.arg("SDL_TAG")
  doAssert nim.len > 0, "the Dockerfile has no ARG NIM_VERSION"
  doAssert sdl.len > 0, "the Dockerfile has no ARG SDL_TAG"

  block same_nim:
    for text in [dockerfile, ci]:
      let wrong = text.wrongSize
      doAssert wrong.len == 0, "not a SHA-256: " & wrong.join(", ")
    for name in ["NIM_VERSION", "NIM_NIGHTLY", "NIM_SHA256_LINUX_X64",
        "NIM_SHA256_LINUX_ARM64", "NIM_SHA256_WINDOWS_X64"]:
      let
        here = dockerfile.arg(name)
        used = ci.setting(name)
      doAssert here.len > 0, "the Dockerfile has no ARG " & name
      doAssert used == here, name & ": ci.yml has " & used & ", the Dockerfile " & here
    # Windows takes its archive from the same two places, under a name of its own at each.
    let linux = dockerfile.addresses
    doAssert linux.len == 2, "the Dockerfile does not name two places for Nim"
    let expected = linux & @[
      linux[0].replace("-${a}.tar.xz", "_x64.zip"),
      linux[1].replace("-${a}.tar.xz", "-windows_x64.zip")]
    # A second job on Linux names the same two again.
    doAssert ci.addresses.deduplicate == expected,
      "ci.yml gets Nim from " & $ci.addresses & ", the Dockerfile from " & $linux

  block nim_downloads_checked:
    for raw in ci.splitLines:
      doAssert "setup-nim-action" notin raw, "a job of ci.yml gets Nim another way: " & raw.strip
    # Each download of Nim has its checksum check, and its second `get` ends the step.
    for text in [ci, dockerfile]:
      var downloads, checks = 0
      for raw in text.splitLines:
        let line = raw.uncommented
        if "get \"https://nim-lang.org/download/" in line:
          inc downloads
        # Only the check inside `get`: a step may check another download too.
        if "sha256sum --check --strict - && return 0" in line:
          inc checks
        if "get \"https://github.com/nim-lang/nightlies/" in line:
          doAssert "|| exit 1" in line, "the second get does not end its step: " & line.strip
      doAssert checks == downloads, "a Nim download is not checked: " & $checks &
        " checks for " & $downloads & " downloads"

  var sdls = 0
  for raw in ci.splitLines:
    let line = raw.uncommented
    let tag = line.following("--branch ")
    if tag.startsWith("release-"):
      doAssert tag == sdl, "ci.yml builds SDL " & tag & ", the Dockerfile " & sdl
      inc sdls
  doAssert sdls > 0, "ci.yml builds no SDL release"

  let there = dockerfile.installed
  for package in ci.installed:
    doAssert package in there, "CI installs " & package & ", the Dockerfile does not"

  block readme_words:
    let folderReadme = readFile(folder / "README.md")
    doAssert folderReadme.names("Nim " & nim),
      "contrib/devcontainer/README.md does not name Nim " & nim
    doAssert "nim c -r tests/tester.nim tsmoke" in folderReadme,
      "one test file is not run by tester"
    doAssert "nim test tsmoke" notin folderReadme, "nim test is given a file name"
    doAssert "Unix command (on Windows: WSL)" in folderReadme,
      "the copy step names no Unix command"
    doAssert "old `.devcontainer`" in folderReadme, "an old .devcontainer is left in place"
    doAssert "x86-64 only" in folderReadme, "the container is not named as x86-64 only"
    doAssert "needs AVX2" in folderReadme, "the container does not say the program needs AVX2"
  doAssert readFile(root / "README.md").names("contrib/devcontainer"),
    "README.md does not tell of contrib/devcontainer"
  doAssert ci.builds("contrib/devcontainer"), "CI does not build contrib/devcontainer"

when isMainModule:
  main()
