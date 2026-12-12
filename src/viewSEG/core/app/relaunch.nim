## A project change as a quit and a new start of the program. With it on,
## Project > Open, New and Close, asked while a project is open, do not change
## the project inside the program: the state records one request, the project
## the new copy opens, and the frontend quits as it always does and starts the
## program again in that project. A quit the user asked for no later than that
## wins: the program ends and does not start again. New first makes the project, on the job that
## makes one, without opening it here; the request follows once it is made. A
## state without the frontend (a test) changes the project inside the program
## unless it turns this on. The decision, the request, the make job it waits for
## and the command line the new copy is given live in `lifecycle`; the names are
## passed on here.

import lifecycle

export CloseProjectHelp, ProjectOption, ProjectByAgentOption, FullscreenOption, StartRequest,
  StartPath, StartChoice, Relaunch, CarriedOn, chooseStartProject, on, turn, wanted, dir, by,
  startsAgainWords, notStartedWords, request, makeFor, replyBeforeOpen, inspected, checkedOpen,
  finishOpenReply, tookMade, made, relaunchArgs
