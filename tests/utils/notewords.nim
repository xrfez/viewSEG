## What a plot window's note is checked for: its sentences, and that none of them is
## said again by the plot's Explain.

import std/[assertions, strutils]

func sentences*(note: string): seq[string] =
  ## The sentences of `note`: each line, cut where a full stop ends a sentence
  ## ("±250.0 ms" is not cut), without the stop.
  result = @[]
  for line in note.splitLines:
    for part in line.split(". "):
      let sentence = part.strip(chars = {' ', '.'})
      if sentence.len > 0: result.add sentence

proc checkNotInExplain*(note: string; explains: openArray[string]; label: string) =
  ## Fails when a sentence of `note` is part of one of `explains` (each pane's Explain).
  for sentence in note.sentences:
    for pane, text in explains:
      doAssert sentence notin text, label & ": the note's \"" & sentence &
        "\" is in the Explain of pane " & $pane
