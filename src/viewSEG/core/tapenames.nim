## Names for files read from tape sections.

import std/[options, os, strutils]
import parseSEG

func numberedName*(name: string; ordinal: Positive): string =
  ## Adds an ordinal before the extension when it is greater than one.
  if ordinal == 1:
    result = name
  else:
    let (_, stem, ext) = splitFile(name)
    result = stem & "_" & $ordinal & ext

func tapeName*(content: SectionContent; section: Positive; segyFile: Positive): string =
  ## Uses the first shot number for SEG-D and the section number for SEG-Y and raw data.
  let stem = "tapefile_" & align($section, 4, '0')
  case content.kind
  of sckLabel: result = "label.txt"
  of sckSegd:
    if content.firstShot.isSome:
      result = "ffid_" & $content.firstShot.get & ".sgd"
    else:
      result = stem & ".sgd"
  of sckSegy: result = numberedName(stem & ".sgy", segyFile)
  else: result = stem & ".bin"

func incompleteName*(name: string): string =
  ## Marks a saved prefix of a damaged file before its extension.
  let (dir, stem, ext) = splitFile(name)
  result = dir / (stem & "_incomplete" & ext)
