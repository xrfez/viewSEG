## Check that a move of top-level Nim items changed no text except what a map
## file allows.
##
## Usage, from the repository root:
##
##   nim r tools/movecheck.nim index <file> [--rev:REV]
##   nim r tools/movecheck.nim check --base:REV [--head:REV] [--src:DIR] <mapfile>
##   nim r tools/movecheck.nim busy [--against:BRANCH] <mapfile>
##
## A map file, one statement a line (`#` starts a comment):
##
##   file old.nim -> new.nim
##   sub bag.left -> c.left
##   forwarder stay
##   extract glue -> owner in new.nim
##   drift-ok Unit kept for its fields
##
## A `sub` matches style-insensitively. Applied or undone, it is written with
## the spelling in the map, not a normalised form.
##
## `check` compares `--base` with `--head` (empty: the work tree). It prints
## stayed diffs, every added item that no removed item matched (headed `new`,
## whole, with its file and line), silenced drift and failures, then a summary
## of moved, stayed-changed, added and removed-unmatched. An added item does
## not fail the check: a move may add imports, exports, forwarders and a module
## header, and the reviewer reads them. A run that has anything to read is
## never empty. Exit 1 when a removed item, an extract or an overload drift
## fails.
##
## Check (b), an `extract`: each owner's body, substitutions undone and
## indentation normalised, is one contiguous run of the base glue. The lines
## the head glue no longer has are exactly those bodies together. A line the
## glue lost that no owner holds fails, and so does an owner line the glue
## kept (a copy). Every owner is checked. Lines the glue gained are printed
## under (c), headed `gained`.
##
## `busy` lists local `track-*` branches
## not merged into `--against` (default: the current branch). A branch is
## listed when `git diff <against>...<branch>` changes a line of an item the
## map moves, forwards or extracts from, or inserts a line strictly inside
## that item, or directly after its last line when the first non-blank
## inserted line is indented. An insertion at column 0 is a new item, not a
## hit, and an insertion between items is not listed. Exit 1 if any;
## otherwise it prints `none`. Which items moved is read from `--against`
## (the work tree, when that branch is checked out), because the map does
## not name them.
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
## alone on its line is cut into entries. That keyword line belongs to no
## entry: an entry is its own lines plus the comment and blank lines directly
## above it inside the section. Leading and trailing blank lines are not part
## of an item's text, so a keyword line that appears or vanishes, and blank
## lines between entries, are not findings. `index` prints an entry's own
## first and last line.

import std/[algorithm, os, osproc, parseopt, sets, strutils, tables]

type
  Item* = object
    ## One top-level item, or one entry of a split section.
    kind*: string         ## the keyword that opens it
    name*: string         ## the declared name; empty when the line has none
    exported*: bool       ## true when the name is marked with `*`
    firstLine*: int       ## 1-based; a section keyword is not included
    lastLine*: int        ## 1-based, inclusive
    overload*: bool       ## another item of the file has the same name
    callees*: seq[string] ## other top-level routines the body mentions, in order
    text*: string         ## source, leading comments included; no section keyword or edge blanks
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

proc withoutEdgeBlanks(text: string): string =
  if text.len == 0:
    return
  let lines = text.splitLines
  var a = 0
  var b = lines.high
  while a <= b and lines[a].strip.len == 0:
    inc a
  while b >= a and lines[b].strip.len == 0:
    dec b
  if a > b:
    return
  result = lines[a]
  for i in a + 1 .. b:
    result.add '\n'
    result.add lines[i]

proc edgeTrim(lines: seq[string], a, b: int): tuple[a, b: int] =
  result.a = a
  result.b = b
  while result.a <= result.b and lines[result.a].strip.len == 0:
    inc result.a
  while result.b >= result.a and lines[result.b].strip.len == 0:
    dec result.b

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
  result.text = withoutEdgeBlanks(result.text)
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
    let trimmed = edgeTrim(lines, leads[di], endLine)
    if trimmed.a <= trimmed.b:
      result.add makeItem(lines, trimmed.a, d, trimmed.b, kind)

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
  ## section whose keyword stands alone is one item per entry. The keyword
  ## line is not part of any entry.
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

type
  Sub = object
    lhs: seq[string] ## normalized identifier parts, for comparison
    spell: string    ## left side as written, without a trailing dot
    right: string
    prefix: bool     ## the left side ended with `.`

  MapFile = object
    files: seq[tuple[oldPath, newPath: string]]
    subs: seq[Sub]
    forwarders: seq[string]
    extracts: seq[tuple[glue, owner, path: string]]
    driftOk: seq[tuple[typeName, reason: string]]

  CheckResult* = object
    ## What `check` found. `removed` is empty when every removed item was
    ## found, after substitutions, as an added item. `stayed` holds a unified
    ## diff of each item that remained and changed. `added` holds each new
    ## item that no removed item matched, whole, under a `new` heading.
    ## Stayed diffs and added items do not fail the check.
    removed*: seq[string]
    stayed*: seq[string]
    added*: seq[string] ## new items under (c); headed `new`; not a failure
    extracts*: seq[string] ## check (b); empty when every extract was found
    drift*: seq[string] ## check (d); empty when every mentioned type is reached
    silenced*: seq[string] ## drift-ok lines; printed, and not a failure
    nMoved*: int ## removed items found identical in a new file
    nStayed*: int ## stayed items whose text changed
    nAdded*: int ## added items no removed item matched
    nRemoved*: int ## removed items that were not an identical add

  Added = object
    path: string
    item: Item
    used: bool

proc splitArrow(body: string): tuple[left, right: string, ok: bool] =
  let at = body.find(" -> ")
  if at < 0:
    return
  (body[0 ..< at].strip, body[at + 4 .. ^1].strip, true)

