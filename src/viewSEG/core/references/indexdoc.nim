## The reference archive's index document: the entries as text of the program's
## document format, and back. Nothing here reads or writes a file.
## `core/references` holds the files and calls these.

import std/[math, strutils]
import processSEG/vibroseis/taper
import ../[nif, reffilter]
import refmodel


proc value(w: var NifWriter; tag, s: string) =
  w.open tag
  w.add s
  w.close

proc value(w: var NifWriter; tag: string; x: float64) =
  w.open tag
  w.add x
  w.close

proc value(w: var NifWriter; tag: string; i: int64) =
  w.open tag
  w.add i
  w.close

proc value(w: var NifWriter; tag: string; i: int) =
  w.open tag
  w.add int64(i)
  w.close

proc value(w: var NifWriter; tag: string; b: bool) =
  w.open tag
  w.add b
  w.close

proc writeFilter(w: var NifWriter; f: RefFilter) =
  ## Only a filter that is on: an older program ignores the unknown `filter`.
  if f.kind == rfNone: return
  w.open "filter"
  w.value("kind", $f.kind)
  w.value("taps", f.taps)
  w.value("highCutHz", f.highCutHz)
  w.value("highSlopeDb", f.highSlopeDb)
  w.value("lowCutHz", f.lowCutHz)
  w.value("lowSlopeDb", f.lowSlopeDb)
  if f.coefficients.len > 0: w.value("coefficients", coefficientsText(f.coefficients))
  w.value("family", $f.family)
  w.value("highOrder", f.highOrder)
  w.value("lowOrder", f.lowOrder)
  w.value("rippleDb", f.rippleDb)
  w.value("shiftSamples", f.shiftSamples)
  w.value("shiftTyped", f.shiftTyped)
  w.close

proc writeOrigin(w: var NifWriter; o: ReferenceOrigin) =
  w.open "source"
  w.value("generated", o.generated)
  if o.generated:
    w.value("law", $o.law)
    w.value("f1Hz", o.f1Hz)
    w.value("f2Hz", o.f2Hz)
    w.value("durationMs", o.durationMs)
    w.value("dtMs", o.dtMs)
    w.value("taperStartMs", o.taperStartMs)
    w.value("taperEndMs", o.taperEndMs)
    w.value("taperShape", $o.taperShape)
    if not o.taperParam.isNaN: w.value("taperParam", o.taperParam)
    w.value("phaseDeg", o.phaseDeg)
    w.value("amplitude", o.amplitude)
    w.value("boostDb", o.boostDb)
    w.writeFilter o.filter
  elif o.pilot:
    w.value("pilot", true)
    w.value("pilotAux", o.pilotAux)
    w.value("trace", o.trace)
    w.value("fromMs", o.fromMs)
    w.value("spanMs", o.spanMs)
    if o.pilotPhaseDeg != 0: w.value("phaseDeg", o.pilotPhaseDeg)
  else:
    w.value("fileName", o.fileName)
    if not o.record.isNaN: w.value("record", o.record)
    w.value("trace", o.trace)
    w.value("fromMs", o.fromMs)
    w.value("toMs", o.toMs)
  w.close

proc writeEntry(w: var NifWriter; e: ReferenceEntry) =
  w.open "entry"
  w.value("id", e.id)
  w.value("name", e.name)
  w.value("intervalUs", e.intervalUs)
  w.value("samples", e.samples)
  w.value("date", e.date)
  w.value("file", e.file)
  w.writeOrigin e.origin
  for n in e.later: w.add n
  w.close

proc indexDocument*(index: ReferenceIndex): string =
  ## The text of `index`'s document: its entries, then the children of the
  ## document that this version does not know (`later`), unchanged.
  var w = initNifWriter()
  w.open "references"
  w.value("version", int64(ReferenceVersion))
  for e in index.entries: w.writeEntry e
  for n in index.later: w.add n
  w.close
  w.finish

