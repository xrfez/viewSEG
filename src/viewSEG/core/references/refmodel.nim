## The values of the reference archive: its index entries, the requests a window
## makes of it, what a store or a read answers, and the lookups in an index. The
## procs that read and write the archive are in `core/references`, which
## re-exports every name here.

import processSEG/vibroseis/taper
import ../nif
import ../reffilter
from ../app/refviewread import RefViewRead

const
  ReferencesFolder* = "references"  ## The archive folder under a config or project folder.
  ReferenceIndexName* = "index.nif" ## The index document in that folder.
  ReferenceVersion* = 1             ## The version written here; a higher one is not overwritten.
  MaxReferenceName* = 120           ## The longest name, in UTF-8 bytes after trimming whitespace.
  PerUserLockName* = "files.lock"
    ## the lock the other per-user documents use, beside their folder

type
  ReferenceLaw* = enum
    ## A sweep processSEG can make, as the Generate dialog offers it. A
    ## table sweep is not here: it needs a list of points, not two
    ## frequencies.
    rlLinear = "linear"
    rlExponential = "exponential"
    rlDbPerOctave = "dB/octave"
    rlDbPerHz = "dB/Hz"

  ReferenceOrigin* = object
    ## Where a reference's samples came from.
    case generated*: bool
    of false:
      fileName*: string       ## the seismic file's name, not its path
      record*: float64        ## the record number; NaN when the headers name none
      trace*: int             ## the trace, from 1, as the plot names it
      fromMs*, toMs*: float64
      pilot*: bool
        ## a rule, not samples: each record's own trace by `pilotAux`, `trace`
        ## (N from 1), `fromMs` and `spanMs`; there is no file and no sample
      pilotAux*: bool ## `pilot`: auxiliary trace N of the record; else trace N of it
      spanMs*: float64 ## `pilot`: the window's length
      pilotPhaseDeg*: float64 ## `pilot`: 180 turns the cut trace over; 0 (and older rules) not
    of true:
      law*: ReferenceLaw
      f1Hz*, f2Hz*: float64
      durationMs*, dtMs*: float64
      taperStartMs*, taperEndMs*: float64
      taperShape*: TaperShape = tpCos2
        ## the ramp's shape; an older archive leaves it out and gets cosine
        ## squared, which is what `initSweepTaper` uses
      taperParam*: float64 = NaN
        ## Kaiser beta, Gaussian sigma or the power exponent; NaN is the
        ## shape's default, and is not written (a document has no NaN)
      phaseDeg*: float64
        ## start phase in degrees; 0 starts at zero, and 180 reverses the polarity
      amplitude*: float64
      boostDb*: float64
      filter*: RefFilter
        ## the recording filter and shift the samples went through; an older archive
        ## leaves it out and gets none

  ReferenceEntry* = object
    ## One reference, as the index holds it. `missing` is not written: it
    ## is set when the SEG-Y file is not in the folder.
    id*: string
    name*: string
    intervalUs*: float64
    samples*: int
    origin*: ReferenceOrigin
    date*: string ## when it was stored, UTC, `yyyy-MM-ddTHH:mm:ssZ`
    file*: string ## its SEG-Y file's name in the folder
    missing*: bool
    blocked*: bool
      ## `file` is not a single name in the folder: the entry is said and
      ## never deleted, renamed, opened or copied through
    later*: seq[NifNode]

  ReferenceIndex* = object
    ## The archive's index. `problems` says what could not be used;
    ## `damaged` means the file was not a document (it is left as it was
    ## until a write moves it aside); `newer` means a later viewSEG wrote
    ## it (it is not overwritten).
    version*: int
    entries*: seq[ReferenceEntry]
    problems*: seq[string]
    unreadable*: bool ## The index could not be read. The first problem gives the reason.
    damaged*: bool
    newer*: bool
    later*: seq[NifNode]

  StoredReference* = object
    ## What `store reference` names: a trace, a window of it, a name.
    name*: string
    trace*: int      ## a survey-wide trace id
    fromMs*: float64 ## the window's start; 0 the trace's start
    toMs*: float64   ## its end; below 0: the trace's end
    phaseDeg*: float64
      ## 0 (left out), or 180: the stored window is turned over, after the trace's own
      ## reversal is applied (no filter, nothing of the plot's)

  GeneratedReference* = object
    ## What `generate reference` names. `dtMs` 0: the file on show.
    ## `amplitude` 0: 1.
    name*: string
    law*: ReferenceLaw
    f1Hz*, f2Hz*: float64
    durationMs*, dtMs*: float64
    taperStartMs*, taperEndMs*: float64
    taperShape*: TaperShape = tpCos2
      ## the ramp's shape; left out, cosine squared (`initSweepTaper`)
    taperParam*: float64 = NaN
      ## Kaiser beta, Gaussian sigma or the power exponent; NaN: the shape's default
    phaseDeg*: float64
      ## start phase in degrees (`SweepSpec.startPhaseDeg`); 180 reverses the polarity
    amplitude*: float64
    boostDb*: float64
    filter*: RefFilter
      ## the recording filter and its bulk delay, applied to the sweep (only here:
      ## a reference stored from a record is never filtered); left out: none

  PilotRule* = object
    ## What a pilot taken from the record names: which trace of the record
    ## on show (an auxiliary one, or a numbered one), and the window cut from
    ## it. Stored as a rule: each record's own trace is used when this is
    ## the chosen reference.
    name*: string
    aux*: bool ## auxiliary trace N of the record; else trace N of the record
    trace*: int ## N, from 1
    startMs*: float64
    spanMs*: float64 ## more than 0
    phaseDeg*: float64
      ## 0, or 180 (the polarity reversed) after the cut; a recorded trace takes no other

  RefAct* = enum ## What a reference job posts as `ReferenceNews.act`.
    raListed = "listed"
    raStored = "stored"
    raGenerated = "generated"
    raRenamed = "renamed"
    raDeleted = "deleted"
    raViewed = "viewed"
    raPilotShown = "record reference shown"
    raRuleStored = "rule stored"
    raFailed = "failed"

  IndexRepair* = enum
    ## What a store does with an index file that cannot be read or is damaged
    ## (read, but not an index).
    irNone
      ## an agent's store: one that cannot be read is refused (`IOError`), a damaged one is
      ## moved aside by the save (and left as it was when the save fails)
    irAsk
      ## a window's store: either is refused with `BrokenIndexError`, so the window can
      ## offer to overwrite it
    irOverwrite
      ## the user chose "Overwrite index": either is moved aside (`index.nif.damaged`) and
      ## a new index holds the stored reference alone

  BrokenIndexError* = object of IOError
    ## The archive's index file cannot be read or is damaged (a store asked
    ## with `irAsk`); the message says why.

  RefView* = object
    ## A window showing one reference's samples and amplitude spectrum.
    ## A View opened from a record follows edits to its source trace and takes
    ## the next record shown after its source file closes.
    id*: int
    refId*: string
    name*: string
    gone*: bool
    note*: string
    waiting*: bool
    read: RefViewRead
    fromMs*: float64
    dtMs*: float64
    ys*: seq[float64]
    hz*: seq[float64]
    amps*: seq[float64]
    revision*: int
    record*: string ## a pilot of the record: the record it shows
    pilot*: PilotRule ## a pilot of the record: the rule (`pilot.trace` 0: not one)
    pilotTrace*: int ## a pilot of the record: the survey-wide trace id; -1 for none
    pilotFlip*: bool ## ... read with the trace's own reversal (R) on
    pilotShiftMs*: float64 ## ... and its stored time shift, in ms
    noFile*: bool ## a pilot's window waiting for a file: the one it showed was closed
    pilotTraceMs*: float64 ## ... the length of that whole trace, in ms
    pilotNote*: string ## ... what the plot's filters did to it, in words
    pilotFrom*, pilotTo*: float64 ## a pilot of the record: the window, in ms

  PilotPreview* = object
    ## The pilot the Generate dialog shows for the record on screen: what a
    ## rule would take, as a job read it. `key` is the ask it answers.
    key*: string
    record*: string ## the record it is from; "" when none
    waiting*: bool
    problem*: string ## why there is none; "" when there is one
    samples*: seq[float32]
    dtMs*: float64
    hz*, db*: seq[float64]
    note*: string ## what the plot's filters did to it, in words
    gen*: int ## bumps when the picture changes

  ReferenceNews* = object
    ## What a reference job posts.
    home*: string                 ## the archive folder it acted on
    index*: ReferenceIndex
    act*: RefAct
    failure*: string
    id*: string
    name*: string
    window*: int                  ## raViewed: the window it is for
    record*: string               ## a pilot of the record: which record it is from
    pilotTrace*: int              ## ... its survey-wide trace id; -1 when there is none
    pilotFrom*, pilotTo*: float64 ## ... the window cut, in ms
    pilotTraceMs*: float64        ## ... the length of the whole trace, in ms
    note*: string                 ## a pilot of the record: what the plot's filters did to it
    key*: string                  ## raPilotShown: the ask it answers
    fromMs*: float64
    dtMs*: float64
    ys*: seq[float64]
    hz*: seq[float64]
    amps*: seq[float64]
    indexBroken*: bool
      ## raFailed: a window's store or generate met an index that cannot be read or is
      ## damaged (`BrokenIndexError`)


func findId*(index: ReferenceIndex; id: string): int =
  ## The entry named `id`, or -1.
  result = -1
  for i, e in index.entries:
    if e.id == id: return i

func findName*(index: ReferenceIndex; name: string): int =
  ## The entry whose name is `name`, or -1. Names are compared as given.
  result = -1
  for i, e in index.entries:
    if e.name == name: return i
