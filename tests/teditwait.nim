## When a file's edits cannot be changed yet (`view/editwait`): a file just shown is checked
## against what is remembered of it, and until that ends `editsAvailable` says no and
## `editsWaitTip` says why, in the words of the check (`checkingWords`); a file not open, and the
## file once the check ended, have edits available and no tip. The check is held in its first
## phase by the job hook (`utils/steps`), so it runs for as long as the test wants.
##
## Seen to fail: with `editsAvailable` always true, "the edits are available while the file is
## checked".

import std/[os, strutils]
import viewSEG/core/state
import viewSEG/view/editwait
import utils/[fixtures, records, steps, waiting]

const Phase = "reading its first and last bytes"

proc main*() =
  installSteps()
  withFixtures fx:
    let path = fx.surveySegy()
    var st = initAppState()
    st.rememberFilesIn(fx.dir / "config")
    block notOpen:
      doAssert st.editsAvailable(path), "a file not open has no edits waiting"
      doAssert st.editsWaitTip(path).len == 0
    block checking:
      holdStep(Phase)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert waitUntil((discard st.drainInbox(); inStep(Phase).len == 1)), "check not held"
      doAssert not st.editsAvailable(path), "the edits are available while the file is checked"
      let tip = st.editsWaitTip(path)
      doAssert tip.len > 0, "no tip while the file is checked"
      doAssert path.extractFilename & " is being checked" in tip, tip
      doAssert "Its edits can be changed when that is done." in tip, tip
      releaseStep(Phase)
      doAssert st.settle(st.decided(path) and not st.remembering(path).looking),
        "the check did not end"
    block checked:
      doAssert st.editsAvailable(path), "the edits wait after the check"
      doAssert st.editsWaitTip(path).len == 0, st.editsWaitTip(path)
    st.shutdown()
  echo "teditwait: ok"

when isMainModule:
  main()
