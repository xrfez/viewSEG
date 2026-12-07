## What adding one file does to the stored job rows: the R and S switches (D323,
## D324) and the signed changes they give. Values only, no I/O.
##
## A shot gather owns its shot's source row, a sliced receiver gather its
## receiver row. The rows on the other side that the file reaches are its
## destinations. A file is recognised by its confirmed content id, never by its
## path or its counts.

import std/[options, tables]
import jobcounterrors, jobcountrows, queries
import ../components

type
  JobGatherKind* = enum ## The gathers a project counts.
    jgkShot, jgkReceiver

  JobSwitch* = enum
    jswAppend, jswOverwrite

  JobSwitches* = object ## The two choices of an add.
    receivers*, sources*: JobSwitch

  JobRowAction* = enum ## What one stored row takes from a file.
    jraKeep,           ## nothing: the row keeps its value and error
    jraSet,            ## the file's figures replace the row, without error
    jraAdd             ## the file's figures are added

  JobFileClass* = enum ## A file against the owner row it names.
    jfcNew,            ## the row holds no file of its own
    jfcDuplicate,      ## these bytes are already in
    jfcReplace,        ## other bytes, overwriting
    jfcAppend          ## other bytes, appended: the row now mixes files

  JobFoldAction* = enum
    jfaSkip,   ## the bins stay
    jfaAdd,    ## add the file's bins
    jfaReplace ## take the replaced file's share off and add the file's bins

  JobDecision* = object ## What one file does for one owner row.
    class*: JobFileClass
    owner*: JobRowAction
    destinations*: bool ## the other side's rows take the file, by `destinationAction`
    debit*: bool        ## take the replaced file's share (`oldShare`) off the other side
    fold*: JobFoldAction

  JobRowChange* = object  ## Signed changes to one stored row.
    counts*: JobCountRow  ## add to the row's figures
    errors*: JobRowErrors ## add to the row's errors

  JobShare* = object      ## A replaced file's estimated part of one destination.
    counts*: JobCountRow  ## what to take off
    errors*: JobRowErrors ## what the estimate charges

  JobBinChange* = object ## Signed change to one stored fold bin.
    fold*: int64
    error*: float64

func defaultSwitches*(kind: JobGatherKind): JobSwitches =
  ## Overwrite the rows the gathers own, append on the other side.
  case kind
  of jgkShot: JobSwitches(receivers: jswAppend, sources: jswOverwrite)
  of jgkReceiver: JobSwitches(receivers: jswOverwrite, sources: jswAppend)

func ownerSwitch*(kind: JobGatherKind; switches: JobSwitches): JobSwitch =
  ## The switch of the side the gathers own.
  if kind == jgkShot: switches.sources else: switches.receivers

func destinationSwitch*(kind: JobGatherKind; switches: JobSwitches): JobSwitch =
  ## The switch of the other side.
  if kind == jgkShot: switches.receivers else: switches.sources

func decide*(kind: JobGatherKind; switches: JobSwitches; stored: Option[ContentId];
    file: ContentId; taken = false; freshFold = false): JobDecision =
  ## `stored` is the content the owner row was last counted from, none for a row
  ## that holds no file of its own (even if the other side filled it). `file` is
  ## the confirmed id of the file being added. `taken`: this selection has
  ## already counted these bytes for this owner. `freshFold`: the selection is
  ## rebuilding the fold from empty, so each file's bins go in once, known or not.
  if taken:
    return JobDecision(class: jfcDuplicate)
  let owned = ownerSwitch(kind, switches)
  let other = destinationSwitch(kind, switches)
  let write = if owned == jswOverwrite: jraSet else: jraAdd
  if stored.isNone:
    result = JobDecision(class: jfcNew, owner: write, destinations: true, fold: jfaAdd)
  elif stored.get == file:
    # Only an overwrite of the other side reads known bytes again, to repair it.
    result = JobDecision(class: jfcDuplicate, destinations: other == jswOverwrite)
  elif owned == jswOverwrite:
    # Destinations that are overwritten lose the old share with their reset.
    result = JobDecision(class: jfcReplace, owner: jraSet, destinations: true,
      debit: other == jswAppend, fold: jfaReplace)
  else:
    result = JobDecision(class: jfcAppend, owner: jraAdd, destinations: true, fold: jfaAdd)
  if freshFold:
    result.fold = jfaAdd

