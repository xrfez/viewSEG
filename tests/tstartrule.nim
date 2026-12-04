## The startup choices use the same precedence for arguments, drops and restarts.
## Seen to fail with the rule always picking the default: the explicit-project row failed.

import std/options
import viewSEG/core/command
import viewSEG/core/app/relaunch

proc main*() =
  const
    home = "/settings/default"
    target = "/projects/Requested"
    last = "/projects/Last"
    record = StartPath(path: "/data/shot.sgy")
    folder = StartPath(path: target, project: target)
    document = StartPath(path: target & "/project.nif", project: target)

  for (name, asked, by, paths, reopen, saved, recent, dir, origin, makeDefault, files,
      quiet) in [
      ("explicit project", some(target), coWindow, @[record], true, last, "",
        target, coWindow, false, @[record.path], false),
      ("project folder and file", none(string), coWindow, @[folder, record], true, last, "",
        target, coWindow, false, @[record.path], false),
      ("file and project document", none(string), coWindow, @[record, document], true, last, "",
        target, coWindow, false, @[record.path], false),
      ("explicit project takes precedence", some(last), coWindow, @[folder, record], true,
        target, "", last, coWindow, false, @[record.path], false),
      ("agent restart", some(target), coAgent, @[], true, last, "",
        target, coAgent, false, @[], false),
      ("Close restart", some(""), coWindow, @[], true, last, "",
        home, coWindow, true, @[], false),
      ("explicit default path", some(home), coWindow, @[record], true, last, "",
        home, coWindow, true, @[record.path], false),
      ("files with reopen last", none(string), coWindow, @[record], true, last, "",
        last, coWindow, false, @[record.path], false),
      ("plain reopen last", none(string), coWindow, @[], true, last, "/recent",
        last, coWindow, false, @[], false),
      ("reopen disabled", none(string), coWindow, @[record], false, last, "/recent",
        home, coWindow, true, @[record.path], false),
      ("no saved project", none(string), coWindow, @[], true, "", "",
        home, coWindow, true, @[], false),
      ("list recent folder", none(string), coWindow, @[], false, last, "/recent",
        home, coWindow, true, @["/recent"], true)]:
    let request = StartRequest(project: asked, by: by, reopenLast: reopen,
      lastProject: saved, defaultProject: home, recentFolder: recent)
    doAssert chooseStartProject(request, paths) == StartChoice(dir: dir,
      by: origin, makeDefault: makeDefault, files: files, quiet: quiet), name

when isMainModule:
  main()