proc parseSub(body: string, lineNo: int): Sub =
  let (left, right, ok) = splitArrow(body)
  if not ok or left.len == 0:
    userError("map line " & $lineNo & ": expected 'sub <text> -> <text>'")
  let prefix = left.endsWith(".")
  let core = if prefix: left[0 ..< ^1] else: left
  if core.len == 0 or core.endsWith("."):
    userError("map line " & $lineNo & ": " & left & " is not an identifier")
  result.lhs = @[]
  result.spell = core
  result.right = right
  result.prefix = prefix
  for bit in core.split('.'):
    if bit.len == 0 or not isIdentStart(bit[0]):
      userError("map line " & $lineNo & ": " & left & " is not an identifier")
    for ch in bit:
      if not isIdentChar(ch):
        userError("map line " & $lineNo & ": " & left & " is not an identifier")
    result.lhs.add normIdent(bit)

proc parseMap*(text: string): MapFile =
  ## The map file: `file`, `sub`, `forwarder`, `extract` and `drift-ok` lines.
  ## A bad line raises `ValueError` and names the line number.
  result.files = @[]
  result.subs = @[]
  result.forwarders = @[]
  result.extracts = @[]
  result.driftOk = @[]
  var lineNo = 0
  for raw in text.splitLines:
    inc lineNo
    let line = raw.strip
    if line.len == 0 or line[0] == '#':
      continue
    let cut = line.find(' ')
    let kind = if cut < 0: line else: line[0 ..< cut]
    let rest = if cut < 0: "" else: line[cut + 1 .. ^1].strip
    case kind
    of "file":
      let (left, right, ok) = splitArrow(rest)
      if not ok or left.len == 0 or right.len == 0:
        userError("map line " & $lineNo & ": expected 'file <old> -> <new>'")
      result.files.add (left, right)
    of "sub":
      result.subs.add parseSub(rest, lineNo)
    of "forwarder":
      if rest.len == 0 or ' ' in rest:
        userError("map line " & $lineNo & ": expected 'forwarder <name>'")
      result.forwarders.add rest
    of "extract":
      let (left, right, ok) = splitArrow(rest)
      if not ok or left.len == 0 or right.len == 0:
        userError("map line " & $lineNo & ": expected 'extract <glue> -> <owner> [in <path>]'")
      var owner = right
      var path = ""
      let at = right.find(" in ")
      if at >= 0:
        owner = right[0 ..< at].strip
        path = right[at + 4 .. ^1].strip
      if owner.len == 0 or (at >= 0 and path.len == 0):
        userError("map line " & $lineNo & ": expected 'extract <glue> -> <owner> [in <path>]'")
      result.extracts.add (left, owner, path)
    of "drift-ok":
      let sp = rest.find(' ')
      if sp <= 0:
        userError("map line " & $lineNo & ": expected 'drift-ok <type> <reason>'")
      result.driftOk.add (rest[0 ..< sp], rest[sp + 1 .. ^1].strip)
    else:
      userError("map line " & $lineNo & ": unknown statement " & kind)

type Chain = object
  parts: seq[string]
  spans: seq[tuple[a, b: int]]
  dots: seq[int]
  stop: int

proc readChain(text: string, i: int): Chain =
  result.parts = @[]
  result.spans = @[]
  result.dots = @[]
  var j = i
  while j < text.len:
    let start = j
    if text[j] == '`':
      let close = text.find('`', j + 1)
      if close < 0:
        break
      result.parts.add text[j + 1 ..< close]
      result.spans.add (j, close + 1)
      j = close + 1
    elif isIdentStart(text[j]):
      inc j
      while j < text.len and isIdentChar(text[j]):
        inc j
      result.parts.add text[start ..< j]
      result.spans.add (start, j)
    else:
      break
    if j < text.len and text[j] == '.':
      result.dots.add j
      inc j
      if j < text.len and (isIdentStart(text[j]) or text[j] == '`'):
        continue
      result.stop = j
      return
    result.stop = j
    return
  result.stop = j

proc partsTaken(sub: Sub, chain: Chain): int =
  if chain.parts.len < sub.lhs.len:
    return 0
  if sub.prefix and chain.dots.len < sub.lhs.len:
    return 0
  for k, part in sub.lhs:
    if normIdent(chain.parts[k]) != part:
      return 0
  sub.lhs.len

proc applySubs(text: string, subs: seq[Sub]): string =
  ## Replace dotted identifier prefixes. Longest left side wins. The
  ## replacement is not scanned again. Strings and comments are left alone.
  if subs.len == 0:
    return text
  result = ""
  var c: Cursor
  var copied = 0
  while c.i < text.len:
    let ch = text[c.i]
    let identHere = c.mode == smNone and c.blockDepth == 0 and
      (isIdentStart(ch) or ch == '`') and
      not ((ch == 'r' or ch == 'R') and c.i + 1 < text.len and text[c.i + 1] == '"')
    if identHere:
      let chain = readChain(text, c.i)
      var best = -1
      var bestLen = 0
      for si, sub in subs:
        let n = partsTaken(sub, chain)
        if n > bestLen:
          bestLen = n
          best = si
      if best >= 0:
        let sub = subs[best]
        let endAt = if sub.prefix: chain.dots[bestLen - 1] + 1 else: chain.spans[bestLen - 1].b
        result.add text[copied ..< c.i]
        result.add sub.right
        copied = endAt
        c.i = endAt
      else:
        c.i = chain.stop
    else:
      c.step(text)
  result.add text[copied .. ^1]

