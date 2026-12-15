## A quit may have to wait for an answer while work is still writing.
## Only an accepted quit puts a reason in the session log.

from sdl3_nim import SDL_PumpEvents
from ../../core/state import AppState, report, sevInfo, flushLog

type
  QuitWhy* = enum ## What asked the program to quit.
    qwSystem = "by the system"
    qwWindow = "by the main window"
    qwTray = "from the tray"
    qwMenu = "from File > Quit"
    qwProject = "for a project change"
    qwAgent = "by an agent"

  QuitFlow* = object ## The current question and whether the quit has been recorded.
    why: QuitWhy
    asking, noted: bool

func asking*(q: QuitFlow): bool {.inline.} =
  ## Whether the user still has to answer the quit question.
  q.asking

func reason*(q: QuitFlow): QuitWhy {.inline.} =
  ## The reason to record if the user confirms the quit.
  q.why

proc ask*(q: var QuitFlow; why: QuitWhy) =
  ## Remembers the request while the question is on screen.
  q.why = why
  q.asking = true

proc dismiss*(q: var QuitFlow) {.inline.} =
  ## Clears the question after either answer.
  q.asking = false

proc finish*(q: var QuitFlow; core: var AppState; why: QuitWhy) =
  ## Logs the first accepted quit, pumping events while the writer has time to flush.
  if q.noted: return
  q.noted = true
  core.report(sevInfo, "", "Quit asked " & $why)
  core.flushLog(proc () = SDL_PumpEvents())
