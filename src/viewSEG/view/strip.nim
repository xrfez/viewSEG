## What the Seismic window's control strip shows, apart from drawing it:
## which groups a record and a display mode put in the strip, the sort
## drop-down's label and which of its rows are greyed, and the words the
## gain box shows.

import std/[math, strutils]
from ../core/numbertext import toFloatGuarded
import ../core/[gainlabel, panels]

from ../core/seismicdocs import SortRowKind, SortRow, SortPick, sortInUse, sortLabel, sortTip,
  presetUsable, presetTip, sortRows, sortPick

export gainDbText, SortRowKind, SortRow, SortPick, sortInUse, sortLabel, sortTip, presetUsable,
  presetTip, sortRows, sortPick


type
  StripGroup* = enum
    ## The strip's groups, left to right. The gear is not one of them: it
    ## stays at the right end of the first row. `sgComponents` is one toggle
    ## per component, drawn after the trace toggles when the record has more
    ## than one.
    sgRecord, sgZoom, sgDisplay, sgGain, sgFilters, sgSort, sgTraces, sgComponents

func showTraceToggles*(hasAuxiliary, seismicOn, auxOn: bool): bool =
  ## The Seismic / Aux toggles are drawn when the record has auxiliary
  ## traces, or seismic is off, or aux is on.
  hasAuxiliary or not seismicOn or auxOn

func showFills*(mode: DisplayMode): bool =
  ## The fill toggles are drawn in the two wiggle modes, not in density.
  mode != dmDensity

func showComponentToggles*(present: int): bool =
  ## The component toggles are drawn when the record, before the component
  ## filter, has more than one component. They stay while one is off.
  present > 1

func stripGroups*(showTraces: bool; showComponents = false;
    caps = capsOf(prSeismic)): seq[StripGroup] =
  ## The groups drawn, in order, of a panel with `caps`. `sgComponents` follows `sgTraces`
  ## when the record has more than one component. The groups before it stay as they are.
  if caps.stepsRecords: result.add sgRecord
  result.add [sgZoom, sgDisplay, sgGain]
  if caps.filters: result.add sgFilters
  if caps.sort: result.add sgSort
  if showTraces and caps.traceChoice: result.add sgTraces
  if showComponents and caps.traceChoice: result.add sgComponents

func freeRoom*(right, edge, reserve: float32; later: openArray[float32]): float32 =
  ## How much wider, in whole pixels, a group that ends at `right` can be drawn with no group
  ## of the strip wrapping for it: what the `later` groups (their widths in order, each with
  ## the gap before it) that fit up to `edge` leave of its line, less `reserve`.
  var used = right
  for width in later:
    if used + width > edge: break
    used += width
  max(0, floor(edge - used - reserve))

func parseGainDb*(text: string): float64 =
  ## A gain amount typed into the box: a bare number, or one followed by
  ## "dB". NaN when it is not a number.
  var s = text.strip
  if s.toLowerAscii.endsWith("db"):
    s = s[0 ..< s.len - 2].strip
  if s.len == 0: return NaN
  try:
    toFloatGuarded(s)
  except ValueError:
    NaN
