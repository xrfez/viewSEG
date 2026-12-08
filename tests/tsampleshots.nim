## The sample shot log is the log of the sample gathers: imported into a project, it gives
## every record of `samples/land/shots.sgd` and `shots.sgy` its shot, and the job counts'
## preview of each file counts the traces of those six shots.
## Seen to fail with a `shotlog.csv` of other times (no record matched a shot).

import std/[assertions, options, os]
import parseSEG
import viewSEG/core/[filejobs, jobs, qualityjobs, shotfollow, shotfollowtarget, state]
import utils/[fixtures, waiting]

const
  Land = currentSourcePath().parentDir.parentDir / "samples" / "land"
  Gathers = ["shots.sgd", "shots.sgy"]

template settle(st: var AppState; cond: untyped) =
  doAssert waitUntil((discard st.drainInbox(); st.persist(); cond)), "timed out"

proc main*() =
  withFixtures fx:
    let data = fx.dir / "data"
    createDir(data)
    var paths: seq[string] = @[]
    for name in Gathers:
      copyFile(Land / name, data / name)
      paths.add data / name

    # each record's first trace, read before the app marks this thread as the UI thread
    var firsts: seq[tuple[path: string; record: int; query: ShotQuery; keys: TraceKeys]] = @[]
    for path in paths:
      let s = openSession(path)
      var record = 0
      for i in 0 ..< s.file.index.keys.len:
        let k = s.file.index.keys[i]
        if int(k.record) != record:
          record = int(k.record)
          firsts.add (path, record, queryOfTrace(s.file, i, k), k)
      doAssert record == 6, path & ": " & $record & " records"

    var st = initAppState()
    st.rememberFilesIn(fx.dir / "cfg")
    st.keepDefaultProjectIn(fx.dir / "cfg")
    st.openDefaultProject()
    st.settle(st.inProject and st.jobs.active.len == 0)
    st.apply Command(kind: ckNewProject, projectPath: fx.dir / "job", dataFolders: @[data])
    st.settle(st.project.dir == fx.dir / "job" and st.jobs.active.len == 0 and
      st.recordsStatus.state == ssReady)
    st.apply Command(kind: ckLoadSurvey,
      paths: @[Land / "land.s", Land / "land.r", Land / "land.x"])
    st.settle(st.jobs.active.len == 0 and st.survey.layers.len >= 3)
    st.apply Command(kind: ckImportShotLog, logPath: Land / "shotlog.csv")
    st.settle(st.shotTableListed and st.jobs.active.len == 0 and st.shotTableView != nil)

    block every_record_matches_its_shot:
      let index = buildShotIndex(st.shotTableView.view)
      for (path, record, query, k) in firsts:
        let m = index.match(query)
        doAssert m.rule != mrNone, path & ": record " & $record & " matches no shot"
        let shot = st.shotTableView.view.rows[m.row]
        doAssert shot.fileNumber == some(int64(record)) and shot.sourceLine == k.srcLine and
          shot.shotPoint == k.srcPoint and shot.x == k.srcX and shot.y == k.srcY,
          path & ": record " & $record & " matched " & $shot

    block the_preview_counts_six_shots:
      # a finished preview keeps the trace subtotal only: 96 receivers for each shot
      for path in paths:
        let (inputs, key) = st.appJobCountInputs
        let sink = st.requestJobCountPreview(jcQuality, inputs, key, @[path],
          title = "Trace quality", auto = true)
        st.settle(st.jobCounts.previewStatus(jcQuality) == psReady and st.jobs.active.len == 0)
        doAssert sink.result.ok, sink.result.reason
        doAssert sink.result.jobCounted and sink.result.jobCountsWhy.len == 0,
          sink.result.jobCountsWhy
        doAssert sink.result.jobCounts.traces == 6 * 96,
          path & ": traces counted: " & $sink.result.jobCounts.traces
    discard st.shutdown()

when isMainModule:
  main()
