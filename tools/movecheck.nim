## Check that a move of top-level Nim items changed no text except what a map
## file allows.
##
## Usage, from the repository root
##
## ```
##   nim r tools/movecheck.nim index <file> [--rev:REV]
##   nim r tools/movecheck.nim check --base:REV [--head:REV] [--src:DIR] <mapfile>
##   nim r tools/movecheck.nim busy [--against:BRANCH] <mapfile>
## ```
##
## A map file, one statement a line (`#` starts a comment):
##
##   file old.nim -> new.nim
##   sub bag.left -> c.left
##   forwarder stay
##   drift-ok Unit kept for its fields
##
## A `sub` matches style-insensitively. Applied, it is written with
## the spelling in the map, not a normalised form.
##
## `check` compares `--base` with `--head` (empty: the work tree). It prints
## stayed diffs, unmatched additions with their text, file and line, silenced
## drift and failures, then a summary of moved, stayed-changed, added,
## removed-unmatched and keyword-changed.
##
## Every item removed from a source has one unchanged arrival among that
## source's destinations, or is named. For an item without a name, `removed`
## shows its first code line, source file and line number.
##
## - The move comparison looks for arrivals among additions to a destination.
##   The checker also reports a change to an existing destination entry's
##   governing section keyword when the entry's text is identical.
##   `git diff --numstat BASE -- <destination>` covers that file: a deletion
##   count above 0 means its own lines changed.
## - A pair whose keyword and body both changed shows the keyword only.
## - An identical pair with a changed keyword is counted under moved.
## - A surplus copy is printed only, under `surplus copy of`.
## - Drift (check d): a destination that mentions a type must reach, through
##   top-level `import` or `export` (lists, `lib/[a, b]` groups, any number of statements,
##   re-exports), every module that defines `==`, `<`, `<=`, `$`, `cmp` or `hash`
##   for it. Operators in any branch of a module-level `when` count, and an
##   `import` under a `when` reaches the operators under that same condition. Named
##   types anywhere in the operator's parameters count, with
##   operands of `typeof(...)` and `type(...)` skipped. `except` removes the
##   named operator from what a statement reaches. A split's destinations
##   are checked against each other the same way.
##
## Paths are normalised before grouping. Each source and destination is
## checked once, even when several `file` lines split or combine files.
## Each addition can serve only one removal. The checker reserves exact
## matches before pairing changed items by name, after substitutions.
## It checks each matched pair's keywords once. Other additions, such as
## imports, exports, forwarders and a module header, are printed under
## `new` for inspection. Exit 1 for a missing or changed move, overload
## drift, or a change between `const`, `let` and `var` or between `proc`
## and `func`.
##
## `busy` lists local `track-*` branches
## not merged into `--against` (default: the current branch). A branch is
## listed when `git diff <against>...<branch>` changes a line of an item the
## map moves or forwards, or inserts a line strictly inside that item, or
## directly after its last line when the first non-blank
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
## declaration and its single body are not marked `overload`. Name comparison
## ignores underscores and folds ASCII case, including the first letter.
##
## An item starts at a line whose first character is not a space, not `#` and
## not a closing bracket, and which is outside strings and block comments.
## Comment lines and blank lines at column 0 directly above an item
## belong to it. A `type`, `const`, `var` or `let` section whose keyword is
## alone on its line is cut into entries. The keyword that governs an entry
## is the nearest such line at column 0 above it. That keyword line belongs
## to no entry: an entry is its own lines plus the comment and blank lines
## directly above it inside the section. Leading and trailing blank lines are
## not part of an item's text. A lone keyword line that appears or vanishes,
## while every entry keeps the same governing keyword, is not a finding.
## Blank lines between entries are not a finding either. An entry whose
## keyword differs is printed with its file, line and name, as old keyword ->
## new keyword, and counted. A `const`,
## `let` or `var` change fails the check. `index` prints an entry's own
## first and last line.

import std/[algorithm, os, osproc, parseopt, sequtils, sets, strutils, tables]

