## A layout's undocked windows are carried from the scale each was saved in to its screen's.
## Seen to fail, each with one thing taken out of `scaledLayout` or what it reads by:
## - the pairs left as saved: "floating coordinates were not halved";
## - ViewportPos scaled too: "the desktop viewport moved from its saved origin";
## - the main window's scale used for a window outside it: "a window on another screen";
## - an unknown scale taken as 1: "a window whose screen's scale is not known was scaled";
## - no look at whether every pair is readable: "half a window was scaled";
## - no look at docks and children: "a docked window or a child was scaled";
## - scales outside 0.5 to 8 taken, or numbers over 16 bits: "invalid scale changed the text",
##   "half a window was scaled";
## - no fit of a window that grew inside the main one: "was not fitted into the main one";
##   one fitted at the scale it was saved in, or one outside fitted: "was fitted";
## - `_` taken inside a number, as Dear ImGui does not: "half a window was scaled";
## - `Scale=` read in any section: "another section supplied a scale";
## - the new scale not written beside the new pixels: "docked, child, or unrelated settings
##   changed" (the scale lines end that text).

import std/[assertions, strutils]
from viewSEG/core/geometry import Rect
from viewSEG/core/layouts import readLayout
from viewSEG/core/screens import rect
from viewSEG/ui/imgui/layoutscale import scaledLayout

const Floating =
  "[Window][Map]\r\nPos=-81,42\r\nSize=601,481\r\nCollapsed=0\r\nOtherPair=30,40\r\n"
const Desktop =
  "[Window][FFT, 1]\nViewportPos=1101,91\nViewportId=0x1234\nPos=18,20\nSize=600,400\n"
const Fixed = """
[Window][Files]
Pos=12,44
Size=290,462
DockId=0x00000001,0

[Window][Child]
IsChild=1
Size=150,200

[Docking][Data]
DockSpace ID=0x01000000 Pos=10,20 Size=1280,800
  DockNode ID=0x00000001 Parent=0x01000000 SizeRef=290,462
  DockNode ID=0x00000002 Parent=0x01000000 SizeRef=640,210

[Other][Data]
Pos=77,79
Size=301,401"""
const Section = "[viewSEG][Windows]\nHidden=jobs\n"


proc sayScales(map, fft: string): string =
  Section & "Scale=" & map & ",Map\nScale=" & fft & ",FFT, 1\n"

proc at(text: string; scale: float32; work = Rect()): string =
  ## `text` where every screen has `scale` and the main window the work area `work`.
  scaledLayout(text, scale, work, proc (place: Rect): float32 = scale)

proc sizeOf(text, window: string): (int, int) =
  ## The Size of `window` in the layout `text`.
  let section = text.substr(text.find("[Window][" & window & "]"))
  let size = section.substr(section.find("Size=") + 5).splitLines()[0].split(',')
  (parseInt(size[0]), parseInt(size[1]))

