## The rows of the map's Layers list for the underlays: what each row says (its name, tick,
## opacity, state words and info lines), where it can move, and which items of its menu are
## on offer and enabled. Pure and toolkit-free: the map window draws what these say, and the
## same words are the row's tooltip, so the window, the guide and the agents read the same.
##
## The rows follow the state's order, the top underlay first. A row is one of: loading (the
## file is being opened, or its pieces are being read), ready, missing (the file is not
## found: the row stays, greyed, with [Find...]), changed (the file changed since it was
## added: it is shown as it is now), refused (it cannot be used or placed: the sentence),
## no coordinate system (the file names none and its numbers look like degrees: nothing is
## drawn until the user chooses one), or stalled (the drive does not answer).

import std/[math, os, options]
import parseSEG/common/diagnostics
import coordreport, underlayjobs, underlayplace, underlays, underlaystate

type
  RowTone* = enum
    tnNormal = "normal"   ## the usual ink
    tnDim = "dim"         ## greyed: the file is not there to be used
    tnWarning = "warning" ## the row needs the user's attention

  RowItem* = enum
    riChooseSystem = "Choose system..."
    riAsTheFileSays = "As the file says"
    riFind = "Find..."
    riRemove = "Remove from the map"

  RowStateWord* = enum
    swLoading = "loading"
    swReady = "ready"
    swMissing = "missing"
    swChanged = "changed"
    swRefused = "refused"
    swNoSystem = "no coordinate system"
    swStalled = "stalled"

  RowMenuItem* = object
    item*: RowItem
    enabled*: bool

  RowLine* = object
    ## One sentence under a row's name.
    text*: string
    tone*: RowTone

  UnderlayPieces* = object
    ## How many pieces of one underlay the tracker has read, of those it wants now.
    id*: int ## the row's `id`
    done*, total*: int

  UnderlayRowView* = object
    ## One row of the Layers list.
    id*: int                ## the state's number for the underlay
    key*: string            ## what names it in a command
    name*: string
    tick*: bool             ## shown
    percent*: int           ## the opacity, 0 to 100
    canMoveUp*, canMoveDown*: bool
    word*: RowStateWord
    tone*: RowTone
    sessionOnly*: bool      ## The project has no entry for this row.
    byAgent*: bool          ## an agent added it, kept or for this session only
    status*: string         ## the status line; "" when there is nothing to say
    lines*: seq[RowLine]    ## the info lines
    menu*: seq[RowMenuItem] ## the items on offer, each enabled or not
    tooltip*: string        ## the status line and the info lines, one to a line

func fileName(r: UnderlayRow): string =
  ## What the sentences call the file.
  if r.info.name.len > 0: r.info.name
  else: extractFilename(if r.entry.absolute.len > 0: r.entry.absolute else: r.entry.path)

func listName(r: UnderlayRow): string =
  if r.entry.name.len > 0: r.entry.name else: r.fileName

func noSystem(r: UnderlayRow): bool =
  ## The file names no system and the user chose none.
  r.info.ok and r.info.crs.isNone and r.entry.crs.isNone

func systemText(l: CrsLabel): string =
  if l.id.len > 0: (if l.name.len > 0: l.name & " " else: "") & "(" & l.id & ")"
  elif l.name.len > 0: l.name
  else: "the map's system"

func stateWord(r: UnderlayRow; pending: bool): RowStateWord =
  case r.status
  of usOpening: swLoading
  of usShown: (if pending: swLoading else: swReady)
  of usMissing: swMissing
  of usRefused: (if r.noSystem: swNoSystem else: swRefused)
  of usChanged: swChanged
  of usStalled: swStalled

func statusLine(r: UnderlayRow; word: RowStateWord; p: UnderlayPieces): string =
  let f = r.fileName
  case word
  of swLoading:
    if r.status == usOpening: "Opening " & f & "..."
    else: "reading " & $p.done & " of " & $p.total & " pieces"
  of swReady: ""
  of swMissing: (if r.sentence.len > 0: r.sentence else: f & " is not found")
  of swChanged:
    if r.sentence.len > 0: r.sentence else: changedSinceAdded(f)
  of swRefused, swNoSystem:
    if r.sentence.len > 0: r.sentence else: f & " cannot be used."
  of swStalled: "the drive does not answer"