proc undoSubs(text: string, subs: seq[Sub]): string =
  ## `applySubs` in reverse: each right side is put back to its left side,
  ## written with the spelling in the map.
  var flipped: seq[Sub] = @[]
  for sub in subs:
    var left = sub.spell
    if sub.prefix:
      left.add '.'
    var back = Sub(right: left, prefix: sub.right.endsWith("."))
    let core = if back.prefix: sub.right[0 ..< ^1] else: sub.right
    back.lhs = @[]
    if core.len > 0:
      for bit in core.split('.'):
        if bit.len > 0:
          back.lhs.add normIdent(bit)
    if back.lhs.len > 0:
      flipped.add back
  applySubs(text, flipped)

proc firstDiff(a, b: string): tuple[line: int, left, right: string] =
  let al = a.splitLines
  let bl = b.splitLines
  var n = 0
  while n < al.len and n < bl.len and al[n] == bl[n]:
    inc n
  result.line = n + 1
  result.left = if n < al.len: al[n] else: "<end>"
  result.right = if n < bl.len: bl[n] else: "<end>"

proc unified(oldText, newText: string): string =
  let a = oldText.splitLines
  let b = newText.splitLines
  if a.len == 0 and b.len == 0:
    return ""
  if a.len * b.len > 400000:
    let diff = firstDiff(oldText, newText)
    return "@@ line " & $diff.line & " @@\n-" & diff.left & "\n+" & diff.right
  var dp = newSeq[seq[int]](a.len + 1)
  for i in 0 .. a.len:
    dp[i] = newSeq[int](b.len + 1)
  for i in countdown(a.len - 1, 0):
    for j in countdown(b.len - 1, 0):
      if a[i] == b[j]:
        dp[i][j] = dp[i + 1][j + 1] + 1
      else:
        dp[i][j] = max(dp[i + 1][j], dp[i][j + 1])
  var i = 0
  var j = 0
  var lines: seq[string] = @[]
  while i < a.len or j < b.len:
    if i < a.len and j < b.len and a[i] == b[j]:
      lines.add " " & a[i]
      inc i
      inc j
    elif j < b.len and (i == a.len or dp[i][j + 1] >= dp[i + 1][j]):
      lines.add "+" & b[j]
      inc j
    else:
      lines.add "-" & a[i]
      inc i
  result = "@@ -1," & $a.len & " +1," & $b.len & " @@\n" & lines.join("\n")

proc ensureRev(repo, rev: string) =
  if rev.len == 0:
    return
  let (_, code) = runGit(repo, ["rev-parse", "--verify", "--quiet", rev])
  if code != 0:
    userError("no revision " & rev)

proc itemsAt(repo, rev, path: string): seq[Item] =
  let (text, found) = readAt(repo, rev, path)
  if not found:
    return @[]
  splitItems(text)

proc classify(baseItems, headItems: seq[Item]): tuple[
    stayed: seq[tuple[oldItem, newItem: Item]], removed, added: seq[Item]] =
  result.stayed = @[]
  result.removed = @[]
  result.added = @[]
  var used = newSeq[bool](headItems.len)
  var baseLeft: seq[Item] = @[]
  for it in baseItems:
    var found = -1
    for j, other in headItems:
      if not used[j] and other.text == it.text:
        found = j
        break
    if found >= 0:
      used[found] = true
    else:
      baseLeft.add it
  var remain: seq[Item] = @[]
  for j, other in headItems:
    if not used[j]:
      remain.add other
  var usedR = newSeq[bool](remain.len)
  for it in baseLeft:
    var found = -1
    for j, other in remain:
      if not usedR[j] and other.kind == it.kind and normIdent(other.name) == normIdent(it.name):
        found = j
        break
    if found >= 0:
      usedR[found] = true
      result.stayed.add (it, remain[found])
    else:
      result.removed.add it
  for j, other in remain:
    if not usedR[j]:
      result.added.add other

proc checkExtracts(report: var CheckResult, repo, baseRev, headRev: string, parsed: MapFile)

proc checkDrift(report: var CheckResult, repo, headRev, srcDir: string, parsed: MapFile,
    added: seq[Added])

proc formatNew(path: string, it: Item): string =
  result = "new " & it.kind & " " & it.name & " (" & path & ") line " & $it.firstLine
  result.add '\n'
  result.add it.text

