## The plot keeps its height whatever the gain type: the gain label of
## "Normalized" (each trace, the record, around the first break) is as
## tall as the others', headless at 1920x1080 on the survey shot: None, AGC,
## Normalized (each trace, the record, around the first break) and Exponential.
## With `VIEWSEG_SCREENSHOTS=<dir>` three are saved.
##
## Seen to fail: with the gain group placed by the width of its drop-down alone, "the
## plot's height under each trace is 364.0, not 393.0" (the amount under the drop-down);
## with the label not cut, "under around is 359.0, not 393.0".
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import std/[monotimes, options, os]
import viewSEG/core/[geometry, state]
import viewSEG/ui/imgui/app
import utils/[fixtures, waiting]

proc main*() =
  withFixtures fx:
    let file = fx.surveySegy()
    let config = fx.dir / "config"
    var heights: seq[(string, float32)]
    var at = 0
    var frames = 0
    var since = getMonoTime()
    var failed = ""
    let shots = getEnv("VIEWSEG_SCREENSHOTS")
    let cases = [("AGC", dgAgc, perTrace, false), ("none", dgNone, perTrace, false),
      ("each trace", dgNormalized, perTrace, false),
      ("record", dgNormalized, perPanel, false),
      ("around", dgNormalized, perTrace, true),
      ("exponential", dgExponential, perTrace, false)]
    proc onFrame(f: FrameInfo) =
      if at >= cases.len or failed.len > 0:
        f.stop()
        return
      let pk = f.core.findPanel(MainPanel)
      let p = f.core.panels[pk]
      if not (p.laidOut and p.layers.len > 0 and f.markOf("plot.data").size.x > 0):
        if overdue(frames, 300, since): failed = "no plot"
        return
      inc frames
      if frames == 1:
        var d = p.layers[0].display
        d.gain = cases[at][1]
        d.normScope = cases[at][2]
        d.normAround = cases[at][3]
        f.apply(Command(kind: ckDisplay, panel: MainPanel, display: d))
      elif frames >= 12:
        heights.add (cases[at][0], f.markOf("plot.data").size.y)
        if shots.len > 0 and cases[at][0] in ["AGC", "each trace", "around"]:
          discard f.savePng(shots / (if at == 4: "normlabel-around.png" elif at ==
              0: "normlabel-other.png"
            else: "normlabel-normalized.png"))
        inc at
        frames = 0
    let code = run(RunOptions(persist: true, configDir: some(config),
      logDir: some(config / "logs"), openPaths: @[file], windowSize: (1920, 1080),
      indexCacheDir: some(config / "cache"), onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert heights.len == cases.len, "only " & $heights
    for (name, h) in heights:
      doAssert h == heights[0][1], "the plot's height under " & name & " is " & $h &
        ", not " & $heights[0][1] & " as under " & heights[0][0] & ": " & $heights
    echo "tguinormbar: ok"

when isMainModule:
  main()
