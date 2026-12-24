## With a line per trace in the correlation note, five traces' note has more than its one
## line; with the plot's filters joined to a note, "the note changed with the filters".
## A changed Refresh label in the File memory table with the old label drawn fails
## "memory.refresh label differs from the named read". A changed Refresh explain
## with the old tooltip drawn fails "memory.refresh tooltip matches the table did
## not happen".
## Checking an unopened draft refused Apply before the Leap seconds window opened.
## With the date instructions as the disabled Apply tooltip, the January 2020 hover failed.
## Drawing "Slice the folder" literally while its row said "Slice every recording"
## failed the runFolder label comparison.
## Editing Close and the file name explanation in the Slice table while drawing the
## original words failed the button label and tooltip comparisons respectively.
## With the Generate button wired to its old literal, its mutated table label differs.
## With the old sweep phase tooltip restored, its mutated table explanation differs.
## Editing Design in gendocs while the menu drew its old literal failed the entry check.
## Removing the shared length tip made the sweep Length hover time out.
## Removing the tip after the Family combo made its named-read hover time out.
## Without the draft refusal on the disabled button, its reason tooltip is missing.
## A literal Store label and a literal Phase tooltip fail the archive draw checks.
## Editing the Phase choices and sort headers in refdocs while the UI drew literals
## failed the checks for both Phase previews, both combo entries and all five headers.
## The Explain icon of every plot in the running frontend, headless, on files
## of samples/: the Seismic plot, the map, an FFT window's strips and the
## live Spectrum panel, each analysis window (spectrogram, envelope, phase
## spectrum, cross-correlation, f-k, vibrator signature: every pane), the
## Compare window's four plots, a reference's window, the Generate dialog and
## the Headers window's graph:
##
## - each shows its icon, marked `<window>.explain` (`.explain 2` for the next
##   plot of the window, and so on);
## - hovering it shows a tooltip at once, and the tooltip is the words
##   `core/explain` gives for that plot now (the same the agents' `state`
##   reads), with no two items under the pointer sharing an id (`idConflict`);
## - the plot still takes a key and a click afterwards, and a click on the icon
##   goes to the trace under it: the icon is no item of its own.
##
## Seen to fail: with the Seismic plot's icon not drawn, "the record and the
## survey did not happen"; with the tooltip's text another plot's, the hover's
## "plot.explain says ..." mismatch; with the icon an InvisibleButton, "reaches
## the trace under it did not happen" (the icon took the click).
## With the start sentence only in the lag and envelope-phase panes, a ratio,
## correlation-phase or envelope-frequency pane lacks "taken to start with the trace".
## With the reference's name prefixed onto the correlation note, "the note changed with
## the reference's name"; with the filter sentence a warning, "the raw comparison is a warning".
## With the frontend reporting every plot mark as drawn, "Headers explains a graph it did not draw".
## Removing the Map plot check gives "a closed Map has an explanation".
## Editing the Compare Difference row's explanation while drawing its old tooltip fails
## "Compare difference tooltip cut".
## Replacing the drawn F-K From tooltip with "First time" fails the named-read comparison.
## Replacing the drawn Vibrator Details tooltip with "More" fails the same comparison.
## Replacing the drawn Trace quality tooltip with different words fails its named-read comparison.
## Replacing the drawn Same sweep tooltip with "x" fails the same comparison.
## Replacing the drawn Text header Save tooltip with "Keep" fails "Text header save tooltip cut".
## Changing the Binary header table's boValue label to "Edited value" while drawing the old
## Value header fails "Binary header Value label differs from the named read".
## Changing boSave's label to "Keep set" while drawing the old Save label fails
## "Binary header save label differs from the named read".
## Replacing the Filter tooltip at outbinary.nim's draw site with "Find" fails
## "Binary header filter tooltip cut".
## Replacing the enabled Delete tooltip at outbinary.nim's draw site with "Wrong" fails
## "Binary header delete tooltip cut" after reopening the chosen set.
## With BinShownTip omitted, "the shown binary value draws its tooltip did not happen".
## Shortening the Results header, Undo import or enabled Delete tooltip fails the
## named-read comparison for that control.
## With Headers open beside Output, the 53 px Outcome column clipped its label, and
## "Output results.outcome tooltip matches the named read did not happen" followed. The test
## closes Headers and waits until the five labels fit. Removing that close fails "Headers is
## closed for the results did not happen".
## Removing the editor's template limit fails the Save as new tooltip comparison.
## Replacing the drawn Output All tooltip with "Tick" fails "Output selection.all tooltip cut".
## Replacing the drawn Output Filter tooltip with "Wrong" fails with "Output filter tooltip cut".
## An extra leading line used to pass: the check compared only the trailing glyphs and ignored y.
## With the y bound 4 px whatever the text's lines, "Vibrator roles tooltip matches the named
## read did not happen": that tooltip is drawn a line at a time, each the item spacing lower.
## With the Ref row's explain adding the tips of the combo's entries, "Vibrator role.ref
## tooltip matches the named read did not happen".
## A synthetic .dat/.vib pair exercises the signature controls in a writable project.
## Changing any word of the forcescale read in vibdocs, the last ones too, while keeping the drawn
## tooltip fails the named-read comparison (see the "tooltip cut" lines below).
## Adding " extra" to the forcescale read's words (vibdocs forceScaleTip use in the read) or
## to the judge read's words fails with "tooltip cut: ... glyph vertices drawn of ... expected".
## Removing the wrap from plotoutput's tip() clips a long tooltip in the 1600 px window.
## The failure names the window and row ID. Giving the Database Previous button a tooltip
## other than its row's reason fails "Trace quality database.previous tooltip cut".
## Drawing the ordinary Missing traces Run help while disabled fails "Missing traces run
## tooltip cut".
## Drawing the Headers Follow the pointer, Reopen, Rows, Columns, Graph or Find tooltips with
## other words than their named-read rows fails "Headers <id> tooltip cut".
## Replacing the field chooser's tooltip with "Wrong field filter help" fails the
## named-read comparison for table-fields.filter.
##
## Changing the Project Clip run help in the table while drawing its old words fails
## "Project project.qc.clip-run tooltip cut".
##
## Changing the New project Make the project help in the table while drawing its old words
## fails "New project project.new.make tooltip cut"; changing its label in the table while
## drawing the old one fails "New project project.new.make label differs from the named read".
## Drawing "Other" in place of Name or Remove fails "New project project.new.name label differs
## from the named read" or "New project project.new.remove label differs from the named read".
##
## Changing the Settings Units help in the table while drawing its old words fails
## "Settings settings.units tooltip cut".
## A tooltip is checked with the pointer left where the control first appeared.
## Without the missing-mark check, the empty rectangle failed to report "crs.cancel is gone".
## Replacing the coordinate search hint fails "crs.query label differs from the named read".
## Calling the Code column Search results fails "crs.result label differs from the named read".
## Omitting the shared coordinate result row fails "no CRS explain for result".
## Skipping the catalog result tooltip fails "CRS result tooltip matches the named read did
## not happen".
##
## A different Apply label in the Leap seconds table with the old label drawn fails
## "Leap seconds apply label differs from the named read". A different Apply explain
## with the old tooltip drawn fails "Leap seconds apply tooltip matches the named read did
## not happen".
## The Remove last tooltip is checked while that button is disabled.
##
## Changing the shortcut filter label or group help in the table while drawing the old
## words fails "shortcuts.filter label differs from the named read" or
## "Keyboard shortcuts group.files tooltip cut".
## Drawing a group's table after collapse fails "shortcuts.group.files collapses did not happen".
##
## Needs a display: run under the tester (it gives each test its own).
## `VIEWSEG_SCREENSHOTS=<dir>` saves explain-seismic.png and explain-spectrum.png there.

import support/viewmenu
import std/[assertions, json, math, monotimes, options, os, sequtils, strutils, times]
import imguin/cimgui
from parseSEG import teAscii
from parseSSVIB import vcReference, vcMassA, vcMassB, vcBaseplateA, vcBaseplateB
import viewSEG/core/[edits, explain, gendocs, geometry, join, processing, refdocs, state,
  vibdocs, windowbook]
from viewSEG/core/analysis/plotmodel import RawAgainstReference
import viewSEG/core/memorydocs
from viewSEG/core/coords import HaveCoords
from viewSEG/core/outputdocs import BinShownTip, ColDropped, ColFile, ColNotes, ColOutcome,
  ColWritten
from viewSEG/core/itempool import MaxItemThreads
from viewSEG/core/outputtext import OutputText
from viewSEG/core/outputbinary import OutputBinary, BinaryEntry
from viewSEG/view/cutwords import CutWindowTitle
import viewSEG/view/leapwords
from viewSEG/view/spectrumview import summaryText
from tguicutgather import sliceFixture
from viewSEG/core/outputbinarydocs import BinNothingToDelete
from viewSEG/core/outputtextdocs import NothingToDelete
from viewSEG/core/project import MaxOutputTexts
from viewSEG/core/reportdocs import relationsLayer
import viewSEG/core/records/[queries, schema]
import viewSEG/core/store/db
import viewSEG/remote/tools
import viewSEG/ui/imgui/[app, plotwindows]
from viewSEG/ui/imgui/plotoutput import NoteWrapEm
from viewSEG/ui/imgui/explainmenu import TipWidth
from viewSEG/ui/imgui/icons import IconOpenFolder, IconRefresh, IconTrash
from viewSEG/ui/imgui/shell import DialogKind, dkOutputDest, dkOutputSource, dkOutputText,
  dkCutDest, dkCutSourceFolder
from viewSEG/ui/imgui/windows import askClose, awHeaders, awMap, awMissing, awOutput
import viewSEG/view/[maplayers, memorylist]
from viewSEG/view/outputbinaryedit import BinaryWindowTitle
import utils/[notewords, fixtures, jobseed, sigfiles, waiting]

const root = currentSourcePath().parentDir.parentDir

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool

func centre(r: Rect): Vec2 = vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc report(f: FrameInfo; parts: string): JsonNode =
  parseJson(parseJson(f.core.stateReport(f.frontend, parts))["content"][0]["text"].getStr)

proc vibOptionExplain(f: FrameInfo; id: string): string =
  let reply = f.report("""{"parts":["vibratorOptions"]}""")
  doAssert reply.hasKey("vibratorOptions"), "the named Vibrator read was refused"
  for row in reply["vibratorOptions"]["options"]:
    if row["id"].getStr == "vibrator.1." & id:
      return row["explain"].getStr
  result = ""

template panel(f: FrameInfo): untyped = f.core.panels[f.core.findPanel(MainPanel)]

proc answered(f: FrameInfo): bool =
  let tiles = f.core.tiles(f.core.findPanel(MainPanel))
  f.panel.laidOut and tiles.len > 0 and tiles[^1].request == f.panel.pending and
    f.panel.pending.gen == f.panel.requestGen

proc tipOf(f: FrameInfo; mark: string): string =
  ## The words the tooltip of `mark`'s icon shows now; "" for none.
  let prefix = mark & ".tip:"
  for n in f.markNames(prefix): return n[prefix.len .. ^1]

proc sameTextGlyphs(got, want: ptr UncheckedArray[ImDrawVert]; first, count: int;
    spacing: float32): bool =
  var lineY = -1e30'f32
  var lineShift = 0'f32
  for j in 0..<count:
    let drawn = got[first + j]
    let expected = want[j]
    if drawn.uv != expected.uv or drawn.pos.x != expected.pos.x:
      return false
    if abs(expected.pos.y - lineY) > 0.5:
      lineY = expected.pos.y
      lineShift = drawn.pos.y - expected.pos.y
      if abs(lineShift) > spacing:
        return false
    elif abs((drawn.pos.y - expected.pos.y) - lineShift) > 4:
      return false
  result = true

