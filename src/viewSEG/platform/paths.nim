## Where viewSEG keeps its files: settings, logs, the index cache, assets and
## vendor header maps. Standard library only.
##
## **Portable first.** A release is a self-contained folder: when `config/`
## next to the executable exists and is writable, the program runs in portable
## mode and keeps everything it writes there (`config/`, `logs/`, `cache/`).
## Otherwise it uses the per-user directories of the OS:
##
## - Linux (XDG): `$XDG_CONFIG_HOME/viewSEG`, `$XDG_STATE_HOME/viewSEG/logs`,
##   `$XDG_CACHE_HOME/viewSEG`;
## - Windows: `%APPDATA%\viewSEG`, `%LOCALAPPDATA%\viewSEG\logs`,
##   `%LOCALAPPDATA%\viewSEG\cache`;
## - macOS: `~/Library/Application Support/viewSEG`, `~/Library/Logs/viewSEG`,
##   `~/Library/Caches/viewSEG`.
##
## Unset or relative XDG variables fall back to `~/.config`, `~/.local/state` and
## `~/.cache`, as the XDG spec says. With no home directory at all, the folders
## next to the executable are used.
##
## Every rule is a proc over a `PathContext` (the OS, the environment, the
## executable's directory and two file-system predicates), so each OS branch is
## tested on any host. The procs without a context use the real environment;
## `configDir()`, `logDir()` and `cacheDir()` also create their directory.

import std/[os, sequtils, strutils]

const
  AppName* = "viewSEG"
  AgentSocketName* = "viewSEG.sock" ## agent control's socket, unless a path is given
  VendorPathVar* = "PARSESEG_VENDOR_PATH"
    ## Extra directories of parseSEG vendor header maps, separated like `PATH`.

type
  OsFamily* = enum
    ofLinux, ofWindows, ofMacos ## any other Unix uses the Linux (XDG) rules

  PathContext* = object
    ## Everything the path rules read, so tests can supply their own.
    os*: OsFamily
    appDir*: string                           ## the executable's directory
    env*: proc (name: string): string         ## an environment variable, "" if unset
    isDir*: proc (path: string): bool         ## an existing directory
    isWritableDir*: proc (path: string): bool ## an existing directory we may write to

func sep(os: OsFamily): char =
  if os == ofWindows: '\\' else: '/'

func join(os: OsFamily; parts: varargs[string]): string =
  ## `parts` joined with the target OS's separator, without doubling it.
  result = ""
  for p in parts:
    if p.len == 0:
      discard
    elif result.len == 0:
      result = p
    else:
      if result[^1] notin {'/', '\\'}:
        result.add sep(os)
      result.add p.strip(leading = true, trailing = false, chars = {'/', '\\'})

func isAbsolute(os: OsFamily; path: string): bool =
  if os == ofWindows:
    (path.len >= 3 and path[0] in Letters and path[1] == ':' and path[2] in {'\\', '/'}) or
      path.startsWith("\\\\") or path.startsWith("//")
  else:
    path.startsWith("/")

func parentOf(os: OsFamily; path: string): string =
  ## `path` without its last component (trailing separators ignored).
  let trimmed = path.strip(leading = false, chars = {'/', '\\'})
  let cut = if os == ofWindows: max(trimmed.rfind('/'), trimmed.rfind('\\'))
            else: trimmed.rfind('/')
  if cut <= 0: path else: trimmed[0 ..< cut]

proc home(c: PathContext): string =
  result = c.env(if c.os == ofWindows: "USERPROFILE" else: "HOME")

proc xdg(c: PathContext; name, fallback: string): string =
  ## An XDG base directory: the variable when it is an absolute path, else
  ## `fallback` under the home directory, else "" (no home).
  let v = c.env(name)
  if isAbsolute(c.os, v):
    result = v
  elif c.home.len > 0:
    result = join(c.os, c.home, fallback)
  else:
    result = ""

proc winDir(c: PathContext; name, fallback: string): string =
  ## A Windows known folder from its variable, else under %USERPROFILE%.
  result = c.env(name)
  if result.len == 0 and c.home.len > 0:
    result = join(c.os, c.home, fallback)

proc isPortable*(c: PathContext): bool =
  ## True when `<appDir>/config` exists and is writable: everything the program
  ## writes then stays next to the executable.
  c.isWritableDir(join(c.os, c.appDir, "config"))

