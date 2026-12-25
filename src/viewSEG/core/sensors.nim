## The sensors a project's traces were recorded with, typed by the user, and the
## amplitude readout in physical units built on them.
##
## A sensor's figures come from a data sheet, so they are typed in: one row per
## component (the value `componentOf` gives; 0 for traces that name no component),
## holding the sensitivity exactly as typed with the unit it was typed in, and a
## geophone's natural frequency and damping (a fraction of critical, as wired). Each is
## optional; a row holds at least one of the three. The sensitivity is never converted
## for storage or shown back in another unit: a V/(in/s) row stays V/(in/s) whatever the
## Units setting says; the SI value is only for the arithmetic. The readout uses the
## sensitivity alone: natural frequency and damping are what the plot restores a geophone's
## low frequencies with (`core/geophonefix`). Coil resistance is not kept.
##
## The figure is the sensitivity as wired. A data sheet's is usually the open-circuit
## one, and a damping shunt lowers it; the user types the figure for their shunt. Only
## the flat band is converted: below the sensor's natural frequency the true motion is
## larger than the converted value shows.
##
## The maths is processSEG's (`core/calibrate`): a row's factor is
## `descale / (10^(gain/20) · sensitivity)`. The descale comes from the file's own
## headers (`FileScale`), never from a guess: a trace whose file gives none reads
## "volts unknown for this file", one whose component has no row "no sensor for
## component Z", never a number. This module only decides what the readout says; it
## reads no file.

import std/[math, options, strformat]
import parseSEG
import processSEG/core/[calibrate, types]
import processSEG/core/units as physical
import components, nif

export CalibrationTarget, SensitivityUnit, AmplitudeUnit, FileScale, initFileScale, CalibrationPlan,
  initCalibrationPlan

type
  AmplitudeIn* = enum
    ## What the amplitude readout of the raw sample is given in.
    aiCounts = "counts"
    aiVolts = "volts"
    aiPhysical = "physical units"

  SensorRow* = object
    ## One component's sensor, as typed. A figure of 0 is one not typed.
    component*: uint8      ## 0: the traces that name no component
    value*: float64        ## the sensitivity, in `unit`
    unit*: SensitivityUnit ## not used while `value` is 0
    naturalHz*: float64    ## the geophone's natural frequency, Hz
    damping*: float64      ## its damping as wired, a fraction of critical
    later*: seq[NifNode]   ## children of the row this version does not know, written back

  SensorTable* = object
    ## The sensors of a project, one per component, sorted by component.
    list: seq[SensorRow]

  SensorApplied* = enum
    ## What `apply` did.
    saSame, saDone, saRefused

  SensorEdit* = object
    ## What one command does to a row: a figure given is set, a `clear` one is taken
    ## away, the rest stay as they are.
    value*: Option[float64]
    unit*: SensitivityUnit ## the unit of `value`
    naturalHz*, damping*: Option[float64]
    clearValue*, clearNaturalHz*, clearDamping*: bool

  ScaledKind* = enum
    ## What the readout of one sample says.
    skCounts     ## the sample as the file has it: nothing converts it
    skValue      ## a number in `unit`
    skNoVolts    ## the file gives no counts-to-volts factor for this trace
    skNoSensor   ## no sensor is entered for the trace's component
    skNotFitting ## the sensor's unit measures another quantity than the trace's sensor
    skKept       ## a dead or auxiliary trace the file gives no descale for: as recorded

  DescaleWhy* = enum
    ## Why a trace's counts-to-volts factor cannot be used (`skNoVolts`).
    dwAbsent     ## the file's headers give none (or a not-a-number)
    dwZero       ## the file's descale is zero
    dwNegative   ## the file's descale is below zero
    dwNotFinite  ## the file's descale is infinite
    dwOutOfRange ## the factor made from it is too large or too small to use

  SensorSource* = enum
    ## Whose sensitivity a converted sample used.
    ssTyped ## the row typed in Project > Project settings... > Sensors (or none was needed: volts)
    ssFile  ## the file's own headers: nothing is typed for the component

  Scaled* = object
    ## One sample in the unit asked for, or why it cannot be given.
    kind*: ScaledKind
    why*: DescaleWhy      ## why there is no volts factor, when `skNoVolts`
    value*: float64       ## in SI (V, m/s, m/s², Pa) when `skValue`
    unit*: AmplitudeUnit
    component*: uint8
    source*: SensorSource ## whose sensitivity was used
    conflict*: bool       ## the file also gave a figure, or says its samples are physical, and
                          ## a row is typed: the two differ

