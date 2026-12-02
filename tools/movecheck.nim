## Check that a move of top-level Nim items changed no text except what a map
## file allows.
##
## Usage, from the repository root:
##
##   nim r tools/movecheck.nim index <file> [--rev:REV]
##
## `index` prints one tab-separated line per top-level item: kind, name,
## `exported` or `private`, first line, last line, the word `overload` when
## another item of the file has the same name, and, for a routine, the names
## of the file's other top-level routines its body mentions. A forward
## declaration and its single body are not marked `overload`. Names are
## compared as Nim compares them (case and underscores ignored).
##
## An item starts at a line whose first character is not a space, not `#` and
## not a closing bracket, and which is not inside a string or a `#[ ]#`
## comment. Comment lines and blank lines at column 0 directly above an item
## belong to it. A `type`, `const`, `var` or `let` section whose keyword is
## alone on its line is cut into entries. The keyword line and the comments
## above it belong to the first entry.

import std/[os, osproc, parseopt, sets, strutils, tables]

type
  Item* = object
    ## One top-level item, or one entry of a split section.
    kind*: string         ## the keyword that opens it
    name*: string         ## the declared name; empty when the line has none
    exported*: bool       ## true when the name is marked with `*`
    firstLine*: int       ## 1-based, leading comments and blanks included
    lastLine*: int        ## 1-based, inclusive
    overload*: bool       ## another item of the file has the same name
    callees*: seq[string] ## other top-level routines the body mentions, in order
    text*: string         ## the item's source, leading comments included
    forward*: bool        ## a routine with no body

  StrMode = enum
    smNone, smPlain, smTriple, smRaw, smChar

  Cursor = object
    mode: StrMode
    blockDepth: int
    i: int

const routineKinds = ["proc", "func", "method", "iterator", "template", "macro",
  "converter"]

proc userError(msg: string) {.noreturn.} =
  raise newException(ValueError, msg)

func isIdentStart(c: char): bool =
  c in {'A'..'Z', 'a'..'z', '_'}

func isIdentChar(c: char): bool =
  c in {'A'..'Z', 'a'..'z', '_', '0'..'9'}

func normIdent*(s: string): string =
  ## Nim's identifier comparison: case and underscores ignored.
  result = newStringOfCap(s.len)
  for c in s:
    if c != '_':
      result.add toLowerAscii(c)

func indentOf(line: string): int =
  while result < line.len and line[result] in {' ', '\t'}:
    inc result

func inside(c: Cursor): bool =
  c.mode != smNone or c.blockDepth > 0

proc step(c: var Cursor, text: string) =
  ## Consume one unit of `text`. A string or block comment may run on.
  if c.i >= text.len:
    return
  let i = c.i
  let ch = text[i]
  if c.blockDepth > 0:
    if ch == '#' and i + 1 < text.len and text[i + 1] == '[':
      inc c.blockDepth
      c.i += 2
    elif ch == ']' and i + 1 < text.len and text[i + 1] == '#':
      dec c.blockDepth
      c.i += 2
    else:
      inc c.i
  elif c.mode == smPlain:
    if ch == '\\':
      c.i += min(2, text.len - i)
    elif ch == '"':
      c.mode = smNone
      inc c.i
    else:
      inc c.i
  elif c.mode == smTriple:
    if ch == '"' and i + 2 < text.len and text[i + 1] == '"' and text[i + 2] == '"':
      c.mode = smNone
      c.i += 3
    else:
      inc c.i
  elif c.mode == smRaw:
    if ch == '"':
      c.mode = smNone
    inc c.i
  elif c.mode == smChar:
    if ch == '\\':
      c.i += min(2, text.len - i)
    elif ch == '\'':
      c.mode = smNone
      inc c.i
    else:
      inc c.i
  elif ch == '#' and i + 1 < text.len and text[i + 1] == '[':
    c.blockDepth = 1
    c.i += 2
  elif ch == '#':
    while c.i < text.len and text[c.i] != '\n':
      inc c.i
  elif ch == '"' and i + 2 < text.len and text[i + 1] == '"' and text[i + 2] == '"':
    c.mode = smTriple
    c.i += 3
  elif (ch == 'r' or ch == 'R') and i + 1 < text.len and text[i + 1] == '"' and
      (i == 0 or not isIdentChar(text[i - 1])):
    c.mode = smRaw
    c.i += 2
  elif ch == '"':
    c.mode = smPlain
    inc c.i
  elif ch == '\'':
    c.mode = smChar
    inc c.i
  else:
    inc c.i

