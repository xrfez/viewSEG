## The Binary header set window's labels and help, shared by its drawing and the
## named `outputBinaryOptions` state read. Save, Save as new and Delete report the
## kept set count. The sets are in `project.binaryHeaders.items`. The set being
## edited (name, filter, the value of each field) belongs to the window.

import command, optiondocs, state
from outputdocs import binaryWhy
from outputtextdocs import TextOption, textLabel
from project import MaxOutputBinaries

type
  BinaryOption* = enum     ## In the order of the controls in the window.
    boName = "name"        ## The draft set's name.
    boFilter = "filter"    ## Narrow the fields shown.
    boOnlySet = "onlyset"  ## Show only the fields that have a value.
    boValue = "value"      ## A field's value box.
    boSave = "save"        ## Keep and use the draft, replacing a set of that name.
    boSaveNew = "save.new" ## Keep and use the draft under a new name.
    boDelete = "delete"    ## Remove the kept set of the draft's name.
    boCancel = "cancel"    ## Close the editor and discard the draft.

const
  BinNameTaken* = "A set of this name is kept already; Save replaces it."
    ## Why Save as new is unavailable: the draft's name is kept already.
  BinNothingToDelete* = "No set of this name is kept."
    ## Why Delete is unavailable: the draft's name is not kept.
  BinaryDraft = "This is the user's draft in the Binary header set window."
  BinarySaveCommand = "command \"" & $ckOutputBinary & "\": binaryAction \"save\", binarySet " &
    "(the whole set with name and entries, each a field and its value). " &
    "See project.binaryHeaders.items."
  BinarySaveChange = BinarySaveCommand & " It adds the set or replaces the kept " &
    "one of that name, case ignored. Then \"choose\" with its name to use it."
  BinarySaveReplace = BinarySaveCommand & " It only replaces a kept name, case ignored. " &
    "Then \"choose\" with its name to use it."
  BinarySaveNewChange = BinarySaveCommand & " Use a new name. The command replaces a kept " &
    "set of the same name, case ignored. Then \"choose\" with the new name to use it."
  BinaryDeleteChange = "command \"" & $ckOutputBinary & "\": binaryAction \"delete\", " &
    "binarySet.name (the name of a kept set)."

  Words: array[BinaryOption, OptionDoc] = [
    boName: OptionDoc(label: "Name of this set",
      explain: "The name the project keeps this set by."),
    boFilter: OptionDoc(label: "Filter the fields",
      explain: "Show only the fields whose name has these letters in it."),
    boOnlySet: OptionDoc(label: "Only fields that are set",
      explain: "Hide the fields with no value."),
    boValue: OptionDoc(label: "Value",
      explain: "A number. Empty: the field is not set, and the file keeps the value of " &
        "its source or the standard's default."),
    boSave: OptionDoc(label: toSave.textLabel,
      explain: "Keep this set in the project under this name, replacing the one of that " &
        "name, and use it."),
    boSaveNew: OptionDoc(label: toSaveNew.textLabel,
      explain: "Keep this set as a new one and use it. The name must be new."),
    boDelete: OptionDoc(label: toDelete.textLabel,
      explain: "Remove the set of this name from the project."),
    boCancel: OptionDoc(label: toCancel.textLabel,
      explain: "Close without changing the project. Esc does the same.")]

func binaryLabel*(option: BinaryOption): string {.inline.} =
  ## The label drawn by the window. The name and filter boxes use it as their hint.
  Words[option].label

func binaryTip*(option: BinaryOption): string {.inline.} =
  ## The control's ordinary help. A disabled control shows its reason instead.
  Words[option].explain

func binaryDocs*(st: AppState): seq[OptionDoc] =
  ## The controls in draw order. Save, Save as new and Delete give the kept set
  ## count. Find the sets in `project.binaryHeaders.items`. With a project open,
  ## an empty catalog prevents Delete, a full catalog prevents Save as new, and
  ## Save's change then only replaces a kept name.
  let kept = st.outputBinariesInEffect.len
  for option in BinaryOption:
    var row = Words[option]
    row.id = "outputBinary." & $option
    case option
    of boSave, boSaveNew, boDelete:
      row.value = if st.inProject: $kept & " kept" else: "none kept"
      row.whyNot = st.binaryWhy
      if row.whyNot.len == 0:
        if option == boDelete and kept == 0:
          row.whyNot = BinNothingToDelete
        elif option == boSaveNew and kept >= MaxOutputBinaries:
          row.whyNot = outputBinaryCap()
      row.change = case option
        of boSave:
          if kept >= MaxOutputBinaries: BinarySaveReplace else: BinarySaveChange
        of boSaveNew: BinarySaveNewChange
        else: BinaryDeleteChange
    of boCancel:
      row.refused = BinaryDraft & " Cancel closes the window and keeps nothing."
    else:
      row.refused = BinaryDraft
    row.available = row.whyNot.len == 0
    result.add row
