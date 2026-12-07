## The prompt catalogue lists unique names and retrieves the original Markdown bytes.
## Seen to fail with an empty embedded body and with the exact-name check removed.
## With the receiver guide stopping when the filter is on while the check is computing,
## "the guide stops while the check is computing".

import std/[options, sets, strutils]
import viewSEG/remote/prompts

const FirstBreakGuide = staticRead("../docs/user/prompts/check-first-breaks.md")
const ReceiverGuide = staticRead("../docs/user/prompts/check-receiver-positions.md")

proc main*() =
  var names: HashSet[string]
  for entry in promptItems():
    doAssert entry.name notin names, "duplicate prompt name: " & entry.name
    names.incl entry.name
    let found = findPrompt(entry.name)
    doAssert found.isSome, "listed prompt is missing: " & entry.name
    doAssert found.get == entry
  doAssert names == ["check-first-breaks", "check-receiver-positions",
    "explain-map-filter"].toHashSet
  let firstBreaks = findPrompt("check-first-breaks").get
  doAssert firstBreaks.description ==
    "Check first-break picks against the model on the displayed record."
  doAssert firstBreaks.body == FirstBreakGuide, "prompt body differs from its Markdown"
  doAssert findPrompt("CHECK-FIRST-BREAKS").isNone, "lookup must reject a nonmatching name"
  let receiver = findPrompt("check-receiver-positions").get
  doAssert receiver.body == ReceiverGuide, "prompt body differs from its Markdown"
  doAssert "Whenever that entry's `state` is `computing`, call `wait`" in receiver.body,
    "the guide stops while the check is computing"
  doAssert "including when you did not turn the filter on" in receiver.body,
    "the guide waits only after turning the filter on"
  doAssert "Stop only when the check cannot run" in receiver.body,
    "the guide does not stop only when the check cannot run"
  doAssert "If the filter is on, stop" notin receiver.body,
    "the guide stops while the check is computing"

when isMainModule:
  main()