const
  MaxSensors* = 64        ## rows a table holds
  MinSensitivity* = 1e-12 ## the SI sensitivity a row may hold, V per unit
  MaxSensitivity* = 1e12
  OfferedUnits* = [suVPerMPerS, suVPerInPerS, suVPerMPerS2, suVPerG, suVPerBar, suVPerPa,
    suMicroVPerPa]
    ## The units a row may be typed in.
  UnitWords*: array[SensitivityUnit, string] = ["vPerMPerS", "vPerInPerS", "vPerMPerS2",
    "vPerG", "vPerBar", "vPerPa", "microVPerPa", "", "", "", ""]
    ## A unit's word in the project document (not `$unit`: renaming must not change a
    ## project); "" for a unit the table does not offer.
  VelocityUnits* = {suVPerMPerS, suVPerInPerS}
    ## The units of a geophone's sensitivity.
  MaxNaturalHz* = 1000.0 ## the highest natural frequency a row may hold
  MaxDamping* = 2.0 ## the highest damping a row may hold
  NaturalHelp* = "The geophone's natural frequency in Hz, from its data sheet."
  DampingHelp* = "As wired, with the shunt: a fraction of critical, such as 0.70. " &
    "A sheet's 70 % is 0.70."
  Inch = 0.0254

func offered*(unit: SensitivityUnit): bool =
  ## Whether a row may be typed in `unit`.
  unit in OfferedUnits

func unitsFor*(kind: ComponentKind; imperial: bool): seq[SensitivityUnit] =
  ## The units offered for a component of `kind`, the one of the Units setting first:
  ## velocity for a geophone, acceleration, pressure for a hydrophone; all of them for
  ## another component.
  let velocity = if imperial: @[suVPerInPerS, suVPerMPerS] else: @[suVPerMPerS, suVPerInPerS]
  case kind
  of ckVertical, ckInline, ckCrossline: result = velocity
  of ckHydrophone: result = @[suVPerBar, suVPerPa, suMicroVPerPa]
  of ckOther:
    result = velocity & @[suVPerMPerS2, suVPerG, suVPerBar, suVPerPa, suMicroVPerPa]

func siSensitivity*(value: float64; unit: SensitivityUnit): Option[float64] =
  ## The sensitivity in SI, volts per m/s, m/s² or Pa, when `value` in `unit` is one a
  ## row may hold: a unit offered and a finite figure whose SI value is between
  ## `MinSensitivity` and `MaxSensitivity`.
  if not unit.offered: return none(float64)
  try:
    let si = sensitivity(value, unit).voltsPerUnit
    if si >= MinSensitivity and si <= MaxSensitivity: result = some(si)
  except ValueError:
    discard

func takesConstants*(component: uint8; unit: SensitivityUnit): bool =
  ## Whether a row of `component` whose unit is `unit` is a geophone's, so may hold a
  ## natural frequency and damping: a velocity unit, and not a hydrophone.
  unit in VelocityUnits and kindOf(component) != ckHydrophone

func isEmpty*(row: SensorRow): bool =
  ## Whether `row` holds no figure at all: no such row is kept.
  row.value == 0 and row.naturalHz == 0 and row.damping == 0

func incomplete*(row: SensorRow): bool =
  ## Whether `row` has one of natural frequency and damping without the other.
  (row.naturalHz == 0) != (row.damping == 0)

func problem*(row: SensorRow): string =
  ## Why the figures of `row` cannot be kept, in words; "" when they can.
  if row.value != 0 and siSensitivity(row.value, row.unit).isNone:
    result = "a sensitivity is a finite number above 0 whose value in SI is between " &
      $MinSensitivity & " and " & $MaxSensitivity & " volts per unit"
  elif row.naturalHz != 0 and not (row.naturalHz > 0 and row.naturalHz <= MaxNaturalHz):
    result = "A natural frequency is above 0 and at most 1000 Hz."
  elif row.damping != 0 and not (row.damping > 0 and row.damping <= MaxDamping):
    result = "Damping is a fraction of critical: 70 % is 0.70."
  elif (row.naturalHz != 0 or row.damping != 0) and
      not takesConstants(row.component, row.unit):
    result = "A natural frequency and damping are a geophone's: they do not go with a " &
      "hydrophone or a unit other than velocity."

