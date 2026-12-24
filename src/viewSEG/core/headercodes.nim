## Names of standard header codes, selected by the revision that owns the field.

import std/strutils
import parseSEG
from fielddocs import wordsOf
from traceids import OptionalUse, UnlistedCode, traceIdMeaning

type
  HeaderRules* = object
    ## The standard and applied revision for naming codes in a file or record's headers.
    standard: SeismicKind
    revision: StandardRevision

func rulesOf*(f: SeismicFile; record: SegdRecord): HeaderRules =
  ## The rules for a SEG-D record of `f`, from its indexed general headers.
  ## A record with General Header 2 uses at least Rev 1.0.
  let rev = record.revision
  result = HeaderRules(standard: f.kind,
    revision: StandardRevision(major: int(rev.major), minor: int(rev.minor)))
  if rev.major == 0 and record.gh1.generalHeaderCount >= 2:
    result.revision = StandardRevision(major: 1)

func rulesOf*(f: SeismicFile; trace = -1): HeaderRules =
  ## The rules for a valid trace's headers, from the index. Omit `trace` for file-level
  ## headers and the summary, which use the first record's revision for SEG-D.
  result = HeaderRules(standard: f.kind)
  case f.kind
  of skSegy:
    let rev = f.index.segy.revision
    result.revision = StandardRevision(major: int(rev.major), minor: int(rev.minor))
  of skSegd:
    let record = if trace >= 0: int(f.index.entries[trace].record) else: 0
    if record < f.index.segdRecords.len:
      result = rulesOf(f, f.index.segdRecords[record])
  of skSeg2:
    result.revision = StandardRevision(major: int(f.index.seg2.revision))
  of skUnknown: discard

func revision*(rules: HeaderRules): StandardRevision {.inline.} =
  ## The revision applied when naming the header's codes.
  rules.revision

func nameAt(code: int64; names: openArray[string]; first = 0): string =
  result = UnlistedCode
  if code in int64(first)..int64(first + names.high):
    let name = names[int(code) - first]
    if name.len > 0:
      result = name

func codeText*(number, meaning: string): string =
  ## Append a standard meaning to the stored number when the field has one.
  if meaning.len == 0: number
  else: number & " (" & meaning & ")"

func unlistedFormat(name: string; rules: HeaderRules): string =
  # The words of a sample format that is read although the file's revision does not
  # list it.
  let rev = rules.revision
  let number = if rev.major <= 1 and rev.minor == 0: $rev.major else: $rev
  name & ", not in Rev " & number

func segyFormatName(code: int64; rules: HeaderRules): string =
  # SEG-Y Rev 0 §4.1, Rev 1 C1 and Rev 2 §4.1. The reader decodes every one of them
  # whatever the file's revision.
  let format = if code in 1..16: toSampleFormat(int(code)) else: none(SampleFormat)
  if format.isNone:
    result = UnlistedCode
  else:
    let f = format.get
    result = $f.sampleSize & "-byte " & (case f
      of sfIbm32: "IBM float"
      of sfFloat32, sfFloat64: "IEEE float"
      of sfFixedGain: "fixed point with gain"
      of sfInt8, sfInt16, sfInt24, sfInt32, sfInt64: "signed integer"
      of sfUInt8, sfUInt16, sfUInt24, sfUInt32, sfUInt64: "unsigned integer")
    let major = rules.revision.major
    if (major < 2 and f.isRev2Format) or (major == 0 and code > 4):
      result = unlistedFormat(result, rules)

