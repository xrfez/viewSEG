## The command table of docs/agent-control.md is the class table's: every kind
## with its class and whether the door offers it, and the sentence the `command`
## tool tells an agent about what is refused is built from the class table,
## names no offered write and does not say that nothing writes a file.
## (`tools/agentpage.nim check` is what the first block runs.)
## The page's table of `state` parts is the program's part list, and every part has
## one sentence and names only arguments the `state` tool takes.
## The page's guide index is the prompt catalogue's, the catalogue's names are unique
## and match the Markdown files of docs/user/prompts one to one, and every fenced
## example of every guide is a tool call the tool list accepts: a known tool, known
## arguments of the right type, and for `command` only the fields its kind takes.
##
## Seen to fail: with the page's `sort` row edited by hand from "change" to "keep",
## "is not the class table's"; with "nothing that writes a file is offered" put
## back in front of `refusalSentence`'s text, the sentence block failed.
## With the old combined refusal sentence, the write approval check failed. With the write-class
## kinds left out of `refusalSentence` (its `writes` list not joined in), the same block failed
## on their names.
## Including every class in the always-refused list fails the exact list check.
## With a description changed in the page's guide index, "is not the prompt catalogue's";
## with "parts" spelt "part" in a guide's example, "no argument \"part\"".
## With the receiver guide stopping when the filter is on while the check is computing,
## "the guide stops while the check is computing".
## With a part "stray" added to `StatePartList` and the page not rewritten, "state parts
## are not the program's". With `partProblems` left out of `checkPage`, "a stale part
## table passed the check"; with its marker test removed, "a page without parts passed";
## with its comparison removed, "a part missing from the page passed". With "map"'s
## sentence emptied, "map has no sentence"; with its argument spelt "limt", "map: no
## argument limt".

import std/[assertions, json, os, sequtils, sets, strutils, tables]
import viewSEG/core/[agentlevel, state]
import viewSEG/remote/[prompts, schema, tools]
import ../tools/agentpage

func schemaProblems(v, s: JsonNode; at: string): seq[string] =
  ## Where `v` does not fit JSON schema `s`. An object with `properties` takes no other
  ## key. A keyword this does not read is a problem, so nothing passes unchecked.
  for key, rule in s.pairs:
    case key
    of "description", "properties", "additionalProperties": discard
    of "type":
      let fits = case rule.getStr
        of "object": v.kind == JObject
        of "array": v.kind == JArray
        of "string": v.kind == JString
        of "integer": v.kind == JInt
        of "number": v.kind in {JInt, JFloat}
        of "boolean": v.kind == JBool
        else: false
      if not fits: return @[at & " is not of type " & rule.getStr]
    of "enum":
      if v notin rule.elems: result.add at & " is none of the names offered: " & $v
    of "minimum":
      if v.kind in {JInt, JFloat} and v.getFloat < rule.getFloat: result.add at & " is too small"
    of "maximum":
      if v.kind in {JInt, JFloat} and v.getFloat > rule.getFloat: result.add at & " is too large"
    of "minItems":
      if v.kind == JArray and v.len < rule.getInt: result.add at & " has too few items"
    of "maxItems":
      if v.kind == JArray and v.len > rule.getInt: result.add at & " has too many items"
    of "uniqueItems":
      if rule.getBool and v.kind == JArray and v.elems.mapIt($it).toHashSet.len < v.len:
        result.add at & " has an item twice"
    of "items":
      if v.kind == JArray:
        for item in v: result.add schemaProblems(item, rule, at & "[]")
    of "required":
      for name in rule:
        if v.kind == JObject and not v.hasKey(name.getStr):
          result.add at & " lacks \"" & name.getStr & "\""
    of "anyOf":
      if not rule.elems.anyIt(schemaProblems(v, it, at).len == 0):
        result.add at & " fits none of the forms offered"
    else: result.add at & ": the check does not read \"" & key & "\""
  if v.kind == JObject and s.hasKey("properties"):
    for name, value in v.pairs:
      if s["properties"].hasKey(name):
        result.add schemaProblems(value, s["properties"][name], at & "." & name)
      else: result.add at & ": no argument \"" & name & "\""