proc main*() =
  block floatingCoordinates:
    let original = Floating & Desktop & Fixed & "\n\n" & sayScales("2.0", "2.0")
    let half = original.at(1)
    doAssert "Pos=-41,21" in half and "Size=301,241" in half,
      "floating coordinates were not halved"
    doAssert "ViewportPos=1101,91\nViewportId=0x1234\n" in half,
      "the desktop viewport moved from its saved origin"
    doAssert "Pos=9,10" in half and "Size=300,200" in half,
      "geometry within the desktop viewport was not halved"
    doAssert half.endsWith(Fixed & "\n\n" & sayScales("1.0", "1.0")),
      "docked, child, or unrelated settings changed"
    doAssert "OtherPair=30,40\r\n" in half, "an unrelated floating setting changed"
    doAssert half.count("\r\n") == Floating.count("\r\n"), "line endings changed"
    let withFixed = Fixed & "\n\n" & sayScales("2.0", "2.0") & "Scale=2.0,Files\nScale=2.0,Child\n"
    doAssert withFixed.at(1) == withFixed, "a docked window or a child was scaled"
    doAssert half.at(1) == half, "loading twice scaled twice"
    doAssert original.at(2) == original, "a load at the same scale changed the text"
    let twice = at(Floating & sayScales("1", "1"), 2)
    doAssert "Pos=-162,84" in twice and "Size=1202,962" in twice,
      "floating coordinates were not doubled"

  block tenRounds:
    # The first way down rounds an odd pixel; nothing moves after it.
    for scale in [1'f32, 1.25, 1.6]:
      let down = at(Floating & Desktop & sayScales("2.0", "2.0"), scale)
      var again = down
      for _ in 1..10:
        again = again.at(2).at(scale)
        doAssert again == down, "a round trip from " & $scale & " changed the layout"

  block fourScales:
    # A window taken through 100, 125, 160 and 200 % again and again loses a pixel to the
    # rounding at most, however long that goes on.
    var text = Floating & Desktop & sayScales("2.0", "2.0")
    for round in 1..25:
      for scale in [1'f32, 1.25, 1.6, 2]:
        text = text.at(scale)
      let (map, fft) = (text.sizeOf("Map"), text.sizeOf("FFT, 1"))
      doAssert abs(map[0] - 601) <= 2 and abs(map[1] - 481) <= 2 and abs(fft[0] - 600) <= 2 and
        abs(fft[1] - 400) <= 2, "round " & $round & " left Map " & $map & " and FFT " & $fft

  block fittedInside:
    # Map at 500,100 doubles to 520 x 280 at 1000,200: more than the main window's work
    # area of 900 x 317 below its 25 pixels of menu bar holds there.
    let map = "[Window][Map]\nPos=500,100\nSize=260,140\n"
    let work = rect(0, 25, 900, 317)
    let grown = at(map & Desktop & sayScales("1.0", "1.0"), 2, work)
    doAssert "[Window][Map]\nPos=380,62\nSize=520,280\n" in grown,
      "a window that grew was not fitted into the main one: " & grown
    doAssert "ViewportPos=1101,91\nViewportId=0x1234\nPos=36,40\nSize=1200,800\n" in grown,
      "a window outside the main one was fitted into it: " & grown
    let tall = at("[Window][Map]\nPos=10,30\nSize=300,400\n" & sayScales("1.0", "1.0"), 2, work)
    doAssert "Pos=20,25\nSize=600,317\n" in tall, "a window too high kept its height: " & tall
    let outside = "[Window][Map]\nPos=2000,900\nSize=260,140\n" & sayScales("2.0", "2.0")
    doAssert outside.at(2, work) == outside, "a window at the scale it was saved in was fitted"
    doAssert "Pos=1000,450\nSize=130,70\n" in outside.at(1),
      "a window was fitted into a work area that is not known"

  block twoScreens:
    # The main window at 100 %, the FFT window at 200 % on the screen beside it.
    let original = Floating & Desktop & Fixed & "\n\n" & sayScales("1.0", "2.0")
    var asked: seq[Rect] = @[]
    proc beside(scale: float32): proc (place: Rect): float32 =
      result = proc (place: Rect): float32 =
        asked.add place
        scale
    doAssert scaledLayout(original, 1, Rect(), beside(2)) == original,
      "the same two screens changed the layout"
    doAssert asked == @[rect(1119, 111, 600, 400)], "the FFT window's place is " & $asked
    let mainAt2 = scaledLayout(original, 2, Rect(), beside(2))
    doAssert "Size=1202,962" in mainAt2 and "Size=600,400" in mainAt2 and
      sayScales("2.0", "2.0") in mainAt2, "a window on another screen took the main one's scale"
    let besideAt1 = scaledLayout(original, 1, Rect(), beside(1))
    doAssert "Size=601,481" in besideAt1 and "Size=300,200" in besideAt1 and
      sayScales("1.0", "1.0") in besideAt1, "a window on another screen kept its pixels"

  block notKnownYet:
    let original = Floating & Desktop & Fixed & "\n\n" & sayScales("1.6", "2.0")
    let none = scaledLayout(original, 0, rect(0, 0, 100, 100), proc (place: Rect): float32 = 0)
    doAssert none == original, "a window whose screen's scale is not known was scaled"
    let one = scaledLayout(original, 0, Rect(), proc (place: Rect): float32 = 1)
    doAssert Floating in one and "Size=300,200" in one and sayScales("1.6", "1.0") in one,
      "one unknown screen held or scaled the other's window"

  block absentOrInvalidScale:
    for value in ["", "unreadable", "2oops", "0", "-1", "0.49", "8.01", "nan", "inf",
        "2e18446744073709551616"]:
      let original = Floating & sayScales(value, value)
      doAssert original.at(1) == original, "invalid scale changed the text: " & value
    doAssert Floating.at(2) == Floating, "an older layout changed"
    for section in [Section & "Scale=2\n", "[Other][Data]\nScale=2,Map\n",
        Section & "Scale=2,Files\n"]:
      doAssert at(Floating & section, 1) == Floating & section,
        "another section supplied a scale, or another window: " & section
    doAssert "Size=1202,962" in at(Floating & Section & "Scale=0.5,Map\n", 1)
    doAssert "Size=301,241" in at(Floating & Section & "Scale=8,Map\n", 4)

  block presets:
    var problems: seq[string] = @[]
    const data = [staticRead("../assets/layouts/Plot and map.nif"),
        staticRead("../assets/layouts/Side by side.nif"),
        staticRead("../assets/layouts/Wide plot.nif")]
    for doc in data:
      let preset = readLayout(doc, "Preset", problems).imgui
      doAssert preset.at(2) == preset, "a built-in layout changed"

  block incompleteCoordinates:
    for pairs in ["Pos=10,20\nSize=601\n", "Pos=bad,40\nSize=700,500\n",
        "Pos=999999999999999999999,2\nSize=700,500\n", "Pos=10,20\nSize=700,40000\n",
        "ViewportPos=7\nPos=10,20\nSize=700,500\n", "Pos=10,20\nSize=700,5_0\n",
        "ViewportPos=2000000000,0\nPos=10,20\nSize=700,500\n"]:
      let original = "[Window][Map]\n" & pairs & sayScales("2", "2")
      doAssert original.at(1) == original, "half a window was scaled: " & pairs
    let noPlace = "[Window][Map]\nViewportPos=70,80\nSize=700,500\n" & sayScales("2", "2")
    doAssert "Size=350,250" in noPlace.at(1), "a window without a Pos line was not scaled"
    let large = "[Window][Map]\nPos=-20000,30000\n" & sayScales("1", "1")
    doAssert "Pos=-32768,32767" in large.at(2), "coordinates overflowed ImGui shorts"

when isMainModule:
  main()
