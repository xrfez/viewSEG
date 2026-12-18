## The Text header template window's labels and help, shared by its drawing and the
## named `outputTextOptions` state read. Save, Save as new and Delete report the
## kept template count. The templates are in `project.textHeaders.items`. The
## template being edited (name, character set, lines, the cursor) belongs to the window.

import command, optiondocs, state
from outputdocs import textWhy
from project import MaxOutputTexts

type
  TextOption* = enum             ## In the order of the controls in the window.
    toName = "name"              ## The draft template's name.
    toEbcdic = "charset.ebcdic"  ## Select EBCDIC for the draft.
    toAscii = "charset.ascii"    ## Select ASCII for the draft.
    toLines = "lines"            ## Edit the text cards.
    toInsert = "insert"          ## Insert a token in the cards.
    toImport = "import"          ## Load cards from a text or SEG-Y file.
    toUndoImport = "import.undo" ## Restore the cards from before the import.
    toSave = "save"              ## Keep and use the draft, replacing a template of that name.
    toSaveNew = "save.new"       ## Keep and use the draft under a new name.
    toDelete = "delete"          ## Remove the kept template of the draft's name.
    toCancel = "cancel"          ## Close the editor and discard the draft.

const
  NameTaken* = "A template of this name is kept already; Save replaces it."
    ## Why Save as new is unavailable: the draft's name is kept already.
  NothingToDelete* = "No template of this name is kept."
    ## Why Delete is unavailable: the draft's name is not kept.
  TextDraft = "This is the user's draft in the Text header template window."
  TextSaveCommand = "command \"" & $ckOutputText & "\": textAction \"save\", textTemplate " &
    "(the whole template with name, encoding \"ebcdic\" or \"ascii\" and lines). " &
    "See project.textHeaders.items."
  TextSaveChange = TextSaveCommand & " It adds the template or replaces the kept " &
    "one of that name, case ignored. Then \"choose\" with its name to use it."
  TextSaveReplace = TextSaveCommand & " It only replaces a kept name, case ignored. " &
    "Then \"choose\" with its name to use it."
  TextSaveNewChange = TextSaveCommand & " Use a new name. The command replaces a kept " &
    "template of the same name, case ignored. Then \"choose\" with the new name to use it."
  TextDeleteChange = "command \"" & $ckOutputText & "\": textAction \"delete\", " &
    "textTemplate.name (the name of a kept template)."
  CharsetHelp = "How the header is written in the file. EBCDIC is the traditional one. " &
    "A copy of a SEG-Y file is written in the character set of its source."

  Words: array[TextOption, OptionDoc] = [
    toName: OptionDoc(label: "Name of this template",
      explain: "The name the project keeps this template by."),
    toEbcdic: OptionDoc(label: "EBCDIC", explain: CharsetHelp),
    toAscii: OptionDoc(label: "ASCII", explain: CharsetHelp),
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

func textDocs*(st: AppState): seq[OptionDoc] =
  ## The controls in draw order. Save, Save as new and Delete give the kept template
  ## count. Find the templates in `project.textHeaders.items`. With a project open,
  ## an empty catalog prevents Delete, a full catalog prevents Save as new, and
  ## Save's change then only replaces a kept name.
  let kept = st.outputTextsInEffect.len
  for option in TextOption:
    var row = Words[option]
    row.id = "outputText." & $option
    case option
    of toSave, toSaveNew, toDelete:
      row.value = if st.inProject: $kept & " kept" else: "none kept"
      row.whyNot = st.textWhy
      if row.whyNot.len == 0:
        if option == toDelete and kept == 0:
          row.whyNot = NothingToDelete
        elif option == toSaveNew and kept >= MaxOutputTexts:
          row.whyNot = outputTextCap()
      row.change = case option
        of toSave:
          if kept >= MaxOutputTexts: TextSaveReplace else: TextSaveChange
        of toSaveNew: TextSaveNewChange
        else: TextDeleteChange
    of toCancel:
      row.refused = TextDraft & " Cancel closes the window and keeps nothing."
    else:
      row.refused = TextDraft
    row.available = row.whyNot.len == 0
    result.add row
