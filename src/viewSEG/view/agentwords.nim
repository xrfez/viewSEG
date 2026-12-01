## Words for agent control's level: the Settings section, the line when a run
## started at another level than the saved one, and the status line's chip.

import ../core/agentlevels

const
  AgentSection* = "Agent"
    ## the Settings section's heading
  AgentIntro* = "What an agent may do through agent control. Each level includes the ones " &
    "above it."
  StillRefused* = "Writing a file outside the project is asked at write and not done until " &
    "allowed. A shot log, the survey and the stored references are kept by an open project " &
    "and follow the level; with no project they are writes, asked at write. Changing what " &
    "the project already keeps follows the level."
    ## said in Settings > Agent
  ChipTip* = "The level agent control runs at. Click to change it in Settings."

func levelLabel*(level: AgentLevel): string =
  ## The radio button's text for `level`.
  case level
  of alLook: "Look"
  of alChange: "Change"
  of alKeep: "Keep"
  of alWrite: "Write"

func levelLine*(level: AgentLevel): string =
  ## One plain line: what an agent may do at `level`.
  case level
  of alLook: "Read what is shown; change nothing."
  of alChange: "Change what is shown, for this session; nothing is kept."
  of alKeep: "Also change what the project and the settings keep. (the default)"
  of alWrite: "Also write files; each write asks you first."

func startedAtLine*(live, saved: AgentLevel): string =
  ## Said when this run's level (from the start flag) is not the saved one;
  ## empty when they are the same.
  if live == saved: ""
  else:
    "This run was started at " & agentLevelWord(live) & "; the saved level is " &
      agentLevelWord(saved) & ". The buttons above change both."

func levelChip*(level: AgentLevel; asks = 0): string =
  ## The status line's chip: "Agent: keep"; with writes waiting for an answer,
  ## "Agent: write - 1 ask".
  result = "Agent: " & agentLevelWord(level)
  if asks > 0: result.add " - " & $asks & (if asks == 1: " ask" else: " asks")

const
  AskOnceLabel* = "Allow once"
  AskRunLabel* = "Allow for this run"
  AskRefuseLabel* = "Refuse"
  AskRunTip* = "Allow this kind of write, into this folder, up to this size, until the " &
    "level or the project changes or the program closes. A larger write asks again."
    ## the tooltip of "Allow for this run"

func askSentence*(kind, folder, estimate: string): string =
  ## What an agent wants to write, as the Messages window's banner says it:
  ## the kind, about how big, and into which folder.
  result = "An agent wants to write: \"" & kind & "\""
  if estimate.len > 0 and estimate != "unknown": result.add ", " & estimate
  else: result.add ", of a size not known yet"
  if folder.len > 0: result.add ", into " & folder
  result.add "."

func askNoRunReason*(folder, estimate: string): string =
  ## Why "Allow for this run" is not on offer, when the ask says: the folder or the size is not
  ## known. "" when the ask does not say.
  if folder.len == 0: "No folder is known for this write, so it can only be allowed once."
  elif estimate.len == 0 or estimate == "unknown":
    "Its size is not known yet, so it can only be allowed once."
  else: ""
