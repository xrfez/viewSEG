## A move of top-level items is identical, or the checker names the item and
## the line. Builds tiny git repositories under a temporary directory and runs
## the checker's procs (no network).
##
## Seen to fail: before tools/movecheck.nim existed, compiling this file
## stopped with "cannot open file: ../tools/movecheck". With block comments
## not tracked, `block_comment_not_an_item` got @["ghost", "real"] instead
## of @["real"]. With substitutions not applied, `clean_move_with_sub_passes`
## failed: removed alpha (old.nim) differs from alpha (new.nim) at line 3.
## Before check (d), `drift_without_import_fails` did not compile: extra
## argument given to checkMove. With imports not counted as reaching,
## `drift_with_import_passes` failed: drift: new.nim mentions Unit, whose ==
## is defined in defs.nim, which it does not import.
## Folding the first letter made a verbatim move of a field named stKey
## report drift for the private type StKey in defs.nim.
## Before busyCheck existed, `busy_reports_a_moved_item_only` did not compile:
## undeclared identifier: 'busyCheck'. With deleted diff lines ignored, that
## test failed: "track-hit" was not in the report.
## With the section keyword kept on the first entry,
## `section_keyword_is_not_an_entry` failed: Alpha's first line was 1, not 2.
## With insertions ignored, `busy_insert_inside_moved_item` failed: the report
## did not contain "track-ins".
## With added items dropped, `added_items_are_printed` did not compile:
## undeclared field: 'added'.
## With an insert after the last line ignored, `busy_insert_continues_moved_item`
## failed: the report did not contain "track-cont".
## With an extract line still accepted, `extract_line_is_refused` failed:
## the exit code was 1, and the output was
## "extract glue: no such proc at the base revision".
## With a lone keyword ignored, `const_to_var_in_place_fails` printed only
## "summary: moved 0, stayed-changed 0, added 0, removed-unmatched 0".
## `const_to_let_across_a_move_fails` printed only
## "summary: moved 1, stayed-changed 0, added 0, removed-unmatched 0".
## With a vanished keyword line reported, `dropped_type_line_prints_nothing`
## named Beta.
## With the section keyword taken from the span that started above a missed
## `type` line, `nearest_keyword_governs_after_suffix` failed: Alpha was
## `const` and the move printed `const -> type`.
## With an old file checked once per map line that names it,
## `split_into_two_destinations_passes` failed: removed alpha (one.nim) has
## no added item in a new file.
## With a new file's added items collected once per map line that names it,
## `shared_destination_added_once` failed: two removed alphas matched one
## added alpha and `removed` was empty.
## With a removed item matched in any new file of the map,
## `match_only_in_own_destinations` failed: beta and gamma, swapped between
## b.nim and c.nim, both passed and `removed` was empty.
## Without path normalisation, the same a.nim supplied both alphas, and two
## spellings of one.nim counted its removals twice.
## Greedy matching stranded two.nim's alpha when one.nim took a.nim first.
## Matching by name before reserving exact moves reported both f overloads.
## Checking every map line paired a moved let with another source's const.
## Two removals sharing one let produced two const -> let messages.
## A proc moved as a func was shown as missing and new, with no keyword change.
## Without binding matching, an inline let changed to var appeared missing.
## Without keyword priority, a spare let displaced a reachable const.
## Treating every unused addition as new let a second identical alpha pass.
## With a surplus copy still failing the run, `surplus_identical_copy` failed:
## `code == 0` 1, and the output began "surplus copy of proc alpha (b.nim) line 1".
## With substitutions not applied, `sub_with_split` failed: `code == 0` 1,
## removed alpha (one.nim) differs from alpha (a.nim) at line 1:
## proc alpha() = echo b.left / proc alpha() = echo c.left.
## With nameless removals printed by name, `nameless_removals_show_code`
## failed with two identical `removed  (one.nim)` diagnostics.
## With `except` ignored, `drift_import_except_the_operator_fails` passed with
## no drift. With only the first parameter read, `drift_operator_on_ref_and_second_parameter`
## reported nothing. With a bracket group read as a bare prefix,
## `drift_bracket_group_import_reaches` reported "which it does not import".
## With only the first `import` statement read, `drift_second_import_statement_reaches` did the
## same. With every word after the statement read as a module,
## `drift_code_word_is_not_an_import` passed with no drift. With the split's
## destinations not compared, `drift_split_destination_needs_import` found no drift.
## With the arrival's name printed, `nameless_arrival_shows_code` printed
## "differs from  (a.nim)".
## With type query operands scanned as type names, `drift_typeof_nil_passes`
## reported "new.nim mentions nil, whose == is defined in correlateview.nim".
## Without balancing the query's parentheses, `drift_type_query_keeps_later_named_parameter`
## lost the expected `TypeOf` drift.
## Before imports and exports were restricted to top-level code,
## `drift_requires_top_level_reach` returned exit 0 for a conditional import.
## With operator discovery limited to top-level items, `drift_finds_when_operators`
## missed the drift from b.nim to a.nim when `import a` was removed.
## Treating a numeric suffix's apostrophe as a character quote made
## `drift_scans_conditional_branches` miss the definition in `elif`.

import std/[assertions, os, osproc, sequtils, strutils, tempfiles]
import ../tools/movecheck

proc git(dir: string, args: varargs[string]) =
  let cmd = "git " & args.toSeq.mapIt(quoteShell(it)).join(" ")
  let (output, code) = execCmdEx(cmd, workingDir = dir)
  doAssert code == 0, cmd & "\n" & output

proc newRepo(): string =
  result = createTempDir("mvchk", "")
  git(result, "init", "-b", "main")
  git(result, "config", "user.name", "Tester")
  git(result, "config", "user.email", "tester@example.com")
  git(result, "config", "core.autocrlf", "false")

proc commitAll(dir, msg: string) =
  git(dir, "add", "-A")
  git(dir, "commit", "-m", msg)

const oldSrc = """# kept
proc alpha() =
  echo state.left
  echo "state.left"
proc beta() = echo 2
type
  Unit = object
    n: int
proc stay() = echo 0
"""

const newSrc = """# kept
proc alpha() =
  echo c.left
  echo "state.left"
proc beta() = echo 2
type
  Unit = object
    n: int
"""

const moveMap = """# a move
file old.nim -> new.nim
sub state.left -> c.left
"""

proc movedRepo(headOld, headNew: string): string =
  result = newRepo()
  writeFile(result / "old.nim", oldSrc)
  commitAll(result, "base")
  writeFile(result / "old.nim", headOld)
  writeFile(result / "new.nim", headNew)

proc sectionRepo(baseOld, headOld, headNew: string): string =
  result = newRepo()
  writeFile(result / "old.nim", baseOld)
  commitAll(result, "base")
  writeFile(result / "old.nim", headOld)
  writeFile(result / "new.nim", headNew)

proc driftRepo(headNew: string): string =
  result = newRepo()
  writeFile(result / "old.nim", "proc alpha(u: Unit) =\n  discard u == u\n")
  writeFile(result / "defs.nim", "type Unit = object\n  n: int\n" &
    "proc `==`*(a, b: Unit): bool =\n  a.n == b.n\n")
  commitAll(result, "base")
  writeFile(result / "old.nim", "")
  writeFile(result / "new.nim", headNew)

proc busyRepo(): string =
  result = newRepo()
  writeFile(result / "old.nim", "proc alpha() = echo 1\nproc stay() = echo 2\n")
  commitAll(result, "base")
  git(result, "checkout", "-b", "track-hit")
  writeFile(result / "old.nim", "proc alpha() = echo 9\nproc stay() = echo 2\n")
  commitAll(result, "edit alpha")
  git(result, "checkout", "main")
  git(result, "checkout", "-b", "track-miss")
  writeFile(result / "old.nim", "proc alpha() = echo 1\nproc stay() = echo 8\n")
  commitAll(result, "edit stay")
  git(result, "checkout", "main")
  writeFile(result / "old.nim", "proc stay() = echo 2\n")
  writeFile(result / "new.nim", "proc alpha() = echo 1\n")
  commitAll(result, "move")