type
  Item* = object
    ## One top-level item, or one entry of a split section.
    kind*: string         ## opening keyword; a section entry uses the nearest one above
    name*: string         ## the declared name; empty when the line has none
    exported*: bool       ## true when the name is marked with `*`
    firstLine*: int       ## 1-based; a section keyword is not included
    lastLine*: int        ## 1-based, inclusive
    overload*: bool       ## another item of the file has the same name
    callees*: seq[string] ## other top-level routines the body mentions, in order
    text*: string         ## source, leading comments included; no section keyword or edge blanks
    forward*: bool        ## a routine with no body
    codeLine: int
    codeHead: string

  StrMode = enum
    smNone, smPlain, smTriple, smRaw, smChar

  Cursor = object
    mode: StrMode
    blockDepth: int
    i: int

const routineKinds = ["proc", "func", "method", "iterator", "template", "macro",
  "converter"]
const sectionKinds = ["type", "const", "var", "let"]
const bindingKinds = ["const", "let", "var"]
const procKinds = ["proc", "func"]

proc userError(msg: string) {.noreturn.} =
  raise newException(ValueError, msg)

func isIdentStart(c: char): bool =
  c in {'A'..'Z', 'a'..'z', '_'}

func isIdentChar(c: char): bool =
  c in {'A'..'Z', 'a'..'z', '_', '0'..'9'}

func normIdent*(s: string): string =
  ## Remove underscores and lowercase every ASCII letter, including the first.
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
    elif ch == '\'' or ch in {'\n', '\r'}:
      c.mode = smNone
      inc c.i
    else:
      inc c.i
  elif ch == '#' and i + 1 < text.len and text[i + 1] == '[':
    c.blockDepth = 1
    c.i += 2
  elif text.continuesWith("##[", i):
    c.blockDepth = 1
    c.i += 3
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
  elif ch == '\'' and (i == 0 or not isIdentChar(text[i - 1])):
    c.mode = smChar
    inc c.i
  else:
    inc c.i

proc feedLine(c: var Cursor, line: string) =
  c.i = 0
  while c.i < line.len:
    c.step(line)
  if c.mode == smChar:
    c.mode = smNone

const eqPrev = {'=', '<', '>', '!', '+', '-', '*', '/', '~', '&', '|', '%', '@', '$', '^', ':'}

proc findBodyDelimiter(text: string; delimiter: char): int =
  ## The index of the first `delimiter` outside grouping, strings and comments,
  ## or -1. For `:` that is the first match at depth 0. Any other delimiter
  ## matches only where it is not part of an operator (`==`, `<=`, ...), so `=`
  ## finds the body `=` of a routine.
  result = -1
  var c: Cursor
  var paren, bracket, brace = 0
  while c.i < text.len:
    let i = c.i
    if c.mode == smNone and c.blockDepth == 0:
      let ch = text[i]
      if ch == delimiter and paren == 0 and bracket == 0 and brace == 0:
        if delimiter == ':':
          return i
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

proc findBodyEq(text: string): int {.inline.} =
  findBodyDelimiter(text, '=')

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
      firstLine: first + 1, lastLine: last + 1, text: joinLines(lines, first, last),
      codeLine: start + 1, codeHead: lines[start])
  else:
    let head = parseHead(lines[start])
    result = Item(kind: head.kind, name: head.name, exported: head.exported,
      firstLine: first + 1, lastLine: last + 1, text: joinLines(lines, first, last),
      codeLine: start + 1, codeHead: lines[start])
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

func governingKeyword(lines: seq[string], outside: openArray[bool], decl: int): string =
  ## Nearest lone section keyword at column 0 above `decl`, not inside a
  ## string or block comment. A character literal does not hide it.
  result = ""
  var j = decl - 1
  while j >= 0:
    if j < outside.len and outside[j] and lines[j].len > 0 and
        lines[j][0] notin {' ', '\t', '\v', '\f'}:
      let kw = aloneKeyword(lines[j])
      if kw.len > 0:
        return kw
    dec j

