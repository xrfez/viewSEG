## The Layers rows of the underlays (`view/underlayrows`), on rows built by hand: for each
## state a row can be in (ready, loading, pieces being read, missing, changed, refused, no
## coordinate system, stalled, added by an agent) its exact words, tick, tone and menu items
## with which are enabled; the order of the rows follows the state's; an empty list gives
## none; moving up and down is offered only where there is room; opacity is shown in whole
## percent.
##
## Seen to fail with the missing row not greyed and "Find..." offered for any row that is not
## shown (blocks find_only_when_missing); the pieces' count
## left out of the status line (pieces); the order reversed (order).

import std/[options, os, times]
import ../src/viewSEG/core/[crsdef, underlayjobs, underlayplace, underlays, underlaystate]
import ../src/viewSEG/view/underlayrows

proc row(id: int; file: string; status: UnderlayStatus; sentence = ""): UnderlayRow =
  result = UnderlayRow(id: id, entry: initUnderlayEntry("maps" / file, "/job/maps" / file),
    status: status, sentence: sentence)
  result.entry.opacity = 1.0
  result.info = UnderlayInfo(name: file, ok: status in {usShown, usChanged})
  result.info.crs = some(SourceCrs())
  result.placement = Placement(kind: pkDirect)

func items(v: UnderlayRowView): seq[RowItem] =
  for m in v.menu:
    result.add m.item

func enabled(v: UnderlayRowView; i: RowItem): bool =
  for m in v.menu:
    if m.item == i:
      return m.enabled

proc main*() =
  block empty_list:
    doAssert underlayRows(newSeq[UnderlayRow]()).len == 0

  block ready:
    let v = underlayRows([row(1, "ortho.tif", usShown)])[0]
    doAssert v.name == "ortho.tif" and v.tick and v.percent == 100
    doAssert v.word == swReady and v.tone == tnNormal and v.status == ""
    doAssert v.lines.len == 0 and v.tooltip == ""
    doAssert v.items == @[riChooseSystem, riAsTheFileSays, riRemove]
    doAssert v.enabled(riChooseSystem) and not v.enabled(riAsTheFileSays)
    doAssert v.enabled(riRemove) and not v.canMoveUp and not v.canMoveDown

  block find_only_when_missing:
    let v = underlayRows([row(1, "ortho.tif", usMissing,
      "ortho.tif is not found (looked in /p/maps/ortho.tif and /job/maps/ortho.tif).")])[0]
    doAssert v.word == swMissing and v.tone == tnDim
    doAssert v.status == "ortho.tif is not found (looked in /p/maps/ortho.tif and " &
      "/job/maps/ortho.tif)."
    doAssert v.items == @[riChooseSystem, riAsTheFileSays, riFind, riRemove]
    doAssert v.enabled(riFind) and not v.enabled(riChooseSystem)
    doAssert underlayRows([row(1, "a.tif", usShown)])[0].items.find(riFind) < 0
    var bare = row(2, "b.tif", usMissing)
    doAssert underlayRows([bare])[0].status == "b.tif is not found"

  block loading_and_pieces:
    let o = underlayRows([row(1, "ortho.tif", usOpening)])[0]
    doAssert o.word == swLoading and o.status == "Opening ortho.tif..."
    doAssert not o.enabled(riChooseSystem)
    let r = row(2, "ortho.tif", usShown)
    let p = underlayRows([r], [UnderlayPieces(id: 2, done: 12, total: 40)])[0]
    doAssert p.word == swLoading and p.status == "reading 12 of 40 pieces"
    doAssert p.tooltip == "reading 12 of 40 pieces"
    let d = underlayRows([r], [UnderlayPieces(id: 2, done: 40, total: 40),
      UnderlayPieces(id: 9, done: 0, total: 5)])[0]
    doAssert d.word == swReady and d.status == ""

  block changed:
    let v = underlayRows([row(1, "ortho.tif", usChanged)])[0]
    doAssert v.word == swChanged and v.tone == tnNormal
    doAssert v.status == "ortho.tif has changed since it was added to the project: " &
      "shown as it is now."

  block refused_and_no_system:
    let v = underlayRows([row(1, "x.tif", usRefused, "x.tif is a JPEG.")])[0]
    doAssert v.word == swRefused and v.tone == tnWarning and v.status == "x.tif is a JPEG."
    var n = row(2, "ortho.tif", usRefused, "ortho.tif's coordinates look like degrees " &
      "but name no datum: choose its system.")
    n.info.ok = true
    n.info.crs = none(SourceCrs)
    let w = underlayRows([n])[0]
    doAssert w.word == swNoSystem and w.tone == tnWarning
    doAssert w.status == n.sentence and w.enabled(riChooseSystem)
    doAssert w.tick

  block stalled:
    let v = underlayRows([row(1, "ortho.tif", usStalled)])[0]
    doAssert v.word == swStalled and v.tone == tnDim
    doAssert v.status == "the drive does not answer"

  block added_by_an_agent:
    var r = row(1, "ortho.tif", usShown)
    r.sessionOnly = true
    let v = underlayRows([r])[0]
    doAssert v.byAgent
    doAssert v.lines.len == 1 and v.lines[0].text ==
      "ortho.tif was added by an agent for this session: a project does not keep it."
    doAssert v.tooltip == v.lines[0].text

  block kept_by_an_agent:
    var r = row(1, "ortho.tif", usShown)
    r.entry.byAgent = true
    let v = underlayRows([r])[0]
    doAssert v.byAgent and not r.sessionOnly
    doAssert v.lines.len == 1 and v.lines[0].text == "ortho.tif was added by an agent."

  block user_system_and_hidden:
    var r = row(1, "ortho.tif", usShown)
    r.entry.crs = some(SourceCrs())
    r.entry.shown = false
    r.entry.opacity = 0.8
    r.entry.name = "Ortho"
    let v = underlayRows([r])[0]
    doAssert v.enabled(riAsTheFileSays) and not v.tick and v.percent == 80
    doAssert v.name == "Ortho"

  block order:
    let v = underlayRows([row(7, "a.tif", usShown), row(3, "b.tif", usShown),
      row(5, "c.tif", usShown)])
    doAssert v[0].id == 7 and v[1].id == 3 and v[2].id == 5
    doAssert not v[0].canMoveUp and v[0].canMoveDown
    doAssert v[1].canMoveUp and v[1].canMoveDown
    doAssert v[2].canMoveUp and not v[2].canMoveDown
    doAssert v[0].key == "/job/maps" / "a.tif"

  echo "tunderlayrows: ok"

when isMainModule:
  main()