func destinationAction*(switch: JobSwitch; inFile, reached: bool): JobRowAction =
  ## `inFile`: the file calls this row, with or without a trace present.
  ## `reached`: an earlier file of this selection was committed to it. An
  ## overwrite resets a row at its first reach only.
  if not inFile: jraKeep
  elif switch == jswOverwrite and not reached: jraSet
  else: jraAdd

func finite(x: float64): float64 =
  if x != x or abs(x) == Inf:
    raise newException(ValueError, "job figure exceeds the finite range")
  x

func plus(a, b: int64): int64 =
  if (b > 0 and a > high(int64) - b) or (b < 0 and a < low(int64) - b):
    raise newException(ValueError, "job count exceeds the 64-bit range")
  a + b

func plus(a, b: float64): float64 =
  finite(a + b)

func minus(a, b: int64): int64 =
  if (b < 0 and a > high(int64) + b) or (b > 0 and a < low(int64) + b):
    raise newException(ValueError, "job count exceeds the 64-bit range")
  a - b

func minus(a, b: float64): float64 =
  finite(a - b)

template zipFields(a, b: typed; op: untyped) =
  ## `op(x, y)` for each number of `a` and the number of the same name in `b`.
  for name, x in fieldPairs(a):
    for other, y in fieldPairs(b):
      when name == other:
        when x is array:
          for i in low(x) .. high(x):
            op(x[i], y[i])
        else:
          op(x, y)

template zipRows(a, b: typed; op: untyped) =
  ## `zipFields` over two of `JobCountRow` or `JobRowErrors`.
  op(a.expected, b.expected)
  op(a.loaded, b.loaded)
  zipFields(a.all, b.all, op)
  for kind in ckHydrophone .. ckCrossline:
    zipFields(a.components[kind], b.components[kind], op)

template addTo(x, y: untyped) =
  x = plus(x, y)

template subtractFrom(x, y: untyped) =
  x = minus(x, y)

template atMost(x, y: untyped) =
  x = min(x, y)

func applied*(stored: JobStoredRow; change: JobRowChange): JobStoredRow =
  ## The row after the change. Raises ValueError past the 64-bit or finite range.
  result = stored
  zipRows(result.counts, change.counts, addTo)
  zipRows(result.errors, change.errors, addTo)

func without(stored: JobCountRow; share: JobCountRow): JobCountRow =
  ## What can be taken off: never more than the row holds. A sum whose last
  ## trace goes, goes with it.
  result = share
  zipRows(result, stored, atMost)
  template emptied(taken, held: untyped) =
    if taken.rmsCount > 0 and taken.rmsCount == held.rmsCount:
      taken.rmsSum = held.rmsSum
  emptied(result.all, stored.all)
  for kind in ckHydrophone .. ckCrossline:
    emptied(result.components[kind], stored.components[kind])

func rowChange*(stored: JobStoredRow; action: JobRowAction; incoming: JobCountRow;
    share = JobShare()): JobRowChange =
  ## The signed change `action` gives a row. `share` is first taken off an added
  ## row, as far as the row holds it, and its errors are charged. A set row ends
  ## as `cleanRow(incoming)` and a kept row does not change.
  case action
  of jraKeep:
    discard
  of jraSet:
    let clean = cleanRow(incoming)
    result = JobRowChange(counts: clean.counts, errors: clean.errors)
    zipRows(result.counts, stored.counts, subtractFrom)
    zipRows(result.errors, stored.errors, subtractFrom)
  of jraAdd:
    result = JobRowChange(counts: incoming, errors: share.errors)
    zipRows(result.counts, stored.counts.without(share.counts), subtractFrom)

