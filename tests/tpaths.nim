## The path rules of `platform/paths` for every OS, run on any host through
## `PathContext`: portable mode, per-user directories, fallbacks, search lists,
## agent control's socket.
##
## Seen to fail: with the socket's first rule (next to the program) left
## out, a build's socket went to "/run/user/1000/viewSEG/viewSEG.sock".
## Without deduplicating the grid paths, the settings folder appeared twice.
## Leaving the parent path out of the packaged instructions hid a grid search location.
## Treating a top-level POSIX program folder as its own parent left out /grids.
## Walking above a Windows share root included another share. Stopping below the root
## lost the parent grid folder, and ignoring the extended UNC prefix added another share.

import std/[os, strutils, tables]
import viewSEG/platform/paths

proc context(os: OsFamily; appDir: string; vars: openArray[(string, string)];
    dirs: openArray[string] = []; writable: openArray[string] = []): PathContext =
  ## A context whose environment is `vars`, whose existing directories are
  ## `dirs` plus `writable`, and whose writable ones are `writable`.
  let
    env = vars.toTable
    existing = @dirs & @writable
    canWrite = @writable
  PathContext(os: os, appDir: appDir,
    env: proc (name: string): string = env.getOrDefault(name),
    isDir: proc (path: string): bool = path in existing,
    isWritableDir: proc (path: string): bool = path in canWrite)

