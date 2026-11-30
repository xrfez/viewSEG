## The grid folders of the coordinate-system chooser, listed from disk: how many grid
## files each holds, and making a folder that is not there. Called when the chooser
## opens and after its button is pressed, never every frame.

import std/[os, strutils]
import filesystem

const GridExtensions = [".tif", ".tiff", ".gtx", ".gsb", ".gtiff"]

proc countGridFiles*(dir: string): int =
  ## The grid files directly in `dir` (0 when it is not there or cannot be read).
  result = 0
  if fs.dirExists(dir):
    try:
      for kind, path in fs.walkDir(dir):
        if kind in {pcFile, pcLinkToFile} and path.splitFile.ext.toLowerAscii in GridExtensions:
          inc result
    except OSError:
      result = 0

proc makeGridFolder*(dir: string): bool =
  ## Makes `dir` if it is missing; false when it is not there at the end.
  try:
    fs.createDir(dir)
  except OSError, IOError:
    discard
  result = fs.dirExists(dir)
