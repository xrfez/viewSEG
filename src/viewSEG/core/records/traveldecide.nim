## What happens to a project's records when the project is opened: the working
## copy kept on this computer (L) against the copy in the project folder (F).
## One pure function, `decideOpen`, takes what was read of each (no file is
## touched here) and says what to do and what to tell the user, so every
## combination can be tested.
##
## The rules, in the order of their weight:
## - nothing is overwritten or deleted when in doubt: a folder copy that was read and
##   found bad (damaged, not this program's, another project's) is never written over or
##   deleted: it is renamed aside in the project folder (the caller does it, to
##   `FolderInfo.asidePath`) and the user is told, then the records go on as if the folder
##   held none. A copy that merely failed to read may be fine a minute later: it is never
##   renamed, taken or written over, and nothing is written back until it reads again. A
##   copy from a newer version is left as it is, and so is every folder copy of a project
##   this program may not write. A working copy that cannot be used is not touched;
## - a working copy with work the folder does not hold (ahead), found beside the
##   folder copy it was made from, is kept and written back (a crash before the
##   write-back);
## - a folder copy of another line than the one this computer last wrote is
##   taken (the folder wins), and the working copy is always set aside whole first, whatever
##   the generations: a generation means nothing across lines (rows 11 to 13; row 13, a working
##   copy that is ahead, also offers it for import). No row replaces a working copy without
##   setting it aside: the folder copy is only ever taken (row 2) where there is no working
##   copy, and a folder copy that is the working copy's own base or pending copy (rows 8 to
##   10) leaves it in place;
## - a project this program may not write (`writable` false) is never written
##   back, set aside, renamed or replaced.
##
## The words describe what the caller is about to do: a caller whose rename or write fails
## must not show them. A folder copy with the base's copy id and another generation is treated
## as the base (rows 8 and 9); that is safe only because the write-back compares the stamp of
## the file it is about to replace. A working copy whose `changeSeq` is below its `writtenSeq`
## is inconsistent bookkeeping and counts as ahead: it is set aside where the folder copy
## differs. Where the folder copy is its own base or pending copy, a count that went backwards
## (below `writtenSeq`, or below `pendingSeq` for the pending copy) is never written back: the
## working copy is set aside and the folder copy taken (row 17).
##
## The inputs are classes of what was read, not files: `LocalInfo` holds the
## meta of the working copy, `FolderInfo` how the folder copy read and its meta.


type
  Severity* = enum
    ## How the words are shown in the Messages window.
    svNone ## nothing is said
    svInfo
    svWarning

  FolderKind* = enum
    ## How reading the folder copy went.
    fkNone        ## there is no records file in the project folder
    fkReadable    ## read, checked, and it carries this program's meta
    fkReadFailed  ## the read failed (an I/O error): the file may be fine
    fkUnusable    ## damaged, not this program's, or the meta says another project
    fkNewerSchema ## written by a newer version of the program

  LocalInfo* = object
    ## The working copy on this computer, as read.
    projectId*: string     ## the project's own id (from the project file): what a folder copy must carry
    present*: bool         ## a working copy exists
    readable*: bool        ## it opened and checked out (ignored when it is not present)
    changeSeq*: int64      ## its count of changes
    writtenSeq*: int64     ## its `changeSeq` when the base copy was made
    pendingSeq*: int64     ## its `changeSeq` when a copy was handed for writing
    baseCopyId*: string    ## the folder copy it last wrote or took ("": none)
    baseGeneration*: int64 ## that copy's generation (0: none)
    pendingCopyId*: string ## a copy handed for writing, not confirmed ("": none)
    changedAtText*: string ## when the last work was done, as words ("" when not known)
    asidePath*: string     ## where it would be set aside, for the words

  FolderInfo* = object
    ## The copy in the project folder, as read.
    kind*: FolderKind
    projectId*: string     ## its meta's project id (readable only)
    copyId*: string        ## the copy's own id (readable only)
    generation*: int64     ## its place in its line (readable only)
    writtenBy*: string     ## host and user words ("" when not known)
    writtenAtText*: string ## when it was written, as words ("" when not known)
    asidePath*: string     ## the name its file is renamed to when it cannot be used

  OpenOutcome* = enum
    ## What the open does with the records (a writable project).
    ooNewEmpty            ## a new empty working copy; written back when it is worked on
    ooTakeFolder          ## the folder copy becomes the working copy (base = it)
    ooSessionOnly         ## no working copy is made or changed: records live for this run only
    ooAsideFolderNewEmpty ## the folder file is renamed aside; a new empty working copy
    ooUseLocal            ## the working copy is used as it is
    ooUseLocalWriteBack   ## the working copy is used and written into the folder at once
    ooSetAsideTakeFolder  ## the working copy is set aside whole (to `LocalInfo.asidePath`), then
                          ## the folder copy takes its place
    ooUseLocalHold        ## the working copy is used; nothing is written back until the folder
                          ## copy reads again (the caller reads it again later)
    ooAsideFolderUseLocal ## the folder file is renamed aside; the working copy is used and
                          ## written back as usual
    ooReadOnlyLocal       ## read-only project: the working copy is opened read-only
    ooReadOnlyView        ## read-only project: the folder copy is opened read-only as a view
    ooReadOnlySession     ## read-only project: no records, this run only

  OpenDecision* = object
    ## The outcome, the row of the plan's table it came from, and the words.
    outcome*: OpenOutcome
    row*: int             ## the row of its table (writable table, or read-only table)
    confirmPending*: bool ## the pending copy was written: confirm it first (base = it)
    offerImport*: bool    ## marks a set-aside copy that holds work not in the project, for the
                          ## caller to record; no import is offered yet
    expectAbsent*: bool   ## the write-back must expect NO file at its target: the folder copy
                          ## is absent or was renamed aside (otherwise it expects the base's).
                          ## It holds until the first write-back is confirmed, across retries,
                          ## and is dropped then
    severity*: Severity
    words*: string        ## what to say; "" exactly when `severity` is `svNone`

