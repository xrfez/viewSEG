## Words for Tools > Leap seconds. The sentences a change logs live in
## `core/leapfile`, which this imports so the window and the log say the
## same thing.

import ../core/leapfile
from ../core/leapdocs import AddHelp

export AddHelp, dateText, addedSentence, NotSaved, pathLine

const
  WindowTitle* = "Leap seconds###leap"
  Intro* = "GPS time runs ahead of UTC by a whole number of seconds that grows by one " &
    "at each leap second. Recordings stamped in GPS time are converted with this table."
  NotUndoable* = "Changes are saved at once. Edit > Undo does not undo them: use Remove " &
    "last or Reset."