proc splitSection(lines: seq[string], outside: openArray[bool], first, start, last: int,
    kind: string): seq[Item] =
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
      let kw = governingKeyword(lines, outside, d)
      let useKind = if kw.len > 0: kw else: kind
      result.add makeItem(lines, trimmed.a, d, trimmed.b, useKind)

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
  ## line is not part of any entry. An entry's kind is the nearest lone
  ## section keyword above it.
  result = @[]
  let lines = sourceLines(source)
  var scan: Cursor
  var starts: seq[int] = @[]
  var outside = newSeq[bool](lines.len)
  for i, line in lines:
    outside[i] = not scan.inside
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
      result.add splitSection(lines, outside, firsts[i], st, last, section)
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
    driftOk: seq[tuple[typeName, reason: string]]

  CheckResult* = object
    ## What `check` found. `removed` is empty when every removed item was
    ## found, after substitutions, as an added item. `stayed` holds a unified
    ## diff of each item that remained and changed. `added` holds each new
    ## item that no removed item matched, headed `new` or `surplus copy of`.
    ## A surplus copy is printed under its own heading and does not fail.
    ## `keywords` names each matched declaration whose keyword changed.
    removed*: seq[string] ## removal diagnostics, with source code and line for nameless items
    stayed*: seq[string]
    added*: seq[string] ## unmatched additions, including any surplus copies
    hasSurplus*: bool ## an unmatched addition duplicates an eligible move; printed, not a failure
    drift*: seq[string] ## check (d); empty when every mentioned type is reached
    silenced*: seq[string] ## drift-ok lines; printed, and not a failure
    keywords*: seq[string] ## matched declarations whose keyword changed
    nMoved*: int ## removed items found identical in a new file
    nStayed*: int ## stayed items whose text changed
    nAdded*: int ## added items no removed item matched
    nRemoved*: int ## removed items that were not an identical add
    nKeyword*: int ## section entries whose governing keyword changed
    keywordFail*: bool ## a binding or routine keyword changed

  Added = object
    path: string
    item: Item
    owner: int = -1
    exact: bool

  Removal = object
    path: string
    item: Item
    want: string
    candidates, changedKind, byName: seq[int]
    partner: int = -1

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

func mapPath(path: string): string =
  path.normalizedPath.replace(DirSep, '/')

proc parseMap*(text: string): MapFile =
  ## The map file: `file`, `sub`, `forwarder` and `drift-ok` lines.
  ## Both paths on a `file` line are normalised for Git before grouping.
  ## A bad line raises `ValueError` and names the line number.
  result.files = @[]
  result.subs = @[]
  result.forwarders = @[]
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
      result.files.add (mapPath(left), mapPath(right))
    of "sub":
      result.subs.add parseSub(rest, lineNo)
    of "forwarder":
      if rest.len == 0 or ' ' in rest:
        userError("map line " & $lineNo & ": expected 'forwarder <name>'")
      result.forwarders.add rest
    of "extract":
      userError("map line " & $lineNo & ": extracts are not checked by this tool")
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

proc checkDrift(report: var CheckResult, repo, headRev, srcDir: string, parsed: MapFile,
    added: seq[Added])

proc formatNew(path: string, it: Item, heading = "new"): string =
  result = heading & " " & it.kind & " " & it.name & " (" & path & ") line " & $it.firstLine
  result.add '\n'
  result.add it.text

proc sectionEntry(it: Item): bool =
  it.kind in sectionKinds and it.name.len > 0

proc sameSection(baseIt, headIt: Item, subs: seq[Sub]): bool =
  if not sectionEntry(baseIt) or not sectionEntry(headIt):
    return false
  normIdent(applySubs(baseIt.name, subs)) == normIdent(headIt.name) and
    applySubs(baseIt.text, subs) == headIt.text

proc takeMatch(headItems: seq[Item], used: var seq[bool], baseIt: Item, subs: seq[Sub]): int =
  result = -1
  for j, headIt in headItems:
    if used[j]:
      discard
    elif sameSection(baseIt, headIt, subs):
      used[j] = true
      return j

proc noteKeyword(report: var CheckResult, baseIt, headIt: Item, path: string) =
  if baseIt.kind == headIt.kind:
    return
  report.keywords.add headIt.name & " (" & path & ") line " & $headIt.firstLine &
    ": " & baseIt.kind & " -> " & headIt.kind
  inc report.nKeyword
  if baseIt.kind in bindingKinds or headIt.kind in bindingKinds or baseIt.kind in procKinds:
    report.keywordFail = true