proc checkMove*(repo, baseRev, headRev, mapText: string, srcDir = "src"): CheckResult =
  ## Compare `baseRev` with `headRev` (empty: the work tree) using the map.
  ## `srcDir` (absolute, or relative to `repo`) is where check (d) looks for
  ## operator definitions. A missing revision or a bad map line raises `ValueError`.
  ## Added items that no removed item matched are listed in `added` and do not
  ## fail the check.
  result = CheckResult(removed: @[], stayed: @[], added: @[], extracts: @[], drift: @[],
    silenced: @[])
  if baseRev.len == 0:
    userError("check needs a base revision")
  ensureRev(repo, baseRev)
  ensureRev(repo, headRev)
  let parsed = parseMap(mapText)
  if parsed.files.len == 0:
    userError("map has no file line")
  var added: seq[Added] = @[]
  for pair in parsed.files:
    let baseNew = itemsAt(repo, baseRev, pair.newPath)
    let headNew = itemsAt(repo, headRev, pair.newPath)
    for it in classify(baseNew, headNew).added:
      added.add Added(path: pair.newPath, item: it)
  var forwarders: HashSet[string]
  for name in parsed.forwarders:
    forwarders.incl normIdent(name)
  for pair in parsed.files:
    let (_, found) = readAt(repo, baseRev, pair.oldPath)
    if not found:
      userError("no " & pair.oldPath & " at revision " & baseRev)
    let baseOld = itemsAt(repo, baseRev, pair.oldPath)
    let headOld = itemsAt(repo, headRev, pair.oldPath)
    let split = classify(baseOld, headOld)
    var nMoved = 0
    var nStayed = 0
    for stayed in split.stayed:
      if stayed.oldItem.text != stayed.newItem.text:
        inc nStayed
        let label = if normIdent(stayed.oldItem.name) in forwarders: "forwarder " else: "stayed "
        result.stayed.add label & stayed.oldItem.name & " (" & pair.oldPath & ")\n" &
          unified(stayed.oldItem.text, stayed.newItem.text)
    for removed in split.removed:
      let want = applySubs(removed.text, parsed.subs)
      var exact = -1
      for i, ad in added:
        if not ad.used and ad.item.text == want:
          exact = i
          break
      if exact >= 0:
        added[exact].used = true
        inc nMoved
      else:
        var cand = -1
        let wantName = normIdent(applySubs(removed.name, parsed.subs))
        for i, ad in added:
          if not ad.used and ad.item.kind == removed.kind and normIdent(ad.item.name) == wantName:
            cand = i
            break
        if cand < 0:
          result.removed.add "removed " & removed.name & " (" & pair.oldPath &
            ") has no added item in a new file"
        else:
          added[cand].used = true
          let diff = firstDiff(want, added[cand].item.text)
          result.removed.add "removed " & removed.name & " (" & pair.oldPath &
            ") differs from " & added[cand].item.name & " (" & added[cand].path &
            ") at line " & $diff.line & ": " & diff.left & " / " & diff.right
    for it in split.added:
      result.added.add formatNew(pair.oldPath, it)
    result.nMoved += nMoved
    result.nStayed += nStayed
  for ad in added:
    if not ad.used:
      result.added.add formatNew(ad.path, ad.item)
  result.nAdded = result.added.len
  result.nRemoved = result.removed.len
  checkExtracts(result, repo, baseRev, headRev, parsed)
  checkDrift(result, repo, headRev, srcDir, parsed, added)

proc renderCheck*(got: CheckResult): string =
  ## What `check` prints. New items, stayed diffs and the summary are included,
  ## so a run that has anything to read is never empty. The summary is last.
  var parts: seq[string] = @[]
  for line in got.stayed:
    parts.add line
  for line in got.added:
    parts.add line
  for line in got.silenced:
    parts.add line
  for line in got.removed:
    parts.add line
  for line in got.extracts:
    parts.add line
  for line in got.drift:
    parts.add line
  parts.add "summary: moved " & $got.nMoved & ", stayed-changed " & $got.nStayed &
    ", added " & $got.nAdded & ", removed-unmatched " & $got.nRemoved
  result = parts.join("\n")

proc bodyLines(it: Item): seq[string] =
  result = @[]
  let eq = findBodyEq(it.text)
  if eq < 0 or eq + 1 >= it.text.len:
    return
  result = it.text[eq + 1 .. ^1].splitLines
  if result.len > 0 and result[0].strip.len == 0:
    result = result[1 .. ^1]

proc dedent(lines: seq[string]): seq[string] =
  result = @[]
  var mind = high(int)
  for line in lines:
    if line.strip.len > 0:
      mind = min(mind, indentOf(line))
  if mind == high(int):
    mind = 0
  for line in lines:
    if line.strip.len == 0:
      result.add ""
    elif line.len >= mind:
      result.add line[mind .. ^1]
    else:
      result.add line.strip

proc routinesNamed(items: seq[Item], name: string): seq[Item] =
  result = @[]
  let key = normIdent(name)
  for it in items:
    if it.kind in routineKinds and not it.forward and normIdent(it.name) == key:
      result.add it

proc runAt(hay, needle: seq[string]): int =
  ## Index in `hay` where `needle` sits as a contiguous run, or -1.
  result = -1
  if needle.len == 0:
    return 0
  if hay.len < needle.len:
    return -1
  for start in 0 .. hay.len - needle.len:
    var same = true
    for k, line in needle:
      if hay[start + k] != line:
        same = false
        break
    if same:
      return start

proc firstMiss(hay, needle: seq[string]): tuple[line: int, have, want: string] =
  ## 1-based line of `needle` that first fails, at the alignment that matches longest.
  result = (1, "<end>", if needle.len > 0: needle[0] else: "")
  var bestLen = -1
  for start in 0 .. hay.len:
    var n = 0
    while n < needle.len and start + n < hay.len and hay[start + n] == needle[n]:
      inc n
    if n > bestLen:
      bestLen = n
      let at = if n < needle.len: n else: needle.len - 1
      let have = if start + at < hay.len: hay[start + at] else: "<end>"
      let want = if at < needle.len: needle[at] else: "<end>"
      result = (at + 1, have, want)

proc applyUndo(lines: seq[string], subs: seq[Sub]): seq[string]

proc lineDelta(base, head: seq[string]): tuple[lost: seq[string], gainedAt: seq[int]] =
  ## Lines `head` no longer has, and the indices in `head` it gained.
  result.lost = @[]
  result.gainedAt = @[]
  let n = base.len
  let m = head.len
  if n == 0 and m == 0:
    return
  if n > 0 and m > 400000 div n:
    var have = initTable[string, int]()
    for line in head:
      if line in have: have[line] += 1 else: have[line] = 1
    var seen = initTable[string, int]()
    for line in base:
      let used = if line in seen: seen[line] else: 0
      let cap = if line in have: have[line] else: 0
      if used < cap:
        if line in seen: seen[line] += 1 else: seen[line] = 1
      else:
        result.lost.add line
    seen = initTable[string, int]()
    var baseCount = initTable[string, int]()
    for line in base:
      if line in baseCount: baseCount[line] += 1 else: baseCount[line] = 1
    for j, line in head:
      let used = if line in seen: seen[line] else: 0
      let cap = if line in baseCount: baseCount[line] else: 0
      if used < cap:
        if line in seen: seen[line] += 1 else: seen[line] = 1
      else:
        result.gainedAt.add j
    return
  var dp = newSeq[seq[int]](n + 1)
  for i in 0 .. n:
    dp[i] = newSeq[int](m + 1)
  for i in countdown(n - 1, 0):
    for j in countdown(m - 1, 0):
      if base[i] == head[j]:
        dp[i][j] = dp[i + 1][j + 1] + 1
      else:
        dp[i][j] = max(dp[i + 1][j], dp[i][j + 1])
  var i = 0
  var j = 0
  while i < n or j < m:
    if i < n and j < m and base[i] == head[j]:
      inc i
      inc j
    elif j < m and (i == n or dp[i][j + 1] >= dp[i + 1][j]):
      result.gainedAt.add j
      inc j
    else:
      result.lost.add base[i]
      inc i

