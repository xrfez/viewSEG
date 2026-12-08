## The piece reader thread (`core/underlayreader`) on synthetic pictures the test writes into
## a folder it makes and removes:
##
## - every piece delivered is the one `readPiece` gives on fresh buffers (edge pieces
##   smaller), under the generation asked for;
## - the priority order of one list, and of pictures (the lower rank first, the reader
##   being held at a gate while both lists are given);
## - the newest list replaces the older: a storm of 1000 list changes over a reader that is
##   working leaves a bounded outbox and the last list wholly delivered;
## - back-pressure: with the UI not taking, at most `bound` pieces wait, no more file reads
##   are made, and the reader goes on when pieces are taken;
## - a drop while a read is in hand: nothing for the picture is delivered after `drop`
##   returned, and the same number wanted again gives its pieces;
## - a file replaced (another size, or only another time) is reported once as changed and
##   its requests stop until it is wanted with its new identity; a file that is gone, one that
##   cannot be opened and one that is not a picture are reported once as unreadable;
## - a read that fails after the open gives a damaged piece, not a crash;
## - a read that never returns: `want`, `take`, `drop` and `waiting` do not wait for it,
##   `stalled` names the picture, `stop` returns false within its deadline, and the thread
##   ends and closes its handle once the drive answers;
## - eight pictures at once, the ninth refused;
## - a piece is sent once: lists that hold pieces already delivered (or waiting) read nothing
##   more, unless the caller names them as lost; a key twice in a list is read once; the
##   identity look is rare (counted stats) and a piece outside the picture costs none;
## - a file rewritten right after a look is reported changed within the recheck time
##   although no later list comes;
## - stop ends the thread after the piece in hand, not the list;
## - an abandoned reader's object is freed by `sweepStragglers` once its thread ended;
## - 100 starts and stops leave no thread and no descriptor (Linux);
## - no file call is made on the UI thread.
##
## Seen to fail, each with its rule broken: the replacement of the list left out (a want that
## appends: latest_wins_storm); the bound ignored in `pick` (back_pressure); the purge at
## `drop` left out (drop_while_reading); the epoch not looked at in `deliver`
## (reopened_while_reading); the stat before a round left out (replaced_file); the
## stat after a damaged piece left out (damaged_read); the handles not closed at the end of
## the thread (start_stop_100, abandoned_thread_ends); the signal of `take` left out
## (back_pressure); the rank ignored in `pick` (priority).
##
## Runs alone: it times things: the UI's calls under a hung read (within 500 ms) and `stop`
## held by it (within its deadline) are the rules themselves, and a stop against a drive
## that takes 40 ms a piece allows two pieces more than were waiting just before it.

import std/[algorithm, monotimes, os, random, strutils, tempfiles, times]
import viewSEG/core/[threads, tiffpixels, tiffread, underlaytiles, underlayreader]
import utils/[faultyfs, tiffwrite]

const Step = 5 ## ms between looks

var dir = ""

proc pictureSpec(w, h: int): TiffSpec =
  TiffSpec(pictures: @[tiledPicture(w, h, 256, 8, 3, 2)])

proc save(name: string; w, h: int): string =
  result = dir / name
  writeFile(result, cast[string](pictureSpec(w, h).build.data))

proc fileOf(path: string): PictureFile =
  let info = getFileInfo(path)
  PictureFile(path: path, size: info.size, modified: info.lastWriteTime)

func key(col, row: int; level = 0): PieceKey =
  PieceKey(level: level, col: col, row: row)

proc allKeys(w, h: int): seq[PieceKey] =
  for r in 0 ..< (h + 511) div 512:
    for c in 0 ..< (w + 511) div 512:
      result.add key(c, r)

