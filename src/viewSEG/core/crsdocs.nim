## The Choose the coordinate system window's labels and tooltips: one table the window
## draws from and the agent's `crsOptions` read gives. Rows follow the full chooser's
## draw order, then Close (the grid view only), even while the window is closed.
## Values stay empty: the search, the filters and the pick are the user's, and the
## read does not say which chooser is open. Catalog results share one row.

import command, optiondocs, state
from underlays import uaSystem

type
  CrsOption* = enum ## The chooser's controls, in draw order of the full window, then Close.
    crsQuery = "crs.query"
    crsProjected = "crs.projected"
    crsGeographic = "crs.geographic"
    crsDeprecated = "crs.deprecated"
    crsResult = "crs.result"
    crsUse = "crs.use"
    crsGrids = "crs.grids.open"
    crsOk = "crs.ok"
    crsCancel = "crs.cancel"
    crsClose = "crs.grids.close"

const
  QueryHint = "a code (2278, EPSG:2278) or words of the name, the area or the unit"
  NoProjectGrids = "No project is open"
  UserChoice = "This is the user's choice in the window; it is not kept and no command " &
    "sets it. An agent does not set the search or the filters, and there is no read of " &
    "the coordinate-system list. Set a system by its code with \"" & $ckProjectCrs &
    "\" or \"" & $ckChooseCrs & "\"."
  DismissRefusal = "Only the user can dismiss the chooser. A command makes nothing until " &
    "it is sent."
  GridsRefusal = "No command opens the project grids folder. The user opens it here."
  SetChange = "The window returns the code; the caller sets it. command \"" & $ckProjectCrs &
    "\": crsCode (the project's system, or the run's when no project is open; \"\" clears). " &
    "Requires keep. Refused while the project has a survey. command \"" & $ckChooseCrs &
    "\": crsChoice (path, code, byHand). Requires change. Stores the choice and loads " &
    "nothing. Refused while that survey file is loaded. The survey window's OK is not " &
    "this command: it sets one system for every waiting file, then loads them. command \"" &
    $ckUnderlay & "\": underlayDo " & $uaSystem & ", underlayFile, underlayCode. " &
    "Requires keep for a project-kept underlay and change for a session-only underlay. " &
    "A file the user added is refused: an agent does not set its coordinate system."

proc crsDocs*(st: AppState): array[CrsOption, OptionDoc] =
  ## The chooser's rows with their availability now. Every row is returned, including
  ## ones the window does not draw: Projected when only geographic systems are listed,
  ## Close outside the grid view, and Open project grids when no project is open.
  template view(name, tip: string): OptionDoc =
    OptionDoc(label: name, explain: tip, available: true, refused: UserChoice)
  result[crsQuery] = view(QueryHint,
    "Narrow the list by a code, or by words of the name, the area or the unit")
  result[crsProjected] = view("Projected", "List projected systems")
  result[crsGeographic] = view("Geographic",
    "List geographic systems (latitude and longitude)")
  result[crsDeprecated] = view("Include deprecated",
    "Also list systems the library marks deprecated")
  result[crsResult] = view("Search results",
    "Click a result to select it. Double-click to apply it.")
  result[crsUse] = OptionDoc(label: "Use",
    explain: "Use this system, the one the files' headers name",
    available: true, change: SetChange)
  let open = st.inProject
  result[crsGrids] = OptionDoc(label: "Open project grids folder",
    explain: "Make the project's grids folder if it is missing, open it, and refresh " &
      "the counts",
    available: open, whyNot: (if open: "" else: NoProjectGrids), refused: GridsRefusal)
  result[crsOk] = OptionDoc(label: "OK", explain: "Use the system that is picked",
    available: true, change: SetChange)
  result[crsCancel] = OptionDoc(label: "Cancel",
    explain: "Close the chooser without a choice", available: true, refused: DismissRefusal)
  result[crsClose] = OptionDoc(label: "Close", explain: "Close the grid view",
    available: true, refused: DismissRefusal)
  for option in CrsOption:
    result[option].id = $option

iterator crsRows*(st: AppState): OptionDoc =
  ## The chooser's rows in draw order for the named read, even while the window is closed.
  let docs = st.crsDocs
  for option in CrsOption:
    yield docs[option]
