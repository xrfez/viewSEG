## The survey's own data: the survey files on the map and the open files' positions, their loads,
## the import under way and the joins it made, and the geometries jobs read in place. The
## application state holds one `SurveyState`; the flows that need other features stay in
## `core/state`.

import std/sets
import parseSEG
import ../[command, jobs, join, panels, session, survey]
import joinreports, surveycount, surveywork

type
  SurveyHolds* = ref object
    ## The geometries jobs read in place (the project's survey a batch write joins from, the
    ## relation records and the survey a window's scan reads), kept alive for each job.
    ## A ref so the windows, which hold the state read-only, can add to it.
    held*: seq[tuple[job: JobId; geometry: ref SurveyGeometry]]
      ## per running job
    left*: seq[tuple[job: JobId; geometry: ref SurveyGeometry]]
      ## those of jobs abandoned while their work still ran, until it is back
    pins*: seq[tuple[job: JobId; pin: RootRef]]
      ## the other objects jobs fill or read through their addresses (a window's sink, its
      ## note), per running job (`holdRef`)
    pinsLeft*: seq[tuple[job: JobId; pin: RootRef]]
      ## those of jobs abandoned while their work still ran, until it is back
    joined*: RootRef
      ## what the trace quality scans join, made from the survey files `joinedFrom` (`keepJoin`):
      ## the next scan of the same survey is given it again
    joinedFrom*: seq[int] ## the ids of the survey files' layers it was made from, in order

  Loading* = object
    ## A survey file being loaded, or an open file's positions being read.
    job*: JobId = NoJob
    path*: string
    session*: SessionId ## positions: the open file; `NoSession` for a survey file
    order*: int         ## the serial of the ask (`loadSerial`)

  JoinStep* = enum
    ## What a join is doing.
    jpReading = "reading the survey files" ## and working out what joining them does
    jpJoining = "matching"                 ## the readers stopped, the keys changed

  Joining* = object
    ## The survey import under way (Project > Import survey): one at a time.
    job*: JobId = NoJob           ## the job of its step; `NoJob`: none under way
    step*: JoinStep
    session*: SessionId
      ## the file matched to; `NoSession`: the map only
    loads*: seq[JobId]
      ## its files' loads onto the map, until their layers come
    added*: seq[SurveyLayerId]
      ## the layers they gave (taken out again at a cancel)
    orders*: seq[tuple[path: string; order: int]]
      ## when each file its read makes a layer of was asked (`loadSerial`); guards two
      ## interactive jobs running at once (not reachable while that lane runs one at a time)
    replaced*: seq[tuple[by: SurveyLayerId; layers: seq[SurveyLayer]]]
      ## the layers of the same files they took the place of (put back at a
      ## cancel or a failure)
    checkLater*: bool
      ## a relation file loaded meanwhile: the file's records are checked
      ## once, when the match ends (against the survey imported, or that file)
    waits*: bool
      ## the match is over (or none): the end waits for `loads`
    outcome*: JoinOutcome
      ## how the match ended
    words*: seq[string]
      ## what it did, in plain words
    path*, name*: string
    files*: seq[JoinFile]
    options*: JoinOptions
    units*: JoinUnits
    geometry*: ref SurveyGeometry ## once read: kept alive while the join reads it
    relations*: ref SurveyGeometry
      ## its relation records, when kept apart from `geometry`
      ## (`SharedRelations`): a relation file's map layer's; nil for none
    reused*: seq[ref SurveyGeometry]
      ## the loaded layers' relations its read uses where they are: kept
      ## alive until it ends
    plan*: JoinPlan
    survey*: JoinSurvey
    joined*: bool ## the join's job said it was done (`mkJoined`)
    revision*: int ## the file's keys' revision after the join (`mkJoined`)
    movesTouched*: bool ## the join's moves changed a receiver field
    movesCount*: int ## traces whose receiver fields those moves changed
    held*: int = -1 ## the holds on the file its job found: none (-1: it never ran)
    paused*: seq[PanelId] ## the panels whose readers let go of the file for it
    auto*: bool ## a file opened in a project, matched to its survey without the window
    carried*: bool
      ## a file opened again: the match is said to start then, and kept or
      ## dropped only once it ends
    by*: CommandOrigin ## who asked for the import (the user's is kept in the project)
                         ## Clear survey came while it ran: it is cancelled, and whatever its job
                         ## still does is undone (its end never records a join)

  Joined* = object
    ## An open file joined with survey files: what it was joined with and how.
    session*: SessionId
    files*: seq[JoinFile]
    options*: JoinOptions
    units*: JoinUnits
    plan*: JoinPlan               ## what the join did, trace by trace counted
    survey*: JoinSurvey           ## what the survey files gave
    words*: seq[string]           ## `plan` in plain words
    geometry*: ref SurveyGeometry ## the stations it was joined with
    relations*: ref SurveyGeometry
      ## the relation records it was joined with, when apart from `geometry`
      ## (a relation file's map layer's); what its records are checked against

  SurveyState* = object
    ## The survey of the application state: one field of `AppState`, declared before its jobs
    ## so that it is destroyed after them (their runners stop first).
    layers*: Survey ## the survey files loaded and the open files' positions
    loading*: seq[Loading] ## the jobs that fill the survey
    droppedLoads*: seq[JobId]
      ## loads a cancelled import started: a layer one still posts is not taken
    loadSerial*: int ## counts the survey files asked for (`Loading.order`)
    checking*: seq[tuple[job: JobId; relations: ref SurveyGeometry]]
      ## the relations each record check reads in place, kept alive until it
      ## ends (destroyed after `jobs`, whose runners stop first)
    leftChecks*: seq[tuple[job: JobId; relations: ref SurveyGeometry]]
      ## those of checks (and of the map's record checks, `qcHeld`) listed
      ## cancelled while their work still ran (abandoned, `Jobs.tend`): kept
      ## until the work is back (`Jobs.workingOn`)
    joining*: Joining
      ## the join under way (its geometry, too, destroyed after `jobs`)
    joins*: seq[Joined]
      ## the open files joined with survey files
    joinReports*: JoinReports
    batchSurvey*: SurveyHolds
      ## the geometries each job given their addresses reads (`holdSurvey`, `holdGeometry`),
      ## until it ends
    qcHeld*: seq[tuple[job: JobId; relations: ref SurveyGeometry]]
      ## the relation records each filters' job reads in place, kept until it ends
    loadNamed*: tuple[paths: seq[string]; surveyBusy: bool; chosen: string]
      ## the files the listing was asked for: loaded when it finds them survey files
    saidPositions*: HashSet[string]
      ## files whose positions' problems were said; folders said to hold no coordinates
    surveyLeave*: SurveyLeave
    surveyDbJobs*: seq[JobId]
      ## Accepted survey reads and database writes still listed. Clear survey and
      ## leaving the project cancel them before forgetting the survey.
    surveyCount*: SurveyCount ## which made O file a receiver count may come from