proc keywordsInPlace(report: var CheckResult, repo, baseRev, headRev, path: string) =
  let baseItems = itemsAt(repo, baseRev, path)
  let headItems = itemsAt(repo, headRev, path)
  var used = newSeq[bool](headItems.len)
  for baseIt in baseItems:
    let j = takeMatch(headItems, used, baseIt, @[])
    if j >= 0:
      noteKeyword(report, baseIt, headItems[j], path)

proc checkInPlace(report: var CheckResult, repo, baseRev, headRev: string, parsed: MapFile) =
  var seen: HashSet[string]
  for pair in parsed.files:
    if pair.oldPath notin seen:
      seen.incl pair.oldPath
      keywordsInPlace(report, repo, baseRev, headRev, pair.oldPath)
    if pair.newPath != pair.oldPath and pair.newPath notin seen:
      seen.incl pair.newPath
      keywordsInPlace(report, repo, baseRev, headRev, pair.newPath)

proc assign(start: int, removals: var seq[Removal], added: var seq[Added]) =
  # Search alternating edges to a free addition. Only then reassign the
  # whole path, so a failed search leaves every earlier match intact.
  var via = newSeqWith(added.len, -1)
  var queue = @[start]
  var pos = 0
  while pos < queue.len:
    let i = queue[pos]
    inc pos
    for j in removals[i].candidates:
      if via[j] < 0:
        via[j] = i
        if added[j].owner < 0:
          var dest = j
          while dest >= 0:
            let source = via[dest]
            added[dest].owner = source
            swap(dest, removals[source].partner)
          return
        queue.add added[j].owner

proc matchMoves(removals: var seq[Removal], added: var seq[Added],
    sources: OrderedTable[string, seq[string]], subs: seq[Sub]) =
  for r in removals.mitems:
    let name = normIdent(applySubs(r.item.name, subs))
    let own = sources[r.path]
    for j, ad in added.mpairs:
      if ad.path in own:
        let sameKind = ad.item.kind == r.item.kind
        if ad.item.text == r.want:
          if sameKind:
            ad.exact = true
            r.candidates.add j
          else:
            r.changedKind.add j
        elif normIdent(ad.item.name) == name and (sameKind or
            (r.item.kind in procKinds and ad.item.kind in procKinds) or
            (r.item.kind in bindingKinds and ad.item.kind in bindingKinds)):
          r.byName.add j

  # A section entry's text omits its keyword. Prefer a complete assignment
  # preserving the keywords before allowing identical text in other sections.
  for i in 0..<removals.len:
    assign(i, removals, added)
  for r in removals.mitems:
    r.candidates.add r.changedKind
  for i, r in removals:
    if r.partner < 0:
      assign(i, removals, added)
  # A reserved move can switch to another exact copy, never to a name match.
  for i, r in removals.mpairs:
    if r.partner < 0:
      r.candidates.add r.byName
      assign(i, removals, added)

func itemLabel(it: Item, path: string): string =
  ## The name and file of `it`; an item with no name shows its first code line and its line number.
  if it.name.len == 0:
    result = it.codeHead & " (" & path & ") line " & $it.codeLine
  else:
    result = it.name & " (" & path & ")"

proc reportMoves(report: var CheckResult, removals: seq[Removal], added: seq[Added]) =
  for r in removals:
    if r.partner < 0:
      report.removed.add "removed " & itemLabel(r.item, r.path) & " has no added item in a new file"
    else:
      let ad = added[r.partner]
      noteKeyword(report, r.item, ad.item, ad.path)
      if ad.item.text == r.want:
        inc report.nMoved
      elif ad.item.kind == r.item.kind:
        let diff = firstDiff(r.want, ad.item.text)
        report.removed.add "removed " & itemLabel(r.item, r.path) &
          " differs from " & itemLabel(ad.item, ad.path) &
          " at line " & $diff.line & ": " & diff.left & " / " & diff.right

