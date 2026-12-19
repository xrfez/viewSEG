## What adding one file does to the stored job rows: the R and S switches (D323,
## D324) and the signed changes they give. Values only, no I/O.
##
## A shot gather owns its shot's source row, a sliced receiver gather its
## receiver row. The rows on the other side that the file reaches are its
## destinations. A file is recognised by its confirmed content id, never by its
## path or its counts, and an owner row by the set of files it was counted from.

import std/[options, tables]
import jobcounterrors, jobcountrows, queries
import ../components

type
  JobGatherKind* = enum ## The gathers a project counts.
    jgkShot, jgkReceiver

  JobSwitch* = enum ## The append or overwrite choice of one side of an add (D323).
    jswAppend,      ## the file's figures are added to what the rows of that side hold
    jswOverwrite    ## an owner row ends as the add's files, another row is reset at its first reach

  JobSwitches* = object ## The two choices of an add.
    receivers*, sources*: JobSwitch

  JobSwitchChoice* = object
    ## The switches the user chose for the adds to come. A side not chosen follows
    ## the default of the gathers counted (`defaultSwitches`).
    receivers*, sources*: Option[JobSwitch]

  JobRowAction* = enum ## What one stored row takes from a file.
    jraKeep,           ## nothing: the row keeps its value and error
    jraSet,            ## the file's figures replace the row, without error
    jraAdd,            ## the file's figures are added
    jraAddPart         ## added without `expected`: the row counts those called pairs already

  JobFileClass* = enum ## A file against the owner row it names.
    jfcNew,            ## the row holds no file of its own
    jfcDuplicate,      ## these bytes are already in
    jfcReplace,        ## other bytes that overwrite what the row holds
    jfcAppend          ## other bytes, added to the files the row holds

  JobFoldAction* = enum ## What one file does to the stored fold bins, by `foldChange`.
    jfaSkip,            ## the bins stay: the file's fold is in already
    jfaAdd,             ## add the file's bins
    jfaReplace          ## take the replaced file's share off and add the file's bins

  JobDecision* = object ## What one file does for one owner row.
    class*: JobFileClass
    owner*: JobRowAction
    destinations*: bool ## the other side's rows take the file, by `destinationAction`
    called*: bool       ## they take its called pairs too: no earlier file of the owner brought them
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

func chosenSwitches*(kind: JobGatherKind; choice: JobSwitchChoice): JobSwitches =
  ## The switches of an add of `kind` gathers: each side as chosen, else its default.
  let usual = defaultSwitches(kind)
  JobSwitches(receivers: choice.receivers.get(usual.receivers),
    sources: choice.sources.get(usual.sources))

func ownerSwitch*(kind: JobGatherKind; switches: JobSwitches): JobSwitch =
  ## The switch of the side the gathers own.
  if kind == jgkShot: switches.sources else: switches.receivers

func destinationSwitch*(kind: JobGatherKind; switches: JobSwitches): JobSwitch =
  ## The switch of the other side.
  if kind == jgkShot: switches.receivers else: switches.sources

func within(ids, others: openArray[ContentId]; file: ContentId): bool =
  ## Every one of `ids` is `file` or one of `others`.
  for id in ids:
    if id != file and id notin others:
      return false
  true

