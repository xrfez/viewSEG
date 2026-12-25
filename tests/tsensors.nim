## The sensor table and the amplitude readout in physical units (`core/sensors`), without a
## window:
##
## - the table as typed: 80 V/(m/s) converts 1000 counts of a 0.298 µV/count descale to
##   3.725e-6 m/s; V/(in/s) converts by 0.0254 and the same ground motion reads the same
##   whichever unit the sensitivity was typed in; µV/Pa and V/bar for a hydrophone; the
##   readout's unit follows the Units setting, never the unit the sensitivity was typed in;
## - never a guessed number: no descale in the file reads "volts unknown for this file", no
##   sensor for the component reads its own words, a descale of zero, below zero, infinite or
##   out of range says so rather than "no sensor", a file-stated descale of 1 V per count is
##   marked as often a filler, a velocity figure on a hydrophone says so;
## - the file's own descale: a SEG-D channel set's (a descale multiplier of 1 is 1 mV per
##   count), a SEG-Y trace's weighting factor, read by `fileScalesInto`;
## - the project document: a row typed in V/(in/s) comes back with its value and unit
##   unchanged, a document from before the change opens unchanged, a later version's
##   children are written back, a hostile row (NaN, 0, 1e300, a duplicate, an unknown unit)
##   is said and left out;
## - the command: kept in the project, or for this run when none is open, and said so.
##
## - whose sensitivity: none typed but the file's headers give one reads "(file)" with a tip
##   that says so; a typed row and a file's figure that differ say both and which was used;
##   a dead or auxiliary trace without a descale reads "<n> counts"; an auxiliary trace in
##   physical units names no sensor; imperial velocity steps in/s then µin/s;
## - the pick of a tile: the second row of a SEG-Y file with another trace weighting factor
##   converts with its own descale, and a trace whose code is no component has none;
## - editing a row keeps the children of it this version does not know.
##
## Seen to fail (the second paragraph): with `scaleSample` ignoring `sensitivityFrom`, the
## "(file)" readout read as a typed sensor's; with `skKept` mapped to counts, a dead trace
## read a bare number; with `s.unit` not tested, an auxiliary trace named a sensor; with
## `pickAt` taking the first row's scale, the second trace read 2^-10; with `componentOf`
## dropped, the vibrator trace read a value; with `sensorCommand` dropping `later`, the row
## lost `(shunt 1800)`.
##
## Seen to fail: with `calibrationOf` giving a rule no sensitivity, "80 V/(m/s) ..." read
## "no sensor"; with the unit stored as the SI figure, the V/(in/s) row came back as
## 80 V/(m/s); with `readSensor` not checking `sensorOk`, the 1e300 row was kept; with the
## readout's unit taken from the sensitivity's, 2.032 V/(in/s) with Units metric read in/s.

import std/[math, options, os, sequtils, strutils]
import parseSEG
import processSEG/filescales
import processSEG/filter/geophone
import viewSEG/core/[components, nif, pick, project, projectnif, readout, sensors, settings,
  state, tiles]
import utils/[fixtures, waiting]