func segdFormatName(code: int64; rules: HeaderRules): string =
  # SEG-D Rev 0 §4.1, Rev 2.1 §4.1, Rev 3 §4.2 and Rev 3.1 §4.1. The reader decodes
  # every one of them whatever the record's revision.
  result = case code
    of ord(sd8015): "20-bit binary, demultiplexed"
    of ord(sd8022): "8-bit quaternary, demultiplexed"
    of ord(sd8024): "16-bit quaternary, demultiplexed"
    of ord(sd8036), ord(sd9036): "24-bit integer, demultiplexed"
    of ord(sd8038), ord(sd9038): "32-bit integer, demultiplexed"
    of ord(sd8042): "8-bit hexadecimal, demultiplexed"
    of ord(sd8044): "16-bit hexadecimal, demultiplexed"
    of ord(sd8048): "32-bit hexadecimal, demultiplexed"
    of ord(sd8058), ord(sd9058): "32-bit IEEE float, demultiplexed"
    of ord(sd8080), ord(sd9080): "64-bit IEEE float, demultiplexed"
    else: UnlistedCode
  let littleEndian = code in [int64(ord(sd9036)), ord(sd9038), ord(sd9058), ord(sd9080)]
  if littleEndian: result.add ", little-endian"
  let since = # the revision that added the code
    if littleEndian: (3, 1)
    elif code == ord(sd8080): (3, 0)
    elif code in [int64(ord(sd8036)), ord(sd8038), ord(sd8058)]: (1, 0)
    else: (0, 0)
  let rev = rules.revision
  if (rev.major, rev.minor) < since:
    result = unlistedFormat(result, rules)

