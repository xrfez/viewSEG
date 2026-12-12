## The fields of the frontend's test input. A separate module so its import is
## not the frontend's.

import viewSEG/ui/imgui/siminput

proc simFieldsPrivate*(): bool =
  ## None of `SimInput`'s four fields is named outside its module.
  not compiles(SimInput().typed) and not compiles(SimInput().pendingInput) and
    not compiles(SimInput().pressHeld) and not compiles(SimInput().pressHeldSince)