func sensorOk*(row: SensorRow): bool =
  ## Whether `row` is one the table may hold: a figure or more, none with a `problem`.
  not row.isEmpty and row.problem.len == 0

func changed*(row: SensorRow; edit: SensorEdit): SensorRow =
  ## `row` after `edit`. It may be empty, or one with a `problem`.
  result = row
  if edit.value.isSome: (result.value, result.unit) = (edit.value.get, edit.unit)
  if edit.naturalHz.isSome: result.naturalHz = edit.naturalHz.get
  if edit.damping.isSome: result.damping = edit.damping.get
  if edit.clearValue: result.value = 0
  if edit.clearNaturalHz: result.naturalHz = 0
  if edit.clearDamping: result.damping = 0
  if result.value == 0: result.unit = default(SensitivityUnit)

func sets*(edit: SensorEdit): bool =
  ## Whether `edit` gives any figure.
  edit.value.isSome or edit.naturalHz.isSome or edit.damping.isSome

func refusal*(row: SensorRow; edit: SensorEdit): string =
  ## Why `edit` cannot be made to `row`, in words; "" when it can.
  if (edit.value.isSome and edit.clearValue) or
      (edit.naturalHz.isSome and edit.clearNaturalHz) or
      (edit.damping.isSome and edit.clearDamping):
    result = "a sensor's figure is typed or taken away, not both"
  # a figure of 0 is one not typed, so a typed 0 is refused here
  elif edit.value == some(0.0) or edit.naturalHz == some(0.0) or edit.damping == some(0.0):
    result = "a sensor's figure is above 0"
  else: result = row.changed(edit).problem

func len*(t: SensorTable): int {.inline.} = t.list.len

func `[]`*(t: SensorTable; i: int): lent SensorRow {.inline.} = t.list[i]

iterator items*(t: SensorTable): lent SensorRow =
  for i in 0 ..< t.list.len: yield t.list[i]

func find*(t: SensorTable; component: uint8): int =
  ## The index of the row of `component`; -1 for none.
  result = -1
  for i, r in t.list:
    if r.component == component: return i

func get*(t: SensorTable; component: uint8): Option[SensorRow] =
  let i = t.find(component)
  if i >= 0: result = some(t.list[i])

func typedSensitivity*(t: SensorTable; component: uint8): Option[SensorRow] =
  ## The row of `component` when it has a sensitivity.
  let i = t.find(component)
  if i >= 0:
    if t.list[i].value != 0: result = some(t.list[i])

proc put*(t: var SensorTable; row: SensorRow): bool =
  ## Puts `row` in, in component order; a row of the same component is replaced. False,
  ## and nothing changes, for a row `sensorOk` refuses or a full table.
  if not row.sensorOk: return false
  let i = t.find(row.component)
  if i >= 0: t.list[i] = row
  elif t.list.len >= MaxSensors: return false
  else:
    var at = t.list.len
    for j, r in t.list:
      if r.component > row.component:
        at = j
        break
    t.list.insert(row, at)
  true

proc remove*(t: var SensorTable; component: uint8): bool =
  ## Takes out the row of `component`; false when there was none.
  let i = t.find(component)
  if i >= 0:
    t.list.delete i
    result = true

proc apply*(t: var SensorTable; component: uint8; edit: SensorEdit): SensorApplied =
  ## Makes `edit` to the row of `component`, which it makes when there is none and takes
  ## out when no figure is left. `saRefused`, and nothing changes, when `put` refuses it.
  let before = t.get(component).get(SensorRow(component: component))
  let after = before.changed(edit)
  if after == before: result = saSame
  elif after.isEmpty:
    discard t.remove(component)
    result = saDone
  elif t.put(after): result = saDone
  else: result = saRefused

func componentName*(code: uint8): string =
  ## A component as the app names it: "Z (vertical)", "H (hydrophone)", "component 5".
  if kindOf(code) == ckOther: nameOf(code) else: letterOf(code) & " (" & nameOf(code) & ")"

func incompleteText*(row: SensorRow): string =
  ## What is missing of a row that is `incomplete`; "" for another.
  if not row.incomplete: ""
  elif row.naturalHz == 0: "Incomplete: type the natural frequency too."
  else: "Incomplete: type the damping too."

func sensorName*(code: uint8): string =
  ## A sensor row's component, inside a sentence.
  if code == 0: "traces that name no component" else: componentName(code)

