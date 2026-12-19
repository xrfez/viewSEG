## The R and S switches of an add and the signed row changes they give.
##
## Seen to fail when: bytes already taken, or already counted, were counted
## again; an unreached row was written or a row was reset twice; a share larger
## than the row was left on it; a figure past the 64-bit or finite range was
## accepted; a share was told exact with other calls, with an error or from a
## total that is not one per call; a share was split over the expected slots
## instead of the calls; a second different file of an overwrite selection
## replaced the owner; a stored file was skipped although the add lacked
## another file of its row; a new file replaced a row whose files the add all
## holds; the second file of a new or replacing add set the row again; a file
## left out of the list of its add made a replacement; a second file of an
## owner counted its called pairs again, on the owner or on a called row, or a
## row reset by a part lost them; a later file of the same shot added to the
## earlier one, or the earlier one was left on the rows and bins its add had
## written; a call with no bin was
## dropped from the fold;
## a fold change was not netted or listed nothing; a sum
## was divided by no traces; an uncertain aggregate was rebuilt from its parts;
## the SNR sum's error charged from the signed sum alone ("a cancelling SNR sum
## was charged 0.0").
## Without splitting signed SNR by measured count a replacement debited the full
## sum on each call. Rebuilding All from the axes lost the node's measurement
## and its error. Treating SNR uncertainty as a trace error changed the trace charge.
## Without the weight check a zero weight gave an invalid share. Without the
## one-call check an exact replacement was charged.
## Charging signed SNR instead of the stored absolute dB missed opposite-sign exposure.

import std/[algorithm, assertions, options, os, tables]
from parseSEG import SurveyGeometry, SpsFile, SpsRelation, StationKey, TraceKeys, tsLive, addSps,
  stationKey, hash, `==`
import viewSEG/core/[components, qualityreport, shotfollow, shotlog]
import viewSEG/core/records/[jobcounterrors, jobcountrows, jobcountswitches]
from viewSEG/core/records/queries import ContentId, `==`, `$`

const
  Old = ContentId(7)
  New = ContentId(8)
  X = ContentId(1) ## day 1 of a receiver
  B = ContentId(2) ## day 2
  C = ContentId(3)
  Y = ContentId(4)
  Ids = [X, B, C, Y]

type
  Files = array[4, int] ## How many times each of `Ids` is counted in.

  Model = object           ## One owner row and the rows of the other side it calls.
    row, others: Files
    held: seq[ContentId]   ## the files the store holds for the owner
    reached: bool          ## an earlier file of the add reached the other side
    debits: int
    plans, otherPlans: int ## times the owner's called pairs are in the row and the other side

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

func only(i: int): Files =
  result[i] = 1

proc take(m: var Model; other: JobSwitch; i: int; d: JobDecision) =
  ## Commit file `i` of `Ids` the way its decision says.
  let before = m.row
  case d.owner
  of jraKeep:
    discard
  of jraSet:
    m.row = only(i)
    m.held = @[Ids[i]]
    m.plans = 1
  of jraAdd, jraAddPart:
    inc m.row[i]
    m.held.add Ids[i]
    if d.owner == jraAdd: inc m.plans
  if d.debit:
    inc m.debits
    dec m.otherPlans
    for j, n in before:
      m.others[j] -= n
  if d.destinations:
    case destinationAction(other, inFile = true, m.reached, d.called)
    of jraKeep:
      discard
    of jraSet:
      m.others = only(i)
      m.otherPlans = 1
    of jraAdd:
      inc m.others[i]
      inc m.otherPlans
    of jraAddPart:
      inc m.others[i]
    m.reached = true