func part(total, opportunities: int64; position: Natural): int64 =
  ## The whole number of `total` that falls to opportunity `position`, spread
  ## evenly so that `opportunities` of them add up to `total`.
  let each = total div opportunities
  let rest = total mod opportunities
  each + (position + 1) * rest div opportunities - position * rest div opportunities

func determined(total, opportunities: int64; calls: int; error: float64): bool =
  ## Nothing was counted, or every call of an unchanged number holds one.
  error == 0 and (total == 0 or (total == opportunities and calls == opportunities))

func oldShare*(owner: JobStoredRow; calls: Positive; position: Natural): JobShare =
  ## The part of a replaced file that falls to one of its `calls` destinations,
  ## `position` counting them from 0 in any fixed order. `owner` is the owner row
  ## before the replacement, whose `expected` is the opportunities its figures
  ## were counted in. A field every call holds, or none does, comes off exactly.
  ## Otherwise whole units are spread over the calls and each destination is
  ## charged the field's rate. Without a rate nothing comes off and each call is
  ## charged one opportunity.
  let opportunities = owner.counts.expected
  if opportunities <= 0:
    result.errors.expected = 1
    result.errors.loaded = 1
    result.errors.all.nonKilled = 1
    return
  result = JobShare(counts: owner.counts, errors: owner.errors)

  template split(total, error: untyped) =
    # In: the owner's figure and its error. Out: this call's part and charge.
    when total is int64:
      error =
        if determined(total, opportunities, calls, error): 0.0
        else: finite((total.float64 + error) / opportunities.float64)
      total = part(total, opportunities, position)

  zipRows(result.counts, result.errors, split)

  template splitRms(share, charged, held, errors: untyped) =
    # Only the mean is known, so a sum is exact only when one call takes it all.
    share.rmsSum =
      if held.rmsCount > 0: held.rmsSum * (share.rmsCount.float64 / held.rmsCount.float64)
      else: 0.0
    charged.rmsSum =
      if errors.rmsSum == 0 and (held.rmsSum == 0 or (calls == 1 and opportunities == 1)): 0.0
      else: finite((held.rmsSum + errors.rmsSum) / opportunities.float64)

  splitRms(result.counts.all, result.errors.all, owner.counts.all, owner.errors.all)
  var classified = 0'i64
  for kind in ckHydrophone .. ckCrossline:
    splitRms(result.counts.components[kind], result.errors.components[kind],
      owner.counts.components[kind], owner.errors.components[kind])
    classified = plus(classified, owner.counts.components[kind].traces)
  # With every trace in a named component the aggregate is their sum, so fully
  # supplied components come off exactly although the total is several per call.
  if classified == owner.counts.all.traces and owner.errors.all == JobTraceErrors():
    result.counts.all = JobTraceCounts()
    result.errors.all = JobTraceErrors()
    for kind in ckHydrophone .. ckCrossline:
      zipFields(result.counts.all, result.counts.components[kind], addTo)
      zipFields(result.errors.all, result.errors.components[kind], addTo)

func foldChange*(action: JobFoldAction; incoming: Table[int, int64]; owner = JobStoredRow();
    oldBins: openArray[int] = []): Table[int, JobBinChange] =
  ## The signed change of each stored bin. For `jfaReplace`, `owner` is the owner
  ## row before the replacement and `oldBins` the bin of each call of the
  ## replaced file, negative for a call without one. Nothing is clamped: a bin
  ## keeps a signed estimated balance. Bins with no change are not listed.
  if action == jfaSkip:
    return
  if action == jfaReplace:
    for position, bin in oldBins:
      if bin >= 0:
        let share = oldShare(owner, oldBins.len, position)
        let (fold, error) = (share.counts.all.nonKilled, share.errors.all.nonKilled)
        if fold != 0 or error != 0:
          var change = result.getOrDefault(bin)
          change.fold = minus(change.fold, fold)
          change.error = plus(change.error, error)
          result[bin] = change
  for bin, fold in incoming:
    var change = result.getOrDefault(bin)
    change.fold = plus(change.fold, fold)
    if change.fold == 0 and change.error == 0:
      result.del bin
    else:
      result[bin] = change
