## A file's properties in plain words, as the Headers window's Summary tab
## and agent control's `properties` give them: what the file is (its
## standard, revision, byte order, sample format, size), its traces and
## records and timing, how it was opened (the standard detected or named,
## its headers checked in full or by a sample, its index from the cache or
## made, mapped or not, and what "Reopen with options" changed), its
## coordinates (the units its headers say or the user chose, its CRS
## text), the survey joined to it, and the record shown with its counts and,
## for SEG-D, its channel sets. A correlated view names the listen sample
## count, trace length and channel-set counts as correlated, and the stored
## sample format as stored. The record length is the raw header's. A file
## that is not a view is worded as before. Made from what was read when the
## file was opened (`Session.facts`): nothing here reads the file.

import std/[math, os, strutils, times]
import parseSEG
from headercodes import HeaderRules, channelTypeName, codeText, formatName, revision, rulesOf
import sigtypes, state

type
  SummaryLine* = object
    ## One line of the Summary tab: a value and what it is, or a heading.
    label*: string
    value*: string ## "" for a heading
    heading*: bool

func grouped*(n: int64): string =
  ## `n` with its thousands apart: "1 234 567".
  let digits = $abs(n)
  for i, c in digits:
    if i > 0 and (digits.len - i) mod 3 == 0: result.add ' '
    result.add c
  if n < 0: result = "-" & result

func bytesText*(n: int64): string =
  ## A size in bytes, and in KiB, MiB or GiB past a thousand.
  const units = ["KiB", "MiB", "GiB", "TiB"]
  result = grouped(n) & (if n == 1: " byte" else: " bytes")
  var x = float64(n)
  var u = -1
  while x >= 1024 and u < units.high:
    x /= 1024
    inc u
  if u >= 0: result.add " (" & formatFloat(x, ffDecimal, 1) & " " & units[u] & ")"

func msText*(ms: float64): string =
  ## A time in ms in its shortest form; "" when not known.
  if ms.isNaN: "" else: exactText(ms) & " ms"

func traceLengthText*(samples: int; intervalUs: float64): string =
  ## "4001 samples x 1 ms = 4001 ms (last sample at 4000 ms)": a trace's length is N x dt,
  ## and its last sample is one interval before that. "" when either is not known.
  if samples <= 0 or intervalUs.isNaN or not (intervalUs > 0): return ""
  let dt = intervalUs / 1000
  grouped(samples) & " samples x " & exactText(dt) & " ms = " &
    msText(float64(samples) * dt) & " (last sample at " &
    msText(float64(samples - 1) * dt) & ")"

func sameMs(a, b: float64): bool =
  ## True when two times in ms agree to a thousandth of a ms.
  abs(a - b) < 1e-3

func longestEndMs*(sets: openArray[ChannelSetSummary]): float64 =
  ## The latest start + N x dt among the channel sets that hold samples (the
  ## record the traces make); NaN when none does.
  result = NaN
  for c in sets:
    if c.samplesPerTrace > 0 and not c.sampleIntervalUs.isNaN and c.sampleIntervalUs > 0:
      let e = c.startTimeMs + float64(c.samplesPerTrace) * c.sampleIntervalUs / 1000
      if result.isNaN or e > result: result = e

func recordLengthText*(headerMs, longestEndMs: float64): string =
  ## The record length a SEG-D header gives, with a note when the channel sets
  ## end elsewhere (start + N x dt of the longest): "4000 ms (header; the
  ## channel sets end at 4001 ms)". A set starting at 100 ms with 12 samples at
  ## 1 ms ends at 112 ms: that header is right, 12 ms is not. "" when `headerMs`
  ## is not known.
  result = msText(headerMs)
  if result.len == 0 or longestEndMs.isNaN: return
  if not sameMs(headerMs, longestEndMs):
    result.add " (header; the channel sets end at " & msText(longestEndMs) & ")"