proc filesRepo(base, head: openArray[(string, string)]): string =
  # A repository whose one commit holds `base`; `head` is written over it.
  result = newRepo()
  for (path, text) in base:
    writeFile(result / path, text)
  commitAll(result, "base")
  for (path, text) in head:
    writeFile(result / path, text)

proc toolExe(): string =
  let dir = getTempDir() / ("mvchkbin" & $getCurrentProcessId())
  createDir(dir)
  result = dir / "movecheck".addFileExt(ExeExt)
  if fileExists(result):
    return
  let root = currentSourcePath().parentDir.parentDir
  let build = execCmdEx(quoteShellCommand([
    getCurrentCompilerExe(), "c", "--hints:off", "--warnings:off",
    "--nimcache:" & (dir / "nimcache"), "-o:" & result,
    root / "tools" / "movecheck.nim"]))
  doAssert build.exitCode == 0, build.output

proc runCheck(repo, mapText: string; srcDir = "src"): tuple[output: string, code: int] =
  writeFile(repo / "map.txt", mapText)
  let ran = execCmdEx(quoteShellCommand([toolExe(), "check", "--base:HEAD", "--src:" & srcDir,
    repo / "map.txt"]), workingDir = repo,
    options = {poStdErrToStdOut, poUsePath})
  result = (ran.output, ran.exitCode)

proc names(items: seq[Item]): seq[string] =
  result = @[]
  for it in items:
    result.add it.name

