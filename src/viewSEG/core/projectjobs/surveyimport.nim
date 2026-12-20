## Parses the originals, publishes the survey in one transaction and restores
## the committed survey using the same reader as project reopen.

import std/[json, jsonutils, options, os, sequtils, strutils, tables, times]
import parseSEG
import ../[coords, filesystem, inbox, jobs, jobsurvey, join, ofile, project, session, surveycrs, surveyjobs]
from ../filekinds import fkSpsReceiverRelation, fkUnknown
import ../app/surveyrequest
import ../records/[jobqueries, storeprotocol, storethread, surveyparts]
from ../records/queries import nsOf
from ../reads/helpers import plural
import jobpost, surveyrestore

func geometry(opts: JoinOptions): SurveyGeometry =
  result = initSurveyGeometry()
  result.trailingDigits = opts.trailingDigits
  result.multiComponent = opts.multiComponent
  for line in opts.lineNames: result.mapLine(line.name, line.line)

proc sentence(report: SurveyCommitReport; unread: int): string =
  result = "Survey imported with " & plural(report.added, "point record") & " added, " &
    $report.updated & " updated, " & $report.retained & " kept from earlier imports, " &
    unreadLines(unread) & " and " & plural(report.repeated, "repeated record")
  if report.omitted > 0:
    result.add " (the imported originals no longer name " & plural(report.omitted, "station") & ")"
  if report.conflicts > 0:
    result.add " (" & $report.conflicts & " with conflicting positions)"
  if report.removed.len > 0: result.add ", dropping " & report.removed.join(", ")
  if report.examples.len > 0: result.add " (" & report.examples.join(" and ") & ")"
  result.add "."

proc listedRequest(doc: ProjectDoc; dir: string): SurveyRequest =
  # Resolve all originals before staging anything. A same-named neighbour is not an original.
  var files: seq[SurveyFileSpec] = @[]
  var missing: seq[string] = @[]
  for entry in doc.surveyOriginals:
    let paths = entry.original.originalPaths(dir)
    var found = ""
    for path in paths:
      var file: File
      if fs.isRegularFile(path) and fs.open(file, path):
        close(file)
        found = path
        break
    if found.len == 0:
      missing.add paths.join(" or ")
    else:
      files.add initSurveyFileSpec(found, fkUnknown, entry.choices, entry.onlyKinds,
        source = entry.crs)
  if missing.len > 0:
    raise newException(IOError, "Nothing imported. Cannot open these originals:\n" &
      missing.join("\n"))
  result = initSurveyRequest(files)

