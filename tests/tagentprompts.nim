## The prompt catalogue lists unique names and retrieves the original Markdown bytes.
## Seen to fail with an empty embedded body and with the exact-name check removed.
## With the shot-log guide's `edit shot log cell` spelt `edit shot log cells`, "names a command
## the program lacks"; with `parts` "shotLog" spelt "shotlog" in its example, "names a state part
## the program lacks"; with its clear-only-when-asked sentence changed, "clears only when the
## user asks"; with the coordinate guide's "Do not clear the survey on your own" removed, "does not
## clear the survey on its own".
## With the receiver guide stopping when the filter is on while the check is computing,
## "the guide stops while the check is computing".
## Without the stored-marks wording, the picks part's description failed the catalogue check.

import std/[assertions, json, options, sets, strutils]
import viewSEG/core/command
import viewSEG/remote/[prompts, tools]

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
    "explain-map-filter", "import-shot-log", "choose-coordinate-systems"].toHashSet
  let firstBreaks = findPrompt("check-first-breaks").get
  doAssert firstBreaks.description ==
    "Check first-break picks against the model on the displayed record."
  doAssert firstBreaks.body == FirstBreakGuide, "prompt body differs from its Markdown"
  for part in StatePartList:
    if part.name == "picks":
      doAssert "stored marks" in part.about, "the picks part omits stored marks"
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

  # Every guide names only commands and state parts the program has.
  var kinds: HashSet[string]
  for kind in CommandKind: kinds.incl $kind
  var parts: HashSet[string]
  for part in StatePartList: parts.incl part.name
  for entry in promptItems():
    var inBlock = false
    var callText = ""
    for line in entry.body.splitLines:
      let bare = line.strip
      if bare == "```json": inBlock = true; callText = ""
      elif inBlock and bare == "```":
        inBlock = false
        let call = parseJson(callText)
        let args = call["arguments"]
        if call["name"].getStr == "command":
          doAssert args["kind"].getStr in kinds,
            entry.name & " names a command the program lacks: " & args["kind"].getStr
        if args.hasKey("parts"):
          for part in args["parts"]:
            doAssert part.getStr in parts,
              entry.name & " names a state part the program lacks: " & part.getStr
      elif inBlock: callText.add line & "\n"
    # In the two newer guides a backticked phrase of lower-case words is a command's name
    # (the older ones also quote map filters and other words in backticks).
    var at = 0
    while entry.name in ["import-shot-log", "choose-coordinate-systems"]:
      let open = entry.body.find('`', at)
      if open < 0: break
      let close = entry.body.find('`', open + 1)
      if close < 0: break
      at = close + 1
      let word = entry.body[open + 1 ..< close]
      if ' ' in word and word.allCharsInSet({'a'..'z', ' '}):
        doAssert word in kinds, entry.name & " names a command the program lacks: " & word

  let shot = findPrompt("import-shot-log").get
  doAssert "`logAnswer`" in shot.body and "`edit shot log cell`" in shot.body,
    "the shot-log guide gives the import's answer and the cell edit"
  doAssert "Never run `clear shot log` unless the user asks" in shot.body,
    "the shot-log guide clears only when the user asks"
  let coords = findPrompt("choose-coordinate-systems").get
  doAssert "Do not clear the survey on\n   your own" in coords.body,
    "the coordinate guide does not clear the survey on its own"

when isMainModule:
  main()
