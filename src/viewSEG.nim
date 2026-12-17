## viewSEG: a high-performance SEG-Y / SEG-D viewer built on parseSEG and processSEG.
##
## The entry point reads the command line and picks the frontend; see
## docs/architecture.md for the layers. `-d:frontend=imgui` (the default) is the
## Dear ImGui frontend in `viewSEG/ui/imgui`.
##
## `viewSEG [file ...]` opens the window and the seismic files named, each in
## the background, as File > Open file does. `--` ends the options, for a file
## whose name starts with `-`.
##
## `--mcp` turns agent control on for the run (docs/agent-control.md): an
## MCP client can operate the program through a socket, `--mcp=<socket>` or
## the one `--paths` names.
##
## `--mcp-level=look|change|keep|write` sets how far agent control may go for
## this run. It does not change the settings file. A word that is not one of
## those is refused at start.
##
## `--project=<folder>` opens the project in that folder at the start, in
## place of the one open at the last quit; `--project` alone (or with nothing
## after `=`) opens the default project. Naming a project folder or its project.nif also
## opens it directly. Project > Open, New and Close start
## the program again with it (docs/project.md).
##
## `--reset-windows` starts with the windows as at a first start, for when
## they are arranged so that the menus cannot be reached: the default layout
## (every window shown and docked in the main window) and the main window on
## the primary screen at its default size; every other setting is as saved.
##
## Options that print and exit without opening a window:
## - `--version`: the versions of viewSEG, parseSEG and processSEG;
## - `--paths` (or `--where`): the directories in use, one `name: path` per line;
## - `--coords-check`: the coordinate library's versions, the grid folders and one
##   known transform; exit code 0 when the transform is right, else 1.
##
## Options for agent control without opening a window:
## - `--mcp-stdio[=<socket>]`: serve prompts on stdio and relay the client's tool calls;
## - `--mcp-call[=<socket>] <tool> [<arguments>] [--png=<file>]`: one tool
##   call, its answer printed (an image written to `--png`'s file).
##
## A second start that uses the same data folder (where the database lives)
## says that viewSEG is already running, and ends. `--version`, `--paths`,
## `--help`, `--coords-check`, `--mcp-stdio` and `--mcp-call` do not take
## that lock, so they still work while a copy runs.

import std/[options, os, strutils]
import viewSEG/core/[agentlevels, coords, vendormaps, versions]
from viewSEG/core/app/relaunch import FullscreenOption, ProjectByAgentOption, ProjectOption
from viewSEG/core/command import CommandOrigin, coAgent, coWindow
import viewSEG/platform/[errormode, paths, winres] # winres: Windows manifest, icon, version, subsystem
import viewSEG/remote/client

const frontend {.strdefine.} = "imgui"

const
  Usage = "usage: viewSEG [--version] [--paths | --where] [--coords-check] [--help] " &
    "[--reset-windows] [--project[=<folder>]] [--mcp[=<socket>]] [--mcp-level=<level>]\n" &
    "               [--] [file ...]\n" &
    "       viewSEG --mcp-stdio[=<socket>]\n" &
    "       viewSEG --mcp-call[=<socket>] <tool> [<arguments as JSON>] [--png=<file>]"
  Help* = """
Opens the window, and the seismic and survey files and folders named.

Options:
  --reset-windows     Start with the windows as at a first start: every window
                      shown and docked in the main window, and the main window on
                      the primary screen at its default size. For when the
                      windows are arranged so that the menus cannot be reached;
                      Window > Reset the windows (Ctrl+Shift+R) does the same in
                      a running viewSEG. Every other setting stays as saved.
  --project[=<folder>]
                      Open the project in that folder at the start, in place
                      of the one open at the last quit; alone, the default
                      project.
  --mcp[=<socket>]    Turn agent control on for this run: an MCP client can
                      operate viewSEG through the socket (--paths names the
                      default one).
  --mcp-level=<level> The level agent control runs at for this run: look,
                      change, keep or write. It does not change the settings
                      file. Without it, the saved level is used.
  --version, -v       Print the versions of viewSEG, parseSEG and processSEG.
  --paths, --where    Print the folders in use (settings, logs, cache, assets).
  --coords-check      Check the coordinate library: its versions, the grid folders and
                      one known transform. Exit code 0 when it is right, else 1.
  --help, -h          Print this.
  --                  End the options: what follows names files.
  --mcp-stdio         Serve an MCP client on stdio (Linux and macOS).
                      Prompts are available before the desktop starts.
                      Tool calls use its socket.
  --mcp-call          Make one call to a running viewSEG's agent control and
                      print its answer.

A second start that uses the same data folder says that viewSEG is already
running, and ends. A copy with another data folder still starts."""

