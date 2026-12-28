## Every ImGui child needs its EndChild, whatever BeginChild returned. Seen failing:
## EndChild indented into the if at surveypreviewdraw.nim:175 (closed inside its
## condition), the EndChild before the return at shotlogwindow.nim:785 deleted (returns
## with the child open), and the EndChild at crschooser.nim:208 deleted (never closed).
## A return on the BeginChild line at shotlogwindow.nim:784 was accepted (":784 returns
## with the child of line 784 open"); `if listed > 0: igEndChild()` before the return
## at :785 was accepted (":786 returns with the child of line 784 open"); a return
## after the final close at :1013 reported an open child at :1049.
## Accepting a conditional close at the opening's indent hid the following return.
## Looking for the first "return" substring let the label "##returns" hide an inline return.
##
## The same for beginModal and endModal, except that only a modal that is shown is ended.
## Seen failing: the endModal before the return at crschooser.nim:249 deleted, the last one
## at aboutbox.nim:120 deleted, and a return added after `if showing:` at clearsurvey.nim:47.

import std/[assertions, os]
from std/parseutils import parseIdent, skip, skipWhile, skipWhitespace
from std/sequtils import anyIt
from std/strutils import endsWith, find, splitLines

const UiDir = currentSourcePath().parentDir.parentDir / "src" / "viewSEG" / "ui" / "imgui"

type
  Opening = enum
    opWhenTrue  ## `if igBeginChild`: the EndChild follows the if
    opWhenFalse ## `if not igBeginChild`: EndChild then return on the false branch
    opAlways    ## `discard igBeginChild`

  Child = tuple[number, indent: int, opening: Opening]

func isCode(line: string): bool =
  let indent = line.skipWhitespace()
  result = indent < line.len and line[indent] != '#'

func closes(line: string): bool =
  ## The line calls igEndChild, alone or after a one-line `if x:`.
  let at = line.find("igEndChild(")
  result = at >= 0 and line.find('#') notin 0..<at

func returns(line: string; indent: int): bool =
  let n = line.skip("return", indent)
  result = n > 0 and (indent + n == line.len or line[indent + n] == ' ')

func inlineReturn(line: string): bool =
  ## Finds the return after a condition's colon, skipping strings and comments.
  result = false
  var i = 0
  var quoted = false
  while i < line.len:
    if quoted:
      if line[i] == '"': quoted = false
      elif line[i] == '\\' and i + 1 < line.len: inc i
    elif line[i] == '"':
      quoted = true
    elif line[i] == '#':
      break
    elif line[i] == ':':
      let start = i + 1
      result = line.returns(start + line.skipWhitespace(start))
      if result: break
    inc i

func standaloneClose(line: string; indent: int; name = "igEndChild("): bool =
  ## `name` at `indent`, not behind `if`.
  let n = line.skipWhitespace()
  result = n == indent and line.skip(name, n) > 0

func codeLine(lines: seq[string]; i, step: int): int =
  ## The nearest code line from `i` on in direction `step`, or -1.
  result = i
  while result in 0..lines.high and not lines[result].isCode:
    result += step
  if result notin 0..lines.high: result = -1

proc childError(lines: seq[string]; path: string): string =
  ## "" when every BeginChild is closed; otherwise the failure text.
  result = ""
  var stack: seq[Child] = @[]
  for i, line in lines:
    if result.len == 0:
      let indent = line.skipWhitespace()
      if line.skip("if igBeginChild", indent) > 0:
        stack.add((i + 1, indent, opWhenTrue))
      elif line.skip("if not igBeginChild", indent) > 0 and line.inlineReturn:
        result = path & ":" & $(i + 1) & " returns with the child of line " &
          $(i + 1) & " open"
      elif line.skip("if not igBeginChild", indent) > 0:
        stack.add((i + 1, indent, opWhenFalse))
      elif line.skip("discard igBeginChild", indent) > 0:
        stack.add((i + 1, indent, opAlways))
      elif stack.len > 0 and (line.standaloneClose(indent) or
          (indent < stack[^1].indent and line.closes)):
        # A conditional close can pair with an opening nested under the condition.
        let next = lines.codeLine(i + 1, 1)
        let early = indent > stack[^1].indent and next >= 0 and lines[next].returns(indent)
        if not early:
          let child = stack.pop()
          if child.opening != opAlways and indent > child.indent:
            result = path & ":" & $child.number &
              " closes the child inside its BeginChild condition"
      elif stack.len > 0 and line.returns(indent):
        let previous = lines.codeLine(i - 1, -1)
        let closed = previous >= 0 and lines[previous].standaloneClose(indent)
        if not closed:
          result = path & ":" & $(i + 1) & " returns with the child of line " &
            $stack[^1].number & " open"
  if result.len == 0 and stack.len > 0:
    result = path & ":" & $stack[^1].number & " opens a child that no EndChild closes"

func asks(line, question, answer: string; indent: int): bool =
  ## The line at `indent` is `question` (`if ` or `if not `) about `answer`.
  let n = line.skip(question & answer, indent)
  result = n > 0 and (answer.endsWith('(') or line.skipWhile({'.', ':'}, indent + n) > 0)