proc main*() =

  block linuxXdg:
    let c = context(ofLinux, "/opt/viewSEG/bin", {"HOME": "/home/u",
      "XDG_CONFIG_HOME": "/cfg", "XDG_STATE_HOME": "/state", "XDG_CACHE_HOME": "/cache"})
    doAssert not c.isPortable
    doAssert c.configDir == "/cfg/viewSEG", c.configDir
    doAssert c.logDir == "/state/viewSEG/logs", c.logDir
    doAssert c.cacheDir == "/cache/viewSEG", c.cacheDir

  block linuxDefaultsAndRelativeXdg:
    # Unset or relative XDG variables are ignored (XDG base directory spec).
    let c = context(ofLinux, "/opt/viewSEG/bin", {"HOME": "/home/u/", "XDG_CONFIG_HOME": "rel"})
    doAssert c.configDir == "/home/u/.config/viewSEG", c.configDir
    doAssert c.logDir == "/home/u/.local/state/viewSEG/logs", c.logDir
    doAssert c.cacheDir == "/home/u/.cache/viewSEG", c.cacheDir

  block linuxNoHome:
    let c = context(ofLinux, "/opt/v", {"XDG_CACHE_HOME": "/c"})
    doAssert c.configDir == "/opt/v/config", c.configDir
    doAssert c.logDir == "/opt/v/logs"
    doAssert c.cacheDir == "/c/viewSEG"

  block windows:
    let c = context(ofWindows, r"C:\Program Files\viewSEG", {"USERPROFILE": r"C:\Users\u",
      "APPDATA": r"C:\Users\u\AppData\Roaming", "LOCALAPPDATA": r"D:\Local"})
    doAssert c.configDir == r"C:\Users\u\AppData\Roaming\viewSEG", c.configDir
    doAssert c.logDir == r"D:\Local\viewSEG\logs", c.logDir
    doAssert c.cacheDir == r"D:\Local\viewSEG\cache", c.cacheDir

  block windowsWithoutKnownFolderVars:
    let c = context(ofWindows, r"C:\viewSEG", {"USERPROFILE": r"C:\Users\u"})
    doAssert c.configDir == r"C:\Users\u\AppData\Roaming\viewSEG", c.configDir
    doAssert c.cacheDir == r"C:\Users\u\AppData\Local\viewSEG\cache", c.cacheDir

  block macos:
    let c = context(ofMacos, "/Applications/viewSEG.app/Contents/MacOS", {"HOME": "/Users/u",
      "XDG_CONFIG_HOME": "/ignored"})
    doAssert c.configDir == "/Users/u/Library/Application Support/viewSEG", c.configDir
    doAssert c.logDir == "/Users/u/Library/Logs/viewSEG", c.logDir
    doAssert c.cacheDir == "/Users/u/Library/Caches/viewSEG", c.cacheDir

  block portable:
    for (os, app, cfg) in [(ofLinux, "/r/viewSEG", "/r/viewSEG/config"),
        (ofWindows, r"E:\viewSEG", r"E:\viewSEG\config"),
        (ofMacos, "/r/viewSEG", "/r/viewSEG/config")]:
      let c = context(os, app, {"HOME": "/h", "USERPROFILE": r"C:\h", "APPDATA": r"C:\a"},
        writable = [cfg])
      doAssert c.isPortable, $os
      doAssert c.configDir == cfg, c.configDir
      doAssert c.logDir.endsWith("logs") and c.logDir.startsWith(app), c.logDir
      doAssert c.cacheDir.endsWith("cache") and c.cacheDir.startsWith(app), c.cacheDir

  block portableNeedsWritableConfig:
    # A read-only config/ next to the executable (e.g. under Program Files) is
    # not portable mode.
    let c = context(ofLinux, "/r", {"HOME": "/h"}, dirs = ["/r/config"])
    doAssert not c.isPortable
    doAssert c.configDir == "/h/.config/viewSEG"

  block assetDirsInOrder:
    let none = context(ofLinux, "/usr/bin", {"HOME": "/h"})
    doAssert none.assetDirs.len == 0
    let c = context(ofLinux, "/usr/bin", {"HOME": "/h"},
      dirs = ["/usr/share/viewSEG/assets", "/usr/bin/assets"])
    doAssert c.assetDirs == @["/usr/bin/assets", "/usr/share/viewSEG/assets"], $c.assetDirs
    let w = context(ofWindows, r"C:\v\bin", {"USERPROFILE": r"C:\u"},
      dirs = [r"C:\v\share\viewSEG\assets"])
    doAssert w.assetDirs == @[r"C:\v\share\viewSEG\assets"], $w.assetDirs

  block assetDirsDevelopmentFallback:
    # Development and tests: binaries in <repo>/bin, assets in <repo>/assets,
    # searched after the release and installed layouts.
    let dev = context(ofLinux, "/repo/bin", {"HOME": "/h"}, dirs = ["/repo/assets"])
    doAssert dev.assetDirs == @["/repo/assets"], $dev.assetDirs
    let all = context(ofLinux, "/repo/bin", {"HOME": "/h"},
      dirs = ["/repo/assets", "/repo/bin/assets", "/repo/share/viewSEG/assets"])
    doAssert all.assetDirs == @["/repo/bin/assets", "/repo/share/viewSEG/assets",
      "/repo/assets"], $all.assetDirs
    let w = context(ofWindows, r"D:\repo\bin", {"USERPROFILE": r"C:\u"},
      dirs = [r"D:\repo\assets"])
    doAssert w.assetDirs == @[r"D:\repo\assets"], $w.assetDirs

  block vendorMapDirsInOrder:
    let c = context(ofLinux, "/r", {"HOME": "/h",
      "PARSESEG_VENDOR_PATH": "/x/maps::/missing:/r/vendormaps"},
      dirs = ["/r/vendormaps", "/x/maps", "/h/.config/viewSEG/vendormaps"])
    # user's own, beside the program, then the variable; missing and repeated ones dropped
    doAssert c.vendorMapDirs == @["/h/.config/viewSEG/vendormaps", "/r/vendormaps", "/x/maps"],
      $c.vendorMapDirs
    let p = context(ofWindows, r"E:\v", {"PARSESEG_VENDOR_PATH": r"F:\maps;G:\none"},
      dirs = [r"E:\v\vendormaps", r"F:\maps"], writable = [r"E:\v\config",
      r"E:\v\config\vendormaps"])
    doAssert p.vendorMapDirs == @[r"E:\v\config\vendormaps", r"E:\v\vendormaps", r"F:\maps"],
      $p.vendorMapDirs

  block vendorMapDirsDevelopmentFallback:
    # <appDir>/../vendormaps is beside the program: before PARSESEG_VENDOR_PATH.
    let c = context(ofLinux, "/repo/bin", {"HOME": "/h", "PARSESEG_VENDOR_PATH": "/x"},
      dirs = ["/repo/vendormaps", "/x", "/repo/bin/vendormaps"])
    doAssert c.vendorMapDirs == @["/repo/bin/vendormaps", "/repo/vendormaps", "/x"],
      $c.vendorMapDirs

  block gridSearchPathsWithoutProbes:
    let c = PathContext(os: ofLinux, appDir: "/r/bin")
    doAssert c.gridSearchPaths("/settings/grids") ==
      @["/settings/grids", "/r/bin/grids", "/r/grids"], "settings grids come first"
    doAssert c.gridSearchPaths("/r/bin/grids") == @["/r/bin/grids", "/r/grids"],
      "a shared settings and program grid path appears once"

  block gridDirsInOrder:
    let c = context(ofLinux, "/r/bin", {"HOME": "/h", "PARSESEG_VENDOR_PATH": "/x"},
      dirs = ["/r/bin/grids", "/h/.config/viewSEG/grids", "/x"])
    # user's own, then beside the program: only the ones there; no variable is read
    doAssert c.gridDirs == @["/h/.config/viewSEG/grids", "/r/bin/grids"], $c.gridDirs
    doAssert c.gridCandidates == @[("/h/.config/viewSEG/grids", true), ("/r/bin/grids", true),
      ("/r/grids", false)], $c.gridCandidates
    let d = context(ofLinux, "/repo/bin", {"HOME": "/h"}, dirs = ["/repo/grids"])
    doAssert d.gridDirs == @["/repo/grids"], $d.gridDirs
    let w = context(ofWindows, r"E:\v", {"USERPROFILE": r"C:\u"}, dirs = [r"E:\v\grids"])
    doAssert w.gridDirs == @[r"E:\v\grids"], $w.gridDirs

  block gridShareRoot:
    let settings = r"C:\u\grids"
    let share = r"\\field\qc"
    let shareGrids = share & r"\grids"
    let otherShare = r"\\field\grids"
    let c = context(ofWindows, share, [], dirs = [shareGrids, otherShare])
    doAssert c.gridSearchPaths(settings) == @[settings, shareGrids],
      "the grid search must stop at the share root: " & $c.gridSearchPaths(settings)
    doAssert c.gridCandidates == @[(r"\\field\qc\config\grids", false), (shareGrids, true)],
      "grid candidates must stay on the share: " & $c.gridCandidates
    doAssert c.gridDirs == @[shareGrids], "existing grids must stay on the share: " & $c.gridDirs
    let nested = PathContext(os: ofWindows, appDir: share & r"\bin")
    doAssert nested.gridSearchPaths(settings) ==
      @[settings, share & r"\bin\grids", shareGrids], "the parent can be the share root"
    let trailing = PathContext(os: ofWindows, appDir: share & "\\")
    doAssert trailing.gridSearchPaths(settings) == @[settings, shareGrids]
    let forward = PathContext(os: ofWindows, appDir: "//field/qc")
    doAssert forward.gridSearchPaths(settings) == @[settings, r"//field/qc\grids"]
    let extended = PathContext(os: ofWindows, appDir: r"\\?\unc\field\qc")
    doAssert extended.gridSearchPaths(settings) == @[settings, r"\\?\unc\field\qc\grids"],
      "the extended UNC path must also stop at the share root"

  block gridFilesystemRoot:
    let settings = "/h/.config/viewSEG/grids"
    let c = context(ofLinux, "/opt", {"HOME": "/h"}, dirs = ["/opt/grids", "/grids"])
    doAssert c.gridSearchPaths(settings) == @[settings, "/opt/grids", "/grids"],
      "the parent of /opt must contribute /grids: " & $c.gridSearchPaths(settings)
    doAssert c.gridCandidates == @[(settings, false), ("/opt/grids", true), ("/grids", true)],
      "grid candidates must include the filesystem root: " & $c.gridCandidates
    doAssert c.gridDirs == @["/opt/grids", "/grids"], "existing grids include /grids"
    let trailing = PathContext(os: ofLinux, appDir: "/opt/")
    doAssert trailing.gridSearchPaths(settings) == @[settings, "/opt/grids", "/grids"],
      "a trailing slash still leaves a top-level program folder"
    let root = PathContext(os: ofLinux, appDir: "/")
    doAssert root.gridSearchPaths(settings) == @[settings, "/grids"],
      "the root itself contributes only one grid folder"

  block packagedGridSearchOrder:
    const gridReadme = staticRead("../grids/README.md")
    doAssert "4. `grids/` one directory above the program." in gridReadme.splitLines,
      "the packaged grid instructions must name the fourth location"

  block agentSocket:
    # next to the program when its folder is writable (a build, a portable folder)
    let built = context(ofLinux, "/home/u/viewSEG/bin", {"HOME": "/home/u",
      "XDG_RUNTIME_DIR": "/run/user/1000"}, writable = ["/home/u/viewSEG/bin"])
    doAssert built.agentSocket == "/home/u/viewSEG/bin/viewSEG.sock", built.agentSocket
    # else the user's runtime folder, else the cache folder
    let installed = context(ofLinux, "/usr/bin", {"HOME": "/home/u",
      "XDG_RUNTIME_DIR": "/run/user/1000"})
    doAssert installed.agentSocket == "/run/user/1000/viewSEG/viewSEG.sock",
      installed.agentSocket
    let noRuntime = context(ofLinux, "/usr/bin", {"HOME": "/home/u", "XDG_RUNTIME_DIR": "rel"})
    doAssert noRuntime.agentSocket == "/home/u/.cache/viewSEG/viewSEG.sock", noRuntime.agentSocket
    let mac = context(ofMacos, "/Applications/viewSEG.app/Contents/MacOS", {"HOME": "/Users/u"})
    doAssert mac.agentSocket == "/Users/u/Library/Caches/viewSEG/viewSEG.sock", mac.agentSocket

  block realEnvironment:
    # The host's own context: directories are created on demand under a
    # temporary XDG / known-folder root, never in the user's real ones.
    let root = getTempDir() / ("viewseg_tpaths_" & $getCurrentProcessId())
    for v in ["XDG_CONFIG_HOME", "XDG_STATE_HOME", "XDG_CACHE_HOME", "APPDATA",
        "LOCALAPPDATA", "HOME"]:
      putEnv(v, root / v)
    try:
      doAssert appDir() == getAppDir()
      let dirs = [configDir(), logDir(), cacheDir()]
      for d in dirs:
        doAssert d.startsWith(root) and dirExists(d), d
      doAssert dirs[0].endsWith("viewSEG"), dirs[0]
      # bin/ in this repository: the development fallback finds <repo>/assets
      doAssert assetDirs().len == 0 or assetDirs()[0].startsWith(appDir().parentDir)
      createDir(dirs[0] / "vendormaps")
      doAssert vendorMapDirs()[0] == dirs[0] / "vendormaps", $vendorMapDirs()
    finally:
      removeDir(root)

when isMainModule:
  main()