when frontend == "imgui":
  import viewSEG/ui/imgui/app
else:
  {.error: "unknown -d:frontend=" & frontend & " (known: imgui)".}

type
  CommandAction* = enum
    caRun = "run"                  ## open the window (and `files`)
    caVersion = "version"          ## print the versions and exit
    caPaths = "paths"              ## print the directories and exit
    caCoordsCheck = "coords-check" ## check the coordinate library, print, and exit
    caHelp = "help"                ## print the usage and exit
    caError = "error"              ## a bad argument: print `error` and the usage, exit 1
    caMcpStdio = "mcp-stdio"       ## serve prompts and relay tool calls on stdio
    caMcpCall = "mcp-call"         ## make one tool call through the socket

  CommandLine* = object
    ## What the command line asks for.
    action*: CommandAction
    files*: seq[string]       ## positional data or project paths, as given
    error*: string
    agent*: bool              ## caRun: agent control on (`--mcp`)
    agentLevel*: Option[AgentLevel]
      ## caRun: the level for this run (`--mcp-level`); none uses the settings
    resetWindows*: bool       ## caRun: the windows as at a first start (`--reset-windows`)
    project*: Option[string]
      ## caRun: the folder explicitly named by `--project`; "" for the
      ## default project. With none, startup checks the positional paths or the saved project.
    projectByAgent*: bool
      ## caRun: an agent asked for `project` (`--project-by-agent`, the program's own
      ## when it starts again in a project): opened for the session only
    fullscreen*: Option[(int, int)]
      ## caRun: the main window opens fullscreen on the screen with this top-left corner
      ## (`--fullscreen=<x>,<y>`, the program's own when it starts again)
    socket*: string ## agent control's socket, as given; "" for the default
    tool*, arguments*: string ## caMcpCall: the tool and its arguments (JSON text)
    png*: string ## caMcpCall: where an image the answer holds goes; "" for nowhere

func valueOption(arg, name: string; value: var string): bool =
  ## Whether `arg` is option `name`, alone or as `name=<value>`.
  result = arg == name or arg.startsWith(name & "=")
  if result and arg.len > name.len: value = arg.substr(name.len + 1)

func parseMcpCall(args: openArray[string]; socket: string): CommandLine =
  ## `--mcp-call`'s own arguments: the tool, its arguments, `--png=<file>`.
  result = CommandLine(action: caMcpCall, socket: socket)
  for arg in args:
    if arg.startsWith("--png="): result.png = arg.substr("--png=".len)
    elif arg.startsWith("-") and arg != "-": return CommandLine(action: caError,
      error: "unknown argument " & arg & " after --mcp-call")
    elif result.tool.len == 0: result.tool = arg
    elif result.arguments.len == 0: result.arguments = arg
    else: return CommandLine(action: caError, error: "--mcp-call takes a tool and its " &
      "arguments as one JSON object")
  if result.tool.len == 0:
    result = CommandLine(action: caError, error: "--mcp-call needs a tool to call")

func levelFlagError(word: string): string =
  ## Why `--mcp-level` was refused, naming the four words.
  result = "--mcp-level needs one of " & AgentLevelWords
  if word.len > 0: result.add ", not " & word

func parseCorner(text: string): Option[(int, int)] =
  ## `<x>,<y>` as two whole numbers; none for anything else.
  result = none((int, int))
  let parts = text.split(',')
  if parts.len == 2:
    try: result = some((parseInt(parts[0]), parseInt(parts[1])))
    except ValueError: discard

