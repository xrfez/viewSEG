## Survey copies of a project: copying survey files in, writing `survey.bin`
## from the copies, clearing them, and sweeping leftover temporaries.
## `core/projectjobs` calls these. It passes on `clearSurveyWork`, `ownCopy`,
## `keepSurveyWork` and `updateSurveyWork`, and not `sweepTemporaries`.

import std/[options, os, sequtils, strutils, times]
import parseSEG
import ../app/[surveygrids, surveyrequest]
from ../filejobs import sniff
import ../filekinds
import ../filesystem
import ../identity
import ../inbox
import ../jobs
import ../join
import ../ofile
import ../project
import ../survey
import ../surveystore
import jobpost

proc stopAtCancel(ctx: JobContext; done, total: int64): bool =
  ## A progress callback for `fullHash`: a cancel stops the job.
  if not ctx.progress(done, total): raise newException(JobCancelledError, "cancelled")
  true

proc copyIn(ctx: JobContext; dir, source, name: string; tmps: var seq[(string, string)]):
    string =
  ## Copies `source` for the project's survey copies as `name`, in pieces,
  ## each one a place for a cancel (the temporary file is removed then); its
  ## path relative to the project folder. The copy is written beside its
  ## place, to a temporary file named for the job (no other job's is the
  ## same), noted in `tmps` (temporary, final): `commitCopies` puts it in
  ## place once the survey that reads it is written.
  result = SurveyCopies & "/" & name
  let dest = dir.partOf(result)
  let tmp = dest & "." & $int(ctx.id) & ".tmp"
  fs.createDir(dest.parentDir)
  tmps.add (tmp, dest)
  var (src, dst) = (File(nil), File(nil))
  if not fs.open(src, source, fmRead): raise newException(IOError, "cannot read " & source)
  try:
    if not fs.open(dst, tmp, fmWrite): raise newException(IOError, "cannot write " & tmp)
    try:
      var buf = newSeq[byte](1 shl 20)
      let total = try: fs.getFileSize(source) except OSError: 0'i64
      var done = 0'i64
      while true:
        let n = fs.readBuffer(src, source, addr buf[0], buf.len)
        if n <= 0: break
        if fs.writeBuffer(dst, tmp, addr buf[0], n) != n:
          raise newException(IOError, "the disk did not take " & tmp.extractFilename)
        done += n
        discard stopAtCancel(ctx, done, total)
      fs.flushChecked(dst, tmp)
    finally:
      fs.closeChecked(dst, tmp)
  finally:
    close(src)

proc commitCopies(tmps: seq[(string, string)]; job: JobId) =
  ## Puts the copies written to temporary files in place: each old copy is
  ## first set aside (a name made from the job), the new one moved in. When a
  ## move fails, rollback removes the new copies and restores the previous
  ## ones where possible. A refused rollback can leave mixed versions.
  ## The set-aside copies are removed after a successful replacement.
  var aside: seq[(string, string)] = @[] # (copy, where its old one is)
  var placed: seq[string] = @[]
  try:
    for (tmp, dest) in tmps:
      if fs.fileExists(dest):
        let old = dest & "." & $int(job) & ".old"
        fs.moveFile(dest, old)
        aside.add (dest, old)
      fs.moveFile(tmp, dest)
      placed.add dest
  except CatchableError:
    for dest in placed: discard fs.tryRemoveFile(dest)
    for (dest, old) in aside:
      try: fs.moveFile(old, dest)
      except CatchableError: discard # nothing more can be done: the old copy stays under its set-aside name
    raise
  for (_, old) in aside: discard fs.tryRemoveFile(old)

proc dropCopies(tmps: seq[(string, string)]) =
  ## Removes the temporary files of copies that were not put in place.
  for (tmp, _) in tmps: discard fs.tryRemoveFile(tmp)

func jobFileBase(stem: string): string =
  ## The name before the final dot and decimal job number. An empty result
  ## means the stem does not have the form written by a survey job.
  let dot = stem.rfind('.')
  let number = stem.substr(dot + 1)
  try:
    let id = parseInt(number)
    if id >= 0 and $id == number: result = stem.substr(0, dot - 1)
  except ValueError:
    discard

