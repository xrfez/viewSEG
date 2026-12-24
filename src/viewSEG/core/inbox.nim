## The main-thread inbox: how workers hand results to the UI thread.
##
## Workers `post` messages through a `Poster`; the UI thread takes them all
## once per frame with `drainInto`, which swaps the message buffer under its
## lock. The worker gives up ownership of every payload it posts, including
## sessions and tiles.
##
## `Inbox` is the UI thread's end; `Poster` is a copyable handle for workers.
## Both share one buffer, freed when the last of them goes, so a job that is
## still running when the program closes can post safely.

import std/[locks, options, times]
import parseSEG
import processSEG/stack/binning
import analysis, compare, crsdef, crsrows, edits, filelist, filememory, firstbreaks, geometryqc,
  gridfolders, identity, join, jobs, layouts, log, mapkinds, nif, noisearea, panels, project,
  references, session, shotfiles, sigtypes, spectra, stationmoves, survey, tiles, underlayjobs,
      underlayplace,
  vendorfieldlist, vendormaps
import app/gathersources
from filesystem import fs, unlock
import records/[projectdbfiles, queries, storeprotocol]

type
  MsgKind* = enum
    mkOpened         ## an open job's file
    mkLog            ## a message for the log
    mkLayout         ## what a panel's traces span, from its reader
    mkOrder          ## the traces at a panel's positions, in the order shown, from its reader
    mkTile           ## samples a panel asked for, from its reader
    mkRead           ## a document the disk thread read
    mkListed         ## files a folder scan found
    mkNamedSurvey    ## survey files among the paths named together in a browse
    mkDropped        ## a single dropped path classified before browsing it
    mkWatched        ## what a look at the listed folder found changed
    mkKinds          ## the kinds of recording a job read from the trace headers of listed files
    mkPaired         ## the partner a search found for a signature file (`core/sweeppairs`)
    mkOpenSurvey     ## an open job identified a survey file for the map
    mkSurvey         ## a survey layer: a survey file read, or an open file's positions
    mkChecked        ## an open file's records checked against a relation file
    mkJoining        ## survey files read for a join, and what joining them does
    mkJoined         ## a join done
    mkWantsCrs       ## a join's survey files that name no datum, every one, before it fails
    mkUnreadSurvey   ## a survey file an import left out: its read failed (sent then)
    mkMoves          ## station moves applied to an open file's keys
    mkLeap           ## an open file's keys read again after the leap-second table changed
    mkUnread         ## a panel's file cannot be read now (its drive went away, or fails), from its reader
    mkInspected
      ## what the Headers window shows of a record and of traces, from its reader
    mkSpreads        ## relation records made for the map's planned spreads (`core/spread`)
    mkDerived        ## the O records derived from a relation file's X records, for the records' check
    mkShots          ## a listed file's shots, for the map (`core/shots`)
    mkRecordQc
      ## what the map's filters find in the record shown (`core/recordqc`)
    mkFirstBreaks
      ## a record's first breaks, picked and modelled, for the overlay (`core/firstbreakjobs`)
    mkTraceRead
      ## one trace's keys and header fields, read on a job (`readTraceHeaders`)
    mkOwnPosition
      ## the receiver position one trace's own header gives, read from the held file's header
    mkIdentified
      ## an opened file's quick identity and what the records database holds of its stamp
      ## (`core/memoryjobs`)
    mkHashed ## an opened file's identity with the hash of every byte
    mkMemoryList ## every file the records database remembers, for the File memory window
    mkMemoryLooked
      ## whether the files remembered in one folder are where they were seen
    mkClosed
      ## a file the closer thread has let go of (`core/closer`)
    mkSaved
      ## whether the disk thread wrote a document the program keeps (the settings, the window
      ## layout, the project's file), and which revision of it
    mkRecordsState
      ## a records database opened, failed to open or closed (`core/records/storethread`)
    mkRecordsLookedUp
      ## the contents a lookup found in a records database
    mkRecordsWritten
      ## what writes to a records database came to, each write's outcome (a bulk
      ## write: one message a chunk)
    mkRecordsChanged
      ## another connection changed contents of a records database
    mkRecordsPage
      ## a page of contents, or the contents asked for by id, of a records database
    mkRecordsPlan
      ## the contents a compaction would remove
    mkRecordsDone
      ## a fence reached, or a bulk write over (done or dropped)
    mkRecordsInfo
      ## what the records database holds, its compaction plan or a compaction's outcome,
      ## from a job of the File memory window (`core/app/recordspage`)
    mkProjectDbs
      ## this computer's project databases, or what a deletion of one did, from a job of the
      ## Project databases window (`core/app/projectdbs`)
    mkDbTaken
      ## what the take of a database kept for a folder that is gone did (`core/app/dbfind`)
    mkEditsList ## a file's list of edits, as the text of the file it is exported to
    mkEditsRead ## a file's list of edits the user imports, read
    mkSpectrum ## a spectrum window's spectrum, from the spectrum reader
    mkAnalysis ## an analysis window's numbers, from the analysis reader (New plot)
    mkSurveyHead ## what a survey file's headers say of its unit, for the import's window
    mkUnderlayOpened ## a picture under the map opened and placed (`core/underlaywork`)
    mkUnderlayFailed ## a picture under the map that cannot be used, and why
    mkCrsCatalog ## the coordinate systems the library lists, or why it cannot
    mkCrsChecked ## a coordinate system the library looked up, to be set, or why it cannot be
    mkProject ## what a project's job found (`core/projectjobs`)
    mkReferences ## a reference archive read or changed (`core/references`)
    mkCompare ## a trace copied into a compare slot (`core/comparejobs`)
    mkComparePicture ## the compare window's picture, computed on a job
    mkVendor ## the vendor header maps a load read (`core/vendorjobs`)
    mkVendorFields ## the vendor fields an open file has (`core/vendorfieldjobs`)
    mkGathered ## a receiver gather's session, or why there is none (`core/receivergather`)
    mkCmpGathered ## a CMP gather session and its source files
    mkCmpGrid ## the prepared fold grid for CMP gathers
    mkTreated ## which content of the records database keeps what the user forced for a file
                ## (`treatWork`)
    mkGridCounts ## the counts and read failures from listing the grid folders
    mkGridCreated ## the project grid folder's path and any failure to create it
    mkSurveyPreview ## first lines of a survey file, raw for SEG P1 and read as SPS otherwise

  UnreadCause* = enum
    ## Why a panel's file is not read now (`mkUnread`): to the user, a drive
    ## that fails and a file cut short are different things.
    ucFailed = "failed" ## its drive went away or fails (an I/O error)
    ucCutShort = "cut short" ## it is shorter than when it was opened
    ucStopped = "stopped" ## the user stopped waiting for its drive

  PlacedAs* = enum
    ## How the placing of a records database copy ended (`placeDbWait`).
    plWritten ## the copy is in place
    plMoved   ## the file in the folder was not as expected: nothing was written
    plFailed  ## the copy could not be placed: the folder's file is as it was

  SavedDoc* = enum
    ## The documents whose save the disk thread reports (`mkSaved`).
    sdNone   ## none: not reported
    sdSettings
    sdLayout ## the window layout (the project's while one is open)
    sdProject

  ReadPurpose* = enum
    ## What a document is read for.
    rpImportSettings ## settings to take in (Project > Import settings)
    rpLoadLayout     ## a layout to show (Window: a preset, Load)
    rpImportLayout   ## a layout to show and keep among the user's (Window > Import layout)
    rpLayouts        ## the layouts there are: the user's and the presets, listed (`layouts`)
    rpLeapFile       ## the leap-second table, read again (Tools > Leap seconds)

  SurveyReadProblem* = object ## A file left out of an import after a read failure.
    path*, reason*: string    ## The original path and the reason reported by the reader.

  Msg* = object
    ## One message for the UI thread.
    job*: JobId = NoJob                ## the job that sent it; `NoJob` for none
    case kind*: MsgKind
    of mkOpened: session*: Session
    of mkGathered, mkCmpGathered:
      gathered*: Session               ## nil when no listed file supplied a trace
      gatherSaid*: string              ## what the gather came to, in plain words
      gatherLooks*: seq[SourceLook]
        ## per source file of the gather (`gatherSources`), what is remembered of it
    of mkCmpGrid:
      cmpGrid*: Option[Binning]        ## None when the grid could not be laid.
      cmpGeometry*: ref SurveyGeometry ## Joined map stations and relations for its jobs.
    of mkLog: entry*: LogEntry
    of mkLayout:
      panel*: PanelId
      sourceGen*: uint64               ## the panel's `sourceGen` it answers
      layout*: PanelLayout
      known*: set[HeaderField]         ## the header fields the traces have values for
      widest*: array[HeaderField, int]
        ## per field, its longest value as the header shows it, in characters
      components*: seq[uint8]
        ## distinct components before the component filter, in button order
      componentCounts*: seq[int]       ## traces of each, before that filter
      componentSensors*: seq[uint8]
        ## sensor type of each, when its traces agree; 0 when they do not,
        ## or the headers do not say (a SEG-Y trace)
      componentsCleared*: bool
        ## every component present was off, so none is: the panel's filter
        ## is emptied and the traces are shown
    of mkOrder:
      orderPanel*: PanelId
      orderGen*: uint64 ## the panel's newer of `sourceGen` and `orderGen` it answers
      positions*: seq[int] ## per position: the trace's index in its file
    of mkTile: tile*: Tile
    of mkRead:
      purpose*: ReadPurpose
      readPath*: string
      content*: string
      readError*: string ## why it could not be read; "" when it was
      doc*: seq[NifNode] ## `content` as NIF, read on the disk thread
      docError*: string ## why `content` is not NIF; "" when it is (or was not read)
      layouts*: seq[SavedLayout] ## `rpLayouts`: what `listLayouts` found
    of mkListed:
      listGen*: uint64 ## the file list's `gen` it answers
      listed*: seq[FileEntry] ## seismic files, in natural order
      others*: int ## files found that are not seismic
      unreadable*: int ## files that could not be read
      listVisited*: int ## a scan that goes through subfolders: the files it has looked at so far
      listCapped*: bool ## the tree had more files than `MaxTreeFiles`: the scan stopped there
      subfolders*: seq[string] ## the names of the folders inside the folders listed (one message)
      listDone*: bool ## the scan's last message
      listFolder*: string ## the folder listed, once known; "" for files chosen one by one
      listChosen*: string ## the one file named, when only a file was named; "" otherwise
      listLooked*: seq[WatchedFile]
        ## with `listDone`: every file the scan looked at, seismic or not, as it
        ## found it: what the folder's watch starts from
    of mkNamedSurvey:
      namedPaths*: seq[string] ## canonical survey paths in the order supplied
      toWindow*: bool ## offer to Import survey, otherwise request a direct load
    of mkDropped:
      droppedProject*: string ## project folder dropped on the window, or "" for an ordinary browse
    of mkPaired:
      pairFor*: string ## the signature file the search was for
      pairPath*: string ## its partner; "" when none was found
      pairInfo*: SweepInfo ## the partner's list facts
      pairSelf*: SweepInfo ## the file's own
      pairWords*: string ## why none was: the reason, in words
      pairCandidates*: seq[string] ## several fit: the files to choose from
      pairLooked*: int ## files of the other kind looked at
    of mkWatched:
      watchGen*: uint64 ## the file list's `gen` it is for
      watched*: seq[WatchedFile] ## the files that changed, appeared or went, or stopped changing
      watchProblem*: string ## why the folder cannot be looked at now; "" when it can
      problemChanged*: bool ## `watchProblem` is news (it began, or ended)
    of mkKinds:
      kindsGen*: uint64 ## the file list's `gen` it is for
      kindsVendors*: int ## the vendor maps' load (`vendorGen`) it was read with
      kinds*: seq[KindAnswer]
    of mkOpenSurvey: discard
    of mkSurvey:
      layer*: SurveyLayer ## moved, never shared
    of mkChecked:
      checkedSession*: SessionId
        ## the open file whose records were checked
      against*: string
        ## the relation file's name
      againstLayer*: SurveyLayerId
        ## its layer
      keysRevision*: int
        ## the file's keys the check was made with
      planned*, plannedMissing*: seq[int]
        ## per gather: the stations planned, and those with no trace; -1 where not planned
      unlisted*, duplicates*: seq[int]
        ## per gather: its traces at stations the plan does not list, and its
        ## stations given more than once; -1 where not planned
    of mkJoining:
      planSession*: SessionId
        ## the open file to join
      geometry*: ref SurveyGeometry
        ## the survey files read; moved, never shared
      relations*: ref SurveyGeometry
        ## their relation records, kept apart from `geometry`
        ## (`SharedRelations`): the map layer's of the relation file, posted
        ## with it just before; nil when they are in `geometry`, or are a
        ## loaded layer's (`reusedAt`)
      reusedAt*: int
        ## the survey file (an index in the import's files) whose loaded
        ## layer's relation records the join uses; -1 for none
      plan*: JoinPlan
        ## what joining them does
      joinSurvey*: JoinSurvey
        ## what they gave
    of mkJoined:
      joinedSession*: SessionId
        ## the open file joined
      stats*: JoinStats
        ## parseSEG's own count of what the join did
      changed*: int
        ## traces whose keys changed
      joinedRevision*: int
        ## the file's `keysRevision` after the join
      heldAtJoin*: int
        ## holds on the file when the join ran: none, as no reader may run
      joinedBases*: seq[ReceiverBase]
        ## receiver fields the join's moves replaced, for a later restore
      joinedMoves*: int
        ## traces whose receiver fields the moves changed
    of mkMoves:
      movedSession*: SessionId
        ## the open file the moves were applied to
      movedCount*: int
        ## traces whose receiver fields changed
      movedRevision*: int
        ## the file's `keysRevision` after the moves
      movedBases*: seq[ReceiverBase]
        ## receiver fields the moves replaced, for a later restore
    of mkLeap:
      leapSession*: SessionId
        ## the open file whose times were read again
      leapChanged*: bool
        ## a stored key changed
      leapRevision*: int
        ## the file's `keysRevision` after the read
    of mkUnread:
      unreadPanel*: PanelId
      unreadGen*: uint64 ## the panel's `sourceGen` it is about
      cause*: UnreadCause
      why*: string ## in plain words
    of mkInspected:
      inspected*: Inspected ## moved, never shared
    of mkSpreads:
      spreads*: ref SurveyGeometry
        ## the relation records made (X generated from the template, O from
        ## X); moved, never shared; nil when none could be made
      spreadWords*: seq[string]
        ## what was made, or why nothing was, in plain words
      differing*: seq[tuple[record: int64; source: StationKey]]
        ## the X records whose receivers are not those of their template
      compared*: int
        ## the X records compared with their template
    of mkDerived:
      derived*: ref SurveyGeometry ## moved, never shared; nil when none could be made
    of mkShots:
      shotsGen*: uint64
        ## the file list's `gen` the file was listed by
      shots*: FileShots
        ## its records' shots; moved, never shared
    of mkRecordQc:
      qcSession*: SessionId
        ## the open file the record is of
      qcGather*: int
        ## its gather
      qcKeys*: int
        ## the file's `keysRevision` it was read with
      qcHits*: array[MapFilter, FilterHits]
        ## what each filter of `TraceFilters` found
      qcRecord*: int64
        ## the relation record it was checked against; -1 for none
      qcRecords*: seq[int64]
        ## all of them (a receiver's O records)
      qcByPlace*: bool
        ## that record found with the station at the record's place
      qcFixed*: StationKey
        ## the source or receiver station the records were checked for
      qcOnStations*: bool
        ## the traces were matched to the record's stations, so which of them the
        ## template lists is known
      qcNoise*: NoiseSummary
        ## what the noisy-trace test found (not `ready` when it did not run)
      qcGeometry*: GeometrySummary
        ## what the geometry check found (`qcGeometryOnly`)
      qcGeometryOnly*: bool
        ## the geometry filters alone, posted first: `qcHits`' others are not found yet
      qcTraces*: Slice[int]
        ## the record's traces (`qcGeometryOnly`)
      qcOwn*: OwnHeaders
        ## what the job read of the record's own headers (`qcGeometryOnly`); empty when it
        ## read nothing new
      qcBreaks*: FirstBreaks
        ## the record's first breaks, when the job found them itself (`qcPicked`)
      qcPicked*: bool
    of mkFirstBreaks:
      breaks*: FirstBreaks ## moved, never shared
    of mkTraceRead:
      readKeys*: TraceKeys
        ## the trace's keys, as the index holds them
      headerRows*: seq[HeaderRow]
      readVendor*: VendorShown ## what the vendor maps decode of its header blocks
                                 ## the fields of its headers (parseSEG's), in file order
    of mkOwnPosition:
      ownSession*: SessionId ## the open file
      ownIndex*: int ## the trace in that file (from 0)
      ownKeys*: TraceKeys ## the trace's keys as its headers give them
      ownWhy*: string ## why the header was not read; "" when it was
    of mkIdentified:
      identPath*: string ## the file
      identity*: FileIdentity ## its quick identity
      identModified*: Time ## its modification time when it was read
      identAnswer*: Answer
        ## the records database's lookup of its stamp: `akTimeout` when it did not answer
        ## in time (asked again), `akUnavailable` when there is none
    of mkHashed:
      hashedPath*: string ## the file
      hashed*: FileIdentity ## its identity, `fullKnown`
      hashChanged*: bool
        ## the file was not as it was identified, before or after the read (another size,
        ## other ends or another time): `hashed` is not filled
    of mkMemoryList:
      records*: seq[FileRecord] ## every document of the store, the newest opened first
      listProblems*: seq[string] ## documents that could not be read
    of mkRecordsState:
      recStatus*: StoreStatus
    of mkRecordsInfo:
      recordsLook*: RecordsLook
    of mkProjectDbs:
      projectDbs*: ProjectDbsMail
    of mkDbTaken:
      dbTaken*: DbMove ## The offered database's destination or the reason it could not be moved.
    of mkRecordsLookedUp, mkRecordsWritten, mkRecordsPage, mkRecordsPlan, mkRecordsDone:
      recAnswer*: Answer
        ## carries its store and its request's id: a receiver drops one it no longer waits for
    of mkRecordsChanged:
      recChange*: StoreChange
    of mkMemoryLooked:
      lookedFolder*: string ## the folder looked in
      looked*: seq[tuple[doc: string; gone, unreached: bool]]
        ## each document of a file last seen there, and where it stands
    of mkClosed:
      closedPath*: string ## the file
    of mkSaved:
      outcomeDoc*: SavedDoc ## the document
      outcomeRev*: int ## the revision the save was handed with
      outcomeSerial*: int ## which handing of the document it was (`SaveTrack.serial`)
      outcomeOk*: bool ## it was written
    of mkEditsList:
      listText*: string ## the text to write
      listDest*: string ## the file to write it to
      listName*: string ## the seismic file's name
    of mkEditsRead:
      importedList*: string ## the list's file
      importedEdits*: EditLists ## its edits; none when it could not be read
      importProblems*: seq[string] ## what in it could not be used, in plain words
      importFailure*: string ## why nothing of it could be used; "" when it could
      importIdentity*: FileIdentity ## the identity of the file it was made on (NIF)
      importHasIdentity*: bool ## it names one
      importOutside*: int ## its traces past the file's last, left out
    of mkSpectrum:
      spectrum*: Spectrum ## moved, never shared
    of mkAnalysis:
      analysis*: AnalysisResult ## moved, never shared
    of mkSurveyHead:
      surveyHead*: SurveyHead
    of mkSurveyPreview:
      spsPreview*: Option[SpsPreview]
        ## The lines when the choices are valid; a SEG P1's are as in the file, not read.
      spsProblem*: string ## Why the columns could not be used, or empty.
    of mkWantsCrs:
      wantsCrs*: seq[string] ## their paths, in the join's order: they wait for one system
    of mkUnreadSurvey:
      unreadSurvey*: SurveyReadProblem ## the file, and why its read failed
    of mkUnderlayOpened:
      underlayId*: int ## the picture's number in the state
      underlayInfo*: UnderlayInfo ## what the file is
      underlayPlace*: Placement ## where it lies in the map's system
      underlayChanged*: bool ## the file is not the one whose identity the project kept
      underlayQuick*: uint64 ## the quick hash read with the open; 0 when it could not be
      underlayHasQuick*: bool ## `underlayQuick` was read
    of mkUnderlayFailed:
      failedId*: int ## the picture's number in the state
      failedInfo*: UnderlayInfo ## what was learnt before it failed; `problem` says why
      underlayMissing*: bool ## the file is not there
    of mkCrsCatalog:
      catalogRows*: seq[CrsRow] ## moved, never shared
      catalogProblem*: string ## why there are none; "" when they were read
      catalogRetry*: bool ## a later try may succeed (the build has the library)
    of mkCrsChecked:
      crsFor*: CrsFor ## what the system is for
      crsKey*: string ## the survey file's path (a file's system)
      crsAsk*: int ## the number of the ask it answers (the state drops one that is not the latest)
      crsDef*: CrsDef ## the system as the library knows it, with its WKT snapshot
      crsProblem*: string ## why it cannot be used; "" when it can
    of mkGridCounts:
      gridCounts*: seq[GridFileCount] ## one for every folder, in the requested order
    of mkGridCreated:
      gridFolderPath*: string ## the requested project grid folder
      gridFolderProblem*: string ## why it could not be created, or empty on success
    of mkProject:
      news*: ProjectNews ## moved, never shared
    of mkVendor:
      vendorLoad*: VendorLoad ## moved, never shared
      vendorGen*: int ## the load's number: a newer load makes it stale
    of mkVendorFields:
      vendorFields*: VendorFieldList ## moved, never shared
    of mkTreated:
      treatPath*: string ## the file
      treatContent*: ContentId ## its content in the records database (made when there was none)
      treatIdentity*: FileIdentity ## its identity: the hash of every byte too when it was needed
      treatModified*: Time ## its modification time then
      treatHash*: bool
        ## contents of its size and ends are remembered, none proven its own by the stamp: the
        ## hash of every byte is needed to tell (nothing else is filled)
      treatFailure*: string ## why the choice could not be kept for the file; "" when it could
    of mkReferences:
      refNews*: ReferenceNews ## moved, never shared
    of mkCompare:
      compareNews*: CompareNews ## moved, never shared
    of mkComparePicture:
      comparePicture*: ComparePicture ## moved, never shared
      comparePicGen*: uint64 ## the ask it answers; a newer one drops it

  InboxObj = object
    lock: Lock
    items: seq[Msg]
    unlockOpenReplies: bool
    refs: int ## the `Inbox` and every `Poster`; changed atomically

  Inbox* = object
    ## The UI thread's end. Move-only.
    p: ptr InboxObj

  Poster* = object
    ## A worker's end: copy it freely, post from any thread.
    p: ptr InboxObj

