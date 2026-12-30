# Agent control

An AI agent can operate viewSEG while you watch it: open a folder, show a record, change
the gain, sort, select and kill traces, look at the result. It talks to the program through
the [Model Context Protocol](https://modelcontextprotocol.io) (MCP), which Claude Code,
Claude Desktop and most AI editors speak. What the agent does happens in the window in
front of you, through the same commands the window's own controls give.

Agent control works on Linux only. The offline prompt bridge works on Linux and macOS.

It is **off by default**, and nothing in viewSEG reaches the network: the agent is a
program you run, on your own computer, that connects to a socket file.

## Turning it on

- Start the program with `--mcp`: `viewSEG --mcp samples/land`. With `--mcp=<socket>` it
  listens on the socket you name instead of the default one.
- Or, in a running program: **Tools > Agent control**. Click it again to turn it off.

It stays on for that run only. When a project is already open, a change of project quits
the program and starts it again in the project chosen (docs/project.md). The new start keeps
agent control on at the same socket and level if it was on when the project changed.
The sure sign is the connection closing, or a call answered that viewSEG is closing or not
running; a reply's `restarting` says it is coming. Then call again until it answers and read
`state` again: `project` names the one open. Nothing else means a restart.
At keep or write, Open replies after viewSEG checks the project folder on a background job.
Direct socket clients reconnect on the same socket before calling `wait`. The stdio bridge
reconnects on the next tool call once viewSEG is listening again.
If the check fails, the reply gives the reason and the connection and current project stay open.
If the call times out or you turn off agent control while the check is running,
viewSEG cancels the check and keeps the current project open. Another Open can proceed.
At level `write`, New returns `status=asked` and an ask ID when it needs the user's
approval. If the user already allowed New in that parent folder for this run, the command
returns the ordinary result. Once creation succeeds, the program restarts in the new project
when a project is already open. With no project open, the new project opens in place.
New project locks the destination and checks that it is empty before writing the project.
It saves the current window arrangement, when available, to the new project's `layout.nif`
with an empty window book.
If creation fails, viewSEG removes the files and empty folders it just made while keeping
any lock it acquired. The error in Messages names any files or folders that could not be
removed.
The restart opens a project requested by an agent as the agent's (using `--project-by-agent`).
That choice lasts for the session, so it is not
the project reopened at the next start nor in the recent projects. While it is on, the status
bar shows **agents: on** first, at its left end, dim. While an agent is connected it says
what the agent asked last, in the warning colour: **agent: state**, **agent: screenshot**,
**agent: command show file** (**agent connected** before its first call); after its last
call it stays for 5 seconds, halfway to dim, so that an agent calling from a shell
(`--mcp-call` connects, calls and disconnects within milliseconds) is seen too. Hover over
it for the socket's path and the agents' names. Messages shows when agent control was turned on,
which agents connected, and the commands viewSEG handled, including their arguments and replies.
The stdio bridge handles some requests itself, so those replies can appear only in the client.
Messages summarizes repeated read-only calls (`state`, `headers`, `screenshot`, `wait`) and
similar connections and disconnections within 10 seconds, for example
`12 more "state" calls in the last 10 s`.

The socket is, unless you name one:

1. next to the program when its folder is writable: `bin/viewSEG.sock` for a build in the
   repository, `viewSEG.sock` in a portable folder;
2. else `$XDG_RUNTIME_DIR/viewSEG/viewSEG.sock`;
3. else `viewSEG.sock` in the cache folder.

`viewSEG --paths` prints it (`agent socket: ...`).

## Connecting a client

An MCP client starts its server as a program and talks to it on its standard input and
output. That program is viewSEG itself, started with `--mcp-stdio`. It opens no window
and relays tool calls to the desktop.

The MCP handshake tells the client that it can save project data and supported settings at
`keep` or `write`. At `write` it can request supported file writes outside the project for
you to approve in **Messages**.

**Claude Code** (a `.mcp.json` in the project, or `claude mcp add`):

```json
{
  "mcpServers": {
    "viewSEG": {
      "command": "/path/to/viewSEG/bin/viewSEG",
      "args": ["--mcp-stdio"]
    }
  }
}
```

```sh
claude mcp add viewSEG -- /path/to/viewSEG/bin/viewSEG --mcp-stdio
```

**Claude Desktop** (`claude_desktop_config.json`) and other clients (VS Code, Cursor, ...)
take the same command and arguments. Give `--mcp-stdio=<socket>` when the program was
started with `--mcp=<socket>`.

The client can list tools and use `prompts/list` and `prompts/get` before the desktop starts.
A tool call made while no viewSEG listens returns instructions for starting the desktop.
The client connects on the next tool call and reconnects after the program restarts.

### The program on the desktop, the agent in a container

When the agent runs in a devcontainer that shares the repository folder with your desktop
(Linux), start the program from the repository on the desktop:

```sh
cd ~/path/to/viewSEG
bin/viewSEG --mcp samples/land
```

The socket is `bin/viewSEG.sock`, inside the shared folder, so the client in the container
reaches it with the command above (`/workspaces/viewSEG/bin/viewSEG --mcp-stdio` in a
container that mounts the repository at `/workspaces/viewSEG`). A network port would not
work: a container and the desktop each have their own loopback. Two conditions: the
container's user has the same user id as yours (devcontainers set it so), and the folder is
shared by a Linux kernel (Docker Desktop on macOS or Windows does not pass sockets through
shared folders).

### From a shell

One call, its answer printed:

```sh
bin/viewSEG --mcp-call state '{"parts": ["panels"]}'
bin/viewSEG --mcp-call command '{"kind": "sort", "order": [{"field": "channel"}]}'
bin/viewSEG --mcp-call wait
bin/viewSEG --mcp-call screenshot '{"window": "plot"}' --png=plot.png
```

`--mcp-call=<socket>` names the socket. The arguments are one JSON object. The exit code is
0 when the call succeeded, 1 when it was refused or failed (arguments that are not a JSON
object are refused at once), 2 when no viewSEG of yours listens.

### What the server tells a client when it connects

The server's instructions, sent with the handshake, hold a short how-to-work text:

- the four levels by name (`look`, `change`, `keep`, `write`) and what each allows, each
  including those before it; the level this run is at is `state.agent`;
- the order of work: open or make a project, load the survey, open a file, `wait`, then QC;
- the five shipped guides by name ([Shipped prompts](#shipped-prompts));
- the six write-class kinds by name (`export settings`, `export layout`, `export messages`,
  `new project`, `slice by shot log` and `export SPS`), which an agent at `write` asks for,
  each with the user's approval in Messages;
- that a project change (the agent's or the user's) ends this instance and starts a new
  one: the sure sign is the connection closing, or a call answered that viewSEG is closing
  or not running; a reply's `restarting` says it is coming. Then call again until it
  answers and read `state` again: `project` names the one open. Nothing else means a
  restart.

The `command` tool's description names the write-class kinds it leaves out of its schema
(`export settings`, `export layout`, `export messages`, `new project`, `slice by shot log`
and `export SPS`), which an agent at `write` asks for with the user's approval in Messages,
and the kinds refused at every level.

## Shipped prompts

MCP clients can offer these guides. The client fetches a guide as text for you to
review before asking it to perform any steps. Tool calls made while following the
guide use your current control level.

<!-- guide-index:begin (generated by `nim agentpage`; do not edit) -->

| Guide | What it does |
|---|---|
| [`check-first-breaks`](user/prompts/check-first-breaks.md) | Check first-break picks against the model on the displayed record. |
| [`check-receiver-positions`](user/prompts/check-receiver-positions.md) | Find receivers whose header position disagrees with the survey. |
| [`explain-map-filter`](user/prompts/explain-map-filter.md) | Explain a map filter and apply a requested change. |
| [`import-shot-log`](user/prompts/import-shot-log.md) | Import a shot log into the project and read the shot table. |
| [`choose-coordinate-systems`](user/prompts/choose-coordinate-systems.md) | Set the project's coordinate system and choose one for a survey file. |

<!-- guide-index:end -->

The socket and stdio bridge both advertise `prompts` at initialization.
`prompts/list` returns the catalogue's names and descriptions in one page. Call
`prompts/get` with an exact `name` to read the guide as a text message. The guides
take no arguments. Omit `arguments` or send an empty object. A supplied list cursor
is invalid. These methods work at every control level, and the stdio bridge can
answer them before the desktop program starts.

## The tools

| Tool | Arguments | Answers with |
|---|---|---|
| `command` | One command: its `kind` and the fields that kind takes (below) | What the program said while carrying it out; an error when the command was refused, or did not fit the state (a gather out of range) |
| `state` | `parts` (which of the [state parts](#state-parts); all when not given), `messages` (how many of the newest, 20), `since` (a message serial), `limit` (the longest list, 200), `panel` (1), `only`, `offset` (0), `rows` (200, at most 2000) | What viewSEG holds now, by [part](#state-parts) |
| `headers` | A trace: `trace` (its survey-wide id), or `panel` and `position` (0 is the first shown: the leftmost, or the topmost when time runs across), or `file` (an open file's id) and `index` | The trace's keys (stations, coordinates, offset, channel, status) and every field of its headers: block, field, stored `value` as text, byte offset, and size. A standard code also has a separate `meaning` under the revision of the file or SEG-D record holding the header, for example `seismic data`, `not set` (a 0 the revision does not list), `optional use` (left to the user) or `not in the standard`. The answer includes `vendor`: what the vendor header maps decode of the trace's own header blocks (each block with its `map`, `mapFile`, `block` and `fields`: `name`, `value`, `unit`, `label`, `flags`; empty when no map applies). Read from the file in the background, so the answer may come a few frames later; a file whose drive has not answered for 3 s is answered with an error saying so |
| `screenshot` | `strip` (instead of `window`: the picks' strip, below), `window`: `window` (the whole window, default), `plot` (the Seismic window's picture of the traces alone, as drawn: turned when time runs across), `seismic`, `aux` (the Aux window), `aux plot` (its picture of the traces alone), `map` (the Map window), `files`, `records`, `headers` (the Headers window), `messages`, `jobs`, `toolbar`, `statusbar`, `spectrum` (the live Spectrum panel), `fft` (the FFT window opened last), `fft 2` (FFT window 2), `new plot 3` (analysis window 3), `compare` (the compare window); `maxSize`, the longest side in pixels (1600; larger pictures are scaled down) | A PNG. `plot` is refused, with what the window says instead, while the Seismic window shows no picture of traces (every trace hidden by the trace filter, a record being read, the window behind another tab). Once the program has started, every picture is refused while the main window is minimized or hidden and no window outside it is on show |
| `wait` | `timeout` in seconds (30; at most 300) | Whether everything is done: no job running or waiting, every panel's picture read, sorted and drawn (a panel whose trace filter hides every trace has `nothing to draw`, which counts as done), what the Headers window has on screen read, every spectrum window's spectrum computed, and no write waiting for an answer (an open ask is named); else what is still going. Call it after a command that reads data, before `state` or `screenshot` |

### State parts

Each part of `state`, with the arguments it reads besides `parts`. A table part gives its
rows only when named in `parts`; without `parts` it gives its summary. `rows` and `offset` are
refused when no table part is named, and a non-zero `offset` when more than one is. See
[Picks and geometry as numbers](#picks-and-geometry-as-numbers),
[Flagged stations from Import survey](#flagged-stations-from-import-survey),
[Trace rules and station moves](#trace-rules-and-station-moves) and
[Plot explanations in state](#plot-explanations-in-state).

<!-- state-parts:begin (generated by `nim agentpage`; do not edit) -->

| Part | Table part | What it gives | Arguments |
|---|---|---|---|
| `program` | no | The program's folders, theme, versions and author, and the shortcuts when named. |  |
| `fileList` | no | The file list and the Follow the latest file setting. | `limit` |
| `reopenOptions` | no | The Reopen with options controls and their current values, only when named. |  |
| `seismicOptions` | no | The Seismic window's controls and their current values, only when named. |  |
| `mapOptions` | no | The Map window's controls and their current values, only when named. |  |
| `spectrumOptions` | no | The Spectrum window's controls and their current values, only when named. |  |
| `spectrogramOptions` | no | Each Spectrogram window's controls and their current values, only when named. |  |
| `envelopeOptions` | no | Each Envelope window's controls and their current values, only when named. |  |
| `correlationOptions` | no | Each Correlation window's controls and their current values, only when named. |  |
| `fkOptions` | no | Each F-K window's controls and their current values, only when named. |  |
| `vibratorOptions` | no | Each Vibrator analysis window's controls and their current values, only when named. |  |
| `vibratorQcOptions` | no | The going or last Vibrator QC run and availability of the agent command, only when named. |  |
| `shotLogOptions` | no | The Shot log window's controls and the values the application holds, only when named. |  |
| `shotColumnsOptions` | no | The shot-log import's Columns window controls and the map the import was staged with, only when named. |  |
| `qualityOptions` | no | The Trace quality window's controls and the values the application holds, only when named. |  |
| `missingOptions` | no | The Missing traces window's controls and the values the application holds, only when named. |  |
| `headersOptions` | no | Headers controls and their values, plus saved and default column arrays, only when named. |  |
| `outputOptions` | no | The Output window's controls and the write choices the application holds, only when named. |  |
| `outputTextOptions` | no | The Text header template editor's controls and kept template count, only when named. See project.textHeaders.items for the templates. |  |
| `outputBinaryOptions` | no | The Binary header set editor's controls and kept set count, only when named. See project.binaryHeaders.items for the sets. |  |
| `files` | no | The open files, each with the survey-wide id of its first trace. |  |
| `panels` | no | The Seismic and Aux panels: the file and record shown, view, display, filters, edits and first breaks. | `limit` |
| `selection` | no | The selected and hovered traces. | `limit` |
| `map` | no | The map's view, layers, options, filters and selected points. | `limit` |
| `jobs` | no | The jobs, with their state, progress and error. |  |
| `messages` | no | The newest messages. | `messages`, `since` |
| `survey` | no | The survey's layers and missing datum grids. |  |
| `headers` | no | The Headers window: its tab, options and what it has on screen. When named, trace.edits lists the chosen traces' edit lines. | `limit` |
| `memory` | no | What is remembered about files, as File memory listed it last, and what the records database holds. | `limit` |
| `leapSeconds` | no | The Leap seconds window's file, Known complete through date and entries. |  |
| `spectra` | no | The live Spectrum panel and the FFT windows, with their curves. | `limit` |
| `displayPresets` | no | The named display presets. |  |
| `plots` | no | The analysis windows (New plot), with their settings and numbers. | `limit` |
| `project` | no | The open project, its data folders and survey, and the grid folders. |  |
| `projectDatabases` | no | The last list from Project databases: name, project folder, last opened, size with side files, state and the database read error if any, and the list's status. |  |
| `properties` | no | The properties of the file the Seismic window shows. |  |
| `compare` | no | The compare window: slots A and B, the correlation table and the Explain texts. |  |
| `compareOptions` | no | The Compare two traces controls and display settings, only when named. |  |
| `settingsOptions` | no | The Settings window controls and their current values, only when named. |  |
| `projectOptions` | no | The current Project controls and the New project rows with empty values even when New project is closed. Only when named. |  |
| `crsOptions` | no | The Choose the coordinate system controls, with empty values even when the window is closed. Only when named. |  |
| `archive` | no | The project's references, the one in use and any archive problems. Only when named. |  |
| `referenceOptions` | no | The reference archive and Store as reference controls. Only when named. |  |
| `generateOptions` | no | The Generate a reference controls without draft edits. Only when named. |  |
| `sliceOptions` | no | The Slice by shot log controls and accepted choices. Only when named. |  |
| `leapOptions` | no | The Leap seconds controls and reasons for disabled actions. Only when named. |  |
| `memoryOptions` | no | The File memory controls and reasons for disabled actions. Only when named. |  |
| `shortcutsOptions` | no | The Keyboard shortcuts filter and group controls. Only when named. |  |
| `vendorMaps` | no | The vendor header maps, their folders and problems. |  |
| `quality` | yes | The Trace quality window's controls and its folder run: running, done, cancelled or failed, and its table of stations, paged. | `rows`, `offset` |
| `missing` | yes | The Missing traces window's controls and its folder run: running, done, cancelled or failed, and its table of stations, paged. | `rows`, `offset` |
| `vibratorQc` | yes | The Vibrator QC window's run: listing, running, done, cancelled or failed, and its table of files, paged. | `rows`, `offset` |
| `picks` | yes | The first-break picks and stored marks of a panel's record, a row per trace. `shotTime` is the trace's start in a continuous record. | `panel`, `only`, `rows`, `offset` |
| `geometry` | yes | The stations, positions and offsets of a panel's record, a row per trace. `shotTime` is the trace's start in a continuous record. | `panel`, `only`, `rows`, `offset` |
| `flaggedStations` | yes | The stations the last Import survey report flags, a row per station line. | `rows`, `offset` |
| `traceRules` | yes | The project's trace rules, a row per rule, and whether the list is kept. | `rows`, `offset` |
| `stationMoves` | yes | The project's station moves, a row per move, and whether the list is kept. | `rows`, `offset` |
| `agent` | no | The agent level, what each class of command may do and the writes waiting for an answer. |  |
| `generate` | no | The Explain texts of Generate's previews. |  |
| `references` | no | The open reference windows and the Explain texts of their plots. |  |
| `shotLog` | yes | The Shot log window's saved option, and its shot table: the columns and a page of rows, each with the row number `select shot log rows` takes and the problems the window flags. | `rows`, `offset` |
| `componentColours` | no | The component colours. |  |
| `jobCounts` | no | A page of the project's stored job counts, read from the database when named. |  |

<!-- state-parts:end -->

#### What the parts hold

- `projectDatabases`: The last list from Project > Database > Project databases, in database
  key order. Each entry in `databases` gives the displayed `name`, project folder `path`,
  local `lastOpened` time, `size` of the database and its side files, `state`, `why` (the
  database read error, shown as the window's tip for a database it could not read; empty
  otherwise) and `fromRecent` (true when
  the name is that of a recent project).
  A row without a recorded name or a matching recent project shows the database key as its
  name. Unknown folders and times are empty strings. `status` says in the window's words
  whether the list is being read ("Reading...": a refresh of a list that has rows keeps
  them and says this until the new list comes; a read error of the earlier listing takes
  precedence), could not be read ("The list could not be
  read: ..."), is empty ("No project database on this computer."), or was never read
  ("Not read yet..."); it is empty when the list has rows. Reading this part never starts a
  listing: it gives the window's last list for this session.

- `leapSeconds`: The table in Tools > Leap seconds. `path` is the `leapseconds.nif` path shown
  in the window, or “Not saved: there is no settings folder.” `knownCompleteThrough` is
  the date the window shows after “Known complete through”. Each entry gives its `date` and
  `gpsMinusUtc` in seconds, newest first.

- `program`: The program's own folder and working folder (`program`: see "Paths" below; with the theme the settings name, `theme`, "" when it follows the system, the themes there are, `themes`, whether idle drawing is on (`idleDraw`), the size picked under Window > Size (`uiSize`), when the program `started` (ISO-8601 UTC with nine fractional digits, so starts within the same second can be distinguished: a new instance after a restart answers with a later time), and the `versions` of viewSEG, parseSEG, processSEG and Nim, and the build, the `author`, `email` and `copyright` line Help > About shows, and, when `program` is named in `parts`, `shortcuts`, the keyboard and mouse gestures Help lists, each with its `group`, `keys` and `what`; without `parts`, only their number, `shortcutCount`).
- `fileList.followLatest` is the current Follow the latest file setting in the File menu and
  the Files window.
- `fileList.options` lists the Files window's controls in draw order, including the project
  data-folder star, saved column sort and the Treat as and Trace order menu choices for
  `fileList.chosen` when it is a listed seismic file. Other seismic rows give their effective
  kind and order in `entries[].treated`. The all-parts read includes the controls through the
  sort header. Name `fileList` in `parts` for the row controls, row menus and footer. The
  name filter takes up to 128 bytes and is saved in
  `layout.nif`, along with the column sort. Signature files is hidden when it is on and the
  listing has no signature files. Each option gives its `id` (`files.<name>`), `label`,
  `explain`, current `value`, whether it is `available` (with `whyNot` if unavailable), and
  the `change` command that sets it or the reason none does (`refused`). The Follow tooltip
  says whether it is on or off, and the Open folder tooltip includes the menu shortcut.
  The file row's `explain` describes what selecting a file does. In the window, its tooltip
  gives the individual file's path, size and modification date. The Treat as and Trace order
  menus, their choices and the long part of the column sort have explanations for the agent.
  `files.file` is available when the table draws at least one selectable file row after applying
  the name filter and signature controls. Survey files count as file rows.
- `reopenOptions` is returned only when named in `parts`. Its `options` list follows the
  Reopen with options dialog's order for a seismic, `.dat` or `.vib` file. Each row gives
  its `id`, `label`, any tooltip as `explain`, `value`, `available` with `whyNot`
  when unavailable, and `change` (the `reopen` field that sets it) or `refused` (headings,
  the demultiplexed folder and the Cancel buttons). While the dialog is open, values include choices and text being edited.
  Otherwise, the read uses the options of the file shown in Seismic, with the listing-wide
  checkbox off. The format-specific rows follow the selected standard: by the file's format
  for the one it was read as, else every row that standard can have. With no file to reopen,
  the common seismic rows are unavailable. The Standard and Reading headings carry their
  current-status lines.
- `files`: The open files (each with `firstTrace`, the survey-wide id of its first trace, and, for a vibrator controller's signature file decoded in memory, `signature`: its `kind` (`dat` or `vib`), `samples`, `intervalUs` with `intervalAssumed` (neither kind states it), `complete`, `stopped` (its words, "" when not), `decodedAs`, the `traces` of its layout (`name`, `code`, `unit`), and for a `.dat` its `controller`, `vibrator`, `fileNumber`, `trigger`, `declared`, `forceChannels` and `swapped`, for a `.vib` its `controller` (null: not in the file) and `controllerFrom`, `fileCounter`, `recordingBegan`, `frames`, `trigger` (`source`, `frame`, `sigmaFrames`, `startHz`, `rateHzPerS`, `crossings`), `timeZero`, `primarySet` (always `B`) and `pair`).
- `seismicOptions`: Use `{"parts":["seismicOptions"]}` for the current Seismic panel's controls,
  including controls in its popovers. The `options` rows carry stable IDs, labels, current values,
  availability and any reason a control is unavailable, plus the tooltip where the window shows
  one. `change` names the command and its arguments, or `refused` gives the reason there is no
  command. While the Go to record popup is drawn, Place gives its text, including an empty
  value if cleared. Otherwise, Place gives the current record's one-based position.
  The read includes the active preset rename, trace filter and time shift drafts while their
  popovers are open. The overview omits this part.
- `mapOptions`: Use `{"parts":["mapOptions"]}` for the Map window's controls in draw order: the
  strip, the Layers popover (the colour choices, the group ticks, the template, the fold layers
  and their bins, offsets and sectors, the shots in the folder, the underlay rows, the filters with
  their Select buttons and position tolerance, and the noise exclusion) and the gear popover.
  Each row has the fields of
  the Seismic read, with the window's own words. The values follow the Map as its controls
  change, including when the popovers are closed. Underlay controls are disabled while the
  Underlays group is hidden. Each underlay's rows carry its own ID, even when file names match.
  Their command descriptions say whether a change needs Keep, lasts for the session, or is
  refused under the ownership rules. The layer rows of the popover stay in `map`'s
  `options`. The `map` part still lists the filters, the noise exclusion and the layers. The
  overview omits this part.

- `panels`: The panels (the Seismic window, panel 1, and the Aux window's, listed while it is open, each with its `role`, `seismic` or `aux`; file, record, layout, view: the traces and times shown and the plot's pixels along each, `columns` along the traces and `rows` along time whichever way it is turned; display and gain, with its `orientation`, display header, order, trace filter, polarity, its filters (`processing`) and which of the traces shown they reach (`filtersReach`: `none` when no filter is applied, `all`, `seismic` when the auxiliary traces shown are passed by, `no trace` when every trace shown is auxiliary and `aux` is off), `positions`: the trace index in its file at each position in the order shown, the killed, reversed and excluded traces, the effective ones: the file's own and those of the record shown that a project rule edits (`killed`, `reversedTraces`, `excludedTraces`), the traces a project rule edits with the kinds and since when (`ruleEdits`: each `trace` and its `kinds`, each with `since` (UTC POSIX seconds) and `sinceWords`, or `always` true and `sinceWords` "in all records" for a rule with no start), the traces with their own filter (`ownFilters`); each of those lists holds at most `limit` items and has beside it how many there are in all (`positionCount`, `killedCount`, `reversedTraceCount`, `excludedTraceCount`, `ruleEditCount`, `ownFilterCount`; always given, 0 with no file shown), `allReversed`, what Undo and Redo would do (`undo`, `redo`), where the file stands in what is remembered (`remembered`: its `state`, `reading`, `lookingUp`, `checking` (its hash of every byte decides; its edits are refused meanwhile), `new`, `confirmed` or `session` (nothing is remembered in this run); `identityKnown`, `confirmed`, its `content` id in the records database (0 for none), and `checking` with `checkingWords`, what its edits wait for), and whether the picture is `complete`; its `level`, the record's, and `levelOver`, the traces it is taken over when not every one: "every 4th trace"). With the first-break overlay on, a panel's `firstBreaks`: its `state`, the traces `picked` and `modelled`, `offsetsFrom` (`survey` or `file`), the model's `velocities` (one or two, in `velocityUnit`), `interceptMs`, `crossover` (null with one segment), `picksUsed` and its `words` (the key's tooltip), and, with a model, what the flagging rule found: `comparableTraces`, `noBreakFoundTraces` (within the offsets where breaks are seen: no confident pick; never flagged), `beyondRangeTraces` (beyond those offsets, where fewer than a fifth of the traces have a break near the record's fit: never judged), `farOffModelTraces` (the first pass found a break outside the guided window — four sigmas of the fit's scatter, at least 20 ms and at most 100 ms — and at most 400 ms from the model, not before its intercept less the limit, and the guided window none: flagged), `givenModelMismatch` (a given model that does not match the record's breaks: its median past the limit, its misfit more than twice the picks' scatter, or fewer than half the comparable traces the record's own fit finds; the words then give the record's own fit and `sourceStatement` is ""), `offModelTraces`, `offNeighbourTraces`, `flaggedTraces` (the key's count: off the model, off its neighbours or far off the model), `limitMs` (the record limit), `sigmaMs`, `neighbourLimitMs`, `medianPickMinusModelMs`, `secondPass` (the picks are the guided pass's; a trace compared on its first-pass pick, its guided one not within the window, shows that pick), `sourceStatement` (the lean or constant of the picks, "" for none), `earlyBearingDeg` (the lean's direction as a compass bearing clockwise from north, x taken as east and y as north) and `earlyTowardAngleDeg` (the same as the angle from +x towards +y), `passNote` (why the second pass was not made, when it was not), `picksGuided` (`by this model`; `by another model, while this one's are made`; or `by another model: this one's could not be made`, when its picking was stopped or failed) and `guideNote` (that in words, when the picks are another model's).
  While traces selected last are kept, each panel with a file gives `lastTraces`.
  Its `traces` lists the matching trace IDs and `missing` says which traces are absent.
  Both are empty while a trace the panel shows is selected or a job is writing the file's
  station keys. The search resumes once the job finishes. It covers the whole
  record, including hidden traces and traces shown only in the other panel. It takes the
  first match in plot order, then searches the remaining traces in file order.
- `selection` gives the number of traces kept for the windows that follow in `last`.
- `map`: The map (its view, each layer with its points and whether it is shown, `options`: each filter and layer with its `id`, `label`, `explain` (the window's tooltip), `value`, `available` (and `whyNot`), and `change`, the command that sets it, or `refused`, why none is offered; the points selected and hovered with where they are and their stations; with a filter on, `filters`, and, when the noisy-trace test has run on the record shown, `noise`: `area` (which rule set the exclusion area, in words), `notes`, `choice` (`auto`, `time`, `radius`, `steps`), and the traces by outcome: `judged`, `inArea`, `outsideTemplate` (traces left out for being outside the record's template, when a relation file gives one and the setting `noise.templateOnly` is on), `sensorOrStationUnknown`, `incompleteNodes`, `noSamples`, `notJudged`, `noisy`, `weak`, `louder`, with `lines` and `linesReached`; and `geometry`, the position check of the record shown, below).
  Its `template` includes the configured shape, line and channel counts, and box half-widths
  even when the template box is hidden. `fold` gives the layer, stored-fold switch, bin sizes
  and offset and azimuth settings. `colourBy` gives the kind, side and component.
  `folderShots.shown` says whether shots in the listed folder are marked.
- `messages`: The newest messages (each with its `serial`, local `time` as "2026-11-18 14:03:59", `severity`, `source`, `text` and `where`).
- `shotLogOptions` gives the Shot log controls in draw order. Request it with
  `{"parts":["shotLogOptions"]}`. Follow the plot and Follow the pointer give the saved settings.
  The grid rows describe the current layout. Clear sort counts sort keys that match a grid column.
  The Undo and Redo rows give the edit counts. The Row and Cell entries describe grid actions.
  The filter, Problems only, Only selected, Allow editing, tabs and unsubmitted SPS options
  belong to the user in the window. Their rows give an empty value. The `export SPS` command takes
  its own `spsOptions` and requires a file name in `spsDest`. Its row reports whether the command
  can start with a supplied destination. A running export, an empty table or a table in which no shot has a shot point prevents it from
  starting; the row and the refusal give the sentence the window's Export tip gives. The same read works with the window open, closed or never opened, and with the app
  minimized.
- `shotColumnsOptions` gives the Columns window of a shot-log import in draw order: Delimiter,
  lines to skip, header row, Clock, Time pattern, Presets, Missing values, each column's Meaning
  and Name, Apply, Cancel and Guess again. Request it with
  `{"parts":["shotColumnsOptions"]}`. Alongside `options`, `shotColumnsOptions.map` gives
  the complete staged map in the form `logMap` takes. It includes `timeSplit`, `decimalComma`
  and `lengthUnit`, which have no controls in the window. The rows show the staged values.
  Unapplied edits belong to the user in the Columns window. Presets fills the user's Time
  pattern and Guess again fills the user's draft map.
  At `keep`, Apply sends `logAcceptMap: true` with the staged `logReview` and the whole
  `map` as `logMap`. To change a setting, edit the field named in its row's `change` and
  send the rest of the map unchanged. Cancel sends `logDropMap: true` with that `logReview`.
  While job counts are being committed, all rows that offer a command are unavailable
  and their `whyNot` says why. Otherwise Apply's `whyNot` gives any validation error for
  the staged map.
  With no import staged, `map` is absent and the controls have no value and say
  "No shot log is being imported."
  The same read works with the window open, closed or never opened.
- `shotLog`: The Shot log window's saved option (`shotLog`: `followPlot`, and `options` with what it does and the command that sets it) and the shot table as the window holds it (`table`). `table.columns` lists every column but an ignored one, in catalogue order (the window may hide or move some), each with its `col` (what `edit shot log cell` takes as `logCol`) and `name`. `table.rows` is a page of the shots in time order, paged like the other tables (`rows`, `offset`, `total`, `next`; rows only when `shotLog` is named in `parts`). Each row has `row` (the number `select shot log rows` and `edit shot log cell` take), `time` (as the window's Time (UTC) column), `timeUs`, `cells` (one text per column in the order of `columns`) and `problems` (the Shot log window's status tooltip for that row: the texts it flags, joined with "; ", empty when the row has no warning). `table.revision` changes when the table does. With no shot table read, `rows` is empty and `notes` says so. Nothing is read from disk to answer.
- `componentColours`: The component colours (`componentColours`: `hydrophone`, `vertical`, `inline` and `crossline`, each `#rrggbb`, and `options` with what each does and the command that sets it).
- `headers`: The Headers window (`headers`: the tab shown, its toggles, the saved `columns`, `tableFields` and `tableScope`, `options`, each saved option with what it does and the command that sets it, what it has on screen, the traces its Trace tab is about with what its reader read of each (and the groups of its keys a geometry join gave), and the facts its Summary gives of the file the plot shows: the summary, the coordinate units and reference, the file headers, the join). The vendor fields each trace read for the Headers window has (`headers`'s `trace.read` entries: `vendor`, the blocks the maps decode of its header extensions, each with its `map`, `block` and `fields`).
  Name the `headers` part explicitly for `trace.edits`. Each entry gives the survey-wide
  `trace` ID and its `lines`, with `what`, `source` and `since` as shown in
  **Headers > Trace > Edits**. The usual `limit` applies to the chosen traces. Every edit
  line of each returned trace is included. The read uses data held in memory.
  Rows describe stored edits. The file's own filter includes its placement relative to
  the plot's filters. While exclusive work on the file is pending, a line names the
  work and the read omits that placement and other index-dependent details.
  Pick marks give the stored verdict, reason and any override. The plot and the picks
  table show when a mark is stale. If no panel can list the marks, a line explains why.
  A line that only explains a gap has that sentence in `what` and empty `source` and `since`.
  An affected trace in `headers.trace.read` has `startTime: "unknown (drawn from 0)"`.
  The `headers` tool returns the same field for an affected trace.
- `memory`: What is remembered about files (`memory`: the records database, `records` (`state`: `none` when nothing is remembered in this run, `opening`, `ready`, `readOnly`, `unavailable` (with `why`), `closed`; its `path`), and as File memory listed it last, each file's name, path, when opened, what is kept, its count of stored pick marks (`marks`), its size, its `key` and whether it is gone, `unreached` (its folder not there), `looking` (not looked at yet) or `notAnswering` (its drive did not answer in 3 s); and `database`, what the records database held at the last `look at records database`: `counted` (false until a look answered), `looking`, `why` (a look that failed), `files`, `withEdits`, `withChoice`, `withMarks` (files with pick marks), `marks` (total pick marks), `placesSeen`, `setApart`, `jobRows` (the rows of its job tables together), `bytes` (its file's size) and `freeBytes` (the free part of it), and the removal `plan` of old records (`planned`, `files`, `keeping`: those keeping edits, a choice or pick marks, `why`) and whether a removal of old records is under way (`compacting`)).
- `properties`: The properties of the file the Seismic window shows (`properties`: the Headers window's Summary as `sections`, each a `title` and its `lines` of `label` and `value`: what the file is, how it was opened, its traces and timing, its coordinates, the join, the record shown; with the options it opens with, `openChoice`, and what its open did, `opened`: the standard it was read as and what detection says, the index from the cache or a sample of the headers, `access` mapped or unmapped, demultiplexed, samples wider than 4-byte floats; null when no file is shown).
- `displayPresets`: The display presets (`displayPresets`: each one's `name` and `display`, in their order).
- `plots`: The analysis windows (`plots`, New plot: each one's id, title, view, settings, whether frozen, traces, reference, filters (while `waiting`, the title, traces, filters and sweep are those of the numbers reported, never of the answer being worked out), cursor, `explain` (what its plots tell you, as their Explain icons say it; each plot has its own too), what it is of and was left out, its `warning` (what did not go as asked, a line each, "" for none: a trace shorter than its reference, or whose signal stops before it does; the plot's filters that did not run; traces that ran their own filter instead of the plot's), its `note` (a fixed few numbers of the plot in words, never a list per trace or per filter: the filters are in `filters`, the counts in `leftOut`, `notNumber`, `zeroed` and `passedBy`, and each trace's match, shift and rotation of a cross-correlation of several traces in its `table` alone), and its numbers: each plot's curves at most `limit` points, its axes as they were drawn last frame (`xRange` and `yRange`, `[low, high]`, null when the plot was not drawn or an axis had no numbers; `zoomed`: whether the user moved `x` or `y` off its fit), a correlation's `peakLagMs` per trace (a row of its `table` each; null for the reference's own trace, which is not drawn beside others), an image's size and axes and, per column, the y of its largest value (an f-k's columns are wavenumbers, its rows frequencies); each curve's `style`, `line`, `limit` (with its own `xs`: its two ends) or `past a limit` (NaN but at the points past one); a vibrator signature's `table`, a row per signal after the columns' names, its force numbers in the stored unit, not the unit the window shows).
  The project keeps analysis windows opened by the user or by an agent. Each returns
  with its id and options. Following windows fill when a record is shown. Frozen windows
  wait for their file and its edits, then use the saved traces and filters. The `problem`
  field describes an empty frozen window while it waits or if its saved pick no longer fits.
  After a reopen confirms the same traces, a frozen analysis reports their ids in the
  reopened file. A correlation awaiting a reference reports the plot's filter settings.
- `spectrumOptions`: Use `{"parts":["spectrumOptions"]}` for the controls of every spectrum
  window, the live panel first (`spectrum.0.*`), then each FFT window by its id
  (`spectrum.2.*`), each window's rows in draw order: dB, Linear, Log frequency, Raw,
  Processed, Response, Visible time, Reset options (FFT windows),
  Freeze, and the Filter the Aux traces too button while the window offers it. Each row has the
  fields of the Seismic read, with the window's own words: `explain` is its tooltip, and the
  tooltips of Processed, Response and Visible time say what the window does now, so a
  box that cannot be ticked (`available` false) has its reason as `whyNot`. A locked box reads
  `off` as it is drawn. Use `spectrum display` with `spectrum` (the window's id) and the
  corresponding field in `spectrumShow`, or the top-level `frozen` for Freeze. Filter the Aux
  traces too uses `processing` with the window's `panel` and `processing.aux: true`.
  Reset options gives a `refused` reason. The overview omits this part.
- `spectrogramOptions`: Use `{"parts":["spectrogramOptions"]}` for the controls of each open
  Spectrogram window. Rows use the window's plot ID (`spectrogram.2.frame`, for example) and
  follow draw order: Frame, overlap, floor, colour map, Reset options and Freeze. The numeric
  rows give the current value, and the unit that follows the box in `unit`. Use `plot display`
  with `plot` and the corresponding field in `plotParams`, or the top-level `plotFrozen` for
  Freeze. Reset options gives a `refused` reason with the built-in values, because there is no
  reset command. The overview omits this part.
- `envelopeOptions`: Use `{"parts":["envelopeOptions"]}` for the controls of each open Envelope
  window (for example, `envelope.3.show`). The controls appear in this order. The Phase
  drop-down selects Followed, Absolute or Signed. The reference row names the reference
  in use. The record's reference button switches reference source, followed by Reset options
  and Freeze. `change` uses `plot display` with `phaseShow` or `fileReference` in `plotParams`,
  or with the top-level `plotFrozen`. The reference row and Reset options have `refused`.
  Use `select reference` for the project's reference. An unavailable reference row gives
  the reason in `whyNot`, or "Choose a reference to see the phase against it." when the
  window has no reference and no reason. A reference the row names in `value` can be unavailable: one whose
  file is gone or unreadable is found when the plot is worked out. `whyNot` stays empty while
  the window is still working the plot out. The overview omits this part.
- `correlationOptions`: Use `{"parts":["correlationOptions"]}` for the controls of each open
  Correlation window (`correlation.6.lags`, for example), in draw order: the reference it
  correlates against, the References button, the button that uses the record's own reference
  trace (`available` false, with `whyNot`, when the record has none), lags ± (ms, as `unit`),
  the Phase drop-down, Reset options and Freeze. `change` is the `plot display` command with
  `maxLagMs`, `phaseShow` or `fileReference` in `plotParams`, or the top-level `plotFrozen`;
  the reference and the References button have `refused` (the reference is chosen with
  `select reference`), and Reset options gives the built-in values. When the window shows a
  reference problem and no plot, the reference row is unavailable and its `whyNot` is that
  problem, as the window says it (none chosen, gone, at another interval), and rows after
  Freeze name the error area: `references.area` (the References row again; `refused`, it opens
  References) and, when the record's own reference is offered and not on, `filereference.area`
  (the record button's row again). That record row's tip is the shorter one: the record's
  trace with the vibrator reference code (21), whole, as the reference. The overview omits
  this part.
- `fkOptions` gives the controls of each open F-K window in draw order. Request it with
  `{"parts":["fkOptions"]}`. The rows cover From and to (ms), floor (dB), colour map, Raw,
  Reset options and Freeze. Each includes its current value and its tooltip as `explain`.
  The row for From in window 7 has ID `fk.7.from`.
  Blank time values use the traces' start and end. To change a control, use `plot display`
  with `fkFromMs`, `fkToMs`, `floorDb`, `colourMap` or `fkRaw` in `plotParams`, or use
  the top-level `plotFrozen` for Freeze. Set a time to `null` to clear it. Reset options has
  `refused` with the built-in floor, colour map and Raw values. Reset keeps the time bounds and
  Freeze as set. The overview omits this part.
- `vibratorQcOptions` gives the controls of the Vibrator QC window in draw order. Request it
  with `{"parts":["vibratorQcOptions"]}`. The rows cover Run, Cancel, Copy, Export CSV..., the
  Files tab, Folder..., Files..., Include subfolders, All, None, the file selection, the
  Results tab, Filter the rows and the column headers; each has its tooltip as `explain` and
  an ID such as `vibratorQc.subfolders`. The rows describe what the application holds, the
  same whether the window is open, closed, never opened or the application is minimized:
  `value` of Folder... and Include subfolders is the going or last run's folder and
  subfolders (the run the separate `vibratorQc` part describes). Run, Folder... and Include
  subfolders are available when `run vibrator qc` (`vibFolder`, `vibSubfolders`) would be
  accepted, else `whyNot` is that command's refusal; the window's own Run may still be greyed
  until the user chooses and ticks files there. Cancel is available while the run judges;
  while an agent's run lists its files the window shows no Cancel, and its `whyNot` says that
  `cancel job` with `vibratorQc.listJob` stops the listing. The Cancel row tells you which job
  to pass to `cancel job`: `vibratorQc.listJob` when present, otherwise `vibratorQc.job`. Copy
  and Export CSV... are available when the run is done, or was cancelled while judging.
  The files picked, the ticks (All, None, the file selection), the filter and the sort are the
  user's unrun choices in the window: those rows give no `value` and say so in `whyNot`.
  Files..., the ticks, the filter, the sort, Copy, Export CSV... and the tabs have no command
  and say so in `refused`. The overview omits this part.
- `vibratorOptions` gives the controls of each open Vibrator analysis window in draw order.
  Request it with `{"parts":["vibratorOptions"]}`. The rows cover Roles... (the polarity line's
  shortcut), the strip (Roles, Limits..., Details, Settings, Freeze), the roles table (Ref,
  Roles from the codes, GF and its polarity, M and its polarity, B and its polarity, Swap mass and baseplate),
  the settings wheel (Ground force, Harmonics to, Phase, Top frequency, Reaction mass,
  baseplate, Target force, 100 % force, Set from this sweep, Advanced, the force scale,
  Hold-down, Baseplate, Reaction mass, Judge set and its B and A, Reset options) and the
  limits (the six verdict limits, Same sweep, Delay, QC window). The kg | lb row follows
  the masses on SEG-Y and Job weights on a .dat or .vib. Each row includes its current
  value and its tooltip as `explain`; the tooltips that name the file, the unit or the sweep
  are the ones the window draws. The row for Roles in window 7 has ID `vibrator.7.roles`. Set
  them with `plot display`: `plotParams` fields `roles` (`reference`, `groundForce`, `mass`,
  `baseplate`, `groundForcePolarity`, `massPolarity`, `baseplatePolarity`, `judge`), `projectReference` (true:
  measure against the project's chosen reference; false: the trace in `roles.reference`),
  `details`, `harmonics`, `phaseShow`, `tops`, `reactionMassKg` and `baseplateMassKg`
  (kilograms), `forceHundredPct` or `forceHundredWeighted` (with `forceHundredUnit` when the
  force is not weighted), `targetPct` (with `targetTyped` true to mean a 100 in a SEG-Y window,
  where 100 is also the built-in value), `accelSet`, `qc` and `qcWindowMs`, and `plotFrozen` for
  Freeze. A signature window owns its recorded and weighted 100 % forces and drive even
  when its file is closed. These values belong to the window and its project. The Job
  weights are `vibrator weights` (`vibWeights`: `holdDownKg`,
  `baseplateMassKg`, `reactionMassKg`, kilograms or null), which requires keep and a project.
  Buttons that open a panel (Limits..., Settings, Roles..., Advanced), Roles from the codes,
  Swap mass and baseplate and Set from this sweep have no command of their own and say so in
  `refused`. kg and lb and the force scale are the Units setting and the signature scale
  (`settings`, never offered): `refused` names the field (`units`; `datCountsPerLbf` on a
  `.dat`, `vibAccMvPerCount` on a `.vib`). Reset options has `refused` with the built-in
  values. A signature file's roles are named by its codes and it asks for no masses, so those
  rows are not `available` and `whyNot` says so. Its mass and baseplate polarity are not
  available (its ground force is reversed in the GF row): plot display sets them back to as
  recorded. On a SEG-Y record `massPolarity` and `baseplatePolarity` are each `as recorded` or
  `reversed`; `automatic` is given in `massPolarity` and decides both, and the baseplate's own
  value then waits (its row is not `available` and says so). Set from this
  sweep is not available until a target force is given, and a command that gives a 100 % force
  with `forceHundredHow` "set from a sweep" and no target is refused with the same words, "type
  the target force first". With either force value, `forceHundredHow` records where that value
  came from. A new `targetPct` moves no 100 % force: give the value again for the new target. Its
  ground-force polarity is as recorded or reversed.
  On a converter's SEG-Y, a temporary `forceHundredWeighted` gives way to the project's
  value, when set, the next time the user changes another option in that window.
  Judge set, Advanced, the force scale and the Job weights are for a signature file; Judge set
  is for a `.vib` alone. Roles... is shown only when a signature file's ground force is
  opposite the reference, or reversed. The ground force's rows, the judge row, the 100 %
  force, Set from this sweep and the target force of a window with no analysis (a `.vib`
  without a ground force is not judged) give the analysis's own `problem` as `whyNot`.
  When the window has no trace, Target force and the 100 % force give `Select a trace of the
  sweep first.` as `whyNot`, and a command that changes either (`targetPct`, `targetTyped`,
  `forceHundredPct`, `forceHundredUnit`, `forceHundredWeighted`; also on `open plot`, when it
  would open with no trace) is refused with those words, even when setting a 100 % force
  from the sweep also needs a target. Reset options and the limits remain available while the
  window waits for a trace. The overview omits this part.
- `spectra`: The spectrum windows (`spectra`: the live panel first, id 0, then the FFT windows: each one's title, whether it is on screen, frozen, how it is shown (`display`), what chose its traces and which, its filters, whether it waits for an answer, and its spectrum: the traces asked about, averaged, and left out (killed, dead, unreadable, at another interval), how many were read from the file for it, the interval, the time window, the bins' spacing, Nyquist, and per curve (`raw`, `processed`) the amplitude at most `limit` points from 0 Hz to Nyquist, each the largest of `step` bins, and its peak's frequency, amplitude and dB; what the processed curve went through: `filtersAsked` (the plot's filters, in words; a trace's own filter is named in `filterWords`, not here), `processedWith` (the same when there is a processed curve, else ""), `filterAux`, `filtered` (traces through the filters, those the processed curve is of), `passedBy` (auxiliary traces the filters passed by, the Aux toggle off: in the raw curve only), `filterNote` (what Nyquist cut), `filterProblem` (why the filters did not run), `cursor` (`held` false, or held: its `bin`, `hz`, `curve`, and the `raw` and `processed` `amplitude` and `db` at it), `response` (the gain the filters apply, measured through them, on a grid of its own: `hz` and `gain` at most `limit` points, each the smallest of its run so a notch is kept, and `points`, the grid's size; null when they have no pass band or notch or did not run), and `filterWords`, the window's own line about it, and `explain`, what its plots tell you, as their Explain icons say it).
  without a ground force is not judged) give the analysis's own `problem` as `whyNot`. The
  overview omits this part.
- `spectra`: The spectrum windows (`spectra`: the live panel first, id 0, then the FFT windows: each one's title, whether it is on screen, frozen, how it is shown (`display`), what chose its traces and which, its filters, whether it waits for an answer (`waiting`: the title, `of`, `file`, `record`, `traces` and `filters` are then those of the spectrum reported, never of the one being worked out), and its spectrum: the traces asked about, averaged, and left out (killed, dead, unreadable, at another interval), how many were read from the file for it, the interval, the time window, the bins' spacing, Nyquist, and per curve (`raw`, `processed`) the amplitude at most `limit` points from 0 Hz to Nyquist, each the largest of `step` bins, and its peak's frequency, amplitude and dB; what the processed curve went through: `filtersAsked` (the plot's filters, in words; a trace's own filter is named in `filterWords`, not here), `processedWith` (the same when there is a processed curve, else ""), `filterAux`, `filtered` (traces through the filters, those the processed curve is of), `passedBy` (auxiliary traces the filters passed by, the Aux toggle off: in the raw curve only), `filterNote` (what Nyquist cut), `filterProblem` (why the filters did not run), `cursor` (`held` false, or held: its `bin`, `hz`, `curve`, and the `raw` and `processed` `amplitude` and `db` at it), `response` (the gain the filters apply, measured through them, on a grid of its own: `hz` and `gain` at most `limit` points, each the smallest of its run so a notch is kept, and `points`, the grid's size; null when they have no pass band or notch or did not run), and `filterWords`, the window's own line about it, and `explain`, what its plots tell you, as their Explain icons say it).
  A project keeps the FFT windows opened by the user or by an agent with the same
  display settings and window numbers. After a restart, following windows wait for a
  record to be shown. Frozen windows wait for their file to be opened. The `problem`
  field reports why the spectrum is empty while the window waits.
- `project`: The project open (`project`: `open`, its `path`, `name`, its `dataFolders` each with its `state` (`found`, `missing`, `looking`, `notAnswering`) and where it was found, its `survey`: the `files` held in the records database with their original `name`, `original` path and `state` (`asCopied`, `changed`, `notFound`), and `unheld`: originals listed in the document with no entry in the local database, each with its `name`, `original` absolute path, project-relative `path` and `state` of “not imported on this computer”. For a project with an id, `survey.notice` describes missing originals when the database holds no survey or lacks listed SEG P1 files. With that notice, `import survey again` can run if the database is writable. Otherwise the notice is empty. The report also gives the survey's `state` (`none`, `loading`, `loaded`, `keeping`, `failed`), `updateOffered`, the options and units, `sources`, `receivers` (held stations, placed on the map or not), `relations` (X records) and `receiverRelations` (O records), as the records database holds them, counted with its list of held files, `storeBytes` and `restoreMs`; the stored `displayPresets` count (zero when empty, excluding temporary edits); `recordsQuestion` holds "This project's database was kept for <old folder>, which is gone. Use it here?" when this computer holds a database of the same project id, the recorded project folder is gone, and the database is in a plain directory containing only plain files. If the destination exists, it and any earlier move's `.before-take` folder beside it must contain only an empty working database and its optional WAL and SHM files. The value is "" when there is no question. Only the user can answer in the window. The project's records database waits for the answer. Trace rule and station move edits are refused while the project waits for its database; `recordsTaking`: the database the user took is being moved into place; its trace rules and station moves are not here but in the parts `traceRules` and `stationMoves` ([Trace rules and station moves](#trace-rules-and-station-moves)); the project's own settings, under the names the commands' fields have: `crsCode` (`project crs`; "" when none, and present with no project open too, for this run) and `crsName`; `qcLimits` (`qc limits`: `qcAmplitude`, `qcNoise`, `qcPositionTolerance` and `qcMinSnrDb` as in effect, each with whether the project stores it: `amplitudeStored`, `noiseStored`, `toleranceStored`, `snrStored`. With no minimum SNR set, `qcMinSnrDb` is null); `vibProfile` (`vibrator profile`, null when none is stored) and `vibWeights` (`vibrator weights`, in effect, a weight not set is null; `vibWeightsStored`: the project file holds some); `sensors` (in effect, a row per component as `sensor` takes it: `sensorComponent`, `sensorValue`, `sensorUnit`; `sensorsStored`: the project file holds some); and the output's `namePatterns`, `textHeaders` and `binaryHeaders` (`name pattern`, `output text`, `output binary`): `chosen` and `items` are the catalog in effect, and `stored` is what the project file holds (`chosen` "" is today's naming, the viewSEG default text header in Output, or no binary header value; with an empty text header choice, Slice by shot log writes its own text header); `gridFolders`: the folders coordinate transformation grid files are looked for in, in order of preference (the project's `grids` first, with a project open; then `grids` under the user's settings folder, beside the executable and one directory above it). The list is available at startup and includes paths that may not exist yet. The chooser and the jobs that transform surveys and underlays use this same list. Each path appears once, in its first position; `earlierOutputs`: what is remembered about other contents once at the path of the file the plot shows (each `key`, what it `kept` (edits and pick marks), its `marks` count, its `traces`, when `opened`, and `unconfirmed`: edits nothing proves were made on this content), whose edits are not applied to it; docs/project.md).
- Request `{"parts":["qualityOptions"]}` for the Trace quality controls with their tooltip text
  in draw order. This includes the File and Folder scans, the station table controls, and the
  Database view. The folder, subfolders and untold values come from the saved settings. Use
  `report options` with `reportWindow: "quality"` and the field named by the row. Run uses
  `run trace quality`. The File and Folder Add job counts rows name the preview's
  `jobConsumer`. A running scan's Stop row gives the job number for `cancel job`. The tab,
  station side, filter, sort, export choices and Database selection are the user's choices
  in the window. The read works with the window open, closed or never opened and gives the
  reasons held by the application when a control is unavailable.
- Request `{"parts":["missingOptions"]}` for the Missing traces controls with their tooltip
  text in draw order. The folder, subfolders, untold and PDF paper values follow the saved settings.
  Use `report options` with `reportWindow: "missing"` and the field named by the row.
  Run uses `run missing traces`, Add job counts gives the preview's `jobConsumer`, and
  Stop gives the running scan's job number for `cancel job`. The tab, station filter and
  sort, export choices, PDF paper and Database selection belong to the user in the window.
  The statistic lines row gives hover help. The read works with the window open, closed or never
  opened.
- Request `{"parts":["headersOptions"]}` for the Headers window's controls and tooltips.
  For `headers options`, read the saved replacement arrays at `headersOptions.columns` and
  `headersOptions.tableFields`. The columns array includes `Description`, which the window
  always shows. To restore the default fields, pass
  `headersOptions.defaultTableFields` as the command's `headersOptions.tableFields` array.
  Reopen uses `reopen` with the file named in the row. The sweep partner button uses
  `{"kind":"open pair","panel":1}` with `path` omitted, so it uses the signature file
  shown in the main panel and can search for its partner.
- Graph, Find field, Find value and sort describe the reader's held trace-table request.
  Read the complete request at `headers.table.asked` and send it as `table` in
  `headers shown`, with `inspect` including `trace table`. Use `graph`, `findField`,
  `findValue`, `sortBy` and `descending` in that request. Unsubmitted choices in the
  window and clipboard actions belong to the user. Previous and Next require a record
  with more than one page of channel sets. Previous is unavailable on the first page and
  Next is unavailable on the last. The window holds the current page.
  Both reads work with the window open, closed or never opened. The overview gives
  seven saved `headers.options` rows, and the named `headers` part gives the full set.
- Request `{"parts":["outputOptions"]}` for the Output window's controls and tooltips.
  The read gives the held window settings, saved revision for the chosen format and
  project choices with the window open, closed or never opened. The revision offered on screen
  depends on the user's file selection. The Correlated row gives the held tick and
  `whyNot` when the reference cannot be used. Change held write choices with
  `window settings`, `window: "output"` and the field under `windowPatch.output`.
  The source and destination, file ticks, Processing tick, inline name-pattern draft,
  run and results belong to the window. The results column explanations appear on the
  column headers. If a Start time sort cannot read a trace header, Output reports the
  read error for that file and removes its partial file. A batch continues with the next
  file. To choose a saved pattern, template or set,
  read the `items` in `project.namePatterns`, `project.textHeaders` or
  `project.binaryHeaders`. The items are also the complete values for the catalog
  commands' `save` actions.
- Request `{"parts":["outputTextOptions"]}` for the Text header template editor's controls
  and tooltips (ids `outputText.*`). Save, Save as new and Delete hold how many templates the
  project keeps and say why they are unavailable without a writable project. Delete is
  unavailable when the catalog is empty. At 32 kept templates, Save as new is unavailable
  and Save can still replace a kept template. The name, the
  character set, the lines, the token, Import, Undo import and Cancel are the user's draft
  and are refused. Save and Save as new are the `output text` command's `save` action with the
  whole template (see `project.textHeaders.items`). Delete is its `delete`
  action. The read works with the editor open, closed or never opened.
- Request `{"parts":["outputBinaryOptions"]}` for the Binary header set editor's controls
  and tooltips (ids `outputBinary.*`). The `outputBinary.value` label is the editor's **Value**
  column header. Save, Save as new and Delete hold how many sets the
  project keeps and say why they are unavailable without a writable project. Delete is
  unavailable when the catalog is empty. At 32 kept sets, Save as new is unavailable and
  Save can still replace a kept set. The name, the filter, Only fields that are set, the
  value boxes and Cancel are the user's draft and are refused. Save and Save as new are the
  `output binary` command's `save` action with the whole set (see `project.binaryHeaders.items`).
  Delete is its `delete` action. The read works with the editor open, closed or never opened.
- The overview gives ten `quality.*` rows and nine `missing.*` rows. Both include the
  File and Folder tabs, folder, subfolders, Run, untold choice, Export CSV, statistics
  checkbox and filter. Only Trace quality includes the station-side choice.
- The named `quality` and `missing` parts include their respective option rows and a
  paged folder `run` result. Each row has an `id`, `label`, `explain`, `value`, `available`
  with `whyNot` when unavailable, and either `change` with the command or `refused` with
  the reason no command is offered. See
  [Running the folder reports](#running-the-folder-reports).
- `vibratorQc`: The Vibrator QC window's run, as `run` above is for the other two.
- `vendorMaps`: The vendor header maps (`vendorMaps`: the project's rule, `choice` (`automatic`, `none` or a map's name); the `folders` they are loaded from in order of preference, each with its `path`, where it is `from`, whether it `exists` and how many `maps` it gave; the `maps` loaded, each with its `name`, `file`, `folder`, where it is `from` and what it `appliesTo`; the `problems` of maps that did not load or loaded with a note; the maps `shadowed` by one of the same name in an earlier folder; and `loads`, how many loads were taken in; docs/user/vendor-maps.md).
- `agent`: The agent level (`agent`: the `level` this run is at, `savedLevel` only when the saved one differs, a sentence for each class in `classes`, how many kinds are on offer now (`offeredNow`), how many need a higher level, by the level (`needHigherLevel`), how many are refused at every level (`refusedAtEveryLevel`), and `asks`, each write waiting for an answer (`id`, `kind`, `folder`, `words`)).

The `jobs` part reports `state: "failed"` and the `error` for a project job that fails.
The `messages` part includes the project's own error message once.

The `project` part includes `project.survey.missingGrids` for the open project. The `survey`
part returns the map layers under `survey` and the same grid list under `surveyMissingGrids`.
Each entry has the grid file's `name` and download `url`, as shown by **Datum grids...** in
the Project window. The URL is `""` when none is available, and the list is empty when the
survey has no missing grids.

### Plot explanations in state

The Seismic and Aux entries in `panels` each include `explain` when their plot was drawn.
The Map part has `map.explain` when its plot was drawn.
The Headers window includes `headers.table.explain` when its Table tab drew the requested graph.
Generate has `generate.signal.explain` and `generate.spectrum.explain` for the previews
currently drawn. Each open reference window appears by `id` and `name` in `references`, with
`signal.explain` and `spectrum.explain` for the plots it drew.
The `compare` part has an `explain` field for each pane it drew (`signal`, `spectrum`,
`phase` or `correlation`). The text comes from each plot’s Explain menu.

Request `{"parts":["compareOptions"]}` for the Compare two traces controls and their
tooltips (ids `compare.*`, in draw order). The controls are available even with empty
slots. The slot buttons use `swap compare` and `clear compare`. For the display controls,
read `compareOptions.compareShow`, change the fields the row names, and send it as
`compareShow` with `compare display`. A null `shiftMs` clears the typed shift. Whole
sets both `fromMs` and `toMs` to null. The `compare` part still gives the result and
any reason a comparison could not be drawn.

Request `{"parts":["settingsOptions"]}` for the Settings window's labels, tooltips and
current values in draw order. The settings are available with or without a project. The
fallback count appears in the window when Automatic is selected. For the noise exclusion
choice, time and radius, `settingsOptions.noiseOptions` gives the arguments for
`noise options`. It holds the program's values, and project noise overrides take
precedence. Units, thread count, station counts, the every-line checkbox, the template
checkbox and the live agent level are changed by the user.

Request `{"parts":["projectOptions"]}` for the Project window's labels, tooltips and current
values in draw order, the rows it draws now: with no project open only the coordinate system
and the sensors, with one also the data folders, the survey, the QC limits, the job counts and
Close project. The New project rows come last in draw order (`project.new.name`, `.place`,
`.remove`, `.adddata`, `.presets`, `.make`, `.cancel`). They are always listed with empty
values, even while the window is closed. The window's draft belongs to the user, who can
Remove a draft data folder or Cancel. The other five rows give the same `new project` command
as Make the project. Send your own required `projectPath` and any of the optional
`projectName`, `dataFolders` and `takePresets` fields. Creation requires `write`. The program
restarts in the new project when a project is already open, and the connection ends. With no
project open, the new project opens in place.

Each row has `change` (the command, its fields and the level it needs) or `refused` (the user
controls it, as with the Raw amplitude choice and applying or forgetting an earlier output's
edits). Survey rows use the same availability and refusal reasons as their commands.
Their `change` text gives the required level. Locate takes `folderWas` from the missing row's
`absolute` or `path` in `project.dataFolders` and `folderPath` from its new location.
The job-count switches offer "by the files" until the Job counts section has read a gather kind.
While that section reads the counts, the window dims the gather-kind controls. The commands
can select the kind before that read finishes.
When Close would leave the project during an ordered write, its row is unavailable and
`whyNot` gives the same reason as the command. Closing the default project keeps it open.
The sensor rows are `project.sensor.value.N`, `unit.N`, `naturalHz.N`, `damping.N` and `remove.N`
for component N (0: the traces that name no component); a hydrophone, or a sensor in a unit other than
velocity, has no `naturalHz` or `damping` row unless it already holds one of the two. The sensor unit rows give the units in effect. A unit picked in the window before entering
a sensitivity is a window draft.
The limits' values are also in `project.qcLimits`, the sensors in `project.sensors` and the
weights in `project.vibWeights`, as in effect (what an agent holds at change, else the
project file's), with `sensorsStored` and `vibWeightsStored` for what the file holds.

Request `{"parts":["crsOptions"]}` for the Choose the coordinate system window's labels,
tooltips and rows in draw order, even while that window is closed. Every value is empty:
the search, the filters and the pick are the user's, and the read does not say which
chooser is open. The search, Projected, Geographic, Include deprecated and the result
selection are window-only choices. The results share one row, `crs.result`. Its label
matches the first column heading, Code. Click a result to select it or double-click
to apply it. The read gives the shared tooltip.

Use accepts a system proposed from the files' headers. OK accepts the selected system.
In the project chooser these buttons set the project's system (`project crs`), or the
run's system when no project is open. In the Map chooser they set the underlay's system
(`underlay` with `underlayDo` set to `system`). For an underlay added by an agent,
setting its system requires Keep if the project keeps it, even after reopening the project,
and Change if the underlay lasts only for the session. Only the user can set the system of
an underlay they added.

When files are waiting in the Files window, OK, Use or a double-click on a result
sends one load request for the waiting survey files. At most 32 files keep a choice,
including files already loaded. Messages names the oldest choices dropped to make room.
A waiting file whose choice is dropped stays waiting. With 33 waiting files and no
other file with a choice, this happens to the first waiting file.
If survey work is running, the choice is recorded and the load is refused.
When survey work ends, ask the user to apply the choice again or send `load survey`
for each waiting file. The `choose crs` command sets the system for one file and
loads nothing.

Only the user can open the project grids folder, and only while a project is open.
Cancel and Close are also the user's.

### Reference archive controls

Request `{"parts":["archive"]}` to find a reference by name. Each row in `entries` gives
`id`, `name`, `kind` (`stored`, `generated` or `from record`), `samples`, `intervalUs` (microseconds)
and `inUse`. A `from record` rule takes a trace from each record, so its sample count and
interval are zero. Pass the row's `id` as `refId` to `select reference`.

A row flags a `missing` file or a `blocked` file name. The archive's `problems` list gives
warnings from reading the index and folder. When `entries` is empty, `why` explains why.
For an unreadable, damaged or newer index, `why` repeats the message shown in References.

Request `{"parts":["referenceOptions"]}` for the archive actions, Use radios, inline name,
column sorting, delete confirmation, Store as reference fields, index confirmation and fixed
reference button.
The `options` array follows drawing order. The existing `references` part describes open plots.

Availability describes whether there is a target for the control, even with the window
closed. The highlighted row, draft name, times and phase belong to the user, so the rows
leave `value` empty except for `reference.chosen`, which gives the current reference id.
None is available even in an empty archive. The Use column has one
tooltip for an unused reference and another for the chosen reference, which clears the
choice when clicked again. Compare needs a fixed waveform. A reference view with a cut
of the record offers to store that cut.

The `reference.sort` row is labeled **Length, Sample interval, Frequency, Source, Date**.
Its tooltip lists all six sortable headers, including Name. Clicking a header sorts the
archive by that column. The sort order belongs to the window. The Store dialog's Phase
combo offers **0 degrees** and **180 degrees (reversed)**.

Supply the reference id for an archive action. For `store reference`, supply your own
`refStore` with the trace, name, time bounds and phase. Only the user can confirm replacing
the index. Availability does not grant permission or bypass command validation.

### Generate a reference controls

Request `{"parts":["generateOptions"]}` for the dialog's labels and tooltips in draw order,
including controls shown for alternate sources, taper shapes and recording filters. The source and
filter choices determine which controls the dialog shows. **Defined by** offers **Design** or
**Coefficients** for a linear-phase filter, and **Family** or **Coefficients** for a minimum-phase
filter. The separate `generate` part gives the Explain text of the drawn previews.

Generate is available when there is an archive in force. The project supplies that archive
when open. The command also works in a run with the configuration archive and no project.
The read leaves the draft values empty. Use your own `refGenerate` with `generate reference`
for a sweep or your own `refFromRecord` with `reference from record` for a trace rule. The
commands validate those settings and require keep. Cancel and adjustments to the dialog's
draft belong to the user.

### Slice by shot log controls

Request `{"parts":["sliceOptions"]}` for the [Slice by shot log](user/slice-by-shot-log.md)
labels and tooltips in draw order. Each row describes a control, including buttons.
The read uses accepted choices even when the dialog is closed. An empty file name means
the dialog proposes one. The trace order is the saved choice. The tooltip describes
the order the recording allows. With a start other than 0, the Format row of a SEG-D
recording sliced to SEG-D says that its headers are written anew.

Use `window settings` with `window: "slice"` and fields under `windowPatch.slice` to set
`startMs`, `align`, `format`, `order`, `useText`, `useBinary` or `name`. With no project the choices last
for this run. The two header boxes appear for SEG-Y when the project has selected the
corresponding template or set. With no project open, `whyNot` for `slice.text` and
`slice.binary` explains that you need to open or create a writable project.
Record length and correlation are user settings.

The **Slice** row checks the shown file, shot table and running slice. Send
`slice by shot log` with your own `cutOptions` and destination path `cutDest` at write
level for the user's approval in Messages. Give the record length as `cutOptions.recordMs`
and the start relative to the shot as `cutOptions.startMs`, both in milliseconds. A negative
start is before the shot. Correlated slices require a start of 0. For SEG-Y, a start that
the trace header cannot hold exactly is refused before a job starts. The reply gives the
nearest value the header can hold, for example -4001 ms for -4000.5 ms. SEG-D accepts
the original start. The command and job check the supplied values and recording. After
a successful write, **Open the sliced file** gives the path for `show file`. The folder run
belongs to the user. Its row checks the shot table and running file slice. Folder choices,
destination checks, shot counts and edits still being typed stay in the dialog.

### Leap seconds controls

Request `{"parts":["leapOptions"]}` for the [Leap seconds](user/leap-seconds.md) labels
and tooltips in draw order. The rows describe the controls with or without an open project.
Remove last is available when the last entry can be removed. Reload needs a settings folder.
While the window is open, Apply checks the year, month and step entered by the user.
If Apply is disabled, its `whyNot` and `explain` give the warning shown under the fields.
The draft values stay private. With the window closed, Apply has no draft to check.

The four leap-second actions belong to the user in the window. The separate `leapSeconds`
part gives the table in use and its settings path.

### File memory controls

Request `{"parts":["memoryOptions"]}` for the [File memory](project.md) labels and tooltips
in draw order. The rows come from AppState whether the window is open, closed, never opened
or minimized. **Remove the gone** counts files marked gone in the latest listing. The age
limit comes from settings. The selected file and number of **days** are chosen in the
window. The read leaves **days** blank and reports **Remove** and **Remove those not opened
for** as available unless the file memory is being read. Confirmation rows are unavailable
in the read because the confirmations are opened in File memory. The separate `memory`
part lists the files and records database details.

**Refresh** sends `list file memory` followed by `look at records database`, at look level.
The removal buttons open confirmations in the window. The user makes removals and changes
the age limit there.

### Keyboard shortcuts controls

Request `{"parts":["shortcutsOptions"]}` for the labels and tooltips of the filter and
collapsible headers in Help > Keyboard shortcuts. The rows are in draw order and are
available with or without an open project, whether the window is open, closed or has
never been opened. The filter text and the groups' open or closed state are the user's
choices in the window, so the rows have empty values and explain the refusal to change them.
The headers are listed whatever filter the user typed in the window, so a header may be
off screen. The `program` part lists the keyboard and mouse gestures.

### Commands

The `command` tool's arguments are a command, as the window's controls make them. Its
schema (in the tool list) gives every field and value; the most used:

| `kind` | Fields | Does |
|---|---|---|
| `browse` | `paths`, `showFirst` | Lists files and folders in Files, including the contents of a project folder. Use `showFirst` to show the first file and `open project` to switch projects. |
| `open` | `paths` | Opens files without showing them. Survey files named together load on the map as one request, including files whose kinds are discovered during the open |
| `reopen` | `reopenPath`, `openChoice` (`standard`: `detect`, `SEG-Y`, `SEG-D`, `SEG-2`; `verifyAll`; `twosComplement`; `access`: `auto`, `mapped`, `unmapped`; `signature`: `intervalUs` (0: the kind's default, 1000 for a `.dat` and 500 for a `.vib`), `swapForces` (a `.dat`), `fromFirstFrame` (a `.vib`); each optional, the defaults detect everything), `reopenAll` (a signature file's options for every file of its kind in the listing, this run only) | Opens the file again with these options, as File > Reopen with options does: in the Seismic window at its previous record, with Aux following it (a file that was closed opens in the Seismic window); later opens of it this run take them too. The file is opened first and replaces the one shown only when it has traces (else it stays as it was, with one message, and the options are not kept). Each panel that showed the file keeps its component filter. The selection and trace positions in FFT and analysis windows carry over only for the same traces. On a replacement, a following window chooses again in the record on show, and a frozen window keeps its picture and name. With the same trace count the survey join is matched again (kept once that match succeeds, dropped and said why if it fails). A missing or unopenable file gives one failure message and keeps no choice. Read-only, as every open; a folder for a demultiplexed copy (`demuxDir`) is refused. On Windows `access: mapped` carries the risk the Reopen dialog's **Through memory (fastest)** tip names: if the drive goes away, viewSEG can close without a message when a read needs the drive. For a vibrator signature file the SEG-Y and SEG-D options are refused ("a vibrator signature file is decoded, not read as SEG-Y or SEG-D: only its sample interval and its force channels (a .dat) or its time zero (a .vib) can be chosen"), `swapForces` on a `.vib` too ("a .vib's channels are named by the file; choose the accelerometer set in the Vibrator window"). `state`'s `properties` says how the file was opened |
| `show file` | `path`, `panel` | Shows a file in a panel. A file already open whose check against what is remembered stopped (its hash could not be taken, or its lookup had no answer: `state`'s `remembered.checkingWords`) is checked again |
| `open pair` | `panel` (the Seismic window when not given), `path` (the signature file whose partner is wanted; the file the panel shows when not given) | Shows the other file of a vibrator signature file's sweep (a `.dat`'s `.vib`, a `.vib`'s `.dat`) in the panel, in place of the file shown, as a click in Files does; the Files selection follows and the partner's own `open pair` leads back. When the list does not know the partner a background job looks for it (the file's folder, the controller's folder two levels up and its subfolders to depth 2, at most 5000 files) and the partner is shown when found; otherwise Messages says where it looked. `state`'s `files[].signature.pair` and `properties`' Pair line say what is known |
| `go to gather` | `gather` | Shows another record of the file shown |
| `view` | `view` (`traces` and `timeMs`, each `lo` and `hi`) | Zooms and pans, as you would |
| `display` | `display` (`orientation`: `time down` or `time across`; `mode`, `fills`, `overlap`, `gain`, `gainDb` (applied on every type but `none`: `state` shows `gainDbApplied`, 0 under `none`), `agcWindowMs`, `normScope` (`perTrace` or `perPanel`), `normStat`, `normAround` (boolean: with `normScope` `perTrace` under the gain `normalized`, each trace's level is taken over a window around the time the first-break model expects its first break, not the whole trace; the model is made for the record without the overlay), `normBeforeMs` and `normAfterMs` (that window's ms before and after, 20 and 40 by default, 0 to 20000), `clipPercentile` (the percentile of \|x\| drawn at full scale, the colour map's ends, 50 to 100), `colourMap` (density's: `grey`, `red-white-blue`, `viridis`, `red-black`), `firstBreaks` (the overlay), `breakModel` (the overlay's model: `source` `fitted` or `given`; for a given one `v1` (velocity, the offsets' unit per second), `interceptMs`, and optionally `v2` with its `crossover` offset; 0 for none), `breakPickColour` and `breakModelColour` (the overlay's bars, `{r, g, b, a}`; `a` 0: the theme's), `breakSize` (`small`, `medium`, `large`), `breakShowPicks` and `breakShowModel` (booleans, both true by default: whether the overlay draws that kind of bar), `breakShowWeak` (boolean, false by default: whether the overlay also draws the weak picks, those not compared with the model, faint), `breakPickOn` (`smoothed` (default) or `as recorded`: what the guided picking reads, a zero-phase high-cut copy of each trace or the samples as loaded; a change picks the record again, and the panel's `firstBreaks` state says what was used: `pickedOn`, `highCutHz` (0 when none), `pickWindowMs`, and `pickNote` when smoothing was asked and could not be done), colours ...) | How the traces are drawn, and which way the plot is turned. A new `clipPercentile` or `colourMap` reads nothing from the file. With `normAround` on, a panel's `state` has `normAround`: `mode` (`on`; `waiting` while the record's first-break model is made, each trace meanwhile; `no model` when the record has none, each trace; `no window` when no trace has a usable window, each trace), `traces` (those shown), `wholeTrace` (of them, those with no expected first-break time near, scaled on the whole trace), `interpolated` (those whose time is taken from their neighbours) and `label`, the gain bar's words. The Seismic window saves model changes in the project. An agent's `breakModel` lasts for the session at every level. Aux cannot change the project model. `state` shows the panel's `firstBreaks` with `model` `given` and the rule's numbers (see `firstBreaks` in `state`); its `velocityUnit` is the file's, or the project's survey's when the file names none (`unitFromSurvey`) |
| `display preset` | `presetAction` (`apply`, `save`, `rename`, `delete`), `presetName`, `presetNewName` (rename) | Draws the panel as a named display preset says (its orientation kept), keeps the panel's display under a name (replacing one so named), renames or deletes one, as the gear's Display presets section does; for the session only. `state`'s `displayPresets` lists them, and each panel's `displayPreset` names the one it shows |
| `display header` | `header` (`auto`, `fields`, the display lines in order) | Chooses the plot's automatic or manual header fields. A built-in field is named by its header name. Give a vendor field by name as a string. |
| `back` | | Restores the panel's previous view. |
| `correlate` | `correlate` (boolean) | Shows the record correlated with the selected reference, or restores the raw record. |
| `sort` | `order` (`field`, `descending`) | The traces' order; `[]` is the file's. `field` is a built-in header field's name (any case), or the name of a vendor field of the file as a display line takes it (the bare name, or `block.name` when two blocks share it): traces with no value come last in either direction, and a name the file has no such field for sorts as all unknown (the order stays the file's) and is said once in Messages. If a header needed for Start time cannot be read, the previous order stays in use and Messages gives the reason. Send the same order to try again. |
| `run missing traces`, `run trace quality` | | Runs the folder of the Missing traces or Trace quality window, with its options as `report options` set them: the same job as the window's Run button, which the window then shows. The answer gives the `job` and `run` (`running`). Refused for the reason the greyed Run button gives (a folder, relation records for Missing traces), and while the window's run is going. See [Running the folder reports](#running-the-folder-reports) |
| `run vibrator qc` | `vibFolder` (required: a folder), `vibSubfolders` (boolean) | Lists the folder's vibrator signature files and judges every one against the project's vibrator QC configuration (set with `vibrator profile`, `qc limits` and `vibrator weights`), as the Vibrator QC window's Run button judges the files it lists. The answer gives the listing's `job` and `run` (`listing`). A refusal names missing setup and where to set it, or says that Files is listing or a run is already going |
| `report options` | `reportWindow` (required, `missing` or `quality`), `reportOptions` (`folder`, path or `""` for none, `subfolders`, boolean, and `untold`, `not checked`, `shot` or `receiver`) | Updates the selected report window's folder scan options. Omitted options keep their current values. View them in `state` under `missing.options` or `quality.options`. Requires keep and saves in `settings.nif` |
| `trace filter` | `filter` (`seismic`, `auxiliary`, `templateOnly`, `components`: component codes to hide) | Which traces are shown; `templateOnly` leaves out the seismic traces the record's template (a relation file) does not list, and shows every trace of a record with no template. The panel's `filter` in `state` carries it |
| `processing` | `processing` (`dc`: `none`, `mean`, `mean and trend`; `band`: `none`, `low-cut`, `high-cut`, `band-pass`; `f1` .. `f4` in Hz, the low-cut ramp `f1` to `f2` and the high-cut ramp `f3` to `f4`; `notches`, each `on`, `hz`, `widthHz`, `harmonics`; `geophone`, `on`, `lowestHz`, `limitDb`; `raw`; `aux`) | The filters the traces go through, as the strip's Filters drop-down sets them: `{"kind": "processing", "processing": {"band": "band-pass", "f1": 4, "f2": 8, "f3": 60, "f4": 80}}`; `raw` (`P`) bypasses these filters and `geophone` under the same gain, never a trace's own filter (`own filter`) ([Filters](plot-window.md#filters)); `aux` puts the auxiliary traces through these filters too. `state` gives each panel's `processing`, and `processingNote` when the file's Nyquist cut a corner or notch, or when the file gives no sample interval (the pass band and notches are then not applied). `geophone` restores the low frequencies a geophone lost, before the filters: `{"kind": "processing", "processing": {"geophone": {"on": true, "lowestHz": 2}}}`; `lowestHz` 0 takes the lower frequency of a generated reference (else 0.1 to 1000), `limitDb` (0 to 60, 40 unless set) is the most a frequency is raised by. It needs each component's natural frequency and damping (`sensor`). `state` gives each panel's `geophone`: `on` and, while it is on, `runs` (the samples shown are restored; null, with `traces` and `leftAsRecorded`, while the panel waits for its record or for a new order of its traces), `lowestHz` with `lowestFrom` (`typed`, `reference`), `limitDb`, `traces` (how many of those shown are restored), `leftAsRecorded` (how many are not, for each reason: `hydrophone`, `accelerometer`, `auxiliary`, `dead`, `noConstants`, `incomplete`: one of the two constants typed), `why` when it cannot run, and `words` and `note` while it runs (the first moments of a correlated record are approximate). The spectra, `f-k` and the output do not follow it. While the first-break overlay is on and it runs, `geophone` has `picks` (`picked as recorded`); a `compare` slot of a trace a plot draws restored has `note` (the copy is as recorded) |
| `select` | `traces` (survey-wide ids), `mode` (`replace`, `add`, `toggle`, `range`), `all` (true: every trace the Seismic window shows, with its Seismic / Aux switches and hidden killed traces applied, in place of `traces`; Edit > Select all traces) | A nonempty list of stale ids is ignored. An empty replacement clears the selection and the traces remembered for analysis windows. |
| `edit traces` | `edit` (`killed`, `reversed`, `excluded`: never touched by the plot's filters), `edited`, `on`, `alsoDrop`, `alsoFilter` | Kills or reverses traces, beside the file; remembered with the file at keep and write, for this session only at change (below). With `on` false, `alsoDrop` (other edits) and `alsoFilter` (the trace's own filter) are taken away in the same step |
| `own filter` | `edited`, `on`, `processing`, `filterPlace` (`after`, `instead`) | Sets a trace's own frequency filter (`on` true) or removes it. `processing` is the same object as `processing` (DC, pass band, corners, notches); `raw`, `aux` and `geophone` are ignored. `after` (the default) runs it after the plot's filters, `instead` instead of them. Omitted `edited` is the selection. `state`'s panel lists them in `ownFilters` (`trace`, `place`, `words`). Both `place` and `words` report `instead` when the file or a project rule excludes the trace from the plot's filters. |
| `time shift` | `edited`, `on`, `ms` | Shifts the named traces (or the selection) by milliseconds, positive later. Each shift snaps to a whole sample. Set `on` false to remove it. |
| `undo edit`, `redo edit` | | Takes back the last change to the edits of the panel's file, or makes it again, as Edit > Undo and Redo; `state`'s panel says what each would do (`undo`, `redo`) |
| `list file memory` | | Reads again what is remembered about files, as Edit > File memory... does; `state`'s `memory` part gives it |
| `look at records database` | | Reads what the records database holds (its files, edits, pick marks, job rows, size and free space) and what removing old records would take, as Edit > File memory... does when it opens; `state`'s `memory` part gives it under `database`. Removing them (`remove old records`) is the user's: refused at every level, and also while a file open now is still being identified. The file keeps its size and reuses the space |
| `map view` | `mapView` (`centre`: `x`, `y`; `perPixel`: survey units a pixel) | Pans and zooms the map, as you would |
| `map filters` | `mapFilters` (array of filter names from the command schema, or `[]` to turn them all off) | Replaces the entire enabled set and returns `filters` with the same entries as `state`’s `map.filters`. Omitting the array keeps the current set. Requires keep and saves the selection in `settings.nif` |
| `map options` | `mapOptions` with optional `spreadTemplate`, `fold`, `colourBy`, `colourSide`, `colourComponent` and `folderShots` | Updates the supplied Map options. Requires keep. Bin sizes are saved with the project and the other options in `settings.nif`. Read them back in the `map` part of `state` |
| `noise options` | `noiseOptions` (`choice`: `auto`, `time`, `radius` or `steps`; `edgeMs`: fixed time in milliseconds; `radius`: in the offsets' unit) | Updates the global noise exclusion in Project > Program settings. Omitted fields keep their values. Time and radius must be positive finite numbers. Requires keep and saves in `settings.nif`. A project's noise overrides continue to take precedence. Read the global values under `map.noiseOptions` in `state` |
| `map layer` | `mapLayer` (as `state` names it), `shown`, `mapScale` | Shows or hides a layer of the map (`shown` defaults to true) and sets its size (0.25 to 8); `{"kind": "marks"}` is the size (0.25 to 3) of all the filters' marks, as `state` gives it under the map's `marks`. Both are for the session, and a later change of a layer in the Layers list may put them back to what the project keeps: the `window settings` command keeps them with the project |
| `underlay` | `underlayDo` (`add`, `remove`, `show`, `opacity`, `moveUp`, `moveDown`, `system`, `clearSystem`, `find`), `underlayFile` (the absolute path it was added with; for `add`, the file), `underlayShown`, `underlayOpacity` (0 to 1), `underlayCode` (`add` and `system`: a coordinate system's code), `underlayFound` (`find`: where the file is now) | Changes the GeoTIFF underlays under the map, as the Underlays group of the Layers popover and the gear's Add underlay do |
| `select points` | `points` (`layer`, `role`, `point`), `pointMode`, `jump`, `zoomMap` | Selects points on the map, and their traces; with `jump`, the main panel also shows the record of the first (as a click on a source does); with `zoomMap`, the map centres on the points and zooms to a few station spacings round them (never farther out than it was). A point of a shot log's layer, or of the shot table's layer when the table has rows, chooses every row of that shot (a shot taken twice has two) and the traces of the file shown that belong to them. Hidden layers are selectable. The reply counts points skipped because their layer is missing or their index is out of range. If every requested point is skipped, the reply gives the reason and keeps the current point and trace selection. An empty replace clears both selections |
| `select shot log rows` | `shotRows`, `shotTraces` | Chooses rows of the shot table (the one shot log: with a project its table, with none or one that cannot keep it the table for this run), `shotRows` from 0 in time order: their points on the map are selected; with `shotTraces`, the traces of the file shown that belong to those shots too, and the first is shown. No row, or a row the table does not hold, clears the choice. There is no list of loaded logs, so no command takes a log index. `edit shot log cell`, `undo shot log edit` and `redo shot log edit` write the table when it has rows; with none the log says "The cell was not changed: the shot table holds no shots."; a shot's time is not edited. `edit shot log cell` takes `logCol` (an index into the shot table's own columns: its catalogue, from 0, in the order the columns were first imported into the project), `logCell`, and `logTime` (the shot's time, UTC microseconds since 1970) or else `logRow` (a row of the table, time order, from 0): the table leaves out a file's rows without a time or with a repeated one. With `logTime` the shot with that time is edited whatever `logRow` says, so shots that came in or left meanwhile do not move the edit; a time the table does not hold writes nothing and the log says "The cell was not changed: the shot is no longer in the shot table."; a `logCol` past the catalogue says "The cell was not changed: that column is not in the shot table."; a time column is refused as above. A table for this run is not edited. No `state` part gives the catalogue's column order, so an agent cannot learn from `state` which index is which column. `shot log layout` takes `slogLayout` (`columns`: each `name`, `hidden`, `width` in font sizes, 0 the default, in the order shown; `sort`: each `name` and `descending`, the first key first) and lays out the shot table's grid by its column names (a system column's role, as `SourcePoint`, `X`; a user defined column's name); the project keeps it (it comes back when the project is opened again); an agent below keep, a project that cannot keep it, or a table for this run lays it out for this run only, and an agent below keep is told "The grid layout is for this run only."; with no project open and no table it is refused: "there is no shot table: open a project". `slice by shot log` slices by the shot table. `export SPS` takes `spsOptions` and `spsDest` and writes the shot table, with its cell edits; a table with no shot is refused: "the shot table holds no shots: import a shot log first"; `state` gives no export's outcome, the log says it |
| `hover points`, `show points' record` | `points`; `shotPath` | Lights up the points' traces as the map's pointer does; shows the record of their traces (a source no open file has, its shot from a listed file: the newest, or the file `shotPath` names) |
| `join geometry` | `joinFiles` (each `path`, `kind`: `SPS` or `SEG P1`); `joinFile` (a file's id, as `state` gives it; the plot's file when not given), `joinOptions` (the window's when not given), `joinUnits` (`survey`, `file`; when not given, what the headers say, worked out by the import from the files it reads: the survey files' units, and the seismic file's own following them where its headers say nothing or only feet; `state`'s Headers and map parts then say they came from the headers) | Imports a survey and matches its points to the open file. A CSV entry refuses the whole command before any job starts. An SPS file uses its saved reading choices when no new choices are given. Saved SPS columns or a forced record kind let the join read a file whose prefix gives no survey kind. If no line fits the selected SPS layout, the project import gives one refusal and leaves the survey as it was. Name one X relation file per import. If the request identifies two X files, the import is refused before reading survey data. An O file can accompany the X file. A project import at keep or above holds SPS and SEG P1 records in the project database. Its map and match use the held records. A project import merges points by default. With `overwrite: true` at keep or above it replaces the entire held survey only if Merge would keep at least one record of each selected kind present in each file and the import retains at least one station. The command's messages give the old R and S station counts and number of X files before the import is published. An overwrite without incoming relations leaves no relations. A refused project import leaves the previous survey in place. At change, the survey applies to this session. When no file is chosen for matching, the import updates the map. Use `wait` and then `state` to read the result and Messages |
| `select unmatched` | `unmatchedOf` (the id of the file the survey was imported for; the plot's when not given) | Selects the traces the survey did not match |
| `clear survey` | (none) | Takes away the imported survey as Project > Survey > Clear survey does. The open files joined with it are read again with their own coordinates, the survey files go off the map, and `state`'s survey part is empty. While an import runs, Clear survey is refused with "Survey work is running: try again when it ends". Ask again after the import finishes. With a project open that keeps the survey, an agent at keep may clear it, and below keep the level sentence refuses it. Refused when no survey is imported |
| `choose unit` | `unitChoice`: `survey` (the survey's files' paths, any order) or `file` (a seismic file's path), `unit`, `byHand` (false: back to what the headers say) | Chooses the unit of that survey's (or that file's) coordinates, as the Import survey window's dropdowns do, for the session; a survey of other files keeps its own. Nothing is converted |
| `choose crs` | `crsChoice`: `path` (a survey file), `code` (the system's code, "EPSG:4267"), `byHand` (false: back to what the file's headers say) | Chooses the coordinate system a survey file's coordinates are in with this command, for the session (the Files window's Choose system... chooses one geographic system for the waiting survey files and sends one load request as described under `crsOptions`; this command stores a choice and loads nothing, so a waiting file stays waiting until a load; an import with a seismic file open is not run again, and the refusal says to import the survey again; Clear survey forgets every survey file's choice); the code is looked up on a job and a code the library does not know, one that is not a single system's code (`AUTHORITY:code`, at most 64 bytes), or a system that is not a projected or two-dimensional latitude/longitude one of the Earth (vertical, geocentric, compound, three-dimensional, engineering, another body) is refused in the log; the latest ask for a file wins, and taking the choice back (`byHand` false) drops an answer still to come. At most 32 files keep a choice, the oldest dropped (said in the log). Once that survey file is loaded (it is on the map, or the project keeps a copy of it), a change or a clearing is refused and changes nothing. When the survey can be cleared, the log says "The coordinate system of <file> cannot be changed while the survey is loaded: clear the survey (Project > Survey > Clear survey), choose the system, then load the survey files again." When it cannot (an agent below the level clear needs: keep while the project keeps it, otherwise below change), that sentence names the reason clear would give instead of the steps. A choice made before the file is loaded is kept as asked: when the project keeps that file and the command may change what a save keeps, the choice is kept with the copy, and taking it back before the file is loaded clears that; otherwise it lasts the session only. An answer that arrives after the file is loaded is refused in the same words and is not kept |
| `read survey units` | `unitsOf` (survey files: each `path` and `kind`, as for `join geometry`) | Reads what each file's headers say of its coordinates' unit (SPS H20 and H201, SEG P1 H2000), from its first 64 KiB, on a job each, as the Import survey window does when a file is chosen. A successful result is reused while the file's size and modification time match. A failed read is retried on request. A CSV entry refuses the whole command before any job starts. Nothing is changed |
| `headers shown` | `inspect` (any of `record headers`, `trace headers`, `trace samples`, `trace table`), `table` (with `trace table`: `fields`, columns named as parseSEG names fields, `trace.sourceX`, or `keys.` and a key, `keys.rcvPoint`; `scope` `record` or `file`; `sortBy` a column, "" for the file's order, and `descending`; `findField` and `findValue`, a number or a range `a..b`; `rows` {`a`, `b`}, the rows wanted, at most 2048 (an int32 at the most); `fields` at most 32 (more are refused); `graph` a column graphed along the rows) | Has the Headers window's reader read those parts (of the record the plot shows; of the selected traces, else the trace under the pointer; the trace table's rows), as the window does for what it has on screen; `wait`, then `state`'s `headers` says what was read (`table`: the rows read, each its `row`, the trace's `index` in its file and its `values`, the `count` of rows Find keeps, the scope's `traces`, the graph's buckets and the problems). The window says it again when what it shows changes |
| `headers options` | `headersOptions` (`tab`: `Summary`, `File headers`, `Trace` or `Trace table`; `traceTab`: `Header`, `Data` or `Edits`; `followPointer`, `asDisplayed`: boolean; `columns`: of `Description`, `Name`, `Bytes`, `Offset`; `tableFields`: names as `keys.channel` or `trace.sourceX`; `tableScope`: `record` or `file`) | Updates the Headers window's saved options, as its tabs, ticks and column menus do. Omitted fields keep their values; a list given replaces the whole list. `columns` always has `Description`; `tableFields` takes at most 32 names, none twice, each 1 to 200 bytes without control characters. An invalid value refuses the whole command. The graph, Find and sort are not saved options: `headers shown` reads with them. Requires keep and saves in `settings.nif`. Read the values in `state` under `headers` |
| `shot log options` | `shotLogOptions` (`followPlot`: boolean) | Ticks or unticks the Shot log window's Follow the plot. Left out, it keeps its value. The window's Follow the pointer tick is the Headers window's `followPointer` (`headers options`). Requires keep and saves in `settings.nif`. Read the value in `state` under `shotLog.followPlot` |
| `component colours` | `componentColours` (`hydrophone`, `vertical`, `inline`, `crossline`: each a colour as `#rrggbb` or `#rgb`, the `#` may be left out) | Sets the colours of those components' traces and buttons, as the Seismic window's gear > Look > Component colours does, and the plot shows them at once. Omitted fields keep their values. A colour is saved opaque (the alpha of `#rrggbbaa` is not taken). An invalid value refuses the whole command. Requires keep and saves in `settings.nif`. Read the values in `state` under `componentColours` |
| `open spectrum` | `spectrumTraces` (survey-wide ids of the plot's file; the selected traces the panel shows when not given; with none of them selected it takes the traces selected last (`lastTraces`), and with none kept either the window opens empty, saying what to click, and the selection fills it), `spectrumShow` (`scale`: `dB` or `linear`; `logFrequency`; `time`: `whole trace` or `visible time`; `raw`, `processed`, `response` (the filters' response drawn)), `spectrumOf` (the panel, 1) | Opens an FFT window, as New plot > FFT in the plot's menu (or `F`) does: their amplitude spectrum (averaged), raw and through the plot's filters, killed traces left out; `wait`, then `state`'s `spectra` gives its numbers and `screenshot` `fft` its picture |
| `aux window` | `onScreen` (true when not given) | Opens or closes the Aux window, as View > Windows > Aux does: its panel (`state`'s `panels`, `role` `aux`) shows the auxiliary traces of the record the Seismic window shows, follows it (another record, another file, a reload) and shows nothing while closed. The window's own panel id takes the panel commands that make sense on it: `display` (always wiggles; the gain types `none`, `fixed` and `normalized`, another becomes `normalized`; no first-break overlay), `display header`, `view`, `back`, `edit traces`, `undo`, `redo`, `clear edits`, `reverse all`, `select`, `open spectrum` and `open plot` (`spectrumOf` and `plotOf` take it); `go to gather`, `show file`, `show trace`, `sort`, `trace filter`, `processing`, `display preset` and `own filter` are refused on it: it has no record of its own, and the plot's filters and sort never reach its traces (the file's edits and a trace's own filter do). Its display and header are kept apart from the Seismic window's; as for the Seismic window, what an agent sets stays for the session. `screenshot` `aux` is its window, `aux plot` its picture of the traces |
| `spectrum panel` | `onScreen` (true when not given) | Shows the live Spectrum panel, brought forward (as View > Windows > Spectrum does), so it follows the plot's view or selection; `false` stops it asking (the window stays as the user left it) |
| `spectrum display` | `spectrum` (the window's id: 0 the live panel), `spectrumShow`, `frozen` | How a spectrum window shows its spectrum, over which time; a new time asks again. Frozen, it keeps the traces and the file it shows; not frozen, it follows the plot (the selected traces the plot shows, else matches for the traces selected last, else the traces in view, with the plot's filters) |
| `spectrum cursor` | `spectrum` (the window's id: 0 the live panel), `cursor` (`held`; `x` the frequency bin, `y` the curve as drawn, 0 the first in the legend) | Holds the window's cursor there, as Left / Right / Home / End / Up / Down do, within the bins its axis shows (not 0 Hz on a logarithmic one) and the curves it draws (a bin or curve past them is held at the nearest, and the reply's messages say so), or lets it go (`held` false), as Esc does. It is held at that bin's frequency and on that curve (`raw`, `processed`, `response`), and stays at them when the bins change (a notch's finer bins, another time) or curves appear or go: at the nearest bin, on the top curve while its own is not drawn. `state`'s `spectra` give its `cursor`: the bin, its frequency (`hz`), the frequency held (`heldHz`), the curve as drawn and by name (`curve`, `curveName`), and the raw and processed amplitude and dB there |
| `step trace` | `stepBy` (1 the next trace, -1 the previous; 1 when not given), `spectrum` (an FFT window's id: it steps from its own trace; a frozen one keeps that trace, steps the plot's selection and says so; one not frozen follows the new selection; 0, or not given: the plot's selection), `spectrumOf` (the panel, 1) | Selects the next or previous trace of the record shown, in the order shown, as Alt + arrow does: skipping traces the trace filter hides, not killed ones shown; the plot scrolled to keep it in view; "the record ends there" when there is none |
| `close spectrum` | `spectrum` (an FFT window's id) | Closes it, dropping its work |
| `open plot` | `plotView` (`spectrogram`, `envelope`, `cross-correlation`, `vibrator signature`, `f-k`, `node orientation`), `plotTraces` (survey-wide ids of the plot's file; when not given, the selected traces of the record shown, for a `spectrogram`, an `envelope` and a `cross-correlation` those the panel shows in plot order, else the trace under the pointer in the record shown (with neither, those three take the traces selected last (`lastTraces`) where the record has them; a `spectrogram` with none of them to take uses the first shown trace that is neither killed nor marked dead, or the first shown trace if all are killed or dead. If a window needs a trace and has none, it opens and says what to click, and fills in when a trace is selected); a `node orientation` plot takes the traces the panel shows, in its order, when not given, and follows them whatever is selected), `plotOf` (the panel; 1 when not given), `plotParams` (`windowMs`, `overlap`, `floorDb`, `colourMap`: a spectrogram's frames, overlap %, lowest dB, colours; `phaseShow` (`Followed` by default, also `Absolute` or `Signed`: how the envelope's phase against the reference, the correlation's and the vibrator signature's phase differences are shown; in `plotParams` of those three), `fileReference` (true: a correlation or an envelope against the record's own trace with the vibrator reference code 21 instead of the project reference; false, the default), `maxLagMs`: a correlation's (it correlates against the reference chosen with `select reference`, and no other; an old `reference` field in `plotParams` is ignored); `fkFromMs`, `fkToMs` (null: the traces' ends), `fkRaw`, with `floorDb` and `colourMap`: an f-k's (one opened on fewer than 4 traces is of the seismic traces of the record); `accelSet` (`B`, the default, or `A`: a `.vib`'s Vibrator window judges set B, the set the `.dat` file records, or set A, the set the controller's QC report follows, probably; a writable project stores it on the vibrator QC profile and the next `.vib` opens with it; with no project it is not stored; a change held for this run only is not stored, and below that it is not taken), `roles` (`reference`, `groundForce`, `mass`, `baseplate`: each role's place among the window's traces, 0 the first, -1 none; `groundForcePolarity`, `massPolarity`: `as recorded`, `reversed`, `automatic`. `baseplatePolarity` accepts `as recorded` or `reversed`. Automatic in `massPolarity` decides both accelerometers. When the traces carry the SEG-Y vibrator codes 21, 20, 18, 19 the places are taken from them, unless the command gives places of its own or the roles were chosen on that file; `source` (read only: `window order`, `trace identification codes`, `chosen by hand`, `remembered for this file layout`; a command that gives other places is a choice by hand, remembered for the session only: an agent's choice is not saved, and a later window edit of another layout does not write it. Editing that choice changes what is in effect only, and the Messages say it was not kept because the entry is the agent's for this session.) and `handFile` say where they came from), `reactionMassKg`, `baseplateMassKg` (null: none, no generated force), `harmonics`, `tops` (a list of `{reference, hz}`: the top frequency of the sweep, Hz, typed per reference id, `recorded trace <file layout>` for the unit's own recorded reference. THD in the window and folder reports counts harmonics up to the 16th and up to 200 Hz, or up to the sweep's top if it is higher. THD is 0 where the 2nd harmonic exceeds that limit. A harmonic above 80 % of Nyquist is never measured. Where the 2nd harmonic is within the limit but above 80 % of Nyquist, the curve has a gap and the average is of the rest. With none typed, the top uses a generated reference's higher endpoint or an estimate from the reference's frequency track, rounded to a whole hertz within 0.5 % of one), `qcWindowMs` (the verdict's window, 500), `qc` (`avgPhaseDeg`, `peakPhaseDeg`, `avgDistortionPct`, `peakDistortionPct`, `avgForcePct`, `peakForcePct`: the six pass or fail limits, 5, 10, 30, 60, 90, 120; null: that limit off; `sweepMatchPct`: the recorded reference against the project's reference, the RMS of their difference as a percent of the signal, at most this, 1; null: that default, not off, `sweepDelaySamples`: the largest late or early start that is matched, in samples, one threshold for every file; 0, the default, accepts none; a measured delay below 0.01 samples is said and judged as 0; null is refused and omitted keeps 0), `forceHundredPct` (the force, in the stored unit, that is 100 % of GF as recorded; null: not given) and `forceHundredWeighted` (the same for GF (M, B), in kg × the stored unit): the force limits use the one of the signal judged and are not judged without it, `forceHundredUnit` (the unit `forceHundredPct` is in: `counts`, `pound-counts` or `N`, or `""`; for a signature file's window give it with the value: any other string refuses the command, and the value is applied only in the unit on the axis, or converted from the file's own unit (`counts` for a `.dat`, `pound-counts` for a `.vib`) to `N` when a scale is given; else it is not applied and `hundredProblem` says so), `forceHundredSet` (read only: the accelerometer set a `.vib`'s value was given on; pound-counts on the other set are not applied), `targetPct` (the drive level, % of that force, 100 at first: the average force is judged as a percent of it; above 0 and at most 1000; on a signature file's window null, not typed, until a command or the user gives it: a window opened there has none unless `open plot` gives one other than 100, it is not remembered for the kind, and a `.dat`'s 100 % force from the controller's target force needs it), `rolesOpen` (whether the roles table is unfolded), `details` (true: the other ground force, M, B, the recorded reference, the harmonics and the table of every signal too; false, the default: the judged signal alone, four plots), `setupOpen`, `setupSet` (stored fields with no current effect on the Vibrator settings wheel), `roles.judge` (`GF`, "In the record", the default, or `GF (M, B)`, "Made from mass and baseplate": the typed masses, a converter file's weights, a `.dat`'s plain sum, a `.vib`'s header weights; the ground force the window judges and draws; a signature file's too; kept with the roles for the file layout, an agent's change is for the session), `projectReference` (true, the default: measured against the project's chosen reference when there is one, the recorded Ref trace then measured against it as `Ref (recorded)`; false: against the recorded Ref trace; the plot's `measuredAgainst` says which), `limitsOn` and `limits` (the point limits of older versions: accepted and ignored; the six `qc` limits, `sweepMatchPct` and `sweepDelaySamples` are the ones): a vibrator signature's; one opened on a single trace takes the record's coded traces when its first traces carry the vibrator codes, else that trace and the next three; a value out of the range the plot's boxes allow, or null where it must be a number, refuses the command and says the range: `windowMs` above 0 and at most 3600000, `overlap` 0 to 95, `floorDb` from -400 to below 0, `maxLagMs` above 0 and at most 3600000, the times (`fkFromMs`, `fkToMs`) within ±3600000, `harmonics` 2 to 16, the masses above 0 and at most 1e9 kg (or null; the window may show pounds, the command stays in kilograms), `qcWindowMs` above 0 and at most 3600000, a `tops` frequency above 0 and at most 100000, `forceHundredPct` above 0 and at most 1e9 (or null), the `qc` limits within ±1e9 (or null)) | New plot: an analysis window of those traces (docs/plot-window.md, "New plot"), worked out off the UI thread, following the plot's filters and kills unless frozen. `state`'s `plots` gives it; `wait` waits for its numbers. The sentences below are quoted as a signature file shows them; on a seismic record whose reference is on an auxiliary trace every "the recorded reference" in them reads "the aux reference" (and the short names "GF/recorded ref" read "GF/aux ref"). A vibrator signature's plots are those of the judged ground force (named `GF`; with `details` the two ground forces are `GF as recorded` and `GF from M and B`; its phase line ends `against the recorded reference` (`against the aux reference` on a seismic record) or `against the project's reference`, and with the project's reference and the record's own reference both lines are drawn when the two line up (when they do not, the plots are the recorded signals and the project's reference lines are not drawn); the frequency plot's references are `recorded reference` (`aux reference` on a seismic record) and, when they line up, `project's reference`), the stretches past a peak limit a curve named `<curve> (past a limit)`; its entry also carries `judged`, `bothSignals`, `canMake` (the window has a ground force, M and B: `roles.judge` can make the ground force from them), `madeNote` (a signature file's: both choices give the same ground force), `judgeWarning` and `verdict` (`pass`, `fail` or `not judged`), `verdictLine` (the words), `plan` (`compared`: the recorded reference was judged against the project's reference; `verdict`, `limits` (its average and peak phase), `shiftMs` (null when the sweeps differ: the delay between two different sweeps is not said), `sameSweep`, `sweepFails` (the recorded reference is not that reference: the count, the rate, or the difference over `sweepMatchPct`; when the difference is over the limit, `sweep` and `verdictLine` name the difference and the two sweeps and do not say a delay), `delayFails` (the failure is the delay, not the difference; false when the sweeps were not compared that way, and false when the sweeps differ; when it fails and the delay was measured, `sweep` and `verdictLine` lead with "the sweep started 115 ms late" or "early" before any other reason, and say "after lining up by 115 ms" once when the delay is not zero), `delay` (the measured delay in ms, or "no clear match" when it was not measured; null when the recorded reference was not compared and when the sweeps differ; when it is "no clear match", `sweep` and `verdictLine` are the one sentence that the recorded reference does not match the project's reference within the search range, the sweep did not start at the planned time or it is not the planned sweep, `limits` is empty and `windowStats` is left out; on a seismic record the sentence names the aux reference), `sweep` (how they differ, in words), `sweepMeasured`, `sweepBound`, `sweepMeasuredText`, `sweepBoundText` (the limits row's measurement and limit, with the same percentages as the sweep explanation when the difference fails), `opposite` (the recorded reference is that reference with opposite polarity: named, and the file fails; nothing is reversed), `ownRecord` (judged against the recorded reference), `recordedPct` (the share of the reference sweep judged, below 100; null: all of it), `notJudged` (what of a sweep was not judged)), `qcLimits` (per limit: `limit`, the name the window shows, such as `Average force (% of target)` or `Peak force (% of 100 %)`, `measured`, `bound`, `unit`, `pass` (true, false, or null when not judged), `status`, `worstWindowMs`, `why`), `windowStats` (the window and its count, average and peak phase and distortion, average, minimum and peak force, in the stored unit and in %, the average and minimum of the target, the peak of the 100 % force, each peak with the start of its window), `band` (`hz`, `suggestedHz`, `largestChordHz`, `typed`, `exact`, `warning`, `uncertain`, `uncertaintyHz`: the top frequency read from the reference is not sure, and by how much, Hz) and `alignment` (`kind`: `none`, `aligned`, `unaligned`, `start`; `shiftMs`, `match`, `words`: the project's reference's place against the recorded reference (on a seismic record `words` names the aux reference instead, with the measured shift: "the project's reference aligned to the aux reference: +115 ms"); when the recorded reference is not the project's reference sweep because the difference is over the limit, or the polarity is reversed, `shiftMs` and `match` are null and `words` does not say the delay); for a window with a recorded ground force, `polarity` (`kind`: `in phase`, `opposite`, `neither`, `unclear`; `meanPhaseDeg` as recorded; `consistency`; `reversedForAnalysis`; `line`, the words: reported, never changed; a signature file's ground force is reversed only by `roles.groundForcePolarity: reversed`, and `automatic` is refused for it), and, for a signature file, `controller` (a row per measure: `measure`, `thisWindow`, `controller`), `controllerNote`, `hundredForce` (where the 100 % force came from when none was typed, or that an unusable hold-down gave none), `hundredHint` (what to type for the file to give it) and `hundredProblem` (a typed 100 % force not applied: it was typed in another unit, with none, or on the other accelerometer set; the file's own 100 % does not take its place) and `forceScale` (the user's scale in words; the scale itself is the user's, set in the window's settings wheel); a signature file's window also carries `sweep` (`triggerUtc`, `triggerIsRecordingStart` (a `.vib` alone: only the second it began), `controller`, `vibrator`, `line`, `station`, `shotId`, `sweepId`: null when the file gives none, `words`, `copyLine`) |
| `plot display` | `plot` (the window's id), `plotParams`, `plotFrozen` | An analysis window's settings, and whether it keeps what it shows. The options of its kind are what a new window of that kind opens with (for the session, as an agent's changes are; `open plot` with no `plotParams`, or the built-in ones, takes them) |
| `plot cursor` | `plot`, `plotCursor` (`held`, `x`, `y`: an image's column and row) | Where its cursor is held, as its keys hold it; `held` false lets it go |
| `close plot` | `plot` | Closes it, dropping its work |
| `new project` | `projectPath` (the project's folder, made), `projectName` ("" for the folder's), `dataFolders` (none: the folder the file list lists), `useSurvey` (no effect when the program starts again in the new project, as it does with a project open: the survey is not taken along), `bringMemory` (accepted, and brings nothing, true or false: a project's records start empty; records made with the project open in an earlier version are in the program's own database and are not shown in the project, they are shown with no project open; edits made with no project are not brought into a new project), `takePresets` | Makes a project as Project > New project does. When a project is already open, the program starts again in the new project and the connection ends. With no project open, the new project opens in place. With `takePresets` true the new project keeps the display presets in effect at execution, including temporary edits. False or omitted starts with none. New always copies the plot filters in effect at execution, including temporary edits. The first-break model starts fitted. If creation fails, the Messages say why and the current project stays open. At `write`, the initial answer is `status=asked` with an ask ID if approval is needed. A grant for the parent folder for this run gives the ordinary command result. Below `write`, the level sentence refuses it. It writes only a new project folder (docs/project.md) |
| `new project`, `open project`, `close project` while writing | | Refused while work the user ordered that writes is running or waiting (docs/project.md): the answer names it and nothing changes; `new project` is refused before the user is asked to approve it. Wait for it, or stop it with `cancel job` (survey steps cannot be stopped), then ask again |
| `open project` | `projectPath` (a project's folder, or its `project.nif`) | Checks the folder as Project > Open project does. If the check succeeds, the answer's `restarting` names the destination and the socket connection ends. Once the new copy is listening, call `wait`, then read `state`'s `project`. If the check fails, the reply, status line and Messages give the reason and the current project stays open. If the 60-second call deadline expires while checking, viewSEG cancels the check and keeps the current project open. Another Open can proceed. The new copy checks the destination again at startup. An agent's project choice lasts for the session. Asking for the project already open changes nothing |
| `close project` | (none) | Closes the current project as Project > Close project does. The program starts again in the default project, recreating it if missing, and the connection ends. Only an immediate restart sets `restarting` in the reply. An accepted Close deferred by survey work waits for that work to finish. The reply's `messages` and the Messages window say "Closes once survey work ends". In the default project, Close keeps it open and says so in Messages (docs/project.md) |
| `backup database` | (none) | Copies the open project's records database into the project folder as `records.vsdb`, as Project > Database > Backup does. A cancel before the copy is in place leaves the earlier one. The working database stays under the configuration folder. Applied at keep, never asked, refused below keep |
| `import survey again` | none | When `project.survey.notice` reports missing files, merges the missing originals with their saved reading choices and coordinate systems, each for the kinds of record it still gave. If any are unavailable, `project.survey.note` lists them and nothing is imported. Refused when the records database is unavailable. A project whose document lacks an id field gets its own empty database at open (docs/project.md). Requires keep. |
| `import database` | `confirmed` (ignored for an agent) | Replaces this computer's records database with the project folder's `records.vsdb`, as Project > Database > Import does. The copy's edits, kills and marks, Treat as choices, shot table, job counts, survey stations, the preplots, station moves and trace rules replace this computer's. The import discards queued writes and clears the file-edit and trace-rule histories. Open files show the copy without a restart. The project folder is not written. Applied at keep and asked first; refused below keep. Refused with “Survey work is running: try again when it ends” while survey work runs (as for the window), and while job counts are being committed; survey commands sent while it runs are refused with the same words |
| `add job counts` | `jobConfirmed` (ignored for an agent), `jobConsumer` (0: any ready File or Folder preview; otherwise that reader's ord plus one) | Counts the selected files of a ready preview as they are when pressed, file by file, each with its own result. The preview stays on screen only. Shots come from the shot table. A file is refused when a clear or a shot table change lands before it is written. Each file is the content the records database already knows it as (its stamp, else its hash of every byte), or a new one. Each file is read once: every file is counted before the first is written, so a selection that mixes shot and receiver files writes nothing. A window passes its reader in `jobConsumer`; an unconfirmed press starts nothing. Every add is asked first, of shot or receiver files, an append as an overwrite; an agent's own `jobConfirmed` is ignored: the command replies `status=asked`, and the user's yes in the Messages window commits it. While an add runs, importing the database, importing a shot log, updating the survey and joining geometry are refused ("job counts are being committed"), and leaving asks. Applied at keep; refused below keep, with no project, while an add is already writing, or when no preview is ready ("nothing is selected to add", before it is asked) |
| `clear job counts` | `jobConfirmed` (ignored for an agent), `jobSetKind`, `jobKind` (`shot` or `receiver`) | Clears the open project's job counts in one transaction: every count, error, link and fold goes, and the generation advances, so a writer that read the counts before the clear is rejected. Survey stations, the shot log and the preplots stay. With `jobSetKind`, the project then counts `jobKind` files; another word is refused and nothing is cleared. Asked first; an agent's own `jobConfirmed` is ignored. Applied at keep; refused below keep, or with no project |
| `job switches` | `jobReceivers`, `jobSources` (`append`, `overwrite` or `default`; empty or left out: that side stays) | Chooses the receiver and source switches of the job-count adds to come, as the Project window's Job counts section does. A side never chosen follows the gathers counted: shot gathers append to receivers and overwrite sources, receiver gathers the reverse. Before the first add no gathers are counted, and a side never chosen follows the gathers of that add's files. For the session only: not saved, and back to the default when the project is left or a change of its gather kind has taken effect (a change that was cancelled or failed keeps the choice). Applied at keep; refused with no project or for another word |
| `vendor map` | `vendorMap` (a loaded map's name, `automatic` or `none`) | Sets the project's vendor map rule, as Project > Vendor map does: only that map is offered to decoding for the project's files (and only decodes those it matches), every map loaded (`automatic`), or none. A project must be open. For the session only: an agent's choice is not saved in the project. `state`'s `vendorMaps.choice` says the rule in force. When the maps in force change, `messages` names the open SEG-D files. Use `reopen` to read a named file with the new maps |
| `reload vendor maps` | (none) | Reads the vendor header maps again from every folder (Tools > Reload vendor maps): the project's, the user's settings folder, beside the program, the environment's. The Vendor tab shows the new decode from maps added or edited while the program runs. When the maps in force change, `messages` names the open SEG-D files, including any that finish opening under the earlier maps. Use `reopen` to read a named file with the new maps. `wait`, then read `state`'s `vendorMaps` and `messages` |
| `list references` | (none) | Reads the open project's reference archive |
| `store reference` | `refStore` (`name`, `trace` a survey-wide id, `fromMs`, `toMs`; `toMs` below 0 keeps the trace's end; `phaseDeg`: 0, or 180 to turn the stored window over) | Stores that trace as recorded, turned over when the trace is reversed on its own (no filter, no reverse-all, no gain), cut to the window, as a named reference; a killed or dead trace is refused. A name already used is refused. Applied to the project's reference archive at keep and above. The level sentence refuses it below keep |
| `generate reference` | `refGenerate` (`name`, `law`: `linear`, `exponential`, `dB/octave`, `dB/Hz`, `f1Hz`, `f2Hz`, `durationMs`, `dtMs` (0: the file on show), `taperStartMs`, `taperEndMs`, `taperShape` (`tpLinear`, `tpCosine`, `tpCos2`, `tpHamming`, `tpBlackman`, `tpBlackmanHarris`, `tpKaiser`, `tpGaussian`, `tpPower`; left out: `tpCos2`), `taperParam` (Kaiser beta, Gaussian sigma or the power exponent; left out or null: that shape's default), `phaseDeg` (degrees; left out: 0; 180 reverses the polarity; there is no separate polarity), `amplitude` (0 means 1), `boostDb`, `filter`: the recording filter, left out: none, see below) | Makes a sweep and stores it. `name` empty: one made from the parameters. A shape, parameter or phase processSEG refuses is refused, and nothing is stored. Applied to the project's reference archive at keep and above. The level sentence refuses it below keep |
| `reference from record` | `refFromRecord` (`name`, `aux`: true for auxiliary trace N of the record, false for trace N of it; `trace` N from 1; `startMs`; `spanMs`, more than 0; `phaseDeg`: 0, or 180 to turn the cut over, left out: 0) | Stores a rule, not samples: when this reference is the chosen one, each record uses its own trace by the rule, cut to the window (the Generate dialog's "A trace of the record"). `name` empty: one made from the rule. A record with no such trace says so in the correlation window. Applied to the project's reference archive at keep and above. The level sentence refuses it below keep |
| `reference from record preview` | `refFromRecord` (as `reference from record`) | Reads, off the UI thread, the trace the rule takes from the record on show, for the Generate dialog's preview; nothing is stored, and what it reads is shown only in the Generate dialog |
| `select reference` | `refId` (an id from the `archive` part, or `""` for none) | The reference a cross-correlation uses, and a vibrator signature uses instead of the recorded reference, or the aux reference. With none chosen a correlation says so and does not draw. The project saves the user's choice. An agent's selection and vibrator role edits are temporary even at keep and write. Lowering the level below change restores both project choices. |
| `rename reference` | `refId`, `refNewName` | Renames a reference without changing its id or selection. A name already used is refused. Applied to the project's reference archive at keep and above. The level sentence refuses it below keep |
| `delete reference` | `refId` | Removes a reference from the project's archive. Deletion clears any saved or temporary selection of that id. Applied to the project's reference archive at keep and above. The level sentence refuses it below keep |
| `view reference` | `refId` | Opens that reference in its own window: samples against time, and its amplitude spectrum. The file under QC stays open |
| `close reference view` | `refWindow` | Closes that window |
| `set compare` | `compareSlot` (`A` or `B`), `compareTrace` (a survey-wide id) or `compareRef` (a reference id; `compareTrace` -1) | Copies that trace, or that stored reference, into the slot. The copy does not follow the plot, the selection or the file. Filling the second slot opens the window. `wait`, then `state`'s `compare` lists both slots and the table (peak, shift in ms, polarity) |
| `clear compare` | `compareSlot` (`A`, `B` or `both`) | Clears that slot, or both |
| `swap compare` | | Swaps the two slots |
| `compare display` | `compareShow` (`difference`, `shiftPeak`, `shiftMs` null for none, `matchRms`, `flip`, `fromMs` and `toMs` null for the span of both, `phasePicture`) | What the window draws and how B is aligned. A difference and a correlation need one sample grid; otherwise `compare` says why |
| `subfolders` | `subfolders` (true when not given) | The Files window's "Include subfolders": true lists the seismic files of the subfolders too (each entry of `state`'s `fileList` has its `folder`, and, for a vibrator signature file, `sweep`: what its header gives (`kind`, `trigger` (a `.vib`'s is the second it began: `triggerIsStart`), `controller` with `controllerFrom` (`file` or `pair`; null and "" for a `.vib` with no `.dat`), `vibrator`, `line`, `station`, `shot`, `sweepId`, `fileNumber`, `samples`, `declared`, `intervalUs`, `lengthS`, `complete`, `pulse`, `pair` (the partner's path), `qc` (`forceAvgPct`, `thdMaxPct`, `limits`), or `problem`: why it cannot be shown); and `fileList` says `signatureFiles` (the Files window's "Signature files" tick, `settings.files.listSignatureFiles`), `pairs`,  `subfolders`, `looked` (files looked at while the scan runs) and `capped` (the tree has more than 20 000 files)); the folder is listed again. For the session only: the choice is not kept in the settings or the project |
| `follow latest` | `followLatest` (required boolean) | Sets Follow the latest file. Switching it on immediately chooses the newest eligible file in the listing, just as the File menu and Files window do. Requires keep and saves in `settings.nif`. Read it back as `fileList.followLatest` |
| `treat as` | `treatPath` (a seismic file listed in Files, or open), `treatKind` (`shot`, `continuous`, `sliced` or `automatic`), `treatGrouping` (`none`, `flag`, `component` or `automatic`), `treatSubSort` (`station`, `time` or `automatic`); a field left out stays as it is | What the file is treated as, as a right-click on its Files row sets it: its kind of recording and the order of its traces, `automatic` giving each back to what the file says. At **keep** and **write** it is remembered with the file as the user's choice is; at **change** it is for the session only, and the remembered choice stays. Each seismic entry of `state`'s `fileList` has `treated`: `recording`, `grouping` and `sort` in these words (null while the file is not read, `unknown` when it is known only once the file is opened) `forced`, which of them is set, and `pending`, which of those a listing found in a document of a file that may have other content and no job uses until the file's content is checked |
| `file aux mark` | `auxFile` (an open file), `auxPosition` (from 1, among a record's auxiliary traces in file order), `auxMarked` (`yes`, `no` or `forget`), `auxShiftMs` (milliseconds, positive later; 0 when not given) | Marks that auxiliary trace position of the file for correlation, with its shift, or makes it explicitly not marked (`no`: over a project's mark), or takes the entry away (`forget`). Only a marked auxiliary trace is correlated; the mark holds for that position in every record of the file. An undoable step of the file's edits, kept with the file at keep and write as the user's mark is; at change for the session only, the user's own marks staying remembered for the file. An open correlated view is asked for again |
| `project aux mark` | `auxPosition`, `auxMarked` (`yes` or `forget`), `auxShiftMs` | The same mark for every file of the project open: the file's own entry wins, else this, else the trace is not marked. Kept in the project, which must be open and writable. At change it holds for this run only, and the Messages say so. A window edit of a mark that exists only in effect is not written |
| `station move` | `moveLine`, `movePoint`, `moveIndex` (the receiver station), `moveX`, `moveY`, `moveElev` with `moveHasElev`, `moveFrom` (UTC POSIX seconds: the time zero of the first record it holds for, the `shotTime` of the `picks` and `geometry` parts; in a continuous SEG-D receiver gather the trace's own start when available, otherwise the record's time) with `moveHasFrom`, `moveNote`, `moveWasX`, `moveWasY` with `moveHasWas` (the position it had, for the message), `moveForget` | Says that a receiver station sits at another position, for every trace of it or from a time on, or (`moveForget`) takes that move away. The open files take it at once; it wins over a survey's position and over the headers, in the map, the checks and the written output. Kept in the project's records database when the project has an id, not the project file; with no project open, it holds for this run only, and the Messages say so. A project whose document lacks an id field gets its own database at open. Refused while a project just opened has not read its station moves and trace rules ("the project is still opening"): ask again. An older project file's station moves are not carried over (the open says how many in Messages). A window edit changes that one entry in what is in effect and, when it is kept, the same entry in what the records database keeps: it does not copy the list in effect. An entry an agent added for this run is not written by a later window edit of another entry. Editing or removing such an entry changes what is in effect only, and the Messages say it was not kept because the entry is the agent's for this session. Never written into a survey or seismic file. A note is cut to 256 characters (control characters become blanks); x, y and an elevation are within 1e9, a line and a point below 1e8; a move made with no project open is kept in the project made next |
| `trace rule` | `ruleLine`, `rulePoint`, `ruleIndex` (the receiver station), `ruleComponent` (0 to 255; the rule holds for that component only), `ruleKind` (`reversed`, `killed`, `excluded`, `filter`), `ruleOn`, `ruleAlways` (true: the rule holds in all records, a trace with no time included; it has no start and `ruleFrom` is not used or checked), `ruleFrom` (UTC POSIX seconds: the time zero of the first record it holds for, the `shotTime` of the `picks` and `geometry` parts; in a continuous SEG-D receiver gather the trace's own start when available, otherwise the record's time; not the Trace table's `keys.time`, which times the first sample in some files), `ruleProcessing` and `rulePlace` (`after`, `instead`) for `filter`, `ruleForget` (with `ruleAlways`: takes the all-records entry away) | Reverses, kills, excludes from the plot's filters or filters (its own filter) one component of a receiver in every record from `ruleFrom` on, or (`ruleForget`) takes that entry away. `ruleOn` false ends an earlier rule of that kind from `ruleFrom` on. An all-records rule is the base state of its receiver, component and kind: a dated entry of the same kind still overrides it from its time on (`ruleOn` false ends it there). A rule adds to the file's own edits and never removes one; a file's own filter on a trace wins over a rule's. A trace with no time is matched by an all-records rule only, and an auxiliary trace by no rule; the Messages and `ruleEdits` say "in all records" (`always` true, no `since`) for a rule with no start. The plots, the spectra and analysis windows, the inspector's samples as displayed, a stored reference, the written output (its summary counts the traces a rule killed or reversed and says so) and the file names it makes take all of a rule's edits as the plot shows them; the receiver gather and the Trace quality scan take its kills (computed from the keys of each file the job opens, so they do not depend on which files are open); the recorded fold counts killed traces, a file's or a rule's, and says how many, the first-break marks, a correlation's reference-trace checks and the Compare slot's filter follow it; the Missing traces scan looks at no edit, a file's or a rule's. Kept in the project's records database when the project has an id, not in the project file; refused, as a station move is, while a project just opened has not read them. An older project file's trace rules are not carried over. With no project open, it holds for this run only, and the Messages say so; a rule made with no project open is kept in the project made next. A project whose document lacks an id field gets its own database at open. A window edit changes that one entry in what is in effect and, when it is kept, the same entry in what the records database keeps: it does not copy the list in effect. An entry an agent added for this run is not written by a later window edit of another entry. Editing or removing such an entry changes what is in effect only, and the Messages say it was not kept because the entry is the agent's for this session. Never written into a seismic file; at most 10000 entries |
| `sensor` | `sensorComponent` (required, 0 to 255: 0 the traces that name no component; 1 hydrophone, 2 vertical, 3 inline, 4 crossline geophone), `sensorValue` with `sensorUnit` (`V/(m/s)`, `V/(in/s)`, `V/(m/s²)`, `V/g`, `V/bar`, `V/Pa` or `µV/Pa`), `sensorNaturalHz`, `sensorDamping`, `sensorClearValue`, `sensorClearNaturalHz`, `sensorClearDamping`, `sensorForget` | Types figures of one component's sensor, or takes them away; a figure left out stays as it is. The sensitivity (`sensorValue`, as wired) is kept exactly as typed with its unit; `sensorNaturalHz` (above 0, at most 1000) and `sensorDamping` (a fraction of critical as wired, above 0, at most 2) are a geophone's, refused for a hydrophone or with a unit other than velocity. Each is optional, one of the two without the other is kept and said to be incomplete, and a row left with none of the three goes; `sensorForget` takes the whole row away. The status bar's raw amplitude in physical units uses the sensitivity (the setting `amplitudeIn`, counts, volts or physical, is the user's); the natural frequency and damping are used when `processing.geophone` is on. Kept in the project; at change, with no project open, it holds for this run only, and the Messages say so. A window edit changes that one figure in what is in effect and, when it is kept, in what a save writes. A row an agent added for this run is not written by a later window edit of another row. Editing or removing such a row changes what is in effect only, and the Messages say it was not kept because the entry is the agent's for this session. A sensitivity is a finite number above 0 whose figure in SI is between 1e-12 and 1e12; at most 64 rows |
| `receiver gather` | `gatherLine`, `gatherPoint` (the receiver station), `gatherComponent` (-1: every component at the station), `gatherKind` (`hydrophone`, `vertical`, `inline` or `crossline`), `gatherFamily` (left out) | Collects that receiver's traces from every seismic file the Files window lists into a record held in memory, as the trace menu's "Show this receiver across the listed files" does, each trace with its file's edits (a killed one stays, marked K and not drawn; the remembered edits of files not open are shown, one lookup for all), and says in Messages what it gathered, which files it left out and whose edits it does not show, and why. An agent's ask names no trace, so a component number alone names no sensor: give the kind of sensor in `gatherKind` (traces of that kind are taken, in any format, whatever their number; a trace whose sensor is not stated is not), or `gatherComponent` -1; with neither the command is refused, in words. Traces of different sensors are never gathered as one. Writes nothing. An `edit traces`, `own filter`, `time shift`, `reverse all`, `clear edits`, `undo edit` or `redo edit` on the panel that shows the gather is made in the source files of its traces, one step in each, at once, with no re-read of the files. It is saved in the background. A file changed on disk since the gather read it will not take it (the edit is kept for the content the gather read, and shows on the next open, in this session or a later one, only if the content still matches; a new gather shows the edits kept for the content it reads). A file open in a panel takes the edit in memory too. An agent's edit is saved at keep and write; at change it is for this session only and is not written (as an agent's edit of a file). It is refused, in words naming the file, when a file is being checked, has a write of its own under way, is not yet known to be the content its edits were kept for, was read holding other content by a newer gather or an open since this gather read it ("*file* has changed on disk since this gather read it: gather again": nothing is changed in any file), or (undo, redo) has a newer step of its own (see Receiver gather across files in the user guide) |
| `pick verdict` | `panel` (default 1), `trace` (required, the survey-wide id: the `picks` part's `trace`), `verdict` (`good` or `bad`: of the program's pick; `cannot judge`; `none`: an override alone), `pickMs` (an override: the agent's own pick, in file time as the `picks` part's `pickMs`, never `drawnPickMs`; absent for none), `reason` | Keeps the agent's verdict on the program's first-break pick of one trace of the record the panel shows, or its own pick, with the reason (control characters become spaces and at most 256 bytes are kept, ending on a character boundary; include the thresholds for an override), in the project's records database. The agent sends no numbers: the program adds its own from the panel's picks as they are now: the pick judged, the model's time, the residual of the override (else of the pick) against the model, a basis of what the picks were made with (what they were picked on, the high cut, the picker's window, the guide model, component switches, the component used for the fit and killed traces) and the time. One command is the whole mark: a second verdict on the trace replaces the first, and one without `pickMs` takes an earlier override away. The answer comes at once with `handed` true and `replaced`: the agent's earlier mark on that trace that this one takes the place of (`verdict`, `pickMs` (null for none), `reason`, `madeAt`), null when the latest read holds none, or `"unknown"` while the marks are being read or refreshed, when they are unavailable, or when a verdict for the same content and file trace is still waiting for its write answer, even if another panel shows that content. A first verdict can make an open file's content. For a receiver gather, see [verdicts on a gather](#verdicts-on-a-gather). `wait` names the verdict while it waits for content or a write answer. Messages explains if the verdict is lost before it can be written, including when viewSEG quits before the file's content is made, or if the write fails. A database switch waits briefly for write answers and warns only for verdicts still awaiting one. Refused, with the reason, with no project open; when the project's id is unreadable or its own records database is inactive, opening, closed, read-only or could not be opened, or when the records thread has stopped; with no record in the panel; on a correlated record; while the file is being identified or rechecked after reopening, or when nothing is remembered in this run; with the overlay off or the picks unavailable, including while the current guide runs or after it fails; for a trace not in the record; with a reason blank after cleanup and truncation; with neither a verdict nor `pickMs`; for `good` or `bad` on a trace with no pick of the program's; and for a `pickMs` that is not finite or outside the time from that trace's first sample through its last. Only an agent gives it |
| `own position` | `ownTrace` (survey-wide id) | Reads, off the UI thread, the receiver position that trace's own header gives, as the file has it on disk; the Seismic window's menu asks for it before it offers "Move this station > To the position in this trace's headers". Changes nothing |
| `compare window` | `compareOpen` (true when not given) | Opens or closes the compare window. `screenshot` `compare` is its picture |
| `theme` | `theme` (a theme file's name, as Window > Theme lists them: `tokyo-night`, `catppuccin-latte`; `""` follows the system) | Draws the program in that theme, as Window > Theme does; for the session only. `state`'s `program` says the theme in effect (`theme`) and the themes there are (`themes`) |
| `size` | `uiSize` (`"automatic"`, `"100"`, `"125"`, `"150"`, `"175"` or `"200"`; left out: stays as it is) | The size of text, icons and bars on every screen, as Window > Size sets it. `automatic` follows the desktop. Windows keep their places and sizes. For the session only. `state`'s `program` says which is picked (`uiSize`) |
| `idle draw` | `idleDraw` (left out: stays as it is) | true draws the windows a few times a second when nothing changes; false draws every refresh, as before. For the session only. Window > Draw less often when idle keeps the choice. `state`'s `program` says whether it is on (`idleDraw`) |
| `clear edits`, `reverse all`, `back`, `map back`, `hover`, `clear selection`, `close`, `load survey`, `unload survey`, `cancel job`, ... | | As in the windows |

`generate reference`'s `filter` passes the sweep through a recorder's filter and backs out its delay, as the Generate dialog's Recording filter does; every value is the agent's, nothing is read from headers. Fields: `kind` (`"none"`, `"linear phase"`, `"minimum phase"`; left out: none, and then the samples are exactly those of a sweep without it), `taps` (linear phase design: 3 to 2047), `highCutHz`, `highSlopeDb`, `lowCutHz`, `lowSlopeDb` (linear phase: cutoff and slope in dB/octave; 0 Hz is off), `coefficients` (either kind: the filter's taps; when given, the design fields are ignored; for linear phase the default delay is floor((count - 1) / 2)), `family` (`"Butterworth"`, `"Chebyshev"`), `highOrder`, `lowOrder` (poles, 1 to 32), `rippleDb` (Chebyshev: 0.001 to 12), `shiftSamples` and `shiftTyped` (the bulk delay to back out, in whole samples, used when `shiftTyped` is true; else linear phase uses (taps - 1) / 2 and a minimum-phase filter 0). The result has the typed length in samples; a filter processSEG refuses (a cutoff not below Nyquist, a shift as long as the sweep, ...) is refused and nothing is stored. The filter is recorded in the reference's archive entry. A reference stored from a record (`store reference`) is never filtered.

`panel` defaults to 1 (the Seismic window). A panel keeps whatever is not given:
`{"kind": "display", "display": {"mode": "density"}}` changes the mode alone. `edit
traces` without `edited` edits the selected traces of the panel's file, and `on` defaults
to true.

For `display`, `fixedClip` is the fixed amplitude at full scale. Exponential gain uses
`timeGain` (`dB per second` with `dbPerS`, or `power of time` with `power`) and
holds at `untilMs`. Set `colours` to `paper`, `follow theme` or `custom`. The
`custom` colours are `background`, `line`, `positive`, `negative`, `hover` and
`selected`, each as `{r, g, b, a}`.

A survey request refused while survey work runs returns “Survey work is running: try
again when it ends”. A request sent while `import database` runs gets the same message.
During a project's opening check, the refusal says “The project's survey is being checked:
try again in a moment”. If Open, Browse or a drop needs to identify the file first,
Messages gives the reason captured at the request once it identifies a survey file.

### CMP gathers

At **change**, `cmp gather` opens an in-memory gather from the seismic files in the Files list,
as **Process > CMP gather...** does in the window.
Use the inline and crossline labels from the fold map. Both start at 1, and the grid uses the
project's fold bin sizes. For example, ask for the vertical traces of inline 12, crossline 4:

```json
{"kind":"cmp gather","cmpInline":12,"cmpCrossline":4,"cmpKind":"vertical"}
```

Leave the component fields out to gather every component. `cmpKind` accepts `hydrophone`,
`vertical`, `inline` and `crossline`. A `cmpComponent` number from 0 to 255 needs a sensor kind
or family, as for a receiver gather. `cmpFamily` names the source trace's format when it is
known. Use `cmpComponent: -1` for any component. The refusal says when a project with a survey,
survey relations, stations with coordinates or a coordinate system in length units is needed.

While the survey is loaded, or restored as the project opens, an ask is refused with “the survey
is still loading: ask for the CMP gather again when it is on the map”. While a survey already
loaded is updated or imported again, the refusal is “the survey is being imported into the
project: ask for the CMP gather again when it is done”. Send the ask again after that.

One gather is collected at a time. While a receiver gather or a CMP gather is running, a request
for either kind is refused with “a gather is already being collected”. The first job continues.
Wait for it to finish before asking again. Closing or switching the project cancels it, and it
does not block a request in the next project.

The job checks the bin, even when it can reuse the grid from a previous request. If the bin
is outside the grid, the command is accepted and Messages gives the inline and crossline
ranges once. If the survey or its bin sizes have changed by the time the answer arrives,
Messages explains why the gather did not open.

The gather uses station moves and trace rules in effect when requested. Killed traces stay in
the gather and carry the K mark. Source edits and [pick verdicts](#verdicts-on-a-gather) work as
on a receiver gather, including the check for a source that has changed on disk. Messages
identifies edits as CMP gather edits and reports how many traces with an unknown start time
are drawn from zero. The first-break fit describes the picks in the bin, which can include
several shots and receivers.

### Paths

The paths in commands are the program's, on the computer it runs on, which is not always
the agent's: a program on the desktop and an agent in a container see the same repository
under different paths (`/home/you/src/viewSEG` and `/workspaces/viewSEG`, say). So a
**relative path is read against the program's own folder**, the folder of the viewSEG it
runs (`state`'s `program.folder`; `bin/` of the repository for a build there). Name a file
by its place relative to that folder, and it is found on either side:

| The agent sees | The program sees | Give |
|---|---|---|
| `/workspaces/viewSEG/samples/land/shots.sgy` | `/home/you/src/viewSEG/samples/land/shots.sgy` | `../samples/land/shots.sgy` |

An absolute path is taken as it is. The paths `state` reports are the program's.

### Map options

Omitted fields keep their current values, including fields inside `spreadTemplate` and `fold`.

- `spreadTemplate.shape` is `lines × channels` or `box`. The line and channel counts
  (`lines` and `channels`) are bounded to 1–1,000 and 1–100,000, respectively. Box half-widths
  (`inlineHalf` and `crosslineHalf`) use the survey's units, with the default for any supplied
  value that is zero, negative or non-finite. The template is used when no relation file is loaded.
- `fold.layer` is `off`, `pre-plot`, `actual` or `difference`. Set `fold.stored` to use the
  project's stored fold. Stored with no layer named turns the recorded fold on when no fold layer
  is on. `fold.along` and `fold.across` are bin sizes in survey units from
  0.000001 to 1,000,000,000,000, with zero selecting the natural bin size. The project keeps
  the two sizes in `project.nif`.
- `fold.offsets` takes ascending offset class edges such as `"0, 1000, 2000"`. An empty string
  clears them. `fold.sectors` is 2–36 or zero for no sectors. `fold.offsetClass` and
  `fold.sector` are one-based. Zero uses all offsets or bearings. A pick past the classes or
  sectors in effect after this edit is refused, not clamped. A change of offsets or sectors
  clears a pick that no longer exists. Setting a class clears the sector, and setting a sector
  clears the class. Two picks above zero are refused. A zero beside a pick is accepted.
- `colourBy` is `off`, `faults`, `mean RMS` or `mean SNR`. `colourSide` is `receivers` or
  `sources`. The map part's `colourBy` returns the selected `kind`, `side` and `component`.
  Mean SNR pools dB over measured units for the chosen side and component.
  `colourComponent` is `all traces`, `hydrophone`, `vertical`, `inline` or `crossline`.
  `folderShots` is a boolean.

```json
{"kind":"map options","mapOptions":{"colourBy":"faults","colourSide":"sources","folderShots":false}}
```

## Picks and geometry as numbers

An agent that checks first breaks or geometry should read numbers, not wide pictures. Two
parts of `state` give a row per trace of the record a panel shows, as the program holds the
values (read only; nothing is written). They are given when named in `parts`; without `parts`
they give their summaries and no rows. `only` is refused
without `parts`, and when `picks` or `geometry` is named and the choice is not one of its own.

- `picks`: the first-break picks. The first-break overlay must be on in that panel (command
  `display`, `firstBreaks` true; then `wait`). Columns: `trace` (the survey-wide id: the file's
  `firstTrace`, which the answer's `file` gives, plus the trace's index), `position` (its place in
  the panel, null when the trace filter hides it: every trace of the record has a row, in file
  order), the source and receiver stations, `offset` (the offset the model used), `pickMs`,
  `modelMs`, `residualMs` (pick less model), `alignMs`, `editShiftMs`, `drawnPickMs`,
  `drawnModelMs`, `confidence`, `snrDb` (the trace's signal-to-noise ratio, below), `flags`,
  `why` and `marks`.
- `geometry`: `trace`, `position`, `status` (`live`, `dead`, `auxiliary`), the source and the
  receiver (line, point, index, position as the program holds it: the survey's when the file is
  joined to one, else the headers'; `positionsFrom` says which), `offset` as the headers give it,
  `offsetFromPositions` (the distance between the two positions, when both are lengths),
  `positionError` (how far the receiver's header position is from its position in force: the
  check of the map's filter "header position disagrees with the survey". `positionCheck.done` is
  true only while that filter is on, and then only once the check has run for the record: what it
  shows is what the filter computed, including today's station moves. With the filter off, `done`
  is false and `positionError` is null) and `exceedsTolerance`. The
  offset's unit is the file's, or the survey's when a join replaced the offsets.

Both tables also work on receiver and CMP gathers (the overlay on, as for any record). Every
row gives the trace's `sourceFile` (the shot file's path as the program holds it,
so two files of one name in different folders differ), `sourceTrace` (its 0-based index in that
file; the shot files are not open, so it is not a survey-wide id) and `shotTime` (UTC seconds of the record's time zero, from the headers: where they time the first sample instead, less its delay; in a continuous SEG-D receiver gather the trace's own start when available, otherwise the record's time, null if neither is known; any file's rows have this column),
beside `srcLine` and `srcPoint`, the shot's source station, so a flagged row reads "this
receiver is bad on shot A". The answer's `file` has `receiverGather` true for a receiver gather
or `cmpGather` true for a CMP gather. The traces are picked as one record by offset, with shot
statics still in the samples. In `geometry`, the receiver position is shared across the rows
of a receiver gather. A CMP gather reports both positions for each row. `positionsFrom` names
the shot files as the origin of the positions, including positions brought in by the survey
join. The position check of the map's filter does not run on a gather. `positionError` is null
and `positionCheck` gives the reason. A correlated view gives picks on its listen-time samples,
and the position check's `positionError` is the raw file's.

Each trace's `marks` cell is an array of stored first-break judgments and overrides from
the project's records database. It has at most one object per `source` (`user` or `agent`).
A `user` mark with a `pickMs` is a hand pick from the Seismic plot. Only the user can make,
move or remove it. The user's time stays current when picker settings or the model change.
An agent's verdict on the same trace still judges the program's pick.
Each object gives `verdict`, the override `pickMs`, `reason`, `judgedPickMs`, `judgedModelMs`,
`residualMs`, `madeAt` (Unix nanoseconds) and `stale`. Times in ms are in file time, and
missing numbers are null. The ordinary pick columns continue to show the program's live
picks. `stale` is null for a current mark. On a record, it says “the pick settings or killed
traces changed” when the stored and current picker inputs differ. It says “the live pick
changed” when the inputs match and the pick differs from the judged pick. The mark stays
stored with its original evidence.

At table level, `marks.state` is `ready` when a completed read is shown, `reading` while the
first read is due or in flight, or `whyNot` with the reason in `marks.whyNot`. A refresh of
the same content keeps the last completed read visible until the refresh answers. After a
kept verdict's write, `marks.state` is `reading` until that answer, so call `picks` again
for a table that holds the verdict. Meanwhile a record keeps its rows; a gather's rows from
that source have `marks: null`. If the marks are unchanged, the rows and revision stay the
same. An empty cell in a ready table means the read found no marks for that trace. Only
confirmed content is read, so a changed file has no marks from the previous content. Receiver
and CMP gathers read stored marks from their source files.

#### Verdicts on a gather

For `pick verdict`, send the gather row's `trace`. The program takes its numbers from the
gather and keeps the mark on the trace identified by `sourceFile` and `sourceTrace`.
A verdict on that shot record replaces the gather verdict and vice versa. The answer and
`wait` name both traces, for example `trace 82 (trace 5 of shot.sgy)`. The answer's
`replaced` field needs a current read of that source content.

The gather's `picks` table places each source mark on its gather row. A basis mismatch
says the mark was judged with other pick settings or on another view of the trace.
`only: "marked"` includes those marks when paging. While a source's first read is due,
`marks.state` is `reading` and other sources' completed marks remain visible. A source
whose marks are still being read or unavailable has `marks: null` on its rows. The table
notes name up to five unavailable sources and count the rest. The note explains why
each named source is unavailable. It says when an open source has no content yet
or is still being identified, and gives the advice to open a closed source whose
content is unknown or unconfirmed. It includes read failures and says `gather again`
if a file has changed since the gather. With picks shown, the plot's first-break key
draws that warning in the theme's warning colour.
When a source's marks become available, the table's `revision` changes, even if the read
found no marks.

An open source must match what the gather read. Otherwise, gather again. For a source
that is closed, the program uses the content known from gather edits or the gather's
own confirmed lookup. If a newer gather read different content, gather again. When
the source is unknown to this gather, open it with `open file`, call `wait` and send the
verdict again. The command never rereads or changes the source file.

Give an override (`pickMs`) in file time, from the first through the last sample of
the source trace. The gather can shift a trace onto its time axis and pad it with
zeros. A time in that padding is refused with the source trace's time range.

**Time base.** `pickMs`, `modelMs` and `residualMs` are the record's file time. `alignMs` moves a
trace's times onto the displayed plot's time axis, including when a filter changes the first
visible seismic trace. `drawnPickMs` adds that alignment and `editShiftMs` to the pick.
`drawnModelMs` adds the alignment to the model. Both are plot time, the time of what
`screenshot` shows and its `strip` is in.

**Flags** (`picks`): `killed`, `offModel`, `farOff`, `offNeighbours`, `noBreak`, `beyondRange`
and `faint` (a pick not compared with the model; only on a trace that has a pick). The picker
leaves out a killed trace, one whose sample interval is not the record's and one whose samples
could not be read: the job records which, and `why` says it (the summary's `skipped` counts
them as `killed`, `otherInterval`, `unreadable` and `otherUnit`: a receiver gather's trace whose
offset is in another unit than the gather's and could not be converted). A trace left out has no pick; every other
trace is `picked` or, when the picker looked and found no break, `unpicked`, so `picked +
unpicked + skippedTotal` is `traces`. An auxiliary trace is picked like any other. `only`
`skipped` gives the traces left out.

A pick with an earlier onset takes the one of its two times that the record's line supports:
`pickMs` is that time, and `why` gives the other, "moved from 482.0 ms by the record's line" or
"kept by the record's line over an earlier onset at 380.0 ms". When the line does not settle it,
the pick has confidence 0 and the `faint` flag, and `why` gives "cannot judge: earlier onset at
412.0 ms". That row keeps `pickMs` and `modelMs` and has a null `residualMs`. The times in `why`
are file time.

**Summary** (`picks`): the program's own counts under the program's names, those of `panels`'
`firstBreaks`: `comparableTraces`, `noBreakFoundTraces`, `beyondRangeTraces`,
`farOffModelTraces`, `offModelTraces` (which does not include the far-off ones: `only` `offModel`
gives both, `offModelRows` in all), `offNeighbourTraces`, `flaggedTraces` (each flagged trace
once: do not add the others to it), `limitMs`, `sigmaMs`, `neighbourLimitMs` and
`medianPickMinusModelMs` (the median of the comparable traces' residuals). Apart from them,
`residualMedianAllMs` and `residualSpreadAllMs` cover traces with both a pick and a model
time and without an earlier onset in doubt (1.4826 times the median absolute deviation).
`picksGuided` and `guideNote` say, as `panels` does, when the picks shown were guided by another
model (while the displayed model's picks are made, or when they could not be made). These
residuals use picks made with the panel's current component selection. The table is
unavailable while the first picks for that selection are being made.

**Signal-to-noise** (`picks`): `snrDb` is each trace's ratio in dB, as the overlay's readout gives
it ([plot window](plot-window.md#first-break-overlay)): (signal + noise) / noise, the mean power of
the 500 ms after the record's default first-break model time over that of up to 500 ms before it.
The gap between the windows is the model's guide window (`snrGapMs` in the summary). The
default fit uses smoothed picks when available, whatever pick display is selected. Each window's
mean is removed. Noise alone reads about 0 dB. Measured values have no dB floor. An unrotated
node with named axes needs one live geophone on each of its three axes. A node of three unnamed
components can also be measured when the record has three component ordinals and the station
has exactly one live trace of each (SEG-Y trace code 1, ordinals 1 to 3, sensor type 0). The three
components share the ratio of their summed powers when both totals are positive. A trace without
a value has `null`. Its `why` gives "no SNR: " followed by the reason, such as killed, dead in the
headers, no first-break model
time, no room before (or after) the first break, constant samples before the first break,
constant samples after the first break, or samples that are not numbers. Node reasons include
"another component of its node is not measured", "its node is not three components, one on each
axis", "its node's components name no axis" (an unnamed node without the required three distinct
live components or three record ordinals), and "an unrotated geophone whose node's station is not
known". The summary's `snrMedianDb` is the median of the traces that have a value
(`snrMeasuredTraces` of `traces`), and `snrMeaning` says what the number is. No limit applies.
Nothing is flagged for it.

The summary of `geometry` has the counts by status, of positions and offsets,
`positionsJudged` (the program's count of traces whose header position was compared),
`positionErrors` (rows that have a `positionError`), `positionDisagrees` and the median and
largest error.

`state`'s `map` part has a `geometry` of its own: what the position check found on the record
shown, without rows. It is there while a map filter is on and the program has checked that
record's geometry. `positionNotJudged` is "" when the check judged, else why it did not (the
filter "header position disagrees with the survey" is off, no survey, ...). `words` are the
window's lines under that filter and `positionTolerance` is in the survey's unit. Only when the
check judged are there counts: `positionDisagrees` (traces whose receiver is off),
`receiversOff` and `sourcesOff` (distinct stations off), `notInSurvey` (traces whose station the
survey lacks), `movedToAgree` (stations moved to agree with the headers), `sharedShiftStations`
(stations that share one shift from the survey, 0 for none) and `furtherOff` (with such a
shift, the stations off by more than it). Without them the check says nothing about the record:
do not read it as no disagreement.

Both answer `{available, file, record, columns, rows, summary, revision, total, offset,
limit, returned, next, hardCap, unit, nulls, notes}`. `rows` are arrays in the order of `columns`. A
number the program does not have is `null`, never 0, and the row's `why` says which are missing
and why (`nulls` says what each column's `null` means). Numbers are not rounded. A page is `rows`
rows (200; at most 2000, the `hardCap`) from `offset` of the `total` rows `only` keeps (`picks`:
`all`, `picked`, `unpicked`, `skipped`, `offModel`, `offNeighbours`, `flagged`, `marked`;
`geometry`:
`all`, `disagree`, `noPosition`, `notJudged`); `next` is the offset of the next page, `null` when
none follows. `revision` changes when any value of the table does (a model, an edit, a record,
new picks or stored marks): compare it between pages to know they are of one table. `marked`
keeps rows with at least one stored mark, including stale ones. With no row to give the
answer says why in `why` (`available` false): no record shown, the overlay off, the first
breaks being made or failed, no model for a judgement, a position check that did not run, a job
that has the file to itself (a join changes its keys on a job: call `wait`). Trace ids are the
shown file's own: a derived file (a receiver gather, a CMP gather, or a correlated view) has
ids of its own, and
`file` says so. A 10 000-trace record is answered on the UI thread in about 10 ms with a page of 200 rows and 20 ms with 2000.

Check the picks of this record (the numbers below are illustrative, not real output):

```json
{"name": "state", "arguments": {"parts": ["picks"], "rows": 1}}
```

reads `summary` (say 47 of 48 traces picked, 2 off the model), then

```json
{"name": "state", "arguments": {"parts": ["picks"], "only": "offModel", "rows": 50}}
```

pages the off-model rows (`columns` then `rows`; a row such as `[1020, 20, null, null, null, null,
null, null, null, 1100.0, 98.5, 61.0, 37.5, 0.0, 0.0, 98.5, 61.0, 0.92, ["offModel"], null, []]`
is a trace whose pick
is 37.5 ms later than the model), and

```json
{"name": "screenshot", "arguments": {"strip": {"traces": [1015, 1025], "windowMs": 60},
  "maxSize": 600}}
```

returns the Seismic plot's own picture (as `plot` takes it, not a part of the window, so another
window over the plot changes nothing) cut to the strip around the program's picks, with the
picks' and the model's bars painted on it in the overlay's colours. Only the program's picks
set the strip's bounds: the earliest pick less `windowMs` to the latest plus `windowMs`
(plot time), over the traces `traces` names (survey-wide ids; every trace with a program pick
when omitted). With **Show weak picks** off, a weak program pick counts for comparison on
a live trace with a hand pick. Under a sort or a filter the strip holds the plot's positions
from the first to the last of them, so it may hold other traces between: its
text names the trace ids it holds. The plot's view decides what is in it: the part of the strip
the plot shows (change the view with command `view`), and a strip outside the view is refused
with a sentence. The bars are painted at the overlay's size for the display's scale and in its
colours (a flagged trace's link and a weak pick lighter), and the record's or receiver gather's
stored marks (including hand picks) in their own colour,
dimmed when stale as on the plot. The strip shows the overlay's lines where traces are
closer than three pixels; a hand pick keeps
[its bar, and its dot where it has one](plot-window.md#pick-first-breaks-by-hand).
The Aux window draws no overlay, so its strip is refused
(receiver gathers and correlated views both support the strip).
If the plot's image is not the size of the view it was drawn for, or a sort is on its way and
the image is still in the old order, the strip
is refused too, and asks to be tried again. Geometry the same way:

```json
{"name": "state", "arguments": {"parts": ["geometry"], "only": "disagree", "rows": 50}}
```

## Flagged stations from Import survey

At **look** level, `state` returns the flagged stations from the latest Import survey
report, a page at a time. The table stays available when another seismic file is automatically
matched to the project survey.

```json
{"name": "state", "arguments": {"parts": ["flaggedStations"]}}
```

Each entry in `rows` gives the survey file's imported `path` and the report's station line
as `words`. Rows follow the report's displayed order. The text includes the line/point,
the outcome (`ballpark` or `failed`), and X and Y as read from the survey file.

The reply is `{files, rows, revision, notes, total, offset, limit, returned, next, hardCap}`.
`total` counts all flagged station rows, and `files` gives each survey file's `path` and its
number of `rows`. A page is `rows` rows (200; at most 2000, the `hardCap`) from `offset`;
`next` is the offset of the next page, `null` when none follows. `revision` changes with each
new report: compare it between pages to know they are of one table.

With no import yet or no flagged station rows, `total` is 0, `rows` is empty and `notes` says
so. A state request for all parts gives `total`, `files` and `revision` with no rows.

## Running the folder reports

An agent at **change** runs a folder report with the same job the window's Run button
starts: `run missing traces` and `run trace quality` run the folder, subfolders and untold
choice the window keeps (set them first with `report options`), and `run vibrator qc` lists
`vibFolder` (its subfolders with `vibSubfolders`) and judges every listed signature file there
with the project's vibrator QC configuration; recursive listings stop at 20,000 files. The
answer names the `job`; the window then shows the listing followed by judging. The Vibrator QC
window follows its run until the user picks a
folder or files there: the pick is kept. The user can replace the folder or files during
listing, which asks the old listing to stop. During judging, the window shows Cancel and keeps
tick edits for the next Run. The report refuses a second run while it lists or judges.
Running writes no file. The user saves the report with an export control.

`state`'s `missing.run`, `quality.run` and `vibratorQc` say where the latest run is: `state`
(`none`, `listing` (Vibrator QC), `running`, `done`, `cancelled`, `failed` with `why`), `job`
(and `listJob` for Vibrator QC), `folder` and `subfolders`. The id `run vibrator qc` answers
is that listing. Use `listJob` with `cancel job` to ask that run to stop during listing or
judging. For a run started with the window's Run button, use its `job` to ask judging to stop.
When a Trace quality job reports `done` in `jobs` and `quality.run`, its completion line is
available in `messages` in the same state read.
When a run is done, the parts give the table, a row per station
(Missing traces: the side the window shows; Trace quality: every station of the
side with more traces, named by `side`, not the window's "With a problem" filter)
or per file (Vibrator QC, with the same setup directions as the window and CSV, and its
`measures` under the names of the window's columns, such as `Average force (% of target)`), with a
`summary` and the `columns`
as keys, paged as the other tables are (`rows`, `offset`; `total`, `next`); the rows are
given only when the part is named. When the folder mixes shot and receiver gathers,
`quality.run` gives the window's note (`note`) and no rows. It also gives `taken`,
`notChecked` and `unread` as the window's sentences, and `unreadFiles` (`path` and `why`)
for each file or trace the window's Unread list names.
`missing.run` gives `notChecked` when stacked files were left out: how many and why.

In `quality.run`, the station columns `snrTested` and `lowSnr` count traces with a measured
SNR tested against the project's minimum and those strictly below it. Both are null when
none were tested. The `summary` gives the same counts for the whole side, `minSnrDb` as
applied at submission (null when unset) and `snrNote` with the result or why it is absent.
`summary.noisyNote` gives the same explanation as the window and CSV: the scan's limit, the
noisy, tested and total counts, and the traces left out near the source ("near the receiver"
in a receiver gather; with the area setting, "area set automatically" for Automatic), outside
the template, at no station, killed, and the rest as "not judged". It is "" when the scan read no seismic trace. `side` is the side with more
traces, those left out counted too.
When the folder and other scan inputs match but the minimum differs, `note` says
"Minimum SNR changed. Run again." and the run has an empty `rows` array and no `summary`.
Setting the minimum back to the scan's serves the same results again. When the other scan
inputs differ, `note` says "Folder scan inputs changed. Press Run." and the rows and summary
are withheld. Dropping temporary station moves by lowering agent access changes the scan
inputs.

When a `.vib` opens without computed ground force, its Vibrator QC row names the unavailable
weight. The Vibrator window's entry in `plots` gives the same sentence in `problem` and
omits `judged`, `verdict` and `qcLimits` for either accelerometer set.

```json
{"kind": "report options", "reportWindow": "missing", "reportOptions": {"folder": "/data/day3"}}
{"kind": "run missing traces"}
{"parts": ["missing"], "rows": 200}
```

## Trace rules and station moves

The `trace rule` command still requires **keep**. The user can undo or redo its edits
through the shared rule history. The Trace rules window names the next one, with "agent:"
when an agent made it. Group changes, Undo rules and Redo rules are reserved
for the user in the Trace rules window.

At **look** level, `state` returns the project's trace rules and station moves in effect, a
page at a time; with no project open, those made in this run. They are read here, not in the
`project` part.

```json
{"name": "state", "arguments": {"parts": ["stationMoves"], "rows": 500, "offset": 0}}
```

- `traceRules`: a row for each rule, with its station (`line`, `point`, `index`, `station`),
  `component`, `kind`, `on`, `always`, `from` (UTC POSIX seconds, null for an all-records
  rule) and the words the Trace rules window shows (`rule`, `applies`).
- `stationMoves`: a row for each move, with its receiver station (`line`, `point`, `index`,
  `station`), `from` (UTC POSIX seconds, null for a move of every trace) and `applies` (the
  same in words), the position the station is moved to (`x`, `y` and `elev`, null when not
  given, in `unit`, empty when the survey's unit is not a length) and `note`. A move does not
  hold the position the station had before.

Each reply is `{kept, rows, notes, total, offset, limit, returned, next, hardCap}`, paged as
`flaggedStations` is, in station order. `kept` is `"kept"` (the project keeps the list),
`"not kept"` (its last write failed) or `"session only"` (no project is open, or a change below the **keep** level is in the list), and `notes` says
why. While a project is still opening, `notes` says its lists are being read. A state request
for all parts gives `kept`, `total` and `notes` with no rows. A writable project whose id field
is present but cannot be read has `kept` set to `"session only"`; `notes` says the project's
id cannot be read.

## Stored job counts

`clear job counts` is refused before the user is asked with no project, while counts are being written, or for a `jobKind` that is neither `shot` nor
`receiver`. Its question names the project and, with `jobSetKind`, the new kind. `job switches`
chooses append or overwrite for the adds to come, and the question of `add job counts` names
the switch of each side as the add will use it: a side chosen by its word ("Sources:
append."), any other by what the gathers of the add's files give it ("Receivers: append with
shot gathers, overwrite with receiver gathers."). A `qc limits` that changed the project's own limits (set, or given back)
replies with `sentence`: "Changing a limit leaves stored job counts and earlier reports as
they were." A refusal and a command that changed nothing have none.
Set the project's minimum SNR with `qcSetSnr: true` and a finite `qcMinSnrDb` in dB.
Use `qcClearSnr: true` to clear it.

With a minimum SNR set, include `"low SNR"` in `map filters` to mark traces in the record
shown whose measured SNR is below that limit. The result has the same count and trace IDs
as `state`'s `map.filters`. Without a minimum, `mapOptions` gives the reason the filter is
unavailable. An enabled filter reports that reason as `not checked`. With a minimum
set, an enabled filter also reports `not checked` if the record has no SNR measurements.

At **look** level, the `jobCounts` part reads a page of the project's stored job counts from
its records database: the receiver stations or the shots with the figures the Missing traces
and Trace quality reports read (planned, expected, loaded and missing; traces, unusable, the
seven fault counts, and the RMS sum, count and mean, with the stored field errors).
Rows include `snrSum`, `snrCount`, `snrMean`, `errorSnrSum` and `errorSnrCount`. The Trace quality
Database tab uses those five fields to calculate the mean error as
`(sum error + |mean| × count error) / count`. The columns follow the order of the
reports' CSV. The database's own thread reads the page. The first call says `pending`.
Ask again with the same `jobCounts` to get the page. Each later call with the same
question gives the page read last, with its `revision`, and has it read again.
An answer is at most one call behind. After the counts change, the next call
still gives the older `revision` and the one after it gives the newer one.
Named in `parts`, it gives that page. A state request for all parts gives the
summary of every receiver row and no rows (`notes` says so), in the same way: the summary
read last, with its `revision`, at most one call behind; the first call after a project
opens says `pending`. Each question keeps its own answer: the all-parts summary and a named
page, or two named questions (as two connected agents would ask them), do not cancel each
other. It never opens a seismic file.

```json
{"name": "state", "arguments": {"parts": ["jobCounts"],
  "jobCounts": {"side": "sources", "rows": "all", "sort": "missing", "limit": 100}}}
```

`jobCounts` takes `side` (`receivers`, the default, or `sources`), `rows` (`missing`, the
default: a positive missing count only; or `all`), `sort` (`station`, the default: receivers
by line and point, shots by time; or `missing`, `faults`, `unusable`: the most first; ties go
by row id), `component` (`all`, or `hydrophone`, `vertical`, `inline`, `crossline` for that
group's quality figures), `limit` (200, at most 2000) and `after` (the `next` of the page
before; it binds that page's side, rows, sort, component and revision, and one made under
another question is refused). The answer's `state` is `pending`, `page`, `empty` ("No job
counts yet": nothing was added, or the counts were cleared), `stale` (the counts changed
since the `after` page: read again from the first page), `unavailable` (no project is open:
job counts belong to a project) or `failed`, with `why`. A `page` has its `revision`, `columns`, `table`, `returned`,
`next` (null on the last page) and, on the first page, `summary` of the valid shots only
(an invalid shot is left out of every figure): the rows, the expected, loaded and missing
counts of those with both measured, `missingPercent` of those (null with none), the traces,
unusable and fault totals, the RMS sum, count and mean, and the SNR sum, count and
mean (each mean null at a zero count). The summary pools SNR only from rows
with a positive `snrCount`. Each row keeps its stored balances and has a null
`snrMean` if its count is absent, zero or negative. To pool SNR by source station
using `rows` `all`, use valid shots with a positive `snrCount`. Add their sums,
counts and errors, then divide the pooled sum by the pooled count. A missing
value is `null`: unmeasured, never 0. A call that names no parts gives that summary
for every receiver row, as last read with its `revision`, and `notes` instead of rows.

## Command kinds and levels

Every command kind has a class, the level an agent needs to give it. There are four levels,
each including the ones below it: **look** (read only), **change** (change what is shown, for
the session), **keep** (change what a save keeps) and **write** (write a file you can see).
A kind that only you do in a window has the class **never**. The default level is **keep**.

You set the level in **Settings > Agent**, four choices:

- **Look**: Read what is shown; change nothing.
- **Change**: Change what is shown, for this session; nothing is kept.
- **Keep**: Also change what the project and the settings keep, and keep trace edits and Treat as with the file. (the default)
- **Write**: Also request supported file writes outside the project.

The status line shows **Agent: <level>** while agent control is on; click it to open the
setting. `--mcp-level=look|change|keep|write` starts one run at that level without saving it
(Settings > Agent then says the run was started at another level than the saved one).

The door admits by the level this run is at. A command above that level is refused, and the
agent is told, for a kind that needs a higher level:

> "project folder" needs keep; this run is at change. The user raises it in Settings > Agent.

(with the kind's name, the level it needs and this run's level). A change that holds for this
run only, because the level is below what it would keep, is answered with `"kept": false`.
At keep an agent may change what the project keeps, its stored survey, its stored
shot table, its stored references, its stored job counts and a backup of its records database included
(importing a shot log, updating the survey, clearing either, storing, generating, renaming or
deleting a reference, storing a reference from a record, adding or clearing the job counts, and
backing up the records database into the project folder).
Supported writes outside the project require write and your approval. With no project open,
importing a shot log, importing the survey again, updating the survey and every reference change
(storing, generating, storing from a record, renaming or deleting) also require write and
approval: the door raises them to write (`RaisedWithoutProject`). A run grant supplies
approval for the same kind of write into the same folder.
When approval is needed, the command replies with
`{"status":"asked","ask":"<id>","words":...}` and waits for your answer.

You answer in the **Messages** window, which comes forward when an ask arrives (it does not
take the keyboard from a text box you are typing in). One banner over the list says what the
agent wants to write and into which folder, for example: *An agent wants to write: "export
messages", into /data/out.* With more than one waiting it shows the oldest, with "1 of N" (at
most 16 asks wait; the same command asked again stays one ask; past 16 the agent is told "Too
many asks are open (16). Answer one, or wait until one is refused."), and the next when you
have answered. A write that waits is refused, and the agent told, when the project changes.
Nothing else is blocked meanwhile, and the status line's chip says **Agent: write - 1 ask**.
Three buttons:

- **Allow once**: the write is done now, this once.
- **Allow for this run**: this write is done, and so is the same kind of write into the same
  folder, until the project changes or the program closes. A change of level does not drop it.
- **Refuse**: it is not done. The agent is told. The same write asks again.

If it is still unanswered after ten minutes it is refused, and a later read of the messages
says `The user refused: no answer in ten minutes: ...`. That refusal is not remembered: the
same write asks again.
Call `wait` (it is not idle while an ask is open; its reason names the ask), then read the
messages. `state` with `parts: ["agent"]` lists each open ask. Below write the level sentence
refuses write-class commands and no ask is opened. The command list separately names
kinds refused at every level, including resetting the settings and loading a layout.
A project's data folder, coordinate system and vibrator profile, and the other
kinds of class keep, follow the level.
An `export SPS` that starts is answered when its job ends, and the last of the answer's
`messages` says how it ended. A destination that already holds a file or a folder is not
replaced: the answer is an error, `ignored` is true and the message is
`The SPS export failed: <path> already exists.` An export that outlasts the call is answered
`viewSEG did not answer in time`; call `wait`, then read the messages, as after an allowed ask.
The `remove job` command cancels and removes waiting project opens and grid counts.
All other jobs can be removed once they finish. This limit applies with either value of
`queuedOnly`. Use `queuedOnly: true` to keep the row if a job shown as waiting has already
finished. The `cancel job` command takes the job ID.

The table says, for each kind, its class and whether it is offered today.

<!-- command-table:begin (generated by `nim agentpage`; do not edit) -->

| Kind | Class | Offered today |
|---|---|---|
| `open` | change | yes |
| `browse` | change | yes |
| `show file` | change | yes |
| `show trace` | change | yes |
| `close` | change | yes |
| `cancel job` | change | yes |
| `reorder job` | change | yes |
| `remove job` | change | yes |
| `go to gather` | change | yes |
| `view` | change | yes |
| `display` | change | yes |
| `display header` | change | yes |
| `sort` | change | yes |
| `trace filter` | change | yes |
| `processing` | change | yes |
| `reverse all` | change | yes |
| `back` | change | yes |
| `settings` | never | no |
| `export settings` | write | no |
| `import settings` | never | no |
| `reset settings` | never | no |
| `remember place` | never | no |
| `window layout` | never | no |
| `save layout` | never | no |
| `load layout` | never | no |
| `export layout` | write | no |
| `import layout` | never | no |
| `export messages` | write | no |
| `edit traces` | change | yes |
| `own filter` | change | yes |
| `time shift` | change | yes |
| `undo edit` | change | yes |
| `redo edit` | change | yes |
| `clear edits` | change | yes |
| `export edits` | never | no |
| `import edits` | never | no |
| `list file memory` | look | yes |
| `forget files` | never | no |
| `look at records database` | look | yes |
| `remove old records` | never | no |
| `hover` | look | yes |
| `select` | change | yes |
| `clear selection` | change | yes |
| `load survey` | change | yes |
| `unload survey` | change | yes |
| `map view` | change | yes |
| `map back` | change | yes |
| `map filters` | keep | yes |
| `follow latest` | keep | yes |
| `map options` | keep | yes |
| `noise options` | keep | yes |
| `headers options` | keep | yes |
| `shot log options` | keep | yes |
| `component colours` | keep | yes |
| `map layer` | change | yes |
| `select points` | change | yes |
| `hover points` | look | yes |
| `show points' record` | change | yes |
| `select shot log rows` | change | yes |
| `join geometry` | change | yes |
| `select unmatched` | change | yes |
| `edit survey reading` | never | no |
| `read survey units` | look | yes |
| `choose unit` | change | yes |
| `choose crs` | change | yes |
| `retry` | change | yes |
| `stop reading` | change | yes |
| `prepare` | change | yes |
| `open pair` | change | yes |
| `headers shown` | look | yes |
| `open spectrum` | change | yes |
| `spectrum display` | change | yes |
| `close spectrum` | change | yes |
| `spectrum panel` | change | yes |
| `aux window` | change | yes |
| `spectrum cursor` | look | yes |
| `step trace` | change | yes |
| `open plot` | change | yes |
| `plot display` | change | yes |
| `plot cursor` | look | yes |
| `close plot` | change | yes |
| `display preset` | change | yes |
| `name pattern` | keep | yes |
| `output text` | keep | yes |
| `output binary` | keep | yes |
| `theme` | change | yes |
| `size` | change | yes |
| `idle draw` | change | yes |
| `new project` | write | no |
| `open project` | keep | yes |
| `close project` | keep | yes |
| `backup database` | keep | yes |
| `import database` | keep | yes |
| `project folder` | keep | yes |
| `project crs` | keep | yes |
| `clear survey` | change | yes |
| `update survey` | keep | yes |
| `import survey again` | keep | yes |
| `reopen` | change | yes |
| `vendor map` | change | yes |
| `reload vendor maps` | change | yes |
| `list references` | look | yes |
| `store reference` | keep | yes |
| `generate reference` | keep | yes |
| `reference from record` | keep | yes |
| `reference from record preview` | change | yes |
| `select reference` | change | yes |
| `delete reference` | keep | yes |
| `rename reference` | keep | yes |
| `view reference` | change | yes |
| `close reference view` | change | yes |
| `set compare` | change | yes |
| `clear compare` | change | yes |
| `swap compare` | change | yes |
| `compare display` | change | yes |
| `compare window` | change | yes |
| `correlate` | change | yes |
| `treat as` | change | yes |
| `file aux mark` | change | yes |
| `project aux mark` | keep | yes |
| `subfolders` | change | yes |
| `report options` | keep | yes |
| `vibrator profile` | keep | yes |
| `qc limits` | keep | yes |
| `vibrator weights` | keep | yes |
| `station move` | keep | yes |
| `trace rule` | keep | yes |
| `trace rules action` | never | no |
| `sensor` | keep | yes |
| `own position` | look | yes |
| `pick verdict` | keep | yes |
| `hand pick` | never | no |
| `receiver gather` | change | yes |
| `cmp gather` | change | yes |
| `import shot log` | keep | yes |
| `answer shot import` | never | no |
| `clear shot log` | keep | yes |
| `edit shot log cell` | keep | yes |
| `undo shot log edit` | keep | yes |
| `shot log layout` | keep | yes |
| `redo shot log edit` | keep | yes |
| `add leap second` | never | no |
| `remove leap second` | never | no |
| `reload leap seconds` | never | no |
| `reset leap seconds` | never | no |
| `slice by shot log` | write | no |
| `export SPS` | write | no |
| `underlay` | change | yes |
| `window settings` | keep | yes |
| `add job counts` | keep | yes |
| `clear job counts` | keep | yes |
| `job switches` | keep | yes |
| `agent level` | never | no |
| `run missing traces` | change | yes |
| `run trace quality` | change | yes |
| `run vibrator qc` | change | yes |

<!-- command-table:end -->

## What an agent can see and change

Turn agent control on for agents you would let do what you can do in the windows:

- **It reads what you can read.** It can list any folder and open any seismic or survey
  file your user can read, as File > Open can, and read their trace headers. `state`
  gives the paths of what is listed and open, the program's folder and working folder
  (your user name is often in them) and the newest messages; `screenshot` gives pictures
  of viewSEG's own window, nothing else on your screen.
- **It can keep window options.** At keep or write, `map filters` updates the enabled filters,
  `map options` changes the template, fold, station colouring and folder shots, and
  `follow latest` sets Follow the latest file. `report options` changes the folder,
  subfolders tick and untold choice in Missing traces or Trace quality. `noise options`
  sets the global noise exclusion area, `headers options` changes tabs, ticks and columns,
  `shot log options` sets Follow the plot in the Shot log window, and `component colours` sets
  the four component colours. Map bin sizes are saved in `project.nif`. The other changes
  are saved in `settings.nif`.
- **The map reports the global noise options.** `state` lists their values in `map.noiseOptions`
  and explains the controls in `map.options`, even with no record shown. When no record is
  shown, the map and the agent's reply say the enabled record filters are "not checked".
  A project's noise
  overrides continue to take precedence field by field. When the effective noise options change,
  the map refreshes its record QC and Trace quality refreshes its File results and clears stale
  Folder results. Use Run in the Folder tab to scan again.
- **It changes the plot as you would, for this session only.** What it does shows and
  acts exactly as if you had done it: the display, gain, filters, display header, sort and display presets
  it sets are what a new plot starts with until you quit, the theme it picks is the program's
  until then, and the files and folders it opens are
   in File > Open recent until then. Plot defaults and recent files and folders stay
   as last saved by the user. A Files window sort, filter,
   controller or vibrator, a Records or Trace rules window sort, an Output window write choice, a Slice dialog choice, or a map layer's size scale or show tick, an agent sets is kept in `layout.nif` when agent control is at
   keep or write (an Output window, Slice dialog or map layer choice only with a project open); at look or change it lasts the session only. The windows' arrangement is never an agent's to change.
   What you change by hand is saved as always, also while an agent is connected, and
   only your change: if an
  agent set the gain and you then pick another display mode, the mode is saved and the
  gain stays as you last set it. Plot filter edits save only the changed group in
  `project.nif`. Agent filter commands last for the session at every level, as does the
  spectrum's Aux button. Raw affects the current layer. Saved settings, project filters and
  layouts are restored when viewSEG starts again. A settings export includes the map filters,
  the Map options held in program settings, Follow the latest file, report options, noise options,
  Headers options, shot log options and component colours kept by an agent. Messages and the
  session log still list every command an agent gave. Opening a file writes its index
  cache, as when you open it. Display numbers are brought within the controls' ranges.
- **Its trace edits go by its level.** What an agent kills, reverses (one trace or all of
  them), excludes, filters, shifts, marks as an auxiliary trace, undoes, redoes or clears, on a
  file or on a receiver gather, is at **keep** and **write** remembered with the file as your own
  edit is, and your Edit > Undo takes it back. At **change** it is shown as if you had done it,
  but is for this session only: no entry of File memory is made, changed or removed, and the
  next time the file is opened it shows the edits as last remembered. Your own Undo or Redo of
  such a step is yours, and what it then shows is remembered for the traces it touches. So is
  your own edit of a trace the agent changed: a selection you kill that holds a trace the agent
  killed is remembered whole, and your "Clear all edits" clears what is remembered too, also
  what the agent's undo hid from the plot. The plot's row of edits marks them: **K\*** for an
  edit shown for the session only, **(K)** for a remembered one an agent's undo hid.
- **Its Treat as goes by its level too.** What an agent sets a file to be treated as is at
  **keep** and **write** remembered with the file as your own choice is, and replaces it. At
  **change** it is for this session only, and your remembered choice stays.

## What an agent cannot do

- **Write a file outside the project without approval.** Exporting messages
  and creating a project need write and your approval. A run grant supplies approval for the
  same kind of write into the same folder. At keep and above, an agent can write to
  the project's survey, shot table and reference archive without asking.
  You answer in the Messages window; an unanswered ask is refused after
  ten minutes. Saving or importing a layout, resetting the settings (which keeps a backup)
  and removing entries of File memory stay refused at every level.
  So does confirming `add job counts` or `clear job counts` for itself: an overwrite and a clear
  are asked of you first, and the agent's own `jobConfirmed` is ignored.
  Only the user edits an Import survey row (`edit survey reading`).
  Only the user answers a shot-log import question (`answer shot import`). An agent's
  `import shot log` may give its own answer instead, `logAnswer`: `"remove"` (the shots of
  the project's shot table the file lacks go, with their results) or `"keep"`; `"cancel"` is
  refused. That answer is taken when the question would be asked, and Messages says how many
  shots it removed or kept, then how many are new, in the table and removed. Without
  `logAnswer`, when the file lacks shots the table holds, the import waits for your Remove,
  Keep or Cancel in the program; Messages says how many shots it asks about and, once
  answered, the same counts (`wait` does not wait for the answer).
  See the `import shot log` command's `logShowMap` description for column map review.
  [`shotColumnsOptions`](#what-the-parts-hold) gives the staged map and how to apply or
  cancel it.
  An `edit shot log cell` of a GPSTB or Time (UTC) column is ignored, as in the grid: the
  time is the shot's key, corrected in the log file and imported again.
   The shot log lives in the project's database only. Clear shot log empties the
   project's table. With a session-only table (a project whose database cannot be opened)
   it clears this run's table and the project's stored shot log is not changed. An import
   into a project whose database cannot be opened keeps the file for this run only. A user can no longer switch or remove
  logs by name, keep the file's original row order, re-map a stored log offline, or restore
  a cell to the archived file's value. Importing again overwrites edits in the columns the
  file supplies.
  Killing and reversing traces never changes the file: the edits are kept beside it,
  as when you make them. A loaded file is never changed. A change of what a save keeps
  follows the level this run is at.
- **Change the rest of your preferences** or the windows' arrangement: the settings as a
  whole (units, readout fields, calibration), importing settings, loading a layout,
  and what the Window and View menus do (resetting the windows, bringing them onto a screen,
  showing and hiding them). Those are not commands at all: the windows are arranged by the
  window itself, which saves what it arranges as yours, so they stay with you. The Files
  window's sort order, filter text, and controller and vibrator choices, the Records and Trace rules windows' sort orders, the Output window's write choices, the Slice dialog's choices, and a map layer's size scale and show tick, are job settings, not
  among these: at keep or write an agent may set them, and it is kept in `layout.nif` (an Output window, Slice dialog or map layer choice only with a project open). A Slice file name with a `/` or `\` in it, or over 255 bytes, is refused in words and the name stays. A map layer's scale outside 0.25 to 8 (the marks': 0.25 to 3), one that is not a number, a layer given twice or a list over 64 is refused in words. A file outside the project is not written. The shot table's layer is named by the file `shot table`, kind `shotlog`: its size and tick are kept with the project like a file's. The one size of the filters' marks is an entry too: kind `marks`, role `source`, a `scale`, no file and no tick (their filters show and hide them). A window setting for the map is taken onto the loaded layers and onto what the session remembers of a layer that is not loaded, so the map drawn agrees with the book, including a layer returned to untouched and loaded again. The group ticks, the pan and zoom, the filters, the ruler and the underlay rows are not among these. An underlay command is project data, not a window setting: `add`, `remove`, `show`, `opacity`, `moveUp`, `moveDown`, `system`, `clearSystem` and `find` (relink a missing file). Below keep an agent cannot change an underlay the project keeps and its own underlays last the session; at keep an agent's fade or hide lasts the session, its add, move, remove and Find are kept. The row says it was added by an agent when that add was kept, and that a project does not keep it when the add lasts the session. With no project, an agent may show, hide and set the opacity of one the user added, and may not remove, move or find that one. An agent may not choose the system of an underlay the user added.
- **Reach anything but this viewSEG.** The socket is a file only you can use (mode 0600);
  on Linux and macOS a client must run as your user, and `--mcp-stdio` and `--mcp-call`
  talk only to a viewSEG of your user. Nothing listens on the network. Every program that
  runs as your user can connect while agent control is on: in a devcontainer that shares
  the socket's folder, that is every program run in the container as your user id.

Limits: four agents at once, a message of 1 MiB at most (one JSON object, without
comments), sixteen calls waiting per agent; a call is answered within a minute or refused
(a `wait`, within its own time). Bad input is answered with an error and never stops the
program.

## When it does not connect

- *viewSEG is not running with agent control on at ...*: no viewSEG listens there. Start
  it with `--mcp`, or turn on Tools > Agent control, with the same socket on both sides
  (`viewSEG --paths` shows the default).
- *another program listens on ...*: another viewSEG has agent control on with that socket;
  give this one `--mcp=<another socket>`.
- *the socket path ... (N bytes) is longer than the 107 bytes*: give a shorter `--mcp=<socket>`.
- *... is not a socket*: a file of that name is in the way; viewSEG leaves it alone.
- *the program listening on ... runs as another user*: the socket is not your viewSEG's
  (another user's program listens there); give your own `--mcp=<socket>` on both sides, in
  a folder only you can write.

**Windows:** not available yet; the options say so.