proc main*() =
  block everyFieldHasAnError:
    # The row arithmetic pairs counts and errors by name. The absolute dB tally
    # supplies the exposure for the signed sum's error.
    for name, _ in JobTraceCounts().fieldPairs:
      when name != "snrAbsSum":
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
          doAssert decide(kind, switches, [], [New], New) == JobDecision(class: jfcNew,
            owner: write, destinations: true, called: true, fold: jfaAdd)
          # The same bytes: only an overwrite of the other side repairs from them.
          doAssert decide(kind, switches, [Old], [Old], Old) == JobDecision(class: jfcDuplicate,
            destinations: other == jswOverwrite, called: other == jswOverwrite)
          # Other bytes, whatever their counts.
          let changed = decide(kind, switches, [Old], [New], New)
          if owned == jswOverwrite:
            doAssert changed == JobDecision(class: jfcReplace, owner: jraSet,
              destinations: true, called: true, debit: other == jswAppend, fold: jfaReplace)
          else:
            # More data of an owner the row already counts: its called pairs are in.
            doAssert changed == JobDecision(class: jfcAppend, owner: jraAddPart,
              destinations: true, called: other == jswOverwrite, fold: jfaAdd),
              "an appended file counts the called pairs of its owner again"
          doAssert decide(kind, switches, [Old], [Old], Old, earlier = [Old]) ==
            JobDecision(class: jfcDuplicate), "consumed once in a selection"
          doAssert decide(kind, switches, [Old], [Old], Old, freshFold = true).fold == jfaAdd
          doAssert decide(kind, switches, [Old], [New], New, freshFold = true).fold == jfaAdd

  block fileSets:
    # One receiver over several files, the default switches (R overwrite, S append).
    let switches = defaultSwitches(jgkReceiver)
    let skip = JobDecision(class: jfcDuplicate)
    let add = JobDecision(class: jfcAppend, owner: jraAddPart, destinations: true, fold: jfaAdd)
    let replace = JobDecision(class: jfcReplace, owner: jraSet, destinations: true, called: true,
      debit: true, fold: jfaReplace)
    # Day 1 is loaded and the folder of both days is added, in either order.
    doAssert decide(jgkReceiver, switches, [X], [X, B], X) == skip, "day 1 is read again"
    doAssert decide(jgkReceiver, switches, [X], [X, B], B, earlier = [X]) == add,
      "day 2 replaces day 1"
    doAssert decide(jgkReceiver, switches, [X], [X, B], B) == add, "day 2 first replaces day 1"
    doAssert decide(jgkReceiver, switches, [X], [X, B], X, earlier = [B]) == skip,
      "day 1 is added twice"
    for file in [X, B]:
      doAssert decide(jgkReceiver, switches, [X, B], [B, X], file) == skip,
        "the same set is counted again"
    for file in [X, B]:
      doAssert decide(jgkReceiver, switches, [X, B], [X, B, C], file) == skip
    doAssert decide(jgkReceiver, switches, [X, B], [X, B, C], C) == add,
      "a grown set is not added to"
    doAssert decide(jgkReceiver, switches, [X, B], [B], B) == replace,
      "a part of the stored set alone is skipped as known"
    # The add lacks a stored file: the first decided replaces, whichever it is.
    for (first, second) in [(X, B), (B, X)]:
      doAssert decide(jgkReceiver, switches, [X, Y], [X, B], first) == replace
      for stored in [@[X, Y], @[first]]:
        doAssert decide(jgkReceiver, switches, stored, [X, B], second, earlier = [first]) == add,
          "the second file of a replacing add replaces again or is skipped"
    doAssert decide(jgkReceiver, switches, [], [X, B], B, earlier = [X]) == add,
      "the second file of a new owner sets it again"
    doAssert decide(jgkReceiver, switches, [X, B], [X], B) == skip,
      "the file does not count as one of its add"

  block everyOrder:
    # Every stored set against every add, in every order, with the stored set
    # read once before the add or again before each file.
    for kind in JobGatherKind:
      for receivers in JobSwitch:
        for sources in JobSwitch:
          let switches = JobSwitches(receivers: receivers, sources: sources)
          let owned = ownerSwitch(kind, switches)
          let other = destinationSwitch(kind, switches)
          for storedMask in 0 ..< 8:
            for addMask in 1 ..< 16:
              var stored, adding: seq[ContentId]
              var order: seq[int]
              var start, added: Files
              var lacks = false
              for i in 0 ..< 4:
                let inAdd = (addMask shr i and 1) == 1
                if inAdd:
                  adding.add Ids[i]
                  order.add i
                  added[i] = 1
                if (storedMask shr i and 1) == 1:
                  stored.add Ids[i]
                  start[i] = 1
                  if not inAdd: lacks = true
              var both = added
              for i, n in start:
                both[i] = max(both[i], n)
              while true:
                let where = $kind & " " & $switches & " stored " & $stored & " order " & $order
                var decisions: array[bool, seq[JobDecision]]
                for live in [false, true]:
                  var m = Model(row: start, others: start, held: stored,
                    plans: ord(stored.len > 0), otherPlans: ord(stored.len > 0))
                  var earlier: seq[ContentId]
                  for i in order:
                    let d = decide(kind, switches, (if live: m.held else: stored), adding, Ids[i],
                      earlier)
                    decisions[live].add d
                    m.take(other, i, d)
                    earlier.add Ids[i]
                  if owned == jswAppend:
                    doAssert m.row == both, "an appended row lost or repeated a file: " & where
                  elif kind == jgkReceiver:
                    doAssert m.row == added, "the row is not the sum of the add: " & where
                    doAssert m.debits == ord(other == jswAppend and lacks),
                      "the old share does not come off once: " & where
                  else:
                    doAssert m.row == only(order[^1]), "a shot is not its last file: " & where
                  if other == jswAppend or (kind == jgkShot and owned == jswOverwrite):
                    doAssert m.others == m.row, "the other side differs from the row: " & where
                  else:
                    doAssert m.others == added, "the reset side is not the add: " & where
                  doAssert m.plans == 1, "the row counts its called pairs " & $m.plans &
                    " times: " & where
                  doAssert m.otherPlans == 1, "the other side counts the called pairs " &
                    $m.otherPlans & " times: " & where
                doAssert decisions[false] == decisions[true],
                  "the stored set read before the add decides otherwise: " & where
                if not order.nextPermutation: break

  block shotFileOverwrites:
    # The sum within an add is for receivers. A shot keeps its last file.
    let switches = defaultSwitches(jgkShot)
    let replace = JobDecision(class: jfcReplace, owner: jraSet, destinations: true, called: true,
      debit: true, fold: jfaReplace)
    doAssert decide(jgkShot, switches, [Old], [New, C], C, earlier = [New]) == replace,
      "a later file of the same shot adds to the earlier one"
    doAssert decide(jgkShot, switches, [], [New, C], C, earlier = [New]) == replace,
      "a later file of a new shot adds to the earlier one"
    doAssert decide(jgkReceiver, defaultSwitches(jgkReceiver), [Old], [New, C], C,
      earlier = [New]).class == jfcAppend
    # Stored bytes after another file of the add: the row is not them any more.
    doAssert decide(jgkShot, switches, [X], [X, B], X).class == jfcDuplicate
    doAssert decide(jgkShot, switches, [X], [X, B], X, earlier = [B]) == replace,
      "a stored file is skipped after another file replaced it"
    doAssert decide(jgkShot, switches, [X, B], [X], X) == replace,
      "one file of a shot that mixes two is skipped as known"
    # Both sides overwritten: the receivers were reset by the earlier file and
    # hold its share, and the fold being rebuilt holds its bins.
    let both = JobSwitches(receivers: jswOverwrite, sources: jswOverwrite)
    doAssert not decide(jgkShot, both, [Old], [New, C], New).debit
    doAssert decide(jgkShot, both, [Old], [New, C], C, earlier = [New]).debit,
      "the share of a replaced earlier file stays on the rows this add reset"
    doAssert decide(jgkShot, both, [Old], [New, C], New, freshFold = true).fold == jfaAdd
    doAssert decide(jgkShot, both, [Old], [New, C], C, earlier = [New], freshFold = true).fold ==
      jfaReplace, "the bins of a replaced earlier file stay in the rebuilt fold"
    # Appended shots still add up.
    let append = JobSwitches(receivers: jswAppend, sources: jswAppend)
    doAssert decide(jgkShot, append, [Old], [New, C], C, earlier = [New]).owner == jraAddPart

  block expectedOncePerReceiver:
    # Ten called shots, four recorded on day 1 and six on day 2 (D475). Each
    # file carries the whole plan. The receiver and every shot count it once.
    const Shots = 10
    let receiver = stationKey(20, 1, 0)
    var shots: seq[Shot]
    for i in 1 .. Shots:
      shots.add Shot(timeUtcUs: some(int64(i) * 1_000_000), sourceLine: 5,
        shotPoint: float64(i), fileNumber: some(int64(i)))
    let plan = initJobCountPlan(ShotView(rows: shots), [receiver], true)
    var o = SurveyGeometry()
    o.addSps(SpsFile(relations: @[SpsRelation(recordType: 'O', fieldRecord: 7,
      recordIncrement: 1, srcLine: 20, srcPoint: 1, srcIndex: 1, fromChannel: 1,
      toChannel: Shots, channelIncrement: 1, rcvLine: 5, fromReceiver: 1,
      toReceiver: float64(Shots), rcvIndex: 1)]))

    proc day(path: string; first, last: int): JobCountRows =
      var traces: seq[JobTraceObservation]
      for i in first .. last:
        traces.add JobTraceObservation(keys: TraceKeys(srcLine: 5, srcPoint: float64(i),
          rcvLine: 20, rcvPoint: 1, status: tsLive, sensorType: 2, component: 2),
          shot: queryOfKeys(some(int64(i) * 1_000_000), true, float64(i), 5, float64(i), 1))
      var b = initJobCountBuild(path, getTempDir())
      b.addReceiverGather(plan, o, receiver, traces)
      b.finishJobCountRows(plan)

    let days = [day("day1.sgy", 1, 4), day("day2.sgy", 5, Shots)]
    for i, loaded in [4'i64, 6]:
      let counts = days[i].receivers[receiver]
      doAssert counts.expected == Shots and counts.loaded == loaded and
        counts.all.traces == loaded, "a file carries the whole plan"
      doAssert days[i].sources.len == Shots
    let switches = defaultSwitches(jgkReceiver)
    for order in [[0, 1], [1, 0]]:
      var owner: JobStoredRow
      var sources: Table[int64, JobStoredRow]
      var held: seq[ContentId]
      for i in order:
        let d = decide(jgkReceiver, switches, held, [X, B], Ids[i], held)
        owner = owner.after(d.owner, days[i].receivers[receiver])
        for shot in 1 .. Shots:
          let time = int64(shot) * 1_000_000
          if time notin days[i].sources: continue
          let counts = days[i].sources[time]
          let action = destinationAction(switches.sources, inFile = true,
            reached = time in sources, d.called)
          sources[time] = sources.getOrDefault(time).after(action, counts)
        held.add Ids[i]
      doAssert owner.counts.expected == Shots,
        "a receiver over two files expects " & $owner.counts.expected & " of " & $Shots
      doAssert owner.counts.loaded == Shots and owner.counts.all.traces == Shots
      doAssert owner.errors == JobRowErrors() and sources.len == Shots
      for time, stored in sources:
        doAssert stored.counts.expected == 1, "a called shot expects its receiver " &
          $stored.counts.expected & " times"
        doAssert stored.counts.loaded == 1 and stored.errors == JobRowErrors()
    # The whole job again with both sides overwritten: the reset shots take the
    # plan from the receiver's first file, known bytes or not.
    block:
      let both = JobSwitches(receivers: jswOverwrite, sources: jswOverwrite)
      var sources: Table[int64, JobStoredRow]
      var earlier: seq[ContentId]
      for i in 0 .. 1:
        let d = decide(jgkReceiver, both, [X, B], [X, B], Ids[i], earlier)
        doAssert d.owner == jraKeep and d.destinations
        for shot in 1 .. Shots:
          let time = int64(shot) * 1_000_000
          if time notin days[i].sources: continue
          let counts = days[i].sources[time]
          let action = destinationAction(jswOverwrite, inFile = true, reached = time in sources,
            d.called)
          sources[time] = sources.getOrDefault(time).after(action, counts)
        earlier.add Ids[i]
      for time, stored in sources:
        doAssert stored.counts.expected == 1, "a rebuilt shot expects its receiver " &
          $stored.counts.expected & " times"
        doAssert stored.counts.loaded == 1

  block reach:
    doAssert destinationAction(jswOverwrite, inFile = false, reached = false) == jraKeep
    doAssert destinationAction(jswAppend, inFile = false, reached = true) == jraKeep
    doAssert destinationAction(jswOverwrite, inFile = true, reached = false) == jraSet
    doAssert destinationAction(jswOverwrite, inFile = true, reached = true) == jraAdd
    doAssert destinationAction(jswAppend, inFile = true, reached = false) == jraAdd
    # A part adds what it saw. A row reset by this file still takes it whole.
    doAssert destinationAction(jswAppend, inFile = true, reached = false, called = false) ==
      jraAddPart
    doAssert destinationAction(jswOverwrite, inFile = true, reached = true, called = false) ==
      jraAddPart
    doAssert destinationAction(jswOverwrite, inFile = true, reached = false, called = false) ==
      jraSet, "a reset row loses the called pairs of the file that resets it"
    doAssert destinationAction(jswAppend, inFile = false, reached = true, called = false) == jraKeep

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
    let part = stored.after(jraAddPart, row(1, 1))
    doAssert part.counts.expected == 10 and part.counts.loaded == 9, "a part is expected again"
    doAssert part.counts.all == added.counts.all and part.errors == added.errors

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

  block snrWithoutWeight:
    var owner = cleanRow(row(1, 1))
    owner.counts.all.snrSum = -0.5
    let share = oldShare(owner, 1, 0)
    doAssert share.counts.all.snrSum == 0, "split SNR without weight"
    owner.counts.all.snrCount = 1
    let exact = oldShare(owner, 1, 0)
    doAssert exact.errors.all.snrSum == 0, "charged exact SNR"

  block snrDoesNotChangeOtherFigures:
    var owner = cleanRow(JobCountRow(expected: 2, loaded: 2))
    owner.counts.all = JobTraceCounts(traces: 4, nonKilled: 4)
    for kind in [ckHydrophone, ckVertical]:
      owner.counts.components[kind] = JobTraceCounts(traces: 2, nonKilled: 2)
    owner.errors.all.snrSum = 0.5
    let share = oldShare(owner, 2, 0)
    doAssert share.errors.all.traces == 0, "SNR changed the trace error"
    doAssert share.errors.all.snrSum == 0.25, "lost SNR error"

  block signedSnrShares:
    var owner = cleanRow(row(4, 4, rms = 2))
    owner.counts.all.snrSum = -7.5
    owner.counts.all.snrCount = 3
    owner.counts.all.snrAbsSum = 7.5
    owner.counts.components[ckVertical].snrSum = -2.5
    owner.counts.components[ckVertical].snrCount = 1
    owner.counts.components[ckVertical].snrAbsSum = 2.5
    for i in 0..1:
      let share = oldShare(owner, 2, i)
      let axis = share.counts.components[ckVertical]
      doAssert axis.snrCount == i and axis.snrSum == -2.5 * i.float64,
        "a component lost the SNR weight"
      doAssert axis.snrAbsSum == 2.5 * i.float64, "a component lost its SNR magnitude"
      doAssert share.errors.components[ckVertical].snrSum == 0.625
      doAssert share.counts.all.snrCount == i + 1 and
        share.counts.all.snrSum == -2.5 * (i + 1).float64, "All lost node SNR"
      doAssert share.counts.all.snrAbsSum == 2.5 * (i + 1).float64,
        "All lost its SNR magnitude"
      doAssert share.errors.all.snrCount == 0.75 and share.errors.all.snrSum == 1.875
    owner.errors.all.snrSum = 0.5
    owner.errors.all.snrCount = 0.125
    let charged = oldShare(owner, 2, 1)
    doAssert charged.errors.all.snrSum == 2.0 and charged.errors.all.snrCount == 0.78125
    var single = cleanRow(row(1, 1))
    single.counts.all.snrSum = -2.5
    single.counts.all.snrCount = 1
    single.counts.all.snrAbsSum = 2.5
    let exact = oldShare(single, 1, 0)
    doAssert exact.counts == single.counts and exact.errors == JobRowErrors(),
      "one measured node did not come off exactly"

  block cancellingSnrIsCharged:
    # Substituting the signed sum for the magnitude made opposite signs cancel the charge.
    for (positive, negative) in [(1.0, -1.0), (10.0, -10.0), (20.0, -20.0), (10.0, -9.5)]:
      let sum = positive + negative
      let magnitude = positive - negative
      var owner = cleanRow(row(2, 2))
      owner.counts.all.snrSum = sum
      owner.counts.all.snrCount = 2
      owner.counts.all.snrAbsSum = magnitude
      for position in 0..1:
        let share = oldShare(owner, 2, position)
        doAssert share.counts.all.snrSum == sum / 2 and share.counts.all.snrCount == 1
        doAssert share.counts.all.snrAbsSum == magnitude / 2
        doAssert share.errors.all.snrSum == magnitude / 2, "a cancelling SNR sum was charged " &
          $share.errors.all.snrSum
    var estimate = cleanRow(row(2, 2))
    estimate.counts.all.snrAbsSum = -12.0
    estimate.counts.all.snrCount = 2
    doAssert oldShare(estimate, 2, 0).errors.all.snrSum == 6,
      "an estimated SNR balance reduced the error"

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