proc bagOf(lines: seq[string]): Table[string, int] =
  result = initTable[string, int]()
  for line in lines:
    if line in result:
      result[line] += 1
    else:
      result[line] = 1

proc bagsEqual(a, b: seq[string]): bool =
  bagOf(a) == bagOf(b)

proc accountMsg(who, glue, path: string, ownerLines, lost: seq[string]): string =
  if bagsEqual(ownerLines, lost):
    return ""
  let have = bagOf(ownerLines)
  let want = bagOf(lost)
  for line in lost:
    let nHave = if line in have: have[line] else: 0
    if nHave < want[line]:
      return "extract " & who & " from " & glue & " (" & path &
        "): lost line no owner holds: " & line
  for line in ownerLines:
    let nWant = if line in want: want[line] else: 0
    if have[line] > nWant:
      return "extract " & who & " from " & glue & " (" & path & "): glue kept " & line
  "extract " & who & " from " & glue & " (" & path & "): owner lines are not the lines glue lost"

proc firstNamed(repo, rev: string, paths: seq[string], name: string): tuple[
    path: string, item: Item, ok: bool] =
  for path in paths:
    let found = routinesNamed(itemsAt(repo, rev, path), name)
    if found.len > 0:
      return (path, found[0], true)

proc checkExtracts(report: var CheckResult, repo, baseRev, headRev: string, parsed: MapFile) =
  var oldPaths: seq[string] = @[]
  var newPaths: seq[string] = @[]
  for pair in parsed.files:
    oldPaths.add pair.oldPath
    newPaths.add pair.newPath
  var glueOrder: seq[string] = @[]
  var ownersOf = initTable[string, seq[tuple[owner, path: string]]]()
  for ex in parsed.extracts:
    if ex.glue notin ownersOf:
      ownersOf[ex.glue] = @[]
      glueOrder.add ex.glue
    ownersOf[ex.glue].add (ex.owner, ex.path)
  for glue in glueOrder:
    let base = firstNamed(repo, baseRev, oldPaths, glue)
    let head = firstNamed(repo, headRev, oldPaths, glue)
    if not base.ok:
      report.extracts.add "extract " & glue & ": no such proc at the base revision"
    elif not head.ok:
      report.extracts.add "extract " & glue & ": no such proc at the head"
    else:
      let baseBody = dedent(bodyLines(base.item))
      let headRaw = dedent(bodyLines(head.item))
      let headCmp = applyUndo(headRaw, parsed.subs)
      let delta = lineDelta(baseBody, headCmp)
      var ownerLines: seq[string] = @[]
      var ownerNames: seq[string] = @[]
      var runsOk = true
      for spec in ownersOf[glue]:
        let own = if spec.path.len > 0:
            firstNamed(repo, headRev, @[spec.path], spec.owner)
          else:
            firstNamed(repo, headRev, newPaths, spec.owner)
        if not own.ok:
          report.extracts.add "extract " & spec.owner & ": no such proc in a new file"
          runsOk = false
        else:
          let needle = dedent(bodyLines(own.item).applyUndo(parsed.subs))
          if runAt(baseBody, needle) < 0:
            let bad = firstMiss(baseBody, needle)
            report.extracts.add "extract " & spec.owner & " from " & glue & " (" &
              base.path & ") fails at line " & $bad.line & ": " & bad.want & " / " & bad.have
            runsOk = false
          else:
            ownerNames.add spec.owner
            for line in needle:
              ownerLines.add line
      if runsOk:
        let who = if ownerNames.len > 0: ownerNames.join(", ") else: glue
        let msg = accountMsg(who, glue, base.path, ownerLines, delta.lost)
        if msg.len > 0:
          report.extracts.add msg
      if delta.gainedAt.len > 0:
        var gain = "gained " & glue & " (" & base.path & ")"
        let sameLen = headRaw.len == headCmp.len
        for idx in delta.gainedAt:
          gain.add '\n'
          if sameLen and idx < headRaw.len:
            gain.add headRaw[idx]
          elif idx < headCmp.len:
            gain.add headCmp[idx]
        report.stayed.add gain

proc applyUndo(lines: seq[string], subs: seq[Sub]): seq[string] =
  result = undoSubs(lines.join("\n"), subs).splitLines

const driftOps = ["==", "<", "<=", "$", "cmp", "hash"]

proc moduleId(rel: string): string =
  if rel.endsWith(".nim"):
    result = rel[0 ..< rel.len - 4]
  else:
    result = rel

proc cleanRel(path: string): string =
  result = path.replace('\\', '/')
  if result.startsWith("./"):
    result = result[2 .. ^1]

