## The status bar's notes are cut to the room left of the theme and the scale, and the
## unseen error's line takes the room they leave, or a share of it where they leave none.
##
## `drawStatusBar` is drawn headless with notes of 300 characters: the theme stays inside
## the window at its right edge, each note ends in an ellipsis before it and shows whole on
## hover, a short note beside a long one stays whole, and a long line that is not a note
## (the map's coordinates) is clipped before the theme.
##
## Seen to fail: on the bar as it was, "the theme and the scale are not drawn"; with the
## notes drawn whole, "status.profile is not before the theme"; with each note given all
## the room, "status.firstbreak is not before the theme"; with no tooltip, "no tooltip with
## the whole of status.profile"; with a tooltip for every note, "a tooltip for a whole
## note"; with no clip rectangle, "text is drawn into the gap before the theme"; with the
## first note left on a new line, "the theme is not on the bar's line".
## For the error's line: with the notes not ending before it, "status.profile runs into
## the error"; with no least share (the fields' room alone), "the error has no room"; with
## the fields' width not used, "the error moved a short note"; with the line's newline kept,
## "the error is not on one line".
## Leaving the hand time out of the fields' or the error's width calculation, dropping its
## own reserved width, or letting another note go first all failed "the hand time does not
## fit in the status bar".
## Showing the hand time before the refusal at every width hid the reason. Dropping the full
## tooltip lost the hand time when only the refusal fit.
## Without clipping the squeezed error field, "text is drawn into the gap before the theme".

import std/[assertions, strutils]
import imguin/cimgui
import viewSEG/core/[geometry, jobs, pick, readout]
import viewSEG/ui/imgui/[chrome, fonts, marks]
import viewSEG/view/[jobstatus, theme]

const
  Gap = 16'f32
  Long = "stored ".repeat(43) # 301 characters
  Hand = "by hand 420.0 ms"

func markOf(marks: Marks; name: string): Rect =
  for (n, r) in marks:
    if n == name: return r

func labelOf(marks: Marks; name: string): string =
  let prefix = name & ".label:"
  for (n, _) in marks:
    if n.startsWith(prefix): return n.substr(prefix.len)

proc textInGap(left, right: float32): bool =
  ## Whether the bar shows a glyph between `left` and `right`.
  let window = igFindWindowByName("##statusbar")
  doAssert window != nil
  let list = window.DrawList
  let white = igGetIO_Nil().Fonts.TexUvWhitePixel
  let cmds = cast[ptr UncheckedArray[ImDrawCmd]](list.CmdBuffer.Data)
  # the library is built with 32-bit indices, though the binding's `ImDrawIdx` says 16
  let indices = cast[ptr UncheckedArray[uint32]](list.IdxBuffer.Data)
  let vertices = cast[ptr UncheckedArray[ImDrawVert]](list.VtxBuffer.Data)
  for c in 0 ..< list.CmdBuffer.Size.int:
    for i in 0 ..< cmds[c].ElemCount.int:
      let v = vertices[cmds[c].VtxOffset.int + indices[cmds[c].IdxOffset.int + i].int]
      if v.uv != white and v.pos.x > left and v.pos.x < right and v.pos.x < cmds[c].ClipRect.z:
        return true

