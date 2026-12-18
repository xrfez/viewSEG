## Temporary reference and vibrator role choices for the open project.

import std/options

type VibChoices* = object ## Choices that differ from the project document.
  reference: Option[string]
  roles: Option[seq[string]]

func overrideOf[T](live, stored: T): Option[T] =
  if live == stored: none(T) else: some(live)

func effectiveReference*(choices: VibChoices; stored: string): string {.inline.} =
  ## Returns the temporary reference (including an explicit deselection) or the saved id.
  choices.reference.get(stored)

proc choose*(choices: var VibChoices; stored, id: string) {.inline.} =
  ## Keeps a temporary id only while it differs from the updated document.
  choices.reference = overrideOf(id, stored)

func roleOverride*(choices: VibChoices): lent Option[seq[string]] {.inline.} =
  ## Borrows the temporary layout choices, which may be an empty list.
  result = choices.roles

proc setRoles*(choices: var VibChoices; stored, live: seq[string]) {.inline.} =
  ## Reconciles the roles in effect with the document after an edit, undo or redo.
  choices.roles = overrideOf(live, stored)

proc dropOverrides*(choices: var VibChoices) {.inline.} =
  ## Restores the project's choices when the level drops below change.
  choices = VibChoices()
