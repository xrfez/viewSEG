## The fields of the frontend's tray, notices and drop zone. A separate module so
## its imports are not the frontend's.

import viewSEG/ui/imgui/[dropzone, notices, trayflow]

proc trayFieldsPrivate*(): bool =
  ## None of `TrayFlow`'s six fields is named outside its module. `problem` and
  ## `hides` are also the accessors, so a write is what the field itself would
  ## allow and the accessor does not.
  not compiles(TrayFlow().allowed) and not compiles(TrayFlow().tried) and
    not compiles(TrayFlow().asked) and not compiles(TrayFlow().hidden) and
    not compiles(block:
      var t = TrayFlow()
      t.problem = "x") and
    not compiles(block:
      var t = TrayFlow()
      t.hides = 1)

proc noticeFieldsPrivate*(): bool =
  ## Neither of `Notices`' two fields is named outside its module.
  not compiles(Notices().noticed) and not compiles(Notices().shown)

proc dropFieldsPrivate*(): bool =
  ## None of `DropZone`'s four fields is named outside its module.
  not compiles(DropZone().paths) and not compiles(DropZone().seenAt) and
    not compiles(DropZone().window) and not compiles(DropZone().pos)