proc sweepSurveyFolder(folder, storeName: string; protected: openArray[string];
    problems: var seq[string]) =
  try:
    for _, path in fs.walkDir(folder):
      let (_, stem, ext) = path.splitFile
      let base = jobFileBase(stem)
      let plainCopy = base notin ["", ".", ".."] and base.find({'\\', ':'}) < 0
      let matches = if storeName.len > 0: ext == ".tmp" and base == storeName
                    else: ext in [".tmp", ".old"] and plainCopy
      if matches and protected.allIt(cmpPaths(path, it) != 0):
        try:
          let info = fs.getFileInfo(path, followSymlink = false)
          if info.kind == pcFile and not info.isSpecial and not fs.tryRemoveFile(path):
            problems.add "The leftover survey file " & path & " was not removed."
        except OSError as e:
          problems.add "The leftover survey file " & path & " could not be checked (" &
            e.msg.splitLines()[0] & ")."
  except OSError as e:
    problems.add "The leftover survey files in " & folder & " could not be listed (" &
      e.msg.splitLines()[0] & ")."

proc sweepTemporaries*(dir: string; recorded: openArray[SurveyCopy]; problems: var seq[string];
    inputs: seq[string]) =
  ## Called after taking the project lock at open, or while holding the survey
  ## job's exclusive folder. The published survey is left as it stands.
  let survey = dir.partOf(SurveyFolder)
  let copies = dir.partOf(SurveyCopies)
  var protected = inputs
  for c in recorded:
    protected.add normalizedPath(dir.partOf(c.copy))
    protected.add c.original.candidates(dir)
  try:
    if fs.getFileInfo(survey, followSymlink = false).kind == pcDir:
      sweepSurveyFolder(survey, SurveyStoreName.extractFilename, protected, problems)
      try:
        if fs.getFileInfo(copies, followSymlink = false).kind == pcDir:
          sweepSurveyFolder(copies, "", protected, problems)
      except OSError as e:
        problems.add "The leftover survey files folder " & copies &
          " could not be checked (" & e.msg.splitLines()[0] & ")."
  except OSError as e:
    problems.add "The leftover survey folder " & survey & " could not be checked (" &
      e.msg.splitLines()[0] & ")."

proc clearSurveyWork*(dir: string): JobWork {.jobMaker.} =
  ## The work of a job that removes the survey folder of the project in `dir`
  ## (its copies of the survey files, `survey.bin`, a copy's temporaries):
  ## Clear survey. The survey files the copies were made from are not touched.
  result = proc (ctx: JobContext) {.gcsafe.} =
    {.cast(gcsafe).}:
      discard fs.tryRemoveDir(dir.partOf(SurveyFolder)) # (`os.removeDir`: with what is in it)

type Resumed = tuple[path: string; outside: bool]

proc resolveResume(dir: string; f: ImportFile; existing: seq[SurveyCopy];
    roots: seq[string]): Resumed =
  ## The original of a file of an import that was cut short, if it is the
  ## file the import began with: at the path recorded (relative to the
  ## project, or absolute; never searched for beside the project or by its
  ## name), of the size and the first and last 64 KiB recorded, and inside
  ## the project folder or one of its data folders `roots` (resolved paths
  ## compared: a project handed over may name any path). A path inside the
  ## survey copies is accepted when it is one of the `existing` copies, of
  ## the size and ends recorded for it. "" when it is not; `outside` when a
  ## path recorded is elsewhere (never copied without a click).
  var places: seq[string] = @[]
  if f.original.path.len > 0:
    places.add normalizedPath(dir / f.original.path.replace('/', DirSep))
  if f.original.absolute.len > 0 and f.original.absolute notin places:
    places.add f.original.absolute
  let copies = realPath(dir.partOf(SurveyCopies))
  for path in places:
    var inside = false
    let real = realPath(path)
    for r in roots:
      if real.isInside(realPath(r)): inside = true
    if not inside:
      result.outside = true
      continue
    try:
      if fs.fileExists(path):
        var t: Time
        let id = quickIdentity(path, t)
        if real.isInside(copies):
          for c in existing:
            if normalizedPath(dir.partOf(c.copy)) == normalizedPath(path) and
                id.size == c.size and id.quick == c.quick: return (path, false)
        elif f.known and id.size == f.size and id.quick == f.quick: return (path, false)
    except IOError, OSError:
      discard