const
  Newest = "newer version of this program"

func ahead(l: LocalInfo): bool =
  ## Differing counts: a count below `writtenSeq` is inconsistent and is not trusted.
  l.changeSeq != l.writtenSeq

func hadBase(l: LocalInfo): bool =
  l.baseCopyId.len > 0

func effectiveKind(l: LocalInfo; f: FolderInfo): FolderKind =
  ## A folder copy that reads but carries no copy id, or the id of another
  ## project (or this project's id is not known), is not usable.
  if f.kind != fkReadable:
    f.kind
  elif f.copyId.len == 0 or f.projectId.len == 0 or f.projectId != l.projectId:
    fkUnusable
  else:
    fkReadable

func writtenPhrase(f: FolderInfo): string =
  ## "written by X at T", or "" when neither is known.
  if f.writtenBy.len > 0 or f.writtenAtText.len > 0:
    result = "written"
    if f.writtenBy.len > 0:
      result.add " by " & f.writtenBy
    if f.writtenAtText.len > 0:
      result.add " at " & f.writtenAtText

func decision(outcome: OpenOutcome; row: int; severity = svNone; words = "";
    confirmPending = false; offerImport = false;
    expectAbsent = false): OpenDecision =
  OpenDecision(outcome: outcome, row: row, confirmPending: confirmPending,
    offerImport: offerImport, expectAbsent: expectAbsent, severity: severity,
    words: words)

func lineWords(l: LocalInfo): string =
  if l.changedAtText.len > 0: " at " & l.changedAtText else: ""

func asideWords(f: FolderInfo; rest: string): string {.raises: [ValueError].} =
  if f.asidePath.len == 0:
    raise newException(ValueError, "traveldecide: the folder copy has no asidePath")
  "The records file in the project folder is damaged, is not one of this program's, or " &
    "belongs to another project. It was renamed to " & f.asidePath &
    " and nothing was written over it. " & rest

func newerWords(rest: string): string =
  "The records file in the project folder was made by a " & Newest &
    ". It is left as it is. " & rest

func localAside(l: LocalInfo): string {.raises: [ValueError].} =
  if l.asidePath.len == 0:
    raise newException(ValueError, "traveldecide: the working copy has no asidePath")
  l.asidePath