proc checkMove*(repo, baseRev, headRev, mapText: string, srcDir = "src"): CheckResult =
  ## Compare `baseRev` with `headRev` (empty: the work tree) using the map.
  ## `srcDir` (absolute, or relative to `repo`) is where check (d) looks for
  ## operator definitions, including those in module-level `when` branches.
  ## A missing revision or a bad map line raises `ValueError`.
  ## Type mentions match the first letter exactly and ignore underscores and later ASCII case.
  ## Drift detection skips the operands of `typeof(...)` and `type(...)`.
  ## Each removal can use only its source's destinations. Exact matches
  ## take priority over same-name matches used to explain differences.
  ## Unmatched additions are listed in `added`. A surplus identical copy is
  ## printed under its own heading and does not fail the check. A changed
  ## binding or routine keyword in a matched pair fails the check.
  result = CheckResult(removed: @[], stayed: @[], added: @[], drift: @[], silenced: @[],
    keywords: @[])
  if baseRev.len == 0:
    userError("check needs a base revision")
  ensureRev(repo, baseRev)
  ensureRev(repo, headRev)
  var parsed = parseMap(mapText)
  if parsed.files.len == 0:
    userError("map has no file line")
  var dests: seq[string] = @[]
  var sources: OrderedTable[string, seq[string]]
  for pair in parsed.files:
    if pair.newPath notin dests:
      dests.add pair.newPath
    sources.mgetOrPut(pair.oldPath, @[]).add pair.newPath
  # Canonical tie breaks for splits and shared destinations. Keep the
  # original reporting order for independent one-to-one moves.
  if sources.len < parsed.files.len or dests.len < parsed.files.len:
    parsed.files.sort()
    dests.sort()
    sources.sort(proc(a, b: (string, seq[string])): int = cmp(a[0], b[0]))
  var added: seq[Added] = @[]
  for newPath in dests:
    let baseNew = itemsAt(repo, baseRev, newPath)
    let headNew = itemsAt(repo, headRev, newPath)
    for it in classify(baseNew, headNew).added:
      added.add Added(path: newPath, item: it)
  var forwarders: HashSet[string]
  for name in parsed.forwarders:
    forwarders.incl normIdent(name)
  var removals: seq[Removal] = @[]
  for oldPath in sources.keys:
    let (_, found) = readAt(repo, baseRev, oldPath)
    if not found:
      userError("no " & oldPath & " at revision " & baseRev)
    let baseOld = itemsAt(repo, baseRev, oldPath)
    let headOld = itemsAt(repo, headRev, oldPath)
    let split = classify(baseOld, headOld)
    var nStayed = 0
    for stayed in split.stayed:
      if stayed.oldItem.text != stayed.newItem.text:
        inc nStayed
        let label = if normIdent(stayed.oldItem.name) in forwarders: "forwarder " else: "stayed "
        result.stayed.add label & stayed.oldItem.name & " (" & oldPath & ")\n" &
          unified(stayed.oldItem.text, stayed.newItem.text)
    for it in split.removed:
      removals.add Removal(path: oldPath, item: it, want: applySubs(it.text, parsed.subs))
    for it in split.added:
      result.added.add formatNew(oldPath, it)
    result.nStayed += nStayed
  matchMoves(removals, added, sources, parsed.subs)
  checkInPlace(result, repo, baseRev, headRev, parsed)
  reportMoves(result, removals, added)
  for ad in added:
    if ad.owner < 0:
      if ad.exact:
        result.hasSurplus = true
        result.added.add formatNew(ad.path, ad.item, "surplus copy of")
      else:
        result.added.add formatNew(ad.path, ad.item)
  result.nAdded = result.added.len
  result.nRemoved = result.removed.len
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
  for line in got.drift:
    parts.add line
  for line in got.keywords:
    parts.add line
  parts.add "summary: moved " & $got.nMoved & ", stayed-changed " & $got.nStayed &
    ", added " & $got.nAdded & ", removed-unmatched " & $got.nRemoved &
    ", keyword-changed " & $got.nKeyword
  result = parts.join("\n")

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

const paramNoise = ["var", "lent", "sink", "owned", "out", "ref", "ptr", "seq", "array",
  "set", "openArray", "varargs", "static", "typedesc", "tuple", "distinct", "object"]

proc skipTypeQuery(text: string, i: var int) =
  # Start at the opening parenthesis and skip the entire operand expression.
  var c = Cursor(i: i)
  var depth = 0
  while c.i < text.len:
    let ch = text[c.i]
    if not c.inside:
      case ch
      of '(': inc depth
      of ')': dec depth
      else: discard
    c.step(text)
    if depth == 0:
      break
  i = c.i