func endTimeText*(startMs, endMs: float64; samples: int; intervalUs: float64;
    rev3 = false): string =
  ## A channel set's "start to end" from its descriptor, with a note when the
  ## end is not start + N x dt: "0 to 998 ms (header; 500 samples at 2 ms end at 1000 ms)".
  ## A Rev 3 set with start and end 0 has its times in the trace timestamps:
  ## no note.
  result = exactText(startMs) & " to " & msText(endMs)
  if samples <= 0 or intervalUs.isNaN or not (intervalUs > 0): return
  if rev3 and startMs == 0 and endMs == 0: return
  let wantMs = startMs + float64(samples) * intervalUs / 1000
  if not sameMs(endMs, wantMs):
    result.add " (header; " & grouped(samples) & " samples at " & msText(intervalUs / 1000) &
      " end at " & msText(wantMs) & ")"

func gatherWord(k: GatherKind): string =
  case k
  of gkShot: "shot record"
  of gkReceiver: "receiver gather"
  of gkCmp: "CMP gather"
  of gkOffset: "common-offset gather"
  of gkStack: "stacked section"
  of gkUnknown, gkOther: "record"

func storedFormat(sm: FileSummary; rules: HeaderRules): string =
  ## The sample format the file stored, in the summary's words; "" when it
  ## has none to name.
  if sm.formatCode >= 0:
    let name = formatName(rules, sm.formatCode)
    result = if sm.standard == skSeg2 and name.len > 0: $sm.formatCode & ": " & name
             else: codeText($sm.formatCode, name)
  elif sm.standard == skSegd:
    result = "differs between records"

func standardText(s: FileSummary): string =
  result = case s.standard
    of skSegy: "SEG-Y"
    of skSegd: "SEG-D"
    of skSeg2: "SEG-2"
    of skUnknown: "not recognised"
  if s.standard in {skSegy, skSegd}: result.add " revision " & $s.revision
  elif s.standard == skSeg2: result.add " revision " & $s.revision.major
  if s.mixedRevisions: result.add " (its records are of several revisions)"

proc add(lines: var seq[SummaryLine]; label, value: string) =
  if value.len > 0: lines.add SummaryLine(label: label, value: value)

proc heading(lines: var seq[SummaryLine]; label: string) =
  lines.add SummaryLine(label: label, heading: true)

func firstLine*(text: string): string =
  ## The first line of `text`, at most 100 bytes of it (then "...").
  let i = text.find('\n')
  result = (if i >= 0: text[0 ..< i] else: text).strip
  if result.len > 100:
    var cut = 100 # before a whole character (UTF-8), never inside one
    while cut > 0 and (ord(result[cut]) and 0xC0) == 0x80: dec cut
    result = result[0 ..< cut] & "..."

func unitWords*(c: CoordinateUnits): string =
  ## The unit a file's headers give its coordinates in, in the words of the
  ## Import survey window (Project > Survey > Import survey).
  result = $unitOf(c)
  if c == cuLength: result.add " (the headers say a length, not whether metres or feet)"

proc openedLines(lines: var seq[SummaryLine]; o: OpenFacts; standard: SeismicKind) =
  ## How the file was opened: the standard (detected or named), the check
  ## of its headers, its index, how its bytes are reached, and what the
  ## options changed.
  lines.heading "How it was opened"
  lines.add "Read as", (if o.choice.standard == scDetect:
    standardName(standard) & (if standard == skUnknown: "" else: ", detected")
  else:
    $o.choice.standard & ", as chosen" & (if o.detected != o.kind:
      " (detection says " & standardName(o.detected) & ")" else: ""))
  lines.add "Index", (if o.fromCache: "read from the index cache (made at an earlier open)"
    elif o.sampled: "made from the file's size; 64 trace headers checked against the " &
      "binary header (a fixed-length file)"
    elif standard == skUnknown: ""
    else: "made from every trace header" & (if o.choice.verifyAll: " (as chosen)" else: ""))
  lines.add "Reading", accessWords(o.access, o.choice.access)
  if o.demuxed:
    lines.add "Multiplexed", "read from a demultiplexed copy, written in " &
      (if o.choice.demuxDir.len > 0: o.choice.demuxDir else: "the system's temporary folder") &
      " and deleted when the file is closed"
  lines.add "Options", (if o.choice.isDefault: "the defaults (File > Reopen with options " &
    "changes them)" else: choiceText(o.choice))

func yesNo(v: bool): string = (if v: "yes" else: "no")

func intervalWords(f: SignatureFacts): string =
  let ms = exactText(f.choice.intervalUs / 1000) & " ms"
  let typed = f.choice.intervalUs != defaultIntervalUs(f.kind)
  if typed: ms & " (typed)"
  else: ms & " (assumed: the file does not state its interval; Reopen with options changes it)"