proc kidString(n: NifNode): string =
  if n.kids.len >= 1 and n.kids[0].kind == nkString: n.kids[0].text else: ""

proc kidNumber(n: NifNode): float64 =
  if n.kids.len >= 1:
    case n.kids[0].kind
    of nkFloat: n.kids[0].floatVal
    of nkInt: float64(n.kids[0].intVal)
    else: NaN
  else: NaN

proc kidInt(n: NifNode): int =
  if n.kids.len >= 1 and n.kids[0].kind == nkInt: int(n.kids[0].intVal) else: 0

proc kidBool(n: NifNode): bool =
  n.kids.len >= 1 and n.kids[0].kind == nkIdent and n.kids[0].text == "true"

proc readFilter(n: NifNode; problems: var seq[string]): RefFilter =
  ## A filter an older archive does not have, or one this version cannot read,
  ## is none.
  for c in n.kids:
    if c.kind != nkTree: continue
    case c.tag
    of "kind":
      let s = kidString(c)
      var found = false
      for v in RefFilterKind:
        if $v == s:
          result.kind = v
          found = true
      if not found and s.len > 0:
        problems.add "a recording filter \"" & s & "\" is not one this version makes: kept as none"
    of "taps": result.taps = kidInt(c)
    of "highCutHz": result.highCutHz = kidNumber(c)
    of "highSlopeDb": result.highSlopeDb = kidNumber(c)
    of "lowCutHz": result.lowCutHz = kidNumber(c)
    of "lowSlopeDb": result.lowSlopeDb = kidNumber(c)
    of "coefficients":
      let t = parseCoefficients(kidString(c))
      if t.problem.len == 0: result.coefficients = t.taps
      else: problems.add "the recording filter's coefficients: " & t.problem
    of "family":
      let s = kidString(c)
      for v in RefFilterFamily:
        if $v == s: result.family = v
    of "highOrder": result.highOrder = kidInt(c)
    of "lowOrder": result.lowOrder = kidInt(c)
    of "rippleDb": result.rippleDb = kidNumber(c)
    of "shiftSamples": result.shiftSamples = kidInt(c)
    of "shiftTyped": result.shiftTyped = kidBool(c)
    else: discard
  for x in [addr result.highCutHz, addr result.highSlopeDb, addr result.lowCutHz,
      addr result.lowSlopeDb, addr result.rippleDb]:
    if x[].isNaN: x[] = 0

