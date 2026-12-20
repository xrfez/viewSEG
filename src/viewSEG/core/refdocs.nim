## Reference archive actions and dialogs in draw order. The highlighted row and draft
## edits belong to the window. The named read reports whether any target is available.

from std/strutils import join
import command, optiondocs, references, state

type
  ReferenceOption* = enum ## Stable ids for the archive, the reference view and its dialogs.
    aaUse = "reference.use"
    aaView = "reference.view"
    aaRename = "reference.rename"
    aaDelete = "reference.delete"
    aaCompareA = "reference.compare.a"
    aaCompareB = "reference.compare.b"
    roSort = "reference.sort"
    roNone = "reference.none"
    roRadio = "reference.radio"
    roChosen = "reference.chosen"
    roName = "reference.name"
    roConfirm = "reference.confirm.delete"
    roCancel = "reference.confirm.cancel"
    roStoreName = "reference.store.name"
    roPhase = "reference.store.phase"
    roFrom = "reference.store.from"
    roTo = "reference.store.to"
    roStore = "reference.store.ok"
    roStoreCancel = "reference.store.cancel"
    roOverwrite = "reference.overwrite.ok"
    roOverwriteCancel = "reference.overwrite.cancel"
    roFix = "reference.fix"

  ReferenceSortHeader* = enum ## Labels of the fixed sortable archive columns, in table order.
    rshLength = "Length"
    rshInterval = "Sample interval"
    rshFrequency = "Frequency"
    rshSource = "Source"
    rshDate = "Date"

const
  ReferencePhaseLabels* = ["0 degrees", "180 degrees (reversed)"]
    ## The Store combo's labels for 0 and 180 degrees, in that order.
  Select = "command \"" & $ckSelectReference & "\" with refId (empty for none). Requires change."
  Rename = "command \"" & $ckRenameReference & "\" with refId and refNewName. Requires keep."
  Delete = "command \"" & $ckDeleteReference & "\" with refId. Requires keep."
  Store = "command \"" & $ckStoreReference & "\" with refStore (name, trace, fromMs, toMs, " &
    "phaseDeg of 0 or 180). Requires keep."
  Dismiss = "Only the user can dismiss this dialog."
  UseLabel = "Use"

func action(label, change: string): OptionDoc =
  OptionDoc(label: label, explain: label & " the selected reference", change: change)

func compare(slot: string): OptionDoc =
  action("Compare as " & slot, "command \"" & $ckSetCompare & "\" with compareSlot " & slot &
    ", compareRef set to the reference id and compareTrace -1. Requires change.")

func buildReferenceWords(): array[ReferenceOption, OptionDoc] =
  var rows: array[ReferenceOption, OptionDoc]
  rows[aaUse] = action(UseLabel, Select)
  rows[aaView] = action("View", "command \"" & $ckViewReference & "\" with refId. Requires change.")
  rows[aaRename] = action("Rename", Rename)
  rows[aaDelete] = action("Delete", Delete)
  rows[aaCompareA] = compare("A")
  rows[aaCompareB] = compare("B")
  rows[roNone] = OptionDoc(label: NoneChoiceLabel, explain: NoneChoiceTip,
    change: "command \"" & $ckSelectReference & "\" with empty refId. Requires change.")
  rows[roRadio] = OptionDoc(label: UseLabel, explain: "Use this reference in the plots",
    change: Select)
  rows[roChosen] = OptionDoc(label: UseLabel,
    explain: "The plots use this reference. Click again for none.", change: rows[roNone].change)
  rows[roName] = OptionDoc(label: "Name",
    explain: "Enter a new name and press Enter to rename the reference. Escape cancels.",
    change: Rename)
  var sortHeaders: array[ReferenceSortHeader, string]
  for header in ReferenceSortHeader:
    sortHeaders[header] = $header
  let sortLabel = sortHeaders.join(", ")
  rows[roSort] = OptionDoc(label: sortLabel,
    explain: "Click a column header to sort by it: " & rows[roName].label & ", " & sortLabel & ".",
    refused: "Only the user can sort the reference archive.")
  rows[roConfirm] = OptionDoc(label: rows[aaDelete].label,
    explain: "Delete the reference. This cannot be undone.", change: Delete)
  rows[roCancel] = OptionDoc(label: "Cancel", explain: "Keep the reference.", refused: Dismiss)
  rows[roStoreName] = OptionDoc(label: "Name", explain: "Give the reference an unused name.",
    change: Store)
  rows[roPhase] = OptionDoc(label: "Phase", change: Store,
    explain: "A recorded trace takes 0 or 180 degrees; 180 turns the stored window over, after " &
      "the trace's own reversal (a trace you reversed is turned twice: as recorded).")
  rows[roFrom] = OptionDoc(label: "From ms", unit: "ms", change: Store,
    explain: "The time of the first sample taken (0 is the trace's first sample).")
  rows[roTo] = OptionDoc(label: "To ms", unit: "ms", change: Store,
    explain: "The time of the last sample taken: the window includes it (inclusive). A trace of " &
      "12 000 samples at 1 ms ends at 11 999 ms and is 12 000 ms long.")
  rows[roStore] = OptionDoc(label: "Store", change: Store,
    explain: "Store the named window of this trace in the reference archive.")
  rows[roStoreCancel] = OptionDoc(label: "Cancel", explain: "Close without storing the trace.",
    refused: Dismiss)
  rows[roOverwrite] = OptionDoc(label: "Overwrite index",
    explain: "Start a new index with this reference alone. The old files stay in the folder.",
    refused: "Only the user can confirm overwriting the archive index.")
  rows[roOverwriteCancel] = OptionDoc(label: "Cancel", explain: "Leave the index unchanged.",
    refused: Dismiss)
  rows[roFix] = OptionDoc(label: "Store this cut as a fixed reference",
    explain: "Saves this record's cut as an ordinary stored waveform, as the " &
      "rule gives it for this record: the recorded trace, reversed when the " &
      "trace is, the cut, and the rule's phase. No filter, nothing of the plot's.",
    refused: "Only the user can open the store dialog for this cut.")
  for option in ReferenceOption:
    rows[option].id = $option
  result = rows

