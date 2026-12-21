## Details beside each file in Import survey.
import std/strutils
from parseSEG/survey/sps import spsAuto
from ../core/join import SurveyHead
import ../core/filekinds
import ../core/app/surveypreview

func details*(row: SurveyHead; loaded: string; summary: PreviewSummary): string =
  ## Describe the loaded contents or added size and this row's preview reading.
  ## Compare the record letters with the filename only when it specifies an SPS kind.
  var parts: seq[string] = @[]
  if loaded.len > 0:
    parts.add loaded & " loaded"
  elif row.size >= 0:
    parts.add $row.size & " bytes"
  if summary.problem.len > 0:
    parts.add summary.problem
  elif summary.revision != spsAuto:
    let origin =
      if summary.fixed: "saved"
      elif summary.revisionDeclared: "H00"
      else: "detected"
    parts.add "SPS " & $summary.revision & " (" & origin & ")"
    parts.add "columns: " & (if summary.changed == 0: "specification"
      else: "CHANGED (" & $summary.changed & ")")
    parts.add "unread in preview: " & $summary.unread
    let named = row.file.path.namedKind
    var counts: seq[string] = @[]
    var differs = false
    for (kind, letter) in [(fkSpsReceiver, 'R'), (fkSpsSource, 'S'), (fkSpsRelation, 'X'),
        (fkSpsReceiverRelation, 'O')]:
      let count = summary.records(kind)
      if count > 0:
        counts.add $letter & " " & $count
        differs = differs or (named != fkUnknown and kind != named)
    if differs:
      parts.add "The filename and preview records differ (" & counts.join(", ") & ")."
  result = parts.join("   ")
