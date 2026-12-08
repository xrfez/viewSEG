## The "File memory" window (Edit > File memory...): what viewSEG remembers
## about the files opened (their kills and polarity reversals, kept beside
## them by their content, `core/filememory`), a row per file: the name it
## was last seen under, when it was last opened, what is kept, the file's
## size and its entry's. Entries go only through this window: the one
## selected, those not opened for a number of days, or those whose file is
## gone; each removal first lists what it takes away and waits for a
## confirmation, and each entry removed is said in Messages.
##
## Above the list, where what it lists is kept: the open project's working database and its
## file on this computer (never in the project folder). Below the list, what the records
## database holds: its files, edits, job rows and
## size on disk (the free part shown), and what removing old records would take
## (`ckLookDatabase`, read on the store thread); Remove old records lists the plan and asks
## first, then deletes it in one write (`ckCompactDatabase`). The file keeps its size and
## reuses the space. The list is read again. While a file open now is still being
## identified it is dimmed (`IdentifyingWhy`). The
## age limit of the plan is a setting edited here (`Settings.recordsAgeDays`, D150); an
## opening of the database whose plan holds a file older than it opens the window.
##
## A floating window, as "Import survey" is; it reads the store again
## (`ckFileMemory`, `ckLookDatabase`) when it opens and on Refresh.

import std/sequtils
import imguin/cimgui
import ../../core/state
import ../../view/[memorylist, theme]
import chrome, focus, icons, placement, style

type
  Removal = enum
    rmNone, rmSelected, rmOld, rmGone

  MemoryUi* = object
    ## The window's own state between frames.
    shown*: bool
    bringUp: bool
    placeAgain: bool
    ask: bool            ## read the store again next frame
    focus: FocusClicks
    selected: string     ## the selected entry's document; "" for none
    days*: int32 = 90    ## "not opened for" this many days
    asked: Removal       ## a removal waiting for its confirmation
    going: seq[MemoryRow]
      ## the entries it takes away, as they were listed when it was asked
      ## for (a listing that comes meanwhile changes the rows, not these)
    popup: bool ## open the confirmation next frame
    compactPopup: bool ## open the compaction's confirmation next frame
    compactPlan: int ## the plan that confirmation shows (`planRevision`)
    compactions: int ## the compactions seen ended: one more lists again
    offers: int ## the plans the database's opening showed: one more opens the window
    rows: seq[MemoryRow] ## the listing's rows, made again when it changes
    rowsRev: int = -1 ## the listing's revision they were made from

  MemoryOutput* = object
    commands*: seq[Command]

proc open*(ui: var MemoryUi) =
  ## Shows the window, in front, and reads the store again.
  ui.shown = true
  ui.bringUp = true
  ui.ask = true

proc placeAgain*(ui: var MemoryUi) =
  ## Puts the window back at its first place and size when next drawn.
  ui.placeAgain = true

proc tip(text: string) =
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint or
      ImGui_HoveredFlags_AllowWhenDisabled.cint) and igBeginItemTooltip():
    igPushTextWrapPos(igGetFontSize() * 30)
    igTextUnformatted(text.cstring, nil)
    igPopTextWrapPos()
    igEndTooltip()

proc button(label, mark, help: string; enabled: bool; marks: var Marks): bool =
  igBeginDisabled(not enabled)
  result = igButton(label.cstring, ImVec2_c(x: 0, y: 0))
  igEndDisabled()
  marks.mark(mark)
  tip(help)

const
  confirmId = "Remove from the file memory?###memory.confirm"
  compactId = "Remove old records?###memory.compact.confirm"