func infoLines(r: UnderlayRow): seq[RowLine] =
  let f = r.fileName
  if r.sessionOnly:
    result.add RowLine(text: f & " was added by an agent for this session: a project " &
      "does not keep it.", tone: tnNormal)
  elif r.entry.byAgent:
    result.add RowLine(text: f & " was added by an agent.", tone: tnNormal)
  if r.status in {usShown, usChanged}:
    for n in r.info.notes:
      result.add RowLine(text: n, tone: tnNormal)
    if r.info.needsPreview:
      result.add RowLine(text: "No overviews in " & f & ": zoomed out it is drawn from " &
        "a small copy (zoom in for full detail).", tone: tnNormal)
    if r.placement.kind in {pkDirect, pkMesh}:
      if r.placement.report.assumed:
        result.add RowLine(text: f & "'s tags name no coordinate system: taken to be in " &
          r.placement.report.target.systemText & ".", tone: tnNormal)
      for n in r.placement.notes:
        result.add RowLine(text: n, tone: tnNormal)
      for (sev, text) in coordWords(r.placement.report, f, mapLoad = true):
        result.add RowLine(text: text, tone: if sev == sevInfo: tnNormal else: tnWarning)
      if r.placement.kind == pkMesh and not r.placement.withinBound:
        result.add RowLine(text: "The drawing is within " & $r.placement.errorMap &
          " of an exact transform at the points checked, more than half a pixel.",
          tone: tnWarning)

func menuOf(r: UnderlayRow): seq[RowMenuItem] =
  let there = r.status notin {usMissing, usStalled}
  result.add RowMenuItem(item: riChooseSystem, enabled: there and r.status != usOpening)
  result.add RowMenuItem(item: riAsTheFileSays, enabled: r.entry.crs.isSome)
  if r.status == usMissing:
    result.add RowMenuItem(item: riFind, enabled: true)
  result.add RowMenuItem(item: riRemove, enabled: true)

func keptLines*(kept: openArray[UnderlayEntry]): seq[string] =
  ## What the Project window lists as the underlays the project keeps: one line to an entry
  ## of the project's own list, in its order, with "(added by an agent)" for an agent's.
  for e in kept:
    let name = if e.name.len > 0: e.name
               else: extractFilename(if e.absolute.len > 0: e.absolute else: e.path)
    result.add name & (if e.byAgent: " (added by an agent)" else: "")

func piecesOf(pieces: openArray[UnderlayPieces]; id: int): UnderlayPieces =
  result = UnderlayPieces(id: id)
  for p in pieces:
    if p.id == id:
      return p

func underlayRows*(rows: openArray[UnderlayRow];
    pieces: openArray[UnderlayPieces] = []): seq[UnderlayRowView] =
  ## The Layers list's rows for `rows`, in their order (the top underlay first); none for an
  ## empty list. `pieces` says how far the tracker is with each underlay that is being read.
  for i, r in rows:
    let p = pieces.piecesOf(r.id)
    let word = r.stateWord(p.total > p.done)
    var v = UnderlayRowView(id: r.id, key: r.entry.key, name: r.listName,
      tick: r.entry.shown, percent: int(round(clampOpacity(r.entry.opacity) * 100.0)),
      canMoveUp: i > 0, canMoveDown: i < rows.high, word: word,
      tone: (case word
      of swMissing, swStalled: tnDim
      of swRefused, swNoSystem: tnWarning
      else: tnNormal),
      sessionOnly: r.sessionOnly, byAgent: r.sessionOnly or r.entry.byAgent, status: r.statusLine(
          word, p),
      lines: r.infoLines,
      menu: r.menuOf)
    if v.status.len > 0:
      v.tooltip = v.status
    for l in v.lines:
      v.tooltip.add (if v.tooltip.len > 0: "\n" else: "") & l.text
    result.add v
