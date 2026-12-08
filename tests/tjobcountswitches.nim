## The R and S switches of an add and the signed row changes they give.
## Seen to fail when: bytes already taken, or already counted, were counted
## again; an unreached row was written or a row was reset twice; a share larger
## than the row was left on it; a figure past the 64-bit or finite range was
## accepted; a share was told exact with other calls, with an error or from a
## total that is not one per call; a share was split over the expected slots
## instead of the calls; a second different file of an overwrite selection
## replaced the owner; a call with no bin was dropped from the fold;
## a fold change was not netted or listed nothing; a sum
## was divided by no traces; an uncertain aggregate was rebuilt from its parts.

import std/[assertions, options, tables]
import viewSEG/core/components
import viewSEG/core/qualityreport
import viewSEG/core/records/[jobcounterrors, jobcountrows, jobcountswitches]
from viewSEG/core/records/queries import ContentId

const
  Old = ContentId(7)
  New = ContentId(8)

func row(expected, loaded: int64; rms = 0.0): JobCountRow =
  ## A one-component row: each loaded station gave one live trace.
  result = JobCountRow(expected: expected, loaded: loaded)
  let traces = JobTraceCounts(traces: loaded, nonKilled: loaded, rmsCount: loaded,
    rmsSum: rms * loaded.float64)
  result.all = traces
  result.components[ckVertical] = traces

func after(stored: JobStoredRow; action: JobRowAction; incoming: JobCountRow;
    share = JobShare()): JobStoredRow =
  stored.applied(rowChange(stored, action, incoming, share))

