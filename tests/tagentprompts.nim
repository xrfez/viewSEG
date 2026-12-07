## The prompt catalogue lists unique names and retrieves the original Markdown bytes.
## Seen to fail with an empty embedded body and with the exact-name check removed.

import std/[options, sets]
import viewSEG/remote/prompts

const FirstBreakGuide = staticRead("../docs/user/prompts/check-first-breaks.md")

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

when isMainModule:
  main()
