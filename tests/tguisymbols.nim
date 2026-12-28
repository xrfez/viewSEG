## The seismic symbols as the window draws them, read back pixel by pixel in
## the dark and the light theme: every two of the seven drawn above the plot
## look different at 20 px, no symbol paints outside its box at any size,
## turned or not, and a greyed-out symbol is dimmed as a whole.
##
## Seen to fail: with the drawings before these, "Positive fill and Negative
## fill differ in 0.070"; with the first-break bar drawn from -0.1,
## "First breaks paints outside"; with a symbol's colour packed without the
## style's alpha, "is not dimmed".
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import std/[options, os, strutils]
import imguin/[cimgui, impl_opengl]
import viewSEG/core/geometry
import viewSEG/view/theme
import viewSEG/ui/imgui/[app, style, symbols]

const
  ## the display buttons above the plot, and the cursor's time line
  Seven = [syDensity, syWiggle, syWiggleDensity, syWigglePositive, syWiggleNegative,
    syFirstBreaks, syCursorTime]
  Sizes = [16, 20, 28, 40, 80]
  Gap = 8      ## clear pixels around each box, where nothing may be painted
  Told = 20    ## side of the symbols compared and dimmed
  Share = 0.15 ## of a box's pixels that two symbols differ in, at least
  Apart = 40   ## colour distance from which two pixels count as different

type
  Cell = object
    sym: Symbol
    x, y, size: int
    turned, dimmed: bool

func cells(): seq[Cell] =
  result = @[]
  var y = Gap
  for dimmed in [false, true]:
    for size in Sizes:
      if not dimmed or size == Told:
        for turned in [false, true]:
          var x = Gap
          for sym in Symbol:
            result.add Cell(sym: sym, x: x, y: y, size: size, turned: turned, dimmed: dimmed)
            x += size + Gap
          y += size + Gap

proc check(choice: ThemeChoice) =
  let private = getTempDir() / ("viewseg_tguisymbols_" & $getCurrentProcessId())
  let all = cells()
  var
    pixels: seq[Rgba]
    width = 0
    ground: Rgba
    name = ""
  proc onFrame(f: FrameInfo) =
    if f.index >= 2 and pixels.len == 0:
      # a frame of its own over the program's window
      igUpdatePlatformWindows() # ends the program's frame; its own call ends ours
      ImGui_Impl_OpenGL3_NewFrame()
      igNewFrame()
      let vp = igGetMainViewport()
      let dl = igGetForegroundDrawList_ViewportPtr(vp)
      ground = f.theme.roles[rlWindow]
      name = f.theme.name
      ImDrawList_AddRectFilled(dl, vp.Pos, ImVec2_c(x: vp.Pos.x + vp.Size.x,
        y: vp.Pos.y + vp.Size.y), u32(ground), 0, 0)
      for c in all:
        if c.dimmed:
          igPushStyleVar_Float(ImGui_StyleVar_Alpha.cint, 0.25) # overlaps add up
        drawSymbol(dl, c.sym, ImVec2_c(x: vp.Pos.x + c.x.float32, y: vp.Pos.y + c.y.float32),
          c.size.float32, symbolColours(f.theme), c.turned)
        if c.dimmed:
          igPopStyleVar(1)
      igRender()
      ImGui_Impl_OpenGL3_RenderDrawData(igGetDrawData())
      width = f.width
      pixels = f.readFrame()
      f.stop()
  let code = run(RunOptions(windowSize: (1280, 800), theme: choice, onFrame: onFrame,
    configDir: some(private / "config"), logDir: some(private / "logs"),
    indexCacheDir: some(private / "cache"), userThemeDir: some(private / "themes")))
  removeDir(private)
  doAssert code == 0 and pixels.len > 0, "no frame, exit code " & $code

  func at(c: Cell; x, y: int): Rgba = pixels[(c.y + y) * width + c.x + x]

  func strength(c: Cell): int =
    ## The farthest any pixel of the box is from the ground.
    result = 0
    for y in 0 ..< c.size:
      for x in 0 ..< c.size:
        result = max(result, distance(c.at(x, y), ground))

  for c in all:
    var outside = 0
    for y in -Gap div 2 ..< c.size + Gap div 2:
      for x in -Gap div 2 ..< c.size + Gap div 2:
        if (x < 0 or y < 0 or x >= c.size or y >= c.size) and
            distance(c.at(x, y), ground) > 2:
          inc outside
    doAssert outside == 0, name & ": " & $c.sym & " paints outside its box at " & $c.size &
      " px, turned " & $c.turned & ": " & $outside & " pixels"
    doAssert c.strength > Apart, name & ": " & $c.sym & " left nothing at " & $c.size

  var least = 1.0
  for turned in [false, true]:
    var told: seq[Cell]
    for c in all:
      if c.size == Told and c.turned == turned and not c.dimmed and c.sym in Seven:
        told.add c
    doAssert told.len == Seven.len
    for i, a in told:
      for b in told[i + 1 .. ^1]:
        var differ = 0
        for y in 0 ..< Told:
          for x in 0 ..< Told:
            if distance(a.at(x, y), b.at(x, y)) > Apart: inc differ
        let share = differ / (Told * Told)
        least = min(least, share)
        doAssert share >= Share, name & ": " & $a.sym & " and " & $b.sym & " differ in " &
          formatFloat(share, ffDecimal, 3) & " of their pixels, turned " & $turned

  for d in all:
    if d.dimmed and d.sym in Seven:
      for c in all:
        if not c.dimmed and c.sym == d.sym and c.size == d.size and c.turned == d.turned:
          # every pixel that stands out is fainter
          for y in 0 ..< d.size:
            for x in 0 ..< d.size:
              let full = distance(c.at(x, y), ground)
              doAssert full <= Apart or distance(d.at(x, y), ground).float < 0.8 * full.float,
                name & ": " & $d.sym & " is not dimmed at " & $x & ", " & $y
  echo "tguisymbols: ", name, ": least share ", formatFloat(least, ffDecimal, 3)

proc main*() =
  for choice in [forceDark, forceLight]:
    check(choice)
  echo "tguisymbols: ok"

when isMainModule:
  main()
