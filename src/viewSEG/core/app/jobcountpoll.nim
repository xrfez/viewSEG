## The agent's read of the stored job counts (`state`'s part `jobCounts`): one page
## asked of the project's store at a time, never waited for on the UI thread. A call
## that asks sends the read (`rqJobCountRead`) and says it is pending; a later call
## with the same question takes the answer, once. A new question, or another store
## (a project opened or closed), sends a new read; the answer to an older one is not
## taken. The page is the one the reports read (`core/records/jobcountread`).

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

  JobCountPoll* = object
    ## The read under way, or the answer held for the next poll.
    store: StoreId
    ask: CountAsk
    pending: RequestId
    held: bool
    answer: Answer

func same(p: JobCountPoll; store: StoreId; ask: CountAsk): bool =
  p.store == store and p.ask == ask

proc poll*(p: var JobCountPoll; th: StoreThread; store: StoreId;
    ask: CountAsk): CountPollAnswer =
  ## The answer held for `ask` of `store`, given once; else pending, with the read sent
  ## unless the same one is already under way.
  if p.held and p.same(store, ask):
    p.held = false
    let ans = move p.answer
    result = case ans.kind
      of akOk: CountPollAnswer(state: cqAnswered, page: ans.countPage)
      of akFailed: CountPollAnswer(state: cqFailed, why: ans.why)
      else: CountPollAnswer(state: cqUnavailable, why: ans.why)
  elif p.pending != NoRequest and p.same(store, ask):
    result = CountPollAnswer(state: cqPending)
  else:
    let id = th.send(jobCountReadRequest(store, ask))
    p = JobCountPoll(store: store, ask: ask, pending: id)
    result =
      if id == NoRequest: CountPollAnswer(state: cqUnavailable, why: "the store thread has stopped")
      else: CountPollAnswer(state: cqPending)

proc take*(p: var JobCountPoll; ans: Answer): bool =
  ## Whether `ans` answers the read under way; it is then held for the next poll.
  result = p.pending != NoRequest and ans.request == p.pending
  if result:
    p.pending = NoRequest
    p.held = true
    p.answer = ans
