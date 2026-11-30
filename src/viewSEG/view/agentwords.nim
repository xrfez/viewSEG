## Words for agent control's level: the Settings section, the line when a run
## started at another level than the saved one, and the status line's chip.

import ../core/agentlevels

const
  AgentSection* = "Agent"
    ## the Settings section's heading
  AgentIntro* = "What an agent may do through agent control. Each level includes the ones " &
    "above it."
  StillRefused* = "Writing a file outside the project, and bringing one in from outside " &
    "(importing a shot log, updating the survey), are still refused at every level; the " &
    "asking step is not built yet. Changing what the project already keeps follows the level."
    ## true until the step that asks before each write exists; drop the first sentence there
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

func levelChip*(level: AgentLevel): string =
  ## The status line's chip: "Agent: keep".
  "Agent: " & agentLevelWord(level)