proc drawsTooltip(text, name: string; cutFrames: var int): bool =
  # The tooltip's text is one draw command of the content clip. Compare that command's
  # glyphs with the whole text, laid out here as one text with no clip: a tip() tooltip wraps
  # at TipWidth. Check both layouts. A tooltip with fewer glyphs than the text is cut.
  # A tooltip drawn a line at a time adds item spacing between its lines.
  # The binding declares ImDrawIdx as cushort. The C build uses unsigned int.
  {.emit: """_Static_assert(sizeof(ImDrawIdx) == 4, "ImDrawIdx is not 4 bytes");""".}
  var drawnShort, expectedFull: int
  var enoughGlyphs = false
  let spacing = text.count('\n').float32 * igGetStyle().ItemSpacing.y + 4
  for i in 0..3:
    let window = igFindWindowByName(("##Tooltip_0" & $i).cstring)
    if window != nil and window.Active and not window.Hidden and
        (window.Flags and ImGui_WindowFlags_Tooltip.cint) != 0:
      let fontSize = igGetFontSize()
      let draw = window.DrawList
      let commands = cast[ptr UncheckedArray[ImDrawCmd]](draw.CmdBuffer.Data)
      let indices = cast[ptr UncheckedArray[uint32]](draw.IdxBuffer.Data)
      let glyphs = cast[ptr UncheckedArray[ImDrawVert]](draw.VtxBuffer.Data)
      let clip = window.InnerClipRect
      let content = ImVec4_c(x: clip.Min.x, y: clip.Min.y, z: clip.Max.x, w: clip.Max.y)
      for wrap in [TipWidth * fontSize, 0'f32]:
        let expected = ImDrawList_ImDrawList(igGetDrawListSharedData())
        defer: ImDrawList_destroy(expected)
        expected.ImDrawList_ResetForNewFrame()
        expected.ImDrawList_PushClipRect(ImVec2_c(x: -1e6, y: -1e6), ImVec2_c(x: 1e6, y: 1e6), false)
        expected.ImDrawList_AddText_FontPtr(igGetFont(), fontSize, window.DC.CursorStartPos,
          high(ImU32), text.cstring, nil, wrap, nil)
        let want = cast[ptr UncheckedArray[ImDrawVert]](expected.VtxBuffer.Data)
        for c in 0..<draw.CmdBuffer.Size:
          let cmd = commands[c]
          if cmd.ClipRect == content and cmd.ElemCount > 0:
            let first = cmd.VtxOffset.int + indices[cmd.IdxOffset.int].int
            let drawn = draw.VtxBuffer.Size.int - first
            let needed = expected.VtxBuffer.Size.int
            if drawn < needed:
              (drawnShort, expectedFull) = (drawn, needed)
            else:
              enoughGlyphs = true
              if drawn == needed and sameTextGlyphs(glyphs, want, first, needed, spacing):
                cutFrames = 0
                return true
  # Allow the previous item's tooltip to linger while the pointer moves between rows.
  if expectedFull > 0 and not enoughGlyphs:
    inc cutFrames
  else:
    cutFrames = 0
  doAssert cutFrames < 20, name & " tooltip cut: " & $drawnShort &
    " glyph vertices drawn of " & $expectedFull & " expected"
  result = false

proc drawsLabel(draw: ptr ImDrawList; rect: Rect; text: string;
    inset = igGetStyle().FramePadding): bool =
  let scale = igGetIO_Nil().DisplayFramebufferScale
  let origin = igGetMainViewport().Pos
  let pos = ImVec2_c(x: origin.x + rect.pos.x / scale.x + inset.x,
    y: origin.y + rect.pos.y / scale.y + inset.y)
  let expected = ImDrawList_ImDrawList(igGetDrawListSharedData())
  defer: ImDrawList_destroy(expected)
  expected.ImDrawList_ResetForNewFrame()
  expected.ImDrawList_PushClipRect(ImVec2_c(x: -1e6, y: -1e6), ImVec2_c(x: 1e6, y: 1e6), false)
  expected.ImDrawList_AddText_FontPtr(igGetFont(), igGetFontSize(), pos, high(ImU32),
    text.cstring, nil, 0, nil)
  let want = cast[ptr UncheckedArray[ImDrawVert]](expected.VtxBuffer.Data)
  let got = cast[ptr UncheckedArray[ImDrawVert]](draw.VtxBuffer.Data)
  let count = expected.VtxBuffer.Size.int
  if count == 0: return false
  for first in 0..(draw.VtxBuffer.Size.int - count):
    if sameTextGlyphs(got, want, first, count, 0):
      return true
  result = false

proc wheelDrawList(): ptr ImDrawList =
  let lists = igGetDrawData().CmdLists
  let drawLists = cast[ptr UncheckedArray[ptr ImDrawList]](lists.Data)
  for i in 0..<lists.Size:
    let draw = drawLists[i]
    if ($draw.internal_OwnerName).startsWith("##Popup_"):
      return draw

proc drawsAdvancedNote(f: FrameInfo; text: string): bool =
  # Compare the marked paragraph's glyphs with the read's words at the wheel's wrap width.
  let note = f.markOf("new plot 1.advanced note")
  let draw = wheelDrawList()
  doAssert note.size.y > 0 and draw != nil, "the Advanced note is not shown"
  let scale = igGetIO_Nil().DisplayFramebufferScale
  let origin = igGetMainViewport().Pos
  let pos = ImVec2_c(x: origin.x + note.pos.x / scale.x, y: origin.y + note.pos.y / scale.y)
  let bottom = pos.y + note.size.y / scale.y
  let right = pos.x + note.size.x / scale.x
  let expected = ImDrawList_ImDrawList(igGetDrawListSharedData())
  defer: ImDrawList_destroy(expected)
  expected.ImDrawList_ResetForNewFrame()
  expected.ImDrawList_PushClipRectFullScreen()
  let fontSize = igGetFontSize()
  expected.ImDrawList_AddText_FontPtr(igGetFont(), fontSize, pos, high(ImU32), text.cstring,
    nil, NoteWrapEm * fontSize, nil)
  let glyphs = cast[ptr UncheckedArray[ImDrawVert]](draw.VtxBuffer.Data)
  let want = cast[ptr UncheckedArray[ImDrawVert]](expected.VtxBuffer.Data)
  let white = igGetFontTexUvWhitePixel()
  var at = 0
  for i in 0..<draw.VtxBuffer.Size:
    let got = glyphs[i]
    if got.pos.x >= pos.x and got.pos.x <= right and got.pos.y >= pos.y and got.pos.y <= bottom and
        got.uv != white:
      if at >= expected.VtxBuffer.Size or got.uv != want[at].uv or got.pos != want[at].pos:
        return false
      inc at
  result = at == expected.VtxBuffer.Size

proc checkTipMark(rect: Rect; mark: string) =
  doAssert rect.size.x > 0, mark & " is gone"

proc main*() =
  block missingMark:
    var message = ""
    try:
      checkTipMark(Rect(), "crs.cancel")
    except AssertionDefect as e:
      message = e.msg
    doAssert "crs.cancel is gone" in message, "missing tooltip mark was not named"

  let land = root / "samples" / "land" / "shots.sgy"
  let sps = (root / "samples" / "land" / "land.s", root / "samples" / "land" / "land.r")
  let vib = root / "samples" / "vib" / "vib_signature.sgd"
  doAssert fileExists(land) and fileExists(sps[0]) and fileExists(sps[1]) and fileExists(vib)
  let shots = getEnv("VIEWSEG_SCREENSHOTS")

  withFixtures fx:
    let config = fx.dir / "config"
    createDir(config)
    let textData = fx.dir / "text data"
    let outputDest = fx.dir / "written"
    let textImport = fx.dir / "header.txt"
    createDir(textData)
    createDir(outputDest)
    copyFile(land, textData / "shots.sgy")
    writeFile(textImport, "C 1 IMPORTED\n")
    let recordings = fx.dir / "recordings"
    createDir(recordings)
    let recording = recordings / "node.sgy"
    let logPath = fx.dir / "slice.csv"
    let shotMap = sliceFixture(recording, logPath)
    let dialogs: DialogHook = proc (kind: DialogKind; location: string): seq[string] =
      case kind
      of dkCutSourceFolder: result = @[recordings]
      of dkCutDest, dkOutputDest: result = @[outputDest]
      of dkOutputSource: result = @[textData]
      of dkOutputText: result = @[textImport]
      else: discard
    var steps: seq[Step] = @[]
    var wait = 0
    var pointAt: Vec2
    var selectedBefore = 0
    var gainBefore = 0.0
    var refId = ""
    var referenceLabelFailures: seq[string] = @[]
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc noop(f: FrameInfo) = discard
    proc after(n: int): proc (f: FrameInfo): bool =
      var frames = 0
      result = proc (f: FrameInfo): bool =
        inc frames
        frames >= n
    proc point(mark: string) =
      step("to " & mark, proc (f: FrameInfo) =
        let r = f.markOf(mark)
        doAssert r.size.x > 0, mark & " is not shown"
        pointAt = r.centre
        f.moveMouse(pointAt), after(3))
    proc click(mark: string) =
      point(mark)
      step("click " & mark, proc (f: FrameInfo) =
        f.pressMouse(pointAt, true, 1)
        f.pressMouse(pointAt, false, 1), after(3))
    proc revealOutput(mark: string; f: FrameInfo): bool =
      let item = f.markOf(mark)
      let pane = f.markOf("output.pane.right")
      if item.size.x <= 0 or pane.size.y <= 0: return false
      if item.pos.y >= pane.pos.y + 2 and item.pos.y + item.size.y <=
          pane.pos.y + pane.size.y - 2:
        return true
      f.scrollWheel(pane.centre, if item.pos.y > pane.pos.y: -2 else: 2)
      result = false
    proc rightClick(mark: string) =
      ## A right click on plot `mark`, then Explain in the menu it opens.
      step("to " & mark, proc (f: FrameInfo) =
        let r = f.markOf(mark)
        doAssert r.size.x > 0, mark & " is not shown"
        pointAt = vec2(r.pos.x + 40, r.pos.y + 20) # the part of the plot that is always in view
        f.moveMouse(pointAt), after(3))
      step("right-click " & mark, proc (f: FrameInfo) =
        f.pressMouse(pointAt, true, 3)
        f.pressMouse(pointAt, false, 3), proc (f: FrameInfo): bool =
        f.markOf(mark & ".menu.explain").size.x > 0)
      step("Explain in the menu of " & mark, proc (f: FrameInfo) =
        let at = f.markOf(mark & ".menu.explain").centre
        f.moveMouse(at)
        f.pressMouse(at, true, 1)
        f.pressMouse(at, false, 1), after(3))
    proc hover(mark: string; want: proc (f: FrameInfo): string; shot = "") =
      ## Right click on plot `mark`, Explain: its popover is `want`, no id clashes.
      rightClick(mark)
      step("hover " & mark, noop, proc (f: FrameInfo): bool =
        let text = f.tipOf(mark)
        result = text.len > 0
        if result:
          doAssert not f.idConflict, mark & ": two items under the pointer share an id"
          doAssert text == want(f), mark & " says\n" & text & "\nnot\n" & want(f)
          doAssert text.startsWith("Shows: ") and "Reading it: " in text, text
          if shots.len > 0 and shot.len > 0: discard f.savePng(shots / shot)
          f.pressKey(skEscape, true) # Esc closes the popover
          f.pressKey(skEscape, false))
    proc hoverHas(mark: string; parts: openArray[string]) =
      ## The pointer on `mark`'s icon: its tooltip holds each of `parts`.
      let wanted = @parts
      rightClick(mark)
      step("hover " & mark, noop, proc (f: FrameInfo): bool =
        let text = f.tipOf(mark)
        result = text.len > 0
        if result:
          doAssert not f.idConflict, mark & ": two items under the pointer share an id"
          for part in wanted: doAssert part in text, mark & ": no \"" & part & "\" in\n" & text
          f.pressKey(skEscape, true)
          f.pressKey(skEscape, false))
    proc hoverAll(window: string; panes: proc (f: FrameInfo): int;
        want: proc (f: FrameInfo; pane: int): string; reach = false) =
      ## The window's panes, each icon in turn (those drawn on the screen).
      var next = 0
      var phase = 0
      var tick = 0
      step("every pane of " & window, noop, proc (f: FrameInfo): bool =
        let n = panes(f)
        doAssert n >= 1, window & " has no plot"
        let mark = window & ".explain" & (if next == 0: "" else: " " & $(next + 1))
        let r = f.markOf(mark)
        doAssert r.size.x > 0, mark & " is not shown"
        # (its corner is inside the window too: a plot below the window's edge is out of reach)
        let win = f.markOf(window)
        let inside = r.pos.y + r.size.y < 990 and r.pos.y > 60 and
          (win.size.y == 0 or r.pos.y + 25 < win.pos.y + win.size.y)
        doAssert inside or not reach, mark & " is out of reach: " & $r & " in " &
          $win & " (every pane of this window is in view at its default size)"
        if not inside:
          inc next
          return next >= n
        inc tick
        let corner = vec2(r.pos.x + 40, r.pos.y + 20) # the part that is always in view
        case phase
        of 0:
          f.moveMouse(corner)
          if tick >= 3: (phase, tick) = (1, 0)
        of 1:
          if tick == 1:
            f.pressMouse(corner, true, 3)
            f.pressMouse(corner, false, 3)
          if f.markOf(mark & ".menu.explain").size.x > 0: (phase, tick) = (2, 0)
        of 2:
          let at = f.markOf(mark & ".menu.explain").centre
          if tick == 1:
            f.moveMouse(at)
          if tick == 3:
            f.pressMouse(at, true, 1)
            f.pressMouse(at, false, 1)
          if tick >= 6: (phase, tick) = (3, 0)
        else:
          let text = f.tipOf(mark)
          if text.len > 0:
            doAssert not f.idConflict, mark & ": two items under the pointer share an id"
            doAssert text == want(f, next), mark & " says\n" & text & "\nnot\n" & want(f, next)
            inc next
            f.pressKey(skEscape, true)
            f.pressKey(skEscape, false)
            f.moveMouse(vec2(2, 500))
            (phase, tick) = (0, 0)
        next >= n)

    # --- the Seismic plot, and the map beside it
    step("the record and the survey", noop, proc (f: FrameInfo): bool =
      f.answered and f.markOf("map.data").size.x > 0 and f.markOf("plot.explain").size.x > 0)
    proc reportTip(window, prefix, id, mark: string; field = "explain"; leading = "";
        rowId = "") =
      let part = prefix & "Options"
      let request = $(%*{"parts": [part]})
      let expectedId = if rowId.len == 0: prefix & "." & id else: rowId
      var expected = ""
      var cutFrames = 0
      proc start(f: FrameInfo) =
        let rect = f.markOf(mark)
        doAssert rect.size.x > 0, mark & " is not shown"
        for row in f.report(request)[part]["options"]:
          if row["id"].getStr == expectedId:
            expected = row{field}.getStr
            if field == "whyNot" and expected.len == 0:
              expected = row["explain"].getStr
        doAssert expected.len > 0, "no " & window & " " & field & " for " & id
        f.moveMouse(rect.centre)
      step(window & " " & id & " tooltip matches the named read", start,
        proc (f: FrameInfo): bool =
        checkTipMark(f.markOf(mark), mark)
        result = drawsTooltip(leading & expected, window & " " & id, cutFrames))

    step("Keyboard shortcuts opens", proc (f: FrameInfo) =
      f.pressKey(skF1, true)
      f.pressKey(skF1, false), proc (f: FrameInfo): bool = f.typing and
        f.markOf("shortcuts.filter").size.x > 0)
    proc shortcutTip(id: string; group = false) =
      let mark = "shortcuts." & id
      var label = ""
      proc checkLabel(f: FrameInfo) =
        let window = igFindWindowByName("###shortcuts")
        let rect = f.markOf(mark)
        doAssert window != nil and rect.size.x > 0, mark & " is not shown"
        for row in f.report("""{"parts":["shortcutsOptions"]}""")["shortcutsOptions"]["options"]:
          if row["id"].getStr == mark:
            label = row["label"].getStr
        var inset = igGetStyle().FramePadding
        if group:
          # Framed headers extend half the window padding left of the cursor and have an arrow.
          inset.x = trunc(window.WindowPadding.x / 2) + igGetFontSize() + 3 * inset.x
        doAssert label.len > 0 and drawsLabel(window.DrawList, rect, label, inset),
          mark & " label differs from the named read"
      step(mark & " label matches the named read", checkLabel, after(2))
      reportTip("Keyboard shortcuts", "shortcuts", id, mark)
      if group:
        # Collapsing each group brings the next header into view.
        click(mark)
        step(mark & " collapses", noop, proc (f: FrameInfo): bool =
          f.markOf("shortcuts.group " & label).size.x == 0)

    shortcutTip("filter")
    for group in ["files", "plot", "edits", "spectrum", "map", "tables", "windows"]:
      shortcutTip("group." & group, group = true)
    step("Keyboard shortcuts closes", proc (f: FrameInfo) =
      f.pressKey(skEscape, true)
      f.pressKey(skEscape, false), proc (f: FrameInfo): bool = f.markOf("shortcuts").size.x == 0)

    step("Apply has no draft before the window opens", proc (f: FrameInfo) =
      let row = f.report("""{"parts":["leapOptions"]}""")["leapOptions"]["options"][4]
      doAssert(row["available"].getBool, "closed Leap seconds window refused Apply"), after(2))
    point("plot.data")
    step("the trace menu", proc (f: FrameInfo) =
      f.pressMouse(pointAt, true, 3)
      f.pressMouse(pointAt, false, 3), proc (f: FrameInfo): bool =
      f.markOf("plot.menu.store").size.x > 0)
    click("plot.menu.store")
    step("Store label", noop, proc (f: FrameInfo): bool =
      let window = igFindWindowByName("###store-reference")
      let part = f.report("""{"parts":["referenceOptions"]}""")["referenceOptions"]
      let rect = f.markOf("store.ok")
      let scale = igGetIO_Nil().DisplayFramebufferScale.x
      var label = ""
      for row in part["options"]:
        if row["id"].getStr == "reference.store.ok": label = row["label"].getStr
      doAssert label.len > 0 and rect.size.x > 0 and window != nil
      let width = igCalcTextSize(label.cstring, nil, false, -1).x
      let inset = ImVec2_c(x: (rect.size.x / scale - width) / 2, y: igGetStyle().FramePadding.y)
      doAssert drawsLabel(window.DrawList, rect, label, inset), "Store label differs"
      true)
    for field in ["name", "phase", "from", "to", "ok", "cancel"]:
      reportTip("Store", "reference", "store." & field, "store." & field)
    proc phasePreview(label: string) =
      step("the Phase preview uses " & label, noop, proc (f: FrameInfo): bool =
        let window = igFindWindowByName("###store-reference")
        let rect = f.markOf("store.phase")
        doAssert window != nil and rect.size.x > 0, "the Store Phase combo is missing"
        if not drawsLabel(window.DrawList, rect, label):
          referenceLabelFailures.add "Phase preview does not draw " & label
        true)
    phasePreview(ReferencePhaseLabels[0])
    click("store.phase")
    step("the Phase entries draw the shared words", noop, proc (f: FrameInfo): bool =
      let popup = igFindWindowByName("##Combo_00")
      doAssert popup != nil, "the Phase options are missing"
      let spacing = igGetStyle().ItemSpacing
      let inset = ImVec2_c(x: floor(spacing.x / 2), y: floor(spacing.y / 2))
      for i, label in ReferencePhaseLabels:
        let rect = f.markOf("store.deg " & $(i * 180))
        doAssert rect.size.x > 0, "missing Phase option " & label
        if not drawsLabel(popup.DrawList, rect, label, inset):
          referenceLabelFailures.add "Phase entry does not draw " & label
      true)
    click("store.deg 180")
    phasePreview(ReferencePhaseLabels[1])
    click("store.cancel")
    step("the Output source folder", proc (f: FrameInfo) =
      f.apply(Command(kind: ckBrowse, paths: @[land.parentDir], showFirst: false)),
      proc (f: FrameInfo): bool = f.core.fileList.folder == land.parentDir)
    click("menu.File")
    click("menu.Output...")
    step("the Output controls are drawn", noop, proc (f: FrameInfo): bool =
      f.markOf("output.ready").size.x > 0 and f.markOf("output.filter").size.x > 0)
    for (id, mark, field) in [
        ("selection.shown", "output.shown", "explain"),
        ("filter", "output.filter", "explain"),
        ("revision", "output.revision", "explain"),
        ("text", "output.text", "whyNot"),
        ("text.edit", "output.text.edit", "whyNot"),
        ("binary", "output.binary", "whyNot"),
        ("binary.edit", "output.binary.edit", "whyNot"),
        ("processing", "output.processing.tick", "explain"),
        ("sort", "output.sort", "explain"),
        ("keep-own", "output.keepOwn", "explain"),
        ("keep-folders", "output.mirror", "explain"),
        ("results.export", "output.exportLog.dim", "explain")]:
      reportTip("Output", "output", id, mark, field)
    reportTip("Output", "output", "correlated", "output.correlate.disabled", "whyNot")
    # every control draws the explain of its row (the path first, for a folder's text)
    reportTip("Output", "output", "selection.file", "output.file shots.sgd off")
    reportTip("Output", "output", "source", "output.source", leading = land.parentDir & "\n")
    for (id, mark) in [("source.change", "output.changeSource"), ("selection.all", "output.all"),
        ("selection.none", "output.none"), ("destination", "output.dest"),
        ("destination.change", "output.changeDest"), ("names", "output.names"),
        ("names.edit", "output.names.edit"), ("format", "output.formatLabel"),
        ("format.segy", "output.format SEG-Y"), ("format.segd", "output.format SEG-D"),
        ("reversals", "output.reversals"), ("drop-killed", "output.dropKilled"),
        ("own-filters", "output.ownFilters"), ("shifts", "output.shifts")]:
      reportTip("Output", "output", id, mark)
    click("output.names.edit")
    step("the pattern editor is drawn", noop, proc (f: FrameInfo): bool =
      f.markOf("output.pattern.label").size.x > 0 and f.markOf("output.pattern.add").size.x > 0)
    click("output.pattern.label")
    step("the pattern name box has the keyboard", noop, proc (f: FrameInfo): bool = f.typing)
    step("a pattern name is typed", proc (f: FrameInfo) = f.typeText("Names"),
      proc (f: FrameInfo): bool = f.markNames("output.pattern.save.dim").len == 0)
    reportTip("Output", "output", "pattern.save", "output.pattern.save")
    click("output.pattern.add")
    step("a second part is drawn", noop, proc (f: FrameInfo): bool =
      f.markOf("output.part 1.up").size.x > 0)
    for (id, mark, field) in [("pattern.name", "output.pattern.label", "explain"),
        ("pattern.separator", "output.pattern.separator", "explain"),
        ("pattern.separator.dot", "output.pattern.sep .", "explain"),
        ("pattern.separator.underscore", "output.pattern.sep _", "explain"),
        ("pattern.separator.hyphen", "output.pattern.sep -", "explain"),
        ("pattern.part", "output.part 0.kind", "explain"),
        ("pattern.up", "output.part 1.up", "explain"),
        ("pattern.down", "output.part 0.down", "explain"),
        ("pattern.remove", "output.part 1.remove", "explain"),
        ("pattern.add", "output.pattern.add", "explain"),
        ("pattern.delete", "output.pattern.delete", "explain")]:
      reportTip("Output", "output", id, mark, field)
    click("output.names.edit")
    step("the pattern editor closes", noop, proc (f: FrameInfo): bool =
      f.markOf("output.pattern.label").size.x == 0)
    click("output.format SEG-D")
    step("SEG-D revision control is drawn", noop, proc (f: FrameInfo): bool =
      f.markOf("output.format SEG-D.on").size.x > 0)
    reportTip("Output", "output", "revision", "output.revision")
    step("the Output window closes", proc (f: FrameInfo) = askClose(awOutput),
      proc (f: FrameInfo): bool =
      f.markOf("output").size.x == 0 and f.markOf("plot.data").size.x > 0)

    const viewParts = """{"parts":["panels","map"]}"""
    step("the Seismic plot and map in state", noop, proc (f: FrameInfo): bool =
      let state = f.report(viewParts)
      doAssert state["panels"][0]["explain"].getStr ==
        f.core.explainSeismic(f.core.findPanel(MainPanel))
      doAssert state["map"]["explain"].getStr.len > 0
      true)
    hover("plot.explain", proc (f: FrameInfo): string = f.core.explainSeismic(
      f.core.findPanel(MainPanel)), "explain-seismic.png")
    step("the pointer on a trace", proc (f: FrameInfo) =
      let plot = f.markOf("plot.data")
      let v = f.panel.view
      let x = plot.pos.x + float32((3.0 - v.traces.lo) / v.traces.width) * plot.size.x
      pointAt = vec2(round(x), round(plot.pos.y + 8))
      gainBefore = f.panel.layers[0].display.gainDb
      f.moveMouse(pointAt), after(3))
    step("]: more gain", proc (f: FrameInfo) =
      f.pressKey(skRightBracket, true)
      f.pressKey(skRightBracket, false), proc (f: FrameInfo): bool =
      f.panel.layers[0].display.gainDb > gainBefore)
    step("a focusing click", proc (f: FrameInfo) =
      f.pressMouse(pointAt, true, 1)
      f.pressMouse(pointAt, false, 1), after(8))
    step("a click selects the trace", proc (f: FrameInfo) =
      f.pressMouse(pointAt, true, 1)
      f.pressMouse(pointAt, false, 1), proc (f: FrameInfo): bool =
      f.core.selection.selectedCount == 1)
    step("a click on the icon", proc (f: FrameInfo) =
      selectedBefore = f.core.selection.selectedCount
      f.apply(Command(kind: ckClearSelection))
      pointAt = f.markOf("plot.explain").centre
      f.moveMouse(pointAt), after(3))
    step("reaches the trace under it", proc (f: FrameInfo) =
      f.pressMouse(pointAt, true, 1)
      f.pressMouse(pointAt, false, 1), proc (f: FrameInfo): bool =
      f.core.selection.selectedCount == 1) # the icon is no item: the plot has the click
    hover("map.explain", proc (f: FrameInfo): string =
      explain(pkMap, f.core.mapFacts(f.core.unitsOf, f.core.shownLengths.unit.abbreviation)))

    proc checkNote(f: FrameInfo; mark, label, note: string; explains: openArray[string]) =
      ## The words above the plots of window `mark` are drawn, and no sentence of `note`
      ## is said again by an Explain of the window.
      doAssert f.markOf(mark & ".summary").size.y > 0, label & " summary missing"
      checkNotInExplain(note, explains, label)

    # --- an FFT window, its phase, and the live Spectrum panel
    step("two traces selected", proc (f: FrameInfo) =
      let b = f.core.sessions[0].base
      f.apply(Command(kind: ckSelect, traces: @[b, b + 1, b + 2, b + 3, b + 4],
        mode: smReplace)), proc (f: FrameInfo): bool = f.core.selection.selectedCount == 5)
    step("an FFT window", proc (f: FrameInfo) =
      f.apply(Command(kind: ckSpectrum, spectrumTraces: @[f.core.sessions[0].base])),
      proc (f: FrameInfo): bool =
        f.core.spectra.len == 2 and not f.core.spectra[1].waiting and
          f.markOf("fft 1.explain").size.x > 0)
    hover("fft 1.explain", proc (f: FrameInfo): string =
      let w = f.core.spectra[1]
      # the line as the window draws it: the summary, then its filters
      f.checkNote("fft 1", "FFT", w.summaryText &
        (if w.filterText.len > 0: " · " & w.filterText else: ""),
        [f.core.explainSpectrum(w, false)])
      f.core.explainSpectrum(f.core.spectra[1], false), "explain-spectrum.png")
    hover("fft 1.trace.explain", proc (f: FrameInfo): string =
      explainFftTrace(f.core.spectra[1]))
    step("the FFT spectrogram", noop, proc (f: FrameInfo): bool =
      f.markOf("fft 1.image.explain").size.x > 0)
    hoverHas("fft 1.image.explain", ["trace 1", "Reading it: "])
    step("its phase", proc (f: FrameInfo) =
      var d = f.core.spectra[1].display
      d.phase = true
      f.apply(Command(kind: ckSpectrumDisplay, spectrum: 1, spectrumShow: d)),
      proc (f: FrameInfo): bool = f.markOf("fft 1.explain 2").size.x > 0)
    hover("fft 1.explain 2", proc (f: FrameInfo): string =
      f.core.explainSpectrum(f.core.spectra[1], true))
    step("the FFT window closes", proc (f: FrameInfo) =
      f.apply(Command(kind: ckCloseSpectrum, spectrum: 1)),
      proc (f: FrameInfo): bool = f.core.spectra.len == 1)
    step("View > Windows", noop, viewReady("Windows", "menu.window.spectrum"))
    click("menu.window.spectrum")
    step("the Spectrum panel", noop, proc (f: FrameInfo): bool =
      f.core.spectra[0].shown and not f.core.spectra[0].waiting and
        f.markOf("spectrum.explain").size.x > 0)
    hover("spectrum.explain", proc (f: FrameInfo): string =
      f.core.explainSpectrum(f.core.spectra[0], false))
    step("View > Windows", noop, viewReady("Windows", "menu.window.spectrum"))
    click("menu.window.spectrum")
    step("the Spectrum panel closes", noop, proc (f: FrameInfo): bool =
      not f.core.spectra[0].shown)

    # --- a reference, a correlation against it, the reference's window
    step("a reference", proc (f: FrameInfo) =
      f.apply(Command(kind: ckGenerateReference, refGenerate: GeneratedReference(
        name: "AAA sweep", law: rlLinear, f1Hz: 8, f2Hz: 40, durationMs: 400,
        dtMs: f.core.shownIntervalMs, amplitude: 1))),
      proc (f: FrameInfo): bool =
        for e in f.core.references.entries:
          if e.name == "AAA sweep": refId = e.id
        refId.len > 0)
    step("chosen", proc (f: FrameInfo) =
      f.apply(Command(kind: ckSelectReference, refId: refId)),
      proc (f: FrameInfo): bool = f.core.chosenReference == refId)

    proc fkOptionTip(id: string) =
      const part = """{"parts":["fkOptions"]}"""
      let mark = "new plot 1." & id
      let rowId = "fk.1." & id
      let name = "F-K " & rowId
      var expected = ""
      var cutFrames = 0
      proc start(f: FrameInfo) =
        let rect = f.markOf(mark)
        doAssert rect.size.x > 0, mark & " is not shown"
        let reply = f.report(part)
        doAssert reply.hasKey("fkOptions"), "the named F-K read was refused"
        for row in reply["fkOptions"]["options"]:
          if row["id"].getStr == rowId:
            expected = row["explain"].getStr
        doAssert expected.len > 0, "no explanation for " & mark
        f.moveMouse(rect.centre)
      step("F-K " & id & " tooltip matches the named read", start, proc (f: FrameInfo): bool =
        drawsTooltip(expected, name, cutFrames))

    proc vibOptionTip(id, mark: string; line = -1) =
      # the drawn tooltip of the control on `mark` equals the named read's `explain` of `id`
      let full = "new plot 1." & mark
      let name = "Vibrator " & id
      var expected = ""
      var cutFrames = 0
      proc start(f: FrameInfo) =
        let rect = f.markOf(full)
        doAssert rect.size.x > 0, full & " is not shown"
        expected = f.vibOptionExplain(id)
        doAssert expected.len > 0, "no explanation for " & full
        if line >= 0:
          let lines = expected.splitLines()
          doAssert lines.len == 2, "expected separate kg and lb explanations"
          expected = lines[line]
        f.moveMouse(rect.centre)
      step("Vibrator " & id & " tooltip matches the named read", start,
        proc (f: FrameInfo): bool = drawsTooltip(expected, name, cutFrames))

    # --- each analysis window, one at a time, every pane
    var fiveNote = "" # the correlation's note for five traces
    proc window(view: AnalysisView) =
      step("open the " & $view, proc (f: FrameInfo) =
        let b = f.core.sessions[0].base
        # One trace of a correlation: its three panes are within the window (the table of
        # several traces pushes the third past the window's edge).
        let traces = if view == avCorrelation: @[b + 4] else: @[b, b + 1, b + 2, b + 3, b + 4]
        f.apply(Command(kind: ckOpenPlot, plotView: view, plotTraces: traces)),
        proc (f: FrameInfo): bool =
          f.core.plots.len == 1 and not f.core.plots[0].waiting and
            f.core.plots[0].result.problem.len == 0 and f.markOf("new plot 1.explain").size.x > 0)
      if view != avFk:
        step("summary of " & $view, noop, proc (f: FrameInfo): bool =
          let r = f.core.plots[0].result
          var explains: seq[string] = @[]
          for pane in 0 ..< max(1, r.plots.len):
            explains.add f.core.explainPane(f.core.plots[0], pane)
          f.checkNote("new plot 1", $view, r.note, explains)
          if view == avCorrelation:
            for pane in 0 ..< f.core.plots[0].result.plots.len:
              let text = f.core.explainPane(f.core.plots[0], pane)
              doAssert "taken to start with the trace" in text and
                "it is zero-padded" in text, "pane " & $pane & ": " & text
          elif view == avEnvelope:
            for pane in [1, 2]:
              let text = f.core.explainPane(f.core.plots[0], pane)
              doAssert "taken to start with the trace" in text and
                "it is zero-padded" in text, "pane " & $pane & ": " & text
          true)
      # (a window's number is the smallest free: 1 each time here)
      hoverAll("new plot 1", proc (f: FrameInfo): int =
        max(1, f.core.plots[0].result.plots.len), proc (f: FrameInfo; pane: int): string =
        f.core.explainPane(f.core.plots[0], pane))
      if view == avFk:
        for id in ["from", "to", "floor", "map", "raw", "reset", "freeze"]:
          fkOptionTip(id)
      step("close the " & $view, proc (f: FrameInfo) =
        f.apply(Command(kind: ckClosePlot, plot: f.core.plots[0].id)),
        proc (f: FrameInfo): bool = f.core.plots.len == 0)
    for view in [avSpectrogram, avEnvelope, avCorrelation, avFk]:
      window(view)
    step("five traces correlated", proc (f: FrameInfo) =
      let b = f.core.sessions[0].base
      f.apply(Command(kind: ckOpenPlot, plotView: avCorrelation,
        plotTraces: @[b, b + 1, b + 2, b + 3, b + 4])),
      proc (f: FrameInfo): bool =
        f.core.plots.len == 1 and not f.core.plots[0].waiting and
          f.core.plots[0].result.problem.len == 0 and
          f.markOf("new plot 1.table").size.y > 0)
    step("their numbers are in the table alone", noop, proc (f: FrameInfo): bool =
      let r = f.core.plots[0].result
      doAssert r.note.splitLines.len == 1, "a line per trace: " & r.note
      doAssert r.table.len == 6, $r.table
      var explains: seq[string] = @[]
      for pane in 0 ..< r.plots.len: explains.add f.core.explainPane(f.core.plots[0], pane)
      f.checkNote("new plot 1", "five traces", r.note, explains)
      fiveNote = r.note
      true)
    step("the five traces' window closes", proc (f: FrameInfo) =
      f.apply(Command(kind: ckClosePlot, plot: f.core.plots[0].id)),
      proc (f: FrameInfo): bool = f.core.plots.len == 0)
    const LongName = "One generated sweep with a name of sixty letters, 8 to 40 Hz"
    doAssert LongName.len == 60
    var longId = ""
    var oneNote = "" # the correlation's note for one trace, no filter on
    step("a long generated name", proc (f: FrameInfo) =
      f.apply(Command(kind: ckGenerateReference, refGenerate: GeneratedReference(
        name: LongName, law: rlLinear, f1Hz: 8, f2Hz: 40, durationMs: 400,
        dtMs: f.core.shownIntervalMs, amplitude: 1))),
      proc (f: FrameInfo): bool =
        for e in f.core.references.entries:
          if e.name == LongName: longId = e.id
        longId.len > 0)
    step("the long name chosen", proc (f: FrameInfo) =
      f.apply(Command(kind: ckSelectReference, refId: longId)),
      proc (f: FrameInfo): bool = f.core.chosenReference == longId)
    step("correlation against the long name", proc (f: FrameInfo) =
      let b = f.core.sessions[0].base
      f.apply(Command(kind: ckOpenPlot, plotView: avCorrelation, plotTraces: @[b + 4])),
      proc (f: FrameInfo): bool =
        f.core.plots.len == 1 and not f.core.plots[0].waiting and
          f.core.plots[0].result.problem.len == 0 and
          f.markOf("new plot 1.summary").size.y > 0)
    step("the long name stays out of the note", noop, proc (f: FrameInfo): bool =
      let r = f.core.plots[0].result
      doAssert LongName in r.plots[0].title, r.plots[0].title
      # one trace: the five traces' line, then its own match, shift and turn
      let lines = r.note.splitLines
      doAssert lines.len == 2 and "best match" in lines[1], r.note
      doAssert lines[0] == fiveNote, "the note changed with the reference's name: " &
        lines[0] & " / " & fiveNote
      oneNote = r.note
      true)
    step("a band-pass", proc (f: FrameInfo) =
      f.apply(Command(kind: ckProcessing, panel: MainPanel,
        processing: Processing(band: pbBandPass, f1: 20, f2: 25, f3: 35, f4: 40))),
      proc (f: FrameInfo): bool =
        f.core.plots.len == 1 and not f.core.plots[0].waiting and
          "20-25" in f.core.plots[0].filters)
    step("the filters leave the note as it was", noop, proc (f: FrameInfo): bool =
      let r = f.core.plots[0].result
      doAssert r.note == oneNote, "the note changed with the filters: " & r.note & " / " &
        oneNote
      doAssert RawAgainstReference notin r.warning, "the raw comparison is a warning: " &
        r.warning
      var explains: seq[string] = @[]
      for pane in 0 ..< r.plots.len: explains.add f.core.explainPane(f.core.plots[0], pane)
      f.checkNote("new plot 1", "filtered", r.note, explains)
      doAssert explains.allIt("the raw trace against the raw reference" in it),
        "an Explain does not say the comparison is raw"
      true)
    step("filters off", proc (f: FrameInfo) =
      f.apply(Command(kind: ckProcessing, panel: MainPanel, processing: Processing())),
      proc (f: FrameInfo): bool =
        f.core.plots.len == 1 and not f.core.plots[0].waiting and
          f.core.plots[0].filters.len == 0)
    step("the long-name window closes", proc (f: FrameInfo) =
      f.apply(Command(kind: ckClosePlot, plot: f.core.plots[0].id)),
      proc (f: FrameInfo): bool = f.core.plots.len == 0)
    step("the short reference chosen again", proc (f: FrameInfo) =
      f.apply(Command(kind: ckSelectReference, refId: refId)),
      proc (f: FrameInfo): bool = f.core.chosenReference == refId)
    step("the vibrator's file", proc (f: FrameInfo) =
      f.apply(Command(kind: ckShowFile, panel: MainPanel, path: vib)),
      proc (f: FrameInfo): bool =
        let i = f.core.shownFile(f.core.findPanel(MainPanel))
        i >= 0 and f.core.sessions[i].path == vib and f.panel.laidOut)
    step("no reference chosen", proc (f: FrameInfo) =
      f.apply(Command(kind: ckSelectReference, refId: "")),
      proc (f: FrameInfo): bool = f.core.chosenReference.len == 0)
    # (the window id was used by earlier windows, whose size ImGui remembers: the vibrator window
    # is held at its default size, 780 x 980 points, as a new one opens)
    step("the default size", proc (f: FrameInfo) =
      forcedVibratorSize = (780'f32, 980'f32), after(2))
    step("open the vibrator signature", proc (f: FrameInfo) =
      let b = f.core.sessions[f.core.shownFile(f.core.findPanel(MainPanel))].base
      f.apply(Command(kind: ckOpenPlot, plotView: avVibrator,
        plotTraces: @[b, b + 1, b + 2, b + 3],
        plotParams: AnalysisParams(reactionMassKg: 3600, baseplateMassKg: 1800))),
      proc (f: FrameInfo): bool =
        f.core.plots.len == 1 and not f.core.plots[0].waiting and
          f.core.plots[0].result.problem.len == 0 and f.core.plots[0].result.plots.len == 4 and
          f.markOf("new plot 1.explain").size.x > 0)
    for (id, mark) in [("roles", "roles"), ("limits", "limits"), ("details", "details"),
        ("settings", "wheel"), ("freeze", "freeze")]:
      vibOptionTip(id, mark)
    click("new plot 1.roles")
    step("the roles opened", noop, proc (f: FrameInfo): bool =
      f.markOf("new plot 1.role Ref").size.x > 0)
    for (id, mark) in [("role.ref", "role Ref name"), ("roles.codes", "roles from codes"),
        ("role.gf", "role GF name"), ("polarity.gf", "polarity GF"), ("role.m", "role M name"),
        ("polarity.m", "polarity M"), ("role.b", "role B name"), ("swap", "swap")]:
      vibOptionTip(id, mark)
    click("new plot 1.verdict")
    step("the roles closed", noop, proc (f: FrameInfo): bool =
      f.markOf("new plot 1.role Ref").size.x == 0)
    click("new plot 1.wheel")
    step("the settings opened", noop, proc (f: FrameInfo): bool =
      f.markOf("new plot 1.reaction mass").size.x > 0)
    for (id, mark) in [("judge", "judge"), ("harmonics", "harmonics"),
        ("phase", "phase show"), ("top", "top frequency"), ("reaction", "reaction mass"),
        ("baseplate", "baseplate mass"), ("hundred", "force target"),
        ("hundred.set", "set hundred"), ("target", "target force"), ("reset", "reset")]:
      vibOptionTip(id, mark)
    vibOptionTip("units", "unit kg", 0)
    vibOptionTip("units", "unit lb", 1)
    click("new plot 1.verdict")
    step("the settings closed", noop, proc (f: FrameInfo): bool =
      f.markOf("new plot 1.reaction mass").size.x == 0)
    click("new plot 1.limits")
    step("the limits opened", noop, proc (f: FrameInfo): bool =
      f.markOf("new plot 1.qc window").size.x > 0)
    for (id, mark) in [("limit.avgphase", "qc box Average phase ≤"),
        ("limit.peakphase", "qc box Peak phase ≤"),
        ("limit.avgdistortion", "qc box Average distortion ≤"),
        ("limit.peakdistortion", "qc box Peak distortion ≤"),
        ("limit.avgforce", "qc box Average force ≥"), ("limit.peakforce",
            "qc box Peak force ≤"),
        ("limit.samesweep", "qc box Same sweep ≤"), ("limit.delay", "qc box Delay ≤"),
        ("qcwindow", "qc window")]:
      vibOptionTip(id, mark)
    click("new plot 1.verdict")
    step("the limits closed", noop, proc (f: FrameInfo): bool =
      f.markOf("new plot 1.qc window").size.x == 0)
    hoverAll("new plot 1", proc (f: FrameInfo): int = f.core.plots[0].result.plots.len,
      proc (f: FrameInfo; pane: int): string = f.core.explainPane(f.core.plots[0], pane),
      reach = true)
    # with Details the other ground force has its own force plot: its icon too (the window
    # then scrolls, so only the panes drawn on the screen are tried)
    step("Details on", proc (f: FrameInfo) =
      var p = f.core.plots[0].params
      p.details = true
      f.apply(Command(kind: ckPlotDisplay, plot: f.core.plots[0].id, plotParams: p)),
      proc (f: FrameInfo): bool =
        f.core.plots.len == 1 and not f.core.plots[0].waiting and
          f.core.plots[0].result.plots.len == 5 and f.markOf("new plot 1.explain").size.x > 0)
    hoverAll("new plot 1", proc (f: FrameInfo): int = f.core.plots[0].result.plots.len,
      proc (f: FrameInfo; pane: int): string = f.core.explainPane(f.core.plots[0], pane))
    step("the vibrator window closes", proc (f: FrameInfo) =
      f.apply(Command(kind: ckClosePlot, plot: f.core.plots[0].id)),
      proc (f: FrameInfo): bool = f.core.plots.len == 0)

    # --- Compare, and a reference's window
    step("the reference chosen again", proc (f: FrameInfo) =
      f.apply(Command(kind: ckSelectReference, refId: refId)),
      proc (f: FrameInfo): bool = f.core.chosenReference == refId)
    step("traces A and B", proc (f: FrameInfo) =
      let b = f.core.sessions[0].base
      f.apply(Command(kind: ckSetCompare, compareSlot: cwA, compareTrace: b))
      f.apply(Command(kind: ckSetCompare, compareSlot: cwB, compareTrace: b + 1)),
      proc (f: FrameInfo): bool =
        f.core.compareA.filled and f.core.compareB.filled and f.core.compareOpen and
          f.markOf("compare.explain 4").size.x > 0)
    proc compareTips() =
      for (id, mark) in [("swap", "swap"), ("clear.a", "clearA"), ("clear.b", "clearB"),
          ("clear.both", "clear"), ("difference", "difference"), ("shift.peak", "shiftPeak"),
          ("shift.typed", "shiftTyped"), ("shift.ms", "shiftMs"), ("match.rms", "matchRms"),
          ("flip", "flip"), ("from", "from"), ("to", "to"), ("whole", "whole"),
          ("phase", "phasePicture")]:
        reportTip("Compare", "compare", id, "compare." & mark)
    proc comparePhaseTips() =
      click("compare.phasePicture")
      for (id, label) in [("unwrapped", "Unwrapped"), ("magnitude", "Magnitude 0-180"),
          ("signed", "Signed +-180"), ("delay.removed", "Delay removed")]:
        reportTip("Compare", "compare", "phase." & id, "compare.phase.entry " & label)
      click("compare.phase.entry Signed +-180")
    compareTips()
    comparePhaseTips()
    step("the signed picture is chosen", noop, proc (f: FrameInfo): bool =
      $f.core.compareOptions.phasePicture == "Signed +-180")
    reportTip("Compare", "compare", "phase", "compare.phasePicture")
    proc comparePlot(mark: string; kind: PlotKind) =
      hover(mark, proc (f: FrameInfo): string = f.core.explainCompare(kind))
    step("Compare panes in state", noop, proc (f: FrameInfo): bool =
      let state = f.report("""{"parts":["compare"]}""")["compare"]
      for (key, kind) in [("signal", pkCompareSignal), ("spectrum", pkCompareSpectrum),
          ("phase", pkComparePhase), ("correlation", pkCompareCorrelation)]:
        doAssert state[key]["explain"].getStr == f.core.explainCompare(kind)
      true)
    comparePlot("compare.explain", pkCompareSignal)
    comparePlot("compare.explain 2", pkCompareSpectrum)
    comparePlot("compare.explain 3", pkComparePhase)
    comparePlot("compare.explain 4", pkCompareCorrelation)
    click("compare.clearB")
    step("only A remains", noop, proc (f: FrameInfo): bool =
      f.core.compareA.filled and not f.core.compareB.filled)
    compareTips()
    comparePhaseTips()
    click("compare.clear")
    step("the Compare slots are empty", noop, proc (f: FrameInfo): bool =
      not (f.core.compareA.filled or f.core.compareB.filled))
    compareTips()
    comparePhaseTips()
    step("Compare closes", proc (f: FrameInfo) =
      f.apply(Command(kind: ckCompareWindow, compareOpen: false)),
      proc (f: FrameInfo): bool = not f.core.compareOpen)
    step("view the reference", proc (f: FrameInfo) =
      f.apply(Command(kind: ckViewReference, refId: refId)), proc (f: FrameInfo): bool =
      f.core.refViews.len == 1 and not f.core.refViews[0].waiting and
        f.markOf("reference.view.explain 2").size.x > 0)
    hover("reference.view.explain", proc (f: FrameInfo): string =
      explain(pkReferenceSignal, refViewFacts(f.core.refViews[0])))
    hover("reference.view.explain 2", proc (f: FrameInfo): string =
      explain(pkReferenceSpectrum, refViewFacts(f.core.refViews[0])))
    step("reference panes in state", noop, proc (f: FrameInfo): bool =
      let w = f.core.refViews[0]
      let state = f.report("""{"parts":["references"]}""")["references"][0]
      doAssert state["id"].getInt == w.id
      doAssert state["signal"]["explain"].getStr == explain(pkReferenceSignal, refViewFacts(w))
      doAssert state["spectrum"]["explain"].getStr == explain(pkReferenceSpectrum, refViewFacts(w))
      true)
    step("the reference's window closes", proc (f: FrameInfo) =
      f.apply(Command(kind: ckCloseRefView, refWindow: f.core.refViews[0].id)),
      proc (f: FrameInfo): bool = f.core.refViews.len == 0)

    # --- the Generate dialog (a sweep), and the Headers window's graph
    click("menu.Project")
    click("menu.Generate a reference...")
    step("the dialog", noop, proc (f: FrameInfo): bool =
      f.markOf("generate.explain 2").size.x > 0 and f.markOf("generate.explain").size.x > 0)
    hoverHas("generate.explain", ["a linear sweep from", " Hz over ", "Shows: "])
    hoverHas("generate.explain 2", ["Amplitude in dB below its peak", "Reading it: "])
    step("Generate draws the named label", noop, proc (f: FrameInfo): bool =
      let window = igFindWindowByName("###generate-reference")
      let rect = f.markOf("generate.ok")
      let part = f.report("""{"parts":["generateOptions"]}"""){"generateOptions"}
      doAssert part != nil, "the named Generate read was refused"
      var label = ""
      for row in part["options"]:
        if row["id"].getStr == "generate.ok": label = row["label"].getStr
      doAssert window != nil and rect.size.x > 0 and label.len > 0
      let width = igCalcTextSize(label.cstring, nil, false, -1).x
      let scale = igGetIO_Nil().DisplayFramebufferScale.x
      let inset = ImVec2_c(x: (rect.size.x / scale - width) / 2, y: igGetStyle().FramePadding.y)
      doAssert drawsLabel(window.DrawList, rect, label, inset),
        "Generate button label differs from the named read: " & label
      true)
    for field in ["source", "name", "f1", "f2", "dt", "amplitude", "law", "shape", "taper0",
        "taper1", "phase", "filter.kind", "ok", "cancel"]:
      reportTip("Generate", "generate", field, "generate." & field)
    proc generateTip(field: string; mark = "") =
      let widget = if mark.len > 0: mark else: field
      reportTip("Generate", "generate", field, "generate." & widget)
    proc generateLengthTip(option: GenerateOption) =
      let mark = $option
      var cutFrames = 0
      step(mark & " tooltip includes the sample count", proc (f: FrameInfo) =
        let rect = f.markOf(mark)
        doAssert rect.size.x > 0, mark & " is not shown"
        f.moveMouse(rect.centre), proc (f: FrameInfo): bool =
        let dtMs = f.core.shownIntervalMs
        let words = if option == goLength:
          generateWords(option, 8000, (if dtMs > 0: dtMs else: 2.0))
        else:
          generateWords(option, f.core.shownLengthMs, dtMs)
        result = drawsTooltip(words.explain, mark, cutFrames))
    proc typeGenerateNumber(field, text: string) =
      click("generate." & field)
      step("type " & text & " in " & field, proc (f: FrameInfo) =
        f.pressKey(skCtrl, true, {smCtrl})
        f.typeText("a")
        f.pressKey(skCtrl, false)
        f.typeText(text)
        f.pressKey(skEnter, true)
        f.pressKey(skEnter, false), after(4))
    proc definitionChoices(kind: RefFilterKind) =
      let label = GenerateDefinitions[kind]
      click("generate.filter.by")
      step("Defined by offers " & label, noop, proc (f: FrameInfo): bool =
        let popup = igFindWindowByName("##Combo_00")
        doAssert popup != nil, "the Defined by entries are missing"
        let spacing = igGetStyle().ItemSpacing
        let inset = ImVec2_c(x: floor(spacing.x / 2), y: floor(spacing.y / 2))
        let rect = f.markOf("generate.filter.by " & label)
        doAssert rect.size.x > 0 and drawsLabel(popup.DrawList, rect, label, inset),
          "Defined by entry differs: " & label
        true)
      click("generate.filter.by " & label)
    generateLengthTip(goLength)
    click("generate.filter.kind")
    click("generate.filter.kind linear phase")
    generateTip("filter.by.linear", "filter.by")
    for field in ["taps", "high", "highslope", "low", "lowslope"]:
      generateTip("filter." & field)
    generateTip("filter.shift.linear", "filter.shift")
    var generateRefusalFrames = 0
    step("the disabled Generate button explains the draft refusal", proc (f: FrameInfo) =
      doAssert f.markOf("generate.message").size.x > 0, "the draft with zero taps was accepted"
      f.moveMouse(f.markOf("generate.ok").centre), proc (f: FrameInfo): bool =
      let problem = generateProblem(GeneratedReference(law: rlLinear, f1Hz: 8, f2Hz: 80,
        durationMs: 8000, dtMs: 2, taperShape: tpCos2, filter: RefFilter(kind: rfLinear)))
      doAssert problem.len > 0
      result = drawsTooltip(problem, "Generate draft refusal", generateRefusalFrames))
    typeGenerateNumber("filter.shift", "3")
    step("the calculated-delay button is shown", noop, proc (f: FrameInfo): bool =
      f.markOf("generate.filter.shiftcalc").size.x > 0)
    generateTip("filter.shiftcalc")
    click("generate.filter.shiftcalc")
    definitionChoices(rfLinear)
    click("generate.filter.by")
    click("generate.filter.by " & generateWords(goCoefficients).label)
    generateTip("filter.coef")
    click("generate.filter.by")
    click("generate.filter.by " & GenerateDefinitions[rfLinear])
    click("generate.filter.kind")
    click("generate.filter.kind minimum phase")
    generateTip("filter.by.minimum", "filter.by")
    generateTip("filter.family")
    for field in ["high", "highorder", "low", "loworder"]:
      generateTip("filter." & field)
    generateTip("filter.shift.minimum", "filter.shift")
    definitionChoices(rfMinimum)
    typeGenerateNumber("filter.high", "100")
    typeGenerateNumber("filter.highorder", "6")
    step("the suggested-delay button is in view", noop, proc (f: FrameInfo): bool =
      let button = f.markOf("generate.filter.usesuggested")
      let footer = f.markOf("generate.ok")
      let dialog = f.markOf("generate")
      result = button.size.x > 0 and button.centre.y < footer.pos.y
      if button.size.x > 0 and not result and wait mod 3 == 1:
        f.scrollWheel(vec2(dialog.pos.x + dialog.size.x / 4, dialog.centre.y), -3))
    generateTip("filter.usesuggested")
    click("generate.filter.family")
    click("generate.filter.family " & $rfChebyshev)
    generateTip("filter.ripple")
    click("generate.filter.kind")
    click("generate.filter.kind none")
    click("generate.law")
    click("generate.law " & $rlDbPerOctave)
    generateTip("boost")
    for (shape, field) in [(tpKaiser, "beta"), (tpGaussian, "sigma"), (tpPower, "exponent")]:
      click("generate.shape")
      click("generate.shape " & $shape)
      generateTip(field, "param")
    click("generate.source")
    click("generate.source 1")
    for field in ["record.kind", "record.n", "record.start", "record.phase"]:
      generateTip(field)
    generateLengthTip(goRecordLength)
    click("generate.cancel")
    step("the dialog closes", noop, proc (f: FrameInfo): bool =
      f.markOf("generate.explain").size.x == 0)
    click("headers.tab table")
    step("the table", noop, proc (f: FrameInfo): bool = f.markOf("table.row 0").size.x > 0)
    click("table.graph choice")
    click("table.graph keys.offset")
    step("the graph", noop, proc (f: FrameInfo): bool = f.markOf("table.explain").size.x > 0)
    hoverHas("table.explain", ["the column \"", "the record shown", "Reading it: "])
    const headersPart = """{"parts":["headers"]}"""
    var graph: TableView
    step("the drawn graph in state", noop, proc (f: FrameInfo): bool =
      graph = f.core.inspection.table
      let text = f.report(headersPart)["headers"]["table"]["explain"].getStr
      doAssert text == explain(pkHeaderGraph, graphFacts("Offset", "the record shown")), text
      true)
    proc headersTip(id, mark: string; field = "explain") =
      reportTip("Headers", "headers", id, mark, field)
    headersTip("table-scope.record", "table.scope record")
    headersTip("table-scope.file", "table.scope file")
    headersTip("table-fields", "table.columns")
    headersTip("table.graph", "table.graph choice")
    headersTip("table.find.value", "table.find value")
    click("table.columns")
    step("the Headers field chooser", noop,
      proc (f: FrameInfo): bool = f.markOf("table.chooser filter").size.x > 0)
    headersTip("table-fields.filter", "table.chooser filter")
    headersTip("table-fields.defaults", "table.chooser defaults")
    step("the field chooser closes", proc (f: FrameInfo) =
      let at = f.markOf("messages").centre
      f.moveMouse(at)
      f.pressMouse(at, true, 1)
      f.pressMouse(at, false, 1), proc (f: FrameInfo): bool =
        f.markOf("table.chooser").size.x == 0)
    reportTip("Headers", "headers", "table.sort", "table.header keys.record",
      leading = "keys.record\n")
    click("headers.tab summary")
    step("the Summary is drawn", noop,
      proc (f: FrameInfo): bool = f.markOf("headers.summary reopen").size.x > 0)
    headersTip("summary.reopen", "headers.summary reopen")
    click("headers.tab trace")
    step("the Trace tab is drawn", noop,
      proc (f: FrameInfo): bool = f.markOf("headers.follow").size.x > 0)
    headersTip("follow-pointer", "headers.follow")
    step("a trace is selected for the Headers tabs", proc (f: FrameInfo) =
      let shown = f.core.shownFile(f.core.findPanel(MainPanel))
      f.apply(Command(kind: ckSelect, traces: @[f.core.sessions[shown].base],
        mode: smReplace)), proc (f: FrameInfo): bool =
        f.markOf("headers.trace tab header").size.x > 0)
    step("the trace fields are ready", noop,
      proc (f: FrameInfo): bool = f.markOf("headers.trace find").size.x > 0)
    headersTip("find", "headers.trace find")
    click("headers.trace find")
    step("the Headers field filter has text", proc (f: FrameInfo) = f.typeText("time"),
      proc (f: FrameInfo): bool = f.markOf("headers.trace find clear").size.x > 0)
    headersTip("find.clear", "headers.trace find clear")
    click("headers.trace find clear")
    click("headers.trace tab data")
    headersTip("as-displayed", "headers.displayed")
    click("headers.tab summary")
    proc unseenGraph(f: FrameInfo): bool =
      if f.markOf("table.explain").size.x > 0: return false
      f.apply(Command(kind: ckInspect, inspect: {ipTable}, table: graph))
      if not f.core.inspection.answer.table.hasGraphFor(graph): return false
      doAssert not f.report(headersPart)["headers"]["table"].hasKey("explain"),
        "Headers explains a graph it did not draw"
      true
    step("Summary with a graph requested", noop, unseenGraph)
    step("closed Headers with a graph requested", proc (f: FrameInfo) = askClose(awHeaders),
      proc (f: FrameInfo): bool = f.markOf("headers").size.x == 0 and f.unseenGraph)
    step("closed Map in state", proc (f: FrameInfo) = askClose(awMap),
      proc (f: FrameInfo): bool =
      if f.markOf("map").size.x > 0: return false
      let map = f.report(viewParts)["map"]
      doAssert map["layers"].len > 0 and not map.hasKey("explain"),
        "a closed Map has an explanation"
      true)

    proc qualityTip(id, mark: string; field = "explain") =
      reportTip("Trace quality", "quality", id, mark, field)

    proc missingTip(id, mark: string; field = "explain") =
      reportTip("Missing traces", "missing", id, mark, field)

    step("show the shot file for Trace quality", proc (f: FrameInfo) =
      f.apply(Command(kind: ckShowFile, panel: MainPanel, path: land, listFolder: false)),
      proc (f: FrameInfo): bool =
      let shown = f.core.shownFile(f.core.findPanel(MainPanel))
      shown >= 0 and f.core.sessions[shown].diskPath == land)
    step("View > Grids", noop, viewReady("Grids", "menu.window.quality"))
    click("menu.window.quality")
    step("Trace quality is drawn", noop,
      proc (f: FrameInfo): bool = f.markOf("quality.tab File").size.x > 0)
    qualityTip("tab.file", "quality.tab File")
    step("Trace quality File is ready", noop,
      proc (f: FrameInfo): bool = f.markOf("quality.export").size.x > 0)
    qualityTip("file.add", "quality.addjob", "whyNot")
    qualityTip("export", "quality.export")
    qualityTip("statistics", "quality.statsbox")
    qualityTip("unread", "quality.unread")
    qualityTip("filter", "quality.filter")
    qualityTip("sort.line", "quality.header Line")
    click("quality.tab Folder")
    step("Trace quality Folder is drawn", noop,
      proc (f: FrameInfo): bool = f.markOf("quality.run").size.x > 0)
    qualityTip("folder", "quality.folderbutton")
    qualityTip("run", "quality.run", "whyNot")
    qualityTip("folder.add", "quality.addjob", "whyNot")
    qualityTip("untold", "quality.untold shot gathers")
    click("quality.tab Database")
    step("Trace quality Database is drawn", noop,
      proc (f: FrameInfo): bool = f.markOf("quality.db.receivers").size.x > 0)
    qualityTip("tab.database", "quality.tab Database")
    qualityTip("database.side", "quality.db.receivers")
    qualityTip("database.component", "quality.db.component All")
    qualityTip("database.sort", "quality.db.sort Station")
    # the page buttons are drawn once the project's records database holds counts
    createDir(fx.dir / "counts data")
    step("a project holds job counts", proc (f: FrameInfo) =
      f.apply(Command(kind: ckNewProject, projectPath: fx.dir / "counts job",
        dataFolders: @[fx.dir / "counts data"])),
      proc (f: FrameInfo): bool =
        result = f.core.project.dir == fx.dir / "counts job" and
          f.core.recordsFile.len > 0 and fileExists(f.core.recordsFile)
        if result: seedJobCounts(f.core.recordsFile))
    step("the Database page buttons are drawn", noop,
      proc (f: FrameInfo): bool = f.markOf("quality.db.export").size.x > 0)
    qualityTip("database.export", "quality.db.export")
    qualityTip("database.previous", "quality.db.previous", "whyNot")
    qualityTip("database.next", "quality.db.next", "whyNot")

    let missingSps = fx.mapSps()
    let missingX = fx.mapXps()
    let missingShot = fx.mapShotSegd(0, 2, {mdMissing})
    step("View > Grids", noop, viewReady("Grids", "menu.window.missing"))
    click("menu.window.missing")
    step("Missing traces File is drawn", noop,
      proc (f: FrameInfo): bool = f.markOf("missing.tab File").size.x > 0)
    missingTip("tab.file", "missing.tab File")
    click("missing.tab Folder")
    step("Missing traces Folder is drawn", noop,
      proc (f: FrameInfo): bool = f.markOf("missing.run").size.x > 0)
    missingTip("tab.folder", "missing.tab Folder")
    missingTip("folder", "missing.folderbutton")
    missingTip("subfolders", "missing.subfolders")
    missingTip("run", "missing.run", "whyNot")
    missingTip("untold", "missing.untold shot gathers")
    missingTip("folder.add", "missing.addjob", "whyNot")
    click("missing.tab Database")
    step("Missing traces Database is drawn", noop,
      proc (f: FrameInfo): bool = f.markOf("missing.db.allrows").size.x > 0)
    missingTip("tab.database", "missing.tab Database")
    missingTip("database.side", "missing.db.receivers")
    missingTip("database.allrows", "missing.db.allrows")
    missingTip("database.sort", "missing.db.sort Most missing")
    step("Missing traces Database has rows", noop,
      proc (f: FrameInfo): bool = f.markOf("missing.db.export").size.x > 0)
    missingTip("database.export", "missing.db.export")
    missingTip("database.previous", "missing.db.previous", "whyNot")
    missingTip("database.next", "missing.db.next", "whyNot")
    step("open a file and relations for Missing traces", proc (f: FrameInfo) =
      f.apply(Command(kind: ckLoadSurvey, paths: @[missingSps.s, missingSps.r, missingX]))
      f.apply(Command(kind: ckShowFile, panel: MainPanel, path: missingShot, listFolder: false)),
      proc (f: FrameInfo): bool =
        let shown = f.core.shownFile(f.core.findPanel(MainPanel))
        f.core.relationsLayer >= 0 and shown >= 0 and
          f.core.sessions[shown].diskPath == missingShot)
    click("missing.tab File")
    step("Missing traces File is ready", noop,
      proc (f: FrameInfo): bool = f.markOf("missing.export").size.x > 0)
    missingTip("file.add", "missing.addjob")
    click("missing.addjob")
    step("Missing traces Add job counts asks first", noop,
      proc (f: FrameInfo): bool = f.markOf("missing.addjob.confirm").size.x > 0)
    missingTip("add.confirm", "missing.addjob.confirm")
    missingTip("add.cancel", "missing.addjob.cancel")
    click("missing.addjob.cancel")
    missingTip("figures", "missing.stat Receiver stations expected by the X records.")
    missingTip("export", "missing.export")
    missingTip("statistics", "missing.statsbox")
    missingTip("skipped", "missing.skipped")
    missingTip("unmatched", "missing.unmatched")
    missingTip("filter", "missing.filter")
    missingTip("sort.receiver.line", "missing.header Receiver line")
    missingTip("sort.receiver.point", "missing.header Receiver point")
    missingTip("sort.missing", "missing.header Missing")
    step("Missing traces closes", proc (f: FrameInfo) = askClose(awMissing),
      proc (f: FrameInfo): bool = f.markOf("missing.tab File").size.x == 0)

    block signatureOptions:
      let dir = fx.dir / "signature"
      let job = fx.dir / "signature job"
      let dat = datFile(dir, "4321_0.dat")
      var sweep = SynthVib()
      sweep.header.sensitivity1 = 20
      sweep.header.sensitivity2 = 25
      let pilot = synthRef(sweep)
      sweep.data[vcReference] = pilot
      for channel in [vcBaseplateA, vcMassA, vcBaseplateB, vcMassB]:
        sweep.data[channel] = newSeq[int16](pilot.len)
        for i, sample in pilot:
          sweep.data[channel][i] = int16(round(-0.3 * float64(sample)))
      let signature = vibFile(dir, "0007.VIB", sweep)

      step("the signature project opens", proc (f: FrameInfo) =
        f.keepInMainWindow()
        f.apply(Command(kind: ckNewProject, projectPath: job, dataFolders: @[dir])),
        proc (f: FrameInfo): bool = f.core.project.dir == job)
      step("the signature pair is listed", proc (f: FrameInfo) =
        f.apply(Command(kind: ckBrowse, paths: @[dir])),
        proc (f: FrameInfo): bool =
          not f.core.fileList.scanning and f.core.fileList.entries.len == 2)
      step("the signature file opens", proc (f: FrameInfo) =
        f.apply(Command(kind: ckShowFile, panel: MainPanel, path: signature)),
        proc (f: FrameInfo): bool =
          f.core.sessions.len == 1 and f.core.sessions[0].path == signature)
      step("the paired signature is judged", proc (f: FrameInfo) =
        f.apply(Command(kind: ckOpenPlot, plotView: avVibrator,
          plotTraces: @[f.core.sessions[0].base])),
        proc (f: FrameInfo): bool =
          if f.core.plots.len == 0 or f.core.plots[0].waiting: return false
          let answer = f.core.plots[0].result
          doAssert answer.vibJudged, "the paired signature is not judged: " & signature
          doAssert answer.polarity.kind == pkOpposite,
            "the paired signature's polarity is not opposite: " & signature
          doAssert "the .dat of this sweep" in answer.controllerNote,
            "the controller note does not name the .dat: " & dat
          result = true)
      vibOptionTip("roles.link", "reverse")
      click("new plot 1.wheel")
      step("the signature wheel opens", noop, proc (f: FrameInfo): bool =
        f.markOf("new plot 1.advanced").size.x > 0)
      click("new plot 1.advanced")
      var expected = ""
      step("Vibrator advanced note matches the named read", proc (f: FrameInfo) =
        let words = f.vibOptionExplain("advanced")
        doAssert words.len > 0, "no explanation for advanced"
        expected = words,
        proc (f: FrameInfo): bool = f.drawsAdvancedNote(expected))
      step("the job weight boxes are enabled", noop, proc (f: FrameInfo): bool =
        let reply = f.report("""{"parts":["vibratorOptions"]}""")
        for row in reply["vibratorOptions"]["options"]:
          if row["id"].getStr == "vibrator.1.job.holddown":
            doAssert row["available"].getBool, "the job weight rows are not available"
            doAssert row["explain"].getStr != NeedProjectWeights,
              "the job weight rows ask for a project: the signature project is not writable"
            return true
        doAssert false, "the read has no job.holddown row")
      for (id, mark) in [("forcescale", "force scale"), ("job.holddown", "job weight Hold-down"),
          ("job.baseplate", "job weight Baseplate"), ("job.reaction", "job weight Reaction mass"),
          ("set", "set label"), ("set.b", "set B"), ("set.a", "set A")]:
        vibOptionTip(id, mark)
      vibOptionTip("units", "job.unit kg", 0)
      vibOptionTip("units", "job.unit lb", 1)
      step("the signature wheel closes", proc (f: FrameInfo) =
        f.pressKey(skEscape, true)
        f.pressKey(skEscape, false), proc (f: FrameInfo): bool =
          f.markOf("new plot 1.advanced").size.x == 0)
      step("View > Windows", noop, viewReady("Windows", "menu.window.headers"))
      click("menu.window.headers")
      step("the signature partner button is drawn", noop,
        proc (f: FrameInfo): bool = f.markOf("headers.summary pair").size.x > 0)
      headersTip("summary.pair", "headers.summary pair")
      click("headers.summary pair")
      step("the signature partner is shown", noop, proc (f: FrameInfo): bool =
        let shown = f.core.shownFile(f.core.findPanel(MainPanel))
        shown >= 0 and f.core.sessions[shown].path == dat)
      step("the floating signature plot closes", proc (f: FrameInfo) =
        f.apply(Command(kind: ckClosePlot, plot: f.core.plots[0].id)),
        proc (f: FrameInfo): bool = f.core.plots.len == 0)

    let manySets = fx.manySetsSegd(65)
    step("show a record with two pages of channel sets", proc (f: FrameInfo) =
      f.apply(Command(kind: ckShowFile, panel: MainPanel, path: manySets, listFolder: false)),
      proc (f: FrameInfo): bool =
        let shown = f.core.shownFile(f.core.findPanel(MainPanel))
        shown >= 0 and f.core.sessions[shown].path == manySets)
    click("headers.tab file")
    step("the Channel sets tab is ready", noop,
      proc (f: FrameInfo): bool = f.markOf("headers.file tab Channel sets").size.x > 0)
    click("headers.file tab Channel sets")
    step("the first page of sets is drawn", noop,
      proc (f: FrameInfo): bool = f.markOf("headers.sets st1cs1.channelType 0").size.x > 0)
    headersTip("sets.previous", "headers.sets previous")
    headersTip("sets.next", "headers.sets next")
    # the Text header template editor, in a project that can keep templates (last: a new
    # project closes the shown file the steps above need)
    step("a project keeps templates", proc (f: FrameInfo) =
      f.apply(Command(kind: ckNewProject, projectPath: fx.dir / "text job",
        dataFolders: @[textData])),
      proc (f: FrameInfo): bool = f.core.project.dir == fx.dir / "text job")
    step("the Output fixture is shown", proc (f: FrameInfo) =
      f.apply(Command(kind: ckBrowse, paths: @[textData], showFirst: true)),
      proc (f: FrameInfo): bool =
        let shown = f.core.shownFile(f.core.findPanel(MainPanel))
        shown >= 0 and f.core.sessions[shown].path == textData / "shots.sgy")
    step("the SEG-Y format is held", proc (f: FrameInfo) =
      f.apply(Command(kind: ckWindows, window: widOutput,
        windowPatch: WindowPatch(output: OutputPatch(format: some(okSegy))))),
      proc (f: FrameInfo): bool = f.core.windows.output.format == okSegy)
    click("menu.File")
    click("menu.Output...")
    step("the Text header edit button is live", noop, proc (f: FrameInfo): bool =
      f.markOf("output.text.edit").size.x > 0 and f.markNames("output.text.edit.dim").len == 0)
    click("output.text.edit")
    step("the Text header editor is drawn", noop, proc (f: FrameInfo): bool =
      f.markOf("output.text.window").size.x > 0 and f.markOf("output.text.lines").size.x > 0)
    for (id, mark) in [("name", "output.text.name"), ("charset.ebcdic",
        "output.text.charset EBCDIC"), ("charset.ascii", "output.text.charset ASCII"), ("lines",
            "output.text.lines"),
        ("insert", "output.text.insert"), ("import", "output.text.import")]:
      reportTip("Text header", "outputText", id, mark)
    click("output.text.name")
    step("the name box has the keyboard", noop, proc (f: FrameInfo): bool = f.typing)
    step("a name is typed", proc (f: FrameInfo) = f.typeText("Survey"),
      proc (f: FrameInfo): bool = f.markOf("output.text.name Survey").size.x > 0)
    click("output.text.lines")
    step("the lines box has the keyboard", noop, proc (f: FrameInfo): bool = f.typing)
    step("a line is typed", proc (f: FrameInfo) = f.typeText("C 1 FROM shots"),
      proc (f: FrameInfo): bool = f.markNames("output.text.save.dim").len == 0)
    for (id, mark) in [("save", "output.text.save"), ("save.new", "output.text.savenew"),
        ("cancel", "output.text.cancel")]:
      reportTip("Text header", "outputText", id, mark)
    block:
      var cutFrames = 0
      step("Text header delete tooltip says no template is kept", proc (f: FrameInfo) =
        let rect = f.markOf("output.text.delete")
        doAssert rect.size.x > 0, "output.text.delete is not shown"
        f.moveMouse(rect.centre),
        proc (f: FrameInfo): bool = drawsTooltip(NothingToDelete, "Text header delete", cutFrames))
    click("output.text.import")
    step("the text fixture is imported", noop, proc (f: FrameInfo): bool =
      f.markOf("output.text.import.undo").size.x > 0)
    reportTip("Text header", "outputText", "import.undo", "output.text.import.undo")
    step("the text catalog fills", proc (f: FrameInfo) =
      for i in 0 ..< MaxOutputTexts:
        f.apply(Command(kind: ckOutputText, textAction: otaSave,
          textTemplate: OutputText(name: "Template " & $i, encoding: teAscii, lines: @["C01"]))),
      proc (f: FrameInfo): bool = f.core.outputTextsInEffect.len == MaxOutputTexts)
    reportTip("Text header", "outputText", "save.new", "output.text.savenew", "whyNot")
    click("output.text.cancel")
    step("a kept template is chosen", proc (f: FrameInfo) =
      f.apply(Command(kind: ckOutputText, textAction: otaChoose,
        textTemplate: OutputText(name: "Template 0"))),
      proc (f: FrameInfo): bool =
        f.markOf("output.text.window").size.x == 0 and f.core.outputTextInEffect == "Template 0")
    click("output.text.edit")
    step("the kept template is loaded", noop, proc (f: FrameInfo): bool =
      f.markOf("output.text.name Template 0").size.x > 0)
    reportTip("Text header", "outputText", "save", "output.text.save")
    reportTip("Text header", "outputText", "delete", "output.text.delete")
    click("output.text.cancel")
    step("the Text header editor closes", noop, proc (f: FrameInfo): bool =
      f.markOf("output.text.window").size.x == 0)
    click("output.binary.edit")
    step("the binary editor shows a value", noop, proc (f: FrameInfo): bool =
      f.markNames("output.binary.shown jobId ").len == 1)
    step("the Value column matches the named read", proc (f: FrameInfo) =
      let window = igFindWindowByName(BinaryWindowTitle.cstring)
      doAssert window != nil, "the Binary header editor is not shown"
      let table = igTableFindByID(window.ImGuiWindow_GetID_Str("##binary.table", nil))
      doAssert table != nil, "the Binary header table is not shown"
      let label = $igTableGetColumnName_TablePtr(table, 2)
      let options = f.report("""{"parts":["outputBinaryOptions"]}""")[
        "outputBinaryOptions"]["options"]
      for row in options:
        if row["id"].getStr == "outputBinary.value":
          doAssert label == row["label"].getStr,
            "Binary header Value label differs from the named read: " & label
          return
      doAssert(false, "the named read has no Binary header Value row"), after(2))
    block:
      var cutFrames = 0
      step("the shown binary value draws its tooltip", proc (f: FrameInfo) =
        let mark = f.markNames("output.binary.shown jobId ")[0]
        f.moveMouse(f.markOf(mark).centre),
        proc (f: FrameInfo): bool = drawsTooltip(BinShownTip, "Binary shown value", cutFrames))
    for (id, mark) in [("name", "output.binary.name"), ("filter", "output.binary.filter"),
        ("onlyset", "output.binary.onlyset"), ("value", "output.binary.value jobId")]:
      reportTip("Binary header", "outputBinary", id, mark)
    click("output.binary.name")
    step("the binary name box has the keyboard", noop, proc (f: FrameInfo): bool = f.typing)
    step("a binary name is typed", proc (f: FrameInfo) = f.typeText("Survey set"),
      proc (f: FrameInfo): bool = f.markNames("output.binary.save.dim").len == 0)
    proc binaryButtonLabels(f: FrameInfo) {.nimcall.} =
      let window = igFindWindowByName(BinaryWindowTitle.cstring)
      doAssert window != nil, "the Binary header editor is not shown"
      let part = f.report("""{"parts":["outputBinaryOptions"]}""")["outputBinaryOptions"]
      for (id, mark) in [("save", "save"), ("save.new", "savenew"), ("delete", "delete"),
          ("cancel", "cancel")]:
        let rect = f.markOf("output.binary." & mark)
        var label = ""
        for row in part["options"]:
          if row["id"].getStr == "outputBinary." & id:
            label = row["label"].getStr
        doAssert rect.size.x > 0 and label.len > 0, "the Binary header " & id & " button is missing"
        doAssert drawsLabel(window.DrawList, rect, label),
          "Binary header " & id & " label differs from the named read: " & label
    step("the binary button labels match the named read", binaryButtonLabels, after(2))
    for (id, mark) in [("save", "output.binary.save"), ("save.new", "output.binary.savenew"),
        ("cancel", "output.binary.cancel")]:
      reportTip("Binary header", "outputBinary", id, mark)
    block:
      var cutFrames = 0
      step("Binary header delete tooltip says no set is kept", proc (f: FrameInfo) =
        let rect = f.markOf("output.binary.delete")
        doAssert rect.size.x > 0, "output.binary.delete is not shown"
        f.moveMouse(rect.centre),
        proc (f: FrameInfo): bool =
          drawsTooltip(BinNothingToDelete, "Binary header delete", cutFrames))
    click("output.binary.save")
    step("the saved binary set is chosen", noop, proc (f: FrameInfo): bool =
      f.markOf("output.binary.cancel").size.x == 0 and f.core.outputBinaryInEffect == "Survey set")
    click("output.binary.edit")
    step("the chosen binary set is loaded", noop, proc (f: FrameInfo): bool =
      f.markOf("output.binary.name Survey set").size.x > 0)
    reportTip("Binary header", "outputBinary", "delete", "output.binary.delete")
    click("output.binary.delete")
    step("the binary set is deleted", noop, proc (f: FrameInfo): bool =
      f.markOf("output.binary.cancel").size.x == 0 and f.core.outputBinariesInEffect.len == 0)
    click("output.changeSource")
    step("only the shown fixture is ticked", noop, proc (f: FrameInfo): bool =
      f.markOf("output.ready").size.x > 0 and
        f.markNames("output.file ") == @["output.file shots.sgy on"])
    click("output.changeDest")
    step("the fixture is ready to write", noop, proc (f: FrameInfo): bool =
      revealOutput("output.run", f))
    reportTip("Output", "output", "run", "output.run")
    click("output.run")
    step("the fixture is written", noop, proc (f: FrameInfo): bool =
      let summary = f.markNames("output.summary ")
      if summary.len == 0: return false
      doAssert summary == @["output.summary 1 0 0"], $summary & ": " & $f.markNames("output.row ")
      result = true)
    # Headers beside Output narrows the results' Outcome column to 53 px (the failing layout).
    # The menu item toggles, so Headers is closed first, then opened from the menu.
    step("Headers is closed before the results", proc (f: FrameInfo) = askClose(awHeaders),
      proc (f: FrameInfo): bool = f.markOf("headers").size.x == 0)
    step("View > Windows", noop, viewReady("Windows", "menu.window.headers"))
    click("menu.window.headers")
    step("Headers is drawn beside the results", noop, proc (f: FrameInfo): bool =
      f.markOf("headers").size.x > 0)
    step("Headers is closed for the results", proc (f: FrameInfo) = askClose(awHeaders),
      proc (f: FrameInfo): bool = f.markOf("headers").size.x == 0)
    step("the results headers are visible", noop, proc (f: FrameInfo): bool =
      revealOutput("output.results.file", f))
    # A column whose label does not fit inside its cell padding clips the label, and ImGui then
    # draws the label as a tooltip of its own beside the help: the 53 px Outcome column held a
    # 48 px label that the 8 px of padding left 45 px for.
    step("the five results labels are drawn whole", noop, proc (f: FrameInfo): bool =
      result = true
      let pad = igGetStyle().CellPadding.x * 2
      for (column, label) in [("file", ColFile), ("outcome", ColOutcome),
          ("written", ColWritten), ("dropped", ColDropped), ("notes", ColNotes)]:
        let rect = f.markOf("output.results." & column)
        if rect.size.x <= 0 or rect.size.x - pad < igCalcTextSize(label.cstring, nil, false, -1).x:
          return false)
    for column in ["file", "outcome", "written", "dropped", "notes"]:
      let id = "results." & column
      reportTip("Output", "output", id, "output." & id)

    click("menu.Project")
    click("menu.Program settings...")
    step("all Settings sections fit", proc (f: FrameInfo) =
      igSetWindowSize_Str("###settings", ImVec2_c(x: 660, y: 850), ImGui_Cond_Always.cint),
      proc (f: FrameInfo): bool =
        f.markOf("settings.agent write").pos.y in 100'f32..900'f32)
    proc settingsTip(id, mark: string) =
      reportTip("Settings", "settings", id, "settings." & mark, rowId = id)
    for (id, mark) in [("settings.units", "units"), ("settings.unit.metric", "unit Metric"),
        ("settings.unit.imperial", "unit Imperial"), ("settings.threads", "threads choice"),
        ("noise.choice", "noise choice auto"), ("settings.noise.choice.time", "noise choice time"),
        ("noise.edge-ms", "noise time"), ("settings.noise.choice.radius", "noise choice radius"),
        ("noise.radius", "noise radius"), ("settings.noise.steps", "noise choice steps"),
        ("settings.noise.steps.count", "noise steps"), ("settings.noise.all-lines",
            "noise all lines"),
        ("settings.noise.fallback", "noise fallback steps"),
        ("settings.noise.template-only", "noise template only")]:
      settingsTip(id, mark)
    for level in ["look", "change", "keep", "write"]:
      settingsTip("settings.agent." & level, "agent " & level)
    click("settings.threads choice")
    settingsTip("settings.threads.0", "threads auto")
    for n in 1..<MaxItemThreads:
      settingsTip("settings.threads." & $n, "threads " & $n)
    step("the thread menu scrolls to the last entry", proc (f: FrameInfo) =
      f.scrollWheel(f.markOf("settings.threads " & $(MaxItemThreads - 1)).centre, -2), after(6))
    settingsTip("settings.threads." & $MaxItemThreads, "threads " & $MaxItemThreads)
    click("settings.threads 2")

    click("menu.Project")
    click("menu.Project settings...")
    step("the Project window is drawn", proc (f: FrameInfo) =
      igSetWindowSize_Str("###project", ImVec2_c(x: 760, y: 900), ImGui_Cond_Always.cint),
      proc (f: FrameInfo): bool = f.markOf("project.sensors").size.x > 0)
    proc projectReach(mark: string; top = false) =
      ## Scrolls the window until `mark` is in view; with `top`, near its top, so that what
      ## follows it is in view too.
      step("scroll the Project window to " & mark, noop, proc (f: FrameInfo): bool =
        let w = f.markOf("project")
        let r = f.markOf(mark)
        if w.size.x <= 0 or r.size.x <= 0: return false
        let y = r.centre.y
        let low = if top: w.pos.y + 220 else: w.pos.y + w.size.y - 120
        if y > low or y < w.pos.y + 90:
          # at the end of the content the wheel moves nothing: take what is inside
          if wait > 40 and y < w.pos.y + w.size.y - 12 and y > w.pos.y + 40: return true
          if wait mod 4 == 1:
            f.moveMouse(w.centre)
            f.scrollWheel(w.centre, if y > low: -3 else: 3)
          return false
        true)
    proc projectOpen(header, inside: string) =
      projectReach(header, top = true)
      step("open " & header, noop, proc (f: FrameInfo): bool =
        if f.markOf(inside).size.x > 0: return true
        let at = f.markOf(header).centre
        if wait mod 6 == 1: f.moveMouse(at)
        elif wait mod 6 == 4:
          f.pressMouse(at, true, 1)
          f.pressMouse(at, false, 1))
    proc projectTip(id, mark: string) =
      projectReach(mark)
      reportTip("Project", "project", id, mark, rowId = id)
    # the Job counts section first: closed, the others leave its contents in view
    projectOpen("project.job", "project.job.kind.shot")
    for (id, mark) in [("project.job.kind.shot", "project.job.kind.shot"),
        ("project.job.kind.receiver", "project.job.kind.receiver"),
        ("project.job.clear", "project.job.clear")]:
      projectTip(id, mark)
    projectOpen("project.crs", "project.crs.change")
    projectTip("project.crs.change", "project.crs.change")
    click("project.crs.change")
    step("the coordinate chooser is open", noop, proc (f: FrameInfo): bool =
      f.markOf("crs.query").size.x > 0 and f.markOf("crs.ok").size.x > 0)
    for (id, mark) in [("query", "crs.query"), ("projected", "crs.projected"),
        ("geographic", "crs.geographic"), ("deprecated", "crs.deprecated"),
        ("grids.open", "crs.grids.open"), ("ok", "crs.ok"), ("cancel", "crs.cancel")]:
      reportTip("CRS", "crs", id, mark)
    step("the chooser's labels are the table's", noop, proc (f: FrameInfo): bool =
      let window = igFindWindowByName("###crs.chooser")
      if window == nil: return false
      let part = f.report("""{"parts":["crsOptions"]}""")["crsOptions"]
      let style = igGetStyle()
      let pad = style.FramePadding
      let checkbox = ImVec2_c(x: igGetFrameHeight() + style.ItemInnerSpacing.x, y: pad.y)
      let scale = igGetIO_Nil().DisplayFramebufferScale.x
      for (id, mark, kind) in [
          ("crs.query", "crs.query", "pad"),
          ("crs.projected", "crs.projected", "box"),
          ("crs.geographic", "crs.geographic", "box"),
          ("crs.deprecated", "crs.deprecated", "box"),
          ("crs.grids.open", "crs.grids.open", "pad"),
          ("crs.ok", "crs.ok", "centre"),
          ("crs.cancel", "crs.cancel", "centre")]:
        var want = ""
        for row in part["options"]:
          if row["id"].getStr == id: want = row["label"].getStr
        let rect = f.markOf(mark)
        doAssert want.len > 0 and rect.size.x > 0, id
        let textW = igCalcTextSize(want.cstring, nil, false, -1).x
        let inset = case kind
          of "box": checkbox
          of "pad": pad
          else: ImVec2_c(x: (rect.size.x / scale - textW) / 2, y: pad.y)
        doAssert drawsLabel(window.DrawList, rect, want, inset),
          id & " label differs from the named read: " & want
      true)
    when HaveCoords:
      click("crs.query")
      step("coordinate catalog search results appear", proc (f: FrameInfo) =
        f.typeText("texas south central"),
        proc (f: FrameInfo): bool = f.markOf("crs.row.first").size.x > 0)
      step("the Code column matches the named read", proc (f: FrameInfo) =
        let window = igFindWindowByName("###crs.chooser")
        doAssert window != nil, "the coordinate chooser is missing"
        let table = igTableFindByID(window.ImGuiWindow_GetID_Str("##crslist", nil))
        doAssert table != nil, "the coordinate catalog is missing"
        let label = $igTableGetColumnName_TablePtr(table, 0)
        let part = f.report("""{"parts":["crsOptions"]}""")["crsOptions"]
        var want = ""
        for row in part["options"]:
          if row["id"].getStr == "crs.result": want = row["label"].getStr
        doAssert(label == "Code" and label == want,
          "crs.result label differs from the named read: " & want), after(2))
      reportTip("CRS", "crs", "result", "crs.row.first")
    click("crs.cancel")
    step("the coordinate chooser is closed", noop, proc (f: FrameInfo): bool =
      f.markOf("crs.query").size.x == 0)
    projectOpen("project.sensors", "project.amplitude.counts")
    for (id, mark) in [("project.amplitude.counts", "project.amplitude.counts"),
        ("project.amplitude.volts", "project.amplitude.volts"),
        ("project.amplitude.physical", "project.amplitude.physical units")]:
      projectTip(id, mark)
    projectOpen("project.qclimits", "project.qc.clipRun")
    for (id, mark) in [("project.qc.clip-run", "project.qc.clipRun"),
        ("project.qc.clip-tolerance", "project.qc.clipTolerance"),
        ("project.qc.spike-factor", "project.qc.spikeFactor"),
        ("project.qc.spike-half-window", "project.qc.spikeHalfWindow"),
        ("project.qc.dc-ratio", "project.qc.dcRatio"),
        ("project.qc.outlier-z", "project.qc.outlierZ"),
        ("project.qc.noise.choice.auto", "project.qc.noise choice auto"),
        ("project.qc.noise.choice.time", "project.qc.noise choice time"),
        ("project.qc.noise.choice.radius", "project.qc.noise choice radius"),
        ("project.qc.noise.choice.steps", "project.qc.noise choice steps"),
        ("project.qc.noise.fallback", "project.qc.noiseSteps"),
        ("project.qc.noise.all-lines", "project.qc.noise all lines"),
        ("project.qc.noise.template-only", "project.qc.noise template only"),
        ("project.qc.tolerance", "project.qc.toleranceValue"),
        ("project.qc.min-snr", "project.qc.minSnrDb")]:
      projectTip(id, mark)
    projectTip("project.adddata", "project.adddata")

    # Keep the draft path short enough for Remove to fit at the window's default width.
    step("browse the New project data folder", proc (f: FrameInfo) =
      f.apply(Command(kind: ckBrowse, paths: @[land.parentDir], showFirst: false)),
      proc (f: FrameInfo): bool = f.core.fileList.folder == land.parentDir)
    click("menu.Project")
    click("menu.New project...")
    step("the New project window is drawn and in front", proc (f: FrameInfo) =
      igSetWindowFocus_Str("###newproject"), proc (f: FrameInfo): bool =
      f.markOf("newproject.make").size.x > 0)
    proc newProjectLabels(f: FrameInfo) {.nimcall.} =
      let window = igFindWindowByName("###newproject")
      doAssert window != nil, "the New project window is not shown"
      let part = f.report("""{"parts":["projectOptions"]}""")["projectOptions"]
      let style = igGetStyle()
      let pad = style.FramePadding
      let checkbox = ImVec2_c(x: igGetFrameHeight() + style.ItemInnerSpacing.x, y: pad.y)
      for (suffix, mark, prefix, inset) in [
          ("name", "name.label", "", ImVec2_c()),
          ("place", "place.label", "", ImVec2_c()),
          ("remove", "remove.0", "", ImVec2_c(x: pad.x)),
          ("adddata", "adddata", IconOpenFolder & "  ", pad),
          ("presets", "presets", "", checkbox),
          ("make", "make", "", pad),
          ("cancel", "cancel", "", pad)]:
        let id = "project.new." & suffix
        var want = ""
        for row in part["options"]:
          if row["id"].getStr == id:
            want = row["label"].getStr
            doAssert row["value"] == %"", id & " exposed the user's draft"
        let rect = f.markOf("newproject." & mark)
        doAssert rect.size.x > 0 and want.len > 0, "the New project " & id & " is missing"
        doAssert drawsLabel(window.DrawList, rect, prefix & want, inset),
          "New project " & id & " label differs from the named read: " & want
    step("the New project labels match the named read", newProjectLabels, after(2))
    for (suffix, mark) in [("name", "name"), ("place", "place"), ("remove", "remove.0"),
        ("adddata", "adddata"), ("presets", "presets"), ("make", "make"), ("cancel", "cancel")]:
      let id = "project.new." & suffix
      reportTip("New project", "project", id, "newproject." & mark, rowId = id)
    click("newproject.remove.0")
    step("Remove takes the data folder out of the draft", noop,
      proc (f: FrameInfo): bool = f.projectWindows.data.len == 0)

    click("newproject.cancel")
    step("archive waveform", proc (f: FrameInfo) =
      f.apply(Command(kind: ckGenerateReference, refGenerate: GeneratedReference(
        name: "Archive sweep", law: rlLinear, f1Hz: 8, f2Hz: 40, durationMs: 400,
        dtMs: 2, amplitude: 1))), proc (f: FrameInfo): bool =
      f.core.references.entries.len > 0)
    step("View > Grids", noop, viewReady("Grids", "menu.Reference archive..."))
    click("menu.Reference archive...")
    step("the archive headers use the shared words", noop, proc (f: FrameInfo): bool =
      const prefix = "references.table.id."
      let names = f.markNames(prefix)
      doAssert names.len == 1, "the reference archive table is missing"
      let table = igTableFindByID(ImGuiID(parseUInt(names[0][prefix.len..^1])))
      doAssert table != nil, "the reference archive table is missing"
      doAssert $igTableGetColumnName_TablePtr(table, 0) == ReferenceWords[roRadio].label
      doAssert $igTableGetColumnName_TablePtr(table, 1) == ReferenceWords[roName].label
      for header in ReferenceSortHeader:
        let label = $igTableGetColumnName_TablePtr(table, cint(header.ord + 2))
        if label != $header:
          referenceLabelFailures.add "Archive header draws " & label & " instead of " & $header
      true)
    step("archive action labels", noop, proc (f: FrameInfo): bool =
      let window = igFindWindowByName("###refs")
      let part = f.report("""{"parts":["referenceOptions"]}""")["referenceOptions"]
      let scale = igGetIO_Nil().DisplayFramebufferScale.x
      for i, action in ["use", "view", "rename", "delete", "compareA", "compareB"]:
        let label = part["options"][i]["label"].getStr
        let rect = f.markOf("references.act." & action)
        let width = igCalcTextSize(label.cstring, nil, false, -1).x
        let inset = ImVec2_c(x: (rect.size.x / scale - width) / 2, y: igGetStyle().FramePadding.y)
        doAssert drawsLabel(window.DrawList, rect, label, inset), action & " archive label"
      true)
    reportTip("Archive", "reference", "none", "references.none")
    reportTip("Archive", "reference", "radio", "references.use.0")
    click("references.row.0")
    reportTip("Archive", "reference", "use", "references.act.use")
    click("references.act.use")
    reportTip("Archive", "reference", "chosen", "references.use.0")
    for (id, mark) in [("view", "view"), ("rename", "rename"), ("delete", "delete"),
        ("compare.a", "compareA"), ("compare.b", "compareB")]:
      reportTip("Archive", "reference", id, "references.act." & mark)
    click("references.act.delete")
    reportTip("Archive", "reference", "confirm.delete", "references.confirm.delete")
    reportTip("Archive", "reference", "confirm.cancel", "references.confirm.cancel")
    click("references.confirm.cancel")
    click("references.act.rename")
    reportTip("Archive", "reference", "name", "references.rename")

    proc referenceButton(id, mark: string) =
      step(id & " draws the named label", noop, proc (f: FrameInfo): bool =
        let windowId = if id == "fix": "###refview-" & $f.core.refViews[0].id
                       else: "###reference-index-overwrite"
        let window = igFindWindowByName(windowId.cstring)
        let rect = f.markOf(mark)
        doAssert window != nil and rect.size.x > 0, "missing " & id
        let rows = f.report("""{"parts":["referenceOptions"]}""")["referenceOptions"]["options"]
        var want = ""
        for row in rows:
          if row["id"].getStr == "reference." & id: want = row["label"].getStr
        let width = igCalcTextSize(want.cstring, nil, false, -1).x
        let scale = igGetIO_Nil().DisplayFramebufferScale.x
        let inset = ImVec2_c(x: (rect.size.x / scale - width) / 2, y: igGetStyle().FramePadding.y)
        doAssert want.len > 0 and drawsLabel(window.DrawList, rect, want, inset),
          id & " label differs from the named read: " & want
        true)
      reportTip("Reference", "reference", id, mark)

    const ruleName = "Record rule"
    step("a record is open and a record rule is stored", proc (f: FrameInfo) =
      f.apply(Command(kind: ckShowFile, panel: MainPanel, path: land, listFolder: false))
      f.apply(Command(kind: ckPilotReference, refFromRecord: PilotRule(
        name: ruleName, trace: 1, spanMs: 20))), proc (f: FrameInfo): bool =
      let shown = f.core.shownFile(f.core.findPanel(MainPanel))
      shown >= 0 and f.core.sessions[shown].diskPath == land and
        f.core.references.findName(ruleName) >= 0)
    step("the record rule view offers a fixed reference", proc (f: FrameInfo) =
      let i = f.core.references.findName(ruleName)
      f.apply(Command(kind: ckViewReference, refId: f.core.references.entries[i].id)),
      proc (f: FrameInfo): bool = f.markOf("reference.view.fix").size.x > 0)
    referenceButton("fix", "reference.view.fix")
    step("the damaged index asks for confirmation", proc (f: FrameInfo) =
      writeFile(indexPath(f.core.referencesHome), "this is not nif")
      f.apply(Command(kind: ckGenerateReference, refGenerate: GeneratedReference(
        name: "Another sweep", law: rlLinear, f1Hz: 8, f2Hz: 40, durationMs: 400,
        dtMs: 2, amplitude: 1))), proc (f: FrameInfo): bool =
      f.markOf("references.overwrite").size.x > 0)
    referenceButton("overwrite.ok", "references.overwrite.overwrite")
    referenceButton("overwrite.cancel", "references.overwrite.cancel")
    click("references.overwrite.cancel")

    let sliceJob = fx.dir / "slice job"
    step("a project for slicing", proc (f: FrameInfo) =
      f.apply(Command(kind: ckNewProject, projectPath: sliceJob, dataFolders: @[recordings])),
      proc (f: FrameInfo): bool = f.core.project.dir == sliceJob and f.core.projectOpening.len == 0)
    step("a shot log for slicing", proc (f: FrameInfo) =
      f.apply Command(kind: ckImportShotLog, logPath: logPath, logMap: shotMap, logMapped: true)
      f.apply Command(kind: ckOutputText, textAction: otaSave, textTemplate: OutputText(
        name: "Survey", encoding: teAscii, lines: @["SLICE {stem}"]))
      f.apply Command(kind: ckOutputText, textAction: otaChoose,
        textTemplate: OutputText(name: "Survey"))
      f.apply Command(kind: ckOutputBinary, binaryAction: obaSave, binarySet: OutputBinary(
        name: "Job", entries: @[BinaryEntry(field: "jobId", value: "12")]))
      f.apply(Command(kind: ckOutputBinary, binaryAction: obaChoose,
        binarySet: OutputBinary(name: "Job"))),
      proc (f: FrameInfo): bool = f.core.shotTableListed)
    proc sliceTip(id, mark: string; field = "explain") =
      step("Slice " & mark & " label matches the named read", noop, proc (f: FrameInfo): bool =
        let rows = f.report("""{"parts":["sliceOptions"]}""")["sliceOptions"]["options"]
        var label = ""
        for row in rows:
          if row["id"].getStr == "slice." & id:
            label = row["label"].getStr
        let rect = f.markOf("cut." & mark)
        let draw = igFindWindowByName(CutWindowTitle.cstring).DrawList
        var inset = igGetStyle().FramePadding
        # Inputs, combos and checkboxes end at the right edge of their label.
        if id in ["length", "align", "format", "order", "text", "binary", "correlated", "name"]:
          let width = igCalcTextSize(label.cstring, nil, false, -1).x
          inset.x = rect.size.x / igGetIO_Nil().DisplayFramebufferScale.x - width
        doAssert drawsLabel(draw, rect, label, inset), "Slice " & mark & " label differs"
        true)
      reportTip("Slice", "slice", id, "cut." & mark, field)
    click("menu.File")
    click("menu.Slice by shot log...")
    sliceTip("file", "chooseFile")
    step("a continuous file is shown", proc (f: FrameInfo) =
      f.apply(Command(kind: ckShowFile, panel: MainPanel, path: recording)),
      proc (f: FrameInfo): bool = f.markNames("cut.summary ").len > 0)
    sliceTip("file", "chooseFile")
    sliceTip("source", "chooseFolder")
    sliceTip("length", "length")
    sliceTip("align", "align")
    sliceTip("format", "format")
    click("cut.format")
    click("cut.format SEG-Y")
    sliceTip("order", "order")
    sliceTip("text", "useText")
    sliceTip("binary", "useBinary")
    sliceTip("correlated", "correlate", "whyNot")
    step("a stored sweep for slicing", proc (f: FrameInfo) =
      f.apply(Command(kind: ckGenerateReference, refGenerate: GeneratedReference(
        name: "Slice sweep", law: rlLinear, f1Hz: 8, f2Hz: 40, durationMs: 400,
        dtMs: 2, amplitude: 1))),
      proc (f: FrameInfo): bool = f.core.references.findName("Slice sweep") >= 0)
    step("the stored sweep enables correlation", proc (f: FrameInfo) =
      let i = f.core.references.findName("Slice sweep")
      f.apply(Command(kind: ckSelectReference, refId: f.core.references.entries[i].id)),
      proc (f: FrameInfo): bool = f.markOf("cut.correlate.disabled").size.x == 0)
    sliceTip("correlated", "correlate")
    sliceTip("destination", "changeFolder")
    sliceTip("name", "name")
    sliceTip("close", "close")
    click("cut.chooseFolder")
    click("cut.changeFolder")
    step("the folder and destination are checked", noop, proc (f: FrameInfo): bool =
      f.markNames("cut.folderCheck ").len > 0 and f.markOf("cut.checking").size.x == 0)
    sliceTip("run", "run")
    step("the folder button is in view", noop, proc (f: FrameInfo): bool =
      let dialog = f.markOf("cut")
      result = f.markOf("cut.runFolder").centre.y < dialog.pos.y + dialog.size.y - 8
      if not result and wait mod 4 == 1:
        f.moveMouse(dialog.centre)
        f.scrollWheel(dialog.centre, -2))
    sliceTip("folder", "runFolder")
    click("cut.run")
    step("the slice can be opened", noop, proc (f: FrameInfo): bool =
      f.markOf("cut.open").size.x > 0)
    sliceTip("open", "open")
    click("cut.close")

    # The shipped table cannot be shortened. Hover Remove last while it is disabled.
    click("menu.Tools")
    click("menu.Leap seconds...")
    proc leapTip(id: string) =
      proc checkLabel(f: FrameInfo) =
        let mark = "leap." & id
        let rect = f.markOf(mark)
        let rows = f.report("""{"parts":["leapOptions"]}""")["leapOptions"]["options"]
        for row in rows:
          if row["id"].getStr == mark:
            let label = row["label"].getStr
            let width = igCalcTextSize(label.cstring, nil, false, -1).x
            let scale = igGetIO_Nil().DisplayFramebufferScale.x
            var inset = igGetStyle().FramePadding
            if id in ["year", "month", "plus", "minus"]:
              inset.x = rect.size.x / scale - width
            let draw = igFindWindowByName(leapwords.WindowTitle.cstring).DrawList
            doAssert drawsLabel(draw, rect, label, inset),
              "Leap seconds " & id & " label differs from the named read"
      step("Leap seconds " & id & " label matches the named read", checkLabel, after(2))
      reportTip("Leap seconds", "leap", id, "leap." & id)
    for id in ["year", "month", "plus", "minus", "apply", "remove", "reload", "reset"]:
      leapTip(id)

    # Add January 2027 so January 2020 precedes the last entry.
    click("leap.apply")
    step("focus the leap year", proc (f: FrameInfo) =
      let rect = f.markOf("leap.year")
      let pos = vec2(rect.pos.x + 10, rect.centre.y)
      f.moveMouse(pos)
      f.pressMouse(pos, true, 1)
      f.pressMouse(pos, false, 1), after(3))
    step("enter January 2020", proc (f: FrameInfo) =
      f.typeText("2020")
      f.pressKey(skEnter, true)
      f.pressKey(skEnter, false), after(4))
    point("leap.apply")
    var leapCutFrames = 0
    step("disabled Apply explains January 2020", noop, proc (f: FrameInfo): bool =
      const Why = "leap date must be after 2027-1-1"
      result = drawsTooltip(Why, "disabled Apply", leapCutFrames)
      if result:
        let draw = igFindWindowByName(leapwords.WindowTitle.cstring).DrawList
        doAssert drawsLabel(draw, f.markOf("leap.year"), "2020"), "expected Year 2020"
        doAssert drawsLabel(draw, f.markOf("leap.month"), "1"), "expected Month 1"
        doAssert drawsLabel(draw, f.markOf("leap.why"), Why, ImVec2_c()), "Apply warning differs"
        let row = f.report("""{"parts":["leapOptions"]}""")["leapOptions"]["options"][4]
        doAssert row["id"].getStr == "leap.apply" and not row["available"].getBool
        doAssert row{"whyNot"}.getStr == Why and row["explain"].getStr == Why)
    click("leap.reset")

    let gonePath = fx.dir / "missing-record.sgy"
    proc seedGone(f: FrameInfo) =
      var conn = db.open(f.core.recordsFile, RecordsAppId, Migrations, dmReadWrite)
      defer: conn.close()
      let seen = nsOf(initTime(1_577_836_800, 0))
      let edits = EditLists(allReversed: true)
      conn.writing ch:
        let id = conn.upsertContent(ch, 5000, 1, none(uint64), 0, seen)
        doAssert conn.upsertSighting(ch, id, gonePath, gonePath.extractFilename, seen, seen)
        doAssert conn.writeEdits(ch, id, 0, edits.toEditsRow(seen)).outcome == ewWritten
    step("a remembered record that is gone", seedGone, after(2))
    click("menu.Edit")
    click("menu.File memory...")
    step("the missing file and its removal plan", noop, proc (f: FrameInfo): bool =
      f.markOf("memory.refresh").size.x > 0 and not f.core.memoryList.listing and
        f.core.recordsPage.planned and f.core.recordsPage.plan.len > 0 and
        f.core.memoryList.records.anyIt(it.path == gonePath and it.gone))

    proc memoryTip(option: MemoryOption; icon = ""; modal = "") =
      let mark = $option
      proc checkLabel(f: FrameInfo) =
        let rows = f.report("""{"parts":["memoryOptions"]}""")["memoryOptions"]["options"]
        let row = rows[ord(option)]
        doAssert row["id"].getStr == mark, "missing File memory row for " & mark
        if modal.len > 0:
          doAssert not row["available"].getBool, "memoryOptions exposed " & mark
        let label = row["label"].getStr
        let rect = f.markOf(if option == moAge: mark & ".label" else: mark)
        let window = igFindWindowByName(("###memory" & modal).cstring)
        doAssert rect.size.x > 0 and window != nil, mark & " is not shown"
        var inset = igGetStyle().FramePadding
        if option == moDays:
          let scale = igGetIO_Nil().DisplayFramebufferScale.x
          let width = igCalcTextSize(label.cstring, nil, false, -1).x
          inset.x = rect.size.x / scale - width
        elif option == moAge:
          inset = ImVec2_c()
        let text = if icon.len == 0: label else: icon & "  " & label
        doAssert drawsLabel(window.DrawList, rect, text, inset),
          mark & " label differs from the named read"
      step(mark & " label matches the named read", checkLabel, after(2))
      var expected = ""
      var cutFrames = 0
      proc hover(f: FrameInfo) =
        const Days = 90
        let rows = memoryRows(f.core.memoryList.records)
        let choices = MemoryChoices(days: some(Days), gone: goneRows(rows).len,
          old: notOpenedFor(rows, Days).len, confirmingForget: modal == ".confirm",
          confirmingCompact: modal == ".compact.confirm")
        expected = f.core.memoryDoc(option, choices).explain
        f.moveMouse(f.markOf(mark).centre)
      step(mark & " tooltip matches the table", hover,
        proc (f: FrameInfo): bool = drawsTooltip(expected, mark, cutFrames))

    memoryTip(moRefresh, IconRefresh)
    for option in [moRemove, moGone, moCompact, moOld]:
      memoryTip(option, IconTrash)
    memoryTip(moDays)
    memoryTip(moAge)
    click("memory.about")
    click("memory.gone")
    memoryTip(moConfirmRemove, IconTrash, ".confirm")
    memoryTip(moConfirmCancel, modal = ".confirm")
    click("memory.confirm.cancel")
    click("memory.compact")
    memoryTip(moCompactGo, IconTrash, ".compact.confirm")
    memoryTip(moCompactCancel, modal = ".compact.confirm")
    click("memory.compact.cancel")

    var at = 0
    var started = false
    var failed = ""
    var since = getMonoTime()
    proc onFrame(f: FrameInfo) =
      inc wait
      if at >= steps.len or failed.len > 0:
        f.stop()
        return
      if not started:
        steps[at].act(f)
        started = true
        since = getMonoTime()
        wait = 0
      elif wait >= 2 and steps[at].done(f):
        inc at
        started = false
      elif overdue(wait, 900, since):
        failed = steps[at].name & " did not happen"
        for e in f.core.log: echo "  log: ", e.text
        for w in f.core.plots: echo "  plot ", w.id, ": ", w.result.problem, " ",
            w.result.plots.len,
          " waiting ", w.waiting, " ", w.traces
        f.stop()
    let code = run(RunOptions(openPaths: @[land, sps[0], sps[1]], windowSize: (1600, 1000),
      theme: forceDark, persist: true, configDir: some(config), logDir: some(fx.dir / "logs"),
      userThemeDir: some(fx.dir / "no-user-themes"), indexCacheDir: some(fx.dir / "cache"),
      dialogs: dialogs, onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name
    doAssert referenceLabelFailures.len == 0, referenceLabelFailures.join("\n")
    echo "tguiexplain: ", steps.len, " steps"

when isMainModule: main()