proc paramTypes(text: string): seq[string] =
  # Collect named parameter types in order, including `Unit` in `ref Unit`.
  result = @[]
  let eq = findBodyEq(text)
  let sig = if eq >= 0: text[0 ..< eq] else: text
  var i = sig.find('(')
  if i < 0:
    return
  var depth = 0
  var inType = false
  while i < sig.len:
    let ch = sig[i]
    if ch in {'(', '['}:
      inc depth
      inc i
    elif ch in {')', ']'}:
      dec depth
      inc i
      if depth <= 0:
        break
    elif depth == 1 and ch == ':':
      inType = true
      inc i
    elif depth == 1 and ch in {',', ';', '='}:
      inType = false
      inc i
    elif inType and (isIdentStart(ch) or ch == '`'):
      let word = readIdent(sig, i)
      skipSpace(sig, i)
      if word.len == 0:
        inc i
      elif sig.continuesWith("(", i) and (cmpIgnoreStyle(word, "typeof") == 0 or word == "type"):
        skipTypeQuery(sig, i)
      elif word notin paramNoise and word notin result:
        result.add word
    else:
      inc i

type Spec = object
  ## One module a statement names, and the names it keeps out with `except`.
  name: string
  blocked: seq[string] ## normalised

proc statementBodies(kind, text: string): seq[string] =
  ## Top-level `kind` statements, with comments dropped and continuation
  ## lines joined with a space.
  result = @[]
  let lines = text.splitLines
  var scan: Cursor
  var n = 0
  while n < lines.len:
    let s = lines[n].strip
    if not scan.inside and isItemStart(lines[n]) and
        s.startsWith(kind) and s.len > kind.len and s[kind.len] in {' ', '\t'}:
      var body = ""
      var depth = 0
      var more = true
      while more and n < lines.len:
        scan.feedLine(lines[n])
        var line = lines[n].strip
        if n > 0 and body.len > 0 and line.startsWith("#"):
          line = ""
        let hash = line.find('#')
        if hash >= 0:
          line = line[0 ..< hash].strip
        body.add ' '
        body.add (if body.len == 1: line[kind.len .. ^1] else: line)
        for ch in line:
          if ch == '[':
            inc depth
          elif ch == ']':
            dec depth
        more = depth > 0 or line.endsWith(",")
        inc n
      result.add body
    else:
      scan.feedLine(lines[n])
      inc n

proc readPath(body: string, i: var int): string =
  skipSpace(body, i)
  let start = i
  if i < body.len and body[i] == '`':
    let close = body.find('`', i + 1)
    if close >= 0:
      i = close + 1
  else:
    while i < body.len and (isIdentChar(body[i]) or body[i] in {'/', '.', '\\'}):
      inc i
  result = body[start ..< i]

proc specsOf(kind, text: string): seq[Spec] =
  ## The modules named by every `kind` statement of `text` (`import` or
  ## `export`): comma lists, `lib/[a, b]` groups, `as` and `except`.
  result = @[]
  for body in statementBodies(kind, text):
    var i = 0
    var first = result.len
    while i < body.len:
      while i < body.len and body[i] in {' ', ',', '\t'}:
        inc i
      if i >= body.len:
        break
      let path = readPath(body, i)
      if path.len == 0:
        inc i
      elif i < body.len and body[i] == '[' and path.endsWith("/"):
        let close = body.find(']', i)
        let stop = if close < 0: body.len else: close
        for member in body[i + 1 ..< stop].split(','):
          let name = member.strip.split(' ')[0]
          if name.len > 0:
            result.add Spec(name: path & name)
        i = stop + 1
      else:
        result.add Spec(name: path)
      skipSpace(body, i)
      let save = i
      let word = readIdent(body, i)
      if word == "as":
        discard readIdent(body, i)
      elif word == "except":
        var blocked: seq[string] = @[]
        for part in body[i .. ^1].split({',', ' '}):
          let name = part.strip(chars = {' ', '`'})
          if name.len > 0:
            blocked.add normIdent(name)
        for k in first ..< result.len:
          result[k].blocked = blocked
        i = body.len
      else:
        i = save
      first = result.len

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
  for id in codeIdents(text):
    if id.startsWith(typeName[0]) and cmpIgnoreStyle(id, typeName) == 0:
      return true