proc callProblems(call: JsonNode): seq[string] =
  ## Why `call` (`name`, `arguments`) is not a call of one of the tools.
  if call.kind != JObject or toSeq(call.keys).toHashSet != ["name", "arguments"].toHashSet:
    return @["a call is an object of \"name\" and \"arguments\""]
  let list = parseJson(toolList())["tools"].elems.filterIt(it["name"] == call["name"])
  if list.len == 0: return @["no tool " & $call["name"]]
  let arguments = call["arguments"]
  result = schemaProblems(arguments, list[0]["inputSchema"], list[0]["name"].getStr)
  if result.len == 0 and call["name"].getStr == "command":
    var kind: CommandKind
    let why = kindOf(arguments, kind)
    if why.len > 0: return @[why]
    for name in arguments.keys:
      if name != "kind" and name notin takes(kind):
        result.add "\"" & $kind & "\" does not take \"" & name & "\""

proc exampleProblems(guide: string): seq[string] =
  ## Why the fenced blocks of `guide` are not all JSON tool calls.
  var open = false
  var text = ""
  for line in guide.splitLines:
    let bare = line.strip
    if not open and bare.startsWith("```"):
      if bare != "```json": result.add "a block that is not ```json: " & bare
      open = true
      text = ""
    elif open and bare == "```":
      open = false
      try: result.add callProblems(parseJson(text))
      except JsonParsingError: result.add "a block that is not JSON: " & text
    elif open: text.add line & "\n"
  if open: result.add "a block is not closed"

func catalogueProblems(guides: openArray[Prompt]; files: Table[string, string]): seq[string] =
  ## Why `guides` and the Markdown `files` (name without ".md", text) are not one to one.
  var names: HashSet[string]
  for guide in guides:
    if names.containsOrIncl(guide.name): result.add "two guides named " & guide.name
    if guide.name notin files: result.add "no Markdown file for " & guide.name
    elif files[guide.name] != guide.body:
      result.add guide.name & ".md is not the guide's text"
  for name in files.keys:
    if name notin names: result.add name & ".md is no guide's"

