## SEG-Y trace identification codes in words, for the readout and the headers
## window, and the four vibrator codes the vibrator signature takes its roles
## from.
##
## The names are the standard's, by the revision a code is numbered in: Rev 0 lists
## 1 to 8, Rev 1 adds -1, 0 and 9 to 22, Rev 2 adds 23 to 41. A code a revision leaves
## to the user reads "optional use", any other "not in the standard": what a
## manufacturer's own code means is not guessed.

from std/strutils import endsWith
from parseSEG import TraceCodeRev

const
  UnlistedCode* = "not in the standard" ## said of a code the file's revision does not list
  OptionalUse* = "optional use"         ## said of a code the standard leaves to the user

  VibReactionMassCode* = 18'i16         ## vibrator reaction mass
  VibBaseplateCode* = 19'i16            ## vibrator baseplate
  VibGroundForceCode* = 20'i16          ## vibrator estimated ground force
  VibReferenceCode* = 21'i16            ## vibrator reference

  StandardIdNames = ["seismic data", "dead", "dummy", "time break", "uphole", "sweep",
    "timing", "water break", "near-field gun signature", "far-field gun signature",
    "seismic pressure sensor", "multicomponent seismic sensor, vertical",
    "multicomponent seismic sensor, cross-line", "multicomponent seismic sensor, in-line",
    "rotated multicomponent sensor, vertical", "rotated multicomponent sensor, transverse",
    "rotated multicomponent sensor, radial", "vibrator reaction mass", "vibrator baseplate",
    "vibrator estimated ground force", "vibrator reference", "time-velocity pairs"]
    ## Code 1 first.

const Rev2IdNames = ["time-depth pairs", "depth-velocity pairs", "depth domain seismic data",
  "gravity potential", "electric field, vertical", "electric field, cross-line",
  "electric field, in-line", "rotated electric field, vertical",
  "rotated electric field, transverse", "rotated electric field, radial",
  "magnetic field, vertical", "magnetic field, cross-line", "magnetic field, in-line",
  "rotated magnetic field, vertical", "rotated magnetic field, transverse",
  "rotated magnetic field, radial", "rotational sensor, pitch", "rotational sensor, roll",
  "rotational sensor, yaw"]
  ## Codes 23 to 41 of SEG-Y rev 2 (parseSEG docs/spec/segy_rev2_1.md, section 4.5).

func traceIdMeaning*(code, major: int): string =
  ## What SEG-Y revision `major` says of trace identification code `code`: its name
  ## ("vibrator baseplate" for 19 from Rev 1), "unknown" for 0 from Rev 1, `OptionalUse`
  ## for a code left to the user (9 and up in Rev 0, 23 and up in Rev 1, 256 to 16383 in
  ## Rev 2), else `UnlistedCode`. From Rev 2 a listed code plus 16384 is an interpolated
  ## trace's: "interpolated " stands before its meaning.
  let base = if major >= 2 and code in 16384 .. 32767: code - 16384 else: code
  let (named, optional) =
    if major == 0: (1 .. 8, 9 .. 32767)
    elif major == 1: (-1 .. 22, 23 .. 32767)
    else: (-1 .. 41, 256 .. 16383)
  if base in optional: result = OptionalUse
  elif base notin named: result = UnlistedCode
  elif base == -1: result = "other"
  elif base == 0: result = "unknown"
  elif base <= StandardIdNames.len: result = StandardIdNames[base - 1]
  else: result = Rev2IdNames[base - StandardIdNames.len - 1]
  if base != code and result != UnlistedCode: result = "interpolated " & result

func traceIdText*(code: int; rev: TraceCodeRev): string =
  ## What the user is told of a trace's identification code, numbered in revision `rev`
  ## (a trace's `traceCodeRev`; `tcrCaller` reads as Rev 1): "vibrator baseplate (19)",
  ## "code 29 (optional use)", "code 50 (not in the standard)"; "" for 0, which every
  ## SEG-D and SEG-2 trace has too.
  if code == 0: result = ""
  else:
    let major = case rev
      of tcrRev0: 0
      of tcrCaller, tcrRev1: 1
      of tcrRev2: 2
    let meaning = traceIdMeaning(code, major)
    result = if meaning == UnlistedCode or meaning.endsWith(OptionalUse):
        "code " & $code & " (" & meaning & ")"
      else: meaning & " (" & $code & ")"