proc dropRef(p: ptr InboxObj) {.raises: [].} =
  if p != nil and atomicDec(p.refs) == 0:
    deinitLock p.lock
    `=destroy`(p[])
    deallocShared p

proc `=destroy`*(b: Inbox) =
  dropRef(b.p)

proc `=wasMoved`*(b: var Inbox) =
  b.p = nil

proc `=copy`*(dest: var Inbox; src: Inbox) {.error.}
proc `=dup`*(src: Inbox): Inbox {.error.}

proc `=destroy`*(p: Poster) =
  dropRef(p.p)

proc `=wasMoved`*(p: var Poster) =
  p.p = nil

proc `=dup`*(src: Poster): Poster =
  if src.p != nil: atomicInc src.p.refs
  result.p = src.p

proc `=copy`*(dest: var Poster; src: Poster) =
  if src.p != nil: atomicInc src.p.refs
  dropRef(dest.p)
  dest.p = src.p

proc initInbox*(): Inbox =
  ## An empty inbox.
  let p = cast[ptr InboxObj](allocShared0(sizeof(InboxObj)))
  initLock p.lock
  p.refs = 1
  Inbox(p: p)

proc poster*(b: Inbox): Poster =
  ## A handle workers post through.
  assert b.p != nil, "an Inbox made with initInbox"
  atomicInc b.p.refs
  result.p = b.p

