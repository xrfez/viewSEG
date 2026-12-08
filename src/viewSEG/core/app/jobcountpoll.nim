## The agent's read of the stored job counts (`state`'s part `jobCounts`): asked of the
## project's store, never waited for on the UI thread. Each question (a named page, or the
## summary of the all-parts overview, `summaryOnly`) has a slot of its own, so no question
## replaces another's read. A call sends the read (`rqJobCountRead`), or, while one is under
## way, asks for another as soon as it lands; it gives the last answer read, with its
## revision, or pending before the first one: an answer is at most one call behind. Another
## store (a project opened or closed) starts over: the answer to an older read is not
## taken. At most `MaxCountQuestions` named questions are kept; a new one drops the least
## recently asked of those already answered, else the least recently asked. The page is
## the one the reports read (`core/records/jobcountread`).

import std/sequtils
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

  CountSlot = object
    ## One question: the last answer read, kept, and the read under way.
    store: StoreId
    ask: CountAsk
    pending: RequestId
    landed: bool ## `answer` is the store's last answer
    given: bool  ## `answer` was given at least once
    again: bool  ## asked while `pending` was under way: read again once it lands
    asked: int   ## the poll that asked it last (`JobCountPoll.polls`)
    answer: Answer

  JobCountPoll* = object
    ## The overview's summary, and the named questions asked of the store, each in a
    ## slot of its own.
    summary: CountSlot
    named: seq[CountSlot] ## `MaxCountQuestions` at most
    polls: int

const
  MaxCountQuestions* = 8
    ## named questions kept at once: two (the one asked now and the one before it) for each
    ## agent that can be connected (`remote/server`'s `MaxClients`, 4)
  StoppedWords = "the store thread has stopped"

func pollAnswer(ans: Answer): CountPollAnswer =
  case ans.kind
  of akOk: CountPollAnswer(state: cqAnswered, page: ans.countPage)
  of akFailed: CountPollAnswer(state: cqFailed, why: ans.why)
  else: CountPollAnswer(state: cqUnavailable, why: ans.why)

proc poll(s: var CountSlot; th: StoreThread; polls: int): CountPollAnswer =
  s.asked = polls
  result = CountPollAnswer(state: cqPending)
  if s.landed:
    s.given = true
    result = pollAnswer(s.answer)
  if s.pending == NoRequest:
    s.pending = th.send(jobCountReadRequest(s.store, s.ask))
    if s.pending == NoRequest: result = CountPollAnswer(state: cqUnavailable, why: StoppedWords)
  else:
    s.again = true

func dropped(slots: seq[CountSlot]): int =
  ## The slot a new question replaces: the least recently asked of those already answered,
  ## else the least recently asked.
  result = 0
  for i in 1 .. slots.high:
    if (not slots[i].given, slots[i].asked) < (not slots[result].given, slots[result].asked):
      result = i

proc namedSlot(p: var JobCountPoll; store: StoreId; ask: CountAsk): int =
  p.named.keepItIf(it.store == store)
  for i, s in p.named:
    if s.ask == ask: return i
  if p.named.len >= MaxCountQuestions: p.named.del(dropped(p.named))
  p.named.add CountSlot(store: store, ask: ask)
  result = p.named.high

proc poll*(p: var JobCountPoll; th: StoreThread; store: StoreId;
    ask: CountAsk): CountPollAnswer =
  ## The last answer read for `ask` of `store` (with its revision), else pending; a fresh
  ## read is sent unless one for the same question is under way. The overview's summary
  ## (`ask.summaryOnly`) and each named question have slots of their own.
  inc p.polls
  if ask.summaryOnly:
    if p.summary.store != store or p.summary.ask != ask:
      p.summary = CountSlot(store: store, ask: ask)
    result = p.summary.poll(th, p.polls)
  else:
    let i = p.namedSlot(store, ask)
    result = p.named[i].poll(th, p.polls)

func reading*(p: JobCountPoll): bool =
  ## Whether a read is under way, for the overview's summary or a named question.
  p.summary.pending != NoRequest or p.named.anyIt(it.pending != NoRequest)

proc land(s: var CountSlot; th: StoreThread; ans: Answer): bool =
  result = ans.request != NoRequest and ans.request == s.pending
  if result:
    s.landed = true
    s.answer = ans
    s.pending = if s.again: th.send(jobCountReadRequest(s.store, s.ask)) else: NoRequest
    s.again = false

proc take*(p: var JobCountPoll; th: StoreThread; ans: Answer): bool =
  ## Whether `ans` answers a read under way; it is then kept for its question's calls
  ## until a fresher one lands. When the question was asked again while it was read, a
  ## fresh read is sent to `th` now, so the next call's answer is read after that call.
  result = p.summary.land(th, ans)
  if not result:
    for s in p.named.mitems:
      if s.land(th, ans): return true
