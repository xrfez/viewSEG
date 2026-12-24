## A trace's identification code in words: "vibrator baseplate (19)" for a standard
## code, "code 29 (optional use)" for one its revision leaves to the user, "code 50 (not in
## the standard)" for one it does not list, nothing when it is not set.
## Shown in the readout (the trace identification field, and the note after the
## readout for a trace that is not seismic data) and in the Headers window's Trace
## tab, on a synthetic file with the vibrator codes and one with codes outside the
## standard.
##
## The Trace tab puts the number first in its value column.
##
## Seen to fail: with the optional-use range of Rev 0 emptied, "Rev 0 code 9: code 9 (not in
## the standard)"; with Rev 1's emptied, "Rev 1 code 23: code 23 (not in the standard)"; with
## the readout or the display header reading every code as Rev 1's, a Rev 2 code 29 read
## "code 29 (optional use)".

import parseSEG
import viewSEG/core/[headers, panels, pick, readout, tiles, traceids, zoom]
import viewSEG/view/displayheader
import utils/[fixtures, vibfiles]

func pickOf(code: int16; status: TraceStatus; rev = tcrRev1): Pick =
  result = noPick()
  result.inside = true
  result.found = true
  result.keys.traceCode = code
  result.keys.traceCodeRev = rev
  result.keys.status = status

proc main*() =
  block names:
    for (rev, name, code, want) in [
        (tcrRev0, "Rev 0", 1, "seismic data (1)"),
        (tcrRev0, "Rev 0", 8, "water break (8)"),
        (tcrRev0, "Rev 0", 9, "code 9 (optional use)"),
        (tcrRev0, "Rev 0", 19, "code 19 (optional use)"),
        (tcrRev0, "Rev 0", 32767, "code 32767 (optional use)"),
        (tcrRev0, "Rev 0", -1, "code -1 (not in the standard)"),
        (tcrRev1, "Rev 1", -1, "other (-1)"),
        (tcrRev1, "Rev 1", 1, "seismic data (1)"),
        (tcrRev1, "Rev 1", 18, "vibrator reaction mass (18)"),
        (tcrRev1, "Rev 1", 19, "vibrator baseplate (19)"),
        (tcrRev1, "Rev 1", 20, "vibrator estimated ground force (20)"),
        (tcrRev1, "Rev 1", 21, "vibrator reference (21)"),
        (tcrRev1, "Rev 1", 22, "time-velocity pairs (22)"),
        (tcrRev1, "Rev 1", 23, "code 23 (optional use)"),
        (tcrRev1, "Rev 1", 16396, "code 16396 (optional use)"),
        (tcrRev1, "Rev 1", -2, "code -2 (not in the standard)"),
        (tcrRev2, "Rev 2", 23, "time-depth pairs (23)"),
        (tcrRev2, "Rev 2", 29, "electric field, in-line (29)"),
        (tcrRev2, "Rev 2", 41, "rotational sensor, yaw (41)"),
        (tcrRev2, "Rev 2", 42, "code 42 (not in the standard)"),
        (tcrRev2, "Rev 2", 255, "code 255 (not in the standard)"),
        (tcrRev2, "Rev 2", 256, "code 256 (optional use)"),
        (tcrRev2, "Rev 2", 16383, "code 16383 (optional use)"),
        (tcrRev2, "Rev 2", 16396,
          "interpolated multicomponent seismic sensor, vertical (16396)"),
        (tcrRev2, "Rev 2", 16426, "code 16426 (not in the standard)"),
        (tcrRev2, "Rev 2", 16684, "code 16684 (interpolated optional use)")]:
      doAssert traceIdText(code, rev) == want, name & " code " & $code & ": " &
        traceIdText(code, rev)
      doAssert traceIdText(0, rev) == ""
    doAssert VibReferenceCode == 21 and VibBaseplateCode == 19 and VibReactionMassCode == 18
    doAssert VibGroundForceCode == 20

  block readoutField:
    doAssert pickOf(19, tsAuxiliary).text(rfTraceId) == "vibrator baseplate (19)"
    doAssert pickOf(29, tsUnknown).text(rfTraceId) == "code 29 (optional use)"
    let rev2 = pickOf(29, tsLive, tcrRev2).text(rfTraceId)
    doAssert rev2 == "electric field, in-line (29)", rev2
    doAssert pickOf(100, tsUnknown, tcrRev2).text(rfTraceId) == "code 100 (not in the standard)"
    doAssert pickOf(0, tsLive).text(rfTraceId) == ""
    doAssert caption(rfTraceId) == "id"

  block readoutNote:
    # a trace that is not seismic data says what it is beside the readout; a seismic one
    # and a dead one do not
    doAssert pickOf(19, tsAuxiliary).editNote == "vibrator baseplate (19)"
    doAssert pickOf(29, tsUnknown).editNote == "code 29 (optional use)"
    let rev2 = pickOf(23, tsAuxiliary, tcrRev2).editNote
    doAssert rev2 == "time-depth pairs (23)", rev2
    doAssert pickOf(1, tsLive).editNote == ""
    doAssert pickOf(2, tsDead).editNote == "dead"
    doAssert pickOf(0, tsUnknown).editNote == ""

  block displayHeader:
    let rev1 = headerLabel(hfTraceId, 29, "", tcrRev1)
    doAssert rev1 == "code 29 (optional use)", rev1
    let rev2 = headerLabel(hfTraceId, 29, "", tcrRev2)
    doAssert rev2 == "electric field, in-line (29)", rev2
    # a tile's rows, each in the numbering of its own file
    let tile = Tile(fields: @[HeaderRef(field: hfTraceId)], header: @[@[29.0, 29.0]],
      keys: @[pickOf(29, tsUnknown, tcrRev0).keys, pickOf(29, tsLive, tcrRev2).keys])
    doAssert headerLabel(tile, 0, 0) == "code 29 (optional use)", headerLabel(tile, 0, 0)
    doAssert headerLabel(tile, 0, 1) == "electric field, in-line (29)", headerLabel(tile, 0, 1)

  block traceTab:
    withFixtures fx:
      var f = openSeismic(fx.vibThirteenSegy(), keys = true)
      try:
        proc code(trace: int): string =
          for r in traceRows(f, trace):
            if r.field == "traceIdCode": return r.value
        doAssert code(1) == "19 (vibrator baseplate)", code(1)
        doAssert code(4) == "29 (optional use)", code(4)
        doAssert code(11) == "1 (seismic data)", code(11)
      finally:
        f.close()
  echo "ttraceids: ok"

when isMainModule:
  main()
