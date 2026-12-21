## Collects the Import survey footer messages from the included rows.
import std/[options, os]
from parseSEG/survey/sps import spsAuto, sraLetter
from ../filekinds import fkUnknown
from ../join import SurveyHead
import ./[surveycolumns, surveypreview, surveyrequest]

type ImportGate* = object
  ## The preview warnings and first refusal for one press of Import.
  sentences: seq[string]
  blocked: bool

func sentences*(gate: ImportGate): lent seq[string] {.inline.} =
  ## Return the messages to show above Import in file order.
  gate.sentences

func allowed*(gate: ImportGate): bool {.inline.} =
  ## Whether all checked rows permit Import.
  not gate.blocked

func refuse(gate: var ImportGate; sentence: string) =
  if gate.allowed:
    gate.sentences.add sentence
    gate.blocked = true

func checkRow*(gate: var ImportGate; row: SurveyHead; choices: SpsChoices;
    reading: PreviewSummary) =
  ## Reject invalid ranges or an unidentified file without an explicit SPS reading.
  ## A preview without data only warrants a warning. A failed head has its own message.
  if row.kind.hasSpsReading:
    let problem = columnProblem(row.kind, choices.problems, choices.readAs)
    let name = row.file.path.extractFilename
    if problem.len > 0:
      gate.refuse(name & ": " & problem & ".")
    elif row.done and row.problem.len == 0 and row.kind == fkUnknown and
        choices.readAs == sraLetter and choices.pointColumns.isNone and
        choices.relationColumns.isNone:
      gate.refuse(name & " is not an SPS or SEG P1 file.")
    elif reading.revision != spsAuto and reading.data == 0:
      gate.sentences.add name & " has no data line in its first 200 lines."