proc draw(width: float32; at = Pick(); mapCursor = ""; linkNote = "";
    profileNote = ""; hover = ""; error = ErrorLine(); scale = 1'f32;
    job = JobStatus(); fields: seq[ReadoutField] = @[]): Marks =
  ## The marks of a bar `width` wide, after the pointer rested on the part named `hover`.
  let ctx = igCreateContext(nil)
  defer: igDestroyContext(ctx)
  let io = igGetIO_Nil()
  io.IniFilename = nil
  io.DisplaySize = ImVec2_c(x: width, y: 400)
  io.DeltaTime = 1.0 / 60
  io.BackendFlags = ImGui_BackendFlags_RendererHasTextures.cint
  igGetStyle().FontScaleMain = scale
  result = @[]
  var fieldsWidth = 0'f32
  for frame in 0 ..< 90:
    if frame == 5 and hover.len > 0:
      let r = result.markOf(hover)
      doAssert r.size.x > 0, hover & " is not drawn"
      ImGuiIO_AddMousePosEvent(io, r.pos.x + r.size.x / 2, r.pos.y + r.size.y / 2)
    igNewFrame()
    result.setLen 0
    fieldsWidth = drawStatusBar(Fonts(), EverforestDark,
      ChromeInfo(themeName: "Everforest Dark", scale: scale), job, fields, at, result,
      mapCursor, linkNote, profileNote, error = error, fieldsWidth = fieldsWidth).fieldsWidth
    igRender()
  if at.breaks.startsWith(Hand) and at.handRefusal.len == 0:
    let label = result.labelOf("status.firstbreak")
    let rect = result.markOf("status.firstbreak.label:" & label)
    let edge = result.markOf(if error.text.len > 0: "status.error" else: "status.theme")
    doAssert label.startsWith(Hand) and
      rect.size.x >= igCalcTextSize(Hand, nil, false, -1).x and
      rect.pos.x + rect.size.x <= edge.pos.x - Gap + 1,
      "the hand time does not fit in the status bar: " & $(width, scale, label, rect, edge)
  let theme = result.markOf("status.theme")
  if theme.size.x > 0:
    doAssert not textInGap(theme.pos.x - Gap + 1, theme.pos.x - 1),
      "text is drawn into the gap before the theme"

proc checkTheme(marks: Marks; width: float32): Rect =
  result = marks.markOf("status.theme")
  doAssert result.size.x > 0, "the theme and the scale are not drawn"
  let bar = marks.markOf("statusbar")
  doAssert abs(result.pos.y + result.size.y / 2 - (bar.pos.y + bar.size.y / 2)) <= 1,
    "the theme is not on the bar's line: " & $result
  doAssert result.pos.x > width / 2 and result.pos.x + result.size.x <= width,
    "the theme is not at the right of the window: " & $result

proc checkNote(marks: Marks; name: string; theme: Rect) =
  let r = marks.markOf(name)
  doAssert r.size.x > 0, name & " is not drawn"
  doAssert r.pos.x + r.size.x <= theme.pos.x - Gap + 1, name & " is not before the theme: " & $r
  doAssert abs(r.pos.y - theme.pos.y) < 1, name & " is not on the theme's line: " & $r