proc reference(path: string; k: PieceKey): (int, int, seq[byte]) =
  ## `readPiece` on fresh buffers over the bytes of the file.
  let data = cast[seq[byte]](readFile(path))
  var tf = TiffFile()
  var why = TiffRefusal()
  doAssert openTiff(memorySource(data), "ref.tif", tf, why), why.text
  let img = tf.images[k.level]
  let
    x0 = k.col * 512
    y0 = k.row * 512
    w = min(512, img.width - x0)
    h = min(512, img.height - y0)
  var rgba = newSeq[byte](w * h * 4)
  var bufs = PieceBuffers()
  let got = readPiece(tf, k.level, x0, y0, w, h, rgba, bufs)
  doAssert got.ok and got.damaged == 0
  (w, h, rgba)

proc drain(r: UnderlayReader; n: int; ms = 10_000): seq[PieceReply] =
  ## Takes until `n` replies are in hand or `ms` passed.
  let until = getMonoTime() + initDuration(milliseconds = ms)
  while result.len < n and getMonoTime() < until:
    if r.take(result) == 0: sleep Step

proc settle(r: UnderlayReader; ms = 150): seq[PieceReply] =
  ## What arrives over `ms` more.
  let until = getMonoTime() + initDuration(milliseconds = ms)
  while getMonoTime() < until:
    discard r.take(result)
    sleep Step

template until(cond: untyped; ms = 10_000) =
  let stopAt = getMonoTime() + initDuration(milliseconds = ms)
  while not cond and getMonoTime() < stopAt: sleep Step
  doAssert cond, "timed out: " & astToStr(cond)

proc fdCount(): int =
  when defined(linux):
    for _ in walkDir("/proc/self/fd"): inc result
  else:
    0

proc threadCount(): int =
  when defined(linux):
    for _ in walkDir("/proc/self/task"): inc result
  else:
    0