proc feedLine(c: var Cursor, line: string) =
  c.i = 0
  while c.i < line.len:
    c.step(line)

const eqPrev = {'=', '<', '>', '!', '+', '-', '*', '/', '~', '&', '|', '%', '@', '$', '^', ':'}

proc findBodyEq(text: string): int =
  ## Index of the `=` that opens a routine body, or -1. An `=` inside
  ## parentheses, a string, a comment or an operator is not it.
  result = -1
  var c: Cursor
  var paren, bracket, brace = 0
  while c.i < text.len:
    let i = c.i
    if c.mode == smNone and c.blockDepth == 0:
      let ch = text[i]
      if ch == '=' and paren == 0 and bracket == 0 and brace == 0:
        let prev = if i > 0: text[i - 1] else: ' '
        let nxt = if i + 1 < text.len: text[i + 1] else: ' '
        if prev notin eqPrev and nxt != '=':
          return i
      if ch == '(':
        inc paren
      elif ch == ')':
        if paren > 0:
          dec paren
      elif ch == '[':
        inc bracket
      elif ch == ']':
        if bracket > 0:
          dec bracket
      elif ch == '{':
        inc brace
      elif ch == '}':
        if brace > 0:
          dec brace
    c.step(text)

proc codeIdents(text: string): seq[string] =
  result = @[]
  var c: Cursor
  while c.i < text.len:
    if c.mode == smNone and c.blockDepth == 0:
      let ch = text[c.i]
      if ch == '`':
        let close = text.find('`', c.i + 1)
        if close < 0:
          inc c.i
        else:
          result.add text[c.i + 1 ..< close]
          c.i = close + 1
      elif isIdentStart(ch) and not ((ch == 'r' or ch == 'R') and c.i + 1 < text.len and
          text[c.i + 1] == '"'):
        let start = c.i
        inc c.i
        while c.i < text.len and isIdentChar(text[c.i]):
          inc c.i
        result.add text[start ..< c.i]
      else:
        c.step(text)
    else:
      c.step(text)

func isItemStart(line: string): bool =
  if line.len == 0:
    return false
  let ch = line[0]
  if ch in {' ', '\t', '\v', '\f'}:
    return false
  if ch == '#' or ch in {')', ']', '}'}:
    return false
  true

func isTopLeading(line: string): bool =
  ## A column-0 comment or a blank line: the lines that belong to the next item.
  line.len == 0 or line[0] == '#'

proc readIdent(s: string, i: var int): string =
  while i < s.len and s[i] in {' ', '\t'}:
    inc i
  if i >= s.len:
    return
  if s[i] == '`':
    let close = s.find('`', i + 1)
    if close < 0:
      return
    result = s[i + 1 ..< close]
    i = close + 1
  elif isIdentStart(s[i]):
    let start = i
    inc i
    while i < s.len and isIdentChar(s[i]):
      inc i
    result = s[start ..< i]

proc skipSpace(s: string, i: var int) =
  while i < s.len and s[i] in {' ', '\t'}:
    inc i

proc skipBrace(s: string, i: var int) =
  if i >= s.len or s[i] != '{':
    return
  var depth = 0
  while i < s.len:
    if s[i] == '{':
      inc depth
    elif s[i] == '}':
      dec depth
      if depth == 0:
        inc i
        return
    inc i

func starAfter(s: string, i: int): bool =
  var j = i
  if j < s.len and s[j] == '*':
    return true
  if j < s.len and s[j] == '[':
    var depth = 0
    while j < s.len:
      if s[j] == '[':
        inc depth
      elif s[j] == ']':
        dec depth
        if depth == 0:
          inc j
          break
      inc j
    if j < s.len and s[j] == '*':
      return true
  false

proc parseHead(line: string): tuple[kind, name: string, exported: bool] =
  var i = 0
  let s = line.strip
  result.kind = readIdent(s, i)
  if result.kind in ["import", "export", "include", "from"]:
    var rest = s[i .. ^1].strip
    let hash = rest.find(" #")
    if hash >= 0:
      rest = rest[0 ..< hash].strip
    if result.kind == "from":
      let at = rest.find(" import")
      if at >= 0:
        rest = rest[0 ..< at].strip
    result.name = rest
    return
  skipSpace(s, i)
  while i < s.len and s[i] == '{':
    skipBrace(s, i)
    skipSpace(s, i)
  result.name = readIdent(s, i)
  result.exported = starAfter(s, i)

