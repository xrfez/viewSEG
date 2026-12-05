## The command table of docs/agent-control.md is the class table's: every kind
## with its class and whether the door offers it, and the sentence the `command`
## tool tells an agent about what is refused is built from the class table,
## names no offered write and does not say that nothing writes a file.
## (`tools/agentpage.nim check` is what the first block runs.)
##
## Seen to fail: with the page's `sort` row edited by hand from "change" to "keep",
## "is not the class table's"; with "nothing that writes a file is offered" put
## back in front of `refusalSentence`'s text, the sentence block failed.
## With the old combined refusal sentence, the write approval check failed.
## Including every class in the always-refused list fails the exact list check.

import std/[assertions, json, strutils]
import viewSEG/core/[agentlevel, state]
import viewSEG/remote/tools
import ../tools/agentpage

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
      "need write and the user's approval in Messages. A run grant covers the same kind of " &
      "write into the same folder."
    const refused = "The kinds refused at every level are settings, import settings, reset settings, " &
      "remember place, window layout, save layout, load layout, import layout, import edits, " &
      "forget files, add leap second, remove leap second, reload leap seconds, reset leap " &
      "seconds, agent level."
    doAssert writes in description, "the command description should explain write approval"
    doAssert description.endsWith(refused), "the command description should list only never kinds"
    doAssert "nothing that writes a file" notin description

when isMainModule:
  main()
