## The release package and Help > About carry the coordinate library's licences,
## the EPSG terms word for word, and the ownership acknowledgement. `grids/README.md`
## is in the package list. No window and no network.
##
## Seen to fail: with the EPSG paragraph left out of `writeLicences` (the
## `text.add` of `terms` removed), "licences text lacks the EPSG terms"; with
## `EpsgAcknowledgement` not added to the About lines, "About lines lack the
## acknowledgement"; with `"grids"` taken out of `TopLevel`, "package list lacks grids".
##
## A Windows rebuild with no PDB must preserve the previous release folder and zip.
## With the PDB check after removeDir in tools/package.nim, this test fails with
## "missing PDB replaced the previous Windows executable".

import std/[assertions, os, osproc, strutils, tempfiles]
import ./package/coordrelease
import viewSEG/core/[coords, versions]

proc main*() =
  let root = currentSourcePath().parentDir.parentDir
  doAssert coords.HaveCoords == CoordsCompiledIn
  checkCoordRelease(root)

  block missingPdb:
    let
      tmp = createTempDir("viewseg-package-preflight-", "")
      binary = tmp / "viewSEG.exe"
      outDir = tmp / "dist"
      release = outDir / "viewSEG-1.2.3-windows-x64"
      previousExe = release / "viewSEG.exe"
      previousZip = release & ".zip"
      packager = tmp / addFileExt("package", ExeExt)
    try:
      writeFile(tmp / "viewSEG.nimble", "version = \"1.2.3\"\n")
      writeFile(binary, "MZ new executable")
      createDir(release)
      writeFile(previousExe, "MZ previous executable")
      writeFile(previousZip, "previous archive")

      let (buildOutput, buildCode) = execCmdEx(quoteShellCommand([getCurrentCompilerExe(),
        "c", "--hints:off", "--out:" & packager, root / "tools/package.nim"]))
      doAssert buildCode == 0, buildOutput
      let (output, code) = execCmdEx(quoteShellCommand([packager, "--root:" & tmp,
        "--out:" & outDir, "--windows:" & binary]))
      doAssert readFile(previousExe) == "MZ previous executable",
        "missing PDB replaced the previous Windows executable"
      doAssert readFile(previousZip) == "previous archive", "missing PDB replaced the previous zip"
      doAssert code == QuitFailure, output
      doAssert "program database of " & binary & " not found: " &
        binary.changeFileExt("pdb") in output, output
    finally:
      removeDir(tmp)

when isMainModule:
  main()
