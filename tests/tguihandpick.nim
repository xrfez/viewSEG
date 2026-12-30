## Without the B route, "B did not turn on hand picking" fails.
## Without the hand gesture, the agent cannot read source user, and the dot never appears.
## Without the persisted write, reopen loses the picks. Without the Delete or Esc route,
## the user's row stays or the last click fails to select.
## Removing the release guard writes on press. Removing the plain-button guard takes over
## Ctrl+click. Keeping the press trace failed "a drag did not put the pick where the
## button was let go".
## With a halo under the bar of a pick by hand, "hides the data beside it".

import std/[assertions, json, math, monotimes, options, os, sequtils, strutils]
import imguin/cimgui
from parseSEG import TraceKeys
from viewSEG/core/layouts import readLayout
import viewSEG/core/[geometry, session, state, viewport]
from viewSEG/core/records/pickstore import psAgent, psUser, pvCannotJudge
from viewSEG/remote/tools import Frontend, stateReport
import viewSEG/ui/imgui/app
import utils/[breakfiles, defaultproj, fixtures, waiting]

const ToolWords = "Pick: click, Delete, Esc"

func centre(r: Rect): Vec2 = vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc click(f: FrameInfo; at: Vec2; button = 1) =
  f.moveMouse(at)
  f.pressMouse(at, true, button)
  f.pressMouse(at, false, button)

proc key(k: ImGuiKey; pressed: bool) =
  ImGuiIO_AddKeyEvent(igGetIO_Nil(), k, pressed)