proc drawConfirm(ui: var MemoryUi; res: var MemoryOutput; marks: var Marks) =
  ## The confirmation: what the removal asked for takes away, then Remove or
  ## Cancel.
  if ui.popup:
    igOpenPopup_Str(confirmId.cstring, 0)
    ui.popup = false
  igSetNextWindowSize(ImVec2_c(x: igGetFontSize() * 30, y: 0), ImGui_Cond_Appearing.cint)
  centreModal(confirmId)
  if igBeginPopupModal(confirmId.cstring, nil, ImGui_WindowFlags_AlwaysAutoResize.cint):
    marks.markWindow("memory.confirm")
    let n = ui.going.len
    igTextWrapped("%s", (if n == 1: "This is forgotten:" else: $n &
      " files are forgotten:").cstring)
    let shownRows = min(n, 12)
    for j in 0 ..< shownRows:
      let r = ui.going[j]
      igBulletText("%s", (r.name & "  (" & r.kept & ")").cstring)
    if n > shownRows: igBulletText("%s", ("and " & $(n - shownRows) & " more").cstring)
    igTextWrapped("%s", ("Their kills and polarity reversals are no longer brought back " &
      "when they are opened. The files themselves are not touched.").cstring)
    igSeparator()
    if igButton((IconTrash & "  Remove").cstring, ImVec2_c(x: 0, y: 0)):
      var docs: seq[string]
      for r in ui.going: docs.add r.doc
      res.commands.add Command(kind: ckForgetFiles, forget: docs)
      if ui.selected in docs: ui.selected = ""
      ui.going.setLen 0
      igCloseCurrentPopup()
    marks.mark("memory.confirm.remove")
    tip("Forget these files' kills and polarity reversals (the files themselves stay)")
    igSameLine(0, -1)
    if igButton("Cancel", ImVec2_c(x: 0, y: 0)) or igIsKeyPressed_Bool(ImGui_Key_Escape,
        false):
      ui.going.setLen 0
      igCloseCurrentPopup()
    marks.mark("memory.confirm.cancel")
    tip("Keep them in the file memory (Escape)")
    igEndPopup()

proc drawCompact(ui: var MemoryUi; st: AppState; rows: openArray[MemoryRow];
    res: var MemoryOutput; marks: var Marks) =
  ## The removal's confirmation: what the plan shown removes, then Remove old records or
  ## Cancel. A plan read again meanwhile closes it: what it named is no longer what would go.
  if ui.compactPopup:
    igOpenPopup_Str(compactId.cstring, 0)
    ui.compactPopup = false
  igSetNextWindowSize(ImVec2_c(x: igGetFontSize() * 32, y: 0), ImGui_Cond_Appearing.cint)
  centreModal(compactId)
  if igBeginPopupModal(compactId.cstring, nil, ImGui_WindowFlags_AlwaysAutoResize.cint):
    marks.markWindow("memory.compact.confirm")
    let page = st.recordsPage
    if page.planRevision != ui.compactPlan: igCloseCurrentPopup()
    igTextWrapped("%s", planWords(page.plan, page.planFrees, page.planBefore).cstring)
    let names = planNames(page.plan, rows)
    let shownNames = min(names.len, 12)
    for j in 0 ..< shownNames: igBulletText("%s", names[j].cstring)
    if names.len > shownNames: igBulletText("%s", ("and " & $(names.len - shownNames) &
      " more").cstring)
    igTextWrapped("%s", ("Their kills and polarity reversals are no longer brought back " &
      "when they are opened. The file keeps its size and reuses the space. " &
      "The files themselves are not touched; files open now are kept.").cstring)
    igSeparator()
    let identifying = st.fileIdentifying
    igBeginDisabled(identifying)
    if igButton((IconTrash & "  Remove old records").cstring, ImVec2_c(x: 0, y: 0)) and
        not identifying:
      res.commands.add Command(kind: ckCompactDatabase, planRevision: ui.compactPlan)
      igCloseCurrentPopup()
    igEndDisabled()
    marks.mark("memory.compact.go")
    if identifying: marks.mark("memory.compact.go.disabled")
    tip(if identifying: IdentifyingWhy else:
      "Remove what is listed. The file keeps its size and reuses the space (it starts " &
      "at once; work goes on)")
    igSameLine(0, -1)
    if igButton("Cancel", ImVec2_c(x: 0, y: 0)) or igIsKeyPressed_Bool(ImGui_Key_Escape,
        false):
      igCloseCurrentPopup()
    marks.mark("memory.compact.cancel")
    tip("Keep everything (Escape)")
    igEndPopup()

