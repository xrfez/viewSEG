## Which running work a project change or a quit asks about, and the question that
## is waiting for the user's answer.
##
## The work asked about is work the user ordered that writes: its job says so
## (`JobSpec.userWrite`). The program's own reading and scanning is never asked
## about. Stopping it and going on cancels it as any project change or quit does;
## survey work is waited for. The decision lives in `lifecycle`; the names are
## passed on here.

import lifecycle

export LeaveRule, LeaveAsk, writingWork, refusalWords, turn, refused, consider, asking, answer
