## The name and signature rules that decide which file entries become Files rows.

import std/[strutils, tables, unicode]
import filelist, sigtypes

type
  SweepFilter* = object     ## The Files window's signature tick and drop-downs.
    hide*: bool             ## Leave signature files out of the table.
    controller*: int64 = -1 ## Only this controller's sweeps. Negative means all.
    vibrator*: int = -1     ## Only this vibrator's sweeps. Negative means all.

  SweepFacts* = object          ## The signature file's facts, including any drawn from its pair.
    info*: SweepInfo            ## Header facts including values from a paired `.dat`.
    triggerNs*: int64           ## Trigger time in UTC nanoseconds.
    triggerFromPair*: bool      ## The paired `.dat` supplied the trigger time.
    controllerFrom*: SerialFrom ## Where the controller serial came from.
    pair*: string               ## The partner's path, or empty if there is no partner.

func sweepFacts*(list: FileList; e: FileEntry): SweepFacts =
  ## Gives `e`'s facts, taking the controller, vibrator, QC and trigger of a paired `.dat`
  ## when `e` is a `.vib`.
  result = SweepFacts(info: e.sweep, triggerNs: e.sweep.triggerNs,
    controllerFrom: e.sweep.serialFrom, pair: list.pairs.getOrDefault(e.path))
  if e.kind == fkVib and result.pair.len > 0:
    let at = list.find(result.pair)
    if at >= 0 and list.entries[at].kind == fkDat:
      let d = list.entries[at].sweep
      result.info.controller = d.controller
      result.info.vibrator = d.vibrator
      result.info.qc = d.qc
      result.controllerFrom = sfPair
      result.triggerNs = d.triggerNs
      result.triggerFromPair = true

func sweepMatches*(list: FileList; e: FileEntry; f: SweepFilter): bool =
  ## Whether the signature drop-downs and the tick let `e` through.
  let sig = e.kind in SignatureFileKinds
  if sig and f.hide: return false
  if f.controller >= 0 or f.vibrator >= 0:
    if not sig: return false
    let w = sweepFacts(list, e)
    if f.controller >= 0 and (w.controllerFrom == sfNone or w.info.controller != f.controller):
      return false
    if f.vibrator >= 0 and w.info.vibrator != f.vibrator: return false
  result = true

func nameFilterWords*(filter: string): seq[string] =
  ## The Files table's lower-case search words, separated by Unicode whitespace.
  unicode.splitWhitespace(filter.toLowerAscii)

func fileRowMatches*(list: FileList; e: FileEntry; words: openArray[string];
    sweep: SweepFilter): bool {.inline.} =
  ## Whether the table includes `e` under the given name and signature filters.
  e.matches(words) and sweepMatches(list, e, sweep)

func hasFileRows*(list: FileList; filter: string; sweep: SweepFilter): bool =
  ## Whether the Files table has any selectable file row under the filters.
  let words = nameFilterWords(filter)
  for e in list.entries:
    if list.fileRowMatches(e, words, sweep): return true
  result = false
