## The prepared correlation of one raw file.
##
## `initCorrelateView` fills one. A session and the reader threads share the
## handle: copying it shares one immutable view, and the count is atomic, so
## the UI thread can replace its handle while a reader still holds the one it
## took. The fields are that state: a caller does not build a view by setting
## them.

import std/[atomics, sets, tables]
import processSEG

type
  CorrelateBody = object
    plan: CorrelationPlan[float32]
    pilot: seq[float32]
    path: string
    refs: HashSet[int]
    odd: HashSet[int]
    recordSamples: int
    listenSamples: int
    dtMs: float64
    t0Ms: float64
    lags: Table[int, int]
    rc: Atomic[int] ## 0 is one owner; a copy adds one

  CorrelateView* = object
    ## A handle to one immutable correlated view. Copying shares it. An empty
    ## handle (`CorrelateView()`) is no view. Built by `initCorrelateView`;
    ## do not use one whose build was refused.
    p: ptr CorrelateBody

template dropView(p: ptr CorrelateBody) =
  if p != nil and p.rc.fetchSub(1, moAcquireRelease) == 0:
    `=destroy`(p[])
    deallocShared(p)

proc `=destroy`*(v: CorrelateView) =
  dropView(v.p)

proc `=wasMoved`*(v: var CorrelateView) =
  v.p = nil

proc `=copy`*(dest: var CorrelateView; src: CorrelateView) =
  if src.p != nil:
    discard src.p.rc.fetchAdd(1, moRelaxed)
  dropView(dest.p)
  dest.p = src.p

proc `=dup`*(src: CorrelateView): CorrelateView =
  if src.p != nil:
    discard src.p.rc.fetchAdd(1, moRelaxed)
  result.p = src.p

func isNil*(v: CorrelateView): bool {.inline.} =
  ## Whether `v` is an empty handle: no view was built, or it was moved from.
  v.p == nil

proc `==`*(a, b: CorrelateView): bool {.inline.} =
  ## The same shared view, not a field-by-field comparison.
  a.p == b.p

proc `==`*(a: CorrelateView; b: typeof(nil)): bool {.inline.} =
  ## Whether `a` is an empty handle, as `isNil` says.
  a.p == nil

template plan*(v: CorrelateView): untyped =
  v.p.plan

template pilot*(v: CorrelateView): untyped =
  v.p.pilot

template path*(v: CorrelateView): untyped =
  v.p.path

template refs*(v: CorrelateView): untyped =
  v.p.refs

template odd*(v: CorrelateView): untyped =
  v.p.odd

template recordSamples*(v: CorrelateView): untyped =
  v.p.recordSamples

template listenSamples*(v: CorrelateView): untyped =
  v.p.listenSamples

template dtMs*(v: CorrelateView): untyped =
  v.p.dtMs

template t0Ms*(v: CorrelateView): untyped =
  v.p.t0Ms

template lags*(v: CorrelateView): untyped =
  v.p.lags

proc newCorrelateView*(plan: sink CorrelationPlan[float32]; pilot: sink seq[float32];
    path: sink string; refs, odd: sink HashSet[int]; recordSamples, listenSamples: int;
    dtMs, t0Ms: float64; lags: sink Table[int, int]): CorrelateView =
  ## The shared view `initCorrelateView` publishes. The body is filled before
  ## the handle is returned, so a copy never sees a half-built plan.
  let p = cast[ptr CorrelateBody](allocShared0(sizeof(CorrelateBody)))
  p.plan = plan
  p.pilot = pilot
  p.path = path
  p.refs = refs
  p.odd = odd
  p.recordSamples = recordSamples
  p.listenSamples = listenSamples
  p.dtMs = dtMs
  p.t0Ms = t0Ms
  p.lags = lags
  result.p = p
