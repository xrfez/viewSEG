## Checks the documentation's local links, anchors, images, navigation and README length.
##
## Seen to fail with a missing file link, a misspelled heading, a directory as an image,
## an unlinked page, a plain-text mention of the index in README.md, and a 151-line README.

import std/[algorithm, assertions, os, sets, strutils, tables, tempfiles, uri]
from std/unicode import Rune, `$`, `==`, isAlpha, isCombining, runes, toLower

const ReadmeLines = 150

type Link = object
  destination: string
  image: bool

iterator prose(text: string; markdown: bool): string =
  ## Skip lines inside backtick and tilde fences in Markdown.
  var fence = ""
  for line in text.splitLines:
    if markdown:
      let bare = line.strip
      var mark = ""
      if bare.startsWith("```") or bare.startsWith("~~~"):
        mark = bare[0].repeat(bare.len - bare.strip(trailing = false, chars = {bare[0]}).len)
      if fence.len == 0 and mark.len > 0:
        fence = mark
      elif fence.len > 0 and mark.startsWith(fence) and
          bare.substr(mark.len).isEmptyOrWhitespace:
        fence = ""
      elif fence.len == 0:
        yield line
    else:
      yield line

iterator attributes(line, name: string): string =
  ## The quoted HTML attributes used in the documentation.
  for quote in ['"', '\'']:
    let prefix = " " & name & "=" & quote
    var at = line.find(prefix)
    while at >= 0:
      let first = at + prefix.len
      let last = line.find(quote, first)
      if last < 0:
        break
      yield line.substr(first, last - 1)
      at = line.find(prefix, last + 1)

iterator links(text: string; markdown: bool): Link =
  ## Markdown inline links and images, and HTML href and src attributes.
  for line in prose(text, markdown):
    if markdown:
      var at = line.find("](")
      while at >= 0:
        let opening = line.rfind('[', last = at)
        let closing = line.find(')', at + 2)
        if closing < 0:
          break
        if opening >= 0:
          let target = line.substr(at + 2, closing - 1).strip()
          let image = if opening > 0: line[opening - 1] == '!' else: false
          if target.startsWith("<"):
            let stop = target.find('>')
            if stop > 0:
              yield Link(destination: target.substr(1, stop - 1), image: image)
          else:
            let stop = target.find(Whitespace)
            let destination = if stop < 0: target else: target.substr(0, stop - 1)
            yield Link(destination: destination, image: image)
        at = line.find("](", closing + 1)
    if '<' in line:
      for target in attributes(line, "href"):
        yield Link(destination: target)
      for target in attributes(line, "src"):
        yield Link(destination: target, image: true)

proc headings(text: string; markdown: bool): HashSet[string] =
  ## Markdown heading slugs and explicit HTML IDs.
  result = initHashSet[string]()
  var used: HashSet[string]
  var seen: CountTable[string]
  for line in prose(text, markdown):
    if '<' in line:
      for id in attributes(line, "id"):
        result.incl id
    if markdown:
      let bare = line.strip(leading = true, trailing = false, chars = {' '})
      let title = bare.strip(leading = true, trailing = false, chars = {'#'})
      let marks = bare.len - title.len
      if marks in 1..6 and line.len - bare.len <= 3 and
          (title.startsWith(" ") or title.startsWith("\t")):
        var name = ""
        for letter in title.strip().runes:
          if letter == Rune(' ') or letter == Rune('\t'):
            name.add '-'
          elif letter.isAlpha or letter.isCombining or int(letter) in ord('0')..ord('9') or
              letter == Rune('-') or letter == Rune('_'):
            name.add $letter.toLower
        var anchor = name
        while anchor in used:
          seen.inc name
          anchor = name & "-" & $seen[name]
        used.incl anchor
        result.incl anchor