proc post*(p: Poster; msg: sink Msg) {.raises: [].} =
  ## Hands `msg` to the UI thread. Any thread.
  ## Once shutdown has armed it, releases a project-open reply's
  ## lock before queueing it, for the rest of the inbox's life.
  assert p.p != nil, "a Poster made with poster(inbox)"
  withLock p.p.lock:
    if not (p.p.unlockOpenReplies and msg.kind == mkProject and msg.news.kind == pnOpened):
      p.p.items.add msg
      return
  fs.unlock(msg.news.lock) # closing a file must leave the inbox available to other threads
  withLock p.p.lock:
    p.p.items.add msg

proc hasMail*(b: Inbox): bool =
  ## Something has been posted and not yet taken.
  if b.p == nil: return false
  withLock b.p.lock:
    result = b.p.items.len > 0

proc drain(b: Inbox; dest: var seq[Msg]; releaseProjectLocks: bool) =
  # Arming and taking the messages share one critical section, so a reply is
  # either taken here or posted after the release was armed.
  assert b.p != nil, "an Inbox made with initInbox"
  dest.setLen 0
  withLock b.p.lock:
    if releaseProjectLocks:
      b.p.unlockOpenReplies = true
    swap(dest, b.p.items)

proc drainInto*(b: Inbox; dest: var seq[Msg]) {.inline.} =
  ## Replaces `dest` with every message posted since the last call, oldest first.
  b.drain(dest, releaseProjectLocks = false)
