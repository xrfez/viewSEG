## Looking up an absent row without checking membership raised KeyError.
## Ignoring edits in changed hid a reset of a kept reading. Leaving an empty
## row in place of its previous choices must restore the project's reading.
import std/[assertions, options]
from parseSEG/survey/sps import sraSources
import viewSEG/core/app/[surveydraft, surveyrequest]

proc main*() =
  var draft: SurveyDraft
  let kept = initSpsChoices(headerLines = 2, readAs = sraSources)
  doAssert draft.choices("a").get(kept) == kept
  doAssert not draft.changed("a", kept)
  draft.backToSpecification("a")
  doAssert draft.changed("a", kept), "reset hidden"
  doAssert draft.choices("a").get == SpsChoices()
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
