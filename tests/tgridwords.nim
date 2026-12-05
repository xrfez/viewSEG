## The words of the chooser's grids line (`view/gridwords`) and the listing under it
## (`core/gridfolders`): three folders with one file, none and several; no project; a
## missing grid with and without an address; rows named by position; the count reads only
## grid files and a folder that is not there is made.
##
## Seen to fail: with the plural written "3 file", `counts` failed (seen); with the project's
## folder not left out when no project is open, `noProject` named it.
## Removing the pending status or the read failure lost that text. Removing the directory
## check, the missing-folder case or the empty-path refusal failed their assertions.
## Treating a failed read as a count of zero filled a row that had only an error.
## Giving both program folders the same label hid which folder held the grid.

import std/[options, os, strutils]
import viewSEG/core/gridfolders
import viewSEG/view/gridwords

proc main*() =
  block counts:
    let rows = [GridFolderRow(label: "<project>/grids", files: some(1)),
      GridFolderRow(label: "<settings>/grids", files: some(0)),
      GridFolderRow(label: "/app/grids", files: some(3))]
    doAssert gridLineWords(rows) ==
      "Grid folders: <project>/grids (1 file), <settings>/grids (none), " &
      "/app/grids (3 files).", gridLineWords(rows)
    doAssert gridLineWords(rows, counting = true) ==
      "Grid folders: <project>/grids (counting...), <settings>/grids (counting...), " &
      "/app/grids (counting...).", "pending grid counts say counting..."
    doAssert gridLineWords([GridFolderRow(label: "<project>/grids", problem: "drive refused")]) ==
      "Grid folders: <project>/grids (drive refused).", "the grid line gives the read failure"
    let mixed = gridRowsFor(["/p/grids", "/cfg/grids"], true, "/cfg/grids",
      [GridFileCount(), GridFileCount(problem: "drive refused")])
    doAssert mixed[1].files.isNone, "a failed read provides no count"
    doAssert gridLineWords(mixed) ==
      "Grid folders: <project>/grids (none), <settings>/grids (drive refused), <program>/grids."

  block noProject:
    let rows = gridRowsFor(["/cfg/grids", "/app/grids"], false, "/cfg/grids")
    doAssert rows.len == 2 and rows[0].label == "<settings>/grids" and
      rows[1].label == "/app/grids"
    doAssert "<project>" notin gridLineWords(rows)
    let withProject = gridRowsFor(["/p/grids", "/cfg/grids"], true, "/cfg/grids")
    doAssert withProject.len == 3 and withProject[0].path == "/p/grids"
    doAssert withProject[2].label == "<program>/grids" and withProject[2].path == "",
      "the program's folder is named even when none exists"

  block programPaths:
    let rows = gridRowsFor(["/p/grids", "/cfg/grids", "/app/bin/grids", "/app/grids"], true,
        "/cfg/grids",
      [GridFileCount(), GridFileCount(), GridFileCount(), GridFileCount(files: 1)])
    let words = gridLineWords(rows)
    doAssert "/app/bin/grids (none), /app/grids (1 file)" in words,
      "each program grid count needs its own path: " & words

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
    doAssert countGridFiles(dir / "grids") == GridFileCount(), "missing means zero, without an error"
    doAssert makeGridFolder(dir / "grids") == "", "made"
    doAssert makeGridFolder(dir / "grids") == "", "there already"
    doAssert countGridFiles(dir / "grids") == GridFileCount()
    writeFile(dir / "grids" / "a.tif", "x")
    writeFile(dir / "grids" / "B.GTX", "x")
    writeFile(dir / "grids" / "notes.txt", "x")
    createDir(dir / "grids" / "sub.tif")
    writeFile(dir / "grids" / "sub.tif" / "c.gsb", "x")
    doAssert countGridFiles(dir / "grids") == GridFileCount(files: 2),
      "only grid files directly in the folder count"
    doAssert makeGridFolder(dir / "grids" / "notes.txt").len > 0,
      "a file at the requested folder path prevents creation"
    doAssert countGridFiles(dir / "grids" / "notes.txt").problem ==
        "Expected a folder at this path.",
      "a file in place of a folder is reported"
    doAssert makeGridFolder("").len > 0, "reject an empty folder path"
    removeDir(dir)
  echo "tgridwords: ok"

when isMainModule:
  main()