func aloneKeyword(line: string): string =
  var s = line.strip
  let hash = s.find('#')
  if hash >= 0:
    s = s[0 ..< hash].strip
  if s in ["type", "const", "var", "let"]:
    result = s

proc joinLines(lines: seq[string], a, b: int): string =
  if b < a or a < 0 or a >= lines.len:
    return
  let stop = min(b, lines.len - 1)
  result = lines[a]
  for i in a + 1 .. stop:
    result.add '\n'
    result.add lines[i]

proc finish(item: var Item) =
  if item.kind in routineKinds:
    item.forward = findBodyEq(item.text) < 0

proc makeItem(lines: seq[string], first, start, last: int, section: string): Item =
  if section.len > 0:
    var i = 0
    let head = lines[start].strip
    let name = readIdent(head, i)
    result = Item(kind: section, name: name, exported: starAfter(head, i),
      firstLine: first + 1, lastLine: last + 1, text: joinLines(lines, first, last))
  else:
    let head = parseHead(lines[start])
    result = Item(kind: head.kind, name: head.name, exported: head.exported,
      firstLine: first + 1, lastLine: last + 1, text: joinLines(lines, first, last))
  finish(result)

const contWords = ["of", "else", "elif", "except", "finally", "and", "or", "xor",
  "not", "div", "mod", "shl", "shr", "in", "notin", "is", "isnot", "as", "from",
  "when", "if", "case", "while", "for", "block", "try", "yield", "return",
  "discard", "break", "mixin", "bind", "using", "static", "asm", "defer", "do",
  "object", "tuple", "enum", "ref", "ptr", "concept", "distinct", "nil", "true",
  "false"]

func looksLikeDecl(line: string): bool =
  var i = 0
  let name = readIdent(line.strip, i)
  if name.len == 0:
    return false
  if normIdent(name) in contWords:
    return false
  true

proc splitSection(lines: seq[string], first, start, last: int, kind: string): seq[Item] =
  result = @[]
  let bodyFrom = start + 1
  if bodyFrom > last:
    return
  var entryIndent = -1
  for i in bodyFrom .. last:
    if lines[i].strip.len > 0 and not lines[i].strip.startsWith('#'):
      entryIndent = indentOf(lines[i])
      break
  if entryIndent < 0:
    return
  var decls: seq[int] = @[]
  for i in bodyFrom .. last:
    if indentOf(lines[i]) == entryIndent and looksLikeDecl(lines[i]):
      decls.add i
  if decls.len == 0:
    result.add makeItem(lines, first, start, last, "")
    return
  var leads = newSeq[int](decls.len)
  for di, d in decls:
    var lead = d
    let limit = if di == 0: bodyFrom else: decls[di - 1] + 1
    var j = d - 1
    while j >= limit:
      let blank = lines[j].strip.len == 0
      let comment = lines[j].strip.len > 0 and lines[j].strip[0] == '#' and
        indentOf(lines[j]) == entryIndent
      if blank or comment:
        lead = j
        dec j
      else:
        break
    leads[di] = lead
  for di, d in decls:
    let endLine = if di + 1 < decls.len: leads[di + 1] - 1 else: last
    let entryFirst = if di == 0: first else: leads[di]
    result.add makeItem(lines, entryFirst, d, endLine, kind)

proc markOverload(items: var seq[Item]) =
  var groups: Table[string, seq[int]]
  for i, it in items:
    if it.name.len == 0:
      discard
    else:
      let key = normIdent(it.name)
      if key notin groups:
        groups[key] = @[]
      groups[key].add i
  for _, idxs in groups:
    if idxs.len < 2:
      discard
    else:
      var forwards, bodies, routines = 0
      for i in idxs:
        if items[i].kind in routineKinds:
          inc routines
          if items[i].forward:
            inc forwards
          else:
            inc bodies
      let pair = idxs.len == 2 and routines == 2 and forwards == 1 and bodies == 1
      if not pair:
        for i in idxs:
          items[i].overload = true

proc markCallees(items: var seq[Item]) =
  var spelling: Table[string, string]
  var names: HashSet[string]
  for it in items:
    if it.kind in routineKinds and it.name.len > 0:
      let key = normIdent(it.name)
      if key notin spelling:
        spelling[key] = it.name
      names.incl key
  for it in items.mitems:
    if it.kind notin routineKinds or it.forward:
      discard
    else:
      let eq = findBodyEq(it.text)
      if eq >= 0 and eq + 1 < it.text.len:
        let selfName = normIdent(it.name)
        var seen: HashSet[string]
        for ident in codeIdents(it.text[eq + 1 .. ^1]):
          let key = normIdent(ident)
          if key != selfName and key in names and key notin seen:
            seen.incl key
            it.callees.add spelling[key]

