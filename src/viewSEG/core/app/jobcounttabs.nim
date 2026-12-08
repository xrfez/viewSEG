## What a report's Database tab holds of the stored job counts: the page on screen, the
## totals of the whole side, and the cursors that lead back. The reads go to the project's
## store thread (`rqJobCountRead`) and are never waited for. A question that changes, a page
## turned and an interval gone by send a read; a page whose cursor's revision is gone starts
## again from the first page.

import std/[monotimes, options, times]
import ../records/[jobcountread, storeprotocol, storethread]

type
  CountReport* = enum
    ## Whose Database tab.
    ctMissing, ctQuality

  CountView* = object
    ## One Database tab. The default is nothing asked.
    store: StoreId
    ask: CountAsk             ## the question, without its cursor
    cursors: seq[CountCursor] ## the cursors of the pages after the first, up to this one
    pending, totalsPending: RequestId
    sentAt: MonoTime
    due: bool                 ## read again as soon as nothing is under way
    page: CountPage
    totals: CountPage         ## the whole side's summary, unfiltered
    have: bool
    why: string

const
  CountPageRows* = 200 ## rows of one page on screen
  CountRefresh = initDuration(seconds = 5)
    ## how old a page on screen gets before it is read again

func have*(v: CountView): bool {.inline.} =
  ## Whether `page` is an answer to the question asked now.
  v.have

func page*(v: CountView): lent CountPage {.inline.} =
  ## The page on screen (`have`).
  v.page

func totals*(v: CountView): Option[CountSummary] =
  ## The summary of every row of the side, whatever rows the page keeps; none until it is
  ## read at the revision of the page on screen.
  if v.have and v.totals.revision == v.page.revision: v.totals.summary
  else: none(CountSummary)

func why*(v: CountView): lent string {.inline.} =
  ## Why the last read failed; "" when it did not.
  v.why

func pageNumber*(v: CountView): int {.inline.} =
  ## The page on screen, from 0.
  v.cursors.len

proc refresh*(v: var CountView; th: StoreThread; store: StoreId; ask: CountAsk) =
  ## Called while the tab is on screen: sends the reads that are due for `ask` (side, rows,
  ## sort and component; its cursor and limit are the view's own).
  var question = ask
  question.limit = CountPageRows
  question.after = CountCursor()
  if store != v.store or question != v.ask:
    v = CountView(store: store, ask: question, due: true)
  if v.pending != NoRequest or v.totalsPending != NoRequest: return
  if not v.due and getMonoTime() - v.sentAt < CountRefresh: return
  v.due = false
  v.sentAt = getMonoTime()
  var page = v.ask
  if v.cursors.len > 0: page.after = v.cursors[^1]
  v.pending = th.send(jobCountReadRequest(store, page))
  var whole = v.ask
  whole.rows = crAll
  whole.sort = byStation
  whole.summaryOnly = true
  v.totalsPending = th.send(jobCountReadRequest(store, whole))

proc turn*(v: var CountView; forward: bool) =
  ## The next page, or the one before; nothing at either end.
  if forward:
    if not v.have or v.page.next.isNone: return
    v.cursors.add v.page.next.get
  else:
    if v.cursors.len == 0: return
    discard v.cursors.pop
  v.have = false
  v.due = true
  v.pending = NoRequest # (an answer for the page left is not taken)
  v.totalsPending = NoRequest

proc take*(v: var CountView; ans: Answer): bool =
  ## Whether `ans` answers a read of this tab; it is then kept.
  if ans.request == NoRequest: return false
  if ans.request == v.pending:
    v.pending = NoRequest
    if ans.kind != akOk:
      v.why = ans.why
      v.have = false
    elif ans.countPage.state == cpStale:
      v.cursors.setLen 0
      v.have = false
      v.due = true
    else:
      v.why = ""
      v.page = ans.countPage
      v.have = true
    true
  elif ans.request == v.totalsPending:
    v.totalsPending = NoRequest
    if ans.kind == akOk: v.totals = ans.countPage
    true
  else:
    false
