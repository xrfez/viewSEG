## Speed of the JPEG decoder (`core/jpegread`): megapixels per second on pictures of about
## 4 megapixels, decoded to RGB (grey for the grey picture) with one reused decoder.
##
##   nim c -d:danger --path:src -r tools/jpegbench.nim [--runs:N] [--size:N] [--only:TEXT]
##
## It builds its pictures in memory (a sawtooth gradient with five bits of noise) and
## encodes them with the test encoder `tests/utils/jpegwrite`: baseline 4:4:4, 4:2:0 and
## grey, and a progressive 4:2:0 stream with successive approximation, and smoother 4:2:0 ones. Each measurement is
## the best of `--runs` (default 7) decodes and prints one line:
##
##   <name> <value> MP/s best-of-<N>
##
## The names are stable (`base444`, `base420`, `grey`, `prog420`; `smooth420` and
## `smoothprog420` are the same pictures with one bit of noise instead of five, a sparser
## stream). The build mode is
## printed first: compare runs of the same build only. Every decode must give `jsOk`.

import std/[monotimes, os, strutils, times]
import ../src/viewSEG/core/jpegread
import ../tests/utils/jpegwrite

const BuildMode = when defined(danger): "danger" elif defined(release): "release" else: "debug"

var rng = 0x2545F4914F6CDD1D'u64

proc noise(): int =
  rng = rng xor (rng shl 13)
  rng = rng xor (rng shr 7)
  rng = rng xor (rng shl 17)
  int(rng shr 59)

proc makePicture(size, spp, noiseBits: int): seq[byte] =
  result = newSeq[byte](size * size * spp)
  var at = 0
  for y in 0 ..< size:
    for x in 0 ..< size:
      for c in 0 ..< spp:
        result[at] = byte(((x + 2 * y) shr 4) + 40 * c + (noise() shr (5 - noiseBits)) and 255)
        inc at

proc measure(name: string; spec: JpegSpec; pic: seq[byte]; runs: int) =
  let file = encodeJpeg(spec, pic)
  let out0 = if spec.comps == 1: joGrey else: joRgb
  var dst = newSeq[byte](spec.width * spec.height * spec.comps)
  var dec: JpegDecoder
  let opts = JpegOptions(output: out0)
  var best = high(float)
  for run in 0 .. runs:
    let t0 = getMonoTime()
    let r = decodeJpeg(dec, file, dst, opts)
    let sec = float((getMonoTime() - t0).inNanoseconds) / 1e9
    doAssert r.status == jsOk, name & ": " & $r.status
    if run > 0:
      best = min(best, sec)
  echo name, " ", formatFloat(float(spec.width * spec.height) / 1e6 / best, ffDecimal, 1),
    " MP/s best-of-", runs, " (", file.len div 1024, " KiB)"

proc main() =
  var runs = 7
  var size = 2048
  var only = ""
  for i in 1 .. paramCount():
    let a = paramStr(i)
    if a.startsWith "--runs:": runs = parseInt a[7 .. ^1]
    elif a.startsWith "--size:": size = parseInt a[7 .. ^1]
    elif a.startsWith "--only:": only = a[7 .. ^1]
    else: quit "usage: jpegbench [--runs:N] [--size:N] [--only:TEXT]"
  echo "jpegbench: ", BuildMode, ", pictures ", size, " x ", size
  let rgb = makePicture(size, 3, 5)
  let grey = makePicture(size, 1, 5)
  let smooth = makePicture(size, 3, 1)
  let s444 = JpegSpec(width: size, height: size, comps: 3, h: [1, 1, 1], v: [1, 1, 1],
    quality: 85)
  var s420 = s444
  s420.h = [2, 1, 1]
  s420.v = [2, 1, 1]
  var prog = s420
  prog.script = skProgressive
  var g = s444
  g.comps = 1
  for (name, spec) in [("base444", s444), ("base420", s420), ("grey", g), ("prog420", prog),
      ("smooth420", s420), ("smoothprog420", prog)]:
    if only.len == 0 or name.contains only:
      let pic = if spec.comps == 1: grey elif name.startsWith "smooth": smooth else: rgb
      measure(name, spec, pic, runs)

main()
