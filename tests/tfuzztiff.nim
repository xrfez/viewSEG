## A short deterministic pass of the fuzz harness over the TIFF reader (`tests/fuzz/ftiff.nim`):
## every seed file once, then seeded random mutations of them, and the world file and
## `.prj` parsers over mutated text. Nothing may crash or raise, a file that opens must
## answer every request, and no input may take over a second. Same seed, same inputs.
##
## Seen to fail: with `locate`'s block-count check in `tiffread` loosened by one
## (`index > blockTotal`), the probe's request for block `count` stopped the pass on an
## index defect.

import viewSEG/core/[tiffread, worldfile]
import utils/tiffprobe

const
  Seed = 20261129'u64
  Rounds = 3000
  Slow = 1.0

const ExponentOverflow = [
  "5e18446744073709551616\n0\n0\n-5\n0\n0\n",
  "1e30244442444424442440\n0\n0\n-1\n0\n0\n",
  "5e-18446744073709551615\n0\n0\n-5\n0\n0\n"]
  ## Found by the text target under the undefined-behaviour sanitizer: `parseFloat` of the
  ## standard library overflows its exponent (signed overflow in `strmantle`), so a number
  ## whose exponent has 19 digits or more reads as another (the first as 5.0, not infinity).
  ## `worldfile.parseNumber` refuses them (an exponent of more than 4 significant digits).

proc main*() =
  for text in ExponentOverflow:
    var bytes: seq[byte]
    for c in text: bytes.add byte(c)
    probeText(bytes)
    doAssert not parseWorldFile(text).ok, text
  let seeds = tiffSeeds()
  doAssert seeds.len >= 40
  for s in seeds:
    var tf = TiffFile()
    var why = TiffRefusal()
    doAssert openTiff(memorySource(s), "seed.tif", tf, why), why.text
    doAssert probeTiff(s) < Slow
  var m = initMutator(Seed)
  var worst = 0.0
  for r in 0 ..< Rounds:
    worst = max(worst, probeTiff(m.mutate(seeds[r mod seeds.len])))
  doAssert worst < Slow, "a mutated file took " & $worst & " s"
  let texts = textSeeds()
  var mt = initMutator(Seed + 1)
  for r in 0 ..< Rounds:
    probeText(mt.mutate(texts[r mod texts.len], 512))
  echo "tfuzztiff: ok"

when isMainModule:
  main()