proc main*() =
  block triple_string_not_an_item:
    let src = "proc alpha() =\n  echo \"\"\"\nnotAProc() =\nstill text\n\"\"\"\n\nproc beta() = discard\n"
    let items = splitItems(src)
    doAssert items.len == 2, $items.len
    doAssert items[0].name == "alpha" and items[1].name == "beta"
    doAssert "notAProc" notin names(items)

  block block_comment_not_an_item:
    let src = "#[\nproc ghost() =\n  discard\n]#" & "\nproc real() = discard\n"
    let items = splitItems(src)
    doAssert names(items) == @["real"], $names(items)

  block empty_string_does_not_swallow:
    let src = "proc a() =\n  echo \"\"; discard\nproc b() = discard\n"
    let items = splitItems(src)
    doAssert names(items) == @["a", "b"], $names(items)

  block closing_bracket_not_an_item:
    let src = "proc a() =\n  echo 1\n)\nproc b() = discard\n"
    doAssert names(splitItems(src)) == @["a", "b"]

  block type_section_three_entries:
    let src = "## kinds\ntype\n  Alpha = object\n  ## second\n  Beta = object\n    x: int\n  Gamma = int\n"
    let items = splitItems(src)
    doAssert names(items) == @["Alpha", "Beta", "Gamma"], $names(items)
    doAssert items[0].kind == "type" and items[0].text == "  Alpha = object"
    doAssert items[0].firstLine == 3 and "## kinds" notin items[0].text
    doAssert items[1].text.startsWith("  ## second\n")
    doAssert items[0].exported == false
    doAssert "x: int" in items[1].text
    doAssert "x: int" notin items[2].text

  block same_line_type_is_one_item:
    let items = splitItems("type Foo* = int\n")
    doAssert items.len == 1
    doAssert items[0].kind == "type" and items[0].name == "Foo" and items[0].exported

  block forward_and_body_are_not_overload:
    let src = "proc foo*()\nproc foo*() =\n  discard\n"
    let items = splitItems(src)
    doAssert items.len == 2
    doAssert items[0].forward and not items[1].forward
    doAssert not items[0].overload and not items[1].overload
    doAssert items[0].exported and items[1].exported

  block two_bodies_are_overload:
    let src = "proc foo() = discard\nproc foo(x: int) = discard\n"
    let items = splitItems(src)
    doAssert items.len == 2 and items[0].overload and items[1].overload

  block crlf_input:
    let src = "proc a() = discard\r\nproc b() = discard\r\n"
    let items = splitItems(src)
    doAssert names(items) == @["a", "b"]
    doAssert '\r' notin items[0].text

  block leading_comment_and_callees:
    let src = "# lead\nproc alpha() = discard\n\nproc beta() =\n  alpha()\n  echo \"alpha\"\n"
    let items = splitItems(src)
    doAssert items[0].firstLine == 1 and items[0].lastLine == 2
    doAssert items[0].text.startsWith("# lead\n")
    doAssert items[1].callees == @["alpha"]
    doAssert indexText(src) ==
      "proc\talpha\tprivate\t1\t2\nproc\tbeta\tprivate\t3\t6\talpha\n"

  block style_insensitive_callee_keeps_defined_spelling:
    let src = "proc foo_bar() = discard\nproc caller() =\n  fooBar()\n"
    let items = splitItems(src)
    doAssert items[1].callees == @["foo_bar"]
    doAssert not items[0].overload and not items[1].overload

  block self_and_signature_are_not_callees:
    let src = "proc helper() = discard\nproc caller(x: int = helper()) =\n  caller()\n"
    doAssert splitItems(src)[1].callees.len == 0

  block clean_move_with_sub_passes:
    let repo = movedRepo("proc stay() = echo 0\n", newSrc)
    let got = checkMove(repo, "HEAD", "", moveMap)
    doAssert got.removed.len == 0, got.removed.join("\n")
    doAssert got.stayed.len == 0

  block changed_operator_fails_and_names_the_line:
    let changed = newSrc.replace("echo c.left", "echo c.left + 1")
    let repo = movedRepo("proc stay() = echo 0\n", changed)
    let got = checkMove(repo, "HEAD", "", moveMap)
    doAssert got.removed.len > 0
    doAssert "alpha" in got.removed[0]
    doAssert "c.left" in got.removed[0]

  block leading_comment_change_fails:
    let commented = "# other\n" & newSrc
    let repo = movedRepo("proc stay() = echo 0\n", commented)
    let got = checkMove(repo, "HEAD", "", moveMap)
    doAssert got.removed.len > 0
    doAssert "alpha" in got.removed[0]

  block stayed_change_is_reported_and_does_not_fail:
    let repo = movedRepo("proc stay() = echo 9\n", newSrc)
    let got = checkMove(repo, "HEAD", "", moveMap & "forwarder stay\n")
    doAssert got.removed.len == 0, got.removed.join("\n")
    doAssert got.stayed.len == 1
    doAssert "forwarder" in got.stayed[0] and "stay" in got.stayed[0]
    doAssert "echo 9" in got.stayed[0]

  block drift_without_import_fails:
    let repo = driftRepo("proc alpha(u: Unit) =\n  discard u == u\n")
    let got = checkMove(repo, "HEAD", "", "file old.nim -> new.nim\n", repo)
    doAssert got.drift.len > 0, "expected a drift report"
    doAssert "Unit" in got.drift[0] and "new.nim" in got.drift[0]

  block drift_with_import_passes:
    let repo = driftRepo("import defs\nproc alpha(u: Unit) =\n  discard u == u\n")
    let got = checkMove(repo, "HEAD", "", "file old.nim -> new.nim\n", repo)
    doAssert got.drift.len == 0, got.drift.join("\n")

  block drift_reexport_reaches:
    let repo = driftRepo("import mid\nproc alpha(u: Unit) =\n  discard u == u\n")
    writeFile(repo / "mid.nim", "import defs\nexport defs\n")
    let got = checkMove(repo, "HEAD", "", "file old.nim -> new.nim\n", repo)
    doAssert got.drift.len == 0, got.drift.join("\n")

  block drift_from_import_does_not_reach:
    let repo = driftRepo("from defs import Unit\nproc alpha(u: Unit) =\n  discard u == u\n")
    let got = checkMove(repo, "HEAD", "", "file old.nim -> new.nim\n", repo)
    doAssert got.drift.len > 0

  block drift_type_initial_case:
    let defs = """
type StKey = object
proc `==`(a, b: StKey): bool = true
"""
    let field = """
type Row = object
  stKey: int
"""
    let repo = filesRepo({"old.nim": field, "defs.nim": defs},
      {"old.nim": "", "new.nim": field})
    let mapping = "file old.nim -> new.nim\n"
    let moved = checkMove(repo, "HEAD", "", mapping, repo)
    doAssert moved.removed.len == 0, moved.removed.join("\n")
    doAssert moved.drift.len == 0, moved.drift.join("\n")

    let renamed = filesRepo({"old.nim": "import keys, defs\nproc same(k: OldKey): bool = k == k\n",
      "keys.nim": "type OldKey* = object\n",
      "defs.nim": "import keys\nproc `==`*(a, b: OldKey): bool = true\n"},
      {"old.nim": "import keys, defs\n",
      "new.nim": "import keys\nproc same(k: St_key): bool = k == k\n",
      "keys.nim": "type StKey* = object\n",
      "defs.nim": "import keys\nproc `==`*(a, b: StKey): bool = true\n"})
    let got = checkMove(renamed, "HEAD", "", mapping & "sub OldKey -> St_key\n", renamed)
    doAssert got.removed.len == 0, got.removed.join("\n")
    doAssert got.drift == @[
      "drift: new.nim mentions StKey, whose == is defined in defs.nim, which it does not import"],
      $got.drift

  block drift_ok_silences_and_is_printed:
    let repo = driftRepo("proc alpha(u: Unit) =\n  discard u == u\n")
    let got = checkMove(repo, "HEAD", "",
      "file old.nim -> new.nim\ndrift-ok Unit kept local\n", repo)
    doAssert got.drift.len == 0, got.drift.join("\n")
    doAssert got.silenced.len == 1
    doAssert "Unit" in got.silenced[0] and "kept local" in got.silenced[0]

  block missing_revision_is_a_user_error:
    let repo = newRepo()
    writeFile(repo / "old.nim", "proc a() = discard\n")
    commitAll(repo, "base")
    var msg = ""
    try:
      discard checkMove(repo, "no-such-rev", "", "file old.nim -> new.nim\n")
    except ValueError as e:
      msg = e.msg
    doAssert "no-such-rev" in msg, msg

  block bad_map_line_names_its_number:
    var msg = ""
    try:
      discard parseMap("file old.nim new.nim\n")
    except ValueError as e:
      msg = e.msg
    doAssert "1" in msg, msg

  block extract_line_is_refused:
    let repo = newRepo()
    writeFile(repo / "old.nim", "proc a() = discard\n")
    commitAll(repo, "base")
    writeFile(repo / "map.txt", "file old.nim -> new.nim\nextract glue -> owner\n")
    let (output, code) = execCmdEx(quoteShell(toolExe()) & " check --base:HEAD " &
      quoteShell(repo / "map.txt"), workingDir = repo,
      options = {poStdErrToStdOut, poUsePath})
    doAssert code == 2, $code & "\n" & output
    doAssert "extracts are not checked by this tool" in output, output
    doAssert output.strip.splitLines.len == 1, output

  block busy_reports_a_moved_item_only:
    let repo = busyRepo()
    let got = busyCheck(repo, "main", "file old.nim -> new.nim\n")
    let text = got.join("\n")
    doAssert "track-hit" in text, text
    doAssert "alpha" in text, text
    doAssert "track-miss" notin text, text

  block busy_forwarder_and_moved_item_are_reported:
    let repo = busyRepo()
    let fwd = busyCheck(repo, "main", "file old.nim -> new.nim\nforwarder stay\n")
    doAssert "track-miss" in fwd.join("\n"), fwd.join("\n")
    let glue = newRepo()
    writeFile(glue / "old.nim", "proc glue() =\n  echo 1\nproc other() = echo 0\n")
    commitAll(glue, "base")
    git(glue, "checkout", "-b", "track-glue")
    writeFile(glue / "old.nim", "proc glue() =\n  echo 9\nproc other() = echo 0\n")
    commitAll(glue, "edit glue")
    git(glue, "checkout", "main")
    writeFile(glue / "old.nim", "proc other() = echo 0\n")
    writeFile(glue / "new.nim", "proc glue() =\n  echo 1\n")
    commitAll(glue, "move")
    let moved = busyCheck(glue, "main", "file old.nim -> new.nim\n")
    doAssert "track-glue" in moved.join("\n"), moved.join("\n")
    doAssert "glue" in moved.join("\n")

  block index_marks_overload_and_callees:
    let src = "proc alpha() = discard\nproc beta() =\n  alpha()\nproc beta(n: int) =\n  alpha()\n"
    doAssert indexText(src) ==
      "proc\talpha\tprivate\t1\t1\n" &
      "proc\tbeta\tprivate\t2\t3\toverload\talpha\n" &
      "proc\tbeta\tprivate\t4\t5\toverload\talpha\n"

  block section_keyword_is_not_an_entry:
    let src = "type\n  Alpha = object\n    n: int\n\n  Beta = int\n"
    let items = splitItems(src)
    doAssert names(items) == @["Alpha", "Beta"], $names(items)
    doAssert items[0].firstLine == 2 and items[0].lastLine == 3
    doAssert items[0].text == "  Alpha = object\n    n: int", items[0].text
    doAssert items[1].firstLine == 5 and items[1].lastLine == 5
    doAssert items[1].text == "  Beta = int", items[1].text
    doAssert indexText(src) == "type\tAlpha\tprivate\t2\t3\ntype\tBeta\tprivate\t5\t5\n"
    doAssert splitItems("type\n").len == 0
    let noted = splitItems("type\n\n  ## note\n  Alpha = object\n")
    doAssert noted.len == 1
    doAssert noted[0].text == "  ## note\n  Alpha = object", noted[0].text
    doAssert noted[0].firstLine == 3 and noted[0].lastLine == 4

  block section_keywords_const_var_let:
    for kw in ["const", "var", "let"]:
      let src = kw & "\n  Alpha = 1\n  Beta = 2\n"
      let items = splitItems(src)
      doAssert names(items) == @["Alpha", "Beta"], kw
      doAssert kw notin items[0].text, items[0].text
      doAssert items[0].firstLine == 2 and items[1].text == "  Beta = 2"

  block first_of_three_types_moves:
    let repo = sectionRepo(
      "type\n  Alpha = object\n    n: int\n  Beta = object\n    x: int\n  Gamma = int\n",
      "type\n  Beta = object\n    x: int\n  Gamma = int\n",
      "type\n  Alpha = object\n    n: int\n")
    let got = checkMove(repo, "HEAD", "", "file old.nim -> new.nim\n")
    doAssert got.removed.len == 0, got.removed.join("\n")
    doAssert got.stayed.len == 0, got.stayed.join("\n")
    doAssert "Beta" notin got.removed.join("\n") & got.stayed.join("\n")

  block two_sections_merge_into_one:
    let base = "type\n  Aye = object\n    n: int\n  Bee = object\n    k: int\n\n" &
      "type\n  Cee = object\n    x: int\n  Dee = int\n  Eee = object\n    z: int\n" &
      "  Eff = int\nproc keep() = discard\n"
    let headNew = "type\n  Aye = object\n    n: int\n  Bee = object\n    k: int\n\n" &
      "  Cee = object\n    x: int\n  Dee = int\n  Eee = object\n    z: int\n"
    let headOld = "type\n  Eff = int\nproc keep() = discard\n"
    let repo = sectionRepo(base, headOld, headNew)
    let got = checkMove(repo, "HEAD", "", "file old.nim -> new.nim\n")
    doAssert got.removed.len == 0, got.removed.join("\n")
    doAssert got.stayed.len == 0, got.stayed.join("\n")
    let shown = renderCheck(got)
    doAssert "->" notin shown, shown

  block merged_sections_changed_second_type_fails:
    let base = "type\n  Aye = object\n    n: int\n  Bee = object\n    k: int\n\n" &
      "type\n  Cee = object\n    x: int\n  Dee = int\n  Eee = object\n    z: int\n" &
      "  Eff = int\nproc keep() = discard\n"
    let headNew = "type\n  Aye = object\n    n: int\n  Bee = object\n    q: int\n\n" &
      "  Cee = object\n    x: int\n  Dee = int\n  Eee = object\n    z: int\n"
    let headOld = "type\n  Eff = int\nproc keep() = discard\n"
    let repo = sectionRepo(base, headOld, headNew)
    let got = checkMove(repo, "HEAD", "", "file old.nim -> new.nim\n")
    doAssert got.removed.len > 0, "expected (a)"
    doAssert "Bee" in got.removed[0], got.removed.join("\n")
    doAssert "line 2" in got.removed[0], got.removed[0]
    doAssert "k: int" in got.removed[0], got.removed[0]

  block one_line_const_moves:
    let items = splitItems("const X* = 1\n")
    doAssert items.len == 1
    doAssert items[0].kind == "const" and items[0].name == "X" and items[0].exported
    doAssert items[0].text == "const X* = 1"
    let repo = sectionRepo("const X* = 1\nproc stay() = discard\n",
      "proc stay() = discard\n", "const X* = 1\n")
    let got = checkMove(repo, "HEAD", "", "file old.nim -> new.nim\n")
    doAssert got.removed.len == 0, got.removed.join("\n")
    doAssert got.stayed.len == 0, got.stayed.join("\n")

  block busy_insert_inside_moved_item:
    let repo = newRepo()
    writeFile(repo / "old.nim", "proc alpha() =\n  echo 1\n  echo 2\nproc stay() = echo 3\n")
    commitAll(repo, "base")
    git(repo, "checkout", "-b", "track-ins")
    writeFile(repo / "old.nim", "proc alpha() =\n  echo 1\n  echo 9\n  echo 2\nproc stay() = echo 3\n")
    commitAll(repo, "insert")
    git(repo, "checkout", "main")
    writeFile(repo / "old.nim", "proc stay() = echo 3\n")
    writeFile(repo / "new.nim", "proc alpha() =\n  echo 1\n  echo 2\n")
    commitAll(repo, "move")
    let got = busyCheck(repo, "main", "file old.nim -> new.nim\n")
    let text = got.join("\n")
    doAssert "track-ins" in text, text
    doAssert "alpha" in text, text

  block busy_insert_between_items_is_not_a_hit:
    let repo = newRepo()
    writeFile(repo / "old.nim", "proc alpha() =\n  echo 1\n  echo 2\nproc stay() = echo 3\n")
    commitAll(repo, "base")
    git(repo, "checkout", "-b", "track-gap")
    writeFile(repo / "old.nim",
      "proc alpha() =\n  echo 1\n  echo 2\nproc mid() = echo 0\nproc stay() = echo 3\n")
    commitAll(repo, "insert")
    git(repo, "checkout", "main")
    writeFile(repo / "old.nim", "proc stay() = echo 3\n")
    writeFile(repo / "new.nim", "proc alpha() =\n  echo 1\n  echo 2\n")
    commitAll(repo, "move")
    let got = busyCheck(repo, "main", "file old.nim -> new.nim\n")
    doAssert got.len == 0, got.join("\n")

  block busy_insert_inside_forwarder_and_moved:
    let fwd = newRepo()
    writeFile(fwd / "old.nim", "proc alpha() = echo 1\nproc stay() =\n  echo 2\n  echo 3\n")
    commitAll(fwd, "base")
    git(fwd, "checkout", "-b", "track-fwd")
    writeFile(fwd / "old.nim", "proc alpha() = echo 1\nproc stay() =\n  echo 2\n  echo 9\n  echo 3\n")
    commitAll(fwd, "insert")
    git(fwd, "checkout", "main")
    let fwdGot = busyCheck(fwd, "main", "file old.nim -> new.nim\nforwarder stay\n")
    doAssert "track-fwd" in fwdGot.join("\n"), fwdGot.join("\n")
    doAssert "stay" in fwdGot.join("\n")
    let glue = newRepo()
    writeFile(glue / "old.nim", "proc glue() =\n  echo 1\n  echo 2\nproc other() = echo 0\n")
    commitAll(glue, "base")
    git(glue, "checkout", "-b", "track-glue")
    writeFile(glue / "old.nim", "proc glue() =\n  echo 1\n  echo 9\n  echo 2\nproc other() = echo 0\n")
    commitAll(glue, "insert")
    git(glue, "checkout", "main")
    writeFile(glue / "old.nim", "proc other() = echo 0\n")
    writeFile(glue / "new.nim", "proc glue() =\n  echo 1\n  echo 2\n")
    commitAll(glue, "move")
    let moved = busyCheck(glue, "main", "file old.nim -> new.nim\n")
    doAssert "track-glue" in moved.join("\n"), moved.join("\n")
    doAssert "glue" in moved.join("\n")

  block busy_insert_in_gap_before_forwarder_is_not_a_hit:
    let repo = newRepo()
    writeFile(repo / "old.nim",
      "proc alpha() =\n  echo 1\n  echo 2\n\nproc stay() =\n  echo 3\n  echo 4\n")
    commitAll(repo, "base")
    git(repo, "checkout", "-b", "track-gap")
    writeFile(repo / "old.nim",
      "proc alpha() =\n  echo 1\n  echo 2\n\nproc mid() = echo 0\nproc stay() =\n  echo 3\n  echo 4\n")
    commitAll(repo, "insert")
    git(repo, "checkout", "main")
    let got = busyCheck(repo, "main", "file old.nim -> new.nim\nforwarder stay\n")
    doAssert got.len == 0, got.join("\n")

  block added_items_are_printed:
    let repo = sectionRepo(
      "proc alpha() = echo 1\nproc stay() = echo 2\n",
      "import x\nexport x\nproc stay() = echo 2\n",
      "## module\n\nimport y\nproc alpha() = echo 1\nproc smuggle() = echo 9\n")
    let got = checkMove(repo, "HEAD", "", "file old.nim -> new.nim\n")
    doAssert got.removed.len == 0, got.removed.join("\n")
    let text = got.added.join("\n")
    doAssert "new" in text, text
    doAssert "import x" in text, text
    doAssert "export x" in text, text
    doAssert "old.nim" in text, text
    doAssert "smuggle" in text, text
    doAssert "import y" in text, text
    doAssert "## module" in text, text
    doAssert "new.nim" in text, text
    doAssert "line " in text, text
    let shown = renderCheck(got)
    doAssert shown.len > 0, "a run with additions printed nothing"
    doAssert "import x" in shown and "smuggle" in shown, shown
    doAssert "summary:" in shown, shown
    doAssert "moved 1" in shown, shown
    doAssert "stayed-changed 0" in shown, shown
    doAssert "added 4" in shown, shown
    doAssert "removed-unmatched 0" in shown, shown

  block busy_insert_continues_moved_item:
    let repo = newRepo()
    writeFile(repo / "old.nim", "proc alpha() =\n  echo 1\n  echo 2\nproc stay() = echo 3\n")
    commitAll(repo, "base")
    git(repo, "checkout", "-b", "track-cont")
    writeFile(repo / "old.nim",
      "proc alpha() =\n  echo 1\n  echo 2\n  echo 9\nproc stay() = echo 3\n")
    commitAll(repo, "insert")
    git(repo, "checkout", "main")
    writeFile(repo / "old.nim", "proc stay() = echo 3\n")
    writeFile(repo / "new.nim", "proc alpha() =\n  echo 1\n  echo 2\n")
    commitAll(repo, "move")
    let got = busyCheck(repo, "main", "file old.nim -> new.nim\n")
    let text = got.join("\n")
    doAssert "track-cont" in text, text
    doAssert "alpha" in text, text

  block busy_insert_after_at_column_0_is_not_a_hit:
    let repo = newRepo()
    writeFile(repo / "old.nim", "proc alpha() =\n  echo 1\n  echo 2\nproc stay() = echo 3\n")
    commitAll(repo, "base")
    git(repo, "checkout", "-b", "track-col0")
    writeFile(repo / "old.nim",
      "proc alpha() =\n  echo 1\n  echo 2\nproc mid() = echo 0\nproc stay() = echo 3\n")
    commitAll(repo, "insert")
    git(repo, "checkout", "main")
    writeFile(repo / "old.nim", "proc stay() = echo 3\n")
    writeFile(repo / "new.nim", "proc alpha() =\n  echo 1\n  echo 2\n")
    commitAll(repo, "move")
    let got = busyCheck(repo, "main", "file old.nim -> new.nim\n")
    doAssert got.len == 0, got.join("\n")

  block busy_insert_continues_forwarder_and_moved:
    let fwd = newRepo()
    writeFile(fwd / "old.nim", "proc alpha() = echo 1\nproc stay() =\n  echo 2\n  echo 3\n")
    commitAll(fwd, "base")
    git(fwd, "checkout", "-b", "track-fwd")
    writeFile(fwd / "old.nim",
      "proc alpha() = echo 1\nproc stay() =\n  echo 2\n  echo 3\n  echo 9\n")
    commitAll(fwd, "insert")
    git(fwd, "checkout", "main")
    let fwdGot = busyCheck(fwd, "main", "file old.nim -> new.nim\nforwarder stay\n")
    doAssert "track-fwd" in fwdGot.join("\n"), fwdGot.join("\n")
    doAssert "stay" in fwdGot.join("\n")
    let glue = newRepo()
    writeFile(glue / "old.nim", "proc glue() =\n  echo 1\n  echo 2\nproc other() = echo 0\n")
    commitAll(glue, "base")
    git(glue, "checkout", "-b", "track-glue")
    writeFile(glue / "old.nim",
      "proc glue() =\n  echo 1\n  echo 2\n  echo 9\nproc other() = echo 0\n")
    commitAll(glue, "insert")
    git(glue, "checkout", "main")
    writeFile(glue / "old.nim", "proc other() = echo 0\n")
    writeFile(glue / "new.nim", "proc glue() =\n  echo 1\n  echo 2\n")
    commitAll(glue, "move")
    let moved = busyCheck(glue, "main", "file old.nim -> new.nim\n")
    doAssert "track-glue" in moved.join("\n"), moved.join("\n")
    doAssert "glue" in moved.join("\n")

  block camel_sub_move_passes:
    let repo = sectionRepo(
      "proc alpha() =\n  echo state.compareA\nproc stay() = echo 0\n",
      "proc stay() = echo 0\n",
      "proc alpha() =\n  echo c.compareA\n")
    let got = checkMove(repo, "HEAD", "",
      "file old.nim -> new.nim\nsub state.compareA -> c.compareA\n")
    doAssert got.removed.len == 0, got.removed.join("\n")

  block const_to_var_in_place_fails:
    let repo = sectionRepo(
      "const\n  Alpha = 1\nproc stay() = discard\n",
      "var\n  Alpha = 1\nproc stay() = discard\n",
      "")
    let shown = renderCheck(checkMove(repo, "HEAD", "", "file old.nim -> new.nim\n"))
    doAssert "Alpha" in shown, shown
    doAssert "old.nim" in shown, shown
    doAssert "line 2" in shown, shown
    doAssert "const -> var" in shown, shown
    doAssert "keyword-changed 1" in shown, shown
    let (output, code) = runCheck(repo, "file old.nim -> new.nim\n")
    doAssert code == 1, $code & "\n" & output
    doAssert "const -> var" in output, output

  block const_to_let_across_a_move_fails:
    let repo = sectionRepo(
      "const\n  Alpha = 1\nproc stay() = discard\n",
      "proc stay() = discard\n",
      "let\n  Alpha = 1\n")
    let shown = renderCheck(checkMove(repo, "HEAD", "", "file old.nim -> new.nim\n"))
    doAssert "Alpha" in shown, shown
    doAssert "new.nim" in shown, shown
    doAssert "line 2" in shown, shown
    doAssert "const -> let" in shown, shown
    let (output, code) = runCheck(repo, "file old.nim -> new.nim\n")
    doAssert code == 1, $code & "\n" & output
    doAssert "const -> let" in output, output

  block nearest_keyword_governs_after_suffix:
    let base = "const\n  Limit = 2'i64\n    ## bytes kept, at most\n" &
      "type\n  Alpha = enum\n    aSave = \"save\"\n      ## today's naming\n" &
      "type\n  Beta = enum\n    bOpen = \"open\"\n  Gamma = object\n    n: int\n"
    let headOld = "const\n  Limit = 2'i64\n    ## bytes kept, at most\n" &
      "type\n  Gamma = object\n    n: int\n"
    let headNew = "type\n  Alpha = enum\n    aSave = \"save\"\n      ## today's naming\n" &
      "  Beta = enum\n    bOpen = \"open\"\n"
    let items = splitItems(base)
    doAssert names(items) == @["Limit", "Alpha", "Beta", "Gamma"], $names(items)
    for it in items:
      if it.name != "Limit":
        doAssert it.kind == "type", it.name & " " & it.kind
      else:
        doAssert it.kind == "const", it.kind
    let repo = sectionRepo(base, headOld, headNew)
    let got = checkMove(repo, "HEAD", "", "file old.nim -> new.nim\n")
    doAssert got.removed.len == 0, got.removed.join("\n")
    doAssert got.nKeyword == 0, $got.nKeyword
    let shown = renderCheck(got)
    doAssert "->" notin shown, shown
    doAssert "Alpha" notin shown and "Beta" notin shown and "Gamma" notin shown, shown
    doAssert "keyword-changed 0" in shown, shown
    let (output, code) = runCheck(repo, "file old.nim -> new.nim\n")
    doAssert code == 0, $code & "\n" & output
    doAssert "->" notin output, output

  block dropped_type_line_prints_nothing:
    let repo = sectionRepo(
      "type\n  Alpha = object\n    n: int\ntype\n  Beta = object\n    x: int\n",
      "type\n  Alpha = object\n    n: int\n  Beta = object\n    x: int\n",
      "")
    let got = checkMove(repo, "HEAD", "", "file old.nim -> new.nim\n")
    doAssert got.removed.len == 0, got.removed.join("\n")
    let shown = renderCheck(got)
    doAssert "Alpha" notin shown, shown
    doAssert "Beta" notin shown, shown
    doAssert "->" notin shown, shown
    let (output, code) = runCheck(repo, "file old.nim -> new.nim\n")
    doAssert code == 0, $code & "\n" & output
    doAssert "Alpha" notin output and "Beta" notin output, output

  block camel_sub_move_keeps_spelling:
    let repo = sectionRepo(
      "proc alpha() =\n  echo state.compareA\nproc stay() = echo 0\n",
      "proc stay() = echo 0\n",
      "proc alpha() =\n  echo c.compareA\n")
    let got = checkMove(repo, "HEAD", "",
      "file old.nim -> new.nim\nsub state.compareA -> c.compareA\n")
    doAssert got.removed.len == 0, got.removed.join("\n")
    doAssert "c.compareA" in readFile(repo / "new.nim")
    doAssert "comparea" notin readFile(repo / "new.nim")

  block drift_import_except_the_operator_fails:
    for spelling in ["import defs except `==`", "import defs except ==, hash"]:
      let repo = driftRepo(spelling & "\nproc alpha(u: Unit) =\n  discard u == u\n")
      let got = checkMove(repo, "HEAD", "", "file old.nim -> new.nim\n", repo)
      doAssert got.drift.len == 1, spelling & ": " & got.drift.join("\n")
      doAssert "except ==" in got.drift[0], got.drift[0]
    let other = driftRepo("import defs except hash\nproc alpha(u: Unit) =\n  discard u == u\n")
    doAssert checkMove(other, "HEAD", "", "file old.nim -> new.nim\n", other).drift.len == 0

  block drift_operator_on_ref_and_second_parameter:
    for header in ["type Unit = ref object\n  n: int\nproc `==`*(a, b: ref Unit): bool =\n  true\n",
        "type Unit = object\n  n: int\nproc `==`*(a: int, b: Unit): bool =\n  true\n"]:
      let repo = driftRepo("proc alpha(u: Unit) =\n  discard u == u\n")
      writeFile(repo / "defs.nim", header)
      let got = checkMove(repo, "HEAD", "", "file old.nim -> new.nim\n", repo)
      doAssert got.drift.len == 1, header & got.drift.join("\n")

  block drift_typeof_nil_passes:
    let movedRead = "proc fileMissing(p: pointer): bool = p == nil\n"
    let equality = """
type CorrelateView* = ref object
proc `==`*(a: CorrelateView; b: typeof(nil)): bool = false
"""
    let repo = filesRepo({"old.nim": movedRead, "correlateview.nim": equality},
      {"old.nim": "", "new.nim": movedRead})
    let got = checkMove(repo, "HEAD", "", "file old.nim -> new.nim\n", repo)
    doAssert got.drift.len == 0, got.drift.join("\n")

  block drift_type_query_keeps_later_named_parameter:
    let movedRead = """
proc alpha(u: TypeOf): int =
  let fileCount = 1
  fileCount
"""
    let repo = filesRepo({"old.nim": "import unit\n" & movedRead,
      "unit.nim": "type TypeOf* = object\n"}, {"old.nim": "", "new.nim": "import unit\n" & movedRead})
    let expected = "drift: new.nim mentions TypeOf, whose == is defined in defs.nim, " &
      "which it does not import"
    for query in ["typeof", "typeOf ", "type"]:
      writeFile(repo / "defs.nim", """
import unit
const fileCount = 1
func pick(s: string; v: int): int = v
proc `==`*(a: """ & query & """(pick($(")"), fileCount)); b: TypeOf): bool = false
""")
      let got = checkMove(repo, "HEAD", "", "file old.nim -> new.nim\n", repo)
      doAssert got.drift == @[expected], query & ": " & $got.drift
    writeFile(repo / "defs.nim", "proc `==`*(a: typeof(fileCount\n")
    let incomplete = checkMove(repo, "HEAD", "", "file old.nim -> new.nim\n", repo)
    doAssert incomplete.drift.len == 0, incomplete.drift.join("\n")

  block drift_bracket_group_import_reaches:
    let repo = driftRepo("import std/[strutils, os], ./[defs, other]\n" &
      "proc alpha(u: Unit) =\n  discard u == u\n")
    let got = checkMove(repo, "HEAD", "", "file old.nim -> new.nim\n", repo)
    doAssert got.drift.len == 0, got.drift.join("\n")
    let nested = driftRepo("import std/os,\n  strutils,\n  defs # the types\n" &
      "proc alpha(u: Unit) =\n  discard u == u\n")
    doAssert checkMove(nested, "HEAD", "", "file old.nim -> new.nim\n", nested).drift.len == 0
    let deep = driftRepo("import sub/[strutils, defs]\nproc alpha(u: Unit) =\n  discard u == u\n")
    createDir(deep / "sub")
    moveFile(deep / "defs.nim", deep / "sub" / "defs.nim")
    doAssert checkMove(deep, "HEAD", "", "file old.nim -> new.nim\n", deep).drift.len == 0
    let wrong = driftRepo("import std/[strutils, os]\nproc alpha(u: Unit) =\n  discard u == u\n")
    doAssert checkMove(wrong, "HEAD", "", "file old.nim -> new.nim\n", wrong).drift.len == 1

  block drift_second_import_statement_reaches:
    let repo = driftRepo("import std/os\nimport defs\nproc alpha(u: Unit) =\n" &
      "  discard u == u\n")
    let got = checkMove(repo, "HEAD", "", "file old.nim -> new.nim\n", repo)
    doAssert got.drift.len == 0, got.drift.join("\n")

  block drift_code_word_is_not_an_import:
    let repo = driftRepo("import std/os\nproc alpha(u: Unit, defs: int) =\n" &
      "  discard u == u\n")
    let got = checkMove(repo, "HEAD", "", "file old.nim -> new.nim\n", repo)
    doAssert got.drift.len == 1, got.drift.join("\n")

  block drift_split_destination_needs_import:
    let one = "type Unit = object\n  n: int\nproc `==`*(a, b: Unit): bool =\n  a.n == b.n\n" &
      "proc alpha(u: Unit) =\n  discard u == u\n"
    let a = "type Unit = object\n  n: int\nproc `==`*(a, b: Unit): bool =\n  a.n == b.n\n"
    let splitMap = "file one.nim -> a.nim\nfile one.nim -> b.nim\n"
    let bare = filesRepo({"one.nim": one},
      {"one.nim": "", "a.nim": a, "b.nim": "proc alpha(u: Unit) =\n  discard u == u\n"})
    let got = checkMove(bare, "HEAD", "", splitMap, bare)
    doAssert got.drift.len == 1, got.drift.join("\n")
    doAssert "b.nim" in got.drift[0] and "a.nim" in got.drift[0], got.drift[0]
    let joined = filesRepo({"one.nim": one}, {"one.nim": "", "a.nim": a,
      "b.nim": "import a\nproc alpha(u: Unit) =\n  discard u == u\n"})
    doAssert checkMove(joined, "HEAD", "", splitMap, joined).drift.len == 0

  block drift_requires_top_level_reach:
    let a = """
type Unit = object
proc `==`*(a, b: Unit): bool = true
"""
    let b = "proc alpha(u: Unit) = discard u == u\n"
    let splitMap = "file one.nim -> a.nim\nfile one.nim -> b.nim\n"
    let expected = "drift: b.nim mentions Unit, whose == is defined in a.nim, " &
      "which it does not import"
    var failures: seq[string] = @[]
    for kind in ["import", "export"]:
      let edge = kind & " a\n"
      for (label, prefix) in [
          ("when defined(windows)", "when defined(windows):\n  " & edge),
          ("when false", "when false:\n  " & edge),
          ("triple string", "const text = \"\"\"\n" & edge & "\"\"\"\n"),
          ("doc block", "##[\n" & edge & "]##\n")]:
        let repo = filesRepo({"one.nim": a & b}, {"one.nim": "", "a.nim": a, "b.nim": prefix & b})
        let (output, code) = runCheck(repo, splitMap, ".")
        if code != 1 or expected notin output:
          failures.add label & " " & kind & ": expected drift and exit 1, got exit " & $code
    doAssert failures.len == 0, failures.join("\n")

  block drift_header_line_body_is_read:
    # Breaks if the text after a `when` header's colon is ignored: the proc on
    # that line is then never read, so b.nim (which does not import a) has no drift.
    let a = "type Unit = object\nwhen defined(x): proc `==`*(a, b: Unit): bool = true\n"
    let b = "proc alpha(u: Unit) = discard u == u\n"
    let splitMap = "file one.nim -> a.nim\nfile one.nim -> b.nim\n"
    let repo = filesRepo({"one.nim": a & b}, {"one.nim": "", "a.nim": a, "b.nim": b})
    let got = checkMove(repo, "HEAD", "", splitMap, repo)
    doAssert got.drift.len == 1, "expected one drift, got: " & got.drift.join("\n")
    doAssert "whose == is defined in a.nim" in got.drift[0], got.drift[0]

  block drift_conditional_import_reaches_same_condition:
    # Breaks if an import under a `when` is never counted (the old behaviour): the
    # first two rows would drift. The other rows pin what must still drift.
    let a = "type Unit = object\nwhen defined(x):\n  proc `==`*(a, b: Unit): bool = true\n"
    let uses = "proc alpha(u: Unit) = discard u == u\n"
    let splitMap = "file one.nim -> a.nim\nfile one.nim -> b.nim\n"
    let plainA = "type Unit = object\nproc `==`*(a, b: Unit): bool = true\n"
    let elifA = "type Unit = object\nwhen defined(y):\n  discard\nelif defined(x):\n" &
      "  proc `==`*(a, b: Unit): bool = true\n"
    let elifNestedA = "type Unit = object\nwhen defined(y):\n  discard\nelif defined(x):\n" &
      "  when defined(z):\n    proc `==`*(a, b: Unit): bool = true\n"
    var failures: seq[string] = @[]
    for (label, defs, head, drifts) in [
        ("same condition", a, "when defined(x):\n  import a\n", false),
        ("same condition on the header line", a, "when defined(x): import a\n", false),
        ("other condition", a, "when defined(y):\n  import a\n", true),
        ("except the operator", a, "when defined(x):\n  import a except ==\n", true),
        ("elif branch", a, "when defined(y):\n  discard\nelif defined(x):\n  import a\n", true),
        ("same elif condition", elifA, "when defined(y):\n  discard\nelif defined(x):\n  import a\n",
          true),
        ("nested when under an elif", elifNestedA,
          "when defined(y):\n  discard\nelif defined(x):\n  when defined(z):\n    import a\n",
          true),
        ("comment after the colon", a, "when defined(x): # note\n  import a\n", false),
        ("operator not under a when", plainA, "when defined(x):\n  import a\n", true)]:
      let repo = filesRepo({"one.nim": defs & uses},
        {"one.nim": "", "a.nim": defs, "b.nim": head & uses})
      let got = checkMove(repo, "HEAD", "", splitMap, repo)
      if (got.drift.len > 0) != drifts:
        failures.add label & ": drift " & $got.drift.len & ": " & got.drift.join("; ")
    doAssert failures.len == 0, failures.join("\n")

  block drift_finds_when_operators:
    let a = """
type Unit = object
when defined(x):
  proc `==`*(a, b: Unit): bool = true
"""
    let b = "proc alpha(u: Unit) = discard u == u\n"
    let splitMap = "file one.nim -> a.nim\nfile one.nim -> b.nim\n"
    let repo = filesRepo({"one.nim": a & b}, {"one.nim": "", "a.nim": a,
      "b.nim": "import a\n" & b})
    let reached = checkMove(repo, "HEAD", "", splitMap, repo)
    doAssert reached.drift.len == 0, reached.drift.join("\n")
    writeFile(repo / "b.nim", b)
    let missing = checkMove(repo, "HEAD", "", splitMap, repo)
    doAssert missing.drift == @[
      "drift: b.nim mentions Unit, whose == is defined in a.nim, which it does not import"],
      "expected drift for == inside when, got " & $missing.drift

  block drift_scans_conditional_branches:
    let a = """
type
  Less = object
  AtMost = object
  Text = object
  Order = object
  Key = object
  Local = object
when compiles(block:
  func hash(a: Local): int = 0
  true
) and defined(x):

  func `<`*(a, b: Less): bool = true
elif defined(y) or 1'u8 == 2:
# The comment can start at column zero.
  ##[
Documentation can too.
]##
  func `<=`*(a, b: AtMost): bool = true
else:
  when false:
    const example = """ & "\"\"\"\n" & """
func hash*(a: Local): int = 0
""" & "\"\"\"\n" & """
    func `$`*(a: Text): string = ""
    func cmp*(a, b: Order): int = 0
    func hash*(a: Key): int = 0
    proc wrapper() =
      func hash(a: Local): int = 0
if true:
  discard
elif false:
  func hash(a: Local): int = 0
when true: discard
"""
    let b = "proc alpha(a: Less, b: AtMost, c: Text, d: Order, e: Key, f: Local) = discard\n"
    let splitMap = "file one.nim -> a.nim\nfile one.nim -> b.nim\n"
    let repo = filesRepo({"one.nim": a & b}, {"one.nim": "", "a.nim": a, "b.nim": b})
    let got = checkMove(repo, "HEAD", "", splitMap, repo)
    var expected: seq[string] = @[]
    for (typ, op) in [("Less", "<"), ("AtMost", "<="), ("Text", "$"), ("Order", "cmp"),
        ("Key", "hash")]:
      expected.add "drift: b.nim mentions " & typ & ", whose " & op &
        " is defined in a.nim, which it does not import"
    doAssert got.drift == expected, "expected drift from when branches, got " & $got.drift

  block nameless_arrival_shows_code:
    let repo = filesRepo({"one.nim": "privateAccess(AppState)\n"},
      {"one.nim": "", "a.nim": "privateAccess(ProjectState)\n"})
    let got = checkMove(repo, "HEAD", "", "file one.nim -> a.nim\n")
    doAssert got.removed.len == 1, got.removed.join("\n")
    doAssert "differs from privateAccess(ProjectState) (a.nim) line 1" in got.removed[0],
      got.removed[0]

  block split_into_two_destinations_passes:
    let repo = filesRepo(
      {"one.nim": "proc alpha() = echo 1\nproc beta() = echo 2\nproc stay() = echo 0\n"},
      {"one.nim": "proc stay() = echo 9\n", "a.nim": "proc alpha() = echo 1\n",
        "b.nim": "proc beta() = echo 2\n"})
    let splitMap = "file one.nim -> a.nim\nfile one.nim -> b.nim\n"
    let got = checkMove(repo, "HEAD", "", splitMap)
    doAssert got.removed.len == 0, got.removed.join("\n")
    doAssert got.nMoved == 2, $got.nMoved
    doAssert got.stayed.len == 1, got.stayed.join("\n")
    let (output, code) = runCheck(repo, splitMap)
    doAssert code == 0, $code & "\n" & output
    doAssert "summary: moved 2, stayed-changed 1, added 0, removed-unmatched 0" in output,
      output

  block split_changed_item_fails_once:
    let repo = filesRepo(
      {"one.nim": "proc alpha() = echo 1\nproc beta() = echo 2\n"},
      {"one.nim": "", "a.nim": "proc alpha() = echo 7\n", "b.nim": "proc beta() = echo 2\n"})
    let splitMap = "file one.nim -> a.nim\nfile one.nim -> b.nim\n"
    let got = checkMove(repo, "HEAD", "", splitMap)
    doAssert got.removed.len == 1, got.removed.join("\n")
    doAssert "removed alpha (one.nim) differs from alpha (a.nim)" in got.removed[0],
      got.removed[0]
    doAssert got.nMoved == 1, $got.nMoved
    let (output, code) = runCheck(repo, splitMap)
    doAssert code == 1, $code & "\n" & output

  block nameless_removals_show_code:
    let source = """

# Access for the state calls.
privateAccess(AppState)
privateAccess(
  ProjectState)
proc alpha() = discard
"""
    let repo = filesRepo({"one.nim": source}, {"one.nim": "", "a.nim": ""})
    let map = "file one.nim -> a.nim\n"
    let expected = @[
      "removed privateAccess(AppState) (one.nim) line 3 has no added item in a new file",
      "removed privateAccess( (one.nim) line 4 has no added item in a new file",
      "removed alpha (one.nim) has no added item in a new file"]
    let (output, code) = runCheck(repo, map)
    doAssert code == 1, $code & "\n" & output
    doAssert output.splitLines.filterIt(it.startsWith("removed ")) == expected, output
    writeFile(repo / "a.nim", "privateAccess(PlotState)\n")
    let got = checkMove(repo, "HEAD", "", map)
    doAssert got.removed[0].startsWith("removed privateAccess(AppState) (one.nim) line 3 differs"),
      got.removed.join("\n")

  block sub_with_split:
    let alpha = "proc alpha() = echo b.left\n"
    let beta = "proc beta() = echo b.left\n"
    let repo = filesRepo({"one.nim": alpha & beta},
      {"one.nim": "", "a.nim": "proc alpha() = echo c.left\n",
        "b.nim": "proc beta() = echo c.left\n"})
    let split = "file one.nim -> a.nim\nfile one.nim -> b.nim\nsub b.left -> c.left\n"
    let (output, code) = runCheck(repo, split)
    doAssert code == 0, $code & "\n" & output
    doAssert "summary: moved 2," in output, output
    writeFile(repo / "a.nim", "proc alpha() = echo c.left + 1\n")
    let (changed, changedCode) = runCheck(repo, split)
    doAssert changedCode == 1, changed
    doAssert changed.count("removed alpha (one.nim)") == 1, changed
    doAssert "differs from alpha (a.nim)" in changed, changed
    writeFile(repo / "a.nim", alpha)
    let (raw, rawCode) = runCheck(repo, split)
    doAssert rawCode == 1, raw
    doAssert raw.count("removed alpha (one.nim)") == 1, raw

  block shared_destination_added_once:
    let repo = filesRepo(
      {"one.nim": "proc alpha() = echo 1\nproc beta() = echo 2\n",
        "two.nim": "proc alpha() = echo 1\n"},
      {"one.nim": "", "two.nim": "", "a.nim": "proc alpha() = echo 1\n",
        "b.nim": "proc beta() = echo 2\n"})
    let sharedMap = "file one.nim -> a.nim\nfile one.nim -> b.nim\nfile two.nim -> a.nim\n"
    let got = checkMove(repo, "HEAD", "", sharedMap)
    doAssert got.removed == @["removed alpha (two.nim) has no added item in a new file"],
      got.removed.join("\n")
    doAssert got.nMoved == 2, $got.nMoved
    doAssert got.added.len == 0, got.added.join("\n")
    let (output, code) = runCheck(repo, sharedMap)
    doAssert code == 1, $code & "\n" & output

    let reversed = """
file two.nim -> a.nim
file one.nim -> b.nim
file one.nim -> a.nim
"""
    let (other, status) = runCheck(repo, reversed)
    doAssert status == code and other == output, other

  block normalised_map_paths:
    let alpha = "proc alpha() = echo 1\n"
    let repo = filesRepo({"one.nim": alpha & "proc beta() = echo 2\n", "two.nim": alpha},
      {"one.nim": "", "two.nim": "", "a.nim": alpha, "b.nim": "proc beta() = echo 2\n"})
    let split = """
file one.nim -> a.nim
file one.nim -> b.nim
"""
    let (output, code) = runCheck(repo, split & "file two.nim -> ./a.nim\n")
    doAssert code == 1 and "removed alpha (two.nim)" in output, output
    let (single, status) = runCheck(repo, split & "file ./one.nim -> a.nim\n")
    doAssert status == 0 and "summary: moved 2," in single, single

  block split_overloads_reserve_exact:
    let unchanged = "proc f(x: string) = echo x\n"
    let repo = filesRepo({"one.nim": "proc f(x: int) = echo x\n" & unchanged},
      {"one.nim": "", "a.nim": unchanged, "b.nim": "proc f(x: int) = echo x + 1\n"})
    let (output, code) = runCheck(repo, """
file one.nim -> a.nim
file one.nim -> b.nim
""")
    doAssert code == 1 and output.count("removed f (one.nim)") == 1, output
    doAssert "differs from f (b.nim)" in output and "summary: moved 1," in output, output

  block shared_destination_assignment:
    let alpha = "proc alpha() = echo 1\n"
    let repo = filesRepo({"one.nim": alpha, "two.nim": alpha},
      {"one.nim": "", "two.nim": "", "a.nim": alpha, "b.nim": alpha})
    let split = """
file one.nim -> a.nim
file one.nim -> b.nim
"""
    let shared = "file two.nim -> a.nim\n"
    for mapping in [split & shared, shared & split]:
      let (output, code) = runCheck(repo, mapping)
      doAssert code == 0 and "summary: moved 2," in output, output

    writeFile(repo / "a.nim", "proc alpha() = echo 3\n")
    writeFile(repo / "b.nim", "proc alpha() = echo 4\n")
    let (changed, failure) = runCheck(repo, split & shared)
    doAssert failure == 1 and changed.count("differs from alpha") == 2, changed

  block prefer_same_section:
    let size = "const\n  Size = 1\n"
    let repo = filesRepo({"one.nim": size, "two.nim": size},
      {"one.nim": "", "two.nim": "", "a.nim": size, "b.nim": size, "c.nim": "let\n  Size = 1\n"})
    let (output, code) = runCheck(repo, """
file one.nim -> a.nim
file one.nim -> b.nim
file two.nim -> a.nim
file two.nim -> c.nim
""")
    doAssert code == 0 and "keyword-changed 0" in output, output

  block inline_binding_keyword:
    let repo = filesRepo({"one.nim": "let size = 1\n"},
      {"one.nim": "", "a.nim": "var size = 1\n"})
    let (output, code) = runCheck(repo, "file one.nim -> a.nim\n")
    doAssert code == 1 and output.count("let -> var") == 1, output

  block routine_keyword_reported_once:
    let repo = filesRepo({"one.nim": "proc size(): int = 1\n"},
      {"one.nim": "", "a.nim": "func size(): int = 1\n"})
    let (output, code) = runCheck(repo, """
file one.nim -> a.nim
file one.nim -> a.nim
""")
    doAssert code == 1 and output.count("proc -> func") == 1, output
    doAssert "keyword-changed 1" in output and "new func" notin output, output

  block keyword_reported_once:
    let size = "const\n  Size = 1\n"
    let repo = filesRepo({"one.nim": size, "two.nim": size},
      {"one.nim": "", "two.nim": "", "a.nim": "let\n  Size = 1\n"})
    let (output, code) = runCheck(repo, """
file one.nim -> a.nim
file two.nim -> a.nim
""")
    doAssert code == 1 and output.count("const -> let") == 1, output
    doAssert "keyword-changed 1" in output and "removed-unmatched 1" in output, output

  block shared_section_keywords:
    let sizeConst = "const\n  Size = 1\n"
    let sizeLet = "let\n  Size = 1\n"
    let repo = filesRepo({"one.nim": sizeConst, "two.nim": sizeLet},
      {"one.nim": "", "two.nim": "", "a.nim": sizeConst, "b.nim": sizeLet})
    let mapping = """
file one.nim -> a.nim
file two.nim -> a.nim
file two.nim -> b.nim
"""
    let (output, code) = runCheck(repo, mapping)
    doAssert code == 0 and "keyword-changed 0" in output, output
    let both = mapping & "file one.nim -> b.nim\n"
    writeFile(repo / "a.nim", sizeLet)
    writeFile(repo / "b.nim", sizeConst)
    let (swapped, status) = runCheck(repo, both)
    doAssert status == 0 and "keyword-changed 0" in swapped, swapped

  block surplus_identical_copy:
    let alpha = "proc alpha() = echo 1\n"
    let repo = filesRepo({"one.nim": alpha}, {"one.nim": "", "a.nim": alpha, "b.nim": alpha})
    let split = """
file one.nim -> b.nim
file one.nim -> a.nim
"""
    let (output, code) = runCheck(repo, split)
    doAssert code == 0, $code & "\n" & output
    doAssert output.count("surplus copy of proc alpha (b.nim) line 1") == 1, output
    doAssert "summary: moved 1, stayed-changed 0, added 1, removed-unmatched 0" in output, output
    writeFile(repo / "b.nim", "proc alpha() = echo 2\n")
    let (changed, status) = runCheck(repo, split)
    doAssert status == 0 and "new proc alpha (b.nim)" in changed, changed
    doAssert "surplus copy of" notin changed, changed

  block shared_import_is_printed:
    let repo = filesRepo(
      {"one.nim": "import std/os\nproc alpha() = echo 1\nproc beta() = echo 2\n"},
      {"one.nim": "",
        "a.nim": "import std/os\nproc alpha() = echo 1\n",
        "b.nim": "import std/os\nproc beta() = echo 2\n"})
    let (output, code) = runCheck(repo, """
file one.nim -> a.nim
file one.nim -> b.nim
""")
    doAssert code == 0, $code & "\n" & output
    doAssert output.count("surplus copy of import std/os (b.nim) line 1") == 1, output
    doAssert "summary: moved 3, stayed-changed 0, added 1, removed-unmatched 0" in output, output

  block unmapped_copy_is_new:
    let alpha = "proc alpha() = echo 1\n"
    let beta = "proc beta() = echo 2\n"
    let repo = filesRepo({"one.nim": alpha, "two.nim": beta},
      {"one.nim": "", "two.nim": "", "a.nim": alpha, "b.nim": beta & alpha})
    let (output, code) = runCheck(repo, """
file one.nim -> a.nim
file two.nim -> b.nim
""")
    doAssert code == 0 and "new proc alpha (b.nim)" in output, output

  block match_only_in_own_destinations:
    let repo = filesRepo(
      {"one.nim": "proc alpha() = echo 1\nproc beta() = echo 2\n",
        "two.nim": "proc gamma() = echo 3\n"},
      {"one.nim": "", "two.nim": "", "a.nim": "proc alpha() = echo 1\n",
        "b.nim": "proc gamma() = echo 3\n", "c.nim": "proc beta() = echo 2\n"})
    let crossMap = "file one.nim -> a.nim\nfile one.nim -> b.nim\nfile two.nim -> c.nim\n"
    let got = checkMove(repo, "HEAD", "", crossMap)
    doAssert got.removed == @["removed beta (one.nim) has no added item in a new file",
      "removed gamma (two.nim) has no added item in a new file"], got.removed.join("\n")
    doAssert got.nMoved == 1, $got.nMoved
    let shown = renderCheck(got)
    doAssert "new proc gamma (b.nim) line 1" in shown, shown
    doAssert "new proc beta (c.nim) line 1" in shown, shown
    let (output, code) = runCheck(repo, crossMap)
    doAssert code == 1, $code & "\n" & output

when isMainModule:
  main()
