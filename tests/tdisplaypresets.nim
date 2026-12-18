## Named display presets (`core/displaypresets`, the `display preset`
## command):
##
## - saved under a name (a name given again, in any case, replaces that
##   preset in its place), renamed (never onto another's name), deleted;
##   names without spaces round them, not empty, at most 64 characters; at most
##   32 kept;
## - applied to a plot: everything a preset holds is drawn (mode, fills,
##   colours, colour map, gain and its settings, amount, clip), the plot's
##   orientation kept; the preset shown is found again (`shownPreset`),
##   a number that is not a number equal to itself;
## - kept by `AppState`: a window's preset is saved
##   and read at the next start; what could not be done is said in the log.
##
## Names are compared without case in Unicode ("ä" is "Ä"), counted in
## characters (40 Cyrillic letters are a name).
##
## Seen to fail: with `find` comparing in ASCII (`cmpIgnoreCase`), "ä and Ä
## are two presets: 2"; with `nameProblem` counting bytes, "a 40-letter
## Cyrillic name: a display preset's name is at most 64 characters long".
## With `withPreset` taking the preset's orientation, "the plot
## was turned"; with `find` comparing case, "Mine and mine are two presets".

## Copying the live list on Apply put Temporary in the reopened project.
## Replaying a rejected rename or a remote edit changed the document. Comparing
## lists without accounting for NaN marked an identical Save as a change.
## Dropping the temporary list hid a preset as soon as it was made.
## Looking up a rename in the stored list alone accepts a temporary name already in use.
## Saving the default display lost density. Skipping the warnings left one of
## three and hid the reason a temporary rename could not be kept. Logging a refused
## edit as a plain warning, not through `ignore`, said a refused rename unlike other
## refused commands.

import std/[assertions, json, math, os, strutils]
import parseSEG
import viewSEG/core/app/plotchoices
import viewSEG/core/[displaypresets, geometry, state]
import viewSEG/remote/tools
import utils/[fixtures, waiting]

const Look = DisplaySettings(mode: dmDensity, colourMap: cmViridis, gain: dgNone,
  gainDb: 6, clipPercentile: 97.5, colours: pcTheme, overlap: 2, fills: {wfNegative})