func channelLines(lines: var seq[SummaryLine]; f: SignatureFacts) =
  for i, t in f.traces:
    lines.add (if i == 0: "Channels" else: ""), $(i + 1) & " " & t.name & " (" & $t.code & ")"

func qcLines(lines: var seq[SummaryLine]; q: ControllerQc) =
  lines.heading "The controller's QC"
  if not q.valid:
    lines.add "Record", "none: a stopped recording has no QC record"
    return
  lines.add "Sweep number", (if q.sweepNumber == 16: "16 (a pulse record)" else: $q.sweepNumber)
  lines.add "Checksums", "sweep " & toHex(q.sweepChecksum, 4) & ", parameters " &
    toHex(q.paramChecksum, 4)
  lines.add "Force, % of the hold-down weight", "max " & $q.brief.forceMaxPct & ", min " &
    $q.brief.forceMinPct & ", avg " & $q.brief.forceAvgPct
  lines.add "Distortion (THD), %", "max " & $q.brief.thdMaxPct & ", avg " & $q.brief.thdAvgPct &
    " (the controller's own definition)"
  lines.add "Phase max", exactText(q.brief.phaseMaxDeg) & " degrees (probable)"
  let limits = limitsWords(q.brief.limits)
  lines.add "Limits tripped", (if limits.len == 0: "none" else: limits &
    ". " & LimitsProbable)
  lines.add "Stiffness", "max " & $q.stiffness.max & ", min " & $q.stiffness.min & ", avg " &
    $q.stiffness.avg
  lines.add "Viscosity", "max " & $q.viscosity.max & ", min " & $q.viscosity.min & ", avg " &
    $q.viscosity.avg
  if q.targetForceLbf >= 0: lines.add "Target force", $q.targetForceLbf & " lbf"
  lines.add "GNSS quality", $q.satellites & " satellites, PDOP " & exactText(q.pdop) &
    ", HDOP " & exactText(q.hdop) & ", VDOP " & exactText(q.vdop) & ", correction age " &
    $q.correctionAgeS & " s, height " & exactText(float64(q.heightCm) / 100) & " m"
  lines.add "Its own correlation", (if q.correlationStored:
    "stored (zero-lag value " & $q.correlationLagZero & ")" else: "not stored")

func positionWords(p: SignaturePosition): string =
  if not p.valid: return ""
  exactText(p.latitudeDeg) & ", " & exactText(p.longitudeDeg) &
    (if p.altitudeM.isNaN: "" else: ", altitude " & exactText(p.altitudeM) & " m") &
    ", fix quality " & $p.fixQuality & ", " & $p.satellites & " satellites, HDOP " &
    (if p.hdop.isNaN: "?" else: exactText(p.hdop))

