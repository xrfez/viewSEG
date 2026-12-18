## The Text header template window's labels and help, shared by its drawing and the
## named `outputTextOptions` state read. A row's words are the ones the window draws;
## its value is what the application holds (the templates the project keeps). The
## template being edited (name, character set, lines, the cursor) is the user's draft
## and belongs to the window. It is the Output window's own editor: window 18's rows
## are in `core/outputdocs`.

import command, optiondocs, state
from outputdocs import textWhy

type
  TextOption* = enum ## In the order of the controls in the window.
    toName = "name"
    toEbcdic = "charset.ebcdic"
    toAscii = "charset.ascii"
    toLines = "lines"
    toInsert = "insert"
    toImport = "import"
    toUndoImport = "import.undo"
    toSave = "save"
    toSaveNew = "save.new"
    toDelete = "delete"
    toCancel = "cancel"

const
  NameTaken* = "A template of this name is kept already; Save replaces it."
    ## Why Save as new is unavailable: the draft's name is kept already.
  NothingToDelete* = "No template of this name is kept."
    ## Why Delete is unavailable: the draft's name is not kept.
  TextDraft = "This is the user's draft in the Text header template window."
  TextSaveChange = "command \"" & $ckOutputText & "\": textAction \"save\", textTemplate " &
    "(the whole template: name, encoding \"ebcdic\" or \"ascii\" and lines; the `items` " &
    "of project.textHeaders show the shape). It adds the template or replaces the kept " &
    "one of that name, case ignored; then \"choose\" with its name uses it."
  TextSaveNewChange = "command \"" & $ckOutputText & "\": textAction \"save\", " &
    "textTemplate as for Save. The command replaces a kept template of the same name; " &
    "Save as new is the same command with a name no kept template has."
  TextDeleteChange = "command \"" & $ckOutputText & "\": textAction \"delete\", " &
    "textTemplate.name (the name of a kept template)."

  Words: array[TextOption, OptionDoc] = [
    toName: OptionDoc(label: "Name of this template",
      explain: "The name the project keeps this template by."),
    toEbcdic: OptionDoc(label: "EBCDIC",
      explain: "How the header is written in the file. EBCDIC is the traditional one. " &
        "A copy of a SEG-Y file is written in the character set of its source."),
    toAscii: OptionDoc(label: "ASCII",
      explain: "How the header is written in the file. EBCDIC is the traditional one. " &
        "A copy of a SEG-Y file is written in the character set of its source."),
    toLines: OptionDoc(label: "Lines",
      explain: "One card a line: at most 38 lines of 80 characters (cards 39 and 40 are " &
        "always written by the library). A word in braces is filled in for each file."),
    toInsert: OptionDoc(label: "Insert a token",
      explain: "Put a token at the cursor of the lines above, or at the end when the " &
        "cursor was not in them."),
    toImport: OptionDoc(label: "Import...",
      explain: "Take the text of a file in as this template's lines: a text file, or the " &
        "text header of a SEG-Y file. Nothing is kept until you save."),
    toUndoImport: OptionDoc(label: "Undo import",
      explain: "Put back the lines that were there before the import."),
    toSave: OptionDoc(label: "Save",
      explain: "Keep this template in the project under this name, replacing the one of " &
        "that name, and use it."),
    toSaveNew: OptionDoc(label: "Save as new",
      explain: "Keep this template as a new one and use it. The name must be new."),
    toDelete: OptionDoc(label: "Delete",
      explain: "Remove the template of this name from the project."),
    toCancel: OptionDoc(label: "Cancel",
      explain: "Close without changing the project. Esc does the same.")]

func textLabel*(option: TextOption): string {.inline.} =
  ## The words the control draws as its label.
  Words[option].label

func textTip*(option: TextOption): string {.inline.} =
  ## The control's ordinary help. A disabled control shows its reason instead.
  Words[option].explain

func keptNames(st: AppState): seq[string] =
  ## The names of the templates the project keeps; none without a project.
  result = @[]
  if st.inProject:
    for t in st.outputTextsInEffect: result.add t.name

func textDocs*(st: AppState): seq[OptionDoc] =
  ## The window's controls in draw order. Save, Save as new and Delete hold the templates
  ## the project keeps; the draft being edited is local.
  let kept = st.keptNames
  for option in TextOption:
    var row = Words[option]
    row.id = "outputText." & $option
    case option
    of toSave, toSaveNew, toDelete:
      row.value = if st.inProject: $kept.len & " kept" else: "none kept"
      row.whyNot = st.textWhy
      row.change = case option
        of toSave: TextSaveChange
        of toSaveNew: TextSaveNewChange
        else: TextDeleteChange
    of toCancel:
      row.refused = TextDraft & " Cancel closes the window and keeps nothing."
    else:
      row.refused = TextDraft
    row.available = row.whyNot.len == 0
    result.add row
