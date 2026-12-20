## Without the extension override, long.p190 was unknown and receivers.s was SPS R.
## Without evidence, a binary or ordinary text file acquired a survey label.
## Without checking O letters under X names, receiver-domain files were labelled X.
## With .sps in the extension table, west.sps holding X records was labelled SPS S.

import std/[assertions, sequtils, strutils]
import viewSEG/core/[filejobs, filekinds]

func tell(name, head: string): FileKind =
  sniff(name, head.toOpenArrayByte(0, head.high))

proc main*() =
  let head = repeat("H" & repeat(' ', 79) & "\n", 60)
  let r = readFile("samples/land/land.r")
  let x = readFile("samples/land/land.x")
  let o = x.replace("\nX", "\nO")
  doAssert o != x
  for (name, kind) in [("long.p1", fkP1), ("long.SP1", fkP1), ("long.p190", fkP1),
      ("source.s", fkSpsSource), ("source.S01", fkSpsSource), ("receiver.r", fkSpsReceiver),
      ("receiver.r01", fkSpsReceiver), ("receiver.rps", fkSpsReceiver),
      ("relations.x", fkSpsRelation), ("relations.x01", fkSpsRelation),
      ("relations.xps", fkSpsRelation), ("relations.o", fkSpsReceiverRelation),
      ("relations.o01", fkSpsReceiverRelation), ("relations.ops", fkSpsReceiverRelation)]:
    doAssert tell(name, head) == kind, name & " lost its kind behind 4 KiB of headers"
  let mixed = x & r.splitLines.filterIt(not it.startsWith('H')).join("\n")
  for ext in ["sps", "src", "sou", "shot", "shp"]:
    # These endings name no kind: the content answers.
    doAssert tell("west." & ext, x) == fkSpsRelation, "west." & ext & " lost its SPS X label"
    doAssert tell("job_R." & ext, r) == fkSpsReceiver, "job_R." & ext & " lost its SPS R label"
    doAssert tell("mixed." & ext, mixed) == fkSps, "mixed." & ext & " lost its SPS label"
    doAssert tell("long." & ext, head) == fkUnknown, "long." & ext & " was named a kind"
  doAssert tell("receivers.s", r) == fkSpsSource, "receivers.s lost its SPS S label"
  doAssert tell("receivers", r) == fkSpsReceiver, "untold receivers lost their SPS R label"
  for name in ["long.dat", "long.ukooa"]:
    doAssert tell(name, head) == fkUnknown, name & " guessed a kind from generic headers"
  doAssert tell("script.r", "library(dplyr)\n") == fkUnknown, "an R script was called SPS"
  doAssert tell("script.r", "H = 1\nlibrary(dplyr)\n") == fkUnknown,
    "one H line made a script SPS"
  doAssert tell("binary.o", "\x00" & x) == fkUnknown, "binary bytes were called SPS O"
  doAssert tell("blank.p190", " \nC A comment\n") == fkUnknown, "blank cards were called P1"
  doAssert tell("receiver-only.x", o) == fkSpsReceiverRelation, "O letters acquired an X label"
  doAssert tell("receivers.s", o) == fkSpsSource, "an S name acquired an O label"
  doAssert tell("both.x", x & o) == fkSps, "mixed X and O were called a single relation kind"

when isMainModule:
  main()