proc main*() =
  block everyFieldHasAnError:
    # The row arithmetic pairs counts and errors by name.
    for name, _ in JobTraceCounts().fieldPairs:
      var found = false
      for other, _ in JobTraceErrors().fieldPairs:
        if name == other: found = true
      doAssert found, name

  block defaults:
    doAssert defaultSwitches(jgkShot) == JobSwitches(receivers: jswAppend, sources: jswOverwrite)
    doAssert defaultSwitches(jgkReceiver) ==
      JobSwitches(receivers: jswOverwrite, sources: jswAppend)

  block allSwitchPairs:
    for kind in JobGatherKind:
      for receivers in JobSwitch:
        for sources in JobSwitch:
          let switches = JobSwitches(receivers: receivers, sources: sources)
          let owned = if kind == jgkShot: sources else: receivers
          let other = if kind == jgkShot: receivers else: sources
          let write = if owned == jswOverwrite: jraSet else: jraAdd
          doAssert ownerSwitch(kind, switches) == owned
          doAssert destinationSwitch(kind, switches) == other
          doAssert decide(kind, switches, none(ContentId), New) ==
            JobDecision(class: jfcNew, owner: write, destinations: true, fold: jfaAdd)
          # The same bytes: only an overwrite of the other side repairs from them.
          doAssert decide(kind, switches, some(Old), Old) ==
            JobDecision(class: jfcDuplicate, destinations: other == jswOverwrite)
          # Other bytes, whatever their counts.
          let changed = decide(kind, switches, some(Old), New)
          if owned == jswOverwrite:
            doAssert changed == JobDecision(class: jfcReplace, owner: jraSet,
              destinations: true, debit: other == jswAppend, fold: jfaReplace)
          else:
            doAssert changed == JobDecision(class: jfcAppend, owner: jraAdd,
              destinations: true, fold: jfaAdd)
          doAssert decide(kind, switches, some(Old), Old, taken = true) ==
            JobDecision(class: jfcDuplicate), "consumed once in a selection"
          doAssert decide(kind, switches, some(Old), Old, freshFold = true).fold == jfaAdd
          doAssert decide(kind, switches, some(Old), New, freshFold = true).fold == jfaAdd

  block laterFileAdds:
    # A gather split over two files, one overwrite selection: the second adds.
    for kind in JobGatherKind:
      let switches = defaultSwitches(kind)
      let second = decide(kind, switches, some(Old), New, reached = true)
      doAssert second == JobDecision(class: jfcAppend, owner: jraAdd,
        destinations: true, fold: jfaAdd),
        "a later file of an overwrite selection replaces the owner"
      doAssert decide(kind, switches, some(Old), Old, reached = true).class == jfcDuplicate,
        "known bytes are counted again"
      doAssert decide(kind, switches, none(ContentId), New, reached = true).owner == jraAdd,
        "a later file sets an owner the selection already opened"
      let first = decide(kind, switches, some(Old), New)
      doAssert first.class == jfcReplace and first.owner == jraSet

  block reach:
    doAssert destinationAction(jswOverwrite, inFile = false, reached = false) == jraKeep
    doAssert destinationAction(jswAppend, inFile = false, reached = true) == jraKeep
    doAssert destinationAction(jswOverwrite, inFile = true, reached = false) == jraSet
    doAssert destinationAction(jswOverwrite, inFile = true, reached = true) == jraAdd
    doAssert destinationAction(jswAppend, inFile = true, reached = false) == jraAdd

  block signedChanges:
    var stored = cleanRow(row(10, 8))
    stored.errors.loaded = 2
    let set = rowChange(stored, jraSet, row(10, 5))
    doAssert set.counts.loaded == -3 and set.errors.loaded == -2
    doAssert stored.applied(set) == cleanRow(row(10, 5))
    # A called station with nothing present is still repaired.
    doAssert stored.after(jraSet, row(1, 0)) == cleanRow(row(1, 0))
    let added = stored.after(jraAdd, row(1, 1))
    doAssert added.counts.expected == 11 and added.counts.loaded == 9
    doAssert added.errors.loaded == 2
    doAssert rowChange(stored, jraKeep, row(1, 1)) == JobRowChange()

  block fullReplacement:
    # Three called, three supplied: each destination loses exactly its one.
    let owner = cleanRow(row(3, 3))
    for position in 0 ..< 3:
      let share = oldShare(owner, 3, position)
      doAssert share.counts == row(1, 1) and share.errors == JobRowErrors()
      let stored = cleanRow(row(5, 4))
      doAssert stored.after(jraAdd, row(1, 1), share) == stored, "net change is nothing"

  block fourComponents:
    var counts = JobCountRow(expected: 2, loaded: 2)
    for kind in ckHydrophone .. ckCrossline:
      counts.components[kind] = JobTraceCounts(traces: 2, nonKilled: 2)
    counts.all = JobTraceCounts(traces: 8, nonKilled: 8)
    let share = oldShare(cleanRow(counts), 2, 1)
    doAssert share.counts.all.traces == 4 and share.errors == JobRowErrors()

  block unclassified:
    # A code outside the named groups: the aggregate is split by its own total.
    var counts = JobCountRow(expected: 2, loaded: 2)
    counts.all = JobTraceCounts(traces: 2, nonKilled: 2)
    let share = oldShare(cleanRow(counts), 2, 0)
    doAssert share.counts.all.traces == 1 and share.errors == JobRowErrors()

  block partialReplacement:
    var owner = cleanRow(row(4, 2, rms = 3))
    owner.counts.all.faults[qfSpiky] = 1
    owner.counts.components[ckVertical].faults[qfSpiky] = 1
    var loaded, spiky = 0'i64
    var sum = 0.0
    for position in 0 ..< 4:
      let share = oldShare(owner, 4, position)
      loaded += share.counts.loaded
      spiky += share.counts.all.faults[qfSpiky]
      sum += share.counts.all.rmsSum
      doAssert share.errors.loaded == 0.5 and share.errors.all.faults[qfSpiky] == 0.25
      doAssert share.errors.expected == 0 and share.errors.all.rmsSum == 1.5
      doAssert share.counts.all.rmsSum == 3.0 * share.counts.all.rmsCount.float64
    doAssert loaded == 2 and spiky == 1 and sum == 6, "the old file comes off once"

  block sharesSumToTheOwner:
    # The calls it is given add back to the owner, not the expected slots.
    proc summed(owner: JobStoredRow; calls: int): JobCountRow =
      var acc = JobStoredRow()
      for position in 0 ..< calls:
        acc = acc.applied(JobRowChange(counts: oldShare(owner, calls, position).counts))
      acc.counts
    doAssert summed(cleanRow(row(3, 3)), 2) == row(3, 3), "calls 2, expected 3 takes off 2 of 3"
    doAssert summed(cleanRow(row(2, 2)), 4) == row(2, 2), "calls 4, expected 2 takes off 4"

  block notDetermined:
    # A new plan calls another number of stations than the old figures counted.
    doAssert oldShare(cleanRow(row(3, 3)), 2, 0).errors.loaded == 1
    var uncertain = cleanRow(row(3, 3))
    uncertain.errors.loaded = 1.5
    doAssert oldShare(uncertain, 3, 0).errors.loaded == 1.5
    # Full presence says nothing about which RMS was whose, except with one call.
    doAssert oldShare(cleanRow(row(2, 2, rms = 5)), 2, 0).errors.all.rmsSum == 5
    doAssert oldShare(cleanRow(row(1, 1, rms = 5)), 1, 0).errors.all.rmsSum == 0

  block nothingSupplied:
    let owner = cleanRow(row(2, 0))
    doAssert oldShare(owner, 2, 0).counts.all.rmsSum == 0
    doAssert foldChange(jfaReplace, initTable[int, int64](), owner, [4, 5]).len == 0

  block uncertainAggregate:
    var owner = cleanRow(row(2, 2))
    owner.errors.all.traces = 1
    doAssert oldShare(owner, 2, 0).errors.all.traces == 1.5

  block noRate:
    let share = oldShare(JobStoredRow(), 2, 0)
    doAssert share.counts == JobCountRow()
    doAssert share.errors.loaded == 1 and share.errors.expected == 1

  block partialFileComesOff:
    # Shot calls A and B, a trace only at A. The whole loaded unit falls on B,
    # which holds none: it still comes off, so the two rows sum to what they
    # were before the file.
    let owner = cleanRow(row(2, 1))
    var a = cleanRow(row(1, 1))
    var b = cleanRow(row(1, 0))
    a = a.after(jraAdd, JobCountRow(), oldShare(owner, 2, 0))
    b = b.after(jraAdd, JobCountRow(), oldShare(owner, 2, 1))
    doAssert a.counts.loaded + b.counts.loaded == 0, "loaded taken off is 0 and A stays 1"
    doAssert a.counts.all.nonKilled + b.counts.all.nonKilled == 0
    doAssert a.errors.loaded == 0.5 and b.errors.loaded == 0.5

  block neverBelowEmpty:
    # The row holds less than the share: the share still comes off, signed.
    var share = oldShare(cleanRow(row(1, 1, rms = 9)), 1, 0)
    share.errors.loaded = 1
    let stored = cleanRow(row(1, 0))
    let emptied = stored.after(jraAdd, JobCountRow(), share)
    doAssert emptied.counts.loaded == -1 and emptied.counts.all.rmsSum == -9
    doAssert emptied.counts.expected == 0 and emptied.errors.loaded == 1
    # The debit is the credited sum, not whatever mean the row holds.
    let last = cleanRow(row(1, 1, rms = 12)).after(jraAdd, JobCountRow(),
      oldShare(cleanRow(row(1, 1, rms = 9)), 1, 0))
    doAssert last.counts.all.rmsSum == 3 and last.counts.components[ckVertical].rmsSum == 3

  block range:
    var big = cleanRow(JobCountRow(loaded: high(int64)))
    doAssertRaises(ValueError):
      discard big.after(jraAdd, JobCountRow(loaded: 1))
    big.counts.loaded = low(int64)
    doAssertRaises(ValueError):
      discard rowChange(big, jraSet, JobCountRow(loaded: 1))
    var loud = JobStoredRow()
    loud.counts.all.rmsSum = 1e308
    var more = JobCountRow()
    more.all.rmsSum = 1e308
    doAssertRaises(ValueError):
      discard loud.after(jraAdd, more)

  block addThenRemoveRestores:
    # Random small sequences. After every added file is removed, row and fold
    # totals are the start again. An exact file also leaves the errors there.
    # A call without a bin, a share larger than the station, and a call count
    # other than expected must not lose a unit.
    var seed = 0xC0FFEE'u32
    proc next(n: int): int =
      seed = seed * 1664525'u32 + 1013904223'u32
      int((seed shr 8) mod uint32(n))
    for trial in 0 ..< 40:
      let nCalls = 1 + next(4)
      let expected = 1 + next(4)
      let loaded = next(min(expected, nCalls) + 1)
      var credits = newSeq[JobCountRow](nCalls)
      credits[0].expected = expected
      for i in 0 ..< loaded:
        let at = i mod nCalls
        credits[at].loaded += 1
        credits[at].all.traces += 1
        credits[at].all.nonKilled += 1
        credits[at].components[ckVertical].traces += 1
        credits[at].components[ckVertical].nonKilled += 1
      var ownerCounts = JobCountRow()
      for credit in credits:
        ownerCounts = JobStoredRow(counts: ownerCounts).applied(
          JobRowChange(counts: credit)).counts
      let owner = cleanRow(ownerCounts)
      var stations = newSeq[JobStoredRow](nCalls)
      var bins = newSeq[int](nCalls)
      var fold: Table[int, int64]
      for i, credit in credits:
        stations[i] = cleanRow(credit)
        bins[i] = if next(3) == 0: -1 else: next(5)
        if credit.all.nonKilled > 0:
          fold[bins[i]] = fold.getOrDefault(bins[i]) + credit.all.nonKilled
      for i in 0 ..< nCalls:
        stations[i] = stations[i].after(jraAdd, JobCountRow(), oldShare(owner, nCalls, i))
      for bin, change in foldChange(jfaReplace, initTable[int, int64](), owner, bins):
        fold[bin] = fold.getOrDefault(bin) + change.fold
      var left = JobStoredRow()
      for station in stations:
        left = left.applied(JobRowChange(counts: station.counts))
      doAssert left.counts == JobCountRow(), "trial " & $trial & " rows left"
      var foldLeft = 0'i64
      for _, n in fold:
        foldLeft += n
      doAssert foldLeft == 0, "trial " & $trial & " fold left " & $foldLeft
    # Every call holds one and is binned: rows, fold and errors return to zero.
    let calls = 3
    var exact = newSeq[JobStoredRow](calls)
    var exactFold: Table[int, int64]
    var exactBins = newSeq[int](calls)
    for i in 0 ..< calls:
      exact[i] = cleanRow(row(1, 1))
      exactBins[i] = i + 2
      exactFold[exactBins[i]] = 1
    let full = cleanRow(row(calls, calls))
    for i in 0 ..< calls:
      exact[i] = exact[i].after(jraAdd, JobCountRow(), oldShare(full, calls, i))
      doAssert exact[i] == JobStoredRow(), "exact remove left a row"
    for bin, change in foldChange(jfaReplace, initTable[int, int64](), full, exactBins):
      exactFold[bin] = exactFold.getOrDefault(bin) + change.fold
      doAssert change.error == 0, "exact remove charged an error"
    for _, n in exactFold:
      doAssert n == 0, "exact remove left fold"

  block fold:
    let incoming = {4: 1'i64, 5: 1'i64}.toTable
    doAssert foldChange(jfaSkip, incoming).len == 0
    doAssert foldChange(jfaAdd, incoming, cleanRow(row(1, 1)), [4]) ==
      {4: JobBinChange(fold: 1), 5: JobBinChange(fold: 1)}.toTable
    # Same plan, fully supplied: the replaced bins net out.
    doAssert foldChange(jfaReplace, incoming, cleanRow(row(2, 2)), [4, 5]).len == 0
    # Half supplied: one unit comes off, both bins carry the doubt. The call
    # without a bin still takes its part.
    doAssert foldChange(jfaReplace, initTable[int, int64](), cleanRow(row(2, 1)), [4, 5]) ==
      {4: JobBinChange(error: 0.5), 5: JobBinChange(fold: -1, error: 0.5)}.toTable
    doAssert foldChange(jfaReplace, initTable[int, int64](), cleanRow(row(2, 2)), [-1, 5]) ==
      {-1: JobBinChange(fold: -1), 5: JobBinChange(fold: -1)}.toTable
    # One live trace, the second call not binned: its unit and its doubt stay.
    let partial = foldChange(jfaReplace, initTable[int, int64](), cleanRow(row(2, 1)), [5, -1])
    var foldSum = 0'i64
    var err = 0.0
    for _, change in partial:
      foldSum += change.fold
      err += change.error
    doAssert foldSum == -1, "fold delta 0"
    doAssert err == 1.0, "error 0.5 not 1"
    doAssert partial[-1] == JobBinChange(fold: -1, error: 0.5)
    doAssert partial[5] == JobBinChange(error: 0.5)

when isMainModule:
  main()
