## The "File memory" window (Edit > File memory...): what viewSEG remembers
## about the files opened (trace edits, choices and pick marks, kept by
## content, `core/filememory`), a row per file: the name it
## was last seen under, when it was last opened, what is kept, the file's
## size and its entry's. Entries go only through this window: the one
## selected, those not opened for a number of days, or those whose file is
## gone; each removal first lists what it takes away and waits for a
## confirmation, and each entry removed is said in Messages.
##
## Above the list, where what it lists is kept: the open project's working database and its
## file on this computer (never in the project folder). Below the list, what the records
## database holds: its files, edits, pick marks, job rows and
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

import std/[options, sequtils]
import imguin/cimgui
from explainmenu import TipWidth
import ../../core/[memorydocs, optiondocs, state]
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
    ask: bool              ## read the store again next frame
    focus: FocusClicks
    selected: string       ## the selected entry's document; "" for none
    days*: int32 = 90      ## "not opened for" this many days
    asked: Removal         ## a removal waiting for its confirmation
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
    choices: MemoryChoices ## the selection, days and confirmations shown in the current frame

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
    igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
    igTextUnformatted(text.cstring, nil)
    igPopTextWrapPos()
    igEndTooltip()

proc memoryOptions*(ui: MemoryUi; st: AppState): array[MemoryOption, OptionDoc] =
  ## Gives the currently drawn choices, or the controls without drafts when closed.
  if ui.shown and ui.choices.days.isSome:
    result = st.memoryDocs(ui.choices)
  else:
    result = st.memoryDocs()

proc button(row: OptionDoc; icon: string; marks: var Marks): bool =
  igBeginDisabled(not row.available)
  result = igButton((icon & "  " & row.label).cstring, ImVec2_c(x: 0, y: 0))
  igEndDisabled()
  marks.mark(row.id)
  tip(row.explain)

const
  confirmId = "Remove from the file memory?###memory.confirm"
  compactId = "Remove old records?###memory.compact.confirm"

proc drawConfirm(ui: var MemoryUi; st: AppState; res: var MemoryOutput; marks: var Marks) =
  ## The confirmation: what the removal asked for takes away, then Remove or
  ## Cancel.
  if ui.popup:
    igOpenPopup_Str(confirmId.cstring, 0)
    ui.popup = false
  igSetNextWindowSize(ImVec2_c(x: igGetFontSize() * 30, y: 0), ImGui_Cond_Appearing.cint)
  centreModal(confirmId)
  if igBeginPopupModal(confirmId.cstring, nil, ImGui_WindowFlags_AlwaysAutoResize.cint):
    marks.markWindow("memory.confirm")
    ui.choices.confirmingForget = true
    let n = ui.going.len
    igTextWrapped("%s", (if n == 1: "This is forgotten:" else: $n &
      " files are forgotten:").cstring)
    let shownRows = min(n, 12)
    for j in 0 ..< shownRows:
      let r = ui.going[j]
      igBulletText("%s", (r.name & "  (" & r.kept & ")").cstring)
    if n > shownRows: igBulletText("%s", ("and " & $(n - shownRows) & " more").cstring)
    igTextWrapped("%s", ("Their saved trace edits, choices and pick marks will be deleted. " &
      "The files themselves are not touched.").cstring)
    igSeparator()
    let remove = st.memoryDoc(moConfirmRemove, ui.choices)
    if igButton((IconTrash & "  " & remove.label).cstring, ImVec2_c(x: 0, y: 0)):
      var docs: seq[string]
      for r in ui.going: docs.add r.doc
      res.commands.add Command(kind: ckForgetFiles, forget: docs)
      if ui.selected in docs: ui.selected = ""
      ui.going.setLen 0
      igCloseCurrentPopup()
    marks.mark(remove.id)
    tip(remove.explain)
    igSameLine(0, -1)
    let cancel = st.memoryDoc(moConfirmCancel, ui.choices)
    if igButton(cancel.label.cstring, ImVec2_c(x: 0, y: 0)) or
        igIsKeyPressed_Bool(ImGui_Key_Escape, false):
      ui.going.setLen 0
      igCloseCurrentPopup()
    marks.mark(cancel.id)
    tip(cancel.explain)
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
    ui.choices.confirmingCompact = true
    let page = st.recordsPage
    if page.planRevision != ui.compactPlan: igCloseCurrentPopup()
    igTextWrapped("%s", planWords(page.plan, page.planBefore).cstring)
    let names = planNames(page.plan, rows)
    let shownNames = min(names.len, 12)
    for j in 0 ..< shownNames: igBulletText("%s", names[j].cstring)
    if names.len > shownNames: igBulletText("%s", ("and " & $(names.len - shownNames) &
      " more").cstring)
    igTextWrapped("%s", ("Their trace edits, choices and pick marks will be deleted. " &
      "The database keeps its size and reuses the space. " &
      "The files themselves are not touched; files open now are kept.").cstring)
    igSeparator()
    let go = st.memoryDoc(moCompactGo, ui.choices)
    if button(go, IconTrash, marks) and go.available:
      res.commands.add Command(kind: ckCompactDatabase, planRevision: ui.compactPlan)
      igCloseCurrentPopup()
    if not go.available: marks.mark("memory.compact.go.disabled")
    igSameLine(0, -1)
    let cancel = st.memoryDoc(moCompactCancel, ui.choices)
    if igButton(cancel.label.cstring, ImVec2_c(x: 0, y: 0)) or
        igIsKeyPressed_Bool(ImGui_Key_Escape, false):
      igCloseCurrentPopup()
    marks.mark(cancel.id)
    tip(cancel.explain)
    igEndPopup()

