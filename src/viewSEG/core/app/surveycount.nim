## Which made O file a receiver count may come from.
##
## The stamp is the X identity a made O file was built for (each X file's path,
## size and modification time). A fill counts from the loaded file only when
## that stamp is the survey being written. Private fields. This module does not
## import `core/state`.

import parseSEG

type
  SurveyCount* = object
    stamp: string
      ## the X identity the made O was stamped for; empty when none is in play
    made: ref SurveyGeometry
      ## the loaded made O; nil until that layer is in, and after it is dropped
    written: string
      ## the X identity of the survey whose receiver rows were last submitted
    writtenGeo: ref SurveyGeometry
      ## those stations, so a later load of their O file can recount them
    adopted: ref SurveyGeometry
      ## `project.geometry` when it was assigned, so a mail fill can tell it
      ## from a survey the document already names
    adoptedId: string
      ## the X identity of `adopted`

proc remember*(c: var SurveyCount; identity: string; geo: ref SurveyGeometry = nil) =
  ## The made O of `identity` is in play. `geo` is its geometry once loaded;
  ## nil while the file is still being made.
  c.stamp = identity
  c.made = geo

proc clear*(c: var SurveyCount) =
  ## The made O file is off the map. A fill no longer counts from it. The
  ## survey the rows belong to is unchanged.
  c.stamp = ""
  c.made = nil

proc forget*(c: var SurveyCount) =
  ## No survey is loaded: the stamp, the adopted geometry and the survey the
  ## rows belonged to are all forgotten.
  c.clear()
  c.written = ""
  c.writtenGeo = nil
  c.adopted = nil
  c.adoptedId = ""

func hasStamp*(c: SurveyCount): bool {.inline.} =
  ## Whether a made O is in play.
  c.stamp.len > 0

func stampOf*(c: SurveyCount): lent string {.inline.} =
  ## The X identity the made O was stamped for; empty when none is in play.
  c.stamp

func matches*(c: SurveyCount; identity: string): bool {.inline.} =
  ## Whether `identity` is the X files the made O was stamped for.
  identity.len > 0 and c.stamp == identity

func boundO*(c: SurveyCount; identity: string): ref SurveyGeometry {.inline.} =
  ## The loaded made O when its stamp is `identity`; else nil.
  if c.matches(identity): c.made else: nil

proc noteWritten*(c: var SurveyCount; identity: string; geo: ref SurveyGeometry) =
  ## The receiver rows just submitted belong to `identity`, from `geo`.
  c.written = identity
  c.writtenGeo = geo

func writtenGeo*(c: SurveyCount): ref SurveyGeometry {.inline.} =
  ## The stations last submitted; nil when none were.
  c.writtenGeo

func sameWritten*(c: SurveyCount; identity: string): bool {.inline.} =
  ## Whether `identity` is the survey whose rows were last submitted.
  identity.len > 0 and c.written == identity

proc noteAdopted*(c: var SurveyCount; geo: ref SurveyGeometry; identity: string) =
  ## `geo` is now the project's survey geometry, of `identity`.
  c.adopted = geo
  c.adoptedId = identity

func adoptedId*(c: SurveyCount): lent string {.inline.} =
  ## The X identity of the geometry last assigned to the project.
  c.adoptedId