proc userDir(c: PathContext; kind: string): string =
  ## The per-user directory for `kind` ("config", "logs" or "cache"), or "" when
  ## the environment names no home.
  case c.os
  of ofLinux:
    let base = case kind
      of "config": c.xdg("XDG_CONFIG_HOME", ".config")
      of "logs": c.xdg("XDG_STATE_HOME", ".local/state")
      else: c.xdg("XDG_CACHE_HOME", ".cache")
    result = if base.len == 0: ""
             elif kind == "logs": join(c.os, base, AppName, "logs")
             else: join(c.os, base, AppName)
  of ofWindows:
    let base = if kind == "config": c.winDir("APPDATA", "AppData\\Roaming")
               else: c.winDir("LOCALAPPDATA", "AppData\\Local")
    result = if base.len == 0: ""
             elif kind == "config": join(c.os, base, AppName)
             else: join(c.os, base, AppName, kind)
  of ofMacos:
    let lib = if c.home.len == 0: "" else: join(c.os, c.home, "Library")
    result = if lib.len == 0: ""
             else:
               case kind
               of "config": join(c.os, lib, "Application Support", AppName)
               of "logs": join(c.os, lib, "Logs", AppName)
               else: join(c.os, lib, "Caches", AppName)

proc dirFor(c: PathContext; kind: string): string =
  ## Portable mode, then the per-user directory, then next to the executable.
  if c.isPortable:
    result = join(c.os, c.appDir, kind)
  else:
    result = c.userDir(kind)
    if result.len == 0:
      result = join(c.os, c.appDir, kind)

proc configDir*(c: PathContext): string =
  ## The user's data folder: settings, recent files and the database
  ## (`records/records.vsdb`). A window start locks `instance.lock` in this folder.
  c.dirFor("config")

proc logDir*(c: PathContext): string =
  ## Log files.
  c.dirFor("logs")

proc cacheDir*(c: PathContext): string =
  ## parseSEG's index cache and other data that can be rebuilt.
  c.dirFor("cache")

proc existing(c: PathContext; candidates: openArray[string]): seq[string] =
  ## The candidates that are directories, in order, each once.
  result = @[]
  for d in candidates:
    if d.len > 0 and d notin result and c.isDir(d):
      result.add d

proc assetDirs*(c: PathContext): seq[string] =
  ## Read-only asset directories to search, in order: `<appDir>/assets`, then
  ## `<appDir>/../share/viewSEG/assets` (an installed Linux layout), then
  ## `<appDir>/../assets` (development: the binaries are in `bin/`, the assets
  ## in the repository root). Only the ones that exist.
  let parent = parentOf(c.os, c.appDir)
  c.existing([join(c.os, c.appDir, "assets"), join(c.os, parent, "share", AppName, "assets"),
    join(c.os, parent, "assets")])

type VendorSource* = enum
  ## Where a vendor map folder comes from, in the order they are preferred.
  vsUser = "your settings folder"        ## `<configDir>/vendormaps`
  vsProgram = "beside the program"       ## `<appDir>/vendormaps`, and `<appDir>/../vendormaps`
  vsEnvironment = "PARSESEG_VENDOR_PATH" ## the variable's folders

const VendorFolderName = "vendormaps"
  ## the folder of vendor header maps, beside the program and in every project

proc vendorMapPaths*(c: PathContext; settingsDir: string): seq[(string, VendorSource)] =
  ## The search paths for parseSEG vendor header maps (`*.nif`), in order of
  ## preference and with their sources: the user's own (`<settingsDir>/vendormaps`),
  ## the ones beside the program
  ## (`<appDir>/vendormaps`, then `<appDir>/../vendormaps`: development, as in
  ## `assetDirs`), then each directory in `PARSESEG_VENDOR_PATH`. Each once.
  var candidates: seq[(string, VendorSource)] = @[
    (join(c.os, settingsDir, VendorFolderName), vsUser),
    (join(c.os, c.appDir, VendorFolderName), vsProgram),
    (join(c.os, parentOf(c.os, c.appDir), VendorFolderName), vsProgram)]
  for d in c.env(VendorPathVar).split(if c.os == ofWindows: ';' else: ':'):
    candidates.add (d.strip, vsEnvironment)
  var seen: seq[string] = @[]
  for (d, source) in candidates:
    if d.len > 0 and d notin seen:
      seen.add d
      result.add (d, source)

proc vendorMapCandidates*(c: PathContext): seq[(string, VendorSource, bool)] =
  ## The vendor map search paths with their sources and whether they exist.
  for (d, source) in c.vendorMapPaths(c.configDir):
    result.add (d, source, c.isDir(d))

proc vendorMapSources*(c: PathContext): seq[(string, VendorSource)] =
  ## `vendorMapCandidates` that exist.
  for (d, source, there) in c.vendorMapCandidates:
    if there: result.add (d, source)

