## The settings handler `windows.installHandler` gives Dear ImGui, on a real
## ImGui context (no window or GL needed). Dear ImGui copies the C++ struct
## `ImGuiSettingsHandler` (imgui_internal.h) from what it is handed, so ours
## must be as large, and the copy it keeps must hold our `WindowsUi` as
## `UserData` and no `CleanupFn`. The C++ size is measured, not assumed: Dear
## ImGui keeps its handlers side by side, so two registered one after the other
## lie `sizeof(ImGuiSettingsHandler)` apart. An imguin update that fixes or
## changes its struct is noticed here.
##
## Seen to fail: with `installHandler` registering imguin's
## `ImGuiSettingsHandler` (72 bytes, no `CleanupFn`) again, the copy Dear ImGui
## keeps has another `UserData` (our `WindowsUi` is its `CleanupFn`); with
## `SettingsHandler`'s `cleanupFn` field removed, its size is 72, not 80.

import std/importutils
import viewSEG/ui/imgui/windows
import imguin/cimgui

proc main*() =
  privateAccess(SettingsHandler)
  var w = WindowsUi()
  let ctx = igCreateContext(nil)
  defer: igDestroyContext(ctx)
  igGetIO_Nil().IniFilename = nil # nothing written to disk

  block keptCopy:
    w.installHandler()
    let kept = cast[ptr SettingsHandler](igFindSettingsHandler("viewSEG"))
    doAssert kept != nil
    doAssert kept.userData == addr w, "the copy Dear ImGui keeps has another UserData"
    doAssert kept.cleanupFn == nil, "the copy Dear ImGui keeps has a CleanupFn"
    doAssert kept.writeAllFn != nil and kept.readLineFn != nil

  block sizeOfTheCppStruct:
    var probe = SettingsHandler(typeName: "viewSEG-probe",
      typeHash: igImHashStr("viewSEG-probe", 0, 0))
    igAddSettingsHandler(cast[ptr ImGuiSettingsHandler](addr probe))
    let stride = cast[int](igFindSettingsHandler("viewSEG-probe")) -
      cast[int](igFindSettingsHandler("viewSEG"))
    doAssert stride == sizeof(SettingsHandler),
      "sizeof(ImGuiSettingsHandler) is " & $stride & " in C++, " & $sizeof(SettingsHandler) &
      " in SettingsHandler"

when isMainModule:
  main()
