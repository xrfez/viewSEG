## The words of the grids line of the coordinate-system chooser: which folders
## coordinate transformation grid files are looked for in, how many files each holds,
## and which grid a transformation of the project's survey is missing. Pure; the
## folders are listed by `core/gridfolders`.

import std/strutils
import ../core/coordreport
export coordreport.MissingGrid

type
  GridFolderRow* = object
    ## One folder grid files are looked for in.
    label*: string   ## how the line names it: "<project>/grids"
    path*: string    ## where it is, there or not
    files*: int      ## the grid files in it; 0 when it is not there
    problem*: string ## why the folder could not be read, or empty

const OpenProjectGridsLabel* = "Open project grids folder"

func filesText(n: int): string =
  case n
  of 0: "none"
  of 1: "1 file"
  else: $n & " files"

func gridRowsFor*(folders: openArray[string]; inProject: bool): seq[GridFolderRow] =
  ## The rows of `AppState.gridFolders` (the project's folder when `inProject`, then the
  ## user's settings folder, then those beside the program), named as the line names them.
  ## The program's folder is always a row: with none in `folders` it has no path.
  var at = 0
  if inProject and folders.len > 0:
    result.add GridFolderRow(label: "<project>/grids", path: folders[0])
    at = 1
  if at < folders.len:
    result.add GridFolderRow(label: "<settings>/grids", path: folders[at])
    inc at
  if at < folders.len:
    for i in at ..< folders.len:
      result.add GridFolderRow(label: "<program>/grids", path: folders[i])
  else:
    result.add GridFolderRow(label: "<program>/grids")

func gridLineWords*(rows: openArray[GridFolderRow]; counting = false): string =
  ## The grid folders with their counts, read errors or pending status.
  var parts: seq[string]
  for r in rows:
    let status = if counting: "counting..."
      elif r.problem.len > 0: r.problem
      else: filesText(r.files)
    parts.add r.label & " (" & status & ")"
  result = "Grid folders: " & parts.join(", ") & "."

func missingGridWords*(grids: openArray[MissingGrid]): string =
  ## "Missing for this project's survey: us_noaa_conus.tif (https://cdn.proj.org/us_noaa_conus.tif)";
  ## "" when none is missing.
  if grids.len > 0:
    var parts: seq[string]
    for g in grids:
      parts.add g.name & (if g.url.len > 0: " (" & g.url & ")" else: "")
    result = "Missing for this project's survey: " & parts.join(", ")
