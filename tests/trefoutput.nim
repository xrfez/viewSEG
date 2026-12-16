## The name buffers of the References and Output windows (`setBuf` in refoutput and in
## outputparts): at most 159 bytes, cut before a character that would not fit whole.
##
## Seen to fail: with `cutAtRune` returning `min(text.len, most)` (no step back), a text of
## "é" after 158 bytes was cut inside the character and the buffer held an invalid byte.

import std/[assertions, strutils, unicode]
import viewSEG/ui/imgui/[outputparts, refoutput]

proc main*() =
  let text = repeat('a', 158) & "é" & "tail"
  block stringBuffer:
    var buf = ""
    refoutput.setBuf(buf, text)
    let got = bufText(buf)
    doAssert got == repeat('a', 158), $got.len
    doAssert validateUtf8(got) < 0
  block arrayBuffer:
    var buf = newSeq[char](160)
    outputparts.setBuf(buf.toOpenArray(0, 159), text)
    let got = outputparts.bufText(buf)
    doAssert got == repeat('a', 158), $got.len
  block fitsWhole:
    var buf = ""
    refoutput.setBuf(buf, repeat('a', 157) & "é")
    doAssert bufText(buf) == repeat('a', 157) & "é"
  block shortText:
    var buf = ""
    refoutput.setBuf(buf, "ab")
    doAssert bufText(buf) == "ab"

  echo "trefoutput: ok"

when isMainModule:
  main()