proc sourceLines(source: string): seq[string] =
  ## Lines of `source`. A newline ends the last line; it is not another line.
  result = source.splitLines
  if result.len > 0 and result[^1].len == 0 and source.len > 0 and
      source[^1] in {'\n', '\r'}:
    result.setLen(result.len - 1)

proc splitItems*(source: string): seq[Item] =
  ## Top-level items of a Nim source. A `type`, `const`, `var` or `let`
  ## section whose keyword stands alone is one item per entry.
  result = @[]
  let lines = sourceLines(source)
  var scan: Cursor
  var starts: seq[int] = @[]
  for i, line in lines:
    if not scan.inside and isItemStart(line):
      starts.add i
    scan.feedLine(line)
  if starts.len == 0:
    return
  var firsts = newSeq[int](starts.len)
  for i, st in starts:
    var lead = st
    let limit = if i == 0: 0 else: starts[i - 1] + 1
    var j = st - 1
    while j >= limit and isTopLeading(lines[j]):
      lead = j
      dec j
    firsts[i] = lead
  for i, st in starts:
    let last = if i + 1 < starts.len: firsts[i + 1] - 1 else: lines.len - 1
    let section = aloneKeyword(lines[st])
    if section.len > 0:
      result.add splitSection(lines, firsts[i], st, last, section)
    else:
      result.add makeItem(lines, firsts[i], st, last, "")
  markOverload(result)
  markCallees(result)

proc indexLine*(it: Item): string =
  ## One index row: kind, name, `exported` or `private`, first line, last line,
  ## then `overload` and the callee names when they apply.
  result = it.kind & "\t" & it.name & "\t" & (if it.exported: "exported" else: "private") &
    "\t" & $it.firstLine & "\t" & $it.lastLine
  if it.overload:
    result.add '\t'
    result.add "overload"
  if it.callees.len > 0:
    result.add '\t'
    result.add it.callees.join(",")

proc indexText*(source: string): string =
  ## The index of `source`, one item a line, ending with a newline when not empty.
  var lines: seq[string] = @[]
  for it in splitItems(source):
    lines.add indexLine(it)
  result = lines.join("\n")
  if lines.len > 0:
    result.add '\n'

proc runGit(repo: string, args: openArray[string]): tuple[output: string, code: int] =
  var cmd = "git"
  for a in args:
    cmd.add ' '
    cmd.add quoteShell(a)
  let ran = execCmdEx(cmd, workingDir = repo, options = {poStdErrToStdOut, poUsePath})
  result = (ran.output, ran.exitCode)

proc repoRoot(): string =
  let (output, code) = runGit(getCurrentDir(), ["rev-parse", "--show-toplevel"])
  if code != 0:
    userError("not in a git repository")
  result = output.strip

proc readAt(repo, rev, path: string): tuple[text: string, found: bool] =
  if rev.len == 0:
    let full = if isAbsolute(path): path else: repo / path
    if fileExists(full):
      return (readFile(full), true)
    return ("", false)
  let (output, code) = runGit(repo, ["show", rev & ":" & path])
  if code != 0:
    return ("", false)
  (output, true)

proc cmdIndex(file, rev: string) =
  let text = if rev.len == 0:
    if not fileExists(file):
      userError("no file " & file)
    readFile(file)
  else:
    let (got, found) = readAt(repoRoot(), rev, file)
    if not found:
      userError("no " & file & " at revision " & rev)
    got
  let printed = indexText(text)
  if printed.len > 0:
    stdout.write printed

proc usage(): string =
  "usage: movecheck index <file> [--rev:REV]"

proc main() =
  var
    args: seq[string] = @[]
    rev = ""
  for kind, key, val in getopt():
    case kind
    of cmdArgument:
      args.add key
    of cmdLongOption, cmdShortOption:
      case key
      of "rev": rev = val
      else: userError("unknown option --" & key)
    of cmdEnd:
      discard
  if args.len == 0:
    userError(usage())
  case args[0]
  of "index":
    if args.len < 2:
      userError("index needs a file")
    cmdIndex(args[1], rev)
  else:
    userError("unknown command " & args[0])

when isMainModule:
  try:
    main()
  except ValueError as e:
    stderr.writeLine "movecheck: " & e.msg
    quit 2
  except CatchableError as e:
    stderr.writeLine "movecheck: " & e.msg
    quit 2
