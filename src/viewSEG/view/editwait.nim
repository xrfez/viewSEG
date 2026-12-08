## When the edits of a file cannot be changed yet, and the words that say so. A file just shown
## is checked against what is remembered of it first; its edit controls (kill, reverse, undo,
## redo, clear, own filter, time shift, aux mark, import, Treat as) are disabled meanwhile, and
## say why on hover. The refusal in core (`refusesEdits`) stays for a command that still arrives.

import ../core/state

const
  EditsCheckingMark* = "(edits being checked)"
    ## What a window's title carries while the file's edits wait.

proc editsWaitTip*(st: AppState; path: string): string =
  ## Why the edits of open file `path` cannot be changed now, for a disabled control's tooltip;
  ## "" when they can (no check is running, or the file is not open).
  var words = st.checkingWords(path)
  if words.len == 0: words = st.gatherEditsWait(path) # (a receiver gather: its files')
  if words.len > 0: words & ". Its edits can be changed when that is done." else: ""

func editsAvailable*(st: AppState; path: string): bool =
  ## Whether the edits of open file `path` can be changed now: what every control that sends
  ## an edit asks, so that none is offered while the file is checked.
  not st.editsChecking(path) and st.gatherEditsWait(path).len == 0