proc drawMemory*(ui: var MemoryUi; title: string; st: AppState; t: Theme;
    marks: var Marks): MemoryOutput =
  ## The window, titled `title`, while it is open. It opens by itself on the compaction plan
  ## an opening of the records database found files older than the age limit in.
  ui.choices = MemoryChoices()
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
    let project = if st.inProject: st.project.doc.name else: ""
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
      elif page.planned: planWords(page.plan, page.planBefore)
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
    let gone = goneRows(rows)
    let old = notOpenedFor(rows, int(ui.days))
    ui.choices = MemoryChoices(selected: at >= 0, days: some(int(ui.days)),
      gone: gone.len, old: old.len)
    if button(st.memoryDoc(moRemove, ui.choices), IconTrash, marks) and ui.focus.acts:
      (ui.asked, ui.going, ui.popup) = (rmSelected, @[rows[at]], true)
    igSameLine(0, -1)
    if button(st.memoryDoc(moGone, ui.choices), IconTrash, marks) and ui.focus.acts:
      (ui.asked, ui.going, ui.popup) = (rmGone, gone.mapIt(rows[it]), true)
    igSameLine(0, -1)
    if button(st.memoryDoc(moRefresh, ui.choices), IconRefresh, marks):
      ui.ask = true
    igSameLine(0, -1)
    let compact = st.memoryDoc(moCompact, ui.choices)
    if button(compact, IconTrash, marks) and ui.focus.acts:
      (ui.compactPlan, ui.compactPopup) = (page.planRevision, true)
    if compact.whyNot == IdentifyingWhy:
      marks.mark("memory.compact.disabled")
      marks.mark("memory.compact tip " & IdentifyingWhy)
    if button(st.memoryDoc(moOld, ui.choices), IconTrash, marks) and ui.focus.acts:
      (ui.asked, ui.going, ui.popup) = (rmOld, old.mapIt(rows[it]), true)
    igSameLine(0, -1)
    let days = st.memoryDoc(moDays, ui.choices)
    igSetNextItemWidth(igGetFontSize() * 6)
    discard igInputInt(days.label.cstring, addr ui.days, 1, 30, 0)
    ui.days = clamp(ui.days, 0, 100_000)
    ui.choices.days = some(int(ui.days))
    marks.mark(days.id)
    tip(days.explain)
    let ageDoc = st.memoryDoc(moAge, ui.choices)
    var age = int32(st.settings.recordsAgeDays)
    igSetNextItemWidth(igGetFontSize() * 6)
    if igInputInt("##memory.age", addr age, 1, 30, 0) and
        clamp(int(age), 0, MaxRecordsAgeDays) != st.settings.recordsAgeDays:
      var s = st.settings
      s.recordsAgeDays = clamp(int(age), 0, MaxRecordsAgeDays)
      result.commands.add Command(kind: ckSettings, settings: s)
      result.commands.add Command(kind: ckLookDatabase)
    marks.mark(ageDoc.id)
    tip(ageDoc.explain)
    igSameLine(0, -1)
    igTextUnformatted(ageDoc.label.cstring, nil)
    marks.mark("memory.age.label")
    ui.drawConfirm(st, result, marks)
    ui.drawCompact(st, rows, result, marks)
    ui.focus.settle()
  igEnd()
  if not open: ui.shown = false
