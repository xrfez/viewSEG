## File-system operations for the coordinate-system chooser's grid jobs.

import std/[os, strutils]
when not defined(windows):
  from std/posix import ENOENT
import filesystem

const GridExtensions = [".tif", ".tiff", ".gtx", ".gsb", ".gtiff"]

type GridFileCount* = object
  ## The result of reading one grid folder.
  files*: int      ## The number of grid files, or zero when the folder is missing or unreadable.
  problem*: string ## The reason the folder could not be read, or empty.

func reason(message: string): string =
  # The chooser already names the folder, so leave out the path appended by the OS wrapper.
  for line in message.splitLines:
    return line

proc countGridFiles*(dir: string): GridFileCount {.raises: [].} =
  ## Counts grid files directly in `dir`. A folder missing at the initial check
  ## has zero files. Other metadata errors and listing failures return their
  ## reason and discard any count.
  if dir.len == 0: return
  try:
    if not fs.isDirectory(dir):
      return GridFileCount(problem: "Expected a folder at this path.")
  except OSError as e:
    when defined(windows):
      let missing = e.errorCode in [2'i32, 3] # ERROR_FILE_NOT_FOUND, ERROR_PATH_NOT_FOUND
    else:
      let missing = e.errorCode == ENOENT
    return GridFileCount(problem: (if missing: "" else: reason(e.msg)))
  try:
    for kind, path in fs.walkDirChecked(dir):
      if kind in {pcFile, pcLinkToFile} and path.splitFile.ext.toLowerAscii in GridExtensions:
        inc result.files
  except OSError as e:
    result = GridFileCount(problem: reason(e.msg))

proc makeGridFolder*(dir: string): string {.raises: [].} =
  ## Ensures `dir` exists. Returns the reason on failure, or an empty string on success.
  if dir.len == 0: return "The grids folder path is empty."
  try:
    fs.createDir(dir)
  except OSError, IOError:
    result = reason(getCurrentExceptionMsg())