func signatureLines*(f: SignatureFacts; pairText = ""): seq[SummaryLine] =
  ## The Summary's "Signature file" section and the controller's QC, for a signature
  ## file (`f.kind` not `sgNone`); nothing for any other. The same words reach the agent's
  ## `properties`. `pairText` is what the list knows of the other file of the sweep
  ## (`AppState.pairText`); it gives the Pair line.
  ## Usable `.vib` weights keep their exact number text. Others read "unavailable".
  if f.kind == sgNone: return
  let i = f.info
  result.heading "Signature file"
  result.add "Kind", (if f.kind == sgDat: "vibrator controller .dat signature file"
    else: "vibrator controller .vib signature record")
  result.add "Decoded as", f.decodedAs
  if f.kind == sgDat:
    result.add "Controller (serial)", intToStr(int(i.controller), 4)
    result.add "Vibrator ID", (if f.qc.valid: $i.vibrator else: "not in a stopped recording")
    if f.qc.valid: result.add "Crew", $f.qc.crew
    result.add "File number", $i.fileNumber
    result.add "Trigger (UTC)", timeText(i.triggerNs)
    result.add "Samples", groupDigits(i.samples) & " per channel at " & intervalWords(f)
    result.add "Length", secondsWords(float64(i.samples) * f.choice.intervalUs / 1e6)
    result.add "Recording", (if i.complete: "complete" else: f.warnings.join(" "))
    result.channelLines f
    if f.choice.swapForces: result.add "", "force channels swapped by your choice"
    result.add "Units", "raw counts"
    result.add "Polarity", "as recorded: no sign is changed"
    for (label, v) in [("Source line", i.line), ("Source station", i.station),
        ("Source index", i.sourceIndex), ("Shot id", i.shotId), ("Sweep id", i.sweepId)]:
      result.add label, (if v == 0: "not given" else: $v)
    result.add "Position (GGA)", positionWords(f.gga)
    result.add "Position record fix", (if f.fix.valid: positionWords(f.fix) &
      " (a different fix from the GGA)" else: "")
    result.qcLines f.qc
  else:
    result.add "Recording began (UTC)", timeText(i.triggerNs, 0) &
      " (to the second: the file holds no finer time)"
    if f.pair.len > 0:
      if f.trigger.clockFrom == "the .dat of this sweep":
        result.add "Clock time (UTC)", timeText(f.pairTriggerNs) &
          " (the trigger time, from the .dat of this sweep)"
      else:
        result.add "Clock time (UTC)", "the second the recording began: with no trigger found " &
          "in the reference the .dat's trigger time is not tied to a sample"
      result.add "Vibrator ID", $i.vibrator & " (from the .dat of this sweep)"
    let t = f.trigger
    case t.source
    of trEstimated:
      result.add "Trigger", "frame " & exactText(t.frame) & " (" &
        exactText(t.frame * f.choice.intervalUs / 1000) & " ms after the first frame), " &
        "estimated from the reference (a linear-sweep fit; one sigma " &
        exactText(t.sigmaFrames) & " frames). The scatter to expect is wider: a " &
        "controller's reference can sit about 0.02 frames off its trigger." &
        (if t.timeZero == "first frame": " t = 0 is at the first frame, by your choice." else: "")
      result.add "Sweep (estimated)", "start " & exactText(t.startHz) & " Hz, rate " &
        exactText(t.rateHzPerS) & " Hz/s, " & $t.crossings & " zero crossings, largest " &
        "residual " & exactText(t.residualCycles) & " cycles"
    else:
      result.add "Trigger", "not found: " & t.why & ". t = 0 is the first frame."
    result.add "Samples", groupDigits(i.samples) & " frames per channel at " & intervalWords(f)
    result.add "Recording", (if not i.complete: "cut short: its whole frames are shown"
      elif f.endsInSweep: "ends inside the sweep: a stopped recording (shown as recorded)"
      else: "complete")
    result.add "Controller (serial)", (if i.serialFrom == sfPair: intToStr(int(i.controller), 4) & " (from the .dat of this sweep)"
      else: "not in the file")
    if i.fileNumber >= 0:
      result.add "File counter", $i.fileNumber &
        " (the controller's count of .vib files, not the .dat file number)"
    let m = f.masses
    result.add "From the header", "hold-down weight " &
      judgedWeightText(m.holdDownLb, exactText(m.holdDownLb)) & ", baseplate weight " &
      judgedWeightText(m.baseplateLb, exactText(m.baseplateLb)) & ", reaction-mass weight " &
      judgedWeightText(m.massLb, exactText(m.massLb))
    result.add "", "accelerometer sensitivity " & exactText(f.sensitivities.first) & " and " &
      exactText(f.sensitivities.second) & " (which sensor each belongs to is not known)"
    result.add "", "valve calibration " & exactText(f.calibrations.valve) &
      ", mass-displacement calibration " & exactText(f.calibrations.mass) &
      ", two values of unknown meaning"
    result.channelLines f
    if f.groundForceGiven:
      result.add "Accelerometer sets", "set B (traces 2-4): the set the .dat file records; the " &
        "primary set"
      result.add "", "set A (traces 5-7): the set the controller's QC report follows (probable)"
      result.add "Units", "raw counts; ground forces in pound-counts (the header's weights x " &
        "counts)"
    else:
      result.add "Accelerometer sets", "set B (traces 2-3): the set the .dat file records; the " &
        "primary set. " & unavailableGroundForce(m.baseplateLb, m.massLb)
      result.add "", "set A (traces 4-5): the set the controller's QC report follows (probable)"
      result.add "Units", "raw counts; no ground force is computed"
    result.add "", "two acquisition paths of the vibrator's motion; which runs through the " &
      "controller's electronics is not known"
    result.add "Polarity", "as recorded: no sign is changed"
    result.heading "The controller's QC"
    result.add "Record", "not in a .vib file: it is in the .dat of this sweep"
  if pairText.len > 0:
    result.add "Pair", pairText