func parseCommandLine*(args: openArray[string]): CommandLine =
  ## Reads the program's arguments: options first wins (`--version`,
  ## `--paths`, `--coords-check`, `--help`, `--mcp-stdio`, `--mcp-call` and what follows
  ## it);
  ## `--mcp` turns agent control on, `--mcp-level` sets the level for this
  ## run, `--reset-windows` starts with the windows as at a first start and
  ## `--project[=<folder>]` names the project to open (alone, the default), as an
  ## agent's with the program's own `--project-by-agent`; the program's own
  ## `--fullscreen=<x>,<y>` opens the main window fullscreen;
  ## anything else not starting with `-` names a path. After `--` every argument
  ## names a path. Startup checks those paths for a project folder or document.
  result = CommandLine(action: caRun)
  var options = true
  for i, arg in args:
    var socket, value = ""
    if options and arg == "--":
      options = false
    elif options and arg.valueOption("--mcp-stdio", socket):
      return CommandLine(action: caMcpStdio, socket: socket)
    elif options and arg.valueOption("--mcp-call", socket):
      return parseMcpCall(args.toOpenArray(i + 1, args.high), socket)
    elif options and arg.valueOption("--mcp", socket):
      result.agent = true
      if socket.len > 0: result.socket = socket
    elif options and arg.valueOption(ProjectOption, value):
      result.project = some(value)
    elif options and arg.startsWith("-") and arg != "-":
      case arg
      of "--reset-windows": result.resetWindows = true
      of ProjectByAgentOption: result.projectByAgent = true
      of "--version", "-v": return CommandLine(action: caVersion)
      of "--paths", "--where": return CommandLine(action: caPaths)
      of "--coords-check": return CommandLine(action: caCoordsCheck)
      of "--help", "-h": return CommandLine(action: caHelp)
      else:
        if arg.startsWith("--mcp-level="):
          let word = arg.substr("--mcp-level=".len)
          let level = parseAgentLevel(word)
          if level.isNone: return CommandLine(action: caError, error: levelFlagError(word))
          result.agentLevel = level
        elif arg.startsWith(FullscreenOption & "="):
          result.fullscreen = parseCorner(arg.substr(FullscreenOption.len + 1))
          if result.fullscreen.isNone: return CommandLine(action: caError,
            error: FullscreenOption & " needs <x>,<y>")
        elif arg == "--mcp-level":
          return CommandLine(action: caError, error: levelFlagError(""))
        else: return CommandLine(action: caError, error: "unknown argument " & arg)
    elif arg.len > 0:
      result.files.add arg
  if result.agent and result.socket.len == 0 and "--mcp=" in args:
    result = CommandLine(action: caError, error: "--mcp= needs a socket path")

proc instanceDataFolder*(): string {.raises: [].} =
  ## The user's data folder a window start locks: `configDir`, where the
  ## database lives. "" when that folder cannot be made, and the start goes on.
  try:
    result = configDir()
  except Exception:
    result = ""

proc instanceGate*(action: CommandAction; folder: string;
    instead: proc (text: string) {.closure, raises: [].} = nil): int {.raises: [].} =
  ## The entry point's gate. Only a window start (`caRun`) takes the lock on
  ## `folder` (`claimInstance`). Returns 1 when another copy holds it: the
  ## sentence is on stderr and in the message box (`instead` stands in for the
  ## box), and the window is not opened. Every other action returns 0 and does
  ## not take the lock. A lock that cannot be taken for another reason returns
  ## 0: the start goes on.
  if action != caRun: return 0
  if claimInstance(folder) == icAlreadyRunning:
    return sayAlreadyRunning(instead)
  0

proc versionLine(): string =
  "viewSEG " & ViewSEGVersion & " (parseSEG " & ParseSEGVersion & ", processSEG " &
    ProcessSEGVersion & ")"