proc modalError(lines: seq[string]; path: string): string =
  ## "" when each path that shows a modal ends it; otherwise the failure text.
  ## Unlike a child, a modal that is not shown must not be ended.
  result = ""
  var number = 0 # the line of the beginModal not ended yet; 0 for none
  var answer = "" # how its condition begins: the local that holds the answer, or the call
  var body = -1 # the indent of the code that runs with the modal shown
  var hidden = -1 # the indent of an `if not` while its branch, without a modal, is read
  var routine = ""
  var enders: seq[string] = @[] # the routines that end a modal their caller began
  for i, line in lines:
    if result.len == 0 and line.isCode:
      let indent = line.skipWhitespace()
      if indent <= hidden: hidden = -1
      if line.skip("proc ") > 0:
        routine = ""
        discard line.parseIdent(routine, "proc ".len)
      if number > 0 and indent < body:
        result = path & ":" & $(i + 1) & " goes on with the modal of line " & $number & " open"
      elif line.find("beginModal(") >= 0:
        if number > 0:
          result = path & ":" & $(i + 1) & " begins a modal with that of line " & $number & " open"
        (number, answer, body) = (i + 1, "beginModal(", -1)
        if line.skip("let ", indent) > 0:
          discard line.parseIdent(answer, indent + "let ".len)
      if result.len == 0 and number > 0:
        let returning = line.returns(indent) or line.inlineReturn
        if body < 0 and line.asks("if ", answer, indent):
          body = indent + 2
        elif body < 0 and line.asks("if not ", answer, indent):
          body = indent
          if not returning: hidden = indent
        elif hidden < 0 and line.standaloneClose(indent, "endModal("):
          let next = lines.codeLine(i + 1, 1)
          if indent == body: number = 0
          elif next < 0 or not lines[next].returns(indent):
            result = path & ":" & $(i + 1) & " ends the modal of line " & $number &
              " on one path only"
        elif hidden < 0 and returning:
          let previous = lines.codeLine(i - 1, -1)
          if not lines[previous].standaloneClose(indent, "endModal(") and
              not enders.anyIt(line.find(it & "(") >= 0):
            result = path & ":" & $(i + 1) & " returns with the modal of line " & $number & " open"
      elif line.standaloneClose(indent, "endModal("):
        enders.add routine
  if result.len == 0 and number > 0:
    result = path & ":" & $number & " begins a modal that no endModal ends"

proc main*() =
  ## Pair each BeginChild with the EndChild that closes it, and each beginModal with its
  ## endModal, file by file.
  block inlineReturn:
    let err = childError(@[
      """if not igBeginChild_Str("##grid"): return""", "igEndChild()"], "inline")
    doAssert err.find("returns with the child") >= 0, "inline return was accepted: " & err

  block inlineReturnAfterLabel:
    let err = childError(@[
      """if not igBeginChild_Str("##returns"): return""", "igEndChild()"], "label")
    doAssert err.find("returns with the child") >= 0, "the label hid the inline return: " & err

  block quotedReturn:
    let err = childError(@[
      """if not igBeginChild_Str("x: return y"): # : return""",
      "  igEndChild()",
      "  return",
      "igEndChild()"], "quoted")
    doAssert err.len == 0, "quoted or commented return was treated as code: " & err

  block conditionalClose:
    let err = childError(@[
      """if not igBeginChild_Str("x"):""",
      "  if listed > 0: igEndChild()",
      "  return",
      "igEndChild()"], "conditional")
    doAssert err.find("returns with the child") >= 0, "conditional EndChild was accepted: " & err

  block sameIndentClose:
    let err = childError(@[
      """discard igBeginChild_Str("x")""",
      "if listed > 0: igEndChild()",
      "return"], "same indent")
    doAssert err.find("returns with the child") >= 0,
      "same-indent conditional EndChild was accepted: " & err

  block finalClose:
    let err = childError(@[
      """if not igBeginChild_Str("x"):""",
      "  igEndChild()",
      "  return",
      "igEndChild()",
      "return"], "final")
    doAssert err.len == 0, err

  block modals:
    template check(name, wanted: string; text: varargs[string]) =
      let err = modalError(@text, name)
      doAssert (if wanted.len == 0: err.len == 0 else: err.find(wanted) >= 0),
        name & " modal: " & (if err.len > 0: err else: "accepted")

    check("one path", "", "if beginModal(id).shown:", "  if x:", "    endModal()", "    return",
      "  endModal()", "return")
    check("local", "", "let m = beginModal(id)", "if not m.shown: return", "endModal()", "return")
    check("hidden branch", "", "if not beginModal(id).shown:", "  return", "endModal()")
    check("handed over", "", "proc rest() =", "  endModal()", "proc all() =",
      "  if not beginModal(id).shown: return", "  if x: return rest()", "  endModal()")
    check("early return", "returns with the modal", "let m = beginModal(id)", "if m.shown:",
      "  if x:", "    return", "  endModal()")
    check("inline return", "returns with the modal", "if not beginModal(id).shown: return",
      "if x: return", "endModal()")
    check("unread answer", "returns with the modal", "let m = beginModal(id)", "return")
    check("conditional end", "on one path only", "if beginModal(id).shown:", "  if x:",
      "    endModal()", "  foo()")
    check("end outside", "goes on with the modal", "if beginModal(id).shown:", "  foo()",
      "endModal()")
    check("second begin", "begins a modal with", "let m = beginModal(a)",
      "let n = beginModal(b)")
    check("no end", "no endModal", "if beginModal(id).shown:", "  foo()")

  block uiSources:
    for path in walkDirRec(UiDir):
      if path.endsWith(".nim"):
        let lines = readFile(path).splitLines()
        for err in [childError(lines, path), modalError(lines, path)]:
          doAssert err.len == 0, err

when isMainModule: main()