type Edge = object
  ## A module that another one exports, and the names its `export` keeps out.
  id: string
  blocked: seq[string]

proc narrow(a, b: HashSet[string]): HashSet[string] =
  ## The names in both sets.
  result = initHashSet[string]()
  for name in a:
    if name in b:
      result.incl name

# The chain of a branch under `elif` or `else`: no operator is reached under it.
const unknownChain = "?"

type
  Reach = object
    ## One module a destination's imports reach. `chain` is "" for an
    ## unconditional import, else the `when` conditions the import sits under.
    id: string
    chain: string
    blocked: HashSet[string] ## normalised names that every path keeps out

  Branch = object
    ## The lines of one `when`, `elif` or `else` branch, nested ones included.
    chain: string ## the conditions the branch runs under, joined with newlines
    body: string  ## its lines, with the indentation of its header removed

proc conditionalBody(text: string): string =
  # The branch's lines: a body on the header line, then the lines below it.
  # Lines below the header lose their indentation.
  result = ""
  let colon = findBodyDelimiter(text, ':')
  if colon < 0:
    return
  let newline = text.find('\n', colon + 1)
  let head = (if newline < 0: text.substr(colon + 1)
    else: text.substr(colon + 1, newline - 1)).strip
  let below = if newline < 0: "" else: text.substr(newline + 1)
  if head.len > 0 and head[0] != '#':
    return head & "\n" & below
  var scan: Cursor
  for line in below.splitLines:
    let indent = indentOf(line)
    if not scan.inside and indent < line.len and line[indent] != '#':
      return below.unindent(indent)
    scan.feedLine(line)

proc whenKey(text: string): string =
  ## The condition of a `when` item: its header from after `when` to the colon,
  ## with the whitespace removed. `unknownChain` when no header is found.
  result = ""
  let colon = findBodyDelimiter(text, ':')
  var header = ""
  var inHeader = false
  if colon >= 0:
    for line in text.substr(0, colon - 1).splitLines:
      if not inHeader and line.strip.startsWith("when"):
        inHeader = true
        header.add line.strip.substr(4)
      elif inHeader:
        header.add "\n" & line
  if not inHeader:
    return unknownChain
  for ch in header:
    if ch notin Whitespace:
      result.add ch

proc joinChain(chain, key: string): string =
  ## The conditions of a branch with condition `key` nested in a branch of `chain`.
  if chain == unknownChain or key == unknownChain:
    unknownChain
  elif chain.len == 0:
    key
  else:
    chain & "\n" & key

proc branchesOf(text, chain: string): seq[Branch] =
  ## Every `when`, `elif` and `else` branch of `text`, nested ones included. An
  ## `elif` or `else` after another statement (an `if`) is not a branch.
  result = @[]
  var inWhen = false
  for it in splitItems(text):
    if it.kind notin ["elif", "else"]:
      inWhen = it.kind == "when"
    if not inWhen:
      continue
    let key = if it.kind == "when": whenKey(it.text) else: unknownChain
    let branchChain = joinChain(chain, key)
    let body = conditionalBody(it.text)
    result.add Branch(chain: branchChain, body: body)
    result.add branchesOf(body, branchChain)

proc importSpecs(text: string): seq[tuple[spec: Spec, chain: string]] =
  ## The `import` statements of `text`: unconditional ones with chain "", and
  ## those under a `when` with that `when`'s chain. `elif` and `else` imports
  ## are left out, since no operator is reached under them.
  result = @[]
  for spec in specsOf("import", text):
    result.add (spec, "")
  for br in branchesOf(text, ""):
    if br.chain != unknownChain:
      for spec in specsOf("import", br.body):
        result.add (spec, br.chain)

proc reachesOp(reached: seq[Reach], id, chain, op: string): bool =
  ## True when some import reaches operator `op` of module `id`: an unconditional
  ## import does, and an import under a `when` does when the operator's own
  ## chain is that chain or sits under it.
  for r in reached:
    if r.id != id or normIdent(op) in r.blocked:
      continue
    if r.chain.len == 0 or chain == r.chain or chain.startsWith(r.chain & "\n"):
      return true
  false