func figure(v: float64): string {.inline.} =
  ## A typed figure to six significant digits, for a sentence or a box.
  &"{v:g}"

func constantsWords(row: SensorRow): string =
  if row.naturalHz != 0: result = "natural frequency " & figure(row.naturalHz) & " Hz"
  if row.damping != 0:
    if result.len > 0: result.add ", "
    result.add "damping " & figure(row.damping)

func keptWords*(old: Option[SensorRow]; row: SensorRow; removed: bool; edit: SensorEdit;
    keptIn: string): string =
  ## The Messages line for a row `old` that became `row`, kept where `keptIn` says.
  let name = sensorName(row.component)
  if removed:
    return "The sensor of " & name & " is removed " & keptIn & "."
  if edit.value.isSome:
    result = "The sensor of " & name & " is " & figure(row.value) & " " & $row.unit &
      ", " & keptIn & ", as wired (a shunt lowers a data sheet's open-circuit figure); only " &
      "the flat band is converted."
    if old.isSome:
      let was = old.get
      if was.value != 0:
        result.add " It replaces " & figure(was.value) & " " & $was.unit & "."
  else:
    result = "The sensor of " & name & " is kept " & keptIn & ": " &
      (if row.value != 0: figure(row.value) & " " & $row.unit else: "no sensitivity") &
      "."
  let constants = row.constantsWords
  if constants.len > 0: result.add " It has " & constants & "."
  if row.incomplete: result.add " " & incompleteText(row)

func calibrationOf*(t: SensorTable; target = ctPhysical): Calibration =
  ## The rules of `t`: one per row with a sensitivity, matched by component, giving it as
  ## typed (as wired) and no descale: that comes from the file (`ffFallback`).
  result = initCalibration(target = target)
  for r in t:
    if r.value != 0:
      result.rules.add CalibrationRule(match: RuleMatch(component: int(r.component)),
        sensitivity: sensitivity(r.value, r.unit))

func descaleWhy*(descale: float64): DescaleWhy =
  ## Why a file's `descale` (volts per count) is not one to use; `dwAbsent` for NaN.
  if descale.isNaN: dwAbsent
  elif descale == Inf or descale == -Inf: dwNotFinite
  elif descale == 0: dwZero
  elif descale < 0: dwNegative
  else: dwOutOfRange

proc scaleSample*(plan: CalibrationPlan; keys: TraceKeys; scale: FileScale; counts: float64;
    want: AmplitudeIn): Scaled =
  ## `counts`, a sample as the file has it, of the trace with `keys` and file scale
  ## `scale`, in the unit `want` asks for; `plan` is built from `calibrationOf(table,
  ## target)` (`ctVolts` for `aiVolts`). Touches no file. A number is only given when the
  ## factor is known: else what is missing.
  var k = keys
  k.component = componentOf(keys) # the component as the app names it
  result = Scaled(kind: skCounts, value: counts, unit: auRecorded, component: k.component)
  if want == aiCounts or counts.isNaN: return
  var unit = [scale]
  var metaKeys = [k]
  let cols = [1]
  try:
    let meta = initChunkMeta(rowsOf(metaKeys, cols), dtMs = 1.0, scales = unit)
    var row: array[1, RowCalibration]
    discard plan.resolveInto(meta, row)
    case row[0].status
    of csConverted:
      if row[0].mismatch: result.kind = skNotFitting
      else: result = Scaled(kind: skValue, value: counts * row[0].factor, unit: row[0].unit,
        component: k.component,
        source: if row[0].sensitivityFrom == fsFile: ssFile else: ssTyped,
        conflict: row[0].conflict)
    of csUnresolved:
      if row[0].descaleFrom == fsNone:
        result.kind = skNoVolts
        result.why = descaleWhy(scale.descale)
      elif want == aiPhysical and row[0].sensitivityFrom == fsNone:
        result.kind = skNoSensor
      else: # a descale and, where one is needed, a sensitivity, but no usable product
        result.kind = skNoVolts
        result.why = dwOutOfRange
    of csKept: result.kind = skKept
  except ValueError:
    result.kind = skNoVolts

type Prefixed = tuple[value: float64; unit: string]

func prefixed(v: float64; base: string; steps: openArray[(float64, string)]): Prefixed =
  ## `v` scaled to the largest step of `steps` (descending) it reaches.
  result = (v, base)
  if v == 0 or v.isNaN: return
  for (size, unit) in steps:
    if abs(v) >= size:
      return (v / size, unit)
  let last = steps[steps.high]
  result = (v / last[0], last[1])