proc main*() =

  block temporaryNameBlocksRename:
    var choices: PlotChoices
    var stored = @[DisplayPreset(name: "Section", display: Look)]
    var why = ""
    let save = Command(kind: ckDisplayPreset, presetAction: paSave, presetName: "Temporary")
    doAssert choices.editPreset(stored, save, Look, false, why) == peInEffect
    let rename = Command(kind: ckDisplayPreset, presetAction: paRename, presetName: "Section",
      presetNewName: "temporary")
    doAssert choices.editPreset(stored, rename, DisplaySettings(), true, why) == peRefused,
      "rename to an in-use temporary name was accepted"
    doAssert why == "a display preset is named \"Temporary\" already"
    doAssert stored.len == 1 and stored[0].name == "Section"

  block pureLists:
    var why = ""
    var l = saved(newSeq[DisplayPreset](), "  Mine ", Look, why)
    doAssert why == "" and l.len == 1 and l[0].name == "Mine"
    doAssert l[0].display.orientation == orTimeDown and l[0].display.colourMap == cmViridis
    var other = Look
    other.mode = dmWiggle
    l = saved(l, "mine", other, why) # the same name, in another case: replaced
    doAssert why == "" and l.len == 1, "Mine and mine are two presets"
    doAssert l[0].name == "Mine" and l[0].display.mode == dmWiggle
    l = saved(l, "Second", Look, why)
    doAssert l.len == 2 and l.find("SECOND") == 1 and l.find("third") < 0
    for bad in ["", "   ", repeat('x', MaxPresetName + 1), "tab\there"]:
      doAssert samePresets(saved(l, bad, Look, why), l) and why.len > 0, bad
    doAssert samePresets(renamed(l, "second", "Mine", why), l) and "already" in why
    doAssert samePresets(renamed(l, "nothing", "New", why), l) and "no display preset" in why
    l = renamed(l, "second", " Density ", why)
    doAssert why == "" and l[1].name == "Density"
    l = renamed(l, "density", "DENSITY", why) # its own name in another case
    doAssert why == "" and l[1].name == "DENSITY"
    doAssert samePresets(deleted(l, "nothing", why), l) and why.len > 0
    l = deleted(l, "mine", why)
    doAssert why == "" and l.len == 1 and l[0].name == "DENSITY"
    var full: seq[DisplayPreset]
    for i in 0 ..< MaxDisplayPresets: full = saved(full, "p" & $i, Look, why)
    doAssert full.len == MaxDisplayPresets
    doAssert saved(full, "one more", Look, why).len == MaxDisplayPresets and why.len > 0
    doAssert saved(full, "p3", other, why)[3].display.mode == dmWiggle and why == ""

  block unicodeNames:
    # case compared in Unicode; the limit counted in characters, as said
    var why = ""
    var l = saved(newSeq[DisplayPreset](), "ä", Look, why)
    l = saved(l, "Ä", Look, why)
    doAssert why == "" and l.len == 1, "ä and Ä are two presets: " & $l.len
    doAssert l.find("Ä") == 0 and l.find("ÄÖ") < 0
    let cyrillic = repeat("ж", 40) # 80 bytes
    l = saved(l, cyrillic, Look, why)
    doAssert why == "" and l.len == 2, "a 40-letter Cyrillic name: " & why
    doAssert saved(l, repeat("ж", MaxPresetName + 1), Look, why).len == 2 and
      "characters" in why, why
    doAssert saved(l, "bad \xff byte", Look, why).len == 2 and why.len > 0

  block fixedFromTheRecord:
    # a preset of gain Fixed with no amplitude stays the one shown once the
    # amplitude is taken from the record (seen to fail with the amplitude
    # compared: "-1")
    var fixed = Look
    fixed.gain = dgFixed
    let l = @[DisplayPreset(name: "a", display: asPreset(DisplaySettings())),
      DisplayPreset(name: "fixed", display: asPreset(fixed))]
    var d = withPreset(DisplaySettings(), fixed)
    doAssert d.fixedClip.isNaN and l.shownPreset(d) == 1
    d.fixedClip = 0.31 # taken from the record shown
    doAssert l.shownPreset(d) == 1, $l.shownPreset(d)
    fixed.fixedClip = 0.25 # a preset with its own amplitude is that amplitude
    doAssert @[DisplayPreset(name: "f", display: asPreset(fixed))].shownPreset(d) == -1

  block appliedKeepsTheTurn:
    var shown = DisplaySettings(orientation: orTimeAcross, mode: dmWiggle)
    let d = withPreset(shown, Look)
    doAssert d.orientation == orTimeAcross, "the plot was turned"
    doAssert d.mode == dmDensity and d.colourMap == cmViridis and d.gainDb == 6 and
      d.clipPercentile == 97.5 and d.colours == pcTheme and d.fills == {wfNegative}
    let l = @[DisplayPreset(name: "a", display: asPreset(DisplaySettings())),
      DisplayPreset(name: "b", display: asPreset(Look))]
    doAssert l.shownPreset(d) == 1 and l.shownPreset(shown) == 0
    shown.gainDb = 1
    doAssert l.shownPreset(shown) == -1
    doAssert DisplaySettings().fixedClip.isNaN and sameLook(DisplaySettings(), DisplaySettings())
    doAssert samePresets(l, l) and not samePresets(l, l[0 .. 0])

  withFixtures fx:
    let dir = fx.dir / "config"
    let job = fx.dir / "Job"
    let data = fx.dir / "field"
    createDir(data)
    let record = fx.surveySegy()
    block pendingSave:
      var st = initAppState()
      st.rememberFilesIn(dir)
      st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[data])
      doAssert st.settle(st.inProject)
      st.apply Command(kind: ckOpen, paths: @[record])
      doAssert st.settle(st.panel(MainPanel).layout.traces > 0)
      st.apply Command(kind: ckDisplayPreset, panel: MainPanel, presetAction: paSave,
        presetName: "User")
      let revision = st.project.revision
      st.apply Command(kind: ckDisplayPreset, panel: MainPanel, presetAction: paSave,
        presetName: "user")
      doAssert st.project.revision == revision, "identical Save changed the document"
      st.useLiveAgentLevel(alLook)
      var applied = false
      discard st.runCommand(Frontend(), $(%*{"kind": "display preset",
        "presetAction": "save", "presetName": "Forbidden"}), applied)
      doAssert not applied and st.livePresets.len == 1
      st.useLiveAgentLevel(alChange)
      let answer = st.runCommand(Frontend(), $(%*{"kind": "display preset",
        "presetAction": "save", "presetName": "Temporary"}), applied)
      doAssert applied, answer
      doAssert st.livePresets.len == 2, "temporary preset missing"
      doAssert st.project.revision == revision, "agent changed the document"
      st.apply Command(kind: ckDisplayPreset, panel: MainPanel, presetAction: paApply,
        presetName: "User")
      st.flushFiles()
      st.shutdown()
    block throughTheCommand:
      var st = initAppState()
      st.rememberFilesIn(dir)
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject)
      doAssert st.project.doc.displayPresets.len == 1 and st.livePresets[0].name == "User",
        "Apply kept Temporary"
      st.apply Command(kind: ckDisplayPreset, panel: MainPanel, presetAction: paDelete,
        presetName: "User")
      st.apply Command(kind: ckOpen, paths: @[record])
      doAssert st.settle(st.panel(MainPanel).layout.traces > 0)
      var d = st.panel(MainPanel).layers[0].display
      d.orientation = orTimeAcross
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
      let turned = st.panel(MainPanel).layers[0].display
      # save what is shown, change it, apply the preset: back as it was
      st.apply Command(kind: ckDisplayPreset, panel: MainPanel, presetAction: paSave,
        presetName: "Turned")
      doAssert st.livePresets.len == 1 and st.project.doc.displayPresets.len == 1
      d = withPreset(turned, Look)
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
      doAssert st.panel(MainPanel).layers[0].display.colourMap == cmViridis
      st.apply Command(kind: ckDisplayPreset, panel: MainPanel, presetAction: paSave,
        presetName: "Viridis")
      st.apply Command(kind: ckDisplayPreset, panel: MainPanel, presetAction: paApply,
        presetName: "turned")
      doAssert sameLook(st.panel(MainPanel).layers[0].display, turned)
      doAssert st.panel(MainPanel).layers[0].display.orientation == orTimeAcross
      st.apply Command(kind: ckDisplayPreset, panel: MainPanel, presetAction: paApply,
        presetName: "Viridis")
      doAssert st.panel(MainPanel).layers[0].display.mode == dmDensity
      doAssert st.panel(MainPanel).layers[0].display.colourMap == cmViridis
      doAssert st.panel(MainPanel).layers[0].display.orientation == orTimeAcross
      # what cannot be done is said, and changes nothing
      for level in [alKeep, alWrite]:
        st.useLiveAgentLevel(level)
        let revision = st.project.revision
        for action in ["save", "apply", "rename", "delete"]:
          if action == "apply":
            st.apply Command(kind: ckDisplayPreset, panel: MainPanel,
              presetAction: paApply, presetName: "Turned")
          var applied = false
          let name = if action == "delete": "Changed" else: "Temporary"
          let answer = st.runCommand(Frontend(), $(%*{"kind": "display preset",
            "presetAction": action, "presetName": name, "presetNewName": "Changed"}), applied)
          doAssert applied, answer
          doAssert st.project.revision == revision, "agent changed the document"
          case action
          of "save": doAssert st.livePresets.find(name) >= 0
          of "rename": doAssert st.livePresets.find("Changed") >= 0
          of "delete": doAssert st.livePresets.find(name) < 0
          else: doAssert sameLook(st.panel(MainPanel).layers[0].display, Look)
        doAssert st.livePresets.len == 2
      st.apply Command(origin: coAgent, kind: ckDisplayPreset, panel: MainPanel,
        presetAction: paSave, presetName: "Temporary")
      doAssert st.livePresets.len == 3
      let before = st.livePresets
      let revision = st.project.revision
      st.apply Command(kind: ckDisplayPreset, panel: MainPanel, presetAction: paRename,
        presetName: "Viridis", presetNewName: "temporary")
      doAssert st.project.revision == revision, "rejected rename changed the document"
      doAssert st.log[st.log.len - 1].text.startsWith("Ignored \"display preset\": a display"),
        "a refused rename was not said as ignored: " & st.log[st.log.len - 1].text
      st.apply Command(kind: ckDisplayPreset, panel: MainPanel, presetAction: paApply,
        presetName: "nothing")
      st.apply Command(kind: ckDisplayPreset, panel: MainPanel, presetAction: paSave,
        presetName: " ")
      doAssert samePresets(st.livePresets, before)
      var said = 0
      for e in st.log:
        if e.severity == sevWarning and "display preset" in e.text: inc said
      doAssert said == 3, "said " & $said & " of 3"
      st.apply Command(kind: ckDisplayPreset, panel: MainPanel, presetAction: paApply,
        presetName: "Turned")
      st.apply Command(origin: coAgent, kind: ckDisplayPreset, panel: MainPanel,
        presetAction: paSave, presetName: "Viridis")
      st.apply Command(kind: ckDisplayPreset, panel: MainPanel, presetAction: paRename,
        presetName: "viridis", presetNewName: "Section")
      st.apply Command(kind: ckDisplayPreset, panel: MainPanel, presetAction: paDelete,
        presetName: "Turned")
      doAssert st.livePresets.len == 2 and st.livePresets[0].name == "Section"
      doAssert sameLook(st.livePresets[0].display, turned)
      doAssert sameLook(st.project.doc.displayPresets[0].display, Look),
        "rename kept the temporary display"
      st.apply Command(kind: ckDisplayPreset, panel: MainPanel, presetAction: paRename,
        presetName: "Temporary", presetNewName: "Other")
      doAssert st.livePresets[1].name == "Other" and st.project.doc.displayPresets.len == 1,
        "a temporary rename reached the document"
      doAssert "for this run only" in st.log[st.log.len - 1].text, "missing conflict warning"
      st.apply Command(kind: ckDisplayPreset, panel: MainPanel, presetAction: paSave,
        presetName: "Another")
      doAssert st.project.doc.displayPresets.len == 2 and
        st.project.doc.displayPresets[1].name == "Another", "Save copied the temporary list"
      st.apply Command(kind: ckDisplayPreset, panel: MainPanel, presetAction: paDelete,
        presetName: "Another")
      st.flushFiles()
      st.shutdown()
    block keptForTheNextRun:
      var st = initAppState()
      st.rememberFilesIn(dir)
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject)
      doAssert st.livePresets.len == 1 and
        st.livePresets[0].display.colourMap == cmViridis,
        "the presets did not come back: " & $st.livePresets
      st.shutdown()

  echo "tdisplaypresets: ok"

when isMainModule:
  main()
