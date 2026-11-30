## The four levels agent control may run at.
##
## A leaf, so the settings and the state can hold a level without importing
## `agentlevel` (which imports the state). The words in the settings file and
## on the command line are `look`, `change`, `keep` and `write`.

import std/options

type
  AgentLevel* = enum
    ## What agent control may do. Each level includes every need below it.
    alLook   ## a look
    alChange ## also a change of what is shown
    alKeep   ## also a change of what a save keeps
    alWrite  ## also a write of a user-visible file

const
  AgentLevelNames*: array[AgentLevel, string] = [
    alLook: "look", alChange: "change", alKeep: "keep", alWrite: "write"]
    ## the word written for each level
  AgentLevelWords* = AgentLevelNames[alLook] & ", " & AgentLevelNames[alChange] & ", " &
    AgentLevelNames[alKeep] & " or " & AgentLevelNames[alWrite]
    ## the four words, for a refusal

func agentLevelWord*(level: AgentLevel): string =
  ## The word for `level`: `look`, `change`, `keep` or `write`.
  AgentLevelNames[level]

func parseAgentLevel*(word: string): Option[AgentLevel] =
  ## The level `word` names; `none` when it names none of them.
  for level in AgentLevel:
    if word == AgentLevelNames[level]: return some(level)

type
  KeepNeed* = enum
    ## What copying a value into a save would be. A change is never copied
    ## for an agent. A keep needs keep. A write needs write.
    knChange
    knKeep
    knWrite

const AskingNotBuilt* =
  "writes a file, which an agent may not do yet: the asking step is not built"
  ## said until the step that asks before a write exists

func admitsKept*(level: AgentLevel; need: KeepNeed): bool =
  ## Whether an agent at `level` may copy a value of `need` into what a save
  ## writes. A window is not asked: the level does not constrain it.
  case need
  of knChange: false
  of knKeep: level >= alKeep
  of knWrite: level >= alWrite