proc reachedModules(newRel, newText: string, known: HashSet[string],
    exportOf: Table[string, seq[Edge]]): seq[Reach] =
  ## Every module whose names `newText` sees, once for each chain it is reached
  ## under. `blocked` holds the names that every path to the module keeps out
  ## (`import m except op`); empty means all.
  var seen: Table[string, Reach]
  let own = moduleId(newRel)
  if own in known:
    seen[own & "\x01"] = Reach(id: own)
  var stack: seq[Reach] = @[]
  for (spec, chain) in importSpecs(newText):
    let id = resolveSpec(newRel, spec.name, known)
    if id.len > 0:
      stack.add Reach(id: id, chain: chain, blocked: spec.blocked.toHashSet)
  for spec in specsOf("export", newText):
    let id = resolveSpec(newRel, spec.name, known)
    if id.len > 0:
      stack.add Reach(id: id, blocked: spec.blocked.toHashSet)
  while stack.len > 0:
    let cur = stack.pop
    let key = cur.id & "\x01" & cur.chain
    var now = cur.blocked
    if key in seen:
      now = narrow(seen[key].blocked, cur.blocked)
    if key notin seen or now.len < seen[key].blocked.len:
      seen[key] = Reach(id: cur.id, chain: cur.chain, blocked: now)
      for edge in exportOf.getOrDefault(cur.id):
        stack.add Reach(id: edge.id, chain: cur.chain,
          blocked: now + edge.blocked.toHashSet)
  for r in seen.values:
    result.add r

type SrcMod = object
  rel: string
  exports: seq[Spec]
  ops: seq[tuple[op, typeName, chain: string]]

proc operatorItems(text: string): seq[tuple[item: Item, chain: string]] =
  ## The routines of `text` that define one of `driftOps`, each with the `when`
  ## chain it sits under ("" outside any `when`).
  result = @[]
  for it in splitItems(text):
    if it.kind in routineKinds and normIdent(it.name) in driftOps:
      result.add (it, "")
  for br in branchesOf(text, ""):
    for it in splitItems(br.body):
      if it.kind in routineKinds and normIdent(it.name) in driftOps:
        result.add (it, br.chain)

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
    let exports = specsOf("export", text)
    var ops: seq[tuple[op, typeName, chain: string]] = @[]
    for (it, chain) in operatorItems(text):
      for ty in paramTypes(it.text):
        ops.add (it.name, ty, chain)
    mods.add SrcMod(rel: rel, exports: exports, ops: ops)
  var exportOf: Table[string, seq[Edge]]
  for m in mods:
    let id = moduleId(m.rel)
    var edges: seq[Edge] = @[]
    for spec in m.exports:
      let got = resolveSpec(m.rel, spec.name, known)
      if got.len > 0 and got != id:
        edges.add Edge(id: got, blocked: spec.blocked)
    exportOf[id] = edges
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
        if reachesOp(reached, id, op.chain, op.op):
          continue
        let key = pair.newPath & "\0" & normIdent(op.typeName) & "\0" & id
        if key in reported:
          continue
        reported.incl key
        let how = if reached.anyIt(it.id == id and it.chain.len == 0):
            ", which it imports except " & op.op
          else: ", which it does not import"
        report.drift.add "drift: " & pair.newPath & " mentions " & op.typeName &
          ", whose " & op.op & " is defined in " & m.rel & how

proc cmdCheck(baseRev, headRev, srcDir, mapPath: string) =
  if not fileExists(mapPath):
    userError("no file " & mapPath)
  let got = checkMove(repoRoot(), baseRev, headRev, readFile(mapPath), srcDir)
  echo renderCheck(got)
  if got.removed.len > 0 or got.drift.len > 0 or got.keywordFail:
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

proc busyCheck*(repo, against, mapText: string): seq[string] =
  ## Local `track-*` branches not merged into `against` whose diff changes a
  ## line of an item the map moves or forwards, or inserts a line strictly
  ## inside that item, or directly after its last line when the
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