proc drawMemory*(ui: var MemoryUi; title: string; st: AppState; t: Theme;
    marks: var Marks): MemoryOutput =
  ## The window, titled `title`, while it is open. It opens by itself on the compaction plan
  ## an opening of the records database found files older than the age limit in.
  if st.recordsPage.offers != ui.offers:
    ui.offers = st.recordsPage.offers
    ui.open()
  if not ui.shown: return
  if st.recordsPage.compactions != ui.compactions: # what a compaction removed goes
    ui.compactions = st.recordsPage.compactions
    result.commands.add Command(kind: ckFileMemory)
  if ui.ask:
    result.commands.add Command(kind: ckFileMemory)
    result.commands.add Command(kind: ckLookDatabase)
    ui.ask = false
  if ui.bringUp:
    igSetWindowFocus_Str(title.cstring)
    ui.bringUp = false
  let vp = igGetMainViewport()
  let cond = if ui.placeAgain: ImGui_Cond_Always.cint else: ImGui_Cond_FirstUseEver.cint
  ui.placeAgain = false
  igSetNextWindowPos(ImVec2_c(x: vp.WorkPos.x + vp.WorkSize.x / 2, y: vp.WorkPos.y +
    vp.WorkSize.y / 2), cond, ImVec2_c(x: 0.5, y: 0.5))
  igSetNextWindowSize(ImVec2_c(x: min(igGetFontSize() * 52, vp.WorkSize.x - 40),
    y: min(igGetFontSize() * 26, vp.WorkSize.y - 40)), cond)
  var open = true
  if igBegin(title.cstring, addr open, ImGui_WindowFlags_NoDocking.cint):
    ui.focus.watch()
    marks.markWindow("memory")
    let list = st.memoryList
    if ui.rowsRev != list.revision: # not every frame: thousands of entries in words
      ui.rows = memoryRows(list.records)
      ui.rowsRev = list.revision
    template rows: untyped = ui.rows
    igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlTextDim]))
    let project = if st.inProject and not st.project.readOnly: st.project.doc.name else: ""
    igTextWrapped("%s", aboutWords(st.recordsFile, project).cstring)
    igPopStyleColor(1)
    marks.mark("memory.about")
    if list.listing: igTextDisabled("Reading...")
    elif list.listed and rows.len == 0: igTextDisabled("Nothing is remembered.")
    for p in list.problems:
      igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlWarning]))
      igTextWrapped("%s", (IconWarning & "  " & p).cstring)
      igPopStyleColor(1)
    let page = st.recordsPage
    let held = if page.counted: page.dbCounts.countsWords
      elif page.lookWhy.len > 0: "What the database holds cannot be read: " & page.lookWhy
      else: "Counting what the database holds..."
    let planned = if page.compacting: "Removing old records..."
      elif page.planned: planWords(page.plan, page.planFrees, page.planBefore)
      elif page.planWhy.len > 0: "What removing old records would take cannot be read: " &
        page.planWhy
      else: "Planning which old records would go..."
    let wide = igGetContentRegionAvail().x
    let footer = (igGetFrameHeightWithSpacing() + igGetStyle().ItemSpacing.y) * 3 +
      igCalcTextSize(held.cstring, nil, false, wide).y +
      igCalcTextSize(planned.cstring, nil, false, wide).y + igGetStyle().ItemSpacing.y * 2
    const flags = ImGui_TableFlags_RowBg.cint or ImGui_TableFlags_BordersInnerV.cint or
      ImGui_TableFlags_ScrollY.cint or ImGui_TableFlags_Resizable.cint
    if rows.len > 0 and igBeginTable("##memory", 6, flags, ImVec2_c(x: 0, y: -footer), 0):
      igTableSetupScrollFreeze(0, 1)
      igTableSetupColumn("File", ImGui_TableColumnFlags_WidthStretch.cint, 0, 0)
      igTableSetupColumn("Last opened", ImGui_TableColumnFlags_WidthFixed.cint, 0, 0)
      igTableSetupColumn("Kept", ImGui_TableColumnFlags_WidthStretch.cint, 0, 0)
      igTableSetupColumn("Size", ImGui_TableColumnFlags_WidthFixed.cint, 0, 0)
      igTableSetupColumn("Entry", ImGui_TableColumnFlags_WidthFixed.cint, 0, 0)
      igTableSetupColumn("Where", ImGui_TableColumnFlags_WidthFixed.cint, 0, 0)
      igTableHeadersRow()
      let clipper = ImGuiListClipper_ImGuiListClipper()           # only the rows in view
      ImGuiListClipper_Begin(clipper, cint(rows.len), -1)
      while ImGuiListClipper_Step(clipper):
        for i in clipper.DisplayStart ..< clipper.DisplayEnd:
          template r: untyped = rows[i]
          igPushID_Int(cint(i))
          igTableNextRow(0, 0)
          discard igTableNextColumn()
          if igSelectable_Bool(r.name.cstring, r.doc == ui.selected,
              ImGui_SelectableFlags_SpanAllColumns.cint, ImVec2_c(x: 0, y: 0)) and ui.focus.acts:
            ui.selected = if r.doc == ui.selected: "" else: r.doc
          marks.mark("memory.row." & $i)
          tip(r.path)
          discard igTableNextColumn()
          igTextUnformatted(r.opened.cstring, nil)
          discard igTableNextColumn()
          igTextUnformatted(r.kept.cstring, nil)
          discard igTableNextColumn()
          igTextUnformatted(r.size.cstring, nil)
          discard igTableNextColumn()
          igTextUnformatted(r.entry.cstring, nil)
          discard igTableNextColumn()
          if r.gone:
            igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlWarning]))
            igTextUnformatted("gone", nil)
            igPopStyleColor(1)
            tip("No file of this size is at " & r.path & " any more (moved, renamed or " &
              "deleted). A file moved keeps what is remembered: open it to bring it back")
          elif r.looking:
            igTextDisabled("looking...")
            tip("Looking for it at " & r.path)
          elif r.silent:
            igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlWarning]))
            igTextUnformatted("not answering", nil)
            igPopStyleColor(1)
            tip("The drive of " & r.path & " did not answer within 3 seconds (a network " &
              "drive?), so this is not counted as gone. Refresh looks again")
          elif r.unreached:
            igTextDisabled("not found")
            tip("The folder " & r.path & " was in is not there or cannot be looked at (a " &
              "network drive not connected?), so this is not counted as gone")
          else:
            igTextDisabled("in place")
          igPopID()
      ImGuiListClipper_End(clipper)
      ImGuiListClipper_destroy(clipper)
      igEndTable()
    igTextWrapped("%s", held.cstring)
    marks.mark("memory.counts")
    igTextWrapped("%s", planned.cstring)
    marks.mark("memory.plan")
    let at = block:
      var x = -1
      for i, r in rows:
        if r.doc == ui.selected: x = i
      x
    let enabled = not list.listing
    if button(IconTrash & "  Remove", "memory.remove", "Forget the file selected in the " &
        "list", enabled and at >= 0, marks) and ui.focus.acts:
      (ui.asked, ui.going, ui.popup) = (rmSelected, @[rows[at]], true)
    igSameLine(0, -1)
    let gone = goneRows(rows)
    if button(IconTrash & "  Remove the gone (" & $gone.len & ")", "memory.gone",
        "Forget the files that are not where they were last seen", enabled and gone.len > 0,
        marks) and ui.focus.acts:
      (ui.asked, ui.going, ui.popup) = (rmGone, gone.mapIt(rows[it]), true)
    igSameLine(0, -1)
    if button(IconRefresh & "  Refresh", "memory.refresh", "Read the file memory again",
        enabled, marks):
      ui.ask = true
    igSameLine(0, -1)
    let identifying = st.fileIdentifying
    if button(IconTrash & "  Remove old records", "memory.compact", if identifying:
        IdentifyingWhy
        else: "Remove what the plan names. The file keeps its size and reuses the space; " &
        "asks first", page.planned and page.plan.len > 0 and
        not page.compacting and not identifying, marks) and ui.focus.acts:
      (ui.compactPlan, ui.compactPopup) = (page.planRevision, true)
    if identifying:
      marks.mark("memory.compact.disabled")
      marks.mark("memory.compact tip " & IdentifyingWhy)
    let old = notOpenedFor(rows, int(ui.days))
    if button(IconTrash & "  Remove those not opened for", "memory.old",
        "Forget the files not opened for this many days or more (" & $old.len & " now)",
        enabled and old.len > 0, marks) and ui.focus.acts:
      (ui.asked, ui.going, ui.popup) = (rmOld, old.mapIt(rows[it]), true)
    igSameLine(0, -1)
    igSetNextItemWidth(igGetFontSize() * 6)
    discard igInputInt("days", addr ui.days, 1, 30, 0)
    ui.days = clamp(ui.days, 0, 100_000)
    marks.mark("memory.days")
    tip("Files not opened for this many days or more are the ones that button forgets")
    var age = int32(st.settings.recordsAgeDays)
    igSetNextItemWidth(igGetFontSize() * 6)
    if igInputInt("##memory.age", addr age, 1, 30, 0) and
        clamp(int(age), 0, MaxRecordsAgeDays) != st.settings.recordsAgeDays:
      var s = st.settings
      s.recordsAgeDays = clamp(int(age), 0, MaxRecordsAgeDays)
      result.commands.add Command(kind: ckSettings, settings: s)
      result.commands.add Command(kind: ckLookDatabase)
    marks.mark("memory.age")
    tip("A file not seen for this many days is in the plan, and each time the records " &
      "database opens, a plan holding one opens this window (nothing goes unless you " &
      "confirm it). 0: no age limit, and nothing done by itself. Kept in the settings")
    igSameLine(0, -1)
    igTextUnformatted("days: the age limit for removing old records (0: none)", nil)
    ui.drawConfirm(result, marks)
    ui.drawCompact(st, rows, result, marks)
    ui.focus.settle()
  igEnd()
  if not open: ui.shown = false
