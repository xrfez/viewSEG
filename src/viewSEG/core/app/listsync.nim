## The project's station moves and trace rules between its document and its records database
## (`records/liststore`), as `state` wires them:
##
## - While the database of a project opens, its lists are not read yet (`opening`): an edit of
##   them is refused then, because the whole-list write it makes would replace what the
##   database holds with what was shown before the read.
## - The open-read replaces the document's lists unless a write is owed (`takeStatus`): a
##   New-project carry's lists, written into the new database, are not replaced by its empty
##   read.
## - A write's answer (`written`): a failed one (a full disk, a locked or unavailable
##   database) is said in Messages, "the station moves were not kept: <why>", and stays
##   readable (`unkept`) until a later write is kept. The edit stays in effect for the run.
## - At the open, what an older project file held and the database did not take, and what
##   was made before the project, is said (`sayCarried`).

import ../log
import ../records/[storeprotocol, storethread]
import ../[stationmoves, tracerules]

type
  ListPart* = enum
    ## One of the two lists a write carries.
    lpMoves = "station moves"
    lpRules = "trace rules"

  ListSync* = object
    ## The lists' standing with the records database open now.
    store: StoreId      ## that database; `NoStore` when it is not a project's
    opening: bool       ## its open status has not come: its lists are not read yet
    pending: bool       ## a lists write is owed; the open-read must not replace it
    owed: set[ListPart] ## the lists changed since a write was last kept
    unkept: string      ## why the last write failed; "" once one is kept

const BothLists* = {lpMoves, lpRules} ## what a carry into a new project writes

const StillOpeningWords* = "the project is still opening: its station moves and trace " &
  "rules are being read"
  ## why an edit of the lists is refused while `opening`

func plural(n: int; word: string): string =
  $n & " " & word & (if n == 1: "" else: "s")

func partWords(parts: set[ListPart]): string =
  if parts == {lpMoves}: $lpMoves
  elif parts == {lpRules}: $lpRules
  else: $lpMoves & " and " & $lpRules

func opening*(s: ListSync): bool {.inline.} =
  ## Whether a project's records database is open and its lists are not read yet.
  s.opening

func unkept*(s: ListSync): string {.inline.} =
  ## Why the last write of the lists failed; "" when none failed since one was kept.
  s.unkept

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

proc write*(s: var ListSync; th: StoreThread; moves: StationMoves; rules: TraceRules;
    parts: set[ListPart]): RequestId =
  ## Hands both lists to the project's database, replacing what it holds; `parts` changed.
  ## `NoRequest` when the database open now is not a project's, or the thread has stopped.
  if s.store == NoStore: return NoRequest
  s.pending = true
  s.owed = s.owed + parts
  th.send(listsWriteRequest(s.store, moves, rules))

proc written*(s: var ListSync; ans: Answer; failed: string; log: var MessageLog) =
  ## What a write of the lists came to. A failure is said, once until a write is kept; one
  ## of a database no longer open is said and leaves this one's standing alone.
  let current = ans.store == s.store and s.store != NoStore
  if failed.len == 0:
    if current: (s.owed, s.unkept) = (default(set[ListPart]), "")
    return
  let parts = if current and s.owed != {}: s.owed else: BothLists
  if not current or s.unkept.len == 0:
    log.add(sevWarning, "project", "The " & partWords(parts) & " were not kept: " & failed &
      ". They are in effect for this run; the next change tries again.")
  if current: s.unkept = failed

proc sayCarried*(log: var MessageLog; carriedMoves, carriedRules, droppedMoves,
    droppedRules, fileMoves, fileRules: int; readOnly: bool) =
  ## At an open: the lists made before the project and kept in it (`carried...`, dropped when
  ## it is `readOnly`), those made with no project open and dropped (`dropped...`), and those
  ## an older project file holds that its records database does not take (`file...`).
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
  if fileMoves > 0 or fileRules > 0:
    let parts =
      if fileMoves > 0 and fileRules > 0:
        plural(fileMoves, "station move") & " and " & plural(fileRules, "trace rule")
      elif fileMoves > 0: plural(fileMoves, "station move")
      else: plural(fileRules, "trace rule")
    log.add(sevWarning, "project", parts & " in this project's file " &
      (if fileMoves + fileRules == 1: "was" else: "were") & " not carried over: a project " &
      "keeps them in its records database, and the next save leaves them out of the file.")
