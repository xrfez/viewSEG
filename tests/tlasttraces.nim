## The traces selected last (`core/app/lasttraces`): found again in another record by the pure
## `findIn`, kept by every command that selects, and answered once per plot by the follow
## (`followLast`), without any window.
## Treating a stale id as an empty replacement forgot the trace after its file closed.
##
## Three records of 24 channels: the first has stations 101 to 124, the second none, the
## third 102 to 125 (so its channel 12 is another station than the first record's). Then a
## file with no trace, the first file again, and that file reopened.
##
## Seen to fail: with the channel taken where the record has stations, "the station became
## its channel"; with the plot's own traces searched alone (`findIn`'s pass over the record
## taken out), "a trace the plot hides was said not to be in the record";
## without skipping answered keys, "a matched pilot was named missing";
## with a selection taken from another record, "no stations: the same channel";
## with the component left out of a shot's key, "another component of the shot"; with the
## channel set, then the scan type, left out of a channel's key, "a channel of another set" and
## "a channel of another scan type"; with shown indices checked only against the file, "a trace
## outside the record answered"; with the gather of an empty file not checked
## (`gatherOrder`), an `IndexDefect` at "a file with no trace";
## with a record that has a selection of its own still searched (`lastIn`), "the record
## with the selection was searched"; with the answer worked out at every follow
## (`answered` false), "a hover searched the record";
## with `keepSelected` taken out of the select command, of Alt + arrow
## (`stepTrace`) and of show trace, "the click was not kept", "Alt + arrow was not kept" and
## "show trace was not kept"; with Esc clearing the selection alone, "Esc kept the traces";
## with the first `MaxKept` of a larger selection kept, "a part of a selection too large was kept".

import std/[assertions, intsets, math, os, sequtils]
import parseSEG
from parseSEG/model/traceindex import mindex
import viewSEG/core/[channelsets, openchoice, panels, selection, state]
import viewSEG/core/app/lasttraces
import utils/[fixtures, lastrecords, waiting]

func found(traces: seq[int] = @[]; missing = ""): Found = (traces, missing)