const ReferenceWords* = buildReferenceWords()
  ## The controls' labels and tooltips. Use referenceDocs for current availability.
  ## The sort row's label lists the sortable headers after Name.

const
  NoSelection* = "Select a reference in the list first" ## No highlighted row.
  NoneSelected* = "None is not a reference"             ## A row action that needs an archive entry.
  AlreadyUsed* = "The plots already use this reference" ## Use on the chosen reference.
  AlreadyNone* = "No reference is in use already"       ## Use on None with no choice.
  NoFile* = "Its file is not there"                     ## View or Compare without a usable file.
  NoWaveform* = "A trace of each record is not one waveform: view it, and " &
    "store it as a fixed reference first"               ## Compare on a rule.

func viewable*(e: ReferenceEntry; st: AppState): bool {.inline.} =
  ## Whether View can open this entry.
  not (e.missing or e.blocked) and st.referencesHome.len > 0

func comparable*(e: ReferenceEntry): bool {.inline.} =
  ## Whether Compare can take this entry as a fixed waveform.
  not (e.missing or e.blocked or e.isPilot)

proc referenceDocs*(st: AppState): array[ReferenceOption, OptionDoc] =
  ## Returns the archive controls, with one row for sorting and both states of the Use radio.
  ## Availability concerns targets in the archive. The chosen radio carries the current
  ## reference id. The sort order, highlighted row and drafts belong to the window.
  result = ReferenceWords
  var view, compare, chosen, unused, pilot, cut: bool
  let id = st.chosenReference
  result[roChosen].value = id
  for e in st.references.entries:
    view = view or e.viewable(st)
    compare = compare or e.comparable
    chosen = chosen or e.id == id
    unused = unused or e.id != id
    pilot = pilot or e.isPilot
  for w in st.refViews:
    cut = cut or (not w.gone and not w.waiting and w.pilot.trace > 0 and w.pilotTrace >= 0 and
      (w.note.len == 0 or w.ys.len > 0))
  const Empty = "There are no references in the archive."
  let any = st.references.entries.len > 0
  for option in ReferenceOption:
    let (enabled, reason) = case option
      of aaUse: (unused or id.len > 0, Empty)
      of aaView: (view, if any: NoFile else: Empty)
      of aaCompareA, aaCompareB: (compare, if pilot: NoWaveform elif any: NoFile else: Empty)
      of aaRename, aaDelete, roName, roConfirm, roCancel: (any, Empty)
      of roRadio: (unused, if any: AlreadyUsed else: Empty)
      of roChosen: (chosen, AlreadyNone)
      of roFix: (cut, "No reference view has a cut of the record.")
      of roStoreName..roStore: (st.sessions.len > 0, "No trace is open.")
      of roSort, roNone, roStoreCancel, roOverwrite, roOverwriteCancel: (true, "")
    result[option].available = enabled
    if not enabled:
      result[option].whyNot = reason
