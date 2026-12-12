## The fields of the frontend's docking layout. A separate module so its import
## is not the frontend's.

import viewSEG/ui/imgui/layoutflow

proc layoutFieldsPrivate*(): bool =
  ## None of `LayoutFlow`'s ten fields is named outside its module.
  ## `keepsLayouts` and `placed` are also the accessors, so a write is what
  ## the field itself would allow and the accessor does not.
  not compiles(LayoutFlow().checkPlaces) and not compiles(LayoutFlow().offScreen) and
    not compiles(LayoutFlow().arrangeNext) and not compiles(LayoutFlow().layoutLoads) and
    not compiles(LayoutFlow().startReset) and not compiles(LayoutFlow().layoutName) and
    not compiles(LayoutFlow().askLayoutName) and not compiles(LayoutFlow().layoutDone) and
    not compiles(block:
      var lay = LayoutFlow()
      lay.keepsLayouts = true) and
    not compiles(block:
      var lay = LayoutFlow()
      lay.placed = true)
