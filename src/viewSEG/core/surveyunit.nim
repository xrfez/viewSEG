## The unit of survey coordinates, as plain data: the labels the headers give and the user
## confirms, with the words a project file writes for them. **Pure.** Units are labels:
## nothing is converted.

import std/[math, strutils]

type
  SurveyUnit* = enum
    ## The unit of coordinates, as the headers give it or the user confirms it.
    suNotGiven = "not given"
    suMetres = "metres"
    suFeet = "feet"
    suUsFeet = "US survey feet"
    suDegrees = "degrees"
    suArcSeconds = "arc seconds"
    suDms = "degrees, minutes and seconds"

const SurveyUnitWords*: array[SurveyUnit, string] = ["notGiven", "metres", "feet", "usFeet",
  "degrees", "arcSeconds", "dms"] ## the words a project file keeps for each unit

func unitWord*(u: SurveyUnit): string =
  ## The word a project file writes for `u` ("usFeet").
  SurveyUnitWords[u]

func unitOfWord*(word: string): SurveyUnit =
  ## The unit a project file's word names; `suNotGiven` for a word that is none.
  result = suNotGiven
  for u in SurveyUnit:
    if SurveyUnitWords[u] == word: result = u

func abbreviation*(u: SurveyUnit): string =
  ## How the status bar and the map write the unit: "m", "ft", "ftUS"; ""
  ## when not given.
  const words: array[SurveyUnit, string] = ["", "m", "ft", "ftUS", "°", "″", "DMS"]
  words[u]

func metresPerUnit*(u: SurveyUnit): float64 =
  ## How many metres one unit of `u` is, exactly (1 ft = 0.3048 m; 1 ftUS =
  ## 1200/3937 m); NaN for a unit that is not a length, or not given.
  case u
  of suMetres: 1.0
  of suFeet: 0.3048
  of suUsFeet: 1200 / 3937
  else: NaN

func unitNamed*(name: string): SurveyUnit =
  ## The unit a name says, as files and CRS texts write it: any case, its
  ## dots and apostrophes left out ("U.S." is "US"), other punctuation and
  ## brackets as blanks, so that "U.S. Survey Foot", "Feet (US Survey)",
  ## "US Survey Feet (ftUS)", "Meters (m)", "Intl feet" and "foot_us" read
  ## as they say. Its words are a metre (m, metre, meter, mtr, plurals), a
  ## foot (ft, foot, feet), US or survey, international (intl), a degree,
  ## and blank words such as "grid units"; a foot with US or survey is the
  ## US survey foot, without it the international foot. "Arc seconds",
  ## "seconds of arc" and "arcsec" are arc seconds. A name with any other
  ## word ("Clarke's foot", "Indian foot", "kilometre", "grads", "seconds"
  ## without "arc") or with words that disagree names no unit known.
  var text = ""
  for c in name.toLowerAscii:
    if c in {'.', '\''}: discard
    elif c in {'a' .. 'z', '0' .. '9'}: text.add c
    else: text.add ' '
  var metre, foot, us, intl, degree, arc, second, other = false
  for w in text.splitWhitespace:
    case w
    of "m", "meter", "meters", "metre", "metres", "mtr", "mtrs": metre = true
    of "ft", "foot", "feet": foot = true
    of "ftus", "usft": (foot, us) = (true, true)
    of "us", "usa", "survey", "american": us = true
    of "international", "intl", "intnl", "int", "iso": intl = true
    of "deg", "degs", "degree", "degrees": degree = true
    of "arc": arc = true
    of "sec", "secs", "second", "seconds": second = true
    of "arcsec", "arcsecs", "arcsecond", "arcseconds": (arc, second) = (true, true)
    of "grid", "unit", "units", "linear", "length", "in", "of", "the": discard
    else: other = true
  if other or metre and (foot or degree) or foot and degree or us and intl or
      arc != second or arc and (metre or foot or degree or us or intl): suNotGiven
  elif foot: (if us: suUsFeet else: suFeet)
  elif metre and not (us or intl): suMetres
  elif degree and not (us or intl): suDegrees
  elif arc: suArcSeconds
  else: suNotGiven