proc pathsReport*(c: PathContext): string =
  ## The directories `c` resolves to, one `name: path` line each; the search lists
  ## (assets, vendormaps) give one line per directory, in search order, or
  ## `(none)`. Nothing is created.
  result = "app: " & c.appDir & "\n" &
    "portable: " & (if c.isPortable: "yes" else: "no") & "\n" &
    "config: " & c.configDir & "\n" &
    "logs: " & c.logDir & "\n" &
    "cache: " & c.cacheDir & "\n" &
    "agent socket: " & c.agentSocket & "\n"
  if c.assetDirs.len == 0:
    result.add "assets: (none)\n"
  for d in c.assetDirs:
    result.add "assets: " & d & "\n"
  for (d, source, there) in c.vendorMapCandidates:
    if there or source != vsEnvironment:
      result.add "vendormaps: " & d & (if there: "" else: " (not there yet)") & "\n"
  result.add "vendormaps in a project: <project>/vendormaps\n"

proc coordsCheckReport*(c: PathContext): tuple[text: string; ok: bool] =
  ## What `--coords-check` prints: the PROJ and EPSG dataset versions, the
  ## folders the check searches for grid files (each with whether it exists) and WGS 84 at
  ## longitude -99, latitude 0 as UTM 14N, which must be 500000.000 0.000 to within
  ## 1e-3. `ok` is false when that is off or the build has no coordinate library.
  try:
    let candidates: seq[(string, bool)] = when HaveCoords: c.gridCandidates else: @[]
    var gridFolders: seq[string]
    for (dir, there) in candidates:
      if there: gridFolders.add dir
    let k = coordsCheck(gridFolders)
    result.text = "PROJ " & k.projVersion & "\nEPSG dataset " & k.epsgVersion & "\n"
    for (d, there) in candidates:
      result.text.add "grids: " & d & (if there: "" else: " (not there)") & "\n"
    result.text.add "EPSG:4326 -> EPSG:32614 at (-99, 0): " &
      formatFloat(k.easting, ffDecimal, 3) & " " & formatFloat(k.northing, ffDecimal, 3) & "\n"
    result.ok = abs(k.easting - 500000.0) <= 1e-3 and abs(k.northing) <= 1e-3
  except CoordError as e:
    result = (e.msg & "\n", false)

proc runProgram*(params: seq[string]) =
  ## The program, with the command line's arguments `params`: it ends the
  ## process (`quit`) with the exit code.
  discard failCriticalErrors() # a removed disk fails the read; no system dialog box waits
  let cmd = parseCommandLine(params)
  let folder = if cmd.action == caRun: instanceDataFolder() else: ""
  if instanceGate(cmd.action, folder) != 0:
    quit QuitFailure
  case cmd.action
  of caVersion:
    echo versionLine()
  of caPaths:
    stdout.write pathsReport(currentContext())
  of caCoordsCheck:
    let (text, ok) = coordsCheckReport(currentContext())
    if ok: stdout.write text
    else: stderr.write text
    quit(if ok: QuitSuccess else: QuitFailure)
  of caHelp:
    echo versionLine(), "\n", Usage, "\n\n", Help
  of caError:
    stderr.writeLine "viewSEG: ", cmd.error, "\n", Usage
    quit QuitFailure
  of caMcpStdio:
    quit bridge(if cmd.socket.len > 0: absolutePath(cmd.socket) else: agentSocket(),
      ViewSEGVersion)
  of caMcpCall:
    quit callOnce(if cmd.socket.len > 0: absolutePath(cmd.socket) else: agentSocket(),
      cmd.tool, cmd.arguments, cmd.png)
  of caRun:
    echo versionLine()
    quit run(RunOptions(openPaths: cmd.files, persist: true,
      prepareVendorFolder: appDir() / VendorFolderName,
      version: ViewSEGVersion & " (parseSEG " & ParseSEGVersion & ", processSEG " &
        ProcessSEGVersion & ")",
      agent: cmd.agent, agentSocket: if cmd.socket.len > 0: absolutePath(cmd.socket) else: "",
      agentLevel: cmd.agentLevel, resetWindows: cmd.resetWindows, tray: true,
      project: cmd.project,
      projectBy: if cmd.projectByAgent: coAgent else: coWindow, relaunch: true,
      fullscreen: cmd.fullscreen))

when isMainModule:
  runProgram(commandLineParams())
