## libFuzzer target for the TIFF picture reader: the input is a whole TIFF file.
##
## Build and run, from the repository root (`$W` is a working folder outside the tree):
##
##   nim c --path:src --cc:clang --panics:on -d:noSignalHandler -d:useMalloc --noMain:on -g \
##     --passC:"-fsanitize=fuzzer,address,undefined" \
##     --passL:"-fsanitize=fuzzer,address,undefined" -o:$W/ftiff tests/fuzz/ftiff.nim
##   nim c --path:src -d:fuzzSeeds -o:$W/mkseeds tests/fuzz/ftiff.nim && $W/mkseeds $W/corpus
##   $W/ftiff -max_len=16384 -timeout=5 -rss_limit_mb=2048 -max_total_time=120 $W/corpus
##
## `-d:fuzzSeeds` builds a program that writes the seed corpus into the folder named by
## its first argument and quits. `-d:fuzzStandalone` replays files without libFuzzer.
## `-d:fuzzText` builds the target (or the seeds) for the world file and `.prj` parsers.
## `tests/tfuzztiff.nim` runs the same body deterministically in the ordinary suite.

import std/os
import ../utils/tiffprobe

proc report(what: string; seconds: float64) =
  if seconds > 1.0:
    try:
      stderr.write what & ": SLOW INPUT, " & $seconds & " s\n"
    except IOError:
      discard

when defined(fuzzSeeds):
  let dir = paramStr(1)
  createDir dir
  var i = 0
  for s in (when defined(fuzzText): textSeeds() else: tiffSeeds()):
    var f = open(dir / "seed" & $i, fmWrite)
    discard f.writeBytes(s, 0, s.len)
    f.close()
    inc i
  echo "wrote ", i, " seeds to ", dir
else:
  proc initialize(): cint {.cdecl, exportc: "LLVMFuzzerInitialize".} =
    {.emit: "N_CDECL(void, NimMain)(void); NimMain();".}

  proc testOneInput(data: ptr UncheckedArray[byte]; len: int): cint {.
      cdecl, exportc: "LLVMFuzzerTestOneInput", raises: [].} =
    result = 0
    var input = newSeq[byte](len)
    if len > 0: copyMem(addr input[0], data, len)
    when defined(fuzzText):
      probeText(input)
    else:
      report("tiff", probeTiff(input))

  when defined(fuzzStandalone):
    stderr.write "StandaloneFuzzTarget: running " & $paramCount() & " inputs\n"
    for i in 1 .. paramCount():
      var buf = readFile(paramStr(i))
      discard testOneInput(cast[ptr UncheckedArray[byte]](cstring(buf)), buf.len)