proc main*() =

  block page_is_the_class_table:
    doAssert checkPage().len == 0, $checkPage()

  block a_changed_row_is_found:
    let table = commandTable()
    doAssert "| `" & $ckSort & "` | change | yes |" in table
    let edited = table.replace("| `" & $ckSort & "` | change |", "| `" & $ckSort & "` | keep |")
    doAssert edited != table
    let page = BeginMark & "\n\n" & edited & "\n" & EndMark & "\n"
    doAssert withTable(page, table) != page
    doAssert withTable("no markers", table).len == 0

  block a_changed_index_description_is_found:
    let page = readFile(pagePath())
    let guide = toSeq(promptItems())[0]
    let edited = page.replace("| " & guide.description & " |", "| Something else. |")
    doAssert edited != page
    doAssert indexProblems(edited).len == 1, "a changed index description passed"
    doAssert tableProblems(edited).len == 0
    doAssert indexProblems("no markers").len == 1, "a page without an index passed"

  block a_part_the_page_lacks_is_found:
    let page = readFile(pagePath())
    let more = @StatePartList & StatePart(name: "stray", about: "A part of no page.")
    doAssert partProblems(page, more).len == 1, "a part missing from the page passed"
    doAssert partProblems("no markers") ==
      @["docs/agent-control.md lacks its state-parts marker lines"], "a page without parts passed"
    let row = "| `" & StatePartList[0].name & "` |"
    let edited = page.replace(row, "| `renamed` |")
    doAssert edited != page
    doAssert checkProblems(edited).len == 1, "a stale part table passed the check"

  block every_part_is_described:
    let taken = parseJson(toolList())["tools"][1]["inputSchema"]["properties"]
    for p in StatePartList:
      doAssert p.about.endsWith("."), p.name & " has no sentence"
      for a in p.args: doAssert taken.hasKey(a), p.name & ": no argument " & a

  block one_markdown_file_per_guide:
    var files: Table[string, string]
    for path in walkFiles(pagePath().parentDir / "user" / "prompts" / "*.md"):
      files[path.splitFile.name] = readFile(path)
    let guides = toSeq(promptItems())
    doAssert catalogueProblems(guides, files).len == 0, $catalogueProblems(guides, files)
    doAssert catalogueProblems(guides & guides[0], files).len == 1, "a name twice passed"
    var more = files
    more["stray"] = "# Stray"
    doAssert catalogueProblems(guides, more).len == 1, "a file of no guide passed"
    var edited = files
    edited[guides[0].name].add "more"
    doAssert catalogueProblems(guides, edited).len == 1, "a changed file passed"
    edited.del guides[0].name
    doAssert catalogueProblems(guides, edited).len == 1, "a guide without a file passed"

  block the_receiver_guide_waits_while_computing:
    let body = findPrompt("check-receiver-positions").get.body
    doAssert "Whenever that entry's `state` is `computing`, call `wait`" in body,
      "the guide stops while the check is computing"
    doAssert "including when you did not turn the filter on" in body,
      "the guide waits only after turning the filter on"
    doAssert "Stop only when the check cannot run" in body,
      "the guide does not stop only when the check cannot run"
    doAssert "If the filter is on, stop" notin body, "the guide stops while the check is computing"

  block every_example_is_a_tool_call:
    for guide in promptItems():
      doAssert "```json" in guide.body, guide.name & " has no example"
      let problems = exampleProblems(guide.body)
      doAssert problems.len == 0, guide.name & ": " & $problems

  block a_wrong_example_is_found:
    proc fenced(call: string): string = "   ```json\n   " & call & "\n   ```\n"
    doAssert exampleProblems(fenced("""{"name":"state","arguments":{"parts":["map"]}}""")).len == 0
    for (call, said) in [
        ("""{"name":"state","arguments":{"part":["map"]}}""", "no argument \"part\""),
        ("""{"name":"stat","arguments":{}}""", "no tool"),
        ("""{"name":"state","argument":{}}""", "a call is an object"),
        ("""{"name":"state","arguments":{"parts":["mapp"]}}""", "none of the names"),
        ("""{"name":"state","arguments":{"rows":"20"}}""", "not of type integer"),
        ("""{"name":"state","arguments":{"rows":0}}""", "too small"),
        ("""{"name":"state","arguments":{"rows":100000}}""", "too large"),
        ("""{"name":"screenshot","arguments":{"strip":{"traces":[1]}}}""", "too few"),
        ("""{"name":"screenshot","arguments":{"strip":{"traces":[1,2,3]}}}""", "too many"),
        ("""{"name":"screenshot","arguments":{"window":"plots"}}""", "none of the forms"),
        ("""{"name":"command","arguments":{"kind":"map filters","mapFilters":["noisy","noisy"]}}""",
          "an item twice"),
        ("""{"name":"command","arguments":{}}""", "lacks \"kind\""),
        ("""{"name":"command","arguments":{"kind":"map filter"}}""", "none of the names"),
        ("""{"name":"command","arguments":{"kind":"display","display":{"firstBreak":true}}}""",
          "no argument \"firstBreak\""),
        ("""{"name":"command","arguments":{"kind":"map filters","panel":1}}""",
          "does not take \"panel\""),
        ("""{"name":}""", "not JSON")]:
      let problems = exampleProblems(fenced(call))
      doAssert problems.anyIt(said in it), call & " gave " & $problems
    doAssert exampleProblems("```\n{}\n```\n").anyIt("not ```json" in it)
    doAssert exampleProblems("```json\n{}\n").anyIt("not closed" in it)
    doAssert schemaProblems(%"a", %*{"pattern": "b"}, "x") ==
      @["x: the check does not read \"pattern\""]

  block every_kind_has_a_row:
    var rows = 0
    for line in commandTable().splitLines:
      if line.startsWith("| `"): inc rows
    doAssert rows == ord(high(CommandKind)) + 1
    for k in FileRefusal + PreferenceRefusal:
      doAssert not offeredToday(k), $k

  block the_command_description_separates_write_and_never:
    let description = parseJson(toolList())["tools"][0]["description"].getStr
    let writes = "The " & $classCount(nWrite) & " write-class kinds omitted from this schema " &
      "(export settings, export layout, export messages, new project, slice by shot log, export SPS) " &
      "need write and the user's approval in Messages. A run grant covers the same kind of " &
      "write into the same folder."
    const refused = "The kinds refused at every level are settings, import settings, reset settings, " &
      "remember place, window layout, save layout, load layout, import layout, export edits, " &
      "import edits, " &
      "forget files, remove old records, edit survey reading, trace rules action, " &
      "hand pick, answer shot import, " &
      "add leap second, remove leap second, reload leap " &
      "seconds, reset leap seconds, agent level."
    doAssert writes in description, "the command description should explain write approval"
    doAssert description.endsWith(refused), "the command description should list only never kinds"
    doAssert "nothing that writes a file" notin description

when isMainModule:
  main()
