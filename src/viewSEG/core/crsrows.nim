## The coordinate systems the library lists, as plain values for the chooser.
## **Pure:** no coordinate library; `core/coords` fills them (`crsCatalogRows`),
## `view/crslist` searches them and `core/crsnames` proposes one from them.

import ./crsnames
export crsnames

type
  CrsRowKind* = enum
    rkProjected  ## a map projection, such as a UTM zone
    rkGeographic ## longitude and latitude (two dimensions), such as EPSG:4326

  CrsRow* = object
    ## One system of the library's list.
    code*: string                       ## "EPSG:2278"
    number*: int                        ## the code's number (2278)
    name*: string                       ## "NAD83 / Texas South Central (ftUS)"
    kind*: CrsRowKind
    deprecated*: bool
    areaName*: string                   ## the area of use in words; "" when none
    hasArea*: bool                      ## the area box below is given
    west*, south*, east*, north*: float ## the area of use, degrees
    projectionMethod*: string           ## "Lambert Conic Conformal (2SP)"; "" when none is given
    unit*: CatalogUnit
      ## the unit of the first axis, as the library says (never read from the name):
      ## metres, US survey feet, international feet; any other, degrees included,
      ## is `cuOther`
    unitName*: string ## the library's name for that unit ("metre", "US survey foot", "degree")

  CatalogStatus* = enum
    ## How far the list is.
    catIdle        ## not asked for yet
    catLoading     ## the job is reading it
    catReady       ## `rows` hold it
    catUnavailable ## it could not be read; `reason` says why

  CrsCatalog* = object
    ## The list of coordinate systems, as the state holds it.
    status*: CatalogStatus
    rows*: seq[CrsRow]
    reason*: string ## why it is `catUnavailable`
    retry*: bool    ## a later ask may read it (not in a build with no library)

func catalogEntries*(rows: openArray[CrsRow]): seq[CatalogEntry] =
  ## The projected systems that are not deprecated, as `proposeCrs` takes them,
  ## with the unit the library gave.
  for r in rows:
    if r.kind == rkProjected and not r.deprecated and r.number > 0:
      result.add CatalogEntry(code: r.number, name: r.name, unit: r.unit)