func scaledParts*(s: Scaled; imperial: bool): Prefixed =
  ## The number and the unit to print, with a readable prefix (V, mV, µV; m/s, mm/s, µm/s
  ## or in/s, µin/s when `imperial`; Pa, bar).
  case s.unit
  of auVolt: prefixed(s.value, "V", [(1.0, "V"), (1e-3, "mV"), (1e-6, "µV"), (1e-9, "nV")])
  of auVelocity:
    if imperial:
      # in/s down to 1e-3, then µin/s: no prefix reads as minutes
      let v = s.value / Inch
      if v == 0 or v.isNaN or abs(v) >= 1e-3: (v, "in/s")
      else: prefixed(v, "in/s", [(1e-6, "µin/s"), (1e-9, "nin/s")])
    else:
      prefixed(s.value, "m/s", [(1.0, "m/s"), (1e-3, "mm/s"), (1e-6, "µm/s"), (1e-9, "nm/s")])
  of auAcceleration:
    if imperial:
      # in/s² down to 1e-3, then µin/s²: no prefix reads as minutes
      let a = s.value / Inch
      if a == 0 or a.isNaN or abs(a) >= 1e-3: (a, "in/s²")
      else: prefixed(a, "in/s²", [(1e-6, "µin/s²"), (1e-9, "nin/s²")])
    else:
      prefixed(s.value, "m/s²", [(1.0, "m/s²"), (1e-3, "mm/s²"), (1e-6, "µm/s²")])
  of auPressure:
    prefixed(s.value, "Pa", [(1e5, "bar"), (1.0, "Pa"), (1e-3, "mPa"), (1e-6, "µPa"),
      (1e-9, "nPa")])
  of auForce: prefixed(s.value, "N", [(1.0, "N")])
  of auRecorded: (s.value, "")

func unknownVoltsText*(why = dwAbsent): string =
  ## What the readout says when there is no usable counts-to-volts factor, and why.
  case why
  of dwAbsent: "volts unknown for this file"
  of dwZero: "volts unknown: the file's descale is zero"
  of dwNegative: "volts unknown: the file's descale is negative"
  of dwNotFinite: "volts unknown: the file's descale is infinite"
  of dwOutOfRange: "volts unknown: the file's descale gives a factor out of range"

func descaleStatedText*(descale: float64): string =
  ## A note for a file-stated descale of exactly 1 V per count, which converters often
  ## write as a filler; "" for any other figure.
  if descale == 1.0:
    "The file states a descale of 1 V/count (as stated by the file; often a filler, not a " &
      "calibration)."
  else: ""

func noSensorText*(component: uint8): string =
  ## What the readout says for a component with no sensor row.
  "no sensor for component " & (if kindOf(component) == ckOther: $component
    else: letterOf(component)) & ": Project > Project settings... > Sensors"

func problemText*(s: Scaled): string =
  ## The words that stand for a number that cannot be given; "" for a number.
  case s.kind
  of skCounts, skValue, skKept: ""
  of skNoVolts: unknownVoltsText(s.why)
  of skNoSensor: noSensorText(s.component)
  of skNotFitting: "the sensor's unit does not fit this trace's sensor"

func problemTip*(s: Scaled; field: string): string =
  ## The tooltip of such a text; "" for a number.
  case s.kind
  of skCounts, skValue, skKept: ""
  of skNoVolts:
    case s.why
    of dwAbsent:
      "The file does not give this trace's counts-to-volts factor (" & field & "), and " &
        "none is guessed."
    of dwZero:
      "The file's counts-to-volts factor (" & field & ") is zero, so it converts nothing, " &
        "and none is guessed."
    of dwNegative:
      "The file's counts-to-volts factor (" & field & ") is below zero, which is not one " &
        "to use, and none is guessed."
    of dwNotFinite:
      "The file's counts-to-volts factor (" & field & ") is infinite, which is not one to " &
        "use, and none is guessed."
    of dwOutOfRange:
      "The file's counts-to-volts factor (" & field & ") gives a conversion too large or " &
        "too small to use, and none is guessed."
  of skNoSensor:
    "No sensor sensitivity is entered for this component, so there is nothing to convert " &
      "volts with."
  of skNotFitting:
    "The sensitivity entered for this component measures another quantity than the " &
      "trace's sensor type (a velocity figure on a hydrophone, say)."
