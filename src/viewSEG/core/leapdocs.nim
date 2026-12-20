## The Leap seconds controls, shared by the window and the `leapOptions` state read.

import agentlevel, command, leapfile, optiondocs

type LeapOption* = enum
  ## The controls in draw order, with their stable row IDs.
  lpYear = "leap.year"
  lpMonth = "leap.month"
  lpPlus = "leap.plus"
  lpMinus = "leap.minus"
  lpApply = "leap.apply"
  lpRemove = "leap.remove"
  lpReload = "leap.reload"
  lpReset = "leap.reset"

const AddHelp* = "A leap second takes effect at 00:00:00 UTC on the first of a month, " &
  "after the last entry. +1 puts GPS one second further ahead of UTC; -1, one second less."
  ## The instruction beneath the date fields.

func row(option: LeapOption; label, explain: string; action: CommandKind;
    why = ""): OptionDoc =
  result = OptionDoc(id: $option, label: label, explain: explain, available: true,
    refused: writeRefused(action))
  if why.len > 0:
    result.available = false
    result.whyNot = why
    result.explain = why

func applyRow*(why: string): OptionDoc =
  ## Gives Apply's row: available when `why` is empty, else dimmed with `why` as its reason.
  row(lpApply, "Apply", "Add the leap second entered above.", ckAddLeap, why)

proc leapDocs*(path: string; addWhy = ""): array[LeapOption, OptionDoc] =
  ## Returns the controls for the leap-second file at `path`. An empty path
  ## means there is no settings folder. Pass the open window's draft refusal
  ## in `addWhy`, or an empty string when there is no refusal.
  result[lpYear] = row(lpYear, "Year", "The year the leap second takes effect (1972 to 2099).",
    ckAddLeap)
  result[lpMonth] = row(lpMonth, "Month", "The month the leap second takes effect (1 to 12).",
    ckAddLeap)
  result[lpPlus] = row(lpPlus, "+1", "Put GPS one second further ahead of UTC.", ckAddLeap)
  result[lpMinus] = row(lpMinus, "-1", "Put GPS one second less ahead of UTC.", ckAddLeap)
  result[lpApply] = applyRow(addWhy)
  result[lpRemove] = row(lpRemove, "Remove last",
    "Remove the last leap second added here. Shipped entries are kept.", ckRemoveLeap,
    removeLeapProblem())
  result[lpReload] = row(lpReload, "Reload",
    "Read the leap-second file again. Reload needs a settings folder.", ckReloadLeaps,
    if path.len == 0: NotSaved else: "")
  result[lpReset] = row(lpReset, "Reset", "Use the leap-second table shipped with the program.",
    ckResetLeaps)