proc ownCopy*(dir, copy: string): tuple[path, why: string] =
  ## The path of `copy` (a name from a project's document) when it is a plain file name
  ## directly in the project's own survey/files folder and no folder on the way there is a
  ## symlink; else "" and why not. The entry itself may be a link: only the link goes.
  let name = copy.extractFilename
  if name.len == 0 or name in [".", ".."] or copy != SurveyCopies & "/" & name or
      name.find({'\\', ':', '\0'}) >= 0:
    return ("", "it is not a plain file name in " & SurveyCopies)
  for folder in [dir.partOf("survey"), dir.partOf(SurveyCopies)]:
    var kind = pcDir
    try: kind = fs.getFileInfo(folder, followSymlink = false).kind
    except OSError: return ("", folder & " cannot be looked at")
    if kind in {pcLinkToDir, pcLinkToFile}:
      return ("", folder & " is a link")
  (dir.partOf(copy), "")

proc sweepMade(dir: string; copies: openArray[SurveyCopy]; pending: seq[string]) =
  ## Removes what the O files the program makes leave in `survey/made`: a file no copy names as
  ## its original, and a temporary file of a write cut short. Only names that program gives
  ## them (`<name>.ops`, `<name>.ops.<job>.tmp`), only plain files (no links), only in that
  ## folder, and only when it and the survey folder are folders, not links (`folderProblem`).
  let survey = dir.partOf(SurveyFolder)
  let made = survey / "made"
  var named: seq[string] = @[]
  for path in pending: named.add path.extractFilename
  for c in copies:
    if c.original.path.startsWith("survey/made/"): named.add c.original.path.extractFilename
  try:
    if folderProblem([survey, made]).len == 0 and fs.dirExists(made):
      for kind, path in fs.walkDir(made):
        let name = path.extractFilename
        if kind == pcFile and name notin named and (name.endsWith(".ops") or
            (name.endsWith(".tmp") and ".ops." in name)): discard fs.tryRemoveFile(path)
  except OSError:
    discard

func generatedO(c: SurveyCopy): bool =
  c.original.path.startsWith(SurveyFolder & "/made/")

proc copyOf(dir: string; c: SurveyCopy; original: string): bool =
  ## Whether `c` is a copy of the file at `original`, as the project in `dir` records it.
  let p = placeOf(dir, original)
  (p.path.len > 0 and p.path == c.original.path) or
    (p.absolute.len > 0 and p.absolute == c.original.absolute)

proc surveyCopyKinds(ctx: JobContext; kind: JoinFileKind; input: SurveyFileSpec):
    set[SurveyContent] =
  # A head can hide a kind that occurs later. Use the same records the store keeps.
  # SEG P1 records are read as sources only; `writeStore` refuses a copy without one.
  if kind == jkP1: return {scSources}
  if kind != jkSps: return {}
  let path = input.path
  let domain = relationDomainOf(path)
  var kinds: set[SurveyContent]
  if fs.fileExists(path):
    var done = 0'i64
    eachSpsChunk(input, ctx, done, fs.getFileSize(path), proc (part: SpsFile) =
      for point in part.points:
        kinds.incl point.kind.spsContent
      for relation in part.relations:
        kinds.incl spsContent(relation.recordType, domain))
  result = if kinds == {}: contentsOf(spsByName(path), domain) else: kinds