proc importSurveyWork*(access: RecordsAccess; dir: string; doc: ProjectDoc;
    selection: SurveyRequest; opts: JoinOptions; units: JoinUnits; fileUnit: SurveyUnit;
    session: SessionId; old: ptr SurveyGeometry; target: FilePlace;
    places: Table[string, FilePlace]; to: Poster;
    again = false): JobWork {.jobMaker.} =
  ## With `again`, merge the document's originals only if all can be opened, each for the
  ## kinds it kept (`onlyKinds`; all when none are named).
  ## Checks every original's format on a worker before reading or staging records. Merges or
  ## overwrites in one transaction and rebuilds the layers from the committed survey.
  ## Overwrite requires a staged record per selected kind each file contains and at least
  ## one station across the files. A refusal drops all staged parts.
  ## If the rebuild fails, reports that the survey was saved and the previous map stays
  ## visible until reopen, and still posts the
  ## import's options, units and held files (`committed`) for the document. A completed
  ## overwrite reports when its parsed files supplied neither X nor O records.
  result = proc(ctx: JobContext) {.gcsafe.} =
    var news = ProjectNews(dir: dir, kind: pnSurvey)
    var incoming: seq[int64] = @[]
    var published = false
    {.cast(gcsafe).}:
      try:
        let request = if again: listedRequest(doc, dir) else: selection
        for input in request.files: precheckImportFile(input)
        let overwrite = request.mode == simOverwrite
        var commit = SurveyCommit(lineNames: opts.lineNaming, trailingDigits: opts.trailingDigits,
          overwrite: overwrite, replace: (if overwrite: {spX, spO} else: {}))
        var geos: array[RelationDomain, SurveyGeometry]
        for domain in RelationDomain: geos[domain] = geometry(opts)
        var names: array[RelationDomain, string]
        var xFile = IncomingSurvey()
        var unread = 0
        let held = access.surveyAnswer(Request(kind: rqHeldSurveyFiles)).surveyFiles
        for input in request.files:
          ctx.checkCancelled()
          let path = input.path
          let name = path.extractFilename
          var id = 0'i64
          var partNumber = 0
          proc stage(part: sink SurveyPart; relations: openArray[SpsRelation]) =
            if id == 0:
              id = access.surveyAnswer(beginSurveyFileRequest(access.store,
                SurveyFileDraft(name: name, path: path))).surveyFile
              incoming.add id
            case part.kind
            of spX, spO:
              let domain = if part.kind == spX: rdSource else: rdReceiver
              if names[domain].len > 0 and names[domain] != path:
                if domain == rdSource:
                  raise newException(IOError, relationConflict(names[domain], path))
                geos[domain] = geometry(opts)
              names[domain] = path
              geos[domain].addSps(SpsFile(name: name, relations: @relations), domain)
              commit.replace.incl part.kind
            of spP1Info: discard
            discard access.surveyAnswer(stageSurveyPartRequest(access.store, id, partNumber, part))
            inc partNumber
          var parsed = readImportFile(input, ctx, to, stage, overwrite)
          var fp = places.getOrDefault(path, target)
          fp.source = input.source
          fp.name = name
          let p1 = parsed.draft.format == sfP1
          let kind = if p1: jkP1 else: jkSps
          if 'R' in parsed.draft.contents or 'S' in parsed.draft.contents:
            let head = if p1: parsed.draft.head else: headerText(parsed.draft.headers)
            let whole = not p1 or head.len == parsed.draft.size.get
            try:
              discard newPlacing(headPlace(fp, kind, head, whole, parsed.draft.revision == "angles"))
            except CoordError as e:
              if refusedForCrs(e.msg, name):
                news.missingDatum.add path
              else:
                news.refusedCrsPaths = request.files.mapIt(it.path)
                raise
          parsed.draft.crs = $toJson(fp.source)
          parsed.draft.choices = surveyReading(parsed.toldKind, kind.choicesFor(input.choices))
          if id == 0:
            id = access.surveyAnswer(beginSurveyFileRequest(access.store,
              SurveyFileDraft(name: name, path: path))).surveyFile
            incoming.add id
          if 'X' in parsed.draft.contents:
            xFile = IncomingSurvey(id: id, draft: parsed.draft)
          unread += parsed.unread
          commit.files.add IncomingSurvey(id: id, draft: move parsed.draft,
              points: move parsed.points)
        if overwrite and not commit.files.anyIt(it.points.anyIt(it.len > 0)):
          raise newException(IOError, "Overwrite found no usable point (" &
            unreadLines(unread) & "). Nothing imported.")
        if news.missingDatum.len > 0:
          raise newException(CoordError, noDatumWords(news.missingDatum.mapIt(it.extractFilename),
            joined = session != NoSession))
        if spX in commit.replace: commit.replace.incl spO
        for file in held:
          var needed: set[SurveyPartKind] = {}
          for domain in RelationDomain:
            let kind = if domain == rdSource: spX else: spO
            let letter = if domain == rdSource: 'X' else: 'O'
            if kind notin commit.replace and letter in file.draft.contents: needed.incl kind
          if needed.card > 0:
            for part in access.heldParts(file.id, ctx):
              if part.kind in needed:
                let domain = if part.kind == spX: rdSource else: rdReceiver
                var cursor = initBlockCursor(part.data)
                let records = cursor.readRelations(uint32(part.records))
                geos[domain].addSps(SpsFile(name: file.draft.name, relations: records), domain)
        if xFile.id != 0 and geos[rdReceiver].relationCount(rdReceiver) == 0:
          let revision = parseEnum[SpsRevision](xFile.draft.revision)
          let head = SpsFile(name: xFile.draft.name, revision: revision,
            headers: xFile.draft.headers)
          let made = deriveOFile(geos[rdSource], head).file
          if made.relations.len > 0:
            let name = xFile.draft.name.splitFile.name & ".ops"
            let draft = SurveyFileDraft(name: name, path: dir / "survey" / "made" / name,
              contents: "O", madeFrom: $xFile.id, importedAt: nsOf(getTime()),
              revision: $revision, headers: made.headers, domain: some(rdReceiver),
              choices: surveyReading(fkSpsReceiverRelation, SpsChoices()))
            let id = access.surveyAnswer(beginSurveyFileRequest(access.store,
              SurveyFileDraft(name: draft.name, path: draft.path))).surveyFile
            incoming.add id
            var n = 0
            for start in countup(0, made.relations.high, PartRecords):
              let stop = min(start + PartRecords, made.relations.len)
              let part = packRelations(made.relations.toOpenArray(start, stop - 1), rdReceiver)
              discard access.surveyAnswer(stageSurveyPartRequest(access.store, id, n, part))
              inc n
            geos[rdReceiver].addSps(made, rdReceiver)
            commit.files.add IncomingSurvey(id: id, draft: draft)
        let totals = templateOf(addr geos[rdSource], ctx)
        let hasO = geos[rdReceiver].relationCount(rdReceiver) > 0
        let receivers = if hasO: surveyReceiverCounts(geos[rdReceiver], ctx) else: @[]
        var changes = RelationChange()
        if not old.isNil:
          changes.x = relationChangeOf(old, addr geos[rdSource], ctx).x
          changes.o = relationChangeOf(old, addr geos[rdReceiver], ctx).o
        ctx.checkCancelled()
        ctx.setPhase "Storing the survey"
        let report = access.surveyAnswer(jobRequest(access.store, JobPayload(op: joCommitSurvey,
          surveyCommit: commit, receivers: receivers, totals: totals.totals,
          hasTemplate: totals.hasTemplate, hasReceiverTemplate: hasO, relations: changes,
          keepSources: commit.replace == {}))).surveyReport
        published = true
        reset(geos)
        var settings = doc
        settings.options = opts
        settings.units = units
        proc refusePlacement(path: string; error: ref CoordError) = raise error
        news = readHeldSurvey(access, dir, settings, target, true, ctx, refusePlacement,
          detailed = session != NoSession)
        news.importSentence = sentence(report, unread)
        if overwrite and names[rdSource].len == 0 and names[rdReceiver].len == 0:
          news.importSentence.add " Without incoming relations, the project now holds no relations."
        news.importWarning = report.conflicts > 0
        news.importOptions = opts
        news.importUnits = units.resolved(news.survey, fileUnit)
        news.importSession = session
        news.committed = true
      except JobCancelledError: raise
      except CatchableError as e:
        news.surveyFailure = e.msg
        if published:
          news.importSentence = "The survey was saved, and a map rebuild failure (" &
            e.msg.splitLines.join(" ") &
            ") keeps the previous map visible until you reopen the project."
          # The records are committed: the document takes the import's options, units and
          # held files, so a reopen rebuilds them as imported.
          try:
            let listing = access.heldListing(dir)
            news.heldFiles = listing.files
            news.heldCounts = listing.counts
            news.importOptions = opts
            news.importUnits = units.resolved(listing.heads, fileUnit)
            news.committed = true
          except CatchableError as listed:
            news.importSentence.add " The project's list of survey files could not be read: " &
              listed.msg & "."
      finally:
        if not published:
          for id in incoming:
            discard access.link.ask(Request(store: access.store, kind: rqDropSurveyDraft,
              surveyFile: id), -1)
    let error = news.surveyFailure
    to.postResult(ctx, move news, error)