proc summaryLines*(s: Session; gather: int; joins: openArray[Joined] = [];
    units = ImportUnits(); pairText = ""): seq[SummaryLine] =
  ## The Summary tab of file `s` with its gather `gather` shown (-1 for
  ## none): the file, its format, its traces and timing, its coordinates
  ## (as the join window gives them: the units its headers say, or those
  ## confirmed for its join, and its CRS text), the join it was given (of
  ## `joins`; a unit chosen by hand for the file in the Import survey
  ## window, of `units`), how the file was opened, and the record shown with
  ## its counts (the Records window's), and for SEG-D that record's channel
  ## sets.
  template facts: untyped = s.facts
  let sm = facts.summary
  result.heading "File"
  result.add "Name", s.name
  result.add "Folder", s.path.parentDir
  if s.size >= 0: result.add "Size", bytesText(s.size)
  if s.modified != Time(): result.add "Modified", s.modified.local.format("yyyy-MM-dd HH:mm:ss")
  result.add signatureLines(s.signature, pairText)
  result.heading "Format"
  result.add "Standard", standardText(sm)
  if sm.standard in {skSegy, skSeg2}:
    result.add "Byte order", (if sm.byteOrder == boBig: "big-endian" else: "little-endian")
  if facts.textEncoding.len > 0: result.add "Textual header", facts.textEncoding
  if facts.extendedText.len > 0:
    result.add "Extended textual headers", $facts.extendedText.len
  let stored = storedFormat(sm, s.file.rulesOf())
  if s.isCorrelatedView:
    result.add "Sample format", "IEEE float32 (correlated)"
    if stored.len > 0: result.add "Sample format (stored)", stored
  elif stored.len > 0:
    result.add "Sample format", stored
  result.add "Samples decodable", (if sm.decodable: "yes"
    else: "no: some traces are in a sample format that cannot be decoded")
  if facts.opened.wide:
    result.add "Precision", "some samples hold more digits than a 4-byte float: they are " &
      "shown as 4-byte floats (about 7 significant digits)"
  if s.isSignature:
    result.heading "How it was opened"
    let c = s.signature.choice
    var said: seq[string] = @[]
    if c.intervalUs != defaultIntervalUs(s.signature.kind):
      said.add "interval " & exactText(c.intervalUs / 1000) & " ms, by your choice"
    if c.swapForces: said.add "force channels swapped, by your choice"
    if c.fromFirstFrame: said.add "t = 0 at the first frame, by your choice"
    result.add "Options", (if said.len == 0: "the defaults" else: said.join("; "))
  else:
    openedLines(result, facts.opened, sm.standard)
  result.heading "Traces"
  result.add "Traces", grouped(sm.traceCount)
  result.add "Records", grouped(s.gathers.len) &
    (if sm.standard == skSegd: " (" & grouped(sm.recordCount) & " SEG-D records)" else: "")
  if sm.firstFieldRecord >= 0:
    let what = if sm.standard == skSegd: "File numbers" else: "Field records (FFID)"
    result.add what, (if sm.lastFieldRecord == sm.firstFieldRecord: $sm.firstFieldRecord
      else: $sm.firstFieldRecord & " to " & $sm.lastFieldRecord)
  let correlated = s.isCorrelatedView
  result.add (if correlated: "Samples per trace (correlated)" else: "Samples per trace"),
    (if sm.samplesPerTrace >= 0: grouped(sm.samplesPerTrace) else: "differ between traces")
  result.add "Sample interval", (if sm.sampleIntervalUs.isNaN: "differs between " &
    (if sm.standard == skSegd: "channel sets" else: "traces")
    else: exactText(sm.sampleIntervalUs / 1000) & " ms")
  let traceLength = traceLengthText(sm.samplesPerTrace, sm.sampleIntervalUs)
  if traceLength.len > 0:
    result.add (if correlated: "Trace length (correlated)" else: "Trace length"), traceLength
  if sm.standard == skSegd and not sm.recordLengthMs.isNaN:
    result.add "Record length (header)",
      recordLengthText(sm.recordLengthMs, longestEndMs(facts.channelSets))
  var joined = -1
  for j, x in joins:
    if x.session == s.id: joined = j
  result.heading "Coordinates"
  let said = unitWords(s.crs.units)
  if joined >= 0:
    let confirmed = $joins[joined].units.file
    result.add "Units", confirmed & (if joins[joined].units.fileFromHeaders:
      " (from the headers when the survey was imported" else:
      " (confirmed when the survey was imported") &
      (if confirmed != $unitOf(s.crs.units): "; the headers say " & said else: "") & ")"
  else:
    var hand = -1
    for k, f in units.files:
      if f.path == s.path: hand = k
    if hand >= 0:
      result.add "Units", $units.files[hand].unit & " (chosen by hand for the survey import" &
        (if $units.files[hand].unit != $unitOf(s.crs.units): "; the headers say " & said
          else: "") & ")"
    else:
      result.add "Units", said
  result.add "Coordinate reference", (if s.crs.format == ctNone or s.crs.text.len == 0:
    "none in the file" else: $s.crs.format & ": " & firstLine(latin1(s.crs.text)))
  if joined >= 0:
    let j = joins[joined]
    result.heading "Survey imported"
    var names: seq[string]
    for f in j.files: names.add f.path.extractFilename
    result.add "Survey files", names.join(", ")
    result.add "Their units", $j.units.survey
    result.add "Matched", $j.plan.matched & " of " & $j.plan.seismic & " seismic traces"
    result.add "Keys changed", $j.plan.changes & (if j.plan.changes == 1: " trace" else: " traces")
    for k, w in j.words:
      result.add (if k == 0: "What it did" else: ""), w
  if gather in 0 ..< s.records.len:
    let r = s.records[gather]
    result.heading "The record shown: " & $(gather + 1) & " of " & $s.records.len
    result.add "Kind", gatherWord(r.kind)
    if not r.record.isNaN: result.add "FFID", exactText(r.record)
    result.add "Source", station(r.srcLine, r.srcPoint)
    result.add "Receiver", station(r.rcvLine, r.rcvPoint)
    if not r.ensemble.isNaN: result.add "CDP", exactText(r.ensemble)
    result.add "Traces", $r.traces & " (from trace " & $(r.first + 1) & ")"
    result.add "Seismic", $r.seismic
    result.add "Auxiliary", $r.aux
    result.add "Dead", $r.dead
    result.add "Missing", (case r.missingSource
      of msSurvey: $r.plannedMissing & " of the " & $r.planned & " stations its X record in " &
        s.checkedAgainst & " plans"
      of msFile: $r.missing & " of the " & $r.declared & " seismic traces the file declares"
      of msNone: "not known (the file declares no count; load the relation file to check)")
    let rec = s.file.segdRecordOf(r.first)
    if rec >= 0:
      var sets = 0
      for c in facts.channelSets:
        if c.record == rec: inc sets
      if sets > 0:
        result.heading "Channel sets of the record shown (SEG-D record " & $(rec + 1) & ")"
        let rules = s.file.rulesOf(s.file.index.segdRecords[rec])
        for c in facts.channelSets:
          if c.record == rec:
            let channelType = codeText($c.channelType, channelTypeName(rules, c.channelType))
            result.add "Set " & $c.number & (if c.scanType > 0: " (scan type " &
              $(c.scanType + 1) & ")" else: ""),
              channelType & ", " & $c.traceCount &
              (if c.traceCount == 1: " trace, " else: " traces, ") & $c.samplesPerTrace &
              (if correlated: " (correlated)" else: "") &
              " samples at " & msText(c.sampleIntervalUs / 1000) & ", " &
              endTimeText(c.startTimeMs, c.endTimeMs, c.samplesPerTrace, c.sampleIntervalUs,
                rev3 = rules.revision.major >= 3)
  for p in facts.problems:
    result.add "Not read", p

func summaryText*(lines: openArray[SummaryLine]): string =
  ## The lines as text, as Copy puts them on the clipboard: a heading on a
  ## line of its own, a value after its label and a tab.
  for l in lines:
    if l.heading:
      if result.len > 0: result.add '\n'
      result.add l.label & '\n'
    else: result.add l.label & '\t' & l.value & '\n'
