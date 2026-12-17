## When the edits of a file cannot be changed yet, and the words that say so. A file just shown
## is checked against what is remembered of it first; its edit controls (kill, reverse, undo,
## redo, clear, own filter, time shift, aux mark, import, Treat as) are disabled meanwhile, and
## say why on hover. The refusal in core (`refusesEdits`) stays for a command that still arrives.

import ../core/state
from ../core/editwait as editWaitWords import editsWaitTip

const
  EditsCheckingMark* = "(edits being checked)"
    ## What a window's title carries while the file's edits wait.

export editsWaitTip

func editsAvailable*(st: AppState; path: string): bool =
  ## Whether the edits of open file `path` can be changed now: what every control that sends
  ## an edit asks, so that none is offered while the file is checked.
  not st.editsChecking(path) and st.gatherEditsWait(path).len == 0
