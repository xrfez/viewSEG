## Guard test: contrib/devcontainer, the container for people who use this repository, keeps up with
## CI. It fails when the Dockerfile's Nim differs from a `nim-version` of ci.yml, or its SDL tag from
## the branch ci.yml builds; when ci.yml installs a system package the Dockerfile lacks; when a README
## no longer names what is there; or when ci.yml no longer builds the image (a comment that tells of
## it does not count). CI's job `container`
## builds it and runs the suite in it.
##
## Seen to fail, one file changed at a time: with `nim-version: '2.4.0'` in ci.yml, "ci.yml uses
## Nim 2.4.0, the Dockerfile 2.4.2"; with `ARG SDL_TAG=release-3.4.0` in the Dockerfile, "ci.yml
## builds SDL release-3.4.18, the Dockerfile release-3.4.0"; with `cmake` out of the Dockerfile,
## "CI installs cmake, the Dockerfile does not"; with "Nim 2.4.2" out of the folder's README,
## "contrib/devcontainer/README.md does not name Nim 2.4.2"; with the folder out of README.md,
## "README.md does not tell of contrib/devcontainer"; with the `docker build` step out of ci.yml,
## "CI does not build contrib/devcontainer".

import std/[os, strutils]

const root = currentSourcePath().parentDir.parentDir

proc installed(text: string): seq[string] =
  ## The packages of every `apt-get install` in `text`, continuation lines included.
  result = @[]
  for line in text.replace("\\\n", " ").splitLines:
    for command in line.split("&&"):
      let at = command.find("apt-get install")
      if at >= 0:
        for word in command[at + "apt-get install".len .. ^1].splitWhitespace:
          if not word.startsWith("-"):
            result.add word

proc arg(dockerfile, name: string): string =
  ## The default of the Dockerfile's `ARG name=`, or "" without one.
  result = ""
  let prefix = "ARG " & name & "="
  for line in dockerfile.splitLines:
    if line.startsWith(prefix):
      result = line[prefix.len .. ^1].strip

proc following(line, key: string): string =
  ## The word after `key` in `line`, without quotes or braces, or "" without one.
  result = ""
  let at = line.find(key)
  if at >= 0:
    let words = line[at + key.len .. ^1].splitWhitespace
    if words.len > 0:
      result = words[0].strip(chars = {'\'', '"', '}', ','})

proc main*() =
  let folder = root / "contrib" / "devcontainer"
  let dockerfile = readFile(folder / "Dockerfile")
  let ci = readFile(root / ".github" / "workflows" / "ci.yml")

  let nim = dockerfile.arg("NIM_VERSION")
  let sdl = dockerfile.arg("SDL_TAG")
  doAssert nim.len > 0, "the Dockerfile has no ARG NIM_VERSION"
  doAssert sdl.len > 0, "the Dockerfile has no ARG SDL_TAG"

  var nims, sdls = 0
  var built = false
  for line in ci.splitLines:
    let version = line.following("nim-version:")
    if version.len > 0:
      doAssert version == nim, "ci.yml uses Nim " & version & ", the Dockerfile " & nim
      inc nims
    let tag = line.following("--branch ")
    if tag.startsWith("release-"):
      doAssert tag == sdl, "ci.yml builds SDL " & tag & ", the Dockerfile " & sdl
      inc sdls
    if not line.strip.startsWith("#") and "docker build" in line and
        "contrib/devcontainer" in line:
      built = true
  doAssert nims > 0, "ci.yml names no nim-version"
  doAssert sdls > 0, "ci.yml builds no SDL release"

  let there = dockerfile.installed
  for package in ci.installed:
    doAssert package in there, "CI installs " & package & ", the Dockerfile does not"

  doAssert "Nim " & nim in readFile(folder / "README.md"),
    "contrib/devcontainer/README.md does not name Nim " & nim
  doAssert "contrib/devcontainer" in readFile(root / "README.md"),
    "README.md does not tell of contrib/devcontainer"
  doAssert built, "CI does not build contrib/devcontainer"

when isMainModule:
  main()
