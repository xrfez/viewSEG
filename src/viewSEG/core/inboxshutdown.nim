## The final inbox drain used by application shutdown.

# The private drain arms release and swaps the buffer under the same lock.
from inbox {.all.} import Inbox, Msg, drain

proc drainForShutdown*(b: Inbox; dest: var seq[Msg]) {.inline.} =
  ## Drains the inbox and arms lock release for subsequent project-open replies.
  ## Repost drained open replies to release their locks through `post`.
  b.drain(dest, releaseProjectLocks = true)
