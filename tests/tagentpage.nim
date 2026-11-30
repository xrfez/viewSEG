## The command table of docs/agent-control.md is the class table's: every kind
## with its class and whether the door offers it, and the sentence the `command`
## tool tells an agent about what is refused is built from the two refused sets,
## names no offered write and does not say that nothing writes a file.
## (`tools/agentpage.nim check` is what the first block runs.)
##
## Seen to fail: with the page's `sort` row edited by hand from "change" to "keep",
## "is not the class table's"; with "nothing that writes a file is offered" put
## back in front of `refusalSentence`'s text, the sentence block failed.

import std/[assertions, strutils]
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

  block the_sentence_is_built_from_the_sets:
    let s = refusalSentence()
    doAssert "nothing that writes a file" notin s
    doAssert $card(FileRefusal) & " kinds" in s
    doAssert " " & $card(PreferenceRefusal) & " that" in s
    for k in CommandKind:
      if offeredToday(k) and NeedOf[k] == nWrite:
        doAssert $k notin s, $k
    doAssert "nothing that writes a file" notin toolList()

when isMainModule:
  main()