func decideWritable(l: LocalInfo; f: FolderInfo): OpenDecision {.raises: [ValueError].} =
  let kind = l.effectiveKind(f)
  if l.present and not l.readable:
    # not in the plan's table: touch nothing, say so
    return decision(ooSessionOnly, 0, svWarning,
      "The records kept on this computer for this project could not be used. They were not " &
      "changed. Records made now are kept for this session only.")
  if l.projectId.len == 0:
    # not in the plan's table: without the project's id no folder copy can be vouched for.
    # Whatever the folder holds, nothing is renamed, taken or written, here or there
    return decision(ooSessionOnly, 0, svWarning,
      "This project has no id yet, so its records cannot be matched with the project " &
      "folder's. Nothing was changed. Records made now are kept for this session only.")
  if not l.present:
    case kind
    of fkNone:
      return decision(ooNewEmpty, 1)
    of fkReadable:
      return decision(ooTakeFolder, 2)
    of fkReadFailed:
      return decision(ooSessionOnly, 3, svWarning,
        "The records in the project folder could not be read, so nothing is remembered " &
        "beyond this session until they can be. The file was not changed.")
    of fkUnusable:
      return decision(ooAsideFolderNewEmpty, 4, svWarning,
        f.asideWords("This computer held no records for the project, so new ones are started."))
    of fkNewerSchema:
      return decision(ooSessionOnly, 5, svWarning,
        newerWords("Records made now are kept for this session only."))
  case kind
  of fkNone:
    if l.ahead:
      return decision(ooUseLocalWriteBack, 7, svInfo,
        "Changes made on this computer" & l.lineWords &
        " are being written into the project folder.", expectAbsent = true)
    if l.hadBase:
      return decision(ooUseLocalWriteBack, 6, svWarning,
        "The records file is gone from the project folder. The records on this computer " &
        "are kept, and a new copy is being written into the folder.", expectAbsent = true)
    return decision(ooUseLocal, 6)
  of fkReadFailed:
    return decision(ooUseLocalHold, 14, svWarning,
      "The records in the project folder could not be read. Work goes on with this " &
      "computer's records, and they are written into the folder once it can be read. The " &
      "file was not changed.")
  of fkUnusable:
    return decision(ooAsideFolderUseLocal, 15, svWarning,
      f.asideWords("The records on this computer are used and are written into the folder."),
      expectAbsent = true)
  of fkNewerSchema:
    return decision(ooSessionOnly, 16, svWarning,
      newerWords("The records on this computer are left unchanged, and records made now " &
        "are kept for this session only."))
  of fkReadable:
    let isBase = l.hadBase and f.copyId == l.baseCopyId
    let isPending = not isBase and l.pendingCopyId.len > 0 and f.copyId ==
        l.pendingCopyId
    if isBase or isPending:
      # row 10: a pending copy was placed and its answer was lost; then row 8 or 9
      let backwards =
        if isPending: l.changeSeq < l.pendingSeq else: l.changeSeq < l.writtenSeq
      if backwards:
        # known-wrong bookkeeping: never written over the folder copy; set aside, folder taken
        return decision(ooSetAsideTakeFolder, 17, svWarning,
          "The records on this computer did not match their own bookkeeping and are kept at " &
          l.localAside & ". The project folder's records are in use.")
      let stillAhead = if isPending: l.changeSeq != l.pendingSeq else: l.ahead
      if stillAhead:
        return decision(ooUseLocalWriteBack, 9, svInfo,
          "Changes made on this computer" & l.lineWords &
          " are being written into the project.", confirmPending = isPending)
      return decision(ooUseLocal, 8, confirmPending = isPending)
    # another line: this computer's records are set aside first, whatever the generations
    if l.ahead:
      return decision(ooSetAsideTakeFolder, 13, svWarning,
        "The records on this computer and the records in the project folder both changed. " &
        "The folder's records were taken, and this computer's were kept at " &
        l.localAside & ".", offerImport = true)
    let written = f.writtenPhrase
    if f.generation > l.baseGeneration:
      return decision(ooSetAsideTakeFolder, 11, svWarning,
        "The project folder's records were taken" &
        (if written.len > 0: ", " & written else: "") &
        ". The records on this computer were set aside at " & l.localAside & ".")
    return decision(ooSetAsideTakeFolder, 12, svWarning,
      "The records file in the project folder is older than the one this computer last " &
      "wrote, or was replaced by another copy of the project. The folder's records were " &
      "taken, and this computer's records are kept at " & l.localAside & ".")

func decideReadOnly(l: LocalInfo; f: FolderInfo): OpenDecision =
  ## A project this program may not write: no write-back, no setting aside, no
  ## replacing of the working copy. A working copy that cannot be used counts as none.
  let kind = l.effectiveKind(f)
  let local = l.present and l.readable
  let sameLine = kind == fkReadable and local and
    ((l.hadBase and f.copyId == l.baseCopyId) or
      (l.pendingCopyId.len > 0 and f.copyId == l.pendingCopyId))
  if local and (kind != fkReadable or sameLine):
    return decision(ooReadOnlyLocal, 1)
  if kind == fkReadable:
    let written = f.writtenPhrase
    return decision(ooReadOnlyView, 2, svInfo,
      "The records are shown as the project folder holds them" &
      (if written.len > 0: ", " & written else: "") &
      ". Changes made elsewhere since then show when the project is opened again.")
  decision(ooReadOnlySession, 3, svInfo,
    "There are no records to show for this project. A read-only project is for viewing only.")

func decideOpen*(local: LocalInfo; folder: FolderInfo;
    writable: bool): OpenDecision {.raises: [ValueError].} =
  ## What to do with the records of a project being opened, and what to say.
  ## Pure: the same inputs give the same decision. `local.projectId` is the
  ## project's own id; a folder copy without it is not usable, and a project without
  ## one keeps its records for the session only, whatever the folder holds.
  ##
  ## Raises `ValueError` when the decision needs a path that is empty: `local.asidePath`
  ## where the working copy is set aside, `folder.asidePath` where the folder file is
  ## renamed. The words describe what the caller is about to do; a caller whose rename
  ## or write fails must not show them.
  if writable: decideWritable(local, folder) else: decideReadOnly(local, folder)
