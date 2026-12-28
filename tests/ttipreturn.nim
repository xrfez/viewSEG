## `paneloutput.tip` returns nothing, so a proc that returns bool cannot take
## that call as its result.
##
## Seen to fail: with `tip` returning bool again, this file does not compile
## ("tip must not return bool").

from viewSEG/ui/imgui/paneloutput import tip

when compiles(block:
    let drawn: bool = tip("")):
  {.error: "tip must not return bool".}

proc main*() = discard

when isMainModule:
  main()
