## Checks the release carries the PDF writer, decoder and coordinate library licences, the
## EPSG terms word for word, the ownership acknowledgement, `grids/README.md` and the
## shipped grid `grids/us_noaa_conus.tif`.
##
## Omitting the nimJPEGio row left its licence out of the package.
## Omitting the nimDeflate row failed with "licences lack nimDeflate".
## Omitting the nimPDFio row failed with "licences lack nimPDFio".
## Seen to fail: with the EPSG paragraph left out of `writeLicences` (the
## `text.add` of `terms` removed), "licences text lacks the EPSG terms"; with
## `EpsgAcknowledgement` not added to the About lines, "About lines lack the
## acknowledgement"; with `"grids"` taken out of `TopLevel`, "package list lacks grids"; with `writeGrids`
## copying the README only, "package lacks the conus grid".

import std/[os, strutils, tempfiles]
import ../../tools/package as releasetool
import ../../src/viewSEG/core/versions

proc quotedTerms(thirdParty: string): string =
  ## The EPSG prose quoted in THIRD-PARTY.md, without the quote marks.
  let text = thirdParty.replace("\r\n", "\n")
  let start = text.find("> In this document the following definitions of terms apply:")
  doAssert start >= 0, "THIRD-PARTY.md has no EPSG terms"
  var lines: seq[string] = @[]
  for line in text[start .. ^1].splitLines:
    if line.startsWith("> "):
      lines.add line[2 .. ^1]
    elif line.strip == ">":
      lines.add ""
    elif lines.len > 0:
      break
  lines.join("\n").strip

proc checkCoordRelease*(root: string) =
  ## The licences text, the About lines and the package list for this repository.
  let third = readFile(root / "deps/nimProjStatic/THIRD-PARTY.md")
  let terms = quotedTerms(third)
  doAssert "DATA AND INFORMATION PROVIDED IN THE EPSG FACILITIES ARE PROVIDED \"AS IS\" " &
    "WITHOUT WARRANTY OF ANY KIND, EITHER EXPRESSED OR IMPLIED, INCLUDING BUT NOT " &
    "LIMITED TO THE IMPLIED WARRANTIES OF MERCHANTABILITY AND/OR FITNESS FOR A " &
    "PARTICULAR PURPOSE." in terms
  doAssert "Ownership of the EPSG Dataset by IOGP must be acknowledged in any " &
    "publication or transmission (by whatever means) thereof (including permitted " &
    "modifications)." in terms
  doAssert "No data that has been modified other than as permitted in these Terms of " &
    "Use shall be attributed to the EPSG Dataset." in terms

  let tmp = createTempDir("viewseg-coordrelease-", "")
  releasetool.writeLicencesTo(root, tmp, "linux")
  let licences = readFile(tmp / "licences" / "README.md")
  doAssert "| nimJPEGio | MIT | `nimJPEGio-LICENSE.txt` |" in licences,
    "licences lack nimJPEGio"
  doAssert readFile(tmp / "licences" / "nimJPEGio-LICENSE.txt") ==
    readFile(root / "deps/nimjpegio/LICENSE")
  doAssert "| nimDeflate | MIT | `nimDeflate-LICENSE.txt` |" in licences,
    "licences lack nimDeflate"
  doAssert readFile(tmp / "licences" / "nimDeflate-LICENSE.txt") ==
    readFile(root / "deps/nimdeflate/LICENSE")
  doAssert "| nimPDFio | MIT | `nimPDFio-LICENSE.txt` |" in licences,
    "licences lack nimPDFio"
  doAssert readFile(tmp / "licences" / "nimPDFio-LICENSE.txt") ==
    readFile(root / "deps/nimpdfio/LICENSE")
  doAssert terms in licences, "licences text lacks the EPSG terms"
  doAssert releasetool.EpsgAcknowledgement in licences, "licences text lacks the acknowledgement"
  doAssert versions.EpsgAcknowledgement in licences, "licences text lacks About's acknowledgement"
  doAssert releasetool.EpsgAcknowledgement == versions.EpsgAcknowledgement
  doAssert releasetool.EpsgAboutLine in licences
  doAssert "owned by IOGP, used under its Terms of Use (see licences/)" in licences
  doAssert fileExists(tmp / "licences" / "nimProjStatic-LICENSE.txt")
  doAssert fileExists(tmp / "licences" / "nimProjStatic-THIRD-PARTY.md")
  doAssert quotedTerms(readFile(tmp / "licences" /
      "nimProjStatic-THIRD-PARTY.md")) == terms

  releasetool.writeGrids(root, tmp)
  doAssert fileExists(tmp / "grids" / "README.md"), "package lacks grids/README.md"
  doAssert fileExists(tmp / "grids" / releasetool.ConusGrid), "package lacks the conus grid"
  doAssert readFile(root / "grids" / releasetool.ConusGrid) ==
    readFile(tmp / "grids" / releasetool.ConusGrid), "packaged grid differs from the tree's"
  doAssert "grids" in releasetool.TopLevel, "package list lacks grids"
  let readme = readFile(root / "grids" / "README.md")
  doAssert "does not download" in readme
  doAssert "licence" in readme.toLowerAscii
  doAssert "https://cdn.proj.org" in readme
  doAssert "project" in readme.toLowerAscii
  doAssert readme == readFile(tmp / "grids" / "README.md")

  let about = aboutText(aboutLines())
  if CoordsCompiledIn:
    doAssert versions.EpsgAcknowledgement in about, "About lines lack the acknowledgement"
    doAssert "owned by IOGP, used under its Terms of Use (see licences/)" in about
    doAssert "PROJ\t" & ProjAboutVersion in about
  else:
    doAssert versions.EpsgAcknowledgement notin about
    doAssert "owned by IOGP" notin about
  removeDir(tmp)
