## The disabled edit controls' reason, shared by the windows and the Files option rows.

import state

proc editsWaitTip*(state: AppState; path: string): string =
  ## Why the edits of open file `path` cannot be changed now, for a disabled control's tooltip;
  ## "" when they can (no check is running, or the file is not open).
  var words = state.checkingWords(path)
  if words.len == 0: words = state.gatherEditsWait(path) # (a receiver gather: its files')
  if words.len > 0: words & ". Its edits can be changed when that is done." else: ""
