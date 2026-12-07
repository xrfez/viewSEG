## The question a store or generate from a window asks when the reference
## archive's index cannot be read or is damaged: the window's commands are
## kept until their jobs answer, and the last one refused so is asked about
## ("Overwrite index" or Cancel). `repairOf` is that choice for one command.
## Session only, not saved.

import std/tables
import ../command, ../jobs
from ../references import IndexRepair

type
  RefIndexAsk* = object
    ## A window's stores and generates in flight, and the last one whose
    ## archive index could not be read.
    sent: Table[int, Command] ## by job
    asked: Command
    reason: string
    serial: int ## bumps with each command refused so

proc sent*(a: var RefIndexAsk; job: JobId; cmd: Command) =
  ## A window's store or generate, submitted as job `job`.
  a.sent[int(job)] = cmd

proc answered*(a: var RefIndexAsk; job: JobId; broken: bool; reason: string) =
  ## A reference job's answer. When it is a command `sent` here refused for
  ## its index (`broken`), that command is asked about, with `reason`.
  var cmd: Command
  if a.sent.pop(int(job), cmd) and broken:
    a.asked = cmd
    a.reason = reason
    inc a.serial

func serial*(a: RefIndexAsk): int {.inline.} =
  ## Bumps with each command to ask about; 0 before the first.
  a.serial

func asked*(a: RefIndexAsk): lent Command {.inline.} =
  ## The last command refused for its archive index.
  a.asked

func reason*(a: RefIndexAsk): string {.inline.} =
  ## Why that index cannot be read.
  a.reason

func repairOf*(cmd: Command): IndexRepair =
  ## A broken archive index: an agent's store is refused as before; a window's asks,
  ## and overwrites when the user chose "Overwrite index".
  if cmd.origin != coWindow: irNone
  elif cmd.overwriteIndex: irOverwrite
  else: irAsk
