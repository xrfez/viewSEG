## A table's sort reaches the window book only from the user's own press on
## that table's header row. ImGui also dirties a sort spec for its own
## reasons (a spec the program pushed, a column that is not shown, buffers
## compacted after the table was unshown): those are read, never posted.
## Where the book has a sort and that column is shown, the book's sort is
## put back into the table.

import imguin/cimgui

type
  ColumnSort* = object
    ## A sort as a table column index and a direction.
    column*: int
    descending*: bool

proc headerPressed*(): bool =
  ## Whether the header cell just submitted (`igTableHeader`) was released
  ## while still hovered: the press that changes the sort. A press that
  ## leaves the cell is not one. Call it immediately after `igTableHeader`,
  ## before another item is submitted.
  igIsItemDeactivated() and igIsItemHovered(0)

proc readSpec(specs: ptr ImGuiTableSortSpecs): ColumnSort =
  let s = specs.Specs[]
  ColumnSort(column: int(s.ColumnIndex),
    descending: s.SortDirection == ImGui_SortDirection_Descending)

proc pushSort(col: int; down: bool; specs: ptr ImGuiTableSortSpecs) =
  igTableSetColumnSortDirection(cint(col),
    if down: ImGui_SortDirection_Descending else: ImGui_SortDirection_Ascending, false)
  discard igTableGetSortSpecs()
  specs.SpecsDirty = false

proc reconcileSort*(pressed: bool; bookCol: int; bookDown, chosen, shown: bool;
    specs: ptr ImGuiTableSortSpecs; standIn: ColumnSort; hadSort: var bool;
    pushDefault: bool; defaultCol: int): tuple[follow: ColumnSort; post: bool] =
  ## What the rows follow this frame, and whether the user's press changed the
  ## sort, so the caller posts it. `chosen` is whether the book has a sort;
  ## `shown` is whether that column is in the table (`bookCol` is its index
  ## then). `standIn` is what the rows follow when the book's column is not
  ## shown. When the book goes from a chosen sort back to none and
  ## `pushDefault`, column `defaultCol` ascending is pushed once. `hadSort`
  ## is that latch, kept by the caller.
  if specs == nil:
    if chosen and shown:
      hadSort = true
      return (ColumnSort(column: bookCol, descending: bookDown), false)
    return (standIn, false)
  let dirty = specs.SpecsDirty
  specs.SpecsDirty = false
  let asked = if specs.SpecsCount > 0: readSpec(specs) else: standIn
  if pressed and dirty and specs.SpecsCount > 0:
    let changed = not chosen or not shown or asked.column != bookCol or
      asked.descending != bookDown
    if changed:
      hadSort = true
      return (asked, true)
  if chosen and shown:
    hadSort = true
    if asked.column != bookCol or asked.descending != bookDown:
      pushSort(bookCol, bookDown, specs)
    return (ColumnSort(column: bookCol, descending: bookDown), false)
  if chosen:
    hadSort = true
    return (standIn, false)
  if hadSort and pushDefault:
    hadSort = false
    pushSort(defaultCol, false, specs)
    return (ColumnSort(column: defaultCol, descending: false), false)
  hadSort = false
  (asked, false)
