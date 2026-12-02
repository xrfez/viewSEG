## A move of top-level items is identical, or the checker names the item and
## the line. Builds tiny git repositories under a temporary directory and runs
## the checker's procs (no network).
##
## Seen to fail: before tools/movecheck.nim existed, compiling this file
## stopped with "cannot open file: ../tools/movecheck". With block comments
## not tracked, `block_comment_not_an_item` got @["ghost", "real"] instead
## of @["real"].

import std/strutils
import ../tools/movecheck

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

  block index_marks_overload_and_callees:
    let src = "proc alpha() = discard\nproc beta() =\n  alpha()\nproc beta(n: int) =\n  alpha()\n"
    doAssert indexText(src) ==
      "proc\talpha\tprivate\t1\t1\n" &
      "proc\tbeta\tprivate\t2\t3\toverload\talpha\n" &
      "proc\tbeta\tprivate\t4\t5\toverload\talpha\n"

when isMainModule:
  main()
