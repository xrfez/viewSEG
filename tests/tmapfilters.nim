## Record filters on an empty map have a stable "not checked" result.
## Seen to fail: with the no-record result omitted, an enabled filter looked off.

import viewSEG/core/[mapkinds, state]

proc main*() =
  var st = initAppState()
  var settings = st.settings
  settings.map.filters = {mfNoisy, mfKilled}
  st.apply Command(kind: ckSettings, settings: settings)
  let hits = st.filterHits
  for f in [mfNoisy, mfKilled]:
    doAssert hits[f].state == fsNotChecked, $f & " should be not checked"
    doAssert hits[f].note == "no record is shown", $f & " should explain why"

when isMainModule:
  main()
