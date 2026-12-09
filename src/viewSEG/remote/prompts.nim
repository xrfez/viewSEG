## Shipped Model Context Protocol guides and their embedded Markdown.

import std/options

type
  Prompt* = object       ## A guide in the prompt catalogue.
    name*: string        ## Stable name used for discovery and lookup.
    description*: string ## Short description shown during discovery.
    body*: string        ## Complete Markdown guide.

const Catalogue = [
  Prompt(name: "check-first-breaks",
    description: "Check first-break picks against the model on the displayed record.",
    body: staticRead("../../../docs/user/prompts/check-first-breaks.md")),
  Prompt(name: "check-receiver-positions",
    description: "Find receivers whose header position disagrees with the survey.",
    body: staticRead("../../../docs/user/prompts/check-receiver-positions.md")),
  Prompt(name: "explain-map-filter",
    description: "Explain a map filter and apply a requested change.",
    body: staticRead("../../../docs/user/prompts/explain-map-filter.md")),
  Prompt(name: "import-shot-log",
    description: "Import a shot log into the project and read the shot table.",
    body: staticRead("../../../docs/user/prompts/import-shot-log.md")),
  Prompt(name: "choose-coordinate-systems",
    description: "Set the project's coordinate system and choose one for a survey file.",
    body: staticRead("../../../docs/user/prompts/choose-coordinate-systems.md"))]

iterator promptItems*(): Prompt =
  ## Yields the shipped guides in discovery order.
  for entry in Catalogue:
    yield entry

func findPrompt*(name: string): Option[Prompt] =
  ## Returns the guide with this exact name, or none if it is unknown.
  for entry in Catalogue:
    if entry.name == name:
      return some(entry)
  result = none(Prompt)