proc listNim(repo, rev, root: string): seq[string] =
  result = @[]
  if rev.len == 0:
    if not dirExists(root):
      return
    for f in walkDirRec(root):
      let slash = f.replace('\\', '/')
      if slash.endsWith(".nim") and "/.git/" notin slash:
        result.add cleanRel(f.relativePath(root))
    return
  let (output, code) = runGit(repo, ["ls-tree", "-r", "--name-only", rev])
  if code != 0:
    return
  let rootN = root.normalizedPath
  for line in output.splitLines:
    if not line.endsWith(".nim"):
      continue
    let full = (repo / line).normalizedPath
    if full == rootN or full.startsWith(rootN & DirSep):
      result.add cleanRel(full.relativePath(rootN))

proc readNim(repo, rev, root, rel: string): string =
  let full = root / rel
  if rev.len == 0:
    if fileExists(full):
      result = readFile(full)
    return
  let (text, found) = readAt(repo, rev, full.relativePath(repo))
  if found:
    result = text

proc underRoot(root, repo, path: string): string =
  let full = if isAbsolute(path): path else: repo / path
  let rootN = root.normalizedPath
  let fullN = full.normalizedPath
  if fullN == rootN or fullN.startsWith(rootN & DirSep):
    result = cleanRel(fullN.relativePath(rootN))
  else:
    result = cleanRel(path)

proc firstParamType(text: string): string =
  let eq = findBodyEq(text)
  let sig = if eq >= 0: text[0 ..< eq] else: text
  let open = sig.find('(')
  if open < 0:
    return
  var i = open + 1
  while i < sig.len and sig[i] != ')' and sig[i] != ':':
    inc i
  if i >= sig.len or sig[i] != ':':
    return
  inc i
  skipSpace(sig, i)
  while true:
    let save = i
    let word = readIdent(sig, i)
    if word in ["var", "lent", "sink", "owned", "out"]:
      skipSpace(sig, i)
    else:
      i = save
      break
  result = readIdent(sig, i)

proc specsOf(kind, text: string): seq[string] =
  result = @[]
  let lines = text.splitLines
  var start = -1
  for n, line in lines:
    let s = line.strip
    if s == kind or s.startsWith(kind & " ") or s.startsWith(kind & "\t"):
      start = n
      break
  if start < 0:
    return
  var body = lines[start]
  for n in start + 1 ..< lines.len:
    body.add '\n'
    body.add lines[n]
  var i = 0
  discard readIdent(body, i)
  while i < body.len:
    while i < body.len and body[i] in {' ', '\t', '\n', '\r', ','}:
      inc i
    if i >= body.len:
      break
    if body[i] == '#':
      while i < body.len and body[i] != '\n':
        inc i
      continue
    if body[i] == '{':
      skipBrace(body, i)
      continue
    if body[i] != '`' and body[i] != '.' and not isIdentStart(body[i]):
      inc i
      continue
    let specStart = i
    if body[i] == '`':
      let close = body.find('`', i + 1)
      if close < 0:
        break
      i = close + 1
    else:
      inc i
      while i < body.len and (isIdentChar(body[i]) or body[i] in {'/', '.', '\\'}):
        inc i
    if i == specStart:
      continue
    result.add body[specStart ..< i]
    skipSpace(body, i)
    let save = i
    let word = readIdent(body, i)
    if word == "as":
      discard readIdent(body, i)
    elif word == "except":
      var depth = 0
      while i < body.len and body[i] != '\n' and not (body[i] == ',' and depth == 0):
        if body[i] == '(':
          inc depth
        elif body[i] == ')' and depth > 0:
          dec depth
        inc i
    else:
      i = save

proc resolveSpec(fromRel, spec: string, known: HashSet[string]): string =
  var spec = spec.replace('\\', '/')
  if spec.endsWith(".nim"):
    spec = spec[0 ..< spec.len - 4]
  var cands: seq[string] = @[]
  let dir = fromRel.splitFile.dir
  if spec.startsWith("."):
    cands.add cleanRel((dir / spec).normalizedPath)
  else:
    cands.add spec
    if dir.len > 0:
      cands.add cleanRel((dir / spec).normalizedPath)
  for cand in cands:
    if cand in known:
      return cand
    let slash = cand.rfind('/')
    let tail = if slash >= 0: cand[slash + 1 .. ^1] else: cand
    let nested = cand & "/" & tail
    if nested in known:
      return nested

proc mentionsType(text, typeName: string): bool =
  let key = normIdent(typeName)
  for id in codeIdents(text):
    if normIdent(id) == key:
      return true

proc reachedModules(newRel, newText: string, known: HashSet[string],
    exportOf: Table[string, seq[string]]): HashSet[string] =
  result = initHashSet[string]()
  let own = moduleId(newRel)
  if own in known:
    result.incl own
  var stack: seq[string] = @[]
  for kind in ["import", "export"]:
    for spec in specsOf(kind, newText):
      let id = resolveSpec(newRel, spec, known)
      if id.len > 0:
        stack.add id
  var seen: HashSet[string]
  while stack.len > 0:
    let cur = stack.pop
    if cur in seen:
      continue
    seen.incl cur
    result.incl cur
    if cur in exportOf:
      for exp in exportOf[cur]:
        if exp notin seen:
          stack.add exp

type SrcMod = object
  rel: string
  exports: seq[string]
  ops: seq[tuple[op, typeName: string]]

