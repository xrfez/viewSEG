## Names an importer of the program state can declare of the project lifecycle.

import std/assertions
import viewSEG/core/state

proc stateLifecycleHidden*(): bool =
  ## The lifecycle module is not named through the state.
  not declared(lifecycle)

proc stateLifecycleKept*(): bool =
  ## The state an importer already named is still named.
  declared(AppState)

proc stateDecisionsHidden*(): bool =
  ## The lifecycle's decisions are core's own: not passed on.
  not declared(commandDisposition) and not declared(CommandDisposition) and
    not declared(closeDisposition) and not declared(CloseDisposition) and
    not declared(cmApply) and not declared(ccHere) and not declared(leaves)

proc stateShutdownDrainHidden*(): bool =
  ## The drain that arms shutdown's release of project locks is core's own; the
  ## frame's drain is still named.
  not declared(drainForShutdown) and declared(drainInto)

proc checkQualifiedDrains*() =
  ## Checks the drains through both module qualifiers exposed by `core/state`.
  var box: Inbox
  var messages: seq[Msg] = @[]
  const
    inboxCanArm = compiles(inbox.drainForShutdown(box, messages))
    stateInboxCanArm = compiles(state.inbox.drainForShutdown(box, messages))
  doAssert not (inboxCanArm or stateInboxCanArm),
    "shutdown drain visible through inbox " & $inboxCanArm &
    ", through state.inbox " & $stateInboxCanArm
  doAssert compiles(inbox.drainInto(box, messages)), "inbox's frame drain is gone"
  doAssert compiles(state.inbox.drainInto(box, messages)), "state.inbox's frame drain is gone"
