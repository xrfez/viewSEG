## Looking up an absent row without checking membership raised KeyError.
## Ignoring edits in changed hid a reset of a kept reading. Leaving an empty
## row in place of its previous choices must restore the project's reading.
## Resetting the entire reading dropped Read as. Back must clear both maps and fixed header rows.
## Comparing stored options rejected explicit standard maps. Ignoring either
## map or the header count dimmed Back for a changed reading.
import std/[assertions, options]
from parseSEG/survey/sps import sps10, sps21, sraSources, specPointColumns,
  specRelationColumns
import viewSEG/core/app/[surveydraft, surveyrequest]

proc main*() =
  block standardRanges:
    let points = some(specPointColumns(sps10))
    let links = some(specRelationColumns(sps10))
    doAssert initSpsChoices(sps10, points, links, readAs = sraSources).atSpecification,
      "explicit standard maps should dim Back"
    doAssert not initSpsChoices(sps10, points, links, headerLines = 1).atSpecification,
      "fixed headers should enable Back"
    doAssert not initSpsChoices(sps10, some(specPointColumns(sps21)), links).atSpecification,
      "changed point ranges should enable Back"
    doAssert not initSpsChoices(sps10, points, some(specRelationColumns(sps21))).atSpecification,
      "changed relation ranges should enable Back"
  var draft: SurveyDraft
  let kept = initSpsChoices(sps21, some(specPointColumns(sps21)),
    some(specRelationColumns(sps21)), headerLines = 2, readAs = sraSources)
  doAssert draft.choices("a").get(kept) == kept
  doAssert not draft.changed("a", kept)
  let current = draft.choices("a").get(kept)
  draft.edit("a", some(current.backToSpecification))
  doAssert draft.changed("a", kept), "reset hidden"
  let restored = draft.choices("a").get
  doAssert restored.readAs == sraSources, "Back lost Read as"
  doAssert restored.headerLines == 0, "Back kept fixed header rows"
  doAssert restored.pointColumns.isNone, "Back kept point ranges"
  doAssert restored.relationColumns.isNone, "Back kept relation ranges"
  doAssert restored.revision == sps21, "Back changed the revision"
  doAssert importChoices(draft.choices("a"), kept) == restored,
    "the project's kept reading overrode Back"
  draft.edit("b", some(kept))
  doAssert draft.changed("b", SpsChoices())
  doAssert not draft.changed("b", kept)
  draft.edit("a", none(SpsChoices))
  doAssert draft.choices("a").isNone, "row retained"
  doAssert draft.choices("b").get == kept
  draft.forget()
  doAssert draft.choices("b").isNone

when isMainModule:
  main()
