## The agent's read of the stored job counts (`state`'s part `jobCounts`): asked of the
## project's store, never waited for on the UI thread. A named page: a call that asks
## sends the read (`rqJobCountRead`) and says it is pending; a later call with the same
## question takes the answer, once. A new question, or another store (a project opened or
## closed), sends a new read; the answer to an older one is not taken. The summary of the
## all-parts overview (`summaryOnly`) has a slot of its own, never the page's: each call
## gives the last summary read, with its revision, and sends a fresh read unless one is
## under way, so it is at most one call behind; the first call for a store says pending.
## The page is the one the reports read (`core/records/jobcountread`).

import ../records/[jobcountread, storeprotocol, storethread]

type
  CountPollState* = enum
    cqPending = "pending"         ## the read is under way: ask again
    cqAnswered = "answered"       ## `page` is the store's answer
    cqUnavailable = "unavailable" ## the store cannot answer: `why`
    cqFailed = "failed"           ## the read failed: `why`

  CountPollAnswer* = object
    ## What a poll gives.
    state*: CountPollState
    page*: CountPage ## `cqAnswered`
    why*: string     ## `cqUnavailable`, `cqFailed`

  SummarySlot = object
    ## The overview's summary: the last one read, kept, and the read under way.
    store: StoreId
    ask: CountAsk
    pending: RequestId
    landed: bool ## `answer` is the store's last answer
    answer: Answer

  JobCountPoll* = object
    ## The page read under way, or the answer held for the next poll; and the overview's
    ## summary in a slot of its own.
    store: StoreId
    ask: CountAsk
    pending: RequestId
    held: bool
    answer: Answer
    summary: SummarySlot

const StoppedWords = "the store thread has stopped"

func same(p: JobCountPoll; store: StoreId; ask: CountAsk): bool =
  p.store == store and p.ask == ask

func pollAnswer(ans: Answer): CountPollAnswer =
  case ans.kind
  of akOk: CountPollAnswer(state: cqAnswered, page: ans.countPage)
  of akFailed: CountPollAnswer(state: cqFailed, why: ans.why)
  else: CountPollAnswer(state: cqUnavailable, why: ans.why)

proc pollSummary(s: var SummarySlot; th: StoreThread; store: StoreId;
    ask: CountAsk): CountPollAnswer =
  if s.store != store or s.ask != ask: s = SummarySlot(store: store, ask: ask)
  result = if s.landed: pollAnswer(s.answer) else: CountPollAnswer(state: cqPending)
  if s.pending == NoRequest:
    s.pending = th.send(jobCountReadRequest(store, ask))
    if s.pending == NoRequest: result = CountPollAnswer(state: cqUnavailable, why: StoppedWords)

proc poll*(p: var JobCountPoll; th: StoreThread; store: StoreId;
    ask: CountAsk): CountPollAnswer =
  ## For a page: the answer held for `ask` of `store`, given once; else pending, with the
  ## read sent unless the same one is already under way. For the overview's summary
  ## (`ask.summaryOnly`): the last one read, else pending, and a fresh read sent unless one
  ## is under way. Neither read replaces the other.
  if ask.summaryOnly:
    result = p.summary.pollSummary(th, store, ask)
  elif p.held and p.same(store, ask):
    p.held = false
    result = pollAnswer(move p.answer)
  elif p.pending != NoRequest and p.same(store, ask):
    result = CountPollAnswer(state: cqPending)
  else:
    let id = th.send(jobCountReadRequest(store, ask))
    p.store = store
    p.ask = ask
    p.pending = id
    p.held = false
    result =
      if id == NoRequest: CountPollAnswer(state: cqUnavailable, why: StoppedWords)
      else: CountPollAnswer(state: cqPending)

func reading*(p: JobCountPoll): bool =
  ## Whether a read is under way, for a page or for the overview's summary.
  p.pending != NoRequest or p.summary.pending != NoRequest

proc take*(p: var JobCountPoll; ans: Answer): bool =
  ## Whether `ans` answers a read under way: a page's is then held for the next poll, a
  ## summary's kept for every overview until a fresher one lands.
  result = ans.request != NoRequest
  if result and ans.request == p.summary.pending:
    p.summary.pending = NoRequest
    p.summary.landed = true
    p.summary.answer = ans
  elif result and ans.request == p.pending:
    p.pending = NoRequest
    p.held = true
    p.answer = ans
  else:
    result = false