proc readOrigin(n: NifNode; problems: var seq[string]): ReferenceOrigin =
  var generated = false
  var law = rlLinear
  var shape = tpCos2
  var f1, f2, durationMs, dt, t0, t1, amp, boost, record, fromMs, toMs, param = NaN
  var phase = 0.0
  var fileName = ""
  var trace = 0
  var pilot, pilotAux = false
  var spanMs = NaN
  var filter = RefFilter()
  var sawGenerated = false
  for c in n.kids:
    if c.kind != nkTree: continue
    case c.tag
    of "generated":
      generated = kidBool(c)
      sawGenerated = true
    of "law":
      let s = kidString(c)
      var found = false
      for v in ReferenceLaw:
        if $v == s:
          law = v
          found = true
      if not found and s.len > 0:
        problems.add "a sweep type \"" & s & "\" is not one this version makes: kept as linear"
    of "f1Hz": f1 = kidNumber(c)
    of "f2Hz": f2 = kidNumber(c)
    of "durationMs": durationMs = kidNumber(c)
    of "dtMs": dt = kidNumber(c)
    of "taperStartMs": t0 = kidNumber(c)
    of "taperEndMs": t1 = kidNumber(c)
    of "taperShape":
      let s = kidString(c)
      var found = false
      for v in TaperShape:
        if $v == s:
          shape = v
          found = true
      if not found and s.len > 0:
        problems.add "a taper shape \"" & s &
          "\" is not one this version makes: kept as cosine squared"
    of "taperParam": param = kidNumber(c)
    of "phaseDeg":
      let p = kidNumber(c)
      if p == p: phase = p
    of "amplitude": amp = kidNumber(c)
    of "boostDb": boost = kidNumber(c)
    of "fileName": fileName = kidString(c)
    of "record": record = kidNumber(c)
    of "trace": trace = kidInt(c)
    of "fromMs": fromMs = kidNumber(c)
    of "toMs": toMs = kidNumber(c)
    of "pilot": pilot = kidBool(c)
    of "pilotAux": pilotAux = kidBool(c)
    of "spanMs": spanMs = kidNumber(c)
    of "filter": filter = readFilter(c, problems)
    else: discard
  if not sawGenerated: generated = f1 == f1 # a frequency was given
  if generated:
    ReferenceOrigin(generated: true, law: law, f1Hz: f1, f2Hz: f2, durationMs: durationMs,
      dtMs: dt, taperStartMs: t0, taperEndMs: t1, taperShape: shape, taperParam: param,
      phaseDeg: phase, filter: filter,
      amplitude: (if amp == amp: amp else: 1.0), boostDb: (if boost == boost: boost else: 0.0))
  else:
    ReferenceOrigin(generated: false, fileName: fileName, record: record, trace: trace,
      fromMs: (if fromMs == fromMs: fromMs else: 0.0), toMs: toMs, pilot: pilot,
      pilotAux: pilotAux, spanMs: (if spanMs == spanMs: spanMs else: 0.0),
      pilotPhaseDeg: (if pilot and phase == 180: 180.0 else: 0.0))

proc readEntry(n: NifNode; problems: var seq[string]): ReferenceEntry =
  for c in n.kids:
    if c.kind != nkTree:
      continue
    case c.tag
    of "id": result.id = kidString(c)
    of "name": result.name = kidString(c)
    of "intervalUs": result.intervalUs = kidNumber(c)
    of "samples": result.samples = kidInt(c)
    of "date": result.date = kidString(c)
    of "file": result.file = kidString(c)
    of "source": result.origin = readOrigin(c, problems)
    else: result.later.add c
  if result.id.len == 0 or result.name.len == 0:
    problems.add "an entry with no id or no name was left out"

proc readIndexDoc*(text, name: string): ReferenceIndex =
  ## The index `text` holds; `name` is what its messages call the document.
  ## Text that is not a document, or holds no reference index, gives a
  ## `damaged` index with the reason in `problems`. A newer version is refused:
  ## the result is marked `newer`, has no entries, and its problem says why. An
  ## entry without an id or a name is left out, with a problem. Not every field that cannot be read adds one: some (a sample
  ## count that is not a number, for one) read as their default and say nothing.
  var doc: seq[NifNode]
  try:
    doc = parseNif(text, name)
  except NifError as e:
    return ReferenceIndex(damaged: true, problems: @[e.msg])
  var root = -1
  for i, n in doc:
    if n.kind == nkTree and n.tag.startsWith("."): discard
    elif root < 0 and n.isTree("references"): root = i
  if root < 0:
    return ReferenceIndex(damaged: true,
      problems: @[name & " holds no reference index"])
  result.version = ReferenceVersion
  for c in doc[root].kids:
    if c.kind != nkTree: continue
    case c.tag
    of "version":
      result.version = kidInt(c)
    of "entry":
      var problems: seq[string]
      let e = readEntry(c, problems)
      result.problems.add problems
      if e.id.len > 0 and e.name.len > 0: result.entries.add e
    else: result.later.add c
  if result.version > ReferenceVersion:
    # A newer index is refused whole: nothing of it is used, and nothing of it is changed.
    return ReferenceIndex(version: result.version, newer: true,
      problems: @[name & " was written by a newer viewSEG (version " &
        $result.version & "): none of it is loaded, and it is not changed"])