proc acceptedKinds(ctx: JobContext; copy: SurveyCopy; input: SurveyFileSpec):
    set[SurveyContent] =
  if copy.onlyKinds == {}: ctx.surveyCopyKinds(copy.kind, input) else: copy.onlyKinds

proc keepSurveyWork*(dir: string; files: seq[JoinFile]; request: SurveyRequest;
    existing: seq[SurveyCopy]; existingReads: SurveyRequest; to: Poster; resume: seq[
        ImportFile] = @[]; dataFolders: seq[string] = @[];
    relationsOnly = false; mergeKinds = false; pendingO: seq[string] = @[];
    mapOnly = false; grids = none(SurveyGrids)): JobWork {.jobMaker.} =
  ## The work of a job that copies survey files `files` into the project in
  ## `dir` (a file already a copy of it is kept as it is), each kept as the kind its
  ## first bytes tell now (`files`' kinds are guesses, used for bytes that tell none), writes
  ## `survey.bin` from the copies (each read as its door described it: a file of
  ## `files` as `request` in the same place, a copy of `existing` as `existingReads`) and posts both (`pnKept`); the copies come
  ## in place after `survey.bin` is written. Cancellation before publication
  ## leaves the previous copies and store in place. With `mergeKinds`, an SPS,
  ## SEG P1 or CSV import keeps the omitted kinds, including when one file holds
  ## several kinds (a SEG P1 file supplies sources); a copy of a file imported again is
  ## replaced whatever kinds it keeps. Copies still supplying a kind keep their original bytes and
  ## contribute only the kinds that remain accepted. Importing X also replaces
  ## its O. Old copies are removed after the new ones are in place.
  ## Abandoned survey backups and temporaries are swept before copying.
  ## It first posts the identity of each original (`pnImporting`), which the
  ## project document keeps. With `resume` (one per file: an import that a
  ## previous run left incomplete, taken up again at the next open), each
  ## original is taken only if it is the file the import began with and lies
  ## in the project folder or one of `dataFolders`. `relationsOnly` marks a generated
  ## O copy so the database can refresh counts without replacing station rows.
  ## `pendingO` names generated files waiting to be copied by later work.
  ## `mapOnly` marks a copy whose result restores the map without updating the database.
  ## A copy error is posted in `pnKept` and fails the job.
  ## `grids` follows the copy result so a successful copy can publish the import's grid list.
  result = proc (ctx: JobContext) {.gcsafe.} =
    var news = ProjectNews(dir: dir, kind: pnKept, relationsOnly: relationsOnly,
      mapOnly: mapOnly, keptGrids: grids)
    var reads: seq[SurveyFileSpec] = @[] # how each of `news.copies` is read, in its place
    var tmps: seq[(string, string)] = @[]
    {.cast(gcsafe).}:
      try:
        var inputs: seq[string] = @[]
        for f in files: inputs.add normalizedPath(f.path)
        for f in resume: inputs.add f.original.candidates(dir)
        sweepTemporaries(dir, existing, news.problems, inputs)
        var taken: seq[string] = @[]
        let copies = dir.partOf(SurveyCopies)
        var paths: seq[string] = @[]
        for i, jf in files:
          if i < resume.len:
            let found = resolveResume(dir, resume[i], existing, @[dir] & dataFolders)
            if found.path.len == 0:
              if found.outside:
                raise newException(IOError, "the import of the survey was interrupted, and " &
                  resume[i].original.displayName & " is not in the project or its data " &
                  "folders, so it is not copied again by itself: import the survey again")
              raise newException(IOError, "the import of the survey was interrupted and its " &
                "files are not as they were (" & resume[i].original.displayName & "): import " &
                "the survey again")
            paths.add found.path
          else: paths.add jf.path
        # each file is kept as the kind its bytes tell now, whatever an earlier read of the
        # same path, its name or an older entry said
        var told: seq[JoinFileKind] = @[]
        for i, jf in files:
          told.add joinKindOf(sniff(paths[i]), jf.kind)
        var supplied: set[SurveyContent]
        var csvRoles: set[CsvRole]
        var partial = mergeKinds
        if partial:
          for i, jf in files:
            if jf.kind == jkCsv:
              csvRoles.incl jf.role
            else:
              let kinds = ctx.surveyCopyKinds(told[i], request.files[i].withPath(paths[i]))
              if kinds == {}:
                partial = false
                break
              supplied = supplied + kinds
        var sources: seq[string] = @[]
        if partial:
          let replaced = supplied + (if scXRecords in supplied: {scORecords} else: {})
          for j, c in existing:
            let path = dir.partOf(c.copy)
            # a file imported again replaces its older entry, whatever kinds that holds
            let again = path in paths or paths.anyIt(dir.copyOf(c, it))
            let replacedCsv = c.kind == jkCsv and c.role in csvRoles
            if not again and not replacedCsv:
              let kinds = ctx.acceptedKinds(c, existingReads.files[j].withPath(path))
              let remaining = kinds - replaced
              if kinds == {} or remaining != {}:
                var kept = c
                if remaining != kinds: kept.onlyKinds = remaining
                news.copies.add kept
                reads.add existingReads.files[j]
                sources.add ""
                taken.add c.copy.extractFilename
        for path in paths:
          if path.isInside(copies):
            for c in existing:
              if dir.partOf(c.copy) == path: taken.add c.copy.extractFilename
        if resume.len == 0: # the identities the document keeps, until the copy is whole
          var identities = ProjectNews(dir: dir, kind: pnImporting)
          for i, jf in files:
            var f = ImportFile(kind: told[i], role: jf.role, original: placeOf(dir, paths[i]))
            if not paths[i].isInside(copies):
              var t: Time
              let id = quickIdentity(paths[i], t)
              (f.known, f.size, f.modified, f.quick) = (true, id.size, t, id.quick)
            identities.identities.add f
          to.post(ctx.id, identities)
        for i, jf in files:
          let path = paths[i]
          ctx.setPhase "copying " & path.extractFilename & " into the project"
          if path.isInside(copies):
            var kept = false
            for c in existing:
              if dir.partOf(c.copy) == path:
                var copy = c
                copy.kind = told[i]
                if partial: copy.onlyKinds = {}
                news.copies.add copy
                reads.add request.files[i]
                sources.add ""
                taken.add c.copy.extractFilename
                kept = true
            if not kept: raise newException(IOError, path & " is not a survey file of it")
          else:
            var t: Time
            let id = quickIdentity(path, t)
            let name = copyName(path.extractFilename, taken)
            taken.add name
            let copy = ctx.copyIn(dir, path, name, tmps)
            sources.add tmps[^1][0]
            reads.add request.files[i]
            news.copies.add SurveyCopy(kind: told[i], role: jf.role, copy: copy,
              original: placeOf(dir, path), size: id.size, modified: t, quick: id.quick,
              full: fullHash(tmps[^1][0], proc (done, total: int64): bool =
              ctx.stopAtCancel(done, total)))
          if partial: news.stationCopies.add news.copies[^1].copy
          if not ctx.progress(i + 1, files.len + 1):
            raise newException(JobCancelledError, "cancelled")
        news.store = writeStore(dir, news.copies, reads, ctx, sources, commitJob = true)
        commitCopies(tmps, ctx.id)
        tmps.setLen 0
        for c in existing:
          var still = false
          for x in news.copies:
            if x.copy == c.copy: still = true
          if not still:
            let (old, why) = ownCopy(dir, c.copy)
            if old.len > 0: discard fs.tryRemoveFile(old)
            else: news.refused.add c.copy & " was not removed: " & why
        sweepMade(dir, news.copies, pendingO)
      except JobCancelledError:
        dropCopies(tmps)
        raise
      except CatchableError as e:
        dropCopies(tmps)
        let failure = e.msg.splitLines()[0]
        news.keptFailure = failure
        to.post(ctx.id, news)
        raise newException(ReportedJobError, failure)
    to.post(ctx.id, news)

