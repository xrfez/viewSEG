## The map's options described for the window and for the agent: every filter
## and every layer listed has a doc with an id, a label and an explanation; ids
## are unique; a filter's value says on or off as the settings do; a layer's
## `change` names an offered command and its value follows the layer's toggle;
## the window's own names (`mapLayers`) are the docs' labels.
##
## Seen to fail: with `filterDocs` reading the filter's value from `hits`
## rather than the settings, "a filter is on when the settings say so" failed;
## with the highlight left out of `layerDocs`, "the highlight has a doc" failed.
##
## The Files window (`core/filesdocs`): every control has a row with an id, the label and
## tip the window draws, and the value the settings and the window book hold.
## Seen to fail: with `filesDocs` taking the explain text from a second literal, "the row's
## words are the window's" failed; with the Include subfolders row reading `off` always,
## "the subfolders value" failed; with the vibrator row not asking for signature files,
## "a sweep drop-down is unavailable without signature files" failed.

import std/[sets, strutils]
import viewSEG/core/[filesdocs, optiondocs, state, windowbook]
import viewSEG/ui/imgui/menus
import std/options
import viewSEG/remote/schema
import viewSEG/view/[maplayers, theme]
import utils/[fixtures, waiting]

proc offeredKind(change: string): bool =
  for k in Offered:
    if change.startsWith("command \"" & $k & "\""): return true

proc main*() =

  block everyFilterHasADoc:
    var st = initAppState()
    let docs = st.filterDocs
    doAssert docs.len == ord(high(MapFilter)) + 1, "a filter is missing from the docs"
    var ids: HashSet[string]
    for d in docs:
      doAssert d.id.startsWith("map.filter.") and d.label.len > 0 and d.explain.len > 0, $d
      doAssert d.id == d.id.toLowerAscii and not ids.containsOrIncl(d.id), "id: " & d.id
      doAssert d.value == "off" and "map filters" in d.change and d.refused.len == 0, $d
      doAssert d.available == (d.whyNot.len == 0), "a reason when it is not available: " & $d

  block filterIsOnWhenSettingsSay:
    var st = initAppState()
    var set = st.settings
    set.map.filters.incl mfDead
    st.apply Command(kind: ckSettings, settings: set)
    for d in st.filterDocs:
      doAssert (d.value == "on") == (d.id == "map.filter." & ($mfDead).toLowerAscii.replace(
        ' ', '-')), $d

  block layersHaveDocs:
    withFixtures fx:
      let sps = fx.mapSps()
      var st = initAppState()
      st.apply Command(kind: ckLoadSurvey, paths: @[sps.s])
      doAssert st.settle(st.survey.layers.len == 1)
      let docs = st.layerDocs
      let views = st.mapLayers(MapInk())
      doAssert docs.len == views.len and docs.len >= 2, "docs against layers"
      var ids: HashSet[string]
      for i, d in docs:
        doAssert d.label.len > 0 and d.explain.len > 0 and d.id.len > 0, $d
        doAssert d.id == d.id.toLowerAscii and not ids.containsOrIncl(d.id), "id: " & d.id
        doAssert d.change.offeredKind, "not an offered command: " & d.change
        doAssert d.label == layerLabel(views[i].name, views[i].points), $d
        doAssert d.value == (if views[i].shown: "on" else: "off"), $d
        doAssert d.explain == layerTip(views[i].key.kind, views[i].role), $d
      doAssert docs[^1].id == "map.layer.highlight", "the highlight has a doc"
      st.apply Command(kind: ckMapLayer, mapLayer: views[0].key, shown: false)
      doAssert st.layerDocs[0].value == "off", "hidden layer reads off"

  block filesRowsAreTheWindowsWords:
    var st = initAppState()
    let docs = st.filesDocs
    doAssert docs.len == ord(high(FilesOption)) + 1, "a control has no row"
    var ids: HashSet[string]
    for o in FilesOption:
      let d = docs[ord(o)]
      doAssert d.id == "files." & $o and not ids.containsOrIncl(d.id), "id: " & d.id
      doAssert d.label == filesLabel(o) and d.explain.len > 0, $d
      doAssert d.available == (d.whyNot.len == 0), $d
      doAssert (d.change.len == 0) == (d.refused.len > 0), "offered or refused: " & $d
      if o notin {foFollow, foUp}:
        doAssert d.explain == filesTip(o, st), "the row's words are the window's: " & $d
    doAssert FollowWords == filesLabel(foFollow) and filesTip(foFollow, st).endsWith(FollowHelp),
      "the menu's follow words"
    doAssert docs[ord(foSubfolders)].value == "off", "the subfolders value"
    doAssert not docs[ord(foUp)].available and docs[ord(foUp)].whyNot ==
      "The list holds chosen files, not a folder", "up with no folder"
    doAssert not docs[ord(foVibrator)].available and not docs[ord(foController)].available,
      "a sweep drop-down is unavailable without signature files"

  block filesValuesFollowTheState:
    var st = initAppState()
    st.apply Command(kind: ckSubfolders, subfolders: true)
    st.apply Command(kind: ckWindows, window: widFiles, windowPatch: WindowPatch(
      filter: some("shot"), vibrator: some(7)))
    var set = st.settings
    set.files.followLatest = true
    st.apply Command(kind: ckSettings, settings: set)
    let docs = st.filesDocs
    doAssert docs[ord(foSubfolders)].value == "on", "the subfolders value"
    doAssert docs[ord(foFilter)].value == "shot" and docs[ord(foVibrator)].value == "7", $docs
    doAssert docs[ord(foVibrator)].available, "a choice in force is shown"
    doAssert docs[ord(foFollow)].value == "on" and "on." in filesTip(foFollow, st)

  echo "toptiondocs: ok"

when isMainModule:
  main()
