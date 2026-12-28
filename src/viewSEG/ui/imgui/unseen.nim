## The errors the user has not had in sight, for the status bar's line: how
## many there are and the newest one's words. An error is seen once Messages
## has drawn the newest one's line, or the user clicked the bar's line; time
## alone never makes it so. The log is read, not copied, and each entry once.
## It also keeps how far the bar's other fields reached when last drawn, so
## the error's line takes the room after them.

import ../../core/log
import messages

type
  Unseen* = object
    read: int            ## the log's serial up to which entries were counted
    count: int           ## the errors not seen
    newest: int          ## the serial of the newest of them
    text: string         ## its line, as Messages writes it
    fieldsWidth: float32 ## how far the bar's other fields reached when last drawn

func count*(u: Unseen): int {.inline.} =
  ## How many errors are not seen.
  u.count

func text*(u: Unseen): string {.inline.} =
  ## The newest error not seen, as Messages writes it; "" when all are seen.
  if u.count > 0: u.text else: ""

func fieldsWidth*(u: Unseen): float32 {.inline.} =
  ## How far the bar's other fields reached when last drawn. The error's
  ## line takes the room after it.
  u.fieldsWidth

proc `fieldsWidth=`*(u: var Unseen; width: float32) {.inline.} =
  ## Stores that reach for the next draw of the error's line.
  u.fieldsWidth = width

proc seeAll*(u: var Unseen) =
  ## The errors counted so far are seen.
  u.count = 0

proc catchUp*(u: var Unseen; log: MessageLog; drawn: int) =
  ## Counts the errors logged since the last call. `drawn` is the serial of the
  ## newest error Messages has in sight or has cleared, -1 for none: when it
  ## reaches the newest error, all are seen. Call it after Messages is drawn,
  ## so that an error it shows at once never reaches the bar.
  for e in log.since(u.read):
    if e.severity >= sevError:
      inc u.count
      u.newest = e.serial
      u.text = line(e)
  u.read = log.nextSerial
  if drawn >= u.newest: u.seeAll()