proc updateSurveyWork*(dir: string; copies: seq[SurveyCopy]; request: SurveyRequest;
    originals: seq[OriginalLook]; to: Poster; pendingO: seq[string] = @[]): JobWork {.jobMaker.} =
  ## The work of a job that copies the originals that changed (`osChanged`
  ## in `originals`) for their copies in the project in `dir`, writes
  ## `survey.bin` again from them (each copy read as `request` in its place describes it) and only then puts them over the copies,
  ## and posts it (`pnKept`, `updated`). An update refused (an original written
  ## while it is copied) or cancelled before publication leaves the copies
  ## and store in place. A partially accepted copy is updated for its accepted
  ## kinds. A revised X drops its previous generated O. `pendingO`
  ## names generated files waiting to be copied by later work. The result
  ## identifies the replaced copies whose station tables Update can write.
  ## A copy error is posted in `pnKept` and fails the job.
  ## Abandoned survey backups and temporaries are swept before copying.
  result = proc (ctx: JobContext) {.gcsafe.} =
    var news = ProjectNews(dir: dir, kind: pnKept, updated: true, copies: copies)
    var reads = request.files
    var tmps: seq[(string, string)] = @[]
    {.cast(gcsafe).}:
      try:
        var inputs: seq[string] = @[]
        for original in originals: inputs.add original.path
        sweepTemporaries(dir, copies, news.problems, inputs)
        var sources = newSeq[string](copies.len)
        var revisedX = false
        for i, c in copies:
          if i < originals.len and originals[i].state == osChanged:
            let src = originals[i].path
            # The identity taken after the copy, and the same as before it: a
            # file written while it was copied is not recorded as a state the
            # copy is not (one more try, then it is refused).
            var t: Time
            var id: FileIdentity
            var same = false
            let mark = tmps.len
            for attempt in 1 .. 2:
              var before: Time
              let first = quickIdentity(src, before)
              ctx.setPhase "copying " & src.extractFilename & " into the project again" &
                (if attempt > 1: " (once more)" else: "")
              dropCopies(tmps[mark ..< tmps.len])
              tmps.setLen mark
              discard ctx.copyIn(dir, src, c.copy.extractFilename, tmps)
              id = quickIdentity(src, t)
              same = id.size == first.size and id.quick == first.quick and t == before
              if same: break
            if not same:
              raise newException(IOError, src.extractFilename & " changed while it was " &
                "copied; update again when it is not being written")
            news.copies[i].size = id.size
            news.copies[i].modified = t
            news.copies[i].quick = id.quick
            news.copies[i].full = fullHash(tmps[^1][0], proc (done, total: int64): bool =
              ctx.stopAtCancel(done, total))
            news.copies[i].original = placeOf(dir, src)
            news.copies[i].changedModified = Time()
            news.copies[i].forgetStatedCrs
            sources[i] = tmps[^1][0]
            news.stationCopies.add c.copy
            revisedX = revisedX or
              scXRecords in ctx.acceptedKinds(c, reads[i].withPath(dir.partOf(c.copy)))
        var oldO: seq[SurveyCopy] = @[]
        if revisedX:
          for i in countdown(copies.high, 0):
            if copies[i].generatedO:
              oldO.add copies[i]
              news.copies.delete(i)
              reads.delete(i)
              sources.delete(i)
        news.store = writeStore(dir, news.copies, reads, ctx, sources, commitJob = true)
        commitCopies(tmps, ctx.id)
        tmps.setLen 0
        for c in oldO:
          let (path, why) = ownCopy(dir, c.copy)
          if path.len > 0: discard fs.tryRemoveFile(path)
          else: news.refused.add c.copy & " was not removed: " & why
        sweepMade(dir, news.copies, pendingO)
      except JobCancelledError:
        dropCopies(tmps)
        raise
      except CatchableError as e:
        dropCopies(tmps)
        let failure = e.msg.splitLines()[0]
        news.keptFailure = failure
        to.post(ctx.id, news)
        raise newException(ReportedJobError, failure)
    to.post(ctx.id, news)