proc problems(root: string): seq[string] =
  let readme = root / "README.md"
  let index = root / "docs" / "index.md"
  var pages = @[readme]
  for path in walkDirRec(root / "docs"):
    if path.splitFile.ext in [".md", ".html"]:
      pages.add path
  pages.sort()

  result = @[]
  var outgoing: Table[string, seq[string]]
  var anchors: Table[string, HashSet[string]]
  for page in pages:
    let text = readFile(page)
    if page == readme:
      # A final line ending closes a line without opening another one.
      let length = text.countLines - ord(text.endsWith('\n') or text.endsWith('\r'))
      if length > ReadmeLines:
        result.add "README.md has over " & $ReadmeLines & " lines"

    let markdown = page.endsWith(".md")
    for link in links(text, markdown):
      let url = parseUri(link.destination)
      if url.scheme.len == 0 and not link.destination.startsWith("//"):
        let targetPath = decodeUrl(url.path, decodePlus = false)
        let target = if targetPath.len == 0: page else: normalizedPath(page.parentDir / targetPath)
        let label = page.relativePath(root).replace(DirSep, '/')
        if link.image:
          if targetPath.len == 0 or not fileExists(target):
            result.add label & " image is missing: " & link.destination
        elif not (fileExists(target) or dirExists(target)):
          result.add label & " links to " & link.destination & ", which is not there"
        else:
          outgoing.mgetOrPut(page, @[]).add target
          if url.anchor.len > 0 and target.splitFile.ext in [".md", ".html"]:
            if target notin anchors:
              let targetText = if target == page: text else: readFile(target)
              anchors[target] = headings(targetText, target.endsWith(".md"))
            if decodeUrl(url.anchor, decodePlus = false) notin anchors[target]:
              result.add label & " links to " & link.destination & ", a heading that is not there"

  if index notin outgoing.getOrDefault(readme):
    result.add "README.md does not lead to docs/index.md"
  var reached = [index].toHashSet
  var next = @[index]
  while next.len > 0:
    let page = next.pop
    for target in outgoing.getOrDefault(page):
      if target in pages and not reached.containsOrIncl(target):
        next.add target
  for page in pages:
    if page != readme and page notin reached:
      let label = page.relativePath(root).replace(DirSep, '/')
      result.add label & " cannot be reached from docs/index.md"

proc main*() =
  ## Check the pages in this checkout.
  block guardChecks:
    let root = createTempDir("viewseg-pages-", "")
    defer:
      removeDir(root)
    let docs = root / "docs"
    createDir(docs)
    let readme = root / "README.md"
    let index = docs / "index.md"
    let guide = docs / "guide.md"
    let image = docs / "map.png"
    writeFile(image, "image fixture")
    let introduction = "[Contents](docs/index.md)\n![The map](docs/map.png)\n"
    let brief = introduction & "Field QC.\n".repeat(148)
    writeFile(readme, brief)
    writeFile(index, "[Guide](guide.md#a-traces-offset-1) [Table](guide.md#readings)\n")
    writeFile(guide, "# A trace's offset\n# A trace's offset\n<a id=\"readings\"></a>\n" &
      "[Rendered page](rendered.html#notes)\n````markdown\n```\n[Example link](unused.md)\n````\n")
    writeFile(docs / "rendered.html", "<h1 id=\"notes\">Notes</h1>\n" &
      "<a href=\"guide.md#readings\">Readings</a>\n")
    let valid = problems(root)
    doAssert valid.len == 0, "Valid documentation with a 150-line README: " & valid.join("; ")

    writeFile(readme, brief.replace("[Contents](docs/index.md)", "See docs/index.md") &
      "One more line.\n")
    writeFile(index, "[Guide](guide.md#missing-heading) [Missing page](missing.md)\n" &
      "![Missing image](missing.png) ![Directory](.)\n")
    writeFile(docs / "unlisted.md", "# Unlisted\n")
    let invalid = problems(root)
    doAssert "docs/index.md links to missing.md, which is not there" in invalid
    doAssert "docs/index.md links to guide.md#missing-heading, a heading that is not there" in invalid
    doAssert "docs/index.md image is missing: missing.png" in invalid
    doAssert "docs/index.md image is missing: ." in invalid
    doAssert "docs/unlisted.md cannot be reached from docs/index.md" in invalid
    doAssert "README.md does not lead to docs/index.md" in invalid
    doAssert "README.md has over 150 lines" in invalid

  block documentation:
    let root = currentSourcePath().parentDir.parentDir
    let found = problems(root)
    doAssert found.len == 0, "\n" & found.join("\n")

when isMainModule:
  main()
