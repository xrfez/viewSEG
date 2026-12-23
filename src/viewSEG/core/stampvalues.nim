## Output's numbered provenance cards, before any cards carried from an older file.

from std/strutils import startsWith, strip, endsWith, multiReplace, replace, contains
import parseSEG
from ./outputtext import OutputText, MaxTextLines

type
  Field = enum
    pfSource = "SOURCE: "
    pfEdits = "EDITS: "
    pfReference = "REFERENCE: "
    pfWriter = "WRITTEN BY viewSEG"

  Provenance* = object
    ## The text after each label, with wrapped cards joined and padding removed.
    ## A missing value is empty. A final "..." stays visible.
    source*, edits*, reference*, version*: string

func provenance*(header: SegyTextHeader): Provenance =
  ## Reads the leading numbered cards through WRITTEN BY viewSEG. An older
  ## header carried below that line cannot supply a missing value.
  var values: array[Field, string]
  var field = pfSource
  var started = false
  for n in 1..MaxTextLines:
    let card = header.card(n)
    if not card.startsWith(cardPrefix(n)): break
    let body = card.substr(4)
    var at = 0
    for label in Field:
      if body.startsWith($label):
        field = label
        at = ($label).len
        break
    if at > 0 or started:
      values[field].add body.substr(at)
      if field == pfWriter: break
      # A space in column 80 can belong to a wrapped field. Only remove
      # padding after all its numbered fragments have been joined.
      started = true
  result = Provenance(source: values[pfSource].strip, edits: values[pfEdits].strip,
    reference: values[pfReference].strip, version: values[pfWriter].strip)

func forStamp*(t: OutputText; header: SegyTextHeader; lineNumber: int32): OutputText =
  ## Binds the binary header's {line} and the file's own provenance. Raises
  ## ValueError for a requested missing or shortened field. Other tokens
  ## retain their Output meanings, including {file} for the file being stamped.
  let p = provenance(header)
  result = t
  result.encoding = header.encoding
  for line in result.lines.mitems:
    let tokens = line.replace("{{", "")
    var bindings = @[("{{", "{{"), ("{line}", $lineNumber)]
    for (token, value) in [("{source}", p.source), ("{edits}", p.edits),
        ("{reference}", p.reference)]:
      if token in tokens:
        if value.len == 0:
          raise newException(ValueError, token & " is missing from this file's text header.")
        if value.endsWith("..."):
          raise newException(ValueError, token & " was cut short when the file was written.")
        bindings.add (token, value.multiReplace([("{", "{{"), ("}", "}}")]))
    line = line.multiReplace(bindings)