func decide*(kind: JobGatherKind; switches: JobSwitches; stored, adding: openArray[ContentId];
    file: ContentId; earlier: openArray[ContentId] = []; freshFold = false): JobDecision =
  ## What `file` does for one owner row, from the whole set of the add. `stored`
  ## is every file the row's counts came from, empty for a row that holds no
  ## file of its own (even if the other side filled it). It may be read before
  ## the add or between two of its files: both give the same decisions. `adding`
  ## is every file this add holds for the owner and `earlier` those of them
  ## already decided, counted or skipped. All are confirmed content ids, in any
  ## order. `freshFold`: the selection is rebuilding the fold from empty, so each
  ## file's bins go in once, known or not.
  ##
  ## Bytes decided earlier in the add are skipped whole. Under append a stored
  ## file is skipped and any other is added to the row. Under overwrite the
  ## files an add holds for one receiver sum up and that sum is what the row
  ## ends as (D472, D475). When the add holds every stored file, those are
  ## skipped and only the new ones are added, without a debit. When it lacks
  ## one, the first file decided replaces the row, the old share comes off once,
  ## and the rest are added, stored bytes among them.
  ##
  ## A shot's file overwrites its shot (D320, D324): only the one file the row
  ## was counted from is skipped, and a later file of the same shot replaces the
  ## earlier one. The earlier one's share went onto rows and bins this add
  ## already wrote, so it comes off them whatever the switches, and `oldShare`
  ## and `foldChange` take the owner row as it is then.
  ##
  ## Every file carries the whole plan of its owner as `expected`, so the called
  ## pairs are counted once per owner (D475): a file added to a row that holds
  ## one is a part (`jraAddPart`), and `called` says the same for the other side.
  if file in earlier:
    return JobDecision(class: jfcDuplicate)
  let owned = ownerSwitch(kind, switches)
  let other = destinationSwitch(kind, switches)
  let opened = earlier.len > 0
  let sums = owned == jswAppend or kind == jgkReceiver
  # The row's own files stay in it: nothing replaces them.
  let kept =
    if sums: owned == jswAppend or stored.within(adding, file)
    else: not opened and stored.within([], file)
  if kept and file in stored:
    # Only an overwrite of the other side reads known bytes again, to repair it.
    # The rows reset in this add get the called pairs from the owner's first file.
    result = JobDecision(class: jfcDuplicate, destinations: other == jswOverwrite,
      called: other == jswOverwrite and not opened)
  elif stored.len == 0 and not opened:
    result = JobDecision(class: jfcNew, owner: (if owned == jswOverwrite: jraSet else: jraAdd),
      destinations: true, called: true, fold: jfaAdd)
  elif sums and (kept or opened):
    result = JobDecision(class: jfcAppend, owner: jraAddPart, destinations: true,
      called: other == jswOverwrite and not opened, fold: jfaAdd)
  else:
    # Destinations that are overwritten lose the old share with their reset,
    # unless this add put it there.
    result = JobDecision(class: jfcReplace, owner: jraSet, destinations: true, called: true,
      debit: other == jswAppend or opened, fold: jfaReplace)
  if freshFold and not (result.class == jfcReplace and opened):
    result.fold = jfaAdd

func destinationAction*(switch: JobSwitch; inFile, reached: bool; called = true): JobRowAction =
  ## `inFile`: the file calls this row, with or without a trace present.
  ## `reached`: an earlier file of this selection was committed to it. An
  ## overwrite resets a row at its first reach only, and the reset row takes the
  ## file whole. `called`: the decision's `called`. Without it an added row
  ## takes the file as a part, its called pairs being counted already.
  if not inFile: jraKeep
  elif switch == jswOverwrite and not reached: jraSet
  elif called: jraAdd
  else: jraAddPart

const SnrUnitDb = 10.0
  ## The dB each measured unit is taken to hold when a switch charges a signed
  ## SNR sum: the job keeps the sum and the count, not the units' magnitudes, so
  ## a sum whose signs cancel (+10 and -10 dB) still exposes its units.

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

func applied*(stored: JobStoredRow; change: JobRowChange): JobStoredRow =
  ## The row after the change. Raises ValueError past the 64-bit or finite range.
  result = stored
  zipRows(result.counts, change.counts, addTo)
  zipRows(result.errors, change.errors, addTo)

