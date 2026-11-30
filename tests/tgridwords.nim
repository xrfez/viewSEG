## The words of the chooser's grids line (`view/gridwords`) and the listing under it
## (`core/gridfolders`): three folders with one file, none and several; no project; a
## missing grid with and without an address; rows named by position; the count reads only
## grid files and a folder that is not there is made.
##
## Seen to fail: with the plural written "3 file", `counts` failed (seen); with the project's
## folder not left out when no project is open, `noProject` named it.

import std/[os, strutils]
import viewSEG/core/gridfolders
import viewSEG/view/gridwords

proc main*() =
  block counts:
    let rows = [GridFolderRow(label: "<project>/grids", files: 1),
      GridFolderRow(label: "<settings>/grids", files: 0),
      GridFolderRow(label: "<program>/grids", files: 3)]
    doAssert gridLineWords(rows) ==
      "Grid folders: <project>/grids (1 file), <settings>/grids (none), " &
      "<program>/grids (3 files).", gridLineWords(rows)

  block noProject:
    let rows = gridRowsFor(["/cfg/grids", "/app/grids"], false)
    doAssert rows.len == 2 and rows[0].label == "<settings>/grids" and
      rows[1].label == "<program>/grids"
    doAssert "<project>" notin gridLineWords(rows)
    let withProject = gridRowsFor(["/p/grids", "/cfg/grids"], true)
    doAssert withProject.len == 3 and withProject[0].path == "/p/grids"
    doAssert withProject[2].label == "<program>/grids" and withProject[2].path == "",
      "the program's folder is named even when none exists"

  block missing:
    doAssert missingGridWords([]) == ""
    doAssert missingGridWords([MissingGrid(name: "us_noaa_conus.tif",
      url: "https://cdn.proj.org/us_noaa_conus.tif")]) ==
      "Missing for this project's survey: us_noaa_conus.tif " &
      "(https://cdn.proj.org/us_noaa_conus.tif)"
    doAssert missingGridWords([MissingGrid(name: "a.tif"),
      MissingGrid(name: "b.tif", url: "https://x/b.tif")]) ==
      "Missing for this project's survey: a.tif, b.tif (https://x/b.tif)"

  block listing:
    let dir = getTempDir() / ("tgridwords-" & $getCurrentProcessId())
    doAssert countGridFiles(dir / "grids") == 0, "not there: none"
    doAssert makeGridFolder(dir / "grids"), "made"
    doAssert makeGridFolder(dir / "grids"), "there already"
    doAssert countGridFiles(dir / "grids") == 0
    writeFile(dir / "grids" / "a.tif", "x")
    writeFile(dir / "grids" / "B.GTX", "x")
    writeFile(dir / "grids" / "notes.txt", "x")
    doAssert countGridFiles(dir / "grids") == 2, "only grid files count"
    removeDir(dir)
  echo "tgridwords: ok"

when isMainModule:
  main()
