## Retains the dialog's choices while keeping hidden options out of an open request.

import ../openchoice

type
  ReopenField* = enum ## A format-specific option that the dialog can hide.
    rfTwos, rfDemux

  ReopenChoice* = object
    ## A file's requested choices and which ones are hidden for this open.
    choice: OpenChoice
    hidden: set[ReopenField]

func initReopenChoice*(choice: OpenChoice; hidden: set[ReopenField] = {}): ReopenChoice =
  ## Keeps `choice` for the dialog and suppresses `hidden` in the options passed to the reader.
  ReopenChoice(choice: choice, hidden: hidden)

func remembered*(reopen: ReopenChoice): OpenChoice {.inline.} =
  ## Returns the full choice, including values the dialog can show again when applicable.
  reopen.choice

func applied*(reopen: ReopenChoice): OpenChoice =
  ## Returns the choice to use for opening the file.
  result = reopen.choice
  if rfTwos in reopen.hidden: result.twosComplement = false
  if rfDemux in reopen.hidden: result.demuxDir = ""