proc main*() =
  markUiThread()
  install()
  dir = createTempDir("underlayreader", "")
  let
    fdStart = fdCount()

  block equal_to_readPiece:
    let path = save("a.tif", 1300, 700)
    let r = newUnderlayReader()
    let keys = allKeys(1300, 700)
    doAssert keys.len == 6
    doAssert r.want(1, fileOf(path), 0, 7, keys)
    let got = r.drain(6)
    doAssert got.len == 6
    for i, p in got:
      doAssert p.kind == rkPiece and p.picture == 1 and p.gen == 7
      doAssert p.key.col == keys[i].col and p.key.row == keys[i].row
      let (w, h, rgba) = reference(path, keys[i])
      doAssert p.width == w and p.height == h and p.damaged == 0 and p.note == ""
      doAssert p.rgba == rgba, "piece " & $i & " differs"
    doAssert got[5].width == 1300 - 1024 and got[5].height == 700 - 512
    doAssert r.waiting == 0

  block priority:
    let a = save("pa.tif", 1100, 600)
    let b = save("pb.tif", 1200, 600)
    let g = save("gate.tif", 700, 500)
    let r = newUnderlayReader()
    fault(g, fkHang, {foOpen})
    doAssert r.want(9, fileOf(g), 5, 1, [key(0, 0)])
    until(hung() == 1)
    doAssert r.want(1, fileOf(a), 1, 1, [key(2, 1), key(0, 0), key(1, 1)])
    doAssert r.want(2, fileOf(b), 0, 1, [key(1, 0), key(2, 0), key(0, 1)])
    release(g)
    let got = r.drain(7)
    doAssert got.len == 7
    var order: seq[(int, int, int)] = @[]
    for p in got:
      doAssert p.kind == rkPiece
      if p.picture != 9: order.add (p.picture, p.key.col, p.key.row)
    doAssert order == @[(2, 1, 0), (2, 2, 0), (2, 0, 1), (1, 2, 1), (1, 0, 0), (1, 1, 1)],
      $order

  block latest_wins_storm:
    let path = save("storm.tif", 3000, 2000)
    let r = newUnderlayReader(bound = 4)
    let keys = allKeys(3000, 2000)
    doAssert keys.len == 24
    var rng = initRand(7)
    var peak = 0
    var seen: seq[PieceReply] = @[]
    for g in 1 .. 1000:
      var list: seq[PieceKey] = @[]
      for i in 0 ..< 300:
        list.add keys[rng.rand(keys.high)]
      doAssert r.want(1, fileOf(path), 0, g, list)
      peak = max(peak, r.waiting)
      if g mod 7 == 0: discard r.take(seen, 1)
    # the last list: the six pieces are asked for again (the caller lost them)
    let last6 = keys[0 ..< 6]
    doAssert r.want(1, fileOf(path), 0, 1001, last6, again = last6)
    var last: seq[PieceReply] = @[]
    let until = getMonoTime() + initDuration(seconds = 20)
    while last.len < 6 and getMonoTime() < until:
      var got: seq[PieceReply] = @[]
      discard r.take(got)
      for p in got:
        if p.gen == 1001: last.add p
        doAssert p.gen <= 1001
      peak = max(peak, r.waiting)
      sleep Step
    doAssert peak <= 4, "the outbox held " & $peak
    doAssert last.len == 6, "the last list was delivered " & $last.len & " times"
    var cells: seq[int] = @[]
    for p in last: cells.add p.key.row * 10 + p.key.col
    cells.sort
    doAssert cells == @[0, 1, 2, 3, 4, 5]
    doAssert r.settle(200).len == 0, "nothing more is read for a finished list"

  block delivered_pieces_are_kept:
    let path = save("kept.tif", 1300, 700)
    let r = newUnderlayReader()
    let keys = allKeys(1300, 700)
    doAssert r.want(1, fileOf(path), 0, 1, keys)
    doAssert r.drain(6).len == 6
    # the same list again, and a shorter one: nothing is read or sent again
    let reads = calls(foRead, path)
    doAssert r.want(1, fileOf(path), 0, 2, keys)
    doAssert r.want(1, fileOf(path), 0, 3, keys[1 ..< 4])
    doAssert r.settle(200).len == 0
    doAssert calls(foRead, path) == reads
    # a key that left the list and came back is read again
    doAssert r.want(1, fileOf(path), 0, 4, [keys[5]])
    let back = r.drain(1)
    doAssert back.len == 1 and back[0].key == keys[5] and back[0].gen == 4
    # the caller names what it lost
    doAssert r.want(1, fileOf(path), 0, 5, keys[1 ..< 4])
    doAssert r.drain(3).len == 3, "keys not in the previous list are read"
    doAssert r.want(1, fileOf(path), 0, 6, keys[1 ..< 4], again = [keys[2]])
    let lost = r.drain(1)
    doAssert lost.len == 1 and lost[0].key == keys[2] and lost[0].gen == 6
    doAssert r.settle(150).len == 0
    # a piece still waiting in the outbox is not read again either
    let r2 = newUnderlayReader(bound = 3)
    doAssert r2.want(1, fileOf(path), 0, 1, keys)
    until(r2.waiting == 3)
    doAssert r2.want(1, fileOf(path), 0, 2, keys)
    let all = r2.drain(6)
    doAssert all.len == 6
    var cells: seq[int] = @[]
    for p in all: cells.add p.key.row * 10 + p.key.col
    cells.sort
    doAssert cells == @[0, 1, 2, 10, 11, 12], "each piece once: " & $cells
    doAssert r2.settle(150).len == 0
    # after a drop, all again; a key twice in one list is read once
    r.drop(1)
    doAssert r.want(1, fileOf(path), 0, 7, [keys[0], keys[0], keys[1], keys[0]])
    doAssert r.drain(2).len == 2
    doAssert r.settle(150).len == 0

  block take_limit:
    let path = save("tl.tif", 1300, 700)
    let r = newUnderlayReader()
    doAssert r.want(1, fileOf(path), 0, 1, allKeys(1300, 700))
    until(r.waiting == 6)
    var got: seq[PieceReply] = @[]
    doAssert r.take(got, -3) == 0 and got.len == 0
    doAssert r.take(got, 0) == 0
    doAssert r.take(got, 2) == 2 and r.waiting == 4

  block identity_looks_are_rare:
    let path = save("id.tif", 1300, 700)
    # a look at most every second: a hundred lists in a few moments make a handful of stats
    let r = newUnderlayReader()
    let keys = allKeys(1300, 700)
    let before = calls(foStat, path)
    for g in 1 .. 100:
      doAssert r.want(1, fileOf(path), 0, g, [keys[g mod 6]], again = [keys[g mod 6]])
      sleep 2
    discard r.settle(200)
    let looks = calls(foStat, path) - before
    # `fileOf` above is the test's own std call, which does not go through `fs`
    doAssert looks >= 1 and looks <= 4, "stats: " & $looks
    # with no limit, a look for each list
    let r2 = newUnderlayReader(recheck = initDuration())
    let before2 = calls(foStat, path)
    for g in 1 .. 20:
      doAssert r2.want(1, fileOf(path), 0, g, [keys[g mod 6]], again = [keys[g mod 6]])
      discard r2.settle(30)
    doAssert calls(foStat, path) - before2 >= 10
    # and a piece outside the picture costs none
    let r3 = newUnderlayReader(recheck = initDuration())
    var outside: seq[PieceKey] = @[]
    for c in 10 ..< 20: outside.add key(c, 0)
    let before3 = calls(foStat, path)
    doAssert r3.want(1, fileOf(path), 0, 1, outside)
    let got = r3.drain(10)
    doAssert got.len == 10
    for p in got: doAssert p.kind == rkPiece and p.width == 0 and p.rgba.len == 0 and p.note.len > 0
    doAssert calls(foStat, path) - before3 <= 1, "stats: " & $(calls(foStat, path) - before3)
    # the rate limit does not hide a change for long
    let r4 = newUnderlayReader(recheck = initDuration(milliseconds = 100))
    let old = fileOf(path)
    doAssert r4.want(1, old, 0, 1, [keys[0]])
    doAssert r4.drain(1).len == 1
    discard save("id.tif", 1400, 700)
    sleep 150
    doAssert r4.want(1, old, 0, 2, [keys[1]])
    let ch = r4.drain(1)
    doAssert ch.len == 1 and ch[0].kind == rkChanged

  block back_pressure:
    let path = save("bp.tif", 1300, 700)
    let r = newUnderlayReader(bound = 3)
    doAssert r.want(1, fileOf(path), 0, 1, allKeys(1300, 700))
    until(r.waiting == 3)
    let reads = calls(foRead, path)
    sleep 200
    doAssert r.waiting == 3, "the bound was passed"
    doAssert calls(foRead, path) == reads, "the reader went on reading while the outbox was full"
    var got: seq[PieceReply] = @[]
    doAssert r.take(got, 1) == 1
    until(r.waiting == 3)
    doAssert calls(foRead, path) > reads
    let rest = r.drain(5)
    doAssert rest.len == 5
    doAssert r.waiting == 0

  block drop_while_reading:
    let path = save("dr.tif", 1300, 700)
    let r = newUnderlayReader()
    fault(path, fkHang, {foRead})
    doAssert r.want(4, fileOf(path), 0, 1, allKeys(1300, 700))
    until(hung() == 1)
    sleep 100
    doAssert r.stalled(initDuration(milliseconds = 50)) == 4
    doAssert r.stalled(initDuration(seconds = 60)) == -1
    r.drop(4)
    release(path)
    doAssert r.settle(300).len == 0, "a piece of a dropped picture was delivered"
    doAssert r.waiting == 0
    # wanted again: a new service, its pieces arrive
    doAssert r.want(4, fileOf(path), 0, 2, allKeys(1300, 700))
    let got = r.drain(6)
    doAssert got.len == 6
    for p in got: doAssert p.kind == rkPiece and p.gen == 2

  block reopened_while_reading:
    # the piece in hand belongs to the picture that was dropped, not to the one now under
    # the same number (a different file at the same path)
    let path = save("ro.tif", 1300, 700)
    let r = newUnderlayReader()
    fault(path, fkHang, {foRead})
    doAssert r.want(1, fileOf(path), 0, 1, [key(0, 0)])
    until(hung() == 1)
    r.drop(1)
    # Windows refuses to delete a file that is open; writing over it is allowed there
    when not defined(windows): removeFile(path)
    discard save("ro.tif", 1100, 700)
    doAssert r.want(1, fileOf(path), 0, 2, [key(0, 0)])
    release(path)
    let got = r.drain(1)
    doAssert got.len == 1 and got[0].kind == rkPiece and got[0].gen == 2
    doAssert got[0].rgba == reference(path, key(0, 0))[2], "the piece is of the old picture"
    doAssert r.settle(200).len == 0

  block drop_purges_waiting:
    let path = save("dp.tif", 1300, 700)
    let fds = fdCount()
    let r = newUnderlayReader(bound = 3)
    doAssert r.want(1, fileOf(path), 0, 1, allKeys(1300, 700))
    until(r.waiting == 3)
    when defined(linux): # (open files are counted on Linux only)
      doAssert fdCount() > fds, "the reader holds the file"
    r.drop(1)
    doAssert r.waiting == 0
    doAssert r.settle(200).len == 0
    until(fdCount() <= fds, 5000) # the handle of a dropped picture is closed

  block replaced_file:
    let path = save("rep.tif", 1300, 700)
    let r = newUnderlayReader(recheck = initDuration())
    let old = fileOf(path)
    doAssert r.want(1, old, 0, 1, [key(0, 0)])
    doAssert r.drain(1).len == 1
    # another size
    discard save("rep.tif", 1400, 700)
    doAssert r.want(1, old, 0, 2, allKeys(1300, 700))
    let got = r.drain(1)
    doAssert got.len == 1 and got[0].kind == rkChanged and got[0].picture == 1
    doAssert "changed" in got[0].note, got[0].note
    doAssert r.want(1, old, 0, 3, allKeys(1300, 700))
    doAssert r.settle(250).len == 0, "a changed picture is reported once"
    # the new file, wanted with its identity: its pieces
    let fresh = fileOf(path)
    doAssert r.want(1, fresh, 0, 4, [key(0, 0)])
    let again = r.drain(1)
    doAssert again.len == 1 and again[0].kind == rkPiece
    doAssert again[0].rgba == reference(path, key(0, 0))[2]
    # only the time
    setLastModificationTime(path, fresh.modified + initDuration(hours = 1))
    doAssert r.want(1, fresh, 0, 5, [key(1, 0)])
    let timed = r.drain(1)
    doAssert timed.len == 1 and timed[0].kind == rkChanged
    doAssert r.settle(150).len == 0

  block unreadable:
    let path = save("un.tif", 1300, 700)
    let r = newUnderlayReader()
    # gone
    let ghost = PictureFile(path: dir / "ghost.tif", size: 10, modified: getTime())
    doAssert r.want(1, ghost, 0, 1, [key(0, 0)])
    var got = r.drain(1)
    doAssert got.len == 1 and got[0].kind == rkUnreadable and "not found" in got[0].note
    doAssert r.want(1, ghost, 0, 2, [key(0, 0)])
    doAssert r.settle(150).len == 0
    # a drive that fails at the open
    fault(path, fkFail, {foOpen})
    doAssert r.want(2, fileOf(path), 0, 1, [key(0, 0)])
    got = r.drain(1)
    doAssert got.len == 1 and got[0].kind == rkUnreadable and "cannot be opened" in got[0].note
    release(path)
    doAssert r.want(2, fileOf(path), 0, 2, [key(0, 0)])
    doAssert r.settle(150).len == 0, "stays failed until dropped or reopened"
    r.drop(2)
    doAssert r.want(2, fileOf(path), 0, 3, [key(0, 0)])
    got = r.drain(1)
    doAssert got.len == 1 and got[0].kind == rkPiece
    # not a picture
    let junk = dir / "junk.tif"
    writeFile(junk, "this is not a tiff file at all, only text")
    doAssert r.want(3, fileOf(junk), 0, 1, [key(0, 0)])
    got = r.drain(1)
    doAssert got.len == 1 and got[0].kind == rkUnreadable and got[0].note.len > 0

  block damaged_read:
    let path = save("dm.tif", 1300, 700)
    let r = newUnderlayReader()
    doAssert r.want(1, fileOf(path), 0, 1, [key(0, 0)])
    doAssert r.drain(1).len == 1
    fault(path, fkFail, {foRead})
    doAssert r.want(1, fileOf(path), 0, 2, [key(1, 1), key(2, 0)])
    let got = r.drain(2)
    doAssert got.len == 2
    for p in got:
      doAssert p.kind == rkPiece and p.damaged > 0 and p.note.len > 0, "damaged piece"
      doAssert p.width > 0 and p.rgba.len == p.width * p.height * 4
    release(path)
    # the drive answers again: a new list, pieces whole
    doAssert r.want(1, fileOf(path), 0, 3, [key(1, 1)], again = [key(1, 1)])
    let whole = r.drain(1)
    doAssert whole.len == 1 and whole[0].damaged == 0

  block damaged_and_replaced:
    # the file is cut while a read is in hand: the piece is damaged, the file has changed,
    # so the picture is reported changed and the damaged piece is not delivered
    let path = save("dc.tif", 1300, 700)
    let r = newUnderlayReader()
    let old = fileOf(path)
    doAssert r.want(1, old, 0, 1, [key(0, 0)])
    doAssert r.drain(1).len == 1
    fault(path, fkHang, {foRead})
    doAssert r.want(1, old, 0, 2, [key(2, 1)])
    until(hung() == 1)
    writeFile(path, readFile(path)[0 ..< 3000])
    release(path)
    let got = r.drain(1)
    doAssert got.len == 1 and got[0].kind == rkChanged, "a damaged piece of a changed file"
    doAssert r.settle(150).len == 0

  block hung_read_and_stop:
    let path = save("hang.tif", 1300, 700)
    let fds = fdCount()
    let r = newUnderlayReader()
    doAssert r.want(1, fileOf(path), 0, 1, [key(0, 0)])
    doAssert r.drain(1).len == 1
    fault(path, fkHang, {foRead})
    doAssert r.want(1, fileOf(path), 0, 2, [key(2, 1), key(1, 1)])
    until(hung() == 1)
    # nothing of the UI's waits for the reader
    let t0 = getMonoTime()
    for g in 3 .. 202:
      doAssert r.want(1, fileOf(path), 0, g, [key(2, 1), key(1, 1)])
      discard r.waiting
      var sink: seq[PieceReply] = @[]
      discard r.take(sink)
    doAssert getMonoTime() - t0 < initDuration(milliseconds = 500), "the UI waited"
    let s0 = getMonoTime()
    doAssert not r.stop(getMonoTime() + initDuration(milliseconds = 300))
    doAssert getMonoTime() - s0 < initDuration(milliseconds = 1500), "stop did not return"
    doAssert not r.want(1, fileOf(path), 0, 999, [key(0, 0)]), "a stopped reader takes no request"
    doAssert not r.running
    release(path)
    # the thread ends on its own and closes its file, and delivers nothing
    until(fdCount() <= fds, 5000)
    doAssert r.settle(100).len == 0 and r.waiting == 0
  # the destroyed handle's object is freed once the thread has ended
  until(sweepStragglers() == 0, 5000)

  block stop_ends_between_pieces:
    # work is left in the list: stop ends the thread after the piece in hand, not the list
    let path = save("sb.tif", 3000, 2000)
    let r = newUnderlayReader()
    fault(path, fkDelay, {foRead}, initDuration(milliseconds = 40)) # a slow drive
    doAssert r.want(1, fileOf(path), 0, 1, allKeys(3000, 2000))
    until(r.waiting >= 1)
    let before = r.waiting
    doAssert r.stop(getMonoTime() + initDuration(seconds = 5))
    doAssert r.waiting <= before + 2, "the reader went on after the stop: " & $r.waiting
    doAssert r.waiting < 24
    release(path)

  block change_within_the_recheck:
    # a file rewritten in place right after a look: pieces of the new bytes are delivered
    # before the skipped look is due, which then reports the change with no later want
    let path = save("cw.tif", 1300, 700)
    let r = newUnderlayReader(recheck = initDuration(milliseconds = 300))
    let old = fileOf(path)
    doAssert r.want(1, old, 0, 1, [key(0, 0)])
    doAssert r.drain(1).len == 1
    let made = pictureSpec(1300, 700).build
    var data = made.data
    data[made.blockAt[0][5] + 10] = data[made.blockAt[0][5] + 10] xor 0xFF
    data.add 0'u8
    writeFile(path, cast[string](data))
    doAssert r.want(1, old, 0, 2, [key(1, 0), key(2, 0)])
    var got: seq[PieceReply] = @[]
    let until = getMonoTime() + initDuration(seconds = 5)
    while getMonoTime() < until and not (got.len > 0 and got[^1].kind == rkChanged):
      discard r.take(got)
      sleep Step
    doAssert got.len > 0 and got[^1].kind == rkChanged, "the change was never reported"
    doAssert r.settle(300).len == 0

  block eight_pictures:
    let r = newUnderlayReader()
    var paths: seq[string] = @[]
    for i in 0 ..< 8:
      paths.add save("eight" & $i & ".tif", 600 + i * 8, 520)
      doAssert r.want(i, fileOf(paths[i]), i, 1, allKeys(600 + i * 8, 520))
    doAssert not r.want(8, fileOf(paths[0]), 8, 1, [key(0, 0)]), "a ninth picture"
    let got = r.drain(8 * 4)
    doAssert got.len == 32
    var per: array[8, int]
    for p in got:
      doAssert p.kind == rkPiece
      inc per[p.picture]
      doAssert p.rgba == reference(paths[p.picture], p.key)[2]
    for i in 0 ..< 8: doAssert per[i] == 4, "picture " & $i
    r.drop(3)
    doAssert r.want(8, fileOf(paths[0]), 8, 1, [key(0, 0)]), "room after a drop"
    doAssert r.drain(1).len == 1

  block start_stop_100:
    let path = save("ss.tif", 700, 600)
    let fds = fdCount()
    let tasks = threadCount()
    for i in 1 .. 100:
      let r = newUnderlayReader()
      doAssert r.want(1, fileOf(path), 0, i, [key(0, 0)])
      if i mod 2 == 0:
        doAssert r.drain(1).len == 1
      doAssert r.stop(getMonoTime() + initDuration(seconds = 5)), "stop " & $i
    doAssert fdCount() == fds, "descriptors left open: " & $(fdCount() - fds)
    doAssert threadCount() == tasks, "threads left"
    # never started, and destroyed without a want
    block:
      let r = newUnderlayReader()
      doAssert r.stop()
      doAssert not r.running

  doAssert uiCalls().len == 0, "file calls on the UI thread: " & $uiCalls()
  releaseAll()
  until(fdCount() <= fdStart, 5000)
  doAssert sweepStragglers() == 0
  removeDir(dir)
  echo "tunderlayreader: ok"

when isMainModule:
  main()