func rowChange*(stored: JobStoredRow; action: JobRowAction; incoming: JobCountRow;
    share = JobShare()): JobRowChange =
  ## The signed change `action` gives a row. `share` is taken off an added row
  ## in full, the figures this file credited, even past what the row holds, and
  ## its errors are charged. A part adds everything but `expected`. A set row
  ## ends as `cleanRow(incoming)` and a kept row does not change.
  case action
  of jraKeep:
    discard
  of jraSet:
    let clean = cleanRow(incoming)
    result = JobRowChange(counts: clean.counts, errors: clean.errors)
    zipRows(result.counts, stored.counts, subtractFrom)
    zipRows(result.errors, stored.errors, subtractFrom)
  of jraAdd, jraAddPart:
    result = JobRowChange(counts: incoming, errors: share.errors)
    if action == jraAddPart:
      result.counts.expected = 0
    zipRows(result.counts, share.counts, subtractFrom)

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
  ## `position` counting them from 0 and less than `calls`. `owner` is the owner
  ## row before the replacement, whose `expected` is the opportunities its figures
  ## were counted in. Counts are spread over the calls, so those calls add back
  ## to the owner even when that is not `expected`. A field every call holds, or
  ## none does, comes off exactly. Otherwise each destination is charged the
  ## field's rate. Without a rate nothing comes off and each call is charged one
  ## opportunity. Each RMS or signed SNR sum follows its measured weight.
  ## The SNR sum's error is charged from its measured count, each unit at least
  ## `SnrUnitDb`, so a sum whose signs cancel is still charged.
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
      total = part(total, calls, position)

  zipRows(result.counts, result.errors, split)

  func weighted(sum: float64; weight, total: int64): float64 {.nimcall.} =
    if total > 0: sum * (weight.float64 / total.float64) else: 0.0

  func sumCharge(amount, error: float64): float64 =
    # Only the mean is known, so a nonzero sum is exact only for a single call.
    if error == 0 and (amount == 0 or (calls == 1 and opportunities == 1)): 0.0
    else: finite((amount + error) / opportunities.float64)

  func snrCharge(sum: float64; count: int64; error: float64): float64 =
    # Only the signed sum is kept, not its units' magnitudes: the count tells
    # how much was exposed, even when the signs cancel.
    if error == 0 and (count == 0 and sum == 0 or calls == 1 and opportunities == 1): 0.0
    else:
      let exposed = max(abs(sum), abs(count.float64) * SnrUnitDb)
      finite((exposed + error) / opportunities.float64)

  template splitSums(share, charged, held, errors: untyped) =
    share.rmsSum = weighted(held.rmsSum, share.rmsCount, held.rmsCount)
    charged.rmsSum = sumCharge(held.rmsSum, errors.rmsSum)
    share.snrSum = weighted(held.snrSum, share.snrCount, held.snrCount)
    charged.snrSum = snrCharge(held.snrSum, held.snrCount, errors.snrSum)

  splitSums(result.counts.all, result.errors.all, owner.counts.all, owner.errors.all)
  var classified = 0'i64
  for kind in ckHydrophone .. ckCrossline:
    splitSums(result.counts.components[kind], result.errors.components[kind],
      owner.counts.components[kind], owner.errors.components[kind])
    classified = plus(classified, owner.counts.components[kind].traces)
  # With every trace in a named component the aggregate is their sum, so fully
  # supplied components come off exactly although the total is several per call.
  # A node's SNR belongs to All alone even when its axes are classified.
  # Its uncertainty must not affect any of the trace figures.
  let snrOnly = JobTraceErrors(snrSum: owner.errors.all.snrSum,
    snrCount: owner.errors.all.snrCount)
  if classified == owner.counts.all.traces and owner.errors.all == snrOnly:
    var counts = JobTraceCounts()
    var errors = JobTraceErrors()
    for kind in ckHydrophone .. ckCrossline:
      zipFields(counts, result.counts.components[kind], addTo)
      zipFields(errors, result.errors.components[kind], addTo)
    counts.snrSum = result.counts.all.snrSum
    counts.snrCount = result.counts.all.snrCount
    errors.snrSum = result.errors.all.snrSum
    errors.snrCount = result.errors.all.snrCount
    result.counts.all = counts
    result.errors.all = errors

func foldChange*(action: JobFoldAction; incoming: Table[int, int64]; owner = JobStoredRow();
    oldBins: openArray[int] = []): Table[int, JobBinChange] =
  ## The signed change of each stored bin. For `jfaReplace`, `owner` is the owner
  ## row before the replacement and `oldBins` the bin of each call of the
  ## replaced file, negative for a call without one. A call without a bin still
  ## carries its share, under that negative key, counted as not binned. Nothing
  ## is clamped: a bin keeps a signed estimated balance. Bins with no change are
  ## not listed.
  if action == jfaSkip:
    return
  if action == jfaReplace:
    for position, bin in oldBins:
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