proc main*() =
  withFixtures fx:
    let file = fx.customShot("hand.sgy", Traces, proc (i: int; k: var TraceKeys): float64 =
      if i == 5: k.t0Ms = 50
      k.traceCode = if i == 0: 12 else: 13
      arrivalMs(k.offset))
    let config = fx.dir / "config"
    let proj = makeDefaultProject(config)
    let shots = getEnv("VIEWSEG_HANDPICK_SHOTS")
    let assets = currentSourcePath().parentDir.parentDir / "assets"
    var opts = RunOptions(openPaths: @[file], windowSize: (1920, 1080), theme: forceDark,
      persist: true, configDir: some(config), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "themes"),
      assetDirs: some(@[assets]), project: some(proj))
    var step, frames = 0
    var since = getMonoTime()
    var failure = ""
    var original: SessionId
    var storedMs = 0.0
    var released = false
    var movedForScale = false
    var pointed = false
    var askedVerdict = false
    const Trace = 5
    const NextTrace = 6
    const Position = Traces - 1 - Trace
    proc onFrame(f: FrameInfo) =
      let k = f.core.findPanel(MainPanel)
      template p: untyped = f.core.panels[k]
      let plot = f.markOf("plot.data")
      let s = f.core.shownFile(k)
      template rows: untyped = f.core.shownPickRows(k)
      template source: untyped = f.core.sessions[s]
      template display: untyped = p.layers[0].display
      let ready = s >= 0 and plot.size.x > 0 and p.shown.len >= Traces - 1 and
        not f.core.sorting(k) and f.core.jobs.active.len == 0 and not f.inputWaiting
      template point(position: int; ms: float64): Vec2 =
        p.view.screenAt(plot, DataPoint(x: float64(position), tMs: ms), display.turn)
      template advance() =
        inc step
        frames = 0
        since = getMonoTime()
      template mode(on: DisplayMode) =
        var d = display
        d.mode = on
        f.apply(Command(kind: ckDisplay, panel: MainPanel, display: d))
      template shoot(name: string) =
        if shots.len > 0:
          doAssert f.savePng(shots / ("handpick-" & name & ".png"))
      inc frames
      if overdue(frames, 400, since):
        failure = case step
          of 2: "B did not turn on hand picking"
          of 3: "the sorted, filtered record did not come back"
          of 4: "a click did not draw a hand pick"
          of 10: "reopen lost the hand picks"
          of 12: "Delete did not remove the user's row"
          of 14: "Esc did not restore trace selection"
          of 16: "the menu did not remove a pick with the tool off"
          of 18: "the Pick button did not turn on hand picking"
          of 19: "Ctrl+click did not select with the tool on"
          of 21: "the menu did not leave hand picking"
          else: "hand picking stopped at step " & $step
        f.stop()
      else:
        case step
        of 0:
          if ready:
            original = source.id
            var problems: seq[string] = @[]
            let wide = "Wide plot.nif"
            let layout = readLayout(readFile(assets / "layouts" / wide), wide, problems)
            doAssert problems.len == 0, $problems
            f.arrangeWindows(layout.imgui)
            var d = display
            d.colours = pcTheme
            f.apply(Command(kind: ckDisplay, panel: MainPanel, display: d))
            f.apply(Command(kind: ckUiSize, uiSize: ui100))
            advance()
        of 1:
          if ready and not pointed:
            f.moveMouse(point(2, 250))
            pointed = true
          elif ready and f.pick.found:
            key(ImGui_Key_B, true)
            advance()
        of 2:
          if frames == 1: key(ImGui_Key_B, false)
          if ready and display.firstBreaks and display.breakShowPicks and
              f.core.shownBreaks(k).state == bkDone and ToolWords in f.pick.breaks:
            f.apply(Command(kind: ckSort, panel: MainPanel,
              order: @[SortKey(field: hfChannel, descending: true)]))
            var filter = p.layers[0].filter
            filter.components = {12'u8}
            f.apply(Command(kind: ckFilter, panel: MainPanel, filter: filter))
            f.apply(Command(kind: ckTimeShift, panel: MainPanel, edited: @[source.base + Trace],
              on: true, ms: 8))
            advance()
        of 3:
          if ready and p.shown.len == Traces - 1 and p.shown[Position] == Trace and frames >= 3:
            if not askedVerdict:
              f.apply(Command(kind: ckPickVerdict, origin: coAgent, panel: MainPanel,
                trace: source.base + Trace, verdict: pvCannotJudge, reason: "unclear"))
              askedVerdict = true
            elif rows.len == 1 and rows[0].source == psAgent and f.core.pickWritesOut.len == 0:
              let clicked = point(Position, 390)
              f.click(vec2(round(clicked.x), round(clicked.y)))
              advance()
        of 4:
          let bar = f.markOf("plot.first break hand dot " & $Position)
          if ready and bar.size.x > 0 and rows.len == 2 and f.core.pickWritesOut.len == 0:
            # The longer first-break key can wrap and move the plot after a write.
            doAssert abs(bar.centre.y - point(Position, 390).y) < 2,
              "the shifted pick missed the click"
            doAssert rows[0].source == psUser and rows[1].source == psAgent
            storedMs = rows[0].pickMs.get
            doAssert abs(storedMs - 432.0) < 4, "stored time did not undo alignment and shift"
            let reply = parseJson(f.core.stateReport(Frontend(), """{"parts":["picks"]}"""))
            let table = reply["content"][0]["text"].getStr
            doAssert "\"source\":\"user\"" in table, "the agent's picks part omitted source user"
            let press = point(Position - 3, 375)
            f.moveMouse(press)
            f.pressMouse(press, true)
            advance()
        of 5:
          if ready and not released:
            doAssert rows.len == 2 and f.core.pickWritesOut.len == 0, "a press wrote a pick"
            let release = point(Position - 1, 460)
            f.moveMouse(release)
            f.pressMouse(release, false)
            released = true
          elif ready and rows.len == 3 and f.core.pickWritesOut.len == 0:
            doAssert rows[2].trace == NextTrace and abs(rows[2].pickMs.get - 460) < 4,
              "a drag did not put the pick where the button was let go"
            if display.mode != dmWiggle: mode(dmWiggle)
            else:
              shoot("wiggle-dark-100")
              mode(dmDensity)
              advance()
        of 6:
          if ready and display.mode == dmDensity and frames >= 4:
            # In a column of the bar beside its dot, only the ink itself may differ from the data.
            let bar = f.markOf("plot.first break by hand " & $(Position - 1))
            let (x, y) = (int(bar.centre.x + 0.35 * bar.size.x), int(bar.centre.y))
            func light(c: Rgba): int = int(c.r) + int(c.g) + int(c.b)
            var column: seq[int] = @[]
            for row in y - 12 .. y + 12: column.add light(f.readPixel(x, row))
            let data = column[0 .. 6].foldl(a + b) div 7
            let changed = column.countIt(abs(it - data) > 60)
            doAssert changed in 1 .. 3, "the bar of a pick by hand is not drawn, or hides the data " &
              "beside it: " & $column
            shoot("density-dark-100")
            f.apply(Command(kind: ckUiSize, uiSize: ui200))
            advance()
        of 7:
          if ready and f.scale == 2 and frames >= 4:
            if not movedForScale:
              f.moveMouse(point(Position - 3, 460))
              movedForScale = true
            else:
              shoot("density-dark-200")
              mode(dmWiggle)
              advance()
        of 8:
          if ready and display.mode == dmWiggle:
            shoot("wiggle-dark-200")
            f.apply(Command(kind: ckUiSize, uiSize: ui100))
            advance()
        of 9:
          if ready and f.scale == 1:
            f.apply(Command(kind: ckReopen, reopenPath: file))
            advance()
        of 10:
          if ready and source.id != original and rows.len == 3 and f.core.findPanel(MainPanel) >= 0:
            doAssert rows[0].trace == Trace and rows[0].pickMs == some(storedMs)
            var pos = 0
            while p.shown[pos] != Trace: inc pos
            f.moveMouse(point(pos, 390))
            advance()
        of 11:
          if ready and f.pick.trace == Trace and ToolWords in f.pick.breaks:
            key(ImGui_Key_Delete, true)
            advance()
        of 12:
          if frames == 1: key(ImGui_Key_Delete, false)
          if ready and rows.len == 2 and f.core.pickWritesOut.len == 0:
            if rows[0].source == psAgent:
              f.pressKey(skEscape, true)
              f.pressKey(skEscape, false)
              advance()
        of 13:
          if ready and ToolWords notin f.pick.breaks:
            var pos = 0
            while p.shown[pos] != NextTrace: inc pos
            f.click(point(pos, 460))
            advance()
        of 14:
          if ready and source.base + NextTrace in f.core.selection.selected:
            var pos = 0
            while p.shown[pos] != NextTrace: inc pos
            f.click(point(pos, 460), 3)
            advance()
        of 15:
          let remove = f.markOf("plot.menu.remove hand pick")
          if ready and remove.size.x > 0 and frames >= 4:
            f.click(remove.centre)
            advance()
        of 16:
          if ready and rows.len == 1 and rows[0].source == psAgent:
            let button = f.markOf("plot.hand pick")
            doAssert button.size.x > 0
            f.click(button.centre)
            advance()
        of 17:
          if ready:
            f.moveMouse(point(10, 500))
            advance()
        of 18:
          if ready and ToolWords in f.pick.breaks:
            f.pressKey(skCtrl, true, {smCtrl})
            f.click(point(10, 500))
            f.pressKey(skCtrl, false)
            advance()
        of 19:
          if ready and source.base + p.shown[10] in f.core.selection.selected:
            doAssert rows.len == 1 and f.core.pickWritesOut.len == 0,
              "Ctrl+click kept a hand pick"
            f.click(point(10, 500), 3)
            advance()
        of 20:
          let toggle = f.markOf("plot.menu.hand pick")
          if ready and toggle.size.x > 0 and frames >= 4:
            f.click(toggle.centre)
            advance()
        else:
          if ready and ToolWords notin f.pick.breaks:
            f.stop()
    opts.onFrame = onFrame
    doAssert run(opts) == 0
    doAssert failure.len == 0 and step == 21, failure

when isMainModule:
  main()