proc main*() =
  for width in [1280'f32, 640]:
    let alone = draw(width, profileNote = Long, hover = "status.profile")
    let theme = alone.checkTheme(width)
    alone.checkNote("status.profile", theme)
    doAssert alone.labelOf("status.profile").endsWith("…"), alone.labelOf("status.profile")
    var tip = false
    for (n, _) in alone:
      if n == "status.profile.tip:" & Long: tip = true
    doAssert tip, "no tooltip with the whole of status.profile"
  block every_note_long:
    let marks = draw(1280, Pick(inside: true, found: true, filterNote: Long, breaks: Long),
        linkNote = Long,
      profileNote = Long)
    let theme = marks.checkTheme(1280)
    for name in ["status.edits", "status.firstbreak", "status.link", "status.profile"]:
      marks.checkNote(name, theme)
      doAssert marks.labelOf(name).endsWith("…"), name & ": " & marks.labelOf(name)
  block a_short_note_stays_whole:
    let marks = draw(1280, linkNote = Long, profileNote = "Stored.", hover = "status.profile")
    let theme = marks.checkTheme(1280)
    marks.checkNote("status.link", theme)
    marks.checkNote("status.profile", theme)
    doAssert marks.labelOf("status.profile") == "Stored.", marks.labelOf("status.profile")
    doAssert marks.markOf("status.profile.tip:Stored.").size.x == 0, "a tooltip for a whole note"
  for width in [1280'f32, 900, 640]:
    let error = ErrorLine(text: Long, more: 2)
    let marks = draw(width, linkNote = Long, profileNote = Long, error = error,
      hover = "status.error")
    let theme = marks.checkTheme(width)
    marks.checkNote("status.error", theme)
    let line = marks.markOf("status.error")
    doAssert line.size.x > min(width / 3, 250), "the error has no room: " & $line
    let note = marks.markOf("status.profile")
    doAssert note.size.x == 0 or note.pos.x + note.size.x <= line.pos.x,
      "status.profile runs into the error: " & $note & " " & $line
    doAssert marks.labelOf("status.error").endsWith("…"), marks.labelOf("status.error")
    var tip, more = false
    for (n, _) in marks:
      if n == "status.error.tip:" & Long: tip = true
      if n == "status.error.more:+2": more = true
    doAssert tip, "no tooltip with the whole error"
    doAssert more, "no count of the others"
  block an_error_of_two_lines_stands_on_one:
    let marks = draw(1280, error = ErrorLine(text: "one\ntwo"))
    marks.checkNote("status.error", marks.checkTheme(1280))
    doAssert marks.markOf("status.error").size.y <= marks.markOf("status.theme").size.y + 1,
      "the error is not on one line"
  block an_error_beside_short_notes_moves_none:
    let without = draw(1280, linkNote = "Short.", profileNote = "Stored.")
    let marks = draw(1280, linkNote = "Short.", profileNote = "Stored.",
      error = ErrorLine(text: Long))
    for name in ["status.link", "status.profile"]:
      doAssert marks.markOf(name) == without.markOf(name) and
        marks.labelOf(name) == without.labelOf(name), "the error moved a short note: " & name
  block a_long_line_that_is_no_note:
    discard draw(1280, mapCursor = Long).checkTheme(1280)
  block the_hand_time_keeps_its_pixels:
    let sentence = Hand & "; " & Long
    let at = Pick(inside: true, found: true, filterNote: Long, breaks: sentence, handBreak: Hand)
    let job = JobStatus(shown: true, job: JobId(1), title: "Find first breaks", cancellable: true)
    for width in [900'f32, 1280, 1600, 1920]:
      for scale in [1'f32, 2]:
        let marks = draw(width, at, linkNote = "Trace is not on the map",
          error = ErrorLine(text: Long), scale = scale, job = job,
          fields = @[rfTraceId, rfAmplitude, rfRawAmplitude])
        let theme = marks.markOf("status.theme")
        doAssert theme.size.x > 0 and theme.pos.x + theme.size.x <= width
    let hovered = draw(900, at, hover = "status.firstbreak", job = job)
    doAssert hovered.labelOf("status.firstbreak").endsWith("…")
    doAssert hovered.markOf("status.firstbreak.tip:" & sentence).size.x > 0,
      "the hand time's tooltip lost the rest of the first-break readout"

  block the_read_only_reason_keeps_its_pixels:
    const Why = "the project's records database is read-only, so hand picks cannot be kept"
    let sentence = Hand & "; " & Long & "  " & Why
    let at = Pick(inside: true, found: true, breaks: sentence, handBreak: Hand, handRefusal: Why)
    let narrow = draw(720, at, hover = "status.firstbreak",
      linkNote = Long, error = ErrorLine(text: Long))
    doAssert narrow.labelOf("status.firstbreak") == Why,
      "the refusal alone should occupy the narrow first-break note"
    doAssert narrow.markOf("status.firstbreak.tip:" & sentence).size.x > 0,
      "the refusal's tooltip lost the full first-break readout"
    let wide = draw(1600, at)
    doAssert wide.labelOf("status.firstbreak") == Hand & "  " & Why,
      "the hand time and the refusal should both appear in the wide first-break note"

when isMainModule: main()