proc checkDrift(report: var CheckResult, repo, headRev, srcDir: string, parsed: MapFile,
    added: seq[Added]) =
  var silent: HashSet[string]
  for ok in parsed.driftOk:
    silent.incl normIdent(ok.typeName)
    report.silenced.add "drift-ok " & ok.typeName & ": " & ok.reason
  let root = if isAbsolute(srcDir): srcDir else: repo / srcDir
  if headRev.len == 0 and not dirExists(root):
    return
  var known: HashSet[string]
  var mods: seq[SrcMod] = @[]
  for rel in listNim(repo, headRev, root):
    known.incl moduleId(rel)
    let text = readNim(repo, headRev, root, rel)
    var exports: seq[string] = @[]
    var ops: seq[tuple[op, typeName: string]] = @[]
    for it in splitItems(text):
      if it.kind == "export":
        for spec in specsOf("export", it.text):
          exports.add spec
      elif it.kind in routineKinds and normIdent(it.name) in driftOps:
        let ty = firstParamType(it.text)
        if ty.len > 0:
          ops.add (it.name, ty)
    mods.add SrcMod(rel: rel, exports: exports, ops: ops)
  var exportOf: Table[string, seq[string]]
  for m in mods:
    let id = moduleId(m.rel)
    var ids: seq[string] = @[]
    for spec in m.exports:
      let got = resolveSpec(m.rel, spec, known)
      if got.len > 0 and got != id:
        ids.add got
    exportOf[id] = ids
  var moved: Table[string, string]
  for ad in added:
    if ad.path notin moved:
      moved[ad.path] = ""
    moved[ad.path].add ad.item.text
    moved[ad.path].add '\n'
  var reported: HashSet[string]
  for pair in parsed.files:
    if pair.newPath notin moved or moved[pair.newPath].len == 0:
      continue
    let (newText, _) = readAt(repo, headRev, pair.newPath)
    let newRel = underRoot(root, repo, pair.newPath)
    let reached = reachedModules(newRel, newText, known, exportOf)
    for m in mods:
      let id = moduleId(m.rel)
      for op in m.ops:
        if normIdent(op.typeName) in silent:
          continue
        if not mentionsType(moved[pair.newPath], op.typeName):
          continue
        if id in reached:
          continue
        let key = pair.newPath & "\0" & normIdent(op.typeName) & "\0" & id
        if key in reported:
          continue
        reported.incl key
        report.drift.add "drift: " & pair.newPath & " mentions " & op.typeName &
          ", whose " & op.op & " is defined in " & m.rel & ", which it does not import"

proc cmdCheck(baseRev, headRev, srcDir, mapPath: string) =
  if not fileExists(mapPath):
    userError("no file " & mapPath)
  let got = checkMove(repoRoot(), baseRev, headRev, readFile(mapPath), srcDir)
  echo renderCheck(got)
  if got.removed.len > 0 or got.extracts.len > 0 or got.drift.len > 0:
    quit 1

proc stripAB(path: string): string =
  var p = path
  if p.len >= 2 and p[0] == '"' and p[^1] == '"':
    p = p[1 ..< ^1]
  if p.startsWith("a/") or p.startsWith("b/"):
    p = p[2 .. ^1]
  result = p

type
  Insert = object
    pred: int
    nxt: int
    text: seq[string]
  DiffHunk = object
    path: string
    lines: seq[int]
    inserts: seq[Insert]

proc diffHunks(diffText: string): seq[DiffHunk] =
  ## Old-side lines a hunk deletes, and insertions as the old lines they sit
  ## between (`pred` before the insert, `nxt` after). Consecutive added lines
  ## are one insert. A zero-count hunk header names the line before the insert.
  result = @[]
  var path = ""
  var oldLine = 0
  var zero = false
  var active = false
  var touched: seq[int] = @[]
  var inserts: seq[Insert] = @[]
  template flush() =
    if active and path.len > 0 and (touched.len > 0 or inserts.len > 0):
      result.add DiffHunk(path: path, lines: touched, inserts: inserts)
    touched = @[]
    inserts = @[]
    active = false
  for line in diffText.splitLines:
    if line.startsWith("diff --git "):
      flush()
      let parts = line.split(' ')
      if parts.len >= 4:
        path = stripAB(parts[^1])
      else:
        path = ""
    elif line.startsWith("@@ "):
      flush()
      let bits = line.split(' ')
      if bits.len < 2 or bits[1].len < 2 or bits[1][0] != '-':
        continue
      let body = bits[1][1 .. ^1]
      let comma = body.find(',')
      if comma < 0:
        oldLine = parseInt(body)
        zero = false
      else:
        oldLine = parseInt(body[0 ..< comma])
        zero = parseInt(body[comma + 1 .. ^1]) == 0
      active = true
      touched = @[]
      inserts = @[]
    elif active:
      if line.len == 0:
        discard
      elif line[0] == '+':
        let nxt = if zero: oldLine + 1 else: oldLine
        let pred = nxt - 1
        let added = if line.len > 1: line[1 .. ^1] else: ""
        if inserts.len > 0 and inserts[^1].pred == pred and inserts[^1].nxt == nxt:
          inserts[^1].text.add added
        else:
          inserts.add Insert(pred: pred, nxt: nxt, text: @[added])
      elif line[0] == '-':
        touched.add oldLine
        inc oldLine
        zero = false
      elif line[0] == '\\':
        discard
      else:
        inc oldLine
        zero = false
  flush()

proc contentSpan(lines: seq[string], it: Item): tuple[a, b: int] =
  ## 1-based span of `it`, without leading or trailing blank lines.
  result.a = it.firstLine
  result.b = it.lastLine
  while result.a <= result.b and result.a >= 1 and result.a <= lines.len and
      lines[result.a - 1].strip.len == 0:
    inc result.a
  while result.b >= result.a and result.b >= 1 and result.b <= lines.len and
      lines[result.b - 1].strip.len == 0:
    dec result.b

func insertInside(span: tuple[a, b: int], pred, nxt: int): bool =
  pred >= span.a and nxt <= span.b and pred < nxt

func addedContinues(text: seq[string]): bool =
  ## True when the first non-blank inserted line is indented.
  for line in text:
    if line.strip.len > 0:
      return indentOf(line) > 0
  false

