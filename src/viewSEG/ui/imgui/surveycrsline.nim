## The Files window's line for the survey files that need a coordinate system: those the
## core keeps waiting because they give latitude and longitude and their headers name no
## datum (`waitingForCrs`), named in one line read each frame, with "Choose system...".
## The click opens the coordinate-system chooser on the geographic systems, as its own
## popup; OK chooses that one system for every file waiting then (`chooseWaitingCrs`: they
## load); Cancel changes nothing. Nothing here keeps a copy of the files, and nothing opens
## by itself.

import std/os
import imguin/cimgui
import ../../core/state
import ../../view/theme
import crschooser, icons, marks, style

const
  PopupId = "Choose the coordinate system###crs.surveyfiles"
  NamesShown = 3 ## file names the line says before "and N more"

type SurveyCrsLine* = object
  ## The line's own state between frames: the chooser it opens.
  chooser: CrsChooser

func waitingNames*(paths: openArray[string]): string =
  ## The names of the waiting files `paths` in words: "a.p1", "a.p1 and b.r", "a.p1, b.r,
  ## c.p1 and 2 more files"; "" for none.
  var names: seq[string] = @[]
  for i in 0 ..< min(paths.len, NamesShown): names.add paths[i].extractFilename
  if paths.len > NamesShown: names.add $(paths.len - NamesShown) & " more files"
  for i, name in names:
    if i > 0: result.add(if i == names.high: " and " else: ", ")
    result.add name

func waitingWords*(paths: openArray[string]): string =
  ## The line: which files need a coordinate system.
  waitingNames(paths) & (if paths.len == 1: " needs" else: " need") & " a coordinate system"

proc pollGridFolders*(line: var SurveyCrsLine; st: var AppState) =
  ## Handles the chooser's grid job results while it is closed.
  line.chooser.pollGridFolders(st)

proc drawSurveyCrsLine*(line: var SurveyCrsLine; st: AppState; t: Theme; marks: var Marks) =
  ## The line and its button, while survey files wait for a system; nothing otherwise.
  let waiting = st.waitingForCrs
  if waiting.len > 0:
    let words = waitingWords(waiting)
    igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlWarning]))
    igTextWrapped("%s", (IconWarning & "  " & words & ".").cstring)
    igPopStyleColor(1)
    marks.mark("files.crs " & words)
    if igSmallButton("Choose system...##filescrs"): line.chooser.open(geographic = true)
    marks.mark("files.crs.choose")
    if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint) and igBeginItemTooltip():
      igPushTextWrapPos(igGetFontSize() * 30)
      igTextUnformatted(("Choose the one geographic system (the datum) these files give " &
        "their latitude and longitude in: they load on the map with it. Files of an import " &
        "with a seismic file open load on the map only: import the survey again to match " &
        "them to its traces.").cstring, nil)
      igPopTextWrapPos()
      igEndTooltip()

proc drawSurveyCrsChooser*(line: var SurveyCrsLine; st: AppState; t: Theme;
    marks: var Marks; needCatalog: var bool): string =
  ## The chooser the button opened, while it is open. The result is the code of the system
  ## accepted with OK this frame, else "". `needCatalog` as `drawCrsChooser` sets it.
  let waiting = st.waitingForCrs
  let heading = if waiting.len == 0: "No survey file waits for a coordinate system now."
    else: "The one system for " & waitingNames(waiting) & ": " &
      (if waiting.len == 1: "its headers name" else: "their headers name") & " no datum."
  line.chooser.drawCrsChooser(st, t, marks, needCatalog, heading = heading, popupId = PopupId)
