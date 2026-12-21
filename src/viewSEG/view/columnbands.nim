## Fixed-width geometry for the SPS preview. Columns count from one, and
## horizontal positions start at the left edge of the text.

from parseSEG/survey/sps import Columns, SpsPreviewLine
from ../core/geometry import Rgba
from ./theme import Theme, withAlpha

type
  ColumnBand* = object
    ## One field's horizontal extent, including the full cell of its last column.
    field*: int       ## Index into the preview line's fields.
    columns*: Columns ## Inclusive SPS column range.
    x0*, x1*: float32 ## Left and right edges in pixels.

  RulerMark* = object
    ## The two rows of a column's ruler, positioned at the left of its cell.
    x*: float32        ## Left edge in pixels.
    tens*, ones*: char ## The tens row is blank between multiples of ten.

func fieldColour*(t: Theme; field: Natural): Rgba {.inline.} =
  ## Return the chip and band colour, cycling through the palette in field order.
  t.series[field mod t.series.len].withAlpha(80)

func columnBands*(line: SpsPreviewLine; cellWidth: float32): seq[ColumnBand] =
  ## The bands of the line's assigned fields, in field order. `cellWidth` is the
  ## positive width of one monospaced cell in pixels.
  result = @[]
  for i, field in line.fields:
    let cols = field.columns
    if cols.first > 0:
      result.add ColumnBand(field: i, columns: cols,
        x0: float32(cols.first - 1) * cellWidth, x1: float32(cols.last) * cellWidth)

func rulerMarks*(columns: Natural; cellWidth: float32): seq[RulerMark] =
  ## The ruler from column 1 through `columns`, at `cellWidth` pixels per cell.
  ## Mark `i` belongs to column `i + 1`.
  result = newSeqOfCap[RulerMark](columns)
  for column in 1..columns:
    let ones = column mod 10
    let tens = if ones == 0: chr(ord('0') + column div 10 mod 10) else: ' '
    result.add RulerMark(x: float32(column - 1) * cellWidth, tens: tens,
      ones: chr(ord('0') + ones))

func findField*(bands: openArray[ColumnBand]; column: Positive): int =
  ## The field index under `column`, or -1 when no field covers that column.
  result = -1
  for band in bands:
    if column in band.columns.first..band.columns.last:
      return band.field

func findFieldAt*(bands: openArray[ColumnBand]; x: float32): int =
  ## Return the field at pixel offset `x` from the text origin, or -1 outside the bands.
  result = -1
  for band in bands:
    if x >= band.x0 and x < band.x1:
      return band.field

func findRow*(y, top, height: float32; rows: Natural): int =
  ## Return the row at screen coordinate `y`, or -1 outside the visible rows.
  ## `top` is the first row's upper edge and `height` is the positive row height.
  if y >= top and y < top + float32(rows) * height:
    result = int((y - top) / height)
  else:
    result = -1