proc trackBranches(repo, against: string): seq[string] =
  result = @[]
  let (output, code) = runGit(repo, ["-c", "color.ui=never", "branch", "--no-merged",
    against, "--list", "track-*"])
  if code != 0:
    userError("no revision " & against)
  for raw in output.splitLines:
    var line = raw.strip
    if line.startsWith("*"):
      line = line[1 .. ^1].strip
    if line.startsWith("track-"):
      result.add line
  result.sort()

proc mergeBase(repo, a, b: string): string =
  let (output, code) = runGit(repo, ["merge-base", a, b])
  if code == 0:
    result = output.strip

proc postRev(repo, against: string): string =
  ## Empty when `against` is the checked-out branch, so an uncommitted move counts.
  let (output, code) = runGit(repo, ["rev-parse", "--abbrev-ref", "HEAD"])
  if code == 0 and (output.strip == against or against == "HEAD"):
    return ""
  result = against

proc interestAt(repo, preRev, postRev: string, parsed: MapFile): HashSet[string] =
  result = initHashSet[string]()
  for pair in parsed.files:
    for it in classify(itemsAt(repo, preRev, pair.oldPath),
        itemsAt(repo, postRev, pair.oldPath)).removed:
      if it.name.len > 0:
        result.incl normIdent(it.name)
  for name in parsed.forwarders:
    result.incl normIdent(name)
  for ex in parsed.extracts:
    result.incl normIdent(ex.glue)

proc busyCheck*(repo, against, mapText: string): seq[string] =
  ## Local `track-*` branches not merged into `against` whose diff changes a
  ## line of an item the map moves, forwards or extracts from, or inserts a
  ## line strictly inside that item, or directly after its last line when the
  ## first non-blank inserted line is indented. A column-0 insertion is a new
  ## item, not a hit. Empty when none. A missing branch or a bad map line
  ## raises `ValueError`.
  result = @[]
  if against.len == 0:
    userError("busy needs a branch")
  ensureRev(repo, against)
  let parsed = parseMap(mapText)
  if parsed.files.len == 0:
    userError("map has no file line")
  let post = postRev(repo, against)
  var oldPaths: seq[string] = @[]
  for pair in parsed.files:
    oldPaths.add pair.oldPath
  for branch in trackBranches(repo, against):
    let pre = mergeBase(repo, against, branch)
    if pre.len == 0:
      continue
    let names = interestAt(repo, pre, post, parsed)
    if names.len == 0:
      continue
    var args = @["-c", "color.ui=never", "diff", against & "..." & branch, "--"]
    for path in oldPaths:
      args.add path
    let (diffText, code) = runGit(repo, args)
    if code != 0:
      continue
    for hit in diffHunks(diffText):
      let (text, found) = readAt(repo, pre, hit.path)
      if not found:
        continue
      let lines = sourceLines(text)
      let items = splitItems(text)
      var byItem: Table[int, seq[int]]
      for line in hit.lines:
        var idx = -1
        for i, it in items:
          if line >= it.firstLine and line <= it.lastLine and normIdent(it.name) in names:
            idx = i
            break
        if idx >= 0:
          if idx notin byItem:
            byItem[idx] = @[]
          byItem[idx].add line
      for ins in hit.inserts:
        var idx = -1
        for i, it in items:
          if normIdent(it.name) in names:
            let span = contentSpan(lines, it)
            let inside = insertInside(span, ins.pred, ins.nxt)
            let after = ins.pred == span.b and addedContinues(ins.text)
            if inside or after:
              idx = i
              break
        if idx >= 0:
          if idx notin byItem:
            byItem[idx] = @[]
          byItem[idx].add ins.pred
      var idxs: seq[int] = @[]
      for idx, _ in byItem:
        idxs.add idx
      idxs.sort()
      for idx in idxs:
        var lo = byItem[idx][0]
        var hi = lo
        for n in byItem[idx]:
          if n < lo:
            lo = n
          if n > hi:
            hi = n
        result.add branch & ": " & items[idx].name & " (" & hit.path & ") lines " &
          $lo & "-" & $hi

proc cmdBusy(against, mapPath: string) =
  if not fileExists(mapPath):
    userError("no file " & mapPath)
  var branch = against
  if branch.len == 0:
    let (output, code) = runGit(repoRoot(), ["rev-parse", "--abbrev-ref", "HEAD"])
    if code != 0 or output.strip == "HEAD":
      userError("busy needs --against")
    branch = output.strip
  let got = busyCheck(repoRoot(), branch, readFile(mapPath))
  if got.len == 0:
    echo "none"
  else:
    for line in got:
      echo line
    quit 1

proc usage(): string =
  "usage: movecheck index <file> [--rev:REV]\n" &
    "       movecheck check --base:REV [--head:REV] [--src:DIR] <mapfile>\n" &
    "       movecheck busy [--against:BRANCH] <mapfile>"

proc main() =
  var
    args: seq[string] = @[]
    rev = ""
    baseRev = ""
    headRev = ""
    srcDir = "src"
    against = ""
  for kind, key, val in getopt():
    case kind
    of cmdArgument:
      args.add key
    of cmdLongOption, cmdShortOption:
      case key
      of "rev": rev = val
      of "base": baseRev = val
      of "head": headRev = val
      of "src": srcDir = val
      of "against": against = val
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
  of "check":
    if args.len < 2:
      userError("check needs a map file")
    if baseRev.len == 0:
      userError("check needs --base")
    cmdCheck(baseRev, headRev, srcDir, args[1])
  of "busy":
    if args.len < 2:
      userError("busy needs a map file")
    cmdBusy(against, args[1])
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
