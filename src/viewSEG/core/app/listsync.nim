## The project's station moves and trace rules between its document and its records database
## (`records/liststore`), as `state` wires them:
##
## - While the database of a project opens, its lists are not read yet (`opening`): an edit of
##   them is refused then, because the whole-list write it makes would replace what the
##   database holds with what was shown before the read.
## - The open-read replaces the document's lists unless a write is owed (`takeStatus`): a
##   New-project carry's lists, written into the new database, are not replaced by its empty
##   read.
## - At the open, what was made before the project is said (`sayCarried`).

import ../log
import ../records/[storeprotocol, storethread]
import ../[stationmoves, tracerules]

type
  ListSync* = object
    ## The lists' standing with the records database open now.
    store: StoreId ## that database; `NoStore` when it is not a project's
    opening: bool  ## its open status has not come: its lists are not read yet
    pending: bool  ## a lists write is owed; the open-read must not replace it

const StillOpeningWords* = "the project is still opening: its station moves and trace " &
  "rules are being read"
  ## why an edit of the lists is refused while `opening`

func plural(n: int; word: string): string =
  $n & " " & word & (if n == 1: "" else: "s")

func opening*(s: ListSync): bool {.inline.} =
  ## Whether a project's records database is open and its lists are not read yet.
  s.opening

proc restart*(s: var ListSync; store: StoreId; project: bool) =
  ## `store` was opened: a project's (`project`) is read before its lists are edited. Nothing
  ## is owed to it.
  s = ListSync(store: if project: store else: NoStore, opening: project and store != NoStore)

proc takeStatus*(s: var ListSync; st: StoreStatus): bool =
  ## A status of the database: once it is past opening, the lists are read (or cannot be).
  ## True when its lists replace the document's: they were read, and no write is owed.
  if st.store != s.store or s.store == NoStore or st.state == ssOpening: return false
  s.opening = false
  st.hasLists and not s.pending

proc write*(s: var ListSync; th: StoreThread; moves: StationMoves; rules: TraceRules) =
  ## Hands both lists to the project's database, replacing what it holds. Nothing when the
  ## database open now is not a project's.
  if s.store == NoStore: return
  s.pending = true
  discard th.send(listsWriteRequest(s.store, moves, rules))

proc sayCarried*(log: var MessageLog; carriedMoves, carriedRules, droppedMoves,
    droppedRules: int; readOnly: bool) =
  ## At an open: the lists made before the project and kept in it (`carried...`, dropped when
  ## it is `readOnly`), and those made with no project open and dropped (`dropped...`).
  if carriedMoves > 0:
    log.add(sevInfo, "project", plural(carriedMoves, "station move") & " made before the " &
      "project " & (if carriedMoves == 1: "is" else: "are") & (if readOnly: " not kept in " &
      "it (it is read-only): they hold for this run only" else: " kept in it") & ".")
  for (n, what) in [(droppedMoves, "station move"), (droppedRules, "trace rule")]:
    if n > 0:
      log.add(sevWarning, "project", plural(n, what) & " made with no project open " &
        (if n == 1: "is" else: "are") & " dropped: the project's own hold.")
  if carriedRules > 0:
    log.add(sevInfo, "project", plural(carriedRules, "trace rule") & " made before " &
      "the project " & (if carriedRules == 1: "is" else: "are") &
      (if readOnly: " not kept in it (it is read-only) and " & (if carriedRules == 1:
        "is" else: "are") & " dropped" else: " kept in it") & ".")