func channelTypeName*(rules: HeaderRules; code: int64): string =
  ## The name of a channel type in SEG-D Rev 0 §4.2, Rev 2.1 §4.3 or Rev 3 §4.12;
  ## `UnlistedCode` for one the revision does not list.
  let major = rules.revision.major
  if major >= 3:
    result = case code
      of ord(sctUnused): "unused"
      of ord(sctSeismic): "seismic"
      of ord(sctEm): "electromagnetic"
      of ord(sctTimeBreak): "time break"
      of ord(sctClockTimeBreak): "clock timebreak"
      of ord(sctFieldTimeBreak): "field timebreak"
      of ord(sctUpHole): "up hole"
      of ord(sctWaterBreak): "water break"
      of ord(sctTimeCounter): "time counter"
      of ord(sctExternalData): "external data"
      of ord(sctAcousticRange): "acoustic range measurement"
      of ord(sctAcousticRefMeasured): "acoustic reference (measured)"
      of ord(sctAcousticRefNominal): "acoustic reference (nominal)"
      of ord(sctOther): "other"
      of ord(sctSignatureUnfiltered): "signature, unfiltered"
      of ord(sctSignatureFiltered): "signature, filtered"
      of ord(sctSourceSigUnfiltered): "source signature, unfiltered"
      of ord(sctSourceSigFiltered): "source signature, filtered"
      of ord(sctSourceSigEstimated): "source signature, estimated"
      of ord(sctSourceSigMeasured): "source signature, measured"
      of ord(sctSourceBasePlate): "source baseplate"
      of ord(sctSourceRefSweep): "source reference sweep"
      of ord(sctSourceOther): "source other"
      of ord(sctSourceRefPilot): "source reference pilot"
      of ord(sctSourceMass): "source mass"
      of ord(sctSourceExcitation): "source excitation"
      of ord(sctSourceValve): "source valve"
      of ord(sctSourceOverload): "source overload"
      of ord(sctAuxDataTrailer): "auxiliary data trailer"
      of ord(sctTrueRefSweep): "true reference sweep"
      of ord(sctRadioRefSweep): "radio reference sweep"
      of ord(sctRadioSimilarity): "radio similarity signal"
      of ord(sctWirelineRefSweep): "wireline reference sweep"
      of ord(sctDepth): "depth"
      of ord(sctWind): "wind"
      of ord(sctCurrent): "current"
      of ord(sctVoltage): "voltage"
      of ord(sctVelocity): "velocity"
      of ord(sctAcceleration): "acceleration"
      of ord(sctPressure): "pressure"
      of ord(sctTension): "tension"
      of ord(sctTilt): "tilt measurement"
      of ord(sctAngle): "angle measurement"
      of ord(sctCalibration): "calibration trace"
      else: UnlistedCode
  elif major == 0 and code in [5'i64, 12]:
    result = UnlistedCode # Rev 0 forbids a time counter and has no trailer
  else:
    result = nameAt(code, ["unused", "seismic", "time break", "up hole", "water break",
      "time counter", "external data", "other", "signature, unfiltered", "signature, filtered",
      "", "", "auxiliary data trailer"])

func physicalUnitName(code: int64): string =
  nameAt(code, ["unknown", "millibar", "bar", "mm/s", "m/s", "mm/s²", "m/s²",
    "newton", "kelvin", "hertz", "second", "tesla", "V/m", "V·m", "A/m", "volt",
    "ampere", "radians", "pascal", "micropascal", "millimetre", "metre"])

func headerCodeName*(kind: HeaderBlock; field: string; code: int64; rules: HeaderRules): string =
  ## The revision's meaning of a stored code. Empty for a non-code field. A code the
  ## revision does not list is `UnlistedCode`, except 0, which is "not set", and a sample
  ## format, which is read all the same: "4-byte IEEE float, not in Rev 0".
  let major = rules.revision.major
  case kind
  of hbSegyBinary, hbSegyTrace:
    # SEG-Y Rev 0 §4.3, Rev 1 C2–C13 and Rev 2 §4.
    case field
    of "formatCode": result = segyFormatName(code, rules)
    of "traceSorting":
      if major == 0:
        result = nameAt(code, ["as recorded", "CDP ensemble", "single fold continuous profile",
          "horizontally stacked"], 1)
      else:
        result = nameAt(code, ["other", "unknown", "as recorded", "CDP ensemble",
          "single fold continuous profile", "horizontally stacked", "common source point",
          "common receiver point", "common offset point", "common midpoint",
          "common conversion point"], -1)
    of "traceIdCode": result = traceIdMeaning(int(code), major)
    of "dataUse": result = nameAt(code, ["production", "test"], 1)
    of "sweepType": result = nameAt(code, ["linear", "parabolic", "exponential", "other"], 1)
    of "taperType": result = nameAt(code, ["linear", "cos²", "other"], 1)
    of "correlated": result = nameAt(code, ["no", "yes"], 1)
    of "binaryGainRecovered": result = nameAt(code, ["yes", "no"], 1)
    of "amplitudeRecovery":
      result = nameAt(code, ["none", "spherical divergence", "AGC", "other"], 1)
    of "measurementSystem": result = nameAt(code, ["metres", "feet"], 1)
    of "impulsePolarity": result = nameAt(code, ["negative", "positive"], 1)
    of "vibratoryPolarity":
      let lag = nameAt(code, ["337.5° to 22.5°", "22.5° to 67.5°", "67.5° to 112.5°",
        "112.5° to 157.5°", "157.5° to 202.5°", "202.5° to 247.5°", "247.5° to 292.5°",
        "292.5° to 337.5°"], 1)
      result = if lag == UnlistedCode: lag else: lag & " lag"
    of "coordinateUnits":
      result = nameAt(code, ["length", "seconds of arc", "decimal degrees",
        "degrees, minutes, seconds"], 1)
      if major == 0 and code in 3..4:
        result = UnlistedCode
    of "gainType":
      if code in 4..32767:
        result = OptionalUse
      else:
        result = nameAt(code, ["fixed", "binary", "floating point"], 1)
    of "timeBasisCode":
      if (major == 0 and code == 4) or (major < 2 and (code == 5 or kind == hbSegyBinary)):
        result = UnlistedCode
      elif major >= 2 and code == 0:
        result = "unknown"
      else:
        result = nameAt(code, ["local", "GMT", "other", "UTC", "GPS"], 1)
    of "fixedLengthTraces":
      result = if major == 0: UnlistedCode else: nameAt(code, ["may vary", "fixed length"])
    of "overTravel": result = nameAt(code, ["down or behind", "up or ahead"], 1)
    of "traceValueUnit", "transductionUnits":
      if major == 0:
        result = UnlistedCode
      elif field == "traceValueUnit" and major >= 2 and code in 256..32767:
        result = OptionalUse
      else:
        result = nameAt(code, ["other", "unknown", "pascal", "volts", "millivolts",
          "amperes", "metres", "metres per second", "metres per second squared", "newton",
          "watt"], -1)
    of "sourceTypeOrientation":
      if major == 0:
        result = UnlistedCode
      elif code < 0:
        result = "other (see source type stanza)"
      else:
        result = nameAt(code, ["unknown", "vibratory, vertical", "vibratory, cross-line",
          "vibratory, in-line", "impulsive, vertical", "impulsive, cross-line",
          "impulsive, in-line", "distributed impulsive, vertical",
          "distributed impulsive, cross-line", "distributed impulsive, in-line"])
    of "sourceMeasurementUnit":
      if major == 0:
        result = UnlistedCode
      else:
        result = nameAt(code, ["other", "unknown", "joule", "kilowatt", "pascal",
          "bar or bar-metre", "newton", "kilograms"], -1)
    else: discard
  of hbSegdGh1:
    # SEG-D Rev 2.1 §4.1, §4.5–4.6 and Rev 3 §4.2–4.4.
    case field
    of "formatCode": result = segdFormatName(code, rules)
    of "recordType":
      result = nameAt(code, ["other", "test record", "", "parallel channel test",
        "", "direct channel test", "", "normal record"], 1)
    of "polarity":
      result = if major == 0 and code in 9..15: "unassigned"
        else: nameAt(code, ["untested", "0°", "45°", "90°", "135°", "180°",
          "225°", "270°", "315°", "", "", "", "unassigned"])
    else: discard
  of hbSegdGh3Rev3:
    # SEG-D Rev 3 §3.3.
    case field
    of "extendedRecordingMode": result = nameAt(code, ["normal", "extended recording"])
    of "relativeTimeMode": result = nameAt(code, ["absolute time", "relative to record start"])
    else: discard
  of hbSegdGhN, hbSegdSourceDescription:
    # SEG-D Rev 2.1 §4.8–4.9 and Rev 3 §4.5–4.8.
    case field
    of "phaseControl":
      result = nameAt(code, ["not recorded", "baseplate accelerometer", "reaction mass",
        "weighted sum", "direct force measurement"])
    of "vibratorType": result = nameAt(code, ["not recorded", "P-wave", "shear-wave", "marine"])
    of "soilType":
      result = if code == 255: "other" else: nameAt(code, ["water", "alluvium", "dry sand",
        "weathering", "mud", "glacial", "shale", "sand", "sandstone", "limestone",
        "granite", "chalk", "gypsum", "salt", "gabbro"])
    of "emSourceType":
      result = if code == 15: "other" else: nameAt(code, ["unknown", "dipole", "loop coil",
        "airborne", "open loop", "closed loop"])
    else: discard
  of hbSegdChannelSet, hbSegdChannelSetRev3:
    # SEG-D Rev 2.1 §4.3–4.4, §4.11 and Rev 3 §4.12–4.16.
    case field
    of "channelType": result = channelTypeName(rules, code)
    of "gainControl", "channelGainControl":
      result = nameAt(code, ["individual AGC", "ganged AGC", "fixed gain", "programmed gain",
        "", "", "", "binary gain control", "IFP gain control"], 1)
    of "arrayForming":
      result = UnlistedCode
      if major >= 1:
        result = case code
          of 1: "no array forming"
          of 2..15: $code & " groups summed, no weighting"
          of 17: "1 group weighted, overlapping summation"
          of 18..31: $(code - 16) & " groups weighted, overlapping summation"
          else: UnlistedCode
    of "extendedHeaderFlag":
      result = nameAt(code, ["no extra channel set information", "see extended header"])
    of "filterPhase":
      result = nameAt(code, ["unknown", "minimum", "linear", "zero", "mixed", "maximum"])
    of "physicalUnit":
      result = physicalUnitName(code)
    else: discard
  of hbSegdExt1, hbSegdExt1Rev3:
    # SEG-D Rev 2.1 §4.12 and Rev 3 §4.16, §4.18.
    case field
    of "sensorType":
      if kind == hbSegdExt1Rev3 and code == 0x15:
        result = "electric dipole"
      elif kind == hbSegdExt1Rev3 and code == 0x16:
        result = "magnetic coil"
      else:
        result = nameAt(code, ["not defined", "hydrophone", "vertical geophone",
          "in-line geophone", "cross-line geophone", "other horizontal geophone",
          "vertical accelerometer", "in-line accelerometer", "cross-line accelerometer",
          "other horizontal accelerometer"])
    of "physicalUnit":
      result = physicalUnitName(code)
    of "sensorMoving":
      result = nameAt(code, ["stationary", "moving"])
    else: discard
  of hbSegdTrace:
    # SEG-D Rev 2.0 §4.7 (which added code 3) and Rev 3 §4.17.
    if field == "traceEdit":
      result = if (major == 0 and code != 0) or (major < 2 and code == 3): UnlistedCode
        else: nameAt(code, ["no edit", "dead channel, intentionally zeroed",
          "intentionally zeroed", "edited by acquisition system"])
  of hbSegdAdditionalSourceInfo:
    # SEG-D Rev 3 §4.9.
    case field
    of "sourceStatus":
      result = case code
        of 0: "untested or unknown"
        of 1: "fired OK"
        of 255: "unknown error"
        else: nameAt(code, ["timing error", "mechanical failure", "software error",
          "hydraulics failure", "air leakage", "power failure", "communication failure"], 0x12)
    of "sourceMoving": result = nameAt(code, ["stationary", "moving"])
    else: discard
  of hbSegdSensorInfo:
    # SEG-D Rev 3 §3.14.
    if field == "instrumentTestResult":
      result = nameAt(code, ["unknown or untested", "passed", "failed", "uncertain"])
  of hbSegdPosition:
    # SEG-D Rev 3 §4.10–4.11.
    case field
    of "positionType":
      result = if code == 15: "unknown" else: nameAt(code, ["planned", "measured",
        "processed", "final"], 1)
    of "position1Valid", "position2Valid": result = nameAt(code, ["invalid", "valid"])
    of "position1Quality", "position2Quality":
      result = nameAt(code, ["tuple not present", "good", "uncertain", "bad, do not use"])
    else: discard
  of hbSegdOrientation:
    # SEG-D Rev 3 §4.19.
    case field
    of "orientationType":
      result = nameAt(code, ["none or unknown", "earth true north", "cable direction",
        "sensor housing", "survey orientation", "magnetic north", "", "", "", "other"])
    of "refOrientationValid": result = nameAt(code, ["invalid", "valid"])
    of "rotationApplied", "rotationNorthApplied": result = nameAt(code, ["not applied", "applied"])
    else: discard
  of hbSegdSensorCalibration:
    # SEG-D Rev 3 §3.16.
    if field == "calibrationApplied":
      result = nameAt(code, ["not applied", "applied"])
  of hbSegdTimeDrift:
    # SEG-D Rev 3 §3.17.
    case field
    of "timeDriftCorrected": result = nameAt(code, ["uncorrected", "corrected"])
    of "correctionMethod":
      result = if code == 255: "other" else: nameAt(code, ["uncorrected", "linear"])
    else: discard
  of hbSegdTrailerDescription:
    # SEG-D Rev 3 §3.21 and §4.21.
    case field
    of "asciiOrBinary": result = nameAt(code, ["binary", "ASCII"], 1)
    of "trailerBlockType":
      result = case code
        of 1: "trace edits"
        of 0x10: "text comments"
        of 0x11: "observer log"
        of 0xA0..0xFF: "other or user defined"
        else: nameAt(code, ["P1 processed navigation", "P2 raw marine positioning",
          "P3 land survey field data", "P5 pipeline positioning", "P6 3D binning grids",
          "P7 well deviation", "SPS", "SEG-Y Extended Textual Stanza"], 0x20)
    else: discard
  else: discard
  # SEG-D Rev 3 §4.1. The reader supplies the standard's names by block ID.
  if major >= 3 and field in ["blockType", "blockType1", "blockType2", "blockType3"]:
    result = UnlistedCode
    if code in 0..255:
      let id = uint8(code)
      if isDefinedBlock(id):
        result = wordsOf(blockTypeName(id)).toLowerAscii
  if code == 0 and result == UnlistedCode:
    result = "not set"

func formatName*(rules: HeaderRules; code: int): string =
  ## The stored sample format's name under the file's header rules.
  case rules.standard
  of skSegy: result = headerCodeName(hbSegyBinary, "formatCode", code, rules)
  of skSegd: result = headerCodeName(hbSegdGh1, "formatCode", code, rules)
  of skSeg2:
    result = case code
      of 1: "integer, 2 bytes"
      of 2: "integer, 4 bytes"
      of 3: "20-bit float"
      of 4: "IEEE float, 4 bytes"
      of 5: "IEEE float, 8 bytes"
      else: ""
  of skUnknown: discard