proc keysOf(component: uint8; sensor = 2'u8): TraceKeys =
  result = initTraceKeys()
  result.status = tsLive
  result.component = component
  result.sensorType = sensor

proc fileScale(descale: float64): FileScale =
  result = initFileScale()
  result.descale = descale

proc read(table: SensorTable; component: uint8; scale: FileScale; counts: float64;
    want = aiPhysical; sensor = 2'u8): Scaled =
  let plan = initCalibrationPlan(table.calibrationOf(if want == aiVolts: ctVolts else: ctPhysical))
  scaleSample(plan, keysOf(component, sensor), scale, counts, want)

func near(a, b: float64; rel = 1e-9): bool =
  abs(a - b) <= rel * max(abs(a), abs(b))

proc said(st: AppState; words: string): bool =
  st.log.anyIt(words in it.text)

proc sensorCmd(component: int; value: float64; unit: string): Command =
  Command(kind: ckSensor, sensorComponent: component, sensorValue: value, sensorUnit: unit)

proc constants(component: int): Command =
  Command(kind: ckSensor, sensorComponent: component)

proc row(st: AppState; component: uint8): SensorRow =
  st.sensors.get(component).get(SensorRow())

proc main*() =
  # Seen to fail: with `sensorOk` asking a component above 0 and a sensitivity, as before,
  # "constants without a sensitivity are kept".
  block constantsRules:
    var t = SensorTable()
    doAssert t.put(SensorRow(component: 2, naturalHz: 10, damping: 0.7)),
      "constants without a sensitivity are kept"
    doAssert t.put(SensorRow(component: 3, value: 28, unit: suVPerMPerS))
    doAssert t.put(SensorRow(component: 4, damping: 2)) and t.get(4).get.incomplete
    doAssert t.put(SensorRow(component: 5, naturalHz: MaxNaturalHz))
    doAssert t.put(SensorRow(component: 0, naturalHz: 4.5, damping: 0.56))
    for r in t:
      if r.naturalHz > 0 and r.damping > 0:
        discard initGeophone(r.naturalHz, r.damping)
    for bad in [SensorRow(component: 6), SensorRow(component: 6, naturalHz: -1),
        SensorRow(component: 6, naturalHz: 1000.5), SensorRow(component: 6, naturalHz: NaN),
        SensorRow(component: 6, naturalHz: Inf), SensorRow(component: 6, damping: -0.1),
        SensorRow(component: 6, damping: 2.01), SensorRow(component: 6, damping: NaN),
        SensorRow(component: 1, naturalHz: 10),
        SensorRow(component: 6, value: 20, unit: suVPerBar, damping: 0.7)]:
      doAssert not t.put(bad), $bad

  # Seen to fail: with `calibrationOf` giving a rule for every row, a row of constants
  # alone raised `ValueError` in `sensitivity`.
  block readoutOfNoComponent:
    var p = noPick()
    (p.inside, p.found, p.raw, p.hasScale) = (true, true, 1000'f32, true)
    p.keys = keysOf(7)
    p.keys.traceCode = 1
    p.scale = fileScale(1e-6)
    var t = SensorTable()
    p.convertRaw(t, aiPhysical, false)
    let nothing = p.rawText
    doAssert nothing == "no sensor for component 0: Project > Project settings... > Sensors"
    doAssert t.put(SensorRow(component: 0, naturalHz: 10))
    p.convertRaw(t, aiPhysical, false)
    doAssert p.rawText == nothing, p.rawText
    doAssert t.put(SensorRow(component: 0, value: 80, unit: suVPerMPerS, naturalHz: 10))
    p.convertRaw(t, aiPhysical, false)
    doAssert p.rawText == "12.5 µm/s (flat band)", p.rawText
    doAssert "typed for traces that name no component" in p.rawTip, p.rawTip

  # Seen to fail: with `readout` asking for any row, the file's sensitivity was said
  # without "none is typed".
  block constantsDoNotCountAsTyped:
    var p = noPick()
    (p.inside, p.found, p.raw, p.hasScale) = (true, true, 1000'f32, true)
    p.keys = keysOf(2)
    p.scale = fileScale(1e-6)
    p.scale.physical = true
    p.scale.unit = auVelocity
    var t = SensorTable()
    doAssert t.put(SensorRow(component: 2, naturalHz: 10, damping: 0.7))
    p.convertRaw(t, aiPhysical, false)
    doAssert "none is typed for Z" in p.rawTip, p.rawTip
    # no rule for the component, so no conflict with the file is said
    doAssert "differ" notin p.rawTip, p.rawTip

  # Seen to fail: with `writeSensors` writing the value of every row and the reader asking
  # for it, the rows of constants alone did not come back.
  block constantsInTheDocument:
    var doc = ProjectDoc(name: "Constants")
    doAssert doc.sensors.put(SensorRow(component: 0, naturalHz: 4.5, damping: 0.56))
    doAssert doc.sensors.put(SensorRow(component: 2, value: 80, unit: suVPerMPerS,
      naturalHz: 10, damping: 0.7))
    doAssert doc.sensors.put(SensorRow(component: 3, damping: 0.6))
    var problems: seq[string]
    let text = projectDocument(doc)
    let back = readProject(text, "project.nif", problems)
    doAssert problems.len == 0, $problems
    doAssert back.sensors == doc.sensors, text
    let head = "(project (version 1) (name \"x\") (sensors "
    let bad = readProject(head &
      "(sensor (component 2) (value 80.0) (unit vPerMPerS) (naturalHz 0) (damping 0.7)) " &
      "(sensor (component 3) (naturalHz 2000) (damping 3)) " &
      "(sensor (component 4) (value 5.0) (unit vPerG) (naturalHz 10)) " &
      "(sensor (component 5) (unit vPerG) (naturalHz 10)) (sensor (component 6))))", "project.nif", problems)
    doAssert bad.sensors.len == 2, $bad.sensors.len
    doAssert bad.sensors[0].naturalHz == 0 and bad.sensors[0].damping == 0.7 and
      bad.sensors[0].value == 80
    doAssert bad.sensors[1].naturalHz == 0 and bad.sensors[1].value == 5
    for words in ["(naturalHz) needs", "(damping) needs", "are a geophone's",
        "a sensor is left out"]:
      doAssert problems.anyIt(words in it), words & ": " & $problems
    doAssert problems.countIt("a sensor is left out" in it) == 3, $problems

  # Seen to fail: with the command reading only the sensitivity, "10 Hz is not kept".
  block constantsCommand:
    var st = initAppState()
    var c = constants(2)
    c.sensorNaturalHz = 10
    st.apply c
    doAssert st.row(2).naturalHz == 10 and st.row(2).value == 0, "10 Hz is not kept"
    doAssert st.said("Incomplete: type the damping too.")
    c = constants(2)
    c.sensorDamping = 0.7
    st.apply c
    st.apply sensorCmd(2, 80, "V/(m/s)")
    doAssert st.row(2) == SensorRow(component: 2, value: 80, unit: suVPerMPerS,
      naturalHz: 10, damping: 0.7), $st.row(2)
    for (hz, d, words) in [(0.0, NaN, "above 0"), (NaN, 0.0, "above 0"),
        (1001.0, NaN, "at most 1000 Hz"),
        (NaN, 70.0, "Damping is a fraction of critical: 70 % is 0.70.")]:
      c = constants(2)
      (c.sensorNaturalHz, c.sensorDamping) = (hz, d)
      let before = st.log.len
      st.apply c
      let last = st.log[st.log.len - 1].text
      doAssert st.log.len == before + 1 and words in last, last
    doAssert st.row(2).naturalHz == 10 and st.row(2).damping == 0.7
    c = constants(2)
    (c.sensorDamping, c.sensorClearDamping) = (0.6, true)
    st.apply c
    doAssert st.said("typed or taken away, not both") and st.row(2).damping == 0.7
    c = constants(1)
    c.sensorNaturalHz = 10
    st.apply c
    doAssert st.said("are a geophone's") and st.sensors.len == 1
    st.apply Command(kind: ckSensor, sensorNaturalHz: 10)
    doAssert st.said("a component is a number") and st.sensors.len == 1,
      "a command with no component made a row"
    c = constants(0)
    c.sensorDamping = 0.6
    st.apply c
    doAssert st.row(0).damping == 0.6
    c = constants(2)
    c.sensorClearValue = true
    st.apply c
    doAssert st.row(2).value == 0 and st.row(2).naturalHz == 10
    c = constants(2)
    (c.sensorClearNaturalHz, c.sensorClearDamping) = (true, true)
    st.apply c
    doAssert st.sensors.find(2) < 0, "a row with neither stays"
    doAssert st.said("The sensor of Z (vertical) is removed")
    c = constants(3)
    c.sensorClearDamping = true
    st.apply c
    doAssert st.said("no sensor of X (inline) is kept") and st.sensors.len == 1
    st.shutdown()

  # Seen to fail: with the command writing the whole row, the agent's damping was saved by
  # the window's edit of the frequency.
  block windowEditKeepsTheAgentsFigureOut:
    withFixtures fx:
      var st = initAppState()
      st.rememberFilesIn(fx.dir / "config")
      createDir(fx.dir / "field")
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "job",
        dataFolders: @[fx.dir / "field"])
      doAssert st.settle(st.inProject and st.projectOpening.len == 0)
      st.apply sensorCmd(2, 80, "V/(m/s)")
      st.agentLevel = alChange
      var c = constants(2)
      (c.origin, c.sensorDamping) = (coAgent, 0.7)
      st.apply c
      doAssert st.row(2).damping == 0.7 and st.project.doc.sensors[0].damping == 0
      c = constants(2)
      c.sensorNaturalHz = 10
      st.apply c
      doAssert st.row(2).naturalHz == 10 and st.row(2).damping == 0.7
      doAssert st.project.doc.sensors[0].naturalHz == 10
      doAssert st.project.doc.sensors[0].damping == 0, "the agent's damping was saved"
      st.shutdown()

  block asTyped:
    var t = SensorTable()
    doAssert t.put(SensorRow(component: 2, value: 80, unit: suVPerMPerS))
    let r = t.read(2, fileScale(0.298e-6), 1000)
    doAssert r.kind == skValue and r.unit == auVelocity, $r
    doAssert near(r.value, 1000 * 0.298e-6 / 80), $r.value
    doAssert near(r.value, 3.725e-6, 1e-3)
    let (num, unit) = r.scaledParts(imperial = false)
    doAssert near(num, 3.725, 1e-3) and unit == "µm/s", $(num, unit)
    # the same ground motion, the sensitivity typed in V/(in/s): 80 V/(m/s) is 2.032 V/(in/s)
    var u = SensorTable()
    doAssert u.put(SensorRow(component: 2, value: 2.032, unit: suVPerInPerS))
    let ri = u.read(2, fileScale(0.298e-6), 1000)
    doAssert near(ri.value, r.value, 1e-12), $(ri.value, r.value)
    doAssert u[0].value == 2.032 and u[0].unit == suVPerInPerS, "the figure is kept as typed"
    # the readout's unit follows the Units setting, not the unit typed in
    let (inch, inchUnit) = ri.scaledParts(imperial = true)
    doAssert inchUnit == "µin/s" and near(inch, 3.725 / 0.0254, 1e-3), $(inch, inchUnit)
    doAssert ri.scaledParts(imperial = false).unit == "µm/s"
    doAssert r.scaledParts(imperial = true).unit == "µin/s"
    # imperial acceleration: in/s² down to 1e-3, then µin/s²
    let a1 = Scaled(kind: skValue, value: 0.039 * 0.0254, unit: auAcceleration)
    let (big, bigUnit) = a1.scaledParts(imperial = true)
    doAssert bigUnit == "in/s²" and near(big, 0.039, 1e-9), $(big, bigUnit)
    let a2 = Scaled(kind: skValue, value: 0.0005 * 0.0254, unit: auAcceleration)
    let (small, smallUnit) = a2.scaledParts(imperial = true)
    doAssert smallUnit == "µin/s²" and near(small, 500, 1e-9), $(small, smallUnit)
    # volts need no sensor
    let v = SensorTable().read(2, fileScale(0.298e-6), 1000, aiVolts)
    doAssert v.kind == skValue and v.unit == auVolt and near(v.value, 0.298e-3), $v
    doAssert v.scaledParts(false).unit == "µV"
    # counts are counts
    doAssert t.read(2, fileScale(0.298e-6), 1000, aiCounts).kind == skCounts

  block hydrophone:
    var t = SensorTable()
    doAssert t.put(SensorRow(component: 1, value: 200, unit: suMicroVPerPa))
    let r = t.read(1, fileScale(1e-6), 2000, sensor = 1)
    doAssert r.kind == skValue and r.unit == auPressure and near(r.value, 2000e-6 / 2e-4), $r
    var bar = SensorTable()
    doAssert bar.put(SensorRow(component: 1, value: 20, unit: suVPerBar))
    doAssert near(bar.read(1, fileScale(1e-6), 2000, sensor = 1).value, r.value, 1e-9)
    # a velocity figure on a hydrophone is not given as a number
    var wrong = SensorTable()
    doAssert wrong.put(SensorRow(component: 1, value: 80, unit: suVPerMPerS))
    doAssert wrong.read(1, fileScale(1e-6), 1000, sensor = 1).kind == skNotFitting

  block neverGuessed:
    var t = SensorTable()
    doAssert t.put(SensorRow(component: 2, value: 80, unit: suVPerMPerS))
    let noVolts = t.read(2, initFileScale(), 1000)
    doAssert noVolts.kind == skNoVolts and noVolts.problemText == "volts unknown for this file",
      $noVolts
    let noSensor = t.read(4, fileScale(1e-6), 1000)
    doAssert noSensor.kind == skNoSensor and noSensor.problemText ==
      "no sensor for component Y: Project > Project settings... > Sensors", noSensor.problemText
    doAssert SensorTable().read(2, fileScale(1e-6), 1000).kind == skNoSensor
    doAssert SensorTable().read(2, initFileScale(), 1000).kind == skNoVolts

  block descaleReasons:
    # each way a descale is unusable says what is wrong with the descale, never "no sensor"
    var t = SensorTable()
    doAssert t.put(SensorRow(component: 2, value: 80, unit: suVPerMPerS))
    let cases = [(NaN, dwAbsent), (0.0, dwZero), (-1e-6, dwNegative), (Inf, dwNotFinite),
      (-Inf, dwNotFinite), (1e300, dwOutOfRange), (1e-300, dwOutOfRange)]
    var texts: seq[string]
    for (d, why) in cases:
      for want in [aiPhysical, aiVolts]:
        let r = t.read(2, fileScale(d), 1000, want)
        doAssert r.kind == skNoVolts and r.why == why, $(d, want, r.kind, r.why)
        doAssert "sensor" notin r.problemText, r.problemText
        doAssert r.problemText.startsWith("volts unknown"), r.problemText
        doAssert r.problemTip("field").len > 0 and "sensor" notin r.problemTip("field")
      texts.add t.read(2, fileScale(d), 1000).problemText
    doAssert deduplicate(texts).len == 5, "one text for each reason"
    doAssert t.read(2, fileScale(0.0), 1000).problemText ==
      "volts unknown: the file's descale is zero"
    # a good descale and no sensor is the sensor's fault, and says so
    let sensorGone = SensorTable().read(2, fileScale(1e-6), 1000)
    doAssert sensorGone.kind == skNoSensor and "sensitivity" in sensorGone.problemTip("f")
    # volts need no sensor: a good descale converts, a bad one is the descale's fault
    doAssert SensorTable().read(2, fileScale(1e-6), 1000, aiVolts).kind == skValue
    doAssert SensorTable().read(2, fileScale(0.0), 1000, aiVolts).why == dwZero

  block filler:
    # a file-stated descale of exactly 1 V/count is marked, converted all the same
    var t = SensorTable()
    doAssert t.put(SensorRow(component: 2, value: 80, unit: suVPerMPerS))
    var p = noPick()
    (p.inside, p.found, p.raw, p.hasScale) = (true, true, 1000'f32, true)
    p.keys = keysOf(2)
    p.scale = fileScale(1.0)
    p.convertRaw(t, aiVolts, imperial = false)
    doAssert p.rawText == "1000 V" and "as stated by the file; often a filler" in p.rawTip,
      p.rawTip
    p.convertRaw(t, aiPhysical, imperial = false)
    doAssert "as stated by the file; often a filler" in p.rawTip, p.rawTip
    p.scale = fileScale(0.298e-6)
    p.convertRaw(t, aiVolts, imperial = false)
    doAssert "filler" notin p.rawTip, p.rawTip
    p.scale = fileScale(1.0000001)
    p.convertRaw(t, aiVolts, imperial = false)
    doAssert "filler" notin p.rawTip, p.rawTip

  block tableRules:
    var t = SensorTable()
    doAssert t.put(SensorRow(component: 3, value: 28, unit: suVPerMPerS))
    doAssert t.put(SensorRow(component: 1, value: 20, unit: suVPerBar))
    doAssert t.put(SensorRow(component: 3, value: 29, unit: suVPerMPerS)) # replaces
    doAssert t.len == 2 and t[0].component == 1 and t[1].value == 29
    for bad in [SensorRow(component: 2, value: NaN, unit: suVPerMPerS),
        SensorRow(component: 2, value: Inf, unit: suVPerMPerS),
        SensorRow(component: 2, value: 0, unit: suVPerMPerS),
        SensorRow(component: 2, value: -3, unit: suVPerMPerS),
        SensorRow(component: 2, value: 1e300, unit: suVPerMPerS),
        SensorRow(component: 2, value: 1e-300, unit: suVPerMPerS),
        SensorRow(component: 2, value: -190, unit: suDbReVPerMicroPa)]:
      doAssert not t.put(bad), $bad
    doAssert t.len == 2
    doAssert t.remove(1) and not t.remove(1) and t.len == 1
    doAssert unitsFor(ComponentKind.ckVertical, true)[0] == suVPerInPerS and
      unitsFor(ComponentKind.ckVertical, false)[0] == suVPerMPerS
    doAssert unitsFor(ComponentKind.ckHydrophone, true) == @[suVPerBar, suVPerPa, suMicroVPerPa]
    doAssert suVPerG in unitsFor(ComponentKind.ckOther, false)

  block projectDocumentRoundTrip:
    var doc = ProjectDoc(name: "Sensors")
    doAssert doc.sensors.put(SensorRow(component: 2, value: 2.032, unit: suVPerInPerS))
    doAssert doc.sensors.put(SensorRow(component: 1, value: 200, unit: suMicroVPerPa))
    let text = projectDocument(doc)
    var problems: seq[string]
    let back = readProject(text, "project.nif", problems)
    doAssert problems.len == 0, $problems
    doAssert back.sensors.len == 2 and back.sensors[1].component == 2 and
      back.sensors[1].value == 2.032 and back.sensors[1].unit == suVPerInPerS and
      back.sensors[0].unit == suMicroVPerPa, "a row is not what was typed"
    # a document from before the change opens unchanged, and writes no sensors
    let plain = projectDocument(ProjectDoc(name: "Plain"))
    doAssert "sensors" notin plain
    doAssert readProject(plain, "project.nif", problems).sensors.len == 0
    # children this version does not know are written back, in a row and in the list
    let later = text.replace("(unit vPerInPerS)", "(unit vPerInPerS) (shunt 1800)").replace(
      "(sensors", "(sensors (future 7)")
    let kept = readProject(later, "project.nif", problems)
    doAssert kept.sensorsLater.len == 1 and kept.sensors[1].later.len == 1
    let again = projectDocument(kept)
    doAssert "(future 7)" in again and "(shunt 1800)" in again, again

  block hostileRows:
    let head = "(project (version 1) (name \"x\") (sensors "
    let rows = [
      "(sensor (component 2) (value 80.0) (unit vPerMPerS))",
      "(sensor (component 2) (value 90.0) (unit vPerMPerS))",           # a duplicate
      "(sensor (component 3) (value nan) (unit vPerMPerS))",
      "(sensor (component 3) (value 0.0) (unit vPerMPerS))",
      "(sensor (component 3) (value -2.0) (unit vPerMPerS))",
      "(sensor (component 3) (value 1e300) (unit vPerMPerS))",
      "(sensor (component 3) (value 5.0) (unit furlongsPerFortnight))",
      "(sensor (component 3) (value 5.0) (unit dbReVPerMicroPa))",
      "(sensor (component -1) (value 5.0) (unit vPerG))",
      "(sensor (component 999) (value 5.0) (unit vPerG))",
      "(sensor (value 5.0) (unit vPerG))",
      "(sensor (component 4) (unit vPerG))",
      "(sensor (component 4) (value 5.0))",
      "(sensor (component 5) (value 5.0) (unit vPerG))"]
    var problems: seq[string]
    let d = readProject(head & rows.join(" ") & "))", "project.nif", problems)
    doAssert d.sensors.len == 2 and d.sensors[0].component == 2 and d.sensors[0].value == 80 and
      d.sensors[1].component == 5, $d.sensors.len
    doAssert problems.len >= rows.len - 2, "each hostile row is said: " & $problems.len
    # nodes that are not sensors, and a count past the cap
    var many = head
    for c in 1 .. 255: many.add "(sensor (component " & $c & ") (value 1.0) (unit vPerG))"
    many.add "))"
    problems = @[]
    let big = readProject(many, "project.nif", problems)
    doAssert big.sensors.len == MaxSensors and problems.len > 0

  block statusBarText:
    var t = SensorTable()
    doAssert t.put(SensorRow(component: 2, value: 2.032, unit: suVPerInPerS))
    var p = noPick()
    (p.inside, p.found, p.raw, p.hasScale) = (true, true, 1000'f32, true)
    p.keys = keysOf(2)
    p.scale = fileScale(0.298e-6)
    p.convertRaw(t, aiPhysical, imperial = false)
    doAssert p.text(rfRawAmplitude) == "3.725 µm/s (flat band)", p.text(rfRawAmplitude)
    p.convertRaw(t, aiPhysical, imperial = true)
    doAssert p.text(rfRawAmplitude) == "146.7 µin/s (flat band)", p.text(rfRawAmplitude)
    p.convertRaw(t, aiVolts, imperial = false)
    doAssert p.text(rfRawAmplitude) == "298 µV", p.text(rfRawAmplitude)
    p.convertRaw(t, aiCounts, imperial = false)
    doAssert p.text(rfRawAmplitude) == "1000", "counts are as the file has them"
    p.scale = initFileScale()
    p.convertRaw(t, aiPhysical, imperial = false)
    doAssert p.text(rfRawAmplitude) == "volts unknown for this file" and p.rawTip.len > 0
    p.scale = fileScale(1e-6)
    p.keys = keysOf(3)
    p.convertRaw(t, aiPhysical, imperial = false)
    doAssert p.text(rfRawAmplitude).startsWith("no sensor for component X"), p.rawText
    # choosing volts or physical units shows the raw amplitude
    let s = Settings().withAmplitudeIn(aiPhysical)
    doAssert s.amplitudeIn == aiPhysical and rfRawAmplitude in s.readout and s.carriesRaw
    doAssert not Settings().carriesRaw

  block fileDescale:
    withFixtures fx:
      # SEG-D: a channel set's descale multiplier of 1 is 1 mV per count; the fixture's
      # vertical geophones are sensor type 2
      let path = fx.twoSetSegd()
      var f = openSeismic(path, keys = true)
      var scales = newSeq[FileScale](f.len)
      f.fileScalesInto(0 ..< f.len, scales)
      var seismic = -1
      for i in 0 ..< f.len:
        if f.index.keys[i].status == tsLive and seismic < 0: seismic = i
      doAssert seismic >= 0 and near(scales[seismic].descale, 1e-3), $scales[seismic]
      var t = SensorTable()
      doAssert t.put(SensorRow(component: 2, value: 80, unit: suVPerMPerS))
      let k = f.index.keys[seismic]
      let r = scaleSample(initCalibrationPlan(t.calibrationOf), k, scales[seismic], 1000,
        aiPhysical)
      doAssert componentOf(k) == 2 and r.kind == skValue and near(r.value, 1000 * 1e-3 / 80),
        $(componentOf(k), r)
      let v = scaleSample(initCalibrationPlan(t.calibrationOf(ctVolts)), k, scales[seismic],
        1000, aiVolts)
      doAssert v.kind == skValue and near(v.value, 1.0), $v
      f.close()
      # SEG-Y: the trace weighting factor is the descale (2^-N volts per count)
      let sgy = fx.dir / "weighted.sgy"
      var w = openSeismicWriter(sgy, SegyOutputOptions())
      var tk = initTraceKeys()
      tk.intervalUs = 2000
      tk.t0Ms = 0
      tk.status = tsLive
      w.writeTrace(tk, newSeq[float32](100), [headerOverride("trace.traceWeightingFactor", 10)])
      w.writeTrace(tk, newSeq[float32](100), [])
      doAssert w.close().len == 0
      var g = openSeismic(sgy, keys = true)
      var gs = newSeq[FileScale](g.len)
      g.fileScalesInto(0 ..< g.len, gs)
      doAssert near(gs[0].descale, pow(2.0, -10)), $gs[0]
      doAssert gs[1].descale.isNaN, "a trace whose headers say nothing has no descale"
      doAssert scaleSample(initCalibrationPlan(SensorTable().calibrationOf(ctVolts)),
        g.index.keys[1], gs[1], 5, aiVolts).kind == skNoVolts
      g.close()

  block moreUnits:
    # 1000 counts of 1e-6 V: 1e-3 V over the sensitivity, in SI
    let cases = [(suVPerMPerS2, 50'u8, 0'u8, 1.5, 1e-3 / 1.5),
      (suVPerG, 50'u8, 0'u8, 1.2, 1e-3 / (1.2 / 9.80665)),
      (suVPerPa, 1'u8, 1'u8, 3e-4, 1e-3 / 3e-4)]
    for (u, comp, sens, v, want) in cases:
      var t = SensorTable()
      doAssert t.put(SensorRow(component: comp, value: v, unit: u)), $u
      let r = t.read(comp, fileScale(1e-6), 1000, sensor = sens)
      doAssert r.kind == skValue and near(r.value, want), $u & " " & $r & " want " & $want

  block imperialSteps:
    let slow = Scaled(kind: skValue, value: 0.039 * 0.0254, unit: auVelocity)
    doAssert slow.scaledParts(true).unit == "in/s" and
      significant(slow.scaledParts(true).value) == "0.039", $slow.scaledParts(true)
    let slower = Scaled(kind: skValue, value: 0.0005 * 0.0254, unit: auVelocity)
    doAssert slower.scaledParts(true).unit == "µin/s" and
      near(slower.scaledParts(true).value, 500), $slower.scaledParts(true)

  block whoseSensitivity:
    var s = fileScale(1e-6)
    s.sensitivity = 50.0
    s.unit = auVelocity
    var p = noPick()
    (p.inside, p.found, p.raw, p.hasScale) = (true, true, 1000'f32, true)
    p.keys = keysOf(2)
    p.scale = s
    p.convertRaw(SensorTable(), aiPhysical, false)
    doAssert p.text(rfRawAmplitude) == "20 µm/s (flat band, file)", p.text(rfRawAmplitude)
    doAssert "in the file's headers (50 V per m/s)" in p.rawTip and
      "none is typed for Z (vertical) in Project > Project settings... > Sensors" in p.rawTip,
      p.rawTip
    # a typed row differing from the file's figure: both are said, the typed one used
    var t = SensorTable()
    doAssert t.put(SensorRow(component: 2, value: 80, unit: suVPerMPerS))
    p.convertRaw(t, aiPhysical, false)
    doAssert p.text(rfRawAmplitude) == "12.5 µm/s (flat band)", p.text(rfRawAmplitude)
    doAssert "50 V per m/s" in p.rawTip and "typed 80 V/(m/s) was used" in p.rawTip, p.rawTip
    # the file says its samples are already physical: its descale is used, and it says so
    var phys = fileScale(1e-9)
    phys.physical = true
    phys.unit = auVelocity
    p.scale = phys
    p.convertRaw(t, aiPhysical, false)
    doAssert p.text(rfRawAmplitude).endsWith(" (flat band, file)") and "1 µm/s" in p.text(
        rfRawAmplitude) and
      "the file's was used" in p.rawTip and "80" in p.rawTip, p.text(rfRawAmplitude) & p.rawTip
    # an auxiliary trace in physical units reads volts and names no sensor
    p.scale = fileScale(1e-6)
    p.keys = keysOf(2)
    p.keys.status = tsAuxiliary
    p.convertRaw(t, aiPhysical, false)
    doAssert p.text(rfRawAmplitude) == "1 mV" and "sensor" notin p.rawTip and
      "(file)" notin p.text(rfRawAmplitude), p.text(rfRawAmplitude) & " / " & p.rawTip
    # a file in physical units with a typed row: the conflict is said, not "none is typed"
    p.keys = keysOf(2)
    p.scale = phys
    p.convertRaw(t, aiPhysical, false)
    doAssert "none is typed" notin p.rawTip, p.rawTip
    p.convertRaw(SensorTable(), aiPhysical, false)
    doAssert "none is typed for Z (vertical) in Project > Project settings... > Sensors" in
        p.rawTip, p.rawTip
    # a dead or auxiliary trace without a descale: as recorded, with words
    for st in [tsDead, tsAuxiliary]:
      p.keys.status = st
      p.scale = initFileScale()
      for want in [aiVolts, aiPhysical]:
        p.convertRaw(t, want, false)
        doAssert p.text(rfRawAmplitude) == "1000 counts" and
          p.rawTip == "A dead or auxiliary trace without a descale is shown as recorded.",
          $st & " " & p.text(rfRawAmplitude)

  block precedenceCases:
    # neither, file only, project only, both: a velocity (V/(m/s)) and a pressure (V/Pa)
    # figure; the project's typed value wins and only a file-only value says "file"
    for (u, comp, sensor, fileUnit, typed, fileSens, text) in [
        (suVPerMPerS, 2'u8, 2'u8, auVelocity, 80.0, 50.0, "m/s"),
        (suVPerPa, 1'u8, 1'u8, auPressure, 4.0, 2.0, "Pa")]:
      var s = fileScale(1e-6)
      var p = noPick()
      (p.inside, p.found, p.raw, p.hasScale) = (true, true, 1000'f32, true)
      p.keys = keysOf(comp, sensor)
      let none = SensorTable()
      var row = SensorTable()
      doAssert row.put(SensorRow(component: comp, value: typed, unit: u))
      # neither: no number
      p.scale = s
      p.convertRaw(none, aiPhysical, false)
      doAssert p.text(rfRawAmplitude).startsWith("no sensor"), p.text(rfRawAmplitude)
      # file only: the file's sensitivity, marked "file"
      s.sensitivity = fileSens
      s.unit = fileUnit
      p.scale = s
      p.convertRaw(none, aiPhysical, false)
      doAssert p.text(rfRawAmplitude).endsWith(text & " (flat band, file)"), p.text(rfRawAmplitude)
      # project only: marked flat band, not file
      var noFile = fileScale(1e-6)
      p.scale = noFile
      p.convertRaw(row, aiPhysical, false)
      doAssert p.text(rfRawAmplitude).endsWith(text & " (flat band)") and
        "file" notin p.text(rfRawAmplitude), p.text(rfRawAmplitude)
      let alone = p.text(rfRawAmplitude)
      # both: the typed value wins and the readout is the same as with the project's alone
      p.scale = s
      p.convertRaw(row, aiPhysical, false)
      doAssert p.text(rfRawAmplitude) == alone and "file" notin p.text(rfRawAmplitude),
        p.text(rfRawAmplitude) & " vs " & alone

  block flatBandTip:
    var p = noPick()
    (p.inside, p.found, p.raw, p.hasScale) = (true, true, 1000'f32, true)
    p.keys = keysOf(2)
    p.scale = fileScale(1e-6)
    var t = SensorTable()
    doAssert t.put(SensorRow(component: 2, value: 80, unit: suVPerMPerS))
    p.convertRaw(t, aiPhysical, false)
    doAssert "sensor's response is not removed" in p.rawTip, p.rawTip
    # volts name no sensor: no mark
    p.convertRaw(t, aiVolts, false)
    doAssert "flat band" notin p.text(rfRawAmplitude), p.text(rfRawAmplitude)

  block pickOfSecondRow:
    withFixtures fx:
      # SEG-Y: trace weighting factors 10 and 12: the two rows have different descales
      let sgy = fx.dir / "two.sgy"
      var w = openSeismicWriter(sgy, SegyOutputOptions())
      var tk = initTraceKeys()
      tk.intervalUs = 2000
      tk.t0Ms = 0
      tk.status = tsLive
      w.writeTrace(tk, newSeq[float32](4), [headerOverride("trace.traceWeightingFactor", 10)])
      w.writeTrace(tk, newSeq[float32](4), [headerOverride("trace.traceWeightingFactor", 12)])
      doAssert w.close().len == 0
      var g = openSeismic(sgy, keys = true)
      var scales = newSeq[FileScale](g.len)
      g.fileScalesInto(0 ..< g.len, scales)
      g.close()
      var tile = Tile(id: 1, request: ReadRequest(first: 0, count: 2, stride: 1, samples: 1,
        decimation: 1), dtMs: 2, t0Ms: 0, columns: 1)
      tile.traces = @[0, 1]
      tile.data = @[1000'f32, 1000'f32]
      tile.raw = tile.data
      tile.scales = scales
      for (code, comp) in [(12'i16, 2'u8), (18'i16, 2'u8)]:
        var k = initTraceKeys()
        k.status = tsLive
        k.component = comp
        k.traceCode = code
        tile.keys.add k
      var table = SensorTable()
      doAssert table.put(SensorRow(component: 2, value: 1, unit: suVPerMPerS))
      let layout = PanelLayout(dtMs: 2, samples: 1, t0Ms: 0)
      # the first row: component 2 (code 12), weighting 10
      var a = pickAt([tile], layout, DataPoint(x: 0, tMs: 0))
      a.inside = true
      a.convertRaw(table, aiVolts, false)
      doAssert a.text(rfRawAmplitude) == "976.6 mV", a.text(rfRawAmplitude) # 1000 * 2^-10
      # the second row's code names no component: no sensor, however `component` reads
      var b = pickAt([tile], layout, DataPoint(x: 1, tMs: 0))
      b.inside = true
      b.convertRaw(table, aiPhysical, false)
      doAssert b.text(rfRawAmplitude).startsWith("no sensor for component"), b.rawText
      # the same row with a code that is a component: its own descale, 2^-12
      tile.keys[1].traceCode = 12
      b = pickAt([tile], layout, DataPoint(x: 1, tMs: 0))
      b.inside = true
      b.convertRaw(table, aiVolts, false)
      doAssert b.text(rfRawAmplitude) == "244.1 mV", b.text(rfRawAmplitude) # 1000 * 2^-12
      b.convertRaw(table, aiPhysical, false)
      doAssert near(b.raw.float64 * pow(2.0, -12), 0.244140625) and
        b.text(rfRawAmplitude) == "244.1 mm/s (flat band)", b.text(rfRawAmplitude)

  block editKeepsLater:
    var st = initAppState()
    var table = SensorTable()
    doAssert table.put(SensorRow(component: 2, value: 80, unit: suVPerMPerS,
      later: @[NifNode(kind: nkTree, tag: "shunt", kids: @[NifNode(kind: nkInt, intVal: 1800)])]))
    st.setSensors(table)
    st.apply sensorCmd(2, 90, "V/(m/s)")
    doAssert st.project.doc.sensors[0].value == 90 and st.project.doc.sensors[0].later.len == 1,
      "an edit dropped the row's later children"
    st.shutdown()

  block commandWithNoProject:
    withFixtures fx:
      var st = initAppState()
      st.apply sensorCmd(2, 2.032, "V/(in/s)")
      doAssert st.project.doc.sensors.len == 1 and st.project.doc.sensors[0].value == 2.032 and
        st.project.doc.sensors[0].unit == suVPerInPerS
      doAssert st.said("for this run only (no project is open)") and st.said("as wired"),
        $st.log.mapIt(it.text)
      st.apply sensorCmd(2, 80, "V/(m/s)")
      doAssert st.project.doc.sensors.len == 1 and st.project.doc.sensors[0].unit == suVPerMPerS
      for bad in [sensorCmd(2, NaN, "V/(m/s)"), sensorCmd(2, 0, "V/(m/s)"),
          sensorCmd(2, 1e300, "V/(m/s)"), sensorCmd(2, 80, "furlongs"),
          sensorCmd(-1, 80, "V/(m/s)"), sensorCmd(300, 80, "V/(m/s)")]:
        st.apply bad
      doAssert st.project.doc.sensors.len == 1 and st.project.doc.sensors[0].value == 80
      var forget = sensorCmd(2, 0, "")
      forget.sensorForget = true
      st.apply forget
      doAssert st.project.doc.sensors.len == 0 and st.said("is removed")
      st.apply forget
      doAssert st.said("no sensor of Z (vertical) is kept")
      st.shutdown()

  block commandInAProject:
    withFixtures fx:
      var st = initAppState()
      st.rememberFilesIn(fx.dir / "config")
      let field = fx.dir / "field"
      let job = fx.dir / "job"
      createDir(field)
      st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
      doAssert st.settle(st.inProject and st.projectOpening.len == 0), "the project was not made"
      let rev = st.project.revision
      st.apply sensorCmd(2, 2.032, "V/(in/s)")
      doAssert st.project.revision > rev and st.said("in the project")
      st.flushFiles()
      doAssert "vPerInPerS" in readFile(documentOf(job)), "the sensor was not saved"
      st.shutdown()

when isMainModule:
  main()