func keysOf(channel: int; point = NaN; status = tsLive; shot = 1001.0): TraceKeys =
  result = initTraceKeys()
  (result.channel, result.rcvPoint, result.rcvIndex) = (float64(channel), point, 1'i16)
  if not point.isNaN: result.rcvLine = Line
  (result.srcLine, result.srcPoint, result.srcIndex) = (1.0, shot, 1'i16)
  result.status = status

proc threeRecords(): SeismicFile =
  ## Records 0..23, 24..47 and 48..71 of the module documentation.
  var keys: seq[TraceKeys] = @[]
  for c in 1..Channels: keys.add keysOf(c, float64(100 + c))
  for c in 1..Channels: keys.add keysOf(c, shot = 1002)
  for c in 1..Channels: keys.add keysOf(c, float64(101 + c), shot = 1003)
  result = SeismicFile()
  result.mindex.keys = keys

proc finds() =
  let f = threeRecords()
  let first = 0..<Channels
  let second = Channels..<2 * Channels
  let third = 2 * Channels..<3 * Channels
  var last = LastTraces()
  doAssert last.findIn(f, third, toSeq(third), false) == found(),
    "nothing selected must look for nothing"

  block one_station:
    last.keep(@[identityOf(f, 11)]) # station 112, channel 12
    doAssert last.findIn(f, first, toSeq(first), false) == found(@[11])
    doAssert last.findIn(f, second, toSeq(second), false) == found(@[Channels + 11]),
      "a record without stations must give the same channel"
    doAssert last.findIn(f, third, toSeq(third), false) == found(@[2 * Channels + 10]),
      "the station became its channel"
    # asked in any order, any number of times: the answer is the record's alone
    doAssert last.findIn(f, second, toSeq(second), false) == found(@[Channels + 11])
    doAssert last.findIn(f, third, toSeq(third), false) == found(@[2 * Channels + 10])

  block a_station_the_record_lacks:
    last.keep(@[identityOf(f, 0)]) # station 101: the third record starts at 102
    let found = last.findIn(f, third, toSeq(third), false)
    doAssert found.traces.len == 0 and found.missing == "station 1 101 " & NotHere, $found
    doAssert last.findIn(f, second, toSeq(second), false) == found(@[Channels]),
      "a miss changed what is looked for"
    last.keep(@[identityOf(f, 0), identityOf(f, 11)])
    doAssert last.findIn(f, third, toSeq(third), false) ==
      found(@[2 * Channels + 10], "station 1 101 " & NotHere)

  block a_group_in_the_order_shown:
    last.keep(@[identityOf(f, 3), identityOf(f, 11), identityOf(f, 20)])
    var backwards = toSeq(third)
    for i in 0..<backwards.len div 2: swap(backwards[i], backwards[^(i + 1)])
    doAssert last.findIn(f, third, backwards, false) ==
      found(@[2 * Channels + 19, 2 * Channels + 10, 2 * Channels + 2])
    # a filter that hides one of them: the record has it, so it is found, after the shown
    doAssert last.findIn(f, third, [2 * Channels + 2, 2 * Channels + 19], false) ==
      found(@[2 * Channels + 2, 2 * Channels + 19, 2 * Channels + 10]),
      "a trace the plot hides was said not to be in the record"
    last.keep(@[identityOf(f, 0), identityOf(f, 11), identityOf(f, 20)])
    doAssert last.findIn(f, third, [2 * Channels + 19], false) ==
      found(@[2 * Channels + 19, 2 * Channels + 10], "station 1 101 " & NotHere)

  block no_record:
    last.keep(@[identityOf(f, 11)])
    let none = SeismicFile()
    let empty = 0 .. -1
    doAssert last.findIn(none, empty, [], false) == found(missing = "channel 12 " & NotHere),
      "a file with no trace"
    doAssert last.findIn(f, 3 * Channels..<4 * Channels, [], false).traces.len == 0
    doAssert last.findIn(f, second, [11], false) == found(@[Channels + 11]),
      "a trace outside the record answered"
    doAssert last.findIn(f, first, [-1, 5 * Channels, 11], false) == found(@[11]),
      "an index out of the file was read"

  block twice_and_auxiliary:
    var g = SeismicFile()
    g.mindex.keys = @[keysOf(1, status = tsAuxiliary), keysOf(1, 101), keysOf(2, 102),
      keysOf(7, 101), keysOf(2, status = tsAuxiliary), keysOf(1, status = tsAuxiliary)]
    last.keep(@[identityOf(g, 1)])
    doAssert last.findIn(g, 0..5, [3, 1, 2], false) == found(@[3]),
      "of a station there twice, the first shown"
    last.keep(@[identityOf(g, 0)])
    doAssert last.findIn(g, 0..5, [1, 2, 3, 5], false) == found(@[5]),
      "a seismic trace answered for an auxiliary channel"
    # a trace is looked for in the record, not in a plot: a plot of seismic traces alone
    # finds the auxiliary channel the Aux window shows, and the Aux window's plot a station
    doAssert last.findIn(g, 0..5, [1, 2, 3], false) == found(@[0]),
      "a plot of seismic traces did not find the record's auxiliary channel"
    doAssert last.findIn(g, 0..5, [4], false) == found(@[0]),
      "the trace a plot does not show was not found"
    doAssert last.findIn(g, 0..5, [5, 4], false) == found(@[5]),
      "of an auxiliary channel there twice, the first shown"
    doAssert last.findIn(g, 1..4, [1, 2, 3], false) ==
      found(missing = "auxiliary channel 1 " & NotHere),
      "a record of seismic traces was not said to lack the auxiliary channel"
    last.keep(@[identityOf(g, 0), identityOf(g, 2)])
    doAssert last.findIn(g, 0..5, [0, 4, 5], false) == found(@[0, 2]),
      "the shown trace comes first, then the one the plot does not show"
    doAssert last.findIn(g, 0..5, [1, 3], false) == found(@[0, 2])
    doAssert last.findIn(g, 3..5, [3], false) == found(@[5], "station 1 102 " & NotHere),
      "a matched pilot was named missing"
    doAssert last.findIn(g, 3..3, [3], false) ==
      found(missing = "auxiliary channel 1 and 1 more are not in this record")

  block receiver_gather:
    var g = SeismicFile()
    g.mindex.keys = @[keysOf(1, 101, shot = 1001), keysOf(2, 101, shot = 1002),
      keysOf(3, 101, shot = 1003)]
    last.keep(@[identityOf(g, 1)])
    doAssert last.findIn(g, 0..2, [0, 1, 2], true) == found(@[1]),
      "in a receiver gather the shot point tells the traces apart"
    # three components of shot 1002, and the same shot taken again (index 2)
    g.mindex.keys = @[keysOf(1, 101, shot = 1002), keysOf(2, 101, shot = 1002),
      keysOf(3, 101, shot = 1002), keysOf(4, 101, shot = 1002)]
    for t in 0..2: g.mindex.keys[t].component = uint8(t + 1)
    (g.mindex.keys[3].component, g.mindex.keys[3].srcIndex) = (3'u8, 2'i16)
    last.keep(@[identityOf(g, 2)])
    doAssert last.findIn(g, 0..3, [0, 1, 2, 3], true) == found(@[2]),
      "another component of the shot"
    last.keep(@[identityOf(g, 3)])
    doAssert last.findIn(g, 0..3, [0, 1, 2, 3], true) == found(@[3]), "another shot index"
    doAssert last.findIn(g, 0..2, [0, 1, 2], true) ==
      found(missing = "shot 1 1002 index 2 component 3 is not in this record")

  block out_of_range:
    var ids: seq[TraceIdentity] = @[]
    ids.addIdentity(f, -1)
    ids.addIdentity(f, 3 * Channels)
    doAssert ids.len == 0, "a trace the index does not hold was read"
    let none = LastTraces()
    doAssert none.found(7) == found() and not none.answered(7, RecordStamp()),
      "a plot never answered"

  block forgotten:
    let before = last.revision
    last.clear()
    doAssert last.len == 0 and last.revision != before
    doAssert last.findIn(f, first, toSeq(first), false) == found()
    last.keep(newSeqWith(MaxKept + 5, identityOf(f, 11)))
    doAssert last.len == MaxKept

proc here(st: AppState): Found =
  ## The answer for the Seismic window's plot, its traces as survey-wide ids.
  result = st.lastTracesHere(st.findPanel(MainPanel))
  for t in result.traces.mitems: t += st.onShow.base

proc segdChannels() =
  ## A channel of a SEG-D record with no stations is its number, its set and its scan type.
  withFixtures fx:
    var f = openSeismic(fx.twoSetSegd(), keys = true)
    defer: f.close()
    for keys in f.mindex.keys.mitems: (keys.rcvLine, keys.rcvPoint) = (NaN, NaN)
    # the traces of channel 1: of set 3, then of set 4
    let ones = toSeq(0..<f.len).filterIt(f.index.keys[it].isSeismic and
      f.index.keys[it].channel == f.index.keys[2].channel)
    doAssert ones.mapIt(f.channelSetNumberOf(it)) == @[3, 4], $ones
    let record = 0..<f.len
    var last = LastTraces()

    block channel_set:
      last.keep(@[identityOf(f, ones[1])])
      doAssert last.findIn(f, record, toSeq(record), false) == found(@[ones[1]]),
        "a channel of another set"
      doAssert last.findIn(f, 0..<ones[1], [], false) ==
        found(missing = "channel 1 in set 4 " & NotHere)

    block scan_type:
      # the two are the same channel of the same set in scan types 1 and 2
      let entry = f.index.entries[ones[0]]
      f.mindex.entries[ones[1]].channelSet = entry.channelSet
      f.mindex.entries[ones[1]].scanType = entry.scanType + 1
      f.mindex.segdRecords[0].scanTypes.add f.index.segdRecords[0].scanTypes[0]
      doAssert ones.mapIt(f.channelSetNumberOf(it)) == @[3, 3]
      last.keep(@[identityOf(f, ones[1])])
      doAssert last.findIn(f, record, toSeq(record), false) == found(@[ones[1]]),
        "a channel of another scan type"
      doAssert last.findIn(f, 0..<ones[1], [], false) ==
        found(missing = "channel 1 in set 3 of scan type 2 " & NotHere)

proc follows() =
  withFixtures fx:
    var st = initAppState()
    defer: st.shutdown()
    st.rememberFilesIn(fx.dir / "config")
    let path = fx.surveySegy()
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
    doAssert st.settle(st.mainView.layers.len > 0 and st.mainView.shown.len == Channels)
    doAssert st.onShow.gathers.len == Shots and Shots == 3
    st.giveStations()
    doAssert st.lastTracesKept == 0 and st.here == found()

    # station 112 of the first record: kept, and its own record is not searched
    let clicked = st.at(0, 11)
    st.apply Command(kind: ckSelect, traces: @[clicked], mode: smReplace)
    doAssert st.lastTracesKept == 1, "the click was not kept"
    doAssert st.here == found(), "the record with the selection was searched"

    st.goesTo(1)
    doAssert st.here == found(@[st.at(1, 11)]), "no stations: the same channel, " & $st.here
    # the selection is what it was: the trace clicked, of the record it was clicked in
    doAssert st.selection.selectedCount == 1 and clicked in st.selection.selected,
      "a record shown changed the selection"
    doAssert st.selection.anchor == clicked
    doAssert st.selection.targets(st.at(1, 11)) == @[st.at(1, 11)] and
      st.selection.targets(st.at(1, 3)) == @[st.at(1, 3)],
      "an edit key would reach a trace that was not pointed at"

    # nothing is searched while nothing changes: not for the pointer, not for a pan
    let asked = st.lastTracesAsked
    st.apply Command(kind: ckHover, trace: st.at(1, 3))
    var view = st.mainView.view
    view.traces.lo += 1
    view.traces.hi += 1
    st.apply Command(kind: ckView, panel: MainPanel, view: view)
    doAssert st.settle(st.jobs.active.len == 0)
    doAssert st.lastTracesAsked == asked, "a hover searched the record"

    # a record change: once with the record's own order, once more when the reader's comes
    st.goesTo(2)
    doAssert st.lastTracesAsked - asked in 1..2, $(st.lastTracesAsked - asked) & " searches"
    doAssert st.here == found(@[st.at(2, 10)]), "the station became its channel"
    st.goesTo(0)
    doAssert st.here == found(), "back in its own record the selection answers"

    # Ctrl + click in another record: both are looked for from here on
    st.goesTo(1)
    st.apply Command(kind: ckSelect, traces: @[st.at(1, 3)], mode: smAdd)
    doAssert st.lastTracesKept == 2, "the Ctrl + click was not kept"
    st.goesTo(2)
    doAssert st.here == found(@[st.at(2, 3), st.at(2, 10)]), $st.here

    # Alt + arrow from the trace under the pointer, then show trace
    st.apply Command(kind: ckSelect, traces: @[st.at(2, 6)], mode: smReplace)
    st.apply Command(kind: ckStepTrace, spectrumOf: MainPanel, stepBy: 1)
    doAssert st.selection.selected.toSeq == @[st.at(2, 7)], "Alt + arrow did not step"
    st.goesTo(1)
    doAssert st.here == found(@[st.at(1, 7)]), "Alt + arrow was not kept: " & $st.here
    st.apply Command(kind: ckShowTrace, panel: MainPanel, path: path, traceIndex: 2,
      recordIndex: -1)
    doAssert st.settle(st.mainView.layers[0].source.gather == 0 and
      st.mainView.shown.len == Channels), "show trace"
    st.goesTo(1)
    doAssert st.here == found(@[st.at(1, 2)]), "show trace was not kept: " & $st.here

    # a file with no trace, and back
    let empty = fx.dir / "empty.sgy"
    var w = openSeismicWriter(empty, SegyOutputOptions(traceSorting: 1, measurementSystem: 1,
      text: @["C01 viewSEG test fixture: no trace"]))
    discard w.close()
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: empty)
    doAssert st.settle(st.mainView.layers.len > 0 and st.onShow.path == empty and
      st.jobs.active.len == 0), "a file with no trace"
    doAssert st.onShow.gathers.len == 0, "the fixture has a record"
    doAssert st.here == found(), "a file with no trace"
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
    doAssert st.settle(st.mainView.layers.len > 0 and st.onShow.path == path and
      st.mainView.shown.len == Channels)
    let back = st.mainView.layers[0].source.gather
    doAssert st.here == found(@[st.at(back, 2)]), "after the file with no trace"

    # the file read again: other trace numbers, no stations, the same channel
    let old = st.onShow.id
    st.apply Command(kind: ckReopen, reopenPath: path, openChoice: OpenChoice(verifyAll: true))
    doAssert st.settle(st.mainView.layers.len > 0 and st.onShow.id != old and
      st.mainView.shown.len == Channels), "the file did not reopen"
    let again = st.mainView.layers[0].source.gather
    let other = (again + 1) mod Shots
    st.goesTo(other)
    doAssert st.lastTracesKept == 1, "the reopen wrote the traces looked for"
    doAssert st.here == found(@[st.at(other, 2)]), "the record after the reopen"

    # Esc: nothing is looked for, also with nothing selected in the record shown
    st.apply Command(kind: ckClearSelection)
    doAssert st.lastTracesKept == 0 and st.here == found(), "Esc kept the traces"
    st.goesTo(again)
    doAssert st.here == found(), "Esc did not last"

    let stale = st.at(0, 2)
    st.apply Command(kind: ckSelect, traces: @[stale], mode: smReplace)
    st.apply Command(kind: ckClose, file: st.onShow.id)
    doAssert st.lastTracesKept == 1
    st.apply Command(kind: ckSelect, origin: coAgent, traces: @[stale], mode: smReplace)
    doAssert st.lastTracesKept == 1, "stale id erased the last trace"
    st.apply Command(kind: ckSelect, origin: coAgent, mode: smReplace)
    doAssert st.lastTracesKept == 0, "empty replacement kept the last trace"

proc tooMany() =
  ## More selected than a window takes: none is remembered, never a part of them.
  withFixtures fx:
    let path = fx.dir / "many.sgy"
    var w = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1))
    for c in 0..MaxKept:
      var k = initTraceKeys()
      (k.record, k.channel, k.intervalUs, k.status) = (1.0, float64(c + 1), 2000.0, tsLive)
      w.writeTrace(k, @[0'f32, 1])
    doAssert w.close().len == 0
    var st = initAppState()
    defer: st.shutdown()
    st.rememberFilesIn(fx.dir / "config")
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
    doAssert st.settle(st.mainView.layers.len > 0 and st.mainView.shown.len == MaxKept + 1)
    st.apply Command(kind: ckSelect, traces: st.wholeRecord(0)[1..^1], mode: smReplace)
    doAssert st.lastTracesKept == MaxKept
    st.apply Command(kind: ckSelect, traces: st.wholeRecord(0), mode: smReplace)
    doAssert st.lastTracesKept == 0, "a part of a selection too large was kept"

proc main*() =
  ## Check matching and how selection changes the identities kept across records.
  finds()
  segdChannels()
  tooMany()
  follows()

when isMainModule: main()
