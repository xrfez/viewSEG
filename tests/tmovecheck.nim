## A move of top-level items is identical, or the checker names the item and
## the line. Builds tiny git repositories under a temporary directory and runs
## the checker's procs (no network).
##
## Seen to fail: before tools/movecheck.nim existed, compiling this file
## stopped with "cannot open file: ../tools/movecheck". With block comments
## not tracked, `block_comment_not_an_item` got @["ghost", "real"] instead
## of @["real"]. With substitutions not applied, `clean_move_with_sub_passes`
## failed: removed alpha (old.nim) differs from alpha (new.nim) at line 3.
## With the extract run never accepted, `extract_found_passes` failed:
## extract owner from glue (old.nim) fails at line 2.
## Before check (d), `drift_without_import_fails` did not compile: extra
## argument given to checkMove. With imports not counted as reaching,
## `drift_with_import_passes` failed: drift: new.nim mentions Unit, whose ==
## is defined in defs.nim, which it does not import.
## Before busyCheck existed, `busy_reports_a_moved_item_only` did not compile:
## undeclared identifier: 'busyCheck'. With deleted diff lines ignored, that
## test failed: "track-hit" was not in the report.

import std/[os, osproc, sequtils, strutils, tempfiles]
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

const glueSrc = """proc glue() =
  echo state.left
  echo two
proc alpha() = echo 0
"""

const extractMap = """file old.nim -> new.nim
sub state.left -> c.left
extract glue -> owner
"""

proc extractRepo(ownerBody: string): string =
  result = newRepo()
  writeFile(result / "old.nim", glueSrc)
  commitAll(result, "base")
  writeFile(result / "old.nim", "proc glue() =\n  echo state.left\n  echo two\n")
  writeFile(result / "new.nim", "proc alpha() = echo 0\nproc owner() =\n" & ownerBody)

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
    doAssert items[0].kind == "type" and items[0].text.startsWith("## kinds\ntype\n")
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

  block drift_ok_silences_and_is_printed:
    let repo = driftRepo("proc alpha(u: Unit) =\n  discard u == u\n")
    let got = checkMove(repo, "HEAD", "",
      "file old.nim -> new.nim\ndrift-ok Unit kept local\n", repo)
    doAssert got.drift.len == 0, got.drift.join("\n")
    doAssert got.silenced.len == 1
    doAssert "Unit" in got.silenced[0] and "kept local" in got.silenced[0]

  block extract_found_passes:
    let repo = extractRepo("    echo c.left\n    echo two\n")
    let got = checkMove(repo, "HEAD", "", extractMap)
    doAssert got.removed.len == 0, got.removed.join("\n")
    doAssert got.extracts.len == 0, got.extracts.join("\n")

  block extract_swapped_lines_fail:
    let repo = extractRepo("    echo two\n    echo c.left\n")
    let got = checkMove(repo, "HEAD", "", extractMap)
    doAssert got.extracts.len > 0
    doAssert "owner" in got.extracts[0]
    doAssert "line" in got.extracts[0]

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

  block busy_reports_a_moved_item_only:
    let repo = busyRepo()
    let got = busyCheck(repo, "main", "file old.nim -> new.nim\n")
    let text = got.join("\n")
    doAssert "track-hit" in text, text
    doAssert "alpha" in text, text
    doAssert "track-miss" notin text, text

  block busy_forwarder_and_extract_are_reported:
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
    let ex = busyCheck(glue, "main", "file old.nim -> new.nim\nextract glue -> owner\n")
    doAssert "track-glue" in ex.join("\n"), ex.join("\n")
    doAssert "glue" in ex.join("\n")

  block index_marks_overload_and_callees:
    let src = "proc alpha() = discard\nproc beta() =\n  alpha()\nproc beta(n: int) =\n  alpha()\n"
    doAssert indexText(src) ==
      "proc\talpha\tprivate\t1\t1\n" &
      "proc\tbeta\tprivate\t2\t3\toverload\talpha\n" &
      "proc\tbeta\tprivate\t4\t5\toverload\talpha\n"

when isMainModule:
  main()