proc vendorMapDirs*(c: PathContext): seq[string] =
  ## `vendorMapSources` without the sources.
  for (d, _) in c.vendorMapSources: result.add d

const GridFolderName* = "grids"
  ## the folder of coordinate transformation grid files, beside the program and in every project

func gridParent(os: OsFamily; path: string): string =
  result = parentOf(os, path)
  if os != ofWindows and result == path and
      path.strip(leading = false, chars = {'/'}).rfind('/') == 0:
    return "/"
  if os == ofWindows and (result.startsWith(r"\\") or result.startsWith("//")):
    let server = if result.toUpperAscii.startsWith(r"\\?\UNC\"): 8 else: 2
    if result.find({'/', '\\'}, server) < 0:
      result = path

func gridSearchPaths*(c: PathContext; settingsGrids: string): seq[string] =
  ## The settings grid path, then the paths beside the executable and one directory
  ## above it, stopping at a Windows share root. Each path appears once, regardless
  ## of whether it exists. On POSIX, the parent of a top-level folder is `/`.
  deduplicate([settingsGrids, join(c.os, c.appDir, GridFolderName),
    join(c.os, gridParent(c.os, c.appDir), GridFolderName)])

proc gridCandidates*(c: PathContext): seq[(string, bool)] =
  ## The directories to search for coordinate transformation grid files, in
  ## order of preference, each with whether it exists: the user's own
  ## (`<configDir>/grids`), then the ones beside the program (`<appDir>/grids`,
  ## then `<appDir>/../grids`). Each once, stopping at a Windows share root.
  for d in c.gridSearchPaths(join(c.os, c.configDir, GridFolderName)):
    result.add (d, c.isDir(d))

proc gridDirs*(c: PathContext): seq[string] =
  ## `gridCandidates` that exist.
  for (d, there) in c.gridCandidates:
    if there: result.add d

proc agentSocket*(c: PathContext): string =
  ## Where agent control's socket goes unless a path is given: next to the
  ## executable when that folder is writable (a build in a repository, a
  ## portable folder: whoever shares the folder, a container too, finds it
  ## there); else in the user's runtime folder (`$XDG_RUNTIME_DIR/viewSEG`,
  ## Linux and macOS); else in the cache folder.
  let runtime = c.env("XDG_RUNTIME_DIR")
  if c.isWritableDir(c.appDir): join(c.os, c.appDir, AgentSocketName)
  elif c.os != ofWindows and isAbsolute(c.os, runtime): join(c.os, runtime, AppName,
    AgentSocketName)
  else: join(c.os, c.cacheDir, AgentSocketName)

# ------------------------------------------------------------ real environment

proc appDir*(): string =
  ## The directory of the running executable.
  getAppDir()

proc writableDir(path: string): bool =
  ## `path` is a directory in which a file can be created (checked by creating
  ## one, which also honours Windows ACLs and read-only mounts).
  result = false
  if dirExists(path):
    let probe = path / (".viewSEG-write-test-" & $getCurrentProcessId())
    try:
      writeFile(probe, "")
      removeFile(probe)
      result = true
    except IOError, OSError:
      result = false

proc getEnvVar(name: string): string = getEnv(name)
proc isDirectory(path: string): bool = dirExists(path)

proc currentContext*(): PathContext =
  ## The context of this process: its OS, environment and executable directory.
  PathContext(
    os: when defined(windows): ofWindows elif defined(macosx): ofMacos else: ofLinux,
    appDir: appDir(), env: getEnvVar, isDir: isDirectory, isWritableDir: writableDir)

proc created(dir: string): string =
  createDir(dir)
  dir

proc configDir*(): string =
  ## The data folder of this process (settings and the database), created if
  ## missing. A window start locks `instance.lock` here. Raises `OSError` when it
  ## cannot be created.
  created(currentContext().configDir)

proc logDir*(): string =
  ## The log directory of this process, created if missing.
  created(currentContext().logDir)

proc cacheDir*(): string =
  ## The cache directory of this process, created if missing.
  created(currentContext().cacheDir)

proc assetDirs*(): seq[string] =
  ## The asset search list of this process.
  currentContext().assetDirs

proc vendorMapDirs*(): seq[string] =
  ## The vendor header map search list of this process.
  currentContext().vendorMapDirs

proc gridDirs*(): seq[string] =
  ## The coordinate grid search list of this process.
  currentContext().gridDirs

proc vendorMapSources*(): seq[(string, VendorSource)] =
  ## The vendor header map search list of this process, with each folder's source.
  currentContext().vendorMapSources

proc agentSocket*(): string =
  ## Agent control's default socket for this process (`agentSocket(c)`);
  ## nothing is created.
  currentContext().agentSocket
